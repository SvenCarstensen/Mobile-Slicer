import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Every network print-host type supported by OrcaSlicer 2.5.4 plus native
/// Bambu Lab LAN (Mobile Slicer).
enum PrintHostType {
  bambuLan(
    id: 'bambu_lan',
    label: 'Bambu Lab LAN',
    description: 'Local MQTT and FTPS',
    testPath: '',
  ),
  moonraker(
    id: 'moonraker',
    label: 'Moonraker (Klipper)',
    description: 'Klipper / Mainsail / Fluidd HTTP API',
    testPath: '/server/info',
  ),
  octoprint(
    id: 'octoprint',
    label: 'Octo/Klipper',
    description: 'OctoPrint or Klipper OctoPrint-compatible API',
    testPath: '/api/version',
  ),
  prusaLink(
    id: 'prusalink',
    label: 'PrusaLink',
    description: 'Local PrusaLink web API (API key or HTTP Digest)',
    testPath: '/api/version',
  ),
  prusaConnect(
    id: 'prusaconnect',
    label: 'PrusaConnect',
    description: 'PrusaConnect remote print host',
    defaultHost: 'https://connect.prusa3d.com',
    testPath: '/',
  ),
  duet(
    id: 'duet',
    label: 'Duet',
    description: 'RepRapFirmware / Duet Web Control',
    testPath: '/rr_status?type=1',
  ),
  ultimaker(
    id: 'ultimaker',
    label: 'UltiMaker',
    description: 'UltiMaker local network API',
    testPath: '/api/v1/system',
  ),
  flashAir(
    id: 'flashair',
    label: 'FlashAir',
    description: 'Toshiba FlashAir Wi-Fi SD card',
    testPath: '/command.cgi?op=102',
  ),
  astroBox(
    id: 'astrobox',
    label: 'AstroBox',
    description: 'AstroBox / AstroPrint host',
    testPath: '/api/version',
  ),
  repetier(
    id: 'repetier',
    label: 'Repetier',
    description: 'Repetier-Server multi-printer host',
    testPath: '/printer/info',
  ),
  mks(
    id: 'mks',
    label: 'MKS',
    description: 'Makerbase MKS Wi-Fi interface',
    testPath: '/',
  ),
  esp3d(
    id: 'esp3d',
    label: 'ESP3D',
    description: 'ESP3D Wi-Fi firmware bridge',
    testPath: '/',
  ),
  crealityPrint(
    id: 'crealityprint',
    label: 'CrealityPrint',
    description: 'Creality K-series / Creality OS Wi-Fi',
    testPath: '/',
  ),
  obico(
    id: 'obico',
    label: 'Obico',
    description: 'Obico cloud or self-hosted print server',
    defaultHost: 'https://app.obico.io',
    testPath: '/api/v1/octo/printer/',
  ),
  flashforge(
    id: 'flashforge',
    label: 'Flashforge',
    description: 'Flashforge Adventurer / Guider Wi-Fi',
    testPath: '/',
  ),
  simplyPrint(
    id: 'simplyprint',
    label: 'SimplyPrint',
    description: 'SimplyPrint cloud control panel',
    defaultHost: 'https://simplyprint.io/panel',
    hostReadOnly: true,
    testPath: '/',
  ),
  elegooLink(
    id: 'elegoolink',
    label: 'Elegoo Link',
    description: 'Elegoo Centauri / SDCP Wi-Fi host',
    testPath: '/',
  ),
  printer3dOs(
    id: '3dprinteros',
    label: '3DPrinterOS',
    description: '3DPrinterOS cloud print host',
    defaultHost: 'https://cloud.3dprinteros.com',
    testPath: '/',
  );

  final String id;
  final String label;
  final String description;
  final String? defaultHost;
  final bool hostReadOnly;
  final String testPath;

  const PrintHostType({
    required this.id,
    required this.label,
    required this.description,
    this.defaultHost,
    this.hostReadOnly = false,
    required this.testPath,
  });

