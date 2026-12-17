import 'dart:async';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'device_message.dart';
import '../../domain/printer_connection.dart';
import '../../platform/device_web_view.dart';
import '../../services/print_host_client.dart';
import '../studio/print_job_details.dart';
import '../studio/settings_panel.dart';
import '../studio/studio_controller.dart';

enum _HostViewMode { info, webUi }

/// Connection-type-specific Device page for all non-Bambu OrcaSlicer print hosts
/// (Klipper/Moonraker, Octo/Klipper, PrusaLink, PrusaConnect, Duet, UltiMaker,
/// Repetier, CrealityPrint, Elegoo Link, Flashforge, Obico, SimplyPrint, etc.).
class PrintHostPanel extends StatefulWidget {
  final StudioController studio;
  final PrinterConnectionConfig config;
  final VoidCallback onOpenWifiSettings;

  const PrintHostPanel({
    super.key,
    required this.studio,
    required this.config,
    required this.onOpenWifiSettings,
  });

  @override
  State<PrintHostPanel> createState() => _PrintHostPanelState();
}

class _PrintHostPanelState extends State<PrintHostPanel> {
  final _gcodeController = TextEditingController();
  late _HostViewMode _viewMode;
  PrintHostSnapshot? _snapshot;
  bool _loading = false;
  bool _sendingAction = false;
  String? _actionBanner;
  bool _actionBannerOk = true;
  Timer? _pollTimer;
  int _requestToken = 0;

  bool get _hasWebUi => widget.config.resolvedWebUiUri() != null;

  bool get _supportsLiveTelemetry => switch (widget.config.hostType) {
    PrintHostType.moonraker ||
    PrintHostType.octoprint ||
    PrintHostType.prusaLink ||
    PrintHostType.duet => true,
    _ => false,
  };

  bool get _supportsGcodeConsole => switch (widget.config.hostType) {
    PrintHostType.moonraker ||
    PrintHostType.octoprint ||
    PrintHostType.duet => true,
    _ => false,
  };

  bool get _supportsDirectUpload => switch (widget.config.hostType) {
    PrintHostType.moonraker ||
    PrintHostType.octoprint ||
    PrintHostType.prusaLink ||
    PrintHostType.duet => true,
    _ => false,
  };

  @override
  void initState() {
    super.initState();
    _viewMode = _defaultViewMode(widget.config);
    _startPolling();
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(covariant PrintHostPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_configChanged(oldWidget.config, widget.config)) {
      _snapshot = null;
      _actionBanner = null;
      _viewMode = _defaultViewMode(widget.config);
      _startPolling();
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _gcodeController.dispose();
    super.dispose();
  }

  static _HostViewMode _defaultViewMode(PrinterConnectionConfig config) {
    if (config.hostType == PrintHostType.simplyPrint &&
        config.useWebUiInDeviceTab &&
        config.resolvedWebUiUri() != null) {
      return _HostViewMode.webUi;
    }
    return _HostViewMode.info;
  }

  static bool _configChanged(
    PrinterConnectionConfig a,
    PrinterConnectionConfig b,
  ) =>
      a.hostType != b.hostType ||
      a.host != b.host ||
      a.webUiUrl != b.webUiUrl ||
      a.authType != b.authType ||
      a.apiKey != b.apiKey ||
      a.username != b.username ||
      a.password != b.password ||
      a.approvedHttpOrigin != b.approvedHttpOrigin ||
      a.approvedWebUiHttpOrigin != b.approvedWebUiHttpOrigin ||
      a.portOrPrinter != b.portOrPrinter ||
      a.serialNumber != b.serialNumber ||
      a.useWebUiInDeviceTab != b.useWebUiInDeviceTab;

  void _startPolling() {
    _pollTimer?.cancel();
    if (_supportsLiveTelemetry) {
      _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) {
        if (mounted && _viewMode == _HostViewMode.info && !_loading) {
          unawaited(_refresh(silent: true));
        }
      });
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    final token = ++_requestToken;
    if (!silent && mounted) {
      setState(() => _loading = true);
    }
    final result = await widget.studio.hostClient.fetchStatus(widget.config);
    if (!mounted || token != _requestToken) return;
    setState(() {
      _snapshot = result;
      _loading = false;
    });
  }

