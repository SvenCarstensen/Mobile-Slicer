import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

const _previewCapture = ValueKey('toolpath-preview-capture');

Future<StudioController> preview(
  WidgetTester tester, {
  Toolpath? path,
  void Function(StudioController)? configure,
}) async {
  // These pixel and gesture regressions explicitly exercise the CPU painter.
  const gpu = MethodChannel('plate_studio/toolpath_gpu');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(gpu, (_) async => null);
  addTearDown(() => messenger.setMockMethodCallHandler(gpu, null));
  tester.view.physicalSize = const Size(1210, 834);
  tester.view.devicePixelRatio = 1;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final c = StudioController()
    ..toolpath =
        path ??
        Toolpath(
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
    ..previewLayer = path == null ? 3 : path.layers.length - 1;
  configure?.call(c);
  addTearDown(c.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: RepaintBoundary(
          key: _previewCapture,
          child: ListenableBuilder(
            listenable: c,
            builder: (_, _) => ToolpathView(controller: c),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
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

Wrap _toolbar(WidgetTester tester) => tester.widget<Wrap>(
  find
      .ancestor(
        of: find.widgetWithText(ChoiceChip, '3D'),
        matching: find.byType(Wrap),
      )
      .first,
);

// Read the actual painted viewport, including the InteractiveViewer's
// transform, to catch a missed repaint notification while orbiting.
Future<Uint8List> _renderedPreviewPixels(WidgetTester tester) async {
  final capture = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_previewCapture),
  );
  final viewport = tester
      .getRect(find.byType(InteractiveViewer))
      .shift(-capture.localToGlobal(Offset.zero));
  final left = viewport.left.ceil();
  final top = viewport.top.ceil();
  final width = viewport.right.floor() - left;
  final height = viewport.bottom.floor() - top;
  return (await tester.runAsync(() async {
    final image = await capture.toImage();
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final pixels = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final result = Uint8List(width * height * 4);
      for (var y = 0; y < height; y++) {
        final start = ((top + y) * image.width + left) * 4;
        result.setRange(y * width * 4, (y + 1) * width * 4, pixels, start);
      }
      return result;
    } finally {
      image.dispose();
    }
  }))!;
}

int _changedRoadPixels(Uint8List before, Uint8List after) {
  expect(after.length, before.length);
  var changes = 0;
  for (var i = 0; i < before.length; i += 4) {
    final oldRoad = _wallPixel(before[i] - before[i + 2]);
    final newRoad = _wallPixel(after[i] - after[i + 2]);
    if (oldRoad != newRoad) changes++;
  }
  return changes;
}

Future<void> orbit(
  WidgetTester tester,
  PointerDeviceKind kind, {
  Offset delta = const Offset(90, 40),
}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(InteractiveViewer)),
    kind: kind,
  );
  await gesture.moveBy(const Offset(35, 0));
  await tester.pump();
  await gesture.moveBy(delta);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

// Match the role hues so shaded and anti-aliased extrusion pixels count.
Future<Set<int>> _visibleRoleColors(
  WidgetTester tester,
  Set<int> palette,
) async {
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
    final visibleHues = colors
        .map((rgb) => HSVColor.fromColor(Color(0xff000000 | rgb)))
        .where((color) => color.saturation > .25)
        .map((color) => color.hue)
        .toSet();
    return palette.where((rgb) {
      final roleHue = HSVColor.fromColor(Color(0xff000000 | rgb)).hue;
      return visibleHues.any((hue) => (hue - roleHue).abs() < 15);
    }).toSet();
  }))!;
}

// Parallel roads of the same role, width, filament and speed.
Toolpath _roads(
  List<double> positions, {
  bool split = false,
  double z = .2,
  double width = .4,
}) {
  final segments = <List<double>>[
    for (final y in positions) ...[
      [120, y, z, split ? 128 : 136, y, z, width, 1, 0, 50],
      if (split) [128, y, z, 136, y, z, width, 1, 0, 50],
    ],
  ];
  return Toolpath([ToolpathLayer(z, segments)], 1, segments.length);
}

Toolpath _parallelRoads(double spacing) =>
    _roads([128 - spacing / 2, 128 + spacing / 2]);

const _captureRatio = 2.0;
const _roadChromaThreshold = 30;

Future<List<int>> _renderedRoadChroma(
  WidgetTester tester, {
  double horizontalOffset = 0,
}) async {
  final capture = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_previewCapture),
  );
  final viewport = tester
      .getRect(find.byType(InteractiveViewer))
      .shift(-capture.localToGlobal(Offset.zero));
  final x = ((viewport.center.dx + horizontalOffset) * _captureRatio).floor();
  return (await tester.runAsync(() async {
    final image = await capture.toImage(pixelRatio: _captureRatio);
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return [
        for (
          var y = (viewport.top * _captureRatio).ceil();
          y < (viewport.bottom * _captureRatio).floor();
          y++
        )
          // Yellow extrusion gives the road profile strong positive chroma.
          bytes.getUint8(4 * (y * image.width + x)) -
              bytes.getUint8(4 * (y * image.width + x) + 2),
      ];
    } finally {
      image.dispose();
    }
  }))!;
}

Future<List<int>> _zoomToRoads(
  WidgetTester tester,
  String mode, {
  Offset? orbitDelta,
}) async {
  await tester.tap(find.widgetWithText(ChoiceChip, mode));
  await tester.pumpAndSettle();
  if (orbitDelta != null) {
    await orbit(tester, PointerDeviceKind.touch, delta: orbitDelta);
  }
  final profile = await _renderedRoadChroma(tester);
  final first = profile.indexWhere((value) => value > _roadChromaThreshold);
  final last = profile.lastIndexWhere((value) => value > _roadChromaThreshold);
  expect(
    first,
    greaterThanOrEqualTo(0),
    reason: 'extrusion at the initial zoom',
  );
  final viewport = tester.getRect(find.byType(InteractiveViewer));
  final anchor = Offset(
    viewport.center.dx,
    viewport.top + (first + last) / (2 * _captureRatio),
  );
  final mouse = TestPointer(41, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(anchor));
  await tester.sendEventToBinding(mouse.scroll(const Offset(0, -400)));
  await tester.pumpAndSettle();
  expect(
    viewer(tester).transformationController!.value.getMaxScaleOnAxis(),
    greaterThan(6),
  );
  return _renderedRoadChroma(tester);
}