  bool get supportsWebUi =>
      this != PrintHostType.bambuLan &&
      this != PrintHostType.simplyPrint &&
      this != PrintHostType.printer3dOs;

  bool get supportsAuthorizationType => this == PrintHostType.prusaLink;

  bool get usesUserPasswordOnly => this == PrintHostType.ultimaker;

  bool get supportsApiKey =>
      this != PrintHostType.bambuLan &&
      this != PrintHostType.ultimaker &&
      this != PrintHostType.simplyPrint &&
      this != PrintHostType.printer3dOs;

  bool get supportsMultiplePrinters =>
      this == PrintHostType.repetier || this == PrintHostType.obico;

  bool get supportsFlashforgeSerial => this == PrintHostType.flashforge;

  bool get supportsSimplyPrintWebUiToggle => this == PrintHostType.simplyPrint;

  /// Label used for the embedded Web UI tab/button in the Device view.
  String get webUiLabel => switch (this) {
    PrintHostType.bambuLan => 'LAN Web UI',
    PrintHostType.moonraker => 'Mainsail / Fluidd',
    PrintHostType.octoprint => 'OctoPrint UI',
    PrintHostType.prusaLink => 'PrusaLink UI',
    PrintHostType.prusaConnect => 'PrusaConnect',
    PrintHostType.duet => 'Duet Web Control',
    PrintHostType.ultimaker => 'UltiMaker UI',
    PrintHostType.flashAir => 'FlashAir UI',
    PrintHostType.astroBox => 'AstroBox UI',
    PrintHostType.repetier => 'Repetier-Server',
    PrintHostType.mks => 'MKS Web UI',
    PrintHostType.esp3d => 'ESP3D Web UI',
    PrintHostType.crealityPrint => 'Creality Web UI',
    PrintHostType.obico => 'Obico UI',
    PrintHostType.flashforge => 'Flashforge UI',
    PrintHostType.simplyPrint => 'SimplyPrint Panel',
    PrintHostType.elegooLink => 'Elegoo Web UI',
    PrintHostType.printer3dOs => '3DPrinterOS',
  };

  /// Whether this host exposes a browser-accessible dashboard/portal.
  bool get hasWebInterface => this != PrintHostType.bambuLan;

  static PrintHostType? fromId(String? id) {
    if (id == null) return null;
    for (final value in PrintHostType.values) {
      if (value.id == id) return value;
    }
    return null;
  }

  /// Picks the sensible default host type for a printer preset based on vendor.
  static PrintHostType defaultForVendor(
    String vendor, {
    required bool isBambu,
  }) {
    if (isBambu) return PrintHostType.bambuLan;
    final v = vendor.toLowerCase();
    if (v.contains('prusa')) return PrintHostType.prusaLink;
    if (v.contains('creality')) return PrintHostType.crealityPrint;
    if (v.contains('flashforge')) return PrintHostType.flashforge;
    if (v.contains('elegoo')) return PrintHostType.elegooLink;
    if (v.contains('ultimaker')) return PrintHostType.ultimaker;
    return PrintHostType.moonraker;
  }
}

/// PrusaLink authorization modes matching OrcaSlicer's AuthorizationType enum.
enum PrintHostAuthType {
  apiKey('key', 'API Key / Password'),
  httpDigest('user', 'HTTP Digest (Username & Password)');

  final String id;
  final String label;
  const PrintHostAuthType(this.id, this.label);

  static PrintHostAuthType fromId(String? id) =>
      id == httpDigest.id ? httpDigest : apiKey;
}

/// Saved Wi-Fi connection configuration for a single printer preset.
class PrinterConnectionConfig {
  final PrintHostType hostType;
  final String host;
  final String webUiUrl;
  final PrintHostAuthType authType;
  final String apiKey;
  final String username;
  final String password;
  final String portOrPrinter;
  final String serialNumber;
  final String accessCode;
  final String bambuModel;
  final String? approvedHttpOrigin;
  final String? approvedWebUiHttpOrigin;
  final bool useWebUiInDeviceTab;
  final bool autoSyncU1Filaments;

