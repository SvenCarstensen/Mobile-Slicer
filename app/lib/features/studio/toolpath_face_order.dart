part of 'toolpath_view.dart';

const _faceTolerance = 1e-7;
// Rasterization can sample both edges of an almost-touching pair. Give those
// sides a consistent draw order without changing their actual coverage.
const _rasterOverlap = 1 / 32;

// The overview has a level roof and vertical sides. A point at a higher Z on
// the same camera ray is always nearer, so the common roof is painted last.
List<_Polygon>? _orderOverviewFaces(
  List<_Polygon> polygons,
  List<double> positions,
  List<double> heights,
  double cos,
  double sin,
  void Function(_Polygon, double) splitAt,
) {
  final roof = <_Polygon>[], exteriorRoof = <_Polygon>[];
  final sides = <_ProjectedSide>[];
  var roofZ = double.negativeInfinity;
  for (final face in polygons) {
    final a = face.a, b = face.b, c = face.c, d = face.d;
    if (d < 0) return null;
    final az = heights[a], bz = heights[b];
    final cz = heights[c], dz = heights[d];
    if ((az - bz).abs() <= _faceTolerance &&
        (az - cz).abs() <= _faceTolerance &&
        (az - dz).abs() <= _faceTolerance) {
      if (roofZ.isFinite && (roofZ - az).abs() > _faceTolerance) return null;
      roofZ = az;
      // Exactly coplanar exterior roof overlaps retain their exterior color.
      (face.band == 1 ? exteriorRoof : roof).add(face);
      continue;
    }

    // The projected top and bottom corners of a vertical side share their
    // horizontal coordinate. Determine which edge is the upper one.
    final abEven = (az - bz).abs() <= _faceTolerance;
    if (abEven
        ? (cz - dz).abs() > _faceTolerance
        : (az - dz).abs() > _faceTolerance ||
              (bz - cz).abs() > _faceTolerance) {
      return null;
    }
    final high = abEven
        ? (az > cz ? (a, b, d, c) : (d, c, a, b))
        : (az > bz ? (a, d, b, c) : (b, c, a, d));
    final (left, right, bottomLeft, bottomRight) = high;
    final x = positions[2 * left], endX = positions[2 * right];
    final y = positions[2 * left + 1], endY = positions[2 * right + 1];
    if ((positions[2 * bottomLeft] - x).abs() > _faceTolerance ||
        (positions[2 * bottomRight] - endX).abs() > _faceTolerance) {
      return null;
    }
    if (x == endX) continue;
    final height = positions[2 * bottomLeft + 1] - y;
    if (height <= 0 ||
        (positions[2 * bottomRight + 1] - endY - height).abs() >
            _faceTolerance) {
      return null;
    }
    final sweepStart = y * cos - x * sin;
    final sweepEnd = endY * cos - endX * sin;
    sides.add(
      _ProjectedSide(
        face,
        sides.length,
        math.min(x, endX),
        math.max(x, endX),
        x,
        y,
        (endY - y) / (endX - x),
        height,
        math.min(sweepStart, sweepEnd) + math.min(0, height * cos),
        math.max(sweepStart, sweepEnd) + math.max(0, height * cos),
        heights[left],
      ),
    );
  }
  for (final side in sides) {
    if ((side.z - roofZ).abs() > _faceTolerance) return null;
  }

  // Sweep perpendicular to the dominant road direction to keep the projected
  // bounds of long parallel roads narrow, even when the camera orbits.
  sides.sort((a, b) => a.sweepMin.compareTo(b.sweepMin));
  final incoming = Int32List(sides.length);
  final heads = Int32List(sides.length);
  final targets = <int>[], links = <int>[];
  var candidates = 0;
  for (var i = 0; i < sides.length; i++) {
    final a = sides[i];
    for (var j = i + 1; j < sides.length; j++) {
      final b = sides[j];
      if (b.sweepMin > a.sweepMax + _rasterOverlap) break;
      // Avoid unbounded pair work on a pile of overlapping paths.
      if (++candidates > sides.length * 64) return null;
      final left = math.max(a.minX, b.minX), right = math.min(a.maxX, b.maxX);
      if (right - left <= _faceTolerance) continue;
      final start = a.at(left) - b.at(left);
      final end = a.at(right) - b.at(right);
      final lower = math.min(start, end), upper = math.max(start, end);
      if (lower >= b.height + _rasterOverlap ||
          upper <= -a.height - _rasterOverlap) {
        continue;
      }
      if (lower < -_faceTolerance && upper > _faceTolerance) {
        final splitX = left + (right - left) * start / (start - end);
        final shortest = a.maxX - a.minX <= b.maxX - b.minX ? a : b;
        splitAt(shortest.polygon, splitX);
        return null;
      }
      final coincident = lower >= -_faceTolerance && upper <= _faceTolerance;
      final aNear = coincident ? a.index > b.index : lower + upper > 0;
      final far = aNear ? j : i;
      final near = aNear ? i : j;
      incoming[near]++;
      links.add(heads[far]);
      targets.add(near);
      heads[far] = targets.length;
    }
  }

  // Paint each side after the ones behind it. Cycles require subdivision.
  final queue = <int>[
    for (var i = 0; i < sides.length; i++)
      if (incoming[i] == 0) i,
  ];
  final ordered = <_Polygon>[];
  for (var i = 0; i < queue.length; i++) {
    final face = queue[i];
    ordered.add(sides[face].polygon);
    for (var edge = heads[face]; edge != 0; edge = links[edge - 1]) {
      final next = targets[edge - 1];
      if (--incoming[next] == 0) queue.add(next);
    }
  }
  if (ordered.length != sides.length) return null;
  return ordered
    ..addAll(roof)
    ..addAll(exteriorRoof);
}

class _ProjectedSide {
  _ProjectedSide(
    this.polygon,
    this.index,
    this.minX,
    this.maxX,
    this.x,
    this.y,
    this.slope,
    this.height,
    this.sweepMin,
    this.sweepMax,
    this.z,
  );

  final _Polygon polygon;
  final int index;
  final double minX, maxX, x, y, slope, height, sweepMin, sweepMax, z;
  double at(double px) => y + (px - x) * slope;
}
