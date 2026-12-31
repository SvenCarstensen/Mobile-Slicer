part of 'toolpath.dart';

/// Parses the preview schema incrementally. Only a small batch of temporary
/// JSON arrays is decoded at a time, even when a single layer is very large.
class _PreviewFileReader {
  static FormatException fileTooLarge(int maxBytes) => FormatException(
    maxBytes == Toolpath.maximumFileBytes
        ? 'The toolpath preview exceeds 256 MiB.'
        : 'The toolpath preview exceeds the file size limit.',
  );
  static const _invalid = FormatException('Invalid toolpath preview.');
  static const _tooManySegments = FormatException(
    'Toolpath preview exceeds three million segments.',
  );
  static const _tooManyLayers = FormatException(
    'The toolpath contains too many layers.',
  );
  static const _bufferSize = 64 * 1024;
  static const _maximumRowBytes = 4096;
  static const _columns = 10;
  static const _rowsPerChunk = 1024;

  final RandomAccessFile _file;
  final int _maxBytes, _maxSegments, _maxLayers;
  final _buffer = Uint8List(_bufferSize);
  final _batch = Uint8List(_bufferSize);
  int _position = 0, _end = 0, _bytesRead = 0, _segmentsRead = 0;
  bool _eof = false;
  Float64List _chunk = Float64List(0);
  int _chunkOffset = 0;

  _PreviewFileReader(
    this._file,
    this._maxBytes,
    this._maxSegments,
    this._maxLayers,
  );

  Toolpath read() {
    if (_peek() == 0xef) {
      // File.readAsString previously accepted an initial UTF-8 BOM.
      _take();
      if (_take() != 0xbb || _take() != 0xbf) throw _invalid;
    }
    List<ToolpathLayer>? layers;
    double? seconds;
    int? segments;
    _object((key) {
      switch (key) {
        case 'layers':
          if (layers != null) throw _invalid;
          layers = _readLayers();
        case 'seconds':
          if (seconds != null) throw _invalid;
          final value = _number();
          if (value < 0) throw _invalid;
          seconds = value.toDouble();
        case 'segments':
          if (segments != null) throw _invalid;
          final value = _number();
          if (value is! int || value < 0) throw _invalid;
          segments = value;
        default:
          _skipValue(0);
      }
    });
    if (_skipWhitespace() != -1 ||
        layers == null ||
        seconds == null ||
        segments != _segmentsRead) {
      throw _invalid;
    }
    return Toolpath(layers!, seconds!, segments!);
  }

  List<ToolpathLayer> _readLayers() {
    final layers = <ToolpathLayer>[];
    var count = 0;
    _array(() {
      if (++count > _maxLayers) throw _tooManyLayers;
      double? z;
      List<List<double>>? rows;
      _object((key) {
        switch (key) {
          case 'z':
            if (z != null) throw _invalid;
            z = _number().toDouble();
            if (z! < 0 || z! > 214748.3647) throw _invalid;
          case 'segments':
            if (rows != null) throw _invalid;
            rows = _readSegments();
          default:
            _skipValue(0);
        }
      });
      if (z == null || rows == null) throw _invalid;
      if (rows!.any((segment) => segment[7] >= 0)) {
        layers.add(ToolpathLayer(z!, rows!));
      }
    });
    return layers;
  }

