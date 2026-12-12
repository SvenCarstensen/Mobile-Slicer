import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/services/slicer_engine.dart';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'network_fixture.dart';
import 'camera_fixture.dart';

List<Uint8List> nals(Uint8List data) {
  final starts = <List<int>>[];
  for (var i = 0; i + 3 < data.length; i++) {
    if (data[i] == 0 && data[i + 1] == 0) {
      if (data[i + 2] == 1) {
        starts.add([i, 3]);
        i += 2;
      } else if (data[i + 2] == 0 && data[i + 3] == 1) {
        starts.add([i, 4]);
        i += 3;
      }
    }
  }
  return [
    for (var i = 0; i < starts.length; i++)
      Uint8List.sublistView(
        data,
        starts[i][0] + starts[i][1],
        i + 1 < starts.length ? starts[i + 1][0] : data.length,
      ),
  ];
}

Future<Uint8List> receiveCamera(String url, String ca) => Isolate.run(() {
  final lib = NativeBindings().library;
  final open = lib
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>)
      >('bs_camera_open');
  final read = lib
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
          Pointer<Int32>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Pointer<Uint8>>,
          Pointer<Int32>,
          Pointer<Int32>,
        )
      >('bs_camera_read');
  final close = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('bs_camera_close');
  final address = url.toNativeUtf8(), cert = ca.toNativeUtf8();
  final handle = open(address, cert);
  calloc.free(address);
  calloc.free(cert);
  if (handle == nullptr) {
    final last = lib
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
          'bs_camera_error',
        );
    throw StateError('Test camera: ${last().toDartString()}');
  }
  final bytes = calloc<Pointer<Uint8>>(),
      length = calloc<Int32>(),
      format = calloc<Int32>();
  try {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (DateTime.now().isBefore(deadline)) {
      final result = read(handle, bytes, length, format);
      if (result == 0) {
        return Uint8List.fromList(bytes.value.asTypedList(length.value));
      }
      if (result != 2) throw StateError('Camera stream ended');
      sleep(const Duration(milliseconds: 15));
    }
    throw StateError('Camera timed out');
  } finally {
    close(handle);
    calloc.free(bytes);
    calloc.free(length);
    calloc.free(format);
  }
});
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final rtsp in [false, true]) {
    testWidgets(
      rtsp
          ? 'OBN RTSPS H264 stream'
          : 'OBN TLS MJPEG stream and certificate rejection',
      (tester) async {
        final dir = await getTemporaryDirectory(),
            ca = File(
              '${(await getTemporaryDirectory()).path}/camera-test-ca.pem',
            );
        await ca.writeAsString(testCertificate);
        final context = SecurityContext()
          ..useCertificateChainBytes(utf8.encode(testCertificate))
          ..usePrivateKeyBytes(utf8.encode(testKey));
        final server = await SecureServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
          context,
        );
        final sockets = <SecureSocket>[];
        final timers = <Timer>[];
        var authenticated = false;
        server.listen((socket) {
          sockets.add(socket);
          socket.done.ignore();
          Timer? sending;
          var data = <int>[];
          socket.listen(
            (bytes) {
              data.addAll(bytes);
              if (!rtsp) {
                if (data.length < 80 || data.length > 80) return;
                authenticated =
                    utf8.decode(data.sublist(16, 20)) == 'bblp' &&
                    utf8.decode(data.sublist(48, 55)) == 'fixture';
                final jpeg = base64Decode(jpegFixture),
                    header = ByteData(16)
                      ..setUint32(
                        0,
                        base64Decode(jpegFixture).length,
                        Endian.little,
                      );
                socket.add([...header.buffer.asUint8List(), ...jpeg]);
                return;
              }
              while (true) {
                final text = latin1.decode(data),
                    end = text.indexOf('\r\n\r\n');
                if (end < 0) break;
                final request = text.substring(0, end + 4);
                data = data.sublist(end + 4);
                final seq = RegExp(
                  r'CSeq: (\d+)',
                  caseSensitive: false,
                ).firstMatch(request)!.group(1)!;
                final method = request.split(' ').first;
                if (!request.contains(
                  'Authorization: Basic ${base64Encode(utf8.encode('bblp:fixture'))}',
                )) {
                  socket.add(
                    latin1.encode(
                      'RTSP/1.0 401 Unauthorized\r\nCSeq: $seq\r\nWWW-Authenticate: Basic realm="camera"\r\nContent-Length: 0\r\n\r\n',
                    ),
                  );
                  continue;
                }
                var body = '', extra = '';
                final units = nals(base64Decode(h264Fixture));
                if (method == 'DESCRIBE') {
                  final sps = units.firstWhere((n) => (n[0] & 31) == 7),
                      pps = units.firstWhere((n) => (n[0] & 31) == 8);
                  body =
                      'v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\ns=Test camera\r\nt=0 0\r\nm=video 0 RTP/AVP 96\r\na=rtpmap:96 H264/90000\r\na=fmtp:96 packetization-mode=1;sprop-parameter-sets=${base64Encode(sps)},${base64Encode(pps)}\r\na=control:track1\r\n';
                  extra = 'Content-Type: application/sdp\r\n';
                }
                if (method == 'SETUP') {
                  extra = 'Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\n';
                }
                socket.add(
                  latin1.encode(
                    'RTSP/1.0 200 OK\r\nCSeq: $seq\r\nSession: fixture;timeout=60\r\n${extra}Content-Length: ${body.length}\r\n\r\n$body',
                  ),
                );
                if (method == 'PLAY') {
                  authenticated = request.contains('Authorization: Basic');
                  var number = 0;
                  timers.add(
                    sending = Timer.periodic(
                      const Duration(milliseconds: 100),
                      (_) {
                        if (number > 4) return;
                        for (final n in units.where((n) => (n[0] & 31) == 5)) {
                          final header = ByteData(12)
                            ..setUint8(0, 0x80)
                            ..setUint8(1, 0xe0)
                            ..setUint16(2, number, Endian.big)
                            ..setUint32(4, number * 90000, Endian.big)
                            ..setUint32(8, 1, Endian.big);
                          final packet = [...header.buffer.asUint8List(), ...n];
                          socket.add([
                            0x24,
                            0,
                            (packet.length >> 8) & 255,
                            packet.length & 255,
                            ...packet,
                          ]);
                        }
                        number++;
                      },
                    ),
                  );
                }
              }
            },
            onError: (_) {},
            onDone: () {
              sending?.cancel();
            },
          );
        }, onError: (_) {});
        try {
          final url = rtsp
              ? 'bambu:///rtsps___127.0.0.1:${server.port}/streaming/live/1?user=bblp&passwd=fixture&device=TESTPRINTER'
              : 'bambu:///local/127.0.0.1?port=${server.port}&user=bblp&passwd=fixture&device=TESTPRINTER';
          final result = await receiveCamera(url, ca.path);
          expect(authenticated, true);
          if (rtsp) {
            expect(nals(result).any((n) => (n[0] & 31) == 5), true);
          } else {
            expect(result, base64Decode(jpegFixture));
          }
          {
            await expectLater(
              receiveCamera(
                url.replaceFirst('TESTPRINTER', 'WRONGPRINTER'),
                ca.path,
              ),
              throwsStateError,
            );
          }
          MethodChannel? viewChannel;
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 640,
                    height: 360,
                    child: defaultTargetPlatform == TargetPlatform.android
                        ? AndroidView(
                            viewType: 'plate_studio/camera',
                            creationParams: {'url': url, 'ca': ca.path},
                            creationParamsCodec: const StandardMessageCodec(),
                            onPlatformViewCreated: (id) => viewChannel =
                                MethodChannel('plate_studio/camera/$id'),
                          )
                        : UiKitView(
                            viewType: 'plate_studio/camera',
                            creationParams: {'url': url, 'ca': ca.path},
                            creationParamsCodec: const StandardMessageCodec(),
                            onPlatformViewCreated: (id) => viewChannel =
                                MethodChannel('plate_studio/camera/$id'),
                          ),
                  ),
                ),
              ),
            ),
          );
          Map<Object?, Object?> diagnostics = {};
          final deadline = DateTime.now().add(const Duration(seconds: 10));
          while (DateTime.now().isBefore(deadline)) {
            await tester.pump(const Duration(milliseconds: 100));
            await Future<void>.delayed(const Duration(milliseconds: 100));
            diagnostics =
                await viewChannel?.invokeMapMethod<Object?, Object?>(
                  'diagnostics',
                ) ??
                {};
            if (diagnostics['rendering'] == true) break;
          }
          expect(diagnostics['framesAccepted'], greaterThan(0));
          expect(diagnostics['rendering'], true);
          expect(diagnostics['width'], rtsp ? 128 : 76);
          expect(diagnostics['height'], rtsp ? 72 : 76);
          if (const bool.fromEnvironment('CAPTURE_NATIVE')) {
            debugPrint('CAPTURE_NATIVE:camera-${rtsp ? 'h264' : 'mjpeg'}');
            await Future<void>.delayed(const Duration(seconds: 4));
          }
          await viewChannel!.invokeMethod<void>('stop');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        } finally {
          for (final t in timers) {
            t.cancel();
          }
          for (final s in sockets) {
            s.destroy();
          }
          await server.close();
        }
        expect(dir.existsSync(), true);
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
