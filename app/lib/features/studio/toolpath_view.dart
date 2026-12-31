import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'studio_icon.dart' show studioAccent, studioMutedText;
import '../../domain/multicolor.dart';
import '../../domain/layer_events.dart';
import '../../domain/plate_layout.dart';
import '../../domain/toolpath.dart';
import 'studio_controller.dart';
import 'layer_events_editor.dart';

part 'toolpath_mesh.dart';
part 'toolpath_face_order.dart';
part 'toolpath_overview_cache.dart';
part 'toolpath_gpu.dart';

typedef _PreviewDetail = ({double zoom, int column, int row});
typedef _PreviewCamera = ({double yaw, double pitch});
typedef _SlopedRoad = ({int layer, double base, double top});
typedef _SpatialLayer = ({
  List<List<double>> moves,
  bool longRoads,
  double shallowStripWidth,
  double minWidth,
  Rect? bounds,
  bool level,
});

double _layerHeight(Toolpath path, int layer) {
  final height =
      path.layers[layer].z - (layer == 0 ? 0 : path.layers[layer - 1].z);
  return height > 0 ? height : .2;
}

// Imported move positions are single precision, while layer heights are
// rounded separately on export. Their sub-micrometer deviations do not
// represent ramps.
bool _isLevelRoad(List<double> move, double layerZ) =>
    (move[2] - layerZ).abs() <= 5e-6 && (move[5] - layerZ).abs() <= 5e-6;

