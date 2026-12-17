part of 'camera.dart';

// Bambu's RTSPS endpoint is documented at
// https://github.com/Doridian/OpenBambuAPI/blob/main/video.md.
// RTSP 1.0 requests and TCP interleaving: https://www.rfc-editor.org/rfc/rfc2326
class _RtspCamera {
  _RtspCamera(this._socket, this._input, this._accessCode)
    : _uri = Uri(
        scheme: 'rtsps',
        host: _socket.remoteAddress.address,
        port: _socket.remotePort,
        path: '/streaming/live/1',
      );

  final PrinterSocket _socket;
  final _CameraInput _input;
  final String _accessCode;
  Uri _uri;
  int _cseq = 0;
  _RtspAuth? _auth;
  String? _session;
  Uri? _aggregate;
  int _sessionTimeout = 60;
  int _rtpChannel = 0;
  String _pingMethod = 'GET_PARAMETER';
  int? _pendingPing;

  Future<void> play(
    Future<bool> Function(Uint8List) onFrame,
    bool Function() active,
    Stopwatch activity,
  ) async {
    var description = await _request('DESCRIBE', _uri, {
      'Accept': 'application/sdp',
    });
    if (description.status == 400 || description.status == 404) {
      // Some RTSP/1.0 servers still expect the rtsp URI scheme on a TLS socket.
      _uri = _uri.replace(scheme: 'rtsp');
      description = await _request('DESCRIBE', _uri, {
        'Accept': 'application/sdp',
      });
    }
    _requireSuccess(description);
    final sdp = _VideoSdp.parse(description.body);
    final rawBase =
        description.first('content-base') ??
        description.first('content-location');
    final base = rawBase == null
        ? _uri
        : _controlUri(_uri, rawBase, append: false);
    final track = _controlUri(base, sdp.track ?? '');
    var aggregate = _aggregate = sdp.aggregate == null || sdp.aggregate == '*'
        ? _uri
        : _controlUri(base, sdp.aggregate!);

    final setup = await _request('SETUP', track, {
      'Transport': 'RTP/AVP/TCP;unicast;interleaved=0-1',
    });
    _requireSuccess(setup);
    final transport = setup.first('transport') ?? '';
    final interleaved = RegExp(
      r'(?:^|;)\s*interleaved\s*=\s*(\d+)-(\d+)(?:\s*;|\s*$)',
      caseSensitive: false,
    ).firstMatch(transport);
    final channel = int.tryParse(interleaved?.group(1) ?? '');
    final controlChannel = int.tryParse(interleaved?.group(2) ?? '');
    final session = setup.first('session')?.split(';');
    final sessionId = session?.first.trim();
    if (!transport.toUpperCase().startsWith('RTP/AVP/TCP') ||
        channel == null ||
        controlChannel == null ||
        channel > 255 ||
        controlChannel > 255 ||
        channel == controlChannel ||
        sessionId == null ||
        sessionId.isEmpty ||
        !RegExp(r'^[!-~]+$').hasMatch(sessionId)) {
      throw BambuCameraFailure.format;
    }
    _session = sessionId;
    _rtpChannel = channel;
    for (final parameter in session!.skip(1)) {
      final match = RegExp(
        r'^\s*timeout\s*=\s*(\d+)\s*$',
      ).firstMatch(parameter);
      final timeout = int.tryParse(match?.group(1) ?? '');
      if (timeout != null && timeout > 0) _sessionTimeout = timeout;
    }

    var play = await _request('PLAY', aggregate);
    if (play.status == 459 && track != aggregate) {
      aggregate = _aggregate = track;
      play = await _request('PLAY', aggregate);
    }
    _requireSuccess(play);
    activity.reset();
    final h264 = _H264Rtp(sdp.payloadType, sdp.parameters);
    final ping = Timer.periodic(
      Duration(milliseconds: min(_sessionTimeout * 500, 30000)),
      (_) {
        if (!active()) return;
        try {
          if (_pendingPing != null) {
            _socket.destroy();
          } else {
            _pendingPing = _send(_pingMethod, aggregate);
          }
        } catch (_) {
          _socket.destroy();
        }
      },
    );
    try {
      while (active()) {
        final message = await _read();
        if (activity.elapsed > _ioTimeout * 2) throw BambuCameraFailure.decode;
        if (message case _Interleaved(:final channel, :final payload)) {
          if (channel != _rtpChannel) continue;
          final frame = h264.packet(payload);
          if (frame != null && !await onFrame(frame)) h264.requireKeyFrame();
        } else if (message is _RtspMessage) {
          if (message.cseq != _pendingPing || _pendingPing == null) continue;
          _pendingPing = null;
          if (message.status == 405 || message.status == 501) {
            _pingMethod = 'OPTIONS';
          } else if (message.status == 401) {
            _auth = _RtspAuth.select(message.headers['www-authenticate'] ?? []);
            if (_auth == null) throw BambuCameraFailure.open;
          } else if (message.status == 454) {
            throw BambuCameraFailure.interrupted;
          }
        }
      }
    } finally {
      ping.cancel();
    }
  }

