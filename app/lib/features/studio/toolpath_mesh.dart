part of 'toolpath_view.dart';

typedef _Vector = ({double x, double y, double z});
typedef _Polygon = ({
  int band,
  int column,
  double depth,
  int a,
  int b,
  int c,
  int d,
});
typedef _MeshSection = ({
  int first,
  int last,
  int pieces,
  double slope,
  bool exterior,
});

// A CPU-projected mesh with ordered, opaque triangles. Shared vertices keep
// connected moves continuous and let each visible flank carry smooth lighting.
class _ExtrusionMesh {
  _ExtrusionMesh(
    this.origin,
    this.scale,
    this.cosYaw,
    this.sinYaw,
    this.sinPitch,
    this.cosPitch,
    this.region, [
    this._gpu,
  ]);

  static const viewportCell = 192.0;
  static const _beadSamples = 8;
  static const _maxDetailedSpans = 2600;
  static const _maxIndexedVertices = 65536;
  static const _exteriorWallRole = 2;
  // A deposited bead has flat contact surfaces against adjacent layers.
  // Beveled corners preserve the visible seams between neighboring roads,
  // including when their nominal paths shift on a curved wall.
  static const _profileX = [1.0, .625, -.625, -1.0, -1.0, -.625, .625, 1.0];
  static const _profileZ = [.5, 1.0, 1.0, .5, -.5, -1.0, -1.0, -.5];

  final Offset origin;
  final double scale, cosYaw, sinYaw, sinPitch, cosPitch;
  final Rect region;
  final _GpuMeshBuilder? _gpu;
  // Reuse the largest slab's storage throughout the frame. Typed arrays
  // avoid allocating boxed coordinates for every clipped vertex.
  var _positions = Float64List(2048);
  var _heights = Float64List(1024);
  var _depths = Float64List(1024);
  var _colors = Int32List(1024);
  var _drawPositions = Float32List(2048);
  var _drawIndices = Uint16List(2048);
  late final _vertexPaint = Paint();
  var _vertexCount = 0;

  void _appendVertex(double x, double y, double z, double depth, int color) {
    final i = _vertexCount++;
    if (_gpu case final gpu?) {
      gpu.vertex(x, y, z, color);
      return;
    }
    if (i == _heights.length) _reserveVertices(i + 1);
    _positions[2 * i] = x;
    _positions[2 * i + 1] = y;
    _heights[i] = z;
    _depths[i] = depth;
    _colors[i] = color;
  }

  void _reserveVertices(int count) {
    final old = _heights.length;
    if (count <= old) return;
    final capacity = math.max(old * 2, count);
    _positions = Float64List(capacity * 2)..setRange(0, old * 2, _positions);
    _heights = Float64List(capacity)..setRange(0, old, _heights);
    _depths = Float64List(capacity)..setRange(0, old, _depths);
    _colors = Int32List(capacity)..setRange(0, old, _colors);
  }

  final _faces = <_Polygon>[];
  final _flatRoofs = <_Polygon>[], _exteriorRoofs = <_Polygon>[];
  List<_Polygon>? _roofTarget;
  final _sections = <_MeshSection>[];
  final _heightCuts = <double>[];
  int _faceBand = 0;
  bool _deferOverviewFaces = false, _emitWholeFaces = false;
  bool _captureOverview = false;
  double _directionX = 0, _directionY = 0, _directionXY = 0;
  final _polygon = <int>[], _trimmed = <int>[], _clipped = <int>[];
  final _stripIntersections = Int32List(4);
  final _slabPolygon = <int>[], _slabTrimmed = <int>[], _slabClipped = <int>[];
  late double _columnWidth, _columnsPerUnit;
  late int _firstColumn, _lastColumn;
  double _clipBase = double.negativeInfinity, _clipTop = double.infinity;
  Color? _sourceColor;

  _Vector? _end, _direction, _roadStart, _startDirection;
  int _ring = 0, _startRing = 0, _color = 0, _detailedSpans = 0;
  double _startWidth = 0;
  bool _startDetailed = false, _levelRoad = false, _exterior = false;
  double? _roofZ;
  double _contactWidth = 0, _contactDepth = 0;
  bool _detailed = false;
  int get _sides => _detailed ? _beadSamples : _beadSamples ~/ 2;
  double _width = 0, _height = 0;
  double _sideX = 1, _sideY = 0;

  Offset project(double x, double y, double z) => Offset(
    origin.dx + scale * (x * cosYaw - y * sinYaw),
    origin.dy - scale * ((x * sinYaw + y * cosYaw) * sinPitch + z * cosPitch),
  );

  static double roadHeight(double layerHeight, double width) {
    // Large gaps can appear in imported files after layers without extrusion.
    // Use a conservative bead height across those gaps.
    return layerHeight > math.max(.6, width * 2)
        ? math.max(.6, width)
        : math.max(.001, layerHeight);
  }