List<({int start, int end})> _roadBands(List<int> profile) {
  final bands = <({int start, int end})>[];
  int? start;
  for (var i = 0; i < profile.length; i++) {
    if (profile[i] > _roadChromaThreshold) {
      start ??= i;
    } else if (start != null) {
      bands.add((start: start, end: i));
      start = null;
    }
  }
  if (start != null) bands.add((start: start, end: profile.length));
  return bands;
}

List<double> _extrusion(
  double x0,
  double y0,
  double x1,
  double y1,
  double z,
  double role, {
  double width = .45,
}) => [x0, y0, z, x1, y1, z, width, role, 0, 50];

Toolpath _wallAndInfill({required bool open, required bool wallsFirst}) {
  final layers = <ToolpathLayer>[];
  for (var i = 1; i <= 4; i++) {
    final z = i * .25;
    final walls = [
      _extrusion(118, 125, 118, 131, z, 1),
      _extrusion(118, 131, 138, 131, z, 1),
      _extrusion(138, 131, 138, 125, z, 1),
      if (open) ...[
        _extrusion(138, 125, 132, 125, z, 1),
        _extrusion(124, 125, 118, 125, z, 1),
      ] else
        _extrusion(138, 125, 118, 125, z, 1),
    ];
    final infill = [if (i == 2) _extrusion(120, 126.5, 136, 126.5, z, 2)];
    layers.add(
      ToolpathLayer(
        z,
        wallsFirst ? [...walls, ...infill] : [...infill, ...walls],
      ),
    );
  }

  // The neighboring stack exceeds the close-up mesh budget before the preview
  // reaches the low layers of the small part. The stack is outside the sample.
  for (var i = 1; i <= 43; i++) {
    final z = 1 + i * .25;
    layers.add(
      ToolpathLayer(z, [
        // A wide road elsewhere must not create holes in these narrow walls.
        if (i == 43) _extrusion(144, 110, 148, 110, z, 1, width: 1.6),
        for (var row = 0; row < 64; row++)
          _extrusion(144, 113 + row * .45, 148, 113 + row * .45, z, 1),
      ]),
    );
  }
  return Toolpath(
    layers,
    60,
    layers.fold(0, (count, layer) => count + layer.segments.length),
  );
}

Toolpath _sameLayerWall({required bool infill, required bool mixedDetail}) {
  const z = .25;
  final layers = [
    ToolpathLayer(z, [
      if (infill) _extrusion(120, 126.5, 136, 126.5, z, 2),
      // The travel ends the first road before the wall can claim mesh detail.
      // The reference uses an off-screen road to spend the same budget.
      if (mixedDetail) ...[
        if (!infill) _extrusion(152, 110, 156, 110, z, 1),
        _extrusion(136, 126.5, 118, 125, z, -1),
      ],
      _extrusion(118, 125, 138, 125, z, 1),
    ]),
    // Spend all but one detailed span on the neighboring stack. Only the
    // first road on the sampled layer fits in the remaining budget.
    if (mixedDetail)
      for (var i = 1; i <= 41; i++)
        ToolpathLayer(z + i * .25, [
          for (var row = 0; row < (i == 41 ? 39 : 64); row++)
            _extrusion(
              152,
              113 + row * .45,
              156,
              113 + row * .45,
              z + i * .25,
              1,
            ),
        ]),
  ];
  return Toolpath(
    layers,
    60,
    layers.fold(0, (count, layer) => count + layer.segments.length),
  );
}

const _denseInfillLayers = 26;

Toolpath _denseCup({required bool open}) {
  const layerCount = 44;
  final layers = [
    for (var layer = 0; layer < layerCount; layer++)
      ToolpathLayer(
        (layer + 1) * .2,
        _denseCupMoves((layer + 1) * .2, layer, open),
      ),
  ];
  return Toolpath(
    layers,
    60,
    layers.fold(0, (count, layer) => count + layer.segments.length),
  );
}

List<List<double>> _denseCupMoves(double z, int layer, bool open) => [
  // The cavity extends above the dense infill. Removing the upper layers
  // with the range control exposes the infill from above.
  _extrusion(100, 101, 100, 155, z, 1),
  _extrusion(100, 155, 156, 155, z, 1),
  _extrusion(156, 155, 156, 101, z, 1),
  if (open) ...[
    _extrusion(156, 101, 151, 101, z, 1),
    _extrusion(105, 101, 100, 101, z, 1),
  ] else
    _extrusion(156, 101, 100, 101, z, 1),
  if (layer < _denseInfillLayers)
    for (var row = 0; row < 108; row++)
      if (layer.isEven)
        _extrusion(103, 104 + row * .45, 153, 104 + row * .45, z, 2)
      else
        _extrusion(104 + row * .45, 104, 104 + row * .45, 152, z, 2),
];

