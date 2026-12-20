import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/services/print_host_client.dart';

import 'fixtures/u1_filaments.dart';

class _Req {
  final String method;
  final String path;
  final String query;
  final List<int> body;
  final String? autoStart;
  _Req(this.method, this.path, this.query, this.body, this.autoStart);
}

Future<HttpServer> _spawn(
  List<_Req> log,
  Map<String, Object?> Function(String method, String path, String query)
  routes,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((req) async {
    try {
      final body = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
      log.add(
        _Req(
          req.method,
          req.uri.path,
          req.uri.query,
          body,
          req.headers.value('Print-After-Upload'),
        ),
      );
      final route = routes(req.method, req.uri.path, req.uri.query);
      final status = route['status'] as int? ?? 200;
      final json = route['json'];
      req.response.statusCode = status;
      if (json != null) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(json));
      }
      await req.response.close();
    } catch (e) {
      fail('handler error: $e');
    }
  });
  return server;
}

Future<String> _gcodeFile() async {
  final dir = await Directory.systemTemp.createTemp('gcode');
  addTearDown(() => dir.delete(recursive: true));
  final f = File('${dir.path}/plate.gcode');
  await f.writeAsString('G28\nG1 X10\n');
  return f.path;
}

PrinterConnectionConfig _cfg(PrintHostType type, int port) =>
    PrinterConnectionConfig(
      hostType: type,
      host: 'http://127.0.0.1:$port/',
      approvedHttpOrigin: 'http://127.0.0.1:$port',
    );

const _duetStatus = {
  'status': 'P',
  'temps': {
    'bed': {'current': 55.5, 'active': 60.0},
    'current': [22.0, 210.0],
    'tools': {
      'active': [
        [215.0],
      ],
    },
  },
  'fractionPrinted': 42.0,
  'printDuration': 900,
  'currentLayer': 5,
  'params': {'speedFactor': 80.0},
  'timesLeft': {'file': 640},
};