  bool intersectsViewport(
    List<double> move,
    double layerHeight,
    double overviewMinWidth,
  ) {
    final width = math.max(overviewMinWidth, move[6]);
    final margin = (width + roadHeight(layerHeight, move[6])) * scale;
    final start = project(move[0], move[1], move[2]);
    final end = project(move[3], move[4], move[5]);
    return math.max(start.dx, end.dx) + margin >= region.left &&
        math.min(start.dx, end.dx) - margin <= region.right &&
        math.max(start.dy, end.dy) + margin >= region.top &&
        math.min(start.dy, end.dy) - margin <= region.bottom;
  }

  bool containsLevelBounds(Rect bounds, double z) {
    return region.contains(project(bounds.left, bounds.top, z)) &&
        region.contains(project(bounds.left, bounds.bottom, z)) &&
        region.contains(project(bounds.right, bounds.top, z)) &&
        region.contains(project(bounds.right, bounds.bottom, z));
  }

  void beginOverviewCapture() {
    _captureOverview = true;
  }

  _OverviewGeometry finishOverviewCapture() {
    finishRoad();
    _captureOverview = false;
    final sections = Int32List(_sections.length * 3);
    var i = 0;
    for (final section in _sections) {
      sections[i++] = section.first;
      sections[i++] = section.last < 0
          ? (section.pieces == 0 ? -1 : -2)
          : section.last;
      sections[i++] = section.exterior ? 1 : 0;
    }
    final rings = Float64List(_vertexCount ~/ 4 * 6);
    for (
      var vertex = 0, ring = 0;
      vertex < _vertexCount;
      vertex += 4, ring += 6
    ) {
      rings[ring] = _positions[2 * vertex];
      rings[ring + 1] = _positions[2 * vertex + 1];
      rings[ring + 2] = _positions[2 * vertex + 2];
      rings[ring + 3] = _positions[2 * vertex + 3];
      rings[ring + 4] = _heights[vertex];
      rings[ring + 5] = _heights[vertex + 2];
    }
    final geometry = _OverviewGeometry(
      rings,
      _colors.sublist(0, _vertexCount),
      sections,
    );
    _sections.clear();
    _vertexCount = 0;
    return geometry;
  }

  void replayOverview(_OverviewGeometry geometry) {
    _detailed = false;
    _clipBase = double.negativeInfinity;
    _clipTop = double.infinity;
    _vertexCount = geometry.colors.length;
    _reserveVertices(_vertexCount);
    _colors.setRange(0, _vertexCount, geometry.colors);
    final rings = geometry.rings;
    for (var i = 0, ring = 0; i < _vertexCount; i += 4, ring += 6) {
      final ax = rings[ring], ay = rings[ring + 1];
      final bx = rings[ring + 2], by = rings[ring + 3];
      final top = rings[ring + 4], bottom = rings[ring + 5];
      final rya = ax * sinYaw + ay * cosYaw;
      final ryb = bx * sinYaw + by * cosYaw;
      final xa = origin.dx + scale * (ax * cosYaw - ay * sinYaw);
      final xb = origin.dx + scale * (bx * cosYaw - by * sinYaw);
      _positions[2 * i] = _positions[2 * (i + 3)] = xa;
      _positions[2 * (i + 1)] = _positions[2 * (i + 2)] = xb;
      _positions[2 * i + 1] =
          origin.dy - scale * (rya * sinPitch + top * cosPitch);
      _positions[2 * (i + 1) + 1] =
          origin.dy - scale * (ryb * sinPitch + top * cosPitch);
      _positions[2 * (i + 2) + 1] =
          origin.dy - scale * (ryb * sinPitch + bottom * cosPitch);
      _positions[2 * (i + 3) + 1] =
          origin.dy - scale * (rya * sinPitch + bottom * cosPitch);
      _heights[i] = _heights[i + 1] = top;
      _heights[i + 2] = _heights[i + 3] = bottom;
      _depths[i] = top * sinPitch - rya * cosPitch;
      _depths[i + 1] = top * sinPitch - ryb * cosPitch;
      _depths[i + 2] = bottom * sinPitch - ryb * cosPitch;
      _depths[i + 3] = bottom * sinPitch - rya * cosPitch;
    }
    final sections = geometry.sections;
    for (var i = 0; i < sections.length; i += 3) {
      _exterior = sections[i + 2] != 0;
      final start = sections[i], end = sections[i + 1];
      if (end < 0) {
        _cap(start, start: end == -1);
      } else {
        _connect(start, end);
      }
    }
  }

