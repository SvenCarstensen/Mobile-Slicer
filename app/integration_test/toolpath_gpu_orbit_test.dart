import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/plate_layout.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

import 'toolpath_benchmark_fixture.dart';

// Run directly from app/ on a simulator for a functional check:
// flutter test integration_test/toolpath_gpu_orbit_test.dart -d <device>
// For meaningful timings, run on physical iPad and Android devices in profile:
// flutter drive --profile -d <device> --driver=test_driver/integration_driver.dart --target=integration_test/toolpath_gpu_orbit_test.dart
// Record the actual viewport and refresh cadence with the results. The native
// render round trip ends at Metal frame publication or Android buffer swap;
// it includes channel overhead and does not measure display presentation.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive
    ..shouldPropagateDevicePointerEvents = true;

  testWidgets('native GPU preview orbit on a knight-shallow toolpath', (
    tester,
  ) async {
    final clock = Stopwatch()..start();
    final probe = _GpuProbe(clock);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      _channel,
      (message) => probe.forward(messenger.delegate, message!),
    );
    addTearDown(() => messenger.setMockMessageHandler(_channel, null));

    final path = knightPath();
    expect(path.segments, knightSegments);
    expect(path.layers, hasLength(knightLayers));
    final travelMoves = path.layers.fold(
      0,
      (count, layer) =>
          count + layer.segments.where((move) => move[7] < 0).length,
    );
    expect(travelMoves, greaterThan(0));
    final controller = StudioController()
      ..toolpath = path
      ..previewLayer = path.layers.length - 1
      ..plates = List.generate(6, (i) => 'Plate ${i + 1}')
      ..activePlate = 4;
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ToolpathView(controller: controller)),
      ),
    );
    final texture = find.byKey(const Key('toolpath-gpu-texture'));
    final viewer = find.byType(InteractiveViewer);
    await _waitFor(
      () => texture.evaluate().isNotEmpty && probe.pending == 0,
      'initial native GPU texture',
    );
    expect(probe.uploads, 1);
    expect(probe.frames.last.travelCount, 0);
    final full = probe.frames.last.size;
    expect('${full.$1}x${full.$2}', probe.textureSize);
    final movingSizes = {
      (full.$1 * 3 ~/ 4, full.$2 * 3 ~/ 4),
      (full.$1 ~/ 2, full.$2 ~/ 2),
    };
    final size = tester.getSize(viewer);
    final origin = tester.getTopLeft(viewer);
    final transform = tester
        .widget<InteractiveViewer>(viewer)
        .transformationController!;
    final pointer = TestPointer(1);
    final start = origin + Offset(size.width / 2, size.height / 2);
    void dispatch(PointerEvent event) =>
        binding.handlePointerEventForSource(event);

    // Establish a near side-on viewpoint with a one-finger orbit before
    // zooming. Keep the gesture down through both warmups and measurements.
    dispatch(pointer.down(start, timeStamp: clock.elapsed));
    try {
      final beforeShallow = probe.completed;
      dispatch(
        pointer.move(start + const Offset(35, 0), timeStamp: clock.elapsed),
      );
      final shallow = start + const Offset(35, -60);
      dispatch(pointer.move(shallow, timeStamp: clock.elapsed));
      await _waitFor(
        () => probe.completed > beforeShallow && probe.pending == 0,
        'shallow orbit',
      );
      final projection = probe.projection!;
      final pitch = math.atan2(
        math.sqrt(
          projection[1] * projection[1] + projection[5] * projection[5],
        ),
        projection[9],
      );
      expect(pitch, closeTo(.17, .01));

      // Frame the part at about 190 logical pixels high where space permits.
      // Include the translation of plate 5 about the six-plate table center
      // over the entire ±55-pixel horizontal orbit; reduce zoom on narrow
      // displays so the full part stays on-screen.
      final scale = sixPlateSpatialScale(size, controller);
      final offset = PlateLayout.plateOffset(
        controller.activePlate,
        controller.plates.length,
        controller.printer.bed,
        controller.printer.depth,
      );
      final plateRadius = math.sqrt(
        offset[0] * offset[0] + offset[1] * offset[1],
      );
      final orbitTravel = plateRadius * _amplitude * .008;
      const modelRadius = 35.0; // Conservative XY radius, including the beads.
      final horizontal = (size.width / 2 - 12) / (orbitTravel + modelRadius);
      final vertical =
          (size.height / 2 - 12) /
          (35.7 + (orbitTravel + modelRadius) * math.sin(pitch));
      final zoom =
          (math.min(190 / 71.4, math.min(horizontal, vertical)) / scale)
              .clamp(.5, 12.0)
              .toDouble();
      final anchor = _project(projection, 128, 128, 35.7, size);
      final center = size.center(Offset.zero);
      final beforeZoom = probe.completed;
      transform.value = Matrix4.identity()
        ..translateByDouble(center.dx, center.dy, 0, 1)
        ..scaleByDouble(zoom, zoom, zoom, 1)
        ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
      await _waitFor(
        () => probe.completed > beforeZoom && probe.pending == 0,
        'framed native texture',
      );
      expect(probe.uploads, 1);
      expect(texture, findsOneWidget);

      final framedProjection = probe.projection!;
      final travelChip = find.widgetWithText(FilterChip, 'Travel moves');
      final samples = <_OrbitSample>[];
      for (final travel in [false, true]) {
        final expectedTravelCount = travel ? travelMoves : 0;
        if (travel) {
          final beforeToggle = probe.completed;
          final beforeToggleProjection = probe.projection!;
          // Use a separate pointer to select the overlay without interrupting
          // the orbit gesture or changing its starting camera pose.
          final toggle = TestPointer(3);
          dispatch(
            toggle.down(tester.getCenter(travelChip), timeStamp: clock.elapsed),
          );
          dispatch(toggle.up(timeStamp: clock.elapsed));
          await _waitFor(
            () => probe.completed > beforeToggle && probe.pending == 0,
            'travel overlay',
          );
          expect(probe.projection, beforeToggleProjection);
          expect(tester.getSize(viewer), size);
          expect(probe.uploads, 1);
          expect(probe.creates, 1);
        }
        expect(tester.widget<FilterChip>(travelChip).selected, travel);
        expect(probe.frames.last.travelCount, expectedTravelCount);

        final timings = <ui.FrameTiming>[];
        void onTimings(List<ui.FrameTiming> batch) => timings.addAll(batch);
        binding.addTimingsCallback(onTimings);
        final input = <int>[];
        final done = Completer<void>();
        int? wallStart, frameStart;
        var wallEnd = 0, frameEnd = 0;
        late final Ticker ticker;
        ticker = Ticker((elapsed) {
          final now = clock.elapsedMicroseconds;
          final stamp = binding.currentSystemFrameTimeStamp.inMicroseconds;
          if (elapsed >= _warmup + _duration) {
            wallEnd = now;
            frameEnd = stamp;
            ticker.stop();
            dispatch(pointer.move(shallow, timeStamp: clock.elapsed));
            done.complete();
            return;
          }
          if (elapsed >= _warmup) {
            wallStart ??= now;
            frameStart ??= stamp;
            input.add(now);
          }
          final phase = elapsed.inMicroseconds / Duration.microsecondsPerSecond;
          final dx = math.sin(phase * math.pi) * _amplitude;
          // Inject one genuine pointer move per engine vsync, without pumping
          // extra Flutter frames or the test harness' pointer crosshairs.
          dispatch(
            pointer.move(shallow + Offset(dx, 0), timeStamp: clock.elapsed),
          );
        });
        try {
          ticker.start();
          await done.future.timeout(const Duration(seconds: 45));
        } finally {
          ticker.dispose();
          // The engine delivers FrameTiming batches asynchronously.
          await Future<void>.delayed(const Duration(seconds: 2));
          binding.removeTimingsCallback(onTimings);
        }
        await _waitFor(() => probe.pending == 0, 'completed orbit');
        final renders = probe.frames
            .where(
              (frame) =>
                  frame.finished >= wallStart! && frame.finished < wallEnd,
            )
            .toList();
        final flutter = timings.where((timing) {
          final stamp = timing.timestampInMicroseconds(
            ui.FramePhase.vsyncStart,
          );
          return stamp >= frameStart! && stamp < frameEnd;
        }).toList();
        expect(renders.length, greaterThan(1));
        for (final frame in renders) {
          expect(frame.travelCount, expectedTravelCount);
        }
        expect(
          renders.any(
            (frame) => !listEquals(frame.projection, renders.first.projection),
          ),
          isTrue,
          reason: 'Orbit must change the rendered camera projection',
        );
        expect(
          renders.any((frame) => movingSizes.contains(frame.size)),
          isTrue,
        );
        expect(probe.frames.last.size, full);
        expect(probe.failedRenders, 0);
        expect(probe.uploads, 1);
        expect(probe.creates, 1);
        expect(texture, findsOneWidget);
        for (var i = 0; i < framedProjection.length; i++) {
          expect(probe.projection![i], closeTo(framedProjection[i], 1e-6));
        }
        // Check every completed view in the sample against a conservative
        // bounding box for the synthetic model, including its extrusion width.
        for (final frame in renders) {
          for (final x in [101.0, 155.0]) {
            for (final y in [106.0, 150.0]) {
              for (final z in [0.0, 71.4]) {
                expect(
                  (Offset.zero & size).contains(
                    _project(frame.projection, x, y, z, size),
                  ),
                  isTrue,
                );
              }
            }
          }
        }
        final seconds = (wallEnd - wallStart!) / Duration.microsecondsPerSecond;
        final requests = probe.frames
            .where(
              (frame) => frame.started >= wallStart! && frame.started < wallEnd,
            )
            .length;
        samples.add((
          travel: travel,
          seconds: seconds,
          input: input,
          renders: renders,
          flutter: flutter,
          requests: requests,
        ));
      }
      // Confirm a native texture refresh for a middle-button pan after the
      // measured orbit. This does not contribute to the orbit statistics.
      dispatch(pointer.up(timeStamp: clock.elapsed));
      final beforePan = probe.completed;
      final mouse = TestPointer(
        2,
        PointerDeviceKind.mouse,
        1,
        kMiddleMouseButton,
      );
      dispatch(mouse.down(start, timeStamp: clock.elapsed));
      try {
        dispatch(
          mouse.move(start + const Offset(20, 12), timeStamp: clock.elapsed),
        );
      } finally {
        dispatch(mouse.up(timeStamp: clock.elapsed));
      }
      await _waitFor(
        () => probe.completed > beforePan && probe.pending == 0,
        'native pan',
      );
      expect(probe.uploads, 1);
      expect(probe.creates, 1);
      expect(probe.failedRenders, 0);
      expect(probe.maxPendingRenders, 1);
      expect(texture, findsOneWidget);
      // Both measured orbits use the same final native pan check.
      for (final sample in samples) {
        final (:travel, :seconds, :input, :renders, :flutter, :requests) =
            sample;
        final completedTimes = renders.map((frame) => frame.finished).toList();
        final roundTrips = renders
            .map((frame) => frame.finished - frame.started)
            .toList();
        // ignore: avoid_print
        print(
          'TOOLPATH_GPU_ORBIT phase=summary travel=$travel fixture=knight-shallow moves=${path.segments} '
          'layers=${path.layers.length} plates=${controller.plates.length} '
          'active_plate=${controller.activePlate + 1} mode=${kProfileMode
              ? 'profile'
              : kReleaseMode
              ? 'release'
              : 'debug'} '
          'viewport=${size.width.toStringAsFixed(1)}x${size.height.toStringAsFixed(1)} '
          'dpr=${tester.view.devicePixelRatio} texture=${probe.textureSize} zoom=${zoom.toStringAsFixed(3)} '
          'motion=${renders.map((f) => f.size).toSet()} '
          'seconds=${seconds.toStringAsFixed(3)} uploads=${probe.uploads} pan_completions=${probe.completed - beforePan} '
          'travel_count=${travel ? travelMoves : 0} '
          'input_ticks=${input.length} input_hz=${(input.length / seconds).toStringAsFixed(1)} '
          'render_requests=$requests render_completions=${renders.length} render_hz=${(renders.length / seconds).toStringAsFixed(1)} '
          'flutter_frames=${flutter.length} flutter_hz=${(flutter.length / seconds).toStringAsFixed(1)}',
        );
        // Keep each log line below Android's logcat truncation threshold.
        // ignore: avoid_print
        print(
          'TOOLPATH_GPU_ORBIT phase=cadence travel=$travel '
          '${_stats('input_interval', _intervals(input))} '
          '${_stats('render_interval', _intervals(completedTimes))} '
          '${_stats('render_roundtrip', roundTrips)}',
        );
        // ignore: avoid_print
        print(
          'TOOLPATH_GPU_ORBIT phase=flutter travel=$travel '
          '${_stats('flutter_build', flutter.map((f) => f.buildDuration.inMicroseconds).toList())} '
          '${_stats('flutter_raster', flutter.map((f) => f.rasterDuration.inMicroseconds).toList())}',
        );
      }
    } finally {
      if (pointer.isDown) dispatch(pointer.up(timeStamp: clock.elapsed));
      await tester.pumpWidget(const SizedBox.shrink());
      await _waitFor(() => probe.pending == 0, 'native texture disposal');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}

