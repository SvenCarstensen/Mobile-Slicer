import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'ftp_tls.dart';

/// MQTT 3.1.1 over a TLS socket already verified by the caller.
/// https://docs.oasis-open.org/mqtt/mqtt/v3.1.1/os/mqtt-v3.1.1-os.html
/// Bambu topic names and status flow:
/// https://github.com/voska/bambu/blob/main/docs/protocol.md#mqtt-status-and-control
class BambuMqtt {
  _MqttSession? _session;

  bool get connected => _session?.connected ?? false;
  String? get error => _session?.error;
  Map<String, dynamic> get telemetry => _session?.telemetry ?? const {};
  Map<String, dynamic>? get lastCommand => _session?.lastCommand;

  Future<void> connect({
    required PrinterSocket socket,
    required String serial,
    required String password,
  }) async {
    if (_session case final active? when !active.closed) {
      socket.destroy();
      throw StateError('A printer MQTT connection is already open.');
    }
    if (password.isEmpty ||
        !RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(serial)) {
      socket.destroy();
      throw StateError('Invalid printer MQTT credentials or device list.');
    }
    final session = _MqttSession(socket, serial);
    _session = session;
    await session.open(password);
  }

  /// Completes on the MQTT broker's acknowledgment. The printer's application
  /// response, if sent, is exposed through [lastCommand].
  Future<void> publish(Map<String, dynamic> message) async {
    final session = _session;
    if (session == null || !session.connected) {
      throw StateError('Connect to the printer first.');
    }
    await session.publish(message);
  }

  Future<void> close() async {
    final session = _session;
    _session = null;
    await session?.close();
  }
}

class _MqttSession {
  static const _timeout = Duration(seconds: 8);
  static const _keepAlive = Duration(seconds: 30);
  static const _pingInterval = Duration(seconds: 15);
  static const _maxPacket = 512 * 1024;
  static const _maxPendingPublishes = 16;

  final PrinterSocket socket;
  final String serial;
  final _reader = _PacketReader(_maxPacket);
  final _connack = Completer<Uint8List?>();
  final _pending = <int, ({int type, Completer<Uint8List?> reply})>{};
  Map<String, dynamic> telemetry = const {};
  late final StreamSubscription<Uint8List> _subscription;
  Timer? _timer;
  int _packetId = 0;
  bool _pingPending = false;
  bool connected = false;
  bool closed = false;
  String? error;
  Map<String, dynamic>? lastCommand;

  _MqttSession(this.socket, this.serial);

  Future<void> open(String password) async {
    _subscription = socket.listen(
      _receive,
      onError: (Object _) => _end('The printer MQTT connection was lost.'),
      onDone: () => _end('The printer MQTT connection closed.'),
    );
    // Socket failures can also be delivered on the IOSink's own future.
    unawaited(
      socket.done.then<void>(
        (_) {},
        onError: (Object _) {
          _end('The printer MQTT connection was lost.');
        },
      ),
    );
    try {
      final random = Random.secure();
      final clientId =
          'orca${List.generate(16, (_) => random.nextInt(16).toRadixString(16)).join()}';
      _send(0x10, [
        ..._field('MQTT'),
        4, // Protocol level.
        0xc2, // Username, password, and clean session.
        0, _keepAlive.inSeconds,
        ..._field(clientId),
        ..._field('bblp'),
        ..._field(password, binary: true),
      ]);
      final response = await _wait(_connack);
      if (response[0] != 0 || response[1] != 0) {
        throw StateError('The MQTT broker rejected the connection.');
      }

      final subscription = await _exchange(0x82, 0x90, [
        ..._field('device/$serial/report'),
        1,
      ]);
      if (subscription.length != 3 || subscription[2] > 1) {
        throw StateError('The MQTT broker rejected printer reports.');
      }
      await publish({
        'pushing': {'command': 'pushall', 'sequence_id': '0'},
      });
      if (closed) throw StateError(error ?? 'Connect to the printer first.');
      connected = true;
      _timer = Timer.periodic(_pingInterval, (_) {
        if (_pingPending) {
          _end('The MQTT broker did not respond to keepalive.');
          return;
        }
        _pingPending = true;
        try {
          _send(0xc0, const []);
        } on StateError {
          // _send has already closed the session.
        }
      });
    } catch (e) {
      _end(
        e is StateError ? e.message.toString() : 'Printer MQTT setup failed.',
      );
      throw StateError(error ?? 'Printer MQTT setup failed.');
    }
  }

  Future<void> publish(Map<String, dynamic> message) async {
    final topic = _field('device/$serial/request');
    final content = utf8.encode(jsonEncode(message));
    if (topic.length + 2 + content.length > _maxPacket) {
      throw StateError('The printer MQTT request is too large.');
    }
    await _exchange(0x32, 0x40, content, topic: topic);
  }

