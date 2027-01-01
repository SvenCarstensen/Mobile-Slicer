import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/layer_events.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

const _channel = MethodChannel('plate_studio/toolpath_gpu');
final _texture = find.byKey(const Key('toolpath-gpu-texture'));
final _loading = find.byKey(const Key('toolpath-gpu-loading'));
final _viewer = find.byType(InteractiveViewer);
final _mobile = TargetPlatformVariant({
  TargetPlatform.iOS,
  TargetPlatform.android,
});

class _GpuHost {
  _GpuHost(WidgetTester tester, {this.respond}) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      if (respond != null) return respond!(call);
      return success(call);
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  final FutureOr<Object?> Function(MethodCall)? respond;
  final calls = <MethodCall>[];
  int _nextId = 40;

  Object? success(MethodCall call) => switch (call.method) {
    'create' => _nextId++,
    'meshBudget' => 256 * 1024 * 1024,
    'upload' || 'render' => true,
    'dispose' => null,
    _ => throw StateError('Unexpected GPU method ${call.method}'),
  };

  List<Map<Object?, Object?>> arguments(String method) => [
    for (final call in calls)
      if (call.method == method) call.arguments as Map<Object?, Object?>,
  ];
}

class _Studio extends StudioController {
  List<Color> palette = [const Color(0xffc549df)];
  List<LayerEvent> events = [];

  @override
  List<Color> get filamentColors => palette;
  @override
  List<LayerEvent> get layerEvents => events;

  void setPalette(Color color) {
    palette = [color];
    notifyListeners();
  }
}

// Four layers of distinct roads with two roles, several speeds and one travel
// far outside the deposited material. Every layer fits the GPU mesh budget.
Toolpath _path({int roads = 400, double xOffset = 0}) {
  final layers = [
    for (var layer = 1; layer <= 4; layer++)
      ToolpathLayer(layer * .25, [
        for (var road = 0; road < roads; road++)
          [
            100 + xOffset + (road ~/ 40) * 5,
            112 + (road % 40) * .8,
            layer * .25,
            104 + xOffset + (road ~/ 40) * 5,
            112 + (road % 40) * .8,
            layer * .25,
            .48,
            road.isEven ? 1.0 : 2.0,
            0.0,
            road.isEven ? 40.0 : 180.0,
          ],
        [20, 20, layer * .25, 30, 30, layer * .25, .125 * layer, -1, 0, 100],
      ]),
  ];
  return Toolpath(layers, 60, layers.length * (roads + 1));
}

Future<_Studio> _preview(
  WidgetTester tester, {
  Toolpath? path,
  List<LayerEvent> events = const [],
}) async {
  tester.view.physicalSize = const Size(1800, 1280);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final controller = _Studio()
    ..toolpath = path ?? _path()
    ..events = events
    ..previewLayer = (path?.layers.length ?? 4) - 1;
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (_, _) => ToolpathView(controller: controller),
        ),
      ),
    ),
  );
  return controller;
}

// The mesh is built in a worker isolate. Pump frames while giving the worker
// and the method-channel responses a chance to finish.
Future<void> _until(WidgetTester tester, bool Function() condition) async {
  for (var attempt = 0; attempt < 1500; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail('GPU preview did not reach the expected state');
}

Future<void> _ready(WidgetTester tester) =>
    _until(tester, () => _texture.evaluate().isNotEmpty);

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(const Duration(milliseconds: 170));
  await tester.pumpAndSettle();
}

int _textureId(WidgetTester tester) =>
    tester.widget<Texture>(_texture).textureId;

Wrap _toolbar(WidgetTester tester) => tester.widget<Wrap>(
  find
      .ancestor(
        of: find.widgetWithText(ChoiceChip, '3D'),
        matching: find.byType(Wrap),
      )
      .first,
);

typedef _Point = ({double x, double y, double z});

class _Mesh {
  _Mesh(Map<Object?, Object?> upload)
    : vertices = ByteData.sublistView(upload['vertices'] as Uint8List),
      indices = upload['indices'] as Int32List;

  final ByteData vertices;
  final Int32List indices;

  int get vertexCount => vertices.lengthInBytes ~/ 16;

  _Point point(int vertex) => (
    x: vertices.getFloat32(vertex * 16, Endian.little),
    y: vertices.getFloat32(vertex * 16 + 4, Endian.little),
    z: vertices.getFloat32(vertex * 16 + 8, Endian.little),
  );

  (int, int, int, int) rgba(int vertex) => (
    vertices.getUint8(vertex * 16 + 12),
    vertices.getUint8(vertex * 16 + 13),
    vertices.getUint8(vertex * 16 + 14),
    vertices.getUint8(vertex * 16 + 15),
  );

  Iterable<int> selected(Map<Object?, Object?> frame) => indices.getRange(
    frame['first'] as int,
    (frame['first'] as int) + (frame['count'] as int),
  );
}

