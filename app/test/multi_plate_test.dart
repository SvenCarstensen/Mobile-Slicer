import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/plate_layout.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/platform/model_viewport.dart';

void main() {
  test('PlateLayout assigns fixed centered table positions and resolves adjacent plates', () {
    final step = PlateLayout.stepX(256);
    expect(PlateLayout.plateOffset(0, 1, 256, 256), [0.0, 0.0]);
    expect(PlateLayout.plateOffset(0, 2, 256, 256), [-step / 2, 0.0]);
    expect(PlateLayout.plateOffset(1, 2, 256, 256), [step / 2, 0.0]);
    expect(PlateLayout.relativeOffset(0, 0, 1, 256, 256), [0.0, 0.0]);
    expect(PlateLayout.relativeOffset(0, 0, 2, 256, 256), [0.0, 0.0]);
    expect(
      PlateLayout.relativeOffset(1, 0, 2, 256, 256),
      [step, 0.0],
    );
    expect(
      PlateLayout.relativeOffset(0, 1, 2, 256, 256),
      [-step, 0.0],
    );
    // 4th plate wraps to the second row (3 columns per row).
    final row2 = PlateLayout.relativeOffset(3, 0, 4, 256, 256);
    expect(row2[0], 0.0);
    expect(row2[1], closeTo(-step, 0.001));

    // Drop target resolution from active plate 0 onto plate 1.
    expect(PlateLayout.plateAt(128, 128, 0, 2, 256, 256), 0);
    expect(PlateLayout.plateAt(128 + step, 128, 0, 2, 256, 256), 1);
    expect(PlateLayout.plateAt(256 + 10, 128, 0, 2, 256, 256), isNull);
  });

  test('StudioController renders objects across all plates, supports drag-drop to adjacent plate, and removes any plate with undo', () {
    final c = StudioController();
    addTearDown(c.dispose);
    c.demo();
    final firstId = c.objects.single.id;
    final startPos = List<double>.from(c.objects.single.position);

    c.addPlate();
    expect(c.plates, ['Plate 1', 'Plate 2']);
    expect(c.activePlate, 1);
    c.demo();
    final secondId = c.objects.last.id;

    // Both plates' objects are included in the 3D scene with plate metadata.
    expect(c.viewportObjects.length, 2);
    expect(
      c.viewportObjects.map((o) => o['plate']),
      containsAll([0, 1]),
    );

    // Select plate 0 by clicking its object — rendered coordinates & revision stay completely stable (no jumping).
    final beforePivots = c.viewportObjects.map((o) => o['pivot']).toList();
    final revBeforeSwitch = c.revision;
    c.selectPlate(0, objectId: firstId);
    expect(c.activePlate, 0);
    expect(c.selectedId, firstId);
    expect(c.revision, revBeforeSwitch);
    expect(c.viewportObjects.map((o) => o['pivot']).toList(), beforePivots);

    // Dragging the object over onto Plate 2 transfers it to Plate 2.
    final step = PlateLayout.stepX(c.printer.bed);
    final moved = c.moveObjectOnPlate(firstId, step + 10, -5, c.revision);
    expect(moved, isTrue);
    expect(c.activePlate, 1);
    final transferred = c.objects.firstWhere((o) => o.id == firstId);
    expect(transferred.plate, 1);
    expect(transferred.position[0], closeTo(startPos[0] + 10, 0.01));
    expect(transferred.position[1], closeTo(startPos[1] - 5, 0.01));

    // Remove inactive Plate 1 directly by index and verify objects & slices shift cleanly.
    c.plateSlices[1] = const PlateSlice('p2.gcode', null, 'p2.json', 42);
    c.removePlateAt(0);
    expect(c.plates, ['Plate 2']);
    expect(c.activePlate, 0);
    expect(c.plateSlices[0]?.gcode, 'p2.gcode');
    expect(c.plateSlices.containsKey(1), isFalse);
    expect(c.objects.map((o) => o.id), containsAll([firstId, secondId]));
    expect(c.objects.every((o) => o.plate == 0), isTrue);

    // Undo restores both plates.
    c.undo();
    expect(c.plates, ['Plate 1', 'Plate 2']);
    expect(c.activePlate, 1);

    // Move a single object back to Plate 1 via moveObjectToPlate.
    c.moveObjectToPlate(secondId, 0);
    expect(c.activePlate, 0);
    expect(c.objects.firstWhere((o) => o.id == secondId).plate, 0);
  });

  testWidgets('Prepare and Preview tabs let users add, switch, move between, and delete build plates', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);

    final c = StudioController();
    c.demo();

    await tester.pumpWidget(PlateStudioApp(controller: c));
    await tester.pumpAndSettle();

    // Add a second plate directly from the desktop Prepare toolbar icon.
    expect(find.text('Add plate'), findsNothing);
    await tester.tap(find.byTooltip('Add plate'));
    await tester.pumpAndSettle();
    expect(c.plates, ['Plate 1', 'Plate 2']);
    expect(c.activePlate, 1);

    // Switch back to Plate 1 via viewport tap and move the cube to Plate 2 via the object list button.
    tester.widget<ModelViewport>(find.byType(ModelViewport)).onSelectPlate!(0, null);
    await tester.pumpAndSettle();
    expect(c.activePlate, 0);

    await tester.tap(find.byTooltip('Move to another plate'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Plate 2')));
    await tester.pumpAndSettle();
    expect(c.activePlate, 1);
    expect(c.plateObjects.length, 1);

    // Preview tab stays uncluttered without floating plate chips.
    c.setTab(1);
    await tester.pumpAndSettle();
    expect(find.text('Add plate'), findsNothing);
    expect(find.text('Plate 2 is not sliced yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in-plane rotated 3D plate icons follow each build plate and handle taps accurately', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);

    final c = StudioController();
    c.demo();
    c.addPlate();
    c.demo();
    c.selectPlate(0);

    await tester.pumpWidget(PlateStudioApp(controller: c));
    await tester.pumpAndSettle();

    // Tilted/rotated planar homography mapping 40x248 local strip onto the build plate plane.
    Matrix4 planeMatrix(double ox, double oy) => Matrix4(
      0.85, 0.25, 0, 0,
      -0.35, 0.78, 0, 0,
      0, 0, 1, 0,
      ox, oy, 0, 1,
    );
    final m0 = planeMatrix(460, 220);
    final m1 = planeMatrix(700, 220);
    List<Offset> corners(Matrix4 m) => [
      MatrixUtils.transformPoint(m, Offset.zero),
      MatrixUtils.transformPoint(m, const Offset(40, 0)),
      MatrixUtils.transformPoint(m, const Offset(40, 248)),
      MatrixUtils.transformPoint(m, const Offset(0, 248)),
    ];

    final viewport = tester.widget<ModelViewport>(find.byType(ModelViewport));
    viewport.onPlateControls!([
      PlateControlLayout(
        plate: 1,
        active: false,
        matrix: m1.storage.toList(),
        corners: corners(m1),
        anchor: MatrixUtils.transformPoint(m1, const Offset(20, 124)),
        minIconAxis: 30,
      ),
      PlateControlLayout(
        plate: 0,
        active: true,
        matrix: m0.storage.toList(),
        corners: corners(m0),
        anchor: MatrixUtils.transformPoint(m0, const Offset(20, 124)),
        minIconAxis: 30,
      ),
    ]);
    await tester.pumpAndSettle();

    // Active Plate 1 lock icon center matches the tilted planar matrix projection.
    final viewportBox = tester.getRect(find.byType(ModelViewport));
    final lock0Center = tester.getCenter(find.byKey(const ValueKey('plate-0-icon-unlocked')));
    final expectedLock0 = MatrixUtils.transformPoint(m0, const Offset(20, 3 * 52 + 20));
    expect(lock0Center.dx - viewportBox.left, closeTo(expectedLock0.dx, 1.0));
    expect(lock0Center.dy - viewportBox.top, closeTo(expectedLock0.dy, 1.0));

    // Tapping Lock on the tilted inactive Plate 2 locks Plate 2 directly without switching activePlate.
    await tester.tap(find.byKey(const ValueKey('plate-1-icon-unlocked')));
    await tester.pumpAndSettle();
    expect(c.activePlate, 0);
    expect(c.lockedPlates, {1});

    // Tapping Remove on the tilted inactive Plate 2 removes Plate 2 directly.
    await tester.tap(find.byKey(const ValueKey('plate-1-icon-close')));
    await tester.pumpAndSettle();
    expect(c.plates, ['Plate 1']);

    // Even at a shallow grazing camera angle (small minIconAxis), plate icons
    // remain projected strictly on the print-bed plane rather than popping upright.
    final shallow = Matrix4(
      0.75, 0.08, 0, 0,
      -0.06, 0.12, 0, 0,
      0, 0, 1, 0,
      460, 260, 0, 1,
    );
    viewport.onPlateControls!([
      PlateControlLayout(
        plate: 0,
        active: true,
        matrix: shallow.storage.toList(),
        corners: corners(shallow),
        anchor: MatrixUtils.transformPoint(shallow, const Offset(20, 124)),
        minIconAxis: 3.0,
      ),
    ]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('plate-0-plane-controls')), findsOneWidget);

    // Native 3D in-scene plate action callbacks lock/unlock and remove plates directly.
    c.addPlate();
    await tester.pumpAndSettle();
    final vp2 = tester.widget<ModelViewport>(find.byType(ModelViewport));
    expect(vp2.plateStates.length, 2);
    expect(vp2.plateStates[1]['canRemove'], isTrue);
    vp2.onPlateAction!(1, 'lock');
    await tester.pumpAndSettle();
    expect(c.lockedPlates, {1});
    expect(
      tester.widget<ModelViewport>(find.byType(ModelViewport)).plateStates[1]['locked'],
      isTrue,
    );
    vp2.onPlateAction!(1, 'remove');
    await tester.pumpAndSettle();
    expect(c.plates, ['Plate 1']);
    expect(tester.takeException(), isNull);
  });
}
