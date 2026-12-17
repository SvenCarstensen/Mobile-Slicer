import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ftp_tls.dart';

part 'camera_rtp.dart';
part 'camera_rtsp.dart';

const _cameraUser = 'bblp';
const _maxFrame = 8 * 1024 * 1024;
const _ioTimeout = Duration(seconds: 10);

enum BambuCameraMode {
  jpeg(6000),
  rtsps(322);

  const BambuCameraMode(this.port);
  final int port;
}

enum BambuCameraFailure implements Exception {
  open('camera_open_failed'),
  format('camera_format_unavailable'),
  interrupted('camera_interrupted'),
  decode('camera_decode_failed');

  const BambuCameraFailure(this.statusKey);
  final String statusKey;
}

/// A single view's LAN live stream. The caller supplies an authenticated TLS
/// connection to the selected printer and awaits each decoder submission.
class BambuCameraSession {
  BambuCameraSession({
    required this.mode,
    required this.connect,
    required this.accessCode,
  });

  final BambuCameraMode mode;
  final Future<PrinterSocket> Function(int port) connect;
  final String accessCode;
  PrinterSocket? _socket;
  _CameraInput? _input;
  _RtspCamera? _rtsp;
  bool _closed = false;
  bool _started = false;

  Future<void> run(Future<bool> Function(Uint8List) submit) async {
    if (_closed || _started) return;
    _started = true;
    var ready = false;
    try {
      final socket = await connect(mode.port);
      if (_closed) {
        socket.destroy();
        return;
      }
      _socket = socket;
      socket.done.ignore();
      final input = _input = _CameraInput(socket);
      final activity = Stopwatch()..start();
      Future<bool> onFrame(Uint8List frame) async {
        if (_closed) return false;
        final accepted = await submit(frame).timeout(_ioTimeout);
        if (accepted) {
          ready = true;
          activity.reset();
        } else if (activity.elapsed > _ioTimeout * 2) {
          throw BambuCameraFailure.decode;
        }
        return accepted;
      }

      switch (mode) {
        case BambuCameraMode.jpeg:
          socket.add(_jpegLogin(accessCode));
          await socket.flush().timeout(_ioTimeout);
          while (!_closed) {
            final header = await input.bytes(16);
            final length = ByteData.sublistView(
              header,
            ).getUint32(0, Endian.little);
            if (length < 4 || length > _maxFrame) {
              throw BambuCameraFailure.format;
            }
            final image = await input.bytes(length);
            if (image[0] != 0xff ||
                image[1] != 0xd8 ||
                image[length - 2] != 0xff ||
                image[length - 1] != 0xd9) {
              throw BambuCameraFailure.format;
            }
            await onFrame(image);
          }
        case BambuCameraMode.rtsps:
          final rtsp = _rtsp = _RtspCamera(socket, input, accessCode);
          await rtsp.play(onFrame, () => !_closed, activity);
      }
    } on BambuCameraFailure {
      if (!_closed) rethrow;
    } catch (_) {
      if (!_closed) {
        throw ready ? BambuCameraFailure.interrupted : BambuCameraFailure.open;
      }
    } finally {
      close();
    }
  }

  void close() {
    _closed = true;
    final socket = _socket;
    _socket = null;
    final rtsp = _rtsp;
    _rtsp = null;
    if (socket != null) {
      try {
        if (rtsp?.teardown() == true) {
          socket
              .flush()
              .timeout(const Duration(milliseconds: 250))
              .whenComplete(socket.destroy)
              .ignore();
        } else {
          socket.destroy();
        }
      } catch (_) {
        socket.destroy();
      }
    }
    _input?.cancel();
    _input = null;
  }
}

// The LAN camera's fixed little-endian login and frame header are documented
// at https://github.com/Doridian/OpenBambuAPI/blob/main/video.md.
Uint8List _jpegLogin(String accessCode) {
  final password = ascii.encode(accessCode);
  if (password.isEmpty || password.length > 32 || password.contains(0)) {
    throw BambuCameraFailure.open;
  }
  final data = Uint8List(80);
  ByteData.sublistView(data)
    ..setUint32(0, 0x40, Endian.little)
    ..setUint32(4, 0x3000, Endian.little);
  data.setAll(16, ascii.encode(_cameraUser));
  data.setAll(48, password);
  return data;
}

/// Pulls one socket chunk at a time, keeping decoder and wire backpressure
/// coupled. Contiguous data is returned as a view of its original chunk.
class _CameraInput {
  _CameraInput(Stream<Uint8List> stream) : _chunks = StreamIterator(stream);

  final StreamIterator<Uint8List> _chunks;
  Uint8List _chunk = Uint8List(0);
  int _cursor = 0;

  void cancel() => _chunks.cancel().ignore();

  Future<void> _refill() async {
    while (_cursor == _chunk.length) {
      if (!await _chunks.moveNext()) {
        throw const SocketException('Camera closed');
      }
      _chunk = _chunks.current;
      _cursor = 0;
    }
  }

  Future<Uint8List> bytes(int count) => _bytes(count).timeout(_ioTimeout);

  Future<Uint8List> _bytes(int count) async {
    if (count == 0) return Uint8List(0);
    await _refill();
    final remaining = _chunk.length - _cursor;
    if (remaining >= count) {
      final start = _cursor;
      _cursor += count;
      return Uint8List.sublistView(_chunk, start, _cursor);
    }
    final result = Uint8List(count);
    var copied = 0;
    while (copied < count) {
      await _refill();
      final size = min(count - copied, _chunk.length - _cursor);
      result.setRange(copied, copied + size, _chunk, _cursor);
      copied += size;
      _cursor += size;
    }
    return result;
  }

  Future<String> headers(int firstByte) =>
      _headers(firstByte).timeout(_ioTimeout);

  Future<String> _headers(int firstByte) async {
    final bytes = BytesBuilder()..addByte(firstByte);
    const terminator = [13, 10, 13, 10];
    var matched = firstByte == 13 ? 1 : 0;
    while (bytes.length < 32768) {
      await _refill();
      while (_cursor < _chunk.length && bytes.length < 32768) {
        final byte = _chunk[_cursor++];
        bytes.addByte(byte);
        matched = byte == terminator[matched]
            ? matched + 1
            : (byte == 13 ? 1 : 0);
        if (matched == terminator.length) {
          return latin1.decode(bytes.takeBytes());
        }
      }
    }
    throw BambuCameraFailure.format;
  }
}
