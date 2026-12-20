import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../domain/printer_connection.dart';

/// A single G-code file reported by a network print host.
class PrintHostFile {
  final String name;
  final int? sizeBytes;
  final DateTime? modified;

  const PrintHostFile({required this.name, this.sizeBytes, this.modified});
}

/// Result of a live telemetry & info query against a configured print host.
class PrintHostSnapshot {
  final PrintHostType hostType;
  final bool reachable;
  final bool authFailed;
  final String statusLabel;
  final String? statusDetail;
  final String? firmwareName;
  final String? firmwareVersion;
  final String? serverVersion;
  final String? hostname;
  final String? klippyState;
  final double? nozzleTemp;
  final double? nozzleTarget;

  /// Per-toolhead temperatures keyed by 0-based toolhead index (`0` = T0, `1` = T1, …).
  final Map<int, ({double temp, double? target})> extruderTemps;
  final double? bedTemp;
  final double? bedTarget;
  final double? chamberTemp;
  final double? fanPercent;
  final double? speedFactorPercent;
  final double? flowFactorPercent;
  final String? printState;
  final String? jobName;
  final String? jobId;
  final double? progressPercent;
  final int? printDurationSeconds;
  final int? timeRemainingSeconds;
  final int? currentLayer;
  final int? totalLayers;
  final List<PrintHostFile> files;
  final Map<String, String> extraInfo;
  final DateTime fetchedAt;

  PrintHostSnapshot({
    required this.hostType,
    required this.reachable,
    this.authFailed = false,
    required this.statusLabel,
    this.statusDetail,
    this.firmwareName,
    this.firmwareVersion,
    this.serverVersion,
    this.hostname,
    this.klippyState,
    this.nozzleTemp,
    this.nozzleTarget,
    this.extruderTemps = const {},
    this.bedTemp,
    this.bedTarget,
    this.chamberTemp,
    this.fanPercent,
    this.speedFactorPercent,
    this.flowFactorPercent,
    this.printState,
    this.jobName,
    this.jobId,
    this.progressPercent,
    this.printDurationSeconds,
    this.timeRemainingSeconds,
    this.currentLayer,
    this.totalLayers,
    this.files = const [],
    this.extraInfo = const {},
    DateTime? fetchedAt,
  }) : fetchedAt = fetchedAt ?? DateTime.now();

  bool get isPrinting =>
      printState == 'printing' ||
      printState == 'preparing' ||
      printState == 'resuming';

  bool get isPaused => printState == 'paused';

  bool get isActiveJob => isPrinting || isPaused;
}

/// Result of a control action or G-code upload sent to a network print host.
class PrintHostActionResult {
  final bool ok;
  final String message;

  const PrintHostActionResult(this.ok, this.message);
}

typedef U1ToolheadFilament = ({int toolhead, String material, String colorHex});

/// Live HTTP client for OrcaSlicer network print hosts (Moonraker/Klipper,
/// OctoPrint, PrusaLink, Duet, UltiMaker, Repetier, Obico, etc.).
class PrintHostClient {
  final Duration timeout;

  const PrintHostClient({this.timeout = const Duration(seconds: 5)});

  /// Queries status, telemetry, firmware info, and recent files for [config].
  Future<PrintHostSnapshot> fetchStatus(PrinterConnectionConfig config) async {
    final base = config.normalizedBaseUri();
    if (base == null) {
      return PrintHostSnapshot(
        hostType: config.hostType,
        reachable: false,
        statusLabel: 'Not configured',
        statusDetail:
            config.validate() ??
            'Enter a valid host address in Wi-Fi settings.',
      );
    }
    return switch (config.hostType) {
      PrintHostType.moonraker => _fetchMoonraker(config, base),
      PrintHostType.octoprint => _fetchOctoPrint(config, base),
      PrintHostType.prusaLink => _fetchPrusaLink(config, base),
      PrintHostType.duet => _fetchDuet(config, base),
      _ => _fetchGenericHost(config, base),
    };
  }

  /// Sends a host-appropriate control command (`pause`, `resume`, `cancel`,
  /// `home`, `emergency_stop`, `firmware_restart`, `host_restart`, `gcode`,
  /// or `start_file`).
  Future<PrintHostActionResult> sendCommand(
    PrinterConnectionConfig config,
    String action, {
    String? gcode,
    String? filename,
    String? jobId,
  }) async {
    final base = config.normalizedBaseUri();
    if (base == null) {
      return PrintHostActionResult(
        false,
        config.validate() ?? 'Invalid printer host URL.',
      );
    }
    try {
      return switch (config.hostType) {
        PrintHostType.moonraker => await _sendMoonrakerCommand(
          config,
          base,
          action,
          gcode: gcode,
          filename: filename,
        ),
        PrintHostType.octoprint => await _sendOctoPrintCommand(
          config,
          base,
          action,
          gcode: gcode,
          filename: filename,
        ),
        PrintHostType.prusaLink => await _sendPrusaLinkCommand(
          config,
          base,
          action,
          jobId: jobId,
        ),
        PrintHostType.duet => await _sendDuetCommand(
          config,
          base,
          action,
          gcode: gcode,
        ),
        _ => PrintHostActionResult(
          false,
          'Direct "$action" control is not exposed by the ${config.hostType.label} API. Use the Web UI tab instead.',
        ),
      };
    } catch (e) {
      return PrintHostActionResult(false, 'Command failed: $e');
    }
  }

