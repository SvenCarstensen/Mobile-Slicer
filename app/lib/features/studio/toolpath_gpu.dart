part of 'toolpath_view.dart';

typedef _GpuFrameRange = ({
  int first,
  int count,
  int travelFirst,
  int travelCount,
  double travelScale,
  double travelMinWidth,
});

// Reserve the mesh payload once. Growing the default message buffer can
// temporarily duplicate hundreds of MiB during a large upload.
class _GpuMethodCodec extends StandardMethodCodec {
  const _GpuMethodCodec();

  @override
  ByteData encodeMethodCall(MethodCall call) {
    if (call.method != 'upload') return super.encodeMethodCall(call);
    final args = call.arguments as Map;
    // The small header includes the method, map keys, texture ID and padding.
    final capacity = args.values.whereType<TypedData>().fold<int>(
      256,
      (total, data) => total + data.lengthInBytes,
    );
    final buffer = WriteBuffer(startCapacity: capacity);
    messageCodec.writeValue(buffer, call.method);
    messageCodec.writeValue(buffer, args);
    return buffer.done();
  }
}

// The texture occupies the untransformed viewport. InteractiveViewer still
// owns gestures and the scene-to-viewport transformation of the build plates.
class _GpuViewport extends StatefulWidget {
  const _GpuViewport({
    required this.painter,
    required this.size,
    required this.transform,
    required this.viewer,
  });

  final _Paths painter;
  final Size size;
  final TransformationController transform;
  final Widget Function(CustomPainter) viewer;

  @override
  State<_GpuViewport> createState() => _GpuViewportState();
}

class _GpuViewportState extends State<_GpuViewport> {
  static const _channel = MethodChannel(
    'plate_studio/toolpath_gpu',
    _GpuMethodCodec(),
  );
  _GpuTarget? _target, _failed;
  _GpuGeometry? _cachedGeometry, _uploadedGeometry;
  _GpuMeshData? _mesh, _uploadedMesh;
  (int, int)? _lastRenderSize;
  Timer? _settle;
  int _slowFrames = 0;
  static const _idleDelay = Duration(milliseconds: 160);
  static const _frameBudget = Duration(microseconds: 16667);
  int? _textureId;
  bool _unsupported = false, _ready = false;
  bool _busy = false, _scheduled = false, _dirty = false;
  Float32List? _lastProjection;
  _GpuFrameRange? _lastRange;

  @override
  void initState() {
    super.initState();
    widget.transform.addListener(_motion);
    widget.painter.camera.addListener(_motion);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTarget();
  }

