import 'dart:math' as math;
import 'dart:typed_data';

enum PaintSelection { brush, smartFill, bucket, heightRange }

typedef PaintRegionRequest = ({
  Float32List vertices,
  PaintSelection selection,
  int seed,
  double angle,
  List<double> scale,
  List<double> rotation,
  double positionZ,
  double minimumZ,
  double maximumZ,
  Uint8List? bucketBarriers,
});

/// Returns original facet indices so the same annotations can be displayed,
/// saved, and passed through to the slicer.
Uint32List selectPaintRegion(PaintRegionRequest request) {
  final vertices = request.vertices;
  final faceCount = vertices.length ~/ 9;
  final seed = request.seed;
  if (seed < 0 || seed >= faceCount) return Uint32List(0);
  if (request.selection == PaintSelection.brush) {
    return Uint32List.fromList([seed]);
  }
  if (request.selection == PaintSelection.heightRange) {
    return _heightBand(request, faceCount);
  }
  final neighbors = _facetNeighbors(vertices);
  final queue = Uint32List(faceCount);
  final visited = Uint8List(faceCount);
  final smart = request.selection == PaintSelection.smartFill;
  final cutoff = math.cos(request.angle * math.pi / 180) - 1e-12;
  queue[0] = seed;
  visited[seed] = 1;
  var size = 1;
  for (var read = 0; read < size; read++) {
    final face = queue[read];
    final normal = smart ? _normal(vertices, face, request.scale) : null;
    for (var edge = face * 3; edge < face * 3 + 3; edge++) {
      final link = neighbors[edge];
      if (link <= 0) continue;
      final next = (link - 1) ~/ 3;
      if (visited[next] != 0 || request.bucketBarriers?[next] == 1) continue;
      if (normal != null) {
        final other = _normal(vertices, next, request.scale);
        final dot =
            normal.x * other.x + normal.y * other.y + normal.z * other.z;
        if (normal.length == 0 ||
            other.length == 0 ||
            dot < cutoff * normal.length * other.length) {
          continue;
        }
      }
      visited[next] = 1;
      queue[size++] = next;
    }
  }
  return Uint32List.sublistView(queue, 0, size);
}

Uint32List _heightBand(PaintRegionRequest request, int faceCount) {
  final vertices = request.vertices;
  final rx = request.rotation[0] * math.pi / 180;
  final ry = request.rotation[1] * math.pi / 180;
  final xScale = -math.sin(ry) * request.scale[0];
  final yScale = math.cos(ry) * math.sin(rx) * request.scale[1];
  final zScale = math.cos(ry) * math.cos(rx) * request.scale[2];
  final faces = Uint32List(faceCount);
  var count = 0;
  for (var offset = 0; offset < vertices.length; offset += 9) {
    final centerX =
        (vertices[offset] + vertices[offset + 3] + vertices[offset + 6]) / 3;
    final centerY =
        (vertices[offset + 1] + vertices[offset + 4] + vertices[offset + 7]) /
        3;
    final centerZ =
        (vertices[offset + 2] + vertices[offset + 5] + vertices[offset + 8]) /
        3;
    final z =
        request.positionZ +
        centerX * xScale +
        centerY * yScale +
        centerZ * zScale;
    if (z >= request.minimumZ - 1e-6 && z <= request.maximumZ + 1e-6) {
      faces[count++] = offset ~/ 9;
    }
  }
  return Uint32List.sublistView(faces, 0, count);
}

({double x, double y, double z, double length}) _normal(
  Float32List vertices,
  int face,
  List<double> scale,
) {
  final offset = face * 9;
  final ux = (vertices[offset + 3] - vertices[offset]) * scale[0];
  final uy = (vertices[offset + 4] - vertices[offset + 1]) * scale[1];
  final uz = (vertices[offset + 5] - vertices[offset + 2]) * scale[2];
  final vx = (vertices[offset + 6] - vertices[offset]) * scale[0];
  final vy = (vertices[offset + 7] - vertices[offset + 1]) * scale[1];
  final vz = (vertices[offset + 8] - vertices[offset + 2]) * scale[2];
  final x = uy * vz - uz * vy;
  final y = uz * vx - ux * vz;
  final z = ux * vy - uy * vx;
  return (x: x, y: y, z: z, length: math.sqrt(x * x + y * y + z * z));
}

int _coordinate(Uint32List bits, int offset) {
  final value = bits[offset];
  return value == 0x80000000 ? 0 : value;
}

bool _samePoint(Uint32List bits, int a, int b) =>
    _coordinate(bits, a) == _coordinate(bits, b) &&
    _coordinate(bits, a + 1) == _coordinate(bits, b + 1) &&
    _coordinate(bits, a + 2) == _coordinate(bits, b + 2);

int _edgeEnd(int edge) => edge % 3 == 2 ? edge * 3 - 6 : edge * 3 + 3;

Int32List _facetNeighbors(Float32List vertices) {
  final bits = Uint32List.sublistView(vertices);
  final edgeCount = vertices.length ~/ 3;
  final neighbors = Int32List(edgeCount);
  // Store representative edge indices in an open-addressed table. The packed
  // arrays avoid allocating an edge object or a vertex key for every triangle.
  final slots = Uint32List(1 << (edgeCount * 10 ~/ 7).bitLength);
  final mask = slots.length - 1;
  for (var edge = 0; edge < edgeCount; edge++) {
    final a = edge * 3, b = _edgeEnd(edge);
    if (_samePoint(bits, a, b)) continue;
    final hashA = Object.hash(
      _coordinate(bits, a),
      _coordinate(bits, a + 1),
      _coordinate(bits, a + 2),
    );
    final hashB = Object.hash(
      _coordinate(bits, b),
      _coordinate(bits, b + 1),
      _coordinate(bits, b + 2),
    );
    // Sum and XOR are invariant under reversal of the endpoints.
    var slot = Object.hash(hashA + hashB, hashA ^ hashB) & mask;
    while (slots[slot] != 0) {
      final other = slots[slot] - 1;
      final c = other * 3, d = _edgeEnd(other);
      if ((_samePoint(bits, a, c) && _samePoint(bits, b, d)) ||
          (_samePoint(bits, a, d) && _samePoint(bits, b, c))) {
        final previous = neighbors[other];
        if (previous == 0 && other ~/ 3 != edge ~/ 3) {
          neighbors[other] = edge + 1;
          neighbors[edge] = other + 1;
        } else {
          // A non-manifold edge is not a reliable boundary between two faces.
          if (previous > 0) neighbors[previous - 1] = -1;
          neighbors[other] = -1;
        }
        break;
      }
      slot = (slot + 1) & mask;
    }
    if (slots[slot] == 0) slots[slot] = edge + 1;
  }
  return neighbors;
}