  /// Uploads a sliced G-code file to hosts supporting HTTP upload and
  /// optionally starts printing immediately.
  Future<PrintHostActionResult> uploadGcode(
    PrinterConnectionConfig config,
    String filePath,
    String fileName, {
    bool startPrint = false,
  }) async {
    final base = config.normalizedBaseUri();
    if (base == null) {
      return PrintHostActionResult(
        false,
        config.validate() ?? 'Invalid printer host URL.',
      );
    }
    final file = File(filePath);
    if (!await file.exists()) {
      return const PrintHostActionResult(
        false,
        'Sliced G-code file is no longer available. Slice the plate again.',
      );
    }
    final safeName = _sanitizeFileName(fileName);
    try {
      return switch (config.hostType) {
        PrintHostType.moonraker => await _uploadMultipart(
          config,
          base.resolve('/server/files/upload'),
          file,
          safeName,
          fields: {'root': 'gcodes', if (startPrint) 'print': 'true'},
          successLabel: startPrint
              ? 'Uploaded $safeName to Moonraker and started print.'
              : 'Uploaded $safeName to Moonraker.',
        ),
        PrintHostType.octoprint => await _uploadMultipart(
          config,
          base.resolve('/api/files/local'),
          file,
          safeName,
          fields: {'select': 'true', 'print': startPrint ? 'true' : 'false'},
          successLabel: startPrint
              ? 'Uploaded $safeName to OctoPrint and started print.'
              : 'Uploaded $safeName to OctoPrint.',
        ),
        PrintHostType.prusaLink => await _uploadPrusaLink(
          config,
          base,
          file,
          safeName,
          startPrint: startPrint,
        ),
        PrintHostType.duet => await _uploadDuet(
          config,
          base,
          file,
          safeName,
          startPrint: startPrint,
        ),
        _ => PrintHostActionResult(
          false,
          'Direct G-code upload is not implemented for ${config.hostType.label}. Use the Web UI tab or export G-code.',
        ),
      };
    } catch (e) {
      return PrintHostActionResult(false, 'Upload failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Moonraker / Klipper
  // ---------------------------------------------------------------------------

  /// Returns loaded U1 filaments in physical toolhead order (T0–T3).
  /// Null indicates that Moonraker did not return a complete U1 snapshot.
  Future<List<U1ToolheadFilament>?> fetchU1Filaments(
    PrinterConnectionConfig config,
  ) async {
    if (!config.canReadU1Filaments) return null;
    final base = config.normalizedBaseUri()!;
    final response = await _getJson(
      config,
      base.resolve(
        '/printer/objects/query?print_task_config=filament_type,filament_color_rgba,filament_exist',
      ),
      lanOnly: true,
    );
    if (response.error != null) return null;
    final result = _asMap(response.json?['result']);
    final eventTime = result['eventtime'];
    if (eventTime is! num || !eventTime.isFinite || eventTime < 0) return null;
    final status = _asMap(result['status']);
    final state = _asMap(status['print_task_config']);
    final types = state['filament_type'];
    final colors = state['filament_color_rgba'];
    final loaded = state['filament_exist'];
    const toolheads = 4;
    if (types is! List ||
        colors is! List ||
        loaded is! List ||
        types.length != toolheads ||
        colors.length != toolheads ||
        loaded.length != toolheads) {
      return null;
    }

    // The firmware indexes these arrays by physical head. Its separate
    // extruder_map_table maps logical G-code channels to physical heads.
    final rgba = RegExp(r'^[0-9a-fA-F]{8}$');
    final filaments = <U1ToolheadFilament>[];
    for (var toolhead = 0; toolhead < toolheads; toolhead++) {
      if (loaded[toolhead] is! bool) return null;
      if (loaded[toolhead] == false) continue;
      final rawMaterial = types[toolhead];
      if (rawMaterial is! String || rawMaterial.trim().isEmpty) return null;
      final material = rawMaterial.trim().toUpperCase();
      if (material == 'NONE') continue;
      final color = colors[toolhead];
      if (color is! String || !rgba.hasMatch(color)) return null;
      filaments.add((
        toolhead: toolhead,
        material: material,
        colorHex: '#${color.substring(0, 6).toUpperCase()}',
      ));
    }
    return List.unmodifiable(filaments);
  }

  Future<PrintHostSnapshot> _fetchMoonraker(
    PrinterConnectionConfig config,
    Uri base,
  ) async {
    final serverRes = await _getJson(config, base.resolve('/server/info'));
    if (serverRes.error != null) {
      return PrintHostSnapshot(
        hostType: PrintHostType.moonraker,
        reachable: false,
        authFailed: serverRes.statusCode == 401 || serverRes.statusCode == 403,
        statusLabel: serverRes.statusCode == 401 || serverRes.statusCode == 403
            ? 'Authentication failed'
            : 'Offline',
        statusDetail: serverRes.error,
      );
    }

    final serverResult = _asMap(serverRes.json?['result']);
    final klippyState = _asString(serverResult['klippy_state']);
    final klippyConnected = serverResult['klippy_connected'] == true;
    final moonrakerVersion = _asString(serverResult['moonraker_version']);
    final components = (serverResult['components'] as List?)
        ?.whereType<String>()
        .toList();

    final printerFuture = _getJson(config, base.resolve('/printer/info'));
    final objectsFuture = _getJson(
      config,
      base.resolve(
        '/printer/objects/query?heater_bed&extruder&extruder1&extruder2&extruder3&extruder4&extruder5&print_stats&virtual_sdcard&display_status&gcode_move&fan',
      ),
    );
    final filesFuture = _getJson(
      config,
      base.resolve('/server/files/list?root=gcodes'),
    );

    final printerRes = await printerFuture;
    final objectsRes = await objectsFuture;
    final filesRes = await filesFuture;

    final printerResult = _asMap(printerRes.json?['result']);
    final statusObj = _asMap(_asMap(objectsRes.json?['result'])['status']);

    final extruder = _asMap(statusObj['extruder']);
    final extruderTemps = <int, ({double temp, double? target})>{};
    for (var i = 0; i < 6; i++) {
      final key = i == 0 ? 'extruder' : 'extruder$i';
      final obj = _asMap(statusObj[key]);
      final t = _asDouble(obj['temperature']);
      if (t != null) {
        extruderTemps[i] = (temp: t, target: _asDouble(obj['target']));
      }
    }
    final heaterBed = _asMap(statusObj['heater_bed']);
    final printStats = _asMap(statusObj['print_stats']);
    final printStatsInfo = _asMap(printStats['info']);
    final virtualSd = _asMap(statusObj['virtual_sdcard']);
    final displayStatus = _asMap(statusObj['display_status']);
    final gcodeMove = _asMap(statusObj['gcode_move']);
    final fan = _asMap(statusObj['fan']);

    final rawPrintState = _asString(printStats['state'])?.toLowerCase();
    final printState = _normalizePrintState(rawPrintState);
    final rawProgress =
        _asDouble(virtualSd['progress']) ??
        _asDouble(displayStatus['progress']);
    final progressPct = rawProgress != null
        ? (rawProgress <= 1.0 ? rawProgress * 100.0 : rawProgress).clamp(
            0.0,
            100.0,
          )
        : null;

    final durationSec = _asDouble(printStats['print_duration'])?.round();
    int? remainingSec;
    if (durationSec != null &&
        durationSec > 0 &&
        progressPct != null &&
        progressPct > 1.0 &&
        progressPct < 100.0) {
      final totalEst = durationSec / (progressPct / 100.0);
      remainingSec = (totalEst - durationSec).round().clamp(0, 86400 * 30);
    }

    final rawFiles = filesRes.json?['result'];
    final parsedFiles = <PrintHostFile>[];
    if (rawFiles is List) {
      for (final item in rawFiles) {
        if (item is! Map) continue;
        final path = _asString(item['path']);
        if (path == null || path.isEmpty) continue;
        final modifiedSec = _asDouble(item['modified']);
        parsedFiles.add(
          PrintHostFile(
            name: path,
            sizeBytes: _asInt(item['size']),
            modified: modifiedSec != null
                ? DateTime.fromMillisecondsSinceEpoch(
                    (modifiedSec * 1000).round(),
                  )
                : null,
          ),
        );
      }
      parsedFiles.sort((a, b) {
        final bm = b.modified?.millisecondsSinceEpoch ?? 0;
        final am = a.modified?.millisecondsSinceEpoch ?? 0;
        return bm.compareTo(am);
      });
    }

    final effectiveKlippy =
        _asString(printerResult['state']) ?? klippyState ?? 'unknown';
    final stateMessage =
        _asString(printerResult['state_message']) ??
        _asString(displayStatus['message']);
    final statusLabel = _klipperStatusLabel(effectiveKlippy, printState);

    final extra = <String, String>{};
    extra['Klippy state'] = effectiveKlippy;
    extra['Klippy connected'] = klippyConnected ? 'Yes' : 'No';
    if (moonrakerVersion != null) {
      extra['Moonraker'] = moonrakerVersion;
    }
    final cpuInfo = _asString(printerResult['cpu_info']);
    if (cpuInfo != null && cpuInfo.isNotEmpty) {
      extra['Host CPU'] = cpuInfo;
    }
    if (components != null && components.isNotEmpty) {
      final highlight = components.take(8).join(', ');
      extra['Moonraker modules'] = components.length > 8
          ? '$highlight (+${components.length - 8})'
          : highlight;
    }

    return PrintHostSnapshot(
      hostType: PrintHostType.moonraker,
      reachable: true,
      statusLabel: statusLabel,
      statusDetail: stateMessage,
      firmwareName: 'Klipper',
      firmwareVersion: _asString(printerResult['software_version']),
      serverVersion: moonrakerVersion,
      hostname: _asString(printerResult['hostname']),
      klippyState: effectiveKlippy,
      nozzleTemp: _asDouble(extruder['temperature']),
      nozzleTarget: _asDouble(extruder['target']),
      extruderTemps: extruderTemps,
      bedTemp: _asDouble(heaterBed['temperature']),
      bedTarget: _asDouble(heaterBed['target']),
      fanPercent: _scaleRatioToPercent(_asDouble(fan['speed'])),
      speedFactorPercent: _scaleRatioToPercent(
        _asDouble(gcodeMove['speed_factor']),
      ),
      flowFactorPercent: _scaleRatioToPercent(
        _asDouble(gcodeMove['extrude_factor']),
      ),
      printState: printState,
      jobName: _nonEmpty(_asString(printStats['filename'])),
      progressPercent: progressPct,
      printDurationSeconds: durationSec,
      timeRemainingSeconds: remainingSec,
      currentLayer: _asInt(printStatsInfo['current_layer']),
      totalLayers: _asInt(printStatsInfo['total_layer']),
      files: parsedFiles.take(15).toList(),
      extraInfo: extra,
    );
  }

  Future<PrintHostActionResult> _sendMoonrakerCommand(
    PrinterConnectionConfig config,
    Uri base,
    String action, {
    String? gcode,
    String? filename,
  }) async {
    late final Uri endpoint;
    late final String label;
    switch (action) {
      case 'pause':
        endpoint = base.resolve('/printer/print/pause');
        label = 'Paused Klipper print.';
      case 'resume':
        endpoint = base.resolve('/printer/print/resume');
        label = 'Resumed Klipper print.';
      case 'cancel':
        endpoint = base.resolve('/printer/print/cancel');
        label = 'Cancelled Klipper print.';
      case 'emergency_stop':
        endpoint = base.resolve('/printer/emergency_stop');
        label = 'Sent Klipper Emergency Stop (M112).';
      case 'firmware_restart':
        endpoint = base.resolve('/printer/firmware_restart');
        label = 'Requested Klipper Firmware Restart.';
      case 'host_restart':
        endpoint = base.resolve('/printer/restart');
        label = 'Requested Klipper Host Restart.';
      case 'home':
        endpoint = base.resolve('/printer/gcode/script?script=G28');
        label = 'Sent Home All Axes (G28).';
      case 'gcode':
        final cmd = gcode?.trim() ?? '';
        if (cmd.isEmpty) {
          return const PrintHostActionResult(false, 'Enter a G-code command.');
        }
        endpoint = base.resolve(
          '/printer/gcode/script?script=${Uri.encodeQueryComponent(cmd)}',
        );
        label = 'Sent G-code: $cmd';
      case 'start_file':
        final file = filename?.trim() ?? '';
        if (file.isEmpty) {
          return const PrintHostActionResult(false, 'Select a file to print.');
        }
        endpoint = base.resolve(
          '/printer/print/start?filename=${Uri.encodeQueryComponent(file)}',
        );
        label = 'Started printing $file.';
      default:
        return PrintHostActionResult(false, 'Unsupported action: $action');
    }
    final res = await _postJson(config, endpoint);
    if (res.error != null) {
      return PrintHostActionResult(false, res.error!);
    }
    return PrintHostActionResult(true, label);
  }

  // ---------------------------------------------------------------------------
  // OctoPrint / OctoKlipper
  // ---------------------------------------------------------------------------

  Future<PrintHostSnapshot> _fetchOctoPrint(
    PrinterConnectionConfig config,
    Uri base,
  ) async {
    final versionRes = await _getJson(config, base.resolve('/api/version'));
    if (versionRes.error != null) {
      return PrintHostSnapshot(
        hostType: PrintHostType.octoprint,
        reachable: false,
        authFailed:
            versionRes.statusCode == 401 || versionRes.statusCode == 403,
        statusLabel:
            versionRes.statusCode == 401 || versionRes.statusCode == 403
            ? 'Authentication failed'
            : 'Offline',
        statusDetail: versionRes.error,
      );
    }

    final printerFuture = _getJson(config, base.resolve('/api/printer'));
    final jobFuture = _getJson(config, base.resolve('/api/job'));
    final filesFuture = _getJson(config, base.resolve('/api/files/local'));

    final printerRes = await printerFuture;
    final jobRes = await jobFuture;
    final filesRes = await filesFuture;

    final temp = _asMap(printerRes.json?['temperature']);
    final tool0 = _asMap(temp['tool0']);
    final octoExtruderTemps = <int, ({double temp, double? target})>{};
    for (var i = 0; i < 6; i++) {
      final tMap = _asMap(temp['tool$i']);
      final actual = _asDouble(tMap['actual']);
      if (actual != null) {
        octoExtruderTemps[i] = (
          temp: actual,
          target: _asDouble(tMap['target']),
        );
      }
    }
    final bed = _asMap(temp['bed']);
    final chamber = _asMap(temp['chamber']);
    final stateMap = _asMap(printerRes.json?['state']);
    final stateText =
        _asString(stateMap['text']) ?? _asString(jobRes.json?['state']);

    final job = _asMap(jobRes.json?['job']);
    final jobFile = _asMap(job['file']);
    final progress = _asMap(jobRes.json?['progress']);

    final files = <PrintHostFile>[];
    final rawFiles = filesRes.json?['files'];
    if (rawFiles is List) {
      for (final f in rawFiles) {
        if (f is! Map || f['type'] == 'folder') continue;
        final name = _asString(f['path']) ?? _asString(f['name']);
        if (name == null || name.isEmpty) continue;
        final dateSec = _asDouble(f['date']);
        files.add(
          PrintHostFile(
            name: name,
            sizeBytes: _asInt(f['size']),
            modified: dateSec != null
                ? DateTime.fromMillisecondsSinceEpoch((dateSec * 1000).round())
                : null,
          ),
        );
      }
    }

    final apiVer = _asString(versionRes.json?['api']);
    final serverVer = _asString(versionRes.json?['server']);
    final serverText = _asString(versionRes.json?['text']);
    final extra = <String, String>{
      'OctoPrint API': ?apiVer,
      'Server': ?serverText,
    };

    return PrintHostSnapshot(
      hostType: PrintHostType.octoprint,
      reachable: true,
      statusLabel: stateText ?? 'Connected',
      statusDetail: printerRes.statusCode == 409
          ? 'OctoPrint server is online, printer is not operational.'
          : null,
      firmwareName: 'OctoPrint',
      firmwareVersion: serverVer,
      serverVersion: apiVer,
      nozzleTemp: _asDouble(tool0['actual']),
      nozzleTarget: _asDouble(tool0['target']),
      extruderTemps: octoExtruderTemps,
      bedTemp: _asDouble(bed['actual']),
      bedTarget: _asDouble(bed['target']),
      chamberTemp: _asDouble(chamber['actual']),
      printState: _normalizePrintState(stateText?.toLowerCase()),
      jobName: _nonEmpty(
        _asString(jobFile['display']) ?? _asString(jobFile['name']),
      ),
      progressPercent: _asDouble(progress['completion'])?.clamp(0.0, 100.0),
      printDurationSeconds: _asDouble(progress['printTime'])?.round(),
      timeRemainingSeconds: _asDouble(progress['printTimeLeft'])?.round(),
      files: files.take(15).toList(),
      extraInfo: extra,
    );
  }

  Future<PrintHostActionResult> _sendOctoPrintCommand(
    PrinterConnectionConfig config,
    Uri base,
    String action, {
    String? gcode,
    String? filename,
  }) async {
    late final Uri endpoint;
    late final Map<String, Object?> payload;
    late final String label;
    switch (action) {
      case 'pause':
        endpoint = base.resolve('/api/job');
        payload = {'command': 'pause', 'action': 'pause'};
        label = 'Paused print job.';
      case 'resume':
        endpoint = base.resolve('/api/job');
        payload = {'command': 'pause', 'action': 'resume'};
        label = 'Resumed print job.';
      case 'cancel':
        endpoint = base.resolve('/api/job');
        payload = {'command': 'cancel'};
        label = 'Cancelled print job.';
      case 'home':
        endpoint = base.resolve('/api/printer/printhead');
        payload = {
          'command': 'home',
          'axes': ['x', 'y', 'z'],
        };
        label = 'Sent Home All Axes.';
      case 'emergency_stop':
        endpoint = base.resolve('/api/printer/command');
        payload = {'command': 'M112'};
        label = 'Sent Emergency Stop (M112).';
      case 'gcode':
        final cmd = gcode?.trim() ?? '';
        if (cmd.isEmpty) {
          return const PrintHostActionResult(false, 'Enter a G-code command.');
        }
        endpoint = base.resolve('/api/printer/command');
        payload = {'command': cmd};
        label = 'Sent G-code: $cmd';
      case 'start_file':
        final file = filename?.trim() ?? '';
        if (file.isEmpty) {
          return const PrintHostActionResult(false, 'Select a file to print.');
        }
        endpoint = base.resolve(
          '/api/files/local/${Uri.encodeComponent(file)}',
        );
        payload = {'command': 'select', 'print': true};
        label = 'Started printing $file.';
      default:
        return PrintHostActionResult(false, 'Unsupported action: $action');
    }
    final res = await _postJson(config, endpoint, body: payload);
    if (res.error != null) {
      return PrintHostActionResult(false, res.error!);
    }
    return PrintHostActionResult(true, label);
  }

  // ---------------------------------------------------------------------------
  // PrusaLink
  // ---------------------------------------------------------------------------

  Future<PrintHostSnapshot> _fetchPrusaLink(
    PrinterConnectionConfig config,
    Uri base,
  ) async {
    final versionRes = await _getJson(config, base.resolve('/api/version'));
    if (versionRes.error != null) {
      return PrintHostSnapshot(
        hostType: PrintHostType.prusaLink,
        reachable: false,
        authFailed:
            versionRes.statusCode == 401 || versionRes.statusCode == 403,
        statusLabel:
            versionRes.statusCode == 401 || versionRes.statusCode == 403
            ? 'Authentication failed'
            : 'Offline',
        statusDetail: versionRes.error,
      );
    }

    final statusRes = await _getJson(config, base.resolve('/api/v1/status'));
    final printer = _asMap(statusRes.json?['printer']);
    final job = _asMap(statusRes.json?['job']);

    final rawState = _asString(printer['state']);
    final extra = <String, String>{
      if (_asString(versionRes.json?['api']) != null)
        'PrusaLink API': _asString(versionRes.json?['api'])!,
      if (_asString(versionRes.json?['text']) != null)
        'Server': _asString(versionRes.json?['text'])!,
      'Auth mode': config.authType.label,
    };

    return PrintHostSnapshot(
      hostType: PrintHostType.prusaLink,
      reachable: true,
      statusLabel: rawState ?? 'Online',
      firmwareName: 'PrusaLink',
      firmwareVersion: _asString(versionRes.json?['server']),
      serverVersion: _asString(versionRes.json?['api']),
      hostname: _asString(versionRes.json?['hostname']),
      nozzleTemp: _asDouble(printer['temp_nozzle']),
      nozzleTarget: _asDouble(printer['target_nozzle']),
      bedTemp: _asDouble(printer['temp_bed']),
      bedTarget: _asDouble(printer['target_bed']),
      speedFactorPercent: _asDouble(printer['speed']),
      flowFactorPercent: _asDouble(printer['flow']),
      printState: _normalizePrintState(rawState?.toLowerCase()),
      jobId: job['id']?.toString(),
      progressPercent: _asDouble(job['progress'])?.clamp(0.0, 100.0),
      printDurationSeconds: _asInt(job['time_printing']),
      timeRemainingSeconds: _asInt(job['time_remaining']),
      extraInfo: extra,
    );
  }

  Future<PrintHostActionResult> _sendPrusaLinkCommand(
    PrinterConnectionConfig config,
    Uri base,
    String action, {
    String? jobId,
  }) async {
    final id = jobId?.trim() ?? '';
    if (id.isEmpty) {
      return const PrintHostActionResult(
        false,
        'No active PrusaLink job ID is available.',
      );
    }
    final client = PrinterHttpTransport(config, timeout);
    try {
      late final HttpClientRequest req;
      late final String label;
      switch (action) {
        case 'pause':
          req = await client.open('PUT', base.resolve('/api/v1/job/$id/pause'));
          label = 'Paused PrusaLink job #$id.';
        case 'resume':
          req = await client.open(
            'PUT',
            base.resolve('/api/v1/job/$id/resume'),
          );
          label = 'Resumed PrusaLink job #$id.';
        case 'cancel':
          req = await client.open('DELETE', base.resolve('/api/v1/job/$id'));
          label = 'Cancelled PrusaLink job #$id.';
        default:
          return PrintHostActionResult(
            false,
            'Action "$action" is not supported by PrusaLink API.',
          );
      }
      final res = await req.close().timeout(timeout);
      await readPrinterHttpBody(res, timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return PrintHostActionResult(true, label);
      }
      return PrintHostActionResult(
        false,
        'PrusaLink returned HTTP ${res.statusCode}.',
      );
    } finally {
      client.close();
    }
  }

  Future<PrintHostActionResult> _uploadPrusaLink(
    PrinterConnectionConfig config,
    Uri base,
    File file,
    String safeName, {
    required bool startPrint,
  }) async {
    final client = PrinterHttpTransport(config, timeout);
    try {
      final bytes = await file.readAsBytes();
      if (config.usesDigest) {
        final challenge = await client.open(
          'GET',
          base.resolve(config.hostType.testPath),
        );
        final probe = await challenge.close().timeout(timeout);
        await readPrinterHttpBody(probe, timeout);
        if (probe.statusCode < 200 || probe.statusCode >= 300) {
          return PrintHostActionResult(
            false,
            'PrusaLink authentication failed (HTTP ${probe.statusCode}).',
          );
        }
      }
      final req = await client.open(
        'PUT',
        base.resolve('/api/v1/files/usb/${Uri.encodeComponent(safeName)}'),
      );
      req.headers.contentType = ContentType.binary;
      req.headers.contentLength = bytes.length;
      req.headers.set('Overwrite', '?1');
      if (startPrint) {
        req.headers.set('Print-After-Upload', '?1');
      }
      req.add(bytes);
      final res = await req.close().timeout(const Duration(seconds: 30));
      await readPrinterHttpBody(res, timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return PrintHostActionResult(
          true,
          startPrint
              ? 'Uploaded $safeName to PrusaLink and started print.'
              : 'Uploaded $safeName to PrusaLink.',
        );
      }
      return PrintHostActionResult(
        false,
        'PrusaLink upload returned HTTP ${res.statusCode}.',
      );
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------------------
  // Duet / RepRapFirmware
  // ---------------------------------------------------------------------------

  Future<PrintHostSnapshot> _fetchDuet(
    PrinterConnectionConfig config,
    Uri base,
  ) async {
    var statusRes = await _getJson(config, base.resolve('/rr_status?type=3'));
    if (statusRes.error != null) {
      statusRes = await _getJson(config, base.resolve('/rr_status?type=1'));
    }
    if (statusRes.error != null) {
      return PrintHostSnapshot(
        hostType: PrintHostType.duet,
        reachable: false,
        authFailed: statusRes.statusCode == 401 || statusRes.statusCode == 403,
        statusLabel: statusRes.statusCode == 401 || statusRes.statusCode == 403
            ? 'Authentication failed'
            : 'Offline',
        statusDetail: statusRes.error,
      );
    }

    final data = statusRes.json ?? const <String, dynamic>{};
    final code = _asString(data['status']) ?? '';
    final (label, normalizedState) = switch (code) {
      'P' => ('Printing', 'printing'),
      'S' => ('Paused', 'paused'),
      'A' => ('Pausing', 'paused'),
      'R' => ('Resuming', 'printing'),
      'I' => ('Idle', 'standby'),
      'B' => ('Busy', 'preparing'),
      'C' => ('Configuring', 'preparing'),
      'H' => ('Halted', 'error'),
      _ => (code.isEmpty ? 'Online' : code, 'standby'),
    };

    final temps = _asMap(data['temps']);
    final bed = _asMap(temps['bed']);
    final currentList = temps['current'] as List?;
    final activeTools = _asMap(temps['tools'])['active'] as List?;
    final nozzleTemp = currentList != null && currentList.length > 1
        ? _asDouble(currentList[1])
        : null;
    double? nozzleTarget;
    if (activeTools != null && activeTools.isNotEmpty) {
      final firstTool = activeTools.first;
      if (firstTool is List && firstTool.isNotEmpty) {
        nozzleTarget = _asDouble(firstTool.first);
      }
    }

    final params = _asMap(data['params']);
    final timesLeft = _asMap(data['timesLeft']);
    final extra = <String, String>{
      'Firmware': 'RepRapFirmware',
      if (code.isNotEmpty) 'RRF status code': code,
    };

    return PrintHostSnapshot(
      hostType: PrintHostType.duet,
      reachable: true,
      statusLabel: label,
      firmwareName: 'RepRapFirmware',
      nozzleTemp: nozzleTemp,
      nozzleTarget: nozzleTarget,
      bedTemp: _asDouble(bed['current']),
      bedTarget: _asDouble(bed['active']),
      speedFactorPercent: _asDouble(params['speedFactor']),
      printState: normalizedState,
      progressPercent: _asDouble(data['fractionPrinted'])?.clamp(0.0, 100.0),
      printDurationSeconds: _asInt(data['printDuration']),
      timeRemainingSeconds: _asInt(timesLeft['file']),
      currentLayer: _asInt(data['currentLayer']),
      extraInfo: extra,
    );
  }

  Future<PrintHostActionResult> _sendDuetCommand(
    PrinterConnectionConfig config,
    Uri base,
    String action, {
    String? gcode,
  }) async {
    final cmd = switch (action) {
      'pause' => 'M25',
      'resume' => 'M24',
      'cancel' => 'M0',
      'home' => 'G28',
      'emergency_stop' => 'M112',
      'gcode' => gcode?.trim() ?? '',
      _ => '',
    };
    if (cmd.isEmpty) {
      return PrintHostActionResult(false, 'Unsupported Duet action: $action');
    }
    final res = await _getJson(
      config,
      base.resolve('/rr_gcode?gcode=${Uri.encodeQueryComponent(cmd)}'),
    );
    if (res.error != null) {
      return PrintHostActionResult(false, res.error!);
    }
    return PrintHostActionResult(true, 'Sent RepRapFirmware command: $cmd');
  }

  Future<PrintHostActionResult> _uploadDuet(
    PrinterConnectionConfig config,
    Uri base,
    File file,
    String safeName, {
    required bool startPrint,
  }) async {
    final client = PrinterHttpTransport(config, timeout);
    try {
      final bytes = await file.readAsBytes();
      final req = await client.open(
        'POST',
        base.resolve(
          '/rr_upload?name=${Uri.encodeQueryComponent('0:/gcodes/$safeName')}',
        ),
      );
      req.headers.contentType = ContentType.binary;
      req.headers.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(const Duration(seconds: 30));
      await readPrinterHttpBody(res, timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return PrintHostActionResult(
          false,
          'Duet upload returned HTTP ${res.statusCode}.',
        );
      }
      if (startPrint) {
        return await _sendDuetCommand(
          config,
          base,
          'gcode',
          gcode: 'M32 "0:/gcodes/$safeName"',
        );
      }
      return PrintHostActionResult(true, 'Uploaded $safeName to Duet.');
    } finally {
      client.close();
    }
  }

  // ---------------------------------------------------------------------------
  // Generic OrcaSlicer Print Hosts (UltiMaker, PrusaConnect, Repetier, Obico,
  // CrealityPrint, Flashforge, Elegoo Link, ESP3D, MKS, AstroBox, FlashAir,
  // SimplyPrint, 3DPrinterOS)
  // ---------------------------------------------------------------------------

  Future<PrintHostSnapshot> _fetchGenericHost(
    PrinterConnectionConfig config,
    Uri base,
  ) async {
    final uri = config.testUri() ?? base;
    final res = await _getJson(config, uri, allowNonJson: true);
    if (res.error != null) {
      return PrintHostSnapshot(
        hostType: config.hostType,
        reachable: false,
        authFailed: res.statusCode == 401 || res.statusCode == 403,
        statusLabel: res.statusCode == 401 || res.statusCode == 403
            ? 'Authentication failed'
            : 'Offline',
        statusDetail: res.error,
      );
    }

    final json = res.json;
    final extra = <String, String>{
      'Endpoint': uri.toString(),
      if (res.statusCode != null) 'HTTP status': '${res.statusCode}',
    };
    String? fwVersion;
    String? hostname;

    if (json != null) {
      fwVersion =
          _asString(json['firmware']) ??
          _asString(json['server']) ??
          _asString(json['version']);
      hostname =
          _asString(json['name']) ??
          _asString(json['hostname']) ??
          _asString(json['variant']);
      for (final key in const [
        'name',
        'variant',
        'firmware',
        'version',
        'api',
        'text',
        'guid',
      ]) {
        final v = _asString(json[key]);
        if (v != null && v.isNotEmpty) {
          extra[_capitalize(key)] = v;
        }
      }
    }

    return PrintHostSnapshot(
      hostType: config.hostType,
      reachable: true,
      statusLabel: 'Online',
      statusDetail: '${config.hostType.label} responded on ${uri.host}.',
      firmwareName: config.hostType.label,
      firmwareVersion: fwVersion,
      hostname: hostname,
      extraInfo: extra,
    );
  }

  // ---------------------------------------------------------------------------
  // Shared HTTP helpers
  // ---------------------------------------------------------------------------

  Future<_JsonResponse> _getJson(
    PrinterConnectionConfig config,
    Uri uri, {
    bool allowNonJson = false,
    bool lanOnly = false,
  }) async {
    final client = PrinterHttpTransport(config, timeout, lanOnly: lanOnly);
    try {
      final req = await client.open('GET', uri);
      final res = await req.close().timeout(timeout);
      final body = await readPrinterHttpBody(res, timeout, retain: true);
      if (res.statusCode == 401 || res.statusCode == 403) {
        return _JsonResponse(
          statusCode: res.statusCode,
          error:
              'Authentication failed (HTTP ${res.statusCode}). Check API key or credentials.',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return _JsonResponse(
          statusCode: res.statusCode,
          error: 'Host returned HTTP ${res.statusCode} for ${uri.path}.',
        );
      }
      Map<String, dynamic>? decoded;
      if (body.trim().isNotEmpty) {
        try {
          final parsed = jsonDecode(body);
          if (parsed is Map<String, dynamic>) {
            decoded = parsed;
          } else if (parsed is Map) {
            decoded = parsed.cast<String, dynamic>();
          }
        } catch (_) {
          if (!allowNonJson) {
            return _JsonResponse(
              statusCode: res.statusCode,
              error: 'Unexpected non-JSON response from ${uri.host}.',
            );
          }
        }
      }
      return _JsonResponse(statusCode: res.statusCode, json: decoded);
    } on SocketException catch (e) {
      return _JsonResponse(
        error:
            'Could not reach ${uri.host} (${e.message}). Verify the printer is powered on and on the same Wi-Fi network.',
      );
    } on TimeoutException {
      return _JsonResponse(
        error: 'Timed out waiting for ${uri.host} (${timeout.inSeconds}s).',
      );
    } on HandshakeException catch (e) {
      return _JsonResponse(
        error: 'TLS handshake failed for ${uri.host}: ${e.message}',
      );
    } catch (e) {
      return _JsonResponse(error: 'Request failed: $e');
    } finally {
      client.close();
    }
  }

  Future<_JsonResponse> _postJson(
    PrinterConnectionConfig config,
    Uri uri, {
    Map<String, Object?>? body,
  }) async {
    final client = PrinterHttpTransport(config, timeout);
    try {
      final req = await client.open('POST', uri);
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.headers.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(timeout);
      final text = await readPrinterHttpBody(res, timeout, retain: true);
      if (res.statusCode == 401 || res.statusCode == 403) {
        return _JsonResponse(
          statusCode: res.statusCode,
          error: 'Authentication failed (HTTP ${res.statusCode}).',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return _JsonResponse(
          statusCode: res.statusCode,
          error: 'Host returned HTTP ${res.statusCode}: ${_truncate(text)}',
        );
      }
      return _JsonResponse(statusCode: res.statusCode);
    } on SocketException catch (e) {
      return _JsonResponse(
        error: 'Could not reach ${uri.host} (${e.message}).',
      );
    } on TimeoutException {
      return _JsonResponse(error: 'Timed out waiting for ${uri.host}.');
    } finally {
      client.close();
    }
  }

  Future<PrintHostActionResult> _uploadMultipart(
    PrinterConnectionConfig config,
    Uri endpoint,
    File file,
    String safeName, {
    required Map<String, String> fields,
    required String successLabel,
  }) async {
    final client = PrinterHttpTransport(config, timeout);
    try {
      final boundary =
          '----MobileSlicer${DateTime.now().microsecondsSinceEpoch}';
      final builder = BytesBuilder(copy: false);
      for (final entry in fields.entries) {
        builder.add(
          utf8.encode(
            '--$boundary\r\n'
            'Content-Disposition: form-data; name="${entry.key}"\r\n\r\n'
            '${entry.value}\r\n',
          ),
        );
      }
      builder.add(
        utf8.encode(
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="file"; filename="$safeName"\r\n'
          'Content-Type: application/octet-stream\r\n\r\n',
        ),
      );
      builder.add(await file.readAsBytes());
      builder.add(utf8.encode('\r\n--$boundary--\r\n'));
      final payload = builder.takeBytes();

      final req = await client.open('POST', endpoint);
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      req.headers.contentLength = payload.length;
      req.add(payload);

      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await readPrinterHttpBody(
        res,
        const Duration(seconds: 10),
        retain: res.statusCode < 200 || res.statusCode >= 300,
      );
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return PrintHostActionResult(true, successLabel);
      }
      return PrintHostActionResult(
        false,
        'Upload failed (HTTP ${res.statusCode}): ${_truncate(body)}',
      );
    } finally {
      client.close();
    }
  }

  static Map<String, dynamic> _asMap(Object? raw) =>
      raw is Map ? raw.cast<String, dynamic>() : const {};

  static String? _asString(Object? raw) =>
      raw is String ? raw : (raw is num || raw is bool ? '$raw' : null);

  static String? _nonEmpty(String? raw) =>
      raw != null && raw.trim().isNotEmpty ? raw.trim() : null;

  static double? _asDouble(Object? raw) => raw is num ? raw.toDouble() : null;

  static int? _asInt(Object? raw) => raw is num ? raw.round() : null;

  static double? _scaleRatioToPercent(double? ratio) =>
      ratio == null ? null : (ratio * 100.0).clamp(0.0, 500.0);

  static String _sanitizeFileName(String name) {
    var clean = name.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
    if (clean.isEmpty) clean = 'plate';
    if (!clean.toLowerCase().endsWith('.gcode')) {
      clean = '$clean.gcode';
    }
    return clean;
  }

  static String _truncate(String s) {
    final trimmed = s.trim();
    return trimmed.length > 140 ? '${trimmed.substring(0, 140)}…' : trimmed;
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  static String? _normalizePrintState(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw.contains('print') || raw == 'running' || raw == 'busy') {
      return 'printing';
    }
    if (raw.contains('pause')) return 'paused';
    if (raw.contains('complete') || raw.contains('finish')) return 'complete';
    if (raw.contains('cancel')) return 'cancelled';
    if (raw.contains('error') || raw.contains('halt')) return 'error';
    if (raw.contains('standby') ||
        raw.contains('idle') ||
        raw.contains('operational') ||
        raw.contains('ready')) {
      return 'standby';
    }
    return raw;
  }

  static String _klipperStatusLabel(String klippyState, String? printState) {
    final k = klippyState.toLowerCase();
    if (k == 'shutdown') return 'Klipper shutdown';
    if (k == 'error') return 'Klipper error';
    if (k == 'startup') return 'Klipper starting';
    return switch (printState) {
      'printing' => 'Printing',
      'paused' => 'Paused',
      'complete' => 'Complete',
      'cancelled' => 'Cancelled',
      'error' => 'Print error',
      _ => k == 'ready' ? 'Ready' : _capitalize(klippyState),
    };
  }
}

class _JsonResponse {
  final int? statusCode;
  final Map<String, dynamic>? json;
  final String? error;

  const _JsonResponse({this.statusCode, this.json, this.error});
}
