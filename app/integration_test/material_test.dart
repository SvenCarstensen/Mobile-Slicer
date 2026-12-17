import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/portable_settings.dart';
import 'package:plate_studio/services/workspace_engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'two project filaments produce actual tool changes and a print package',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      final preset = c.filaments.firstWhere((p) => p['name'] == c.filamentName);
      await c.setFilament(preset, 1);
      expect(c.error, isNull);
      expect(c.filamentNames.length, 2);
      c.demo();
      c.editObject(position: [100, 100, 0], scale: [.25, .25, .25]);
      c.duplicate();
      c.editObject(position: [130, 100, 0], filament: 2);
      c.setSetting(
        'extruder',
        '1',
        perObject: true,
      ); // A legacy imported setting cannot override the selected filament.
      await c.slice();
      expect(c.error, isNull);
      expect(c.printPackage, isNotNull);
      expect(
        c.toolpath!.layers
            .expand((l) => l.segments)
            .any((s) => s[7] >= 0 && s[8] == 1),
        true,
      );
      expect(await File(c.printPackage!).length(), greaterThan(1000));
      c.undo();
      c.undo();
      expect(c.objects.last.filament, 1);
      c.dispose();
    },
  );
  testWidgets(
    'filament slot settings reach native preset capture, 3MF and slicing',
    (tester) async {
      final work = await Directory.systemTemp.createTemp('material-slot-test-');
      addTearDown(() => work.delete(recursive: true));
      final c = StudioController();
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.error, isNull);
      expect(
        c.fields.singleWhere(
          (f) => f['key'] == 'machine_end_gcode',
        )['printerOption'],
        isTrue,
      );

      final preset = c.filaments.firstWhere((p) => p['name'] == c.filamentName);
      await c.setFilament(preset, 1);
      expect(c.error, isNull);
      expect(c.filamentNames, hasLength(2));

      const temperature = 'nozzle_temperature';
      const initialTemperature = 'nozzle_temperature_initial_layer';
      const cooling = 'slow_down_for_layer_cooling';
      const filamentGcode = 'filament_start_gcode';
      const temperatures = ['213', '228'];
      const coolingValues = ['0', '1'];
      const startGcode = [
        '; begin "slot one"; material fixture\n; first filament active',
        '; begin "slot two"; material fixture\n; second filament active',
      ];
      final presetTemperature = c.setting(temperature, filamentSlot: 1);
      for (var slot = 0; slot < temperatures.length; slot++) {
        c.setSetting(temperature, temperatures[slot], filamentSlot: slot);
        c.setSetting(
          initialTemperature,
          temperatures[slot],
          filamentSlot: slot,
        );
        c.setSetting(cooling, coolingValues[slot], filamentSlot: slot);
        c.setSetting(filamentGcode, startGcode[slot], filamentSlot: slot);
      }

      final profile = File('${work.path}/profile.json');
      await profile.writeAsString(jsonEncode(portableSettings(c.baseProfile)));
      for (var slot = 0; slot < temperatures.length; slot++) {
        final captured = await const WorkspaceEngine().call({
          'operation': 'capture_preset',
          'profile': profile.path,
          'settings': portableSettings(c.overrides),
          'filament': true,
          'slot': slot,
        });
        final config = captured['config'] as Map;
        expect(config[temperature], [temperatures[slot]]);
        expect(config[initialTemperature], [temperatures[slot]]);
        expect(config[cooling], [coolingValues[slot]]);
        expect(config[filamentGcode], [startGcode[slot]]);
      }

      c.demo();
      c.editObject(position: [100, 100, 0], scale: [.25, .25, .25]);
      c.duplicate();
      c.editObject(position: [130, 100, 0], filament: 2);
      final saved = await c.saveProject();
      expect(c.error, isNull);
      expect(saved, isNotNull);

      c.newProject();
      c.setSetting(temperature, '219', filamentSlot: 0);
      c.setSetting(temperature, '219', filamentSlot: 1);
      c.resetSetting(filamentGcode, filamentSlot: 1);
      await c.importFiles([XFile(saved!)]);
      expect(c.error, isNull);
      expect(c.objects.map((object) => object.filament), [1, 2]);
      for (var slot = 0; slot < temperatures.length; slot++) {
        expect(c.setting(temperature, filamentSlot: slot), temperatures[slot]);
        expect(
          c.setting(initialTemperature, filamentSlot: slot),
          temperatures[slot],
        );
        expect(c.setting(cooling, filamentSlot: slot), coolingValues[slot]);
        expect(c.setting(filamentGcode, filamentSlot: slot), startGcode[slot]);
      }

      await c.slice();
      expect(c.error, isNull);
      expect(c.output, isNotNull);
      final gcode = await File(c.output!).readAsString();
      final lines = const LineSplitter().convert(gcode);
      final heaterCommand = RegExp(r'^M10[49]\b');
      final heaterCommands = lines
          .map((line) => line.trimLeft())
          .where(heaterCommand.hasMatch)
          .toSet();
      final temperatureConfig = lines
          .where((line) => line.startsWith('; $temperature'))
          .toList();
      expect(
        temperatureConfig,
        containsAll([
          '; $temperature = ${temperatures.join(',')}',
          '; $initialTemperature = ${temperatures.join(',')}',
        ]),
        reason: 'Heater commands: $heaterCommands',
      );
      for (var slot = 0; slot < temperatures.length; slot++) {
        expect(gcode, contains(startGcode[slot]));
        expect(
          heaterCommands,
          contains(
            matches(RegExp('^M10[49] [^;]*\\bS${temperatures[slot]}\\b')),
          ),
          reason: 'G-code configuration: $temperatureConfig',
        );
      }

      await c.setFilament(preset, 1);
      expect(c.error, isNull);
      expect(c.setting(temperature, filamentSlot: 0), temperatures[0]);
      expect(c.setting(temperature, filamentSlot: 1), presetTemperature);
      expect(c.isSettingModified(temperature, filamentSlot: 0), isTrue);
      expect(c.isSettingModified(temperature, filamentSlot: 1), isFalse);
      expect(c.setting(filamentGcode, filamentSlot: 0), startGcode[0]);
    },
  );
  testWidgets(
    'variable layer ranges survive 3MF and change actual Z increments',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      c.demo();
      c.editObject(scale: [.25, .25, .25]);
      c.setLayerRanges([
        [0, 3, .1],
        [3, 10, .2],
      ]);
      expect(c.error, isNull);
      final saved = await c.saveProject();
      expect(c.error, isNull);
      c.newProject();
      await c.importFiles([XFile(saved!)]);
      expect(c.selection!.layerRanges, [
        [0, 3, .1],
        [3, 10, .2],
      ]);
      await c.slice();
      expect(c.error, isNull);
      final zs = c.toolpath!.layers.map((l) => l.z).toList();
      final steps = [
        for (var i = 1; i < zs.length; i++) [zs[i], zs[i] - zs[i - 1]],
      ];
      expect(
        steps
            .where((s) => s[0] > 1 && s[0] < 2.5)
            .every((s) => (s[1] - .1).abs() < .002),
        true,
      );
      expect(
        steps
            .where((s) => s[0] > 4 && s[0] < 7)
            .every((s) => (s[1] - .2).abs() < .002),
        true,
      );
      expect(zs.where((z) => z > 1 && z < 2.5).length, greaterThan(10));
      c.dispose();
    },
  );
  testWidgets(
    'native cloud auth rejects an empty ticket before contacting the service',
    (tester) async {
      await expectLater(
        const WorkspaceEngine(
          entry: 'bs_cloud',
        ).call({'operation': 'ticket', 'ticket': '', 'region': 'GLOBAL'}),
        throwsStateError,
      );
    },
  );
}
