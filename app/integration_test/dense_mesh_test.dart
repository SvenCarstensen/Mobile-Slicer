import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/paint_selection.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/platform/model_viewport.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

import 'remote_test_fixture.dart';

const _divisions = 290;
const _triangles = 12 * _divisions * _divisions;

// Generate a closed binary STL in strips so the fixture itself does not
// compete with the importer for an additional full copy of the model.
Future<File> _denseCube(Directory dir) async {
  final file = File('${dir.path}/dense-cube.stl');
  final out = await file.open(mode: FileMode.write);
  try {
    final header = ByteData(84)..setUint32(80, _triangles, Endian.little);
    await out.writeFrom(header.buffer.asUint8List());
    final row = ByteData(100 * _divisions);
    final bytes = row.buffer.asUint8List();
    for (var face = 0; face < 6; face++) {
      final axis = face ~/ 2;
      for (var i = 0; i < _divisions; i++) {
        var offset = 0;
        void vertex(int u, int v) {
          row.setFloat32(offset + axis * 4, face.isOdd ? 20 : 0, Endian.little);
          row.setFloat32(
            offset + (axis + 1) % 3 * 4,
            u * 20 / _divisions,
            Endian.little,
          );
          row.setFloat32(
            offset + (axis + 2) % 3 * 4,
            v * 20 / _divisions,
            Endian.little,
          );
          offset += 12;
        }

        for (var j = 0; j < _divisions; j++) {
          for (var t = 0; t < 2; t++) {
            row.setFloat32(
              offset + axis * 4,
              face.isOdd ? 1 : -1,
              Endian.little,
            );
            offset += 12;
            vertex(i, j);
            if ((t == 0) == face.isOdd) {
              vertex(i + 1 - t, j + t);
              vertex(i + 1, j + 1);
            } else {
              vertex(i + 1, j + 1);
              vertex(i + 1 - t, j + t);
            }
            offset += 2;
          }
        }
        await out.writeFrom(bytes);
      }
    }
  } finally {
    await out.close();
  }
  return file;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'imports, renders, paints and slices all 1,009,200 triangles of a 20 mm cube',
    (tester) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }
      final dir = await Directory.systemTemp.createTemp('dense-cube-');
      addTearDown(() => dir.delete(recursive: true));
      final controller = StudioController();
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.error, isNull);
      final file = await _denseCube(dir);
      expect(await file.length(), 84 + 50 * _triangles);
      await controller.importFiles([XFile(file.path)]);
      expect(controller.error, isNull);
      final cube = controller.objects.single;
      expect(cube.mesh.triangleCount, _triangles);
      expect(controller.renderedMesh?.triangleCount, _triangles);
      expect(controller.takeImportWarning(), contains('500,000'));
      expect(controller.takeImportWarning(), isNull);
      final bounds = cube.bounds;
      for (var axis = 0; axis < 3; axis++) {
        expect(bounds[axis + 3] - bounds[axis], closeTo(20, 0.001));
      }
      Widget viewport(bool labels) => MaterialApp(
        home: Scaffold(
          body: ModelViewport(
            mesh: controller.renderedMesh,
            objects: controller.viewportObjects,
            selectedId: controller.selectedId,
            selectedIds: controller.selectedIds,
            scale: 1,
            rotation: 0,
            bed: controller.printer.bed,
            depth: controller.printer.depth,
            bedShape: controller.printer.localBedShape,
            revision: controller.revision,
            cameraReset: 0,
            showLabels: labels,
          ),
        ),
      );
      await tester.pumpWidget(viewport(false));
      await tester.pumpAndSettle();
      await tester.pumpWidget(viewport(true));
      await tester.pumpAndSettle();
      // The Android TextureView composites asynchronously. Allow a software
      // emulator to present a frame before starting the native job.
      if (Platform.isAndroid) {
        for (var i = 0; i < 24; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }
      debugPrint('Dense mesh in the native viewport');
      controller.configurePaint(
        tool: 'seam',
        selection: PaintSelection.smartFill,
        angle: 30,
        value: 1,
      );
      final filled = await controller.paintRegion(
        cube.id,
        0,
        controller.paintTool,
        controller.paintValue,
        controller.revision,
        controller.paintConfiguration,
      );
      expect(filled, isTrue);
      final painted = controller.objects.single;
      expect(painted.paint['seam'], hasLength(_triangles ~/ 6));
      expect(painted.paintJson['seam'], isA<String>());
      await tester.pumpWidget(viewport(true));
      await tester.pumpAndSettle();
      await controller.slice();
      await tester.pumpAndSettle();
      expect(find.text('The 3D view could not be updated.'), findsNothing);
      expect(tester.takeException(), isNull);
      expect(controller.error, isNull);
      expect(controller.objects.single.mesh, same(cube.mesh));
      expect(controller.toolpath!.layers.length, greaterThan(20));
      expect(controller.toolpath!.segments, greaterThan(100));
      expect(await File(controller.output!).length(), greaterThan(1000));
      expect(await File(controller.printPackage!).length(), greaterThan(1000));
      await tester.pumpWidget(const SizedBox.shrink());
      final project = await controller.saveProject();
      expect(controller.error, isNull);
      controller.newProject();
      await controller.importFiles([XFile(project!)]);
      expect(controller.error, isNull);
      final restored = controller.objects.single;
      expect(restored.mesh.triangleCount, _triangles);
      expect(restored.paintJson['seam'] == painted.paintJson['seam'], isTrue);
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
