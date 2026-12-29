import 'dart:ffi';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/model_file_format.dart';
import 'package:plate_studio/features/studio/printer_setup_wizard.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/l10n/language.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/printer_selection.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicer_engine.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

import 'remote_test_fixture.dart';

const _projectName = 'Remote 20 mm cube project';
const _cubeName = '20 mm cube';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final mobile = Platform.isIOS || Platform.isAndroid;

  testWidgets(
    'opens printer setup and slices a 20 mm cube on the device without a helper',
    (tester) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);

      final dir = await Directory.systemTemp.createTemp('on-device-slicing-');
      addTearDown(() => dir.delete(recursive: true));
      final setup = PrinterSetupStore(File('${dir.path}/setup.json'));
      final studio = StudioController(setupStore: setup);
      final language = LanguagePreference(initial: 'en');
      addTearDown(language.dispose);
      var studioMounted = false;
      try {
        await studio.initialize();
        expect(studio.error, isNull);
        expect(studio.fields.length, greaterThan(300));
        expect(studio.needsSlicingServer, isFalse);
        expect(
          await SlicerEngine().engineVersion(),
          startsWith('OrcaSlicer 2.5.4'),
        );
        studioMounted = true;
        await tester.pumpWidget(
          PlateStudioApp(
            controller: studio,
            language: language,
            showFirstRunWizard: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(PrinterSetupWizardDialog), findsOneWidget);
        expect(find.byKey(const Key('setup-slicing-server')), findsNothing);
        await tester.tap(find.text('Skip (use default)'));
        await tester.pumpAndSettle();
        await _waitUntil(tester, () => !studio.busy);
        expect(studio.needsPrinterSetup, isFalse);
        expect(studio.error, isNull);

        _addCube(studio);
        await tester.pump();
        await _sliceInStudio(tester, studio);
        await _expectSlice(studio);
        expect(studio.selectedTab, 1);
        expectBlankServerSettings(settings);
      } finally {
        if (studioMounted) {
          await tester.pumpWidget(const SizedBox.shrink());
        } else {
          studio.dispose();
        }
      }
    },
    skip: !mobile || storeClient,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  // Use only a disposable simulator or emulator and a disposable server token.
  testWidgets(
    'slices a 20 mm cube through the configured engine and rejects bad credentials',
    (tester) async {
      final config = remoteTestConfig();
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);

      final library = Platform.isIOS
          ? DynamicLibrary.process()
          : DynamicLibrary.open('libplate_bambu.so');
      expect(library.providesSymbol('bs_cloud'), isFalse);
      expect(library.providesSymbol('bs_network'), isFalse);

      expect(library.providesSymbol('bs_job_create'), !storeClient);
      expect(library.providesSymbol('bs_workspace'), !storeClient);

      final remote = StudioController();
      final language = LanguagePreference(initial: 'en');
      addTearDown(language.dispose);
      var studioMounted = false;
      try {
        if (storeClient) {
          await expectLater(
            SlicerEngine().engineVersion(),
            throwsA(same(serverRequired)),
          );
          _addCube(remote);
          expect(remote.needsSlicingServer, isTrue);
          await remote.slice();
          expect(remote.error, serverRequired.message);
          _expectNoSlice(remote);
          remote.newProject();
          await settings.save(config);
          await remote.initialize();
        } else {
          await remote.initialize();
          expect(remote.needsSlicingServer, isFalse);
          studioMounted = true;
          await tester.pumpWidget(
            PlateStudioApp(controller: remote, language: language),
          );
          await tester.pumpAndSettle();
          await _chooseHelper(tester, config);
          await _waitUntil(tester, () => !remote.busy);
        }

        final reloaded = SlicingServerSettings();
        try {
          await reloaded.load();
          expect(reloaded.storageUnavailable, isFalse);
          expect(reloaded.useRemote, isTrue);
          expect(reloaded.config?.endpoint, config.endpoint);
          expect(reloaded.config?.allowInsecureHttp, config.allowInsecureHttp);
          expect(
            reloaded.config?.token == config.token,
            isTrue,
            reason: 'The token must reload from protected storage.',
          );
          expect(
            await SlicerEngine(settings: reloaded).engineVersion(),
            startsWith('OrcaSlicer 2.5.4'),
          );
        } finally {
          reloaded.dispose();
        }

        expect(remote.error, isNull);
        expect(remote.printer.id, 'p1s');
        expect(remote.processName, isNotEmpty);
        _addCube(remote);
        await remote.slice();
        await _expectSlice(remote);

        remote.projectName = _projectName;
        remote.setSetting('wall_loops', '4');
        final saved = await remote.saveProject();
        expect(remote.error, isNull);
        expect(saved, isNotNull);
        remote.newProject();
        remote.setSetting('wall_loops', '3');
        expect(remote.objects, isEmpty);
        await remote.importFiles([XFile(saved!)]);
        expect(remote.error, isNull);
        expect(remote.projectName, _projectName);
        expect(remote.printer.id, 'p1s');
        expect(remote.setting('wall_loops'), '4');
        _expectCube(remote);

        final differentFirstCharacter = config.token.startsWith('A')
            ? 'B'
            : 'A';
        await settings.save(
          SlicingServerConfig(
            endpoint: config.endpoint,
            token: '$differentFirstCharacter${config.token.substring(1)}',
            allowInsecureHttp: config.allowInsecureHttp,
          ),
        );
        await remote.slice();
        expect(remote.error, 'The slicing server rejected the access token.');
        expect(settings.useRemote, isTrue);
        _expectNoSlice(remote);

        if (!storeClient) {
          await _openSlicingSettings(tester);
          if (Platform.isIOS) {
            await _tapSlicingSetting(
              tester,
              find.byKey(const Key('select-on-device-slicing')),
            );
          } else {
            await _tapSlicingSetting(tester, _helperSwitch);
            await _tapSlicingSetting(tester, find.text('Save'));
          }
          await _waitUntil(tester, () => !settings.useRemote);
          await _tap(tester, find.byTooltip('Close'));
          await _waitUntil(tester, () => !remote.busy);
          final local = SlicingServerSettings();
          try {
            await local.load();
            expect(local.storageUnavailable, isFalse);
            expect(local.useRemote, isFalse);
            expect(local.config?.endpoint, config.endpoint);
          } finally {
            local.dispose();
          }
          expect(remote.needsSlicingServer, isFalse);
          _expectCube(remote);
          remote.setTab(0);
          await tester.pumpAndSettle();
          await _sliceInStudio(tester, remote);
          await _expectSlice(remote);
        }
      } finally {
        if (studioMounted) {
          await tester.pumpWidget(const SizedBox.shrink());
        } else {
          remote.dispose();
        }
        await forgetTestServer(settings);
      }
    },
    skip: !isolatedRemoteTest || !mobile,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

