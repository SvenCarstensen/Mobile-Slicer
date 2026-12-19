import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/scene.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  test('combined mesh views preserve mirrored faces and exact bounds', () {
    final object = SceneObject(
      id: 'm',
      name: 'dense',
      mesh: MeshData.demo(),
      scale: [-1, 0.4, 1.7],
      position: [1, 2, 3],
      rotation: [37, 10, 42],
    );
    final source = object.mesh.vertices;
    final destination = Float32List(source.length + 2);
    final view = Float32List.sublistView(
      destination,
      1,
      destination.length - 1,
    );
    object.transformInto(view);
    expect(view, orderedEquals(object.transformed()));
    expect([destination.first, destination.last], [0.0, 0.0]);
    final bounds = object.bounds;
    for (var axis = 0; axis < 3; axis++) {
      final values = [for (var i = axis; i < view.length; i += 3) view[i]]
        ..sort();
      expect(bounds[axis], values.first);
      expect(bounds[axis + 3], values.last);
    }
    expect(() => object.transformInto(source), throwsArgumentError);
    expect(() => object.transformInto(destination), throwsArgumentError);
  });
  test('orientation preserves mesh, scale, metadata and footprint centre', () {
    final object = SceneObject(
      id: 'part',
      name: 'Lid',
      mesh: MeshData.demo(),
      position: [70, 90, 12],
      rotation: [25, 30, 45],
      scale: [-2, 1, .25],
      filament: 2,
      overrides: {'wall_loops': '4'},
      layerRanges: [
        [0, 5, .12],
      ],
    );
    final before = object.bounds;
    final result = object.oriented([0, 0, 90]);
    final after = result.bounds;
    expect(result.mesh, same(object.mesh));
    expect(result.scale, object.scale);
    expect(result.id, object.id);
    expect(result.filament, 2);
    expect(result.overrides, object.overrides);
    expect(result.layerRanges, object.layerRanges);
    expect(after[2], closeTo(0, .001));
    expect(after[5], closeTo(7.5, .001));
    expect(after[0] + after[3], closeTo(before[0] + before[3], .001));
    expect(after[1] + after[4], closeTo(before[1] + before[4], .001));
    expect(() => object.oriented([0, double.nan, 0]), throwsFormatException);
  });
  test('XYZ transform, grounding and mirror preserve physical geometry', () {
    final o = SceneObject(
      id: 'a',
      name: 'cube',
      mesh: MeshData.demo(),
      position: [100, 120, 7],
      rotation: [90, 0, 0],
      scale: [2, 1, 1],
    ).grounded();
    final b = o.bounds;
    expect(b[2], closeTo(0, .001));
    expect(b[3] - b[0], closeTo(60, .001));
    expect(b[5] - b[2], closeTo(30, .001));
    double volume(SceneObject object) {
      final v = object.transformed();
      double sum = 0;
      for (var i = 0; i < v.length; i += 9) {
        sum +=
            v[i] * (v[i + 4] * v[i + 8] - v[i + 5] * v[i + 7]) +
            v[i + 1] * (v[i + 5] * v[i + 6] - v[i + 3] * v[i + 8]) +
            v[i + 2] * (v[i + 3] * v[i + 7] - v[i + 4] * v[i + 6]);
      }
      return sum / 6;
    }

    expect(volume(o.copyWith(scale: [-2, 1, 1])), closeTo(volume(o), .01));
  });
  test('undo and redo restore plates, selection and object settings', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.editObject(name: 'Part A', position: [50, 60, 0]);
    c.setSetting('wall_loops', '4', perObject: true);
    final id = c.selectedId;
    c.duplicate();
    expect(c.objects.length, 2);
    c.undo();
    expect(c.objects.length, 1);
    expect(c.selectedId, id);
    c.redo();
    expect(c.objects.length, 2);
    c.addPlate();
    c.demo();
    expect(c.objects.last.plate, 1);
    c.removePlate();
    expect(c.plates.length, 1);
    c.undo();
    expect(c.plates.length, 2);
    expect(c.objects.last.plate, 1);
    expect(c.objects.first.overrides['wall_loops'], '4');
  });
  test('arrangement fits objects and restores scene when too large', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.duplicate();
    c.arrange();
    expect(c.placementErrors, isEmpty);
    final a = c.objects[0].bounds, b = c.objects[1].bounds;
    expect(a[3], lessThan(b[0]));
    c.editObject(scale: [20, 1, 1]);
    final positions = c.objects.map((o) => o.position).toList();
    c.arrange();
    expect(c.error, isNotNull);
    expect(c.objects.map((o) => o.position).toList(), positions);
  });
  test('viewport move changes only the hit object XY and is one undo step', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.editObject(position: [50, 60, 7], rotation: [0, 0, 30]);
    final original = c.selection!;
    c.duplicate();
    final other = c.selection!;
    c.select(original.id);
    final revision = c.revision;
    c.output = 'previous.gcode';
    c.printPackage = 'previous.gcode.3mf';

    expect(c.moveObjectOnPlate(original.id, 12.5, -8, revision), isTrue);
    expect(c.selection!.position, [62.5, 52, 7]);
    expect(c.selection!.rotation, original.rotation);
    expect(c.objects.last, same(other));
    expect(c.output, isNull);
    expect(c.printPackage, isNull);
    expect(c.revision, revision + 1);
    final vertex = c.renderedMesh!.vertices[0];
    c.undo();
    expect(c.selection!.position, original.position);
    expect(c.objects.length, 2);
    expect(vertex - c.renderedMesh!.vertices[0], closeTo(12.5, .001));
    c.redo();
    expect(c.selection!.position, [62.5, 52, 7]);
  });
  test('ignored viewport moves preserve the scene and redo history', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    final id = c.selectedId!;
    c.editObject(position: [10, 20, 0]);
    c.undo();
    final revision = c.revision;
    final position = c.selection!.position;
    expect(c.moveObjectOnPlate(id, 0, 0, revision), isFalse);
    expect(c.moveObjectOnPlate(id, double.nan, 4, revision), isFalse);
    expect(c.moveObjectOnPlate(id, 4, double.infinity, revision), isFalse);
    expect(c.moveObjectOnPlate('missing', 4, 5, revision), isFalse);
    expect(c.moveObjectOnPlate(id, 4, 5, revision - 1), isFalse);
    c.busy = true;
    expect(c.moveObjectOnPlate(id, 4, 5, revision), isFalse);
    c.busy = false;
    expect(c.selection!.position, position);
    expect(c.revision, revision);
    expect(c.canRedo, isTrue);
    c.addPlate();
    expect(c.moveObjectOnPlate(id, 4, 5, c.revision), isFalse);
    c.selectPlate(0);
    c.editObject(printable: false);
    expect(c.moveObjectOnPlate(id, 4, 5, c.revision), isFalse);
    c.newProject();
    expect(c.moveObjectOnPlate(id, 4, 5, revision), isFalse);
  });
  test('select all moves and deletes the current plate group with undo', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    c.duplicate();
    final positions = c.objects.map((o) => o.position).toList();
    c.addPlate();
    c.demo();
    final otherPlate = c.objects.last;
    c.selectPlate(0);
    c.selectAllOnPlate();
    expect(c.selectedIds.length, 2);
    expect(
      c.selection,
      isNull,
    ); // single-object tools cannot alter only one member
    c.selectForDrag(c.objects[1].id);
    expect(c.selectedIds.length, 2);
    expect(c.moveObjectOnPlate(c.objects[1].id, 15, -5, c.revision), isTrue);
    for (var i = 0; i < 2; i++) {
      expect(c.objects[i].position, [
        positions[i][0] + 15,
        positions[i][1] - 5,
        positions[i][2],
      ]);
    }
    expect(c.objects.last, same(otherPlate));
    c.undo();
    expect(c.objects.take(2).map((o) => o.position).toList(), positions);
    expect(c.selectedIds.length, 2);
    c.remove();
    expect(c.objects, [otherPlate]);
    c.undo();
    expect(c.objects.length, 3);
    c.clearPlate();
    expect(c.objects, [otherPlate]);
    c.undo();
    expect(c.plateObjects.length, 2);
  });
  test('plate names, order and arrangement locks follow undo and deletion', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    final first = c.objects.first.id;
    c.configurePlate(name: 'Lid', locked: true);
    final revision = c.revision;
    c.arrange();
    expect(c.revision, revision);
    c.addPlate();
    c.configurePlate(name: 'Housing');
    c.demo();
    final second = c.objects.last.id;
    c.movePlate(0);
    expect(c.plates, ['Housing', 'Lid']);
    expect(c.activePlate, 0);
    expect(c.lockedPlates, {1});
    expect(c.objects.firstWhere((o) => o.id == first).plate, 1);
    expect(c.objects.firstWhere((o) => o.id == second).plate, 0);
    c.undo();
    expect(c.plates, ['Lid', 'Housing']);
    expect(c.lockedPlates, {0});
    c.selectPlate(0);
    c.removePlate();
    expect(c.plates, ['Housing']);
    expect(c.lockedPlates, isEmpty);
    c.undo();
    expect(c.lockedPlates, {0});
    c.newProject();
    expect(c.lockedPlates, isEmpty);
    expect(c.selectedIds, isEmpty);
  });
}
