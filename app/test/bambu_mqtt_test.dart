import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'package:plate_studio/services/bambu/ftp_tls.dart';
import 'package:plate_studio/services/bambu/mqtt.dart';
import 'package:plate_studio/services/bambu/printer_protocol.dart';

import '../integration_test/network_fixture.dart';

void main() {
  test('signed-only devices allow status refresh but reject control', () {
    final protocol = PrinterProtocol();
    for (final raw in [
      0x20000000,
      '0x20000000',
      '001A3000000',
      '20000000',
      'malformed',
    ]) {
      expect(
        () => protocol.command(
          {'operation': 'control', 'action': 'light', 'enabled': true},
          {
            'print': <String, dynamic>{'fun': raw},
          },
        ),
        throwsStateError,
      );
    }
    expect(
      PrinterProtocol.requiresSignedCommands({'fun': '00183000000'}),
      isFalse,
    );
    expect(protocol.statusRequest()['pushing']['command'], 'pushall');
  });

  test(
    'LAN MQTT waits for broker acknowledgments and merges printer reports',
    () async {
      final peer = await _Peer.open(lan: true);
      final mqtt = BambuMqtt();
      addTearDown(peer.close);
      addTearDown(mqtt.close);

      final setup = mqtt.connect(
        socket: peer.client,
        serial: 'TESTPRINTER',
        password: 'fixture',
      );
      final connect = await peer.next(0x10);
      expect(connect.sublist(0, 10), [0, 4, 77, 81, 84, 84, 4, 0xc2, 0, 30]);
      expect(utf8.decode(connect, allowMalformed: true), contains('bblp'));
      expect(mqtt.connected, isFalse);
      await peer.fragment([0x20, 2, 0, 0], 1);

      final subscribe = await peer.next(0x82);
      expect(
        utf8.decode(subscribe.sublist(4, subscribe.length - 1)),
        'device/TESTPRINTER/report',
      );
      peer.write([0x90, 3, ...subscribe.take(2), 1]);
      final pushall = _publish(await peer.next(0x32));
      expect(pushall.topic, 'device/TESTPRINTER/request');
      expect(pushall.json['pushing']['command'], 'pushall');
      expect(mqtt.connected, isFalse);
      peer.ack(pushall.id);
      await setup;
      expect(mqtt.connected, isTrue);

      final first = _report('TESTPRINTER', {
        'print': {
          'command': 'push_status',
          'msg': 0,
          'gcode_state': 'IDLE',
          'ams': {
            'ams': [
              {
                'id': '0',
                'info': '03',
                'tray': [
                  {'id': '0', 'remain': 75, 'tray_type': 'PLA'},
                  {'id': '1', 'remain': 25, 'tray_type': 'PETG'},
                ],
              },
              {'id': '1', 'info': '01'},
            ],
          },
          'hms': [
            {'attr': 1, 'code': 2},
          ],
          'subtask_name': 'x' * 170,
        },
      });
      final changed = _report('TESTPRINTER', {
        'print': {
          'command': 'push_status',
          'msg': 1,
          'ams': {
            'ams': [
              {
                'id': 0,
                'tray': [
                  {'id': 0, 'remain': 74},
                ],
              },
            ],
          },
        },
      }, id: 21);
      await peer.fragment([...first, ...changed], 2);
      expect(await peer.next(0x40), [0, 21]);
      final units = mqtt.telemetry['print']['ams']['ams'] as List;
      expect(units, hasLength(2));
      expect(units[0]['tray'], hasLength(2));
      expect(units[0]['tray'][0]['tray_type'], 'PLA');
      expect(units[0]['tray'][0]['remain'], 74);
      expect(mqtt.telemetry['print']['gcode_state'], 'IDLE');

      expect(mqtt.telemetry['print']['hms'], [
        {'attr': 1, 'code': 2},
      ]);
      final versions = _report('TESTPRINTER', {
        'info': {
          'command': 'get_version',
          'result': 'success',
          'module': [
            {'name': 'ota', 'sw_ver': '00.00.00.01'},
          ],
        },
      }, id: 24);
      peer.write(versions);
      expect(await peer.next(0x40), [0, 24]);
      expect(mqtt.telemetry['info']['module'][0]['sw_ver'], '00.00.00.01');

      final request = mqtt.publish({
        'print': {'command': 'pause', 'param': '', 'sequence_id': '1'},
      });
      final pause = _publish(await peer.next(0x32));
      final reply = _report('TESTPRINTER', {
        'print': {'command': 'pause', 'sequence_id': '1', 'result': 'SUCCESS'},
      }, id: 22);
      final stray = _report('ANOTHER', {
        'print': {'gcode_state': 'RUNNING'},
      });
      peer.write([...stray, ...reply]);
      expect(await peer.next(0x40), [0, 22]);
      peer.ack(pause.id);
      await request;
      expect(mqtt.lastCommand?['result'], 'SUCCESS');
      expect(mqtt.telemetry['print']['gcode_state'], 'IDLE');

      peer.write(
        _report('TESTPRINTER', {
          'print': {
            'command': 'push_status',
            'msg': 0,
            'gcode_state': 'FINISH',
          },
        }, id: 23),
      );
      expect(await peer.next(0x40), [0, 23]);
      expect(mqtt.telemetry['print']['ams'], isNull);
      expect(mqtt.telemetry['print']['gcode_state'], 'FINISH');
      expect(mqtt.telemetry['print']['hms'], isNull);
      expect(mqtt.telemetry['info']['module'][0]['sw_ver'], '00.00.00.01');
      await mqtt.close();
      expect(await peer.next(0xe0), isEmpty);
    },
  );

  test(
    'LAN MQTT rejects missing serial numbers before sending credentials',
    () async {
      final peer = await _Peer.open();
      final mqtt = BambuMqtt();
      addTearDown(peer.close);
      addTearDown(mqtt.close);
      await expectLater(
        mqtt.connect(socket: peer.client, serial: '', password: 'fixture'),
        throwsStateError,
      );
      expect(mqtt.connected, isFalse);
    },
  );

  test('an oversized MQTT frame ends the connection with an error', () async {
    final peer = await _Peer.open();
    final mqtt = BambuMqtt();
    addTearDown(peer.close);
    addTearDown(mqtt.close);
    final setup = mqtt.connect(
      socket: peer.client,
      serial: 'TESTPRINTER',
      password: 'fixture',
    );
    final result = expectLater(setup, throwsStateError);
    await peer.next(0x10);
    peer.write([0x30, 0xff, 0xff, 0xff, 0xff]);
    await result;
    expect(mqtt.connected, isFalse);
    expect(mqtt.error, contains('invalid packet'));
  });

  test(
    'MQTT keepalive accepts PINGRESP and closes on the next missing reply',
    () async {
      final peer = await _Peer.open();
      final mqtt = BambuMqtt();
      addTearDown(peer.close);
      addTearDown(mqtt.close);
      await runZoned(
        () async {
          final setup = mqtt.connect(
            socket: peer.client,
            serial: 'TESTPRINTER',
            password: 'fixture',
          );
          await peer.next(0x10);
          peer.write([0x20, 2, 0, 0]);
          final sub = await peer.next(0x82);
          peer.write([0x90, 3, ...sub.take(2), 1]);
          peer.ack(_publish(await peer.next(0x32)).id);
          await setup;
          expect(await peer.next(0xc0), isEmpty);
          peer.write([0xd0, 0]);
          expect(await peer.next(0xc0), isEmpty);
          expect(mqtt.connected, isTrue);
          expect(
            await peer.frames.moveNext().timeout(const Duration(seconds: 2)),
            false,
          );
          expect(mqtt.connected, isFalse);
          expect(mqtt.error, contains('keepalive'));
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (_, parent, zone, duration, callback) =>
              parent.createPeriodicTimer(
                zone,
                duration == const Duration(seconds: 15)
                    ? const Duration(milliseconds: 100)
                    : duration,
                callback,
              ),
        ),
      );
    },
  );

  group('LAN command validation', () {
    final protocol = PrinterProtocol();
    final idle = <String, dynamic>{
      'fun2': '00000000000000000000000020',
      'gcode_state': 'IDLE',
      'ams': {
        'ams': [
          {
            'id': '0',
            'info': '03',
            'dry_time': 0,
            'humidity_raw': '40',
            'tray': [
              {'id': '0'},
            ],
          },
          {
            'id': '128',
            'info': '04',
            'dry_time': 0,
            'tray': [
              {'id': '0'},
            ],
          },
          {'id': '1', 'info': '01'},
        ],
      },
    };

    Map<String, dynamic> control(
      Map<String, Object?> values, [
      Map<String, dynamic>? status,
    ]) => protocol.command({'operation': 'control', ...values}, status ?? idle);

    test('validates ranges and only uses fixed G-code templates', () {
      expect(
        control({
          'action': 'temperature',
          'heater': 'bed',
          'value': 50,
        })['print']['param'],
        'M140 S50\n',
      );
      expect(
        control({'action': 'fan', 'index': 3, 'value': 50})['print']['param'],
        'M106 P3 S128\n',
      );
      for (final request in [
        {'action': 'temperature', 'heater': 'bed', 'value': 121},
        {'action': 'temperature', 'heater': 'bed', 'value': '50\nM999'},
        {'action': 'fan', 'index': 4, 'value': 50},
        {'action': 'calibration', 'option': 32},
        {'action': 'gcode', 'value': 'M999'},
      ]) {
        expect(() => control(request), throwsStateError);
      }
      expect(
        () => control({'action': 'calibration', 'option': 6}, {}),
        throwsStateError,
      );
      expect(
        () => control(
          {'action': 'calibration', 'option': 6, 'telemetry': idle},
          {'gcode_state': 'RUNNING'},
        ),
        throwsStateError,
      );
    });

    test('requires an on-device resume for laser and other non-print jobs', () {
      const job = {'gcode_state': 'PAUSE', 'job_attr': 0x20};
      expect(
        () => protocol.command({
          'operation': 'command',
          'command': 'resume',
        }, job),
        throwsStateError,
      );
      expect(
        () => control({'action': 'amsControl', 'value': 'resume'}, job),
        throwsStateError,
      );
      expect(
        protocol.command(
          {'operation': 'command', 'command': 'resume'},
          {...job, 'job_attr': 0x10},
        )['print']['command'],
        'resume',
      );
    });

    test('builds one fixed request each for status and firmware version', () {
      final status = protocol.statusRequest()['pushing'] as Map;
      expect(status['command'], 'pushall');
      expect(status['version'], 1);
      expect(status['push_target'], 1);
      final version = protocol.versionRequest()['info'] as Map;
      expect(version['command'], 'get_version');
      expect(version['sequence_id'], isNot(status['sequence_id']));
    });

    test('does not build a local job-start command', () {
      for (final request in [
        {'operation': 'print', 'remote': 'cube.gcode'},
        {'operation': 'build_print_command', 'remote': 'cube.gcode'},
        {'operation': 'command', 'command': 'start'},
      ]) {
        expect(() => protocol.command(request, idle), throwsStateError);
      }
    });

    test(
      'uses live dryer capability, temperature limits and blocked states',
      () {
        final dryers = protocol.dryers({'print': idle});
        expect(dryers.map((d) => d['maxTemp']), [65, 85, 65]);
        expect(dryers.map((d) => d['supported']), [true, true, false]);
        expect(dryers[0]['humidity'], 40);
        final start = {
          'action': 'amsDrying',
          'ams': 0,
          'enabled': true,
          'temperature': 55,
          'hours': 4,
          'filament': 'PLA',
        };
        final command = control(start)['print'];
        expect(command['mode'], 1);
        expect(command['duration'], 4);
        expect(command['zone_id'], 0);
        expect(command['rotate_tray'], false);
        expect(command['close_power_conflict'], false);
        final blocked = <String, dynamic>{
          ...idle,
          'ams': {
            'ams': [
              {
                'id': '0',
                'info': '03',
                'dry_sf_reason': [8],
              },
            ],
          },
        };
        expect(
          protocol.dryers(blocked).single['reason'],
          'Plug the AMS into its own power adapter.',
        );
        for (final language in ['de', 'fr', 'es']) {
          final reason = protocol.dryers(blocked).single['reason'] as String;
          expect(translate(language, reason), isNot(reason));
        }
        expect(() => control(start, blocked), throwsStateError);
        for (final bad in [
          {'temperature': 66},
          {'temperature': 55.5},
          {'hours': 0},
          {'hours': 73},
          {'filament': '\n'},
          {'ams': 1},
        ]) {
          expect(() => control({...start, ...bad}), throwsStateError);
        }
        final active = <String, dynamic>{
          ...idle,
          'gcode_state': 'RUNNING',
          'ams': {
            'ams': [
              {'id': '0', 'info': '23', 'dry_time': 120},
            ],
          },
        };
        expect(() => control(start, active), throwsStateError);
        final stop = control({...start, 'enabled': false}, active)['print'];
        expect(stop['mode'], 0);
        expect(stop['duration'], 0);
        expect(stop.containsKey('zone_id'), false);
        for (final report in [
          {'id': '0', 'info': '03', 'dry_sf_reason': 'invalid'},
          {
            'id': '0',
            'info': '03',
            'dry_sf_reason': [999],
          },
          {'id': '0', 'info': -1},
          {'id': '0', 'info': '04'},
        ]) {
          final telemetry = {
            ...idle,
            'ams': {
              'ams': [report],
            },
          };
          expect(protocol.dryers(telemetry).single['startable'], isFalse);
          expect(() => control(start, telemetry), throwsStateError);
        }
      },
    );
  });
}

