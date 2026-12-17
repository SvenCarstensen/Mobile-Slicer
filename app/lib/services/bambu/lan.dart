import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../domain/printer_connection.dart';
import 'ftp_tls.dart';
import '../../store_client.dart';
import 'printer_trust.dart';
import 'ftps.dart';
import 'mqtt.dart';
import 'printer_protocol.dart';

/// LAN services are addressed by IP but authenticated against the serial.
/// https://github.com/Doridian/OpenBambuAPI/blob/main/tls.md
class PrinterEndpoint {
  PrinterEndpoint._(this.address, this.serial, this.roots);
  final InternetAddress address;
  final String serial;
  final Uint8List roots;
  final _sessions = <FtpTlsSession>{};
  bool _closed = false;
  static const timeout = Duration(seconds: 10);

  static Future<PrinterEndpoint> resolve(
    String host,
    String serial, {
    Uint8List? fixture,
  }) async {
    if (!RegExp(r'^[A-Za-z0-9]{6,40}$').hasMatch(serial)) {
      throw StateError('Enter the printer serial number.');
    }
    final ip = InternetAddress.tryParse(host);
    if (ip == null &&
        !RegExp(
          r'^[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*\.(?:local|home\.arpa)$',
          caseSensitive: false,
        ).hasMatch(host)) {
      throw StateError('Use a local printer address.');
    }
    final candidates = ip == null
        ? await InternetAddress.lookup(host).timeout(timeout)
        : [ip];
    if (candidates.isEmpty ||
        candidates.any(
          (a) =>
              !isLanHttpUri(
                Uri(scheme: 'http', host: a.address),
                requireIp: true,
              ) ||
              (fixture != null && !a.isLoopback),
        )) {
      throw StateError('Use a local printer address.');
    }
    final address = candidates.firstWhere(
      (a) => a.type == InternetAddressType.IPv4,
      orElse: () => candidates.first,
    );
    final pem = fixture ?? await _loadTrustAnchors();
    if (pem.isEmpty) throw StateError('Printer trust anchors are missing.');
    return PrinterEndpoint._(address, serial, pem);
  }

  static Future<Uint8List> _loadTrustAnchors() async {
    if (storeClient) return PrinterTrust.instance.load();
    final asset = await rootBundle.load('assets/trust/bambu-roots.pem');
    return asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
  }

  Future<PrinterSocket> open(int port) async {
    if (_closed) throw StateError('Connect to the printer first.');
    final session = FtpTlsSession(
      host: address.address,
      serial: serial,
      roots: roots,
      port: port,
    );
    _sessions.add(session);
    try {
      final socket = await session.connect(port, timeout: timeout);
      socket.done.whenComplete(() => _dispose(session)).ignore();
      return socket;
    } on HandshakeException {
      _dispose(session);
      throw StateError('Printer identity verification failed.');
    } catch (_) {
      _dispose(session);
      rethrow;
    }
  }

  void _dispose(FtpTlsSession session) {
    if (_sessions.remove(session)) session.dispose();
  }

  void close() {
    _closed = true;
    for (final session in _sessions.toList()) {
      _dispose(session);
    }
  }
}

/// One LAN connection per controller. An upload belongs to that connection.
class BambuLan {
  BambuLan() : _roots = null, _ftpPort = 990;
  BambuLan.loopback({
    required Uint8List trustedCertificates,
    required this._ftpPort,
  }) : _roots = trustedCertificates;
  final Uint8List? _roots;
  final int _ftpPort;
  final _protocol = PrinterProtocol();
  BambuMqtt? _broker;
  PrinterEndpoint? _endpoint;
  String? _password;
  BambuFtps? _transfer;
  Map<String, FtpsTimelapse> _timelapses = const {};
  int _revision = 0;
  bool _connecting = false;

  Future<PrinterSocket> openCameraSocket(int port) async {
    final endpoint = _endpoint;
    if (endpoint == null ||
        _broker?.connected != true ||
        (port != 322 && port != 6000)) {
      throw StateError('Connect to the printer first.');
    }
    final socket = await endpoint.open(port);
    if (_endpoint != endpoint || _broker?.connected != true) {
      socket.destroy();
      throw StateError('The printer connection changed. Review the job again.');
    }
    return socket;
  }

  Future<void> _disconnect() async {
    ++_revision;
    _connecting = false;
    _transfer?.cancel();
    final broker = _broker;
    final endpoint = _endpoint;
    _endpoint = null;
    _password = null;
    _broker = null;
    _timelapses = const {};
    try {
      await broker?.close();
    } finally {
      endpoint?.close();
    }
  }

  Future<void> _connect(Map<String, Object?> request) async {
    final closing = _disconnect();
    final revision = _revision;
    _connecting = true;
    await closing;
    final broker = BambuMqtt();
    PrinterEndpoint? endpoint;
    try {
      final host = request['host'] as String;
      final serial = request['serial'] as String;
      final code = request['code'] as String;
      if (!RegExp(r'^[!-~]{8}$').hasMatch(code)) {
        throw StateError('Enter the LAN access code.');
      }
      endpoint = await PrinterEndpoint.resolve(host, serial, fixture: _roots);
      if (revision != _revision) {
        throw StateError('Connect to the printer first.');
      }
      _endpoint = endpoint;
      final socket = await endpoint.open(8883);
      if (revision != _revision) {
        socket.destroy();
        throw StateError('Connect to the printer first.');
      }
      _broker = broker;
      await broker.connect(socket: socket, serial: serial, password: code);
      if (revision != _revision) {
        throw StateError('Connect to the printer first.');
      }
      _password = code;
    } catch (_) {
      if (_broker == broker) _broker = null;
      if (_endpoint == endpoint) _endpoint = null;
      try {
        await broker.close();
      } finally {
        endpoint?.close();
      }
      rethrow;
    } finally {
      if (revision == _revision) _connecting = false;
    }
  }