  void startLayer({
    required bool longRoads,
    required double shallowStripWidth,
    required bool detail,
    required bool sloped,
    required bool hasPreviousLayer,
    required double level,
    required double layerHeight,
  }) {
    // Bound the footprint tolerance in XY and retain the exact upper surface
    // and first layer. A micrometer overlap closes contact-plane raster gaps.
    _contactWidth = hasPreviousLayer && layerHeight <= .6 ? .010 : 0;
    _contactDepth = hasPreviousLayer && layerHeight <= .6
        ? math.min(.001, layerHeight * .005)
        : 0;
    if (_gpu != null) return;
    // At low pitch a tiny error in depth order can become visible through
    // a wall. Local strips bound that error on densely faceted contours.
    _columnWidth = scale * (sinPitch < .3 ? shallowStripWidth : 8);
    _columnsPerUnit = 1 / _columnWidth;
    _firstColumn = (region.left * _columnsPerUnit).floor();
    _lastColumn = (region.right * _columnsPerUnit).floor();
    final hasDetail = detail && _detailedSpans < _maxDetailedSpans;
    _deferOverviewFaces = longRoads && !hasDetail && !sloped;
    _heightCuts.clear();
    _faceBand = 0;
    _roofZ = sloped ? null : level;
    // At a shallow angle, X alone is a poor depth sample for facing bevels.
    // The boundary heights of an eight-sided bead provide shared depth bands
    // when the roads all have the same base and top.
    if (hasDetail && !sloped && sinPitch < .2 && layerHeight <= .6) {
      final half = (math.max(.001, layerHeight) + _contactDepth) / 2;
      for (final height in const [-.5, .5]) {
        _heightCuts.add(level - half * (1 - height));
      }
    }
  }

  void add(
    List<double> move,
    Color color,
    double layerHeight, {
    required double overviewMinWidth,
    required bool detailed,
    double? level,
    double clipBase = double.negativeInfinity,
    double clipTop = double.infinity,
  }) {
    final useDetail =
        detailed && (_gpu != null || _detailedSpans < _maxDetailedSpans);
    final width = useDetail ? move[6] : math.max(overviewMinWidth, move[6]);
    final height = roadHeight(layerHeight, move[6]);
    final start = (x: move[0], y: move[1], z: level ?? move[2]);
    final end = (x: move[3], y: move[4], z: level ?? move[5]);
    final dx = end.x - start.x, dy = end.y - start.y, dz = end.z - start.z;
    final length = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (length < 1e-8) return;
    final direction = (x: dx / length, y: dy / length, z: dz / length);
    final argb = identical(_sourceColor, color) ? _color : color.toARGB32();
    final exterior = move[7] == _exteriorWallRole;
    final previous = _direction;
    if (_end == start &&
        previous != null &&
        _detailed == useDetail &&
        _clipBase == clipBase &&
        _clipTop == clipTop &&
        _color == argb &&
        _width == width &&
        _height == height) {
      final alignment =
          previous.x * direction.x +
          previous.y * direction.y +
          previous.z * direction.z;
      if (alignment > .999999999 && _exterior == exterior) {
        _end = end;
        return;
      }
      if (alignment > -.45) {
        final miter = math.sqrt(2 / (1 + alignment));
        final join = (
          x: (previous.x + direction.x) * miter / 2,
          y: (previous.y + direction.y) * miter / 2,
          z: (previous.z + direction.z) * miter / 2,
        );
        final ring = _addRing(start, join, miter);
        _connect(_ring, ring);
        _ring = ring;

        _end = end;
        _direction = direction;
        _exterior = exterior;
        return;
      }
    }

    // Keep the contact relationship of a continuous planar road even when
    // varying extrusion width or the detail budget starts a new mesh span.
    final continuesRoad =
        _end == start &&
        previous != null &&
        previous.z == 0 &&
        direction.z == 0 &&
        _clipBase == clipBase &&
        _clipTop == clipTop &&
        _color == argb &&
        _height == height;
    finishRoad(endRoad: !continuesRoad);
    _end = end;
    _direction = direction;
    _color = argb;
    _sourceColor = color;
    _clipBase = clipBase;
    _clipTop = clipTop;
    _width = width;
    _height = height;
    _levelRoad = level != null;
    _exterior = exterior;
    _sideX = 1;
    _sideY = 0;
    // A four-sided prism retains the full width and height in the overview.
    _detailed = useDetail;
    _ring = _addRing(start, direction, 1);
    if (!continuesRoad) {
      _startRing = _ring;
      _roadStart = start;
      _startDirection = direction;
      _startWidth = width;
      _startDetailed = useDetail;
    }
    _cap(_ring, start: true);
  }

  void finishRoad({bool endRoad = true}) {
    final end = _end;
    if (end == null) return;
    final direction = _direction!;
    final ring = _addRing(end, direction, 1);
    _connect(_ring, ring);
    if (endRoad && _hasSeamContact(end, direction)) {
      if (_startWidth == _width && _startDetailed == _detailed) {
        _connect(ring, _startRing);
      } else {
        // Mesh rings with different cross sections cannot share indices.
        // Their common contact footprint still spans the small seam.
        _cap(ring, start: false);
        _width = math.min(_width, _startWidth);
        _detailed = _detailed || _startDetailed;
        final contact = _addRing(end, direction, 1);
        final start = _addRing(_roadStart!, _startDirection!, 1);
        _connect(contact, start);
      }
    } else {
      _cap(ring, start: false);
    }
    _end = null;
  }

