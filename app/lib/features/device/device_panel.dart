import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'device_message.dart';
import 'camera_panel.dart';
import 'ams_controls.dart';
import 'device_controls.dart';
import 'cloud_panel.dart';
import 'print_host_panel.dart';
import '../../domain/multicolor.dart';
import '../../domain/print_settings.dart';
import '../../domain/printer_connection.dart';
import '../studio/printer_connection_dialog.dart';
import '../studio/print_job_details.dart';
import '../studio/studio_controller.dart';
import '../studio/settings_panel.dart';

class DevicePanel extends StatefulWidget {
  final StudioController studio;
  const DevicePanel({super.key, required this.studio});
  @override
  State<DevicePanel> createState() => _DevicePanelState();
}

class _DevicePanelState extends State<DevicePanel> {
  final host = TextEditingController(),
      serial = TextEditingController(),
      code = TextEditingController();
  String? model;
  String? _syncedPrinterId;

  void _syncSavedBambuLan() {
    final saved = widget.studio.activePrinterConnection;
    if (saved == null || saved.hostType != PrintHostType.bambuLan) return;
    if (_syncedPrinterId == widget.studio.printer.id && host.text.isNotEmpty) {
      return;
    }
    _syncedPrinterId = widget.studio.printer.id;
    host.text = saved.host;
    serial.text = saved.serialNumber;
    code.text = saved.accessCode;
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
        if (savedWifi != null && savedWifi.hostType != PrintHostType.bambuLan) {
          return PrintHostPanel(
            key: ValueKey(
              'print-host-${widget.studio.printer.id}-${savedWifi.hostType.id}',
            ),
            studio: widget.studio,
            config: savedWifi,
            onOpenWifiSettings: _openWifiSettings,
          );
        }
        if (savedWifi == null && !widget.studio.printer.isBambu) {
          return UnconfiguredHostPanel(
            key: ValueKey('unconfigured-host-${widget.studio.printer.id}'),
            studio: widget.studio,
            onConfigure: _openWifiSettings,
          );
        }
        _syncSavedBambuLan();
        final p = c.telemetry;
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
                    OutlinedButton.icon(
                      onPressed: widget.studio.busy ? null : _openWifiSettings,
                      icon: Icon(
                        Icons.wifi,
                        size: 16,
                        color: savedWifi != null ? orcaAccent : null,
                      ),
                      label: Text(
                        context.tr(savedWifi?.hostType.label ?? 'Wi-Fi setup'),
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
              context.tr('Bambu Lab LAN connection · Open Bamboo Networking'),
              style: const TextStyle(color: Colors.white60),
            ),
            CloudPanel(
              cloud: widget.studio.cloud,
              onUseLan: (device) {
                serial.text = '${device['dev_id'] ?? ''}';
                code.text = '${device['access_code'] ?? ''}';
                setState(() {});
              },
            ),
            if (c.connected) ...[
              CameraPanel(printer: c),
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
                          'Enable LAN mode on the printer. Current firmware also requires Developer Mode for control and print start. Find the IP address, serial number, and LAN access code on the printer.',
                        ),
                      ),
                      const SizedBox(height: 18),
                      DropdownButtonFormField<String>(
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
                              (p) => DropdownMenuItem(value: p, child: Text(p)),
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
                                  printer:
                                      model ??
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
              const SizedBox(height: 18),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  OutlinedButton.icon(
                    onPressed: c.busy || !running
                        ? null
                        : () => c.command('pause'),
                    icon: const Icon(Icons.pause),
                    label: Text(context.tr('Pause')),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy || p['gcode_state'] != 'PAUSE'
                        ? null
                        : () => c.command('resume'),
                    icon: const Icon(Icons.play_arrow),
                    label: Text(context.tr('Resume')),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy || !running ? null : () => _stop(),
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
              Text(
                context.tr('Current build plate'),
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.studio.printPackage == null
                    ? context.tr('Slice a build plate in “Prepare” first.')
                    : '${widget.studio.projectName} · ${widget.studio.printer.presetName}',
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  FilledButton.icon(
                    onPressed:
                        c.busy || running || widget.studio.printPackage == null
                        ? null
                        : () => _send(true),
                    icon: const Icon(Icons.print),
                    label: Text(context.tr('Print plate')),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy || widget.studio.printPackage == null
                        ? null
                        : () => _send(false),
                    icon: const Icon(Icons.upload_file),
                    label: Text(context.tr('Upload only')),
                  ),
                  OutlinedButton.icon(
                    onPressed: c.busy ? null : c.loadFiles,
                    icon: const Icon(Icons.folder_open),
                    label: Text(context.tr('Load printer files')),
                  ),
                ],
              ),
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
              context.tr(c.message),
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

  Future<void> _send(bool start) async {
    final studio = widget.studio, c = studio.network;
    if (c.model != studio.printer.label) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              'The print profile does not match the connected printer model.',
            ),
          ),
        ),
      );
      return;
    }
    final job = await studio.preparePrintJob(connectedLanOnly: true);
    if (!mounted) return;
    if (job == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr(
              studio.error ?? 'The print file or printer connection changed.',
            ),
          ),
        ),
      );
      return;
    }
    final slots = AmsTrayMatcher.matchTrays(
      filamentNames: studio.filamentNames,
      filamentColors: studio.filamentColors,
      trays: c.trays,
    );
    bool leveling = true;
    bool acceptedImported = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          title: Text(ctx.tr(start ? 'Send print job' : 'Upload print file')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PrintJobDetails(
                  job,
                  acceptedImported: acceptedImported,
                  onAcceptImported: start
                      ? (value) => set(() => acceptedImported = value)
                      : null,
                ),
                const SizedBox(height: 16),
                for (var filament = 0; filament < slots.length; filament++)
                  DropdownButtonFormField<int>(
                    initialValue: slots[filament],
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: ctx.tr('Filament {0}: source', [filament + 1]),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: -1,
                        child: Text(context.tr('External spool')),
                      ),
                      for (final t in c.trays)
                        DropdownMenuItem(
                          value: t['slot'] as int,
                          child: Text(
                            '${t['label']} · ${t['tray_type'] ?? ctx.tr('Unknown')}',
                          ),
                        ),
                    ],
                    onChanged: (v) => set(() => slots[filament] = v ?? -1),
                  ),
                if (start)
                  CheckboxListTile(
                    value: leveling,
                    onChanged: (v) => set(() => leveling = v ?? true),
                    title: Text(context.tr('Bed leveling')),
                    contentPadding: EdgeInsets.zero,
                  ),
                const SizedBox(height: 10),
                Text(
                  ctx.tr(
                    start
                        ? 'Clear the build plate and load suitable filament. The job starts on the connected printer after the upload.'
                        : 'The file will be saved without starting a print.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Back')),
            ),
            FilledButton(
              onPressed:
                  start &&
                      ((job.requiresCompatibilityApproval &&
                              !acceptedImported) ||
                          (slots.length > 1 && slots.any((s) => s < 0)))
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(ctx.tr(start ? 'Start print' : 'Upload')),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) {
      final result = await studio.printToNetwork(
        job,
        start: start,
        acceptImported: acceptedImported,
        amsMapping: slots.every((s) => s < 0) ? <int>[] : slots,
        leveling: leveling,
      );
      if (mounted && !result.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.trDeviceMessage(result.message))),
        );
      }
    }
  }
}
