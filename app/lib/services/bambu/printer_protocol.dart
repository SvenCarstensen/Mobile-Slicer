import 'ams_dryer.dart';

/// Builds LAN requests from the device panel's structured actions.
/// https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md
/// https://synman.github.io/bambu-printer-manager/mqtt-protocol-reference/
class PrinterProtocol {
  static const _active = {'RUNNING', 'PREPARE', 'PAUSE'};

  int _sequence = 0;

  // A set bit 29 in the hex capability word requires authenticated commands.
  // Read operations, such as a pushall request, are a separate channel.
  // https://github.com/voska/bambu/blob/main/docs/protocol.md
  static const restrictedMessage =
      'The printer requires signed commands. Use the printer screen for controls.';
  static bool requiresSignedCommands(Map<String, dynamic> print) {
    final raw = print['fun'];
    if (raw == null) return false;
    if (raw is int) return raw < 0 || raw & 0x20000000 != 0;
    if (raw is! String || raw.length > 128) return true;
    final value = raw.replaceFirst(RegExp('^0[xX]'), '');
    if (value.isEmpty) return false;
    if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(value)) return true;
    // Ignore upper words regardless of how wide the firmware makes them.
    return value.length >= 8 &&
        int.parse(value[value.length - 8], radix: 16) & 2 != 0;
  }

  List<Map<String, dynamic>> dryers(Map<String, dynamic> telemetry) =>
      AmsDryer.fromPrint(
        _print(telemetry),
      ).map((unit) => unit.toMap()).toList();

  /// [preview] is for local command builders that send no network requests.
  Map<String, dynamic> command(
    Map<String, Object?> request,
    Map<String, dynamic> telemetry, {
    bool preview = false,
  }) {
    final print = _print(telemetry);
    if (requiresSignedCommands(print)) throw StateError(restrictedMessage);
    return switch (request['operation']) {
      'command' => _jobControl(request['command'], print, preview),
      'control' => _control(request, print, preview),
      _ => throw StateError('The requested printer command is unavailable.'),
    };
  }

  // https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#pushingpushall
  Map<String, dynamic> statusRequest() =>
      _message('pushall', {'version': 1, 'push_target': 1}, topic: 'pushing');

  // https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md#infoget_version
  Map<String, dynamic> versionRequest() =>
      _message('get_version', const {}, topic: 'info');

  Map<String, dynamic> _jobControl(
    Object? command,
    Map<String, dynamic> print,
    bool preview,
  ) {
    final state = print['gcode_state'];
    if (command != 'pause' && command != 'resume' && command != 'stop') {
      throw StateError('The requested printer command is unavailable.');
    }
    final allowed = switch (command) {
      'pause' => state == 'RUNNING',
      'resume' => state == 'PAUSE',
      _ => _active.contains(state),
    };
    if (!preview && !allowed) {
      throw StateError('The printer status does not allow this command.');
    }
    if (command == 'resume') _requireResumable(print, preview);
    return _message(command as String, {'param': ''});
  }

  Map<String, dynamic> _control(
    Map<String, Object?> options,
    Map<String, dynamic> print,
    bool preview,
  ) {
    final state = print['gcode_state'];
    switch (options['action']) {
      case 'temperature':
        final heater = options['heater'];
        if (heater != 'bed' && heater != 'nozzle') {
          throw StateError('Choose a temperature within the heater’s limits.');
        }
        final value = _integer(
          options['value'],
          0,
          heater == 'bed' ? 120 : 350,
          'Choose a temperature within the heater’s limits.',
        );
        return _gcode('${heater == 'bed' ? 'M140' : 'M104'} S$value');
      case 'fan':
        final fan = _integer(
          options['index'],
          1,
          3,
          'Select a fan and enter a speed from 0 to 100%.',
        );
        final percent = _integer(
          options['value'],
          0,
          100,
          'Select a fan and enter a speed from 0 to 100%.',
        );
        return _gcode('M106 P$fan S${(percent * 255 / 100).round()}');
      case 'speed':
        final speed = _integer(
          options['value'],
          1,
          4,
          'Select one of the four print speeds.',
        );
        if (!preview && !_active.contains(state)) {
          throw StateError('Print speed can be set while a job is active.');
        }
        return _message('print_speed', {'param': '$speed'});
      case 'light':
        return _message('ledctrl', {
          'led_node': 'chamber_light',
          'led_mode': _enabled(options) ? 'on' : 'off',
          'led_on_time': 0,
          'led_off_time': 0,
          'loop_times': 0,
          'interval_time': 0,
        }, topic: 'system');
      case 'calibration':
        final option = _integer(
          options['option'],
          2,
          14,
          'Select a supported calibration option.',
        );
        if (option & ~14 != 0) {
          throw StateError('Select a supported calibration option.');
        }
        _requireIdle(state, preview);
        return _message('calibration', {'option': option});
      case 'cameraRecord':
      case 'cameraTimelapse':
        return _message(
          options['action'] == 'cameraRecord'
              ? 'ipcam_record_set'
              : 'ipcam_timelapse',
          {'control': _enabled(options) ? 'enable' : 'disable'},
          topic: 'camera',
        );
      case 'amsLoad':
      case 'amsUnload':
      case 'amsRfid':
      case 'amsSettings':
        return _ams(options, print, preview);
      case 'amsBackup':
        return _message('print_option', {
          'auto_switch_filament': _enabled(options),
        });
      case 'amsControl':
        final action = options['value'];
        if (action != 'pause' && action != 'resume' && action != 'abort') {
          throw StateError('Choose a supported AMS action.');
        }
        if (action == 'resume') _requireResumable(print, preview);
        return _message('ams_control', {'param': action});
      case 'amsDrying':
        final id = _integer(
          options['ams'],
          0,
          255,
          'Select an AMS from the printer’s current report.',
        );
        for (final dryer in AmsDryer.fromPrint(print)) {
          if (dryer.id == id) {
            return _message(
              'ams_filament_drying',
              dryer.settingsFor(options, _enabled(options)),
            );
          }
        }
        throw StateError('Select an AMS from the printer’s current report.');
      default:
        throw StateError('This printer control is unavailable.');
    }
  }

  Map<String, dynamic> _ams(
    Map<String, Object?> options,
    Map<String, dynamic> print,
    bool preview,
  ) {
    const invalidSlot = 'Select an available tray on a supported AMS.';
    final id = _integer(options['ams'], 0, 3, invalidSlot);
    _requireIdle(print['gcode_state'], preview);
    final unit = _amsUnit(print, id);
    if (!preview && unit == null) throw StateError(invalidSlot);
    if (options['action'] == 'amsSettings') {
      return _message('ams_user_setting', {
        'ams_id': id,
        'startup_read_option': _enabled(options, 'startup'),
        'tray_read_option': _enabled(options, 'insertion'),
        'calibrate_remain_flag': _enabled(options, 'remaining'),
      });
    }
    final slot = _integer(options['slot'], 0, 3, invalidSlot);
    final unload = options['action'] == 'amsUnload';
    if (!preview && !unload && !_hasTray(unit, slot)) {
      throw StateError(invalidSlot);
    }
    if (options['action'] == 'amsRfid') {
      return _message('ams_get_rfid', {'ams_id': id, 'slot_id': slot});
    }
    const invalidTemperature =
        'Choose a filament-change temperature between 170 and 320 °C.';
    final target = _integer(
      options['temperature'],
      170,
      320,
      invalidTemperature,
    );
    final current = _integer(
      options['current'] ?? 0,
      0,
      350,
      invalidTemperature,
    );
    final extruder = options['extruder'];
    return _message('ams_change_filament', {
      'ams_id': id,
      'slot_id': unload ? 255 : slot,
      'target': unload ? 255 : id * 4 + slot,
      'curr_temp': current,
      'tar_temp': target,
      'soft_temp': 0,
      if (extruder != null)
        'extruder_id': _integer(extruder, 0, 1, 'Select a supported extruder.'),
    });
  }

  static Map<String, dynamic>? _amsUnit(Map<String, dynamic> print, int id) {
    final ams = print['ams'];
    final units = ams is Map ? ams['ams'] : null;
    if (units is List) {
      for (final unit in units.whereType<Map<String, dynamic>>()) {
        if ('${unit['id']}' == '$id') return unit;
      }
    }
    return null;
  }

  static bool _hasTray(Map<String, dynamic>? unit, int slot) {
    final trays = unit?['tray'];
    return trays is List &&
        trays.whereType<Map>().any((tray) => '${tray['id']}' == '$slot');
  }

  static Map<String, dynamic> _print(Map<String, dynamic> telemetry) {
    final print = telemetry['print'];
    return print is Map<String, dynamic> ? print : telemetry;
  }

  static void _requireResumable(Map<String, dynamic> print, bool preview) {
    // The printer requires an on-device resume for non-print operations such
    // as laser jobs. The upper nibble of job_attr's first byte identifies them.
    // https://github.com/bambulab/BambuStudio/blob/master/src/slic3r/GUI/DeviceManager.cpp
    final job = print['job_attr'];
    if (!preview && job is int && ((job >> 4) & 15) > 1) {
      throw StateError('Resume this job from the printer screen.');
    }
  }

  static void _requireIdle(Object? state, bool preview) {
    if (!preview && !AmsDryer.idle(state)) {
      throw StateError('Wait until the printer reports that it is idle.');
    }
  }

  static int _integer(Object? value, int min, int max, String error) {
    if (value is int && value >= min && value <= max) return value;
    throw StateError(error);
  }

  static bool _enabled(
    Map<String, Object?> request, [
    String key = 'enabled',
    bool? fallback,
  ]) {
    final value = request[key];
    if (value is bool) return value;
    if (value == null && fallback != null) return fallback;
    throw StateError('Invalid device control setting.');
  }

  Map<String, dynamic> _gcode(String line) =>
      _message('gcode_line', {'param': '$line\n'});

  Map<String, dynamic> _message(
    String command,
    Map<String, dynamic> fields, {
    String topic = 'print',
  }) {
    _sequence = _sequence % 0x7fffffff + 1;
    return {
      topic: {'sequence_id': '$_sequence', 'command': command, ...fields},
    };
  }
}
