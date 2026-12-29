import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/features/studio/printer_setup_wizard.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/studio_screen.dart';
import 'package:plate_studio/l10n/language.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

import 'remote_test_fixture.dart';

const _isolatedDiscovery = bool.fromEnvironment('ISOLATED_DISCOVERY_TEST');
const _fixturePin = String.fromEnvironment('DISCOVERY_TEST_FINGERPRINT');
const _fixtureOrigin = String.fromEnvironment('DISCOVERY_TEST_ORIGIN');
const _approvalPort = int.fromEnvironment('DISCOVERY_TEST_APPROVAL_PORT');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'pairs by Bonjour and slices a cube with the discovered desktop helper',
    (tester) async {
      expect(SlicingServerIdentity.isDigest(_fixturePin), isTrue);
      expect(_approvalPort, inInclusiveRange(1, 65535));
      final origin = Uri.parse(_fixtureOrigin);
      expect(origin.scheme, 'https');
      expect(SlicingServerConfig.isPrivateIpv4(origin.host), isTrue);

      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      final language = LanguagePreference(initial: 'en');
      addTearDown(language.dispose);
      StudioController? onDeviceStudio;
      try {
        final Finder pair;
        if (storeClient) {
          await tester.pumpWidget(PlateStudioApp(language: language));
          pair = find.byKey(const Key('pair-slicing-server'));
          await _waitFor(tester, pair);
          expect(
            find.text('Connect this iPad to Mobile Slicer Helper.'),
            findsOneWidget,
          );
        } else {
          onDeviceStudio = StudioController();
          await onDeviceStudio.initialize();
          expect(onDeviceStudio.error, isNull);
          await tester.pumpWidget(
            PlateStudioApp(controller: onDeviceStudio, language: language),
          );
          await tester.pumpAndSettle();
          expect(find.byType(StudioScreen), findsOneWidget);
          expect(find.byKey(const Key('setup-slicing-server')), findsNothing);
          await tester.tap(find.byKey(const Key('app-preferences')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('preferences-slicing-server')));
          await tester.pumpAndSettle();
          pair = await revealSlicingSetting(
            tester,
            find.text('Find a computer'),
          );
        }

        final visiblePair = pair.hitTestable();
        expect(visiblePair, findsOneWidget);
        await tester.tap(visiblePair);
        final candidate = find.byKey(
          const ValueKey(('slicing-server-candidate', _fixturePin)),
        );
        await _waitFor(
          tester,
          candidate,
          description: 'the pinned fixture advertised through Bonjour',
        );
        await tester.ensureVisible(candidate);
        await tester.pump();
        final visibleCandidate = candidate.hitTestable();
        expect(visibleCandidate, findsOneWidget);
        await tester.tap(visibleCandidate);
        final verification = find.byKey(
          const Key('slicing-server-pairing-code'),
        );
        await _waitFor(tester, verification);
        final code = tester.widget<Text>(verification).data!;
        expect(RegExp(r'^\d{6}$').hasMatch(code), isTrue);
        expect(settings.config, isNull);
        await _confirmMatchingTestCode(code);

        if (storeClient) {
          await _waitFor(
            tester,
            find.byType(PrinterSetupWizardDialog),
            timeout: const Duration(seconds: 70),
          );
        } else {
          await _waitFor(tester, find.text('Computer paired.'));
          await tester.tap(find.byTooltip('Close'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(StudioScreen), findsOneWidget);
        expect(settings.useRemote, isTrue);
        final config = settings.config!;
        expect(config.identity?.fingerprint == _fixturePin, isTrue);
        expect(config.endpoint == origin, isTrue);
        expect(
          await RemoteEngine.probe(config),
          startsWith('OrcaSlicer 2.5.4'),
        );

        final restored = SlicingServerSettings();
        addTearDown(restored.dispose);
        await restored.load();
        expect(restored.useRemote, isTrue);
        expect(restored.config?.identity?.fingerprint == _fixturePin, isTrue);
        expect(restored.config?.token == config.token, isTrue);

        final studio = onDeviceStudio ?? StudioController();
        if (onDeviceStudio == null) {
          addTearDown(studio.dispose);
          await studio.initialize();
        }
        expect(studio.error, isNull);
        studio.demo();
        studio.editObject(name: 'Test cube', scale: List.filled(3, 2 / 3));
        final bounds = studio.objects.single.bounds;
        for (var axis = 0; axis < 3; axis++) {
          expect(bounds[axis + 3] - bounds[axis], closeTo(20, 0.001));
        }
        await studio.slice();
        expect(studio.error, isNull);
        expect(studio.progress, 1);
        expect(studio.toolpath!.layers.length, greaterThan(20));
        final gcode = await File(studio.output!).readAsString();
        expect(RegExp(r'^G1 .*E', multiLine: true).hasMatch(gcode), isTrue);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await forgetTestServer(settings);
      }
    },
    skip: !_isolatedDiscovery || !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}

Future<void> _confirmMatchingTestCode(String code) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.postUrl(
      Uri(
        scheme: 'http',
        host: InternetAddress.loopbackIPv4.address,
        port: _approvalPort,
        path: '/confirm',
      ),
    );
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    final body = utf8.encode(jsonEncode({'pin': _fixturePin, 'code': code}));
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close().timeout(const Duration(seconds: 5));
    expect(
      response.statusCode,
      HttpStatus.noContent,
      reason: 'The test helper must confirm the pending matching code.',
    );
    await response.drain<void>();
  } finally {
    client.close(force: true);
  }
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  String? description,
  Duration timeout = const Duration(seconds: 25),
}) async {
  final timer = Stopwatch()..start();
  while (finder.evaluate().isEmpty && timer.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder.evaluate().length, 1, reason: description);
}
