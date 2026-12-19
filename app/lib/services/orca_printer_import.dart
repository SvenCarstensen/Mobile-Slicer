import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

import '../domain/print_settings.dart';

class OrcaPrinterPreset {
  final String name;
  final PrinterProfile base;
  final Map<String, dynamic> config;
  final List<String> skipped;

  OrcaPrinterPreset._(this.name, this.base, this.config, this.skipped);
}

enum OrcaPrinterImportError {
  unsupportedFile,
  tooLarge,
  invalidJson,
  invalidBundle,
  invalidPreset,
  unknownBase,
  incompatiblePrinter,
}

class OrcaPrinterImportException extends FormatException {
  final OrcaPrinterImportError reason;

  const OrcaPrinterImportException(this.reason, String message)
    : super(message);
}

const _unsupportedFile = OrcaPrinterImportException(
  OrcaPrinterImportError.unsupportedFile,
  'Choose an OrcaSlicer printer JSON or .orca_printer file.',
);
const _tooLarge = OrcaPrinterImportException(
  OrcaPrinterImportError.tooLarge,
  'The OrcaSlicer printer file exceeds the import limits.',
);
const _invalidJson = OrcaPrinterImportException(
  OrcaPrinterImportError.invalidJson,
  'Invalid JSON in the OrcaSlicer printer file.',
);
const _invalidBundle = OrcaPrinterImportException(
  OrcaPrinterImportError.invalidBundle,
  'Invalid OrcaSlicer printer bundle.',
);
const _invalidPreset = OrcaPrinterImportException(
  OrcaPrinterImportError.invalidPreset,
  'Invalid OrcaSlicer printer preset.',
);
const _unknownBase = OrcaPrinterImportException(
  OrcaPrinterImportError.unknownBase,
  'The printer preset does not identify a unique printer and nozzle in the catalog.',
);
const _incompatiblePrinter = OrcaPrinterImportException(
  OrcaPrinterImportError.incompatiblePrinter,
  'The printer preset geometry or nozzle differs from the catalog printer.',
);

const _maxJson = 512 * 1024;
const _maxZip = 16 * 1024 * 1024;
const _maxExpanded = 32 * 1024 * 1024;
const _maxEntries = 256;
const _maxPrinters = 32;
const _maxGcode = 64 * 1024;
const _maxFields = 1024;
const _tolerance = .001;
const _manifestName = 'bundle_structure.json';

const _metadata = {
  'type',
  'name',
  'from',
  'version',
  'setting_id',
  'inherits',
  'instantiation',
  'printer_settings_id',
};
const _geometry = {
  'printer_model',
  'printer_variant',
  'printable_area',
  'bed_shape',
  'printable_height',
  'nozzle_diameter',
  'extruders_count',
};
const _gcodeFields = {
  'machine_start_gcode',
  'machine_end_gcode',
  'machine_pause_gcode',
  'before_layer_change_gcode',
  'layer_change_gcode',
  'change_filament_gcode',
  'time_lapse_gcode',
};
const _flavors = {'marlin', 'marlin2', 'klipper', 'reprapfirmware', 'repetier'};
const _machineFlags = {
  'emit_machine_limits_to_gcode',
  'gcode_skip_config_block',
  'use_firmware_retraction',
  'use_relative_e_distances',
};
const _retractionFlags = {'retract_when_changing_layer', 'wipe'};
const _machineLimits = {
  'machine_max_acceleration_x',
  'machine_max_acceleration_y',
  'machine_max_acceleration_z',
  'machine_max_acceleration_e',
  'machine_max_acceleration_extruding',
  'machine_max_acceleration_retracting',
  'machine_max_acceleration_travel',
  'machine_max_speed_x',
  'machine_max_speed_y',
  'machine_max_speed_z',
  'machine_max_speed_e',
  'machine_max_jerk_x',
  'machine_max_jerk_y',
  'machine_max_jerk_z',
  'machine_max_jerk_e',
  'machine_max_junction_deviation',
};
const _retractionLimits = <String, (double, double)>{
  'retraction_length': (0, 100),
  'retraction_minimum_travel': (0, 1000),
  'retraction_speed': (0, 500),
  'deretraction_speed': (0, 500),
  'retract_restart_extra': (-100, 100),
  'retract_length_toolchange': (0, 1000),
  'retract_restart_extra_toolchange': (-100, 100),
  'z_hop': (0, 50),
  'wipe_distance': (0, 100),
};

