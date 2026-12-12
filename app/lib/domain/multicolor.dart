import 'dart:math' as math;
import 'package:flutter/material.dart';

/// A named filament color swatch offered in the filament color picker.
class FilamentSwatch {
  final String name;
  final String hex;
  const FilamentSwatch(this.name, this.hex);

  Color get color => FilamentPalette.parseHex(hex);
}

/// Filament color palette, hex conversion, contrast helpers, and toolhead labels
/// shared across Prepare, 3D Viewport, Preview, AMS sync, and Print dialogs.
class FilamentPalette {
  /// 16 visually distinct default slot colors (matching OrcaSlicer's 16-slot limit).
  static const List<String> defaultSlotHexes = [
    '#40BF6B', // 1: Emerald Green
    '#3B82F6', // 2: Cobalt Blue
    '#F59E0B', // 3: Amber Orange
    '#C04FD8', // 4: Magenta
    '#EF4444', // 5: Signal Red
    '#FACC15', // 6: Sunflower Yellow
    '#06B6D4', // 7: Cyan
    '#ECEFF4', // 8: Matte White
    '#333740', // 9: Charcoal Black
    '#84CC16', // 10: Lime
    '#EC4899', // 11: Rose Pink
    '#6366F1', // 12: Indigo
    '#C26B46', // 13: Terracotta
    '#D4AF37', // 14: Silk Gold
    '#A8B0BA', // 15: Silver Grey
    '#34D399', // 16: Mint Teal
  ];

  /// Curated 24-color filament swatch library for the color picker.
  static const List<FilamentSwatch> pickerSwatches = [
    FilamentSwatch('White', '#F4F6F8'),
    FilamentSwatch('Warm White', '#E7DEC8'),
    FilamentSwatch('Silver', '#A8B0BA'),
    FilamentSwatch('Grey', '#6E747E'),
    FilamentSwatch('Charcoal', '#333740'),
    FilamentSwatch('Black', '#181A1F'),
    FilamentSwatch('Red', '#E53935'),
    FilamentSwatch('Crimson', '#B71C1C'),
    FilamentSwatch('Orange', '#F57C00'),
    FilamentSwatch('Amber', '#F59E0B'),
    FilamentSwatch('Yellow', '#FACC15'),
    FilamentSwatch('Gold', '#D4AF37'),
    FilamentSwatch('Lime', '#84CC16'),
    FilamentSwatch('Green', '#40BF6B'),
    FilamentSwatch('Forest', '#1B7A43'),
    FilamentSwatch('Teal', '#009688'),
    FilamentSwatch('Cyan', '#06B6D4'),
    FilamentSwatch('Sky Blue', '#38BDF8'),
    FilamentSwatch('Blue', '#3B82F6'),
    FilamentSwatch('Navy', '#1E3A8A'),
    FilamentSwatch('Indigo', '#6366F1'),
    FilamentSwatch('Purple', '#9333EA'),
    FilamentSwatch('Magenta', '#C04FD8'),
    FilamentSwatch('Pink', '#EC4899'),
    FilamentSwatch('Brown', '#795548'),
    FilamentSwatch('Terracotta', '#C26B46'),
    FilamentSwatch('Tan', '#C8A97E'),
    FilamentSwatch('Mint', '#34D399'),
  ];

  static String defaultHexForSlot(int index) =>
      defaultSlotHexes[index.abs() % defaultSlotHexes.length];

  /// Parses `#RRGGBB`, `RRGGBB`, `#RRGGBBAA`, or Bambu AMS `RRGGBBAA` strings.
  static Color parseHex(String? raw, {Color? fallback}) {
    final fallbackColor = fallback ?? const Color(0xFF40BF6B);
    if (raw == null) return fallbackColor;
    var cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length == 8) {
      // Bambu AMS and OrcaSlicer use RRGGBBAA (alpha last).
      cleaned = cleaned.substring(0, 6);
    }
    if (cleaned.length != 6) return fallbackColor;
    final rgb = int.tryParse(cleaned, radix: 16);
    if (rgb == null) return fallbackColor;
    return Color(0xFF000000 | rgb);
  }

  static String toHex(Color color) {
    final r = (color.r * 255.0).round().clamp(0, 255);
    final g = (color.g * 255.0).round().clamp(0, 255);
    final b = (color.b * 255.0).round().clamp(0, 255);
    return '#'
        '${r.toRadixString(16).padLeft(2, '0')}'
        '${g.toRadixString(16).padLeft(2, '0')}'
        '${b.toRadixString(16).padLeft(2, '0')}'
        .toUpperCase();
  }

  static List<double> toRgbaList(Color color) => [color.r, color.g, color.b, 1.0];

  static Color contrastText(Color background) =>
      background.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;

  /// Human-readable toolhead / nozzle label for a 1-based extruder index.
  static String toolheadLabel(
    int oneBasedExtruder,
    int totalExtruders, {
    required bool isBambu,
    bool compact = false,
  }) {
    final idx = oneBasedExtruder.clamp(1, math.max(1, totalExtruders));
    if (totalExtruders <= 1) return compact ? 'T0' : 'Nozzle 1';
    if (isBambu && totalExtruders == 2) {
      if (compact) return idx == 1 ? 'L' : 'R';
      return idx == 1 ? 'Left nozzle (T0)' : 'Right nozzle (T1)';
    }
    return compact ? 'T${idx - 1}' : 'Toolhead T${idx - 1}';
  }

  static double colorDistance(Color a, Color b) {
    final dr = a.r - b.r;
    final dg = a.g - b.g;
    final db = a.b - b.b;
    return math.sqrt(dr * dr + dg * dg + db * db);
  }
}

