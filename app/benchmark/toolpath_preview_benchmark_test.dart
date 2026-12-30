import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

// From app/, run the same file against each revision on the same host and SDK:
// flutter test --concurrency=1 --reporter=expanded benchmark/toolpath_preview_benchmark_test.dart
//
// Recording starts after gesture delivery and widget layout. The raster
// timing includes copying the pixels back in the Flutter test host.
void main() {
  for (final (name, makePath, showTravel) in [
    ('dense', _densePath, false),
    ('dense-noisy', () => _densePath(noisy: true), false),
    ('varied', _variedPath, true),
  ]) {
    testWidgets('3D preview orbit on a $name toolpath', (tester) async {
      tester.view.physicalSize = const Size(1210, 834);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final path = makePath();
      final controller = StudioController()
        ..toolpath = path
        ..previewLayer = path.layers.length - 1;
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
      for (final zoom in [1.0, 8.0]) {
        await tester.tap(find.byTooltip('Reset view'));
        await tester.pump();
        final transform = tester
            .widget<InteractiveViewer>(viewer)
            .transformationController!;
        final center = Offset(size.width / 2, size.height * .6);
        transform.value = Matrix4.identity()
          ..translateByDouble(center.dx, center.dy, 0, 1)
          ..scaleByDouble(zoom, zoom, zoom, 1)
          ..translateByDouble(-center.dx, -center.dy, 0, 1);
        await tester.pump(Duration.zero, EnginePhase.layout);

        final gesture = await tester.startGesture(tester.getCenter(viewer));
        await gesture.moveBy(const Offset(35, 0));
        await tester.pump(Duration.zero, EnginePhase.layout);
        final recordTimes = <int>[], rasterTimes = <int>[];
        for (final (i, delta) in _orbitDeltas.indexed) {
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
          'samples=${recordTimes.length} ${_stats('record', recordTimes)} '
          '${_stats('raster_readback', rasterTimes)}',
        );
      }
    }, timeout: const Timeout(Duration(minutes: 4)));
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

List<double> _move(
  Offset start,
  Offset end,
  double z, {
  double? startZ,
  double width = .45,
  double role = 2,
}) => [start.dx, start.dy, startZ ?? z, end.dx, end.dy, z, width, role, 0, 60];

Toolpath _densePath({bool noisy = false}) {
  final layers = <ToolpathLayer>[];
  for (var layer = 0; layer < 100; layer++) {
    final z = (layer + 1) * .2;
    final moves = [
      _move(const Offset(64, 64), const Offset(192, 64), z, role: 1),
      _move(const Offset(192, 64), const Offset(192, 192), z, role: 1),
      _move(const Offset(192, 192), const Offset(64, 192), z, role: 1),
      _move(const Offset(64, 192), const Offset(64, 64), z, role: 1),
    ];
    for (var row = 0; row < 100; row++) {
      // The native parser can emit a few millionths of a millimeter of
      // height drift between connected moves on an otherwise level layer.
      const zOffsets = [-2.6e-6, -.8e-6, .8e-6, 2.6e-6, .8e-6, -.8e-6];
      final driftScale = row % 8 == 0 ? 1.0 : .3;
      double heightAt(int step) => noisy
          ? z + driftScale * zOffsets[(layer + row + step) % zOffsets.length]
          : z;

      Offset point(int step) {
        final along = 66.0 + (row.isEven ? step : 5 - step) * 24.8;
        final across = 66.0 + row * 1.24;
        return layer.isEven ? Offset(along, across) : Offset(across, along);
      }

      if (row > 0) {
        final previous = moves.last;
        moves.add(
          _move(Offset(previous[3], previous[4]), point(0), z, role: -1),
        );
      }
      for (var step = 0; step < 5; step++) {
        moves.add(
          _move(
            point(step),
            point(step + 1),
            heightAt(step + 1),
            startZ: heightAt(step),
          ),
        );
      }
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return _path(layers);
}

Toolpath _variedPath() {
  const centers = [Offset(103, 116), Offset(152, 118), Offset(126, 158)];
  final layers = <ToolpathLayer>[];
  for (var layer = 0; layer < 50; layer++) {
    final z = (layer + 1) * .22;
    final moves = <List<double>>[];
    for (final center in centers) {
      for (var ring = 0; ring < 5; ring++) {
        final points = List.generate(20, (point) {
          final angle = point * math.pi / 10;
          final radius =
              16 - ring * .55 + 1.3 * math.cos(angle * 3 + layer * .13);
          return center +
              Offset(math.cos(angle), .8 * math.sin(angle)) * radius;
        });
        if (moves.isNotEmpty) {
          final previous = moves.last;
          moves.add(
            _move(Offset(previous[3], previous[4]), points.first, z, role: -1),
          );
        }
        for (var point = 0; point < points.length; point++) {
          moves.add(
            _move(
              points[point],
              points[(point + 1) % points.length],
              z,
              role: ring == 0 ? 1 : 0,
              width: ring.isEven ? .4 : .62,
            ),
          );
        }
      }
    }
    if (layer > 0) {
      moves.add(
        _move(
          const Offset(120, 133),
          const Offset(135, 136),
          z,
          startZ: z - .3,
          role: 3,
        ),
      );
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return _path(layers);
}

Toolpath _path(List<ToolpathLayer> layers) => Toolpath(
  layers,
  60,
  layers.fold(0, (total, layer) => total + layer.segments.length),
);
