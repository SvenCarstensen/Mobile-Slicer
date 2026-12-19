import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// A platform-independent triangle mesh in millimetres, centred on XY and grounded on Z.
class MeshData {
  final String name;
  final Float32List vertices;
  final List<double> dimensions;
  int get triangleCount => vertices.length ~/ 9;
  const MeshData(this.name, this.vertices, this.dimensions);

  static const _stlHeaderBytes = 84;
  static const _stlTriangleBytes = 50;
  static const maxStlBytes = 100 * 1024 * 1024;

  /// Largest project that can be exported as a binary STL within [maxStlBytes].
  static const maxTriangles =
      (maxStlBytes - _stlHeaderBytes) ~/ _stlTriangleBytes;
  static const triangleLimitMessage =
      'The project exceeds 2,097,150 triangles.';

  static int binaryStlSize(int triangles) =>
      _stlHeaderBytes + triangles * _stlTriangleBytes;

  static MeshData fromStl(
    Uint8List bytes,
    String name, {
    int triangleLimit = maxTriangles,
  }) {
    if (bytes.length > maxStlBytes) {
      throw const FormatException('The STL file must not exceed 100 MB.');
    }
    final limit = math.min(triangleLimit, maxTriangles);
    final data = ByteData.sublistView(bytes);
    final count = bytes.length >= _stlHeaderBytes
        ? data.getUint32(80, Endian.little)
        : 0;
    final binary = count > 0 && binaryStlSize(count) == bytes.length;
    final Float32List points;
    if (binary) {
      if (count > limit) throw const FormatException(triangleLimitMessage);
      points = Float32List(count * 9);
      for (var t = 0; t < count; t++) {
        final vertexOffset = binaryStlSize(t) + 12;
        for (var k = 0; k < 9; k++) {
          points[t * 9 + k] = data.getFloat32(
            vertexOffset + k * 4,
            Endian.little,
          );
        }
      }
    } else {
      // Count first to allocate the exact-size vertex buffer.
      final facets = _readAsciiStl(bytes, limit);
      points = Float32List(facets * 9);
      _readAsciiStl(bytes, limit, points);
    }
    return normalize(name, points);
  }

  static final _word = RegExp(r'\S+');
  static final _spacing = RegExp(r'\s+');

  static int _readAsciiStl(
    Uint8List bytes,
    int triangleLimit, [
    Float32List? points,
  ]) {
    var headerRead = false;
    var facetVertices = 0;
    var inFacet = false;
    var facets = 0;
    for (final line in _stlLines(bytes)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (!headerRead) {
        if (trimmed.length < 5 ||
            trimmed.substring(0, 5).toLowerCase() != 'solid') {
          throw const FormatException('Not a valid STL file.');
        }
        headerRead = true;
        continue;
      }
      switch (_word.matchAsPrefix(trimmed)?.group(0)?.toLowerCase()) {
        case 'facet':
          if (inFacet) {
            throw const FormatException('Invalid STL face structure.');
          }
          inFacet = true;
          facetVertices = 0;
        case 'vertex':
          if (!inFacet || facetVertices >= 3) {
            throw const FormatException('Invalid STL triangle.');
          }
          if (points != null) {
            final words = trimmed.split(_spacing);
            if (words.length != 4) {
              throw const FormatException('Invalid STL triangle.');
            }
            final offset = facets * 9 + facetVertices * 3;
            for (var axis = 0; axis < 3; axis++) {
              points[offset + axis] = double.parse(words[axis + 1]);
            }
          }
          facetVertices++;
        case 'endfacet':
          if (!inFacet || facetVertices != 3) {
            throw const FormatException('Incomplete STL triangle.');
          }
          inFacet = false;
          facets++;
          if (facets > triangleLimit) {
            throw const FormatException(triangleLimitMessage);
          }
      }
    }
    if (!headerRead) {
      throw const FormatException('Not a valid STL file.');
    }
    if (inFacet || facets == 0) {
      throw const FormatException(
        'The STL file contains no complete triangles.',
      );
    }
    return facets;
  }

  static Iterable<String> _stlLines(Uint8List bytes) sync* {
    const chunkSize = 64 * 1024;
    var start = 0;
    while (start < bytes.length) {
      var end = math.min(start + chunkSize, bytes.length);
      // Decode at line boundaries to keep UTF-8 characters and CRLF intact.
      while (end < bytes.length &&
          bytes[end - 1] != 10 &&
          bytes[end - 1] != 13) {
        end++;
      }
      if (end < bytes.length && bytes[end - 1] == 13 && bytes[end] == 10) {
        end++;
      }
      final String chunk;
      try {
        chunk = utf8.decoder.convert(bytes, start, end);
      } on FormatException {
        throw const FormatException(
          'The binary STL file is damaged or incomplete.',
        );
      }
      yield* LineSplitter.split(chunk);
      start = end;
    }
  }

  static MeshData normalize(String name, Float32List points) {
    if (points.isEmpty || points.length % 9 != 0) {
      throw const FormatException('Empty or invalid model.');
    }
    final low = List<double>.filled(3, double.infinity);
    final high = List<double>.filled(3, double.negativeInfinity);
    for (var i = 0; i < points.length; i++) {
      final value = points[i];
      if (!value.isFinite || value.abs() > 1000000) {
        throw const FormatException('Invalid model coordinates.');
      }
      final axis = i % 3;
      low[axis] = math.min(low[axis], value);
      high[axis] = math.max(high[axis], value);
    }
    final dimensions = List.generate(3, (i) => high[i] - low[i]);
    if (dimensions.any((v) => v < 0.0001)) {
      throw const FormatException('The model has no printable volume.');
    }
    final origin = [(low[0] + high[0]) / 2, (low[1] + high[1]) / 2, low[2]];
    for (var i = 0; i < points.length; i++) {
      points[i] -= origin[i % 3];
    }
    return MeshData(name, points, dimensions);
  }