  /// Send TEARDOWN on the same socket before it is discarded, if SETUP ran.
  bool teardown() {
    final aggregate = _aggregate;
    if (_session == null || aggregate == null) return false;
    _send('TEARDOWN', aggregate);
    return true;
  }

  Uri _controlUri(Uri base, String value, {bool append = true}) {
    if (value.isEmpty || value == '*') return base;
    final target = Uri.tryParse(value);
    if (target == null) throw BambuCameraFailure.format;
    final relativeBase = append && !base.path.endsWith('/')
        ? base.replace(path: '${base.path}/')
        : base;
    final uri = relativeBase.resolveUri(target);
    if (uri.scheme != 'rtsp' && uri.scheme != 'rtsps') {
      throw BambuCameraFailure.format;
    }
    // SDP may name a wildcard or differently named interface. Only the
    // selected TLS endpoint receives requests and Authorization headers.
    return Uri(
      scheme: uri.scheme,
      host: _uri.host,
      port: _uri.port,
      path: uri.path,
      query: uri.hasQuery ? uri.query : null,
    );
  }

  void _requireSuccess(_RtspMessage response) {
    if (response.status < 200 || response.status >= 300) {
      throw response.status == 401 || response.status == 403
          ? BambuCameraFailure.open
          : BambuCameraFailure.format;
    }
  }

  int _send(String method, Uri uri, [Map<String, String> headers = const {}]) {
    final seq = ++_cseq;
    final request = StringBuffer(
      '$method $uri RTSP/1.0\r\nCSeq: $seq\r\nUser-Agent: Mobile-Slicer\r\n',
    );
    if (_session != null) request.write('Session: $_session\r\n');
    final authorization = _auth?.header(method, uri.toString(), _accessCode);
    if (authorization != null) {
      request.write('Authorization: $authorization\r\n');
    }
    for (final entry in headers.entries) {
      request.write('${entry.key}: ${entry.value}\r\n');
    }
    request.write('\r\n');
    _socket.add(latin1.encode(request.toString()));
    return seq;
  }

  Future<_RtspMessage> _request(
    String method,
    Uri uri, [
    Map<String, String> headers = const {},
  ]) async {
    Future<_RtspMessage> once() async {
      final seq = _send(method, uri, headers);
      final clock = Stopwatch()..start();
      while (clock.elapsed < _ioTimeout) {
        final message = await _read().timeout(_ioTimeout - clock.elapsed);
        if (message is _RtspMessage &&
            message.cseq == seq &&
            message.status >= 200) {
          return message;
        }
      }
      throw TimeoutException('Camera reply timed out');
    }

    final response = await once();
    if (response.status != 401) return response;
    _auth = _RtspAuth.select(response.headers['www-authenticate'] ?? []);
    if (_auth == null) throw BambuCameraFailure.open;
    return once();
  }

