import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'slicing_server_settings.dart';
import 'slicing_server_transport.dart';

class SlicingServerPairingError implements Exception {
  const SlicingServerPairingError(this.message);

  final String message;
}

class SlicingServerPairing {
  SlicingServerPairing(this.server);

  static const _channel = MethodChannel('plate_studio/mobile');
  static const _invalid = SlicingServerPairingError(
    'The slicing server returned an invalid pairing response.',
  );
  static const _expired = SlicingServerPairingError(
    'Pairing was declined or expired. Try again on both devices.',
  );
  static const _requestTimeout = Duration(seconds: 8);

  final DiscoveredSlicingServer server;
  HttpClient? _client;
  Uri? _endpoint;
  String? _id;
  bool _started = false;
  bool _closed = false;
  Timer? _timer;
  Completer<void>? _delay;

  static Future<DiscoveredSlicingServer?> scan(String cancelLabel) async {
    final value = await _channel.invokeMethod<String>(
      'slicingServerScan',
      cancelLabel,
    );
    return value == null ? null : parseQr(value);
  }

  static DiscoveredSlicingServer parseQr(String value) {
    const invalid = FormatException('Invalid slicing server pairing QR code.');
    if (value.length > 2048) throw invalid;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'mobileslicer' ||
        uri.authority != 'pair' ||
        uri.path.isNotEmpty ||
        uri.hasFragment) {
      throw invalid;
    }
    final params = uri.queryParametersAll;
    const keys = {'host', 'port', 'fp', 'name'};
    if (params.length != keys.length ||
        keys.any((key) => params[key]?.length != 1)) {
      throw invalid;
    }
    final host = params['host']!.single;
    final portText = params['port']!.single;
    final port = int.tryParse(portText);
    if (!SlicingServerConfig.isPrivateIpv4(host) ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        portText != port.toString()) {
      throw invalid;
    }
    return DiscoveredSlicingServer(
      endpoints: [Uri(scheme: 'https', host: host, port: port)],
      identity: SlicingServerIdentity(
        name: params['name']!.single,
        fingerprint: params['fp']!.single,
      ),
    );
  }

  static String verificationCode(String fingerprint, String id) {
    final hash = sha256.convert(ascii.encode('$fingerprint:$id'));
    final prefix = ByteData.sublistView(Uint8List.fromList(hash.bytes));
    return (prefix.getUint32(0, Endian.big) % 1000000).toString().padLeft(
      6,
      '0',
    );
  }

  Future<String> start() async {
    _checkOpen();
    if (_started) throw StateError('Pairing has already started.');
    _started = true;
    final request = await _openStart();
    final (status, data) = await _request(request).timeout(_requestTimeout);
    final id = data['id'];
    if (status != HttpStatus.ok ||
        id is! String ||
        !SlicingServerIdentity.isDigest(id)) {
      throw _invalid;
    }
    _id = id;
    return verificationCode(server.identity.fingerprint, id);
  }

  Future<SlicingServerConfig> waitForApproval() async {
    final id = _id ?? (throw StateError('Pairing has not started.'));
    final endpoint = _endpoint!;
    final elapsed = Stopwatch()..start();
    while (elapsed.elapsed < const Duration(minutes: 2)) {
      _checkOpen();
      final delay = _delay = Completer<void>();
      _timer = Timer(const Duration(seconds: 1), delay.complete);
      await delay.future;
      _timer = null;
      _delay = null;
      _checkOpen();
      final (status, data) = await _poll(endpoint, id).timeout(_requestTimeout);
      if (status == HttpStatus.forbidden) throw _expired;
      if (status == HttpStatus.accepted && data['state'] == 'pending') {
        continue;
      }
      final token = data['token'];
      if (status != HttpStatus.ok ||
          token is! String ||
          !SlicingServerIdentity.isDigest(token)) {
        throw _invalid;
      }
      return SlicingServerConfig(
        endpoint: endpoint,
        token: token,
        identity: server.identity,
      );
    }
    throw _expired;
  }

  Future<HttpClientRequest> _openStart() async {
    Object? lastFailure;
    for (final endpoint in server.endpoints) {
      _checkOpen();
      final client = _client = slicingServerHttpClient(
        endpoint,
        server.identity,
      );
      try {
        // Opening verifies TLS. Closing the request sends the pairing POST.
        final request = await client
            .postUrl(endpoint.replace(path: '/v1/pair/start'))
            .timeout(slicingServerPinnedConnectTimeout);
        _checkOpen();
        _endpoint = endpoint;
        return request;
      } catch (error) {
        client.close(force: true);
        _client = null;
        _checkOpen();
        if (error is! IOException && error is! TimeoutException) rethrow;
        lastFailure = error;
      }
    }
    throw lastFailure ?? _invalid;
  }

  Future<(int, Map<String, dynamic>)> _poll(Uri endpoint, String id) async {
    final request = await _client!.getUrl(
      endpoint.replace(path: '/v1/pair/status'),
    );
    return _request(request, id: id);
  }

  Future<(int, Map<String, dynamic>)> _request(
    HttpClientRequest request, {
    String? id,
  }) async {
    _checkOpen();
    request.followRedirects = false;
    request.contentLength = 0;
    if (id != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $id');
    }
    final response = await request.close();
    final status = response.statusCode;
    if (status == HttpStatus.forbidden) return (status, <String, dynamic>{});
    if (status != HttpStatus.ok && status != HttpStatus.accepted) {
      throw _invalid;
    }
    const limit = 1024;
    if (response.contentLength > limit) throw _invalid;
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      if (bytes.length + part.length > limit) throw _invalid;
      bytes.add(part);
    }
    try {
      final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
      if (decoded is Map<String, dynamic>) return (status, decoded);
    } on FormatException {
      throw _invalid;
    }
    throw _invalid;
  }

  void _checkOpen() {
    if (_closed) throw const HttpException('Pairing cancelled.');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    final delay = _delay;
    if (delay != null && !delay.isCompleted) delay.complete();
    _client?.close(force: true);
  }
}
