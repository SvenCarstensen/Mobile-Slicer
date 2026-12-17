import 'dart:io';
import 'package:file_selector/file_selector.dart';
import 'package:share_plus/share_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'device_message.dart';
import 'camera_panel.dart';
import 'ams_controls.dart';
import 'device_controls.dart';
import 'lan_printer_details.dart';
import '../../services/bambu/printer_protocol.dart';
import '../../store_client.dart';
import 'printer_trust_setup.dart';
import 'print_host_panel.dart';
import '../../domain/print_settings.dart';
import '../../domain/printer_connection.dart';
import '../studio/printer_connection_dialog.dart';
import '../studio/print_job_details.dart';
import '../studio/studio_controller.dart';
import '../studio/settings_panel.dart';

class DevicePanel extends StatefulWidget {
  final StudioController studio;
  final bool standaloneLan;
  const DevicePanel({
    super.key,
    required this.studio,
    this.standaloneLan = false,
  });
  @override
  State<DevicePanel> createState() => _DevicePanelState();
}

class _DevicePanelState extends State<DevicePanel> {
  final host = TextEditingController(),
      serial = TextEditingController(),
      code = TextEditingController();
  String? model;
  String? _syncedPrinterId;
  PrinterConnectionConfig? _syncedConfig;
  bool _confirmingUpload = false;
  bool _sharingVideo = false;

  void _syncSavedBambuLan() {
    final saved = widget.studio.activePrinterConnection;
    if (_syncedPrinterId == widget.studio.printer.id &&
        identical(_syncedConfig, saved)) {
      return;
    }
    _syncedPrinterId = widget.studio.printer.id;
    _syncedConfig = saved;
    model = null;
    final lan = saved?.hostType == PrintHostType.bambuLan ? saved : null;
    host.text = lan?.host ?? '';
    serial.text = lan?.serialNumber ?? '';
    code.text = lan?.accessCode ?? '';
  }

  Future<void> _openWifiSettings([PrintHostType? preferredHostType]) async {
    final result = await showPrinterConnectionDialog(
      context,
      printer: widget.studio.printer,
      initial: widget.studio.activePrinterConnection,
      defaultHostType: preferredHostType,
    );
    if (result == null) return;
    if (result.cleared) {
      await widget.studio.clearPrinterConnection();
    } else if (result.config != null) {
      await widget.studio.savePrinterConnection(result.config!);
      if (result.config!.hostType == PrintHostType.bambuLan && mounted) {
        setState(() {
          _syncedPrinterId = widget.studio.printer.id;
          host.text = result.config!.host;
          serial.text = result.config!.serialNumber;
          code.text = result.config!.accessCode;
        });
      }
    }
  }

