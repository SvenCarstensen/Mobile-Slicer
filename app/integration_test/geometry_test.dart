import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/services/workspace_engine.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/scene.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native cut, split, boolean solids and extruded text',
    (tester) async {
      const api = WorkspaceEngine();
      final dir = await (await getTemporaryDirectory()).createTemp(
        'geometry-test-',
      );
      addTearDown(() => dir.delete(recursive: true));
      Future<Map<String, dynamic>> run(
        String action,
        Map<String, Object?> options,
      ) async {
        final out = await dir.createTemp('$action-');
        return api.call({
          'operation': 'geometry',
          'action': action,
          'directory': out.path,
          ...options,
        });
      }

      final cube = await run('cube', {'size': 20.0, 'height': 20.0});
      final raw = (cube['objects'] as List).single as Map;
      expect((raw['volume'] as num).abs(), closeTo(8000, 1));
      final cut = await run('cut', {'path': raw['path'], 'z': 10.0});
      expect(cut['objects'], hasLength(2));
      for (final part in cut['objects']) {
        expect((part['volume'] as num).abs(), closeTo(4000, 1));
      }
      final mesh = MeshData.fromStl(
        await File(raw['path']).readAsBytes(),
        'cube',
      );
      final other = File('${dir.path}/shifted.stl');
      await other.writeAsBytes(
        binaryStl(
          SceneObject(
            id: 'b',
            name: 'b',
            mesh: mesh,
            position: [20, 10, 0],
          ).transformed(),
        ),
      );
      final disjoint = File('${dir.path}/disjoint.stl');
      await disjoint.writeAsBytes(
        binaryStl(
          Float32List.fromList([
            ...SceneObject(
              id: 'a',
              name: 'a',
              mesh: mesh,
              position: [10, 10, 0],
            ).transformed(),
            ...SceneObject(
              id: 'b',
              name: 'b',
              mesh: mesh,
              position: [50, 10, 0],
            ).transformed(),
          ]),
        ),
      );
      final pieces = await run('split', {'path': disjoint.path});
      expect(pieces['objects'], hasLength(2));
      for (final piece in pieces['objects']) {
        expect((piece['volume'] as num).abs(), closeTo(8000, 1));
      }
      for (final operation in {
        'union': 12000,
        'difference': 4000,
        'intersection': 4000,
      }.entries) {
        final output = await run(operation.key, {
          'path': raw['path'],
          'other': other.path,
        });
        final volume = (output['objects'] as List).fold<double>(
          0,
          (n, p) => n + (p['volume'] as num).abs().toDouble(),
        );
        expect(volume, closeTo(operation.value, 2));
      }
      final text = await run('text', {
        'text': 'B8',
        'size': 20.0,
        'height': 2.0,
      });
      expect((text['objects'] as List).first['triangles'], greaterThan(30));
      expect((text['objects'] as List).first['volume'], greaterThan(1));
      for (final shape in ['sphere', 'cylinder']) {
        final output = await run(shape, {'size': 20.0, 'height': 20.0});
        expect((output['objects'] as List).first['volume'], greaterThan(100));
      }
      await expectLater(
        run('cut', {'path': raw['path'], 'z': -1.0}),
        Platform.isIOS && SlicingServerSettings.instance.useRemote
            ? throwsA(isA<RemoteEngineError>())
            : throwsStateError,
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