  Future<Map<String, dynamic>> _files(Map<String, Object?> request) async {
    final endpoint = _endpoint;
    final password = _password;
    final revision = _revision;
    if (endpoint == null || password == null || _broker?.connected != true) {
      throw StateError('Connect to the printer first.');
    }
    if (_transfer != null) {
      throw StateError('A printer transfer is already active.');
    }
    bool current() =>
        revision == _revision &&
        endpoint == _endpoint &&
        _broker?.connected == true;

    final operation = request['operation'];
    final listed = _timelapses[request['name']];
    if (operation == 'download_timelapse' && listed == null) {
      throw StateError('Refresh the printer timelapse list first.');
    }
    final session = FtpTlsSession(
      host: endpoint.address.address,
      serial: endpoint.serial,
      roots: endpoint.roots,
      port: _ftpPort,
    );
    try {
      final transfer = _transfer = BambuFtps(
        connect: (port) => session.connect(port == 990 ? _ftpPort : port),
        password: password,
      );
      if (operation == 'files') {
        final entries = await transfer.list();
        if (!current()) {
          throw StateError('Connect to the printer first.');
        }
        return {'files': entries};
      }
      if (operation == 'timelapses') {
        _timelapses = const {};
        final entries = await transfer.listTimelapses();
        if (!current()) {
          throw StateError('Connect to the printer first.');
        }
        _timelapses = {for (final entry in entries) entry.name: entry};
        return {
          'timelapses': [
            for (final entry in entries)
              {'name': entry.name, 'size': entry.size},
          ],
        };
      }
      if (operation == 'download_timelapse') {
        final file = await transfer.downloadTimelapse(
          listed!,
          getTemporaryDirectory,
        );
        if (!current()) {
          try {
            await file.parent.delete(recursive: true);
          } on FileSystemException {
            // The temporary directory may already have been reclaimed.
          }
          throw StateError('Connect to the printer first.');
        }
        return {'file': file};
      }
      final remote = await transfer.upload(
        request['path'] as String,
        request['name'] as String,
      );
      if (!current()) {
        throw StateError('Connect to the printer first.');
      }
      return {'remote': remote};
    } finally {
      _transfer = null;
      session.dispose();
    }
  }

  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    final broker = _broker;
    final telemetry = broker?.telemetry ?? const <String, dynamic>{};
    switch (request['operation']) {
      case 'version':
        return {'name': 'Mobile Slicer LAN', 'tlsVerification': true};
      case 'parse_discovery':
        return _discovery(request['packet'] as String);
      case 'build_control':
        return _protocol.command(
          {...request, 'operation': 'control'},
          request['telemetry'] as Map<String, dynamic>? ?? const {},
          preview: true,
        );
      case 'drying_state':
        return {
          'dryers': _protocol.dryers(
            request['telemetry'] as Map<String, dynamic>? ?? telemetry,
          ),
        };
      case 'connect':
        await _connect(request);
        return {};
      case 'poll':
        return {
          'connection': _connecting
              ? 'connecting'
              : broker?.connected == true
              ? 'connected'
              : 'disconnected',
          'telemetry': telemetry,
          'dryers': _protocol.dryers(telemetry),
          if (broker?.lastCommand != null) 'lastCommand': broker!.lastCommand,
          if (broker?.error != null) 'error': broker!.error,
        };
      case 'refresh_status':
        if (broker == null || !broker.connected) {
          throw StateError('Connect to the printer first.');
        }
        await broker.publish(_protocol.statusRequest());
        if (broker != _broker) {
          throw StateError(
            'The printer connection changed. Review the job again.',
          );
        }
        await broker.publish(_protocol.versionRequest());
        return {};
      case 'control':
      case 'command':
        if (broker == null || !broker.connected || _endpoint == null) {
          throw StateError('Connect to the printer first.');
        }
        await broker.publish(_protocol.command(request, telemetry));
        return {};
      case 'upload':
      case 'files':
      case 'timelapses':
      case 'download_timelapse':
        return _files(request);
      case 'cancel':
        _transfer?.cancel();
        return {};
      case 'disconnect':
        await _disconnect();
        return {};
      default:
        throw StateError('Unknown printer operation');
    }
  }
}

// Discovery records are display hints only. They never select a TLS identity.
Map<String, dynamic> _discovery(String data) {
  if (data.length > 8192) {
    throw StateError('The printer announcement is unreadable.');
  }
  final headers = <String, String>{};
  for (final line in const LineSplitter().convert(data).skip(1)) {
    final colon = line.indexOf(':');
    if (colon > 0) {
      headers[line.substring(0, colon).trim().toLowerCase()] = line
          .substring(colon + 1)
          .trim();
    }
  }
  final serial = headers['usn']?.replaceFirst(RegExp(r'^uuid:'), '');
  if (serial == null || !RegExp(r'^[A-Za-z0-9]{6,40}$').hasMatch(serial)) {
    throw StateError('The printer announcement is unreadable.');
  }
  return {
    'dev_id': serial,
    'dev_name': headers['devname.bambu.com'] ?? serial,
    'dev_model_name': headers['devmodel.bambu.com'],
    'dev_ip': headers['location'],
  };
}
