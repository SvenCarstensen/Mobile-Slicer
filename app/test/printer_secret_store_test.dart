import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/services/printer_connection_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('plate_studio/mobile');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const fixture = {
    'first': PrinterConnectionConfig(
      hostType: PrintHostType.bambuLan,
      host: 'printer.example',
      serialNumber: 'fixture-serial',
      accessCode: 'fixture-lan-code',
    ),
    'second': PrinterConnectionConfig(
      hostType: PrintHostType.prusaLink,
      host: 'https://other.example',
      apiKey: 'fixture-api-key',
    ),
    'third': PrinterConnectionConfig(
      hostType: PrintHostType.prusaLink,
      host: 'https://digest.example',
      authType: PrintHostAuthType.httpDigest,
      username: 'fixture-user',
      password: 'fixture-password',
    ),
  };

  late File legacy;
  late File partial;
  late PrinterConnectionStore store;
  late String legacyText;
  String? secured;
  bool locked = false;
  bool denyRead = false;
  bool corruptReadback = false;

  setUp(() async {
    secured = null;
    locked = false;
    denyRead = false;
    corruptReadback = false;
    final directory = await Directory.systemTemp.createTemp('connection-test-');
    addTearDown(() => directory.delete(recursive: true));
    legacy = File('${directory.path}/printer-connections.json');
    partial = File('${legacy.path}.partial');
    store = PrinterConnectionStore(legacy);
    legacyText = PrinterConnectionStore.encode(fixture);
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'printerConnectionsRead':
          if (denyRead) throw PlatformException(code: 'printerStorage');
          return corruptReadback && secured != null ? 'unverified' : secured;
        case 'printerConnectionsWrite':
          if (locked) throw PlatformException(code: 'printerStorage');
          secured = call.arguments as String;
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test(
    'fresh install, replacement and deletion only use secure storage',
    () async {
      expect(await store.read(), isEmpty);
      await store.write(fixture);
      expect(
        FileSystemEntity.typeSync(legacy.path),
        FileSystemEntityType.notFound,
      );
      expect(await partial.exists(), isFalse);
      expect((await store.read())['first']?.accessCode, 'fixture-lan-code');

      await store.write({
        'first': fixture['first']!.copyWith(accessCode: 'replacement'),
      });
      final updated = await PrinterConnectionStore(legacy).read();
      expect(updated.keys, ['first']);
      expect(updated['first']?.accessCode, 'replacement');
      expect(secured, isNot(contains('fixture-lan-code')));
      expect(secured, isNot(contains('fixture-password')));

      await store.write({});
      expect(await PrinterConnectionStore(legacy).read(), isEmpty);
      expect(secured, isNot(contains('replacement')));
      expect(await legacy.exists(), isFalse);
      expect(await partial.exists(), isFalse);
    },
  );

  test('a locked store preserves legacy data until retry succeeds', () async {
    await legacy.writeAsString(legacyText);
    await partial.writeAsString('incomplete');
    locked = true;
    await expectLater(store.read(), throwsStateError);
    expect(await legacy.readAsString(), legacyText);
    expect(await partial.readAsString(), 'incomplete');
    expect(secured, isNull);

    locked = false;
    final restored = await store.read();
    expect(restored['first']?.accessCode, 'fixture-lan-code');
    expect(restored['second']?.apiKey, 'fixture-api-key');
    expect(restored['third']?.password, 'fixture-password');
    expect(await legacy.exists(), isFalse);
    expect(await partial.exists(), isFalse);
  });

  test(
    'migration requires verified data before deleting either legacy file',
    () async {
      await legacy.writeAsString(legacyText);
      await partial.writeAsString(legacyText);
      corruptReadback = true;
      await expectLater(store.read(), throwsStateError);
      expect(await legacy.exists(), isTrue);
      expect(await partial.exists(), isTrue);

      // A restart after a successful secure write must prefer the secure data.
      corruptReadback = false;
      secured = PrinterConnectionStore.encode({
        'first': fixture['first']!.copyWith(accessCode: 'newer'),
      });
      final restored = await PrinterConnectionStore(legacy).read();
      expect(restored.keys, ['first']);
      expect(restored['first']?.accessCode, 'newer');
      expect(await legacy.exists(), isFalse);
      expect(await partial.exists(), isFalse);
    },
  );

  test(
    'unsupported entries survive migration and updates of known entries',
    () async {
      const unsupported = {
        'hostType': 'future-host',
        'host': 'https://future.example',
        'futureOptions': {
          'synthetic': ['opaque-fixture'],
        },
      };
      final mixed = jsonEncode({
        'version': 1,
        'connections': {
          'known': fixture['first']!.toJson(),
          'unsupported': unsupported,
        },
      });
      await legacy.writeAsString(mixed);

      expect(PrinterConnectionStore.decode(mixed).keys, ['known']);
      expect((await store.read()).keys, ['known']);
      expect(secured, mixed);
      expect(await legacy.exists(), isFalse);

      final restarted = PrinterConnectionStore(legacy);
      await restarted.write({
        'known': fixture['first']!.copyWith(accessCode: 'replacement'),
      });
      expect((await restarted.read())['known']?.accessCode, 'replacement');
      expect(jsonDecode(secured!)['connections']['unsupported'], unsupported);

      await restarted.write({});
      expect(await restarted.read(), isEmpty);
      expect(jsonDecode(secured!)['connections']['unsupported'], unsupported);
    },
  );

  test(
    'malformed legacy entries prevent migration and preserve both files',
    () async {
      final mixed = jsonEncode({
        'version': 1,
        'connections': {
          'known': fixture['first']!.toJson(),
          'invalid': {'hostType': PrintHostType.bambuLan.id, 'host': 17},
        },
      });
      await legacy.writeAsString(mixed);
      await partial.writeAsString(legacyText);

      await expectLater(store.read(), throwsStateError);
      await expectLater(store.write(fixture), throwsStateError);
      expect(secured, isNull);
      expect(await legacy.readAsString(), mixed);
      expect(await partial.readAsString(), legacyText);
    },
  );

  test('an unreadable vault cannot be replaced from a legacy file', () async {
    secured = legacyText;
    await legacy.writeAsString(legacyText);
    denyRead = true;

    await expectLater(store.read(), throwsStateError);
    await expectLater(store.write({}), throwsStateError);
    expect(secured, legacyText);
    expect(await legacy.readAsString(), legacyText);
  });

  test(
    'recovers a valid legacy staging file when no committed file exists',
    () async {
      await partial.writeAsString(legacyText);
      final restored = await store.read();
      expect(restored['second']?.apiKey, 'fixture-api-key');
      expect(await partial.exists(), isFalse);
      expect(await legacy.exists(), isFalse);
    },
  );
}
