import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/camera_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/platform/model_viewport.dart';

void main() {
  testWidgets('ModelViewport mounts AndroidView on Android', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ModelViewport(
            scale: 1,
            rotation: 0,
            bed: 256,
            revision: 1,
            cameraReset: 0,
          ),
        ),
      ),
    );

    final view = tester.widget<AndroidView>(find.byType(AndroidView));
    expect(view.viewType, 'plate_studio/viewport');
    expect(find.byType(UiKitView), findsNothing);
  });

  testWidgets('CameraPanel mounts AndroidView when live view starts on Android', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    final printer = PrinterController();
    addTearDown(printer.dispose);
    printer.state = {'connection': 'connected'};

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: CameraPanel(printer: printer))),
      ),
    );

    expect(find.byType(AndroidView), findsNothing);
    await tester.ensureVisible(find.text('Start live view'));
    await tester.tap(find.text('Start live view'));
    await tester.pump();

    final view = tester.widget<AndroidView>(find.byType(AndroidView));
    expect(view.viewType, 'plate_studio/camera');
  });

  for (final size in [
    const Size(1280, 800), // 10-inch Android tablet landscape
    const Size(800, 1280), // 10-inch Android tablet portrait
    const Size(1480, 925), // 11-inch Android tablet landscape
    const Size(1600, 1000), // 12.4-inch Android tablet landscape
  ]) {
    testWidgets('Android tablet layout fits ${size.width} × ${size.height}', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = StudioController();
      await tester.runAsync(controller.initialize);
      await tester.pumpWidget(PlateStudioApp(controller: controller));
      expect(find.text('Orca Slicer Mobile'), findsOneWidget);
      expect(find.byType(AndroidView), findsOneWidget);

      await tester.tap(find.byTooltip('Example cube'));
      await tester.pumpAndSettle();
      expect(find.text('Calibration-cube.stl'), findsOneWidget);
      expect(tester.takeException(), isNull);

      controller.setTab(2);
      await tester.pumpAndSettle();
      expect(find.textContaining('Android Keystore'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