  const PrinterConnectionConfig({
    required this.hostType,
    this.host = '',
    this.webUiUrl = '',
    this.authType = PrintHostAuthType.apiKey,
    this.apiKey = '',
    this.username = '',
    this.password = '',
    this.portOrPrinter = '',
    this.serialNumber = '',
    this.accessCode = '',
    this.bambuModel = '',
    this.approvedHttpOrigin,
    this.approvedWebUiHttpOrigin,
    this.useWebUiInDeviceTab = false,
    this.autoSyncU1Filaments = false,
  });

  PrinterConnectionConfig copyWith({
    PrintHostType? hostType,
    String? host,
    String? webUiUrl,
    PrintHostAuthType? authType,
    String? apiKey,
    String? username,
    String? password,
    String? portOrPrinter,
    String? serialNumber,
    String? accessCode,
    String? bambuModel,
    String? approvedHttpOrigin,
    String? approvedWebUiHttpOrigin,
    bool? useWebUiInDeviceTab,
    bool? autoSyncU1Filaments,
  }) => PrinterConnectionConfig(
    hostType: hostType ?? this.hostType,
    host: host ?? this.host,
    webUiUrl: webUiUrl ?? this.webUiUrl,
    authType: authType ?? this.authType,
    apiKey: apiKey ?? this.apiKey,
    username: username ?? this.username,
    password: password ?? this.password,
    portOrPrinter: portOrPrinter ?? this.portOrPrinter,
    serialNumber: serialNumber ?? this.serialNumber,
    accessCode: accessCode ?? this.accessCode,
    bambuModel: bambuModel ?? this.bambuModel,
    approvedHttpOrigin: approvedHttpOrigin ?? this.approvedHttpOrigin,
    approvedWebUiHttpOrigin:
        approvedWebUiHttpOrigin ?? this.approvedWebUiHttpOrigin,
    useWebUiInDeviceTab: useWebUiInDeviceTab ?? this.useWebUiInDeviceTab,
    autoSyncU1Filaments: autoSyncU1Filaments ?? this.autoSyncU1Filaments,
  );

  static final _localPrinterName = RegExp(
    r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\.(?:local|home\.arpa)$',
    caseSensitive: false,
  );
  static final _bambuSerial = RegExp(r'^[A-Za-z0-9]{6,40}$');
  static final _bambuAccessCode = RegExp(r'^[!-~]{8}$');

  /// Validates required connection fields before saving or testing.
  String? validate() {
    final trimmedHost = host.trim();
    if (trimmedHost.isEmpty) {
      return 'Enter a hostname, IP address, or URL.';
    }
    if (hostType == PrintHostType.bambuLan) {
      final address = InternetAddress.tryParse(trimmedHost);
      final isLocal = address != null
          ? _isLanAddress(address)
          : _localPrinterName.hasMatch(trimmedHost);
      if (!isLocal) return 'Use a local printer address.';
      if (!_bambuSerial.hasMatch(serialNumber.trim())) {
        return 'Enter the printer serial number.';
      }
      if (!_bambuAccessCode.hasMatch(accessCode.trim())) {
        return 'Enter the LAN access code.';
      }
      return null;
    }
    final uri = parsePrintHostUri(host);
    if (uri == null) {
      return 'Enter a valid hostname, IP address, or HTTP(S) URL without credentials.';
    }
    if (uri.scheme == 'http' && normalizedBaseUri() == null) {
      return isLanHttpUri(uri)
          ? 'Approve HTTP for this local printer in Wi-Fi settings.'
          : 'HTTP is available only for local printers. Use HTTPS for this host.';
    }
    if (webUiUrl.trim().isNotEmpty) {
      final web = parsePrintHostUri(webUiUrl);
      if (web == null) {
        return 'Enter a valid Device UI URL without credentials.';
      }
      if (web.scheme == 'http' && resolvedWebUiUri() == null) {
        return isLanHttpUri(web, requireIp: true)
            ? 'Approve HTTP for this local Device UI in Wi-Fi settings.'
            : 'Use a local IP address for an HTTP Device UI, or use HTTPS.';
      }
    }
    if (hostType == PrintHostType.prusaLink &&
        authType == PrintHostAuthType.httpDigest &&
        username.trim().isEmpty) {
      return 'Enter a username for HTTP Digest authentication.';
    }
    return null;
  }

