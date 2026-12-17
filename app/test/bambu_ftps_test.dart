import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/services/bambu/ftp_tls.dart';
import 'package:plate_studio/services/bambu/ftps.dart';
import 'package:plate_studio/services/bambu/lan.dart';

import '../integration_test/network_fixture.dart';

const _loopbackCode = 'ftps-fixture';
const _directoryEntries =
    'type=cdir; .\r\n'
    'type=dir;Size=4096; Print projects\r\n'
    'TYPE=file;size=1802; benchy with spaces.gcode.3mf\r\n'
    'type=file;size=23; ../escape.3mf\r\n'
    'type=OS.unix=slink;size=23; symlink\r\n'
    'type=file;size=12; Kühlgriff.3mf\r\n';
const _unixEntries =
    'total 16\r\n'
    'drwxr-xr-x    2 ftp ftp 4096 May 06 09:00 Projects\r\n'
    '-rw-r--r--    1 ftp ftp 7027 May 06 10:11 Part with spaces.3mf\r\n'
    'lrwxrwxrwx    1 ftp ftp 1 May 06 10:11 symlink -> other\r\n';
const _videoName = 'Kühl Benchy.mp4';
const _videoBytes = [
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
];
const _videoTime = '20261215084015';
const _videoListing =
    '/timelapse/$_videoName\r\n'
    '$_videoName\r\n'
    'Clip.AVI\r\n'
    '/timelapse/thumbnail/other.mp4\r\n'
    '../escape.mp4\r\n'
    '/backup/private.avi\r\n'
    'other\\file.mp4\r\n'
    'invalid\u0000name.mp4\r\n'
    'note.txt\r\n'
    'thumbnail\r\n';