  Future<_RtspRecord> _read() async {
    final first = (await _input.bytes(1))[0];
    if (first == 0x24) {
      final header = await _input.bytes(3);
      final length = (header[1] << 8) | header[2];
      return _Interleaved(header[0], await _input.bytes(length));
    }
    final lines = (await _input.headers(first)).split('\r\n');
    final headers = <String, List<String>>{};
    for (final line in lines.skip(1)) {
      if (line.isEmpty) break;
      final split = line.indexOf(':');
      if (split <= 0) throw BambuCameraFailure.format;
      final name = line.substring(0, split).trim().toLowerCase();
      headers.putIfAbsent(name, () => []).add(line.substring(split + 1).trim());
    }
    final lengths = headers['content-length'];
    final length = lengths == null ? 0 : int.tryParse(lengths.first);
    if (length == null ||
        length < 0 ||
        length > 65536 ||
        (lengths?.length ?? 0) > 1) {
      throw BambuCameraFailure.format;
    }
    final body = latin1.decode(await _input.bytes(length));
    final seq = int.tryParse(headers['cseq']?.first ?? '');
    final status = RegExp(r'^RTSP/1\.0 (\d{3})(?: |$)').firstMatch(lines.first);
    if (status != null) {
      return _RtspMessage(int.parse(status[1]!), seq, headers, body);
    }
    if (seq != null && lines.first.endsWith(' RTSP/1.0')) {
      _socket.add(
        ascii.encode('RTSP/1.0 501 Not Implemented\r\nCSeq: $seq\r\n\r\n'),
      );
      return const _Interleaved(-1, null);
    }
    throw BambuCameraFailure.format;
  }
}

sealed class _RtspRecord {}

class _Interleaved implements _RtspRecord {
  const _Interleaved(this.channel, Uint8List? bytes) : _bytes = bytes;

  final int channel;
  final Uint8List? _bytes;
  Uint8List get payload => _bytes ?? Uint8List(0);
}

class _RtspMessage implements _RtspRecord {
  _RtspMessage(this.status, this.cseq, this.headers, this.body);
  final int status;
  final int? cseq;
  final Map<String, List<String>> headers;
  final String body;
  String? first(String name) => headers[name]?.first;
}

// SDP attributes under the selected H.264 media section:
// https://www.rfc-editor.org/rfc/rfc4566 and RFC 6184 section 8.
class _VideoSdp {
  _VideoSdp(this.payloadType, this.track, this.aggregate, this.parameters);
  final int payloadType;
  final String? track;
  final String? aggregate;
  final List<Uint8List> parameters;

  static _VideoSdp parse(String content) {
    final sections = <(String?, List<String>)>[(null, [])];
    for (final raw in const LineSplitter().convert(content)) {
      final line = raw.trim();
      if (line.startsWith('m=')) {
        sections.add((line, []));
      } else {
        sections.last.$2.add(line);
      }
    }
    String? control(List<String> lines) {
      for (final line in lines) {
        if (line.startsWith('a=control:')) return line.substring(10).trim();
      }
      return null;
    }

    final aggregate = control(sections.first.$2);
    for (final (media, lines) in sections.skip(1)) {
      final fields = media!.split(RegExp(r'\s+'));
      if (fields.length < 4 || fields[0] != 'm=video') continue;
      for (final line in lines) {
        final match = RegExp(
          r'^a=rtpmap:(\d+)\s+H264/90000$',
          caseSensitive: false,
        ).firstMatch(line);
        if (match == null || !fields.skip(3).contains(match[1])) continue;
        final type = int.parse(match[1]!);
        if (type > 127) continue;
        final parameters = <Uint8List>[];
        for (final fmtp in lines.where(
          (line) => line.startsWith('a=fmtp:$type '),
        )) {
          for (final attribute
              in fmtp.substring(fmtp.indexOf(' ') + 1).split(';')) {
            final pair = attribute.trim();
            if (pair == 'packetization-mode=2') throw BambuCameraFailure.format;
            if (!pair.startsWith('sprop-parameter-sets=')) continue;
            for (final value in pair.substring(21).split(',')) {
              final Uint8List bytes;
              try {
                bytes = base64Decode(value.trim());
              } on FormatException {
                throw BambuCameraFailure.format;
              }
              if (bytes.isEmpty || bytes.length > 4096) {
                throw BambuCameraFailure.format;
              }
              parameters.add(bytes);
            }
          }
        }
        return _VideoSdp(type, control(lines), aggregate, parameters);
      }
    }
    throw BambuCameraFailure.format;
  }
}