_SpatialLayer _spatialLayer(ToolpathLayer layer) {
  final moves = layer.segments;
  List<List<double>>? compacted;
  var extending = false;
  for (var i = 1; i < moves.length; i++) {
    final previous = compacted?.last ?? moves[i - 1], next = moves[i];
    final ax = previous[3] - previous[0], ay = previous[4] - previous[1];
    final bx = next[3] - next[0], by = next[4] - next[1];
    final continues =
        previous[7] >= 0 &&
        _isLevelRoad(previous, layer.z) &&
        _isLevelRoad(next, layer.z) &&
        previous[3] == next[0] &&
        previous[4] == next[1] &&
        previous[6] == next[6] &&
        previous[7] == next[7] &&
        previous[8] == next[8] &&
        previous[9] == next[9] &&
        ax * by == ay * bx &&
        ax * bx + ay * by > 0;
    if (continues) {
      // Preserve source moves and retain travel, style and layer boundaries.
      compacted ??= moves.take(i).toList();
      final road = extending ? previous : List<double>.of(previous);
      road[3] = next[3];
      road[4] = next[4];
      compacted[compacted.length - 1] = road;
    } else {
      compacted?.add(next);
    }
    extending = continues;
  }

  final spatialMoves = compacted ?? moves;
  var longRoads = 0, shortRoads = 0, veryShortRoads = 0;
  var minWidth = double.infinity;
  var minX = double.infinity, minY = double.infinity;
  var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
  var level = true;
  for (final move in spatialMoves) {
    if (move[7] < 0) continue;
    minWidth = math.min(minWidth, move[6]);
    minX = math.min(minX, math.min(move[0], move[3]));
    maxX = math.max(maxX, math.max(move[0], move[3]));
    minY = math.min(minY, math.min(move[1], move[4]));
    maxY = math.max(maxY, math.max(move[1], move[4]));
    level = level && _isLevelRoad(move, layer.z);
    final dx = move[3] - move[0], dy = move[4] - move[1];
    final lengthSquared = dx * dx + dy * dy;
    // Whole-face ordering pays off on groups of roads spanning several
    // overview strips. Short roads instead need local depth samples when
    // their differently oriented faces overlap in a shallow view.
    if (lengthSquared >= 16 * 16) longRoads++;
    if (lengthSquared < 4 * 4) shortRoads++;
    if (lengthSquared < 2.5 * 2.5) veryShortRoads++;
  }
  return (
    moves: spatialMoves,
    longRoads: longRoads >= 8,
    shallowStripWidth: veryShortRoads >= 8
        ? 1
        : shortRoads >= 8
        ? 2
        : 8,
    minWidth: minWidth,
    bounds: minX.isFinite ? Rect.fromLTRB(minX, minY, maxX, maxY) : null,
    level: level,
  );
}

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
  final _camera = ValueNotifier<_PreviewCamera>((
    yaw: initialYaw,
    pitch: initialPitch,
  ));
  String colorMode = 'Line type';
  Toolpath? _lastToolpath;
  List<int> _usedExtruders = const [];
  _CpuToolpathGeometry? _cpuGeometry;
  final _overviewCache = _OverviewCache();
  final transform = TransformationController();
  final _detail = ValueNotifier<_PreviewDetail>((zoom: 1.0, column: 0, row: 0));
  final _middleMouseGesture = EagerGestureRecognizer();
  int? _middleMousePointer;
  Matrix4? _pointerSignalTransform;

  void _inspectExtruders(Toolpath p) {
    final seen = <int>{};
    for (final layer in p.layers) {
      for (final seg in layer.segments) {
        if (seg[7] >= 0) seen.add(seg[8].toInt());
        if (seen.length >= 16) break;
      }
      if (seen.length >= 16) break;
    }
    _usedExtruders = seen.toList()..sort();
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
      final camera = _camera.value;
      _camera.value = (
        yaw: camera.yaw + details.focalPointDelta.dx * .008,
        pitch: (camera.pitch + details.focalPointDelta.dy * .008).clamp(
          .05,
          1.55,
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    transform.addListener(_updateDetail);
  }

  void _updateDetail() {
    final matrix = transform.value;
    final zoom = matrix.getMaxScaleOnAxis();
    final step = (math.log(zoom) * 2 / math.ln2).floor();
    final detailZoom = math.pow(2, step / 2).toDouble();
    final cell = _ExtrusionMesh.viewportCell / detailZoom;
    _detail.value = (
      zoom: detailZoom,
      column: (-matrix.storage[12] / zoom / cell).floor(),
      row: (-matrix.storage[13] / zoom / cell).floor(),
    );
  }

  @override
  void dispose() {
    _middleMouseGesture.dispose();
    transform.dispose();
    _camera.dispose();
    _detail.dispose();
    _overviewCache.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller, p = c.toolpath;
    if (p == null || p.layers.isEmpty) {
      _lastToolpath = null;
      _usedExtruders = const [];
      _cpuGeometry = null;
      _overviewCache.clear();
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
      _overviewCache.clear();
      _cpuGeometry = _CpuToolpathGeometry(p);
      _inspectExtruders(p);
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
                  _camera.value = (yaw: initialYaw, pitch: initialPitch);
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
                      _camera,
                      c.printer.localBedShape,
                      c.printer.originX,
                      c.printer.originY,
                      _detail,
                      _cpuGeometry!,
                      _overviewCache,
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
                        child: _GpuViewport(
                          painter: painter,
                          size: constraints.biggest,
                          transform: transform,
                          viewer: (underlay) => InteractiveViewer(
                            transformationController: transform,
                            panEnabled: !spatial,
                            boundaryMargin: spatial
                                ? EdgeInsets.zero
                                : const EdgeInsets.all(160),
                            onInteractionStart: _startInteraction,
                            onInteractionUpdate: _updateInteraction,
                            minScale: minScale,
                            maxScale: maxScale,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                size: constraints.biggest,
                                painter: underlay,
                              ),
                            ),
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

// Keep CPU-only compaction and ramp bookkeeping lazy so opening a large
// preview on a supported renderer does not build the same mesh twice.
class _CpuToolpathGeometry {
  _CpuToolpathGeometry(this.path);

  final Toolpath path;
  bool _prepared = false;
  double widestExtrusion = 0;
  final slopedRoads = Map<List<double>, _SlopedRoad>.identity();
  List<_SpatialLayer> spatialLayers = const [];

  void prepare() {
    if (_prepared) return;
    for (var i = 0; i < path.layers.length; i++) {
      final layer = path.layers[i];
      final thickness = _layerHeight(path, i);
      for (final seg in layer.segments) {
        if (seg[7] < 0) continue;
        widestExtrusion = math.max(widestExtrusion, seg[6]);
        if (_isLevelRoad(seg, layer.z)) continue;
        final height = _ExtrusionMesh.roadHeight(thickness, seg[6]);
        final dz = (seg[5] - seg[2]).abs();
        final dx = seg[3] - seg[0], dy = seg[4] - seg[1];
        final length = math.sqrt(dx * dx + dy * dy + dz * dz);
        final tilt = length < 1e-8 ? 0 : dz / length;
        final margin = math.max(0.0, seg[6] - height) * tilt / 2;
        slopedRoads[seg] = (
          layer: i,
          base: math.min(seg[2], seg[5]) - height - margin,
          top: math.max(seg[2], seg[5]) + margin,
        );
      }
    }
    spatialLayers = path.layers.map(_spatialLayer).toList();
    _prepared = true;
  }
}

class _Paths extends CustomPainter {
  static const _spatialScale = .8;
  final Toolpath path;
  final int firstLayer, layer, plateCount, activePlate;
  final double width, depth, originX, originY;
  final List<List<double>> bedShape;
  final List<Color> filamentColors;
  final List<LayerEvent> layerEvents;
  final bool travel, spatial;
  final ValueListenable<_PreviewCamera> camera;
  double get yaw => camera.value.yaw;
  double get pitch => camera.value.pitch;
  final String mode;
  final ValueListenable<_PreviewDetail> detail;
  final _CpuToolpathGeometry cpuGeometry;
  final _OverviewCache overviewCache;
  _Paths(
    this.path,
    this.firstLayer,
    this.layer,
    this.width,
    this.depth,
    this.travel,
    this.mode,
    this.spatial,
    this.camera,
    this.bedShape,
    this.originX,
    this.originY,
    this.detail,
    this.cpuGeometry,
    this.overviewCache, [
    this.plateCount = 1,
    this.activePlate = 0,
    this.filamentColors = const [],
    this.layerEvents = const [],
  ]) : super(repaint: Listenable.merge([detail, if (spatial) camera]));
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

  (int, Color) _style(List<double> v, Color? changedColor) =>
      _styleFor(v, changedColor, mode, filamentColors);

  static (int, Color) _styleFor(
    List<double> v,
    Color? changedColor,
    String mode,
    List<Color> filamentColors,
  ) {
    final kind = v[7];
    if (kind < 0) return (100, const Color(0xff60656d));
    if (mode == 'Filament') {
      final palette = filamentColors.isNotEmpty ? filamentColors : colors;
      final index = v[8].toInt().abs() % palette.length;
      return (200 + index, changedColor ?? palette[index]);
    }
    if (mode == 'Speed') {
      final index = ((v[9] / 300).clamp(0.0, 1.0) * 15).round();
      return (300 + index, _speedColors[index]);
    }
    final index = kind.toInt() % colors.length;
    return (index, colors[index]);
  }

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
    final s3 = lay.s * _spatialScale;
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
  void paint(Canvas canvas, Size size) => _paint(canvas, size);

  void _paint(Canvas canvas, Size size, {bool bedsOnly = false}) {
    final lay = _layout(size);
    final s = lay.s;
    if (s <= 0) return;
    final cosY = math.cos(yaw), sinY = math.sin(yaw);
    final sinP = math.sin(pitch), cosP = math.cos(pitch);
    final s3 = s * _spatialScale;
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

    if (bedsOnly) return;

    final activeOff = PlateLayout.plateOffset(
      activePlate,
      plateCount,
      width,
      depth,
    );
    final adx = activeOff[0], ady = activeOff[1];

    final scale = spatial ? s3 : s;
    final view = detail.value;
    final zoom = view.zoom;
    final minExtrusionWidth = .65 / (scale * zoom);
    final eventColors = {
      if (mode == 'Filament')
        for (final event in layerEvents)
          if (event.color != null)
            event.height: FilamentPalette.parseHex(event.color),
    };
    final changedColors = <Color?>[];
    if (eventColors.isNotEmpty) {
      Color? changedColor;
      for (var i = firstLayer - 1; i >= 0 && changedColor == null; i--) {
        changedColor = eventColors[LayerEvent.heightFor(path.layers[i].z)];
      }
      for (var i = firstLayer; i <= layer; i++) {
        changedColor =
            eventColors[LayerEvent.heightFor(path.layers[i].z)] ?? changedColor;
        changedColors.add(changedColor);
      }
    }

    Color? layerColor(int i) =>
        changedColors.isEmpty ? null : changedColors[i - firstLayer];

    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (spatial) {
      cpuGeometry.prepare();
      final widestExtrusion = cpuGeometry.widestExtrusion;
      final slopedRoads = cpuGeometry.slopedRoads;
      final spatialLayers = cpuGeometry.spatialLayers;
      final origin = projectWithOffset(-originX, -originY, 0, adx, ady);
      final cell = _ExtrusionMesh.viewportCell / zoom;
      // Each detail bucket already uses the smallest possible zoom. Include
      // the entire pan cell so that the retained scene covers every transform
      // within the bucket.
      final region = Rect.fromLTWH(
        view.column * cell,
        view.row * cell,
        size.width / zoom + cell,
        size.height / zoom + cell,
      );
      final detailSize = zoom >= 2 ? 2.5 : 4.0;
      final canUseDetail = widestExtrusion * s3 * zoom >= detailSize;
      final mesh = _ExtrusionMesh(origin, s3, cosY, sinY, sinP, cosP, region);
      overviewCache.prepare(
        path,
        firstLayer,
        mode,
        filamentColors,
        layerEvents,
      );
      final layers = <ui.Picture>[];
      final travelBatches = <int, _StrokeBatch>{};
      final enterSlab = <int, List<MapEntry<List<double>, _SlopedRoad>>>{};
      final leaveSlab = <int, List<List<double>>>{};
      final activeSlopedRoads = Map<List<double>, _SlopedRoad>.identity();
      int slabAt(double z) {
        var low = firstLayer, high = layer;
        while (low < high) {
          final middle = (low + high) ~/ 2;
          if (path.layers[middle].z < z) {
            low = middle + 1;
          } else {
            high = middle;
          }
        }
        return low;
      }

      for (final entry in slopedRoads.entries) {
        final road = entry.value;
        if (road.layer < firstLayer ||
            road.layer > layer ||
            !mesh.intersectsViewport(
              entry.key,
              _layerHeight(path, road.layer),
              minExtrusionWidth,
            )) {
          continue;
        }
        final first = slabAt(road.base), last = slabAt(road.top);
        // Track the active road across its slabs without copying it into every
        // layer it crosses.
        final enter = canUseDetail ? last : first;
        final leave = canUseDetail ? first - 1 : last + 1;
        enterSlab.putIfAbsent(enter, () => []).add(entry);
        leaveSlab.putIfAbsent(leave, () => []).add(entry.key);
      }
      // Near the overhead view, the extrusion height barely contributes to
      // its silhouette. Keep narrow overview roads visible in that view.
      final overviewMinWidth = minExtrusionWidth * sinP;
      // Allocate the detailed surfaces from the top of the selected range.
      // At overview zoom the plain prisms can be painted directly in Z order.
      for (var n = firstLayer; n <= layer; n++) {
        final i = canUseDetail ? layer - (n - firstLayer) : n;
        final current = path.layers[i];
        final height = _layerHeight(path, i);
        final changedColor = layerColor(i);
        final entered = enterSlab[i];
        final left = leaveSlab[i];
        if (left != null) {
          for (final move in left) {
            activeSlopedRoads.remove(move);
          }
        }
        if (entered != null) activeSlopedRoads.addEntries(entered);
        final geometry = spatialLayers[i];
        mesh.startLayer(
          longRoads: geometry.longRoads,
          shallowStripWidth: geometry.shallowStripWidth,
          detail: canUseDetail,
          sloped: activeSlopedRoads.isNotEmpty,
          hasPreviousLayer: i > firstLayer && current.z > path.layers[i - 1].z,
          level: current.z,
          layerHeight: height,
        );
        final contained =
            geometry.level &&
            geometry.bounds != null &&
            mesh.containsLevelBounds(geometry.bounds!, current.z);
        final cacheable =
            !canUseDetail &&
            contained &&
            activeSlopedRoads.isEmpty &&
            overviewMinWidth <= geometry.minWidth;
        final cached = cacheable ? overviewCache.layers[i] : null;
        final capture =
            cacheable &&
            cached == null &&
            overviewCache.canCapture(geometry.moves.length);
        if (cached != null) {
          mesh.replayOverview(cached);
        } else if (capture) {
          mesh.beginOverviewCapture();
        }
        final moves = cached != null && !travel
            ? const <List<double>>[]
            : geometry.moves;
        for (final move in moves) {
          if (move[7] < 0) {
            if (cached == null) mesh.finishRoad();
            if (travel) {
              final width = math.max(.65, move[6] * s);
              final batch = travelBatches.putIfAbsent(
                (width * 4).round(),
                () => _StrokeBatch(const Color(0xff60656d), width, true),
              );
              final start = mesh.project(move[0], move[1], move[2]);
              final end = mesh.project(move[3], move[4], move[5]);
              batch.add(start.dx, start.dy, end.dx, end.dy);
            }
            continue;
          }
          if (cached != null) continue;
          if ((!geometry.level && slopedRoads.containsKey(move)) ||
              (!contained &&
                  !mesh.intersectsViewport(move, height, overviewMinWidth))) {
            mesh.finishRoad();
            continue;
          }
          mesh.add(
            move,
            _style(move, changedColor).$2,
            height,
            overviewMinWidth: overviewMinWidth,
            detailed: canUseDetail && move[6] * s3 * zoom >= detailSize,
            level: current.z,
          );
        }
        mesh.finishRoad();
        if (capture) {
          final recorded = mesh.finishOverviewCapture();
          overviewCache.store(i, recorded);
          mesh.replayOverview(recorded);
        }
        if (activeSlopedRoads.isNotEmpty) {
          final base = i == firstLayer
              ? double.negativeInfinity
              : path.layers[i - 1].z;
          final top = i == layer ? double.infinity : current.z;
          for (final entry in activeSlopedRoads.entries) {
            final move = entry.key, source = entry.value.layer;
            mesh.add(
              move,
              _style(move, layerColor(source)).$2,
              _layerHeight(path, source),
              overviewMinWidth: overviewMinWidth,
              detailed: canUseDetail && move[6] * s3 * zoom >= detailSize,
              clipBase: base,
              clipTop: top,
            );
            mesh.finishRoad();
          }
        }
        if (canUseDetail) {
          final recorder = ui.PictureRecorder();
          mesh.draw(Canvas(recorder));
          layers.add(recorder.endRecording());
        } else {
          mesh.draw(canvas);
        }
      }
      for (final picture in layers.reversed) {
        canvas.drawPicture(picture);
        picture.dispose();
      }
      for (final batch in travelBatches.values) {
        batch.draw(canvas, linePaint, 0);
      }
      return;
    }

    final plane = Matrix4.diagonal3Values(scale, -scale, 1);
    // Batch the flat preview by layer, color and width as in the 2D legend.
    final batches = <(int, int), _StrokeBatch>{};
    for (var i = firstLayer; i <= layer; i++) {
      batches.clear();
      final currentLayer = path.layers[i];
      final changedColor = layerColor(i);
      for (final v in currentLayer.segments) {
        final isTravel = v[7] < 0;
        if (isTravel && !travel) continue;
        final (colorId, color) = _style(v, changedColor);
        final strokeWidth = isTravel
            ? math.max(.65, v[6] * s)
            : math.max(minExtrusionWidth, v[6]);
        final widthBucket = (strokeWidth * (isTravel ? 4 : 40)).round();
        final entry = batches.putIfAbsent((
          colorId,
          widthBucket,
        ), () => _StrokeBatch(color, strokeWidth, isTravel));
        if (isTravel) {
          final p0 = projectWithOffset(
            v[0] - originX,
            v[1] - originY,
            0,
            adx,
            ady,
          );
          final p1 = projectWithOffset(
            v[3] - originX,
            v[4] - originY,
            0,
            adx,
            ady,
          );
          entry.add(p0.dx, p0.dy, p1.dx, p1.dy);
        } else {
          entry.add(v[0], v[1], v[3], v[4]);
        }
      }

      if (batches.isEmpty) continue;
      final origin = projectWithOffset(-originX, -originY, 0, adx, ady);
      plane.setTranslationRaw(origin.dx, origin.dy, 0);
      canvas.save();
      canvas.transform(plane.storage);
      for (final entry in batches.values) {
        if (entry.isTravel) {
          canvas.restore();
          entry.draw(canvas, linePaint, 0);
          canvas.save();
          canvas.transform(plane.storage);
        } else {
          entry.draw(canvas, linePaint, entry.width * scale * zoom);
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _Paths old) =>
      _bedsChanged(old) ||
      old.path != path ||
      old.firstLayer != firstLayer ||
      old.layer != layer ||
      old.travel != travel ||
      old.mode != mode ||
      old.originX != originX ||
      old.originY != originY ||
      !listEquals(old.filamentColors, filamentColors) ||
      !listEquals(old.layerEvents, layerEvents);

  bool _bedsChanged(_Paths old) =>
      old.spatial != spatial ||
      old.camera != camera ||
      old.plateCount != plateCount ||
      old.activePlate != activePlate ||
      old.width != width ||
      old.depth != depth ||
      old.bedShape.length != bedShape.length ||
      List.generate(
        bedShape.length,
        (i) => i,
      ).any((i) => !listEquals(old.bedShape[i], bedShape[i]));
}

class _StrokeBatch {
  _StrokeBatch(this.color, this.width, this.isTravel);

  final Color color;
  final double width;
  final bool isTravel;
  final _path = Path();
  double _startX = 0, _startY = 0, _endX = 0, _endY = 0;
  bool _pending = false;

  void add(double startX, double startY, double endX, double endY) {
    // Sharing a contour gives connected moves round joins and one continuous
    // shaded surface along the road.
    if (!_pending || _endX != startX || _endY != startY) {
      _commitLine();
      _path.moveTo(startX, startY);
      _startX = startX;
      _startY = startY;
    } else {
      final dx = startX - _startX, dy = startY - _startY;
      final nextX = endX - startX, nextY = endY - startY;
      if (dx * nextY != dy * nextX || dx * nextX + dy * nextY < 0) {
        _commitLine();
        _startX = startX;
        _startY = startY;
      }
    }
    _endX = endX;
    _endY = endY;
    _pending = true;
  }

  void _commitLine() {
    if (_pending) _path.lineTo(_endX, _endY);
    _pending = false;
  }

  void draw(Canvas canvas, Paint paint, double apparentWidth) {
    _commitLine();
    paint.strokeWidth = width;
    final shaded = apparentWidth >= 1.6;
    if (shaded) {
      paint.color = Color.lerp(color, const Color(0xff17191c), .56)!;
      canvas.drawPath(_path, paint);
      paint.strokeWidth = width * .74;
    }
    paint.color = color;
    canvas.drawPath(_path, paint);
    if (apparentWidth >= 4) {
      paint
        ..strokeWidth = width * .24
        ..color = Color.lerp(color, const Color(0xffffffff), .22)!;
      canvas.drawPath(_path, paint);
    }
  }
}
