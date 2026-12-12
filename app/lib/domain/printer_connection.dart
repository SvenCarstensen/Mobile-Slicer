import 'dart:convert';
import 'dart:io';

/// Every network print-host type supported by OrcaSlicer 2.5.3 plus native
/// Bambu Lab LAN (Open Bamboo Networking).
enum PrintHostType {
  bambuLan(
    id: 'bambu_lan',
    label: 'Bambu Lab LAN',
    description: 'Local MQTT/FTPS via Open Bamboo Networking',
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

  bool get supportsCaFile =>
      this != PrintHostType.bambuLan &&
      this != PrintHostType.ultimaker &&
      this != PrintHostType.simplyPrint &&
      this != PrintHostType.printer3dOs;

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
  static PrintHostType defaultForVendor(String vendor, {required bool isBambu}) {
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
  final String caFile;
  final bool useWebUiInDeviceTab;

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
    this.caFile = '',
    this.useWebUiInDeviceTab = false,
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
    String? caFile,
    bool? useWebUiInDeviceTab,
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
    caFile: caFile ?? this.caFile,
    useWebUiInDeviceTab: useWebUiInDeviceTab ?? this.useWebUiInDeviceTab,
  );

  /// Validates required connection fields before saving or testing.
  String? validate() {
    final trimmedHost = host.trim();
    if (trimmedHost.isEmpty) {
      return 'Enter a hostname, IP address, or URL.';
    }
    if (hostType == PrintHostType.bambuLan) {
      if (serialNumber.trim().isEmpty) {
        return 'Enter the printer serial number.';
      }
      if (accessCode.trim().isEmpty) {
        return 'Enter the LAN access code.';
      }
      return null;
    }
    final uri = normalizedBaseUri();
    if (uri == null || uri.host.isEmpty) {
      return 'Enter a valid hostname, IP address, or HTTP(S) URL.';
    }
    if (hostType == PrintHostType.prusaLink &&
        authType == PrintHostAuthType.httpDigest &&
        username.trim().isEmpty) {
      return 'Enter a username for HTTP Digest authentication.';
    }
    return null;
  }

  /// Normalizes user-entered IP/host/URL into an HTTP(S) base URI.
  Uri? normalizedBaseUri() {
    var raw = host.trim();
    if (raw.isEmpty) return null;
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    if (uri.host.isEmpty) return null;
    return uri;
  }

  /// Builds the host-specific endpoint URI used by the Test button.
  Uri? testUri() {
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
    final custom = webUiUrl.trim();
    if (custom.isNotEmpty) {
      final raw =
          custom.startsWith('http://') || custom.startsWith('https://')
          ? custom
          : 'http://$custom';
      final uri = Uri.tryParse(raw);
      if (uri != null &&
          (uri.scheme == 'http' || uri.scheme == 'https') &&
          uri.host.isNotEmpty) {
        return uri;
      }
    }
    return normalizedBaseUri();
  }

  Map<String, Object?> toJson() => {
    'hostType': hostType.id,
    'host': host.trim(),
    if (webUiUrl.trim().isNotEmpty) 'webUiUrl': webUiUrl.trim(),
    if (hostType.supportsAuthorizationType) 'authType': authType.id,
    if (apiKey.trim().isNotEmpty) 'apiKey': apiKey.trim(),
    if (username.trim().isNotEmpty) 'username': username.trim(),
    if (password.isNotEmpty) 'password': password,
    if (portOrPrinter.trim().isNotEmpty) 'portOrPrinter': portOrPrinter.trim(),
    if (serialNumber.trim().isNotEmpty) 'serialNumber': serialNumber.trim(),
    if (accessCode.trim().isNotEmpty) 'accessCode': accessCode.trim(),
    if (caFile.trim().isNotEmpty) 'caFile': caFile.trim(),
    if (useWebUiInDeviceTab) 'useWebUiInDeviceTab': true,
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
      accessCode: raw['accessCode'] is String ? raw['accessCode'] as String : '',
      caFile: raw['caFile'] is String ? raw['caFile'] as String : '',
      useWebUiInDeviceTab: raw['useWebUiInDeviceTab'] == true,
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

/// Default live Wi-Fi reachability test for both Bambu LAN (TCP/8883) and
/// OrcaSlicer HTTP/HTTPS print hosts.
Future<ConnectionTestResult> testPrinterConnection(
  PrinterConnectionConfig config,
) async {
  final validation = config.validate();
  if (validation != null) return ConnectionTestResult(false, validation);

  if (config.hostType == PrintHostType.bambuLan) {
    final host = config.host.trim();
    try {
      final socket = await Socket.connect(
        host,
        8883,
        timeout: const Duration(seconds: 5),
      );
      await socket.close();
      return ConnectionTestResult(
        true,
        'Bambu Lab LAN port 8883 is reachable at $host. Save and connect in the Device tab.',
      );
    } on SocketException catch (e) {
      return ConnectionTestResult(
        false,
        'Could not reach $host:8883 (${e.message}). Check Wi-Fi and LAN mode.',
      );
    } catch (e) {
      return ConnectionTestResult(false, 'Connection test failed: $e');
    }
  }

  final uri = config.testUri();
  if (uri == null) {
    return const ConnectionTestResult(false, 'Invalid host URL.');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 5));
    req.headers.set(HttpHeaders.userAgentHeader, 'OrcaSlicerMobile/0.4');
    if (config.hostType.supportsApiKey &&
        (!config.hostType.supportsAuthorizationType ||
            config.authType == PrintHostAuthType.apiKey) &&
        config.apiKey.trim().isNotEmpty) {
      req.headers.set('X-Api-Key', config.apiKey.trim());
    } else if (config.username.trim().isNotEmpty) {
      final basic = base64Encode(
        utf8.encode('${config.username.trim()}:${config.password}'),
      );
      req.headers.set(HttpHeaders.authorizationHeader, 'Basic $basic');
    }
    final res = await req.close().timeout(const Duration(seconds: 5));
    await res.drain<void>();
    if (res.statusCode >= 200 && res.statusCode < 400) {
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
    client.close(force: true);
  }
}