/// Computes OrcaSlicer-compatible purge / flushing volume matrices (`N × N`).
/// Transitions between distinct physical nozzles/toolheads require `0 mm³`
/// flushing, whereas single-nozzle AMS/MMU transitions scale with color
/// luminance and chromatic contrast.
class FlushVolumeCalculator {
  static const int minSameNozzleVolume = 90;
  static const int maxSameNozzleVolume = 600;

  static List<int> computeMatrix({
    required List<Color> colors,
    required List<int> extruderMap,
    double multiplier = 1.0,
  }) {
    final n = colors.length;
    if (n == 0) return const [];
    final m = multiplier.clamp(0.0, 3.0);
    final result = List<int>.filled(n * n, 0);
    for (var from = 0; from < n; from++) {
      for (var to = 0; to < n; to++) {
        if (from == to) {
          result[from * n + to] = 0;
          continue;
        }
        final extFrom = from < extruderMap.length ? extruderMap[from] : 1;
        final extTo = to < extruderMap.length ? extruderMap[to] : 1;
        if (extFrom != extTo) {
          // Separate physical nozzles/toolheads do not share a melt zone.
          result[from * n + to] = 0;
          continue;
        }
        final cFrom = colors[from];
        final cTo = colors[to];
        final lumFrom = cFrom.computeLuminance();
        final lumTo = cTo.computeLuminance();
        final dist = FilamentPalette.colorDistance(cFrom, cTo); // 0..1.73
        // Dark -> Light transitions require substantially more flushing than
        // Light -> Dark transitions.
        final darkToLight = math.max(0.0, lumTo - lumFrom);
        final lightToDark = math.max(0.0, lumFrom - lumTo);
        final base =
            110.0 + darkToLight * 380.0 + lightToDark * 90.0 + dist * 110.0;
        final scaled = (base * m).round();
        result[from * n + to] = scaled.clamp(
          m == 0 ? 0 : minSameNozzleVolume,
          maxSameNozzleVolume,
        );
      }
    }
    return result;
  }

  /// Derives OrcaSlicer's `flush_volumes_vector` (`2 * N` values: flush out,
  /// flush in) from an `N × N` matrix.
  static List<String> vectorFromMatrix(List<int> matrix, int count) {
    if (count <= 0) return const [];
    final out = <String>[];
    for (var i = 0; i < count; i++) {
      var maxOut = 0;
      var maxIn = 0;
      for (var j = 0; j < count; j++) {
        if (i == j) continue;
        final vOut = (i * count + j) < matrix.length ? matrix[i * count + j] : 0;
        final vIn = (j * count + i) < matrix.length ? matrix[j * count + i] : 0;
        if (vOut > maxOut) maxOut = vOut;
        if (vIn > maxIn) maxIn = vIn;
      }
      out.add('${math.max(0, maxOut ~/ 2)}');
      out.add('${math.max(0, maxIn ~/ 2)}');
    }
    return out;
  }
}

/// Automatic Bambu Lab AMS tray matching by material family and spool color.
class AmsTrayMatcher {
  static const _materials = [
    'PLA-CF',
    'PETG-CF',
    'PAHT-CF',
    'PA-CF',
    'PET-CF',
    'PLA',
    'PETG',
    'ABS',
    'ASA',
    'TPU',
    'PVA',
    'HIPS',
    'PC',
    'PA',
    'SUPPORT',
  ];

  static String extractMaterial(String name) {
    final upper = name.toUpperCase();
    for (final mat in _materials) {
      if (upper.contains(mat)) return mat;
    }
    return '';
  }

  /// Returns a 0-based Bambu AMS slot (`ams * 4 + tray`) or `-1` (External spool)
  /// for each project filament slot.
  static List<int> matchTrays({
    required List<String> filamentNames,
    required List<Color> filamentColors,
    required List<Map<String, dynamic>> trays,
  }) {
    final available = trays
        .where(
          (t) =>
              t['slot'] is int &&
              '${t['tray_type'] ?? ''}'.trim().isNotEmpty &&
              '${t['tray_type']}'.toUpperCase() != 'EMPTY',
        )
        .toList();
    if (available.isEmpty) {
      return List<int>.filled(filamentNames.length, -1);
    }

    final usedSlots = <int>{};
    final result = List<int>.filled(filamentNames.length, -1);

    for (var i = 0; i < filamentNames.length; i++) {
      final wantMat = extractMaterial(filamentNames[i]);
      final wantColor = i < filamentColors.length
          ? filamentColors[i]
          : FilamentPalette.parseHex(FilamentPalette.defaultHexForSlot(i));

      Map<String, dynamic>? best;
      var bestScore = double.infinity;
      for (final tray in available) {
        final slot = tray['slot'] as int;
        final trayMat = extractMaterial('${tray['tray_type'] ?? ''}');
        final trayColor = FilamentPalette.parseHex(
          tray['tray_color'] as String?,
        );
        var score = FilamentPalette.colorDistance(wantColor, trayColor);
        if (wantMat.isNotEmpty && trayMat.isNotEmpty) {
          if (wantMat != trayMat) {
            // Allow PLA-CF / PLA family slightly closer than unrelated materials.
            final sameFamily =
                wantMat.split('-').first == trayMat.split('-').first;
            score += sameFamily ? 0.45 : 3.0;
          }
        }
        if (usedSlots.contains(slot)) {
          score += 5.0;
        }
        if (score < bestScore) {
          bestScore = score;
          best = tray;
        }
      }
      if (best != null) {
        final slot = best['slot'] as int;
        result[i] = slot;
        usedSlots.add(slot);
      }
    }
    return result;
  }
}