  Future<void> _runCommand(
    String action, {
    String? gcode,
    PrintHostFile? storedFile,
    bool confirm = false,
    String? confirmTitle,
    String? confirmBody,
  }) async {
    final config = widget.config;
    final printer = widget.studio.printer;
    if (confirm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(confirmTitle ?? ctx.tr('Confirm printer action')),
          content: storedFile == null
              ? Text(confirmBody ?? ctx.tr('Send this command to the printer?'))
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(printer.presetName),
                    Text(
                      '${ctx.tr(config.hostType.label)} · ${config.normalizedBaseUri()?.origin ?? config.host}',
                    ),
                    Text(ctx.tr('File on printer: {0}', [storedFile.name])),
                    if (storedFile.sizeBytes != null)
                      Text(_formatBytes(storedFile.sizeBytes!)),
                  ],
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Confirm')),
            ),
          ],
        ),
      );
      if (ok != true ||
          !mounted ||
          !identical(config, widget.config) ||
          printer != widget.studio.printer) {
        return;
      }
    }
    setState(() {
      _sendingAction = true;
      _actionBanner = null;
    });
    final PrintHostActionResult res;
    if (storedFile != null) {
      final snapshot = await widget.studio.hostClient.fetchStatus(config);
      if (!mounted) return;
      final matches =
          snapshot.reachable &&
          !snapshot.isActiveJob &&
          identical(config, widget.config) &&
          printer == widget.studio.printer &&
          snapshot.files.any(
            (file) =>
                file.name == storedFile.name &&
                file.sizeBytes == storedFile.sizeBytes &&
                file.modified == storedFile.modified,
          );
      res = matches
          ? await widget.studio.hostClient.sendCommand(
              config,
              action,
              filename: storedFile.name,
            )
          : const PrintHostActionResult(
              false,
              'The printer or stored file changed. Review the job again.',
            );
    } else {
      res = await widget.studio.hostClient.sendCommand(
        config,
        action,
        gcode: gcode,
        jobId: _snapshot?.jobId,
      );
    }
    if (!mounted) return;
    setState(() {
      _sendingAction = false;
      _actionBanner = res.message;
      _actionBannerOk = res.ok;
    });
    if (res.ok) {
      unawaited(_refresh(silent: true));
    }
  }

  Future<void> _uploadSlicedGcode({required bool startPrint}) async {
    final studio = widget.studio;
    final outputPath = studio.output;
    final config = widget.config;
    if (outputPath == null || _sendingAction || studio.busy) return;
    setState(() {
      _sendingAction = true;
      _actionBanner = null;
    });
    final res = startPrint
        ? await _confirmCurrentPrint(config)
        : await studio.hostClient.uploadGcode(
            config,
            outputPath,
            '${studio.projectName}.gcode',
          );
    if (!mounted) return;
    setState(() {
      _sendingAction = false;
      _actionBanner = res?.message;
      _actionBannerOk = res?.ok ?? true;
    });
    if (res?.ok == true) {
      unawaited(_refresh(silent: true));
    }
  }

  Future<PrintHostActionResult?> _confirmCurrentPrint(
    PrinterConnectionConfig config,
  ) async {
    final studio = widget.studio;
    if (!identical(studio.activePrinterConnection, config)) return null;
    final job = await studio.preparePrintJob(hostOnly: true);
    if (!mounted || !identical(config, widget.config)) return null;
    if (job == null) {
      return PrintHostActionResult(
        false,
        studio.error ?? 'The print file or printer connection changed.',
      );
    }
    var acceptedImported = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          key: const Key('print-confirm-dialog'),
          title: Text(context.tr('Start print')),
          content: SingleChildScrollView(
            child: PrintJobDetails(
              job,
              acceptedImported: acceptedImported,
              onAcceptImported: (value) => set(() => acceptedImported = value),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              key: const Key('print-confirm-start'),
              onPressed: job.requiresCompatibilityApproval && !acceptedImported
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(context.tr('Start print')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted || !identical(config, widget.config)) {
      return null;
    }
    return studio.printToNetwork(job, acceptImported: acceptedImported);
  }

  IconData _hostIcon(PrintHostType type) => switch (type) {
    PrintHostType.moonraker => Icons.memory_outlined,
    PrintHostType.octoprint => Icons.developer_board_outlined,
    PrintHostType.prusaLink || PrintHostType.prusaConnect => Icons.hub_outlined,
    PrintHostType.duet => Icons.precision_manufacturing_outlined,
    PrintHostType.simplyPrint ||
    PrintHostType.obico ||
    PrintHostType.printer3dOs => Icons.cloud_outlined,
    PrintHostType.flashAir => Icons.sd_card_outlined,
    _ => Icons.wifi,
  };

  String _hostHeaderTitle(PrintHostType type) => switch (type) {
    PrintHostType.moonraker => 'Klipper · Moonraker',
    PrintHostType.octoprint => 'Octo/Klipper · OctoPrint',
    PrintHostType.duet => 'Duet · RepRapFirmware',
    _ => type.label,
  };

  String _infoTabLabel(PrintHostType type) => context.tr(
    switch (type) {
      PrintHostType.moonraker => 'Klipper info',
      PrintHostType.octoprint => 'OctoPrint info',
      PrintHostType.prusaLink => 'PrusaLink info',
      PrintHostType.duet => 'Duet info',
      _ => '{0} info',
    },
    [context.tr(type.label)],
  );

  String _hostOverviewNote(PrintHostType type) => context.tr(
    switch (type) {
      PrintHostType.moonraker =>
        'Connected via Moonraker HTTP API for Klipper firmware telemetry, G-code console, file upload, and Mainsail / Fluidd web control.',
      PrintHostType.octoprint =>
        'Connected via OctoPrint REST API (OctoPrint or OctoKlipper) for temperatures, print jobs, G-code commands, and direct G-code uploads.',
      PrintHostType.prusaLink =>
        'Connected via PrusaLink local web API using {0} for printer telemetry, job control, and direct G-code upload.',
      PrintHostType.prusaConnect =>
        'Connected to PrusaConnect remote print management. Open the PrusaConnect web portal below to manage printer queues, telemetry, and remote prints.',
      PrintHostType.duet =>
        'Connected to RepRapFirmware / Duet Web Control for live heater monitoring, G-code execution, and file uploads.',
      PrintHostType.ultimaker =>
        'Connected to an UltiMaker local network host using HTTP Basic credentials.',
      PrintHostType.flashAir =>
        'Connected to a Toshiba FlashAir Wi-Fi SD card on your local network.',
      PrintHostType.astroBox =>
        'Connected to an AstroBox / AstroPrint host for printer status and web control.',
      PrintHostType.repetier =>
        widget.config.portOrPrinter.isEmpty
            ? 'Connected to a Repetier-Server multi-printer host.'
            : 'Connected to a Repetier-Server multi-printer host (printer: {0}).',
      PrintHostType.mks =>
        'Connected to a Makerbase MKS Wi-Fi interface. Open the MKS Web UI tab to monitor and manage files.',
      PrintHostType.esp3d =>
        'Connected to an ESP3D Wi-Fi firmware bridge. Open the ESP3D Web UI tab for console, SD files, and printer controls.',
      PrintHostType.crealityPrint =>
        'Connected to a Creality OS / K-series Wi-Fi host. Open the Creality Web UI tab for Fluidd/Creality monitoring and job management.',
      PrintHostType.obico =>
        'Connected to an Obico server for remote monitoring, AI failure detection, and OctoPrint-compatible control.',
      PrintHostType.flashforge =>
        widget.config.serialNumber.isEmpty
            ? 'Connected to a Flashforge Wi-Fi printer.'
            : 'Connected to a Flashforge Wi-Fi printer (serial: {0}).',
      PrintHostType.simplyPrint =>
        'Connected to the SimplyPrint cloud control panel. Open the SimplyPrint Panel tab to monitor and control your printer.',
      PrintHostType.elegooLink =>
        'Connected to an Elegoo Link / SDCP Wi-Fi printer host. Open the Elegoo Web UI tab for live controls.',
      PrintHostType.printer3dOs =>
        'Connected to the 3DPrinterOS cloud platform. Open the 3DPrinterOS tab to manage remote print queues.',
      PrintHostType.bambuLan => 'Connected via Bambu Lab LAN.',
    },
    [
      switch (type) {
        PrintHostType.prusaLink => context.tr(widget.config.authType.label),
        PrintHostType.repetier => widget.config.portOrPrinter,
        PrintHostType.flashforge => widget.config.serialNumber,
        _ => '',
      },
    ],
  );

  Color _statusChipColor(PrintHostSnapshot? snap) {
    if (_loading && snap == null) return Colors.white24;
    if (snap == null || !snap.reachable) {
      return snap?.authFailed == true
          ? Colors.redAccent.withValues(alpha: 0.25)
          : Colors.orange.withValues(alpha: 0.22);
    }
    if (snap.klippyState == 'shutdown' ||
        snap.klippyState == 'error' ||
        snap.printState == 'error') {
      return Colors.redAccent.withValues(alpha: 0.25);
    }
    if (snap.isPrinting) return orcaAccent.withValues(alpha: 0.28);
    if (snap.isPaused) return Colors.amber.withValues(alpha: 0.25);
    return Colors.green.withValues(alpha: 0.22);
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    final hostType = config.hostType;
    final snap = _snapshot;
    final webUiUri = config.resolvedWebUiUri();

    final header = Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_hostIcon(hostType), color: orcaAccent, size: 26),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr(_hostHeaderTitle(hostType)),
                          key: const Key('device-host-title'),
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${widget.studio.printer.presetName} · ${config.host}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_hasWebUi)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<_HostViewMode>(
                        key: const Key('device-host-view-toggle'),
                        showSelectedIcon: false,
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        segments: [
                          ButtonSegment(
                            value: _HostViewMode.info,
                            icon: const Icon(
                              Icons.dashboard_outlined,
                              size: 16,
                            ),
                            label: Text(_infoTabLabel(hostType)),
                          ),
                          ButtonSegment(
                            value: _HostViewMode.webUi,
                            icon: const Icon(Icons.public, size: 16),
                            label: Text(context.tr(hostType.webUiLabel)),
                          ),
                        ],
                        selected: {_viewMode},
                        onSelectionChanged: (sel) =>
                            setState(() => _viewMode = sel.first),
                      ),
                    ),
                  Chip(
                    key: const Key('device-host-status-chip'),
                    backgroundColor: _statusChipColor(snap),
                    side: BorderSide.none,
                    label: Text(
                      context.tr(
                        _loading && snap == null
                            ? 'Checking …'
                            : (snap?.statusLabel ?? 'Offline'),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('device-host-refresh'),
                    tooltip: context.tr('Refresh printer status'),
                    onPressed: _loading ? null : () => _refresh(),
                    icon: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 20),
                  ),
                  OutlinedButton.icon(
                    key: const Key('device-host-wifi-settings'),
                    onPressed: widget.studio.busy
                        ? null
                        : widget.onOpenWifiSettings,
                    icon: const Icon(Icons.wifi, size: 16, color: orcaAccent),
                    label: Text(context.tr('Wi-Fi setup')),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );

    if (_viewMode == _HostViewMode.webUi && webUiUri != null) {
      return Column(
        children: [
          header,
          const Divider(height: 1, color: Colors.white12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: DeviceWebView(
                key: ValueKey('device-webview-${webUiUri.toString()}'),
                url: webUiUri.toString(),
                title: context.tr(hostType.webUiLabel),
                onConfigure: widget.onOpenWifiSettings,
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        header,
        const Divider(height: 1, color: Colors.white12),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (snap != null && (!snap.reachable || snap.authFailed))
                _buildNoticeCard(
                  icon: snap.authFailed ? Icons.lock_outline : Icons.wifi_off,
                  color: snap.authFailed
                      ? Colors.redAccent
                      : Colors.orangeAccent,
                  title: snap.authFailed
                      ? context.tr('Authentication failed for {0}', [
                          context.tr(hostType.label),
                        ])
                      : context.tr('{0} host is currently unreachable', [
                          context.tr(hostType.label),
                        ]),
                  detail: snap.statusDetail != null
                      ? context.trDeviceMessage(snap.statusDetail!)
                      : context.tr(
                          'Check that the printer is powered on and reachable at {0}.',
                          [config.host],
                        ),
                  actions: [
                    FilledButton.tonalIcon(
                      onPressed: _loading ? null : () => _refresh(),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(context.tr('Retry')),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.onOpenWifiSettings,
                      icon: const Icon(Icons.wifi, size: 16),
                      label: Text(context.tr('Edit connection')),
                    ),
                    if (_hasWebUi)
                      TextButton.icon(
                        onPressed: () =>
                            setState(() => _viewMode = _HostViewMode.webUi),
                        icon: const Icon(Icons.public, size: 16),
                        label: Text(
                          context.tr('Open {0}', [
                            context.tr(hostType.webUiLabel),
                          ]),
                        ),
                      ),
                  ],
                ),
              if (snap != null &&
                  snap.reachable &&
                  hostType == PrintHostType.moonraker &&
                  (snap.klippyState == 'shutdown' ||
                      snap.klippyState == 'error'))
                _buildNoticeCard(
                  icon: Icons.warning_amber_rounded,
                  color: Colors.redAccent,
                  title: context.tr('Klipper firmware is in "{0}" state', [
                    snap.klippyState,
                  ]),
                  detail: snap.statusDetail != null
                      ? context.trDeviceMessage(snap.statusDetail!)
                      : context.tr(
                          'Restart Klipper firmware or check printer.cfg in Mainsail / Fluidd.',
                        ),
                  actions: [
                    FilledButton.icon(
                      onPressed: _sendingAction
                          ? null
                          : () => _runCommand('firmware_restart'),
                      icon: const Icon(Icons.restart_alt, size: 16),
                      label: Text(context.tr('Firmware restart')),
                    ),
                    OutlinedButton.icon(
                      onPressed: _sendingAction
                          ? null
                          : () => _runCommand('host_restart'),
                      icon: const Icon(Icons.refresh, size: 16),
                      label: Text(context.tr('Host restart')),
                    ),
                  ],
                ),
              if (_actionBanner != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: (_actionBannerOk ? orcaAccent : Colors.orange)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (_actionBannerOk ? orcaAccent : Colors.orange)
                            .withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _actionBannerOk
                              ? Icons.check_circle_outline
                              : Icons.error_outline,
                          size: 18,
                          color: _actionBannerOk
                              ? orcaAccent
                              : Colors.orangeAccent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            context.trDeviceMessage(_actionBanner!),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                        IconButton(
                          tooltip: context.tr('Dismiss'),
                          iconSize: 16,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => _actionBanner = null),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_supportsLiveTelemetry) ...[
                _buildTelemetryMetrics(snap),
                if (snap?.jobName != null || snap?.progressPercent != null) ...[
                  const SizedBox(height: 16),
                  _buildActiveJobCard(snap!),
                ],
                const SizedBox(height: 16),
                _buildControlsCard(hostType, snap),
                if (_supportsGcodeConsole) ...[
                  const SizedBox(height: 16),
                  _buildGcodeConsoleCard(hostType, snap),
                ],
                if (_supportsDirectUpload) ...[
                  const SizedBox(height: 16),
                  _buildSendGcodeCard(hostType, snap),
                ],
                if (snap != null && snap.files.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _buildFilesCard(snap.files),
                ],
              ] else ...[
                _buildGenericHostOverviewCard(hostType, snap, webUiUri),
              ],
              const SizedBox(height: 16),
              _buildHostInfoCard(config, snap, webUiUri),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNoticeCard({
    required IconData icon,
    required Color color,
    required String title,
    required String detail,
    required List<Widget> actions,
  }) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: color.withValues(alpha: 0.45)),
    ),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: color,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            detail,
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ),
    ),
  );

  Widget _buildTelemetryMetrics(PrintHostSnapshot? snap) {
    final nozzle = snap?.nozzleTemp != null
        ? '${snap!.nozzleTemp!.toStringAsFixed(1)} / ${(snap.nozzleTarget ?? 0).toStringAsFixed(0)} °C'
        : '—';
    final bed = snap?.bedTemp != null
        ? '${snap!.bedTemp!.toStringAsFixed(1)} / ${(snap.bedTarget ?? 0).toStringAsFixed(0)} °C'
        : '—';
    final progress = snap?.progressPercent != null
        ? '${snap!.progressPercent!.toStringAsFixed(1)} %'
        : '—';
    final layerText = snap?.currentLayer != null
        ? (snap!.totalLayers != null && snap.totalLayers! > 0
              ? '${snap.currentLayer} / ${snap.totalLayers}'
              : '${snap.currentLayer}')
        : null;

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _metricCard(
          widget.config.hostType == PrintHostType.moonraker
              ? 'Klipper status'
              : 'Status',
          context.tr(
            snap?.statusLabel ?? (_loading ? 'Checking …' : 'Offline'),
          ),
          icon: Icons.info_outline,
        ),
        if (snap != null && snap.extruderTemps.length > 1)
          for (final entry in snap.extruderTemps.entries)
            _metricCard(
              context.tr('Extruder T{0}', [entry.key]),
              '${entry.value.temp.toStringAsFixed(1)} / ${(entry.value.target ?? 0).toStringAsFixed(0)} °C',
              icon: Icons.thermostat_outlined,
            )
        else
          _metricCard(
            widget.config.hostType == PrintHostType.moonraker
                ? 'Extruder'
                : 'Nozzle',
            nozzle,
            icon: Icons.thermostat_outlined,
          ),
        _metricCard('Heated bed', bed, icon: Icons.grid_on_outlined),
        _metricCard('Progress', progress, icon: Icons.donut_large_outlined),
        if (layerText != null)
          _metricCard('Layer', layerText, icon: Icons.layers_outlined),
        if (snap?.fanPercent != null)
          _metricCard(
            'Part fan',
            '${snap!.fanPercent!.round()} %',
            icon: Icons.air_outlined,
          ),
        if (snap?.speedFactorPercent != null)
          _metricCard(
            'Speed / Flow',
            '${snap!.speedFactorPercent!.round()} %'
                '${snap.flowFactorPercent != null ? ' / ${snap.flowFactorPercent!.round()} %' : ''}',
            icon: Icons.speed_outlined,
          ),
        if (snap?.timeRemainingSeconds != null)
          _metricCard(
            'Remaining',
            _formatDuration(snap!.timeRemainingSeconds!),
            icon: Icons.timer_outlined,
          ),
      ],
    );
  }

  Widget _metricCard(
    String label,
    String value, {
    required IconData icon,
  }) => SizedBox(
    width: 176,
    child: Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: orcaAccent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.tr(label),
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildActiveJobCard(PrintHostSnapshot snap) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.description_outlined, color: orcaAccent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  snap.jobName ?? context.tr('Current print job'),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (snap.progressPercent != null)
                Text(
                  '${snap.progressPercent!.toStringAsFixed(1)} %',
                  style: const TextStyle(
                    color: orcaAccent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (snap.progressPercent != null) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: (snap.progressPercent! / 100.0).clamp(0.0, 1.0),
                color: orcaAccent,
                backgroundColor: Colors.white12,
              ),
            ),
          ],
          if (snap.printDurationSeconds != null ||
              snap.timeRemainingSeconds != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                if (snap.printDurationSeconds != null)
                  Text(
                    context.tr('Elapsed: {0}', [
                      _formatDuration(snap.printDurationSeconds!),
                    ]),
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                if (snap.timeRemainingSeconds != null)
                  Text(
                    context.tr('Remaining: {0}', [
                      _formatDuration(snap.timeRemainingSeconds!),
                    ]),
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );

  Widget _buildControlsCard(PrintHostType hostType, PrintHostSnapshot? snap) {
    final online = snap?.reachable == true;
    final canPause = online && !_sendingAction && snap?.isPrinting == true;
    final canResume = online && !_sendingAction && snap?.isPaused == true;
    final canCancel = online && !_sendingAction && snap?.isActiveJob == true;
    final canGeneral = online && !_sendingAction;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              hostType == PrintHostType.moonraker
                  ? context.tr('Klipper controls')
                  : context.tr('{0} controls', [context.tr(hostType.label)]),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('host-action-pause'),
                  onPressed: canPause ? () => _runCommand('pause') : null,
                  icon: const Icon(Icons.pause, size: 16),
                  label: Text(context.tr('Pause')),
                ),
                OutlinedButton.icon(
                  key: const Key('host-action-resume'),
                  onPressed: canResume ? () => _runCommand('resume') : null,
                  icon: const Icon(Icons.play_arrow, size: 16),
                  label: Text(context.tr('Resume')),
                ),
                OutlinedButton.icon(
                  key: const Key('host-action-cancel'),
                  onPressed: canCancel
                      ? () => _runCommand(
                          'cancel',
                          confirm: true,
                          confirmTitle: context.tr('Cancel print job?'),
                          confirmBody: context.tr(
                            'The active print job on {0} will be stopped.',
                            [widget.config.host],
                          ),
                        )
                      : null,
                  icon: const Icon(Icons.stop, size: 16),
                  label: Text(context.tr('Cancel print')),
                ),
                if (hostType != PrintHostType.prusaLink)
                  OutlinedButton.icon(
                    key: const Key('host-action-home'),
                    onPressed: canGeneral ? () => _runCommand('home') : null,
                    icon: const Icon(Icons.home_outlined, size: 16),
                    label: Text(context.tr('Home (G28)')),
                  ),
                if (hostType == PrintHostType.moonraker) ...[
                  OutlinedButton.icon(
                    key: const Key('host-action-firmware-restart'),
                    onPressed: canGeneral
                        ? () => _runCommand('firmware_restart')
                        : null,
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: Text(context.tr('Firmware restart')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('host-action-host-restart'),
                    onPressed: canGeneral
                        ? () => _runCommand('host_restart')
                        : null,
                    icon: const Icon(Icons.power_settings_new, size: 16),
                    label: Text(context.tr('Host restart')),
                  ),
                ],
                if (hostType == PrintHostType.moonraker ||
                    hostType == PrintHostType.octoprint ||
                    hostType == PrintHostType.duet)
                  OutlinedButton.icon(
                    key: const Key('host-action-estop'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      side: BorderSide(
                        color: canGeneral
                            ? Colors.redAccent.withValues(alpha: 0.7)
                            : Colors.white12,
                      ),
                    ),
                    onPressed: canGeneral
                        ? () => _runCommand(
                            'emergency_stop',
                            confirm: true,
                            confirmTitle: context.tr('Emergency stop (M112)?'),
                            confirmBody: context.tr(
                              'Immediately halts all heaters and steppers on the printer.',
                            ),
                          )
                        : null,
                    icon: const Icon(Icons.dangerous_outlined, size: 16),
                    label: Text(context.tr('Emergency stop')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGcodeConsoleCard(
    PrintHostType hostType,
    PrintHostSnapshot? snap,
  ) {
    final online = snap?.reachable == true && !_sendingAction;
    final presets = hostType == PrintHostType.moonraker
        ? const [
            'G28',
            'BED_MESH_CALIBRATE',
            'QUAD_GANTRY_LEVEL',
            'M84',
            'FIRMWARE_RESTART',
          ]
        : const ['G28', 'M84', 'M105', 'M114'];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr(
                hostType == PrintHostType.moonraker
                    ? 'Klipper G-code & macros'
                    : 'G-code console',
              ),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('host-gcode-input'),
                    controller: _gcodeController,
                    enabled: online,
                    autocorrect: false,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) {
                      final cmd = _gcodeController.text.trim();
                      if (cmd.isNotEmpty) {
                        _gcodeController.clear();
                        unawaited(_runCommand('gcode', gcode: cmd));
                      }
                    },
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: context.tr('e.g. {0}', [
                        hostType == PrintHostType.moonraker
                            ? 'G28, M104 S210, BED_MESH_CALIBRATE'
                            : 'G28, M105, M104 S200',
                      ]),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.icon(
                  key: const Key('host-gcode-send'),
                  onPressed: online
                      ? () {
                          final cmd = _gcodeController.text.trim();
                          if (cmd.isEmpty) return;
                          _gcodeController.clear();
                          unawaited(_runCommand('gcode', gcode: cmd));
                        }
                      : null,
                  icon: const Icon(Icons.send, size: 16),
                  label: Text(context.tr('Send')),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final cmd in presets)
                  ActionChip(
                    label: Text(cmd, style: const TextStyle(fontSize: 12)),
                    onPressed: online
                        ? () => _runCommand('gcode', gcode: cmd)
                        : null,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSendGcodeCard(PrintHostType hostType, PrintHostSnapshot? snap) {
    final hasGcode = widget.studio.output != null;
    final online = snap?.reachable == true;
    final canUpload =
        hasGcode && online && !_sendingAction && !widget.studio.busy;
    final canStart = canUpload && snap?.isActiveJob != true;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr('Current build plate'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              hasGcode
                  ? '${widget.studio.hasImportedGcode ? context.tr('Imported G-code') : '${widget.studio.projectName}.gcode'} · ${widget.studio.printer.presetName}'
                  : context.tr(
                      'Slice a build plate in “Prepare” first to upload G-code directly to {0}.',
                      [context.tr(hostType.label)],
                    ),
              style: const TextStyle(fontSize: 13, color: Colors.white70),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: const Key('host-upload-print'),
                  onPressed: canStart
                      ? () => _uploadSlicedGcode(startPrint: true)
                      : null,
                  icon: const Icon(Icons.print, size: 16),
                  label: Text(context.tr('Upload & Print')),
                ),
                OutlinedButton.icon(
                  key: const Key('host-upload-only'),
                  onPressed: canUpload
                      ? () => _uploadSlicedGcode(startPrint: false)
                      : null,
                  icon: const Icon(Icons.upload_file, size: 16),
                  label: Text(context.tr('Upload only')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilesCard(List<PrintHostFile> files) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr('Recent G-code files on host'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          for (final file in files)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.insert_drive_file_outlined, size: 18),
              title: Text(file.name, overflow: TextOverflow.ellipsis),
              subtitle: file.sizeBytes != null
                  ? Text(_formatBytes(file.sizeBytes!))
                  : null,
              trailing: TextButton.icon(
                onPressed: _sendingAction
                    ? null
                    : () => _runCommand(
                        'start_file',
                        storedFile: file,
                        confirm: true,
                        confirmTitle: context.tr('Start print?'),
                      ),
                icon: const Icon(Icons.play_arrow, size: 16),
                label: Text(context.tr('Print')),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _buildGenericHostOverviewCard(
    PrintHostType hostType,
    PrintHostSnapshot? snap,
    Uri? webUiUri,
  ) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(_hostIcon(hostType), color: orcaAccent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  context.tr('{0} device overview', [
                    context.tr(hostType.label),
                  ]),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _hostOverviewNote(hostType),
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              if (webUiUri != null)
                FilledButton.icon(
                  key: const Key('host-open-webui-btn'),
                  onPressed: () =>
                      setState(() => _viewMode = _HostViewMode.webUi),
                  icon: const Icon(Icons.public, size: 16),
                  label: Text(
                    context.tr('Open {0}', [context.tr(hostType.webUiLabel)]),
                  ),
                ),
              OutlinedButton.icon(
                onPressed: _loading ? null : () => _refresh(),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(context.tr('Check connection')),
              ),
              OutlinedButton.icon(
                onPressed: widget.onOpenWifiSettings,
                icon: const Icon(Icons.wifi, size: 16),
                label: Text(context.tr('Connection settings')),
              ),
            ],
          ),
          if (snap?.reachable == true && snap?.statusDetail != null) ...[
            const SizedBox(height: 12),
            Text(
              context.trDeviceMessage(snap!.statusDetail!),
              style: const TextStyle(fontSize: 12, color: orcaAccent),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _buildHostInfoCard(
    PrinterConnectionConfig config,
    PrintHostSnapshot? snap,
    Uri? webUiUri,
  ) {
    final rows = <(String, String)>[
      ('Host type', context.tr(config.hostType.label)),
      ('Protocol', context.tr(config.hostType.description)),
      ('Host / Endpoint', config.host),
      if (webUiUri != null) ('Device Web UI', webUiUri.toString()),
      ('Authentication', _authSummary(config)),
      if (config.portOrPrinter.trim().isNotEmpty)
        ('Printer / Port', config.portOrPrinter.trim()),
      if (config.serialNumber.trim().isNotEmpty)
        ('Serial number', config.serialNumber.trim()),
      if (config.hostType.supportsSimplyPrintWebUiToggle)
        (
          'Web UI in Device tab',
          context.tr(config.useWebUiInDeviceTab ? 'Enabled' : 'Disabled'),
        ),
      if (snap?.firmwareName != null)
        (
          'Firmware',
          snap!.firmwareVersion != null
              ? '${snap.firmwareName} ${snap.firmwareVersion}'
              : snap.firmwareName!,
        ),
      if (snap?.hostname != null && snap!.hostname!.isNotEmpty)
        ('Hostname', snap.hostname!),
      if (snap != null)
        for (final entry in snap.extraInfo.entries)
          (
            entry.key,
            switch (entry.key) {
              'Klippy connected' || 'Auth mode' => context.tr(entry.value),
              _ => entry.value,
            },
          ),
    ];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              config.hostType == PrintHostType.moonraker
                  ? context.tr('Klipper & Moonraker details')
                  : context.tr('{0} connection details', [
                      context.tr(config.hostType.label),
                    ]),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 124,
                      child: Text(
                        context.tr(label),
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white60,
                        ),
                      ),
                    ),
                    Expanded(
                      child: SelectableText(
                        value,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _authSummary(PrinterConnectionConfig config) {
    if (config.hostType.supportsAuthorizationType &&
        config.authType == PrintHostAuthType.httpDigest) {
      return context.tr('HTTP Digest ({0})', [
        config.username.trim().isEmpty
            ? context.tr('no user')
            : config.username.trim(),
      ]);
    }
    if (config.hostType.usesUserPasswordOnly) {
      return config.username.trim().isEmpty
          ? context.tr('Not set')
          : context.tr('Username ({0})', [config.username.trim()]);
    }
    if (config.apiKey.trim().isNotEmpty) {
      return context.tr('API Key configured');
    }
    if (config.username.trim().isNotEmpty) {
      return context.tr('Basic ({0})', [config.username.trim()]);
    }
    return context.tr('None');
  }

  String _formatDuration(int totalSeconds) {
    final s = totalSeconds.clamp(0, 86400 * 30);
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final rem = s % 60;
    if (h > 0) return context.tr('{0}h {1}m', [h, m]);
    if (m > 0) return context.tr('{0}m {1}s', [m, rem]);
    return context.tr('{0}s', [rem]);
  }

  static String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }
}

/// Shown on the Device tab when the active printer is a non-Bambu model and
/// has not yet been configured with a Wi-Fi / network print host.
class UnconfiguredHostPanel extends StatelessWidget {
  final StudioController studio;
  final void Function([PrintHostType? preferredHostType]) onConfigure;

  const UnconfiguredHostPanel({
    super.key,
    required this.studio,
    required this.onConfigure,
  });

  static const _quickTypes = [
    PrintHostType.moonraker,
    PrintHostType.octoprint,
    PrintHostType.prusaLink,
    PrintHostType.prusaConnect,
    PrintHostType.duet,
    PrintHostType.crealityPrint,
    PrintHostType.elegooLink,
    PrintHostType.flashforge,
    PrintHostType.ultimaker,
    PrintHostType.repetier,
    PrintHostType.bambuLan,
  ];

  @override
  Widget build(BuildContext context) {
    final printer = studio.printer;
    final recommended = PrintHostType.defaultForVendor(
      printer.vendor,
      isBambu: printer.isBambu,
    );

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 8,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.print_outlined, color: orcaAccent, size: 26),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        printer.presetName,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        context.tr('{0} · No Wi-Fi host configured', [
                          printer.vendor,
                        ]),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white60,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            FilledButton.icon(
              key: const Key('device-unconfigured-setup-btn'),
              onPressed: studio.busy ? null : () => onConfigure(recommended),
              icon: const Icon(Icons.wifi, size: 18),
              label: Text(
                context.tr('Configure {0}', [context.tr(recommended.label)]),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr('Connect this printer over Wi-Fi'),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  context.tr(
                    'No network print host is configured for {0} yet. '
                    'Choose {1} or another OrcaSlicer connection type '
                    'to display live printer telemetry, controls, G-code upload, and the '
                    'embedded printer web interface here.',
                    [printer.presetName, context.tr(recommended.label)],
                  ),
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 16),
                Text(
                  context.tr('Quick setup by connection type'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final type in _quickTypes)
                      ActionChip(
                        key: Key('device-quick-host-${type.id}'),
                        avatar: Icon(
                          type == recommended ? Icons.star : Icons.wifi,
                          size: 16,
                          color: type == recommended
                              ? orcaAccent
                              : Colors.white70,
                        ),
                        label: Text(context.tr(type.label)),
                        onPressed: studio.busy ? null : () => onConfigure(type),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
