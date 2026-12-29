import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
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
    'the on-device client defaults to local and persists engine choices',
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

  test('a remote-only build ignores a stored on-device choice', () async {
    final combined = SlicingServerSettings(requiredRemote: false);
    addTearDown(combined.dispose);
    await combined.save(config);
    await combined.useOnDevice();

    final remoteOnly = SlicingServerSettings(requiredRemote: true);
    addTearDown(remoteOnly.dispose);
    await remoteOnly.load();
    expect(remoteOnly.useRemote, isTrue);
    expect(remoteOnly.config?.endpoint, config.endpoint);
    await expectLater(remoteOnly.useOnDevice(), throwsStateError);
    await remoteOnly.forget();
    expect(remoteOnly.useRemote, isTrue);
    expect(remoteOnly.config, isNull);
  });

  test(
    'an active slice keeps its helper until queued changes can run',
    () async {
      final settings = SlicingServerSettings(requiredRemote: false);
      addTearDown(settings.dispose);
      final paired = SlicingServerConfig(
        endpoint: Uri.parse('https://192.168.1.27:8443'),
        token: token,
        identity: SlicingServerIdentity(
          name: 'Test computer',
          fingerprint: 'a' * 64,
        ),
      );
      await settings.save(paired);

      final entered = Completer<void>();
      final release = Completer<void>();
      final job = settings.runWithStableSelection(() async {
        entered.complete();
        await release.future;
        expect(settings.useRemote, isTrue);
        expect(settings.config, same(paired));
      });
      await entered.future;
      final selectLocal = settings.useOnDevice();
      try {
        await Future<void>.delayed(Duration.zero);
        expect(calls, ['slicingServerRead', 'slicingServerWrite']);
      } finally {
        release.complete();
        await Future.wait([job, selectLocal]);
      }

      final restored = SlicingServerSettings(requiredRemote: false);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.useRemote, isFalse);
      expect(
        restored.config?.identity?.fingerprint,
        paired.identity!.fingerprint,
      );
    },
  );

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

  test('paired identity persists and cannot be restored as unpinned', () async {
    final settings = SlicingServerSettings(requiredRemote: true);
    final identity = SlicingServerIdentity(
      name: 'Test computer',
      fingerprint: 'a' * 64,
    );
    final paired = SlicingServerConfig(
      endpoint: Uri.parse('https://192.168.1.27:8443'),
      token: token,
      identity: identity,
    );
    await settings.save(paired);
    final restored = SlicingServerSettings(requiredRemote: true);
    await restored.load();
    expect(restored.config?.identity?.name, identity.name);
    expect(restored.config?.identity?.fingerprint, identity.fingerprint);
    expect(restored.config?.token, token);

    final stored = jsonDecode(protectedData!) as Map<String, dynamic>;
    stored.remove('identity');
    protectedData = jsonEncode(stored);
    final damaged = SlicingServerSettings(requiredRemote: true);
    await damaged.load();
    expect(damaged.config, isNull);
    expect(damaged.storageUnavailable, isTrue);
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

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('saving each slicing mode on ${platform.name} persists it', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final settings = SlicingServerSettings(requiredRemote: false);
      addTearDown(settings.dispose);
      final probes = <SlicingServerConfig>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SlicingServerPreferences(
              settings: settings,
              probe: (draft) async {
                probes.add(draft);
                return 'Fixture engine';
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final mode = find.widgetWithText(
        SwitchListTile,
        'Use a self-hosted slicing server',
      );
      final endpoint = find.byKey(const Key('slicing-server-url'));
      final tokenField = find.byKey(const Key('slicing-server-token'));
      expect(tester.widget<SwitchListTile>(mode).value, isFalse);
      expect(endpoint, findsNothing);
      expect(settings.useRemote, isFalse);

      Future<void> tap(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(mode);
      await tester.enterText(endpoint, config.endpoint.toString());
      await tester.enterText(tokenField, token);
      await tap(find.text('Test connection'));
      expect(probes.single.endpoint, config.endpoint);
      expect(probes.single.token, token);
      expect(settings.useRemote, isFalse);
      await tap(find.text('Save'));
      expect(settings.useRemote, isTrue);

      if (platform == TargetPlatform.iOS) {
        expect(find.text('Find a computer'), findsOneWidget);
        await tap(find.byKey(const Key('select-on-device-slicing')));
      } else {
        await tap(mode);
        await tap(find.text('Save'));
      }
      expect(settings.useRemote, isFalse);

      final restored = SlicingServerSettings(requiredRemote: false);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.useRemote, isFalse);
      expect(restored.config?.endpoint, config.endpoint);
      expect(restored.config?.token, token);

      await tap(mode);
      expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);
      await tap(find.text('Save'));
      expect(settings.useRemote, isTrue);
      expect(settings.config?.token, token);
    });
  }

  testWidgets('paired helper controls separate a new manual setup', (
    tester,
  ) async {
    final settings = SlicingServerSettings(requiredRemote: true);
    addTearDown(settings.dispose);
    final paired = SlicingServerConfig(
      endpoint: Uri.parse('https://192.168.1.27:8443'),
      identity: SlicingServerIdentity(
        name: 'Test computer',
        fingerprint: 'a' * 64,
      ),
      token: token,
    );
    await settings.save(paired);
    final probes = <SlicingServerConfig>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SlicingServerPreferences(
            settings: settings,
            probe: (draft) async {
              probes.add(draft);
              return 'Fixture engine';
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final endpoint = find.byKey(const Key('slicing-server-url'));
    final tokenField = find.byKey(const Key('slicing-server-token'));
    final http = find.text('Allow unencrypted HTTP to a local IP');

    Future<void> tap(String label) async {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    expect(find.text('Paired with Test computer'), findsOneWidget);
    expect(find.text('Forget server'), findsOneWidget);
    expect(endpoint, findsNothing);
    expect(tokenField, findsNothing);
    expect(http, findsNothing);
    expect(find.text('Save'), findsNothing);
    await tap('Test connection');
    expect(probes.single, same(paired));

    await tap('Find a computer');
    expect(find.text('Pair with a computer'), findsOneWidget);
    await tap('Cancel');
    expect(settings.config, same(paired));
    expect(endpoint, findsNothing);

    await tap('Manual server setup');
    expect(tester.widget<TextField>(endpoint).controller!.text, isEmpty);
    expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(
              SwitchListTile,
              'Allow unencrypted HTTP to a local IP',
            ),
          )
          .value,
      isFalse,
    );
    await tester.enterText(endpoint, paired.endpoint.toString());
    await tap('Test connection');
    expect(probes, hasLength(1));
    expect(find.textContaining('Enter a token'), findsOneWidget);

    final replacementToken = 'm' * 32;
    await tester.enterText(tokenField, replacementToken);
    await tap('Test connection');
    expect(probes, hasLength(2));
    expect(probes.last.token, replacementToken);
    expect(probes.last.identity, isNull);
    expect(settings.config, same(paired));

    storageUnavailable = true;
    await tap('Save');
    expect(
      find.text('Could not save the protected server settings.'),
      findsOneWidget,
    );
    expect(settings.config, same(paired));
    await tap('Cancel');
    expect(endpoint, findsNothing);
    expect(tokenField, findsNothing);
    expect(settings.config, same(paired));

    storageUnavailable = false;
    await tap('Manual server setup');
    expect(tester.widget<TextField>(endpoint).controller!.text, isEmpty);
    expect(tester.widget<TextField>(tokenField).controller!.text, isEmpty);
    await tester.enterText(endpoint, paired.endpoint.toString());
    await tester.enterText(tokenField, replacementToken);
    await tap('Save');
    expect(settings.config?.token, replacementToken);
    expect(settings.config?.identity, isNull);
    expect(find.text('Paired with Test computer'), findsNothing);
  });
}