typedef _Frame = ({int type, Uint8List body});

class _Peer {
  final PrinterSocket client;
  final SecureSocket socket;
  final StreamIterator<_Frame> frames;

  _Peer(this.client, this.socket) : frames = StreamIterator(_read(socket));

  static Future<_Peer> open({bool lan = false}) async {
    final cert = utf8.encode(testCertificate);
    final context = SecurityContext()
      ..useCertificateChainBytes(cert)
      ..usePrivateKeyBytes(utf8.encode(testKey));
    final listener = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    try {
      final incoming = listener.first;
      final library =
          Platform.environment['MOBILE_SLICER_FTP_TLS_TEST_LIBRARY'];
      if (lan && library != null) {
        final session = FtpTlsSession(
          host: InternetAddress.loopbackIPv4.address,
          serial: 'TESTPRINTER',
          roots: Uint8List.fromList(cert),
          port: listener.port,
          library: DynamicLibrary.open(library),
        );
        addTearDown(session.dispose);
        return _Peer(await session.connect(listener.port), await incoming);
      }
      final client = await SecureSocket.connect(
        InternetAddress.loopbackIPv4,
        listener.port,
        // The loopback peer uses a public test fixture with a test-only name.
        onBadCertificate: (certificate) =>
            certificate.pem.trim() == testCertificate.trim(),
      );
      return _Peer(PrinterSocket.secure(client), await incoming);
    } finally {
      await listener.close();
    }
  }