  bool _hasSeamContact(_Vector end, _Vector direction) {
    final start = _roadStart!, first = _startDirection!;
    if (start.z != end.z || first.z != 0 || direction.z != 0) return false;
    final dx = start.x - end.x, dy = start.y - end.y;
    final gap = math.sqrt(dx * dx + dy * dy);
    if (gap > math.min(_width, _startWidth) * .25) return false;
    // The ends of a nearly continuous planar bead have overlapping contact
    // footprints. Join just that small seam when both tangents continue
    // into it. Other ends retain their original cap and open spacing.
    if (first.x * direction.x + first.y * direction.y < .95) return false;
    return gap <= 1e-8 ||
        (first.x * dx + first.y * dy >= gap * .9 &&
            direction.x * dx + direction.y * dy >= gap * .9);
  }

  int _addRing(_Vector center, _Vector direction, double miter) {
    final first = _vertexCount;
    if (_gpu case final gpu? when gpu.counting) {
      // Ring coordinates and shading affect the captured vertices, but not
      // whether a road joins, closes, or emits a new ring.
      gpu.countRing(_sides);
      _vertexCount += _sides;
      return first;
    }
    final planar = math.sqrt(
      direction.x * direction.x + direction.y * direction.y,
    );
    if (planar > 1e-6) {
      final sideX = -direction.y / planar;
      final sideY = direction.x / planar;
      // A level tangent always defines an upright cross-section. Choosing its
      // sign from the previous miter can flip a ring across a square U-turn.
      final sign = direction.z != 0 && _sideX * sideX + _sideY * sideY < 0
          ? -1
          : 1;
      _sideX = sideX * sign;
      _sideY = sideY * sign;
    }
    // Keep the preceding side axis for vertical moves, where an XY tangent
    // cannot define the ring orientation.
    final upX = -direction.z * _sideY;
    final upY = direction.z * _sideX;
    final planarRoad = direction.z == 0;
    final upZ = planarRoad ? 1.0 : direction.x * _sideY - direction.y * _sideX;
    final sideLight = -.18 * _sideX - .14 * _sideY;
    final topLight = -.10 * upX - .08 * upY + .22 * upZ;
    final radius =
        _width / 2 +
        (_levelRoad && planarRoad && !_detailed
            ? math.min(_contactWidth, _width * .025)
            : 0);
    final halfHeight =
        (_height + (_levelRoad && planarRoad ? _contactDepth : 0)) / 2;
    final upRadius = halfHeight + (radius - halfHeight) * direction.z.abs();
    for (var side = 0; side < _sides; side++) {
      final cross = _detailed
          ? _profileX[side]
          : (side == 0 || side == 3 ? 1.0 : -1.0);
      final top = _detailed ? _profileZ[side] : (side < 2 ? 1.0 : -1.0);
      final x =
          center.x + cross * radius * miter * _sideX + top * upRadius * upX;
      final y =
          center.y + cross * radius * miter * _sideY + top * upRadius * upY;
      final z = planarRoad
          ? center.z - halfHeight * (1 - top)
          : center.z - halfHeight + top * upRadius * upZ;
      final ry = x * sinYaw + y * cosYaw;
      final capture = _captureOverview || _gpu != null;
      final px = capture ? x : origin.dx + scale * (x * cosYaw - y * sinYaw);
      final py = capture
          ? y
          : origin.dy - scale * (ry * sinPitch + z * cosPitch);
      final depth = capture ? 0.0 : z * sinPitch - ry * cosPitch;
      if (!_detailed) {
        final light = ((.72 + sideLight * cross + topLight * top) * 256)
            .round()
            .clamp(0, 256);
        _appendVertex(
          px,
          py,
          z,
          depth,
          (_color & 0xff000000) |
              (((_color >> 16) & 255) * light >> 8) << 16 |
              (((_color >> 8) & 255) * light >> 8) << 8 |
              (_color & 255) * light >> 8,
        );
        continue;
      }
      final normalX = _sideX * cross * upRadius + upX * top * radius;
      final normalY = _sideY * cross * upRadius + upY * top * radius;
      final normalZ = upZ * top * radius;
      final inverseLength =
          1 /
          math.sqrt(normalX * normalX + normalY * normalY + normalZ * normalZ);
      // A fixed light above the build plate illuminates faces according to their
      // world-space normal. Rotating the view exposes different lit flanks.
      final diffuse = math.max(
        0.0,
        (-.42 * normalX - .34 * normalY + .84 * normalZ) * inverseLength,
      );
      final light = .44 + .61 * diffuse;
      final highlight = 35 * diffuse * diffuse;
      _appendVertex(px, py, z, depth, _shade(light, highlight));
    }
    return first;
  }

  int _shade(double light, double highlight) {
    int channel(int shift) =>
        (((_color >> shift) & 255) * light + highlight).round().clamp(0, 255);
    return (_color & 0xff000000) |
        channel(16) << 16 |
        channel(8) << 8 |
        channel(0);
  }

