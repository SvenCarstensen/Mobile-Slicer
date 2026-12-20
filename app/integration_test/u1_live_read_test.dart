import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/printer_selection.dart';
import 'package:plate_studio/services/print_host_client.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

import 'remote_test_fixture.dart';

/// Explicitly opt in with a LAN origin for a U1 with loaded, supported materials.
/// The test queries the four physical heads. It never uploads or starts a job.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const origin = String.fromEnvironment('U1_TEST_ORIGIN');
  testWidgets(
    'the stock U1 profile matches the loaded toolheads on a live printer',
    (_) async {
      final config = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: origin,
        approvedHttpOrigin: origin,
        autoSyncU1Filaments: true,
      );
      expect(config.canReadU1Filaments, isTrue);
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }
      final dir = await Directory.systemTemp.createTemp('live-u1-');
      addTearDown(() => dir.delete(recursive: true));
      final c = StudioController(
        setupStore: PrinterSetupStore(File('${dir.path}/setup.json')),
      );
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.error, isNull);
      final stock = PrinterProfile.values.singleWhere(
        (p) => p.presetName == 'Snapmaker U1 (0.4 nozzle)',
      );
      final loaded = await const PrintHostClient().fetchU1Filaments(config);
      expect(loaded, isNotNull);
      expect(loaded, isNotEmpty);
      // Use an in-memory connection to avoid saving a real printer address.
      c.printerConnections = {stock.id: config};
      await c.applyPrinterSetup([stock.id]);
      expect(c.error, isNull);
      void expectMatches() {
        for (final head in loaded!) {
          final slot = c.filamentExtruderMap.indexOf(head.toolhead + 1);
          expect(slot, greaterThanOrEqualTo(0));
          expect(c.filamentColorHexes[slot], head.colorHex);
          expect(
            c.baseProfile['filament_type'][slot].toString().toUpperCase(),
            head.material,
          );
        }
      }

      expectMatches();
      final manual = await c.syncFilamentsFromU1();
      expect(manual.outcome, U1FilamentSyncOutcome.synced);
      expect(manual.count, loaded!.length);
      expectMatches();
    },
    skip:
        !isolatedRemoteTest ||
        origin.isEmpty ||
        !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
