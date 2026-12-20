import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/facet_paint.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/paint_selection.dart';
import 'package:plate_studio/domain/scene.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

const _facets = [
  [0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0],
  [1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0, -0.0],
  [1.0, 1.0, 0.0, 1.0, 0.0, 0.0, 2.0, 0.0, 1.0],
  [0.0, 1.0, 0.0, -1.0, 2.0, 0.0, -1.0, 1.0, 0.0],
  [2.0, 2.0, 0.0, 3.0, 2.0, 0.0, 2.0, 3.0, 0.0],
];

PaintRegionRequest _request(
  PaintSelection selection, {
  int seed = 0,
  double angle = 30,
  List<double> scale = const [1, 1, 1],
  List<double> rotation = const [0, 0, 0],
  double positionZ = 0,
  double minimumZ = 0,
  double maximumZ = 1,
  Uint8List? barriers,
  List<List<double>> facets = _facets,
}) => (
  vertices: Float32List.fromList([for (final facet in facets) ...facet]),
  selection: selection,
  seed: seed,
  angle: angle,
  scale: scale,
  rotation: rotation,
  positionZ: positionZ,
  minimumZ: minimumZ,
  maximumZ: maximumZ,
  bucketBarriers: barriers,
);

void main() {
  test('Smart Fill follows shared edges within the configured angle', () {
    Set<int> fill(double angle, {List<double> scale = const [1, 1, 1]}) =>
        selectPaintRegion(
          _request(PaintSelection.smartFill, angle: angle, scale: scale),
        ).toSet();
    expect(fill(0), {0, 1});
    expect(fill(44), {0, 1});
    expect(fill(45), {0, 1, 2});
    expect(fill(180), {0, 1, 2});
    expect(fill(30, scale: [1, 1, .25]), {0, 1, 2});
  });

  test('an edge shared by three facets stops the flood', () {
    final region = _request(
      PaintSelection.bucket,
      facets: [
        ..._facets,
        [1, 0, 0, 1, 1, 0, 1, 1, -1],
      ],
    );
    expect(selectPaintRegion(region).toSet(), {0, 1});
  });

  test('paint bucket follows connected matching states through corners', () {
    expect(selectPaintRegion(_request(PaintSelection.bucket)).toSet(), {
      0,
      1,
      2,
    });
    final region = _request(
      PaintSelection.bucket,
      barriers: Uint8List.fromList([0, 1, 0, 0, 0]),
    );
    expect(selectPaintRegion(region), [0]);
  });

  test('height bands use transformed facet centroids above the bed', () {
    final region = _request(
      PaintSelection.heightRange,
      rotation: [90, 0, 30],
      scale: [-1, 3, 5],
      positionZ: 2,
      minimumZ: 4,
      maximumZ: 4,
    );
    expect(selectPaintRegion(region), [1]);
  });

  test(
    'large annotations round trip compactly with all 16 filament states',
    () {
      const count = 18000;
      final facets = Uint32List(count);
      for (var face = 0; face < count; face++) {
        facets[face] = face;
      }
      final material = updateFacetPaint({}, count, facets, 16);
      final seam = updateFacetPaint({}, count, facets, 2);
      final object = SceneObject(
        id: 'dense',
        name: 'Dense paint',
        mesh: MeshData('Facets', Float32List(count * 9), const [1, 1, 1]),
        paint: {
          'material': material,
          'seam': seam,
          'fuzzy': {1: 1},
        },
      );
      final json = object.paintJson;
      expect(json['material'], 'G' * count);
      expect(json['seam'], '2' * count);
      expect(json['fuzzy'], [
        [1, 1],
      ]);
      final reopened = SceneObject.readPaint(json, count);
      expect(object.copyWith(paint: reopened).paintJson, json);
      expect(() => material[0] = 1, throwsUnsupportedError);
      final erased = updateFacetPaint(material, count, [0, 0, count - 1], 0);
      expect(erased.length, count - 2);
      expect(erased[0], isNull);
      expect(material[0], 16);
      expect(writeFacetPaint(erased, count), '0${'G' * (count - 2)}0');

      final states = SceneObject.readPaint({
        'material': '0123456789ABCDEFG',
      }, 17);
      expect(
        states['material']!.values,
        List.generate(16, (index) => index + 1),
      );
    },
  );

  test('compact reader requires one valid ASCII paint state per facet', () {
    for (final (tool, value) in [
      ('material', '011'),
      ('material', '0é00'),
      ('material', '0H00'),
      ('material', '0a00'),
      ('material', '0:00'),
      ('support', '0300'),
      ('seam', '0G00'),
      ('fuzzy', '0A00'),
    ]) {
      expect(
        () => SceneObject.readPaint({tool: value}, 4),
        throwsFormatException,
        reason: '$tool with $value',
      );
    }
  });

  test(
    'many mid-size fills compact together before exceeding job metadata',
    () {
      const count = 10000;
      final object = SceneObject(
        id: 'medium',
        name: 'Medium fill',
        mesh: MeshData('Facets', Float32List(count * 9), const [1, 1, 1]),
        paint: {'material': readFacetPaint('G' * count, count, 16)},
      );
      expect(object.paintJson['material'], isA<List>());
      expect(SceneObject.shouldCompactPaint(List.filled(74, object)), isFalse);
      final compact = SceneObject.shouldCompactPaint(List.filled(75, object));
      expect(compact, isTrue);
      expect(object.paintMetadata(compact: compact)['material'], 'G' * count);
    },
  );

  test(
    'region commit preserves geometry and supports eraser, undo and redo',
    () async {
      final c = StudioController();
      addTearDown(c.dispose);
      c.demo();
      final id = c.selectedId!;
      final mesh = c.renderedMesh;
      c.configurePaint(
        tool: 'seam',
        selection: PaintSelection.smartFill,
        value: 2,
      );
      Future<bool> tap() => c.paintRegion(
        id,
        2,
        'seam',
        c.paintValue,
        c.revision,
        c.paintConfiguration,
      );
      expect(await tap(), isTrue);
      expect(c.selection!.paint['seam'], {2: 2, 3: 2});
      expect(c.renderedMesh, same(mesh));
      final viewportPaint = c.viewportObjects.single['paint'] as Map;
      expect((viewportPaint['seam'] as Int32List).toSet(), {66, 98});
      expect(await tap(), isFalse);
      c.configurePaint(selection: PaintSelection.bucket, value: 0);
      expect(await tap(), isTrue);
      expect(c.selection!.paint['seam'], isEmpty);
      c.undo();
      expect(c.selection!.paint['seam'], {2: 2, 3: 2});
      c.redo();
      expect(c.selection!.paint['seam'], isEmpty);
    },
  );

  test(
    'bucket treats explicit base filament like adjacent unpainted facets',
    () async {
      final c = StudioController();
      addTearDown(c.dispose);
      c.baseProfile = {
        'filament_settings_id': ['Base', 'Accent'],
      };
      c.demo();
      final id = c.selectedId!;
      c.configurePaint(tool: 'material', value: 1);
      expect(c.paintFaces(id, [2], 'material', 1, c.revision), isTrue);
      c.configurePaint(selection: PaintSelection.bucket, value: 2);
      expect(
        await c.paintRegion(
          id,
          2,
          'material',
          2,
          c.revision,
          c.paintConfiguration,
        ),
        isTrue,
      );
      expect(c.selection!.paint['material']!.values, List.filled(12, 2));
    },
  );

  test('a change while the region is resolving invalidates it', () async {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.configurePaint(tool: 'support', selection: PaintSelection.smartFill);
    final id = c.selectedId!, configuration = c.paintConfiguration;
    final pending = c.paintRegion(
      id,
      2,
      'support',
      1,
      c.revision,
      configuration,
    );
    c.configurePaint(angle: 90);
    expect(await pending, isFalse);
    expect(
      await c.paintRegion(id, 2, 'support', 1, c.revision, configuration),
      isFalse,
    );
    expect(c.selection!.paint, isEmpty);
  });
}