  void _connect(int start, int end) {
    if (_gpu case final gpu?) {
      for (var side = 0; side < _sides; side++) {
        final adjacent = (side + 1) % _sides;
        gpu.triangle(start + side, start + adjacent, end + adjacent, _exterior);
        gpu.triangle(start + side, end + adjacent, end + side, _exterior);
      }
      return;
    }
    if (_captureOverview) {
      _sections.add((
        first: start,
        last: end,
        pieces: 0,
        slope: 0.0,
        exterior: _exterior,
      ));
      return;
    }
    final deltaZ = (_heights[start] - _heights[end]).abs();
    final opposite = _sides ~/ 2;
    final deltaX =
        (_positions[end * 2] + _positions[(end + opposite) * 2]) * .5 -
        (_positions[start * 2] + _positions[(start + opposite) * 2]) * .5;
    final deltaDepth =
        (_depths[end] + _depths[end + opposite]) * .5 -
        (_depths[start] + _depths[start + opposite]) * .5;
    final acrossView =
        deltaX.abs() > math.max(.001, deltaDepth.abs() * scale * .35);
    final slope = acrossView ? deltaDepth / deltaX : 0.0;
    // Roads that point into the view need shorter pieces because their
    // projected X coordinate cannot give a reliable depth sample.
    final pieces = math.min(
      1 + math.max(deltaZ / .3, acrossView ? 0 : deltaDepth.abs() / 4).floor(),
      12,
    );
    if (_deferOverviewFaces) {
      final deltaY =
          (_positions[2 * end + 1] +
              _positions[2 * (end + opposite) + 1] -
              _positions[2 * start + 1] -
              _positions[2 * (start + opposite) + 1]) *
          .5;
      _directionX += deltaX * deltaX;
      _directionY += deltaY * deltaY;
      _directionXY += deltaX * deltaY;
      _sections.add((
        first: start,
        last: end,
        pieces: pieces,
        slope: slope,
        exterior: _exterior,
      ));
      return;
    }
    _emitSpan(start, end, pieces, slope);
    if (_detailed) _detailedSpans += pieces;
  }

  void _emitSpan(int start, int end, int pieces, double slope) {
    var previous = start;
    for (var piece = 1; piece <= pieces; piece++) {
      final next = piece == pieces
          ? end
          : _interpolateRing(start, end, piece / pieces);
      for (var side = 0; side < _sides; side++) {
        final adjacent = (side + 1) % _sides;
        _face(
          previous + side,
          previous + adjacent,
          next + adjacent,
          next + side,
          slope,
        );
      }
      previous = next;
    }
  }

  int _interpolateRing(int start, int end, double fraction) {
    final ring = _vertexCount;
    double interpolate(List<double> values, int a, int b) =>
        values[a] + (values[b] - values[a]) * fraction;
    for (var side = 0; side < _sides; side++) {
      final a = start + side, b = end + side;
      _appendVertex(
        interpolate(_positions, a * 2, b * 2),
        interpolate(_positions, a * 2 + 1, b * 2 + 1),
        interpolate(_heights, a, b),
        interpolate(_depths, a, b),
        _colors[a],
      );
    }
    return ring;
  }

  void _cap(int ring, {required bool start}) {
    if (_gpu case final gpu?) {
      for (var side = 1; side < _sides - 1; side++) {
        final b = ring + side, c = b + 1;
        gpu.triangle(ring, start ? c : b, start ? b : c, _exterior);
      }
      return;
    }
    if (_captureOverview || _deferOverviewFaces) {
      _sections.add((
        first: ring,
        last: -1,
        pieces: start ? 0 : 1,
        slope: 0,
        exterior: _exterior,
      ));
      return;
    }
    _emitCap(ring, start);
  }

  void _emitCap(int ring, bool start) {
    if (!_detailed) {
      _face(ring, ring + (start ? 3 : 1), ring + 2, ring + (start ? 1 : 3), 0);
      return;
    }
    for (var side = 1; side < _sides - 1; side++) {
      final b = ring + side, c = b + 1;
      _face(ring, start ? c : b, start ? b : c, -1, 0);
    }
  }

  void _face(int a, int b, int c, int d, double slope) {
    final ax = _positions[2 * a], ay = _positions[2 * a + 1];
    final bx = _positions[2 * b], by = _positions[2 * b + 1];
    final cx = _positions[2 * c], cy = _positions[2 * c + 1];
    final firstFacesView = (bx - ax) * (cy - ay) < (by - ay) * (cx - ax);
    if (d >= 0) {
      final dx = _positions[2 * d], dy = _positions[2 * d + 1];
      final secondFacesView = (cx - ax) * (dy - ay) < (cy - ay) * (dx - ax);
      if (firstFacesView != secondFacesView) {
        // The two halves of a twisted quad can disagree near a steep join.
        if (firstFacesView) {
          _clipToSlab(a, b, c, -1, slope);
        } else {
          _clipToSlab(a, c, d, -1, slope);
        }
        return;
      }
    }
    if (firstFacesView) _clipToSlab(a, b, c, d, slope);
  }