  /// The configured destination, once its transport has been approved.
  Uri? normalizedBaseUri() {
    final uri = parsePrintHostUri(host);
    if (uri == null || uri.scheme == 'https') return uri;
    return approvedHttpOrigin == uri.origin && isLanHttpUri(uri) ? uri : null;
  }

  bool get canReadU1Filaments {
    final uri = normalizedBaseUri();
    return hostType == PrintHostType.moonraker &&
        uri != null &&
        isLanPrinterUri(uri);
  }

  bool get usesDigest =>
      hostType.supportsAuthorizationType &&
      authType == PrintHostAuthType.httpDigest;

  bool get usesApiKey => hostType.supportsApiKey && !usesDigest;

  bool get usesUserPassword => hostType.usesUserPasswordOnly || usesDigest;

  /// Builds the host-specific HTTP endpoint URI used by the Test button.
  Uri? testUri() {
    if (hostType == PrintHostType.bambuLan) return null;
    final base = normalizedBaseUri();
    if (base == null) return null;
    final path = hostType.testPath;
    if (path.isEmpty || path == '/') return base;
    return base.resolve(path);
  }

  /// Resolves the URI to open in the embedded Device Web UI view.
  /// Matches desktop OrcaSlicer: prefers the configured Device UI URL if set,
  /// otherwise falls back to the normalized host URI.
  Uri? resolvedWebUiUri() {
    if (!hostType.hasWebInterface) return null;
    if (webUiUrl.trim().isEmpty) {
      final base = normalizedBaseUri();
      if (base?.scheme == 'http' && !isLanHttpUri(base!, requireIp: true)) {
        return null;
      }
      return base;
    }
    final uri = parsePrintHostUri(webUiUrl);
    if (uri == null || uri.scheme == 'https') return uri;
    final api = normalizedBaseUri();
    final approved =
        approvedWebUiHttpOrigin == uri.origin ||
        (api?.scheme == 'http' && api!.origin == uri.origin);
    return approved && isLanHttpUri(uri, requireIp: true) ? uri : null;
  }

  Map<String, Object?> toJson() => {
    'hostType': hostType.id,
    'host': host.trim(),
    if (webUiUrl.trim().isNotEmpty) 'webUiUrl': webUiUrl.trim(),
    if (hostType.supportsAuthorizationType) 'authType': authType.id,
    if (usesApiKey && apiKey.trim().isNotEmpty) 'apiKey': apiKey.trim(),
    if (usesUserPassword && username.trim().isNotEmpty)
      'username': username.trim(),
    if (usesUserPassword && password.isNotEmpty) 'password': password,
    if (hostType.supportsMultiplePrinters && portOrPrinter.trim().isNotEmpty)
      'portOrPrinter': portOrPrinter.trim(),
    if ((hostType == PrintHostType.bambuLan ||
            hostType.supportsFlashforgeSerial) &&
        serialNumber.trim().isNotEmpty)
      'serialNumber': serialNumber.trim(),
    if (hostType == PrintHostType.bambuLan && accessCode.trim().isNotEmpty)
      'accessCode': accessCode.trim(),
    if (hostType == PrintHostType.bambuLan && bambuModel.trim().isNotEmpty)
      'bambuModel': bambuModel.trim(),
    if (approvedHttpOrigin != null) 'approvedHttpOrigin': approvedHttpOrigin,
    if (approvedWebUiHttpOrigin != null)
      'approvedWebUiHttpOrigin': approvedWebUiHttpOrigin,
    if (useWebUiInDeviceTab) 'useWebUiInDeviceTab': true,
    if (hostType == PrintHostType.moonraker && autoSyncU1Filaments)
      'autoSyncU1Filaments': true,
  };

