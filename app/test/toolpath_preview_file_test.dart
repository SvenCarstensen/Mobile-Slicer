import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/toolpath.dart';

const _preview = '''
{
  "seconds": 1.235e2,
  "metadata": {"name":"Synthetic preview","values":[true,null,3]},
  "layers": [
    {"z": 0, "segments": []},
    {"z": 0.1, "segments": [[1,2,0.1,3,4,0.1,0,-1,0,120]]},
    {"segments": [
      [3,4,0.1,5,6,0.2,0,-1,0,1.25e2],
      [5,6,0.2,11.1234567890123,12,0.2,4.2e-1,2,3,50.75]
    ], "z": 0.2, "metadata": ["test", false]},
    {"z": 0.4, "segments": [[2,3,0.4,4,5,0.4,0.6,1,1,80]]}
  ],
  "segments": 4
}
''';

void main() {
  late File preview;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('toolpath-file-');
    addTearDown(() => directory.delete(recursive: true));
    preview = File('${directory.path}/preview.json');
  });

  test('preserves metadata, printable layers and travel moves', () async {
    await preview.writeAsString(_preview);
    final path = Toolpath.readFile(preview.path);

    expect(path.seconds, 123.5);
    expect(path.segments, 4);
    expect(path.layers.map((layer) => layer.z), [0.2, 0.4]);
    expect(path.layers[0].segments, [
      [3, 4, 0.1, 5, 6, 0.2, 0, -1, 0, 125],
      [5, 6, 0.2, 11.1234567890123, 12, 0.2, 0.42, 2, 3, 50.75],
    ]);
    expect(path.layers[1].segments.single, [
      2,
      3,
      0.4,
      4,
      5,
      0.4,
      0.6,
      1,
      1,
      80,
    ]);
    expect(path.layers[0].segments[1], same(path.layers[0].segments[1]));
  });

  test('accepts an empty preview', () async {
    await preview.writeAsString('{"layers":[],"segments":0,"seconds":0}');
    final path = Toolpath.readFile(preview.path);
    expect(path.layers, isEmpty);
    expect(path.segments, 0);
    expect(path.seconds, 0);
  });

  test('accepts a UTF-8 byte order mark before the preview', () async {
    await preview.writeAsString('\uFEFF$_preview');
    final path = Toolpath.readFile(preview.path);
    expect(path.seconds, 123.5);
    expect(path.segments, 4);
    expect(path.layers.map((layer) => layer.z), [0.2, 0.4]);
  });

  test('keeps every segment in order across file read boundaries', () async {
    final segments = [
      for (var index = 0; index < 6000; index++)
        [
          index / 37,
          20.123456789,
          0.2,
          (index + 1) / 37,
          20.987654321,
          0.2,
          0.43,
          index % 4 == 0 ? -1 : 2,
          index % 3,
          42.875,
        ],
    ];
    await preview.writeAsString(
      jsonEncode({
        'layers': [
          {'z': 0.2, 'segments': segments},
        ],
        'seconds': 123.75,
        'segments': segments.length,
      }),
    );
    final path = Toolpath.readFile(preview.path);
    expect(await preview.length(), greaterThan(256 * 1024));
    expect(path.segments, segments.length);
    expect(path.seconds, 123.75);
    expect(path.layers.single.z, 0.2);
    expect(path.layers.single.segments, segments);
  });

  test('enforces byte, layer and segment budgets before filtering', () async {
    await preview.writeAsString(_preview);
    final length = await preview.length();
    final path = Toolpath.readFile(
      preview.path,
      maxBytes: length,
      maxLayers: 4,
      maxSegments: 4,
    );
    expect(path.layers, hasLength(2));
    expect(path.segments, 4);
    expect(
      () => Toolpath.readFile(preview.path, maxBytes: length - 1),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'The toolpath preview exceeds the file size limit.',
        ),
      ),
    );
    expect(
      () => Toolpath.readFile(preview.path, maxLayers: 3),
      throwsFormatException,
    );
    expect(
      () => Toolpath.readFile(preview.path, maxSegments: 3),
      throwsFormatException,
    );
  });

  test('rejects a file one byte above the 512 MiB default limit', () async {
    expect(Toolpath.maximumFileBytes, 512 * 1024 * 1024);
    final file = await preview.open(mode: FileMode.write);
    try {
      // A sparse file exercises the actual default cap without writing hundreds
      // of megabytes during an ordinary unit-test run.
      await file.truncate(Toolpath.maximumFileBytes + 1);
    } finally {
      await file.close();
    }
    expect(
      () => Toolpath.readFile(preview.path),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'The toolpath preview exceeds 512 MiB.',
        ),
      ),
    );
  });

  const validRow = '[1,2,0.2,3,4,0.2,0.4,1,0,50]';
  String withRow(String row) =>
      '{"layers":[{"z":0.2,"segments":[$row]}],"seconds":1,"segments":1}';

  for (final (name, json) in [
    ('truncated file', '{"layers":[{"z":0.2,"segments":[[1,2,0.2,3'),
    ('short segment', withRow('[1,2,0.2,3,4,0.2,0.4,1,0]')),
    ('long segment', withRow('[1,2,0.2,3,4,0.2,0.4,1,0,50,99]')),
    ('string segment value', withRow('[1,2,0.2,3,4,0.2,0.4,"1",0,50]')),
    ('non-finite coordinate', withRow('[1e999,2,0.2,3,4,0.2,0.4,1,0,50]')),
    ('invalid JSON number', withRow('[01,2,0.2,3,4,0.2,0.4,1,0,50]')),
    ('missing metadata', '{"layers":[],"segments":0}'),
    ('non-integral segment count', '{"layers":[],"seconds":0,"segments":0.5}'),
    ('negative time', '{"layers":[],"seconds":-1,"segments":0}'),
    ('non-finite time', '{"layers":[],"seconds":1e999,"segments":0}'),
    ('incorrect segment count', '{"layers":[],"seconds":0,"segments":1}'),
    (
      'duplicate metadata',
      '{"layers":[],"seconds":0,"seconds":1,"segments":0}',
    ),
    ('trailing data', '${withRow(validRow)}{}'),
  ]) {
    test('rejects $name', () async {
      await preview.writeAsString(json);
      expect(() => Toolpath.readFile(preview.path), throwsFormatException);
    });
  }
}
