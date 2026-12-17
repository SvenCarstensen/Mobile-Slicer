import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/device/device_panel.dart';
import 'package:plate_studio/features/device/print_host_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/platform/device_web_view.dart';
import 'package:plate_studio/services/bambu/lan.dart';
import 'package:plate_studio/services/print_host_client.dart';
import 'package:plate_studio/services/printer_connection_store.dart';
import 'package:plate_studio/services/workspace_engine.dart';

class _MemoryConnectionStore extends PrinterConnectionStore {
  Map<String, PrinterConnectionConfig> stored = const {};
  _MemoryConnectionStore([Map<String, PrinterConnectionConfig>? initial])
    : super(File('/nonexistent/printer-connections.json')) {
    if (initial != null) stored = initial;
  }

  @override
  Future<Map<String, PrinterConnectionConfig>> read() async => stored;

  @override
  Future<void> write(Map<String, PrinterConnectionConfig> connections) async {
    stored = Map.of(connections);
  }
}

class _FakePrintHostClient extends PrintHostClient {
  final Map<PrintHostType, PrintHostSnapshot> snapshots;
  final List<(PrintHostType, String, String?)> commands = [];
  final List<(PrintHostType, String, bool)> uploads = [];

  _FakePrintHostClient(this.snapshots);

  @override
  Future<PrintHostSnapshot> fetchStatus(PrinterConnectionConfig config) async {
    return snapshots[config.hostType] ??
        PrintHostSnapshot(
          hostType: config.hostType,
          reachable: true,
          statusLabel: 'Online',
          statusDetail: '${config.hostType.label} responded.',
        );
  }

  @override
  Future<PrintHostActionResult> sendCommand(
    PrinterConnectionConfig config,
    String action, {
    String? gcode,
    String? filename,
    String? jobId,
  }) async {
    commands.add((config.hostType, action, gcode ?? filename ?? jobId));
    return PrintHostActionResult(true, 'Executed $action');
  }

  @override
  Future<PrintHostActionResult> uploadGcode(
    PrinterConnectionConfig config,
    String filePath,
    String fileName, {
    bool startPrint = false,
  }) async {
    uploads.add((config.hostType, fileName, startPrint));
    return PrintHostActionResult(true, 'Uploaded $fileName');
  }
}

class _PassthroughHttpOverrides extends HttpOverrides {}

class _RecordingBambuLan extends BambuLan {
  final uploads = <(String, String, String)>[];

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    switch (request['operation']) {
      case 'connect':
      case 'cancel':
      case 'disconnect':
        return {};
      case 'poll':
        return {'connection': 'connected'};
      case 'upload':
        final artifact = File(request['path'] as String);
        uploads.add((
          request['name'] as String,
          artifact.uri.pathSegments.last,
          await artifact.readAsString(),
        ));
        return {};
      default:
        throw StateError(
          'Unexpected Bambu LAN operation: ${request['operation']}',
        );
    }
  }
}

class _LanPrinter extends PrinterController {
  final _api = _RecordingBambuLan();

  @override
  _RecordingBambuLan get api => _api;
}

class _LanStudio extends StudioController {
  final _network = _LanPrinter();

  @override
  _LanPrinter get network => _network;
}

class _PreviewEngine extends WorkspaceEngine {
  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    expect(request['operation'], 'preview');
    await File(request['output'] as String)
        .writeAsString('{"layers":[],"seconds":0,"segments":0}');
    return {};
  }
}

Future<void> _tapPrintAction(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.runAsync(() => tester.tap(button));
}

Future<void> _waitForPrintAction(
  WidgetTester tester,
  bool Function() ready,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 250));
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail('Timed out waiting for the print action');
}

