import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/device/device_panel.dart';
import 'package:plate_studio/features/device/print_host_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/print_host_client.dart';
import 'package:plate_studio/store_client.dart';
import 'package:plate_studio/features/studio/store_start.dart';

const host = PrinterConnectionConfig(
  hostType: PrintHostType.octoprint,
  host: 'https://printer.example',
);

const _httpPrinter = PrinterProfile(
  'Fixture model',
  'fixture-http',
  200,
  200,
  200,
  .4,
  1,
  'Fixture printer',
  .2,
  'Fixture vendor',
  0,
  0,
  [],
);

class _RecordingHost extends PrintHostClient {
  final uploads = <(PrinterConnectionConfig, String, String, bool)>[];

  @override
  Future<PrintHostSnapshot> fetchStatus(PrinterConnectionConfig config) async =>
      PrintHostSnapshot(
        hostType: config.hostType,
        reachable: true,
        statusLabel: 'Online',
      );

  @override
  Future<PrintHostActionResult> uploadGcode(
    PrinterConnectionConfig config,
    String filePath,
    String fileName, {
    bool startPrint = false,
  }) async {
    final contents = await File(filePath).readAsString();
    uploads.add((config, fileName, contents, startPrint));
    return const PrintHostActionResult(true, 'Uploaded');
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bambu LAN opens before server setup without a cloud session', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: StoreStart()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open-printer-lan')));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with Bambu Lab'), findsNothing);
    expect(find.text('Bambu account'), findsNothing);
    final download = find.byKey(const Key('printer-trust-download'));
    final verified = find.text('Printer certificates verified.');
    if (verified.evaluate().isEmpty) {
      expect(download, findsOneWidget);
      expect(find.byKey(const Key('printer-trust-import')), findsOneWidget);
      if (const bool.fromEnvironment('TEST_PUBLIC_PRINTER_ROOTS')) {
        await tester.ensureVisible(download);
        await tester.tap(download);
        await tester.pumpAndSettle(const Duration(milliseconds: 250));
        expect(verified, findsOneWidget);
      }
    } else {
      expect(download, findsNothing);
    }
    expect(find.text('IP address'), findsOneWidget);
    expect(find.text('Serial number'), findsOneWidget);
    expect(find.text('LAN access code'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
    expect(find.byKey(const Key('bambu-upload-gcode')), findsNothing);
    expect(
      tester.widgetList<TextField>(find.byType(TextField)).last.obscureText,
      isTrue,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DevicePanel), findsNothing);
  }, skip: !storeClient);

  testWidgets('a saved HTTP host opens its Device panel', (tester) async {
    final studio = StudioController(hostClient: _RecordingHost())
      ..printer = _httpPrinter;
    addTearDown(studio.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DevicePanel(studio: studio)),
      ),
    );
    expect(find.byType(UnconfiguredHostPanel), findsOneWidget);

    studio.printerConnections = {studio.printer.id: host};
    studio.setTab(2);
    await tester.pumpAndSettle();
    expect(find.byType(UnconfiguredHostPanel), findsNothing);
    expect(find.byType(PrintHostPanel), findsOneWidget);
    expect(
      tester.widget<PrintHostPanel>(find.byType(PrintHostPanel)).config,
      host,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  }, skip: !storeClient);

  test(
    'an HTTP upload uses only the approved destination and G-code',
    () async {
      final files = await Directory.systemTemp.createTemp('store-print-host-');
      final client = _RecordingHost();
      final studio = StudioController(hostClient: client)
        ..printer = _httpPrinter;
      addTearDown(studio.dispose);
      addTearDown(() => files.delete(recursive: true));

      final gcode = await File(
        '${files.path}/part.gcode',
      ).writeAsString('; first');
      studio
        ..printerConnections = {studio.printer.id: host}
        ..output = gcode.path
        ..projectName = 'Part';

      final wrongFile = (await studio.preparePrintJob())!;
      await gcode.writeAsString('; changed');
      expect((await studio.printToNetwork(wrongFile)).ok, isFalse);

      final wrongHost = (await studio.preparePrintJob())!;
      studio.printerConnections = {
        studio.printer.id: host.copyWith(host: 'https://other.example'),
      };
      expect((await studio.printToNetwork(wrongHost)).ok, isFalse);
      expect(client.uploads, isEmpty);

      studio.printerConnections = {studio.printer.id: host};
      final approved = (await studio.preparePrintJob())!;
      expect((await studio.printToNetwork(approved, start: false)).ok, isTrue);
      expect((await studio.printToNetwork(approved)).ok, isFalse);
      expect(client.uploads, [(host, 'Part.gcode', '; changed', false)]);
      expect(
        await files.list().where((entry) => entry is Directory).isEmpty,
        isTrue,
      );
    },
    skip: !storeClient,
  );
}
