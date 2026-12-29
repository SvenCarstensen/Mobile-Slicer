part of 'toolpath_view.dart';

typedef _Vector = ({double x, double y, double z});
typedef _Face = ({double height, double depth, int a, int b, int c, int d});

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
  static const _maxSpans = 2600;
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

  _Vector? _end, _direction;
  int _ring = 0, _color = 0, _spans = 0, _sides = _circleSamples;
  double _width = 0, _height = 0;
  double _sideX = 1, _sideY = 0;

  bool get hasRoom => _spans < _maxSpans;

  Offset _project(double x, double y, double z) => Offset(
    origin.dx + scale * (x * cosYaw - y * sinYaw),
    origin.dy - scale * ((x * sinYaw + y * cosYaw) * sinPitch + z * cosPitch),
  );

  bool intersectsViewport(List<double> move) {
    final margin = move[6] * scale * 2;
    final start = _project(move[0], move[1], move[2]);
    final end = _project(move[3], move[4], move[5]);
    return math.max(start.dx, end.dx) + margin >= region.left &&
        math.min(start.dx, end.dx) - margin <= region.right &&
        math.max(start.dy, end.dy) + margin >= region.top &&
        math.min(start.dy, end.dy) - margin <= region.bottom;
  }

  bool add(
    List<double> move,
    Color color,
    double layerHeight, {
    required bool detailed,
  }) {
    final width = move[6];
    final height = math.min(math.max(layerHeight, .001), width);
    final start = (x: move[0], y: move[1], z: move[2]);
    final end = (x: move[3], y: move[4], z: move[5]);
    final dx = end.x - start.x, dy = end.y - start.y, dz = end.z - start.z;
    final length = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (length < 1e-8) return false;
    final direction = (x: dx / length, y: dy / length, z: dz / length);
    final argb = color.toARGB32();
    final previous = _direction;
    if (_end == start &&
        previous != null &&
        _color == argb &&
        _width == width &&
        _height == height) {
      final alignment =
          previous.x * direction.x +
          previous.y * direction.y +
          previous.z * direction.z;
      if (alignment > .999999999) {
        _end = end;
        return true;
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
        if (!hasRoom) {
          _cap(ring, start: false);
          _end = null;
          return false;
        }
        _end = end;
        _direction = direction;
        return true;
      }
    }

    finishRoad();
    if (!hasRoom) return false;
    _end = end;
    _direction = direction;
    _color = argb;
    _width = width;
    _height = height;
    _sideX = 1;
    _sideY = 0;
    // Narrow roads still take part in depth sorting at a lower resolution.
    _sides = detailed ? _circleSamples : _circleSamples ~/ 2;
    _ring = _addRing(start, direction, 1);
    _cap(_ring, start: true);
    return true;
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
    final radius = _width / 2;
    final halfHeight = _height / 2;
    final upRadius = halfHeight + (radius - halfHeight) * direction.z.abs();
    final first = _heights.length;
    final stride = _circleSamples ~/ _sides;
    for (var side = 0; side < _sides; side++) {
      final cross = _cos[side * stride];
      final top = _sin[side * stride];
      final x =
          center.x + cross * radius * miter * _sideX + top * upRadius * upX;
      final y =
          center.y + cross * radius * miter * _sideY + top * upRadius * upY;
      final z = center.z - halfHeight + top * upRadius * upZ;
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
      final projected = _project(x, y, z);
      _positions
        ..add(projected.dx)
        ..add(projected.dy);
      _heights.add(z);
      _depths.add(z * sinPitch - (x * sinYaw + y * cosYaw) * cosPitch);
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
    // Sort sloped and vertical moves in short height intervals. Horizontal
    // roads can remain long because height decides their order where they meet.
    final deltaZ = (_heights[start] - _heights[end]).abs();
    final pieces = math.min(
      math.min(1 + (deltaZ / .3).floor(), 12),
      _maxSpans - _spans,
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
        );
      }
      previous = next;
    }
    _spans += pieces;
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
    for (var side = 1; side < _sides - 1; side++) {
      final b = ring + side, c = b + 1;
      _face(ring, start ? c : b, start ? b : c, -1);
    }
  }

  void _face(int a, int b, int c, int d) {
    final firstFacesView = _facesView(a, b, c);
    if (d >= 0 && _facesView(a, c, d) != firstFacesView) {
      // The two halves of a twisted quad can disagree near a steep join.
      if (firstFacesView) {
        _recordFace(a, b, c, -1);
      } else {
        _recordFace(a, c, d, -1);
      }
    } else if (firstFacesView) {
      _recordFace(a, b, c, d);
    }
  }

  bool _facesView(int a, int b, int c) {
    final ax = _positions[2 * a], ay = _positions[2 * a + 1];
    final bx = _positions[2 * b], by = _positions[2 * b + 1];
    final cx = _positions[2 * c], cy = _positions[2 * c + 1];
    return (bx - ax) * (cy - ay) < (by - ay) * (cx - ax);
  }

  void _recordFace(int a, int b, int c, int d) {
    _faces.add((
      height:
          (_heights[a] +
              _heights[b] +
              _heights[c] +
              (d < 0 ? 0 : _heights[d])) /
          (d < 0 ? 3 : 4),
      depth:
          (_depths[a] + _depths[b] + _depths[c] + (d < 0 ? 0 : _depths[d])) /
          (d < 0 ? 3 : 4),
      a: a,
      b: b,
      c: c,
      d: d,
    ));
  }

  void draw(Canvas canvas) {
    if (_faces.isEmpty) return;
    // Along a projected viewing ray, increasing world Z is equivalent to
    // increasing camera depth. Sorting height first keeps overlapping horizontal
    // layers ordered even for long moves whose endpoints reach far off screen.
    _faces.sort((a, b) {
      final height = a.height.compareTo(b.height);
      return height == 0 ? a.depth.compareTo(b.depth) : height;
    });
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
    final vertices = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.fromList(_positions),
      colors: Int32List.fromList(_colors),
      indices: Uint16List.sublistView(indices, 0, i),
    );
    canvas.drawVertices(vertices, BlendMode.dst, Paint());
    vertices.dispose();
  }
}