PrinterProfile get _httpPrinter =>
    PrinterProfile.values.firstWhere((printer) => !printer.isBambu);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Bambu rejects HTTP and uploads approved plain G-code over LAN',
    () async {
      final studio = _LanStudio();
      final files = Directory.systemTemp.createTempSync('bambu-upload-test-');
      addTearDown(studio.dispose);
      addTearDown(() => files.deleteSync(recursive: true));
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(pathProvider, (_) async => files.path);
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

      final selected = File('${files.path}/fixture.gcode')
        ..writeAsStringSync('; original');
      studio
        ..output = selected.path
        ..printerConnections = {
          studio.printer.id: const PrinterConnectionConfig(
            hostType: PrintHostType.octoprint,
            host: 'https://printer.example',
          ),
        };
      expect(studio.activePrinterConnection, isNull);
      expect(await studio.preparePrintJob(), isNull);

      await studio.network.connect(
        host: '192.0.2.1',
        serial: 'TESTPRINTER',
        code: 'fixturecode',
        printer: 'Bambu Lab A1',
      );
      final file = XFile(selected.path);
      expect(
        await studio.prepareStandaloneGcode(
          XFile('${files.path}/fixture.gcode.3mf'),
        ),
        isNull,
      );
      final stale = (await studio.prepareStandaloneGcode(file))!;
      expect(stale.printerPreset, 'Bambu Lab A1');
      expect(stale.fileName, 'fixture.gcode');
      expect(stale.destination, contains('192.0.2.1 · TESTPRINTER'));
      expect((await studio.printToNetwork(stale, start: false)).ok, isFalse);
      selected.writeAsStringSync('; approved bytes');
      expect(
        (await studio.printToNetwork(
          stale,
          start: false,
          acceptImported: true,
        )).ok,
        isFalse,
      );
      final approved = (await studio.prepareStandaloneGcode(file))!;
      expect(
        (await studio.printToNetwork(approved, acceptImported: true)).ok,
        isFalse,
      );
      expect(studio.network.api.uploads, isEmpty);
      expect(
        (await studio.printToNetwork(
          approved,
          start: false,
          acceptImported: true,
        )).ok,
        isTrue,
      );
      expect(studio.network.api.uploads, [
        ('fixture.gcode', 'job.gcode', '; approved bytes'),
      ]);
    },
  );

  testWidgets(
    'Bambu Device confirms a G-code upload with no print start action',
    (tester) async {
      tester.view.physicalSize = const Size(1024, 1950);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final studio = _LanStudio();
      final files = Directory.systemTemp.createTempSync('bambu-device-test-');
      addTearDown(studio.dispose);
      addTearDown(() => files.deleteSync(recursive: true));
      studio
        ..projectName = 'Calibration plate'
        ..output = (File(
          '${files.path}/fixture.gcode',
        )..writeAsStringSync('; fixture')).path;
      await studio.network.connect(
        host: '192.0.2.1',
        serial: 'TESTPRINTER',
        code: 'fixturecode',
        printer: studio.printer.label,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: DevicePanel(studio: studio)),
        ),
      );
      expect(find.text('Start live view'), findsOneWidget);
      expect(find.text('AMS'), findsOneWidget);
      expect(find.text('Print plate'), findsNothing);
      expect(find.text('Load printer files'), findsOneWidget);
      await _tapPrintAction(
        tester,
        find.byKey(const Key('bambu-upload-gcode')),
      );
      final confirm = find.byKey(const Key('bambu-confirm-gcode-upload'));
      await _waitForPrintAction(tester, () => confirm.evaluate().isNotEmpty);
      expect(find.text('File: Calibration plate.gcode'), findsOneWidget);
      expect(
        find.text('The file will be saved without starting a print.'),
        findsOneWidget,
      );
      expect(find.text('Start print'), findsNothing);
      expect(studio.network.api.uploads, isEmpty);
      await _tapPrintAction(tester, confirm);
      await _waitForPrintAction(
        tester,
        () => studio.network.api.uploads.isNotEmpty && !studio.busy,
      );
      expect(studio.network.api.uploads, [
        ('Calibration plate.gcode', 'job.gcode', '; fixture'),
      ]);
      await studio.network.disconnect();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  group('Print host actions', () {
    late _FakePrintHostClient client;
    late StudioController studio;
    late Directory files;
    var edits = 0;

    setUp(() {
      edits = 0;
      client = _FakePrintHostClient({});
      files = Directory.systemTemp.createTempSync('host-print-test-');
      final output = File('${files.path}/cube.gcode')..writeAsStringSync('; test job');
      studio = StudioController(hostClient: client)
        ..printer = _httpPrinter
        ..output = output.path;
    });
    tearDown(() {
      studio.dispose();
      files.deleteSync(recursive: true);
    });

    Future<void> mount(WidgetTester t, PrintHostSnapshot snapshot) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1024, 2150);
      addTearDown(t.view.reset);
      client.snapshots[snapshot.hostType] = snapshot;
      final config = PrinterConnectionConfig(
        hostType: snapshot.hostType,
        host: 'http://127.0.0.1:8080',
        approvedHttpOrigin: 'http://127.0.0.1:8080',
      );
      studio.printerConnections = {studio.printer.id: config};
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrintHostPanel(
              studio: studio,
              config: config,
              onOpenWifiSettings: () => edits++,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> tap(WidgetTester t, Finder button) async {
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pumpAndSettle();
    }

    test('print approval validates file contents, destination and single use', () async {
      const config = PrinterConnectionConfig(
        hostType: PrintHostType.octoprint,
        host: 'https://printer.example',
      );
      studio.printerConnections = {studio.printer.id: config};
      final output = File(studio.output!);
      final changedFile = (await studio.preparePrintJob())!;
      await output.writeAsString('; another job');
      expect((await studio.printToNetwork(changedFile)).ok, isFalse);
      expect(client.uploads, isEmpty);

      final changedDestination = (await studio.preparePrintJob())!;
      studio.printerConnections = {
        studio.printer.id: config.copyWith(host: 'https://other.example'),
      };
      expect((await studio.printToNetwork(changedDestination)).ok, isFalse);
      expect(client.uploads, isEmpty);

      final confirmed = (await studio.preparePrintJob())!;
      expect((await studio.printToNetwork(confirmed)).ok, isTrue);
      expect((await studio.printToNetwork(confirmed)).ok, isFalse);
      expect(client.uploads, hasLength(1));
      expect(files.listSync().whereType<Directory>(), isEmpty);
    });

    test('imported G-code needs explicit printer compatibility approval', () async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(pathProvider, (_) async => files.path);
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
      final importedStudio = StudioController(
        hostClient: client,
        workspaceEngine: _PreviewEngine(),
      )..printer = _httpPrinter;
      addTearDown(importedStudio.dispose);
      importedStudio.printerConnections = {
        importedStudio.printer.id: const PrinterConnectionConfig(
          hostType: PrintHostType.octoprint,
          host: 'https://printer.example',
        ),
      };
      final source = File('${files.path}/external.gcode')
        ..writeAsStringSync('; external fixture job');
      await importedStudio.importGcodeFile(XFile(source.path));
      expect(importedStudio.error, isNull);
      expect(client.uploads, isEmpty);
      final job = (await importedStudio.preparePrintJob())!;
      expect(job.fileName, 'external.gcode');
      expect(job.imported, isTrue);
      expect((await importedStudio.printToNetwork(job)).ok, isFalse);
      expect(client.uploads, isEmpty);
      final result = await importedStudio.printToNetwork(job, acceptImported: true);
      expect(result.ok, isTrue);
      expect(client.uploads, [(PrintHostType.octoprint, 'external.gcode', true)]);
    });

    testWidgets('a paused PrusaLink job can resume or be cancelled by ID', (
      t,
    ) async {
      const type = PrintHostType.prusaLink;
      await mount(
        t,
        PrintHostSnapshot(
          hostType: type,
          reachable: true,
          statusLabel: 'Paused',
          printState: 'paused',
          jobId: '17',
        ),
      );
      expect(
        t
            .widget<FilledButton>(find.byKey(const Key('host-upload-print')))
            .onPressed,
        isNull,
      );
      await tap(t, find.byKey(const Key('host-action-resume')));
      await tap(t, find.byKey(const Key('host-action-cancel')));
      await tap(t, find.text('Cancel'));
      expect(client.commands, [(type, 'resume', '17')]);
      await tap(t, find.byKey(const Key('host-action-cancel')));
      await tap(t, find.text('Confirm'));
      expect(client.commands.last, (type, 'cancel', '17'));
      expect(find.byKey(const Key('host-gcode-input')), findsNothing);
    });

    testWidgets(
      'OctoPrint distinguishes file upload, upload and print, and stored file start',
      (t) async {
        const type = PrintHostType.octoprint;
        await mount(
          t,
          PrintHostSnapshot(
            hostType: type,
            reachable: true,
            statusLabel: 'Ready',
            files: const [PrintHostFile(name: 'saved.gcode', sizeBytes: 2560)],
          ),
        );
        await tap(t, find.byKey(const Key('host-upload-only')));
        final uploadAndPrint = find.byKey(const Key('host-upload-print'));
        final start = find.byKey(const Key('print-confirm-start'));
        await _tapPrintAction(t, uploadAndPrint);
        await _waitForPrintAction(t, () => start.evaluate().isNotEmpty);
        expect(client.uploads, [(type, '${studio.projectName}.gcode', false)]);
        await tap(t, find.text('Cancel'));
        expect(client.uploads, hasLength(1));
        await _waitForPrintAction(t, () =>
            t.widget<FilledButton>(uploadAndPrint).onPressed != null);
        await _tapPrintAction(t, uploadAndPrint);
        await _waitForPrintAction(t, () => start.evaluate().isNotEmpty);
        await _tapPrintAction(t, start);
        await _waitForPrintAction(t, () => client.uploads.length == 2 && !studio.busy);
        expect(client.uploads, [
          (type, '${studio.projectName}.gcode', false),
          (type, '${studio.projectName}.gcode', true),
        ]);
        await tap(t, find.text('Print'));
        expect(client.commands, isEmpty);
        await tap(t, find.text('Confirm'));
        expect(client.commands, [(type, 'start_file', 'saved.gcode')]);
      },
    );

    testWidgets('changed metadata blocks the approved stored print', (t) async {
      const type = PrintHostType.octoprint;
      await mount(t, PrintHostSnapshot(
        hostType: type,
        reachable: true,
        statusLabel: 'Ready',
        files: [PrintHostFile(name: 'stored.gcode', sizeBytes: 100)],
      ));
      await tap(t, find.text('Print'));
      client.snapshots[type] = PrintHostSnapshot(
        hostType: type,
        reachable: true,
        statusLabel: 'Ready',
        files: [PrintHostFile(name: 'stored.gcode', sizeBytes: 120)],
      );
      await tap(t, find.text('Confirm'));
      expect(client.commands, isEmpty);
      expect(find.textContaining('stored file changed'), findsOneWidget);
    });

    testWidgets('Duet console trims commands and clears the input on send', (
      t,
    ) async {
      const type = PrintHostType.duet;
      await mount(
        t,
        PrintHostSnapshot(hostType: type, reachable: true, statusLabel: 'Idle'),
      );
      final input = find.byKey(const Key('host-gcode-input'));
      final send = find.byKey(const Key('host-gcode-send'));
      await t.enterText(input, '   ');
      await tap(t, send);
      expect(client.commands, isEmpty);
      await t.enterText(input, '  M105 ');
      await tap(t, send);
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      await t.enterText(input, 'M115');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pumpAndSettle();
      expect(client.commands, [
        (type, 'gcode', 'M105'),
        (type, 'gcode', 'M115'),
      ]);
    });

    testWidgets(
      'offline printer settings and retry restore access to uploads',
      (t) async {
        const type = PrintHostType.moonraker;
        await mount(
          t,
          PrintHostSnapshot(
            hostType: type,
            reachable: false,
            statusLabel: 'Offline',
            statusDetail: 'No response',
          ),
        );
        await tap(t, find.text('Edit connection'));
        expect(edits, 1);
        expect(client.commands, isEmpty);
        client.snapshots[type] = PrintHostSnapshot(
          hostType: type,
          reachable: true,
          statusLabel: 'Ready',
        );
        await tap(t, find.text('Retry'));
        expect(find.text('Retry'), findsNothing);
        expect(
          t
              .widget<FilledButton>(find.byKey(const Key('host-upload-print')))
              .onPressed,
          isNotNull,
        );
      },
    );
  });

  group('PrintHostClient HTTP protocol parsing', () {
    test(
      'parses live Moonraker / Klipper telemetry, commands, and G-code upload',
      () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      final requests = <String>[];
      String? lastApiKey;
      String? uploadBody;

      server.listen((req) async {
        requests.add('${req.method} ${req.uri}');
        lastApiKey = req.headers.value('x-api-key');
        if (req.uri.path == '/server/info') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'result': {
                  'klippy_connected': true,
                  'klippy_state': 'ready',
                  'moonraker_version': 'v0.8.0-321',
                  'components': ['octoprint_compat', 'timelapse', 'webcam'],
                },
              }),
            );
        } else if (req.uri.path == '/printer/info') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'result': {
                  'state': 'ready',
                  'state_message': 'Printer is ready',
                  'hostname': 'voron24',
                  'software_version': 'v0.12.0-145',
                  'cpu_info': '4 core ARMv8',
                },
              }),
            );
        } else if (req.uri.path == '/printer/objects/query') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'result': {
                  'status': {
                    'extruder': {'temperature': 210.4, 'target': 210.0},
                    'heater_bed': {'temperature': 60.1, 'target': 60.0},
                    'print_stats': {
                      'state': 'printing',
                      'filename': 'benchy.gcode',
                      'print_duration': 1200.0,
                      'info': {'current_layer': 18, 'total_layer': 120},
                    },
                    'virtual_sdcard': {'progress': 0.425},
                    'fan': {'speed': 0.8},
                    'gcode_move': {
                      'speed_factor': 1.0,
                      'extrude_factor': 0.98,
                    },
                  },
                },
              }),
            );
        } else if (req.uri.path == '/server/files/list') {
          req.response
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'result': [
                  {'path': 'benchy.gcode', 'size': 2048000, 'modified': 1700000000.0},
                ],
              }),
            );
        } else if (req.uri.path == '/server/files/upload') {
          uploadBody = await utf8.decoder.bind(req).join();
          req.response
            ..statusCode = 201
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'item': {'path': 'plate.gcode'}}));
        } else {
          req.response
            ..headers.contentType = ContentType.json
            ..write(jsonEncode({'result': 'ok'}));
        }
        await req.response.close();
      });

      final config = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: 'http://127.0.0.1:${server.port}',
        approvedHttpOrigin: 'http://127.0.0.1:${server.port}',
        apiKey: 'secret-klipper-key',
      );
      const client = PrintHostClient();

      final snap = await client.fetchStatus(config);
      expect(snap.reachable, isTrue);
      expect(snap.statusLabel, 'Printing');
      expect(snap.firmwareName, 'Klipper');
      expect(snap.firmwareVersion, 'v0.12.0-145');
      expect(snap.serverVersion, 'v0.8.0-321');
      expect(snap.hostname, 'voron24');
      expect(snap.klippyState, 'ready');
      expect(snap.nozzleTemp, closeTo(210.4, 0.01));
      expect(snap.nozzleTarget, closeTo(210.0, 0.01));
      expect(snap.bedTemp, closeTo(60.1, 0.01));
      expect(snap.bedTarget, closeTo(60.0, 0.01));
      expect(snap.progressPercent, closeTo(42.5, 0.01));
      expect(snap.fanPercent, closeTo(80.0, 0.01));
      expect(snap.currentLayer, 18);
      expect(snap.totalLayers, 120);
      expect(snap.jobName, 'benchy.gcode');
      expect(snap.files.single.name, 'benchy.gcode');
      expect(lastApiKey, 'secret-klipper-key');

      final pauseRes = await client.sendCommand(config, 'pause');
      expect(pauseRes.ok, isTrue);
      expect(requests, contains('POST /printer/print/pause'));

      final gcodeRes = await client.sendCommand(
        config,
        'gcode',
        gcode: 'G28',
      );
      expect(gcodeRes.ok, isTrue);
      expect(requests, contains('POST /printer/gcode/script?script=G28'));

      final tmpDir = await Directory.systemTemp.createTemp('orca_klipper_test_');
      addTearDown(() => tmpDir.delete(recursive: true));
      final gcodeFile = File('${tmpDir.path}/plate.gcode');
      await gcodeFile.writeAsString('; test gcode\nG28\n');

      final upRes = await client.uploadGcode(
        config,
        gcodeFile.path,
        'plate.gcode',
        startPrint: true,
      );
      expect(upRes.ok, isTrue);
      expect(uploadBody, contains('filename="plate.gcode"'));
      expect(uploadBody, contains('name="print"\r\n\r\ntrue'));
    }, _PassthroughHttpOverrides()));

    test(
      'parses OctoPrint, PrusaLink, and Duet live responses',
      () => HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        req.response.headers.contentType = ContentType.json;
        switch (req.uri.path) {
          case '/api/version':
            req.response.write(
              jsonEncode({
                'api': '0.1',
                'server': '1.9.3',
                'text': 'OctoPrint 1.9.3',
                'hostname': 'prusa-mk4',
              }),
            );
          case '/api/printer':
            req.response.write(
              jsonEncode({
                'state': {'text': 'Printing'},
                'temperature': {
                  'tool0': {'actual': 215.0, 'target': 215.0},
                  'bed': {'actual': 60.0, 'target': 60.0},
                },
              }),
            );
          case '/api/job':
            req.response.write(
              jsonEncode({
                'job': {
                  'file': {'name': 'gear.gcode'},
                },
                'progress': {
                  'completion': 55.2,
                  'printTime': 600,
                  'printTimeLeft': 480,
                },
                'state': 'Printing',
              }),
            );
          case '/api/files/local':
            req.response.write(jsonEncode({'files': []}));
          case '/api/v1/status':
            req.response.write(
              jsonEncode({
                'printer': {
                  'state': 'PRINTING',
                  'temp_nozzle': 220.5,
                  'target_nozzle': 220.0,
                  'temp_bed': 65.0,
                  'target_bed': 65.0,
                  'speed': 100,
                  'flow': 100,
                },
                'job': {
                  'id': 42,
                  'progress': 31.0,
                  'time_printing': 300,
                  'time_remaining': 700,
                },
              }),
            );
          case '/api/v1/job/42/pause':
            req.response.statusCode = 204;
          case '/rr_status':
            req.response.write(
              jsonEncode({
                'status': 'P',
                'temps': {
                  'bed': {'current': 59.8, 'active': 60.0},
                  'current': [59.8, 205.2],
                  'tools': {
                    'active': [
                      [205.0],
                    ],
                  },
                },
                'fractionPrinted': 72.4,
                'currentLayer': 35,
                'printDuration': 900,
                'timesLeft': {'file': 340},
              }),
            );
          default:
            req.response.write(jsonEncode({'ok': true}));
        }
        await req.response.close();
      });

      const client = PrintHostClient();
      final url = 'http://127.0.0.1:${server.port}';

      final octo = await client.fetchStatus(
        PrinterConnectionConfig(hostType: PrintHostType.octoprint, host: url, approvedHttpOrigin: url),
      );
      expect(octo.reachable, isTrue);
      expect(octo.jobName, 'gear.gcode');
      expect(octo.progressPercent, closeTo(55.2, 0.01));
      expect(octo.nozzleTemp, closeTo(215.0, 0.01));

      final prusa = await client.fetchStatus(
        PrinterConnectionConfig(hostType: PrintHostType.prusaLink, host: url, approvedHttpOrigin: url),
      );
      expect(prusa.reachable, isTrue);
      expect(prusa.jobId, '42');
      expect(prusa.nozzleTemp, closeTo(220.5, 0.01));
      final prusaPause = await client.sendCommand(
        PrinterConnectionConfig(hostType: PrintHostType.prusaLink, host: url, approvedHttpOrigin: url),
        'pause',
        jobId: prusa.jobId,
      );
      expect(prusaPause.ok, isTrue);

      final duet = await client.fetchStatus(
        PrinterConnectionConfig(hostType: PrintHostType.duet, host: url, approvedHttpOrigin: url),
      );
      expect(duet.reachable, isTrue);
      expect(duet.statusLabel, 'Printing');
      expect(duet.nozzleTemp, closeTo(205.2, 0.01));
      expect(duet.bedTemp, closeTo(59.8, 0.01));
      expect(duet.currentLayer, 35);
    }, _PassthroughHttpOverrides()));
  });

  group('Connection-specific DevicePanel UI', () {
    for (final size in [const Size(1280, 800), const Size(600, 900)]) {
      testWidgets(
        'shows Klipper info page & embedded Web UI tab at ${size.width}x${size.height} without Bambu LAN UI',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);

          final fakeClient = _FakePrintHostClient({
            PrintHostType.moonraker: PrintHostSnapshot(
              hostType: PrintHostType.moonraker,
              reachable: true,
              statusLabel: 'Printing',
              firmwareName: 'Klipper',
              firmwareVersion: 'v0.12.0-145',
              serverVersion: 'v0.8.0-321',
              hostname: 'voron-24',
              klippyState: 'ready',
              nozzleTemp: 210.4,
              nozzleTarget: 210.0,
              bedTemp: 60.1,
              bedTarget: 60.0,
              fanPercent: 75.0,
              speedFactorPercent: 100.0,
              flowFactorPercent: 100.0,
              printState: 'printing',
              jobName: 'calibration_cube.gcode',
              progressPercent: 42.5,
              currentLayer: 18,
              totalLayers: 120,
              extraInfo: const {
                'Klippy state': 'ready',
                'Moonraker': 'v0.8.0-321',
              },
            ),
          });

          final store = _MemoryConnectionStore({
            _httpPrinter.id: const PrinterConnectionConfig(
              hostType: PrintHostType.moonraker,
              host: 'http://192.168.1.50:7125',
              approvedHttpOrigin: 'http://192.168.1.50:7125',
              approvedWebUiHttpOrigin: 'http://192.168.1.50',
              webUiUrl: 'http://192.168.1.50',
              apiKey: 'klipper-key',
            ),
          });

          final controller = StudioController(
            connectionStore: store,
            hostClient: fakeClient,
          );
          await tester.runAsync(controller.initialize);
          await tester.runAsync(() => controller.changePrinter(_httpPrinter));
          controller.setTab(2);

          await tester.pumpWidget(
            PlateStudioApp(controller: controller, showFirstRunWizard: false),
          );
          await tester.pumpAndSettle();

          // Klipper-specific header, metrics, controls, and details are shown.
          expect(find.text('Klipper · Moonraker'), findsOneWidget);
          expect(find.text('Klipper info'), findsOneWidget);
          expect(find.text('Mainsail / Fluidd'), findsOneWidget);
          expect(find.text('210.4 / 210 °C'), findsOneWidget);
          expect(find.text('60.1 / 60 °C'), findsOneWidget);
          expect(find.text('calibration_cube.gcode'), findsOneWidget);
          expect(find.text('Klipper controls'), findsOneWidget);
          expect(find.byKey(const Key('host-action-firmware-restart')), findsOneWidget);

          // Bambu Lab LAN sections must NOT appear for a Klipper printer.
          expect(
            find.text('Bambu Lab LAN connection · Mobile Slicer'),
            findsNothing,
          );
          expect(find.text('LAN access code'), findsNothing);

          // Pause button sends Klipper pause command via PrintHostClient.
          await tester.ensureVisible(find.byKey(const Key('host-action-pause')));
          await tester.tap(find.byKey(const Key('host-action-pause')));
          await tester.pumpAndSettle();
          expect(fakeClient.commands.first.$1, PrintHostType.moonraker);
          expect(fakeClient.commands.first.$2, 'pause');

          // Switch to embedded Mainsail / Fluidd Web UI tab.
          await tester.tap(find.text('Mainsail / Fluidd'));
          await tester.pumpAndSettle();
          expect(find.byType(DeviceWebView), findsOneWidget);
          expect(find.text('http://192.168.1.50'), findsWidgets);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'adapts Device page dynamically between PrusaLink, SimplyPrint Web UI, unconfigured non-Bambu, and Bambu LAN',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.reset);

        final fakeClient = _FakePrintHostClient({
          PrintHostType.prusaLink: PrintHostSnapshot(
            hostType: PrintHostType.prusaLink,
            reachable: true,
            statusLabel: 'IDLE',
            firmwareName: 'PrusaLink',
            firmwareVersion: '0.7.2',
            nozzleTemp: 24.5,
            nozzleTarget: 0.0,
            bedTemp: 23.0,
            bedTarget: 0.0,
            printState: 'standby',
          ),
        });

        final store = _MemoryConnectionStore();
        final controller = StudioController(
          connectionStore: store,
          hostClient: fakeClient,
        );
        await tester.runAsync(controller.initialize);
        controller.setTab(2);

        await tester.pumpWidget(
          PlateStudioApp(controller: controller, showFirstRunWizard: false),
        );
        await tester.pumpAndSettle();

        // 1. Default Bambu Lab P1S with no custom connection -> Bambu Lab LAN page.
        expect(
          find.text('Bambu Lab LAN connection · Mobile Slicer'),
          findsOneWidget,
        );

        // 2. Configure PrusaLink for a non-Bambu printer.
        await tester.runAsync(() => controller.changePrinter(_httpPrinter));
        await tester.runAsync(
          () => controller.savePrinterConnection(
            const PrinterConnectionConfig(
              hostType: PrintHostType.prusaLink,
              host: 'http://192.168.1.60',
              approvedHttpOrigin: 'http://192.168.1.60',
              authType: PrintHostAuthType.httpDigest,
              username: 'maker',
              password: 'pw',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('PrusaLink'), findsWidgets);
        expect(find.text('PrusaLink info'), findsOneWidget);
        expect(find.text('PrusaLink UI'), findsOneWidget);
        expect(find.text('24.5 / 0 °C'), findsOneWidget);
        expect(
          find.byKey(const Key('host-action-firmware-restart')),
          findsNothing,
        );
        expect(
          find.text('Bambu Lab LAN connection · Mobile Slicer'),
          findsNothing,
        );

        // 3. Switch to SimplyPrint with useWebUiInDeviceTab enabled -> opens Web UI by default.
        await tester.runAsync(
          () => controller.savePrinterConnection(
            const PrinterConnectionConfig(
              hostType: PrintHostType.simplyPrint,
              host: 'https://simplyprint.io/panel',
              useWebUiInDeviceTab: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(DeviceWebView), findsOneWidget);
        expect(find.text('SimplyPrint Panel'), findsWidgets);

        // 4. Switch to an unconfigured non-Bambu printer -> vendor-aware setup prompt.
        final nonBambu = PrinterProfile.values.firstWhere(
          (p) => !p.isBambu && p.id != _httpPrinter.id,
        );
        await tester.runAsync(() => controller.changePrinter(nonBambu));
        await tester.pumpAndSettle();
        expect(find.text('Connect this printer over Wi-Fi'), findsOneWidget);
        expect(
          find.byKey(const Key('device-unconfigured-setup-btn')),
          findsOneWidget,
        );
        expect(
          find.text('Bambu Lab LAN connection · Mobile Slicer'),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final size in [const Size(1280, 800), const Size(600, 900)]) {
      testWidgets(
        'shows Print button next to Export for network printers and uploads + starts print at ${size.width}x${size.height}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);

          final fakeClient = _FakePrintHostClient({});
          final store = _MemoryConnectionStore();
          final controller = StudioController(
            connectionStore: store,
            hostClient: fakeClient,
          );
          await tester.runAsync(controller.initialize);
          await tester.runAsync(() => controller.changePrinter(_httpPrinter));
          controller.setTab(3);
          await tester.pumpWidget(
            PlateStudioApp(controller: controller, showFirstRunWizard: false),
          );
          await tester.pumpAndSettle();

          // No network connection configured -> Export shown, Print hidden.
          expect(find.byKey(const Key('topbar-export-button')), findsOneWidget);
          expect(find.byKey(const Key('topbar-print-button')), findsNothing);

          // Configure Octo/Klipper -> Print appears next to Export (disabled until sliced).
          await tester.runAsync(
            () => controller.savePrinterConnection(
              const PrinterConnectionConfig(
                hostType: PrintHostType.octoprint,
                host: 'http://192.168.180.130',
                approvedHttpOrigin: 'http://192.168.180.130',
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('topbar-export-button')), findsOneWidget);
          expect(find.byKey(const Key('topbar-print-button')), findsOneWidget);
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const Key('topbar-print-button')),
                )
                .onPressed,
            isNull,
          );

          // Provide a sliced G-code file -> Print button becomes enabled.
          final files = Directory.systemTemp.createTempSync('top-print-test-');
          addTearDown(() => files.deleteSync(recursive: true));
          controller.output = (File('${files.path}/test_plate.gcode')
                ..writeAsStringSync('; test job'))
              .path;
          controller.projectName = 'Calibration_Cube';
          controller.notifyListeners();
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<FilledButton>(
                  find.byKey(const Key('topbar-print-button')),
                )
                .onPressed,
            isNotNull,
          );

          // Tap Print -> confirm dialog -> uploads with startPrint: true.
          await _tapPrintAction(tester, find.byKey(const Key('topbar-print-button')));
          final start = find.byKey(const Key('print-confirm-start'));
          await _waitForPrintAction(tester, () => start.evaluate().isNotEmpty);
          expect(find.byKey(const Key('print-confirm-dialog')), findsOneWidget);

          await _tapPrintAction(tester, start);
          await _waitForPrintAction(tester, () => fakeClient.uploads.isNotEmpty && !controller.busy);

          expect(fakeClient.uploads.length, 1);
          expect(fakeClient.uploads.single.$1, PrintHostType.octoprint);
          expect(fakeClient.uploads.single.$2, 'Calibration_Cube.gcode');
          expect(fakeClient.uploads.single.$3, isTrue);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}
