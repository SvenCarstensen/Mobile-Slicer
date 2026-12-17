import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Endian;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/device_panel.dart';
import 'package:plate_studio/features/device/camera_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/bambu/ftp_tls.dart';
import 'package:plate_studio/services/bambu/lan.dart';

class _CameraSocket extends PrinterSocket {
  _CameraSocket() : this._(StreamController<Uint8List>());

  _CameraSocket._(this.incoming) : super(incoming.stream);

  final StreamController<Uint8List> incoming;
  final outgoing = BytesBuilder();
  bool destroyed = false;

  @override
  InternetAddress get remoteAddress => InternetAddress.loopbackIPv4;

  @override
  int get remotePort => 6000;

  @override
  void add(List<int> data) => outgoing.add(data);

  @override
  Future<void> flush() async {}

  @override
  Future<void> get done => incoming.done;

  @override
  void destroy() {
    destroyed = true;
    incoming.close().ignore();
  }
}

class _Recorder extends BambuLan {
  late final cameraSocket = _CameraSocket();
  final cameraPorts = <int>[];

  @override
  Future<PrinterSocket> openCameraSocket(int port) async {
    cameraPorts.add(port);
    return cameraSocket;
  }

  final requests = <Map<String, Object?>>[];
  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    requests.add(request);
    return switch (request['operation']) {
      'upload' => {'remote': 'remote.gcode'},
      'files' => {
        'files': [
          {'name': 'cube.3mf', 'size': 420},
        ],
      },
      'timelapses' => {
        'timelapses': [
          {'name': 'plate.mp4', 'size': 3000},
        ],
      },
      'poll' => {'connection': 'connected'},
      'refresh_status' || 'command' || 'control' => {},
      _ => throw StateError('Unexpected operation: $request'),
    };
  }
}

class _OfflinePrinter extends PrinterController {
  final recorder = _Recorder();
  LanPrintDestination destination = (
    host: '192.0.2.1',
    serial: 'TEST',
    session: 1,
  );
  @override
  LanPrintDestination? get printDestination => connected ? destination : null;
  @override
  BambuLan get api => recorder;
  @override
  Map<String, String> cameraParameters(String mode) =>
      connected ? {'mode': mode == 'rtsps' ? 'rtsps' : 'jpeg'} : {};

  @override
  String get cameraPassword => 'testcode';
}

class _Studio extends StudioController {
  final printerDouble = _OfflinePrinter();
  @override
  PrinterController get network => printerDouble;
}

