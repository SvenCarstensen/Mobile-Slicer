import 'dart:math' as math;

/// Shared virtual table layout for arranging multiple build plates side-by-side
/// in the 3D viewport (matched identically in Android OpenGL and iOS Metal).
///
/// Each plate has a stable table-centered position based only on [plateCount]
/// so selecting another plate or object never makes plates jump across screen.
class PlateLayout {
  static const int maxColumns = 3;
  static const double spacingFactor = 1.24;

  static int columns(int plateCount) =>
      math.min(maxColumns, math.max(1, plateCount));

  static int rows(int plateCount) {
    final cols = columns(plateCount);
    return (math.max(1, plateCount) + cols - 1) ~/ cols;
  }

  static double stepX(double bed) => bed * spacingFactor;
  static double stepY(double depth) => depth * spacingFactor;

  /// Fixed center offset [dx, dy] in Dart Z-up table coordinates for
  /// [plateIndex] within a table of [plateCount] plates centered at [0, 0].
  static List<double> plateOffset(
    int plateIndex,
    int plateCount,
    double bed,
    double depth,
  ) {
    if (plateCount <= 1) return const [0.0, 0.0];
    final cols = columns(plateCount);
    final rowCount = rows(plateCount);
    final col = plateIndex % cols;
    final row = plateIndex ~/ cols;
    final centerCol = (cols - 1) / 2.0;
    final centerRow = (rowCount - 1) / 2.0;
    return [
      (col - centerCol) * stepX(bed),
      -(row - centerRow) * stepY(depth),
    ];
  }

  /// Center offset [dx, dy] of [plateIndex] relative to [activePlate].
  static List<double> relativeOffset(
    int plateIndex,
    int activePlate,
    int plateCount,
    double bed,
    double depth,
  ) {
    if (plateCount <= 1 || plateIndex == activePlate) return const [0.0, 0.0];
    final a = plateOffset(plateIndex, plateCount, bed, depth);
    final b = plateOffset(activePlate, plateCount, bed, depth);
    return [a[0] - b[0], a[1] - b[1]];
  }

  /// Finds the plate index whose bounding rectangle contains [x, y] in active-plate
  /// coordinates (where the active plate spans [0..bed] × [0..depth]).
  /// Returns null if the point lies outside every plate.
  static int? plateAt(
    double x,
    double y,
    int activePlate,
    int plateCount,
    double bed,
    double depth,
  ) {
    for (var i = 0; i < plateCount; i++) {
      final off = relativeOffset(i, activePlate, plateCount, bed, depth);
      final lx = x - off[0];
      final ly = y - off[1];
      if (lx >= 0 && lx <= bed && ly >= 0 && ly <= depth) {
        return i;
      }
    }
    return null;
  }
}
