import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

import '../integration_test/toolpath_benchmark_fixture.dart';

// From app/, run the same file against each revision on the same host and SDK:
// flutter test --concurrency=1 --reporter=expanded benchmark/toolpath_preview_benchmark_test.dart
// For the six-plate, shallow-orbit fixture alone, append:
// --plain-name '3D preview orbit on a knight-shallow toolpath'
//
// Recording starts after gesture delivery and widget layout. The raster
// timing includes copying the pixels back in the Flutter test host.
void main() {
  for (final (name, makePath, showTravel) in [
    ('dense', densePath, false),
    ('dense-noisy', () => densePath(noisy: true), false),
    ('varied', variedPath, true),
    ('knight-shallow', knightPath, false),
  ]) {
    testWidgets('3D preview orbit on a $name toolpath', (tester) async {
      tester.view.physicalSize = const Size(1210, 834);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final path = makePath();
      final knight = name == 'knight-shallow';
      final controller = StudioController()
        ..toolpath = path
        ..previewLayer = path.layers.length - 1;
      if (knight) {
        expect(path.segments, knightSegments);
        expect(path.layers.length, knightLayers);
        controller
          ..plates = List.generate(6, (i) => 'Plate ${i + 1}')
          ..activePlate = 4;
      }
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ToolpathView(controller: controller)),
        ),
      );
      if (showTravel) {
        await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
        await tester.pumpAndSettle();
      }

      final viewer = find.byType(InteractiveViewer);
      final paint = find.descendant(
        of: viewer,
        matching: find.byType(CustomPaint),
      );
      final size = tester.getSize(viewer);
      // At the clip's shallow viewing angle the 71.4 mm tall part is roughly
      // 190 logical pixels high, even though its whole bed is zoomed in.
      final scale = knight ? sixPlateSpatialScale(size, controller) : 1.0;
      for (final zoom in knight ? [190 / (71.4 * scale)] : [1.0, 8.0]) {
        await tester.tap(find.byTooltip('Reset view'));
        await tester.pump();
        final transform = tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!;
        final center = Offset(size.width / 2, size.height * .6);
        final anchor = knight
            ? knightAnchor(center, scale, controller)
            : center;
        transform.value = Matrix4.identity()
          ..translateByDouble(center.dx, center.dy, 0, 1)
          ..scaleByDouble(zoom, zoom, zoom, 1)
          ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
        await tester.pump(Duration.zero, EnginePhase.layout);

        final gesture = await tester.startGesture(tester.getCenter(viewer));
        await gesture.moveBy(const Offset(35, 0));
        await tester.pump(Duration.zero, EnginePhase.layout);
        if (knight) {
          // Match the near side-on viewpoint using the real orbit gesture.
          await gesture.moveBy(const Offset(0, -60));
          await tester.pump(Duration.zero, EnginePhase.layout);
        }
        final recordTimes = <int>[], rasterTimes = <int>[];
        for (final (i, delta)
            in (knight ? _shallowOrbitDeltas : _orbitDeltas).indexed) {
          await gesture.moveBy(delta);
          await tester.pump(Duration.zero, EnginePhase.layout);
          final painter = tester.widget<CustomPaint>(paint).painter!;
          final (recordUs, rasterUs) = await _measurePicture(
            tester,
            painter,
            size,
            transform.value,
          );
          if (i < _warmupFrames) continue;
          recordTimes.add(recordUs);
          rasterTimes.add(rasterUs);
        }
        await gesture.up();
        await tester.pumpAndSettle();
        // The benchmark is opt-in. Machine-dependent timings are observations.
        // ignore: avoid_print
        print(
          'TOOLPATH_ORBIT fixture=$name moves=${path.segments} zoom=$zoom '
          'layers=${path.layers.length} plates=${controller.plates.length} '
          'active_plate=${controller.activePlate + 1} samples=${recordTimes.length} ${_stats('record', recordTimes)} '
          '${_stats('raster_readback', rasterTimes)}',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}

const _warmupFrames = 3;
const _orbitDeltas = [
  Offset(-35, -60),
  Offset(18, -12),
  Offset(28, 8),
  Offset(15, 24),
  Offset(16, 26),
  Offset(-20, 25),
  Offset(-26, 12),
  Offset(-24, -15),
  Offset(-18, -28),
  Offset(-20, -26),
  Offset(12, -18),
  Offset(26, 3),
  Offset(28, 12),
  Offset(18, 26),
  Offset(-8, 8),
];

// Keep the pitch close to the side-on starting angle while orbiting.
const _shallowOrbitDeltas = [
  Offset(-35, -3),
  Offset(18, -4),
  Offset(28, 4),
  Offset(15, 5),
  Offset(16, 3),
  Offset(-20, 2),
  Offset(-26, -3),
  Offset(-24, -4),
  Offset(-18, -2),
  Offset(-20, -3),
  Offset(12, -2),
  Offset(26, 3),
  Offset(28, 2),
  Offset(18, 4),
  Offset(-8, -3),
];

Future<(int, int)> _measurePicture(
  WidgetTester tester,
  CustomPainter painter,
  Size size,
  Matrix4 transform,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..clipRect(Offset.zero & size)
    ..transform(transform.storage);
  final recording = Stopwatch()..start();
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final recordUs = recording.elapsedMicroseconds;
  try {
    final rasterUs = (await tester.runAsync(() async {
      final rasterizing = Stopwatch()..start();
      final image = await picture.toImage(
        size.width.round(),
        size.height.round(),
      );
      try {
        await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return rasterizing.elapsedMicroseconds;
      } finally {
        image.dispose();
      }
    }))!;
    return (recordUs, rasterUs);
  } finally {
    picture.dispose();
  }
}

String _stats(String name, List<int> times) {
  times.sort();
  final middle = times.length ~/ 2;
  final median = times.length.isOdd
      ? times[middle]
      : (times[middle - 1] + times[middle]) ~/ 2;
  final p90 = times[(times.length * .9).ceil() - 1];
  return '${name}_median_us=$median ${name}_p90_us=$p90';
}