// A closed curved part with short, noncollinear perimeter moves and long
// interior roads exercises depth ordering across a strip boundary. The changing
// radius also tests contact between neighboring deposited layers.
Toolpath _curvedWall(int facets, {bool open = false, double seamGap = 0}) {
  const layerCount = 33;
  final layers = <ToolpathLayer>[];
  for (var layer = 0; layer < layerCount; layer++) {
    final z = (layer + 1) * .2;
    final radius = 15 - 1.8 * math.exp(-math.pow((layer - 18) / 6, 2));
    final moves = <List<double>>[];
    for (final (r, role) in [(radius, 2.0), (radius - .4, 1.0)]) {
      for (var i = 0; i < facets; i++) {
        final a = i * 2 * math.pi / facets;
        // Some slicers stop just short of the starting point. The deposited
        // roads still meet because the gap is much smaller than the width.
        final b = i == facets - 1 && seamGap > 0
            ? 2 * math.pi - seamGap / r
            : ((i + 1) % facets) * 2 * math.pi / facets;
        // Leave an actual opening in both perimeters facing the camera at
        // zero yaw. The closed fixture has the same path and layer heights.
        if (open &&
            ((i + .5) * 2 * math.pi / facets - 1.5 * math.pi).abs() < .3) {
          continue;
        }
        // Variable-width outer walls may have the same continuous path
        // through a change in width, including a seam elsewhere in the loop.
        final width =
            seamGap > 0 &&
                role == 2 &&
                layer.isEven &&
                i >= facets ~/ 3 &&
                i < 2 * facets ~/ 3
            ? .40
            : .42;
        moves.add(
          _extrusion(
            128 + r * math.cos(a),
            128 + r * math.sin(a),
            128 + r * math.cos(b),
            128 + r * math.sin(b),
            z,
            role,
            width: width,
          ),
        );
      }
    }
    final infillRadius = radius - .9;
    final direction = layer.isEven ? .4 : -.4;
    for (var d = -infillRadius + .4; d < infillRadius - .4; d += .6) {
      final span = math.sqrt(infillRadius * infillRadius - d * d);
      Offset point(double x) => Offset(
        128 + x * math.cos(direction) - d * math.sin(direction),
        128 + x * math.sin(direction) + d * math.cos(direction),
      );
      final start = point(-span), end = point(span);
      moves.add(
        _extrusion(
          start.dx,
          start.dy,
          end.dx,
          end.dy,
          z,
          layer.isEven ? 4 : 5,
          width: .42,
        ),
      );
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return Toolpath(
    layers,
    60,
    layers.fold(0, (count, layer) => count + layer.segments.length),
  );
}

Future<({int wall, int interior, int infill, int total, int top})>
_curvedWallSamples(
  WidgetTester tester,
  StudioController controller, {
  required double zoom,
  required double pitch,
  required double topZ,
}) async {
  final size = tester.getSize(canvasFinder);
  final center = Offset(size.width / 2, size.height * .6);
  final mm =
      math.min(
        (size.width - 36) / controller.printer.bed,
        (size.height - 36) / controller.printer.depth,
      ) *
      .8 *
      zoom;
  // Stay inside the central section of the near wall, away from its actual
  // silhouette and open top. The top is sampled separately at its center.
  final sample = Rect.fromLTRB(
    center.dx - 11 * mm,
    center.dy - ((topZ - 1.1) * math.cos(pitch) - 13.5 * math.sin(pitch)) * mm,
    center.dx + 11 * mm,
    center.dy - (1.0 * math.cos(pitch) - 13.5 * math.sin(pitch)) * mm,
  );
  final topSample = Rect.fromCenter(
    center: center - Offset(0, topZ * math.cos(pitch) * mm),
    width: 10 * mm,
    height: 8 * math.sin(pitch) * mm,
  );
  final transform = viewer(tester).transformationController!.value;
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(_captureRatio)
      ..transform(transform.storage);
    drawing(tester).paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * _captureRatio).round(),
      (size.height * _captureRatio).round(),
    );
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      // Cyan outer walls always have R < G < B. Any reversed channel pair
      // can reveal a yellow, red or green interior road, even when shaded.
      bool interior(int i) =>
          bytes.getUint8(i) > bytes.getUint8(i + 1) ||
          bytes.getUint8(i + 1) > bytes.getUint8(i + 2);
      bool infill(int i) {
        final r = bytes.getUint8(i), g = bytes.getUint8(i + 1);
        final b = bytes.getUint8(i + 2);
        return (r > b && b > g) || (g > b && b > r);
      }

      var wall = 0, foreign = 0, exposedInfill = 0, total = 0, top = 0;
      for (
        var y = (sample.top * _captureRatio).ceil();
        y < (sample.bottom * _captureRatio).floor();
        y++
      ) {
        for (
          var x = (sample.left * _captureRatio).ceil();
          x < (sample.right * _captureRatio).floor();
          x++
        ) {
          final i = 4 * (y * image.width + x);
          if (bytes.getUint8(i + 2) - bytes.getUint8(i) > 30) wall++;
          if (interior(i)) foreign++;
          if (infill(i)) exposedInfill++;
          total++;
        }
      }
      for (
        var y = (topSample.top * _captureRatio).ceil();
        y < (topSample.bottom * _captureRatio).floor();
        y++
      ) {
        for (
          var x = (topSample.left * _captureRatio).ceil();
          x < (topSample.right * _captureRatio).floor();
          x++
        ) {
          if (infill(4 * (y * image.width + x))) top++;
        }
      }
      return (
        wall: wall,
        interior: foreign,
        infill: exposedInfill,
        total: total,
        top: top,
      );
    } finally {
      image.dispose();
      picture.dispose();
    }
  }))!;
}

Offset _nearWallCenter(Rect viewport) =>
    Offset(viewport.center.dx, viewport.top + viewport.height * .6);

Future<void> _orbitNearWall(WidgetTester tester, {double yaw = 0}) => orbit(
  tester,
  PointerDeviceKind.touch,
  // The starting yaw is .55 rad and the setup drag contributes 35 pixels.
  delta: Offset((yaw - .55) / .008 - 35, -150),
);