void main() {
  test('Lists files over the protected passive connection', () async {
    final server = await _FtpsServer.start();
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);

    expect(await client.list(), [
      {'name': 'Print projects', 'directory': true, 'size': 4096},
      {
        'name': 'benchy with spaces.gcode.3mf',
        'directory': false,
        'size': 1802,
      },
      {'name': 'Kühlgriff.3mf', 'directory': false, 'size': 12},
    ]);
    expect(server.commands, [
      'USER bblp',
      'PASS $_loopbackCode',
      'PBSZ 0',
      'PROT P',
      'TYPE I',
      'PASV',
      'MLSD /',
    ]);
  });

  test('Falls back to Unix LIST when MLSD is unsupported', () async {
    final server = await _FtpsServer.start(machineListing: false);
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);

    expect(await client.list(), [
      {'name': 'Projects', 'directory': true, 'size': 4096},
      {'name': 'Part with spaces.3mf', 'directory': false, 'size': 7027},
    ]);
    expect(server.commands.sublist(5), ['PASV', 'MLSD /', 'PASV', 'LIST /']);
  });

  test('Lists only immediate timelapse video names and metadata', () async {
    final server = await _FtpsServer.start();
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);

    expect(
      (await client.listTimelapses()).map(
        (entry) =>
            (name: entry.name, size: entry.size, modified: entry.modified),
      ),
      [
        (name: _videoName, size: _videoBytes.length, modified: _videoTime),
        (name: 'Clip.AVI', size: _videoBytes.length, modified: _videoTime),
      ],
    );
    expect(server.commands.skip(5), [
      'PASV',
      'NLST /timelapse/',
      'SIZE /timelapse/$_videoName',
      'MDTM /timelapse/$_videoName',
      'SIZE /timelapse/Clip.AVI',
      'MDTM /timelapse/Clip.AVI',
    ]);
  });

  test(
    'Streams a listed video and checks metadata after a successful RETR',
    () async {
      final server = await _FtpsServer.start();
      addTearDown(server.close);
      final client = BambuFtps(
        connect: server.connect,
        password: _loopbackCode,
      );
      final root = await _temporaryVideoRoot();

      final entry = (await client.listTimelapses()).first;
      final listingEnd = server.commands.length;
      final file = await client.downloadTimelapse(entry, () async => root);
      expect(await file.readAsBytes(), _videoBytes);
      expect(file.parent.parent.path, root.path);
      expect(file.uri.pathSegments.last, _videoName);
      expect(server.commands.sublist(listingEnd + 5), [
        'SIZE /timelapse/$_videoName',
        'MDTM /timelapse/$_videoName',
        'PASV',
        'RETR /timelapse/$_videoName',
        'SIZE /timelapse/$_videoName',
        'MDTM /timelapse/$_videoName',
      ]);
    },
  );

  for (final (label, size, changed, reply) in [
    ('truncated data', _videoBytes.length + 1, false, '226 Transfer complete.'),
    (
      'more bytes than listed',
      _videoBytes.length - 1,
      false,
      '226 Transfer complete.',
    ),
    ('changed metadata', _videoBytes.length, true, '226 Transfer complete.'),
    ('failed completion', _videoBytes.length, false, '426 Failed.'),
  ]) {
    test('Deletes a local timelapse after $label', () async {
      final server = await _FtpsServer.start(
        advertisedVideoSize: size,
        changedVideoTime: changed,
        videoReply: reply,
      );
      addTearDown(server.close);
      final client = BambuFtps(
        connect: server.connect,
        password: _loopbackCode,
      );
      final root = await _temporaryVideoRoot();
      final entry = (await client.listTimelapses()).first;
      await expectLater(
        client.downloadTimelapse(entry, () async => root),
        throwsA(
          predicate(
            (Object error) => error.toString().contains(
              reply.startsWith('426') ? 'FTP 426' : 'timelapse changed',
            ),
          ),
        ),
      );
      expect(await root.list().isEmpty, isTrue);
    });
  }

  test(
    'Rejects an oversized listed timelapse before starting a transfer',
    () async {
      final server = await _FtpsServer.start(
        advertisedVideoSize: 512 * 1024 * 1024 + 1,
      );
      addTearDown(server.close);
      final client = BambuFtps(
        connect: server.connect,
        password: _loopbackCode,
      );
      final entry = (await client.listTimelapses()).first;
      final listingEnd = server.commands.length;
      await expectLater(
        client.downloadTimelapse(
          entry,
          () async => fail('No local directory for an oversized file'),
        ),
        throwsA(predicate((Object e) => e.toString().contains('512 MB'))),
      );
      expect(server.commands.length, listingEnd);
    },
  );

  test('Cancelling a timelapse transfer removes its temporary file', () async {
    final finalReply = Completer<void>();
    final server = await _FtpsServer.start(confirmVideo: finalReply.future);
    addTearDown(server.close);
    addTearDown(() => finalReply.complete());
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);
    final root = await _temporaryVideoRoot();
    final entry = (await client.listTimelapses()).first;
    final download = client.downloadTimelapse(entry, () async => root);
    final expected = expectLater(
      download,
      throwsA(
        predicate((Object error) => error.toString().contains('cancelled')),
      ),
    );
    await server.videoSent.future;
    client.cancel();
    await expected;
    expect(await root.list().isEmpty, isTrue);
  });

  test(
    'Controller drops a pending timelapse when the printer disconnects',
    () async {
      final controller = _TimelapseController();
      addTearDown(controller.dispose);
      await controller.connect(
        host: '192.0.2.1',
        serial: 'TESTPRINTER',
        code: 'fixturecode',
        printer: 'Test printer',
      );
      expect(await controller.downloadTimelapse(_videoName), isNull);
      await controller.loadTimelapses();
      expect(controller.timelapses, [
        {'name': _videoName, 'size': _videoBytes.length},
      ]);

      final root = await _temporaryVideoRoot();
      final file = await File(
        '${root.path}/$_videoName',
      ).writeAsBytes(_videoBytes);
      final download = controller.downloadTimelapse(_videoName);
      await controller.api.downloading.future;
      await controller.suspend();
      controller.api.download.complete(file);
      expect(await download, isNull);
      expect(controller.timelapses, isEmpty);
      expect(await file.exists(), isFalse);
    },
  );

  test('Streams the complete job and waits for the transfer result', () async {
    final confirmation = Completer<void>();
    final server = await _FtpsServer.start(
      confirmTransfer: confirmation.future,
    );
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);
    final job = await _localJob();
    addTearDown(() => job.parent.delete(recursive: true));

    var finished = false;
    final result = client
        .upload(job.path, '../../part\r\nDELE /other.gcode.3mf')
        .whenComplete(() => finished = true);
    result.ignore();
    final bytes = await server.uploaded.future;
    expect(bytes, await job.readAsBytes());
    expect(finished, isFalse);
    confirmation.complete();

    final name = await result;
    expect(name, matches(r'^[a-zA-Z0-9_-]+-[0-9a-f]{32}\.gcode$'));
    expect(server.commands.last, 'STOR /$name');
  });

  test('Rejects a 3MF filename before contacting the printer', () async {
    final client = BambuFtps(
      connect: (_) async => fail('An archive filename must not open a socket'),
      password: _loopbackCode,
    );
    await expectLater(
      client.upload('job.gcode.3mf', 'Test file'),
      throwsA(
        predicate((Object error) => error.toString().contains('plain .gcode')),
      ),
    );
  });

  for (final (label, bytes) in [
    ('renamed ZIP', [0x50, 0x4b, 0x03, 0x04, 0x00]),
    ('invalid UTF-8', [...ascii.encode('G90\n'), 0xff]),
  ]) {
    test('Rejects $label before making a passive transfer', () async {
      final server = await _FtpsServer.start();
      addTearDown(server.close);
      final client = BambuFtps(
        connect: server.connect,
        password: _loopbackCode,
      );
      final job = await _localJob();
      addTearDown(() => job.parent.delete(recursive: true));
      await job.writeAsBytes(bytes);
      await expectLater(
        client.upload(job.path, 'Test file'),
        throwsA(
          predicate(
            (Object error) => error.toString().contains('plain .gcode'),
          ),
        ),
      );
      expect(server.commands.last, 'TYPE I');
      expect(server.uploaded.isCompleted, isFalse);
    });
  }

  test('Reports a printer transfer failure after sending the bytes', () async {
    final server = await _FtpsServer.start(transferReply: '426 Failed.');
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);
    final job = await _localJob();
    addTearDown(() => job.parent.delete(recursive: true));

    await expectLater(
      client.upload(job.path, 'job'),
      throwsA(
        predicate((Object error) => error.toString().contains('FTP 426')),
      ),
    );
  });

  test('Rejects an invalid access code before opening a socket', () async {
    final client = BambuFtps(
      connect: (_) async => throw StateError('Unexpected connection'),
      password: 'bad\r\nPROT C',
    );

    await expectLater(
      client.list(),
      throwsA(
        predicate((Object error) => error.toString().contains('invalid')),
      ),
    );
  });

  test('Refuses a privileged passive port advertised by the printer', () async {
    final server = await _FtpsServer.start(invalidPassive: true);
    addTearDown(server.close);
    final client = BambuFtps(connect: server.connect, password: _loopbackCode);

    await expectLater(
      client.list(),
      throwsA(
        predicate((Object error) => error.toString().contains('data port')),
      ),
    );
    expect(server.commands.last, 'PASV');
    expect(server.ports, [990]);
  });

  test('Cancels a pending connection and disposes a late socket', () async {
    final pending = Completer<FtpConnection>();
    final connection = _DestroyableConnection();
    final connecting = Completer<void>();
    final client = BambuFtps(
      connect: (_) {
        connecting.complete();
        return pending.future;
      },
      password: _loopbackCode,
    );

    final result = client.list();
    final assertion = expectLater(
      result,
      throwsA(
        predicate((Object error) => error.toString().contains('cancelled')),
      ),
    );
    await connecting.future;
    client.cancel();
    await assertion;
    pending.complete(connection);
    await connection.destroyed.future;
  });

  final libraryPath =
      Platform.environment['MOBILE_SLICER_FTP_TLS_TEST_LIBRARY'];
  final nativeSkip = libraryPath == null
      ? 'Set MOBILE_SLICER_FTP_TLS_TEST_LIBRARY to the built shim.'
      : false;

  for (final (version, mode) in [('TLSv1_2', 'list'), ('TLSv1_3', 'upload')]) {
    test('Resumes $version on a passive $mode connection', () async {
      final server = await _NativeFtpsServer.start(version, mode);
      addTearDown(server.close);
      final transport = FtpTlsSession(
        host: InternetAddress.loopbackIPv4.address,
        serial: 'TESTPRINTER',
        port: server.port,
        roots: Uint8List.fromList(ascii.encode(testCertificate)),
        library: DynamicLibrary.open(libraryPath!),
      );
      addTearDown(transport.dispose);
      final resumed = <bool>[];
      final client = BambuFtps(
        connect: (port) async {
          final socket = await transport.connect(
            port == 990 ? server.port : port,
          );
          resumed.add(socket.resumed);
          return socket;
        },
        password: _loopbackCode,
      );

      if (mode == 'list') {
        expect(await client.list(), [
          {'name': 'part.3mf', 'directory': false, 'size': 1802},
        ]);
      } else {
        final job = await _localJob();
        addTearDown(() => job.parent.delete(recursive: true));
        expect(await client.upload(job.path, 'Print job'), endsWith('.gcode'));
        expect(await server.destination.readAsBytes(), await job.readAsBytes());
      }
      expect(await server.process.exitCode, 0, reason: await server.errors);
      expect(resumed, [false, true]);
    }, skip: nativeSkip);
  }

  test(
    'Resumes TLS for listing and downloading through the synthetic printer',
    () async {
      final peer = await Process.start('python3', [
        'integration_test/ftps_peer.py',
        '--control-port',
        '0',
        '--data-port',
        '0',
      ]);
      addTearDown(() async {
        peer.kill();
        await peer.exitCode;
      });
      peer.stderr.drain<void>().ignore();
      final address = await utf8.decoder
          .bind(peer.stdout)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      final port = int.parse(address.split(':').last);
      final transport = FtpTlsSession(
        host: InternetAddress.loopbackIPv4.address,
        serial: 'TESTPRINTER',
        port: port,
        roots: Uint8List.fromList(ascii.encode(testCertificate)),
        library: DynamicLibrary.open(libraryPath!),
      );
      addTearDown(transport.dispose);
      final resumed = <bool>[];
      final client = BambuFtps(
        connect: (target) async {
          final socket = await transport.connect(target == 990 ? port : target);
          resumed.add(socket.resumed);
          return socket;
        },
        password: '12345678',
      );

      final entries = await client.listTimelapses();
      expect(entries.single.name, 'Test timelapse.mp4');
      final root = await _temporaryVideoRoot();
      final video = await client.downloadTimelapse(
        entries.single,
        () async => root,
      );
      expect(await video.readAsBytes(), _videoBytes);
      expect(resumed, [false, true, false, true]);
    },
    skip: nativeSkip,
  );

  test(
    'Rejects certificates with the wrong printer identity or root',
    () async {
      final server = await _FtpsServer.start();
      addTearDown(server.close);
      final wrongIdentity = server.nativeTransport(
        libraryPath!,
        serial: 'OTHERPRINTER',
      );
      addTearDown(wrongIdentity.dispose);
      final wrongRoot = server.nativeTransport(
        libraryPath,
        pem: otherPrinterCertificate,
      );
      addTearDown(wrongRoot.dispose);

      await expectLater(
        wrongIdentity.connect(server.port),
        throwsA(isA<HandshakeException>()),
      );
      await expectLater(
        wrongRoot.connect(server.port),
        throwsA(isA<HandshakeException>()),
      );
      expect(server.commands, isEmpty);
    },
    skip: nativeSkip,
  );
}

