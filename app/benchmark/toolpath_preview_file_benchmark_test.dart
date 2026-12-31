import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/toolpath.dart';

// Run explicitly from app/:
// flutter test --concurrency=1 --reporter=expanded benchmark/toolpath_preview_file_benchmark_test.dart
// This writes a real JSON preview containing more than 256 MiB of toolpath
// coordinates. Timings and process memory are observations, not assertions.
void main() {
  test('loads and retains a toolpath preview larger than 256 MiB', () async {
    final directory = await Directory.systemTemp.createTemp('large-preview-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/preview.json');
    const layerCount = 448;
    const pairsPerLayer = 3000;
    const movesPerLayer = pairsPerLayer * 2;
    const moves = layerCount * movesPerLayer;
    const seconds = 123456.75;
    // Native float coordinates are serialized as doubles in the preview JSON.
    const x1 = 100.12345886230469;
    const y1 = 120.23456573486328;
    const x2 = 110.3456802368164;
    const y2 = 123.456787109375;
    const width = 0.42135700583457947;

    // Write complete extrusion and travel rows in bounded batches by layer.
    // Repeating the pair avoids retaining the full JSON document in memory.
    final out = await file.open(mode: FileMode.write);
    try {
      await out.writeString('{"seconds":$seconds,"layers":[');
      for (var layer = 0; layer < layerCount; layer++) {
        final z = (layer + 1) / 5;
        final extrusion = '[$x1,$y1,$z,$x2,$y2,$z,$width,2,1,80.125]';
        final travel = '[$x2,$y2,$z,$x1,$y1,$z,0,-1,1,150.25]';
        if (layer > 0) await out.writeString(',');
        await out.writeString('{"z":$z,"segments":[');
        await out.writeString('$extrusion,$travel');
        await out.writeString(',$extrusion,$travel' * (pairsPerLayer - 1));
        await out.writeString(']}');
      }
      await out.writeString('],"segments":$moves}');
    } finally {
      await out.close();
    }

    final bytes = await file.length();
    expect(bytes, greaterThan(256 * 1024 * 1024));
    expect(bytes, lessThanOrEqualTo(Toolpath.maximumFileBytes));
    final rssBefore = ProcessInfo.currentRss;
    final parsing = Stopwatch()..start();
    final path = await compute(Toolpath.readFile, file.path);
    parsing.stop();

    expect(path.segments, moves);
    expect(path.seconds, seconds);
    expect(path.layers, hasLength(layerCount));
    for (final (index, layer) in path.layers.indexed) {
      final z = (index + 1) / 5;
      expect(layer.z, z);
      expect(layer.segments, hasLength(movesPerLayer));
      expect(layer.segments.first, [x1, y1, z, x2, y2, z, width, 2, 1, 80.125]);
      expect(layer.segments.last, [x2, y2, z, x1, y1, z, 0, -1, 1, 150.25]);
    }
    // ignore: avoid_print
    print(
      'TOOLPATH_FILE bytes=$bytes moves=$moves layers=$layerCount '
      'parse_ms=${parsing.elapsedMilliseconds} rss_before=$rssBefore '
      'rss_after=${ProcessInfo.currentRss} max_rss=${ProcessInfo.maxRss}',
    );
  }, timeout: const Timeout(Duration(minutes: 4)));
}
