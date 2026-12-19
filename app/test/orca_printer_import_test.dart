import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/services/orca_printer_import.dart';
import 'package:plate_studio/services/portable_settings.dart';

const _base = PrinterProfile(
  'Elegoo Centauri Carbon',
  'test-centauri-04',
  256,
  256,
  256,
  .4,
  1,
  'Elegoo Centauri Carbon 0.4 nozzle',
  .2,
  'Elegoo',
);
const _otherNozzle = PrinterProfile(
  'Elegoo Centauri Carbon',
  'test-centauri-06',
  256,
  256,
  256,
  .6,
  1,
  'Elegoo Centauri Carbon 0.6 nozzle',
  .2,
  'Elegoo',
);
const _bases = [_base, _otherNozzle];
const _start =
    'START_PRINT BED_TEMP=[bed_temperature_initial_layer_single]\n'
    'M117 Ready\r\n\t;Indented comment\n';
const _end = 'END_PRINT\n';

const _manifestName = 'bundle_structure.json';
const _basePath = 'printer/Elegoo/Cosmos Parent.json';
const _childPath = 'printer/Elegoo/Cosmos Child.json';
const _processPath = 'process/Standard.json';
const _filamentPath = 'filament/PLA.json';
const _assetPath = 'bed/0/texture.png';

Uint8List _json(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

Future<List<OrcaPrinterPreset>> _readJson(Map<String, Object?> config) {
  return readOrcaPrinters(
    XFile.fromData(_json(config), path: 'Cosmos.JSON'),
    _bases,
  );
}

Map<String, Object?> _fixture([Map<String, Object?> extra = const {}]) => {
  'name': 'COSMOS Klipper',
  'from': 'User',
  'inherits': _base.presetName,
  'gcode_flavor': 'klipper',
  'machine_start_gcode': _start,
  ...extra,
};

Map<String, Object?> _manifest([Map<String, Object?> extra = const {}]) => {
  'version': '',
  'bundle_id': 'offline_fixture',
  'bundle_type': 'printer config bundle',
  'printer_preset_name': 'Cosmos Child',
  'printer_config': [_childPath, _basePath],
  'process_config': [_processPath],
  'filament_config': [_filamentPath],
  'printer_asset': {
    _childPath: {'bed_custom_texture': _assetPath},
  },
  ...extra,
};

Map<String, Uint8List> _entries({
  Map<String, Object?> manifest = const {},
  Map<String, Object?> child = const {},
  Map<String, Object?> parent = const {},
}) => {
  _manifestName: _json(_manifest(manifest)),
  _childPath: _json({
    'name': 'Cosmos Child',
    'inherits': 'Cosmos Parent',
    'machine_end_gcode': _end,
    ...child,
  }),
  _basePath: _json(_fixture({'name': 'Cosmos Parent', ...parent})),
  _processPath: _json({
    'type': 'process',
    'post_process': ['unused'],
  }),
  _filamentPath: _json({'type': 'filament', 'filament_end_gcode': 'unused'}),
  _assetPath: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]),
};

Future<List<OrcaPrinterPreset>> _readBundle(Uint8List bytes) =>
    readOrcaPrinters(XFile.fromData(bytes, path: 'test.orca_printer'), _bases);

Matcher _error(OrcaPrinterImportError reason) => throwsA(
  isA<OrcaPrinterImportException>().having((e) => e.reason, 'reason', reason),
);