final _helperSwitch = find.text('Use a self-hosted slicing server');

Future<void> _openSlicingSettings(WidgetTester tester) async {
  await _tap(tester, find.byKey(const Key('app-preferences')));
  await tester.pumpAndSettle();
  await _tap(tester, find.byKey(const Key('preferences-slicing-server')));
  await tester.pumpAndSettle();
}

Future<void> _chooseHelper(
  WidgetTester tester,
  SlicingServerConfig config,
) async {
  tester.testTextInput.register();
  try {
    await _openSlicingSettings(tester);
    final url = find.byKey(const Key('slicing-server-url'));
    expect(url, findsNothing);
    await _tapSlicingSetting(tester, _helperSwitch);
    if (config.allowInsecureHttp) {
      await _tapSlicingSetting(
        tester,
        find.text('Allow unencrypted HTTP to a local IP'),
      );
    }

    final visibleUrl = await revealSlicingSetting(
      tester,
      url,
      scrollUp: config.allowInsecureHttp,
    );
    await tester.enterText(visibleUrl, config.endpoint.toString());
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    final token = await revealSlicingSetting(
      tester,
      find.byKey(const Key('slicing-server-token')),
    );
    await tester.enterText(token, config.token);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    tester.testTextInput.log.clear();

    await _tapSlicingSetting(tester, find.text('Test connection'));
    await _waitUntil(
      tester,
      () => find.text('Connected to the slicing server.').evaluate().isNotEmpty,
    );
    expect(SlicingServerSettings.instance.useRemote, isFalse);
    await _tapSlicingSetting(tester, find.text('Save'));
    await _waitUntil(tester, () => SlicingServerSettings.instance.useRemote);
    await _tap(tester, find.byTooltip('Close'));
  } finally {
    tester.testTextInput.log.clear();
    tester.testTextInput.unregister();
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  final visible = finder.hitTestable();
  expect(visible, findsOneWidget);
  await tester.tap(visible);
  await tester.pump();
}

Future<void> _tapSlicingSetting(WidgetTester tester, Finder finder) async {
  final visible = await revealSlicingSetting(tester, finder);
  await tester.tap(visible);
  await tester.pump();
}

Future<void> _sliceInStudio(
  WidgetTester tester,
  StudioController studio,
) async {
  await _tap(tester, find.text('Slice plate'));
  await _waitUntil(tester, () => !studio.busy);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready() && elapsed.elapsed < const Duration(seconds: 90)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(ready(), isTrue);
  await tester.pumpAndSettle();
}

void _addCube(StudioController controller) {
  controller.demo();
  controller.editObject(name: _cubeName, scale: List.filled(3, 2 / 3));
  _expectCube(controller);
}

void _expectCube(StudioController controller) {
  final cube = controller.objects.single;
  expect(cube.name, _cubeName);
  expect(cube.mesh.triangleCount, 12);
  final bounds = cube.bounds;
  for (var axis = 0; axis < 3; axis++) {
    expect(bounds[axis + 3] - bounds[axis], closeTo(20, 0.001));
  }
}

Future<void> _expectSlice(StudioController controller) async {
  expect(controller.error, isNull);
  expect(controller.progress, 1);
  expect(controller.output, isNotNull);
  expect(controller.printPackage, isNotNull);
  expect(controller.toolpath, isNotNull);
  expect(controller.toolpath!.layers.length, greaterThan(20));
  expect(controller.toolpath!.segments, greaterThan(100));

  final gcode = await File(controller.output!).readAsString();
  expect(gcode.contains('; generated by Mobile Slicer '), isTrue);
  expect(RegExp(r'^G1 .*E', multiLine: true).hasMatch(gcode), isTrue);

  final package = await File(controller.printPackage!).readAsBytes();
  expect(package.length, greaterThan(1000));
  expect(ModelFileFormat.detect(bytes: package)?.extension, '3mf');
  expect(
    String.fromCharCodes(package).contains('Metadata/plate_1.gcode'),
    isTrue,
  );
}

void _expectNoSlice(StudioController controller) {
  expect(controller.output, isNull);
  expect(controller.printPackage, isNull);
  expect(controller.toolpath, isNull);
  expect(controller.plateSlices, isEmpty);
}
