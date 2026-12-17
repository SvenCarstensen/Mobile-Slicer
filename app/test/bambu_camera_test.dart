import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/services/bambu/camera.dart';
import 'package:plate_studio/services/bambu/ftp_tls.dart';

import '../integration_test/network_fixture.dart';

const _accessCode = 'fakecode';
const _jpegBytes = [0xff, 0xd8, 0x11, 0x22, 0xff, 0xd9];
const _prefix = [0, 0, 0, 1];

class _CameraLoopback {
  _CameraLoopback(this.server);

  final SecureServerSocket server;
  final sockets = <SecureSocket>[];

  static Future<_CameraLoopback> start(
    void Function(SecureSocket) accept,
  ) async {
    final context = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(testCertificate))
      ..usePrivateKeyBytes(utf8.encode(testKey));
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    final loopback = _CameraLoopback(server);
    server.listen((socket) {
      loopback.sockets.add(socket);
      socket.done.ignore();
      accept(socket);
    }, onError: (_) {});
    addTearDown(() async {
      for (final socket in loopback.sockets) {
        socket.destroy();
      }
      await server.close();
    });
    return loopback;
  }

  BambuCameraSession session(BambuCameraMode mode) {
    final der = base64Decode(
      testCertificate.replaceAll(RegExp(r'-----[^-]+-----|\s'), ''),
    );
    final session = BambuCameraSession(
      mode: mode,
      accessCode: _accessCode,
      connect: (port) async {
        expect(port, mode.port);
        final library =
            Platform.environment['MOBILE_SLICER_FTP_TLS_TEST_LIBRARY'];
        if (library != null) {
          final session = FtpTlsSession(
            host: InternetAddress.loopbackIPv4.address,
            serial: 'TESTPRINTER',
            roots: Uint8List.fromList(utf8.encode(testCertificate)),
            port: server.port,
            library: DynamicLibrary.open(library),
          );
          addTearDown(session.dispose);
          return session.connect(server.port);
        }
        final socket = await SecureSocket.connect(
          InternetAddress.loopbackIPv4,
          server.port,
          context: SecurityContext(withTrustedRoots: false),
          onBadCertificate: (certificate) => listEquals(certificate.der, der),
          timeout: const Duration(seconds: 2),
        );
        return PrinterSocket.secure(socket);
      },
    );
    addTearDown(session.close);
    return session;
  }
}

Uint8List _jpegHeader(int length) {
  return (ByteData(
    16,
  )..setUint32(0, length, Endian.little)).buffer.asUint8List();
}

StreamSubscription<Uint8List> _onData(
  SecureSocket socket,
  void Function(Uint8List) consume,
) => socket.listen(consume, onError: (_) {});

Uint8List _rtp(
  int seq,
  int timestamp,
  List<int> payload, {
  bool marker = false,
}) {
  final header = ByteData(12)
    ..setUint8(0, 0x80)
    ..setUint8(1, marker ? 0xe0 : 0x60)
    ..setUint16(2, seq)
    ..setUint32(4, timestamp)
    ..setUint32(8, 24);
  final length = 12 + payload.length;
  return Uint8List.fromList([
    0x24,
    4,
    length >> 8,
    length & 255,
    ...header.buffer.asUint8List(),
    ...payload,
  ]);
}

String _md5(String value) => md5.convert(utf8.encode(value)).toString();