  void _clipToSlab(int a, int b, int c, int d, double slope) {
    if (_emitWholeFaces) {
      _faces.add((
        band: _exterior ? 1 : 0,
        column: 0,
        depth: 0,
        a: a,
        b: b,
        c: c,
        d: d,
      ));
      return;
    }
    final roof = _roofZ;
    if (roof != null &&
        _heights[a] == roof &&
        _heights[b] == roof &&
        _heights[c] == roof &&
        (d < 0 || _heights[d] == roof)) {
      // All of these roofs have exactly the same Z. Where their actual
      // footprints overlap, resolve the otherwise ambiguous material color
      // in favor of the exterior extrusion. Side faces retain depth order.
      // Keep subdivision for shared raster edges, but coplanar fragments do
      // not need individual depth samples or sorting.
      _roofTarget = _exterior ? _exteriorRoofs : _flatRoofs;
      _sliceFace(a, b, c, d, slope);
      _roofTarget = null;
      _faceBand = 0;
      return;
    }
    if (_heightCuts.isNotEmpty) {
      final za = _heights[a], zb = _heights[b], zc = _heights[c];
      final zd = d < 0 ? zc : _heights[d];
      final low = math.min(math.min(za, zb), math.min(zc, zd));
      final high = math.max(math.max(za, zb), math.max(zc, zd));
      final start = _heightBand(low + 1e-10);
      final end = math.max(start, _heightBand(high - 1e-10));
      for (_faceBand = start; _faceBand <= end; _faceBand++) {
        if (start == end) {
          _sliceFace(a, b, c, d, slope);
        } else {
          _clipFaceZ(
            a,
            b,
            c,
            d,
            slope,
            _faceBand == start
                ? double.negativeInfinity
                : _heightCuts[_faceBand - 1],
            _faceBand == end ? double.infinity : _heightCuts[_faceBand],
          );
        }
      }
      return;
    }
    if (!_clipBase.isFinite && !_clipTop.isFinite) {
      _sliceFace(a, b, c, d, slope);
    } else {
      _clipFaceZ(a, b, c, d, slope, _clipBase, _clipTop);
    }
  }

  int _heightBand(double z) {
    var band = 0;
    while (band < _heightCuts.length && z >= _heightCuts[band]) {
      band++;
    }
    return band;
  }

  void _clipFaceZ(
    int a,
    int b,
    int c,
    int d,
    double slope,
    double base,
    double top,
  ) {
    _slabPolygon
      ..clear()
      ..add(a)
      ..add(b)
      ..add(c);
    if (d >= 0) _slabPolygon.add(d);
    _clipSide(_slabPolygon, _slabTrimmed, base, 1, byZ: true);
    _clipSide(_slabTrimmed, _slabClipped, top, -1, byZ: true);
    if (_slabClipped.length == 4) {
      _sliceFace(
        _slabClipped[0],
        _slabClipped[1],
        _slabClipped[2],
        _slabClipped[3],
        slope,
      );
    } else {
      for (var i = 1; i < _slabClipped.length - 1; i++) {
        _sliceFace(
          _slabClipped[0],
          _slabClipped[i],
          _slabClipped[i + 1],
          -1,
          slope,
        );
      }
    }
  }

  void _sliceFace(int a, int b, int c, int d, double slope) {
    final ax = _positions[2 * a], bx = _positions[2 * b];
    final cx = _positions[2 * c], dx = d < 0 ? cx : _positions[2 * d];
    final minX = math.min(math.min(ax, bx), math.min(cx, dx));
    final maxX = math.max(math.max(ax, bx), math.max(cx, dx));
    final first = math.max(_firstColumn, (minX * _columnsPerUnit).floor());
    final last = math.min(_lastColumn, (maxX * _columnsPerUnit).floor());
    if (first > last) return;
    if (first == last &&
        minX >= first * _columnWidth &&
        maxX <= (last + 1) * _columnWidth) {
      _recordFace(a, b, c, d, first, slope, minX, maxX);
      return;
    }

    _polygon
      ..clear()
      ..add(a)
      ..add(b)
      ..add(c);
    if (d >= 0) _polygon.add(d);
    for (var column = first; column <= last; column++) {
      _clipToColumn(column, first: column == first);
      if (_clipped.length == 4) {
        _recordFace(
          _clipped[0],
          _clipped[1],
          _clipped[2],
          _clipped[3],
          column,
          slope,
          minX,
          maxX,
        );
      } else {
        for (var i = 1; i < _clipped.length - 1; i++) {
          _recordFace(
            _clipped[0],
            _clipped[i],
            _clipped[i + 1],
            -1,
            column,
            slope,
            minX,
            maxX,
          );
        }
      }
    }
  }

  void _clipToColumn(int column, {required bool first}) {
    final left = column * _columnWidth, right = (column + 1) * _columnWidth;
    _clipped.clear();
    var start = _polygon.last;
    var startX = _positions[2 * start];
    for (var i = 0; i < _polygon.length; i++) {
      final end = _polygon[i], endX = _positions[2 * end];
      final forward = startX <= endX;
      final minX = forward ? startX : endX, maxX = forward ? endX : startX;
      final from = forward ? start : end, to = forward ? end : start;
      // Use the unsplit edge for both boundaries, and share the boundary
      // vertex with the neighboring strip. Clipping a clipped edge can round
      // its coordinates differently and expose a hairline seam.
      final leftVertex = minX < left && left < maxX
          ? (first
                ? _clipVertex(
                    from,
                    to,
                    (left - minX) / (maxX - minX),
                    left,
                    false,
                  )
                : _stripIntersections[i])
          : -1;
      final rightVertex = minX < right && right < maxX
          ? _clipVertex(from, to, (right - minX) / (maxX - minX), right, false)
          : -1;
      _stripIntersections[i] = rightVertex;
      if (forward) {
        if (leftVertex >= 0) _clipped.add(leftVertex);
        if (rightVertex >= 0) _clipped.add(rightVertex);
      } else {
        if (rightVertex >= 0) _clipped.add(rightVertex);
        if (leftVertex >= 0) _clipped.add(leftVertex);
      }
      if (left <= endX && endX <= right) _clipped.add(end);
      start = end;
      startX = endX;
    }
  }

