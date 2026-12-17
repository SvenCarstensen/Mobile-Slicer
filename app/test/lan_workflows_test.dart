import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/device_panel.dart';
import 'package:plate_studio/features/device/camera_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/workspace_engine.dart';

class _Recorder extends WorkspaceEngine {
  final requests = <Map<String, Object?>>[];
  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    requests.add(request);
    return switch (request['operation']) {
      'upload' => {'remote': 'remote.3mf'},
      'files' => {
        'files': [
          {'name': 'cube.3mf', 'size': 420},
        ],
      },
      'print' || 'command' || 'control' => {},
      _ => throw StateError('Unexpected operation: $request'),
    };
  }
}

class _OfflinePrinter extends PrinterController {
  final recorder = _Recorder();
  LanPrintDestination destination = (host: '192.0.2.1', serial: 'TEST', session: 1);
  @override
  LanPrintDestination? get printDestination => connected ? destination : null;
  @override
  WorkspaceEngine get api => recorder;
  @override
  Map<String, String> cameraParameters(String mode) => {'mode': mode};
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
    final package = File('${files.path}/test.3mf')..writeAsStringSync('test package');
    studio = _Studio()..printPackage = package.path;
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
    final readsPrintFile = label == 'Print plate' || label == 'Upload only' ||
        label == 'Start print' || label == 'Upload';
    if (!readsPrintFile) {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
      return;
    }
    await t.runAsync(() => t.tap(find.text(label).last));
    final awaitsDialog = (label == 'Print plate' || label == 'Upload only') &&
        printer.model == studio.printer.label;
    for (var attempt = 0; attempt < 100; attempt++) {
      await t.pump(const Duration(milliseconds: 50));
      if ((!awaitsDialog || find.byType(AlertDialog).evaluate().isNotEmpty) &&
          !studio.busy && !printer.busy) {
        await t.pump(const Duration(milliseconds: 250));
        return;
      }
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    }
    fail('Timed out waiting for $label');
  }

  testWidgets('a mismatched printer blocks upload and print', (t) async {
    printer.model = 'another printer';
    await mount(t);
    await tap(t, 'Print plate');
    expect(
      find.text(
        'The print profile does not match the connected printer model.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('upload needs confirmation and does not start a job', (t) async {
    await mount(t);
    await tap(t, 'Upload only');
    await tap(t, 'Back');
    expect(sent, isEmpty);
    await tap(t, 'Upload only');
    expect(find.text('Bed leveling'), findsNothing);
    await tap(t, 'Upload');
    expect(sent.single['operation'], 'upload');
    final stagedPath = sent.single['path'] as String;
    expect(stagedPath, endsWith('/job.gcode.3mf'));
    expect(File(stagedPath).existsSync(), isFalse);
    await tap(t, 'Load printer files');
    expect(find.text('cube.3mf'), findsOneWidget);
    expect(find.text('420 Bytes'), findsOneWidget);
  });

  testWidgets('print forwards the selected leveling option and remote file', (
    t,
  ) async {
    await mount(t);
    await tap(t, 'Print plate');
    await tap(t, 'Bed leveling');
    expect(sent, isEmpty);
    await tap(t, 'Start print');
    expect(sent.map((r) => r['operation']), ['upload', 'print']);
    expect(sent.last['remote'], 'remote.3mf');
    expect(sent.last['bedLeveling'], isFalse);
    expect(sent.last['useAms'], isFalse);
  });

  testWidgets('a changed LAN session needs a new print approval', (t) async {
    await mount(t);
    await tap(t, 'Print plate');
    printer.destination = (host: '192.0.2.1', serial: 'TEST', session: 2);
    await tap(t, 'Start print');
    expect(sent, isEmpty);
    expect(find.textContaining('Review the job again'), findsOneWidget);
  });

  testWidgets('multiple filaments require mapped trays before starting', (
    t,
  ) async {
    studio.baseProfile = {
      'filament_settings_id': ['PLA', 'PETG'],
    };
    await mount(t);
    await tap(t, 'Print plate');
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Start print'),
          )
          .onPressed,
      isNull,
    );
    await tap(t, 'Back');
    expect(sent, isEmpty);
  });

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
      expect(find.text('Invalid target temperature.'), findsOneWidget);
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
        expect(params, {'mode': 'mjpeg', 'language': 'en'});
        messenger.setMockMethodCallHandler(
          MethodChannel('plate_studio/camera/${args["id"]}'),
          (call) async {
            if (call.method == 'stop') {
              stopped++;
              return null;
            }
            expect(call.method, 'diagnostics');
            if (offline) throw PlatformException(code: 'offline');
            return {'width': 640, 'height': 360, 'framesAccepted': 31};
          },
        );
        return 1;
      });
      await mount(t, camera: true);
      await tap(t, 'Automatic');
      await tap(t, 'MJPEG');
      await tap(t, 'Start live view');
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
      expect(find.text('Start live view'), findsOneWidget);
    },
    variant: TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );
}
