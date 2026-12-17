import 'print_settings.dart';
import '../store_client.dart';

/// Groups the flat printer/nozzle preset catalog by manufacturer and printer model
/// so users can select models and configure nozzle diameters per model.
class PrinterModelGroup {
  final String vendor;
  final String modelName;
  final List<PrinterProfile> presets;

  const PrinterModelGroup({
    required this.vendor,
    required this.modelName,
    required this.presets,
  });

  String get key => '$vendor::$modelName';
  String get vendorDisplayName => formatVendorName(vendor);
  PrinterProfile get primary => presets.first;

  /// Picks the best initial nozzle preset when a user selects a printer model:
  /// prefers a standard 0.4 mm nozzle without specialty suffixes, otherwise 0.4 mm,
  /// otherwise the first available preset.
  PrinterProfile get defaultPreset {
    final standard04 = presets.where(
      (p) =>
          (p.nozzle - 0.4).abs() < 0.001 &&
          nozzleLabel(p) == '0.4 mm',
    );
    if (standard04.isNotEmpty) return standard04.first;
    final any04 = presets.where((p) => (p.nozzle - 0.4).abs() < 0.001);
    if (any04.isNotEmpty) return any04.first;
    return presets.first;
  }

  /// Human-readable nozzle label for a preset inside this model group.
  /// Shows e.g. "0.4 mm" when unique, or includes the variant qualifier
  /// (e.g. "0.4 mm · HF", "0.4 mm · Dual") when multiple presets share a diameter.
  String nozzleLabel(PrinterProfile preset) {
    final base = formatNozzleDiameter(preset.nozzle);
    final sameDiameter = presets
        .where((p) => (p.nozzle - preset.nozzle).abs() < 0.001)
        .toList();
    if (sameDiameter.length <= 1) return base;
    final variant = _extractVariant(preset, modelName);
    return variant.isEmpty ? base : '$base · $variant';
  }

  static String formatVendorName(String vendor) =>
      vendor == 'BBL' ? 'Bambu Lab' : vendor;

  static String formatNozzleDiameter(double nozzle) {
    var s = nozzle.toStringAsFixed(2);
    if (s.endsWith('0')) s = s.substring(0, s.length - 1);
    if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
    return '$s mm';
  }

  static String _extractVariant(PrinterProfile preset, String modelName) {
    var rest = preset.presetName.trim();
    if (rest.toLowerCase().startsWith(modelName.toLowerCase())) {
      rest = rest.substring(modelName.length).trim();
    }
    // Remove leading nozzle number and "nozzle" word while preserving qualifiers
    // like "HF", "Hardened Steel", "High-Speed", "(Dual)", "- Ender-3 V3", etc.
    rest = rest
        .replaceFirst(RegExp(r'^\(?\s*\d+(?:\.\d+)?(?:\s*mm)?\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bnozzle\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'^\s*[-–—·:,()\[\]]+\s*'), '')
        .replaceAll(RegExp(r'\s*[-–—·:,()\[\]]+\s*$'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    return rest;
  }

  static List<PrinterModelGroup>? _cached;

  /// All printer models grouped from [PrinterProfile.values], sorted by
  /// vendor display name then model name.
  static List<PrinterModelGroup> all() =>
      storeClient ? groupProfiles(PrinterProfile.values) : _cached ??= groupProfiles(PrinterProfile.values);

  static List<PrinterModelGroup> groupProfiles(List<PrinterProfile> profiles) {
    final buckets = <String, List<PrinterProfile>>{};
    for (final p in profiles) {
      final k = '${p.vendor}::${p.label}';
      buckets.putIfAbsent(k, () => <PrinterProfile>[]).add(p);
    }
    final groups = <PrinterModelGroup>[];
    for (final list in buckets.values) {
      list.sort((a, b) {
        final cmp = a.nozzle.compareTo(b.nozzle);
        return cmp != 0 ? cmp : a.presetName.compareTo(b.presetName);
      });
      groups.add(
        PrinterModelGroup(
          vendor: list.first.vendor,
          modelName: list.first.label,
          presets: List.unmodifiable(list),
        ),
      );
    }
    groups.sort((a, b) {
      final v = a.vendorDisplayName.toLowerCase().compareTo(
        b.vendorDisplayName.toLowerCase(),
      );
      if (v != 0) return v;
      return a.modelName.toLowerCase().compareTo(b.modelName.toLowerCase());
    });
    return List.unmodifiable(groups);
  }
}
