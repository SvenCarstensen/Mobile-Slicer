import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/services/bambu/lan.dart';

class _FakeEngine extends BambuLan {
  _FakeEngine({required this.behavior});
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
  BambuLan get api => fake;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (model, port) in [('X1 Carbon', '322'), ('P1S', '6000')]) {
    test('$model chooses the LAN stream and clears it on disconnect', () async {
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
      expect(fake.requests.first.containsKey('ca'), isFalse);
      for (final (mode, expected) in [
        ('auto', port),
        ('mjpeg', '6000'),
        ('rtsps', '322'),
      ]) {
        expect(printer.cameraParameters(mode), {
          'mode': expected == '322' ? 'rtsps' : 'jpeg',
        });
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

  test(
    'MQTT loss revokes credentials, files and the approved destination',
    () async {
      var online = true;
      final fake = _FakeEngine(
        behavior: (r) async => r['operation'] == 'poll'
            ? {'connection': online ? 'connected' : 'disconnected'}
            : {},
      );
      final printer = _TestPrinter(fake);
      addTearDown(printer.dispose);
      await printer.connect(
        host: '127.0.0.1',
        serial: 'TESTPRINTER',
        code: '12345678',
        printer: 'P1S',
      );
      expect(printer.printDestination, isNotNull);
      expect(printer.message, 'Connected via Bambu Lab LAN.');
      printer.files = [
        {'name': 'test.3mf'},
      ];
      online = false;
      await printer.poll();
      expect(printer.cameraPassword, isEmpty);
      expect(printer.files, isEmpty);
      expect(printer.printDestination, isNull);
      expect(fake.requests.last['operation'], 'disconnect');
    },
  );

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

  test('sendPrint uploads G-code without printer command options', () async {
    final fake = _FakeEngine(behavior: (r) async => {'remote': 'job.gcode'});
    final c = _TestPrinter(fake);
    addTearDown(c.dispose);
    await c.sendPrint('/tmp/a.gcode', 'part', start: false);
    expect(fake.requests.single, {
      'operation': 'upload',
      'path': '/tmp/a.gcode',
      'name': 'part',
    });
    expect(c.message, 'Upload print file');
  });

  test('sendPrint with start rejects without calling the printer', () async {
    final fake = _FakeEngine(behavior: (_) async => fail('No command allowed'));
    final c = _TestPrinter(fake);
    addTearDown(c.dispose);
    await c.sendPrint('/tmp/a.gcode', 'part', start: true);
    expect(fake.requests, isEmpty);
    expect(c.error, contains('Start the print on the Bambu printer'));
  });

  test('refresh requests status only when connected and idle', () async {
    final pending = Completer<Map<String, dynamic>>();
    final fake = _FakeEngine(
      behavior: (request) async {
        if (request['operation'] == 'refresh_status') return pending.future;
        return {
          'connection': 'connected',
          'telemetry': {
            'info': {
              'module': [
                {'name': 'ota', 'sw_ver': '00.00.00.01'},
              ],
            },
          },
        };
      },
    );
    final c = _TestPrinter(fake);
    addTearDown(c.dispose);
    await c.refreshStatus();
    expect(fake.requests, isEmpty);
    c.state = {'connection': 'connected'};
    final refreshing = c.refreshStatus();
    await c.refreshStatus();
    expect(c.busy, isTrue);
    expect(fake.requests.map((r) => r['operation']), ['refresh_status']);
    pending.complete({});
    await refreshing;
    expect(fake.requests.map((r) => r['operation']), [
      'refresh_status',
      'poll',
    ]);
    expect(c.state['telemetry']['info']['module'][0]['sw_ver'], '00.00.00.01');
    expect(c.busy, isFalse);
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
    await c.sendPrint('part.gcode', 'part', start: false);
    expect(fake.requests.single['operation'], 'upload');
    expect(c.error, contains('upload rejected'));
    expect(c.busy, isFalse);
  });
}
