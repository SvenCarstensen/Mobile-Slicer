import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../store_client.dart';

class SlicingServerConfig {
  final Uri endpoint;
  final String token;
  final bool allowInsecureHttp;
  final SlicingServerIdentity? identity;

  SlicingServerConfig._(
    this.endpoint,
    this.token,
    this.allowInsecureHttp,
    this.identity,
  );

  factory SlicingServerConfig({
    required Uri endpoint,
    required String token,
    bool allowInsecureHttp = false,
    SlicingServerIdentity? identity,
  }) => SlicingServerConfig.parse(
    endpoint: endpoint.toString(),
    token: token,
    allowInsecureHttp: allowInsecureHttp,
    identity: identity,
  );

  factory SlicingServerConfig.parse({
    required String endpoint,
    required String token,
    bool allowInsecureHttp = false,
    SlicingServerIdentity? identity,
  }) {
    final origin = parseEndpoint(
      endpoint,
      allowInsecureHttp: allowInsecureHttp,
    );
    if (origin == null ||
        !isValidToken(token) ||
        (identity != null &&
            (origin.scheme != 'https' || !isCanonicalIpv4(origin.host)))) {
      throw const FormatException('Invalid slicing server settings.');
    }
    return SlicingServerConfig._(
      origin,
      token,
      origin.scheme == 'http' && allowInsecureHttp,
      identity,
    );
  }

  static final _origin = RegExp(
    r'^(https?)://(\[[0-9a-f:.]+\]|[a-z0-9.-]+)(?::([0-9]{1,5}))?/?$',
    caseSensitive: false,
  );
  static final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
  static final _token = RegExp(r'^[A-Za-z0-9_-]{32,256}$');

  static bool isValidToken(String value) =>
      _token.matchAsPrefix(value)?.end == value.length;

  static bool isCanonicalIpv4(String host) {
    final address = InternetAddress.tryParse(host);
    return address?.type == InternetAddressType.IPv4 &&
        address!.rawAddress.join('.') == host;
  }

  static bool isPrivateIpv4(String host) {
    if (!isCanonicalIpv4(host)) return false;
    final bytes = InternetAddress(host).rawAddress;
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }

  static Uri? parseEndpoint(String value, {required bool allowInsecureHttp}) {
    // Match the supplied authority before Uri normalizes dot segments or escapes.
    if (value.length > 512) return null;
    final match = _origin.matchAsPrefix(value);
    if (match == null || match.end != value.length) return null;
    final scheme = match[1]!.toLowerCase();
    final authorityHost = match[2]!.toLowerCase();
    final port = match[3] == null ? null : int.parse(match[3]!);
    if (port != null && (port < 1 || port > 65535)) return null;

    final bracketed = authorityHost.startsWith('[');
    final host = bracketed
        ? authorityHost.substring(1, authorityHost.length - 1)
        : authorityHost;
    final address = InternetAddress.tryParse(host);
    if (bracketed) {
      if (address?.type != InternetAddressType.IPv6) return null;
    } else {
      final name = host.endsWith('.')
          ? host.substring(0, host.length - 1)
          : host;
      if (name.length > 253 || !name.split('.').every(_label.hasMatch)) {
        return null;
      }
    }

    if (scheme == 'http' &&
        (!allowInsecureHttp ||
            address == null ||
            !_allowsHttp(host, address))) {
      return null;
    }
    return Uri(scheme: scheme, host: host, port: port);
  }

  static bool _allowsHttp(String host, InternetAddress address) {
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv6) {
      return bytes.last == 1 && bytes.take(15).every((byte) => byte == 0);
    }
    // Require canonical dotted decimal so no alternate numeric address syntax
    // reaches the network stack.
    return host == bytes.join('.') &&
        (bytes[0] == 10 ||
            bytes[0] == 127 ||
            (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
            (bytes[0] == 192 && bytes[1] == 168));
  }
}

class SlicingServerIdentity {
  SlicingServerIdentity({required this.name, required this.fingerprint}) {
    if (name.trim().isEmpty ||
        utf8.encode(name).length > 255 ||
        _control.hasMatch(name) ||
        !isDigest(fingerprint)) {
      throw const FormatException('Invalid slicing server identity.');
    }
  }

  static final _digest = RegExp(r'^[0-9a-f]{64}$');
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static bool isDigest(String value) =>
      _digest.matchAsPrefix(value)?.end == value.length;