  Future<Uint8List> _exchange(
    int requestType,
    int replyType,
    List<int> payload, {
    List<int> topic = const [],
  }) async {
    if (_pending.length >= _maxPendingPublishes) {
      throw StateError('Too many pending printer MQTT requests.');
    }
    _packetId = _packetId % 65535 + 1;
    while (_pending.containsKey(_packetId)) {
      _packetId = _packetId % 65535 + 1;
    }
    final id = _packetId;
    final reply = Completer<Uint8List?>();
    _pending[id] = (type: replyType, reply: reply);
    try {
      _send(requestType, [...topic, id >> 8, id & 255, ...payload]);
      return await _wait(reply);
    } finally {
      _pending.remove(id);
    }
  }

  Future<Uint8List> _wait(Completer<Uint8List?> reply) async {
    final body = await reply.future.timeout(
      _timeout,
      onTimeout: () {
        _end('The MQTT broker did not acknowledge the request.');
        return null;
      },
    );
    if (body == null) {
      throw StateError(error ?? 'Connect to the printer first.');
    }
    return body;
  }

  void _send(int type, List<int> body) {
    if (closed) throw StateError(error ?? 'Connect to the printer first.');
    final header = [type];
    var remaining = body.length;
    do {
      final byte = remaining & 127;
      remaining >>= 7;
      header.add(byte | (remaining > 0 ? 128 : 0));
    } while (remaining > 0);
    try {
      socket.add(Uint8List.fromList([...header, ...body]));
    } catch (_) {
      _end('The printer MQTT connection was lost.');
      throw StateError(error!);
    }
  }

  void _receive(Uint8List chunk) {
    try {
      _reader.read(chunk, (type, body) {
        if (!closed) _handle(type, body);
      });
    } on FormatException {
      _end('The MQTT broker sent an invalid packet.');
    } on StateError {
      // A failing write in response to a packet already closes the session.
    }
  }

  void _handle(int type, Uint8List body) {
    if (!_connack.isCompleted && type != 0x20) {
      throw const FormatException('Expected CONNACK.');
    }
    switch (type) {
      case 0x20:
        if (_connack.isCompleted || body.length != 2) {
          throw const FormatException('Invalid CONNACK.');
        }
        _connack.complete(body);
      case 0x40:
      case 0x90:
        if (body.length < 2 || (type == 0x40 && body.length != 2)) {
          throw const FormatException('Invalid acknowledgment.');
        }
        final pending = _pending[_uint16(body, 0)];
        if (pending != null &&
            pending.type == type &&
            !pending.reply.isCompleted) {
          pending.reply.complete(body);
        }
      case 0xd0:
        if (body.isNotEmpty) throw const FormatException('Invalid PINGRESP.');
        _pingPending = false;
      default:
        if (type >> 4 != 3) throw const FormatException('Unexpected packet.');
        _receiveReport(type, body);
    }
  }

  void _receiveReport(int type, Uint8List body) {
    final qos = (type >> 1) & 3;
    if (qos > 1 || body.length < 2 || (qos == 0 && type & 8 != 0)) {
      throw const FormatException('Invalid PUBLISH header.');
    }
    final end = 2 + _uint16(body, 0);
    final content = end + 2 * qos;
    if (end == 2 || content > body.length) {
      throw const FormatException('Invalid PUBLISH topic.');
    }
    final topic = utf8.decode(Uint8List.sublistView(body, 2, end));
    if (qos == 1) {
      if (_uint16(body, end) == 0) {
        throw const FormatException('Invalid PUBLISH identifier.');
      }
      _send(0x40, [body[end], body[end + 1]]);
    }
    final parts = topic.split('/');
    if (parts.length != 3 ||
        parts[0] != 'device' ||
        parts[2] != 'report' ||
        parts[1] != serial) {
      return;
    }
    try {
      final report = jsonDecode(
        utf8.decode(Uint8List.sublistView(body, content)),
      );
      if (report is Map<String, dynamic>) _storeReport(report);
    } on FormatException {
      // Ignore a malformed application report while preserving the MQTT session.
    }
  }

  void _storeReport(Map<String, dynamic> report) {
    final status = <String, dynamic>{};
    for (final entry in report.entries) {
      if (entry.value is! Map<String, dynamic>) continue;
      final data = entry.value as Map<String, dynamic>;
      final command = data['command'];
      if (entry.key == 'print' &&
          (command == null || command == 'push_status')) {
        status[entry.key] = data;
      } else if (entry.key == 'info' &&
          command == 'get_version' &&
          data['module'] is List) {
        status[entry.key] = data;
      } else if (command is String &&
          (data.containsKey('result') || data.containsKey('reason'))) {
        if (const {'print', 'camera', 'system'}.contains(entry.key)) {
          lastCommand = _ReportSnapshot().map({}, data);
        }
      } else if (const {
        'info',
        'system',
        'camera',
        'pushing',
      }.contains(entry.key)) {
        status[entry.key] = data;
      }
    }
    if (status.isEmpty) return;
    final previous = telemetry;
    // msg=0 is a fresh snapshot; msg=1 is a delta. A refreshed snapshot also
    // removes disconnected AMS units and tray data that is no longer reported.
    // https://github.com/sksat/bambu-rs/blob/main/docs/protocol.md
    final print = status['print'] as Map<String, dynamic>?;
    final full = print?['msg'] == 0 || print?['msg'] == '0';
    final base = full
        ? (<String, dynamic>{...previous}..remove('print'))
        : previous;
    telemetry = _ReportSnapshot().map(base, status);
  }