  void _clipSide(
    List<int> polygon,
    List<int> result,
    double edge,
    int sign, {
    bool byZ = false,
  }) {
    result.clear();
    if (polygon.isEmpty) return;
    final coordinates = byZ ? _heights : _positions;
    final stride = byZ ? 1 : 2;
    var start = polygon.last;
    var startCoordinate = coordinates[stride * start];
    var startInside = (startCoordinate - edge) * sign >= 0;
    for (final end in polygon) {
      final endCoordinate = coordinates[stride * end];
      final endInside = (endCoordinate - edge) * sign >= 0;
      if (startInside != endInside &&
          startCoordinate != edge &&
          endCoordinate != edge) {
        result.add(
          _clipVertex(
            start,
            end,
            (edge - startCoordinate) / (endCoordinate - startCoordinate),
            edge,
            byZ,
          ),
        );
      }
      if (endInside) result.add(end);
      start = end;
      startCoordinate = endCoordinate;
      startInside = endInside;
    }
  }

  int _clipVertex(int from, int to, double fraction, double edge, bool byZ) {
    double blend(List<double> values, int first, int last) =>
        values[first] + (values[last] - values[first]) * fraction;
    final vertex = _vertexCount;
    final x = byZ ? blend(_positions, from * 2, to * 2) : edge;
    final y = blend(_positions, from * 2 + 1, to * 2 + 1);
    final a = _colors[from], b = _colors[to];
    int channel(int shift) {
      final start = (a >> shift) & 255, end = (b >> shift) & 255;
      return (start + (end - start) * fraction).round() << shift;
    }

    _appendVertex(
      x,
      y,
      byZ ? edge : blend(_heights, from, to),
      blend(_depths, from, to),
      a == b ? a : channel(24) | channel(16) | channel(8) | channel(0),
    );
    return vertex;
  }

  void _recordFace(
    int a,
    int b,
    int c,
    int d,
    int column,
    double slope,
    double minX,
    double maxX,
  ) {
    final roof = _roofTarget;
    if (roof != null) {
      roof.add((band: 0, column: column, depth: 0, a: a, b: b, c: c, d: d));
      return;
    }
    final count = d < 0 ? 3 : 4;
    final da = _depths[a], db = _depths[b], dc = _depths[c];
    final dd = d < 0 ? 0.0 : _depths[d];
    final averageDepth = (da + db + dc + dd) / count;
    var sampledDepth = averageDepth;
    if (slope != 0) {
      final averageX =
          (_positions[2 * a] +
              _positions[2 * b] +
              _positions[2 * c] +
              (d < 0 ? 0 : _positions[2 * d])) /
          count;
      // Sample depth at the same projected X for every surface in this strip.
      // Comparing staggered face centers directly can reverse parallel roads.
      // Keep the sample on the original face: extrapolating short curved
      // surfaces to a distant strip center can place them in front of a wall.
      final sampleX = ((column + .5) * _columnWidth).clamp(minX, maxX);
      sampledDepth = averageDepth + (sampleX - averageX) * slope;
    }
    final minDepth = math.min(math.min(da, db), math.min(dc, d < 0 ? dc : dd));
    final maxDepth = math.max(math.max(da, db), math.max(dc, d < 0 ? dc : dd));
    _faces.add((
      band: _faceBand,
      column: column,
      // Favor the common strip sample but retain a small contribution from
      // the clipped face's mean vertex depth. This avoids assigning a whole
      // fragment the depth of an extreme endpoint when it covers only part
      // of the strip or has a sharply angled flank.
      depth: .8 * sampledDepth.clamp(minDepth, maxDepth) + .2 * averageDepth,
      a: a,
      b: b,
      c: c,
      d: d,
    ));
  }

  void _emitSections({required bool whole}) {
    _emitWholeFaces = whole;
    for (final section in _sections) {
      final (
        first: start,
        last: end,
        pieces: pieces,
        slope: slope,
        exterior: exterior,
      ) = section;
      _exterior = exterior;
      if (end < 0) {
        _emitCap(start, pieces == 0);
        continue;
      }
      var count = pieces;
      if (whole && count > 1) {
        // Keep the original subdivision on joins that change the lighting.
        count = 1;
        for (var side = 0; side < _sides; side++) {
          if (_colors[start + side] != _colors[end + side]) {
            count = pieces;
            break;
          }
        }
      }
      _emitSpan(start, end, count, slope);
    }
    _emitWholeFaces = false;
  }

