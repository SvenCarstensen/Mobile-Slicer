import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';

void main() {
  Future<StudioController> boot(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final c = StudioController()..demo(); // 30mm cube at bed center
    await tester.pumpWidget(
      PlateStudioApp(controller: c, showFirstRunWizard: false),
    );
    await tester.pumpAndSettle();
    return c;
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Selection tools'));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String label) async {
    await openMenu(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('copy/paste/cut change plate population and paste enablement', (
    tester,
  ) async {
    final c = await boot(tester);
    final n = c.plateObjects.length;
    await pick(tester, 'Copy');
    expect(c.plateObjects.length, n); // copy alone adds nothing
    await pick(tester, 'Paste');
    expect(c.plateObjects.length, n + 1);
    await pick(tester, 'Cut');
    expect(c.plateObjects.length, n); // pasted clone removed by cut
    await pick(tester, 'Paste');
    expect(c.plateObjects.length, n + 1);
  });

  testWidgets('select all / clear selection scope selection', (tester) async {
    final c = await boot(tester);
    c.duplicate();
    // Duplicate leaves only one selected.
    expect(c.selectedIds.length, 1);
    await pick(tester, 'Select all');
    expect(c.selectedIds.length, c.plateObjects.length);
    await pick(tester, 'Clear selection');
    expect(c.selectedIds, isEmpty);
  });

  testWidgets('mm→inch round trip scales selection', (tester) async {
    final c = await boot(tester);
    final s0 = c.selection!.scale[0];
    await pick(tester, 'Millimeters → Inches');
    expect(c.selection!.scale[0], closeTo(s0 / 25.4, 1e-9));
    await pick(tester, 'Inches → Millimeters');
    expect(c.selection!.scale[0], closeTo(s0, 1e-9));
  });

  testWidgets('align minimum edge moves centers; cancel is inert', (
    tester,
  ) async {
    final c = await boot(tester);
    c.editObject(position: [60, 60, 0]);
    c.duplicate();
    c.editObject(position: [105, 50, 0]);
    c.selectAllOnPlate();
    List<double> positions() =>
        c.selectedObjects.map((o) => o.position[0]).toList();
    final before = positions();
    expect(before, [60, 105]);
    await pick(tester, 'Align and distribute …');
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(positions(), before);
    await pick(tester, 'Align and distribute …');
    expect(find.text('Align 2 objects'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(positions(), [60, 60]);
  });

  testWidgets('center on plate then move to another plate', (tester) async {
    final c = await boot(tester);
    c.editObject(position: [0, 0, 0]); // force off-bed-center start
    await pick(tester, 'Center on plate');
    final pos = c.selection!.position;
    expect(pos[0], closeTo(c.printer.bed / 2, 1e-6));
    expect(pos[1], closeTo(c.printer.depth / 2, 1e-6));
    c.duplicate();
    c.addPlate(); // addPlate switches active plate to the new empty one
    c.selectPlate(0);
    c.selectAllOnPlate();
    final moved = c.selectedIds;
    await pick(tester, 'Move to another plate …');
    expect(find.text('Target plate'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(SimpleDialogOption),
        matching: find.text(c.plates[1]),
      ),
    );
    await tester.pumpAndSettle();
    c.selectPlate(1);
    expect(c.plateObjects.map((o) => o.id).toSet(), moved);
    c.selectPlate(0);
    expect(c.plateObjects, isEmpty);
  });

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target);
    await t.pumpAndSettle();
  }

  Finder dialogFields() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  for (final (tool, value, expected) in [
    ('Move', '75,5', 75.5),
    ('Rotate', '-45', -45.0),
    ('Scale', '125', 1.25),
  ]) {
    testWidgets('$tool input validates numbers before modifying the object', (
      t,
    ) async {
      final c = await boot(t);
      final revision = c.revision;
      await tap(t, find.byTooltip(tool));
      await tap(t, find.byTooltip('Enter transform values'));
      await t.enterText(dialogFields().first, tool == 'Scale' ? '0' : 'NaN');
      await tap(t, find.text('Apply'));
      expect(find.text('Enter valid values.'), findsOneWidget);
      expect(c.revision, revision);
      await t.enterText(dialogFields().first, value);
      await tap(t, find.text('Apply'));
      final o = c.selection!;
      final values = switch (tool) {
        'Move' => o.position,
        'Rotate' => o.rotation,
        _ => o.scale,
      };
      expect(values.first, closeTo(expected, 1e-6));
    });
  }

  testWidgets(
    'a group move applies one relative offset and undo restores both objects',
    (t) async {
      final c = await boot(t);
      c.duplicate();
      c.selectAllOnPlate();
      final before = c.objects.map((o) => o.position.first).toList();
      await t.pumpAndSettle();
      await tap(t, find.byTooltip('Move'));
      await tap(t, find.byTooltip('Enter transform values'));
      await t.enterText(dialogFields().first, '-5');
      await tap(t, find.text('Apply'));
      expect(c.objects.map((o) => o.position.first), before.map((x) => x - 5));
      c.undo();
      expect(c.objects.map((o) => o.position.first), before);
    },
  );

  testWidgets('a changed selection invalidates an open transform dialog', (
    t,
  ) async {
    final c = await boot(t);
    c.duplicate();
    final before = c.objects.map((o) => o.position.first).toList();
    await tap(t, find.byTooltip('Move'));
    await tap(t, find.byTooltip('Enter transform values'));
    await t.enterText(dialogFields().first, '48');
    c.select(c.objects.first.id);
    await tap(t, find.text('Apply'));
    expect(c.objects.map((o) => o.position.first), before);
  });

  testWidgets(
    'manual height ranges reject overlap, accept decimals and reset in adaptive mode',
    (t) async {
      final c = await boot(t);
      await tap(t, find.byTooltip('Variable layer height'));
      await tap(t, find.text('Manual height ranges …'));
      await t.enterText(dialogFields(), '0;8;0.2\n7;12;0.15');
      await tap(t, find.text('Apply'));
      expect(
        find.text('Enter ascending ranges and valid layer heights.'),
        findsOneWidget,
      );
      expect(c.selection!.layerRanges, isEmpty);
      await t.enterText(dialogFields(), '0;8;0,2\n8;12;0.15');
      await tap(t, find.text('Apply'));
      expect(c.selection!.layerRanges, [
        [0, 8, 0.2],
        [8, 12, 0.15],
      ]);
      await tap(t, find.byTooltip('Variable layer height'));
      await tap(t, find.text('Adaptive layer height …'));
      await tap(t, find.text('Reset'));
      expect(c.selection!.layerRanges, isEmpty);
    },
  );

  testWidgets(
    'project list edits the chosen object name and preserves it on cancel',
    (t) async {
      final c = await boot(t);
      await tap(t, find.text('Project'));
      await tap(t, find.text(c.selection!.name).last);
      await t.enterText(dialogFields(), 'Cube A');
      await tap(t, find.text('Apply'));
      expect(c.selection!.name, 'Cube A');
      await tap(t, find.text('Cube A').last);
      await t.enterText(dialogFields(), 'discard');
      await tap(t, find.text('Cancel'));
      expect(c.selection!.name, 'Cube A');
    },
  );

  testWidgets(
    'text shape rejects invalid sizes and cancel leaves geometry unchanged',
    (t) async {
      final c = await boot(t);
      final before = c.revision;
      await tap(t, find.byTooltip('Text shape'));
      await t.enterText(dialogFields().at(1), 'invalid');
      await tap(t, find.text('Apply'));
      expect(find.text('Enter valid numbers.'), findsOneWidget);
      await tap(t, find.text('Cancel'));
      expect(c.revision, before);
      expect(c.objects, hasLength(1));
    },
  );

  testWidgets(
    'surface settings validate displacement and stay scoped to the selected part',
    (t) async {
      final c = await boot(t);
      await tap(t, find.byTooltip('Texture displacement'));
      await tap(t, find.text('None').last);
      await tap(t, find.text('Contour (outer wall)').last);
      await t.enterText(dialogFields().first, '-1');
      await tap(t, find.text('Apply'));
      expect(
        find.text('Enter valid positive millimetre values.'),
        findsOneWidget,
      );
      await t.enterText(dialogFields().first, '0,45');
      await tap(t, find.text('Apply'));
      await t.pump(const Duration(milliseconds: 300));
      expect(c.selection!.overrides['fuzzy_skin'], 'external');
      expect(c.selection!.overrides['fuzzy_skin_thickness'], '0.45');
      expect(c.overrides.containsKey('fuzzy_skin'), isFalse);
    },
  );
}
