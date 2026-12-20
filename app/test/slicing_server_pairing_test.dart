import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/slicing_server_pairing_dialog.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/slicing_server_pairing.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/services/slicing_server_transport.dart';

final _id = 'b' * 64;
final _token = 'c' * 64;
const _version = 'OrcaSlicer 2.5.4 (test engine)';
const _channel = MethodChannel('plate_studio/mobile');

class _NetworkHttpOverrides extends HttpOverrides {
  SecurityContext? manualContext;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context ?? manualContext);
}

void _testTls(String description, Future<void> Function() check) => test(
  description,
  () => HttpOverrides.runWithHttpOverrides(check, _NetworkHttpOverrides()),
);

class _TlsFixture {
  const _TlsFixture(this.certificate, this.key);

  final List<int> certificate;
  final List<int> key;

  static Future<_TlsFixture> generate() async {
    // Generate temporary fixture material in memory.
    final result = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
      '-addext',
      'subjectAltName=DNS:localhost,IP:127.0.0.1',
      '-addext',
      'extendedKeyUsage=serverAuth',
      '-keyout',
      '/dev/stdout',
      '-out',
      '/dev/stdout',
    ]);
    expect(result.exitCode, 0, reason: 'Generate an OpenSSL test certificate.');
    final pem = result.stdout as String;
    final cert = RegExp(
      r'-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----',
    ).firstMatch(pem)![0]!;
    final key = RegExp(
      r'-----BEGIN (?:RSA )?PRIVATE KEY-----[\s\S]+?-----END (?:RSA )?PRIVATE KEY-----',
    ).firstMatch(pem)![0]!;
    return _TlsFixture(ascii.encode('$cert\n'), ascii.encode('$key\n'));
  }

  String get fingerprint => sha256
      .convert(
        base64Decode(
          ascii
              .decode(certificate)
              .replaceAll(RegExp(r'-----[^\n]+-----|\s'), ''),
        ),
      )
      .toString();

  Future<HttpServer> serve(Future<void> Function(HttpRequest) handler) async {
    final context = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(certificate)
      ..usePrivateKeyBytes(key);
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    addTearDown(() => server.close(force: true));
    server.listen(handler, onError: (Object _) {});
    return server;
  }

  DiscoveredSlicingServer advertisement(HttpServer server) =>
      DiscoveredSlicingServer(
        endpoints: [_origin(server.port)],
        identity: SlicingServerIdentity(
          name: 'Test computer',
          fingerprint: fingerprint,
        ),
      );
}

Uri _origin(int port) => Uri(
  scheme: 'https',
  host: InternetAddress.loopbackIPv4.address,
  port: port,
);

Future<void> _reply(HttpRequest request, int code, Object data) async {
  request.response.statusCode = code;
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode(data));
  await request.response.close();
}

