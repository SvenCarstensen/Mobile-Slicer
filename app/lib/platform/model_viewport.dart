import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../domain/mesh.dart';
import '../domain/object_transform.dart';
import '../domain/paint_selection.dart';

typedef CutViewportPlane =
    bool Function(
      String id,
      int revision,
      int version,
      List<double> origin,
      List<double> normal,
    );

typedef MoveViewportObject =
    bool Function(String id, double dx, double dy, int revision);
typedef TransformViewportObject =
    bool Function(
      Set<String> ids,
      TransformTool tool,
      List<double> delta,
      int revision,
    );
typedef PaintViewportRegion =
    Future<bool> Function(
      String id,
      int facet,
      String tool,
      int value,
      int revision,
      int configuration,
    );

/// Projected 4x4 planar homography and screen corners for the 5 desktop-style
/// build-plate action icons lying flat on the build-plate plane beside a plate.
class PlateControlLayout {
  final int plate;
  final bool active;
  final List<double> matrix;
  final List<Offset> corners;
  final Offset anchor;
  final double minIconAxis;
  const PlateControlLayout({
    required this.plate,
    required this.active,
    required this.matrix,
    required this.corners,
    required this.anchor,
    required this.minIconAxis,
  });
}

/// Shared viewport contract; iOS registers Metal and Android registers OpenGL ES 3.0.
class ModelViewport extends StatefulWidget {
  final MeshData? mesh;
  final List<Map<String, Object?>> objects;
  final String? selectedId;
  final Set<String> selectedIds;
  final ValueChanged<String>? onSelect;
  final void Function(int plate, String? objectId)? onSelectPlate;
  final void Function(int plate, String action)? onPlateAction;
  final ValueChanged<List<PlateControlLayout>>? onPlateControls;
  final List<Map<String, Object?>> plateStates;
  final ValueChanged<String>? onMoveStart;
  final ValueChanged<Offset>? onPlateContextMenu;
  final MoveViewportObject? onMove;
  final TransformViewportObject? onTransform;
  final TransformTool transformTool;
  final Map<String, Object?>? cutPlane;
  final CutViewportPlane? onCutPlane;
  final bool Function(Map<String, dynamic>)? onCutConnector;
  final String paintTool;
  final int paintValue;
  final double brushRadius;
  final PaintSelection paintSelection;
  final int paintConfiguration;
  final bool Function(String, List<int>, String, int, int)? onPaint;
  final PaintViewportRegion? onPaintRegion;
  final bool movementEnabled;
  final bool showLabels;
  final double scale, rotation, bed;
  final double? depth;
  final List<List<double>> bedShape;
  final String camera;
  final int plateCount, activePlate;
  final int revision, cameraReset;
  final List<List<double>> filamentColors;
  final int filamentColorVersion;
  const ModelViewport({
    super.key,
    this.mesh,
    this.objects = const [],
    this.selectedId,
    this.selectedIds = const {},
    this.onSelect,
    this.onSelectPlate,
    this.onPlateAction,
    this.onPlateControls,
    this.plateStates = const [],
    this.onMoveStart,
    this.onPlateContextMenu,
    this.onMove,
    this.onTransform,
    this.transformTool = TransformTool.none,
    this.cutPlane,
    this.onCutPlane,
    this.onCutConnector,
    this.paintTool = 'none',
    this.paintValue = 1,
    this.brushRadius = 4,
    this.paintSelection = PaintSelection.brush,
    this.paintConfiguration = 0,
    this.onPaint,
    this.onPaintRegion,
    this.movementEnabled = true,
    this.showLabels = false,
    required this.scale,
    required this.rotation,
    required this.bed,
    this.depth,
    this.bedShape = const [],
    this.camera = "iso",
    this.plateCount = 1,
    this.activePlate = 0,
    this.filamentColors = const [],
    this.filamentColorVersion = 0,
    required this.revision,
    required this.cameraReset,
  });
  @override
  State<ModelViewport> createState() => _ModelViewportState();
}

