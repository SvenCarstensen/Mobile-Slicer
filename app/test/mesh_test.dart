import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/mesh.dart';

void main() {
  test('binary STL round trip preserves dimensions and triangle count', () {
    final cube = MeshData.demo();
    final loaded = MeshData.fromStl(cube.toBinaryStl(2, 0, 256), 'cube.stl');
    expect(loaded.triangleCount, 12);
    expect(loaded.dimensions, [60, 60, 60]);
    expect(
      loaded.vertices.indexed
          .where((pair) => pair.$1 % 3 == 2)
          .map((pair) => pair.$2)
          .reduce((a, b) => a < b ? a : b),
      0,
    );
  });
  test('the triangle budget fills a 100 MiB binary STL', () {
    expect(MeshData.maxTriangles, 2097150);
    expect(
      MeshData.binaryStlSize(MeshData.maxTriangles),
      lessThanOrEqualTo(MeshData.maxStlBytes),
    );
    expect(
      MeshData.binaryStlSize(MeshData.maxTriangles + 1),
      greaterThan(MeshData.maxStlBytes),
    );
  });

  test('a dense ASCII STL retains all facets across UTF-8 chunks', () {
    const repeatedCount = 1000000;
    final header = utf8.encode('\uFEFF\nSoLiD modèle\r\n');
    final repeated = ascii.encode(
      'facet normal 0 0 0\r\n outer loop\n'
      ' vertex 0 0 0\r vertex 2 0 0\r vertex 0 2 0\n'
      'endloop\nendfacet\r\n',
    );
    final last = utf8.encode(
      'facet normal 0 0 0\n outer loop\n'
      ' vertex 0 0 1\n vertex 2 0 2\n vertex 0 2 3\n'
      'endloop\nendfacet\nendsolid modèle',
    );
    final bytes = Uint8List(
      header.length + repeatedCount * repeated.length + last.length,
    );
    bytes.setRange(0, header.length, header);
    for (var i = 0; i < repeatedCount; i++) {
      final start = header.length + i * repeated.length;
      bytes.setRange(start, start + repeated.length, repeated);
    }
    bytes.setRange(bytes.length - last.length, bytes.length, last);

    final mesh = MeshData.fromStl(bytes, 'dense.stl');
    expect(mesh.triangleCount, repeatedCount + 1);
    expect(mesh.dimensions, [2, 2, 3]);
    expect(mesh.vertices.sublist(0, 9), [-1, -1, 0, 1, -1, 0, -1, 1, 0]);
    expect(mesh.vertices.sublist(mesh.vertices.length - 9), [
      -1,
      -1,
      1,
      1,
      -1,
      2,
      -1,
      1,
      3,
    ]);
  });

  test('ASCII and binary STLs enforce the remaining triangle budget', () {
    final binary = MeshData.demo().toBinaryStl(1, 0, 256);
    final text = utf8.encode(
      'solid model\nfacet normal 0 0 0\n'
      'vertex 0 0 0\nvertex 2 0 0\nvertex 0 2 3\n'
      'endfacet\nendsolid model',
    );
    for (final bytes in [binary, text]) {
      expect(
        () => MeshData.fromStl(bytes, 'dense.stl', triangleLimit: 0),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            MeshData.triangleLimitMessage,
          ),
        ),
      );
    }
    expect(
      MeshData.fromStl(text, 'one.stl', triangleLimit: 1).triangleCount,
      1,
    );
  });

  test('a solid-prefixed binary header is still recognised as binary', () {
    final data = MeshData.demo().toBinaryStl(1, 0, 256);
    data.setRange(0, 5, 'solid'.codeUnits);
    expect(MeshData.fromStl(data, 'binary.stl').triangleCount, 12);
  });
  test('truncated binary STL is rejected', () {
    final data = MeshData.demo().toBinaryStl(1, 0, 256);
    expect(
      () => MeshData.fromStl(data.sublist(0, data.length - 1), 'broken.stl'),
      throwsFormatException,
    );
  });
  test('non-finite coordinates and missing geometry are rejected', () {
    final data = MeshData.demo().toBinaryStl(1, 0, 256);
    ByteData.sublistView(data).setFloat32(96, double.nan, Endian.little);
    expect(() => MeshData.fromStl(data, 'nan.stl'), throwsFormatException);
    expect(
      () => MeshData.fromStl(Uint8List(84), 'empty.stl'),
      throwsFormatException,
    );
  });
  test('rotation and scaling keep geometry centred on the physical bed', () {
    final cube = MeshData.demo();
    final data = cube.transformed(2, 45, 256);
    var lowX = double.infinity, highX = double.negativeInfinity;
    for (var i = 0; i < data.length; i += 3) {
      if (data[i] < lowX) lowX = data[i];
      if (data[i] > highX) highX = data[i];
    }
    expect((lowX + highX) / 2, closeTo(128, 0.001));
    expect(highX - lowX, closeTo(84.8528, 0.001));
  });
}
