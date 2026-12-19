import 'dart:collection';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../domain/print_settings.dart';
import 'orca_printer_import.dart';
import 'portable_settings.dart';

/// Device connections use a separate ID. Only the original catalog printer
/// supplies the bed, nozzle, vendor asset and compatibility metadata.
class ImportedPrinter extends PrinterProfile {
  final OrcaPrinterPreset source;
  final int _copy;

  ImportedPrinter._(this.source, String id, this._copy)
    : super(
        source.base.label,
        id,
        source.base.bed,
        source.base.height,
        source.base.depth,
        source.base.nozzle,
        source.base.extruders,
        _displayName(source.name, _copy),
        source.base.defaultLayer,
        source.base.vendor,
        source.base.originX,
        source.base.originY,
        source.base.bedShape,
        source.config['gcode_flavor'] as String? ?? source.base.gcodeFlavor,
      );

  static String _displayName(String name, int copy) =>
      copy == 1 ? name : '$name ($copy)';

  static ImportedPrinter create(
    OrcaPrinterPreset preset,
    List<PrinterProfile> catalog, {
    int copy = 1,
  }) {
    final base = catalog.where((p) => p.id == preset.base.id).firstOrNull;
    if (base == null || base is ImportedPrinter) {
      throw const FormatException('Unknown catalog printer.');
    }
    final checked = validateOrcaPrinter(preset.name, base, preset.config);
    if (checked.config.isEmpty ||
        portableSettings(checked.config).length != preset.config.length) {
      throw const FormatException('Unsupported printer settings.');
    }
    final config = SplayTreeMap<String, dynamic>.of(checked.config);
    final identity = jsonEncode([
      base.id,
      base.presetName,
      base.bed,
      base.depth,
      base.height,
      base.nozzle,
      base.extruders,
      base.originX,
      base.originY,
      base.bedShape,
      checked.name,
      config,
    ]);
    final id = 'local-${sha256.convert(utf8.encode(identity))}';
    final names = <String>{};
    for (final p in catalog) {
      if (p.id == id) {
        if (p is ImportedPrinter) return p;
        throw const FormatException('Duplicate printer identifier.');
      }
      names.add(p.presetName.toLowerCase());
    }
    while (names.contains(_displayName(checked.name, copy).toLowerCase())) {
      copy++;
    }
    return ImportedPrinter._(checked, id, copy);
  }

  Map<String, dynamic> toJson() => {
    'base': source.base.id,
    'name': source.name,
    'copy': _copy,
    'id': id,
    'config': source.config,
  };

  static List<ImportedPrinter> readAll(
    Object? raw,
    List<PrinterProfile> catalog,
  ) {
    if (raw == null) return const [];
    if (raw is! List || raw.length > 64) {
      throw const FormatException('Invalid printer library.');
    }
    final result = <ImportedPrinter>[];
    final byId = {for (final p in catalog) p.id: p};
    for (final record in raw) {
      if (record is! Map ||
          record['name'] is! String ||
          record['config'] is! Map<String, dynamic>) {
        throw const FormatException('Invalid local printer.');
      }
      final base = byId[record['base']];
      if (base == null) continue;
      final preset = validateOrcaPrinter(
        record['name'] as String,
        base,
        record['config'] as Map<String, dynamic>,
      );
      final copy = record['copy'] ?? 1;
      if (copy is! int || copy < 1 || copy > 10000) {
        throw const FormatException('Invalid printer copy number.');
      }
      final printer = create(preset, [...catalog, ...result], copy: copy);
      if (printer.id != record['id'] || result.contains(printer)) {
        throw const FormatException('Mismatched local printer.');
      }
      result.add(printer);
    }
    return List.unmodifiable(result);
  }
}
