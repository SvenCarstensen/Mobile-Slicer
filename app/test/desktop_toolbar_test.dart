import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';

void main() {
  testWidgets(
    'desktop Prepare toolbar exposes all 25 OrcaSlicer icons and desktop actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      final c = StudioController();
      c.demo();
      c.duplicate();

      await tester.pumpWidget(
        PlateStudioApp(controller: c, showFirstRunWizard: false),
      );
      await tester.pumpAndSettle();

      // Verify all 25 desktop OrcaSlicer toolbar icons are present in the bar.
      const tooltips = [
        'Import',
        'Add plate',
        'Auto orient',
        'Auto arrange',
        'Add instance',
        'Remove instance',
        'Split to objects',
        'Split to parts',
        'Variable layer height',
        'Move',
        'Rotate',
        'Scale',
        'Lay on face',
        'Cut',
        'Mesh Boolean',
        'Support painting',
        'Seam painting',
        'Fuzzy skin painting',
        'Color painting',
        'Texture displacement',
        'Text shape',
        'Measure',
        'Assemble',
        'Brim ears',
        'Assembly view',
      ];
      final bar = find.byKey(const Key('desktop-prepare-toolbar'));
      expect(bar, findsOneWidget);
      for (final tip in tooltips) {
        expect(
          find.descendant(of: bar, matching: find.byTooltip(tip)),
          findsOneWidget,
          reason: 'Missing desktop toolbar icon: $tip',
        );
      }

      // Lay on face rotates cleanly and grounds Z = 0.
      await tester.tap(find.byTooltip('Lay on face'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Front (Y-)'));
      await tester.pumpAndSettle();
      expect(c.selection!.rotation[0], -90.0);
      expect(c.selection!.bounds[2], closeTo(0.0, 0.01));

      // Measure shows exact 30x30x30 mm cube dimensions and 27.00 cm^3 volume.
      await tester.tap(find.byTooltip('Measure'));
      await tester.pumpAndSettle();
      expect(find.text('30.00 × 30.00 × 30.00 mm'), findsOneWidget);
      expect(find.text('27.00 cm³'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // Brim ears attaches 4 first-layer corner helper discs to the selected root object.
      final beforeCount = c.objects.length;
      await tester.tap(find.byTooltip('Brim ears'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add brim ears'));
      await tester.pumpAndSettle();
      expect(c.objects.length, beforeCount + 4);
      expect(
        c.objects.where((o) => o.parentId == c.selection!.id).length,
        4,
      );

      // Direct painting icons toggle native paint modes.
      await tester.tap(find.byTooltip('Support painting'));
      await tester.pumpAndSettle();
      expect(c.paintTool, 'support');
      await tester.tap(find.byTooltip('Seam painting'));
      await tester.pumpAndSettle();
      expect(c.paintTool, 'seam');
      await tester.tap(find.byTooltip('Fuzzy skin painting'));
      await tester.pumpAndSettle();
      expect(c.paintTool, 'fuzzy');
      await tester.tap(find.byTooltip('Color painting'));
      await tester.pumpAndSettle();
      expect(c.paintTool, 'material');
      await tester.tap(find.byTooltip('Color painting'));
      await tester.pumpAndSettle();
      expect(c.paintTool, 'none');

      // Assembly view spreads parts apart and restores exact positions when closed.
      final savedPositions = {
        for (final o in c.plateObjects) o.id: List<double>.from(o.position),
      };
      await tester.tap(find.byTooltip('Assembly view'));
      await tester.pumpAndSettle();
      expect(c.assemblyViewActive, isTrue);
      expect(
        c.plateObjects.any(
          (o) =>
              (o.position[0] - savedPositions[o.id]![0]).abs() > 0.1 ||
              (o.position[1] - savedPositions[o.id]![1]).abs() > 0.1 ||
              (o.position[2] - savedPositions[o.id]![2]).abs() > 0.1,
        ),
        isTrue,
      );
      await tester.tap(find.text('Restore'));
      await tester.pumpAndSettle();
      expect(c.assemblyViewActive, isFalse);
      for (final o in c.plateObjects) {
        expect(o.position, savedPositions[o.id]);
      }

      // Assemble stacks selected object directly on top of the other cube.
      final bottom = c.plateObjects.firstWhere(
        (o) => o.id != c.selection!.id && o.parentId == null,
      );
      await tester.tap(find.byTooltip('Assemble'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stack selected on top of base'));
      await tester.pumpAndSettle();
      expect(c.selection!.bounds[2], closeTo(bottom.bounds[5], 0.01));

      // Add instance & Remove instance via desktop toolbar.
      final countBeforeAdd = c.objects.length;
      await tester.tap(find.byTooltip('Add instance'));
      await tester.pumpAndSettle();
      expect(c.objects.length, greaterThan(countBeforeAdd));

      expect(tester.takeException(), isNull);
    },
  );
}
