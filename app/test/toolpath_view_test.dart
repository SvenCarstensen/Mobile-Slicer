import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

Future<StudioController> preview(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1210, 834);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final c = StudioController()
    ..toolpath = Toolpath(
      [
        for (var i = 1; i <= 4; i++)
          ToolpathLayer(i * .2, [
            [100, 100, i * .2, 150, 100, i * .2, .4, 1, 0, 50],
            [150, 100, i * .2, 150, 150, i * .2, .4, 1, 0, 50],
          ]),
      ],
      60,
      8,
    )
    ..previewLayer = 3;
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: c,
          builder: (_, _) => ToolpathView(controller: c),
        ),
      ),
    ),
  );
  return c;
}

InteractiveViewer viewer(WidgetTester tester) =>
    tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
final canvasFinder = find.descendant(
  of: find.byType(InteractiveViewer),
  matching: find.byType(CustomPaint),
);
CustomPainter drawing(WidgetTester tester) =>
    tester.widget<CustomPaint>(canvasFinder).painter!;

Future<void> orbit(WidgetTester tester, PointerDeviceKind kind) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(InteractiveViewer)),
    kind: kind,
  );
  await gesture.moveBy(const Offset(35, 0));
  await tester.pump();
  await gesture.moveBy(const Offset(90, 40));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

// Inspect the rendered pixels, so the regression checks actual lower layers
// rather than just the selected slider value or a camera setting.
Future<Set<int>> renderedColors(WidgetTester tester) async {
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    drawing(tester).paint(Canvas(recorder), const Size(600, 600));
    final picture = recorder.endRecording();
    final image = await picture.toImage(600, 600);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final colors = <int>{};
    for (var i = 0; i < bytes.lengthInBytes; i += 4) {
      if (bytes.getUint8(i + 3) == 255) {
        colors.add(
          bytes.getUint8(i) << 16 |
              bytes.getUint8(i + 1) << 8 |
              bytes.getUint8(i + 2),
        );
      }
    }
    image.dispose();
    picture.dispose();
    return colors;
  }))!;
}

