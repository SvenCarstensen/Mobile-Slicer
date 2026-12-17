import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/studio/printer_connection_dialog.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/printer_connection_store.dart';

class _MemoryConnectionStore extends PrinterConnectionStore {
  Map<String, PrinterConnectionConfig> stored = const {};
  _MemoryConnectionStore()
    : super(File('/nonexistent/printer-connections.json'));

  @override
  Future<Map<String, PrinterConnectionConfig>> read() async => stored;

  @override
  Future<void> write(Map<String, PrinterConnectionConfig> connections) async {
    final encoded = PrinterConnectionStore.encode(connections);
    stored = PrinterConnectionStore.decode(encoded);
  }
}

void main() {
  test(
    'all 18 OrcaSlicer host types serialize, validate, and normalize test URIs',
    () {
      expect(PrintHostType.values.length, 18);
      expect(
        PrintHostType.values.map((t) => t.label),
        containsAll([
          'Bambu Lab LAN',
          'Moonraker (Klipper)',
          'Octo/Klipper',
          'PrusaLink',
          'PrusaConnect',
          'Duet',
          'UltiMaker',
          'FlashAir',
          'AstroBox',
          'Repetier',
          'MKS',
          'ESP3D',
          'CrealityPrint',
          'Obico',
          'Flashforge',
          'SimplyPrint',
          'Elegoo Link',
          '3DPrinterOS',
        ]),
      );

      const klipper = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: '192.168.1.50:7125',
        webUiUrl: 'http://192.168.1.50',
        approvedWebUiHttpOrigin: 'http://192.168.1.50',
        apiKey: 'secret-key',
      );
      expect(klipper.validate(), isNull);
      expect(
        klipper.testUri().toString(),
        'https://192.168.1.50:7125/server/info',
      );

      const prusaDigest = PrinterConnectionConfig(
        hostType: PrintHostType.prusaLink,
        host: '192.168.1.60',
        authType: PrintHostAuthType.httpDigest,
        username: '',
      );
      expect(prusaDigest.validate(), isNotNull);

      const bambu = PrinterConnectionConfig(
        hostType: PrintHostType.bambuLan,
        host: '192.168.1.42',
        serialNumber: '01P00A000000001',
        accessCode: '12345678',
      );
      expect(bambu.validate(), isNull);

      final encoded = PrinterConnectionStore.encode({
        PrinterProfile.p1s.id: bambu,
        'other': klipper,
      });
      final decoded = PrinterConnectionStore.decode(encoded);
      expect(decoded[PrinterProfile.p1s.id]?.hostType, PrintHostType.bambuLan);
      expect(decoded[PrinterProfile.p1s.id]?.accessCode, '12345678');
      expect(decoded['other']?.hostType, PrintHostType.moonraker);
      expect(decoded['other']?.apiKey, 'secret-key');
    },
  );

  test('HTTP approval is specific to a local origin', () {
    const saved = PrinterConnectionConfig(
      hostType: PrintHostType.moonraker,
      host: 'http://192.168.1.50:7125',
      approvedHttpOrigin: 'http://192.168.1.50:7125',
    );
    expect(saved.normalizedBaseUri()?.origin, saved.approvedHttpOrigin);
    expect(
      saved.copyWith(host: 'http://192.168.1.50:80').normalizedBaseUri(),
      isNull,
    );
    expect(
      saved.copyWith(host: 'http://192.168.1.51:7125').normalizedBaseUri(),
      isNull,
    );
    expect(
      saved
          .copyWith(
            host: 'http://printer.example',
            approvedHttpOrigin: 'http://printer.example',
          )
          .normalizedBaseUri(),
      isNull,
    );
    expect(
      saved
          .copyWith(host: 'https://user:pw@printer.example')
          .normalizedBaseUri(),
      isNull,
    );
  });

  test('IPv6 printer addresses support HTTPS and approved local HTTP', () {
    expect(parsePrintHostUri('fd00::10')?.origin, 'https://[fd00::10]');
    const config = PrinterConnectionConfig(
      hostType: PrintHostType.moonraker,
      host: 'http://[fd00::10]:7125',
      approvedHttpOrigin: 'http://[fd00::10]:7125',
    );
    expect(config.normalizedBaseUri()?.origin, config.approvedHttpOrigin);
    expect(config.resolvedWebUiUri()?.origin, config.approvedHttpOrigin);
  });

  test('hidden credentials are excluded from saved printer settings', () {
    const digest = PrinterConnectionConfig(
      hostType: PrintHostType.prusaLink,
      host: 'printer.local',
      authType: PrintHostAuthType.httpDigest,
      username: 'fixture-user',
      password: 'fixture-password',
      apiKey: 'fixture-unused',
      accessCode: 'fixture-unused',
    );
    expect(digest.toJson(), containsPair('username', 'fixture-user'));
    expect(digest.toJson(), isNot(contains('apiKey')));
    expect(digest.toJson(), isNot(contains('accessCode')));
    final apiKey = digest.copyWith(authType: PrintHostAuthType.apiKey).toJson();
    expect(apiKey, containsPair('apiKey', 'fixture-unused'));
    expect(apiKey, isNot(contains('password')));
  });

  testWidgets(
    'sidebar Wi-Fi button opens connection dialog, switches host-specific fields, and saves per printer',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final store = _MemoryConnectionStore();
      final c = StudioController(connectionStore: store);
      await tester.runAsync(() => c.initialize());

      await tester.pumpWidget(
        PlateStudioApp(controller: c, showFirstRunWizard: false),
      );
      await tester.pumpAndSettle();

      // Sidebar displays Wi-Fi icon next to printer selector (replacing wizard icon).
      expect(find.byKey(const Key('sidebar-printer-wifi')), findsOneWidget);
      expect(find.byKey(const Key('sidebar-printer-setup')), findsNothing);

      await tester.tap(find.byKey(const Key('sidebar-printer-wifi')));
      await tester.pumpAndSettle();
      expect(find.text('Printer Wi-Fi connection'), findsOneWidget);

      // Default for Bambu Lab P1S is Bambu Lab LAN with serial & access code fields.
      expect(find.byKey(const Key('wifi-serial-field')), findsOneWidget);
      expect(find.byKey(const Key('wifi-access-code-field')), findsOneWidget);

      // Switch to PrusaLink and verify Authorization Type toggles between API Key & HTTP Digest.
      await tester.tap(find.byKey(const Key('wifi-host-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PrusaLink').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wifi-auth-type')), findsOneWidget);
      expect(find.byKey(const Key('wifi-apikey-field')), findsOneWidget);
      expect(find.byKey(const Key('wifi-user-field')), findsNothing);

      await tester.tap(find.byKey(const Key('wifi-auth-type')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('HTTP Digest (Username & Password)').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wifi-user-field')), findsOneWidget);
      expect(find.byKey(const Key('wifi-password-field')), findsOneWidget);

      // Switch to Flashforge and verify Flashforge serial number field appears.
      await tester.tap(find.byKey(const Key('wifi-host-type')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Flashforge'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Flashforge').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wifi-ff-serial-field')), findsOneWidget);

      // Switch to Moonraker (Klipper), enter host & API key, and save.
      await tester.tap(find.byKey(const Key('wifi-host-type')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Moonraker (Klipper)'),
        -120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Moonraker (Klipper)').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('wifi-host-field')),
        'http://192.168.1.77',
      );
      await tester.enterText(
        find.byKey(const Key('wifi-apikey-field')),
        'klipper-token',
      );
      await tester.ensureVisible(find.byKey(const Key('wifi-allow-http')));
      await tester.tap(find.byKey(const Key('wifi-allow-http')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wifi-save-button')));
      await tester.pumpAndSettle();

      expect(c.activePrinterConnection?.hostType, PrintHostType.moonraker);
      expect(c.activePrinterConnection?.host, 'http://192.168.1.77');
      expect(c.activePrinterConnection?.apiKey, 'klipper-token');
      expect(store.stored[c.printer.id]?.hostType, PrintHostType.moonraker);

      // Reopen dialog and remove the saved connection.
      await tester.tap(find.byKey(const Key('sidebar-printer-wifi')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wifi-clear-button')), findsOneWidget);
      await tester.tap(find.byKey(const Key('wifi-clear-button')));
      await tester.pumpAndSettle();
      expect(c.activePrinterConnection, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'connection dialog runs Test callback and fits narrow portrait tablet without overflow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 800);
      addTearDown(tester.view.reset);

      PrinterConnectionConfig? testedConfig;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PrinterConnectionDialog(
              printer: PrinterProfile.p1s,
              initial: const PrinterConnectionConfig(
                hostType: PrintHostType.moonraker,
                host: 'http://192.168.1.90',
                approvedHttpOrigin: 'http://192.168.1.90',
              ),
              tester: (cfg) async {
                testedConfig = cfg;
                return const ConnectionTestResult(
                  true,
                  'Connected to Moonraker (Klipper) (HTTP 200).',
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('wifi-test-button')));
      await tester.pumpAndSettle();
      expect(testedConfig?.host, 'http://192.168.1.90');
      expect(
        find.text('Connected to Moonraker (Klipper) (HTTP 200).'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
