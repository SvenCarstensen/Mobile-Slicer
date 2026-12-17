import 'dart:ffi';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/model_file_format.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicer_engine.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

import 'remote_test_fixture.dart';

const _projectName = 'Remote 20 mm cube project';
const _cubeName = '20 mm cube';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Use only a disposable simulator or emulator and a disposable server token.
  testWidgets(
    'slices a 20 mm cube through the configured engine and rejects bad credentials',
    (_) async {
      final config = remoteTestConfig();
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);

      final library = Platform.isIOS
          ? DynamicLibrary.process()
          : DynamicLibrary.open('libplate_bambu.so');
      expect(library.providesSymbol('bs_cloud'), isFalse);
      expect(library.providesSymbol('bs_network'), isFalse);

      final engine = SlicerEngine();
      final original = StudioController();
      addTearDown(original.dispose);
      if (Platform.isIOS) {
        expect(library.providesSymbol('bs_job_create'), isFalse);
        expect(library.providesSymbol('bs_workspace'), isFalse);
        await expectLater(
          engine.engineVersion(),
          throwsA(same(serverRequired)),
        );
        // Store presets are supplied by the server, so a blank Store client
        // reaches setup before it can load a printer profile.
        if (!storeClient) await original.initialize();
        _addCube(original);
        expect(original.needsSlicingServer, isTrue);
        await original.slice();
        expect(original.error, serverRequired.message);
        _expectNoSlice(original);
      } else {
        expect(await engine.engineVersion(), startsWith('OrcaSlicer 2.5.4'));
        await original.initialize();
        expect(original.error, isNull);
        _addCube(original);
        await original.slice();
        await _expectSlice(original);
      }

      try {
        await settings.save(config);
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

        final remote = StudioController();
        addTearDown(remote.dispose);
        await remote.initialize();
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
      } finally {
        await forgetTestServer(settings);
      }
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 8)),
  );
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
