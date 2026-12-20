import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/services/printer_connection_store.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'native protected slicing settings reload and clear a paired identity',
    (tester) async {
      final settings = SlicingServerSettings();
      addTearDown(settings.dispose);
      await settings.load();
      expect(
        settings.config,
        isNull,
        reason: 'Use an isolated test installation.',
      );
      expect(settings.storageUnavailable, isFalse);
      final config = SlicingServerConfig(
        endpoint: Uri.parse('https://192.168.10.11:8443'),
        identity: SlicingServerIdentity(
          name: 'Test computer',
          fingerprint: 'a' * 64,
        ),
        token: 'b' * 64,
      );
      try {
        await settings.save(config);
        final restored = SlicingServerSettings();
        addTearDown(restored.dispose);
        await restored.load();
        expect(restored.config?.endpoint, config.endpoint);
        expect(
          restored.config?.identity?.fingerprint,
          config.identity?.fingerprint,
        );
        expect(restored.config?.identity?.name, config.identity?.name);
        expect(restored.config?.token == config.token, isTrue);
      } finally {
        await settings.forget();
      }
      final cleared = SlicingServerSettings();
      addTearDown(cleared.dispose);
      await cleared.load();
      expect(cleared.config, isNull);
      expect(cleared.storageUnavailable, isFalse);
    },
    skip:
        !Platform.isIOS ||
        !const bool.fromEnvironment('ISOLATED_SECURITY_STORAGE_TEST'),
  );

  testWidgets('native protected printer settings migrate, replace and delete', (
    tester,
  ) async {
    final work = await (await getTemporaryDirectory()).createTemp(
      'vault-test-',
    );
    final legacy = File('${work.path}/printer-connections.json');
    final partial = File('${legacy.path}.partial');
    final store = PrinterConnectionStore(legacy);
    expect(
      await store.read(),
      isEmpty,
      reason: 'Run only with an isolated, empty test installation.',
    );

    const fixture = {
      'fixture-new-printer': PrinterConnectionConfig(
        hostType: PrintHostType.bambuLan,
        host: 'printer.example',
        serialNumber: 'fixture-serial',
        accessCode: 'fixture-native-lan-code',
      ),
    };
    try {
      await legacy.writeAsString(PrinterConnectionStore.encode(fixture));
      await partial.writeAsString(PrinterConnectionStore.encode(fixture));
      final migrated = await store.read();
      expect(
        migrated['fixture-new-printer']?.accessCode,
        'fixture-native-lan-code',
      );
      expect(await legacy.exists(), isFalse);
      expect(await partial.exists(), isFalse);

      final support = await getApplicationSupportDirectory();
      final encrypted = File(
        Platform.isIOS
            ? '${support.path}/LocalCredentials/printer-connections.enc'
            : '${support.parent.path}/no_backup/printer-connections.enc',
      );
      final ciphertext = await encrypted.readAsBytes();
      expect(
        String.fromCharCodes(ciphertext),
        isNot(contains('fixture-native-lan-code')),
      );

      await store.write({
        'fixture-new-printer': fixture.values.single.copyWith(
          accessCode: 'fixture-native-replacement',
        ),
      });
      expect(
        (await PrinterConnectionStore(
          legacy,
        ).read())['fixture-new-printer']?.accessCode,
        'fixture-native-replacement',
      );
    } finally {
      await store.write({});
      await work.delete(recursive: true);
    }
    expect(await PrinterConnectionStore(legacy).read(), isEmpty);
  }, skip: !const bool.fromEnvironment('ISOLATED_SECURITY_STORAGE_TEST'));
}
