import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/printer_setup_wizard.dart';
import 'package:plate_studio/features/studio/studio_screen.dart';
import 'package:plate_studio/l10n/language.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

import 'remote_test_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'the independent client connects and opens first-run printer setup',
    (tester) async {
      final config = remoteTestConfig();
      final settings = SlicingServerSettings.instance;
      expect(PrinterProfile.values, isEmpty);
      await settings.load();
      expectBlankServerSettings(settings);
      final docs = await getApplicationDocumentsDirectory();
      expect(
        await File('${docs.path}/printer-setup.json').exists(),
        isFalse,
        reason: 'Use a disposable simulator before completing printer setup.',
      );
      addTearDown(() => forgetTestServer(settings));

      final language = LanguagePreference(initial: 'en');
      addTearDown(language.dispose);
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      try {
        await tester.pumpWidget(PlateStudioApp(language: language));
        final setup = find.byKey(const Key('setup-slicing-server'));
        await _waitFor(tester, setup);
        expect(find.byType(StudioScreen), findsNothing);
        expect(find.byType(PrinterSetupWizardDialog), findsNothing);
        await tester.tap(setup);
        await tester.pumpAndSettle();
        expect(find.text('Settings'), findsOneWidget);

        final url = find.byKey(const Key('slicing-server-url'));
        await tester.ensureVisible(url);
        await tester.enterText(url, config.endpoint.toString());
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();

        if (config.allowInsecureHttp) {
          final http = find.text('Allow unencrypted HTTP to a local IP');
          await tester.ensureVisible(http);
          await tester.tap(http);
          await tester.pump();
        }

        final token = find.byKey(const Key('slicing-server-token'));
        await tester.ensureVisible(token);
        expect(
          tester
              .widget<EditableText>(
                find.descendant(of: token, matching: find.byType(EditableText)),
              )
              .obscureText,
          isTrue,
        );
        await tester.enterText(token, config.token);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        tester.testTextInput.log.clear();

        final testConnection = find.text('Test connection');
        await tester.ensureVisible(testConnection);
        await tester.tap(testConnection);
        await _waitFor(tester, find.text('Connected to the slicing server.'));
        expect(settings.config == null, isTrue);

        final save = find.text('Save');
        await tester.ensureVisible(save);
        await tester.tap(save);
        await _waitFor(tester, find.text('Slicing server settings saved.'));
        expect(settings.config?.endpoint, config.endpoint);
        expect(settings.config?.allowInsecureHttp, config.allowInsecureHttp);
        expect(settings.config?.token == config.token, isTrue);

        await tester.tap(find.byTooltip('Close'));
        await _waitFor(
          tester,
          find.byType(PrinterSetupWizardDialog),
          timeout: const Duration(seconds: 90),
        );
        expect(find.byType(StudioScreen), findsOneWidget);
        expect(find.text('Welcome to Mobile Slicer'), findsOneWidget);
        expect(setup, findsNothing);
        expect(PrinterProfile.values, hasLength(1209));
        final bar = find.byKey(const Key('desktop-prepare-toolbar'));
        expect(bar, findsOneWidget);
        final positions = <double>[];
        for (final tip in [
          'Import',
          'Text shape',
          'Add plate',
          'Move',
          'Rotate',
          'Scale',
        ]) {
          final button = find.descendant(
            of: bar,
            matching: find.byTooltip(tip),
          );
          expect(button, findsOneWidget);
          expect(tester.getSize(button).shortestSide, greaterThanOrEqualTo(44));
          positions.add(tester.getCenter(button).dx);
        }
        expect(positions, orderedEquals([...positions]..sort()));
        expect(await File('${docs.path}/printer-setup.json').exists(), isFalse);
      } finally {
        tester.testTextInput.log.clear();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    skip: !storeClient || !isolatedRemoteTest || !Platform.isIOS,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  final timer = Stopwatch()..start();
  while (finder.evaluate().isEmpty && timer.elapsed < timeout) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(finder, findsOneWidget);
}