_Point _clip(Map<Object?, Object?> frame, _Point point) {
  final matrix = frame['transform'] as Float32List;
  double component(int i) =>
      matrix[i] * point.x +
      matrix[i + 4] * point.y +
      matrix[i + 8] * point.z +
      matrix[i + 12];
  final w = component(3);
  return (x: component(0) / w, y: component(1) / w, z: component(2) / w);
}

Offset _pixel(Map<Object?, Object?> frame, _Point point, Size viewport) {
  final clip = _clip(frame, point);
  return Offset(
    (clip.x + 1) * viewport.width / 2,
    (1 - clip.y) * viewport.height / 2,
  );
}

void _expectPixel(Offset actual, Offset expected) {
  expect(actual.dx, closeTo(expected.dx, .01));
  expect(actual.dy, closeTo(expected.dy, .01));
}

Future<void> _orbit(WidgetTester tester) async {
  final gesture = await tester.startGesture(tester.getCenter(_viewer));
  await gesture.moveBy(const Offset(35, 0));
  await tester.pump();
  await gesture.moveBy(const Offset(90, 40));
  await tester.pump();
  await gesture.up();
  await _settle(tester);
}

Future<void> _chooseColor(WidgetTester tester, String mode) async {
  await tester.tap(find.byType(DropdownButton<String>));
  await _settle(tester);
  await tester.tap(find.text(mode).last);
  await _settle(tester);
}

CustomPainter _underlay(WidgetTester tester) => tester
    .widget<CustomPaint>(
      find.descendant(of: _viewer, matching: find.byType(CustomPaint)),
    )
    .painter!;

// Confirm fallback paints actual roads as well as retaining the controls.
Future<bool> _cpuHasRoadColor(WidgetTester tester) async {
  final painter = _underlay(tester);
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(Canvas(recorder), const Size(600, 600));
    final picture = recorder.endRecording();
    final image = await picture.toImage(600, 600);
    try {
      final pixels = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      for (var i = 0; i < pixels.lengthInBytes; i += 4) {
        final r = pixels.getUint8(i),
            g = pixels.getUint8(i + 1),
            b = pixels.getUint8(i + 2);
        if (r > b + 40 && g > b + 40) return true;
      }
      return false;
    } finally {
      image.dispose();
      picture.dispose();
    }
  }))!;
}

