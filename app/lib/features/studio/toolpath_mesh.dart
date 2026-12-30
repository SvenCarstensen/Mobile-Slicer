part of 'toolpath_view.dart';

typedef _Vector = ({double x, double y, double z});
typedef _Face = ({int column, double depth, int a, int b, int c, int d});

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
    this.region,
  );

  static const viewportCell = 192.0;
  static const _circleSamples = 8;
  static const _maxDetailedSpans = 2600;
  static const _maxIndexedVertices = 65536;
  static const _diagonal = .7071067811865476;
  static const _cos = [
    1.0,
    _diagonal,
    0.0,
    -_diagonal,
    -1.0,
    -_diagonal,
    0.0,
    _diagonal,
  ];
  static const _sin = [
    0.0,
    _diagonal,
    1.0,
    _diagonal,
    0.0,
    -_diagonal,
    -1.0,
    -_diagonal,
  ];

  final Offset origin;
  final double scale, cosYaw, sinYaw, sinPitch, cosPitch;
  final Rect region;
  final _positions = <double>[];
  final _heights = <double>[];
  final _depths = <double>[];
  final _colors = <int>[];
  final _faces = <_Face>[];
  final _polygon = <int>[], _trimmed = <int>[], _clipped = <int>[];
  final _slabPolygon = <int>[], _slabTrimmed = <int>[], _slabClipped = <int>[];
  late final _columnWidth = scale * 8;
  late final _columnsPerUnit = 1 / _columnWidth;
  late final _firstColumn = (region.left * _columnsPerUnit).floor();
  late final _lastColumn = (region.right * _columnsPerUnit).floor();
  double _clipBase = double.negativeInfinity, _clipTop = double.infinity;
  Color? _sourceColor;

  _Vector? _end, _direction;
  int _ring = 0, _color = 0, _detailedSpans = 0;
  bool _detailed = false;
  int get _sides => _detailed ? _circleSamples : _circleSamples ~/ 2;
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

  void add(
    List<double> move,
    Color color,
    double layerHeight, {
    required double overviewMinWidth,
    required bool detailed,
    double clipBase = double.negativeInfinity,
    double clipTop = double.infinity,
  }) {
    final useDetail = detailed && _detailedSpans < _maxDetailedSpans;
    final width = useDetail ? move[6] : math.max(overviewMinWidth, move[6]);
    final height = roadHeight(layerHeight, move[6]);
    final start = (x: move[0], y: move[1], z: move[2]);
    final end = (x: move[3], y: move[4], z: move[5]);
    final dx = end.x - start.x, dy = end.y - start.y, dz = end.z - start.z;
    final length = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (length < 1e-8) return;
    final direction = (x: dx / length, y: dy / length, z: dz / length);
    final argb = identical(_sourceColor, color) ? _color : color.toARGB32();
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
      if (alignment > .999999999) {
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
        return;
      }
    }

    finishRoad();
    _end = end;
    _direction = direction;
    _color = argb;
    _sourceColor = color;
    _clipBase = clipBase;
    _clipTop = clipTop;
    _width = width;
    _height = height;
    _sideX = 1;
    _sideY = 0;
    // A four-sided prism retains the full width and height in the overview.
    _detailed = useDetail;
    _ring = _addRing(start, direction, 1);
    _cap(_ring, start: true);
  }

  void finishRoad() {
    final end = _end;
    if (end == null) return;
    final ring = _addRing(end, _direction!, 1);
    _connect(_ring, ring);
    _cap(ring, start: false);
    _end = null;
  }

  int _addRing(_Vector center, _Vector direction, double miter) {
    final planar = math.sqrt(
      direction.x * direction.x + direction.y * direction.y,
    );
    if (planar > 1e-6) {
      final sideX = -direction.y / planar;
      final sideY = direction.x / planar;
      final sign = _sideX * sideX + _sideY * sideY < 0 ? -1 : 1;
      _sideX = sideX * sign;
      _sideY = sideY * sign;
    }
    // Keep the preceding side axis for vertical moves, where an XY tangent
    // cannot define the ring orientation.
    final upX = -direction.z * _sideY;
    final upY = direction.z * _sideX;
    final upZ = direction.x * _sideY - direction.y * _sideX;
    final sideLight = -.18 * _sideX - .14 * _sideY;
    final topLight = -.10 * upX - .08 * upY + .22 * upZ;
    final radius = _width / 2;
    final halfHeight = _height / 2;
    final upRadius = halfHeight + (radius - halfHeight) * direction.z.abs();
    final first = _heights.length;
    for (var side = 0; side < _sides; side++) {
      final cross = _detailed
          ? _cos[side]
          : (side == 0 || side == 3 ? 1.0 : -1.0);
      final top = _detailed ? _sin[side] : (side < 2 ? 1.0 : -1.0);
      final x =
          center.x + cross * radius * miter * _sideX + top * upRadius * upX;
      final y =
          center.y + cross * radius * miter * _sideY + top * upRadius * upY;
      final z = center.z - halfHeight + top * upRadius * upZ;
      final projected = project(x, y, z);
      _positions
        ..add(projected.dx)
        ..add(projected.dy);
      _heights.add(z);
      _depths.add(z * sinPitch - (x * sinYaw + y * cosYaw) * cosPitch);
      if (!_detailed) {
        final light = ((.72 + sideLight * cross + topLight * top) * 256)
            .round()
            .clamp(0, 256);
        _colors.add(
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
      _colors.add(_shade(light, highlight));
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
    final deltaZ = (_heights[start] - _heights[end]).abs();
    final opposite = _sides ~/ 2;
    double centerX(int ring) =>
        (_positions[ring * 2] + _positions[(ring + opposite) * 2]) * .5;
    double centerDepth(int ring) =>
        (_depths[ring] + _depths[ring + opposite]) * .5;
    final deltaX = centerX(end) - centerX(start);
    final deltaDepth = centerDepth(end) - centerDepth(start);
    final acrossView =
        deltaX.abs() > math.max(.001, deltaDepth.abs() * scale * .35);
    final slope = acrossView ? deltaDepth / deltaX : 0.0;
    // Roads that point into the view need shorter pieces because their
    // projected X coordinate cannot give a reliable depth sample.
    final pieces = math.min(
      1 + math.max(deltaZ / .3, acrossView ? 0 : deltaDepth.abs() / 4).floor(),
      12,
    );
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
    if (_detailed) _detailedSpans += pieces;
  }

  int _interpolateRing(int start, int end, double fraction) {
    final ring = _heights.length;
    double interpolate(List<double> values, int a, int b) =>
        values[a] + (values[b] - values[a]) * fraction;
    for (var side = 0; side < _sides; side++) {
      final a = start + side, b = end + side;
      _positions
        ..add(interpolate(_positions, a * 2, b * 2))
        ..add(interpolate(_positions, a * 2 + 1, b * 2 + 1));
      _heights.add(interpolate(_heights, a, b));
      _depths.add(interpolate(_depths, a, b));
      _colors.add(_colors[a]);
    }
    return ring;
  }

  void _cap(int ring, {required bool start}) {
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
    final firstFacesView = _facesView(a, b, c);
    if (d >= 0 && _facesView(a, c, d) != firstFacesView) {
      // The two halves of a twisted quad can disagree near a steep join.
      if (firstFacesView) {
        _clipToSlab(a, b, c, -1, slope);
      } else {
        _clipToSlab(a, c, d, -1, slope);
      }
    } else if (firstFacesView) {
      _clipToSlab(a, b, c, d, slope);
    }
  }

  bool _facesView(int a, int b, int c) {
    final ax = _positions[2 * a], ay = _positions[2 * a + 1];
    final bx = _positions[2 * b], by = _positions[2 * b + 1];
    final cx = _positions[2 * c], cy = _positions[2 * c + 1];
    return (bx - ax) * (cy - ay) < (by - ay) * (cx - ax);
  }

  void _clipToSlab(int a, int b, int c, int d, double slope) {
    if (!_clipBase.isFinite && !_clipTop.isFinite) {
      _sliceFace(a, b, c, d, slope);
      return;
    }
    _slabPolygon
      ..clear()
      ..add(a)
      ..add(b)
      ..add(c);
    if (d >= 0) _slabPolygon.add(d);
    _clipSide(_slabPolygon, _slabTrimmed, _clipBase, 1, byZ: true);
    _clipSide(_slabTrimmed, _slabClipped, _clipTop, -1, byZ: true);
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
      _recordFace(a, b, c, d, first, slope);
      return;
    }

    _polygon
      ..clear()
      ..add(a)
      ..add(b)
      ..add(c);
    if (d >= 0) _polygon.add(d);
    for (var column = first; column <= last; column++) {
      _clipSide(_polygon, _trimmed, column * _columnWidth, 1);
      _clipSide(_trimmed, _clipped, (column + 1) * _columnWidth, -1);
      if (_clipped.length == 4) {
        _recordFace(
          _clipped[0],
          _clipped[1],
          _clipped[2],
          _clipped[3],
          column,
          slope,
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
          );
        }
      }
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
    final vertex = _heights.length;
    final x = byZ ? blend(_positions, from * 2, to * 2) : edge;
    final y = blend(_positions, from * 2 + 1, to * 2 + 1);
    _positions
      ..add(x)
      ..add(y);
    _heights.add(byZ ? edge : blend(_heights, from, to));
    _depths.add(blend(_depths, from, to));
    final a = _colors[from], b = _colors[to];
    int channel(int shift) {
      final start = (a >> shift) & 255, end = (b >> shift) & 255;
      return (start + (end - start) * fraction).round() << shift;
    }

    _colors.add(
      a == b ? a : channel(24) | channel(16) | channel(8) | channel(0),
    );
    return vertex;
  }

  void _recordFace(int a, int b, int c, int d, int column, double slope) {
    final count = d < 0 ? 3 : 4;
    final averageDepth =
        (_depths[a] + _depths[b] + _depths[c] + (d < 0 ? 0 : _depths[d])) /
        count;
    final averageX =
        (_positions[2 * a] +
            _positions[2 * b] +
            _positions[2 * c] +
            (d < 0 ? 0 : _positions[2 * d])) /
        count;
    // Sample depth at the same projected X for every surface in this strip.
    // Comparing staggered face centers directly can reverse parallel roads.
    final sampleX = (column + .5) * _columnWidth;
    _faces.add((
      column: column,
      depth: averageDepth + (sampleX - averageX) * slope,
      a: a,
      b: b,
      c: c,
      d: d,
    ));
  }

  void draw(Canvas canvas) {
    finishRoad();
    if (_faces.isEmpty) {
      _clear();
      return;
    }
    // The camera is above the bed, so increasing Z along a view ray brings
    // it nearer. Whole non-overlapping layer slabs can be drawn in Z order.
    // Within a slab, use camera depth for both plain and shaded faces.
    _faces.sort((a, b) {
      final column = a.column.compareTo(b.column);
      return column == 0 ? a.depth.compareTo(b.depth) : column;
    });
    if (_heights.length <= _maxIndexedVertices) {
      final indices = Uint16List(_faces.length * 6);
      var i = 0;
      for (final face in _faces) {
        indices[i++] = face.a;
        indices[i++] = face.b;
        indices[i++] = face.c;
        if (face.d >= 0) {
          indices[i++] = face.a;
          indices[i++] = face.c;
          indices[i++] = face.d;
        }
      }
      _drawVertices(
        canvas,
        Float32List.fromList(_positions),
        Int32List.fromList(_colors),
        indices: Uint16List.sublistView(indices, 0, i),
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

      for (final face in _faces) {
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
    _positions.clear();
    _heights.clear();
    _depths.clear();
    _colors.clear();
    _faces.clear();
  }

  static void _drawVertices(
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
    canvas.drawVertices(vertices, BlendMode.dst, Paint());
    vertices.dispose();
  }
}