Future<File> _localJob() async {
  final dir = await Directory.systemTemp.createTemp('mobile-slicer-ftps-');
  final file = File('${dir.path}/job.gcode');
  await file.writeAsString('G90\n${'G1 X1 Y2 ; Test path\n' * 15000}');
  return file;
}

Future<Directory> _temporaryVideoRoot() async {
  final directory = await Directory.systemTemp.createTemp('timelapse-fixture-');
  addTearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });
  return directory;
}

class _TimelapseController extends PrinterController {
  final _api = _TimelapseLan();

  @override
  _TimelapseLan get api => _api;
}

class _TimelapseLan extends BambuLan {
  final downloading = Completer<void>();
  final download = Completer<File>();

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    switch (request['operation']) {
      case 'connect':
      case 'cancel':
      case 'disconnect':
        return {};
      case 'poll':
        return {'connection': 'connected'};
      case 'timelapses':
        return {
          'timelapses': [
            {'name': _videoName, 'size': _videoBytes.length},
          ],
        };
      case 'download_timelapse':
        downloading.complete();
        return {'file': await download.future};
      default:
        fail('Unexpected printer operation ${request['operation']}');
    }
  }
}

class _DestroyableConnection implements FtpConnection {
  final destroyed = Completer<void>();

  @override
  Stream<List<int>> get input => const Stream.empty();

