/// Decodes the current AMS report and builds a drying command from it.
/// https://synman.github.io/bambu-printer-manager/data-dictionary/#amsdryerstate
class AmsDryer {
  static const minTemperature = 45;
  static const maxDuration = 72;
  static final _materialName = RegExp(r'^[A-Za-z0-9 _-]{1,32}$');
  static final _hexDigits = RegExp(r'^[0-9a-fA-F]+$');

  AmsDryer._(
    this.id,
    this._model,
    this._report,
    this.status,
    this.supported,
    this.reason,
  );

  final int id;
  final _DryerModel _model;
  final Map<Object?, Object?> _report;
  final int? status;
  final bool supported;
  final String? reason;

  static Iterable<AmsDryer> fromPrint(Map<String, dynamic> print) sync* {
    final ams = print['ams'];
    final entries = ams is Map ? ams['ams'] : null;
    if (entries is! List) return;

    // Bambu Studio's public DeviceManager.cpp documents bit 5 of fun2.
    final remoteControl = (_lowByte(print['fun2']) ?? 0) & 0x20 != 0;
    final jobIdle = idle(print['gcode_state']);
    for (final report in entries.whereType<Map<Object?, Object?>>()) {
      final id = int.tryParse('${report['id']}');
      if (id == null || id < 0 || id > 255) continue;
      final info = _lowByte(report['info']);
      final model = _DryerModel.fromType((info ?? 0) & 0xf);
      final status = info == null ? null : info >> 4;
      final addressKnown = model.acceptsAddress(id);
      final canControl = addressKnown && remoteControl;
      final refusal = report['dry_sf_reason'];
      final reason = switch ((addressKnown, canControl, status, jobIdle)) {
        (false, _, _, _) =>
          'This AMS model or address cannot be controlled for drying.',
        (_, false, _, _) =>
          'Remote drying is disabled or unsupported on this printer.',
        (_, _, null, _) => 'Waiting for the AMS to report its dryer status.',
        (_, _, 0, false) =>
          'Wait for the current printer operation to end before drying.',
        (_, _, 0, true) => _reportedRefusal(refusal),
        _ => 'The dryer must return to Off before a new cycle can start.',
      };
      yield AmsDryer._(id, model, report, status, canControl, reason);
    }
  }

  // Codes come from the public DevAms::CannotDryReason enum. The wording is
  // app-owned. Treat unknown or malformed refusals as a blocked start.
  static String? _reportedRefusal(Object? refusal) {
    if (refusal == null || (refusal is List && refusal.isEmpty)) return null;
    final code = refusal is List ? int.tryParse('${refusal.first}') : null;
    return switch (code) {
      0 => 'Another job has reserved this AMS.',
      1 => 'The dryer needs more power to start.',
      2 => 'Wait for the AMS to finish its current operation.',
      3 => 'Clear the feed path at the AMS outlet.',
      4 => 'The dryer is preparing a cycle.',
      5 => 'Switch the printer out of 2D mode to use the dryer.',
      6 => 'An AMS drying cycle is in progress.',
      7 => 'Wait for the device to finish updating.',
      8 => 'Plug the AMS into its own power adapter.',
      9 => 'Wait while the dryer shuts down.',
      10 => 'Remove the filament from the AMS outlet by hand.',
      _ => 'The printer refused drying without a recognized explanation.',
    };
  }

  Map<String, dynamic> toMap() {
    final temperature = num.tryParse('${_report['temp']}');
    final humidity = int.tryParse('${_report['humidity_raw']}');
    final minutes = int.tryParse('${_report['dry_time']}') ?? 0;
    final settings = _report['dry_setting'];
    return {
      'id': id,
      'name': _model.label,
      'status': status ?? -1,
      'supported': supported,
      'startable': reason == null,
      'reason': ?reason,
      'minTemp': minTemperature,
      'maxTemp': _model.maxTemperature,
      if (temperature != null && temperature.isFinite)
        'temperature': temperature,
      if (humidity != null && humidity >= 0 && humidity <= 100)
        'humidity': humidity,
      'minutes': minutes < 0 ? 0 : minutes,
      'settings': settings is Map<String, dynamic> ? settings : const {},
    };
  }

  /// https://synman.github.io/bambu-printer-manager/mqtt-protocol-reference/#ams-filament-drying
  Map<String, dynamic> settingsFor(Map<String, Object?> request, bool enabled) {
    if (!supported) throw StateError(reason!);
    final Map<String, Object?> cycle;
    if (enabled) {
      if (reason case final String blocked) throw StateError(blocked);
      final temperature = request['temperature'];
      final hours = request['hours'];
      final filament = request['filament'];
      if (temperature is! int ||
          temperature < minTemperature ||
          temperature > _model.maxTemperature ||
          hours is! int ||
          hours < 1 ||
          hours > maxDuration) {
        throw StateError(
          'Use a whole-number temperature within the AMS limits and a duration of 1–72 hours.',
        );
      }
      if (filament is! String || !_materialName.hasMatch(filament.trim())) {
        throw StateError(
          'Enter a material name using up to 32 letters, digits, spaces, hyphens, or underscores.',
        );
      }
      cycle = {
        'zone_id': 0,
        'filament': filament.trim(),
        'temp': temperature,
        'duration': hours,
      };
    } else {
      cycle = const {'filament': '', 'temp': 0, 'duration': 0};
    }

    return {
      'ams_id': id,
      'mode': enabled ? 1 : 0,
      ...cycle,
      'cooling_temp': 0,
      'humidity': 0,
      'rotate_tray': false,
      'close_power_conflict': false,
    };
  }

  static bool idle(Object? state) => switch (state) {
    'IDLE' || 'FINISH' || 'FAILED' => true,
    _ => false,
  };

  static int? _lowByte(Object? value) {
    if (value is int) return value < 0 ? null : value & 0xff;
    if (value is! String) return null;
    final digits = value.toLowerCase().startsWith('0x')
        ? value.substring(2)
        : value;
    if (!_hexDigits.hasMatch(digits)) return null;
    final byte = digits.length <= 2
        ? digits
        : digits.substring(digits.length - 2);
    return int.tryParse(byte, radix: 16);
  }
}

enum _DryerModel {
  other('AMS', 65),
  pro('AMS 2 Pro', 65),
  ht('AMS HT', 85);

  const _DryerModel(this.label, this.maxTemperature);

  final String label;
  final int maxTemperature;

  static _DryerModel fromType(int type) => switch (type) {
    3 => pro,
    4 => ht,
    _ => other,
  };

  bool acceptsAddress(int address) => switch (this) {
    pro => address < 4,
    ht => address >= 128 && address < 136,
    other => false,
  };
}
