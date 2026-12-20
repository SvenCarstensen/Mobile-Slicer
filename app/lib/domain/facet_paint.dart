import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

/// Large fills use one ASCII character per facet, with zero for unpainted
/// facets. Smaller selections retain the original list of [facet, state].
Object writeFacetPaint(
  Map<int, int> faces,
  int facetCount, {
  bool compact = false,
}) {
  if ((compact || faces.length > 16384) && faces.length * 8 > facetCount) {
    final codes = Uint8List(facetCount)..fillRange(0, facetCount, 0x30);
    faces.forEach((face, state) {
      codes[face] = state < 10 ? 0x30 + state : 0x41 + state - 10;
    });
    return String.fromCharCodes(codes);
  }
  return [
    for (final entry in faces.entries) [entry.key, entry.value],
  ];
}

Map<int, int> readFacetPaint(Object? input, int facetCount, int limit) {
  if (input is String) {
    if (input.length != facetCount) {
      throw const FormatException('Invalid painted face.');
    }
    final states = Uint8List(facetCount);
    var count = 0;
    for (var face = 0; face < facetCount; face++) {
      final code = input.codeUnitAt(face);
      final int state;
      if (code >= 0x30 && code <= 0x39) {
        state = code - 0x30;
      } else if (code >= 0x41 && code <= 0x47) {
        state = code - 0x41 + 10;
      } else {
        throw const FormatException('Invalid painted face.');
      }
      if (state > limit) throw const FormatException('Invalid painted face.');
      states[face] = state;
      if (state != 0) count++;
    }
    return _freezeDensePaint(states, count);
  }
  if (input is! List) throw const FormatException('Invalid painting data.');
  final faces = <int, int>{};
  for (final row in input) {
    if (row is! List ||
        row.length != 2 ||
        row[0] is! int ||
        row[1] is! int ||
        row[0] < 0 ||
        row[0] >= facetCount ||
        row[1] < 1 ||
        row[1] > limit) {
      throw const FormatException('Invalid painted face.');
    }
    faces[row[0] as int] = row[1] as int;
  }
  if (faces.length < _storageThreshold(facetCount)) {
    return UnmodifiableMapView(faces);
  }
  final states = Uint8List(facetCount);
  faces.forEach((face, state) => states[face] = state);
  return _DenseFacetPaint(states, faces.length);
}

// Keep sparse selections cheap, and bound dense snapshots to one byte per facet.
int _storageThreshold(int facetCount) => math.max(64, facetCount ~/ 8);

Map<int, int> _freezeDensePaint(Uint8List states, int count) {
  if (count == 0) return const {};
  if (count >= _storageThreshold(states.length)) {
    return _DenseFacetPaint(states, count);
  }
  return UnmodifiableMapView({
    for (var face = 0; face < states.length; face++)
      if (states[face] != 0) face: states[face],
  });
}

/// Keep sparse brush strokes cheap, and bound dense region snapshots to one
/// byte per facet. The previous map can stay shared by earlier undo states.
Map<int, int> updateFacetPaint(
  Map<int, int> previous,
  int facetCount,
  List<int> faces,
  int value,
) {
  if (!faces.any((face) => (previous[face] ?? 0) != value)) return previous;
  final threshold = _storageThreshold(facetCount);
  if (previous is _DenseFacetPaint ||
      previous.length + (value == 0 ? 0 : faces.length) >= threshold) {
    final states = Uint8List(facetCount);
    if (previous is _DenseFacetPaint) {
      states.setAll(0, previous._states);
    } else {
      previous.forEach((face, state) => states[face] = state);
    }
    var count = previous.length;
    for (final face in faces) {
      final before = states[face];
      if (before == 0 && value != 0) count++;
      if (before != 0 && value == 0) count--;
      states[face] = value;
    }
    return _freezeDensePaint(states, count);
  }
  final next = {...previous};
  for (final face in faces) {
    if (value == 0) {
      next.remove(face);
    } else {
      next[face] = value;
    }
  }
  return UnmodifiableMapView(next);
}

class _DenseFacetPaint extends MapBase<int, int> {
  final Uint8List _states;
  @override
  final int length;
  _DenseFacetPaint(this._states, this.length);

  @override
  int? operator [](Object? key) {
    if (key is! int || key < 0 || key >= _states.length) return null;
    final value = _states[key];
    return value == 0 ? null : value;
  }

  @override
  Iterable<int> get keys sync* {
    for (var face = 0; face < _states.length; face++) {
      if (_states[face] != 0) yield face;
    }
  }

  @override
  void operator []=(int key, int value) =>
      throw UnsupportedError('Facet paint is immutable');

  @override
  int? remove(Object? key) =>
      throw UnsupportedError('Facet paint is immutable');

  @override
  void clear() => throw UnsupportedError('Facet paint is immutable');
}