void main() {
  test('JPEG login, split headers, and backpressure across frames', () async {
    final login = Completer<Uint8List>();
    final server = await _CameraLoopback.start((socket) {
      final buffer = BytesBuilder();
      _onData(socket, (chunk) async {
        buffer.add(chunk);
        if (buffer.length < 80 || login.isCompleted) return;
        login.complete(buffer.takeBytes());
        final packet = [..._jpegHeader(_jpegBytes.length), ..._jpegBytes];
        socket.add(packet.sublist(0, 3));
        await socket.flush();
        socket.add([...packet.sublist(3), ...packet]);
      });
    });
    final camera = server.session(BambuCameraMode.jpeg);
    final first = Completer<void>();
    final next = Completer<void>();
    var frameCount = 0;
    final run = camera.run((frame) async {
      expect(frame, _jpegBytes);
      if (++frameCount == 1) {
        first.complete();
        await next.future;
      } else {
        camera.close();
      }
      return true;
    });
    await first.future.timeout(const Duration(seconds: 3));
    final bytes = await login.future;
    expect(bytes.length, 80);
    expect(bytes.sublist(0, 16), [
      64,
      0,
      0,
      0,
      0,
      48,
      0,
      0,
      ...List.filled(8, 0),
    ]);
    expect(bytes.sublist(16, 48), [
      ...ascii.encode('bblp'),
      ...List.filled(28, 0),
    ]);
    expect(bytes.sublist(48), [
      ...ascii.encode(_accessCode),
      ...List.filled(24, 0),
    ]);
    expect(frameCount, 1);
    next.complete();
    await run.timeout(const Duration(seconds: 3));
    expect(frameCount, 2);
  });

  test('JPEG rejects oversized frames from a TLS camera', () async {
    final server = await _CameraLoopback.start((socket) {
      _onData(socket, (_) => socket.add(_jpegHeader(0x7fffffff)));
    });
    final camera = server.session(BambuCameraMode.jpeg);
    await expectLater(
      camera.run((_) async => throw StateError('Unexpected frame')),
      throwsA(BambuCameraFailure.format),
    );
  });

  test('RTSPS Digest, SDP H.264 selection, RTP loss, and teardown', () async {
    final used = <String>[];
    final teardown = Completer<void>();
    final sps = [0x67, 1];
    final pps = [0x68, 2];
    final server = await _CameraLoopback.start((socket) {
      var pending = '';
      _onData(socket, (chunk) {
        pending += latin1.decode(chunk);
        var end = pending.indexOf('\r\n\r\n');
        while (end != -1) {
          final headers = pending.substring(0, end).split('\r\n');
          pending = pending.substring(end + 4);
          end = pending.indexOf('\r\n\r\n');
          final [method, uri, _] = headers.first.split(' ');
          expect(uri, isNot(contains(_accessCode)));
          final cseq = headers.firstWhere((line) => line.startsWith('CSeq:'));
          var status = '200 OK', extra = '', body = '';
          final authorization = headers.where(
            (line) => line.startsWith('Authorization:'),
          );
          if (authorization.isEmpty) {
            status = '401 Unauthorized';
            extra =
                'WWW-Authenticate: Digest realm="camera", nonce="fixture", qop="auth"\r\n';
          } else {
            used.add(method);
            final auth = authorization.single;
            final cnonce = RegExp(r'cnonce="([^"]+)"').firstMatch(auth)![1]!;
            final count = RegExp(r'nc=(\w+)').firstMatch(auth)![1]!;
            final ha1 = _md5('bblp:camera:$_accessCode');
            final ha2 = _md5('$method:$uri');
            final response = _md5('$ha1:fixture:$count:$cnonce:auth:$ha2');
            expect(auth, contains('response="$response"'));
            switch (method) {
              case 'DESCRIBE':
                body =
                    'v=0\r\na=control:*\r\nm=audio 0 RTP/AVP 97\r\na=control:audio\r\n'
                    'm=video 0 RTP/AVP 98 96\r\na=rtpmap:98 H265/90000\r\n'
                    'a=rtpmap:96 H264/90000\r\na=control:video\r\n'
                    'a=fmtp:96 packetization-mode=1;sprop-parameter-sets=${base64Encode(sps)},${base64Encode(pps)}\r\n';
                extra = 'Content-Base: $uri/\r\n';
              case 'SETUP':
                expect(uri, endsWith('/streaming/live/1/video'));
                extra =
                    'Session: test;timeout=60\r\n'
                    'Transport: RTP/AVP/TCP;unicast;interleaved=4-5\r\n';
              case 'PLAY':
              case 'TEARDOWN':
                expect(uri, endsWith('/streaming/live/1'));
                expect(headers, contains('Session: test'));
            }
          }
          socket.add(
            ascii.encode(
              'RTSP/1.0 $status\r\n$cseq\r\n${extra}Content-Length: ${body.length}\r\n\r\n$body',
            ),
          );
          if (method == 'PLAY' && status == '200 OK') {
            socket.add([
              ..._rtp(65534, 1, [0x7c, 0x85, 0x11]),
              ..._rtp(0, 1, [0x7c, 0x45, 0x22], marker: true),
              ..._rtp(1, 2, [0x61, 0x33], marker: true),
              ..._rtp(2, 3, [
                0x78,
                0,
                2,
                0x09,
                0x44,
                0,
                2,
                0x65,
                0x55,
              ], marker: true),
              ..._rtp(3, 4, [0x7c, 0x85, 0x66]),
              ..._rtp(4, 4, [0x7c, 0x45, 0x77], marker: true),
            ]);
          }
          if (method == 'TEARDOWN' && !teardown.isCompleted) {
            teardown.complete();
          }
        }
      });
    });
    final camera = server.session(BambuCameraMode.rtsps);
    final frames = <Uint8List>[];
    await camera
        .run((frame) async {
          frames.add(frame);
          if (frames.length == 2) camera.close();
          return true;
        })
        .timeout(const Duration(seconds: 3));
    await teardown.future.timeout(const Duration(seconds: 3));
    expect(used, ['DESCRIBE', 'SETUP', 'PLAY', 'TEARDOWN']);
    expect(frames, [
      [
        ..._prefix,
        ...sps,
        ..._prefix,
        ...pps,
        ..._prefix,
        0x09,
        0x44,
        ..._prefix,
        0x65,
        0x55,
      ],
      [..._prefix, ...sps, ..._prefix, ...pps, ..._prefix, 0x65, 0x66, 0x77],
    ]);
  });
}
