import 'dart:convert';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/services/slicer_engine.dart';
import 'package:plate_studio/services/workspace_engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const api = WorkspaceEngine();

  testWidgets('the loaded app exports the complete Flutter C ABI', (_) async {
    final library = NativeBindings().library;
    for (final name in const [
      'bs_job_create',
      'bs_job_run',
      'bs_job_cancel',
      'bs_job_progress',
      'bs_job_error',
      'bs_job_result',
      'bs_job_destroy',
      'bs_engine_version',
      'bs_workspace',
      'bs_network',
      'bs_cloud',
    ]) {
      expect(library.providesSymbol(name), isTrue, reason: name);
    }
    final sources = jsonDecode(
      await rootBundle.loadString('assets/profiles/sources.json'),
    );
    final engine = SlicerEngine().version;
    final revision = (sources['commit'] as String).substring(0, 8);
    expect(engine, startsWith("OrcaSlicer ${sources['version']} ($revision)"));
    expect(engine, endsWith('Mobile Slicer 0.4.2'));
  });

  Future<Directory> fixture() async {
    final dir = await Directory.systemTemp.createTemp('engine-contract-');
    addTearDown(() => dir.delete(recursive: true));
    await File(
      '${dir.path}/profile.json',
    ).writeAsString(await rootBundle.loadString('assets/profiles/p1s.json'));
    return dir;
  }

  testWidgets('3MF keeps distinct root and modifier settings across imports', (
    _,
  ) async {
    final dir = await fixture();
    final stl = File('${dir.path}/cube.stl');
    await stl.writeAsBytes(MeshData.demo().toBinaryStl(1, 0, 256));
    final path = '${dir.path}/volumes.3mf';
    await api.call({
      'operation': 'project',
      'profile': '${dir.path}/profile.json',
      'path': path,
      'objects': [
        {
          'path': stl.path,
          'id': 'root',
          'settings': {'wall_loops': '3'},
        },
        {
          'path': stl.path,
          'parentId': 'root',
          'volumeType': 'modifier',
          'settings': {'wall_loops': '6'},
        },
      ],
    });
    for (var i = 0; i < 2; i++) {
      final result = await api.call({
        'operation': 'import',
        'path': path,
        'ignoreTablet': true,
        'directory': '${dir.path}/import-$i',
      });
      final objects = (result['objects'] as List).cast<Map>();
      expect(objects, hasLength(2));
      final root = objects.singleWhere((o) => o['volumeType'] == 'part');
      final modifier = objects.singleWhere(
        (o) => o['volumeType'] == 'modifier',
      );
      expect(root['settings']['wall_loops'], '3');
      expect(modifier['settings']['wall_loops'], '6');
      expect(modifier['parentId'], root['id']);
    }
  });

  testWidgets(
    'exported tablet metadata omits private fields and share copies expire',
    (_) async {
      final dir = await fixture();
      final controller = StudioController();
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.error, isNull);
      controller.demo();
      controller.baseProfile = {
        ...controller.baseProfile,
        'printhost_apikey': 'private-fixture',
        'flashforge_serial_number': 'private-fixture',
        'unrecognized_metadata': 'private-fixture',
      };
      controller.overrides = {
        'printhost_password': 'private-fixture',
        'wall_loops': '4',
      };
      final saved = await controller.saveProject();
      expect(controller.error, isNull);
      expect(saved, isNotNull);
      final project = await api.call({
        'operation': 'import',
        'path': saved,
        'directory': '${dir.path}/sanitized',
      });
      expect(jsonEncode(project['tablet']), isNot(contains('private-fixture')));
      expect(project['tablet']['settings']['wall_loops'], '4');
      expect(File(saved!).existsSync(), isTrue);
      await controller.finishShare(saved);
      expect(File(saved).existsSync(), isFalse);
    },
  );

  testWidgets('a malformed workspace request does not poison the next call', (
    _,
  ) async {
    final dir = await fixture();
    await expectLater(
      api.call({'operation': 'unsupported'}),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Unknown workspace operation'),
        ),
      ),
    );
    final result = await api.call({
      'operation': 'validate_profile',
      'profile': '${dir.path}/profile.json',
    });
    expect(result['model'], contains('P1S'));
    expect(result['nozzles'], contains(.4));
  });

  testWidgets('reject concurrent slices, cancel, then reuse the same engine', (
    _,
  ) async {
    final dir = await fixture();
    final engine = SlicerEngine();
    final vertices = MeshData.demo().transformed(1, 0, 256);
    final output = File('${dir.path}/retry.gcode');
    final progress = <double>[];
    Future<String> run() => engine.slice(
      vertices,
      '${dir.path}/profile.json',
      '{}',
      output.path,
      progress.add,
    );
    final cancelled = expectLater(run(), throwsA(isA<SlicingCancelled>()));
    final duplicate = expectLater(run(), throwsStateError);
    engine.cancel();
    await Future.wait([cancelled, duplicate]);
    expect(output.existsSync(), isFalse);
    expect(progress, isNot(contains(1)));
    expect(await run(), output.path);
    expect(progress.last, 1);
    expect(
      await output.readAsString(),
      contains('; generated by Mobile Slicer '),
    );
  });
}
