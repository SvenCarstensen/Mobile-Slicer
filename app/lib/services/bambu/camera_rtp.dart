part of 'camera.dart';

// RTP header layout: https://www.rfc-editor.org/rfc/rfc3550
// H.264 single NAL, STAP-A, and FU-A: https://www.rfc-editor.org/rfc/rfc6184
class _H264Rtp {
  _H264Rtp(this.payloadType, List<Uint8List> parameters) {
    for (final parameter in parameters) {
      _rememberParameter(parameter);
    }
  }

  final int payloadType;
  static const _prefix = [0, 0, 0, 1];
  final _units = <Uint8List>[];
  final _parameters = <int, Uint8List>{};
  BytesBuilder? _fragment;
  int? _fragmentHeader;
  int? _timestamp;
  int? _sequence;
  int? _source;
  int _length = 0;
  bool _damaged = false;
  bool _needsIdr = true;

  void requireKeyFrame() => _needsIdr = true;

  void _damage() {
    _needsIdr = true;
    _damaged = true;
    _units.clear();
    _fragment = null;
    _fragmentHeader = null;
    _length = 0;
  }

  void _resetUnit() {
    _damaged = false;
    _units.clear();
    _fragment = null;
    _fragmentHeader = null;
    _length = 0;
  }

  // At most the current SPS and PPS are retained across access units. The
  // printer may send them in SDP, in-band, or both.
  void _rememberParameter(Uint8List nal) {
    final type = nal[0] & 31;
    if ((type != 7 && type != 8) || nal[0] & 0x80 != 0 || nal.length > 4096) {
      return;
    }
    final previous = _parameters[type];
    if (previous != null && previous.length == nal.length) {
      var same = true;
      for (var index = 0; index < nal.length; index++) {
        if (previous[index] == nal[index]) continue;
        same = false;
        break;
      }
      if (same) return;
    }
    _parameters[type] = Uint8List.fromList(nal);
    _needsIdr = true;
  }

  void _add(Uint8List nal) {
    final type = nal[0] & 31;
    if (nal[0] & 0x80 != 0 ||
        type == 0 ||
        type > 23 ||
        _units.length >= 1024 ||
        _length + nal.length + 4 > _maxFrame) {
      _damage();
      return;
    }
    _units.add(nal);
    _length += nal.length + 4;
  }

  Uint8List? packet(Uint8List packet) {
    if (packet.length < 13 ||
        packet[0] >> 6 != 2 ||
        packet[1] & 0x7f != payloadType) {
      return null;
    }
    final header = ByteData.sublistView(packet);
    final timestamp = header.getUint32(4);
    final sequence = header.getUint16(2);
    final source = header.getUint32(8);
    final marker = packet[1] & 0x80 != 0;

    if (_source != source) {
      _damage();
      _resetUnit();
      if (_source != null) _parameters.clear();
      _source = source;
      _sequence = null;
      _timestamp = null;
    }
    if (_timestamp != timestamp) {
      if (_units.isNotEmpty || _fragment != null) _needsIdr = true;
      _resetUnit();
      _timestamp = timestamp;
    }
    if (_sequence != null && sequence != ((_sequence! + 1) & 0xffff)) {
      _damage();
    }
    _sequence = sequence;

    var offset = 12 + (packet[0] & 15) * 4;
    var end = packet.length;
    if (packet[0] & 0x20 != 0) {
      if (packet.last == 0) _damage();
      end -= packet.last;
    }
    if (packet[0] & 0x10 != 0) {
      if (offset + 4 > end) {
        _damage();
      } else {
        offset += 4 + header.getUint16(offset + 2) * 4;
      }
    }
    if (offset >= end) _damage();
    if (!_damaged) _payload(packet, offset, end);

    if (!marker) return null;
    final result = _finish();
    _resetUnit();
    return result;
  }

  void _payload(Uint8List packet, int offset, int end) {
    final indicator = packet[offset];
    final type = indicator & 31;
    if (indicator & 0x80 != 0 || (_fragment != null && type != 28)) {
      _damage();
      return;
    }

    if (type >= 1 && type <= 23) {
      _add(Uint8List.sublistView(packet, offset, end));
      return;
    }

    if (type == 24) {
      var cursor = offset + 1;
      if (cursor == end) _damage();
      while (cursor < end && !_damaged) {
        if (cursor + 2 > end) {
          _damage();
          return;
        }
        final size = (packet[cursor] << 8) | packet[cursor + 1];
        cursor += 2;
        if (size == 0 || size > end - cursor) {
          _damage();
          return;
        }
        _add(Uint8List.sublistView(packet, cursor, cursor + size));
        cursor += size;
      }
      return;
    }

    if (type != 28 || offset + 2 > end) {
      _damage();
      return;
    }
    final flags = packet[offset + 1];
    final start = flags & 0x80 != 0;
    final stop = flags & 0x40 != 0;
    final nalHeader = (indicator & 0xe0) | (flags & 31);
    if (start) {
      if (_fragment != null || stop) {
        _damage();
        return;
      }
      _fragment = BytesBuilder(copy: false)..addByte(nalHeader);
      _fragmentHeader = nalHeader;
    }
    final fragment = _fragment;
    if (fragment == null ||
        nalHeader != _fragmentHeader ||
        (flags & 31) == 0 ||
        (flags & 31) > 23 ||
        _length + fragment.length + end - offset - 2 + 4 > _maxFrame) {
      _damage();
      return;
    }
    fragment.add(Uint8List.sublistView(packet, offset + 2, end));
    if (stop) {
      _add(fragment.takeBytes());
      _fragment = null;
      _fragmentHeader = null;
    }
  }

  Uint8List? _finish() {
    if (_damaged || _fragment != null) {
      _damage();
      return null;
    }
    var idr = false, picture = false;
    final media = <Uint8List>[];
    for (final nal in _units) {
      final type = nal[0] & 31;
      if (type == 7 || type == 8) {
        _rememberParameter(nal);
      } else {
        media.add(nal);
      }
      if (type == 5) idr = true;
      if (type >= 1 && type <= 5) picture = true;
    }
    if (!picture || (_needsIdr && !idr) || _parameters.length < 2) return null;
    final out = BytesBuilder(copy: false);
    if (idr) {
      out
        ..add(_prefix)
        ..add(_parameters[7]!)
        ..add(_prefix)
        ..add(_parameters[8]!);
    }
    for (final nal in media) {
      out
        ..add(_prefix)
        ..add(nal);
    }
    if (out.length > _maxFrame) {
      _damage();
      return null;
    }
    _needsIdr = false;
    return out.takeBytes();
  }
}