void main() {
  const client = PrintHostClient();

  test(
    'Moonraker reads loaded U1 spools once in physical T0–T3 order',
    () async {
      final log = <_Req>[];
      final server = await _spawn(
        log,
        (_, _, _) => {'json': u1FilamentResponse()},
      );
      final config = _cfg(PrintHostType.moonraker, server.port);
      final read = await client.fetchU1Filaments(config);
      expect(read, [
        (toolhead: 0, material: 'PETG', colorHex: '#32A1B8'),
        (toolhead: 2, material: 'TPU', colorHex: '#2A20E9'),
        (toolhead: 3, material: 'PLA', colorHex: '#006F17'),
      ]);
      final request = log.single;
      expect(request.method, 'GET');
      expect(request.path, '/printer/objects/query');
      expect(
        request.query,
        'print_task_config=filament_type,filament_color_rgba,filament_exist',
      );
      expect(request.body, isEmpty);
    },
  );

  test(
    'Moonraker rejects incomplete U1 status and preserves unloaded heads',
    () async {
      final log = <_Req>[];
      var response = <String, Object?>{'status': 503};
      final server = await _spawn(log, (_, _, _) => response);
      final config = _cfg(PrintHostType.moonraker, server.port);
      expect(await client.fetchU1Filaments(config), isNull);

      for (final json in [
        {
          'result': {'eventtime': 5, 'status': {}},
        },
        u1FilamentResponse(materials: ['PETG', 'ABS', 'TPU']),
        u1FilamentResponse(colors: ['DEADBEEF', 'DF4251FF', 'bad', '006F17FF']),
        u1FilamentResponse(loaded: [true, false, null, true]),
      ]) {
        response = {'json': json};
        expect(await client.fetchU1Filaments(config), isNull);
      }

      response = {
        'json': u1FilamentResponse(
          materials: ['NONE', 'ABS', 'NONE', 'PLA'],
          loaded: [true, false, false, false],
        ),
      };
      expect(await client.fetchU1Filaments(config), isEmpty);
    },
  );

  test('U1 reads require Moonraker and an approved LAN destination', () async {
    final log = <_Req>[];
    final server = await _spawn(
      log,
      (_, _, _) => {'json': u1FilamentResponse()},
    );
    final config = _cfg(PrintHostType.moonraker, server.port);
    expect(
      await client.fetchU1Filaments(config.copyWith(approvedHttpOrigin: '')),
      isNull,
    );
    expect(
      await client.fetchU1Filaments(
        config.copyWith(hostType: PrintHostType.octoprint),
      ),
      isNull,
    );
    expect(
      await client.fetchU1Filaments(
        config.copyWith(host: 'https://public.invalid'),
      ),
      isNull,
    );
    expect(log, isEmpty);
  });

  test(
    'printer connection test reports redirects without forwarding a key',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      addTearDown(() => target.close(force: true));
      final keys = <String?>[];
      var redirectedRequests = 0;
      server.listen((request) async {
        keys.add(request.headers.value('X-Api-Key'));
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          'http://127.0.0.1:${target.port}/status',
        );
        await request.response.close();
      });
      target.listen((request) async {
        redirectedRequests++;
        await request.response.close();
      });
      final config = _cfg(
        PrintHostType.prusaConnect,
        server.port,
      ).copyWith(apiKey: 'fixture-key');
      final test = await testPrinterConnection(config);
      final status = await client.fetchStatus(config);
      expect(test.ok, false);
      expect(status.reachable, false);
      expect(keys, ['fixture-key', 'fixture-key']);
      expect(redirectedRequests, 0);
    },
  );

  test(
    'Digest mode authenticates with Digest on an approved local printer',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final authorizations = <String?>[];
      server.listen((request) async {
        final authorization = request.headers.value(
          HttpHeaders.authorizationHeader,
        );
        authorizations.add(authorization);
        if (authorization?.startsWith('Digest ') == true) {
          request.response.statusCode = HttpStatus.ok;
          request.response.write('{}');
        } else {
          request.response.statusCode = HttpStatus.unauthorized;
          request.response.headers.set(
            HttpHeaders.wwwAuthenticateHeader,
            'Digest realm="fixture", nonce="fixture-nonce", algorithm=MD5, qop="auth"',
          );
        }
        await request.response.close();
      });
      final config = _cfg(PrintHostType.prusaLink, server.port).copyWith(
        authType: PrintHostAuthType.httpDigest,
        username: 'fixture-user',
        password: 'fixture-password',
      );
      expect((await testPrinterConnection(config)).ok, true);
      expect(authorizations.first, isNull);
      expect(authorizations.last, startsWith('Digest '));
      expect(
        authorizations.where((header) => header?.startsWith('Basic ') == true),
        isEmpty,
      );
    },
  );

  test('Digest mode declines a Basic-only challenge', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final authorizations = <String?>[];
    server.listen((request) async {
      authorizations.add(
        request.headers.value(HttpHeaders.authorizationHeader),
      );
      request.response.statusCode = HttpStatus.unauthorized;
      request.response.headers.set(
        HttpHeaders.wwwAuthenticateHeader,
        'Basic realm="fixture"',
      );
      await request.response.close();
    });
    final config = _cfg(PrintHostType.prusaLink, server.port).copyWith(
      authType: PrintHostAuthType.httpDigest,
      username: 'fixture-user',
      password: 'fixture-password',
    );
    expect((await testPrinterConnection(config)).ok, false);
    expect(authorizations, [null]);
  });

  test(
    'oversized printer response is rejected and the next request works',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var oversized = true;
      final largeResponse = gzip.encode(List.filled(4 * 1024 * 1024 + 1, 0x20));
      server.listen((request) async {
        if (oversized) {
          request.response.headers.set(
            HttpHeaders.contentEncodingHeader,
            'gzip',
          );
          request.response.add(largeResponse);
        } else {
          request.response.write('{}');
        }
        await request.response.close();
      });
      final config = _cfg(PrintHostType.prusaConnect, server.port);
      final failure = await client.fetchStatus(config);
      expect(failure.reachable, false);
      expect(failure.statusDetail, contains('exceeds 4 MB'));
      oversized = false;
      expect((await client.fetchStatus(config)).reachable, true);
    },
  );

  for (final type in [
    PrintHostType.octoprint,
    PrintHostType.moonraker,
    PrintHostType.prusaLink,
  ]) {
    test(
      '${type.label} uploads preserve file bytes and opt in to starting the job',
      () async {
        final log = <_Req>[];
        final server = await _spawn(log, (_, _, _) => {'status': 201});
        final config = _cfg(type, server.port);
        final path = await _gcodeFile();
        for (final start in [false, true]) {
          final result = await client.uploadGcode(
            config,
            path,
            'plate #2',
            startPrint: start,
          );
          expect(result.ok, true, reason: result.message);
          final sent = log.last;
          final contents = utf8.decode(sent.body);
          if (type == PrintHostType.prusaLink) {
            expect(sent.method, 'PUT');
            expect(sent.path, '/api/v1/files/usb/plate_2.gcode');
            expect(sent.autoStart, start ? '?1' : null);
            expect(contents, await File(path).readAsString());
          } else {
            final octo = type == PrintHostType.octoprint;
            expect(sent.method, 'POST');
            expect(
              sent.path,
              octo ? '/api/files/local' : '/server/files/upload',
            );
            expect(contents, contains('filename="plate_2.gcode"'));
            expect(contents, contains(await File(path).readAsString()));
            expect(contents.contains('name="print"\r\n\r\ntrue'), start);
            if (octo && !start) {
              expect(contents, contains('name="print"\r\n\r\nfalse'));
            }
          }
        }
        expect(log, hasLength(2));
      },
    );

    test('${type.label} reports rejected uploads', () async {
      final log = <_Req>[];
      final server = await _spawn(log, (_, _, _) => {'status': 413});
      final result = await client.uploadGcode(
        _cfg(type, server.port),
        await _gcodeFile(),
        'cube.gcode',
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('413'));
      expect(log, hasLength(1));
    });
  }

  test(
    'Moonraker encodes file and script arguments and sends no empty command',
    () async {
      final log = <_Req>[];
      final server = await _spawn(
        log,
        (_, _, _) => {
          'json': {'result': 'ok'},
        },
      );
      final config = _cfg(PrintHostType.moonraker, server.port);
      for (final action in ['start_file', 'gcode', 'unknown']) {
        expect((await client.sendCommand(config, action)).ok, isFalse);
      }
      expect(log, isEmpty);
      for (final entry in {
        'pause': '/printer/print/pause',
        'cancel': '/printer/print/cancel',
        'resume': '/printer/print/resume',
        'home': '/printer/gcode/script',
        'emergency_stop': '/printer/emergency_stop',
        'firmware_restart': '/printer/firmware_restart',
        'host_restart': '/printer/restart',
      }.entries) {
        expect((await client.sendCommand(config, entry.key)).ok, isTrue);
        expect(log.last.method, 'POST');
        expect(log.last.path, entry.value);
      }
      await client.sendCommand(config, 'start_file', filename: 'a & b.gcode');
      expect(Uri.splitQueryString(log.last.query), {'filename': 'a & b.gcode'});
      await client.sendCommand(config, 'gcode', gcode: '  M117 A+B & C  ');
      expect(Uri.splitQueryString(log.last.query), {'script': 'M117 A+B & C'});
    },
  );

  test(
    'OctoPrint sends JSON job changes and validates arguments before POST',
    () async {
      final log = <_Req>[];
      final server = await _spawn(log, (_, _, _) => {'status': 204});
      final config = _cfg(PrintHostType.octoprint, server.port);
      for (final action in ['start_file', 'gcode', 'unknown']) {
        expect((await client.sendCommand(config, action)).ok, isFalse);
      }
      expect(log, isEmpty);
      for (final entry in {
        'pause': {'command': 'pause', 'action': 'pause'},
        'resume': {'command': 'pause', 'action': 'resume'},
        'cancel': {'command': 'cancel'},
      }.entries) {
        expect((await client.sendCommand(config, entry.key)).ok, isTrue);
        expect(log.last.method, 'POST');
        expect(log.last.path, '/api/job');
        expect(jsonDecode(utf8.decode(log.last.body)), entry.value);
      }
      await client.sendCommand(config, 'start_file', filename: 'job 1.gcode');
      expect(
        Uri.decodeComponent(log.last.path),
        '/api/files/local/job 1.gcode',
      );
      expect(jsonDecode(utf8.decode(log.last.body)), {
        'command': 'select',
        'print': true,
      });
      await client.sendCommand(config, 'home');
      expect(jsonDecode(utf8.decode(log.last.body)), {
        'command': 'home',
        'axes': ['x', 'y', 'z'],
      });
    },
  );

  test('no host yields Not configured snapshot', () async {
    final snap = await client.fetchStatus(
      PrinterConnectionConfig(hostType: PrintHostType.duet),
    );
    expect(snap.reachable, isFalse);
    expect(snap.statusLabel, 'Not configured');
  });

  test('duet status, command and upload against one host', () async {
    final log = <_Req>[];
    final server = await _spawn(
      log,
      (m, p, q) => switch ((p, m)) {
        ('/rr_status', _) => {'json': _duetStatus},
        ('/rr_gcode', _) => {
          'json': {'err': 0},
        },
        ('/rr_upload', _) => {
          'json': {'err': 0},
        },
        _ => {'status': 404},
      },
    );
    final cfg = _cfg(PrintHostType.duet, server.port);

    final snap = await client.fetchStatus(cfg);
    expect(snap.reachable, isTrue);
    expect(snap.statusLabel, 'Printing');
    expect(snap.nozzleTemp, 210.0);
    expect(snap.nozzleTarget, 215.0);
    expect(snap.bedTemp, 55.5);
    expect(snap.printState, 'printing');

    final pause = await client.sendCommand(cfg, 'pause');
    expect(pause.ok, isTrue);
    final gcodeReqs = log.where((r) => r.path == '/rr_gcode').toList();
    expect(gcodeReqs.first.query, contains('M25'));

    final bad = await client.sendCommand(cfg, 'start_file');
    expect(bad.ok, isFalse);
    expect(bad.message, contains('Unsupported Duet action'));

    final up = await client.uploadGcode(cfg, await _gcodeFile(), 'plate.gcode');
    expect(up.ok, isTrue);
    expect(log.last.path, '/rr_upload');
    expect(
      Uri.splitQueryString(log.last.query)['name'],
      '0:/gcodes/plate.gcode',
    );
    expect(utf8.decode(log.last.body), contains('G28'));
  });

  test('duet auth failure marks authFailed', () async {
    final log = <_Req>[];
    final server = await _spawn(log, (_, _, _) => {'status': 401});
    final snap = await client.fetchStatus(
      _cfg(PrintHostType.duet, server.port),
    );
    expect(snap.reachable, isFalse);
    expect(snap.authFailed, isTrue);
    expect(snap.statusLabel, 'Authentication failed');
  });

  test('duet upload with startPrint sends M32 afterwards', () async {
    final log = <_Req>[];
    final server = await _spawn(
      log,
      (_, _, _) => {
        'json': {'err': 0},
      },
    );
    final res = await client.uploadGcode(
      _cfg(PrintHostType.duet, server.port),
      await _gcodeFile(),
      'plate.gcode',
      startPrint: true,
    );
    expect(res.ok, isTrue);
    expect(log.length, 2);
    expect(log.last.path, '/rr_gcode');
    expect(log.last.query, contains('M32'));
  });

  test('prusaLink status parses version and job fixtures', () async {
    final log = <_Req>[];
    final server = await _spawn(log, (_, p, _) {
      if (p == '/api/version') {
        return {
          'json': {'api': '2.1.3', 'text': 'PrusaLink', 'hostname': 'mini'},
        };
      }
      if (p == '/api/v1/status') {
        return {
          'json': {
            'printer': {
              'state': 'PRINTING',
              'temp_nozzle': 214.5,
              'target_nozzle': 215.0,
              'temp_bed': 60.0,
              'target_bed': 60.0,
            },
            'job': {
              'id': 17,
              'progress': 33.3,
              'time_printing': 300,
              'time_remaining': 600,
            },
          },
        };
      }
      return {'status': 404};
    });
    final snap = await client.fetchStatus(
      _cfg(PrintHostType.prusaLink, server.port),
    );
    expect(snap.reachable, isTrue);
    expect(snap.statusLabel, 'PRINTING');
    expect(snap.nozzleTemp, 214.5);
    expect(snap.nozzleTarget, 215.0);
    expect(snap.jobId, '17');
    expect(snap.progressPercent, closeTo(33.3, 0.01));
    expect(snap.serverVersion, '2.1.3');
  });

  test('prusaLink malformed status degrades gracefully', () async {
    final log = <_Req>[];
    final server = await _spawn(
      log,
      (_, p, _) => p == '/api/version'
          ? {
              'json': {'api': '2.1.2'},
            }
          : {
              'json': {'printer': null, 'job': []},
            },
    );
    final snap = await client.fetchStatus(
      _cfg(PrintHostType.prusaLink, server.port),
    );
    expect(snap.reachable, isTrue);
    expect(snap.statusLabel, 'Online');
    expect(snap.nozzleTemp, isNull);
    expect(snap.jobId, isNull);
  });

  test(
    'prusaLink cancel issues DELETE; bad actions rejected before http',
    () async {
      final log = <_Req>[];
      final server = await _spawn(log, (_, _, _) => {'status': 204});
      final cfg = _cfg(PrintHostType.prusaLink, server.port);

      final cancel = await client.sendCommand(cfg, 'cancel', jobId: '17');
      expect(cancel.ok, isTrue);
      expect(log.single.method, 'DELETE');
      expect(log.single.path, '/api/v1/job/17');

      expect((await client.sendCommand(cfg, 'pause')).ok, isFalse); // no job id
      expect((await client.sendCommand(cfg, 'home', jobId: '17')).ok, isFalse);
      expect(log.length, 1);
    },
  );

  test(
    'prusaLink non-2xx command and missing-file upload fail cleanly',
    () async {
      final log = <_Req>[];
      final server = await _spawn(log, (_, _, _) => {'status': 409});
      final cfg = _cfg(PrintHostType.prusaLink, server.port);

      final res = await client.sendCommand(cfg, 'resume', jobId: '4');
      expect(res.ok, isFalse);
      expect(res.message, contains('409'));

      final up = await client.uploadGcode(
        cfg,
        '/missing/plate.gcode',
        'p.gcode',
      );
      expect(up.ok, isFalse);
      expect(up.message, contains('no longer available'));
      expect(log.length, 1);
    },
  );

  test(
    'unsupported host type rejects command and upload without http',
    () async {
      final log = <_Req>[];
      final server = await _spawn(log, (_, _, _) => {'status': 200});
      final cfg = _cfg(PrintHostType.simplyPrint, server.port);

      expect((await client.sendCommand(cfg, 'pause')).ok, isFalse);
      expect(
        (await client.uploadGcode(cfg, await _gcodeFile(), 'p.gcode')).ok,
        isFalse,
      );
      expect(log, isEmpty);
    },
  );
}
