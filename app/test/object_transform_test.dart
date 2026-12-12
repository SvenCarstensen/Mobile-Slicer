import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/scene.dart';
import 'package:plate_studio/domain/object_transform.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  SceneObject part(List<double> rotation) {
    final points = Float32List.fromList(MeshData.demo().vertices);
    for (var i = 0; i < points.length; i++) {
      points[i] += [7.0, -3.0, 12.0][i % 3];
    }
    return SceneObject(
      id: 'part',
      name: 'Versetzt',
      mesh: MeshData('Versetzt', points, [30, 30, 30]),
      position: [70, 90, 8],
      rotation: rotation,
      scale: [-2, .7, 1.3],
      filament: 2,
      overrides: const {'wall_loops': '4'},
      layerRanges: const [
        [0, 5, .12],
      ],
    );
  }

  for (var axis = 0; axis < 3; axis++) {
    test(
      'world rotation $axis matches vertices, including gimbal lock and mirrors',
      () {
        for (final angles in [
          [23.0, 41.0, -17.0],
          [0.0, 90.0, 0.0],
          [0.0, -90.0, 0.0],
        ]) {
          final object = part(angles),
              pivot = object.transformPivot,
              before = object.transformed();
          final next = object.transformedBy(TransformTool.rotate, [
            for (var i = 0; i < 3; i++) i == axis ? 90 : 0,
          ]);
          final after = next.transformed();
          for (var i = 0; i < before.length; i += 3) {
            final v = [for (var k = 0; k < 3; k++) before[i + k] - pivot[k]];
            final rotated = switch (axis) {
              0 => [v[0], -v[2], v[1]],
              1 => [v[2], v[1], -v[0]],
              _ => [-v[1], v[0], v[2]],
            };
            for (var k = 0; k < 3; k++) {
              expect(after[i + k], closeTo(rotated[k] + pivot[k], .0001));
            }
          }
          expect(next.mesh, same(object.mesh));
          expect(next.scale, object.scale);
          expect(next.filament, 2);
          expect(next.overrides, same(object.overrides));
          expect(next.layerRanges, same(object.layerRanges));
          for (var k = 0; k < 3; k++) {
            expect(next.transformPivot[k], closeTo(pivot[k], .000001));
          }
        }
      },
    );
  }
  test('local and proportional scales keep the pivot and editable mesh', () {
    final object = part([0, 0, 90]),
        pivot = object.transformPivot,
        before = object.transformed();
    final local = object.transformedBy(TransformTool.scale, [2, 1, 1]),
        vertices = local.transformed();
    expect(local.scale, [-4, .7, 1.3]);
    expect(local.rotation, object.rotation);
    for (var i = 0; i < before.length; i += 3) {
      expect(vertices[i], closeTo(before[i], .0001));
      expect(
        vertices[i + 1],
        closeTo(pivot[1] + (before[i + 1] - pivot[1]) * 2, .0001),
      );
      expect(vertices[i + 2], closeTo(before[i + 2], .0001));
    }
    final uniform = object.transformedBy(TransformTool.scale, [2, 2, 2]);
    final scaled = uniform.transformed();
    for (var i = 0; i < before.length; i++) {
      expect(
        scaled[i],
        closeTo(pivot[i % 3] + (before[i] - pivot[i % 3]) * 2, .0001),
      );
    }
    expect(uniform.mesh, same(object.mesh));
  });
  test('XYZ translation preserves height changes, rotations and metadata', () {
    final object = part([10, 20, 30]);
    final next = object.transformedBy(TransformTool.move, [12, -5, 9]);
    expect(next.position, [82, 85, 17]);
    expect(next.rotation, object.rotation);
    expect(next.scale, object.scale);
    expect(next.mesh, same(object.mesh));
  });
  test(
    'one gesture commits one undo, invalidates slicing and rejects stale edits',
    () {
      final c = StudioController();
      addTearDown(c.dispose);
      c.demo();
      c.setSetting('wall_loops', '4', perObject: true);
      final original = c.selection!, revision = c.revision;
      c.output = 'previous.gcode';
      expect(
        c.transformObject(original.id, TransformTool.rotate, [
          0,
          45,
          0,
        ], revision),
        isTrue,
      );
      final changed = c.selection!;
      expect(c.output, isNull);
      expect(c.revision, revision + 1);
      expect(changed.overrides, original.overrides);
      expect(c.viewportObjects.single['rotation'], changed.rotation);
      final pivot = changed.transformPivot;
      expect(c.viewportObjects.single['pivot'], [
        pivot[0] - 128,
        pivot[1] - 128,
        pivot[2],
      ]);
      c.undo();
      expect(c.selection, same(original));
      c.redo();
      expect(c.selection, same(changed));
      expect(
        c.transformObject(original.id, TransformTool.move, [
          10,
          0,
          0,
        ], revision),
        isFalse,
      );
      final current = c.revision;
      for (final delta in [
        [0.0, 1.0, 1.0],
        [double.nan, 1.0, 1.0],
        [101.0, 1.0, 1.0],
        [1.0, 1.0, 1.0],
      ]) {
        expect(
          c.transformObject(original.id, TransformTool.scale, delta, current),
          isFalse,
        );
      }
      expect(c.revision, current);
      c.busy = true;
      expect(
        c.transformObject(original.id, TransformTool.move, [10, 0, 0], current),
        isFalse,
      );
      c.busy = false;
      c.duplicate();
      c.selectAllOnPlate();
      expect(
        c.transformObject(original.id, TransformTool.move, [
          10,
          0,
          0,
        ], c.revision),
        isFalse,
      );
      c.newProject();
      expect(
        c.transformObject(original.id, TransformTool.move, [10, 0, 0], current),
        isFalse,
      );
    },
  );
  for (final (tool, delta) in [
    (TransformTool.move, [7.0, -11.0, 13.0]),
    (TransformTool.rotate, [90.0, 0.0, 0.0]),
    (TransformTool.rotate, [0.0, 90.0, 0.0]),
    (TransformTool.rotate, [0.0, 0.0, 90.0]),
    (TransformTool.scale, [1.7, 1.7, 1.7]),
    (TransformTool.scale, [1.7, .8, 1.1]),
  ]) {
    test('group $tool $delta matches one world transform for every vertex', () {
      final before = [
        part([23, 41, -17]),
        part([0, 90, 0]).copyWith(id: 'second', position: [150, 100, 19]),
        part([0, 0, 0]).copyWith(id: 'third', position: [110, 150, 25]),
      ];
      final bounds = before.map((o) => o.bounds).toList();
      final pivot = [
        for (var k = 0; k < 3; k++)
          (bounds.map((b) => b[k]).reduce((a, b) => a < b ? a : b) +
                  bounds.map((b) => b[k + 3]).reduce((a, b) => a > b ? a : b)) /
              2,
      ];
      final after = transformObjects(before, tool, delta);
      for (var j = 0; j < before.length; j++) {
        final a = before[j].transformed(), b = after[j].transformed();
        for (var i = 0; i < a.length; i += 3) {
          final v = [for (var k = 0; k < 3; k++) a[i + k] - pivot[k]];
          final expected = tool == TransformTool.rotate
              ? delta[0] == 90
                    ? [v[0], -v[2], v[1]]
                    : delta[1] == 90
                    ? [v[2], v[1], -v[0]]
                    : [-v[1], v[0], v[2]]
              : [
                  for (var k = 0; k < 3; k++)
                    tool == TransformTool.move
                        ? v[k] + delta[k]
                        : v[k] * delta[k],
                ];
          for (var k = 0; k < 3; k++) {
            expect(b[i + k], closeTo(pivot[k] + expected[k], .0001));
          }
        }
        expect(after[j].id, before[j].id);
        expect(after[j].filament, before[j].filament);
        expect(after[j].overrides, same(before[j].overrides));
        expect(after[j].layerRanges, same(before[j].layerRanges));
        if (tool != TransformTool.scale || delta[0] == delta[1] || j > 0) {
          expect(after[j].mesh, same(before[j].mesh));
        }
      }
    });
  }
  test('group commits atomically, retains selection, undo and hidden parts', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.editObject(position: [65, 75, 4], rotation: [20, 35, 40]);
    c.duplicate();
    c.editObject(position: [145, 130, 9], printable: false);
    c.addPlate();
    c.demo();
    final otherPlate = c.objects.last;
    c.selectPlate(0);
    c.selectAllOnPlate();
    final before = List<SceneObject>.of(c.objects),
        ids = c.selectedIds,
        revision = c.revision;
    c.output = 'previous.gcode';
    expect(
      c.transformSelection(ids, TransformTool.scale, [1.5, .8, 1.2], revision),
      isTrue,
    );
    final after = List<SceneObject>.of(c.objects);
    expect(c.output, isNull);
    expect(c.revision, revision + 1);
    expect(c.selectedIds, ids);
    expect(c.objects.last, same(otherPlate));
    expect(c.objects[1].printable, isFalse);
    expect(c.viewportObjects.length, 3);
    expect(c.viewportObjects.where((o) => o['plate'] == 0).length, 2);
    expect(c.viewportObjects[2]['plate'], 1);
    expect(c.viewportObjects[1]['count'], 0);
    expect(c.viewportObjects[1]['bounds'], hasLength(6));
    c.undo();
    expect(c.objects, before);
    expect(c.selectedIds, ids);
    c.redo();
    expect(c.objects, after);
    expect(c.selectedIds, ids);
    final current = c.revision;
    c.select(ids.first); // selection changes without a new scene revision
    expect(
      c.transformSelection(ids, TransformTool.move, [10, 0, 0], current),
      isFalse,
    );
    c.selectAllOnPlate();
    expect(
      c.transformSelection(ids, TransformTool.move, [10, 0, 0], revision),
      isFalse,
    );
    c.busy = true;
    expect(
      c.transformSelection(ids, TransformTool.move, [10, 0, 0], current),
      isFalse,
    );
    c.busy = false;
    expect(
      c.transformSelection(ids, TransformTool.scale, [
        double.nan,
        1,
        1,
      ], current),
      isFalse,
    );
    expect(
      c.transformSelection(ids, TransformTool.move, [0, 0, 0], current),
      isFalse,
    );
    // One invalid member must not leave the other partially modified or add undo.
    c.objects[1] = c.objects[1].copyWith(scale: [999, 999, 999]);
    final invalid = List<SceneObject>.of(c.objects);
    expect(
      c.transformSelection(ids, TransformTool.scale, [2, 2, 2], current),
      isFalse,
    );
    expect(c.objects, invalid);
    expect(c.revision, current);
    c.undo();
    expect(c.objects, before);
  });
}