Future<void> _zoomAtNearWallCenter(WidgetTester tester) async {
  final viewport = tester.getRect(find.byType(InteractiveViewer));
  final mouse = TestPointer(41, PointerDeviceKind.mouse);
  await tester.sendEventToBinding(mouse.hover(_nearWallCenter(viewport)));
  await tester.sendEventToBinding(mouse.scroll(const Offset(0, -600)));
  await tester.pumpAndSettle();
}

Future<void> _zoomToNearWall(
  WidgetTester tester, {
  required bool oblique,
}) async {
  await _orbitNearWall(tester, yaw: oblique ? .83 : 0);
  await _zoomAtNearWallCenter(tester);
}

Future<List<int>> _nearWallChroma(
  WidgetTester tester, {
  Size sampleSize = const Size(140, 80),
}) async {
  final capture = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_previewCapture),
  );
  final viewport = tester
      .getRect(find.byType(InteractiveViewer))
      .shift(-capture.localToGlobal(Offset.zero));
  final sample = Rect.fromCenter(
    center: _nearWallCenter(viewport),
    width: sampleSize.width,
    height: sampleSize.height,
  );
  return (await tester.runAsync(() async {
    final image = await capture.toImage(pixelRatio: _captureRatio);
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      final chroma = <int>[];
      for (
        var y = (sample.top * _captureRatio).ceil();
        y < (sample.bottom * _captureRatio).floor();
        y++
      ) {
        for (
          var x = (sample.left * _captureRatio).ceil();
          x < (sample.right * _captureRatio).floor();
          x++
        ) {
          final index = 4 * (y * image.width + x);
          chroma.add(bytes.getUint8(index) - bytes.getUint8(index + 2));
        }
      }
      return chroma;
    } finally {
      image.dispose();
    }
  }))!;
}

bool _wallPixel(int chroma) => chroma > _roadChromaThreshold;
bool _infillPixel(int chroma) => chroma < -_roadChromaThreshold;

Future<Uint8List> _previewPixels(WidgetTester tester) async {
  final size = tester.getSize(canvasFinder);
  final painter = drawing(tester);
  final transform = viewer(tester).transformationController!.value;
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..clipRect(Offset.zero & size)
      ..transform(transform.storage);
    painter.paint(canvas, size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      size.width.round(),
      size.height.round(),
    );
    try {
      final data = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
      picture.dispose();
    }
  }))!;
}