// RTSP 1.0 uses HTTP-style authentication. Digest including legacy no-qop
// challenges is described at https://www.rfc-editor.org/rfc/rfc7616.
class _RtspAuth {
  _RtspAuth.basic() : _fields = {}, _hash = null;
  _RtspAuth.digest(this._fields, this._hash);

  final Map<String, String> _fields;
  final Hash? _hash;
  int _nonceCount = 0;

  static _RtspAuth? select(List<String> challenges) {
    var basic = false;
    for (final challenge in challenges) {
      final schemes = RegExp(
        r'(?:^|,\s*)(Basic|Digest)\s+',
        caseSensitive: false,
      ).allMatches(challenge).toList();
      for (var index = 0; index < schemes.length; index++) {
        final scheme = schemes[index];
        if (scheme[1]!.toLowerCase() == 'basic') {
          basic = true;
          continue;
        }
        final values = challenge.substring(
          scheme.end,
          index + 1 == schemes.length
              ? challenge.length
              : schemes[index + 1].start,
        );
        final fields = <String, String>{
          for (final part in RegExp(
            r'([\w-]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^,\s]+))',
          ).allMatches(values))
            part[1]!.toLowerCase():
                part[2]?.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!) ??
                part[3]!,
        };
        final algorithm = (fields['algorithm'] ?? 'MD5').toUpperCase();
        final hash = switch (algorithm) {
          'MD5' || 'MD5-SESS' => md5,
          'SHA-256' || 'SHA-256-SESS' => sha256,
          _ => null,
        };
        if (hash == null ||
            !fields.containsKey('realm') ||
            !fields.containsKey('nonce')) {
          continue;
        }
        final qop = fields['qop'];
        if (qop != null &&
            !qop.split(',').any((item) => item.trim() == 'auth')) {
          continue;
        }
        return _RtspAuth.digest(fields, hash);
      }
    }
    return basic ? _RtspAuth.basic() : null;
  }

  String header(String method, String uri, String accessCode) {
    final hash = _hash;
    if (hash == null) {
      return 'Basic ${base64Encode(utf8.encode('$_cameraUser:$accessCode'))}';
    }
    final realm = _fields['realm']!;
    final nonce = _fields['nonce']!;
    final algorithm = (_fields['algorithm'] ?? 'MD5').toUpperCase();
    final withQop = _fields.containsKey('qop');
    final session = algorithm.endsWith('-SESS');
    var cnonce = '';
    if (withQop || session) {
      final random = Random.secure();
      cnonce = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
    }
    final count = (++_nonceCount).toRadixString(16).padLeft(8, '0');
    String digest(String value) => hash.convert(utf8.encode(value)).toString();
    var ha1 = digest('$_cameraUser:$realm:$accessCode');
    if (session) ha1 = digest('$ha1:$nonce:$cnonce');
    final ha2 = digest('$method:$uri');
    final response = digest(
      withQop ? '$ha1:$nonce:$count:$cnonce:auth:$ha2' : '$ha1:$nonce:$ha2',
    );
    String quote(String value) =>
        '"${value.replaceAllMapped(RegExp(r'["\\]'), (m) => '\\${m[0]}')}"';
    return [
      'Digest username="$_cameraUser"',
      'realm=${quote(realm)}',
      'nonce=${quote(nonce)}',
      'uri=${quote(uri)}',
      'response="$response"',
      if (_fields.containsKey('algorithm')) 'algorithm=$algorithm',
      if (_fields['opaque'] case final opaque?) 'opaque=${quote(opaque)}',
      if (withQop) 'qop=auth',
      if (withQop) 'nc=$count',
      if (withQop || session) 'cnonce="$cnonce"',
    ].join(', ');
  }
}