const _channel = 'plate_studio/toolpath_gpu';
const _warmup = Duration(seconds: 2);
const _duration = Duration(seconds: 8);
const _amplitude = 55.0;

Future<void> _waitFor(bool Function() condition, String operation) async {
  final timeout = Stopwatch()..start();
  while (!condition()) {
    if (timeout.elapsed > const Duration(minutes: 2)) {
      fail('Timed out waiting for $operation');
    }
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

Offset _project(Float32List matrix, double x, double y, double z, Size size) =>
    Offset(
      (1 + matrix[0] * x + matrix[4] * y + matrix[8] * z + matrix[12]) *
          size.width /
          2,
      (1 - matrix[1] * x - matrix[5] * y - matrix[9] * z - matrix[13]) *
          size.height /
          2,
    );

List<int> _intervals(List<int> timestamps) => [
  for (var i = 1; i < timestamps.length; i++) timestamps[i] - timestamps[i - 1],
];

String _stats(String name, List<int> times) {
  if (times.isEmpty) return '${name}_samples=0';
  times.sort();
  int percentile(double p) => times[(times.length * p).ceil() - 1];
  return '${name}_samples=${times.length} ${name}_p50_us=${percentile(.5)} '
      '${name}_p90_us=${percentile(.9)} ${name}_p95_us=${percentile(.95)} '
      '${name}_p99_us=${percentile(.99)} ${name}_over_60hz_budget=${times.where((time) => time > 16667).length}';
}

typedef _Render = ({
  int started,
  int finished,
  Float32List projection,
  int travelCount,
  (int, int) size,
});

typedef _OrbitSample = ({
  bool travel,
  double seconds,
  List<int> input,
  List<_Render> renders,
  List<ui.FrameTiming> flutter,
  int requests,
});

class _GpuProbe {
  _GpuProbe(this.clock);

  final Stopwatch clock;
  int pending = 0, uploads = 0, creates = 0, failedRenders = 0;
  int _pendingRenders = 0, maxPendingRenders = 0;
  final frames = <_Render>[];
  String textureSize = '';
  Float32List? get projection => frames.lastOrNull?.projection;
  int get completed => frames.length;

  Future<ByteData?> forward(BinaryMessenger delegate, ByteData message) async {
    // StandardMethodCodec writes the method name first. Leave the large
    // upload arrays in their original encoded buffer and forward every call.
    const codec = StandardMethodCodec();
    final method = const StandardMessageCodec().readValue(ReadBuffer(message));
    if (method == 'upload') uploads++;
    if (method == 'create') {
      creates++;
      final args = codec.decodeMethodCall(message).arguments as Map;
      textureSize = '${args['width']}x${args['height']}';
    }
    final rendering = method == 'render';
    Float32List? matrix;
    int? travelCount;
    late (int, int) frameSize;
    if (rendering) {
      final args = codec.decodeMethodCall(message).arguments as Map;
      matrix = args['transform'] as Float32List;
      frameSize = (args['width'] as int, args['height'] as int);
      travelCount = args['travelCount'] as int;
      _pendingRenders++;
      maxPendingRenders = math.max(maxPendingRenders, _pendingRenders);
    }
    final started = clock.elapsedMicroseconds;
    pending++;
    ByteData? reply;
    try {
      reply = await delegate.send(_channel, message);
      return reply;
    } finally {
      final finished = clock.elapsedMicroseconds;
      pending--;
      if (matrix != null) {
        _pendingRenders--;
        var success = false;
        try {
          success = reply != null && codec.decodeEnvelope(reply) == true;
        } on PlatformException {
          // Return the native error envelope unchanged to the original caller.
        }
        if (success) {
          frames.add((
            started: started,
            finished: finished,
            projection: matrix,
            size: frameSize,
            travelCount: travelCount!,
          ));
        } else {
          failedRenders++;
        }
      }
    }
  }
}