  @override
  void dispose() {
    host.dispose();
    serial.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.studio.network;
    return ListenableBuilder(
      listenable: Listenable.merge([c, widget.studio]),
      builder: (_, _) {
        final savedWifi = widget.studio.activePrinterConnection;
        if (!widget.standaloneLan) _syncSavedBambuLan();
        if (!widget.standaloneLan && !widget.studio.printer.isBambu) {
          if (savedWifi != null &&
              savedWifi.hostType != PrintHostType.bambuLan) {
            return PrintHostPanel(
              key: ValueKey(
                'print-host-${widget.studio.printer.id}-${savedWifi.hostType.id}',
              ),
              studio: widget.studio,
              config: savedWifi,
              onOpenWifiSettings: _openWifiSettings,
            );
          }
          return UnconfiguredHostPanel(
            key: ValueKey('unconfigured-host-${widget.studio.printer.id}'),
            studio: widget.studio,
            onConfigure: _openWifiSettings,
          );
        }
        final p = c.telemetry;
        final restricted = PrinterProtocol.requiresSignedCommands(p);
        final running = [
          'RUNNING',
          'PAUSE',
          'PREPARE',
        ].contains(p['gcode_state']);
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
                    const Icon(Icons.print_outlined, color: orcaAccent),
                    const SizedBox(width: 12),
                    Text(
                      context.tr('Printer'),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (!widget.standaloneLan)
                      OutlinedButton.icon(
                        onPressed: widget.studio.busy
                            ? null
                            : _openWifiSettings,
                        icon: Icon(
                          Icons.wifi,
                          size: 16,
                          color: savedWifi != null ? orcaAccent : null,
                        ),
                        label: Text(
                          context.tr(
                            savedWifi?.hostType.label ?? 'Wi-Fi setup',
                          ),
                        ),
                      ),
                    Chip(
                      label: Text(
                        context.tr(switch (c.connection) {
                          'connected' => 'Connected',
                          'connecting' => 'Connecting …',
                          'reconnecting' => 'Reconnecting …',
                          _ => 'Not connected',
                        }),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.tr('Bambu Lab LAN connection · Mobile Slicer'),
              style: const TextStyle(color: Colors.white60),
            ),
            if (storeClient && !c.connected) const PrinterTrustSetup(),
            if (c.connected) ...[
              CameraPanel(printer: c),
              if (restricted)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(context.tr(PrinterProtocol.restrictedMessage)),
                )
              else
                DeviceControls(printer: c),
            ],
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  context.trDeviceMessage(c.error!),
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
            if (!c.connected)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('Connect a printer on the same network'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        context.tr(
                          'Enable LAN mode on the printer. Current firmware also requires Developer Mode for control. Find the IP address, serial number, and LAN access code on the printer.',
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (widget.standaloneLan)
                        TextField(
                          autocorrect: false,
                          enabled: !c.busy,
                          textCapitalization: TextCapitalization.characters,
                          onChanged: (value) =>
                              model = value.trim().toUpperCase(),
                          decoration: InputDecoration(
                            labelText: context.tr('Printer model'),
                            hintText: 'P1S, A1 mini, X1C, H2D…',
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          key: ValueKey(widget.studio.printer.id),
                          initialValue:
                              model ??
                              (widget.studio.printer.isBambu
                                  ? widget.studio.printer.label
                                  : PrinterProfile.p1s.label),
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: context.tr('Printer model'),
                          ),
                          items: PrinterProfile.values
                              .where((p) => p.isBambu)
                              .map((p) => p.label)
                              .toSet()
                              .map(
                                (p) =>
                                    DropdownMenuItem(value: p, child: Text(p)),
                              )
                              .toList(),
                          onChanged: c.busy
                              ? null
                              : (v) => setState(() => model = v),
                        ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: host,
                        enabled: !c.busy,
                        autocorrect: false,
                        keyboardType: TextInputType.url,
                        decoration: InputDecoration(
                          labelText: context.tr('IP address'),
                          hintText: '192.168.1.100',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: serial,
                        enabled: !c.busy,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: context.tr('Serial number'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: code,
                        enabled: !c.busy,
                        obscureText: true,
                        autocorrect: false,
                        enableSuggestions: false,
                        decoration: InputDecoration(
                          labelText: context.tr('LAN access code'),
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: c.busy
                            ? null
                            : () async {
                                await c.connect(
                                  host: host.text,
                                  serial: serial.text,
                                  code: code.text,
                                  printer: widget.standaloneLan
                                      ? (model ?? '')
                                      : model ??
                                            (widget.studio.printer.isBambu
                                                ? widget.studio.printer.label
                                                : PrinterProfile.p1s.label),
                                );
                                code.clear();
                              },
                        icon: const Icon(Icons.link),
                        label: Text(context.tr('Connect')),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          'The access code is kept in memory only for the current connection.',
                        ),
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (c.connected) ...[
              const SizedBox(height: 18),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _metric(
                    'Status',
                    p['gcode_state']?.toString() ??
                        context.tr('Waiting for status'),
                  ),
                  _metric(
                    'Progress',
                    p['mc_percent'] == null ? '—' : '${p['mc_percent']} %',
                  ),
                  _metric(
                    'Nozzle',
                    p['nozzle_temper'] == null
                        ? '—'
                        : '${p['nozzle_temper']} / ${p['nozzle_target_temper'] ?? '—'} °C',
                  ),
                  _metric(
                    'Bed',
                    p['bed_temper'] == null
                        ? '—'
                        : '${p['bed_temper']} / ${p['bed_target_temper'] ?? '—'} °C',
                  ),
                  _metric(
                    'Time remaining',
                    p['mc_remaining_time'] == null
                        ? '—'
                        : '${p['mc_remaining_time']} min',
                  ),
                ],
              ),
              LanPrinterDetails(printer: c),
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        restricted || c.busy || p['gcode_state'] != 'RUNNING'
                        ? null
                        : () => c.command('pause'),
                    icon: const Icon(Icons.pause),
                    label: Text(context.tr('Pause')),
                  ),
                  OutlinedButton.icon(
                    onPressed:
                        restricted || c.busy || p['gcode_state'] != 'PAUSE'
                        ? null
                        : () => c.command('resume'),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(context.tr('Resume')),
                  ),
                  OutlinedButton.icon(
                    onPressed: restricted || c.busy || !running
                        ? null
                        : () => _stop(),
                    icon: const Icon(Icons.stop),
                    label: Text(context.tr('Cancel print')),
                  ),
                  TextButton(
                    onPressed: c.busy ? null : c.disconnect,
                    child: Text(context.tr('Disconnect')),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              const Text(
                'AMS',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              AmsControls(printer: c),
              const SizedBox(height: 24),
              if (!widget.standaloneLan) ...[
                Text(
                  context.tr('Current build plate'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.studio.output == null
                      ? context.tr('Slice a build plate in “Prepare” first.')
                      : '${widget.studio.projectName} · ${widget.studio.printer.presetName}',
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    key: const Key('bambu-upload-gcode'),
                    onPressed:
                        c.busy ||
                            widget.studio.busy ||
                            _confirmingUpload ||
                            c.printDestination == null ||
                            (!widget.standaloneLan &&
                                widget.studio.output == null)
                        ? null
                        : _send,
                    icon: const Icon(Icons.upload_file),
                    label: Text(
                      context.tr(
                        widget.standaloneLan
                            ? 'Choose .gcode file'
                            : 'Upload .gcode',
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : c.loadFiles,
                    icon: const Icon(Icons.folder_open),
                    label: Text(context.tr('Load printer files')),
                  ),
                  OutlinedButton.icon(
                    key: const Key('load-lan-timelapses'),
                    onPressed: c.busy || _sharingVideo
                        ? null
                        : c.loadTimelapses,
                    icon: const Icon(Icons.timelapse),
                    label: Text(context.tr('Load timelapses')),
                  ),
                ],
              ),
              if (c.timelapses.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (final video in c.timelapses)
                  ListTile(
                    leading: const Icon(Icons.movie_outlined),
                    title: Text(video['name'] as String),
                    subtitle: Text(context.tr('{0} Bytes', [video['size']])),
                    trailing: Builder(
                      builder: (anchor) => IconButton(
                        tooltip: context.tr('Save or share video'),
                        icon: const Icon(Icons.ios_share),
                        onPressed: c.busy || _sharingVideo
                            ? null
                            : () =>
                                  _shareVideo(anchor, video['name'] as String),
                      ),
                    ),
                  ),
              ],
              if (c.files.isNotEmpty) ...[
                const SizedBox(height: 18),
                for (final file in c.files)
                  ListTile(
                    leading: Icon(
                      file['directory'] == true
                          ? Icons.folder
                          : Icons.insert_drive_file_outlined,
                    ),
                    title: Text(file['name'] as String),
                    subtitle: Text(context.tr('{0} Bytes', [file['size']])),
                  ),
              ],
            ],
            const SizedBox(height: 18),
            if (c.busy)
              LinearProgressIndicator(
                value: (c.state['progress'] as num?)?.toDouble(),
              ),
            const SizedBox(height: 8),
            Text(
              context.trDeviceMessage(c.message),
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            if (c.busy)
              TextButton(
                onPressed: c.cancel,
                child: Text(context.tr('Cancel transfer')),
              ),
          ],
        );
      },
    );
  }

  Widget _metric(String label, String value) => SizedBox(
    width: 180,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr(label),
              style: const TextStyle(color: Colors.white60),
            ),
            const SizedBox(height: 8),
            Text(value, style: const TextStyle(fontSize: 18)),
          ],
        ),
      ),
    ),
  );
  Future<void> _stop() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Cancel the current print?')),
        content: Text(context.tr('The printer will stop the current job.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('Back')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Cancel print')),
          ),
        ],
      ),
    );
    if (confirmed == true) await widget.studio.network.command('stop');
  }

  Future<void> _shareVideo(BuildContext anchor, String name) async {
    if (_sharingVideo) return;
    final controller = widget.studio.network;
    final session = controller.printDestination;
    if (session == null || controller.busy) return;
    setState(() => _sharingVideo = true);
    File? video;
    try {
      video = await controller.downloadTimelapse(name);
      if (video == null ||
          !mounted ||
          !anchor.mounted ||
          session != controller.printDestination) {
        return;
      }
      final box = anchor.findRenderObject() as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(video.path)],
          sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } on Exception {
      if (mounted) _showUploadMessage('The video could not be shared.');
    } finally {
      if (video != null) {
        try {
          await video.delete();
          await video.parent.delete();
        } on FileSystemException {
          // The system can reclaim the app's temporary copy.
        }
      }
      if (mounted) setState(() => _sharingVideo = false);
    }
  }

  Future<void> _send() async {
    final studio = widget.studio;
    if (_confirmingUpload || studio.network.busy || studio.busy) return;
    if (!widget.standaloneLan && studio.network.model != studio.printer.label) {
      _showUploadMessage(
        'The print profile does not match the connected printer model.',
      );
      return;
    }
    setState(() => _confirmingUpload = true);
    try {
      final PrintJob? job;
      if (widget.standaloneLan) {
        final isAndroid = defaultTargetPlatform == TargetPlatform.android;
        final XFile? file;
        try {
          file = await openFile(
            acceptedTypeGroups: [
              XTypeGroup(
                label: '.gcode',
                extensions: isAndroid ? null : const ['gcode'],
                mimeTypes: isAndroid ? const ['*/*'] : null,
                uniformTypeIdentifiers: const ['public.data'],
              ),
            ],
          );
        } on Exception {
          if (mounted) _showUploadMessage('The print file is unavailable.');
          return;
        }
        if (file == null || !mounted) return;
        job = await studio.prepareStandaloneGcode(file);
      } else {
        job = await studio.preparePrintJob(connectedLanOnly: true);
      }
      if (!mounted) return;
      final selectedJob = job;
      if (selectedJob == null) {
        _showUploadMessage(
          studio.error ?? 'The print file or printer connection changed.',
        );
        return;
      }
      bool acceptedImported = false;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, set) => AlertDialog(
            scrollable: true,
            title: Text(ctx.tr('Upload .gcode')),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PrintJobDetails(
                    selectedJob,
                    acceptedImported: acceptedImported,
                    onAcceptImported: (value) =>
                        set(() => acceptedImported = value),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    ctx.tr('The file will be saved without starting a print.'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.tr('Back')),
              ),
              FilledButton(
                key: const Key('bambu-confirm-gcode-upload'),
                onPressed:
                    selectedJob.requiresCompatibilityApproval &&
                        !acceptedImported
                    ? null
                    : () => Navigator.pop(ctx, true),
                child: Text(ctx.tr('Upload')),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await studio.printToNetwork(
        selectedJob,
        start: false,
        acceptImported: acceptedImported,
      );
      if (mounted) _showUploadMessage(result.message);
    } finally {
      if (mounted) setState(() => _confirmingUpload = false);
    }
  }

  void _showUploadMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.trDeviceMessage(message))));
  }
}
