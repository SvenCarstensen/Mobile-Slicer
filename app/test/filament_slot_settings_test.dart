import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

const _temperature = 'nozzle_temperature';
const _cooling = 'slow_down_for_layer_cooling';
const _filamentGcode = 'filament_start_gcode';
const _printerGcode = 'machine_end_gcode';

StudioController _twoFilaments() => StudioController()
  ..baseProfile = {
    'filament_settings_id': ['Demo PLA', 'Demo PETG'],
    'filament_diameter': ['1.75', '1.75'],
    _temperature: ['215', '240'],
    _cooling: ['1', '1'],
    _filamentGcode: ['; stock PLA\n', '; stock PETG\n'],
    _printerGcode: '; stock printer',
    'wall_loops': '2',
  }
  ..filamentKeys = {_temperature, _cooling, _filamentGcode}
  ..processKeys = {'wall_loops'}
  ..fields = [
    {'key': _temperature, 'type': 0x4000 | 2},
    {'key': _cooling, 'type': 0x4000 | 8},
    {'key': _filamentGcode, 'type': 0x4000 | 3, 'multiline': true},
    {'key': _printerGcode, 'type': 3, 'printerOption': true},
    {'key': 'wall_loops', 'type': 2},
  ]
  ..values = {
    _temperature: '215,240',
    _cooling: '1,1',
    _filamentGcode: r'"; stock PLA\n";"; stock PETG\n"',
    _printerGcode: '; stock printer',
    'wall_loops': '2',
  };

void main() {
  test(
    'filament edits and resets preserve the other slot and undo history',
    () {
      final controller = _twoFilaments();
      addTearDown(controller.dispose);
      String temperature(int slot) =>
          controller.setting(_temperature, filamentSlot: slot);

      expect(temperature(0), '215');
      expect(temperature(1), '240');

      controller.setSetting(_temperature, '221', filamentSlot: 0);
      expect(temperature(1), '240');
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 1),
        isFalse,
      );
      controller.setSetting(_temperature, '248', filamentSlot: 1);
      controller.setSetting(_cooling, '0', filamentSlot: 1);
      expect(controller.overrides[_temperature], '221,248');
      expect(controller.overrides[_cooling], '1,0');
      expect(controller.setting(_cooling, filamentSlot: 0), '1');
      expect(controller.setting(_cooling, filamentSlot: 1), '0');

      controller.resetSetting(_temperature, filamentSlot: 0);
      expect(controller.overrides[_temperature], '215,248');
      expect(temperature(0), '215');
      expect(temperature(1), '248');
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 0),
        isFalse,
      );
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 1),
        isTrue,
      );

      controller.undo();
      expect(temperature(0), '221');
      expect(temperature(1), '248');
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 0),
        isTrue,
      );
      controller.redo();
      expect(temperature(0), '215');
      expect(temperature(1), '248');
      expect(controller.setting(_cooling, filamentSlot: 1), '0');
    },
  );

  test(
    'filament G-code preserves quotes, delimiters and line breaks per slot',
    () {
      final controller = _twoFilaments();
      addTearDown(controller.dispose);
      controller.demo();

      const filamentCode = '; start "PETG"; slot two\n; path C:\\demo\n';
      const printerCode = '; end of the printer program';
      controller.setSetting(_printerGcode, printerCode);
      controller.setSetting('wall_loops', '4', perObject: true);
      controller.setSetting(_filamentGcode, filamentCode, filamentSlot: 1);

      expect(
        controller.overrides[_filamentGcode],
        r'"; stock PLA\n";"; start \"PETG\"; slot two\n; path C:\\demo\n"',
      );
      expect(
        controller.setting(_filamentGcode, filamentSlot: 0),
        '; stock PLA\n',
      );
      expect(controller.setting(_filamentGcode, filamentSlot: 1), filamentCode);
      expect(controller.setting(_printerGcode), printerCode);
      expect(controller.setting('wall_loops', perObject: true), '4');
      expect(controller.setting('wall_loops'), '2');
      expect(controller.selection!.overrides, {'wall_loops': '4'});

      controller.resetSetting(_filamentGcode, filamentSlot: 1);
      expect(controller.overrides.containsKey(_filamentGcode), isFalse);
      expect(
        controller.setting(_filamentGcode, filamentSlot: 1),
        '; stock PETG\n',
      );
      expect(controller.setting(_printerGcode), printerCode);
      expect(controller.setting('wall_loops', perObject: true), '4');
    },
  );

  test('replacing one preset preserves the other filament edits', () async {
    final controller = _twoFilaments();
    addTearDown(controller.dispose);
    controller.setSetting(_temperature, '221', filamentSlot: 0);
    controller.setSetting(_temperature, '248', filamentSlot: 1);
    controller.setSetting(_filamentGcode, '; customized PLA', filamentSlot: 0);
    controller.setSetting(_filamentGcode, '; customized PETG', filamentSlot: 1);

    await controller.setFilament({
      'name': 'Demo ABS',
      'config': {
        _temperature: ['260'],
        _filamentGcode: ['; stock ABS'],
      },
    }, 1);

    expect(controller.error, isNull);
    expect(controller.filamentNames, ['Demo PLA', 'Demo ABS']);
    expect(controller.setting(_temperature, filamentSlot: 0), '221');
    expect(controller.setting(_temperature, filamentSlot: 1), '260');
    expect(controller.isSettingModified(_temperature, filamentSlot: 0), isTrue);
    expect(
      controller.isSettingModified(_temperature, filamentSlot: 1),
      isFalse,
    );
    expect(
      controller.setting(_filamentGcode, filamentSlot: 0),
      '; customized PLA',
    );
    expect(controller.setting(_filamentGcode, filamentSlot: 1), '; stock ABS');
  });

  test(
    'four filament slots keep independent edits when one is removed',
    () async {
      final controller = _twoFilaments();
      addTearDown(controller.dispose);
      List<String> temperatures() => [
        for (var slot = 0; slot < controller.filamentNames.length; slot++)
          controller.setting(_temperature, filamentSlot: slot),
      ];

      await controller.addQuickFilament();
      await controller.addQuickFilament();
      expect(temperatures(), ['215', '240', '215', '215']);

      controller.setSetting(_temperature, '244', filamentSlot: 1);
      controller.setSetting(_temperature, '226', filamentSlot: 2);
      controller.setSetting(_temperature, '233', filamentSlot: 3);
      expect(temperatures(), ['215', '244', '226', '233']);

      controller.resetSetting(_temperature, filamentSlot: 2);
      controller.setSetting(_temperature, '299', filamentSlot: 4);
      controller.setSetting(_printerGcode, '; invalid scope', filamentSlot: 3);
      expect(temperatures(), ['215', '244', '215', '233']);
      expect(controller.setting(_printerGcode), '; stock printer');
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 2),
        isFalse,
      );

      await controller.removeLastFilament();
      expect(temperatures(), ['215', '244', '215']);
      expect(controller.setting(_temperature, filamentSlot: 3), isEmpty);

      await controller.addQuickFilament();
      expect(controller.error, isNull);
      expect(temperatures(), ['215', '244', '215', '215']);
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 1),
        isTrue,
      );
      expect(
        controller.isSettingModified(_temperature, filamentSlot: 3),
        isFalse,
      );
    },
  );
}