/// Writes the ZIP32 layout used by Orca's miniz exporter, including the
/// optional data descriptor following compressed data.
Uint8List _zip(
  Map<String, Uint8List> entries, {
  bool deflate = true,
  bool descriptor = true,
  String? corrupted,
  String? understated,
  String? symlink,
  String? encrypted,
  String? mismatchedName,
}) {
  final archive = BytesBuilder();
  final central = BytesBuilder();
  final method = deflate ? 8 : 0;
  for (final entry in entries.entries) {
    final name = utf8.encode(entry.key);
    final raw = entry.value;
    final compressed = deflate ? ZLibEncoder(raw: true).convert(raw) : raw;
    final crc = entry.key == corrupted ? 0 : _gzipCrc(raw);
    final size = entry.key == understated ? 2 : raw.length;
    final offset = archive.length;
    final flags =
        0x800 | (descriptor ? 8 : 0) | (entry.key == encrypted ? 1 : 0);

    final local = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, method, Endian.little)
      ..setUint32(14, descriptor ? 0 : crc, Endian.little)
      ..setUint32(18, descriptor ? 0 : compressed.length, Endian.little)
      ..setUint32(22, descriptor ? 0 : size, Endian.little)
      ..setUint16(26, name.length, Endian.little);

    archive
      ..add(local.buffer.asUint8List())
      ..add(entry.key == mismatchedName ? [0x58, ...name.skip(1)] : name)
      ..add(compressed);
    if (descriptor) {
      final footer = ByteData(16)
        ..setUint32(0, 0x08074b50, Endian.little)
        ..setUint32(4, crc, Endian.little)
        ..setUint32(8, compressed.length, Endian.little)
        ..setUint32(12, size, Endian.little);
      archive.add(footer.buffer.asUint8List());
    }

    final record = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(4, 0x0314, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, flags, Endian.little)
      ..setUint16(10, method, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, compressed.length, Endian.little)
      ..setUint32(24, size, Endian.little)
      ..setUint16(28, name.length, Endian.little)
      ..setUint32(38, entry.key == symlink ? 0xa0000000 : 0, Endian.little)
      ..setUint32(42, offset, Endian.little);
    central
      ..add(record.buffer.asUint8List())
      ..add(name);
  }
  final footer = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, entries.length, Endian.little)
    ..setUint16(10, entries.length, Endian.little)
    ..setUint32(12, central.length, Endian.little)
    ..setUint32(16, archive.length, Endian.little);
  return (archive
        ..add(central.takeBytes())
        ..add(footer.buffer.asUint8List()))
      .takeBytes();
}

