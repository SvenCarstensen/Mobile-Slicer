import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import 'printer_controller.dart';

/// Display only known public telemetry fields. Never render entire reports,
/// module serial numbers, stream URLs, or LAN credentials.
/// https://github.com/Doridian/OpenBambuAPI/blob/main/mqtt.md
class LanPrinterDetails extends StatelessWidget {
  const LanPrinterDetails({super.key, required this.printer});
  final PrinterController printer;

  static int? _uint(Object? value) {
    final n = value is int
        ? value
        : value is String && value.length <= 10
        ? int.tryParse(value, radix: 10)
        : null;
    return n != null && n >= 0 && n <= 0xffffffff ? n : null;
  }

  static String? _text(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 128 ||
        RegExp(
          r'[\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
        ).hasMatch(value)) {
      return null;
    }
    return value.trim().isEmpty ? null : value.trim();
  }

  static String _hex(int n) =>
      n.toRadixString(16).padLeft(8, '0').toUpperCase();

  // Health Management System codes are two 32-bit words in four groups.
  // https://github.com/voska/bambu/blob/main/docs/protocol.md#hms
  static Iterable<String> _alerts(Map<String, dynamic> p) sync* {
    final error = _uint(p['print_error']);
    if (error != null && error != 0) yield '0x${_hex(error)}';
    final alerts = p['hms'];
    if (alerts is! List) return;
    for (final entry in alerts.take(24).whereType<Map>()) {
      final attr = _uint(entry['attr']);
      final code = _uint(entry['code']);
      if (attr == null || code == null || (code == 0 && attr == 0)) continue;
      final words = _hex(attr) + _hex(code);
      yield 'HMS ${[for (int i = 0; i < 16; i += 4) words.substring(i, i + 4)].join('_')}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = printer.telemetry;
    final alerts = _alerts(p).toSet();
    final layer = _uint(p['layer_num']);
    final total = _uint(p['total_layer_num']);
    final speed = _uint(p['spd_mag']);
    final task = _text(p['subtask_name']) ?? _text(p['gcode_file']);
    final wifi = _text(p['wifi_signal']);
    final diam = double.tryParse(_text(p['nozzle_diameter']?.toString()) ?? '');
    final chamber = p['chamber_temper'];
    final lights = p['lights_report'];
    final camera = p['ipcam'];
    final telemetry = printer.state['telemetry'];
    final info = telemetry is Map ? telemetry['info'] : null;
    final modules = info is Map ? info['module'] : null;
    final ams = p['ams'];
    final feeder = ams is Map ? _uint(ams['tray_now']) : null;
    final details = <(String, String)>[
      if (feeder == 254) ('Active filament', context.tr('External spool')),
      if (feeder != null && feeder < 16)
        ('Active filament', 'AMS ${feeder ~/ 4 + 1} · ${feeder % 4 + 1}'),
      if (task != null) ('Printer job', task.split(RegExp(r'[/\\]')).last),
      if (layer != null && total != null && total > 0 && layer <= total)
        ('Layer progress', '$layer / $total'),
      if (speed != null && speed > 0 && speed <= 1000)
        ('Print speed', '$speed %'),
      if (wifi != null &&
          RegExp(r'^-?\d{1,3}\s?dBm$', caseSensitive: false).hasMatch(wifi))
        ('Wi-Fi signal', wifi),
      if (diam != null && diam > 0 && diam <= 5)
        ('Nozzle diameter', '$diam mm'),
      // Some open-frame machines publish a placeholder instead of a sensor.
      if (chamber is num &&
          chamber.isFinite &&
          chamber >= -30 &&
          chamber < 200 &&
          RegExp(
            r'\b(X1|H2|H3)',
            caseSensitive: false,
          ).hasMatch(printer.model ?? ''))
        ('Chamber temperature', '$chamber °C'),
      if (p['sdcard'] is bool)
        (
          'SD card',
          context.tr(p['sdcard'] == true ? 'Inserted' : 'Not detected'),
        ),
      if (lights is List)
        for (final lamp in lights.take(8).whereType<Map>())
          if (lamp['node'] == 'chamber_light' &&
              const {'on', 'off'}.contains(lamp['mode']))
            ('Chamber light', context.tr(lamp['mode'] == 'on' ? 'On' : 'Off')),
      if (camera is Map && camera['rtsp_url'] == 'disable')
        ('Camera', context.tr('LAN live view is disabled on the printer.')),
      if (modules is List)
        for (final module in modules.take(24).whereType<Map>())
          if (_text(module['name']) != null && _text(module['sw_ver']) != null)
            (
              'Firmware',
              '${_text(module['name'])} · ${_text(module['sw_ver'])}',
            ),
    ];
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              children: [
                Text(
                  context.tr('Printer details'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                TextButton.icon(
                  key: const Key('lan-refresh-status'),
                  onPressed: !printer.connected || printer.busy
                      ? null
                      : printer.refreshStatus,
                  icon: const Icon(Icons.refresh),
                  label: Text(context.tr('Refresh status')),
                ),
              ],
            ),
            if (alerts.isNotEmpty) ...[
              Text(
                context.tr('Printer alerts'),
                style: const TextStyle(color: Colors.orangeAccent),
              ),
              for (final alert in alerts) SelectableText(alert),
            ],
            if (details.isEmpty && alerts.isEmpty)
              Text(context.tr('Waiting for status')),
            Wrap(
              spacing: 16,
              runSpacing: 10,
              children: [
                for (final (label, value) in details)
                  SizedBox(
                    width: 194,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.tr(label),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        Text(
                          value,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
