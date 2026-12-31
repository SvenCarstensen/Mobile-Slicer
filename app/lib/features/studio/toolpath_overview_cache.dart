part of 'toolpath_view.dart';

// Camera-independent rings and their original drawing operations for one
// fully contained planar overview layer. No clipped or sorted faces survive
// a camera change.
class _OverviewGeometry {
  const _OverviewGeometry(this.rings, this.colors, this.sections);

  // The upper and lower vertices of a planar prism share XY positions.
  // Store two XY pairs and the top and bottom Z for each four-vertex ring.
  final Float64List rings;
  final Int32List colors, sections;

  int get bytes =>
      rings.lengthInBytes + colors.lengthInBytes + sections.lengthInBytes;
}

class _OverviewCache {
  static const _maxBytes = 24 * 1024 * 1024;
  final layers = <int, _OverviewGeometry>{};
  var _bytes = 0;
  Toolpath? _path;
  int? _firstLayer;
  String? _mode;
  List<Color> _colors = const [];
  List<LayerEvent> _events = const [];

  void clear() {
    layers.clear();
    _bytes = 0;
    _path = null;
    _firstLayer = null;
    _mode = null;
    _colors = const [];
    _events = const [];
  }

  void prepare(
    Toolpath path,
    int firstLayer,
    String mode,
    List<Color> colors,
    List<LayerEvent> events,
  ) {
    if (identical(_path, path) &&
        _firstLayer == firstLayer &&
        _mode == mode &&
        listEquals(_colors, colors) &&
        listEquals(_events, events)) {
      return;
    }
    clear();
    _path = path;
    _firstLayer = firstLayer;
    _mode = mode;
    _colors = List.of(colors);
    _events = List.of(events);
  }

  // Bound both the retained cache and the transient cost of capturing an
  // unusually large layer. A move can create several rings at a seam.
  bool canCapture(int moves) => moves * 512 <= _maxBytes - _bytes;

  void store(int layer, _OverviewGeometry geometry) {
    if (_bytes + geometry.bytes > _maxBytes) return;
    layers[layer] = geometry;
    _bytes += geometry.bytes;
  }
}