  @override
  Future<void> write(List<int> bytes) async {}

  @override
  Future<void> close() async {}

  @override
  void destroy() => destroyed.complete();
}

class _SecureConnection implements FtpConnection {
  _SecureConnection(this.socket) {
    socket.done.ignore();
  }

  final SecureSocket socket;

  @override
  Stream<List<int>> get input => socket;

  @override
  Future<void> write(List<int> bytes) async {
    socket.add(bytes);
    await socket.flush();
  }

  @override
  Future<void> close() async {
    await socket.close();
  }

  @override
  void destroy() => socket.destroy();
}

class _FtpsServer {
  _FtpsServer(
    this.server,
    this.context, {
    required this.machineListing,
    required this.confirmTransfer,
    required this.transferReply,
    required this.invalidPassive,
    required this.advertisedVideoSize,
    required this.changedVideoTime,
    required this.videoReply,
    required this.confirmVideo,
  });

  final ServerSocket server;
  final SecurityContext context;
  final bool machineListing;
  final Future<void>? confirmTransfer;
  final String transferReply;
  final bool invalidPassive;
  final int advertisedVideoSize;
  final bool changedVideoTime;
  final String videoReply;
  final Future<void>? confirmVideo;
  final videoSent = Completer<void>();
  final uploaded = Completer<List<int>>();
  final commands = <String>[];
  final ports = <int>[];
  final _listeners = <ServerSocket>[];
  final _sockets = <Socket>{};

