import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native adaptive heights survive 3MF and generate different layer steps',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      await c.geometryAction('sphere', size: 12);
      expect(c.error, isNull);
      await c.adaptiveLayers(quality: .25, smoothing: 2);
      expect(c.error, isNull);
      final profile = List.of(c.selection!.layerProfile);
      expect(profile.length, greaterThan(8));
      final heights = [for (var i = 1; i < profile.length; i += 2) profile[i]];
      expect(heights.toSet().length, greaterThan(2));
      final project = await c.saveProject();
      expect(c.error, isNull);
      c.newProject();
      await c.importFiles([XFile(project!)]);
      expect(c.error, isNull);
      expect(c.selection!.layerProfile, profile);
      await c.slice();
      expect(c.error, isNull);
      final layers = c.toolpath!.layers.map((l) => l.z).toList();
      expect(layers.length, greaterThan(10));
      final steps = {
        for (var i = 2; i < layers.length; i++)
          ((layers[i] - layers[i - 1]) * 1000).round(),
      };
      expect(steps.length, greaterThan(2));
      expect(await File(c.printPackage!).length(), greaterThan(1000));
      final original = c.selection!;
      await c.geometryAction(
        'simplify',
        triangles: original.mesh.triangleCount ~/ 3,
      );
      expect(c.error, isNull);
      expect(
        c.selection!.mesh.triangleCount,
        lessThan(original.mesh.triangleCount ~/ 2),
      );
      expect(c.selection!.layerProfile, isEmpty);
      await c.slice();
      expect(c.error, isNull);
      expect(c.toolpath!.layers, isNotEmpty);
      c.undo();
      expect(c.selection!.layerProfile, profile);
      expect(c.selection!.mesh, original.mesh);
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    'all plates retain individual packages and previews across navigation',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      c.demo();
      c.editObject(scale: [.2, .2, .1]);
      c.addPlate();
      c.demo();
      c.editObject(scale: [.2, .2, .15]);
      c.addPlate(); // Empty plates are skipped.
      await c.sliceAll();
      expect(c.error, isNull);
      expect(c.plateSlices.keys.toSet(), {0, 1});
      expect(c.activePlate, 0);
      final first = c.plateSlices[0]!, second = c.plateSlices[1]!;
      expect(first.package, isNot(second.package));
      expect(await File(first.package!).length(), greaterThan(1000));
      expect(await File(second.package!).length(), greaterThan(1000));
      c.selectPlate(1);
      for (var i = 0; i < 100 && c.toolpath == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(c.printPackage, second.package);
      expect(c.toolpath, isNotNull);
      c.selectPlate(0);
      for (var i = 0; i < 100 && c.toolpath == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(c.output, first.gcode);
      expect(c.toolpath, isNotNull);
      expect(c.plateSlices.length, 2);
      c.editObject(name: 'Changed');
      expect(c.plateSlices, isEmpty);
      expect(c.output, isNull);
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  testWidgets(
    'cancelling a batch retains completed plates and never publishes an incomplete package',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      c.demo();
      c.editObject(scale: [.2, .2, .1]);
      c.addPlate();
      c.demo();
      c.editObject(scale: [.2, .2, .1]);
      var cancelled = false;
      void listener() {
        if (!cancelled && c.plateSlices.containsKey(0)) {
          cancelled = true;
          c.cancel();
        }
      }

      c.addListener(listener);
      await c.sliceAll();
      c.removeListener(listener);
      expect(c.error, isNull);
      expect(cancelled, isTrue);
      expect(c.plateSlices.keys, [0]);
      expect(c.output, isNull);
      expect(c.printPackage, isNull);
      expect(c.slicing, isFalse);
      expect(c.busy, isFalse);
      expect(c.status, contains('1/2'));
      c.selectPlate(0);
      expect(c.printPackage, c.plateSlices[0]!.package);
      c.dispose();
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );

  testWidgets(
    'user process and filament presets capture effective typed settings',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      final prefix = 'parity-test-${DateTime.now().microsecondsSinceEpoch}';
      try {
        c.setSetting('wall_loops', '5');
        c.setSetting('enable_prime_tower', '0');
        await c.saveUserPreset('$prefix-process');
        expect(c.error, isNull);
        final preset = c.processes.firstWhere(
          (p) => p['name'] == '$prefix-process',
        );
        expect(preset['config']['wall_loops'], '5');
        c.setSetting('wall_loops', '2');
        await c.choosePreset(preset, false);
        expect(c.error, isNull);
        expect(c.setting('wall_loops'), '5');
        expect(c.setting('enable_prime_tower'), '0');
        final material = c.filaments.firstWhere(
          (p) => p['name'] == c.filamentName,
        );
        await c.setFilament(material, 1);
        expect(c.error, isNull);
        const flowRatio = 'filament_flow_ratio';
        final firstPresetFlowRatio = c.setting(flowRatio, filamentSlot: 0);
        c.setSetting(flowRatio, '0.91,0.87');
        await c.saveUserPreset('$prefix-material', filament: true, slot: 1);
        expect(c.error, isNull);
        final saved = c.filaments.firstWhere(
          (p) => p['name'] == '$prefix-material',
        );
        expect(saved['config'][flowRatio], ['0.87']);
        await c.setFilament(saved, 1);
        expect(c.error, isNull);
        expect(c.setting(flowRatio, filamentSlot: 0), '0.91');
        expect(c.setting(flowRatio, filamentSlot: 1), '0.87');
        expect(c.isSettingModified(flowRatio, filamentSlot: 0), isTrue);
        expect(c.isSettingModified(flowRatio, filamentSlot: 1), isFalse);
        c.resetSetting(flowRatio, filamentSlot: 0);
        expect(c.setting(flowRatio, filamentSlot: 0), firstPresetFlowRatio);
        expect(c.setting(flowRatio, filamentSlot: 1), '0.87');
        expect(c.isSettingModified(flowRatio, filamentSlot: 0), isFalse);
        expect(c.setting('wall_loops'), '5');
        final reload = StudioController();
        await reload.initialize();
        expect(reload.error, isNull);
        expect(
          reload.userPresets
              .where((p) => (p['name'] as String).startsWith(prefix))
              .length,
          2,
        );
        reload.dispose();
      } finally {
        for (final p in List.of(
          c.userPresets,
        ).where((p) => (p['name'] as String).startsWith(prefix))) {
          await c.deleteUserPreset(p['id'] as String);
        }
        c.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
