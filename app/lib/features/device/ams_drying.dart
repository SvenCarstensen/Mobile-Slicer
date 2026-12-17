import '../../services/bambu/printer_protocol.dart';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'device_message.dart';
import 'printer_controller.dart';

class AmsDryingPanel extends StatelessWidget {
  final PrinterController printer;
  bool get _blocked =>
      printer.busy || PrinterProtocol.requiresSignedCommands(printer.telemetry);
  const AmsDryingPanel({super.key, required this.printer});
  static String statusLabel(int status) => switch (status) {
    0 => 'Off',
    1 => 'Checking',
    2 => 'Drying',
    3 => 'Cooling down',
    4 => 'Stopping',
    5 => 'Error',
    6 => 'Heater error',
    7 => 'Device test',
    _ => 'Unknown',
  };
  Future<void> start(BuildContext context, Map<String, dynamic> dryer) async {
    final settings = dryer['settings'] as Map? ?? {};
    int setting(String key, int fallback, int min, int max) {
      final value = int.tryParse('${settings[key]}');
      return value != null && value >= min && value <= max ? value : fallback;
    }

    final temperature = TextEditingController(
      text:
          '${setting('dry_temperature', 45, dryer['minTemp'] as int, dryer['maxTemp'] as int)}',
    );
    final hours = TextEditingController(
      text: '${setting('dry_duration', 4, 1, 72)}',
    );
    final material = '${settings['dry_filament'] ?? ''}'.trim();
    final filament = TextEditingController(
      text: material.isEmpty ? 'PLA' : material,
    );
    String? error;
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, set) => AlertDialog(
          title: Text(context.tr('{0} · Drying', [dryer['name']])),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(
                      'Choose settings suitable for all loaded filaments and spools. Starting drying heats the AMS.',
                    ),
                  ),
                  TextField(
                    controller: filament,
                    decoration: InputDecoration(
                      labelText: context.tr('Material (e.g. PLA, PETG, PA-CF)'),
                    ),
                  ),
                  TextField(
                    controller: temperature,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: context.tr('Temperature ({0}–{1} °C)', [
                        dryer['minTemp'],
                        dryer['maxTemp'],
                      ]),
                    ),
                  ),
                  TextField(
                    controller: hours,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: context.tr('Duration (1–72 hours)'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      'Drying runs on the printer and continues when the app is closed.',
                    ),
                  ),
                  if (error != null)
                    Text(
                      context.tr(error!),
                      style: const TextStyle(color: Colors.orangeAccent),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final t = int.tryParse(temperature.text),
                    h = int.tryParse(hours.text);
                if (t == null ||
                    t < (dryer['minTemp'] as int) ||
                    t > (dryer['maxTemp'] as int) ||
                    h == null ||
                    h < 1 ||
                    h > 72 ||
                    !RegExp(
                      r'^[A-Za-z0-9 _-]{1,32}$',
                    ).hasMatch(filament.text.trim())) {
                  set(
                    () => error =
                        'Enter a material, an allowed temperature, and 1–72 hours.',
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: Text(context.tr('Start drying')),
            ),
          ],
        ),
      ),
    );
    if (approved == true && printer.connected && !_blocked) {
      await printer.control({
        'action': 'amsDrying',
        'ams': dryer['id'],
        'enabled': true,
        'temperature': int.parse(temperature.text),
        'hours': int.parse(hours.text),
        'filament': filament.text.trim(),
      });
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    temperature.dispose();
    hours.dispose();
    filament.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: printer,
    builder: (_, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          context.tr('AMS drying'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        if (printer.dryers.isEmpty)
          Text(context.tr('No AMS dryer data received yet.')),
        for (final dryer in printer.dryers)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('{0} · ID {1} · {2}', [
                      dryer['name'],
                      dryer['id'],
                      context.tr(statusLabel(dryer['status'] as int? ?? -1)),
                    ]),
                  ),
                  Text(
                    context.tr('{0} °C · {1} % humidity · {2} min remaining', [
                      dryer['temperature'] ?? '–',
                      dryer['humidity'] ?? '–',
                      dryer['minutes'] ?? 0,
                    ]),
                  ),
                  if (dryer['reason'] != null && dryer['reason'] != '')
                    Text(
                      context.trDeviceMessage('${dryer['reason']}'),
                      style: const TextStyle(color: Colors.white60),
                    ),
                  Wrap(
                    spacing: 12,
                    children: [
                      FilledButton.icon(
                        onPressed:
                            !printer.connected ||
                                _blocked ||
                                dryer['startable'] != true
                            ? null
                            : () => start(context, dryer),
                        icon: const Icon(Icons.air),
                        label: Text(context.tr('Configure drying')),
                      ),
                      OutlinedButton(
                        onPressed:
                            !printer.connected ||
                                _blocked ||
                                dryer['supported'] != true ||
                                dryer['status'] == 0
                            ? null
                            : () => printer.control({
                                'action': 'amsDrying',
                                'ams': dryer['id'],
                                'enabled': false,
                              }),
                        child: Text(context.tr('Stop drying')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}
