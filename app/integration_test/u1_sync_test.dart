import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/settings_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/printer_connection_store.dart';
import 'package:plate_studio/services/printer_selection.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

import '../test/fixtures/u1_filaments.dart';
import 'remote_test_fixture.dart';

class _FixtureConnectionStore extends PrinterConnectionStore {
  _FixtureConnectionStore(super.file);

  String? _saved;

  @override
  Future<Map<String, PrinterConnectionConfig>> read() async =>
      _saved == null ? const {} : PrinterConnectionStore.decode(_saved!);

  @override
  Future<void> write(Map<String, PrinterConnectionConfig> connections) async {
    _saved = PrinterConnectionStore.encode(connections);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'the U1 syncs loaded materials and colors through real Moonraker HTTP',
    (tester) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }

      final directory = await Directory.systemTemp.createTemp('u1-sync-');
      addTearDown(() => directory.delete(recursive: true));
      final setup = PrinterSetupStore(File('${directory.path}/setup.json'));
      final store = _FixtureConnectionStore(
        File('${directory.path}/connection.json'),
      );
      final host = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => host.close(force: true));
      final requests = <({String method, String path})>[];
      var readStarted = Completer<void>();
      Completer<void>? releaseRead;
      var response = u1FilamentResponse();
      host.listen((request) async {
        requests.add((method: request.method, path: request.uri.path));
        if (!readStarted.isCompleted) readStarted.complete();
        await releaseRead?.future;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(response));
        await request.response.close();
      });
      final origin = 'http://127.0.0.1:${host.port}';
      final connection = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: origin,
        approvedHttpOrigin: origin,
      );

      Future<StudioController> launch() async {
        final controller = StudioController(
          setupStore: setup,
          connectionStore: store,
        );
        addTearDown(controller.dispose);
        await controller.initialize(restoreSavedPrinter: true);
        expect(controller.error, isNull);
        return controller;
      }

      final c = await launch();
      final u1 = PrinterProfile.values.singleWhere(
        (printer) => printer.presetName == 'Snapmaker U1 (0.4 nozzle)',
      );
      await c.applyPrinterSetup([u1.id]);
      expect(c.error, isNull);
      final originalMaterials = List.of(c.baseProfile['filament_type'] as List);
      final originalUnloadedColor = c.filamentColorHexes[1];
      final originalMapping = c.filamentExtruderMap;
      final originalNames = c.filamentNames;
      final originalPurge = c.flushVolumesMatrix;
      await c.savePrinterConnection(connection);
      expect(requests, isEmpty);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 350,
                child: ListenableBuilder(
                  listenable: c,
                  builder: (_, _) => SettingsPanel(controller: c),
                ),
              ),
            ),
          ),
        ),
      );
      final sync = find.byKey(const Key('filament-u1-sync-btn'));
      await tester.ensureVisible(sync);
      await tester.tap(sync);
      await readStarted.future.timeout(const Duration(seconds: 15));
      final completed = Completer<void>();
      void afterSync() {
        if (!c.syncingU1Filaments && !completed.isCompleted) {
          completed.complete();
        }
      }

      c.addListener(afterSync);
      afterSync();
      await completed.future.timeout(const Duration(seconds: 45));
      c.removeListener(afterSync);
      await tester.pumpAndSettle();
      expect(
        find.text('Synchronized 3 filaments from Snapmaker U1.'),
        findsOneWidget,
      );
      expect(c.baseProfile['filament_type'], [
        'PETG',
        originalMaterials[1],
        'TPU',
        'PLA',
      ]);
      expect(c.filamentColorHexes, [
        '#32A1B8',
        originalUnloadedColor,
        '#2A20E9',
        '#006F17',
      ]);
      expect(c.filamentNames[1], originalNames[1]);
      expect(c.filamentExtruderMap, originalMapping);
      expect(c.flushVolumesMatrix, originalPurge);
      expect(c.canUndo, isTrue);
      c.undo();
      expect(c.baseProfile['filament_type'], originalMaterials);
      c.redo();

      response = u1FilamentResponse(colors: ['BBBBBBFF']);
      final beforeIncomplete = jsonEncode(c.baseProfile);
      expect(
        (await c.syncFilamentsFromU1()).outcome,
        U1FilamentSyncOutcome.readFailed,
      );
      expect(jsonEncode(c.baseProfile), beforeIncomplete);

      response = u1FilamentResponse();
      readStarted = Completer<void>();
      releaseRead = Completer<void>();
      final editing = c.syncFilamentsFromU1();
      await readStarted.future.timeout(const Duration(seconds: 15));
      c.setFilamentColor(0, const Color(0xFFEE8811));
      releaseRead.complete();
      releaseRead = null;
      expect((await editing).outcome, U1FilamentSyncOutcome.stale);
      expect(c.filamentColorHexes[0], '#EE8811');

      // Application slot 1 now targets physical T2, independent of the job's map.
      c.setFilamentExtruder(0, 3);
      await c.savePrinterConnection(
        connection.copyWith(autoSyncU1Filaments: true),
      );
      expect(c.filamentColorHexes.first, '#2A20E9');
      expect(c.baseProfile['filament_type'][0], 'TPU');
      expect(c.filamentExtruderMap.first, 3);

      final relaunched = await launch();
      expect(relaunched.activePrinterConnection?.autoSyncU1Filaments, isTrue);
      expect(relaunched.filamentColorHexes.first, '#32A1B8');
      final otherPrinter = relaunched.availablePrinters.firstWhere(
        (printer) => printer.isBambu,
      );
      await relaunched.changePrinter(otherPrinter);
      expect(relaunched.error, isNull);
      final beforeSelection = requests.length;
      await relaunched.changePrinter(u1);
      expect(requests.length, beforeSelection + 1);
      expect(relaunched.filamentColorHexes.first, '#32A1B8');
      expect(
        requests,
        everyElement((method: 'GET', path: '/printer/objects/query')),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
