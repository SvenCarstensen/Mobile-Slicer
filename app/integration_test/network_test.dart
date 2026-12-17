import 'package:plate_studio/services/bambu/lan.dart';
import 'package:plate_studio/features/studio/printer_connection_dialog.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'network_fixture.dart';

// MQTT runs in-process. The FTPS peer is started with ftps_peer.py on the
// host. For Android, reverse TCP ports 39090 and 39091 to the host.
class FakePrinter {
  final context = SecurityContext()
    ..useCertificateChainBytes(utf8.encode(testCertificate))
    ..usePrivateKeyBytes(utf8.encode(testKey));
  late SecureServerSocket mqtt;
  final sockets = <Socket>[];
  SecureSocket? active;
  Future<void> report(String status) async {
    active!.add(
      packet(0x30, [
        ...text('device/TESTPRINTER/report'),
        ...utf8.encode(
          jsonEncode({
            'print': {'gcode_state': status, 'command': 'push_status'},
          }),
        ),
      ]),
    );
    await active!.flush();
  }

  final commands = <Map<String, dynamic>>[];
  Future<void> start() async {
    mqtt = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      8883,
      context,
    );
    mqtt.listen(_mqtt, onError: (_) {});
  }

  Future<void> close() async {
    for (final s in sockets) {
      s.destroy();
    }
    await mqtt.close();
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
            final auth = [...text('bblp'), ...text('12345678')];
            final accepted =
                body.length >= auth.length &&
                body.sublist(body.length - auth.length).join(',') ==
                    auth.join(',');
            socket.add([0x20, 2, 0, accepted ? 0 : 4]);
          case 8:
            active = socket;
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
            final command =
                jsonDecode(utf8.decode(body.sublist(pos)))
                    as Map<String, dynamic>;
            commands.add(command);
            if (command['info']?['command'] == 'get_version') {
              socket.add(
                packet(0x30, [
                  ...text('device/TESTPRINTER/report'),
                  ...utf8.encode(
                    jsonEncode({
                      'info': {
                        'command': 'get_version',
                        'sequence_id': command['info']['sequence_id'],
                        'result': 'success',
                        'module': [
                          {'name': 'ota', 'sw_ver': '00.00.00.01'},
                        ],
                      },
                      'print': {
                        'command': 'push_status',
                        'hms': [
                          {'attr': 1, 'code': 2},
                        ],
                      },
                    }),
                  ),
                ]),
              );
            }
          case 12:
            socket.add([0xd0, 0]);
          case 14:
            socket.destroy();
        }
      }
    }, onError: (_) {});
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final api = BambuLan();
  testWidgets(
    'TLS status, control, and authenticated G-code upload without print start',
    (tester) async {
      final printer = FakePrinter();
      await printer.start();
      final dir = await getTemporaryDirectory();
      final api = BambuLan.loopback(
        trustedCertificates: utf8.encode(
          '$testCertificate\n$otherPrinterCertificate',
        ),
        ftpPort: 39090,
      );
      try {
        final version = await api.call({'operation': 'version'});
        expect(version['name'], 'Mobile Slicer LAN');
        expect(version['tlsVerification'], true);
        await api.call({
          'operation': 'connect',
          'host': '127.0.0.1',
          'serial': 'TESTPRINTER',
          'code': '12345678',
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
        Future<void> update(String phase) async {
          await printer.report(phase);
          for (var i = 0; i < 80; i++) {
            final response = await api.call({'operation': 'poll'});
            if (response['telemetry']['print']['gcode_state'] == phase) return;
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          fail('Status delta was not received');
        }

        await expectLater(
          api.call({'operation': 'command', 'command': 'pause'}),
          throwsStateError,
        );
        await update('RUNNING');
        await api.call({'operation': 'command', 'command': 'pause'});
        for (final control in <Map<String, Object?>>[
          {'action': 'light', 'enabled': true},
          {'action': 'speed', 'value': 2},
          {'action': 'temperature', 'heater': 'bed', 'value': 50},
          {'action': 'fan', 'index': 1, 'value': 50},
          {'action': 'calibration', 'option': 6},
        ]) {
          if (control['action'] == 'calibration') await update('IDLE');
          await api.call({'operation': 'control', ...control});
        }
        await api.call({'operation': 'refresh_status'});
        for (var i = 0; i < 80; i++) {
          state = await api.call({'operation': 'poll'});
          if (state['telemetry']['info']?['module'] != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(
          state['telemetry']['info']['module'][0]['sw_ver'],
          '00.00.00.01',
        );
        expect(state['telemetry']['print']['hms'], [
          {'attr': 1, 'code': 2},
        ]);
        expect(
          printer.commands.where((p) => p['pushing']?['command'] == 'pushall'),
          hasLength(2),
        );
        expect(
          printer.commands.where((p) => p['info']?['command'] == 'get_version'),
          hasLength(1),
        );

        final file = File('${dir.path}/fixture.gcode');
        final bytes = utf8.encode('G90\n${'G1 X1 Y2 ; Fixture\n' * 550}');
        await file.writeAsBytes(bytes);
        final upload = await api.call({
          'operation': 'upload',
          'path': file.path,
          'name': 'Fixture cube',
        });
        final repeated = await api.call({
          'operation': 'upload',
          'path': file.path,
          'name': 'Fixture cube',
        });
        expect(repeated['remote'], isNot(upload['remote']));
        final files = await api.call({'operation': 'files'});
        expect(files['files'][0]['name'], 'cube.gcode');
        final entries = {
          for (final file in files['files'] as List)
            file['name'] as String: file['size'] as int,
        };
        final digest = sha256.convert(bytes);
        for (final remote in [upload['remote'], repeated['remote']]) {
          expect(remote, endsWith('.gcode'));
          expect(entries[remote], bytes.length);
          expect(entries, containsPair('$remote.$digest.sha256', 0));
        }
        const timelapseName = 'Test timelapse.mp4';
        await expectLater(
          api.call({'operation': 'download_timelapse', 'name': timelapseName}),
          throwsStateError,
        );
        final videos = await api.call({'operation': 'timelapses'});
        expect(videos['timelapses'], [
          {'name': timelapseName, 'size': 16},
        ]);
        await expectLater(
          api.call({
            'operation': 'download_timelapse',
            'name': 'thumbnail/fake.mp4',
          }),
          throwsStateError,
        );
        final video = await api.call({
          'operation': 'download_timelapse',
          'name': timelapseName,
        });
        final downloaded = video['file'] as File;
        addTearDown(() => downloaded.parent.delete(recursive: true));
        expect(downloaded.uri.pathSegments.last, timelapseName);
        expect(await downloaded.readAsBytes(), [
          0,
          0,
          0,
          16,
          102,
          116,
          121,
          112,
          105,
          115,
          111,
          109,
          0,
          0,
          0,
          0,
        ]);
        await expectLater(
          api.call({'operation': 'print', 'remote': upload['remote']}),
          throwsStateError,
        );
        await expectLater(
          api.call({
            'operation': 'upload',
            'path': '${file.path}.3mf',
            'name': 'Rejected archive',
          }),
          throwsA(
            predicate(
              (Object error) => error.toString().contains('plain .gcode'),
            ),
          ),
        );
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
        expect(
          printer.commands.any(
            (p) => const {
              'project_file',
              'gcode_file',
            }.contains(p['print']?['command']),
          ),
          isFalse,
        );
        // The control connection is valid and both leaves are trusted.
        // A fresh data session must still name this specific printer.
        await expectLater(
          api.call({
            'operation': 'upload',
            'path': file.path,
            'name': 'Different printer identity',
          }),
          throwsA(isA<HandshakeException>()),
        );
        final afterRejection = await api.call({'operation': 'files'});
        expect(
          (afterRejection['files'] as List).singleWhere(
            (entry) => entry['name'] == 'rejected-data',
          )['size'],
          0,
        );
        await api.call({'operation': 'disconnect'});
        // A server whose certificate names a different serial must not connect.
        await expectLater(
          api.call({
            'operation': 'connect',
            'host': '127.0.0.1',
            'serial': 'WRONGSERIAL',
            'code': '12345678',
          }),
          throwsStateError,
        );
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
  testWidgets(
    'Wi-Fi test verifies LAN authentication with a disposable session',
    (_) async {
      final printer = FakePrinter();
      await printer.start();
      try {
        const config = PrinterConnectionConfig(
          hostType: PrintHostType.bambuLan,
          host: '127.0.0.1',
          serialNumber: 'TESTPRINTER',
          accessCode: '12345678',
        );
        BambuLan create() => BambuLan.loopback(
          trustedCertificates: utf8.encode(testCertificate),
          ftpPort: 39090,
        );
        final denied = await testPrinterWifiConnection(
          config.copyWith(accessCode: '87654321'),
          createLan: create,
        );
        expect(denied.ok, isFalse);
        expect(denied.message, isNot(contains('87654321')));
        expect(printer.commands, isEmpty);
        final temporary = create();
        final allowed = await testPrinterWifiConnection(
          config,
          createLan: () => temporary,
        );
        expect(allowed.ok, isTrue);
        expect(
          (await temporary.call({'operation': 'poll'}))['connection'],
          'disconnected',
        );
        expect(printer.commands.single['pushing']['command'], 'pushall');
      } finally {
        await printer.close();
      }
    },
  );
  testWidgets('LAN discovery parser and command options', (tester) async {
    final discovered = await api.call({
      'operation': 'parse_discovery',
      'packet':
          'NOTIFY * HTTP/1.1\r\nUSN: SERIAL123\r\nLocation: 192.168.1.10\r\nDevName.bambu.com: Office P1S\r\nDevModel.bambu.com: C12\r\n\r\n',
    });
    expect(discovered['dev_id'], 'SERIAL123');
    expect(discovered['dev_name'], 'Office P1S');
    await expectLater(
      api.call({'operation': 'build_print_command', 'remote': 'cube.gcode'}),
      throwsStateError,
    );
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
