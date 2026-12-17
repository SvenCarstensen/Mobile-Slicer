import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/services/workspace_engine.dart';
import 'network_fixture.dart';

// Hermetic TLS peers bound only to loopback; no physical printer is contacted.
class FakePrinter {
  final context = SecurityContext()
    ..useCertificateChainBytes(utf8.encode(testCertificate))
    ..usePrivateKeyBytes(utf8.encode(testKey));
  late SecureServerSocket mqtt, ftp;
  SecurityContext? dataContext;
  int rejectedTransferBytes = 0;
  final sockets = <Socket>[];
  final passive = <ServerSocket>[];
  final commands = <Map<String, dynamic>>[];
  final uploads = <String, List<int>>{};
  Future<void> start() async {
    mqtt = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      8883,
      context,
    );
    ftp = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    mqtt.listen(_mqtt, onError: (_) {});
    ftp.listen(_ftp, onError: (_) {});
  }

  Future<void> close() async {
    for (final s in sockets) {
      s.destroy();
    }
    for (final s in passive) {
      await s.close();
    }
    await mqtt.close();
    await ftp.close();
  }

  List<int> packet(int type, List<int> body) {
    var n = body.length;
    final head = <int>[type];
    do {
      var b = n % 128;
      n ~/= 128;
      if (n > 0) b |= 128;
      head.add(b);
    } while (n > 0);
    return [...head, ...body];
  }

  List<int> text(String text) {
    final b = utf8.encode(text);
    return [b.length >> 8, b.length & 255, ...b];
  }

  void _mqtt(SecureSocket socket) {
    sockets.add(socket);
    var buffer = <int>[];
    socket.listen((bytes) {
      buffer.addAll(bytes);
      while (buffer.length >= 2) {
        int n = 0, m = 1, i = 1;
        bool complete = false;
        while (i < buffer.length) {
          final b = buffer[i++];
          n += (b & 127) * m;
          m *= 128;
          if ((b & 128) == 0) {
            complete = true;
            break;
          }
        }
        if (!complete || buffer.length < i + n) return;
        final type = buffer[0], body = buffer.sublist(i, i + n);
        buffer = buffer.sublist(i + n);
        switch (type >> 4) {
          case 1:
            socket.add([0x20, 2, 0, 0]);
          case 8:
            socket.add([0x90, 3, body[0], body[1], 0]);
            socket.add(
              packet(0x30, [
                ...text('device/TESTPRINTER/report'),
                ...utf8.encode(
                  jsonEncode({
                    'print': {
                      'gcode_state': 'IDLE',
                      'nozzle_temper': 22,
                      'bed_temper': 21,
                      'ams': {
                        'ams': [
                          {
                            'id': '0',
                            'tray': [
                              {'id': '0', 'tray_type': 'PLA', 'remain': 73},
                            ],
                          },
                        ],
                      },
                    },
                  }),
                ),
              ]),
            );
          case 3:
            final len = body[0] * 256 + body[1];
            var pos = 2 + len;
            final qos = (type >> 1) & 3;
            if (qos > 0) {
              socket.add([0x40, 2, body[pos], body[pos + 1]]);
              pos += 2;
            }
            commands.add(
              jsonDecode(utf8.decode(body.sublist(pos)))
                  as Map<String, dynamic>,
            );
          case 12:
            socket.add([0xd0, 0]);
          case 14:
            socket.destroy();
        }
      }
    }, onError: (_) {});
  }

  void _ftp(SecureSocket socket) {
    sockets.add(socket);
    socket.write('220 Test printer\r\n');
    Future<Socket>? data;
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) async {
          final command = line.split(' ').first;
          final arg = line.length > command.length
              ? line.substring(command.length + 1)
              : '';
          switch (command) {
            case 'USER':
              socket.write('331 Password required\r\n');
            case 'PASS':
              socket.write('230 Logged in\r\n');
            case 'TYPE':
            case 'PBSZ':
            case 'PROT':
              socket.write('200 OK\r\n');
            case 'CWD':
              socket.write('250 Directory changed\r\n');
            case 'PASV':
              final listener = await ServerSocket.bind(
                InternetAddress.loopbackIPv4,
                0,
              );
              passive.add(listener);
              data = listener.first;
              socket.write(
                '227 Entering Passive Mode (127,0,0,1,${listener.port ~/ 256},${listener.port % 256})\r\n',
              );
            case 'STOR':
              socket.write('150 Opening data\r\n');
              await socket.flush();
              final stream = await SecureSocket.secureServer(
                await data!,
                dataContext ?? context,
              );
              sockets.add(stream);
              if (dataContext != null) {
                try {
                  await for (final bytes in stream) {
                    rejectedTransferBytes += bytes.length;
                  }
                } on SocketException {
                  // The client closed the unexpected peer before transferring data.
                } finally {
                  stream.destroy();
                }
                break;
              }
              uploads[arg] = await stream.fold<List<int>>(
                [],
                (all, bytes) => all..addAll(bytes),
              );
              stream.destroy();
              socket.write('226 Transfer complete\r\n');
            case 'LIST':
              socket.write('150 Opening data\r\n');
              await socket.flush();
              final stream = await SecureSocket.secureServer(
                await data!,
                context,
              );
              sockets.add(stream);
              stream.write(
                '-rw-r--r-- 1 owner group 123 Dec 02 12:00 cube.gcode.3mf\r\n',
              );
              await stream.flush();
              await stream.close();
              socket.write('226 Transfer complete\r\n');
            case 'QUIT':
              socket.write('221 Goodbye\r\n');
              await socket.flush();
              socket.destroy();
            default:
              socket.write('502 Unsupported\r\n');
          }
        }, onError: (_) {});
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const api = WorkspaceEngine(entry: 'bs_network');
  testWidgets(
    'OBN native TLS MQTT, telemetry, controls, FTPS and print command',
    (tester) async {
      final printer = FakePrinter();
      await printer.start();
      final dir = await getTemporaryDirectory();
      final cert = File('${dir.path}/test-printer.pem');
      await cert.writeAsString('$testCertificate\n$otherPrinterCertificate');
      try {
        final version = await api.call({'operation': 'version'});
        expect(version['name'], 'Open Bamboo Networking');
        expect(version['tlsVerification'], true);
        await api.call({
          'operation': 'connect',
          'ftpPort': printer.ftp.port,
          'host': '127.0.0.1',
          'serial': 'TESTPRINTER',
          'code': '12345678',
          'ca': cert.path,
        });
        Map<String, dynamic> state = {};
        final end = DateTime.now().add(const Duration(seconds: 10));
        while (DateTime.now().isBefore(end)) {
          state = await api.call({'operation': 'poll'});
          if ((state['telemetry'] as Map)['print'] != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(state['connection'], 'connected');
        expect(state['telemetry']['print']['nozzle_temper'], 22);
        expect(
          state['telemetry']['print']['ams']['ams'][0]['tray'][0]['remain'],
          73,
        );
        await api.call({'operation': 'command', 'command': 'pause'});
        for (final control in <Map<String, Object?>>[
          {'action': 'light', 'enabled': true},
          {'action': 'speed', 'value': 2},
          {'action': 'temperature', 'heater': 'bed', 'value': 50},
          {'action': 'fan', 'index': 1, 'value': 50},
          {'action': 'calibration', 'option': 6},
        ]) {
          await api.call({'operation': 'control', ...control});
        }
        final file = File('${dir.path}/fixture.gcode.3mf');
        final bytes = List<int>.generate(10000, (i) => i % 256);
        await file.writeAsBytes(bytes);
        final upload = await api.call({
          'operation': 'upload',
          'path': file.path,
          'name': 'Fixture cube',
        });
        expect(printer.uploads.values.single, bytes);
        final repeated = await api.call({
          'operation': 'upload',
          'path': file.path,
          'name': 'Fixture cube',
        });
        expect(repeated['remote'], isNot(upload['remote']));
        expect(printer.uploads.length, 2);
        expect(printer.uploads.values.last, bytes);
        final files = await api.call({'operation': 'files'});
        expect(files['files'][0]['name'], 'cube.gcode.3mf');
        await api.call({
          'operation': 'print',
          'remote': upload['remote'],
          'name': 'Fixture cube',
          'useAms': true,
          'amsMapping': [0],
        });
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(
          printer.commands.any((p) => p['print']?['command'] == 'pause'),
          true,
        );
        expect(
          printer.commands.any((p) => p['system']?['command'] == 'ledctrl'),
          true,
        );
        expect(
          printer.commands.any((p) => p['print']?['param'] == 'M140 S50\n'),
          true,
        );
        expect(
          printer.commands.any((p) => p['print']?['param'] == 'M106 P1 S128\n'),
          true,
        );
        expect(
          printer.commands.any(
            (p) =>
                p['print']?['command'] == 'print_speed' &&
                p['print']?['param'] == '2',
          ),
          true,
        );
        expect(
          printer.commands.any(
            (p) =>
                p['print']?['command'] == 'calibration' &&
                p['print']?['option'] == 6,
          ),
          true,
        );
        final print = printer.commands.firstWhere(
          (p) => p['print']?['command'] == 'project_file',
        )['print'];
        expect(print['param'], 'Metadata/plate_1.gcode');
        expect(print['ams_mapping'], [0]);
        expect(print['url'], startsWith('ftp://'));
        // The control connection is valid and both leaves are trusted.
        // A fresh data session must still name this specific printer.
        printer.dataContext = SecurityContext()
          ..useCertificateChainBytes(utf8.encode(otherPrinterCertificate))
          ..usePrivateKeyBytes(utf8.encode(testKey));
        await expectLater(
          api.call({
            'operation': 'upload',
            'path': file.path,
            'name': 'Different printer identity',
          }),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'error',
              contains('identity verification failed'),
            ),
          ),
        );
        expect(printer.rejectedTransferBytes, 0);
        expect(printer.uploads.length, 2);
        await api.call({'operation': 'disconnect'});
        // A server whose certificate names a different serial must not connect.
        await api.call({
          'operation': 'connect',
          'ftpPort': printer.ftp.port,
          'host': '127.0.0.1',
          'serial': 'WRONGSERIAL',
          'code': '12345678',
          'ca': cert.path,
        });
        await Future<void>.delayed(const Duration(seconds: 1));
        expect(
          (await api.call({'operation': 'poll'}))['connection'],
          isNot('connected'),
        );
      } finally {
        await api.call({'operation': 'disconnect'});
        await printer.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
  testWidgets('OBN discovery parser and command options', (tester) async {
    final discovered = await api.call({
      'operation': 'parse_discovery',
      'packet':
          'NOTIFY * HTTP/1.1\r\nUSN: SERIAL123\r\nLocation: 192.168.1.10\r\nDevName.bambu.com: Office P1S\r\nDevModel.bambu.com: C12\r\n\r\n',
    });
    expect(discovered['dev_id'], 'SERIAL123');
    expect(discovered['dev_name'], 'Office P1S');
    final body = await api.call({
      'operation': 'build_print_command',
      'remote': '/sdcard/cube.gcode.3mf',
      'useAms': false,
      'bedLeveling': true,
    });
    expect(body['print']['use_ams'], false);
    expect(body['print']['bed_leveling'], true);
    for (final invalid in <Map<String, Object?>>[
      {'action': 'temperature', 'heater': 'bed', 'value': 121},
      {'action': 'temperature', 'heater': 'nozzle', 'value': -1},
      {'action': 'speed', 'value': 0},
      {'action': 'fan', 'index': 4, 'value': 50},
      {'action': 'calibration', 'option': 32},
    ]) {
      await expectLater(
        api.call({'operation': 'build_control', ...invalid}),
        throwsStateError,
      );
    }
  });
}