void main() {
  testWidgets(
    'GPU uploads a world-space colored mesh and projects it into the viewport',
    (tester) async {
      final host = _GpuHost(tester);
      final controller = await _preview(tester);
      await _ready(tester);
      final create = host.arguments('create').single;
      final upload = host.arguments('upload').single;
      final frame = host.arguments('render').last;
      final viewport = tester.getSize(_viewer);
      expect(create, {
        'width': (viewport.width * 2).floor(),
        'height': (viewport.height * 2).floor(),
      });
      expect(tester.getRect(_texture), tester.getRect(_viewer));
      expect(upload['id'], _textureId(tester));
      expect(frame['id'], upload['id']);
      final mesh = _Mesh(upload);
      expect(mesh.vertices.lengthInBytes % 16, 0);
      expect(mesh.vertexCount, greaterThan(0));
      expect(mesh.indices.length % 3, 0);
      expect(mesh.indices, isNotEmpty);
      expect(mesh.indices.every((i) => i >= 0 && i < mesh.vertexCount), isTrue);
      // The isolated beads in this fixture must be closed surfaces. An edge
      // belonging to only one triangle would leave a hole through which
      // other material could remain visible.
      final edgeUses = <(int, int), int>{};
      void edge(int a, int b) {
        final key = a < b ? (a, b) : (b, a);
        edgeUses.update(key, (uses) => uses + 1, ifAbsent: () => 1);
      }

      var distinctTriangleVertices = true;
      for (var i = 0; i < mesh.indices.length; i += 3) {
        final a = mesh.indices[i],
            b = mesh.indices[i + 1],
            c = mesh.indices[i + 2];
        distinctTriangleVertices &= a != b && b != c && c != a;
        edge(a, b);
        edge(b, c);
        edge(c, a);
      }
      expect(distinctTriangleVertices, isTrue);
      expect(edgeUses.values.every((uses) => uses == 2), isTrue);
      expect(frame['first'], 0);
      expect(frame['count'], mesh.indices.length);
      expect(upload['travels'], isA<Float32List>());
      expect(upload['travels'], [
        for (var layer = 1; layer <= 4; layer++) ...[
          20.0,
          20.0,
          layer * .25,
          30.0,
          30.0,
          layer * .25,
          .125 * layer,
        ],
      ]);
      expect(frame['travelFirst'], 0);
      expect(frame['travelCount'], 0);
      final matrix = frame['transform'] as Float32List;
      expect(matrix, hasLength(16));
      expect(matrix.every((n) => n.isFinite), isTrue);

      var validVertices = true, hasYellow = false, hasCyan = false;
      for (var i = 0; i < mesh.vertexCount; i++) {
        final p = mesh.point(i);
        final (r, g, b, a) = mesh.rgba(i);
        final depth = _clip(frame, p).z;
        validVertices &=
            p.x.isFinite &&
            p.y.isFinite &&
            p.z.isFinite &&
            p.x >= 99 &&
            p.x <= 150 &&
            p.y >= 111 &&
            p.y <= 144 &&
            p.z >= -.01 &&
            p.z <= 1.01 &&
            depth >= 0 &&
            depth <= 1 &&
            a == 255;
        hasYellow |= r > b + 30 && g > b + 30;
        hasCyan |= b > r + 30 && g > r + 30;
      }
      expect(
        validVertices,
        isTrue,
        reason:
            'finite, opaque deposited material inside the native depth interval, with travel excluded',
      );
      expect(hasYellow, isTrue);
      expect(hasCyan, isTrue);

      const yaw = .55, pitch = .65;
      final scale =
          .8 *
          math.min(
            (viewport.width - 36) / controller.printer.bed,
            (viewport.height - 36) / controller.printer.depth,
          );
      const sample = (x: 118.0, y: 121.0, z: .6);
      final x = sample.x - controller.printer.bed / 2;
      final y = sample.y - controller.printer.depth / 2;
      _expectPixel(
        _pixel(frame, sample, viewport),
        Offset(
          viewport.width / 2 + scale * (x * math.cos(yaw) - y * math.sin(yaw)),
          viewport.height * .6 -
              scale *
                  ((x * math.sin(yaw) + y * math.cos(yaw)) * math.sin(pitch) +
                      sample.z * math.cos(pitch)),
        ),
      );

      // These points lie on the same sight line. The one closer to the camera
      // must pass the native less-or-equal depth test even if drawn first.
      _Point alongSightLine(double distance) => (
        x: sample.x - distance * math.sin(yaw) * math.cos(pitch),
        y: sample.y - distance * math.cos(yaw) * math.cos(pitch),
        z: sample.z + distance * math.sin(pitch),
      );
      final near = _clip(frame, alongSightLine(.25));
      final far = _clip(frame, alongSightLine(-.25));
      expect(near.x, closeTo(far.x, 1e-6));
      expect(near.y, closeTo(far.y, 1e-6));
      expect(near.z, lessThan(far.z));
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  testWidgets(
    'dense collinear moves compact to a closed prism and accept texture zero',
    (tester) async {
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) => call.method == 'create' ? 0 : host.success(call),
      );
      const moves = 32768;
      final path = Toolpath(
        [
          ToolpathLayer(.25, [
            for (var i = 0; i < moves; i++)
              // Exactly representable endpoints span 128 mm with no gaps.
              [
                64 + i / 256,
                128,
                .25,
                64 + (i + 1) / 256,
                128,
                .25,
                .5,
                2,
                0,
                40,
              ],
          ]),
        ],
        60,
        moves,
      );
      await _preview(tester, path: path);
      await _ready(tester);
      expect(_textureId(tester), 0);
      final upload = host.arguments('upload').single;
      final frame = host.arguments('render').single;
      expect(upload['id'], 0);
      expect(frame['id'], 0);
      expect(frame['first'], 0);
      expect(frame['count'], 36);
      final mesh = _Mesh(upload);
      expect(mesh.vertices.lengthInBytes, 8 * 16);
      expect(mesh.indices, hasLength(36));
      final points = List.generate(mesh.vertexCount, mesh.point);
      expect(points.toSet(), {
        for (final x in [64.0, 192.0])
          for (final y in [127.75, 128.25])
            for (final z in [0.0, .25]) (x: x, y: y, z: z),
      });
      expect(mesh.indices.every((i) => i >= 0 && i < points.length), isTrue);
      final capTriangles = <double, int>{};
      var sideTriangles = 0;
      for (var i = 0; i < mesh.indices.length; i += 3) {
        final a = mesh.indices[i],
            b = mesh.indices[i + 1],
            c = mesh.indices[i + 2];
        expect({a, b, c}, hasLength(3));
        final x = points[a].x;
        if (x == points[b].x && x == points[c].x) {
          capTriangles.update(x, (n) => n + 1, ifAbsent: () => 1);
        } else {
          sideTriangles++;
        }
      }
      expect(capTriangles, {64.0: 2, 192.0: 2});
      expect(sideTriangles, 8);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      expect(host.arguments('dispose'), [
        {'id': 0},
      ]);
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  testWidgets(
    'orbit, wheel zoom, travel and layer ranges reuse the uploaded mesh',
    (tester) async {
      final host = _GpuHost(tester);
      final controller = await _preview(tester);
      await _ready(tester);
      final mesh = _Mesh(host.arguments('upload').single);
      final initial = host.arguments('render').last;
      final id = _textureId(tester);
      final toolbar = _toolbar(tester);
      final beds = _underlay(tester);
      final renderCount = host.arguments('render').length;
      final bounds = tester.getRect(_viewer);
      const sample = (x: 118.0, y: 121.0, z: .6);
      await _orbit(tester);
      final rotated = host.arguments('render').last;
      expect(host.arguments('render').length, greaterThan(renderCount));
      expect(
        (_pixel(rotated, sample, bounds.size) -
                _pixel(initial, sample, bounds.size))
            .distance,
        greaterThan(1),
      );
      expect(rotated['first'], initial['first']);
      expect(rotated['count'], initial['count']);
      expect(rotated['travelCount'], 0);
      expect(_toolbar(tester), same(toolbar));
      expect(_underlay(tester), same(beds));

      final framesBeforeTravel = host.arguments('render').length;
      await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
      await _settle(tester);
      final travels = host.arguments('render').last;
      expect(host.arguments('render'), hasLength(framesBeforeTravel + 1));
      expect(travels['transform'], rotated['transform']);
      expect(travels['first'], rotated['first']);
      expect(travels['count'], rotated['count']);
      expect(travels['travelFirst'], 0);
      expect(travels['travelCount'], 4);
      expect(_textureId(tester), id);
      final create = host.arguments('create').single;
      final textureRatio = math.min(
        (create['width'] as int) / bounds.width,
        (create['height'] as int) / bounds.height,
      );
      final scale = math.min(
        (bounds.width - 36) / controller.printer.bed,
        (bounds.height - 36) / controller.printer.depth,
      );
      expect(travels['travelScale'], closeTo(scale * textureRatio, 1e-6));
      expect(travels['travelMinWidth'], closeTo(.65 * textureRatio, 1e-6));
      final travelToolbar = _toolbar(tester);
      final mouse = TestPointer(41, PointerDeviceKind.mouse);
      final position = bounds.center + const Offset(-80, 45);
      await tester.sendEventToBinding(mouse.hover(position));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, -180)));
      await _settle(tester);
      final zoomed = host.arguments('render').last;
      final viewer = tester
          .widget<InteractiveViewer>(_viewer)
          .transformationController!;
      final zoom = viewer.value.getMaxScaleOnAxis();
      expect(zoom, greaterThan(1.0));
      expect(zoomed['travelFirst'], travels['travelFirst']);
      expect(zoomed['travelCount'], travels['travelCount']);
      expect(zoomed['travelScale'], closeTo(scale * textureRatio * zoom, 1e-6));
      expect(
        zoomed['travelMinWidth'],
        closeTo(.65 * textureRatio * zoom, 1e-6),
      );
      expect(_toolbar(tester), same(travelToolbar));
      _expectPixel(
        _pixel(zoomed, sample, bounds.size),
        MatrixUtils.transformPoint(
          viewer.value,
          _pixel(rotated, sample, bounds.size),
        ),
      );

      var nextIndex = 0;
      for (var i = 0; i < 4; i++) {
        controller.setPreviewRange(i, i);
        await _settle(tester);
        final frame = host.arguments('render').last;
        expect(frame['first'], nextIndex);
        final count = frame['count'] as int;
        expect(count, greaterThan(0));
        expect(count % 3, 0);
        nextIndex += count;
        expect(frame['transform'], zoomed['transform']);
        expect(frame['travelFirst'], i);
        expect(frame['travelCount'], 1);
        expect(frame['travelScale'], zoomed['travelScale']);
        expect(frame['travelMinWidth'], zoomed['travelMinWidth']);
        final topZ = (i + 1) * .25;
        final selected = mesh.selected(frame).toSet().map(mesh.point).toList();
        expect(
          selected.every((p) => p.z >= topZ - .3 && p.z <= topZ + .001),
          isTrue,
        );
        expect(selected.any((p) => (p.z - topZ).abs() < .001), isTrue);
      }
      expect(nextIndex, mesh.indices.length);
      controller.setPreviewRange(1, 2);
      await _settle(tester);
      final range = host.arguments('render').last;
      expect(range['travelFirst'], 1);
      expect(range['travelCount'], 2);
      final framesBeforeHide = host.arguments('render').length;
      await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
      await _settle(tester);
      final hidden = host.arguments('render').last;
      expect(host.arguments('render'), hasLength(framesBeforeHide + 1));
      expect(hidden['travelCount'], 0);
      expect(hidden['transform'], range['transform']);
      expect(hidden['first'], range['first']);
      expect(hidden['count'], range['count']);
      await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
      await _settle(tester);
      expect(host.arguments('render').last, range);
      expect(host.arguments('upload'), hasLength(1));
      expect(host.arguments('create'), hasLength(1));
      expect(_textureId(tester), id);

      await tester.tap(find.byTooltip('Reset view'));
      await _settle(tester);
      final reset = host.arguments('render').last;
      expect(reset['transform'], initial['transform']);
      expect(reset['travelScale'], initial['travelScale']);
      expect(reset['travelMinWidth'], initial['travelMinWidth']);
      expect(reset['travelFirst'], 1);
      expect(reset['travelCount'], 2);
      expect(host.arguments('upload'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  testWidgets(
    'changing the color mode and filament palette refreshes vertex colors',
    (tester) async {
      final host = _GpuHost(tester);
      final controller = await _preview(tester);
      await _ready(tester);
      final original = _Mesh(host.arguments('upload').single);
      final id = _textureId(tester);

      await _chooseColor(tester, 'Filament');
      await _until(
        tester,
        () =>
            host.arguments('upload').length == 2 &&
            _texture.evaluate().isNotEmpty,
      );
      final filament = _Mesh(host.arguments('upload').last);
      expect(filament.indices, original.indices);
      expect(filament.point(0), original.point(0));
      expect(
        Iterable<int>.generate(filament.vertexCount).every((i) {
          final (r, g, b, _) = filament.rgba(i);
          return b > r && r > g;
        }),
        isTrue,
      );

      controller.setPalette(const Color(0xff34e67d));
      await _until(
        tester,
        () =>
            host.arguments('upload').length == 3 &&
            _texture.evaluate().isNotEmpty,
      );
      final recolored = _Mesh(host.arguments('upload').last);
      expect(recolored.indices, original.indices);
      expect(
        Iterable<int>.generate(recolored.vertexCount).every((i) {
          final (r, g, b, _) = recolored.rgba(i);
          return g > b && b > r;
        }),
        isTrue,
      );

      await _chooseColor(tester, 'Speed');
      await _until(
        tester,
        () =>
            host.arguments('upload').length == 4 &&
            _texture.evaluate().isNotEmpty,
      );
      final speed = _Mesh(host.arguments('upload').last);
      expect(speed.indices, original.indices);
      expect(speed.rgba(0), isNot(original.rgba(0)));
      expect(host.arguments('create'), hasLength(1));
      expect(_textureId(tester), id);
    },
    variant: _mobile,
  );

  testWidgets(
    'a filament change before the selected range still colors its roads',
    (tester) async {
      final host = _GpuHost(tester);
      final controller = await _preview(
        tester,
        events: [
          LayerEvent(
            LayerEvent.heightFor(.5),
            LayerEventKind.filamentChange,
            color: '#34E67D',
          ),
        ],
      );
      await _ready(tester);
      final mesh = _Mesh(host.arguments('upload').single);
      controller.setPreviewRange(2, 3);
      await _settle(tester);
      expect(
        mesh.selected(host.arguments('render').last).every((i) {
          final (r, g, b, _) = mesh.rgba(i);
          return g > b && b > r;
        }),
        isTrue,
      );
      controller.setPreviewRange(0, 0);
      await _settle(tester);
      expect(
        mesh.selected(host.arguments('render').last).every((i) {
          final (r, g, b, _) = mesh.rgba(i);
          return b > r && r > g;
        }),
        isTrue,
      );
      expect(host.arguments('upload'), hasLength(1));
    },
    variant: _mobile,
  );

  testWidgets(
    'GPU rendering coalesces changes while a native frame is pending',
    (tester) async {
      final pending = Completer<Object?>();
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) {
          if (call.method == 'render' && host.arguments('render').length == 2) {
            return pending.future;
          }
          return host.success(call);
        },
      );
      final controller = await _preview(tester);
      await _ready(tester);
      controller.setPreviewRange(0, 1);
      await _until(tester, () => host.arguments('render').length == 2);
      final outstanding = host.arguments('render').last;
      controller.setPreviewRange(1, 2);
      await tester.pump();
      controller.setPreviewRange(3, 3);
      await _orbit(tester);
      expect(host.arguments('render'), hasLength(2));
      pending.complete(true);
      await _until(tester, () => host.arguments('render').length == 3);
      await _settle(tester);
      expect(host.arguments('render'), hasLength(3));
      final last = host.arguments('render').last;
      final mesh = _Mesh(host.arguments('upload').single);
      expect(
        (last['first'] as int) + (last['count'] as int),
        mesh.indices.length,
      );
      expect(mesh.selected(last).every((i) => mesh.point(i).z > .7), isTrue);
      expect(last['transform'], isNot(outstanding['transform']));
      expect(host.arguments('upload'), hasLength(1));
      expect(_texture, findsOneWidget);
    },
    variant: _mobile,
  );

  testWidgets(
    'replacing the toolpath during upload renders only the current geometry',
    (tester) async {
      final pending = Completer<Object?>();
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) {
          if (call.method == 'upload' && host.arguments('upload').length == 1) {
            return pending.future;
          }
          return host.success(call);
        },
      );
      final controller = await _preview(tester);
      await _until(tester, () => host.arguments('upload').isNotEmpty);
      final original = _Mesh(host.arguments('upload').single);
      controller.toolpath = _path(xOffset: 4);
      controller.setPreviewRange(1, 2);
      await tester.pump();
      expect(_texture, findsNothing);
      expect(host.arguments('render'), isEmpty);
      pending.complete(true);
      await _ready(tester);
      final replacement = _Mesh(host.arguments('upload').last);
      expect(host.arguments('upload'), hasLength(2));
      expect(replacement.point(0).x, closeTo(original.point(0).x + 4, .001));
      final frame = host.arguments('render').single;
      expect(frame['id'], _textureId(tester));
      expect(
        replacement.selected(frame).every((i) {
          final p = replacement.point(i);
          return p.z >= .2 && p.z <= .751;
        }),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  testWidgets(
    'top view releases the GPU texture and returning to 3D creates a fresh one',
    (tester) async {
      final host = _GpuHost(tester);
      await _preview(tester);
      await _ready(tester);
      final first = _textureId(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Top view'));
      await _settle(tester);
      expect(_texture, findsNothing);
      expect(_loading, findsNothing);
      expect(host.arguments('dispose'), [
        {'id': first},
      ]);
      expect(tester.widget<InteractiveViewer>(_viewer).panEnabled, isTrue);
      expect(await _cpuHasRoadColor(tester), isTrue);
      await tester.tap(find.widgetWithText(ChoiceChip, '3D'));
      await _ready(tester);
      final second = _textureId(tester);
      expect(second, isNot(first));
      expect(host.arguments('upload').last['id'], second);
      await tester.pumpWidget(const SizedBox.shrink());
      await _settle(tester);
      expect(host.arguments('dispose'), [
        {'id': first},
        {'id': second},
      ]);
    },
    variant: _mobile,
  );

  testWidgets(
    'orbit lowers resolution and restores detail without uploading again',
    (tester) async {
      final host = _GpuHost(tester);
      await _preview(tester);
      await _ready(tester);
      final initial = host.arguments('render').single;
      final gesture = await tester.startGesture(tester.getCenter(_viewer));
      await gesture.moveBy(const Offset(35, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(90, 40));
      await tester.pump();
      await tester.pump();
      final moving = host.arguments('render').last;
      expect(moving['width'], (initial['width'] as int) * 3 ~/ 4);
      expect(moving['height'], (initial['height'] as int) * 3 ~/ 4);
      expect(moving['transform'], isNot(initial['transform']));
      expect(
        moving['travelScale'] as double,
        closeTo((initial['travelScale'] as double) * .75, .01),
      );
      expect(_loading, findsNothing);
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 159));
      expect(host.arguments('render').last, moving);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      final idle = host.arguments('render').last;
      expect(idle['width'], initial['width']);
      expect(idle['height'], initial['height']);
      expect(idle['transform'], moving['transform']);
      expect(idle['id'], initial['id']);
      expect(host.arguments('upload'), hasLength(1));
      expect(host.arguments('create'), hasLength(1));
      expect(host.arguments('dispose'), isEmpty);
    },
    variant: _mobile,
  );

  testWidgets(
    'zoom restores the latest full frame after a delayed reduced frame',
    (tester) async {
      final pending = Completer<Object?>();
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) {
          if (call.method == 'render' && host.arguments('render').length == 2) {
            return pending.future;
          }
          return host.success(call);
        },
      );
      await _preview(tester);
      await _ready(tester);
      final initial = host.arguments('render').single;
      final viewer = tester
          .widget<InteractiveViewer>(_viewer)
          .transformationController!;
      viewer.value = Matrix4.diagonal3Values(1.2, 1.2, 1);
      await tester.pump();
      final moving = host.arguments('render').last;
      expect(moving['width'], (initial['width'] as int) * 3 ~/ 4);
      await tester.pump(const Duration(milliseconds: 190));
      expect(host.arguments('render'), hasLength(2));
      pending.complete(true);
      await _until(tester, () => host.arguments('render').length == 3);
      expect(host.arguments('render').last['width'], initial['width']);
      expect(host.arguments('render').last['height'], initial['height']);
      expect(host.arguments('render').last['transform'], moving['transform']);
      expect(host.arguments('upload'), hasLength(1));
      expect(host.arguments('create'), hasLength(1));
      expect(_textureId(tester), initial['id']);
    },
    variant: _mobile,
  );

  testWidgets(
    'two consecutive slow renders switch to half size until the next pause',
    (tester) async {
      final delays = [Completer<Object?>(), Completer<Object?>()];
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) {
          final index = host.arguments('render').length - 2;
          if (call.method == 'render' && index >= 0 && index < delays.length) {
            return delays[index].future;
          }
          return host.success(call);
        },
      );
      await _preview(tester);
      await _ready(tester);
      final initial = host.arguments('render').single;
      final viewer = tester
          .widget<InteractiveViewer>(_viewer)
          .transformationController!;
      for (var i = 0; i < 4; i++) {
        final zoom = 1.1 + i * .1;
        viewer.value = Matrix4.diagonal3Values(zoom, zoom, 1);
        await tester.pump();
        final frame = host.arguments('render').last;
        final quarters = i < 2 ? 3 : 2;
        expect(frame['width'], (initial['width'] as int) * quarters ~/ 4);
        expect(frame['height'], (initial['height'] as int) * quarters ~/ 4);
        if (i < 2) {
          // The renderer times platform replies with a monotonic clock.
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          delays[i].complete(true);
        }
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 170));
      await tester.pump();
      expect(host.arguments('render').last['width'], initial['width']);
      viewer.value = Matrix4.identity();
      await tester.pump();
      expect(
        host.arguments('render').last['width'],
        (initial['width'] as int) * 3 ~/ 4,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 200));
      expect(host.arguments('create'), hasLength(1));
      expect(host.arguments('upload'), hasLength(1));
      expect(host.arguments('dispose'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  testWidgets('Android skips uploads above the available Java heap budget', (
    tester,
  ) async {
    late final _GpuHost host;
    host = _GpuHost(
      tester,
      respond: (call) => call.method == 'meshBudget' ? 0 : host.success(call),
    );
    await _preview(tester);
    await _until(
      tester,
      () => host.arguments('dispose').isNotEmpty && _loading.evaluate().isEmpty,
    );
    expect(host.arguments('upload'), isEmpty);
    expect(_texture, findsNothing);
    expect(await _cpuHasRoadColor(tester), isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'viewport resize reuses the texture and respects native surface limits',
    (tester) async {
      final host = _GpuHost(tester);
      await _preview(tester);
      await _ready(tester);
      final first = _textureId(tester);
      tester.view.physicalSize = const Size(9000, 6400);
      tester.view.devicePixelRatio = 10;
      await _until(tester, () => host.arguments('render').length >= 2);
      expect(_textureId(tester), first);
      expect(host.arguments('dispose'), isEmpty);
      expect(host.arguments('create'), hasLength(1));
      expect(host.arguments('upload'), hasLength(1));
      final viewport = tester.getSize(_viewer);
      final args = host.arguments('render').last;
      expect(args['id'], first);
      expect(
        args['width'],
        greaterThan(host.arguments('create').single['width'] as int),
      );
      final width = args['width'] as int, height = args['height'] as int;
      expect(width, inInclusiveRange(1, 4096));
      expect(height, inInclusiveRange(1, 4096));
      expect(width * height, lessThanOrEqualTo(8 * 1024 * 1024));
      expect(width / height, closeTo(viewport.width / viewport.height, .002));
    },
    variant: _mobile,
  );

  testWidgets(
    'late texture creation is disposed when the preview leaves the tree',
    (tester) async {
      final create = Completer<Object?>();
      late final _GpuHost host;
      host = _GpuHost(
        tester,
        respond: (call) =>
            call.method == 'create' ? create.future : host.success(call),
      );
      await _preview(tester);
      await _until(tester, () => host.arguments('create').isNotEmpty);
      expect(_texture, findsNothing);
      expect(_loading, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      create.complete(71);
      await _until(tester, () => host.arguments('dispose').isNotEmpty);
      expect(host.arguments('dispose'), [
        {'id': 71},
      ]);
      expect(host.arguments('upload'), isEmpty);
      expect(host.arguments('render'), isEmpty);
      expect(tester.takeException(), isNull);
    },
    variant: _mobile,
  );

  for (final failure in ['create', 'upload', 'render']) {
    testWidgets(
      '$failure failure falls back to CPU roads and functional controls',
      (tester) async {
        late final _GpuHost host;
        host = _GpuHost(
          tester,
          respond: (call) {
            if (call.method == failure) {
              if (failure == 'create') return null;
              if (failure == 'upload') return false;
              throw PlatformException(code: 'render-failed');
            }
            return host.success(call);
          },
        );
        final controller = await _preview(tester);
        await _until(
          tester,
          () =>
              host.arguments(failure).isNotEmpty && _loading.evaluate().isEmpty,
        );
        expect(_texture, findsNothing);
        if (failure == 'create') {
          expect(host.arguments('upload'), isEmpty);
          expect(host.arguments('dispose'), isEmpty);
        } else {
          expect(host.arguments('dispose'), [
            {'id': 40},
          ]);
        }
        expect(await _cpuHasRoadColor(tester), isTrue);
        await _orbit(tester);
        controller.setPreviewRange(1, 2);
        await _settle(tester);
        expect(find.text('Layers 2–3 / 4'), findsOneWidget);
        expect(host.arguments('create'), hasLength(1));
        expect(host.arguments(failure), hasLength(1));
        expect(_texture, findsNothing);
        expect(tester.takeException(), isNull);
      },
      variant: _mobile,
    );
  }

  testWidgets('a missing GPU channel preserves the CPU preview', (
    tester,
  ) async {
    final host = _GpuHost(
      tester,
      respond: (_) => throw MissingPluginException(),
    );
    await _preview(tester);
    await _until(
      tester,
      () => host.arguments('create').isNotEmpty && _loading.evaluate().isEmpty,
    );
    expect(_texture, findsNothing);
    expect(await _cpuHasRoadColor(tester), isTrue);
    expect(tester.takeException(), isNull);
  }, variant: _mobile);

  testWidgets('a single extrusion uses the GPU and accepts texture zero', (
    tester,
  ) async {
    late final _GpuHost host;
    host = _GpuHost(
      tester,
      respond: (call) => call.method == 'create' ? 0 : host.success(call),
    );
    await _preview(
      tester,
      path: const Toolpath(
        [
          ToolpathLayer(.25, [
            [120, 128, .25, 136, 128, .25, .5, 1, 0, 40],
          ]),
        ],
        60,
        1,
      ),
    );
    await _ready(tester);
    expect(_textureId(tester), 0);
    expect(await _cpuHasRoadColor(tester), isFalse);
    final upload = host.arguments('upload').single;
    final frame = host.arguments('render').single;
    expect(upload['id'], 0);
    expect(frame['id'], 0);
    expect(upload.containsKey('travels'), isFalse);
    expect(frame['travelCount'], 0);
    final mesh = _Mesh(upload);
    expect(mesh.vertexCount, greaterThan(0));
    expect(mesh.indices, isNotEmpty);
    expect(frame['first'], 0);
    expect(frame['count'], mesh.indices.length);
    final toolbar = _toolbar(tester);
    await _orbit(tester);
    expect(
      host.arguments('render').last['transform'],
      isNot(frame['transform']),
    );
    expect(host.arguments('create'), hasLength(1));
    expect(host.arguments('upload'), hasLength(1));
    expect(_toolbar(tester), same(toolbar));
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    expect(host.arguments('dispose'), [
      {'id': 0},
    ]);
    expect(tester.takeException(), isNull);
  }, variant: _mobile);

  testWidgets('travel-only layers render without an extrusion mesh', (
    tester,
  ) async {
    final host = _GpuHost(tester);
    final controller = await _preview(
      tester,
      path: const Toolpath(
        [
          ToolpathLayer(.25, [
            [120, 128, .25, 136, 128, .25, .5, -1, 0, 40],
          ]),
          ToolpathLayer(.5, []),
          ToolpathLayer(.75, [
            [136, 128, .25, 140, 130, .75, .125, -1, 0, 40],
            [140, 130, .75, 120, 128, .75, .25, -1, 0, 40],
          ]),
        ],
        60,
        3,
      ),
    );
    await _ready(tester);
    final id = _textureId(tester);
    final upload = host.arguments('upload').single;
    expect(upload['vertices'], isEmpty);
    expect(upload['indices'], isEmpty);
    expect(upload['travels'], [
      120.0,
      128.0,
      .25,
      136.0,
      128.0,
      .25,
      .5,
      136.0,
      128.0,
      .25,
      140.0,
      130.0,
      .75,
      .125,
      140.0,
      130.0,
      .75,
      120.0,
      128.0,
      .75,
      .25,
    ]);
    for (final (layer, first, count) in [(0, 0, 1), (1, 1, 0), (2, 1, 2)]) {
      if (layer == 0) {
        expect(host.arguments('render').last['travelCount'], 0);
        await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
        await _settle(tester);
        expect(host.arguments('render').last['travelCount'], 3);
      }
      controller.setPreviewRange(layer, layer);
      await _settle(tester);
      final frame = host.arguments('render').last;
      expect(frame['first'], 0);
      expect(frame['count'], 0);
      expect(frame['travelFirst'], first);
      expect(frame['travelCount'], count);
      final matrix = frame['transform'] as Float32List;
      expect(matrix.every((n) => n.isFinite), isTrue);
      expect(_textureId(tester), id);
    }
    await tester.tap(find.widgetWithText(FilterChip, 'Travel moves'));
    await _settle(tester);
    expect(host.arguments('render').last['travelCount'], 0);
    expect(host.arguments('create'), hasLength(1));
    expect(host.arguments('upload'), hasLength(1));
    expect(tester.takeException(), isNull);
  }, variant: _mobile);
}
