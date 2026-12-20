import 'dart:math' as math;
import 'dart:typed_data';
import 'facet_paint.dart';
import 'mesh.dart';

/// Immutable project objects; buffers are shared by undo snapshots, never mutated.
class SceneObject {
  final String id, name;
  final String? parentId;
  final String volumeType;
  final Map<String, Map<int, int>> paint;
  final MeshData mesh;
  final int plate, filament;
  final bool printable;
  final List<double> position, rotation, scale;
  final Map<String, String> overrides;
  final List<List<double>> layerRanges;
  final List<double> layerProfile;
  const SceneObject({
    required this.id,
    required this.name,
    required this.mesh,
    this.parentId,
    this.volumeType = 'part',
    this.paint = const {},
    this.plate = 0,
    this.filament = 1,
    this.printable = true,
    this.position = const [0, 0, 0],
    this.rotation = const [0, 0, 0],
    this.scale = const [1, 1, 1],
    this.overrides = const {},
    this.layerRanges = const [],
    this.layerProfile = const [],
  });
  SceneObject copyWith({
    String? id,
    String? name,
    MeshData? mesh,
    String? parentId,
    String? volumeType,
    Map<String, Map<int, int>>? paint,
    int? plate,
    int? filament,
    bool? printable,
    List<double>? position,
    List<double>? rotation,
    List<double>? scale,
    Map<String, String>? overrides,
    List<List<double>>? layerRanges,
    List<double>? layerProfile,
  }) => SceneObject(
    id: id ?? this.id,
    name: name ?? this.name,
    mesh: mesh ?? this.mesh,
    parentId: parentId ?? this.parentId,
    volumeType: volumeType ?? this.volumeType,
    paint: paint ?? this.paint,
    plate: plate ?? this.plate,
    filament: filament ?? this.filament,
    printable: printable ?? this.printable,
    position: position ?? this.position,
    rotation: rotation ?? this.rotation,
    scale: scale ?? this.scale,
    overrides: overrides ?? this.overrides,
    layerRanges: layerRanges ?? this.layerRanges,
    layerProfile:
        layerProfile ??
        (mesh != null || rotation != null || scale != null
            ? const []
            : this.layerProfile),
  );
  Float32List transformed() {
    final result = Float32List(mesh.vertices.length);
    transformInto(result);
    return result;
  }

  /// Write directly into this object's slice of a combined vertex buffer.
  void transformInto(Float32List result) {
    if (result.length != mesh.vertices.length ||
        result.buffer == mesh.vertices.buffer) {
      throw ArgumentError('Expected a separate, equally sized vertex buffer.');
    }
    _transform(result);
  }

  // Bounds need only one scratch vertex, rounded exactly as in the renderer.
  void _transform(Float32List result, {List<double>? bounds}) {
    final a = rotation.map((v) => v * math.pi / 180).toList();
    final cx = math.cos(a[0]),
        sx = math.sin(a[0]),
        cy = math.cos(a[1]),
        sy = math.sin(a[1]),
        cz = math.cos(a[2]),
        sz = math.sin(a[2]);
    for (var i = 0; i < mesh.vertices.length; i += 3) {
      var x = mesh.vertices[i] * scale[0],
          y = mesh.vertices[i + 1] * scale[1],
          z = mesh.vertices[i + 2] * scale[2];
      final y1 = y * cx - z * sx, z1 = y * sx + z * cx;
      final x1 = x * cy + z1 * sy, z2 = -x * sy + z1 * cy;
      final dst = bounds == null ? i : 0;
      result[dst] = x1 * cz - y1 * sz + position[0];
      result[dst + 1] = x1 * sz + y1 * cz + position[1];
      result[dst + 2] = z2 + position[2];
      if (bounds != null) {
        for (var k = 0; k < 3; k++) {
          bounds[k] = math.min(bounds[k], result[k]);
          bounds[k + 3] = math.max(bounds[k + 3], result[k]);
        }
      }
    }
    if (bounds != null) return;
    // Mirroring changes winding; reverse triangles to keep outward faces.
    if (scale[0] * scale[1] * scale[2] < 0) {
      for (var i = 0; i < result.length; i += 9) {
        for (var k = 0; k < 3; k++) {
          final v = result[i + 3 + k];
          result[i + 3 + k] = result[i + 6 + k];
          result[i + 6 + k] = v;
        }
      }
    }
  }