  List<double> sizeAt(double scale, double angle) {
    final a = angle * math.pi / 180;
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (var i = 0; i < vertices.length; i += 3) {
      final x = vertices[i] * math.cos(a) - vertices[i + 1] * math.sin(a);
      final y = vertices[i] * math.sin(a) + vertices[i + 1] * math.cos(a);
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    return [
      (maxX - minX) * scale,
      (maxY - minY) * scale,
      dimensions[2] * scale,
    ];
  }

  Float32List transformed(double scale, double angle, double bedSize) {
    final output = Float32List(vertices.length);
    final a = angle * math.pi / 180, c = math.cos(a), s = math.sin(a);
    for (var i = 0; i < vertices.length; i += 3) {
      output[i] = (vertices[i] * c - vertices[i + 1] * s) * scale + bedSize / 2;
      output[i + 1] =
          (vertices[i] * s + vertices[i + 1] * c) * scale + bedSize / 2;
      output[i + 2] = vertices[i + 2] * scale;
    }
    return output;
  }

  Uint8List toBinaryStl(double scale, double angle, double bedSize) {
    final p = transformed(scale, angle, bedSize);
    final data = ByteData(binaryStlSize(triangleCount));
    data.setUint32(80, triangleCount, Endian.little);
    for (var t = 0; t < triangleCount; t++) {
      for (var k = 0; k < 9; k++) {
        data.setFloat32(
          binaryStlSize(t) + 12 + k * 4,
          p[t * 9 + k],
          Endian.little,
        );
      }
    }
    return data.buffer.asUint8List();
  }

  static MeshData demo() {
    const p = [
      [0.0, 0.0, 0.0],
      [30.0, 0.0, 0.0],
      [30.0, 30.0, 0.0],
      [0.0, 30.0, 0.0],
      [0.0, 0.0, 30.0],
      [30.0, 0.0, 30.0],
      [30.0, 30.0, 30.0],
      [0.0, 30.0, 30.0],
    ];
    const faces = [
      [0, 2, 1],
      [0, 3, 2],
      [4, 5, 6],
      [4, 6, 7],
      [0, 1, 5],
      [0, 5, 4],
      [1, 2, 6],
      [1, 6, 5],
      [2, 3, 7],
      [2, 7, 6],
      [3, 0, 4],
      [3, 4, 7],
    ];
    return normalize(
      'Calibration-cube.stl',
      Float32List.fromList([
        for (final f in faces)
          for (final v in f) ...p[v],
      ]),
    );
  }

  /// Generates a closed manifold cylinder mesh centred on XY and grounded on Z = 0.
  static MeshData cylinder(
    String name,
    double diameter,
    double height, {
    int segments = 32,
  }) {
    final r = math.max(0.1, diameter / 2.0);
    final h = math.max(0.05, height);
    final n = math.max(8, segments);
    final verts = Float32List(n * 4 * 9);
    var out = 0;
    void tri(
      double ax,
      double ay,
      double az,
      double bx,
      double by,
      double bz,
      double cx,
      double cy,
      double cz,
    ) {
      verts[out++] = ax;
      verts[out++] = ay;
      verts[out++] = az;
      verts[out++] = bx;
      verts[out++] = by;
      verts[out++] = bz;
      verts[out++] = cx;
      verts[out++] = cy;
      verts[out++] = cz;
    }

    for (var i = 0; i < n; i++) {
      final a0 = (i / n) * math.pi * 2.0;
      final a1 = ((i + 1) / n) * math.pi * 2.0;
      final x0 = math.cos(a0) * r, y0 = math.sin(a0) * r;
      final x1 = math.cos(a1) * r, y1 = math.sin(a1) * r;
      // Bottom cap (outward -Z)
      tri(0, 0, 0, x1, y1, 0, x0, y0, 0);
      // Top cap (outward +Z)
      tri(0, 0, h, x0, y0, h, x1, y1, h);
      // Side wall quad (2 triangles)
      tri(x0, y0, 0, x1, y1, 0, x1, y1, h);
      tri(x0, y0, 0, x1, y1, h, x0, y0, h);
    }
    return normalize(name, verts);
  }

  /// Computes mesh volume in cubic millimetres from closed triangle vertices.
  static double signedVolumeMm3(Float32List vertices) {
    var sum = 0.0;
    for (var i = 0; i + 8 < vertices.length; i += 9) {
      final ax = vertices[i], ay = vertices[i + 1], az = vertices[i + 2];
      final bx = vertices[i + 3], by = vertices[i + 4], bz = vertices[i + 5];
      final cx = vertices[i + 6], cy = vertices[i + 7], cz = vertices[i + 8];
      final crossX = by * cz - bz * cy;
      final crossY = bz * cx - bx * cz;
      final crossZ = bx * cy - by * cx;
      sum += ax * crossX + ay * crossY + az * crossZ;
    }
    return sum.abs() / 6.0;
  }
}