  List<_Polygon>? _orderOverview() {
    final originalVertices = _vertexCount;
    final angle = math.atan2(2 * _directionXY, _directionX - _directionY) / 2;
    final cos = math.cos(angle), sin = math.sin(angle);
    _emitSections(whole: true);
    // Opposing sides can cross at a perimeter seam. Split the shorter side
    // locally and recompute the order. Highly intersecting layers use strips.
    for (var attempt = 0; attempt < 4; attempt++) {
      var split = false;
      final ordered = _orderOverviewFaces(
        _faces,
        _positions,
        _heights,
        cos,
        sin,
        (face, x) => split = _splitOverviewFace(face, x),
      );
      if (ordered != null) return ordered;
      if (!split) break;
    }
    _faces.clear();
    _vertexCount = originalVertices;
    return null;
  }

  bool _splitOverviewFace(_Polygon face, double x) {
    _polygon
      ..clear()
      ..add(face.a)
      ..add(face.b)
      ..add(face.c)
      ..add(face.d);
    _clipSide(_polygon, _trimmed, x, 1);
    _clipSide(_polygon, _clipped, x, -1);
    if (_trimmed.length != 4 || _clipped.length != 4) return false;
    _faces.remove(face);
    for (final side in [_trimmed, _clipped]) {
      _faces.add((
        band: face.band,
        column: 0,
        depth: 0,
        a: side[0],
        b: side[1],
        c: side[2],
        d: side[3],
      ));
    }
    return true;
  }

  void draw(Canvas canvas) {
    finishRoad();
    List<_Polygon>? faces;
    if (_deferOverviewFaces && _sections.isNotEmpty) {
      faces = _orderOverview();
      if (faces == null) _emitSections(whole: false);
    }
    if (faces == null) {
      // Within a slab, use camera depth for both plain and shaded faces.
      _faces.sort((a, b) {
        final band = a.band.compareTo(b.band);
        if (band != 0) return band;
        final depth = a.depth.compareTo(b.depth);
        return depth == 0 ? a.column.compareTo(b.column) : depth;
      });
      _faces
        ..addAll(_flatRoofs)
        ..addAll(_exteriorRoofs);
      faces = _faces;
    }
    if (faces.isEmpty) {
      _clear();
      return;
    }
    if (_vertexCount <= _maxIndexedVertices) {
      final indexCount = faces.length * 6;
      if (_drawIndices.length < indexCount) {
        _drawIndices = Uint16List(indexCount);
      }
      var i = 0;
      for (final face in faces) {
        _drawIndices[i++] = face.a;
        _drawIndices[i++] = face.b;
        _drawIndices[i++] = face.c;
        if (face.d >= 0) {
          _drawIndices[i++] = face.a;
          _drawIndices[i++] = face.c;
          _drawIndices[i++] = face.d;
        }
      }
      final positionCount = _vertexCount * 2;
      if (_drawPositions.length < positionCount) {
        _drawPositions = Float32List(positionCount);
      }
      _drawPositions.setRange(0, positionCount, _positions);
      _drawVertices(
        canvas,
        Float32List.sublistView(_drawPositions, 0, positionCount),
        Int32List.sublistView(_colors, 0, _vertexCount),
        indices: Uint16List.sublistView(_drawIndices, 0, i),
      );
    } else {
      // Large individual layers can exceed the 16-bit index range. Stream
      // their sorted faces as consecutive, bounded non-indexed triangles.
      const verticesPerBatch = 16384 * 6;
      final positions = Float32List(verticesPerBatch * 2);
      final colors = Int32List(verticesPerBatch);
      var count = 0;
      void append(int vertex) {
        positions[2 * count] = _positions[2 * vertex];
        positions[2 * count + 1] = _positions[2 * vertex + 1];
        colors[count++] = _colors[vertex];
      }

      for (final face in faces) {
        append(face.a);
        append(face.b);
        append(face.c);
        if (face.d >= 0) {
          append(face.a);
          append(face.c);
          append(face.d);
        }
        if (count > verticesPerBatch - 6) {
          _drawVertices(
            canvas,
            Float32List.sublistView(positions, 0, count * 2),
            Int32List.sublistView(colors, 0, count),
          );
          count = 0;
        }
      }
      if (count > 0) {
        _drawVertices(
          canvas,
          Float32List.sublistView(positions, 0, count * 2),
          Int32List.sublistView(colors, 0, count),
        );
      }
    }
    _clear();
  }

  void _clear() {
    _vertexCount = 0;
    _faces.clear();
    _flatRoofs.clear();
    _exteriorRoofs.clear();
    _sections.clear();
    _directionX = _directionY = _directionXY = 0;
  }

  void _drawVertices(
    Canvas canvas,
    Float32List positions,
    Int32List colors, {
    Uint16List? indices,
  }) {
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      positions,
      colors: colors,
      indices: indices,
    );
    canvas.drawVertices(vertices, BlendMode.dst, _vertexPaint);
    vertices.dispose();
  }
}
