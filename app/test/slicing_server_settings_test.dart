import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/slicing_server_preferences.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plate_studio/mobile');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const token = 'synthetic-test-token_31xBa297nxAx';
  final config = SlicingServerConfig.parse(
    endpoint: 'https://slicer.example:8443',
    token: token,
  );
  String? protectedData;
  bool storageUnavailable = false;
  final calls = <String>[];

  setUp(() {
    protectedData = null;
    storageUnavailable = false;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (storageUnavailable) throw PlatformException(code: 'storage');
      switch (call.method) {
        case 'slicingServerRead':
          return protectedData;
        case 'slicingServerWrite':
          protectedData = call.arguments as String;
        case 'slicingServerDelete':
          protectedData = null;
        default:
          throw PlatformException(code: 'unexpected method');
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('endpoint validation checks the raw URL before URI normalization', () {
    Uri? parse(String value, {bool allowHttp = false}) =>
        SlicingServerConfig.parseEndpoint(value, allowInsecureHttp: allowHttp);

    expect(
      parse('HTTPS://Slicer.Example:443/').toString(),
      'https://slicer.example',
    );
    expect(parse('https://[2001:db8::1]:65535'), isNotNull);
    for (final invalid in [
      'slicer.example',
      'https://',
      'https://-slicer.example',
      'https://slicer..example',
      'https://slicer.example:0',
      'https://slicer.example:65536',
      'https://slicer.example:',
      'https://slicer.example/api',
      'https://slicer.example//',
      'https://slicer.example/ignored/..',
      'https://slicer.example/%2e',
      'https://slicer.example?',
      'https://slicer.example#',
      'https://a:b@slicer.example',
      'https://@slicer.example',
      'https://slicer.example\\@other.example',
      'https://slicer.example\n',
      'https://slicer%2eexample',
      'https://[fe80::1%25en0]',
      ' https://slicer.example',
    ]) {
      expect(parse(invalid, allowHttp: true), isNull, reason: invalid);
    }
  });

  test('HTTP requires opt-in and a literal private or loopback IP', () {
    Uri? parse(String host, {required bool allowHttp}) =>
        SlicingServerConfig.parseEndpoint(
          'http://$host:8000',
          allowInsecureHttp: allowHttp,
        );

    for (final host in [
      '10.0.0.1',
      '127.1.2.3',
      '172.16.0.1',
      '172.31.0.1',
      '192.168.0.1',
      '[::1]',
      '[0:0:0:0:0:0:0:1]',
    ]) {
      expect(parse(host, allowHttp: false), isNull, reason: host);
      expect(parse(host, allowHttp: true), isNotNull, reason: host);
    }
    for (final host in [
      'localhost',
      'slicer.local',
      '8.8.8.8',
      '169.254.1.1',
      '100.64.1.1',
      '172.15.0.1',
      '172.32.0.1',
      '127.1',
      '0177.0.0.1',
      '127.0.0.001',
      '2130706433',
      '0x7f000001',
      '127.0.0.1.',
      '[::ffff:127.0.0.1]',
      '[fe80::1]',
      '[fc00::1]',
    ]) {
      expect(parse(host, allowHttp: true), isNull, reason: host);
    }
  });

  test('token must use the bounded URL-safe alphabet', () {
    expect(SlicingServerConfig.isValidToken(token), isTrue);
    expect(SlicingServerConfig.isValidToken('x' * 32), isTrue);
    expect(SlicingServerConfig.isValidToken('x' * 256), isTrue);
    for (final invalid in [
      'x' * 31,
      'x' * 257,
      '$token=',
      '$token ',
      '$token\n',
      '$token/',
      '$token+',
      'é$token',
    ]) {
      expect(SlicingServerConfig.isValidToken(invalid), isFalse);
    }
  });

  test(
    'Android defaults to local and persists explicit engine choices',
    () async {
      final settings = SlicingServerSettings(requiredRemote: false);
      await Future.wait([settings.load(), settings.load()]);
      expect(calls, ['slicingServerRead']);
      expect(settings.useRemote, isFalse);
      await settings.save(config);
      expect(settings.useRemote, isTrue);
      final restored = SlicingServerSettings(requiredRemote: false);
      await restored.load();
      expect(restored.useRemote, isTrue);
      expect(restored.config?.token, token);
      expect(restored.config?.endpoint, config.endpoint);

      await restored.useOnDevice();
      final local = SlicingServerSettings(requiredRemote: false);
      await local.load();
      expect(local.useRemote, isFalse);
      expect(local.config?.endpoint, config.endpoint);

      await local.forget();
      expect(protectedData, isNull);
      expect(local.useRemote, isFalse);
      expect(local.config, isNull);
    },
  );

  test('iPad stays in remote mode even with a stored local choice', () async {
    final android = SlicingServerSettings(requiredRemote: false);
    await android.save(config);
    await android.useOnDevice();

    final ipad = SlicingServerSettings(requiredRemote: true);
    await ipad.load();
    expect(ipad.useRemote, isTrue);
    expect(ipad.config?.endpoint, config.endpoint);
    await expectLater(ipad.useOnDevice(), throwsStateError);
    await ipad.forget();
    expect(ipad.useRemote, isTrue);
    expect(ipad.config, isNull);
  });

  test('failed storage reads cannot downgrade a saved engine choice', () async {
    storageUnavailable = true;
    final settings = SlicingServerSettings(requiredRemote: false);
    await settings.load();
    expect(settings.storageUnavailable, isTrue);
    expect(settings.useRemote, isTrue);
    expect(settings.config, isNull);

    await expectLater(settings.save(config), throwsA(isA<PlatformException>()));
    expect(settings.config, isNull);
    storageUnavailable = false;
    await settings.save(config);
    expect(settings.storageUnavailable, isFalse);
    expect(settings.config?.endpoint, config.endpoint);
  });

  test('persisted HTTP config without opt-in fails closed', () async {
    protectedData = jsonEncode({
      'version': 1,
      'useRemote': true,
      'endpoint': 'http://192.168.1.10:8443',
      'token': token,
      'allowInsecureHttp': false,
    });
    final settings = SlicingServerSettings(requiredRemote: false);
    await settings.load();
    expect(settings.config, isNull);
    expect(settings.useRemote, isTrue);
    expect(settings.storageUnavailable, isTrue);
  });

  testWidgets('a saved token is masked and stays bound to its origin', (
    tester,
  ) async {
    final settings = SlicingServerSettings(requiredRemote: true);
    await settings.save(config);
    final probes = <SlicingServerConfig>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SlicingServerPreferences(
            settings: settings,
            probe: (draft) async {
              probes.add(draft);
              throw StateError(draft.token);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Use a self-hosted slicing server'), findsNothing);
    expect(find.text('https://slicer.example:8443/v1/source'), findsOneWidget);
    final tokenField = find.byKey(const Key('slicing-server-token'));
    expect(tester.widget<TextField>(tokenField).obscureText, isTrue);
    expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);

    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(probes.single.endpoint, config.endpoint);
    expect(probes.single.token, token);
    expect(settings.useRemote, isTrue);
    expect(find.textContaining(token), findsNothing);

    final endpoint = find.byKey(const Key('slicing-server-url'));
    await tester.enterText(endpoint, 'https://other.example');
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(probes, hasLength(1));
    expect(find.textContaining('Enter a token'), findsOneWidget);
    expect(settings.config?.endpoint, config.endpoint);

    await tester.enterText(tokenField, 'x' * 32);
    await tester.enterText(endpoint, 'https://third.example');
    expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);
  });
}