  @override
  void didUpdateWidget(covariant _GpuViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.transform != oldWidget.transform) {
      oldWidget.transform.removeListener(_motion);
      widget.transform.addListener(_motion);
    }
    if (widget.painter.camera != oldWidget.painter.camera) {
      oldWidget.painter.camera.removeListener(_motion);
      widget.painter.camera.addListener(_motion);
    }
    _syncTarget();
  }

  // Only actual camera changes lower resolution. A layer or color change
  // should still draw at full quality when the camera is stationary.
  void _motion() {
    if (!_pending) return;
    _settle?.cancel();
    _settle = Timer(_idleDelay, () {
      _stopMotion();
      _request();
    });
    _request();
  }

  void _stopMotion() {
    _settle?.cancel();
    _settle = null;
    _slowFrames = 0;
  }

  (int, int) _renderSize((int, int) full) {
    if (_settle == null) return full;
    // Keep the cheaper tier until idle to avoid reallocating targets on
    // alternating fast and slow frames.
    final quarters = _slowFrames >= 2 ? 2 : 3;
    return (
      math.max(1, full.$1 * quarters ~/ 4),
      math.max(1, full.$2 * quarters ~/ 4),
    );
  }

  void _syncTarget() {
    final p = widget.painter;
    if (_failed != null && !identical(_failed!.geometry.path, p.path)) {
      _failed = null;
    }
    final supported =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android);
    final size = widget.size;
    final eligible =
        supported &&
        !_unsupported &&
        p.spatial &&
        p.path.segments > 0 &&
        size.width > 36 &&
        size.height > 36 &&
        size.isFinite;
    if (eligible) {
      final ratio = MediaQuery.devicePixelRatioOf(context);
      final width = size.width * ratio, height = size.height * ratio;
      // Match the native surface limits, including on an oversized display.
      final scale = math.min(
        1.0,
        math.min(
          4096 / math.max(width, height),
          math.sqrt(8000000 / (width * height)),
        ),
      );
      final geometry = _GpuGeometry(
        p.path,
        p.mode,
        p.filamentColors,
        p.layerEvents,
      );
      final previous = _target?.geometry;
      _target = _GpuTarget(
        previous != null && previous.matches(geometry) ? previous : geometry,
        (
          math.max(1, (width * scale).floor()),
          math.max(1, (height * scale).floor()),
        ),
      );
    } else {
      _target = null;
      _stopMotion();
    }
    if (_target != null || _textureId != null || _mesh != null) _request();
  }

  bool _isCurrent(_GpuTarget target) =>
      mounted && _target != null && target.matches(_target!);

  bool get _pending =>
      _target != null &&
      !_unsupported &&
      !(_failed?.matches(_target!) ?? false);

  bool get _visible =>
      _pending &&
      _ready &&
      _textureId != null &&
      (_uploadedGeometry?.matches(_target!.geometry) ?? false);

  // Coalesce all camera/gesture changes in a Flutter frame. The method
  // channel never accumulates a queue of render calls from pointer events.
  void _request() {
    if (!mounted ||
        (!_pending && _textureId == null && _mesh == null && !_busy)) {
      return;
    }
    _dirty = true;
    if (_scheduled || _busy) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted && _dirty) unawaited(_update());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _disposeId(int id) async {
    try {
      await _channel.invokeMethod<void>('dispose', {'id': id});
    } catch (_) {
      // A detached engine can already have released its texture registry.
    }
  }

  Future<void> _releaseTexture() async {
    final id = _textureId;
    _textureId = null;
    _lastRenderSize = null;
    _uploadedGeometry = null;
    _uploadedMesh = null;
    _lastProjection = null;
    _lastRange = null;
    _ready = false;
    if (id != null) await _disposeId(id);
  }

  Future<void> _update() async {
    _busy = true;
    _dirty = false;
    final target = _target;
    try {
      if (target == null || !_pending) {
        _mesh = null;
        _cachedGeometry = null;
        await _releaseTexture();
        return;
      }
      if (_textureId == null) {
        final id = await _channel.invokeMethod<int>('create', {
          'width': target.size.$1,
          'height': target.size.$2,
        });
        if (id == null) {
          if (_isCurrent(target)) {
            setState(() => _unsupported = true);
          }
          return;
        }
        if (!_isCurrent(target)) {
          await _disposeId(id);
          return;
        }
        _textureId = id;
      }
      final needsUpload =
          !(_uploadedGeometry?.matches(target.geometry) ?? false);
      if (needsUpload &&
          (!(_cachedGeometry?.matches(target.geometry) ?? false) ||
              !_mesh!.hasBuffers)) {
        _mesh = null;
        _cachedGeometry = null;
        final result = await compute(_buildGpuMesh, target.geometry);
        if (!mounted ||
            !(_target?.geometry.matches(target.geometry) ?? false)) {
          return;
        }
        if (result == null) throw StateError('GPU mesh exceeds its limits');
        _mesh = result;
        _cachedGeometry = target.geometry;
        if (!_isCurrent(target)) return;
      }
      final id = _textureId!;
      if (needsUpload) {
        final mesh = _mesh!;
        if (defaultTargetPlatform == TargetPlatform.android) {
          // StandardMessageCodec materializes all three arrays on the JVM
          // heap before the native upload handler can reject a large mesh.
          final budget = await _channel.invokeMethod<int>('meshBudget');
          if (!_isCurrent(target)) return;
          final bytes =
              mesh.vertices!.lengthInBytes +
              mesh.indices!.lengthInBytes +
              mesh.travels!.lengthInBytes;
          if (budget == null || bytes > budget) {
            throw StateError('Insufficient memory for GPU mesh upload');
          }
        }
        _ready = false;
        _uploadedGeometry = null;
        _uploadedMesh = null;
        final uploaded = await _channel.invokeMethod<bool>('upload', {
          'id': id,
          'vertices': mesh.vertices!,
          'indices': mesh.indices!,
          if (mesh.travels!.isNotEmpty) 'travels': mesh.travels!,
        });
        mesh.releaseBuffers();
        if (uploaded != true) throw StateError('GPU mesh upload failed');
        if (!mounted || _textureId != id) return;
        _uploadedGeometry = target.geometry;
        _uploadedMesh = mesh;
        _mesh = null;
        _cachedGeometry = null;
        _lastProjection = null;
        if (!_isCurrent(target)) return;
      }
      // A stale capture from a resize/style change is no longer needed
      // when the requested geometry is already resident on the GPU.
      _mesh = null;
      _cachedGeometry = null;
      final mesh = _uploadedMesh!;
      final p = widget.painter;
      final size = widget.size;
      final viewer = widget.transform.value;
      final scale = p._layout(size).s;
      final projection = mesh.projection(p, size, viewer, scale);
      final first = mesh.layerOffsets[p.firstLayer];
      final travelFirst = mesh.travelOffsets[p.firstLayer];
      final renderSize = _renderSize(target.size);
      final textureRatio = math.min(
        renderSize.$1 / size.width,
        renderSize.$2 / size.height,
      );
      final strokeScale = viewer.getMaxScaleOnAxis() * textureRatio;
      final range = (
        first: first,
        count: mesh.layerOffsets[p.layer + 1] - first,
        travelFirst: travelFirst,
        travelCount: p.travel
            ? mesh.travelOffsets[p.layer + 1] - travelFirst
            : 0,
        travelScale: scale * strokeScale,
        travelMinWidth: .65 * strokeScale,
      );
      if (_ready &&
          _lastRenderSize == renderSize &&
          listEquals(_lastProjection, projection) &&
          _lastRange == range) {
        return;
      }
      final interactive = _settle != null;
      final latency = Stopwatch()..start();
      final rendered = await _channel.invokeMethod<bool>('render', {
        'id': id,
        'width': renderSize.$1,
        'height': renderSize.$2,
        'transform': projection,
        'first': range.first,
        'count': range.count,
        'travelFirst': range.travelFirst,
        'travelCount': range.travelCount,
        'travelScale': range.travelScale,
        'travelMinWidth': range.travelMinWidth,
      });
      latency.stop();
      if (rendered != true) throw StateError('GPU mesh rendering failed');
      if (!mounted || _textureId != id) return;
      // Remember even a superseded frame. If the view changed twice while
      // rendering, the next request must compare against the real surface.
      _lastRenderSize = renderSize;
      _lastProjection = projection;
      _lastRange = range;
      if (!_isCurrent(target)) return;
      if (interactive && _settle != null && _slowFrames < 2) {
        _slowFrames = latency.elapsed > _frameBudget ? _slowFrames + 1 : 0;
      }
      if (!_ready) setState(() => _ready = true);
    } catch (error) {
      if (target != null && _isCurrent(target)) {
        setState(() {
          _failed = target;
          if (error is MissingPluginException) _unsupported = true;
          _mesh = null;
          _cachedGeometry = null;
        });
        await _releaseTexture();
      }
    } finally {
      _busy = false;
      if (_dirty && mounted) {
        // A pose received while a render was pending is already from a newer
        // Flutter frame. Submit it immediately if the resident mesh is still
        // current, rather than delaying it by another refresh interval.
        if (_visible) {
          unawaited(_update());
        } else {
          _request();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final painter = widget.painter;
    final active = _visible;
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.hardEdge,
      children: [
        widget.viewer(_pending ? _GpuBedsPainter(painter) : painter),
        if (active)
          IgnorePointer(
            child: Texture(
              key: const Key('toolpath-gpu-texture'),
              textureId: _textureId!,
              filterQuality: FilterQuality.low,
            ),
          ),
        if (_pending && !active)
          const IgnorePointer(
            child: Center(
              child: Icon(
                Icons.hourglass_top,
                key: Key('toolpath-gpu-loading'),
                color: studioMutedText,
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _stopMotion();
    widget.transform.removeListener(_motion);
    widget.painter.camera.removeListener(_motion);
    _mesh = null;
    _cachedGeometry = null;
    unawaited(_releaseTexture());
    super.dispose();
  }
}

class _GpuBedsPainter extends CustomPainter {
  _GpuBedsPainter(this.paths) : super(repaint: paths.camera);
  final _Paths paths;

  @override
  void paint(Canvas canvas, Size size) =>
      paths._paint(canvas, size, bedsOnly: true);

  @override
  bool shouldRepaint(covariant _GpuBedsPainter oldDelegate) =>
      paths._bedsChanged(oldDelegate.paths);
}

class _GpuTarget {
  const _GpuTarget(this.geometry, this.size);
  final _GpuGeometry geometry;
  final (int, int) size;

  bool matches(_GpuTarget other) =>
      identical(this, other) ||
      (size == other.size && geometry.matches(other.geometry));
}

class _GpuGeometry {
  _GpuGeometry(
    this.path,
    this.mode,
    List<Color> colors,
    List<LayerEvent> events,
  ) : palette = mode == 'Filament' ? List<Color>.of(colors) : const [],
      eventColors = {
        if (mode == 'Filament')
          for (final event in events)
            if (event.color != null)
              event.height: FilamentPalette.parseHex(event.color),
      };

  final Toolpath path;
  final String mode;
  final List<Color> palette;
  final Map<int, Color> eventColors;

  bool matches(_GpuGeometry other) =>
      identical(this, other) ||
      (identical(path, other.path) &&
          mode == other.mode &&
          listEquals(palette, other.palette) &&
          mapEquals(eventColors, other.eventColors));
}

class _GpuMeshData {
  _GpuMeshData(
    this.vertices,
    this.indices,
    this.travels,
    this.layerOffsets,
    this.travelOffsets,
    this.low,
    this.high,
  );
  Uint8List? vertices;
  Int32List? indices;
  Float32List? travels;
  final Int32List layerOffsets, travelOffsets;
  final _Vector low, high;

  bool get hasBuffers => vertices != null;

  // Native owns the immutable mesh after upload. Keep only the projection
  // bounds and layer offsets in Dart until another surface needs a mesh.
  void releaseBuffers() {
    vertices = null;
    indices = null;
    travels = null;
  }

  // Reproduce the CPU orthographic projection and compose the complete
  // InteractiveViewer transform before mapping viewport pixels to clip space.
  Float32List projection(_Paths p, Size size, Matrix4 viewer, double s) {
    final scale = s * _Paths._spatialScale;
    final cosY = math.cos(p.yaw), sinY = math.sin(p.yaw);
    final cosP = math.cos(p.pitch), sinP = math.sin(p.pitch);
    final offset = PlateLayout.plateOffset(
      p.activePlate,
      p.plateCount,
      p.width,
      p.depth,
    );
    final a = offset[0] - p.originX - p.width / 2;
    final b = offset[1] - p.originY - p.depth / 2;
    final x = [
      scale * cosY,
      -scale * sinY,
      0.0,
      size.width / 2 + scale * (a * cosY - b * sinY),
    ];
    final y = [
      -scale * sinY * sinP,
      -scale * cosY * sinP,
      -scale * cosP,
      size.height * .6 - scale * (a * sinY + b * cosY) * sinP,
    ];
    // Depth is positive towards the camera in the CPU projection. Reverse
    // it for the native depth test and keep the whole mesh inside [0, 1].
    final dx = -sinY * cosP, dy = -cosY * cosP, dz = sinP;
    final near =
        dx * (dx >= 0 ? high.x : low.x) +
        dy * (dy >= 0 ? high.y : low.y) +
        dz * (dz >= 0 ? high.z : low.z);
    final far =
        dx * (dx >= 0 ? low.x : high.x) +
        dy * (dy >= 0 ? low.y : high.y) +
        dz * (dz >= 0 ? low.z : high.z);
    final range = math.max(.001, (near - far) / .98);
    final center = (near + far) * .5;
    final z = [-dx / range, -dy / range, -dz / range, .5 + center / range];
    final t = viewer.storage;
    final matrix = Float32List(16);
    for (var i = 0; i < 4; i++) {
      final translation = i == 3 ? 1.0 : 0.0;
      final screenX = t[0] * x[i] + t[4] * y[i] + t[12] * translation;
      final screenY = t[1] * x[i] + t[5] * y[i] + t[13] * translation;
      matrix[i * 4] = 2 * screenX / size.width - translation;
      matrix[i * 4 + 1] = translation - 2 * screenY / size.height;
      matrix[i * 4 + 2] = z[i];
      matrix[i * 4 + 3] = translation;
    }
    return matrix;
  }
}

// Full bead bevels improve close-ups of small meshes. Dense previews use the
// four-sided contact profile, which keeps planar walls closed and reduces
// triangle count and subpixel shading patterns during orbit.
_GpuMeshData? _buildGpuMesh(_GpuGeometry request) {
  final detailed = request.path.segments <= 30000;
  try {
    // Count the geometry after continuous-road joins, caps and seam contacts.
    // Very large source paths can still produce a small mesh when consecutive
    // moves are collinear. Reject an oversized actual mesh before allocating
    // large buffers, and fill the final arrays directly on the second pass.
    final counter = _GpuMeshBuilder.count(request.path.layers.length);
    _captureGpuMesh(request, detailed, counter);
    final buffer = _GpuMeshBuilder.allocate(counter.finishPlan());
    _captureGpuMesh(request, detailed, buffer);
    return buffer.finish();
  } on _GpuMeshLimit {
    return null;
  }
}

void _captureGpuMesh(
  _GpuGeometry request,
  bool detailed,
  _GpuMeshBuilder buffer,
) {
  final path = request.path;
  final mesh = _ExtrusionMesh(Offset.zero, 1, 1, 0, 1, 0, Rect.zero, buffer);
  Color? changedColor;
  for (var i = 0; i < path.layers.length; i++) {
    final layer = path.layers[i];
    final height = _layerHeight(path, i);
    changedColor =
        request.eventColors[LayerEvent.heightFor(layer.z)] ?? changedColor;
    mesh.startLayer(
      longRoads: false,
      shallowStripWidth: 8,
      detail: detailed,
      sloped: false,
      hasPreviousLayer: i > 0 && layer.z > path.layers[i - 1].z,
      level: layer.z,
      layerHeight: height,
    );
    for (final move in layer.segments) {
      if (move[7] < 0 || move[6] <= 0) {
        mesh.finishRoad();
        if (move[7] < 0) buffer.travel(move);
        continue;
      }
      // add() keeps consecutive collinear moves in the same span and emits
      // a new ring only at a change of direction, width or visible style.
      mesh.add(
        move,
        _Paths._styleFor(move, changedColor, request.mode, request.palette).$2,
        height,
        overviewMinWidth: 0,
        detailed: detailed,
        level: _isLevelRoad(move, layer.z) ? layer.z : null,
      );
    }
    mesh.finishRoad();
    buffer.finishLayer(i);
  }
}

class _GpuMeshLimit implements Exception {
  const _GpuMeshLimit();
}

class _GpuMeshPlan {
  _GpuMeshPlan(int layers)
    : layerOffsets = Int32List(layers + 1),
      travelOffsets = Int32List(layers + 1),
      exteriorStarts = Int32List(layers);

  final Int32List layerOffsets, travelOffsets, exteriorStarts;
  int vertexCount = 0, indexCount = 0, travelCount = 0;
}

// A topology-only pass reserves exactly the bytes to upload, including the
// per-layer index ordering. During capture, opaque shaded vertices and
// absolute indices go straight into the final typed arrays.
class _GpuMeshBuilder {
  _GpuMeshBuilder.count(int layers)
    : _plan = _GpuMeshPlan(layers),
      _vertices = null,
      _indices = null,
      _travels = null;

  _GpuMeshBuilder.allocate(_GpuMeshPlan plan)
    : _plan = plan,
      _vertices = Uint8List(plan.vertexCount * 16),
      _indices = Int32List(plan.indexCount),
      _travels = Float32List(plan.travelCount * 7),
      _nextExterior = plan.exteriorStarts.first;

  static const _maximumBytes = 256 * 1024 * 1024;
  final _GpuMeshPlan _plan;
  final Uint8List? _vertices;
  final Int32List? _indices;
  final Float32List? _travels;
  late final ByteData _vertexData = ByteData.sublistView(_vertices!);
  int _writtenVertices = 0, _writtenTravels = 0;
  int _exteriorIndexCount = 0, _nextNormal = 0, _nextExterior = 0;
  double _minX = double.infinity,
      _minY = double.infinity,
      _minZ = double.infinity;
  double _maxX = double.negativeInfinity,
      _maxY = double.negativeInfinity,
      _maxZ = double.negativeInfinity;

  bool get counting => _vertices == null;

  void _checkBudget() {
    final bytes =
        _plan.vertexCount * 16 +
        _plan.indexCount * 4 +
        _plan.travelCount * 7 * 4;
    if (bytes > _maximumBytes) {
      throw const _GpuMeshLimit();
    }
  }

  void countRing(int sides) {
    _plan.vertexCount += sides;
    _checkBudget();
  }

  void vertex(double x, double y, double z, int argb) {
    if (!x.isFinite || !y.isFinite || !z.isFinite) throw const _GpuMeshLimit();
    final offset = _writtenVertices++ * 16;
    _vertexData
      ..setFloat32(offset, x, Endian.little)
      ..setFloat32(offset + 4, y, Endian.little)
      ..setFloat32(offset + 8, z, Endian.little)
      ..setUint8(offset + 12, (argb >> 16) & 255)
      ..setUint8(offset + 13, (argb >> 8) & 255)
      ..setUint8(offset + 14, argb & 255)
      ..setUint8(offset + 15, 255);
    _minX = math.min(_minX, x);
    _minY = math.min(_minY, y);
    _minZ = math.min(_minZ, z);
    _maxX = math.max(_maxX, x);
    _maxY = math.max(_maxY, y);
    _maxZ = math.max(_maxZ, z);
  }

  void triangle(int a, int b, int c, bool exterior) {
    if (counting) {
      _plan.indexCount += 3;
      if (exterior) _exteriorIndexCount += 3;
      _checkBudget();
      return;
    }
    final offset = exterior ? _nextExterior : _nextNormal;
    final indices = _indices!;
    indices[offset] = a;
    indices[offset + 1] = b;
    indices[offset + 2] = c;
    if (exterior) {
      _nextExterior += 3;
    } else {
      _nextNormal += 3;
    }
  }

  void travel(List<double> move) {
    if (counting) {
      _plan.travelCount++;
      _checkBudget();
      return;
    }
    final offset = _writtenTravels++ * 7;
    _travels!.setRange(offset, offset + 7, move);
    // Imported negative widths have the same appearance as a zero width.
    _travels[offset + 6] = math.max(0.0, _travels[offset + 6]);
  }

  void finishLayer(int layer) {
    // Exterior walls draw after the remaining roads of their layer, so their
    // color takes priority on coincident roofs. Both groups are contiguous.
    if (counting) {
      _plan.exteriorStarts[layer] = _plan.indexCount - _exteriorIndexCount;
      _plan.layerOffsets[layer + 1] = _plan.indexCount;
      _plan.travelOffsets[layer + 1] = _plan.travelCount;
      _exteriorIndexCount = 0;
      return;
    }
    final end = _plan.layerOffsets[layer + 1];
    if (_nextNormal != _plan.exteriorStarts[layer] ||
        _nextExterior != end ||
        _writtenTravels != _plan.travelOffsets[layer + 1]) {
      throw StateError('GPU mesh does not match the topology plan');
    }
    _nextNormal = end;
    if (layer + 1 < _plan.exteriorStarts.length) {
      _nextExterior = _plan.exteriorStarts[layer + 1];
    }
  }

  _GpuMeshPlan finishPlan() {
    if ((_plan.vertexCount == 0 || _plan.indexCount == 0) &&
        _plan.travelCount == 0) {
      throw const _GpuMeshLimit();
    }
    return _plan;
  }

  _GpuMeshData finish() {
    if (_writtenVertices != _plan.vertexCount ||
        _writtenTravels != _plan.travelCount) {
      throw StateError('GPU mesh does not match the topology plan');
    }
    return _GpuMeshData(
      _vertices!,
      _indices!,
      _travels!,
      _plan.layerOffsets,
      _plan.travelOffsets,
      _writtenVertices == 0
          ? (x: 0.0, y: 0.0, z: 0.0)
          : (x: _minX, y: _minY, z: _minZ),
      _writtenVertices == 0
          ? (x: 0.0, y: 0.0, z: 0.0)
          : (x: _maxX, y: _maxY, z: _maxZ),
    );
  }
}