  static PrinterConnectionConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final type = PrintHostType.fromId(raw['hostType'] as String?);
    if (type == null) return null;
    final host = raw['host'];
    if (host is! String) return null;
    return PrinterConnectionConfig(
      hostType: type,
      host: host,
      webUiUrl: raw['webUiUrl'] is String ? raw['webUiUrl'] as String : '',
      authType: PrintHostAuthType.fromId(raw['authType'] as String?),
      apiKey: raw['apiKey'] is String ? raw['apiKey'] as String : '',
      username: raw['username'] is String ? raw['username'] as String : '',
      password: raw['password'] is String ? raw['password'] as String : '',
      portOrPrinter: raw['portOrPrinter'] is String
          ? raw['portOrPrinter'] as String
          : '',
      serialNumber: raw['serialNumber'] is String
          ? raw['serialNumber'] as String
          : '',
      accessCode: raw['accessCode'] is String
          ? raw['accessCode'] as String
          : '',
      bambuModel: type == PrintHostType.bambuLan && raw['bambuModel'] is String
          ? raw['bambuModel'] as String
          : '',
      approvedHttpOrigin: raw['approvedHttpOrigin'] is String
          ? raw['approvedHttpOrigin'] as String
          : null,
      approvedWebUiHttpOrigin: raw['approvedWebUiHttpOrigin'] is String
          ? raw['approvedWebUiHttpOrigin'] as String
          : null,
      useWebUiInDeviceTab: raw['useWebUiInDeviceTab'] == true,
      autoSyncU1Filaments:
          type == PrintHostType.moonraker && raw['autoSyncU1Filaments'] == true,
    );
  }
}

class ConnectionTestResult {
  final bool ok;
  final String message;
  const ConnectionTestResult(this.ok, this.message);
}

typedef PrinterConnectionTester =
    Future<ConnectionTestResult> Function(PrinterConnectionConfig config);

/// Live connection test for HTTP and HTTPS print hosts.
Future<ConnectionTestResult> testPrinterConnection(
  PrinterConnectionConfig config,
) async {
  final validation = config.validate();
  if (validation != null) return ConnectionTestResult(false, validation);

  final uri = config.testUri();
  if (uri == null) {
    return const ConnectionTestResult(false, 'Invalid host URL.');
  }
  const timeout = Duration(seconds: 5);
  final client = PrinterHttpTransport(config, timeout);
  try {
    final req = await client.open('GET', uri);
    final res = await req.close().timeout(timeout);
    await readPrinterHttpBody(res, timeout);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return ConnectionTestResult(
        true,
        'Connected to ${config.hostType.label} (HTTP ${res.statusCode}).',
      );
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      return ConnectionTestResult(
        false,
        'Host reachable at ${uri.host}, but authentication failed (HTTP ${res.statusCode}). Check API key or credentials.',
      );
    }
    return ConnectionTestResult(
      false,
      'Host responded with HTTP ${res.statusCode} at ${uri.path.isEmpty ? '/' : uri.path}.',
    );
  } on SocketException catch (e) {
    return ConnectionTestResult(
      false,
      'Could not reach ${uri.host} (${e.message}). Verify the printer is on the same Wi-Fi network.',
    );
  } on HandshakeException catch (e) {
    return ConnectionTestResult(
      false,
      'TLS handshake failed for ${uri.host}: ${e.message}',
    );
  } catch (e) {
    return ConnectionTestResult(false, 'Connection test failed: $e');
  } finally {
    client.close();
  }
}

/// Printer addresses default to HTTPS and never carry credentials in userinfo.
Uri? parsePrintHostUri(String input) {
  final raw = input.trim();
  if (raw.isEmpty || raw.contains('\\') || raw.contains(RegExp(r'\s'))) {
    return null;
  }
  final hasScheme = RegExp(r'^[A-Za-z][A-Za-z0-9+.-]*://').hasMatch(raw);
  final host = InternetAddress.tryParse(raw)?.type == InternetAddressType.IPv6
      ? '[$raw]'
      : raw;
  final uri = Uri.tryParse(hasScheme ? raw : 'https://$host');
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.host.contains('%') ||
      uri.port < 1 ||
      uri.port > 65535) {
    return null;
  }
  return uri;
}