  int get port => server.port;

  static Future<_FtpsServer> start({
    bool machineListing = true,
    Future<void>? confirmTransfer,
    String transferReply = '226 Transfer complete.',
    bool invalidPassive = false,
    int? advertisedVideoSize,
    bool changedVideoTime = false,
    String videoReply = '226 Transfer complete.',
    Future<void>? confirmVideo,
  }) async {
    final address = InternetAddress.loopbackIPv4;
    final server = await ServerSocket.bind(address, 0);
    final context = SecurityContext()
      ..useCertificateChainBytes(ascii.encode(testCertificate))
      ..usePrivateKeyBytes(ascii.encode(testKey));
    final fixture = _FtpsServer(
      server,
      context,
      machineListing: machineListing,
      confirmTransfer: confirmTransfer,
      transferReply: transferReply,
      invalidPassive: invalidPassive,
      advertisedVideoSize: advertisedVideoSize ?? _videoBytes.length,
      changedVideoTime: changedVideoTime,
      videoReply: videoReply,
      confirmVideo: confirmVideo,
    );
    server.listen((raw) => fixture._control(raw).ignore());
    return fixture;
  }

  FtpTlsSession nativeTransport(
    String library, {
    String serial = 'TESTPRINTER',
    String pem = testCertificate,
  }) => FtpTlsSession(
    host: InternetAddress.loopbackIPv4.address,
    serial: serial,
    port: port,
    roots: Uint8List.fromList(ascii.encode(pem)),
    library: DynamicLibrary.open(library),
  );

  Future<FtpConnection> connect(int target) async {
    ports.add(target);
    final socket = await SecureSocket.connect(
      InternetAddress.loopbackIPv4,
      target == 990 ? port : target,
      context: SecurityContext(),
      onBadCertificate: (certificate) =>
          certificate.pem.trim() == testCertificate.trim(),
    );
    return _SecureConnection(socket);
  }