  Future<void> close() async {
    if (closed) return;
    try {
      if (connected) {
        _send(0xe0, const []);
        await socket.flush().timeout(const Duration(milliseconds: 300));
      }
    } catch (_) {
      // The socket is released even when a graceful disconnect is unavailable.
    } finally {
      _end(null);
    }
  }

  void _end(String? reason) {
    if (closed) return;
    closed = true;
    connected = false;
    error = reason;
    _timer?.cancel();
    if (!_connack.isCompleted) _connack.complete(null);
    for (final pending in _pending.values) {
      if (!pending.reply.isCompleted) pending.reply.complete(null);
    }
    socket.destroy();
    unawaited(_subscription.cancel());
  }
}

int _uint16(List<int> bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

List<int> _field(String value, {bool binary = false}) {
  final bytes = utf8.encode(value);
  if (bytes.length > 65535 || (!binary && value.contains('\u0000'))) {
    throw StateError('Invalid MQTT field.');
  }
  return [bytes.length >> 8, bytes.length & 255, ...bytes];
}

/// MQTT packets may span TLS reads or arrive together in one read.
class _PacketReader {
  final int maxPacket;
  final _body = BytesBuilder(copy: false);
  int? _type;
  int _length = 0;
  int _lengthBytes = 0;
  bool _readingBody = false;

  _PacketReader(this.maxPacket);

  void read(Uint8List chunk, void Function(int, Uint8List) consume) {
    var offset = 0;
    while (offset < chunk.length) {
      _type ??= chunk[offset++];
      if (!_readingBody) {
        if (offset == chunk.length) return;
        final byte = chunk[offset++];
        _length |= (byte & 127) << (7 * _lengthBytes++);
        if (_length > maxPacket || (_lengthBytes == 4 && byte & 128 != 0)) {
          throw const FormatException('MQTT packet exceeds limits.');
        }
        if (byte & 128 != 0) continue;
        _readingBody = true;
      }
      final count = min(_length - _body.length, chunk.length - offset);
      _body.add(Uint8List.sublistView(chunk, offset, offset + count));
      if (_body.length == _length) {
        consume(_type!, _body.takeBytes());
        _type = null;
        _length = 0;
        _lengthBytes = 0;
        _readingBody = false;
      }
      offset += count;
    }
  }
}

/// Preserves nested fields from deltas and keeps AMS array entries keyed by
/// their reported unit or tray ID. Bounds the size and depth of the cache.
class _ReportSnapshot {
  int _nodes = 0;
  int _characters = 0;

  Map<String, dynamic> map(
    Map<String, dynamic> previous,
    Map<String, dynamic> patch, [
    int depth = 0,
  ]) {
    final values = <String, dynamic>{...previous, ...patch};
    return Map.unmodifiable({
      for (final entry in values.entries)
        entry.key: _fieldValue(
          entry.key,
          previous[entry.key],
          entry.value,
          depth,
        ),
    });
  }

  dynamic _fieldValue(String key, Object? old, Object? value, int depth) {
    _characters += key.length;
    return _value(old, value, depth, key == 'ams' || key == 'tray');
  }

  dynamic _value(
    Object? old,
    Object? value,
    int depth, [
    bool indexed = false,
  ]) {
    if (value is String) _characters += value.length;
    if (++_nodes > 32768 || depth > 24 || _characters > 512 * 1024) {
      throw const FormatException('MQTT report structure exceeds limits.');
    }
    if (value is Map<String, dynamic>) {
      return map(
        old is Map<String, dynamic> ? old : const {},
        value,
        depth + 1,
      );
    }
    if (value is List) {
      if (indexed && value.isNotEmpty) return _indexed(old, value, depth + 1);
      return List<dynamic>.unmodifiable(
        value.map((item) => _value(null, item, depth + 1)),
      );
    }
    return value;
  }

  List<dynamic> _indexed(Object? old, List<dynamic> patch, int depth) {
    final entries = <String, Map<String, dynamic>>{};
    final base = old is List ? old : const [];
    for (final item in [...base, ...patch]) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id'];
      if (id is! String && id is! int) continue;
      final key = id.toString();
      final previous = entries[key] ?? const {};
      entries[key] = _value(previous, item, depth) as Map<String, dynamic>;
    }
    return List<dynamic>.unmodifiable(entries.values);
  }
}
