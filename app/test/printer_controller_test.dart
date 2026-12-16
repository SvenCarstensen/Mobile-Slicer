import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/services/workspace_engine.dart';

class _FakeEngine extends WorkspaceEngine {
  _FakeEngine({required this.behavior}) : super(entry: 'bs_network');
  final List<Map<String, Object?>> requests = [];
  final Future<Map<String, dynamic>> Function(Map<String, Object?> request)
  behavior;

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) {
    requests.add(request);
    return behavior(request);
  }
}

class _TestPrinter extends PrinterController {
  _TestPrinter(this.fake);
  final _FakeEngine fake;

  @override
  WorkspaceEngine get api => fake;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (model, port) in [('X1 Carbon', '322'), ('P1S', '6000')]) {
    test('$model chooses the LAN stream and clears it on disconnect', () async {
      final support = await Directory.systemTemp.createTemp('printer-test-');
      addTearDown(() => support.delete(recursive: true));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(paths, (call) async {
        expect(call.method, 'getApplicationSupportDirectory');
        return support.path;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final fake = _FakeEngine(
        behavior: (request) async =>
            request['operation'] == 'poll' ? {'connection': 'connected'} : {},
      );
      final printer = _TestPrinter(fake);
      addTearDown(printer.dispose);
      expect(printer.cameraParameters('auto'), isEmpty);
      await printer.connect(
        host: ' 127.0.0.1 ',
        serial: 'fixture',
        code: '',
        printer: model,
      );
      expect(printer.error, isNull);
      expect(printer.connected, isTrue);
      expect(fake.requests.first['host'], '127.0.0.1');
      expect(fake.requests.first['ca'], '${support.path}/printer.cer');
      expect(
        await File('${support.path}/printer.cer').length(),
        greaterThan(0),
      );
      for (final (mode, expected) in [
        ('auto', port),
        ('mjpeg', '6000'),
        ('rtsps', '322'),
      ]) {
        final uri = Uri.parse(printer.cameraParameters(mode)['url']!);
        expect(uri.queryParameters['port'], expected);
        expect(uri.queryParameters['device'], 'fixture');
      }
      if (model == 'P1S') {
        await printer.suspend();
        expect(fake.requests.map((r) => r['operation']), [
          'connect',
          'poll',
          'cancel',
          'disconnect',
        ]);
      } else {
        await printer.disconnect();
        expect(fake.requests.map((r) => r['operation']), [
          'connect',
          'poll',
          'disconnect',
        ]);
      }
      expect(printer.cameraParameters('auto'), isEmpty);
      expect(printer.connected, isFalse);
    });
  }

  test('poll stores state, propagates error, and notifies', () async {
    final fake = _FakeEngine(
      behavior: (r) async => {
        'connection': 'connected',
        'error': 'telemetry interrupted',
        'telemetry': {
          'print': {
            'ams': {
              'ams': [
                {
                  'id': '0',
                  'tray': [
                    {'id': '0', 'color': 'red'},
                    {'id': 'x'},
                  ],
                },
                {
                  'id': '1',
                  'tray': [
                    {'id': '3', 'color': 'b'},
                  ],
                },
              ],
            },
          },
        },
      },
    );
    final c = _TestPrinter(fake);
    var notified = 0;
    c.addListener(() => notified++);
    await c.poll();
    expect(c.connected, isTrue);
    expect(c.connection, 'connected');
    expect(c.error, 'telemetry interrupted');
    expect(c.trays.length, 2); // invalid tray id skipped
    expect(c.trays.first['slot'], 0);
    expect(c.trays.last['label'], 'AMS 2 · 4');
    expect(notified, 1);
    c.dispose();
  });

  test('poll failure records error without crashing', () async {
    final fake = _FakeEngine(
      behavior: (r) async => throw StateError('offline'),
    );
    final c = _TestPrinter(fake);
    await c.poll();
    expect(c.error, contains('offline'));
    expect(c.connection, 'disconnected');
    c.dispose();
  });

  test('poll re-entry while in flight is ignored', () async {
    final response = Completer<Map<String, dynamic>>();
    final fake = _FakeEngine(behavior: (_) => response.future);
    final c = _TestPrinter(fake);
    final first = c.poll();
    await c.poll();
    response.complete({'connection': 'connected'});
    await first;
    expect(fake.requests, [
      {'operation': 'poll'},
    ]);
    expect(c.connected, isTrue);
    c.dispose();
  });

  test('busy guard prevents concurrent operations', () async {
    final gate = Completer<void>();
    var calls = 0;
    final fake = _FakeEngine(
      behavior: (r) async {
        calls++;
        await gate.future;
        return {};
      },
    );
    final c = _TestPrinter(fake);
    final first = c.command('pause');
    await c.control({'cmd': 'stop'}); // ignored while busy
    expect(c.busy, isTrue);
    gate.complete();
    await first;
    expect(calls, 1);
    expect(c.message, 'Command sent');
    expect(c.error, isNull);
    c.dispose();
  });

  test('failed command can be retried once not busy', () async {
    var calls = 0;
    final fake = _FakeEngine(
      behavior: (r) async {
        calls++;
        if (calls == 1) throw StateError('boom');
        return {};
      },
    );
    final c = _TestPrinter(fake);
    await c.command('start');
    expect(c.error, contains('boom'));
    expect(c.message, 'Operation failed');
    expect(c.busy, isFalse);
    await c.command('start');
    expect(calls, 2);
    expect(c.error, isNull);
    expect(c.message, 'Command sent');
    c.dispose();
  });

  test('loadFiles parses files list from response', () async {
    final fake = _FakeEngine(
      behavior: (r) async => {
        'files': [
          {'name': 'one'},
          {'name': 'two'},
        ],
      },
    );
    final c = _TestPrinter(fake);
    await c.loadFiles();
    expect(fake.requests.single['operation'], 'files');
    expect(c.files.length, 2);
    expect(c.files.first['name'], 'one');
    expect(c.message, 'File list loaded');
    c.dispose();
  });

  test('sendPrint upload-only marks success and sends options', () async {
    final fake = _FakeEngine(behavior: (r) async => {'remote': 'job.gcode'});
    final c = _TestPrinter(fake);
    await c.sendPrint(
      '/tmp/a.gcode',
      'part',
      start: false,
      amsMapping: [0, -1],
      leveling: true,
    );
    final upload = fake.requests.single;
    expect(upload['operation'], 'upload');
    expect(upload['path'], '/tmp/a.gcode');
    expect(upload['useAms'], isFalse); // mapping contains -1
    expect(upload['bedLeveling'], isTrue);
    expect(c.message, 'Upload print file');
    c.dispose();
  });

  test('sendPrint with start uploads then prints remote file', () async {
    final fake = _FakeEngine(
      behavior: (r) async =>
          r['operation'] == 'upload' ? {'remote': 'job.gcode'} : {},
    );
    final c = _TestPrinter(fake);
    await c.sendPrint(
      '/tmp/a.3mf',
      'part',
      start: true,
      amsMapping: [1, 0],
      leveling: false,
    );
    final printReq = fake.requests.last;
    expect(printReq['operation'], 'print');
    expect(printReq['remote'], 'job.gcode');
    expect(printReq['useAms'], isTrue);
    expect(printReq['amsMapping'], [1, 0]);
    c.dispose();
  });

  test(
    'disposal prevents a pending poll from notifying or polling again',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final fake = _FakeEngine(behavior: (_) => response.future);
      final c = _TestPrinter(fake);
      var notifications = 0;
      c.addListener(() => notifications++);
      final pending = c.poll();
      c.dispose();
      response.complete({'connection': 'connected'});
      await pending;
      await c.poll();
      expect(notifications, 0);
      expect(fake.requests, [
        {'operation': 'poll'},
      ]);
    },
  );

  test('failed upload never sends a print request', () async {
    final fake = _FakeEngine(
      behavior: (_) async => throw StateError('upload rejected'),
    );
    final c = _TestPrinter(fake);
    addTearDown(c.dispose);
    await c.sendPrint(
      'part.3mf',
      'part',
      start: true,
      amsMapping: [],
      leveling: false,
    );
    expect(fake.requests.single['operation'], 'upload');
    expect(c.error, contains('upload rejected'));
    expect(c.busy, isFalse);
  });
}
