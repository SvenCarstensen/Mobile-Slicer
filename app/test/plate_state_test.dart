import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  late StudioController c;

  setUp(() {
    c = StudioController()
      ..demo()
      ..duplicate();
    final parent = c.objects.first;
    c.objects = [
      parent,
      c.objects.last.copyWith(parentId: parent.id, volumeType: 'modifier'),
    ];
    c.selectedId = parent.id;
  });
  tearDown(() => c.dispose());

  group('parent/child selection and move to another plate', () {
    test('moving children without parent is rejected', () {
      c.addPlate();
      c.selectPlate(0);
      c.selectedId = c.objects[1].id;
      c.moveSelectionToPlate(1);
      expect(c.error, 'Include the parent object in the selection.');
      expect(c.objects.every((o) => o.plate == 0), isTrue);
    });

    test('moving parent together with child keeps both on new plate', () {
      c.addPlate();
      c.selectPlate(0);
      c.selectedId = c.objects[0].id; // parent selected; child follows
      expect(c.selectedIds, contains(c.objects[1].id));
      c.moveSelectionToPlate(1);
      expect(c.objects.every((o) => o.plate == 1), isTrue);
      expect(c.selectedId, isNull, reason: 'move clears selection');
      expect(c.error, isNull);
    });

    test('selectedIds includes children of selected parents only', () {
      c.selectedId = c.objects[0].id;
      expect(c.selectedIds.length, 2);
      c.selectedId = c.objects[1].id;
      expect(c.selectedIds, {c.objects[1].id});
    });
  });

  group('plate locks configure and survive reindexing', () {
    test('locking then deleting an earlier plate shifts the lock index', () {
      c.addPlate(); // plate 1 becomes active
      c.addPlate(); // plate 2 becomes active
      c.configurePlate(locked: true); // lock active plate (2)
      expect(c.lockedPlates, {2});
      c.removePlateAt(0); // objects all on plate 0 are removed too
      expect(c.plates, hasLength(2));
      expect(c.lockedPlates, {1});
    });

    test('configurePlateAt validates label and skips no-op updates', () {
      final before = c.plates.toList();
      c.configurePlateAt(0, name: '');
      c.configurePlateAt(0, name: List.filled(81, 'a').join());
      expect(c.plates, before);
      c.configurePlateAt(0, name: 'Job');
      expect(c.plates[0], 'Job');
      c.configurePlateAt(0, name: 'Job', locked: true);
      expect(c.lockedPlates, {0});
      c.configurePlateAt(0); // no change since both same: no checkpoint
      c.undo();
      expect(c.plates[0], 'Job');
      expect(c.lockedPlates, isEmpty);
      c.undo();
      expect(c.plates, before);
      c.redo();
      expect(c.plates[0], 'Job');
    });
  });

  group('removePlateAt reindexing and active plate handling', () {
    test('removing a middle plate remaps objects and locked plates', () {
      c.addPlate();
      c.addPlate();
      c.configurePlate(locked: true);
      c.selectPlate(0);
      c.moveSelectionToPlate(2);
      c.selectPlate(2);
      c.removePlateAt(1);
      expect(c.objects.map((o) => o.plate), [1, 1]);
      expect(c.activePlate, 1);
      expect(c.lockedPlates, {1});
    });

    test('removing the active plate clamps activePlate', () {
      c.addPlate();
      c.removePlate(); // active is plate 1
      expect(c.plates, ['Plate 1']);
      expect(c.activePlate, 0);
    });

    test('removing last remaining plate is refused', () {
      final before = c.revision;
      c.removePlateAt(0);
      expect(c.plates, ['Plate 1']);
      expect(c.objects, hasLength(2));
      expect(c.revision, before);
    });
  });

  group('plate ordering and lock remapping', () {
    test('moving a locked plate keeps the lock attached to the plate', () {
      c.addPlate();
      c.configurePlate(locked: true); // lock plate 1 (active)
      c.movePlate(0);
      expect(c.activePlate, 0);
      expect(c.lockedPlates, {0});
      expect(c.plates[0], 'Plate 2');
      c.undo();
      expect(c.lockedPlates, {1});
      expect(c.activePlate, 1);
      c.redo();
      expect(c.lockedPlates, {0});
    });
  });

  group('plate clearing', () {
    test('clearPlate removes only the active plate objects', () {
      c.addPlate();
      c.selectPlate(0);
      c.selectedId = c.objects[0].id;
      c.moveSelectionToPlate(1);
      c.selectPlate(1);
      c.selectPlate(0);
      c.demo();
      final retained = c.selection!.id;
      c.selectPlate(1);
      c.clearPlate(); // active plate 1
      expect(c.objects.single.id, retained);
      c.undo();
      expect(c.objects.where((o) => o.plate == 1), hasLength(2));
    });
  });
}
