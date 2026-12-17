import 'package:plate_studio/services/bambu/lan.dart';
import 'dart:io';
import 'package:plate_studio/domain/object_transform.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/workspace_engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'painting reaches original slicer and all annotation types survive 3MF',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      await c.geometryAction('cube', size: 12, height: 8);
      expect(c.error, isNull);
      final material = c.filaments.firstWhere(
        (p) => p['name'] == c.filamentName,
      );
      await c.setFilament(material, 1);
      expect(c.error, isNull);
      c.setSetting('enable_prime_tower', '0');
      final id = c.selectedId!;
      for (final tool in ['material', 'support', 'seam', 'fuzzy']) {
        c.configurePaint(tool: tool, value: tool == 'material' ? 2 : 1);
        expect(
          c.paintFaces(id, [0, 1, 2], tool, c.paintValue, c.revision),
          isTrue,
        );
      }
      final painted = c.selection!.paint;
      final project = await c.saveProject();
      expect(c.error, isNull);
      expect(project, isNotNull);
      final nativeImport = await Directory.systemTemp.createTemp(
        'desktop-3mf-',
      );
      try {
        final standard = await const WorkspaceEngine().call({
          'operation': 'import',
          'path': project,
          'directory': nativeImport.path,
          'ignoreTablet': true,
        });
        final annotation =
            (standard['objects'] as List).single['volumeDetails'][0] as Map;
        for (final key in [
          'materialPaint',
          'supportPaint',
          'seamPaint',
          'fuzzyPaint',
        ]) {
          expect(annotation[key], true, reason: key);
        }
      } finally {
        await nativeImport.delete(recursive: true);
      }
      c.newProject();
      await c.importFiles([XFile(project!)]);
      expect(c.error, isNull);
      expect(c.selection!.paint, painted);
      await c.slice();
      expect(c.error, isNull);
      expect(
        c.toolpath!.layers
            .expand((l) => l.segments)
            .where((s) => s[7] >= 0)
            .map((s) => s[8].round())
            .toSet(),
        containsAll([0, 1]),
      );
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    'editable negative and parameter volumes affect actual toolpaths',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      await c.geometryAction('cube', size: 20, height: 10);
      expect(c.error, isNull);
      final root = c.selectedId!;
      c.setSetting('sparse_infill_density', '0%');
      await c.slice();
      expect(c.error, isNull);
      final baseline = c.toolpath!.segments;
      c.selectedTab = 0;
      c.select(root);
      await c.addVolume('modifier', size: 18, height: 9);
      expect(c.error, isNull);
      final modifier = c.selectedId!;
      c.setSetting('sparse_infill_density', '80%', perObject: true);
      await c.slice();
      expect(c.error, isNull);
      expect(c.toolpath!.segments, greaterThan(baseline));
      c.selectedTab = 0;
      c.select(modifier);
      c.remove();
      c.select(root);
      await c.addVolume('negative', shape: 'cylinder', size: 8, height: 14);
      expect(c.error, isNull);
      final negative = c.selectedId!;
      await c.slice();
      expect(c.error, isNull);
      final rootObject = c.objects.firstWhere((o) => o.id == root),
          center = rootObject.transformPivot;
      final interior = c.toolpath!.layers
          .where((l) => l.z > 3 && l.z < 7)
          .expand((l) => l.segments)
          .where((s) => s[7] >= 0);
      expect(interior, isNotEmpty);
      for (final s in interior) {
        final x = (s[0] + s[3]) / 2 - center[0],
            y = (s[1] + s[4]) / 2 - center[1];
        expect(x * x + y * y, greaterThan(14));
      }
      final project = await c.saveProject();
      expect(c.error, isNull);
      c.newProject();
      await c.importFiles([XFile(project!)]);
      expect(c.error, isNull);
      final child = c.objects.firstWhere((o) => o.volumeType == 'negative');
      expect(
        child.parentId,
        c.objects.firstWhere((o) => o.parentId == null).id,
      );
      expect(child.id, isNot(negative));
      c.select(child.id);
      c.editObject(position: [center[0] + 2, center[1], -2]);
      expect(c.selection!.position[0], center[0] + 2);
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    'oblique closed cuts, selective half and fitted connector slice',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      await c.geometryAction('cube', size: 20, height: 20);
      final origin = c.selection!.transformPivot;
      await c.geometryAction(
        'cut',
        options: {
          'origin': origin,
          'normal': [.3, .2, 1.0],
          'layFlat': true,
        },
      );
      expect(c.error, isNull);
      expect(c.objects.length, 2);
      for (final o in c.objects) {
        expect(o.bounds[2], closeTo(0, .001));
      }
      c.arrange();
      await c.slice();
      expect(c.error, isNull);
      c.newProject();
      await c.geometryAction('cube', size: 20, height: 20);
      await c.geometryAction(
        'cut',
        options: {
          'origin': c.selection!.transformPivot,
          'normal': [0, 0, 1],
          'layFlat': true,
          'connectorDiameter': 3.0,
          'connectorDepth': 3.0,
          'connectorClearance': .2,
        },
      );
      expect(c.error, isNull);
      expect(c.objects.length, 3);
      c.arrange();
      await c.slice();
      expect(c.error, isNull);
      expect(c.toolpath!.layers, isNotEmpty);
      c.newProject();
      await c.geometryAction('cube', size: 20, height: 20);
      await c.geometryAction(
        'cut',
        options: {
          'origin': c.selection!.transformPivot,
          'normal': [0, 0, 1],
          'keepLower': false,
          'keepUpper': true,
          'layFlat': true,
        },
      );
      expect(c.error, isNull);
      expect(c.objects.length, 1);
      expect(
        c.selection!.bounds[5] - c.selection!.bounds[2],
        closeTo(10, .001),
      );
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets('AMS and camera protocol builders validate without connecting', (
    tester,
  ) async {
    final api = BambuLan();
    final load = await api.call({
      'operation': 'build_control',
      'action': 'amsLoad',
      'ams': 1,
      'slot': 2,
      'current': 25,
      'temperature': 220,
      'extruder': 1,
    });
    expect(load['print']['target'], 6);
    expect(load['print']['slot_id'], 2);
    expect(load['print']['extruder_id'], 1);
    final unload = await api.call({
      'operation': 'build_control',
      'action': 'amsUnload',
      'ams': 0,
      'slot': 0,
      'current': 220,
      'temperature': 220,
    });
    expect(unload['print']['target'], 255);
    expect(unload['print']['slot_id'], 255);
    final rfid = await api.call({
      'operation': 'build_control',
      'action': 'amsRfid',
      'ams': 0,
      'slot': 3,
    });
    expect(rfid['print']['command'], 'ams_get_rfid');
    final record = await api.call({
      'operation': 'build_control',
      'action': 'cameraRecord',
      'enabled': true,
    });
    expect(record['camera']['command'], 'ipcam_record_set');
    expect(record['camera']['control'], 'enable');
    final time = await api.call({
      'operation': 'build_control',
      'action': 'cameraTimelapse',
      'enabled': false,
    });
    expect(time['camera']['control'], 'disable');
    for (final options in [
      {
        'action': 'amsLoad',
        'ams': 0,
        'slot': 4,
        'current': 25,
        'temperature': 220,
      },
      {
        'action': 'amsLoad',
        'ams': 0,
        'slot': 0,
        'current': 25,
        'temperature': 999,
      },
      {'action': 'amsControl', 'value': 'invalid'},
    ]) {
      await expectLater(
        api.call({'operation': 'build_control', ...options}),
        throwsA(anything),
      );
    }
  });
}
