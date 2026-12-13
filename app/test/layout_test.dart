import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  for (final size in [
    const Size(1210, 834),
    const Size(834, 1210),
    const Size(1376, 1032),
    const Size(1032, 1376),
    const Size(600, 900),
  ]) {
    testWidgets('plate layout fits ${size.width} × ${size.height}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final controller = StudioController();
      await tester.runAsync(controller.initialize);
      await tester.pumpWidget(PlateStudioApp(controller: controller));
      expect(find.text('Mobile Slicer'), findsOneWidget);
      await tester.tap(find.byTooltip('Example cube'));
      await tester.pumpAndSettle();
      expect(find.text('Calibration-cube.stl'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('File'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('New project'));
      await tester.pumpAndSettle();
      expect(controller.objects, isEmpty);
      expect(find.text('Modelle zur Add build plate'), findsNothing);
      expect(find.text('Mit Beispiel ausprobieren'), findsNothing);
      expect(find.byTooltip('Import'), findsOneWidget);
      controller.network.state = {
        'connection': 'connected',
        'telemetry': {
          'print': {'gcode_state': 'IDLE'},
        },
      };
      controller.setTab(2);
      await tester.pumpAndSettle();
      expect(find.text('Camera'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