Future<void> _selectPreviewColor(WidgetTester tester, String mode) async {
  await tester.tap(find.byType(DropdownButton<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text(mode).last);
  await tester.pumpAndSettle();
}

void main() {
  final ios = TargetPlatformVariant({TargetPlatform.iOS});

  for (final wallsFirst in [true, false]) {
    testWidgets(
      '3D shallow view occludes deep infill behind closed fallback walls '
      '(${wallsFirst ? 'walls first' : 'infill first'})',
      (tester) async {
        final c = await preview(
          tester,
          path: _wallAndInfill(open: true, wallsFirst: wallsFirst),
        );
        await _zoomToNearWall(tester, oblique: false);
        final open = (await _nearWallChroma(tester)).where(_infillPixel).length;
        expect(open, greaterThan(100), reason: 'Infill at a real opening');

        c.toolpath = _wallAndInfill(open: false, wallsFirst: wallsFirst);
        c.setPreviewLayer(c.previewLayer);
        await tester.pumpAndSettle();
        final closed = await _nearWallChroma(tester);
        expect(
          closed.where(_wallPixel).length,
          greaterThan(100),
          reason: 'Near wall in the sample',
        );
        expect(closed.where(_infillPixel).length, lessThan(open / 20));

        c.setPreviewRange(1, 1);
        await tester.pumpAndSettle();
        final clipped = await _nearWallChroma(tester);
        expect(
          clipped.where(_infillPixel).length,
          greaterThan(100),
          reason: 'Infill at the layer cut',
        );
      },
      variant: ios,
    );
  }

  for (final mixedDetail in [false, true]) {
    testWidgets('3D shallow view keeps same-layer infill behind the near wall '
        '(${mixedDetail ? 'mixed detail' : 'fully meshed'})', (tester) async {
      final c = await preview(
        tester,
        path: _sameLayerWall(infill: false, mixedDetail: mixedDetail),
      );
      await _zoomToNearWall(tester, oblique: true);
      final wall = await _nearWallChroma(tester);
      expect(wall.where(_wallPixel).length, greaterThan(100));

      c.toolpath = _sameLayerWall(infill: true, mixedDetail: mixedDetail);
      c.setPreviewLayer(c.previewLayer);
      await tester.pumpAndSettle();
      final withInfill = await _nearWallChroma(tester);
      var overlaps = 0, exposed = 0;
      for (var i = 0; i < wall.length; i++) {
        if (!_infillPixel(withInfill[i])) continue;
        if (_wallPixel(wall[i])) {
          overlaps++;
        } else {
          exposed++;
        }
      }
      expect(exposed, greaterThan(100), reason: 'Infill above the near wall');
      expect(overlaps, lessThan(25), reason: 'Infill within the near wall');
    }, variant: ios);
  }

  for (final oblique in [false, true]) {
    testWidgets('Dense 3D preview preserves wall occlusion and cut visibility '
        '(${oblique ? 'oblique' : 'straight-on'})', (tester) async {
      final closed = _denseCup(open: false);
      final open = _denseCup(open: true);
      final c = await preview(tester, path: closed);
      await _orbitNearWall(tester, yaw: oblique ? .83 : 0);

      Future<List<int>> sample(Toolpath path, int lastLayer) async {
        c.toolpath = path;
        c.setPreviewRange(0, lastLayer);
        await tester.pumpAndSettle();
        return _nearWallChroma(tester, sampleSize: const Size(240, 260));
      }

      for (final closeUp in [false, true]) {
        if (closeUp) {
          await _zoomAtNearWallCenter(tester);
          expect(
            viewer(tester).transformationController!.value.getMaxScaleOnAxis(),
            greaterThan(6),
          );
        }
        final view = closeUp ? 'close-up' : 'overview';
        final closedPixels = await sample(closed, closed.layers.length - 1);
        final openPixels = await sample(open, open.layers.length - 1);
        final cutPixels = await sample(closed, _denseInfillLayers - 1);
        final opening = openPixels.where(_infillPixel).length;
        expect(
          closedPixels.where(_wallPixel).length,
          greaterThan(100),
          reason: '$view shows the near wall',
        );
        expect(opening, greaterThan(100), reason: '$view shows the opening');
        expect(
          closedPixels.where(_infillPixel).length,
          0,
          reason: '$view hides deep infill behind the wall',
        );
        expect(
          cutPixels.where(_infillPixel).length,
          greaterThan(100),
          reason: '$view reveals infill at the layer cut',
        );
      }
    }, variant: ios);
  }

  testWidgets('Dense 3D preview hides deep infill behind the rear wall', (
    tester,
  ) async {
    await preview(tester, path: _denseCup(open: false));
    for (final (angle, zoom) in [(180, 5.0), (135, 1.0), (150, 5.0)]) {
      await tester.tap(find.byTooltip('Reset view'));
      await tester.pumpAndSettle();
      await _orbitNearWall(tester, yaw: angle * math.pi / 180);
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final anchor = _nearWallCenter(viewport) - viewport.topLeft;
      viewer(tester).transformationController!.value = Matrix4.identity()
        ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
        ..scaleByDouble(zoom, zoom, 1, 1)
        ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
      await tester.pumpAndSettle();
      final pixels = await _nearWallChroma(
        tester,
        sampleSize: const Size(270, 250),
      );
      final view = 'Yaw $angle° at $zoom× zoom';
      expect(pixels.where(_wallPixel).length, greaterThan(100), reason: view);
      expect(pixels.where(_infillPixel).length, 0, reason: view);
    }
  }, variant: ios);

  testWidgets(
    '3D overview orbit and cache invalidation match a fresh preview',
    (tester) async {
      final closed = _curvedWall(64);
      final open = _curvedWall(64, open: true);
      const filamentColor = Color(0xffcc3377);

      Future<StudioController> atCamera(Toolpath path) async {
        await tester.pumpWidget(const SizedBox.shrink());
        final c = await preview(
          tester,
          path: path,
          configure: (c) => c
            ..plates = List.generate(6, (i) => 'Plate ${i + 1}')
            ..activePlate = 4,
        );
        await _orbitNearWall(tester);
        final size = tester.getSize(canvasFinder);
        final anchor = Offset(size.width / 2, size.height * .6);
        // A fully contained part with narrow, planar roads at overview detail.
        // This allows its world-space geometry to be reused during the orbit.
        viewer(tester).transformationController!.value = Matrix4.identity()
          ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
          ..scaleByDouble(4, 4, 4, 1)
          ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
        await tester.pumpAndSettle();
        return c;
      }

      Future<void> orbitAtZoom() =>
          orbit(tester, PointerDeviceKind.touch, delta: const Offset(-25, 8));

      final warm = await atCamera(closed);
      final beforeOrbit = await _previewPixels(tester);
      await orbitAtZoom();
      final snapshots = <Uint8List>[await _previewPixels(tester)];
      await _selectPreviewColor(tester, 'Filament');
      snapshots.add(await _previewPixels(tester));
      warm.setFilamentColor(0, filamentColor);
      await tester.pumpAndSettle();
      snapshots.add(await _previewPixels(tester));
      await _selectPreviewColor(tester, 'Speed');
      snapshots.add(await _previewPixels(tester));
      warm.setPreviewRange(3, 21);
      await tester.pumpAndSettle();
      snapshots.add(await _previewPixels(tester));
      warm.toolpath = open;
      warm.setPreviewRange(3, 21);
      await tester.pumpAndSettle();
      snapshots.add(await _previewPixels(tester));
      final changedViews = [beforeOrbit, ...snapshots];
      for (var i = 1; i < changedViews.length; i++) {
        final previous = changedViews[i - 1], next = changedViews[i];
        expect(next.length, previous.length);
        var changedPixels = 0;
        for (var byte = 0; byte < next.length; byte += 4) {
          if (previous[byte] != next[byte] ||
              previous[byte + 1] != next[byte + 1] ||
              previous[byte + 2] != next[byte + 2] ||
              previous[byte + 3] != next[byte + 3]) {
            changedPixels++;
          }
        }
        expect(
          changedPixels,
          greaterThan(20),
          reason: 'Checkpoint ${i - 1} visibly changes the preview',
        );
      }

      // Create an independent viewer at exactly the same camera and detail
      // bucket. Its placeholder geometry warms a different cache. Assign the
      // desired toolpath only after all settings have been applied, so the
      // first paint of that geometry builds its cache with the new settings.
      for (final (index, settings) in [
        (closed, 'Line type', false, 0, 32),
        (closed, 'Filament', false, 0, 32),
        (closed, 'Filament', true, 0, 32),
        (closed, 'Speed', true, 0, 32),
        (closed, 'Speed', true, 3, 21),
        (open, 'Speed', true, 3, 21),
      ].indexed) {
        final (path, mode, recolor, first, last) = settings;
        final fresh = await atCamera(_roads([128]));
        await orbitAtZoom();
        if (mode != 'Line type') await _selectPreviewColor(tester, mode);
        if (recolor) fresh.setFilamentColor(0, filamentColor);
        fresh.toolpath = path;
        fresh.setPreviewRange(first, last);
        await tester.pumpAndSettle();
        final pixels = await _previewPixels(tester);
        expect(
          listEquals(snapshots[index], pixels),
          isTrue,
          reason: 'Warm and fresh preview pixels agree at checkpoint $index',
        );
      }
    },
    variant: ios,
  );

  for (final (facets, seamGap) in [(32, 0.0), (96, 0.0), (96, .04)]) {
    final seam = seamGap > 0
        ? ' with a $seamGap mm seam gap and varying width'
        : '';
    final description =
        '3D curved $facets-facet wall$seam stays opaque while orbiting';
    testWidgets(description, (tester) async {
      final closed = _curvedWall(facets, seamGap: seamGap);
      final c = await preview(tester, path: closed);
      for (final zoom in [2.0, 10.0]) {
        await tester.tap(find.byTooltip('Reset view'));
        await tester.pumpAndSettle();
        await _orbitNearWall(tester);
        final viewport = tester.getRect(find.byType(InteractiveViewer));
        final anchor = _nearWallCenter(viewport) - viewport.topLeft;
        viewer(tester).transformationController!.value = Matrix4.identity()
          ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
          ..scaleByDouble(zoom, zoom, zoom, 1)
          ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
        await tester.pumpAndSettle();
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(InteractiveViewer)),
        );
        await gesture.moveBy(const Offset(35, 0));
        await tester.pump();
        var yaw = .28, pitch = .05;
        for (final (nextYaw, nextPitch) in [
          (0.0, .05),
          (.07, .05),
          (.45, .05),
          (.83, .08),
          (1.33, .15),
          (3.45, .05),
          // Orbit directly across the start/end seam on the +X side.
          (4.65, .05),
          (1.5 * math.pi, .05),
          (4.78, .08),
        ]) {
          await gesture.moveBy(
            Offset((nextYaw - yaw) / .008, (nextPitch - pitch) / .008),
          );
          await tester.pump();
          yaw = nextYaw;
          pitch = nextPitch;
          final pixels = await _curvedWallSamples(
            tester,
            c,
            zoom: zoom,
            pitch: pitch,
            topZ: 6.6,
          );
          final view = '$facets facets$seam, $zoom×, yaw $yaw, pitch $pitch';
          expect(pixels.interior, 0, reason: '$view shows no interior pixels');
          expect(pixels.wall, pixels.total, reason: '$view shows opaque walls');
          expect(
            pixels.top,
            greaterThan(20),
            reason: '$view shows the cut surface',
          );
        }
        await gesture.up();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byTooltip('Reset view'));
      await tester.pumpAndSettle();
      await _orbitNearWall(tester);
      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final anchor = _nearWallCenter(viewport) - viewport.topLeft;
      viewer(tester).transformationController!.value = Matrix4.identity()
        ..translateByDouble(anchor.dx, anchor.dy, 0, 1)
        ..scaleByDouble(10, 10, 10, 1)
        ..translateByDouble(-anchor.dx, -anchor.dy, 0, 1);
      c.toolpath = _curvedWall(facets, open: true, seamGap: seamGap);
      c.setPreviewLayer(32);
      await tester.pumpAndSettle();
      final opened = await _curvedWallSamples(
        tester,
        c,
        zoom: 10,
        pitch: .05,
        topZ: 6.6,
      );
      expect(
        opened.infill,
        greaterThan(opened.total * .1),
        reason: 'Infill at a physical opening',
      );
      c.toolpath = closed;
      c.setPreviewRange(0, 22);
      await tester.pumpAndSettle();
      final cut = await _curvedWallSamples(
        tester,
        c,
        zoom: 10,
        pitch: .05,
        topZ: 4.6,
      );
      expect(cut.interior, 0, reason: 'Infill remains hidden behind the wall');
      expect(cut.wall, cut.total, reason: 'The cut preserves the near wall');
      expect(
        cut.top,
        greaterThan(100),
        reason: 'Infill remains visible at an intermediate layer cut',
      );
    }, variant: ios);
  }

  testWidgets('3D shallow view occludes a ramp that crosses layer heights', (
    tester,
  ) async {
    final c = await preview(
      tester,
      path: const Toolpath(
        [
          ToolpathLayer(.4, [
            [118, 125, .4, 138, 125, .4, .45, 1, 0, 60],
          ]),
          ToolpathLayer(.6, [
            [120, 129, .12, 136, 129, .6, .45, 2, 0, 60],
          ]),
        ],
        60,
        2,
      ),
    );
    await _zoomToNearWall(tester, oblique: true);
    final composite = await _nearWallChroma(tester);
    c.setPreviewRange(0, 0);
    await tester.pumpAndSettle();
    final wall = await _nearWallChroma(tester);
    c.setPreviewRange(1, 1);
    await tester.pumpAndSettle();
    final ramp = await _nearWallChroma(tester);

    // Sample the projected intersection of the independently rendered roads.
    // The ramp is farther from the camera even though it ends in a higher layer.
    var intersection = 0, leaks = 0;
    for (var i = 0; i < wall.length; i++) {
      if (!_wallPixel(wall[i]) || !_infillPixel(ramp[i])) continue;
      intersection++;
      if (_infillPixel(composite[i])) leaks++;
    }
    expect(
      intersection,
      greaterThan(50),
      reason: 'Ramp intersects the wall in projection',
    );
    expect(
      leaks,
      lessThan(intersection / 20),
      reason: 'Near wall occludes the ramp',
    );
  }, variant: ios);

  for (final mode in ['Top view', '3D']) {
    testWidgets('$mode projects the road width with the road spacing', (
      tester,
    ) async {
      const spacing = 1.5;
      await preview(tester, path: _parallelRoads(spacing));
      final bands = _roadBands(
        await _zoomToRoads(
          tester,
          mode,
          orbitDelta: mode == '3D' ? const Offset(0, 150) : null,
        ),
      );
      expect(bands, hasLength(2));
      final (first, second) = (bands[0], bands[1]);
      final projectedSpacing =
          (second.start + second.end - first.start - first.end) / 2;
      for (final band in bands) {
        // A near-overhead view isolates the footprint. Its width and parallel
        // road spacing scale together at the same projection and zoom.
        expect(
          (band.end - band.start) / projectedSpacing,
          closeTo(.4 / spacing, .055),
        );
      }
    }, variant: ios);

    testWidgets('$mode shows the seam between adjacent same-color roads', (
      tester,
    ) async {
      await preview(tester, path: _parallelRoads(.37));
      final profile = await _zoomToRoads(tester, mode);
      final bands = _roadBands(profile);
      expect(bands, isNotEmpty);
      final start = bands.first.start;
      final span = bands.last.end - start;
      expect(span, greaterThan(8));
      List<int> across(double from, double to) => profile.sublist(
        start + (span * from).floor(),
        start + (span * to).ceil(),
      );
      final firstRoad = across(.12, .4).reduce(math.max);
      final seam = across(.4, .6).reduce(math.min);
      final secondRoad = across(.6, .88).reduce(math.max);
      expect(math.min(firstRoad, secondRoad) - seam, greaterThan(14));
    }, variant: ios);

    testWidgets('$mode keeps a collinear extrusion continuous across moves', (
      tester,
    ) async {
      final c = await preview(tester, path: _roads([128]));
      final continuous = await _zoomToRoads(tester, mode);
      final band = _roadBands(continuous).single;

      c.toolpath = _roads([128], split: true);
      c.setPreviewLayer(0);
      await tester.pumpAndSettle();
      final splitAtCenter = await _renderedRoadChroma(tester);
      final margin = (band.end - band.start) ~/ 4;
      final maximumDifference = [
        for (var y = band.start + margin; y < band.end - margin; y++)
          (continuous[y] - splitAtCenter[y]).abs(),
      ].reduce(math.max);
      expect(maximumDifference, lessThanOrEqualTo(12));
    }, variant: ios);
  }

  testWidgets('3D preserves widths and roles across near-planar moves', (
    tester,
  ) async {
    await preview(
      tester,
      path: const Toolpath(
        [
          ToolpathLayer(.2, [
            [112, 128, .1999974, 124, 128, .1999992, .4, 1, 0, 60],
            [124, 128, .1999992, 132, 128, .200001, .8, 1, 0, 60],
            [132, 128, .200001, 144, 128, .2000026, .8, 2, 0, 60],
          ]),
        ],
        60,
        3,
      ),
    );
    final wideProfile = await _zoomToRoads(
      tester,
      '3D',
      orbitDelta: const Offset(-103.75, 150),
    );
    final narrowProfile = await _renderedRoadChroma(
      tester,
      horizontalOffset: -115,
    );
    final infillProfile = await _renderedRoadChroma(
      tester,
      horizontalOffset: 115,
    );
    final narrow = _roadBands(narrowProfile).single;
    final wide = _roadBands(wideProfile).single;
    expect(
      wide.end - wide.start,
      greaterThan(1.6 * (narrow.end - narrow.start)),
    );
    expect(infillProfile.where(_infillPixel).length, greaterThan(8));
  }, variant: ios);

  testWidgets('3D shows the height of the extruded road at a shallow angle', (
    tester,
  ) async {
    final thick = _roads([128], z: .3, width: .6);
    final c = await preview(tester, path: thick);
    await _zoomToRoads(tester, '3D');
    await orbit(tester, PointerDeviceKind.touch, delta: const Offset(0, -150));
    final thickBand = _roadBands(await _renderedRoadChroma(tester)).single;

    // Keep the road's top and width fixed. A previous layer 0.1 mm below
    // its top gives the visible extrusion a thinner cross section.
    final previous = _roads([128], z: .2, width: .6);
    c.toolpath = Toolpath([...previous.layers, ...thick.layers], 2, 2);
    c.setPreviewRange(1, 1);
    await tester.pumpAndSettle();
    final thinBand = _roadBands(await _renderedRoadChroma(tester)).single;

    expect(
      thickBand.end - thickBand.start,
      greaterThan((thinBand.end - thinBand.start) * 1.6),
    );
  }, variant: ios);

  testWidgets('3D lights opposing flanks differently after orbiting', (
    tester,
  ) async {
    await preview(tester, path: _roads([128], z: .3, width: .6));
    await _zoomToRoads(tester, '3D');
    await orbit(tester, PointerDeviceKind.touch, delta: const Offset(0, -150));

    double meanFlankChroma(List<int> profile) {
      final band = _roadBands(profile).single;
      final margin = (band.end - band.start) ~/ 4;
      final flank = profile.sublist(band.start + margin, band.end - margin);
      expect(flank.length, greaterThanOrEqualTo(3));
      return flank.reduce((a, b) => a + b) / flank.length;
    }

    final nearSide = meanFlankChroma(await _renderedRoadChroma(tester));
    // Orbit about half a turn around the vertical axis at the same pitch.
    await orbit(tester, PointerDeviceKind.touch, delta: const Offset(393, 0));
    final farSide = meanFlankChroma(await _renderedRoadChroma(tester));
    expect((nearSide - farSide).abs(), greaterThan(8));
  }, variant: ios);

  testWidgets('3D depth orders a narrow vertical move at a road crossing', (
    tester,
  ) async {
    final c = await preview(
      tester,
      path: const Toolpath(
        [
          ToolpathLayer(.4, [
            [120, 128, .4, 136, 128, .4, .7, 1, 0, 50],
          ]),
          ToolpathLayer(.8, [
            [128, 128, .2, 128, 128, .8, .14, 2, 0, 50],
          ]),
        ],
        1,
        2,
      ),
    );
    c.setPreviewRange(0, 0);
    final alone = await _zoomToRoads(tester, '3D');
    final horizontal = _roadBands(alone).single;

    c.setPreviewRange(0, 1);
    await tester.pumpAndSettle();
    final crossing = await _renderedRoadChroma(tester);
    // At the center column cyan pixels have negative red-minus-blue chroma.
    // The thin riser should be visible in front of the thicker yellow road.
    final foreground = crossing.sublist(horizontal.start, horizontal.end);
    expect(foreground.where((chroma) => chroma < -20).length, greaterThan(1));
  }, variant: ios);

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
        expect(await _visibleRoleColors(tester, palette), palette);
        expect(find.text('Layers 1–3 / 3'), findsOneWidget);
        await tester.dragFrom(bottom, slider.center - bottom, kind: kind);
        await tester.pumpAndSettle();
        expect(c.previewFirstLayer, 1);
        expect(c.previewLayer, 2);
        expect(await _visibleRoleColors(tester, palette), {0x56c8e8, 0xbd83ea});
        expect(find.text('Layers 2–3 / 3'), findsOneWidget);
        await tester.dragFrom(top, slider.center - top, kind: kind);
        await tester.pumpAndSettle();
        expect(c.previewFirstLayer, 1);
        expect(c.previewLayer, 1);
        expect(await _visibleRoleColors(tester, palette), {0x56c8e8});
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
        expect(await _visibleRoleColors(tester, palette), palette);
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
      final toolbar = _toolbar(tester);
      final pixels = await _renderedPreviewPixels(tester);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '3D'))
            .selected,
        isTrue,
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(InteractiveViewer)),
        kind: kind,
      );
      await gesture.moveBy(const Offset(35, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(90, 40));
      await tester.pump();
      expect(drawing(tester), same(initial));
      expect(_toolbar(tester), same(toolbar));
      expect(
        _changedRoadPixels(pixels, await _renderedPreviewPixels(tester)),
        greaterThan(20),
        reason: 'Roads rotate before the pointer is released',
      );
      await gesture.up();
      await tester.pumpAndSettle();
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
      expect(listEquals(pixels, await _renderedPreviewPixels(tester)), isTrue);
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
      final toolbar = _toolbar(tester);
      final initialPixels = await _renderedPreviewPixels(tester);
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
      expect(drawing(tester), same(initialDrawing));
      expect(_toolbar(tester), same(toolbar));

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
      controller.value = Matrix4.identity();
      await tester.pumpAndSettle();
      expect(
        listEquals(initialPixels, await _renderedPreviewPixels(tester)),
        isTrue,
        reason: 'Mouse panning preserves the camera orientation',
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({TargetPlatform.android}));

    testWidgets('$mode mouse wheel zoom stays anchored at the cursor', (
      tester,
    ) async {
      await preview(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, mode));
      await tester.pumpAndSettle();
      final initialDrawing = drawing(tester);
      final toolbar = _toolbar(tester);
      final initialPixels = await _renderedPreviewPixels(tester);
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
      expect(drawing(tester), same(initialDrawing));
      expect(_toolbar(tester), same(toolbar));
      controller.value = Matrix4.identity();
      await tester.pumpAndSettle();
      expect(
        listEquals(initialPixels, await _renderedPreviewPixels(tester)),
        isTrue,
        reason: 'Wheel zoom preserves the camera orientation',
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant({TargetPlatform.android}));
  }
  testWidgets('pinch, layer slider and top view preserve independent controls', (
    tester,
  ) async {
    final c = await preview(tester), initial = drawing(tester);
    final initialPixels = await _renderedPreviewPixels(tester);
    final toolbar = _toolbar(tester);
    await orbit(tester, PointerDeviceKind.touch);
    final rotatedPixels = await _renderedPreviewPixels(tester);
    expect(_changedRoadPixels(initialPixels, rotatedPixels), greaterThan(20));
    expect(drawing(tester), same(initial));
    expect(_toolbar(tester), same(toolbar));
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
    expect(drawing(tester), same(initial));
    expect(_toolbar(tester), same(toolbar));
    final zoomedPixels = await _renderedPreviewPixels(tester);
    final transform = viewer(tester).transformationController!;
    transform.value = Matrix4.identity();
    await tester.pumpAndSettle();
    expect(
      listEquals(rotatedPixels, await _renderedPreviewPixels(tester)),
      isTrue,
      reason: 'Pinching preserves the camera orientation',
    );
    transform.value = matrix;
    await tester.pumpAndSettle();
    final slider = tester.getRect(find.byType(RangeSlider));
    final top = Offset(slider.center.dx, slider.top + 24);
    await tester.dragFrom(top, slider.center - top);
    await tester.pumpAndSettle();
    expect(c.previewLayer, lessThan(3));
    expect(viewer(tester).transformationController!.value, matrix);
    c.setPreviewLayer(3);
    await tester.pumpAndSettle();
    expect(
      listEquals(zoomedPixels, await _renderedPreviewPixels(tester)),
      isTrue,
    );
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
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '3D')).selected,
      isTrue,
    );
    // Dragging with a finger rotates the build plate again immediately.
    final beforeOrbit = drawing(tester);
    final beforeOrbitPixels = await _renderedPreviewPixels(tester);
    final orbitToolbar = _toolbar(tester);
    await orbit(tester, PointerDeviceKind.touch);
    expect(drawing(tester), same(beforeOrbit));
    expect(_toolbar(tester), same(orbitToolbar));
    expect(
      _changedRoadPixels(
        beforeOrbitPixels,
        await _renderedPreviewPixels(tester),
      ),
      greaterThan(20),
    );
    await tester.tap(find.byTooltip('Reset view'));
    await tester.pumpAndSettle();
    expect(
      listEquals(initialPixels, await _renderedPreviewPixels(tester)),
      isTrue,
    );
    expect(viewer(tester).transformationController!.value, Matrix4.identity());
    expect(tester.takeException(), isNull);
  });
}