void main() {
  testWidgets(
    'range slider renders only layers between both inclusive handles',
    (tester) async {
      final c = await preview(tester);
      c.toolpath = const Toolpath(
        [
          ToolpathLayer(.2, [
            [30, 30, .2, 70, 30, .2, 2, 1, 0, 50],
          ]),
          ToolpathLayer(.4, [
            [90, 90, .4, 130, 90, .4, 2, 2, 0, 50],
          ]),
          ToolpathLayer(.6, [
            [150, 150, .6, 190, 150, .6, 2, 3, 0, 50],
          ]),
        ],
        60,
        3,
      );
      const palette = {0xffd04d, 0x56c8e8, 0xbd83ea};
      for (final mode in ['3D', 'Top view']) {
        final kind = mode == '3D'
            ? PointerDeviceKind.touch
            : PointerDeviceKind.stylus;
        c.setPreviewRange(0, 2);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ChoiceChip, mode));
        await tester.pumpAndSettle();
        final slider = tester.getRect(find.byType(RangeSlider));
        final bottom = Offset(slider.center.dx, slider.bottom - 24);
        final top = Offset(slider.center.dx, slider.top + 24);
        expect((await renderedColors(tester)).intersection(palette), palette);
        expect(find.text('Layers 1–3 / 3'), findsOneWidget);
        await tester.dragFrom(bottom, slider.center - bottom, kind: kind);
        await tester.pumpAndSettle();
        expect(c.previewFirstLayer, 1);
        expect(c.previewLayer, 2);
        expect((await renderedColors(tester)).intersection(palette), {
          0x56c8e8,
          0xbd83ea,
        });
        expect(find.text('Layers 2–3 / 3'), findsOneWidget);
        await tester.dragFrom(top, slider.center - top, kind: kind);
        await tester.pumpAndSettle();
        expect(c.previewFirstLayer, 1);
        expect(c.previewLayer, 1);
        expect((await renderedColors(tester)).intersection(palette), {
          0x56c8e8,
        });
        // Both thumbs meet at one layer, then can be separated again.
        await tester.dragFrom(slider.center, top - slider.center, kind: kind);
        await tester.pumpAndSettle();
        expect(c.previewLayer, 2);
        await tester.dragFrom(
          slider.center,
          bottom - slider.center,
          kind: kind,
        );
        await tester.pumpAndSettle();
        expect(c.previewFirstLayer, 0);
        expect((await renderedColors(tester)).intersection(palette), palette);
      }
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('one-layer toolpath and invalid ranges stay within real layers', (
    tester,
  ) async {
    final c = await preview(tester);
    c.setPreviewRange(-10, 10000);
    expect(c.previewFirstLayer, 0);
    expect(c.previewLayer, 3);
    c.setPreviewRange(3, -1);
    expect(c.previewFirstLayer, 0);
    expect(c.previewLayer, 0);
    c.toolpath = Toolpath([c.toolpath!.layers.first], 1, 2);
    c.setPreviewRange(10, 20);
    await tester.pumpAndSettle();
    expect(c.previewFirstLayer, 0);
    expect(c.previewLayer, 0);
    expect(
      tester.widget<RangeSlider>(find.byType(RangeSlider)).onChanged,
      isNull,
    );
    expect(find.text('Layers 1–1 / 1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  for (final kind in [
    PointerDeviceKind.touch,
    PointerDeviceKind.stylus,
    PointerDeviceKind.mouse,
  ]) {
    testWidgets('preview rotates immediately with $kind and resets camera', (
      tester,
    ) async {
      final c = await preview(tester), path = c.toolpath, revision = c.revision;
      final initial = drawing(tester);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '3D'))
            .selected,
        isTrue,
      );
      await orbit(tester, kind);
      expect(drawing(tester).shouldRepaint(initial), isTrue);
      // Rotation must not become a 2D translation or edit the sliced data.
      expect(
        viewer(tester).transformationController!.value,
        Matrix4.identity(),
      );
      expect(c.toolpath, same(path));
      expect(c.revision, revision);
      expect(c.previewLayer, 3);
      await tester.tap(find.byTooltip('Reset view'));
      await tester.pumpAndSettle();
      expect(drawing(tester).shouldRepaint(initial), isFalse);
      expect(tester.takeException(), isNull);
    });
  }
  for (final mode in ['3D', 'Top view']) {
    testWidgets('$mode middle mouse drag pans in viewport coordinates', (
      tester,
    ) async {
      await preview(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, mode));
      await tester.pumpAndSettle();
      final initialDrawing = drawing(tester);
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final controller = viewer(tester).transformationController!;
      final mouse = TestPointer(41, PointerDeviceKind.mouse);
      final anchor = viewport.center + const Offset(-110, 75);
      await tester.sendEventToBinding(mouse.hover(anchor));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -80)));
      await tester.pump();
      final zoom = controller.value.getMaxScaleOnAxis();
      expect(zoom, greaterThan(1.0));
      final canvas = tester.renderObject<RenderBox>(canvasFinder);
      final point = canvas.globalToLocal(anchor);
      await tester.sendEventToBinding(
        mouse.down(anchor, buttons: kMiddleMouseButton),
      );
      final firstMove = anchor + const Offset(4, -3);
      await tester.sendEventToBinding(mouse.move(firstMove));
      await tester.pump();
      expect(canvas.localToGlobal(point), offsetMoreOrLessEquals(firstMove));
      final outside = viewport.topLeft - const Offset(30, 20);
      await tester.sendEventToBinding(mouse.move(outside));
      await tester.pump();
      expect(canvas.localToGlobal(point), offsetMoreOrLessEquals(outside));
      expect(controller.value.getMaxScaleOnAxis(), zoom);
      expect(drawing(tester).shouldRepaint(initialDrawing), isFalse);

      final afterRelease = controller.value.clone();
      await tester.sendEventToBinding(mouse.up());
      await tester.sendEventToBinding(mouse.hover(anchor));
      await tester.pumpAndSettle();
      expect(controller.value, afterRelease);

      await tester.sendEventToBinding(
        mouse.down(anchor, buttons: kMiddleMouseButton),
      );
      await tester.sendEventToBinding(
        mouse.move(
          firstMove,
          buttons: kMiddleMouseButton | kPrimaryMouseButton,
        ),
      );
      final beforeButtonRelease = controller.value.clone();
      expect(beforeButtonRelease, isNot(afterRelease));
      await tester.sendEventToBinding(
        mouse.move(outside, buttons: kPrimaryMouseButton),
      );
      expect(controller.value, beforeButtonRelease);
      await tester.sendEventToBinding(mouse.up());
      await tester.sendEventToBinding(
        mouse.down(anchor, buttons: kMiddleMouseButton),
      );
      await tester.sendEventToBinding(mouse.move(firstMove));
      final beforeCancel = controller.value.clone();
      expect(beforeCancel, isNot(beforeButtonRelease));
      await tester.sendEventToBinding(mouse.cancel());
      await tester.sendEventToBinding(mouse.hover(anchor));
      await tester.pumpAndSettle();
      expect(controller.value, beforeCancel);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('$mode mouse wheel zoom stays anchored at the cursor', (
      tester,
    ) async {
      await preview(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, mode));
      await tester.pumpAndSettle();
      final initialDrawing = drawing(tester);
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final controller = viewer(tester).transformationController!;
      final canvas = tester.renderObject<RenderBox>(canvasFinder);
      final mouse = TestPointer(41, PointerDeviceKind.mouse);
      final anchor = viewport.topLeft + const Offset(140, 180);
      final point = canvas.globalToLocal(anchor);
      await tester.sendEventToBinding(mouse.hover(anchor));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -20)));
      await tester.pump();
      expect(
        controller.value.getMaxScaleOnAxis(),
        closeTo(math.exp(20 / kDefaultMouseScrollToScaleFactor), 1e-10),
      );
      expect(canvas.localToGlobal(point), offsetMoreOrLessEquals(anchor));

      final movedAnchor = viewport.bottomRight - const Offset(100, 160);
      final movedPoint = canvas.globalToLocal(movedAnchor);
      await tester.sendEventToBinding(mouse.hover(movedAnchor));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -4000)));
      await tester.pump();
      expect(controller.value.getMaxScaleOnAxis(), closeTo(12, 1e-10));
      expect(
        canvas.localToGlobal(movedPoint),
        offsetMoreOrLessEquals(movedAnchor),
      );

      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 4000)));
      await tester.pump();
      expect(controller.value.getMaxScaleOnAxis(), closeTo(.5, 1e-10));
      expect(
        canvas.localToGlobal(movedPoint),
        offsetMoreOrLessEquals(movedAnchor),
      );
      final atMin = controller.value.clone();
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20)));
      await tester.sendEventToBinding(mouse.scroll(const Offset(20, 0)));
      await tester.pump();
      expect(controller.value, atMin);
      expect(drawing(tester).shouldRepaint(initialDrawing), isFalse);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({TargetPlatform.android}));
  }
  testWidgets(
    'pinch, layer slider and top view preserve independent controls',
    (tester) async {
      final c = await preview(tester), initial = drawing(tester);
      await orbit(tester, PointerDeviceKind.touch);
      final rotated = drawing(tester);
      final center = tester.getCenter(find.byType(InteractiveViewer));
      final a = await tester.startGesture(
        center - const Offset(50, 0),
        pointer: 1,
      );
      final b = await tester.startGesture(
        center + const Offset(50, 0),
        pointer: 2,
      );
      await a.moveBy(const Offset(-35, 0));
      await b.moveBy(const Offset(35, 0));
      await tester.pump();
      await a.moveBy(const Offset(-20, 0));
      await b.moveBy(const Offset(20, 0));
      await tester.pump();
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      final matrix = viewer(tester).transformationController!.value.clone();
      expect(matrix.getMaxScaleOnAxis(), greaterThan(1.2));
      expect(drawing(tester).shouldRepaint(rotated), isFalse);
      final slider = tester.getRect(find.byType(RangeSlider));
      final top = Offset(slider.center.dx, slider.top + 24);
      await tester.dragFrom(top, slider.center - top);
      await tester.pumpAndSettle();
      expect(c.previewLayer, lessThan(3));
      expect(viewer(tester).transformationController!.value, matrix);
      c.setPreviewLayer(3);
      await tester.pump();
      expect(drawing(tester).shouldRepaint(rotated), isFalse);
      await tester.tap(find.text('Top view'));
      await tester.pumpAndSettle();
      expect(viewer(tester).panEnabled, isTrue);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Top view'))
            .selected,
        isTrue,
      );
      // Tapping Top view a second time deactivates it and returns to rotatable 3D mode.
      await tester.tap(find.text('Top view'));
      await tester.pumpAndSettle();
      expect(viewer(tester).panEnabled, isFalse);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Top view'))
            .selected,
        isFalse,
      );
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '3D'))
            .selected,
        isTrue,
      );
      // Dragging with a finger rotates the build plate again immediately.
      final beforeOrbit = drawing(tester);
      await orbit(tester, PointerDeviceKind.touch);
      expect(drawing(tester).shouldRepaint(beforeOrbit), isTrue);
      await tester.tap(find.byTooltip('Reset view'));
      await tester.pumpAndSettle();
      expect(drawing(tester).shouldRepaint(initial), isFalse);
      expect(
        viewer(tester).transformationController!.value,
        Matrix4.identity(),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
