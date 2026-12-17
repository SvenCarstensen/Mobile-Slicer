import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/services/bambu/camera.dart';
import 'package:plate_studio/services/bambu/lan.dart';
import 'camera_fixture.dart';
import 'network_fixture.dart';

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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final rtsp in [false, true]) {
    testWidgets(
      rtsp
          ? 'LAN RTSPS H.264 stream and native rendering'
          : 'LAN TLS JPEG stream and native rendering',
      (tester) async {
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
        final mode = rtsp ? BambuCameraMode.rtsps : BambuCameraMode.jpeg;
        Future<PrinterEndpoint> resolve(String identity) =>
            PrinterEndpoint.resolve(
              '127.0.0.1',
              identity,
              fixture: utf8.encode(testCertificate),
            );
        final endpoint = await resolve('TESTPRINTER');
        int? requestedPort;
        Object? connectionError;
        Object? streamError;
        final camera = BambuCameraSession(
          mode: mode,
          accessCode: 'fixture',
          connect: (port) async {
            requestedPort = port;
            try {
              return await endpoint.open(server.port);
            } catch (error) {
              connectionError = error;
              rethrow;
            }
          },
        );
        Future<void>? feed;
        try {
          final wrongIdentity = await resolve('WRONGPRINTER');
          await expectLater(wrongIdentity.open(server.port), throwsStateError);
          Uint8List? received;
          MethodChannel? viewChannel;
          void viewCreated(int id) {
            final view = viewChannel = MethodChannel('plate_studio/camera/$id');
            feed = camera.run((frame) async {
              received ??= frame;
              return await view.invokeMethod<bool>('frame', frame) ?? false;
            });
            feed!.then<void>(
              (_) {},
              onError: (Object error) => streamError = error,
            );
          }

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
                            creationParams: {'mode': mode.name},
                            creationParamsCodec: const StandardMessageCodec(),
                            onPlatformViewCreated: viewCreated,
                          )
                        : UiKitView(
                            viewType: 'plate_studio/camera',
                            creationParams: {'mode': mode.name},
                            creationParamsCodec: const StandardMessageCodec(),
                            onPlatformViewCreated: viewCreated,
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
          expect(
            received,
            isNotNull,
            reason:
                'view created=${viewChannel != null}; requested port=$requestedPort; '
                'connections=${sockets.length}; authenticated=$authenticated; '
                'connection error=$connectionError; stream error=$streamError; '
                'diagnostics=$diagnostics',
          );
          expect(requestedPort, mode.port);
          if (rtsp) {
            expect(nals(received!).map((nal) => nal[0] & 31), contains(5));
          } else {
            expect(received, base64Decode(jpegFixture));
          }
          expect(authenticated, true);
          expect(diagnostics['framesAccepted'], greaterThan(0));
          expect(diagnostics['rendering'], true);
          expect(diagnostics['width'], rtsp ? 128 : 76);
          expect(diagnostics['height'], rtsp ? 72 : 76);
          if (const bool.fromEnvironment('CAPTURE_NATIVE')) {
            debugPrint('CAPTURE_NATIVE:camera-${rtsp ? 'h264' : 'mjpeg'}');
            await Future<void>.delayed(const Duration(seconds: 4));
          }
          camera.close();
          await feed;
          await viewChannel!.invokeMethod<void>('stop');
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        } finally {
          camera.close();
          for (final t in timers) {
            t.cancel();
          }
          for (final s in sockets) {
            s.destroy();
          }
          await server.close();
        }
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