int _gzipCrc(List<int> bytes) {
  final gzipBytes = Uint8List.fromList(gzip.encode(bytes));
  return ByteData.sublistView(
    gzipBytes,
  ).getUint32(gzipBytes.length - 8, Endian.little);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Android printer document picker', () {
    const channel = MethodChannel('plate_studio/mobile');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('passes JSON and bundle bytes to the importer', () async {
      for (final (suffix, bytes, expectedName) in [
        (
          '.json',
          _json(_fixture({'machine_end_gcode': _end})),
          'COSMOS Klipper',
        ),
        ('.orca_printer', _zip(_entries()), 'Cosmos Child'),
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openOrcaPrinterDocument');
          return {'suffix': suffix, 'bytes': bytes};
        });
        final picked = (await pickAndroidOrcaPrinterDocument())!;
        final profiles = await readOrcaPrinters(picked, _bases);
        expect(profiles.first.name, expectedName);
        expect(profiles.first.config['machine_start_gcode'], _start);
        expect(profiles.first.config['machine_end_gcode'], _end);
      }
    });

    test('reports cancellation and preserves native import errors', () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await pickAndroidOrcaPrinterDocument(), isNull);

      for (final (code, reason) in [
        ('orcaPrinterTooLarge', OrcaPrinterImportError.tooLarge),
        ('orcaPrinterUnsupported', OrcaPrinterImportError.unsupportedFile),
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(code: code);
        });
        await expectLater(pickAndroidOrcaPrinterDocument(), _error(reason));
      }
    });
  });

  test('escapes only the engine copy of machine G-code strings', () {
    const raw =
        r'; literal \n and \r and \\ backslashes'
        '\r\nG90\n';
    const escaped =
        r'; literal \\n and \\r and \\\\ backslashes'
        '\r\nG90\n';
    final profile = {
      'machine_start_gcode': raw,
      'machine_end_gcode': raw,
      'printer_settings_id': r'printer\name',
      'layer_height': '0.2',
    };

    expect(escapeOrcaMachineGcode(profile), {
      ...profile,
      'machine_start_gcode': escaped,
      'machine_end_gcode': escaped,
    });
    expect(profile['machine_start_gcode'], raw);
    expect(profile['machine_end_gcode'], raw);
  });

  test(
    'reads a desktop user diff without type and preserves Klipper templates',
    () async {
      final imported = (await _readJson(
        _fixture({
          'machine_end_gcode': _end,
          'printer_model': _base.label,
          'nozzle_diameter': ['0.4'],
          'printer_variant': '0.4',
          'printable_height': '256',
          'printable_area': ['256x0', '0x0', '0x256', '256x256', '256x0'],
          'retraction_length': ['0.7'],
          'post_process': ['discard'],
          'printhost_apikey': 'discard',
          'printhost_password': 'discard',
          'print_host': 'discard',
          'bed_custom_model': '/discard',
          'wall_loops': 'discard',
        }),
      )).single;
      expect(imported.name, 'COSMOS Klipper');
      expect(imported.base, same(_base));
      expect(imported.config, {
        'gcode_flavor': 'klipper',
        'machine_start_gcode': _start,
        'machine_end_gcode': _end,
        'retraction_length': ['0.7'],
      });
      expect(imported.skipped, [
        'bed_custom_model',
        'post_process',
        'print_host',
        'printhost_apikey',
        'printhost_password',
        'wall_loops',
      ]);
      expect(() => imported.config.clear(), throwsUnsupportedError);
      expect(
        () => (imported.config['retraction_length'] as List).clear(),
        throwsUnsupportedError,
      );
      expect(() => imported.skipped.clear(), throwsUnsupportedError);
    },
  );

  test(
    'resolves known printer by model and matching nozzle or preset name',
    () async {
      final byModel = (await _readJson({
        'type': 'machine',
        'name': 'Cosmos 0.6',
        'printer_model': _base.label,
        'nozzle_diameter': ['0.6'],
        'machine_start_gcode': _start,
      })).single;
      final byName = (await _readJson(
        _fixture({
          'type': 'machine',
          'name': _otherNozzle.presetName,
          'nozzle_diameter': ['0.6'],
        }),
      )).single;
      expect(byModel.base.id, _otherNozzle.id);
      expect(byName.base.id, _otherNozzle.id);
    },
  );

  test(
    'rejects unknown ancestry, incompatible hardware, and other preset types',
    () async {
      for (final (fields, reason)
          in <(Map<String, Object?>, OrcaPrinterImportError)>[
            (
              {'inherits': 'Unknown printer'},
              OrcaPrinterImportError.unknownBase,
            ),
            (
              {'printer_model': 'Different printer'},
              OrcaPrinterImportError.incompatiblePrinter,
            ),
            (
              {
                'nozzle_diameter': ['0.6'],
              },
              OrcaPrinterImportError.incompatiblePrinter,
            ),
            (
              {
                'nozzle_diameter': ['0.4', '0.4'],
              },
              OrcaPrinterImportError.incompatiblePrinter,
            ),
            (
              {'printable_height': '300'},
              OrcaPrinterImportError.incompatiblePrinter,
            ),
            (
              {
                'printable_area': ['0x0', '256x0', '256x246', '0x256'],
              },
              OrcaPrinterImportError.incompatiblePrinter,
            ),
            ({'type': 'process'}, OrcaPrinterImportError.invalidPreset),
            ({'gcode_flavor': 'unknown'}, OrcaPrinterImportError.invalidPreset),
            (
              {'machine_start_gcode': 'G28\u0000'},
              OrcaPrinterImportError.invalidPreset,
            ),
          ]) {
        await expectLater(_readJson(_fixture(fields)), _error(reason));
      }
    },
  );

  test(
    'reads stored and deflated Orca bundles with nested printer ancestry',
    () async {
      for (final deflate in [false, true]) {
        final profiles = await _readBundle(
          _zip(_entries(), deflate: deflate, descriptor: deflate),
        );
        expect(profiles.map((profile) => profile.name), [
          'Cosmos Child',
          'Cosmos Parent',
        ]);
        expect(profiles.first.base.id, _base.id);
        expect(profiles.first.config, {
          'machine_start_gcode': _start,
          'machine_end_gcode': _end,
          'gcode_flavor': 'klipper',
        });
        expect(profiles.first.skipped, isEmpty);
      }
    },
  );

  test(
    'rejects a missing manifest, undeclared preset, and cyclic inheritance',
    () async {
      final missing = _entries()..remove(_manifestName);
      await expectLater(
        _readBundle(_zip(missing)),
        _error(OrcaPrinterImportError.invalidBundle),
      );
      await expectLater(
        _readBundle(
          _zip(
            _entries(
              manifest: {
                'printer_config': ['printer/missing.json'],
              },
            ),
          ),
        ),
        _error(OrcaPrinterImportError.invalidBundle),
      );
      await expectLater(
        _readBundle(
          _zip(_entries(manifest: {'bundle_type': 'filament config bundle'})),
        ),
        _error(OrcaPrinterImportError.invalidBundle),
      );
      await expectLater(
        _readBundle(_zip(_entries(parent: {'inherits': 'Cosmos Child'}))),
        _error(OrcaPrinterImportError.invalidPreset),
      );
    },
  );

  test(
    'rejects unsafe ZIP entry names, headers, and decompressed sizes',
    () async {
      final fixture = _entries();
      for (final bytes in [
        _zip({...fixture, '../outside.json': _json({})}),
        _zip({...fixture, '/absolute.json': _json({})}),
        _zip({...fixture, 'printer\\outside.json': _json({})}),
        _zip({...fixture, _childPath.toUpperCase(): _json({})}),
        _zip(fixture, symlink: _assetPath),
        _zip(fixture, encrypted: _assetPath),
        _zip(fixture, mismatchedName: _assetPath),
        _zip(fixture, corrupted: _childPath),
        _zip(fixture, understated: _childPath),
      ]) {
        await expectLater(
          _readBundle(bytes),
          _error(OrcaPrinterImportError.invalidBundle),
        );
      }
    },
  );

  test('bounds standalone JSON, nesting, and archive expansion', () async {
    await expectLater(
      _readJson({
        'name': 'Large',
        'padding': List.filled(512 * 1024, 'x').join(),
      }),
      _error(OrcaPrinterImportError.tooLarge),
    );
    Object? nested;
    for (var i = 0; i < 32; i++) {
      nested = [nested];
    }
    await expectLater(
      _readJson(_fixture({'nested': nested})),
      _error(OrcaPrinterImportError.tooLarge),
    );
    final entries = _entries();
    final ignored = Uint8List(17 * 1024 * 1024);
    entries['bed/0/large.stl'] = ignored;
    entries['bed/0/other.stl'] = ignored;
    await expectLater(
      _readBundle(_zip(entries)),
      _error(OrcaPrinterImportError.tooLarge),
    );
  });

  test('rejects zero reviewed settings on import and reload', () async {
    final ignored = {
      'post_process': ['discard'],
      'printhost_apikey': 'discard',
      'layer_height': '0.2',
    };
    await expectLater(
      _readJson({'name': 'Ignored', 'inherits': _base.presetName, ...ignored}),
      _error(OrcaPrinterImportError.invalidPreset),
    );
    expect(
      () => validateOrcaPrinter('Ignored', _base, ignored),
      _error(OrcaPrinterImportError.invalidPreset),
    );
  });

  test(
    'all reviewed machine overrides survive the profile allowlist and reload',
    () {
      final fields = <String, dynamic>{
        'gcode_flavor': 'klipper',
        for (final script in [
          'machine_start_gcode',
          'machine_end_gcode',
          'machine_pause_gcode',
          'before_layer_change_gcode',
          'layer_change_gcode',
          'change_filament_gcode',
          'time_lapse_gcode',
        ])
          script: _start,
        for (final flag in [
          'emit_machine_limits_to_gcode',
          'gcode_skip_config_block',
          'use_firmware_retraction',
          'use_relative_e_distances',
        ])
          flag: '1',
        'retract_when_changing_layer': ['1'],
        'wipe': ['0'],
        for (final axis in ['x', 'y', 'z', 'e']) ...{
          'machine_max_acceleration_$axis': ['10', '10'],
          'machine_max_speed_$axis': ['10', '10'],
          'machine_max_jerk_$axis': ['10', '10'],
        },
        'machine_max_acceleration_extruding': ['10', '10'],
        'machine_max_acceleration_retracting': ['10', '10'],
        'machine_max_acceleration_travel': ['10', '10'],
        'machine_max_junction_deviation': ['0.01', '0.01'],
        for (final retraction in [
          'retraction_length',
          'retraction_minimum_travel',
          'retraction_speed',
          'deretraction_speed',
          'retract_restart_extra',
          'retract_length_toolchange',
          'retract_restart_extra_toolchange',
          'z_hop',
          'wipe_distance',
        ])
          retraction: ['0.5'],
      };
      final imported = validateOrcaPrinter('Restored', _base, {
        ...fields,
        'print_host': 'discard',
        'post_process': ['discard'],
      });
      expect(imported.config, fields);
      expect(imported.skipped, ['post_process', 'print_host']);
      expect(portableSettings(imported.config), fields);
      final restored = validateOrcaPrinter(
        imported.name,
        imported.base,
        jsonDecode(jsonEncode(imported.config)) as Map<String, dynamic>,
      );
      expect(restored.config, fields);
    },
  );
}