  List<double> get bounds {
    final b = [
      double.infinity,
      double.infinity,
      double.infinity,
      double.negativeInfinity,
      double.negativeInfinity,
      double.negativeInfinity,
    ];
    _transform(Float32List(3), bounds: b);
    return b;
  }

  SceneObject grounded() {
    final b = bounds;
    return copyWith(position: [position[0], position[1], position[2] - b[2]]);
  }

  /// Apply a native orientation without baking transforms into the mesh. Keep
  /// the footprint centre in place and place the new lowest point on the bed.
  SceneObject oriented(List<double> angles) {
    if (angles.length != 3 || angles.any((v) => !v.isFinite)) {
      throw const FormatException('Invalid orientation.');
    }
    final old = bounds;
    final rotated = copyWith(rotation: List.unmodifiable(angles)).grounded();
    final next = rotated.bounds;
    return rotated.copyWith(
      position: [
        rotated.position[0] + (old[0] + old[3] - next[0] - next[3]) / 2,
        rotated.position[1] + (old[1] + old[4] - next[1] - next[4]) / 2,
        rotated.position[2],
      ],
    );
  }

  Map<String, Object?> metadata(int first, {bool compactPaint = false}) => {
    'id': id,
    'parentId': ?parentId,
    'volumeType': volumeType,
    'paint': paintMetadata(compact: compactPaint),
    'start': first,
    'count': mesh.triangleCount,
    'name': name,
    'filament': filament,
    'settings': overrides,
    'layerRanges': layerRanges,
    'layerProfile': layerProfile,
  };

  Map<String, Object?> get paintJson => paintMetadata();

  Map<String, Object?> paintMetadata({bool compact = false}) => {
    for (final entry in paint.entries)
      entry.key: writeFacetPaint(
        entry.value,
        mesh.triangleCount,
        compact: compact,
      ),
  };

  static bool shouldCompactPaint(Iterable<SceneObject> objects) {
    // Remote project saves carry the annotations twice within a 32 MiB JSON
    // envelope. Enable compact encoding across objects before even worst-case
    // sparse rows can account for 20 MiB of that envelope.
    var annotations = 0;
    for (final object in objects) {
      for (final faces in object.paint.values) {
        annotations += faces.length;
        if (annotations >= 750000) return true;
      }
    }
    return false;
  }

  static Map<String, Map<int, int>> readPaint(dynamic input, int triangles) {
    if (input == null) return const {};
    if (input is! Map) throw const FormatException('Invalid painting data.');
    final result = <String, Map<int, int>>{};
    for (final entry in input.entries) {
      if (!['material', 'support', 'seam', 'fuzzy'].contains(entry.key)) {
        throw const FormatException('Invalid painting data.');
      }
      result[entry.key as String] = readFacetPaint(
        entry.value,
        triangles,
        entry.key == 'material' ? 16 : 2,
      );
    }
    return Map.unmodifiable(result);
  }
}

Uint8List binaryStl(Float32List vertices) {
  final data = ByteData(84 + vertices.length ~/ 9 * 50);
  data.setUint32(80, vertices.length ~/ 9, Endian.little);
  for (var t = 0; t < vertices.length ~/ 9; t++) {
    for (var k = 0; k < 9; k++) {
      data.setFloat32(
        84 + t * 50 + 12 + k * 4,
        vertices[t * 9 + k],
        Endian.little,
      );
    }
  }
  return data.buffer.asUint8List();
}