  final String name;
  final String fingerprint;
}

class SlicingServerSettings extends ChangeNotifier {
  static const _mobile = MethodChannel('plate_studio/mobile');
  static final instance = SlicingServerSettings._(
    storeClient,
    Platform.isIOS || Platform.isAndroid ? _mobile : null,
  );

  SlicingServerSettings({bool? requiredRemote, MethodChannel channel = _mobile})
    : this._(requiredRemote ?? storeClient, channel);

  SlicingServerSettings._(this.requiredRemote, this._channel);

  final bool requiredRemote;
  final MethodChannel? _channel;
  SlicingServerConfig? _config;
  bool _remoteSelected = false;
  bool _storageUnavailable = false;
  Future<void>? _loaded;
  Future<void> _pending = Future<void>.value();

  SlicingServerConfig? get config => _config;
  bool get storageUnavailable => _storageUnavailable;
  bool get useRemote =>
      requiredRemote || _remoteSelected || _storageUnavailable;

  Future<void> load() => _loaded ??= _read();

  Future<void> waitForWrites() => _pending;

  // Keep the selected engine and server stable across a multi-plate job.
  Future<void> runWithStableSelection(Future<void> Function() job) =>
      _serialize(job);

  Future<void> _read() async {
    try {
      final stored = await _channel?.invokeMethod<String>('slicingServerRead');
      if (stored == null) return;
      final data = jsonDecode(stored);
      if (data is! Map ||
          (data['version'] != 1 && data['version'] != 2) ||
          data['useRemote'] is! bool ||
          data['endpoint'] is! String ||
          data['token'] is! String ||
          data['allowInsecureHttp'] is! bool) {
        throw const FormatException('Invalid slicing server settings.');
      }
      final identity = data['identity'];
      if ((data['version'] == 1 && identity != null) ||
          (data['version'] == 2 &&
              (identity is! Map ||
                  identity['name'] is! String ||
                  identity['fingerprint'] is! String))) {
        throw const FormatException('Invalid slicing server identity.');
      }
      _config = SlicingServerConfig.parse(
        endpoint: data['endpoint'] as String,
        token: data['token'] as String,
        allowInsecureHttp: data['allowInsecureHttp'] as bool,
        identity: identity is Map
            ? SlicingServerIdentity(
                name: identity['name'] as String,
                fingerprint: identity['fingerprint'] as String,
              )
            : null,
      );
      _remoteSelected = data['useRemote'] as bool;
    } catch (_) {
      // The stored engine choice is unknown. Block work until the user can
      // choose an engine explicitly or clear the unreadable configuration.
      _storageUnavailable = true;
    }
    notifyListeners();
  }

  Future<void> save(SlicingServerConfig config) =>
      _serialize(() => _write(config, useRemote: true));

  Future<void> useOnDevice() => _serialize(() async {
    if (requiredRemote) throw StateError('A slicing server is required.');
    final saved = _config;
    if (saved != null) {
      await _write(saved, useRemote: false);
    } else if (_storageUnavailable) {
      await _forget();
    }
  });

  Future<void> forget() => _serialize(_forget);

  Future<void> _forget() async {
    await _storage.invokeMethod<void>('slicingServerDelete');
    _set(null, useRemote: false);
  }

  Future<void> _write(
    SlicingServerConfig config, {
    required bool useRemote,
  }) async {
    final identity = config.identity;
    await _storage.invokeMethod<void>(
      'slicingServerWrite',
      jsonEncode({
        'version': identity == null ? 1 : 2,
        'useRemote': useRemote,
        'endpoint': config.endpoint.toString(),
        'token': config.token,
        'allowInsecureHttp': config.allowInsecureHttp,
        if (identity != null)
          'identity': {
            'name': identity.name,
            'fingerprint': identity.fingerprint,
          },
      }),
    );
    _set(config, useRemote: useRemote);
  }

  MethodChannel get _storage =>
      _channel ??
      (throw StateError('Protected server settings are unavailable.'));

  void _set(SlicingServerConfig? config, {required bool useRemote}) {
    _config = config;
    _remoteSelected = useRemote;
    _storageUnavailable = false;
    notifyListeners();
  }

  Future<void> _serialize(Future<void> Function() task) {
    final work = _pending.then((_) async {
      await load();
      await task();
    });
    _pending = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }
}