  Future<void> _control(Socket raw) async {
    _sockets.add(raw);
    final control = await SecureSocket.secureServer(raw, context);
    _sockets.add(control);
    control.done.ignore();
    control.write('220-TLS ready\r\nTest printer\r\n220 Ready.\r\n');
    Future<Socket>? data;
    await for (final line
        in control
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      commands.add(line);
      final verb = line.split(' ').first;
      switch (verb) {
        case 'USER':
          control.write('331 Send password.\r\n');
        case 'PASS':
          control.write('230 Logged in.\r\n');
        case 'PBSZ':
        case 'PROT':
        case 'TYPE':
          control.write('200 OK.\r\n');
        case 'PASV':
          if (invalidPassive) {
            control.write('227 Entering Passive Mode (127,0,0,1,0,22).\r\n');
            break;
          }
          final listener = await ServerSocket.bind(
            InternetAddress.loopbackIPv4,
            0,
          );
          _listeners.add(listener);
          data = listener.first.then((socket) {
            _sockets.add(socket);
            return socket;
          });
          data.ignore();
          control.write(
            '227 Entering Passive Mode '
            '(192,0,2,1,${listener.port ~/ 256},${listener.port % 256}).\r\n',
          );
        case 'MLSD' when !machineListing:
          control.write('502 Unsupported.\r\n');
        case 'SIZE':
          control.write('213 $advertisedVideoSize\r\n');
        case 'MDTM':
          final timestamp = changedVideoTime && videoSent.isCompleted
              ? '20261215084016'
              : _videoTime;
          control.write('213 $timestamp\r\n');
        case 'MLSD':
        case 'LIST':
        case 'STOR':
        case 'NLST':
        case 'RETR':
          final rawData = await data!;
          control.write('150 Opening data connection.\r\n');
          await control.flush();
          final socket = await SecureSocket.secureServer(rawData, context);
          _sockets.add(socket);
          socket.done.ignore();
          if (verb == 'STOR') {
            final bytes = await socket.fold(
              <int>[],
              (bytes, chunk) => bytes..addAll(chunk),
            );
            uploaded.complete(bytes);
          } else {
            socket.add(switch (verb) {
              'MLSD' => utf8.encode(_directoryEntries),
              'NLST' => utf8.encode(_videoListing),
              'RETR' => _videoBytes,
              _ => utf8.encode(_unixEntries),
            });
          }
          await socket.close();
          if (verb == 'RETR') {
            videoSent.complete();
            await confirmVideo;
            control.write('$videoReply\r\n');
            break;
          }
          await confirmTransfer;
          control.write('$transferReply\r\n');
        default:
          control.write('500 Invalid command.\r\n');
      }
      await control.flush();
    }
  }

  Future<void> close() async {
    for (final socket in _sockets) {
      socket.destroy();
    }
    await Future.wait([
      server.close(),
      for (final listener in _listeners) listener.close(),
    ]);
  }
}

class _NativeFtpsServer {
  _NativeFtpsServer(this.directory, this.process, this.port, this.errors);

  final Directory directory;
  final Process process;
  final int port;
  final Future<String> errors;

  File get destination => File('${directory.path}/uploaded.3mf');

  static Future<_NativeFtpsServer> start(String version, String mode) async {
    final directory = await Directory.systemTemp.createTemp(
      'mobile-slicer-tls-',
    );
    final cert = await File(
      '${directory.path}/cert.pem',
    ).writeAsString(testCertificate);
    final key = await File('${directory.path}/key.pem').writeAsString(testKey);
    final process = await Process.start('python3', [
      'test/fixtures/ftps_server.py',
      cert.path,
      key.path,
      version,
      mode,
      '${directory.path}/uploaded.3mf',
    ]);
    final errors = utf8.decoder.bind(process.stderr).join();
    try {
      final line = await process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first
          .timeout(const Duration(seconds: 5));
      return _NativeFtpsServer(directory, process, int.parse(line), errors);
    } catch (_) {
      process.kill();
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> close() async {
    process.kill();
    await process.exitCode;
    await directory.delete(recursive: true);
  }
}
