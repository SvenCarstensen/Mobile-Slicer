import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

part 'toolpath_file.dart';

class Toolpath {
  static const maximumFileBytes = 512 * 1024 * 1024;
  // Match the native G-code preview processing limits.
  static const maximumSegments = 3000000;
  static const maximumLayers = 100000;

  final List<ToolpathLayer> layers;
  final double seconds;
  final int segments;
  const Toolpath(this.layers, this.seconds, this.segments);

  /// Reads a bounded preview incrementally. Call on a worker isolate.
  static Toolpath readFile(
    String path, {
    int maxBytes = maximumFileBytes,
    int maxSegments = maximumSegments,
    int maxLayers = maximumLayers,
  }) {
    final file = File(path).openSync();
    try {
      if (file.lengthSync() > maxBytes) {
        throw _PreviewFileReader.fileTooLarge(maxBytes);
      }
      return _PreviewFileReader(file, maxBytes, maxSegments, maxLayers).read();
    } finally {
      file.closeSync();
    }
  }

  factory Toolpath.fromJson(Map<String, dynamic> j) => Toolpath(
    (j['layers'] as List)
        .map(
          (l) => ToolpathLayer(
            (l['z'] as num).toDouble(),
            (l['segments'] as List)
                .map(
                  (s) => (s as List).map((v) => (v as num).toDouble()).toList(),
                )
                .toList(),
          ),
        )
        .where((l) => l.segments.any((s) => s[7] >= 0))
        .toList(),
    (j['seconds'] as num).toDouble(),
    j['segments'] as int,
  );
}

class ToolpathLayer {
  final double z;

  /// x/y/z start, x/y/z end, width, role (-1 = travel), filament, speed.
  final List<List<double>> segments;
  const ToolpathLayer(this.z, this.segments);
}