  List<List<double>> _readSegments() {
    final rows = <List<double>>[];
    var end = 1;
    _batch[0] = 91; // [

    void flush() {
      if (end == 1) return;
      _batch[end] = 93; // ]
      final decoded = _decode(String.fromCharCodes(_batch, 0, end + 1)) as List;
      for (final raw in decoded) {
        if (raw is! List || raw.length != _columns) throw _invalid;
        if (_chunkOffset == _chunk.length) {
          _chunk = Float64List(_rowsPerChunk * _columns);
          _chunkOffset = 0;
        }
        // Each segment retains its own stable identity and double precision,
        // sharing the underlying allocation with neighboring segments.
        final row = Float64List.sublistView(
          _chunk,
          _chunkOffset,
          _chunkOffset + _columns,
        );
        _chunkOffset += _columns;
        for (var i = 0; i < _columns; i++) {
          final value = raw[i];
          if (value is! num || !value.isFinite) throw _invalid;
          row[i] = value.toDouble();
        }
        rows.add(row);
      }
      end = 1;
    }

    _array(() {
      if (++_segmentsRead > _maxSegments) throw _tooManySegments;
      if (end + _maximumRowBytes + 2 > _batch.length) flush();
      if (end > 1) _batch[end++] = 44; // ,
      _expect(91); // [
      final start = end;
      _batch[end++] = 91;
      var previousWhitespace = false;
      while (true) {
        final byte = _take();
        if (byte == 93) {
          _batch[end++] = byte;
          break;
        }
        // The small batch is ASCII JSON containing only numeric arrays.
        final whitespace = _isWhitespace(byte);
        if (whitespace && previousWhitespace) continue;
        previousWhitespace = whitespace;
        if (!(whitespace ||
                byte >= 48 && byte <= 57 ||
                byte == 44 ||
                byte == 43 ||
                byte == 45 ||
                byte == 46 ||
                byte == 69 ||
                byte == 101) ||
            end - start >= _maximumRowBytes - 1) {
          throw _invalid;
        }
        _batch[end++] = byte;
      }
    });
    flush();
    return rows;
  }

  int _peek() {
    if (_position == _end) {
      if (_eof) return -1;
      _end = _file.readIntoSync(_buffer);
      _position = 0;
      _bytesRead += _end;
      if (_bytesRead > _maxBytes) throw fileTooLarge(_maxBytes);
      if (_end == 0) {
        _eof = true;
        return -1;
      }
    }
    return _buffer[_position];
  }

  int _take() {
    final byte = _peek();
    if (byte == -1) throw _invalid;
    _position++;
    return byte;
  }

  static bool _isWhitespace(int byte) =>
      byte == 32 || byte == 9 || byte == 10 || byte == 13;

  int _skipWhitespace() {
    while (_isWhitespace(_peek())) {
      _position++;
    }
    return _peek();
  }

  bool _accept(int byte) {
    if (_skipWhitespace() != byte) return false;
    _position++;
    return true;
  }

  void _expect(int byte) {
    if (!_accept(byte)) throw _invalid;
  }

  void _object(void Function(String) field) {
    _expect(123); // {
    if (_accept(125)) return;
    do {
      final key = _string();
      _expect(58); // :
      field(key);
    } while (_accept(44));
    _expect(125); // }
  }

  void _array(void Function() item) {
    _expect(91); // [
    if (_accept(93)) return;
    do {
      item();
    } while (_accept(44));
    _expect(93); // ]
  }

  static Object? _decode(String source) {
    try {
      return jsonDecode(source);
    } on FormatException {
      throw _invalid;
    }
  }

  String _string() {
    _expect(34); // "
    final bytes = <int>[34];
    var escaped = false;
    while (true) {
      if (bytes.length >= _maximumRowBytes) throw _invalid;
      final byte = _take();
      bytes.add(byte);
      if (!escaped && byte == 34) break;
      escaped = !escaped && byte == 92; // \
    }
    try {
      return _decode(utf8.decode(bytes)) as String;
    } on FormatException {
      throw _invalid;
    }
  }

  num _number() {
    _skipWhitespace();
    final bytes = <int>[];
    while (true) {
      final byte = _peek();
      if (_isWhitespace(byte) ||
          byte == -1 ||
          byte == 44 ||
          byte == 93 ||
          byte == 125) {
        break;
      }
      if (bytes.length >= _maximumRowBytes) throw _invalid;
      bytes.add(_take());
    }
    final decoded = _decode(String.fromCharCodes(bytes));
    if (decoded is! num || !decoded.isFinite) throw _invalid;
    return decoded;
  }

  // Allow future metadata fields without materializing their values, while
  // keeping their nesting and token sizes bounded.
  void _skipValue(int depth) {
    if (depth > 32) throw _invalid;
    switch (_skipWhitespace()) {
      case 123:
        _object((_) => _skipValue(depth + 1));
      case 91:
        _array(() => _skipValue(depth + 1));
      case 34:
        _string();
      case 116:
        _literal('true');
      case 102:
        _literal('false');
      case 110:
        _literal('null');
      default:
        _number();
    }
  }

  void _literal(String value) {
    for (final byte in value.codeUnits) {
      if (_take() != byte) throw _invalid;
    }
  }
}