class _ModelViewportState extends State<ModelViewport>
    with WidgetsBindingObserver {
  MethodChannel? _channel;
  String? _error;
  String _language = 'en';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final language = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    if (_language != language) {
      _language = language;
      if (_channel != null) _send('setLanguage', language);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _requestRedraw();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _requestRedraw();
      });
    }
  }

  Future<void> _requestRedraw() async {
    try {
      await _channel?.invokeMethod<void>('redraw');
    } catch (_) {
      // Best-effort lifecycle redraw; ignore if platform view is disposing.
    }
  }

  Map<String, Object?> get _painting => {
    'paintTool': widget.paintTool,
    'paintValue': widget.paintValue,
    'brushRadius': widget.brushRadius,
    'paintSelection': widget.paintSelection.name,
    'paintConfiguration': widget.paintConfiguration,
  };

  Map<String, Object?> get _parameters => {
    'language': _language,
    'cutPlane': widget.cutPlane,
    'vertices': widget.mesh?.vertices,
    'objects': widget.objects,
    'selected': widget.selectedId,
    'selectedIds': widget.selectedIds.toList(),
    'scale': widget.scale,
    'rotation': widget.rotation,
    'bed': widget.bed,
    'depth': widget.depth ?? widget.bed,
    'bedShape': widget.bedShape,
    'plateCount': widget.plateCount,
    'activePlate': widget.activePlate,
    'plateStates': widget.plateStates,
    'filamentColors': widget.filamentColors,
    'revision': widget.revision,
    'movementEnabled': widget.movementEnabled && widget.onMove != null,
    'showLabels': widget.showLabels,
    ..._painting,
    'gizmoTool': widget.onTransform == null
        ? 'none'
        : widget.transformTool.name,
  };
  @override
  void didUpdateWidget(covariant ModelViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cutPlane?['version'] != oldWidget.cutPlane?['version'] ||
        widget.cutPlane?['enabled'] != oldWidget.cutPlane?['enabled']) {
      _send('setCutPlane', widget.cutPlane);
    }
    if (widget.paintTool != oldWidget.paintTool ||
        widget.paintValue != oldWidget.paintValue ||
        widget.brushRadius != oldWidget.brushRadius ||
        widget.paintSelection != oldWidget.paintSelection ||
        widget.paintConfiguration != oldWidget.paintConfiguration) {
      _send('setPainting', _painting);
    }
    if (widget.transformTool != oldWidget.transformTool ||
        (widget.onTransform != null) != (oldWidget.onTransform != null)) {
      _send(
        'setGizmoTool',
        widget.onTransform == null ? 'none' : widget.transformTool.name,
      );
    }
    if (widget.showLabels != oldWidget.showLabels) {
      _send('setShowLabels', widget.showLabels);
    }
    if (widget.selectedId != oldWidget.selectedId ||
        widget.activePlate != oldWidget.activePlate ||
        !setEquals(widget.selectedIds, oldWidget.selectedIds)) {
      _send('setSelection', {
        'selected': widget.selectedId,
        'selectedIds': widget.selectedIds.toList(),
        'activePlate': widget.activePlate,
      });
    }
    if (widget.movementEnabled != oldWidget.movementEnabled ||
        (widget.onMove != null) != (oldWidget.onMove != null)) {
      _send(
        'setMovementEnabled',
        widget.movementEnabled && widget.onMove != null,
      );
    }
    if (widget.revision != oldWidget.revision &&
        widget.mesh != null &&
        identical(widget.mesh, oldWidget.mesh) &&
        !identical(widget.objects, oldWidget.objects) &&
        widget.plateCount == oldWidget.plateCount &&
        widget.objects.length == oldWidget.objects.length) {
      _send('setPaintAnnotations', {
        'revision': widget.revision,
        'objects': [
          for (var index = 0; index < widget.objects.length; index++)
            if (!identical(widget.objects[index], oldWidget.objects[index]))
              {
                'id': widget.objects[index]['id'],
                'paint': widget.objects[index]['paint'],
              },
        ],
      });
    } else if (widget.revision != oldWidget.revision ||
        widget.plateCount != oldWidget.plateCount) {
      _send('setMesh', _parameters);
    } else {
      if (!_plateStatesEqual(widget.plateStates, oldWidget.plateStates)) {
        _send('setPlateStates', widget.plateStates);
      }
      if (widget.scale != oldWidget.scale ||
          widget.rotation != oldWidget.rotation ||
          widget.bed != oldWidget.bed ||
          widget.depth != oldWidget.depth) {
        _send('setTransform', {
          'scale': widget.scale,
          'rotation': widget.rotation,
          'bed': widget.bed,
          'depth': widget.depth ?? widget.bed,
        });
      }
    }
    if (widget.filamentColorVersion != oldWidget.filamentColorVersion) {
      _send('setFilamentColors', widget.filamentColors);
    }
    if (widget.cameraReset != oldWidget.cameraReset) {
      _send('setCamera', widget.camera);
    }
  }

  static bool _plateStatesEqual(
    List<Map<String, Object?>> a,
    List<Map<String, Object?>> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!mapEquals(a[i], b[i])) return false;
    }
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _send(String method, Object? args) async {
    try {
      await _channel?.invokeMethod<void>(method, args);
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'The 3D view could not be updated.');
      }
    }
  }

  void _onPlatformViewCreated(int id) {
    _channel = MethodChannel('plate_studio/viewport/$id');
    _channel!.setMethodCallHandler((call) async {
      if (!mounted) return false;
      if (call.method == 'cutConnectorChanged' && call.arguments is Map) {
        final args = Map<String, dynamic>.from(call.arguments as Map),
            plane = widget.cutPlane;
        if (plane == null ||
            plane['enabled'] != true ||
            plane['tool'] != 'connector' ||
            args['id'] != plane['id'] ||
            args['version'] != plane['version'] ||
            args['revision'] != widget.revision) {
          return false;
        }
        return widget.onCutConnector?.call(args) ?? false;
      }
      if (call.method == 'cutPlaneChanged' && call.arguments is Map) {
        final args = call.arguments as Map;
        final plane = widget.cutPlane;
        final origin = args['origin'], normal = args['normal'];
        if (plane == null ||
            plane['enabled'] != true ||
            args['id'] != plane['id'] ||
            args['revision'] != widget.revision ||
            args['version'] != plane['version'] ||
            origin is! List ||
            normal is! List ||
            origin.length != 3 ||
            normal.length != 3 ||
            [...origin, ...normal].any((v) => v is! num || !v.isFinite)) {
          return false;
        }
        return widget.onCutPlane?.call(
              args['id'] as String,
              args['revision'] as int,
              args['version'] as int,
              origin.map((v) => (v as num).toDouble()).toList(),
              normal.map((v) => (v as num).toDouble()).toList(),
            ) ??
            false;
      }
      if (call.method == 'paintFaces' && call.arguments is Map) {
        final args = call.arguments as Map;
        if (args['id'] is! String ||
            args['faces'] is! List ||
            args['tool'] is! String ||
            args['value'] is! int ||
            args['revision'] is! int ||
            (args['faces'] as List).any((v) => v is! int)) {
          return false;
        }
        return widget.onPaint?.call(
              args['id'] as String,
              (args['faces'] as List).cast<int>(),
              args['tool'] as String,
              args['value'] as int,
              args['revision'] as int,
            ) ??
            false;
      }
      if (call.method == 'paintRegion' && call.arguments is Map) {
        final args = call.arguments as Map;
        if (widget.paintSelection == PaintSelection.brush ||
            widget.paintTool == 'none' ||
            args['tool'] != widget.paintTool ||
            args['value'] != widget.paintValue ||
            args['revision'] != widget.revision ||
            args['configuration'] != widget.paintConfiguration ||
            args['id'] is! String ||
            args['facet'] is! int ||
            (args['facet'] as int) < 0 ||
            args['value'] is! int ||
            args['revision'] is! int ||
            args['configuration'] is! int) {
          return false;
        }
        return await widget.onPaintRegion?.call(
              args['id'] as String,
              args['facet'] as int,
              widget.paintTool,
              widget.paintValue,
              widget.revision,
              widget.paintConfiguration,
            ) ??
            false;
      }
      if (call.method == 'selected' && call.arguments is String) {
        widget.onSelect?.call(call.arguments as String);
      } else if (call.method == 'selectPlate' && call.arguments is Map) {
        final args = call.arguments as Map;
        final plate = args['plate'];
        final objectId = args['objectId'];
        if (plate is int && plate >= 0 && plate < widget.plateCount) {
          widget.onSelectPlate?.call(
            plate,
            objectId is String ? objectId : null,
          );
        }
      } else if (call.method == 'plateAction' && call.arguments is Map) {
        final args = call.arguments as Map;
        final plate = args['plate'];
        final action = args['action'];
        if (plate is int &&
            plate >= 0 &&
            plate < widget.plateCount &&
            action is String) {
          widget.onPlateAction?.call(plate, action);
        }
      } else if (call.method == 'plateControls' && call.arguments is List) {
        final layouts = <PlateControlLayout>[];
        for (final raw in call.arguments as List) {
          if (raw is! Map) continue;
          final plate = raw['plate'];
          final active = raw['active'];
          final minIconAxis = raw['minIconAxis'];
          final rawAnchor = raw['anchor'];
          final rawMatrix = raw['matrix'];
          final rawCorners = raw['corners'];
          if (plate is! int ||
              plate < 0 ||
              plate >= widget.plateCount ||
              active is! bool ||
              minIconAxis is! num ||
              !minIconAxis.isFinite ||
              rawAnchor is! List ||
              rawAnchor.length != 2 ||
              rawAnchor[0] is! num ||
              rawAnchor[1] is! num ||
              rawMatrix is! List ||
              rawMatrix.length != 16 ||
              rawCorners is! List ||
              rawCorners.length != 4) {
            continue;
          }
          final matrix = <double>[];
          var valid = true;
          for (final v in rawMatrix) {
            if (v is! num || !v.isFinite) {
              valid = false;
              break;
            }
            matrix.add(v.toDouble());
          }
          if (!valid) continue;
          final corners = <Offset>[];
          for (final c in rawCorners) {
            if (c is! List ||
                c.length != 2 ||
                c[0] is! num ||
                c[1] is! num ||
                !(c[0] as num).isFinite ||
                !(c[1] as num).isFinite) {
              valid = false;
              break;
            }
            corners.add(
              Offset((c[0] as num).toDouble(), (c[1] as num).toDouble()),
            );
          }
          if (!valid) continue;
          layouts.add(
            PlateControlLayout(
              plate: plate,
              active: active,
              matrix: matrix,
              corners: corners,
              anchor: Offset(
                (rawAnchor[0] as num).toDouble(),
                (rawAnchor[1] as num).toDouble(),
              ),
              minIconAxis: minIconAxis.toDouble(),
            ),
          );
        }
        widget.onPlateControls?.call(layouts);
      } else if (call.method == 'moveStarted' && call.arguments is String) {
        widget.onMoveStart?.call(call.arguments as String);
      } else if (call.method == 'plateContextMenu' && call.arguments is Map) {
        final args = call.arguments as Map;
        final x = args['x'], y = args['y'];
        final box = context.findRenderObject();
        if (mounted &&
            x is num &&
            y is num &&
            x.isFinite &&
            y.isFinite &&
            box is RenderBox) {
          widget.onPlateContextMenu?.call(
            box.localToGlobal(Offset(x.toDouble(), y.toDouble())),
          );
        }
      } else if (call.method == 'transformObject' && call.arguments is Map) {
        final args = call.arguments as Map;
        final tool = TransformTool.values
            .where((t) => t.name == args['tool'])
            .firstOrNull;
        final delta = args['delta'];
        final ids = args['ids'];
        if (!widget.movementEnabled ||
            tool == null ||
            tool == TransformTool.none ||
            tool != widget.transformTool ||
            ids is! List ||
            ids.isEmpty ||
            ids.any((v) => v is! String) ||
            ids.toSet().length != ids.length ||
            !setEquals(ids.toSet(), widget.selectedIds) ||
            args['revision'] is! int ||
            delta is! List ||
            delta.length != 3 ||
            delta.any((v) => v is! num || !v.isFinite)) {
          return false;
        }
        return widget.onTransform?.call(
              ids.cast<String>().toSet(),
              tool,
              delta.map((v) => (v as num).toDouble()).toList(),
              args['revision'] as int,
            ) ??
            false;
      } else if (call.method == 'moveObject' && call.arguments is Map) {
        final args = call.arguments as Map;
        if (!widget.movementEnabled ||
            args['id'] is! String ||
            args['dx'] is! num ||
            args['dy'] is! num ||
            args['revision'] is! int) {
          return false;
        }
        return widget.onMove?.call(
              args['id'] as String,
              (args['dx'] as num).toDouble(),
              (args['dy'] as num).toDouble(),
              args['revision'] as int,
            ) ??
            false;
      }
      return null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
        child: Text(
          context.tr(_error!),
          style: const TextStyle(color: Colors.white),
        ),
      );
    }
    final recognizers = {
      Factory<OneSequenceGestureRecognizer>(() => EagerGestureRecognizer()),
    };
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return UiKitView(
        viewType: 'plate_studio/viewport',
        creationParams: _parameters,
        creationParamsCodec: const StandardMessageCodec(),
        gestureRecognizers: recognizers,
        onPlatformViewCreated: _onPlatformViewCreated,
      );
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      // AndroidView forwards touch gestures but does not forward wheel signals.
      return Listener(
        onPointerSignal: (event) {
          if (event is PointerScrollEvent &&
              event.kind == PointerDeviceKind.mouse &&
              event.scrollDelta.dy != 0) {
            GestureBinding.instance.pointerSignalResolver.register(event, (_) {
              _send('zoomAtPointer', {
                'x': event.localPosition.dx,
                'y': event.localPosition.dy,
                'scrollDeltaY': event.scrollDelta.dy,
              });
            });
          }
        },
        child: AndroidView(
          viewType: 'plate_studio/viewport',
          creationParams: _parameters,
          creationParamsCodec: const StandardMessageCodec(),
          gestureRecognizers: recognizers,
          onPlatformViewCreated: _onPlatformViewCreated,
        ),
      );
    }
    return const Center(
      child: Icon(Icons.view_in_ar, color: Color(0xff68c6a1), size: 96),
    );
  }
}