final _controls = RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');
final _templateControls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');
final _fieldName = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]{0,95}$');
final _numberText = RegExp(r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$');

/// Orca unescapes its scalar G-code strings after decoding the profile JSON.
/// Escape the engine copy so the template logic receives the original text.
Map<String, dynamic> escapeOrcaMachineGcode(Map<String, dynamic> profile) => {
  ...profile,
  for (final field in _gcodeFields)
    if (profile[field] case final String value)
      field: value.replaceAll(r'\', r'\\'),
};

/// Keeps the Android document's original format when a provider assigns a
/// generic MIME type. The native picker checks size before sending bytes.
Future<XFile?> pickAndroidOrcaPrinterDocument() async {
  const channel = MethodChannel('plate_studio/mobile');
  final Map<String, Object?>? document;
  try {
    document = await channel.invokeMapMethod<String, Object?>(
      'openOrcaPrinterDocument',
    );
  } on PlatformException catch (error) {
    if (error.code == 'orcaPrinterUnsupported') throw _unsupportedFile;
    if (error.code == 'orcaPrinterTooLarge') throw _tooLarge;
    rethrow;
  }
  if (document == null) return null;
  final suffix = document['suffix'];
  final bytes = document['bytes'];
  if ((suffix != '.json' && suffix != '.orca_printer') || bytes is! Uint8List) {
    throw const FormatException('Invalid Android printer document response.');
  }
  return XFile.fromData(bytes, path: 'printer-preset$suffix');
}

/// Reads printer presets locally. Bundle paths are used only as archive keys.
Future<List<OrcaPrinterPreset>> readOrcaPrinters(
  XFile file,
  List<PrinterProfile> bases,
) async {
  final fileName = file.name.toLowerCase();
  final bundle = fileName.endsWith('.orca_printer');
  if (!bundle && !fileName.endsWith('.json')) throw _unsupportedFile;

  final limit = bundle ? _maxZip : _maxJson;
  if (await file.length() > limit) throw _tooLarge;
  final buffer = BytesBuilder(copy: false);
  await for (final chunk in file.openRead()) {
    if (chunk.length > limit - buffer.length) throw _tooLarge;
    buffer.add(chunk);
  }
  final bytes = TransferableTypedData.fromList([buffer.takeBytes()]);
  final parsed = await _parseInBackground(bytes, bundle, bases);
  return List.unmodifiable([
    for (final preset in parsed)
      OrcaPrinterPreset._(
        preset.name,
        bases.firstWhere((base) => base.id == preset.base.id),
        preset.config,
        preset.skipped,
      ),
  ]);
}

Future<List<OrcaPrinterPreset>> _parseInBackground(
  TransferableTypedData data,
  bool bundle,
  List<PrinterProfile> bases,
) => Isolate.run(() => _parse(data.materialize().asUint8List(), bundle, bases));

List<OrcaPrinterPreset> _parse(
  Uint8List bytes,
  bool bundle,
  List<PrinterProfile> bases,
) {
  final profiles = <String, _DesktopPrinter>{};
  if (bundle) {
    final archive = _PrinterArchive(bytes);
    final manifest = _decodeJson(archive.readJson(_manifestName));
    if (manifest['bundle_type'] != 'printer config bundle') {
      throw _invalidBundle;
    }
    final paths = _manifestPaths(
      manifest['printer_config'],
      'printer/',
      archive,
    );
    if (paths.isEmpty) throw _invalidBundle;
    if (paths.length > _maxPrinters) throw _tooLarge;
    for (final (key, prefix) in [
      ('filament_config', 'filament/'),
      ('process_config', 'process/'),
    ]) {
      if (manifest.containsKey(key)) {
        _manifestPaths(manifest[key], prefix, archive);
      }
    }
    final assets = manifest['printer_asset'];
    if (assets != null) {
      if (assets is! Map<String, dynamic>) throw _invalidBundle;
      for (final entry in assets.entries) {
        if (!paths.contains(entry.key) ||
            entry.value is! Map<String, dynamic>) {
          throw _invalidBundle;
        }
        for (final asset in (entry.value as Map<String, dynamic>).values) {
          if (asset is! String ||
              !asset.startsWith('bed/') ||
              !archive.containsFile(asset)) {
            throw _invalidBundle;
          }
        }
      }
    }
    for (final path in paths) {
      final profile = _DesktopPrinter(_decodeJson(archive.readJson(path)));
      if (profiles.containsKey(_identity(profile.name))) throw _invalidBundle;
      profiles[_identity(profile.name)] = profile;
    }
  } else {
    final profile = _DesktopPrinter(_decodeJson(bytes));
    profiles[_identity(profile.name)] = profile;
  }

  final resolved = <String, (PrinterProfile, Map<String, dynamic>)>{};
  final visiting = <String>{};

  (PrinterProfile, Map<String, dynamic>) resolve(String key) {
    final cached = resolved[key];
    if (cached != null) return cached;
    if (!visiting.add(key)) throw _invalidPreset;
    final profile = profiles[key]!;
    final parentKey = _identity(profile.inherits);
    final parent = profiles.containsKey(parentKey) ? resolve(parentKey) : null;
    final base = parent?.$1 ?? _catalogBase(profile, bases);
    // Check geometry before applying each child so a conflicting parent cannot
    // be hidden by replacing its dimensions in the child.
    _validateGeometry(base, profile.config);
    final merged = {...?parent?.$2, ...profile.config};
    if (merged.length > _maxFields) throw _tooLarge;
    final result = (base, merged);
    visiting.remove(key);
    return resolved[key] = result;
  }

  return List.unmodifiable([
    for (final entry in profiles.entries)
      validateOrcaPrinter(
        entry.value.name,
        resolve(entry.key).$1,
        resolve(entry.key).$2,
      ),
  ]);
}

/// Rechecks stored overrides before application. The returned data is immutable.
OrcaPrinterPreset validateOrcaPrinter(
  String name,
  PrinterProfile base,
  Map<String, dynamic> config,
) {
  final cleanName = _presetName(name);
  if (config.length > _maxFields) throw _tooLarge;
  _validateGeometry(base, config);
  final clean = <String, dynamic>{};
  final skipped = <String>{};
  for (final entry in config.entries) {
    final field = entry.key;
    final value = entry.value;
    if (_metadata.contains(field) || _geometry.contains(field)) continue;
    if (_gcodeFields.contains(field)) {
      if (value is! String) throw _invalidPreset;
      if (value.length > _maxGcode) throw _tooLarge;
      if (_templateControls.hasMatch(value)) throw _invalidPreset;
      clean[field] = value;
    } else if (field == 'gcode_flavor') {
      final flavor = value is String && value.length <= 32
          ? value.trim().toLowerCase()
          : '';
      if (!_flavors.contains(flavor)) throw _invalidPreset;
      clean[field] = flavor;
    } else if (_machineFlags.contains(field)) {
      clean[field] = _machineFlag(value);
    } else if (_retractionFlags.contains(field)) {
      clean[field] = List.unmodifiable(
        _vector(value, maximum: 32).map(_machineFlag),
      );
    } else if (_machineLimits.contains(field)) {
      clean[field] = _numericVector(value, 0, 100000);
    } else if (_retractionLimits.containsKey(field)) {
      final (min, max) = _retractionLimits[field]!;
      clean[field] = _numericVector(value, min, max);
    } else {
      skipped.add(_fieldName.hasMatch(field) ? field : 'other fields');
    }
  }
  if (clean.isEmpty) throw _invalidPreset;
  return OrcaPrinterPreset._(
    cleanName,
    base,
    Map.unmodifiable(clean),
    List.unmodifiable(skipped.toList()..sort()),
  );
}

String _machineFlag(Object? value) => switch (value) {
  true || '1' || 1 || 'true' => '1',
  false || '0' || 0 || 'false' => '0',
  _ => throw _invalidPreset,
};

List<String> _numericVector(Object? value, double min, double max) {
  return List.unmodifiable(
    _vector(value, maximum: 32).map((part) {
      final number = _number(part);
      if (number == null || number < min || number > max) {
        throw _invalidPreset;
      }
      return part.toString().trim();
    }),
  );
}

class _DesktopPrinter {
  final String name;
  final String inherits;
  final Map<String, dynamic> config;

  _DesktopPrinter(this.config)
    : name = _presetName(config['name']),
      inherits = _optionalName(config['inherits']) {
    final type = config['type'];
    if (type != null && type != 'machine') throw _invalidPreset;
  }
}

String _presetName(Object? value) {
  final name = _optionalName(value);
  if (name.isEmpty) throw _invalidPreset;
  return name;
}

String _optionalName(Object? value) {
  if (value == null) return '';
  if (value is! String || value.length > 255 || _controls.hasMatch(value)) {
    throw _invalidPreset;
  }
  return value.trim();
}

String _identity(String name) => name.trim().toLowerCase();

List<String> _manifestPaths(
  Object? value,
  String prefix,
  _PrinterArchive archive,
) {
  if (value is! List || value.length > _maxEntries) throw _invalidBundle;
  final paths = <String>{};
  for (final path in value) {
    if (path is! String ||
        !path.startsWith(prefix) ||
        !path.toLowerCase().endsWith('.json') ||
        !archive.containsFile(path) ||
        !paths.add(path)) {
      throw _invalidBundle;
    }
  }
  return paths.toList();
}

PrinterProfile _catalogBase(
  _DesktopPrinter profile,
  List<PrinterProfile> bases,
) {
  List<PrinterProfile> named(String value) => value.isEmpty
      ? const []
      : bases
            .where((base) => _identity(base.presetName) == _identity(value))
            .toList();

  final model = _optionalName(profile.config['printer_model']);
  final diameters = _diameters(profile.config);
  final nozzle = diameters?.first ?? _variantNozzle(profile.config);
  final ownName = named(profile.name);
  final parent = named(profile.inherits);
  // A full catalog preset may inherit the settings of another nozzle in the
  // same printer family. Select the explicitly named nozzle when it matches.
  if (ownName.length == 1 && parent.length == 1) {
    final own = ownName.single;
    final inherited = parent.single;
    if (own.id != inherited.id) {
      if (own.vendor != inherited.vendor ||
          own.label != inherited.label ||
          nozzle == null ||
          !_near(own.nozzle, nozzle)) {
        throw _incompatiblePrinter;
      }
      return own;
    }
  }
  final presetId = named(_optionalName(profile.config['printer_settings_id']));
  for (final candidates in [parent, ownName, presetId]) {
    if (candidates.length == 1) return candidates.single;
    if (candidates.length > 1) {
      final matching = candidates
          .where((base) => _matchesIdentity(base, model, nozzle))
          .toList();
      if (matching.length == 1) return matching.single;
      throw _unknownBase;
    }
  }
  if (profile.inherits.isNotEmpty || model.isEmpty || nozzle == null) {
    throw _unknownBase;
  }
  final matches = bases
      .where((base) => _matchesIdentity(base, model, nozzle))
      .toList();
  if (matches.length != 1) throw _unknownBase;
  return matches.single;
}

bool _matchesIdentity(PrinterProfile base, String model, double? nozzle) =>
    (model.isEmpty || _identity(model) == _identity(base.label)) &&
    (nozzle == null || _near(base.nozzle, nozzle));

double? _number(Object? value) {
  if (value is num) return value.isFinite ? value.toDouble() : null;
  if (value is! String || value.length > 32) return null;
  final text = value.trim();
  if (!_numberText.hasMatch(text)) return null;
  final parsed = double.tryParse(text);
  return parsed != null && parsed.isFinite ? parsed : null;
}

bool _near(double left, double right) => (left - right).abs() <= _tolerance;

List<Object?> _vector(Object? value, {required int maximum}) {
  if (value is String && value.length > maximum * 70) throw _invalidPreset;
  final parts = switch (value) {
    List() => value,
    String() => value.split(','),
    _ => [value],
  };
  if (parts.isEmpty || parts.length > maximum) throw _invalidPreset;
  return parts;
}

List<double>? _diameters(Map<String, dynamic> config) {
  if (!config.containsKey('nozzle_diameter')) return null;
  return _vector(config['nozzle_diameter'], maximum: 32).map((value) {
    final number = _number(value);
    if (number == null || number <= 0) throw _incompatiblePrinter;
    return number;
  }).toList();
}

double? _variantNozzle(Map<String, dynamic> config) {
  if (!config.containsKey('printer_variant')) return null;
  final value = config['printer_variant'];
  final number = _number(value);
  if (number != null) return number;
  final name = _optionalName(value);
  final variant = RegExp(
    r'^(\d+(?:\.\d+)?)(?:HF|HS)$',
    caseSensitive: false,
  ).firstMatch(name);
  return variant == null ? null : _number(variant.group(1));
}

void _validateGeometry(PrinterProfile base, Map<String, dynamic> config) {
  final model = _optionalName(config['printer_model']);
  final diameters = _diameters(config);
  if (!_matchesIdentity(base, model, _variantNozzle(config)) ||
      (diameters != null &&
          (diameters.length != base.extruders ||
              diameters.any((diameter) => !_near(diameter, base.nozzle))))) {
    throw _incompatiblePrinter;
  }
  if (config.containsKey('extruders_count') &&
      _number(config['extruders_count']) != base.extruders) {
    throw _incompatiblePrinter;
  }
  if (config.containsKey('printable_height')) {
    final height = _number(config['printable_height']);
    if (height == null || !_near(height, base.height)) {
      throw _incompatiblePrinter;
    }
  }
  for (final field in ['printable_area', 'bed_shape']) {
    if (!config.containsKey(field)) continue;
    final expected = base.bedShape.isEmpty
        ? [
            [base.originX, base.originY],
            [base.originX + base.bed, base.originY],
            [base.originX + base.bed, base.originY + base.depth],
            [base.originX, base.originY + base.depth],
          ]
        : base.bedShape;
    final shape = _vector(config[field], maximum: expected.length + 1).map((
      point,
    ) {
      final coordinates = point is String ? point.split('x') : point;
      if (coordinates is! List || coordinates.length != 2) {
        throw _incompatiblePrinter;
      }
      final x = _number(coordinates[0]);
      final y = _number(coordinates[1]);
      if (x == null || y == null) throw _incompatiblePrinter;
      return [x, y];
    }).toList();
    if (shape.length == expected.length + 1 &&
        _samePoint(shape.first, shape.last)) {
      shape.removeLast();
    }
    if (shape.length != expected.length) throw _incompatiblePrinter;
    // The first vertex and winding may differ between equivalent outlines.
    final start = expected.indexWhere(
      (point) => _samePoint(point, shape.first),
    );
    if (start < 0 ||
        ![1, -1].any(
          (direction) => List.generate(
            shape.length,
            (i) => _samePoint(
              expected[(start + i * direction) % expected.length],
              shape[i],
            ),
          ).every((same) => same),
        )) {
      throw _incompatiblePrinter;
    }
  }
}

bool _samePoint(List<double> a, List<double> b) =>
    _near(a[0], b[0]) && _near(a[1], b[1]);

Map<String, dynamic> _decodeJson(Uint8List bytes) {
  if (bytes.length > _maxJson) throw _tooLarge;
  // Bound nesting before passing user data to the JSON decoder.
  var depth = 0;
  var quoted = false;
  var escaped = false;
  for (final byte in bytes) {
    if (escaped) {
      escaped = false;
    } else if (quoted && byte == 0x5c) {
      escaped = true;
    } else if (byte == 0x22) {
      quoted = !quoted;
    } else if (!quoted) {
      if (byte == 0x7b || byte == 0x5b) {
        if (++depth > 32) throw _tooLarge;
      } else if (byte == 0x7d || byte == 0x5d) {
        if (--depth < 0) throw _invalidJson;
      }
    }
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw _invalidJson;
  }
  if (decoded is! Map<String, dynamic>) throw _invalidJson;
  if (decoded.length > _maxFields) throw _tooLarge;
  return decoded;
}

// Orca's exporter writes classic, single-disk ZIP members with stored or raw
// deflated content. Read the central directory first so every offset and size
// can be checked before accessing member data.
class _PrinterArchive {
  final Uint8List _bytes;
  final ByteData _data;
  final _entries = <String, _ZipEntry>{};

  _PrinterArchive(this._bytes) : _data = ByteData.sublistView(_bytes) {
    final end = _endOfDirectory();
    final count = _short(end + 10);
    final directory = _long(end + 16);
    if (_short(end + 4) != 0 ||
        _short(end + 6) != 0 ||
        _short(end + 8) != count ||
        count == 0 ||
        count == 0xffff ||
        directory + _long(end + 12) != end) {
      throw _invalidBundle;
    }
    if (count > _maxEntries) throw _tooLarge;

    final names = <String>{};
    final regions = <(int, int)>[];
    var expanded = 0;
    var at = directory;
    for (var i = 0; i < count; i++) {
      if (at + 46 > end || _long(at) != 0x02014b50) throw _invalidBundle;
      final flags = _short(at + 8);
      final method = _short(at + 10);
      final crc = _long(at + 16);
      final compressed = _long(at + 20);
      final size = _long(at + 24);
      final nameLength = _short(at + 28);
      final next = at + 46 + nameLength + _short(at + 30) + _short(at + 32);
      final attributes = _long(at + 38);
      final mode = (attributes >> 16) & 0xf000;
      final local = _long(at + 42);
      if (next > end ||
          flags & ~0x080e != 0 ||
          (method != 0 && method != 8) ||
          (method == 0 && compressed != size) ||
          (method == 8 && compressed == 0) ||
          _short(at + 34) != 0 ||
          (mode != 0 && mode != 0x4000 && mode != 0x8000) ||
          attributes & 0x0400 != 0 ||
          local + 30 > directory) {
        throw _invalidBundle;
      }
      expanded += size;
      if (expanded > _maxExpanded) throw _tooLarge;

      final name = _archiveName(at + 46, nameLength);
      final folder = name.endsWith('/');
      final key = folder ? name.substring(0, name.length - 1) : name;
      if (!names.add(key.toLowerCase()) ||
          (folder && (size != 0 || mode == 0x8000)) ||
          (!folder && (mode == 0x4000 || attributes & 0x10 != 0))) {
        throw _invalidBundle;
      }

      if (_long(local) != 0x04034b50 ||
          _short(local + 6) != flags ||
          _short(local + 8) != method ||
          _short(local + 26) != nameLength) {
        throw _invalidBundle;
      }
      final start = local + 30 + nameLength + _short(local + 28);
      final finish = start + compressed;
      final descriptor = flags & 8 != 0;
      if (finish > directory ||
          name != _archiveName(local + 30, nameLength) ||
          !_matchesHeader(local + 14, crc, descriptor) ||
          !_matchesHeader(local + 18, compressed, descriptor) ||
          !_matchesHeader(local + 22, size, descriptor)) {
        throw _invalidBundle;
      }
      var regionEnd = finish;
      if (descriptor) {
        if (finish + 12 > directory) throw _invalidBundle;
        if (_long(finish) == 0x08074b50) regionEnd += 4;
        if (regionEnd + 12 > directory ||
            _long(regionEnd) != crc ||
            _long(regionEnd + 4) != compressed ||
            _long(regionEnd + 8) != size) {
          throw _invalidBundle;
        }
        regionEnd += 12;
      }
      regions.add((local, regionEnd));
      if (!folder) {
        _entries[name] = _ZipEntry(start, finish, size, crc, method);
      }
      at = next;
    }
    if (at != end) throw _invalidBundle;
    regions.sort((a, b) => a.$1.compareTo(b.$1));
    var offset = 0;
    for (final (start, finish) in regions) {
      if (start != offset) throw _invalidBundle;
      offset = finish;
    }
    if (offset != directory) throw _invalidBundle;
  }

  int _short(int offset) => _data.getUint16(offset, Endian.little);
  int _long(int offset) => _data.getUint32(offset, Endian.little);

  bool _matchesHeader(int offset, int expected, bool descriptor) {
    final value = _long(offset);
    return value == expected || (descriptor && value == 0);
  }

  int _endOfDirectory() {
    final lower = _bytes.length - 22 - 0xffff;
    for (var at = _bytes.length - 22; at >= 0 && at >= lower; at--) {
      if (_long(at) == 0x06054b50 &&
          at + 22 + _short(at + 20) == _bytes.length) {
        return at;
      }
    }
    throw _invalidBundle;
  }

  String _archiveName(int start, int length) {
    if (length == 0 || length > 1024) throw _invalidBundle;
    final String name;
    try {
      name = utf8.decode(Uint8List.sublistView(_bytes, start, start + length));
    } on FormatException {
      throw _invalidBundle;
    }
    final path = name.endsWith('/') ? name.substring(0, name.length - 1) : name;
    if (_controls.hasMatch(name) ||
        name.contains('\\') ||
        name.contains(':') ||
        path
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..')) {
      throw _invalidBundle;
    }
    return name;
  }

  bool containsFile(String name) => _entries.containsKey(name);

  Uint8List readJson(String name) {
    final entry = _entries[name];
    if (entry == null) throw _invalidBundle;
    if (entry.size > _maxJson) throw _tooLarge;
    final input = Uint8List.sublistView(_bytes, entry.start, entry.end);
    final Uint8List result;
    if (entry.method == 0) {
      result = input;
    } else {
      final sink = _InflateOutput(entry.size);
      try {
        ZLibDecoder(raw: true).startChunkedConversion(sink)
          ..add(input)
          ..close();
      } on FormatException {
        throw _invalidBundle;
      }
      result = sink.bytes;
    }
    if (_crc32(result) != entry.crc) throw _invalidBundle;
    return result;
  }
}

class _ZipEntry {
  final int start, end, size, crc, method;

  const _ZipEntry(this.start, this.end, this.size, this.crc, this.method);
}

class _InflateOutput extends ByteConversionSink {
  final Uint8List bytes;
  int _offset = 0;

  _InflateOutput(int size) : bytes = Uint8List(size);

  @override
  void add(List<int> chunk) {
    if (chunk.length > bytes.length - _offset) throw _invalidBundle;
    bytes.setRange(_offset, _offset + chunk.length, chunk);
    _offset += chunk.length;
  }

  @override
  void close() {
    if (_offset != bytes.length) throw _invalidBundle;
  }
}

final _crcTable = List.generate(256, (byte) {
  var crc = byte;
  for (var i = 0; i < 8; i++) {
    crc = (crc >>> 1) ^ (crc.isOdd ? 0xedb88320 : 0);
  }
  return crc;
});

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >>> 8);
  }
  return crc ^ 0xffffffff;
}