Future<void> _expectPairingViaSecondEndpoint(_TlsFixture tls, Uri first) async {
  final requests = <(String, String, String?)>[];
  final server = await tls.serve((request) async {
    requests.add((
      request.method,
      request.uri.path,
      request.headers.value(HttpHeaders.authorizationHeader),
    ));
    await _reply(
      request,
      200,
      request.method == 'POST' ? {'id': _id} : {'token': _token},
    );
  });
  final advertisement = tls.advertisement(server);
  final pairing = SlicingServerPairing(
    DiscoveredSlicingServer(
      endpoints: [first, ...advertisement.endpoints],
      identity: advertisement.identity,
    ),
  );
  addTearDown(pairing.close);
  expect(
    await pairing.start(),
    SlicingServerPairing.verificationCode(tls.fingerprint, _id),
  );
  await expectLater(pairing.start(), throwsStateError);
  final config = await pairing.waitForApproval();
  expect(config.endpoint, advertisement.endpoints.single);
  expect(requests, [
    ('POST', '/v1/pair/start', null),
    ('GET', '/v1/pair/status', 'Bearer $_id'),
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('verification code uses unsigned big endian with leading zeros', () {
    expect(
      SlicingServerPairing.verificationCode('a' * 64, 'f'.padLeft(64, '0')),
      '038942',
    );
  });

  test('QR allows encoded names and requires a private IPv4 origin', () {
    final fp = 'a' * 64;
    final url =
        'mobileslicer://pair?host=192.168.10.11&port=8443&fp=$fp&name=Jos%C3%A9+%2B+PC';
    final parsed = SlicingServerPairing.parseQr(url);
    expect(parsed.identity.name, 'José + PC');
    expect(parsed.identity.fingerprint, fp);
    expect(parsed.endpoints.single.toString(), 'https://192.168.10.11:8443');
    for (final invalid in [
      url.replaceFirst('192.168.10.11', '198.51.100.1'),
      url.replaceFirst('192.168.10.11', 'printer.local'),
      url.replaceFirst('192.168.10.11', '192.168.010.11'),
      url.replaceFirst('8443', '0'),
      url.replaceFirst('8443', '65536'),
      url.replaceFirst(fp, fp.toUpperCase()),
      url.replaceFirst('pair?', 'name@pair?'),
      url.replaceFirst('pair?', 'pair/help?'),
      '$url&port=443',
      '$url&token=$_token',
      '$url#',
    ]) {
      expect(
        () => SlicingServerPairing.parseQr(invalid),
        throwsFormatException,
      );
    }
  });

  test(
    'Bonjour groups a pin and bounds the unique private addresses',
    () async {
      final pin = 'a' * 64;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        expect(call.method, 'slicingServerDiscover');
        return [
          {
            'name': 'Test computer',
            'hosts': ['192.168.10.1', '192.168.10.1', '198.51.100.1'],
            'port': 8443,
            'fingerprint': pin,
          },
          {
            'name': 'Test computer on another interface',
            'hosts': [
              '192.168.10.2',
              '192.168.10.3',
              '192.168.10.4',
              '192.168.10.5',
            ],
            'port': 8443,
            'fingerprint': pin,
          },
          {
            'name': 'Test computer',
            'hosts': ['192.168.10.1'],
            'port': 8443,
            'fingerprint': 'd' * 64,
          },
        ];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
      final servers = await DiscoveredSlicingServer.browse();
      expect(servers, hasLength(2));
      final grouped = servers.singleWhere(
        (server) => server.identity.fingerprint == pin,
      );
      expect(grouped.endpoints.map((endpoint) => endpoint.host), [
        '192.168.10.1',
        '192.168.10.2',
        '192.168.10.3',
        '192.168.10.4',
      ]);
    },
  );

  _testTls(
    'a stalled TLS handshake falls back before sending a POST',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      server.listen(accepted.add);
      addTearDown(() async {
        for (final socket in accepted) {
          socket.destroy();
        }
        await server.close();
      });
      await _expectPairingViaSecondEndpoint(
        await _TlsFixture.generate(),
        _origin(server.port),
      );
      expect(accepted, hasLength(1));
    },
  );

  _testTls(
    'a mismatched leaf receives no HTTP request or credential',
    () async {
      final wrong = await _TlsFixture.generate();
      final requests = <String>[];
      final server = await wrong.serve((request) async {
        requests.add(request.uri.path);
        await _reply(request, 200, {});
      });
      await _expectPairingViaSecondEndpoint(
        await _TlsFixture.generate(),
        _origin(server.port),
      );
      expect(requests, isEmpty);
    },
  );

  _testTls(
    'losing a response after POST never starts another request',
    () async {
      final tls = await _TlsFixture.generate();
      var started = 0;
      final first = await tls.serve((request) async {
        started++;
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
      });
      var alternateRequests = 0;
      final second = await tls.serve((request) async {
        alternateRequests++;
        await _reply(request, 200, {'id': _id});
      });
      final pairing = SlicingServerPairing(
        DiscoveredSlicingServer(
          endpoints: [_origin(first.port), _origin(second.port)],
          identity: tls.advertisement(first).identity,
        ),
      );
      addTearDown(pairing.close);
      await expectLater(pairing.start(), throwsA(isA<IOException>()));
      expect(started, 1);
      expect(alternateRequests, 0);
    },
  );

  _testTls(
    'cancelling while connecting skips the remaining addresses',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = Completer<Socket>();
      server.listen(accepted.complete);
      addTearDown(server.close);
      final tls = await _TlsFixture.generate();
      var alternateRequests = 0;
      final alternate = await tls.serve((request) async {
        alternateRequests++;
        await _reply(request, 200, {'id': _id});
      });
      final pairing = SlicingServerPairing(
        DiscoveredSlicingServer(
          endpoints: [_origin(server.port), _origin(alternate.port)],
          identity: tls.advertisement(alternate).identity,
        ),
      );
      addTearDown(pairing.close);
      final started = expectLater(
        pairing.start(),
        throwsA(isA<HttpException>()),
      );
      final socket = await accepted.future.timeout(const Duration(seconds: 5));
      addTearDown(socket.destroy);
      pairing.close();
      await started;
      expect(alternateRequests, 0);
    },
  );

  _testTls(
    'pairing and health use the pin and distinct authorization',
    () async {
      final tls = await _TlsFixture.generate();
      final requests = <(String, String, String?)>[];
      var pending = true;
      final server = await tls.serve((request) async {
        requests.add((
          request.method,
          request.uri.path,
          request.headers.value(HttpHeaders.authorizationHeader),
        ));
        switch (request.uri.path) {
          case '/v1/pair/start':
            expect(
              await request.fold(0, (total, bytes) => total + bytes.length),
              0,
            );
            await _reply(request, 200, {'id': _id});
          case '/v1/pair/status':
            if (pending) {
              pending = false;
              await _reply(request, 202, {'state': 'pending'});
            } else {
              await _reply(request, 200, {'token': _token});
            }
          case '/v1/health':
            await _reply(request, 200, {'protocol': 1, 'engine': _version});
          default:
            await _reply(request, 404, {});
        }
      });
      final advertisement = tls.advertisement(server);
      final endpoint = advertisement.endpoints.single;
      final pairing = SlicingServerPairing(advertisement);
      addTearDown(pairing.close);
      expect(
        await pairing.start(),
        SlicingServerPairing.verificationCode(tls.fingerprint, _id),
      );
      final config = await pairing.waitForApproval();
      expect(config.token, _token);
      expect(config.identity?.fingerprint, tls.fingerprint);
      expect(await RemoteEngine.probe(config), _version);
      expect(requests, [
        ('POST', '/v1/pair/start', null),
        ('GET', '/v1/pair/status', 'Bearer $_id'),
        ('GET', '/v1/pair/status', 'Bearer $_id'),
        ('GET', '/v1/health', 'Bearer $_token'),
      ]);

      // Manually configured HTTPS can use trusted roots. Adding a trusted root
      // must not change the result of a pinned request with a different digest.
      (HttpOverrides.current! as _NetworkHttpOverrides).manualContext =
          SecurityContext(withTrustedRoots: false)
            ..setTrustedCertificatesBytes(tls.certificate);
      final manual = SlicingServerConfig(
        endpoint: endpoint.replace(host: 'localhost'),
        token: _token,
      );
      expect(await RemoteEngine.probe(manual), _version);
      final wrongIdentity = SlicingServerIdentity(
        name: 'Other computer',
        fingerprint: '0' * 64,
      );
      final wrong = SlicingServerConfig(
        endpoint: endpoint,
        token: _token,
        identity: wrongIdentity,
      );
      await expectLater(
        RemoteEngine.probe(wrong),
        throwsA(isA<RemoteEngineError>()),
      );
      final wrongPairing = SlicingServerPairing(
        DiscoveredSlicingServer(endpoints: [endpoint], identity: wrongIdentity),
      );
      addTearDown(wrongPairing.close);
      await expectLater(wrongPairing.start(), throwsA(isA<TlsException>()));
      expect(requests, hasLength(5));
    },
  );

  _testTls(
    'rediscovery uses the approved pin and remembers the verified address',
    () async {
      final original = await _TlsFixture.generate();
      final replacement = await _TlsFixture.generate();
      final newOrigin = await original.serve(
        (request) => _reply(request, 200, {'found': true}),
      );
      final wrongRequests = <String>[];
      final staleOrigin = await replacement.serve((request) async {
        wrongRequests.add(request.uri.path);
        await _reply(request, 200, {'found': false});
      });
      final wrongAlternate = await replacement.serve((request) async {
        wrongRequests.add(request.uri.path);
        await _reply(request, 200, {'found': false});
      });
      final unrelated = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      var unrelatedConnections = 0;
      unrelated.listen((connection) {
        unrelatedConnections++;
        connection.destroy();
      });
      addTearDown(unrelated.close);
      final approved = original.advertisement(newOrigin);
      final config = SlicingServerConfig(
        endpoint: _origin(staleOrigin.port),
        token: _token,
        identity: approved.identity,
      );
      var searches = 0;
      final first = SlicingServerTransport(
        config,
        browse: () async {
          searches++;
          return [
            DiscoveredSlicingServer(
              endpoints: [_origin(unrelated.port)],
              identity: replacement.advertisement(staleOrigin).identity,
            ),
            DiscoveredSlicingServer(
              endpoints: [_origin(wrongAlternate.port), ...approved.endpoints],
              identity: approved.identity,
            ),
          ];
        },
      );
      addTearDown(first.close);
      final request = await first.open('GET', '/v1/health');
      expect(request.uri.port, newOrigin.port);
      await (await request.close()).drain<void>();
      expect(searches, 1);
      expect(unrelatedConnections, 0);
      expect(wrongRequests, isEmpty);

      final next = SlicingServerTransport(config);
      addTearDown(next.close);
      final cached = await next.open('GET', '/v1/health');
      expect(cached.uri.port, newOrigin.port);
      await (await cached.close()).drain<void>();
    },
  );

  testWidgets('pairing lists Bonjour computers and supports QR and cancellation', (
    tester,
  ) async {
    final fp = 'a' * 64;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      return switch (call.method) {
        'slicingServerDiscover' => [
          {
            'name': 'Nearby computer',
            'hosts': ['192.168.1.1', '192.168.1.2'],
            'port': 8443,
            'fingerprint': fp,
          },
          {
            'name': 'Same computer on another interface',
            'hosts': ['192.168.1.2', '192.168.1.3'],
            'port': 8443,
            'fingerprint': fp,
          },
          {
            'name': 'Invalid computer',
            'hosts': ['192.168.1.2'],
            'port': 8443,
            'fingerprint': 'bad',
          },
          {
            'name': 'Non-private computer',
            'hosts': ['198.51.100.40'],
            'port': 8443,
            'fingerprint': fp,
          },
        ],
        'slicingServerScan' =>
          'mobileslicer://pair?host=192.168.1.2&port=8443&fp=$fp&name=Scanned+computer',
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
    final settings = SlicingServerSettings();
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSlicingServerPairing(context, settings),
              child: const Text('Pair'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Pair'));
    await tester.pumpAndSettle();
    expect(find.text('Pair with a computer'), findsOneWidget);
    expect(
      find.text(
        'Open Mobile Slicer Helper on a computer connected to the same network as this iPad.',
      ),
      findsOneWidget,
    );
    expect(find.text('Nearby computer'), findsOneWidget);
    expect(find.text('Same computer on another interface'), findsNothing);
    expect(find.text('Invalid computer'), findsNothing);
    expect(find.text('Non-private computer'), findsNothing);
    await tester.tap(find.text('Scan pairing QR code'));
    await tester.pumpAndSettle();
    expect(find.text('Scanned computer'), findsOneWidget);
    expect(find.text('Nearby computer'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Pair with a computer'), findsNothing);
    expect(calls, ['slicingServerDiscover', 'slicingServerScan']);
    expect(settings.config, isNull);
  });
}
