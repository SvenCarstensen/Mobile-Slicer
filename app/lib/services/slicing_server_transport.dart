import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'slicing_server_settings.dart';

class DiscoveredSlicingServer {
  DiscoveredSlicingServer({
    required String host,
    required int port,
    required this.identity,
  }) : endpoint = Uri(scheme: 'https', host: host, port: port) {
    if (!SlicingServerConfig.isCanonicalIpv4(host) ||
        port < 1 ||
        port > 65535) {
      throw const FormatException('Invalid slicing server address.');
    }
  }

  static const _channel = MethodChannel('plate_studio/mobile');
  final Uri endpoint;
  final SlicingServerIdentity identity;

  static Future<List<DiscoveredSlicingServer>> browse() async {
    final records = await _channel.invokeListMethod<Object?>(
      'slicingServerDiscover',
    );
    final results = <DiscoveredSlicingServer>[];
    final included = <(Uri, String)>{};
    for (final record in (records ?? const []).take(64)) {
      if (record is! Map ||
          record['name'] is! String ||
          record['host'] is! String ||
          record['port'] is! int ||
          record['fingerprint'] is! String) {
        continue;
      }
      try {
        final host = record['host'] as String;
        if (!SlicingServerConfig.isPrivateIpv4(host)) continue;
        final server = DiscoveredSlicingServer(
          host: host,
          port: record['port'] as int,
          identity: SlicingServerIdentity(
            name: record['name'] as String,
            fingerprint: record['fingerprint'] as String,
          ),
        );
        if (included.add((server.endpoint, server.identity.fingerprint))) {
          results.add(server);
        }
      } on FormatException {
        // An invalid advertisement must not hide valid computers.
      }
    }
    return results;
  }
}

HttpClient slicingServerHttpClient(
  Uri origin,
  SlicingServerIdentity? identity,
) {
  final context = identity == null
      ? null
      : SecurityContext(withTrustedRoots: false);
  final client = HttpClient(context: context)
    ..connectionTimeout = Duration(seconds: identity == null ? 10 : 3)
    ..autoUncompress = false
    ..findProxy = (_) => 'DIRECT';
  if (identity != null) {
    client.badCertificateCallback = (certificate, host, port) =>
        host == origin.host &&
        port == origin.port &&
        sha256.convert(certificate.der).toString() == identity.fingerprint;
  }
  return client;
}

/// Rediscover before sending a request if the last verified address has moved.
class SlicingServerTransport {
  SlicingServerTransport(
    this._config, {
    Future<List<DiscoveredSlicingServer>> Function()? browse,
  }) : _browse =
           browse ?? (Platform.isIOS ? DiscoveredSlicingServer.browse : null);

  static final _verifiedEndpoints = Expando<Uri>();
  final SlicingServerConfig _config;
  final Future<List<DiscoveredSlicingServer>> Function()? _browse;
  late Uri _endpoint = _verifiedEndpoints[_config] ?? _config.endpoint;
  HttpClient? _http;
  bool _closed = false;
  bool _rediscovered = false;

  HttpClient get _client =>
      _http ??= slicingServerHttpClient(_endpoint, _config.identity);

  Future<HttpClientRequest> open(String method, String path) async {
    if (_closed) throw const HttpException('Connection closed.');
    try {
      return await _client.openUrl(method, _endpoint.replace(path: path));
    } on IOException {
      final identity = _config.identity;
      final browse = _browse;
      if (_closed || _rediscovered || identity == null || browse == null) {
        rethrow;
      }
      _rediscovered = true;
      List<DiscoveredSlicingServer> discovered;
      try {
        discovered = await browse();
      } on PlatformException {
        discovered = const [];
      } on MissingPluginException {
        discovered = const [];
      }
      final candidates = {
        for (final server in discovered)
          if (server.identity.fingerprint == identity.fingerprint &&
              server.endpoint != _endpoint)
            server.endpoint,
      };
      for (final endpoint in candidates.take(3)) {
        if (_closed) rethrow;
        _http?.close(force: true);
        _endpoint = endpoint;
        _http = null;
        try {
          final request = await _client.openUrl(
            method,
            endpoint.replace(path: path),
          );
          _verifiedEndpoints[_config] = endpoint;
          return request;
        } on IOException {
          // Check other addresses advertising the paired identity.
        }
      }
      rethrow;
    }
  }

  SlicingServerTransport cleanupTransport() => SlicingServerTransport(_config)
    .._endpoint = _endpoint
    .._rediscovered = true;

  void close() {
    _closed = true;
    _http?.close(force: true);
  }
}