void main() {
  late _Studio studio;
  late _OfflinePrinter printer;
  late List<Map<String, Object?>> sent;
  late Directory files;
  setUp(() {
    files = Directory.systemTemp.createTempSync('lan-print-test-');
    final package = File('${files.path}/test.3mf')
      ..writeAsStringSync('test package');
    final gcode = File('${files.path}/part.gcode')..writeAsStringSync('G28\n');
    studio = _Studio()
      ..printPackage = package.path
      ..output = gcode.path;
    printer = studio.printerDouble..model = studio.printer.label;
    sent = printer.recorder.requests;
    printer.state = {
      'connection': 'connected',
      'telemetry': {
        'print': {'gcode_state': 'IDLE', 'mc_percent': 32},
      },
    };
  });
  tearDown(() {
    studio.dispose();
    files.deleteSync(recursive: true);
  });

  Future<void> mount(WidgetTester t, {bool camera = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(900, camera ? 950 : 2900);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: camera
              ? CameraPanel(printer: printer)
              : DevicePanel(studio: studio),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    // The print paths stream files through dart:io. Other controls use the
    // test binding's normal virtual clock.
    final readsPrintFile = label == 'Upload .gcode' || label == 'Upload';
    if (!readsPrintFile) {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
      return;
    }
    final target = label == 'Upload .gcode'
        ? find.byKey(const Key('bambu-upload-gcode'))
        : find.byKey(const Key('bambu-confirm-gcode-upload'));
    await t.ensureVisible(target);
    await t.runAsync(() => t.tap(target));
    final awaitsDialog =
        label == 'Upload .gcode' && printer.model == studio.printer.label;
    for (var attempt = 0; attempt < 100; attempt++) {
      await t.pump(const Duration(milliseconds: 50));
      if ((!awaitsDialog || find.byType(AlertDialog).evaluate().isNotEmpty) &&
          !studio.busy &&
          !printer.busy) {
        await t.pump(const Duration(milliseconds: 250));
        return;
      }
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    fail('Timed out waiting for $label');
  }

  testWidgets('a mismatched printer blocks upload', (t) async {
    printer.model = 'another printer';
    await mount(t);
    await tap(t, 'Upload .gcode');
    expect(
      find.text(
        'The print profile does not match the connected printer model.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('LAN sends raw G-code after confirmation without a start', (
    t,
  ) async {
    await mount(t);
    expect(find.text('Print plate'), findsNothing);
    await tap(t, 'Upload .gcode');
    await t.runAsync(() => t.tap(find.text('Back')));
    await t.pumpAndSettle();
    expect(sent, isEmpty);
    await tap(t, 'Upload .gcode');
    expect(find.text('Start print'), findsNothing);
    expect(find.text('Bed leveling'), findsNothing);
    await tap(t, 'Upload');
    expect(sent.single['operation'], 'upload');
    final stagedPath = sent.single['path'] as String;
    expect(stagedPath, endsWith('/job.gcode'));
    expect(File(stagedPath).existsSync(), isFalse);
    await tap(t, 'Load printer files');
    expect(find.text('cube.3mf'), findsOneWidget);
    expect(find.text('420 Bytes'), findsOneWidget);
  });

  testWidgets(
    'timelapse listing is read-only and sharing needs a separate tap',
    (t) async {
      await mount(t);
      final list = find.byKey(const Key('load-lan-timelapses'));
      await t.ensureVisible(list);
      await t.tap(list);
      await t.pumpAndSettle();
      expect(sent.single['operation'], 'timelapses');
      expect(find.text('plate.mp4'), findsOneWidget);
      expect(find.byTooltip('Save or share video'), findsOneWidget);
    },
  );

  test('Bambu LAN rejects automatic starts and package substitution', () async {
    final job = (await studio.preparePrintJob())!;
    expect(job.fileName, endsWith('.gcode'));
    expect((await studio.printToNetwork(job, start: true)).ok, isFalse);
    studio.output = studio.printPackage;
    expect(await studio.preparePrintJob(), isNull);
    expect((await studio.printToNetwork(job, start: false)).ok, isFalse);
    expect(sent, isEmpty);
  });

  test(
    'standalone LAN requires a .gcode file and explicit imported approval',
    () async {
      expect(
        await studio.prepareStandaloneGcode(XFile(studio.printPackage!)),
        isNull,
      );
      final file = XFile(studio.output!);
      final job = (await studio.prepareStandaloneGcode(file))!;
      expect(job.isBambuLan, isTrue);
      expect(job.requiresCompatibilityApproval, isTrue);
      expect(job.fileName, 'part.gcode');
      expect((await studio.printToNetwork(job, start: false)).ok, isFalse);
      printer.destination = (host: '192.0.2.1', serial: 'TEST', session: 2);
      expect(
        (await studio.printToNetwork(
          job,
          start: false,
          acceptImported: true,
        )).ok,
        isFalse,
      );
      expect(sent, isEmpty);
    },
  );

  test('a renamed binary container cannot reach LAN confirmation', () async {
    final fake = File(studio.output!)..writeAsBytesSync([80, 75, 3, 4, 0, 0]);
    expect(await studio.prepareStandaloneGcode(XFile(fake.path)), isNull);
    expect(await studio.preparePrintJob(), isNull);
    expect(sent, isEmpty);
  });

  testWidgets('signed-only control leaves local monitoring available', (
    t,
  ) async {
    printer.state['telemetry']['print']['fun'] = '001A3000000';
    printer.state['telemetry']['print']['ams'] = {'tray_now': 254};
    await mount(t);
    expect(find.textContaining('requires signed commands'), findsOneWidget);
    expect(find.text('Light on'), findsNothing);
    expect(find.text('External spool'), findsOneWidget);
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Refresh status'), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('a changed LAN session needs a new upload approval', (t) async {
    await mount(t);
    await tap(t, 'Upload .gcode');
    printer.destination = (host: '192.0.2.1', serial: 'TEST', session: 2);
    await tap(t, 'Upload');
    expect(sent, isEmpty);
    expect(find.textContaining('Review the job again'), findsOneWidget);
  });

  testWidgets(
    'LAN details use live values without exposing private report fields',
    (t) async {
      printer.state['telemetry'] = <String, dynamic>{
        'print': <String, dynamic>{
          'gcode_state': 'RUNNING',
          'layer_num': 7,
          'total_layer_num': 100,
          'wifi_signal': '-45dBm',
          'subtask_name': 'calibration.gcode',
          'sdcard': true,
          'chamber_temper': 5,
          'spd_mag': 100,
          'ipcam': {'rtsp_url': 'private-url'},
          'hms': [
            {'attr': 0x05000500, 'code': 0x10007},
            {'attr': null},
            42,
          ],
        },
        'info': {
          'module': [
            {'name': 'ota', 'sw_ver': '1.2.3', 'sn': 'private-sn'},
          ],
        },
      };
      await mount(t);
      expect(find.text('7 / 100'), findsOneWidget);
      expect(find.text('HMS 0500_0500_0001_0007'), findsOneWidget);
      expect(find.text('ota · 1.2.3'), findsOneWidget);
      expect(find.text('-45dBm'), findsOneWidget);
      expect(find.text('5 °C'), findsNothing);
      expect(find.textContaining('private-'), findsNothing);
      await t.ensureVisible(find.byKey(const Key('lan-refresh-status')));
      await tap(t, 'Refresh status');
      expect(sent.map((r) => r['operation']), ['refresh_status', 'poll']);
    },
  );

  testWidgets('resume is immediate and stopping a job requires confirmation', (
    t,
  ) async {
    printer.state['telemetry']['print']['gcode_state'] = 'PAUSE';
    await mount(t);
    expect(find.text('32 %'), findsOneWidget);
    await tap(t, 'Resume');
    await tap(t, 'Cancel print');
    await tap(t, 'Back');
    expect(sent.single['command'], 'resume');
    await tap(t, 'Cancel print');
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel print'),
      ),
    );
    await t.pumpAndSettle();
    expect(sent.map((r) => r['command']), ['resume', 'stop']);
  });

  testWidgets('reject invalid heater values and require calibration choices', (
    t,
  ) async {
    await mount(t);
    for (final (label, target, limit) in [
      ('Nozzle', 'nozzle', 350),
      ('Bed', 'bed', 120),
    ]) {
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '$label (°C)',
      );
      await t.enterText(field, '${limit + 1}');
      await tap(t, 'Set $target');
      expect(
        find.text('Choose a temperature within the heater’s limits.'),
        findsOneWidget,
      );
      await t.pump(const Duration(seconds: 5));
      await t.pumpAndSettle();
    }
    expect(sent, isEmpty);
    await tap(t, 'Calibrate printer');
    await tap(t, 'Bed leveling');
    await tap(t, 'Vibration compensation');
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Start calibration'),
          )
          .onPressed,
      isNull,
    );
    await tap(t, 'Motor noise calibration');
    await tap(t, 'Start calibration');
    expect(sent.single, {
      'operation': 'control',
      'action': 'calibration',
      'option': 8,
    });
  });

  testWidgets(
    'recording and timelapse controls work independently of full screen',
    (t) async {
      await mount(t, camera: true);
      await tap(t, 'Recording on the printer');
      await tap(t, 'Enable Recording');
      await tap(t, 'Timelapse on the printer');
      await tap(t, 'Disable Timelapse');
      expect(sent, [
        {'operation': 'control', 'action': 'cameraRecord', 'enabled': true},
        {'operation': 'control', 'action': 'cameraTimelapse', 'enabled': false},
      ]);
      await t.tap(find.byTooltip('Full screen'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Exit full screen'));
      await t.pumpAndSettle();
      expect(find.byTooltip('Full screen'), findsOneWidget);
    },
  );

  testWidgets(
    'camera streams stop on backgrounding and expose frame statistics',
    (t) async {
      final messenger = t.binding.defaultBinaryMessenger;
      const jpeg = [0xff, 0xd8, 0x11, 0xff, 0xd9];
      final header = ByteData(16)..setUint32(0, jpeg.length, Endian.little);
      var frames = 0;
      var stopped = 0;
      var offline = false;
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method != 'create') return null;
        final args = call.arguments as Map;
        expect(args['viewType'], 'plate_studio/camera');
        final params = const StandardMessageCodec().decodeMessage(
          ByteData.sublistView(args['params'] as Uint8List),
        );
        expect(params, {'mode': 'jpeg', 'language': 'en'});
        messenger.setMockMethodCallHandler(
          MethodChannel('plate_studio/camera/${args["id"]}'),
          (call) async {
            if (call.method == 'stop') {
              stopped++;
              return null;
            }
            if (call.method == 'frame') {
              expect(call.arguments, jpeg);
              frames++;
              return true;
            }
            expect(call.method, 'diagnostics');
            if (offline) throw PlatformException(code: 'offline');
            return {'width': 640, 'height': 360, 'framesAccepted': frames};
          },
        );
        return 1;
      });
      await mount(t, camera: true);
      await tap(t, 'Automatic');
      await tap(t, 'MJPEG');
      await tap(t, 'Start live view');
      expect(printer.recorder.cameraPorts, [6000]);
      final socket = printer.recorder.cameraSocket;
      expect(socket.outgoing.toBytes().sublist(48, 56), 'testcode'.codeUnits);
      final packet = [...header.buffer.asUint8List(), ...jpeg];
      socket.incoming.add(
        Uint8List.fromList([for (var i = 0; i < 31; i++) ...packet]),
      );
      await t.pumpAndSettle();
      await tap(t, 'Connection information');
      expect(find.text('640 × 360 · 31 frames received'), findsOneWidget);
      offline = true;
      await tap(t, 'Connection information');
      expect(find.text('Camera is unreachable.'), findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(stopped, 1);
      expect(socket.destroyed, isTrue);
      expect(printer.recorder.cameraPorts, [6000]);
      expect(find.text('Start live view'), findsOneWidget);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
