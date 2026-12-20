import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'slicing_server_settings.dart';

const slicingServerPinnedConnectTimeout = Duration(seconds: 3);

class DiscoveredSlicingServer {
  DiscoveredSlicingServer({
    required Iterable<Uri> endpoints,
    required this.identity,
  }) : endpoints = List.unmodifiable(endpoints.toSet().take(maxEndpoints)) {
    if (this.endpoints.isEmpty ||
        this.endpoints.any(
          (origin) =>
              !SlicingServerConfig.isCanonicalIpv4(origin.host) ||
              SlicingServerConfig.parseEndpoint(
                    origin.toString(),
                    allowInsecureHttp: false,
                  ) !=
                  origin,
        )) {
      throw const FormatException('Invalid slicing server address.');
    }
  }

  static const maxEndpoints = 4;
  static const _channel = MethodChannel('plate_studio/mobile');
  final List<Uri> endpoints;
  final SlicingServerIdentity identity;

  static Future<List<DiscoveredSlicingServer>> browse() async {
    final records = await _channel.invokeListMethod<Object?>(
      'slicingServerDiscover',
    );
    final results = <String, (SlicingServerIdentity, Set<Uri>)>{};
    for (final record in (records ?? const []).take(64)) {
      if (record is! Map ||
          record['name'] is! String ||
          record['hosts'] is! List ||
          record['fingerprint'] is! String) {
        continue;
      }
      final port = record['port'];
      if (port is! int || port < 1 || port > 65535) continue;
      try {
        final identity = SlicingServerIdentity(
          name: record['name'] as String,
          fingerprint: record['fingerprint'] as String,
        );
        final hosts = (record['hosts'] as List).take(maxEndpoints);
        for (final host in hosts) {
          if (host is! String || !SlicingServerConfig.isPrivateIpv4(host)) {
            continue;
          }
          final (_, endpoints) = results.putIfAbsent(
            identity.fingerprint,
            () => (identity, <Uri>{}),
          );
          if (endpoints.length == maxEndpoints) break;
          endpoints.add(Uri(scheme: 'https', host: host, port: port));
        }
      } on FormatException {
        // An invalid advertisement must not hide valid computers.
      }
    }
    return [
      for (final (identity, endpoints) in results.values)
        DiscoveredSlicingServer(identity: identity, endpoints: endpoints),
    ];
  }
}

HttpClient slicingServerHttpClient(
  Uri origin,
  SlicingServerIdentity? identity,
) {
  final context = identity == null
      ? null
      : SecurityContext(withTrustedRoots: false);
  final connectionTimeout = identity == null
      ? const Duration(seconds: 10)
      : slicingServerPinnedConnectTimeout;
  final client = HttpClient(context: context)
    ..connectionTimeout = connectionTimeout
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

  Future<HttpClientRequest> _open(String method, String path) {
    final request = _client.openUrl(method, _endpoint.replace(path: path));
    return _config.identity == null
        ? request
        : request.timeout(slicingServerPinnedConnectTimeout);
  }

  Future<HttpClientRequest> open(String method, String path) async {
    if (_closed) throw const HttpException('Connection closed.');
    try {
      return await _open(method, path);
    } catch (error) {
      if (error is! IOException && error is! TimeoutException) rethrow;
      final identity = _config.identity;
      final browse = _browse;
      if (_closed || _rediscovered || identity == null || browse == null) {
        rethrow;
      }
      _rediscovered = true;
      _http?.close(force: true);
      _http = null;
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
          if (server.identity.fingerprint == identity.fingerprint)
            for (final endpoint in server.endpoints)
              if (endpoint != _endpoint) endpoint,
      };
      for (final endpoint in candidates.take(
        DiscoveredSlicingServer.maxEndpoints,
      )) {
        if (_closed) rethrow;
        _endpoint = endpoint;
        try {
          final request = await _open(method, path);
          _verifiedEndpoints[_config] = endpoint;
          return request;
        } catch (error) {
          _http?.close(force: true);
          _http = null;
          if (error is! IOException && error is! TimeoutException) rethrow;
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