/// HTTP DNS names are limited to local domains. The API transport also checks
/// resolved addresses and connects directly to the selected local address.
bool isLanHttpUri(Uri uri, {bool requireIp = false}) =>
    uri.scheme == 'http' && isLanPrinterUri(uri, requireIp: requireIp);

bool isLanPrinterUri(Uri uri, {bool requireIp = false}) {
  final address = InternetAddress.tryParse(uri.host);
  if (address != null) return _isLanAddress(address);
  return !requireIp &&
      (uri.host.endsWith('.local') || uri.host.endsWith('.home.arpa'));
}

bool _isLanAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal) return true;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    return (bytes[0] & 0xfe) == 0xfc;
  }
  return bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

/// Shared scheme, origin and authentication policy for printer requests.
class PrinterHttpTransport {
  final PrinterConnectionConfig config;
  final Duration timeout;
  final HttpClient _client;

  PrinterHttpTransport(this.config, this.timeout, {bool lanOnly = false})
    : _client = HttpClient()..connectionTimeout = timeout {
    final base = config.normalizedBaseUri();
    if (base != null && (base.scheme == 'http' || lanOnly)) {
      _client.findProxy = (_) => 'DIRECT';
      _client.connectionFactory = (uri, _, _) async {
        if (uri.origin != base.origin) {
          throw const HttpException(
            'Printer connection left its approved origin.',
          );
        }
        final literal = InternetAddress.tryParse(uri.host);
        final addresses = literal == null
            ? await InternetAddress.lookup(uri.host).timeout(timeout)
            : [literal];
        if (addresses.isEmpty ||
            addresses.any((address) => !_isLanAddress(address))) {
          throw const HttpException(
            'Printer address is outside the local network.',
          );
        }
        return Socket.startConnect(addresses.first, uri.port);
      };
    }
    if (base != null &&
        config.usesDigest &&
        config.username.trim().isNotEmpty) {
      _client.authenticate = (uri, scheme, realm) async {
        if (uri.origin != base.origin ||
            scheme.toLowerCase() != 'digest' ||
            realm == null) {
          return false;
        }
        _client.addCredentials(
          base,
          realm,
          HttpClientDigestCredentials(config.username.trim(), config.password),
        );
        return true;
      };
    }
  }

  Future<HttpClientRequest> open(String method, Uri uri) async {
    if (config.normalizedBaseUri()?.origin != uri.origin ||
        uri.authority.contains('@')) {
      throw const HttpException('Printer request left its approved origin.');
    }
    final request = await _client.openUrl(method, uri).timeout(timeout);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader, 'MobileSlicer/0.4');
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json, */*;q=0.5',
    );
    if (config.usesApiKey && config.apiKey.trim().isNotEmpty) {
      request.headers.set('X-Api-Key', config.apiKey.trim());
    } else if (config.hostType.usesUserPasswordOnly &&
        config.username.trim().isNotEmpty) {
      final basic = base64Encode(
        utf8.encode('${config.username.trim()}:${config.password}'),
      );
      request.headers.set(HttpHeaders.authorizationHeader, 'Basic $basic');
    }
    return request;
  }

  void close() => _client.close(force: true);
}

/// Count bytes after automatic HTTP decompression and stop reading at the limit.
Future<String> readPrinterHttpBody(
  HttpClientResponse response,
  Duration timeout, {
  bool retain = false,
}) async {
  const maxBytes = 4 * 1024 * 1024;
  final body = BytesBuilder(copy: false);
  var size = 0;
  await (() async {
    await for (final chunk in response) {
      size += chunk.length;
      if (size > maxBytes) {
        throw const HttpException('Printer response exceeds 4 MB.');
      }
      if (retain) body.add(chunk);
    }
  })().timeout(timeout);
  return retain ? utf8.decode(body.takeBytes()) : '';
}
