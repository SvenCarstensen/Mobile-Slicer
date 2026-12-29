import 'dart:math' as math;
import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'studio_icon.dart' show studioAccent, studioMutedText;
import '../../domain/multicolor.dart';
import '../../domain/layer_events.dart';
import '../../domain/plate_layout.dart';
import '../../domain/toolpath.dart';
import 'studio_controller.dart';
import 'layer_events_editor.dart';

class ToolpathView extends StatefulWidget {
  final StudioController controller;
  const ToolpathView({super.key, required this.controller});
  @override
  State<ToolpathView> createState() => _ToolpathViewState();
}

class _ToolpathViewState extends State<ToolpathView> {
  static const initialYaw = .55, initialPitch = .65;
  static const minScale = .5, maxScale = 12.0;
  bool travel = false, spatial = true;
  double yaw = initialYaw, pitch = initialPitch;
  String colorMode = 'Line type';
  Toolpath? _lastToolpath;
  List<int> _usedExtruders = const [];
  final transform = TransformationController();
  final _middleMouseGesture = EagerGestureRecognizer();
  int? _middleMousePointer;
  Matrix4? _pointerSignalTransform;

  static List<int> _detectExtruders(Toolpath p) {
    final seen = <int>{};
    for (final layer in p.layers) {
      for (final seg in layer.segments) {
        if (seg[7] >= 0) {
          seen.add(seg[8].toInt());
          if (seen.length >= 16) break;
        }
      }
      if (seen.length >= 16) break;
    }
    return seen.toList()..sort();
  }