  void write(List<int> packet) => socket.add(packet);

  void ack(int id) => write([0x40, 2, id >> 8, id & 255]);

  Future<void> fragment(List<int> packet, int offset) async {
    write(packet.sublist(0, offset));
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    write(packet.sublist(offset));
  }

  Future<Uint8List> next(int type) async {
    expect(await frames.moveNext().timeout(const Duration(seconds: 2)), true);
    expect(frames.current.type, type);
    return frames.current.body;
  }

  Future<void> close() async {
    client.destroy();
    socket.destroy();
    await frames.cancel();
  }

  static Stream<_Frame> _read(SecureSocket socket) async* {
    final buffer = <int>[];
    await for (final bytes in socket) {
      buffer.addAll(bytes);
      while (buffer.length >= 2) {
        var length = 0, offset = 1, multiplier = 1;
        while (true) {
          if (offset >= buffer.length) break;
          final byte = buffer[offset++];
          length += (byte & 127) * multiplier;
          if (byte & 128 == 0) break;
          multiplier *= 128;
        }
        if (buffer[offset - 1] & 128 != 0 || offset + length > buffer.length) {
          break;
        }
        yield (
          type: buffer[0],
          body: Uint8List.fromList(buffer.sublist(offset, offset + length)),
        );
        buffer.removeRange(0, offset + length);
      }
    }
  }
}

({int id, String topic, Map<String, dynamic> json}) _publish(Uint8List body) {
  final length = (body[0] << 8) | body[1];
  final offset = 2 + length;
  return (
    id: (body[offset] << 8) | body[offset + 1],
    topic: utf8.decode(body.sublist(2, offset)),
    json:
        jsonDecode(utf8.decode(body.sublist(offset + 2)))
            as Map<String, dynamic>,
  );
}

List<int> _report(String serial, Map<String, dynamic> json, {int? id}) {
  final topic = utf8.encode('device/$serial/report');
  final body = [
    topic.length >> 8,
    topic.length & 255,
    ...topic,
    if (id != null) ...[id >> 8, id & 255],
    ...utf8.encode(jsonEncode(json)),
  ];
  final length = body.length;
  assert(length < 16384);
  final remaining = length < 128
      ? [length]
      : [128 | (length & 127), length >> 7];
  return [id == null ? 0x30 : 0x32, ...remaining, ...body];
}
