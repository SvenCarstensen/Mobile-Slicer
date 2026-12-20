import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/studio/printer_connection_dialog.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/bambu/lan.dart';
import 'package:plate_studio/services/printer_connection_store.dart';

const _bambu = PrinterConnectionConfig(
  hostType: PrintHostType.bambuLan,
  host: ' 192.168.1.42 ',
  serialNumber: ' TESTPRINTER ',
  accessCode: ' Fixture9 ',
);

class _LanProbe extends BambuLan {
  final Future<void> Function(Map<String, Object?>)? connect;
  final Future<void> Function()? disconnect;
  final operations = <String>[];

  _LanProbe({this.connect, this.disconnect});

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    final operation = request['operation'] as String;
    operations.add(operation);
    switch (operation) {
      case 'connect':
        await connect?.call(request);
      case 'disconnect':
        await disconnect?.call();
      default:
        throw StateError('Unexpected operation');
    }
    return {};
  }
}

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
  testWidgets(
    'automatic U1 sync requires opt-in for each local printer origin',
    (tester) async {
      final u1 = PrinterProfile.values.firstWhere((p) => p.isSnapmakerU1);
      const local = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: 'http://192.168.1.50',
        approvedHttpOrigin: 'http://192.168.1.50',
      );
      PrinterConnectionDialogResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showPrinterConnectionDialog(
                    context,
                    printer: u1,
                    initial: result?.config ?? local,
                  );
                },
                child: const Text('Connection settings'),
              ),
            ),
          ),
        ),
      );
      final open = find.text('Connection settings');
      final toggle = find.byKey(const Key('wifi-u1-auto-sync'));
      final save = find.byKey(const Key('wifi-save-button'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(toggle).value, isFalse);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(result?.config?.autoSyncU1Filaments, isTrue);

      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(toggle).value, isTrue);
      final field = find.byKey(const Key('wifi-host-field'));
      await tester.enterText(field, 'https://public.invalid');
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      await tester.enterText(field, 'http://192.168.1.51');
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(toggle).value, isFalse);
      expect(
        tester
            .widget<CheckboxListTile>(find.byKey(const Key('wifi-allow-http')))
            .value,
        isFalse,
      );
    },
  );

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

  test(
    'Bambu Wi-Fi test authenticates on a new LAN session and disconnects',
    () async {
      final probes = <_LanProbe>[];
      _LanProbe create() {
        final probe = _LanProbe(
          connect: (request) async {
            expect(request, {
              'operation': 'connect',
              'host': '192.168.1.42',
              'serial': 'TESTPRINTER',
              'code': 'Fixture9',
            });
          },
        );
        probes.add(probe);
        return probe;
      }

      for (var i = 0; i < 2; i++) {
        final result = await testPrinterWifiConnection(
          _bambu,
          createLan: create,
        );
        expect(result.ok, true);
        expect(result.message, 'Connected via Bambu Lab LAN.');
      }
      expect(probes.map((probe) => probe.operations), [
        ['connect', 'disconnect'],
        ['connect', 'disconnect'],
      ]);
      expect(_bambu.testUri(), isNull);
    },
  );

  test(
    'Bambu Wi-Fi validation does not open a session for invalid settings',
    () async {
      for (final (config, error) in [
        (
          _bambu.copyWith(host: 'printer.example.com'),
          'Use a local printer address.',
        ),
        (_bambu.copyWith(host: '8.8.8.8'), 'Use a local printer address.'),
        (
          _bambu.copyWith(host: 'https://192.168.1.42'),
          'Use a local printer address.',
        ),
        (
          _bambu.copyWith(serialNumber: 'wrong id'),
          'Enter the printer serial number.',
        ),
        (_bambu.copyWith(accessCode: 'short'), 'Enter the LAN access code.'),
      ]) {
        final result = await testPrinterWifiConnection(
          config,
          createLan: () =>
              throw StateError('Unexpected creation of a LAN session'),
        );
        expect(result.ok, false);
        expect(result.message, error);
      }
      expect(_bambu.copyWith(host: 'printer.LOCAL').validate(), isNull);
      expect(_bambu.copyWith(host: 'printer.home.arpa').validate(), isNull);
      expect(_bambu.copyWith(host: 'fd00::10').validate(), isNull);
    },
  );

  test(
    'Bambu Wi-Fi probe always disconnects and suppresses transport errors',
    () async {
      for (final error in [
        const HandshakeException('TLS identity rejected for TESTPRINTER'),
        StateError('MQTT authentication rejected access code Fixture9'),
      ]) {
        final probe = _LanProbe(connect: (_) async => throw error);
        final result = await testPrinterWifiConnection(
          _bambu,
          createLan: () => probe,
        );
        expect(result.ok, false);
        expect(result.message, startsWith('Unable to connect.'));
        expect(result.message, isNot(contains('TESTPRINTER')));
        expect(result.message, isNot(contains('Fixture9')));
        expect(probe.operations, ['connect', 'disconnect']);
      }

      final probe = _LanProbe(
        disconnect: () async => throw StateError('Fixture9'),
      );
      final result = await testPrinterWifiConnection(
        _bambu,
        createLan: () => probe,
      );
      expect(result.ok, false);
      expect(result.message, isNot(contains('Fixture9')));
      expect(probe.operations, ['connect', 'disconnect']);
    },
  );

  testWidgets(
    'Bambu Wi-Fi test times out, disconnects, and localizes the result',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 900);
      addTearDown(tester.view.reset);
      final pending = Completer<void>();
      final probe = _LanProbe(connect: (_) => pending.future);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('de'),
          supportedLocales: const [Locale('de')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: PrinterConnectionDialog(
              printer: PrinterProfile.p1s,
              initial: _bambu,
              tester: (config) =>
                  testPrinterWifiConnection(config, createLan: () => probe),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('wifi-test-button')));
      await tester.pump();
      expect(probe.operations, ['connect']);
      final code = find.byKey(const Key('wifi-access-code-field'));
      expect(tester.widget<TextField>(code).readOnly, true);
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(probe.operations, ['connect', 'disconnect']);
      expect(find.textContaining('Verbindung fehlgeschlagen.'), findsOneWidget);
      expect(tester.widget<TextField>(code).readOnly, false);
      await tester.enterText(code, 'Another9');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('wifi-test-banner')), findsNothing);
      pending.complete();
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
      expect(find.byKey(const Key('wifi-host-type')), findsNothing);
      expect(find.byKey(const Key('wifi-apikey-field')), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      final httpPrinter = PrinterProfile.values.firstWhere((p) => !p.isBambu);
      await tester.runAsync(() => c.changePrinter(httpPrinter));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sidebar-printer-wifi')));
      await tester.pumpAndSettle();

      // A non-Bambu preset offers the HTTP hosts and has no Bambu credentials.
      await tester.tap(find.byKey(const Key('wifi-host-type')));
      await tester.pumpAndSettle();
      expect(find.text('Bambu Lab LAN'), findsNothing);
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
      await tester.enterText(
        find.byKey(const Key('wifi-user-field')),
        'fixture-user',
      );
      await tester.enterText(
        find.byKey(const Key('wifi-password-field')),
        'fixture-password',
      );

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
      expect(c.activePrinterConnection?.username, isEmpty);
      expect(c.activePrinterConnection?.password, isEmpty);
      expect(c.activePrinterConnection?.accessCode, isEmpty);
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
              printer: PrinterProfile.values.firstWhere((p) => !p.isBambu),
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