  void _startMousePan(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons & kMiddleMouseButton != 0) {
      // Claim the drag before the viewer can interpret it as an orbit or pan.
      _middleMouseGesture.addPointer(event);
      _middleMousePointer = event.pointer;
    }
  }

  void _updateMousePan(PointerMoveEvent event) {
    if (event.pointer != _middleMousePointer) return;
    if (event.buttons & kMiddleMouseButton == 0) {
      _middleMousePointer = null;
      return;
    }
    final delta = event.localDelta;
    transform.value = transform.value.clone()
      ..leftTranslateByDouble(delta.dx, delta.dy, 0, 1);
  }

  void _endMousePan(PointerEvent event) {
    if (event.pointer == _middleMousePointer) _middleMousePointer = null;
  }

  void _startInteraction(ScaleStartDetails details) {
    // InteractiveViewer reports wheel and other pointer signals with no
    // tracked gesture pointers.
    if (details.pointerCount == 0) _pointerSignalTransform = transform.value;
  }

  void _updateInteraction(ScaleUpdateDetails details) {
    if (details.pointerCount == 0) {
      final before = _pointerSignalTransform;
      _pointerSignalTransform = null;
      if (before == null || details.scale == 1) return;
      final current = before.getMaxScaleOnAxis();
      final next = (current * details.scale).clamp(minScale, maxScale);
      if (next == current) {
        transform.value = before;
        return;
      }
      final relative = next / current;
      final focal = details.localFocalPoint;
      // Reapply the zoom from before InteractiveViewer's boundary correction
      // so the projected point under the cursor stays fixed.
      transform.value = Matrix4.identity()
        ..translateByDouble(focal.dx, focal.dy, 0, 1)
        ..scaleByDouble(relative, relative, relative, 1)
        ..translateByDouble(-focal.dx, -focal.dy, 0, 1)
        ..multiply(before);
      return;
    }
    if (spatial && details.pointerCount == 1) {
      setState(() {
        yaw += details.focalPointDelta.dx * .008;
        pitch = (pitch + details.focalPointDelta.dy * .008).clamp(.05, 1.55);
      });
    }
  }

  @override
  void dispose() {
    _middleMouseGesture.dispose();
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, p = c.toolpath;
    if (p == null || p.layers.isEmpty) {
      _lastToolpath = null;
      _usedExtruders = const [];
      _middleMousePointer = null;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.layers_outlined,
                size: 42,
                color: studioMutedText,
              ),
              const SizedBox(height: 12),
              Text(
                c.plates.length > 1
                    ? context.tr('{0} is not sliced yet', [
                        context.plateName(c.plates[c.activePlate]),
                      ])
                    : context.tr('Slice a plate or open G-code'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (c.plateObjects.any((o) => o.printable))
                    FilledButton.icon(
                      onPressed: c.busy ? null : c.slice,
                      icon: const Icon(Icons.layers),
                      label: Text(context.tr('Slice plate')),
                    ),
                  if (c.layerEvents.isNotEmpty)
                    LayerEventsButton(controller: c),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : c.importGcode,
                    icon: const Icon(Icons.folder_open),
                    label: Text(context.tr('Open G-code')),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (!identical(p, _lastToolpath)) {
      _lastToolpath = p;
      _usedExtruders = _detectExtruders(p);
      if (_usedExtruders.length > 1 ||
          c.layerEvents.any((event) => event.color != null)) {
        colorMode = 'Filament';
      }
    }
    final layer = c.previewLayer.clamp(0, p.layers.length - 1);
    final firstLayer = c.previewFirstLayer.clamp(0, layer);
    return Column(
      children: [
        if (c.hasMixedNozzleSizes)
          Container(
            key: const Key('preview-mixed-nozzles-warning'),
            width: double.infinity,
            color: const Color(0xff4a2511),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 18,
                  color: Color(0xffffb74d),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr(
                      'EXPERIMENTAL: Mixed nozzle sizes ({0}). Inspect every layer, wall overlap, and the Prime Tower carefully before printing.',
                      [c.perToolheadNozzleSummary],
                    ),
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xffffe0b2),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.tr('Slicing result · {0} h {1} min', [
                  Duration(seconds: p.seconds.round()).inHours,
                  (p.seconds / 60).round() % 60,
                ]),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (!c.hasImportedGcode &&
                  (_usedExtruders.isNotEmpty || c.layerEvents.isNotEmpty))
                LayerEventsButton(
                  controller: c,
                  onFilamentChange: () {
                    if (mounted) setState(() => colorMode = 'Filament');
                  },
                ),
              if (!c.hasImportedGcode && c.layerEventsNeedSlice)
                FilledButton.icon(
                  key: const Key('layer-events-reslice'),
                  onPressed: c.busy ? null : c.slice,
                  icon: const Icon(Icons.layers),
                  label: Text(context.tr('Slice plate')),
                ),
              DropdownButton<String>(
                value: colorMode,
                items: ['Line type', 'Filament', 'Speed']
                    .map(
                      (m) => DropdownMenuItem(
                        value: m,
                        child: Text(context.tr(m)),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => colorMode = v!),
              ),
              ChoiceChip(
                label: const Text('3D'),
                selected: spatial,
                onSelected: (_) => setState(() => spatial = true),
              ),
              ChoiceChip(
                label: Text(context.tr('Top view')),
                selected: !spatial,
                onSelected: (selected) => setState(() => spatial = !selected),
              ),
              FilterChip(
                label: Text(context.tr('Travel moves')),
                selected: travel,
                onSelected: (v) => setState(() => travel = v),
              ),
              IconButton(
                tooltip: context.tr('Reset view'),
                onPressed: () => setState(() {
                  spatial = true;
                  yaw = initialYaw;
                  pitch = initialPitch;
                  transform.value = Matrix4.identity();
                }),
                icon: const Icon(Icons.center_focus_strong),
              ),
              if (_usedExtruders.length > 1)
                for (final ext in _usedExtruders)
                  Container(
                    key: Key('preview-legend-$ext'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xff34353b),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: ext >= 0 && ext < c.filamentColors.length
                                ? c.filamentColors[ext]
                                : FilamentPalette.parseHex(
                                    FilamentPalette.defaultHexForSlot(ext),
                                  ),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          c.isMultiExtruder
                              ? 'T$ext${c.hasMixedNozzleSizes && ext >= 0 && ext < c.nozzleDiameters.length ? ' (${MixedNozzleHelper.formatDiameter(c.nozzleDiameters[ext])} mm)' : ''} · ${ext < c.filamentNames.length ? c.filamentNames[ext] : context.tr('Filament {0}', [ext + 1])}'
                              : 'F${ext + 1} · ${ext < c.filamentNames.length ? c.filamentNames[ext] : context.tr('Filament {0}', [ext + 1])}',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    final painter = _Paths(
                      p,
                      firstLayer,
                      layer,
                      c.printer.bed,
                      c.printer.depth,
                      travel,
                      colorMode,
                      spatial,
                      yaw,
                      pitch,
                      c.printer.localBedShape,
                      c.printer.originX,
                      c.printer.originY,
                      c.plates.length,
                      c.activePlate,
                      c.filamentColors,
                      c.hasImportedGcode ? const [] : c.layerEvents,
                    );
                    return Listener(
                      onPointerDown: _startMousePan,
                      onPointerMove: _updateMousePan,
                      onPointerUp: _endMousePan,
                      onPointerCancel: _endMousePan,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: c.plates.length > 1
                            ? (details) {
                                final scenePt = transform.toScene(
                                  details.localPosition,
                                );
                                final hitPlate = painter.hitTestPlate(
                                  scenePt,
                                  constraints.biggest,
                                );
                                if (hitPlate != null &&
                                    hitPlate != c.activePlate) {
                                  c.selectPlate(hitPlate);
                                }
                              }
                            : null,
                        child: InteractiveViewer(
                          transformationController: transform,
                          panEnabled: !spatial,
                          boundaryMargin: spatial
                              ? EdgeInsets.zero
                              : const EdgeInsets.all(160),
                          onInteractionStart: _startInteraction,
                          onInteractionUpdate: _updateInteraction,
                          minScale: minScale,
                          maxScale: maxScale,
                          child: CustomPaint(
                            size: constraints.biggest,
                            painter: painter,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              SizedBox(
                width: 58,
                child: Column(
                  children: [
                    Text('${layer + 1}'),
                    Expanded(
                      child: RotatedBox(
                        quarterTurns: 3,
                        child: RangeSlider(
                          values: RangeValues(
                            firstLayer.toDouble(),
                            layer.toDouble(),
                          ),
                          min: 0,
                          max: (p.layers.length - 1).toDouble(),
                          divisions: p.layers.length > 1
                              ? p.layers.length - 1
                              : null,
                          semanticFormatterCallback: (v) =>
                              context.tr('Layer {0}', [v.round() + 1]),
                          onChanged: p.layers.length > 1
                              ? (v) => c.setPreviewRange(
                                  v.start.round(),
                                  v.end.round(),
                                )
                              : null,
                        ),
                      ),
                    ),
                    Text('${firstLayer + 1}'),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Wrap(
            spacing: 18,
            children: [
              Text(
                context.tr('Layers {0}–{1} / {2}', [
                  firstLayer + 1,
                  layer + 1,
                  p.layers.length,
                ]),
              ),
              Text(
                'Z = ${p.layers[firstLayer].z.toStringAsFixed(2)}–${p.layers[layer].z.toStringAsFixed(2)} mm',
              ),
              Text(context.tr('{0} movement segments', [p.segments])),
              Text(
                spatial
                    ? (defaultTargetPlatform == TargetPlatform.android
                          ? context.tr(
                              '3D · Drag with a finger or stylus to rotate · Pinch to zoom',
                            )
                          : context.tr(
                              '3D · Drag with a finger or Pencil to rotate · Pinch to zoom',
                            ))
                    : context.tr('Top view · Drag to pan · Pinch to zoom'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Paths extends CustomPainter {
  final Toolpath path;
  final int firstLayer, layer, plateCount, activePlate;
  final double width, depth, originX, originY;
  final List<List<double>> bedShape;
  final List<Color> filamentColors;
  final List<LayerEvent> layerEvents;
  final bool travel, spatial;
  final double yaw, pitch;
  final String mode;
  _Paths(
    this.path,
    this.firstLayer,
    this.layer,
    this.width,
    this.depth,
    this.travel,
    this.mode,
    this.spatial,
    this.yaw,
    this.pitch,
    this.bedShape,
    this.originX,
    this.originY, [
    this.plateCount = 1,
    this.activePlate = 0,
    this.filamentColors = const [],
    this.layerEvents = const [],
  ]);
  static const colors = [
    Color(0xfff4a340),
    Color(0xffffd04d),
    Color(0xff56c8e8),
    Color(0xffbd83ea),
    Color(0xffee7188),
    Color(0xff3fd183),
    Color(0xffebeef0),
    Color(0xff6ba5ff),
  ];
  static final _speedColors = List<Color>.generate(
    16,
    (i) => HSVColor.fromAHSV(1, 240 - (i / 15) * 240, .8, .95).toColor(),
  );

  ({double s, double ox, double oy, double totalW, double totalD}) _layout(
    Size size,
  ) {
    final cols = PlateLayout.columns(plateCount);
    final rows = PlateLayout.rows(plateCount);
    final totalW = plateCount > 1
        ? width + (cols - 1) * width * PlateLayout.spacingFactor
        : width;
    final totalD = plateCount > 1
        ? depth + (rows - 1) * depth * PlateLayout.spacingFactor
        : depth;
    final s = math.min((size.width - 36) / totalW, (size.height - 36) / totalD);
    return (
      s: s,
      ox: (size.width - totalW * s) / 2,
      oy: (size.height - totalD * s) / 2,
      totalW: totalW,
      totalD: totalD,
    );
  }

  int? hitTestPlate(Offset point, Size size) {
    if (plateCount <= 1 || bedShape.isEmpty) return null;
    final lay = _layout(size);
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final sinP = math.sin(pitch);
    final s3 = lay.s * .8;
    final cx = size.width / 2, cy = size.height * .6;
    final halfW = width / 2, halfD = depth / 2;

    Offset projectPlate(double x, double y, double dx, double dy) {
      if (!spatial) {
        final gx = x - halfW + dx + lay.totalW / 2;
        final gy = y - halfD + dy + lay.totalD / 2;
        return Offset(lay.ox + gx * lay.s, lay.oy + (lay.totalD - gy) * lay.s);
      }
      final a = (x - halfW) + dx, b = (y - halfD) + dy;
      final rx = a * cosY - b * sinY;
      final ry = a * sinY + b * cosY;
      return Offset(cx + rx * s3, cy - ry * sinP * s3);
    }

    for (var plate = plateCount - 1; plate >= 0; plate--) {
      final off = PlateLayout.plateOffset(plate, plateCount, width, depth);
      final poly = Path()
        ..addPolygon(
          bedShape
              .map((p) => projectPlate(p[0], p[1], off[0], off[1]))
              .toList(),
          true,
        );
      if (poly.contains(point)) return plate;
    }
    return null;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final lay = _layout(size);
    final s = lay.s;
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final sinP = math.sin(pitch), cosP = math.cos(pitch);
    final s3 = s * .8;
    final cx = size.width / 2, cy = size.height * .6;
    final halfW = width / 2, halfD = depth / 2;

    Offset projectWithOffset(
      double x,
      double y,
      double z,
      double dx,
      double dy,
    ) {
      if (!spatial) {
        final gx = (x - halfW) + dx + lay.totalW / 2;
        final gy = (y - halfD) + dy + lay.totalD / 2;
        return Offset(lay.ox + gx * s, lay.oy + (lay.totalD - gy) * s);
      }
      final a = (x - halfW) + dx, b = (y - halfD) + dy;
      final rx = a * cosY - b * sinY;
      final ry = a * sinY + b * cosY;
      return Offset(cx + rx * s3, cy - (ry * sinP + z * cosP) * s3);
    }

    final fillPaint = Paint();
    final borderPaint = Paint()..style = PaintingStyle.stroke;

    for (var plate = 0; plate < plateCount; plate++) {
      final off = PlateLayout.plateOffset(plate, plateCount, width, depth);
      final isActive = plate == activePlate;
      final bed = Path()
        ..addPolygon(
          bedShape
              .map((p) => projectWithOffset(p[0], p[1], 0, off[0], off[1]))
              .toList(),
          true,
        );
      fillPaint.color = isActive
          ? const Color(0xff35363b)
          : const Color(0xff2d2e33);
      canvas.drawPath(bed, fillPaint);
      borderPaint
        ..color = isActive && plateCount > 1
            ? studioAccent
            : const Color(0xff5a5b62)
        ..strokeWidth = isActive && plateCount > 1 ? 1.6 : 1.0;
      canvas.drawPath(bed, borderPaint);
    }

    final activeOff = PlateLayout.plateOffset(
      activePlate,
      plateCount,
      width,
      depth,
    );
    final adx = activeOff[0], ady = activeOff[1];

    // Batch segments per layer by color & quantized stroke width into Path
    // objects so Z painter's order stays exact while cutting 60k+ drawLine calls
    // down to a few batched drawPath calls per layer for fluid finger rotation.
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final batches = <int, (Color, double, Path)>{};
    final eventColors = {
      if (mode == 'Filament')
        for (final event in layerEvents)
          if (event.color != null)
            event.height: FilamentPalette.parseHex(event.color),
    };
    Color? changedColor;
    if (eventColors.isNotEmpty) {
      for (var i = firstLayer - 1; i >= 0; i--) {
        changedColor = eventColors[LayerEvent.heightFor(path.layers[i].z)];
        if (changedColor != null) break;
      }
    }
    for (var i = firstLayer; i <= layer; i++) {
      batches.clear();
      if (eventColors.isNotEmpty) {
        changedColor =
            eventColors[LayerEvent.heightFor(path.layers[i].z)] ?? changedColor;
      }
      final segs = path.layers[i].segments;
      for (var k = 0; k < segs.length; k++) {
        final v = segs[k];
        final kind = v[7];
        if (kind < 0 && !travel) continue;
        final Color color;
        final int colorId;
        if (kind < 0) {
          color = const Color(0xff60656d);
          colorId = 100;
        } else if (mode == 'Filament') {
          final fPalette = filamentColors.isNotEmpty ? filamentColors : colors;
          final idx = v[8].toInt().abs() % fPalette.length;
          colorId = 200 + idx;
          color = changedColor ?? fPalette[idx];
        } else if (mode == 'Speed') {
          final bucket = ((v[9] / 300).clamp(0.0, 1.0) * 15).round();
          colorId = 300 + bucket;
          color = _speedColors[bucket];
        } else {
          final idx = kind.toInt() % colors.length;
          colorId = idx;
          color = colors[idx];
        }
        final strokeW = math.max(.65, v[6] * s);
        final widthBucket = (strokeW * 4).round();
        final batchKey = (colorId << 10) ^ widthBucket;
        final entry = batches.putIfAbsent(
          batchKey,
          () => (color, strokeW, Path()),
        );
        final p0 = projectWithOffset(
          v[0] - originX,
          v[1] - originY,
          v[2],
          adx,
          ady,
        );
        final p1 = projectWithOffset(
          v[3] - originX,
          v[4] - originY,
          v[5],
          adx,
          ady,
        );
        entry.$3
          ..moveTo(p0.dx, p0.dy)
          ..lineTo(p1.dx, p1.dy);
      }
      for (final entry in batches.values) {
        linePaint
          ..color = entry.$1
          ..strokeWidth = entry.$2;
        canvas.drawPath(entry.$3, linePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Paths old) =>
      old.spatial != spatial ||
      old.yaw != yaw ||
      old.pitch != pitch ||
      old.path != path ||
      old.firstLayer != firstLayer ||
      old.layer != layer ||
      old.plateCount != plateCount ||
      old.activePlate != activePlate ||
      old.travel != travel ||
      old.mode != mode ||
      old.width != width ||
      old.depth != depth ||
      old.originX != originX ||
      old.originY != originY ||
      !listEquals(old.filamentColors, filamentColors) ||
      !listEquals(old.layerEvents, layerEvents) ||
      old.bedShape.length != bedShape.length ||
      List.generate(
        bedShape.length,
        (i) => i,
      ).any((i) => !listEquals(old.bedShape[i], bedShape[i]));
}
