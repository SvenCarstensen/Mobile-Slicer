import '../../services/bambu/printer_protocol.dart';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'printer_controller.dart';
import 'ams_drying.dart';

class AmsControls extends StatelessWidget {
  final PrinterController printer;
  bool get _blocked =>
      printer.busy || PrinterProtocol.requiresSignedCommands(printer.telemetry);
  const AmsControls({super.key, required this.printer});
  bool get idle => ![
    'RUNNING',
    'PREPARE',
    'PAUSE',
  ].contains(printer.telemetry['gcode_state']);

  Future<void> change(
    BuildContext context,
    Map<String, dynamic> tray,
    bool unload,
  ) async {
    final temperature = TextEditingController(
      text: '${tray['nozzle_temp_min'] ?? 220}',
    );
    String? error;
    int? extruder;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          scrollable: true,
          title: Text(
            unload
                ? context.tr('Unload filament')
                : context.tr('Load {0}', [tray['label']]),
          ),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(
                    'The printer heats the nozzle and moves the filament. Choose a temperature suitable for the material.',
                  ),
                ),
                TextField(
                  controller: temperature,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: context.tr('Target temperature in °C'),
                    errorText: error == null ? null : context.tr(error!),
                  ),
                ),
                DropdownButton<int>(
                  value: extruder ?? -1,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem(
                      value: -1,
                      child: Text(context.tr('Active extruder')),
                    ),
                    DropdownMenuItem(
                      value: 0,
                      child: Text(context.tr('Extruder 0 (dual nozzle)')),
                    ),
                    DropdownMenuItem(
                      value: 1,
                      child: Text(context.tr('Extruder 1 (dual nozzle)')),
                    ),
                  ],
                  onChanged: (v) =>
                      setState(() => extruder = v == -1 ? null : v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final value = int.tryParse(temperature.text);
                if (value == null || value < 170 || value > 320) {
                  setState(() => error = 'Enter 170–320 °C');
                  return;
                }
                Navigator.pop(context, true);
              },
              child: Text(context.tr(unload ? 'Unload' : 'Load')),
            ),
          ],
        ),
      ),
    );
    if (accepted == true && printer.connected && !_blocked && idle) {
      await printer.control({
        'action': unload ? 'amsUnload' : 'amsLoad',
        'ams': tray['ams'],
        'slot': tray['tray'],
        'temperature': int.parse(temperature.text),
        'current': (printer.telemetry['nozzle_temper'] as num?)?.round() ?? 0,
        'extruder': ?extruder,
      });
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    temperature.dispose();
  }

  Future<void> settings(BuildContext context, int ams) async {
    bool startup = false, insertion = true, remaining = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          scrollable: true,
          title: Text(context.tr('AMS {0} · Reader settings', [ams + 1])),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(context.tr('These settings will be sent to the printer.')),
                CheckboxListTile(
                  title: Text(context.tr('Read at startup')),
                  value: startup,
                  onChanged: (v) => setState(() => startup = v!),
                ),
                CheckboxListTile(
                  title: Text(context.tr('Read on insertion')),
                  value: insertion,
                  onChanged: (v) => setState(() => insertion = v!),
                ),
                CheckboxListTile(
                  title: Text(context.tr('Estimate remaining filament')),
                  value: remaining,
                  onChanged: (v) => setState(() => remaining = v!),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
    if (accepted == true && printer.connected && idle) {
      await printer.control({
        'action': 'amsSettings',
        'ams': ams,
        'startup': startup,
        'insertion': insertion,
        'remaining': remaining,
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (printer.trays.isEmpty)
        Text(context.tr('No AMS data received from the printer yet.')),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tray in printer.trays)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${tray['label']} · ${tray['tray_type'] ?? context.tr('Empty / unknown')}',
                    ),
                    if (tray['remain'] != null)
                      Text(context.tr('{0} % remaining', [tray['remain']])),
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed:
                              _blocked || !idle || (tray['ams'] as int) > 15
                              ? null
                              : () => change(context, tray, false),
                          child: Text(context.tr('Load')),
                        ),
                        TextButton(
                          onPressed:
                              _blocked || !idle || (tray['ams'] as int) > 15
                              ? null
                              : () => change(context, tray, true),
                          child: Text(context.tr('Unload')),
                        ),
                        TextButton(
                          onPressed:
                              _blocked || !idle || (tray['ams'] as int) > 15
                              ? null
                              : () => printer.control({
                                  'action': 'amsRfid',
                                  'ams': tray['ams'],
                                  'slot': tray['tray'],
                                }),
                          child: Text(context.tr('Read RFID')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      if (printer.trays.isNotEmpty)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final ams
                in printer.trays
                    .map((t) => t['ams'] as int)
                    .toSet()
                    .where((id) => id <= 15))
              TextButton(
                onPressed: _blocked || !idle
                    ? null
                    : () => settings(context, ams),
                child: Text(context.tr('Configure AMS {0}', [ams + 1])),
              ),
            PopupMenuButton<bool>(
              enabled: !_blocked,
              tooltip: context.tr('Automatic spool switching'),
              onSelected: (v) =>
                  printer.control({'action': 'amsBackup', 'enabled': v}),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: true,
                  child: Text(context.tr('Enable spool switching')),
                ),
                PopupMenuItem(
                  value: false,
                  child: Text(context.tr('Disable spool switching')),
                ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(context.tr('Automatic spool switching')),
              ),
            ),
            for (final pair in [
              ('pause', 'Pause AMS'),
              ('resume', 'Resume AMS'),
              ('abort', 'Cancel AMS operation'),
            ])
              TextButton(
                onPressed: _blocked
                    ? null
                    : () async {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(ctx.tr(pair.$2)),
                            content: Text(
                              context.tr('Apply to the current AMS operation?'),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(context.tr('Back')),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: Text(context.tr('Apply')),
                              ),
                            ],
                          ),
                        );
                        if (ok == true && printer.connected) {
                          await printer.control({
                            'action': 'amsControl',
                            'value': pair.$1,
                          });
                        }
                      },
                child: Text(context.tr(pair.$2)),
              ),
          ],
        ),
      AmsDryingPanel(printer: printer),
      if (printer.state['lastCommand'] case final Map reply)
        Text(
          context.tr('Printer response: {0} · {1} {2}', [
            reply['command'] ?? '',
            reply['result'] ?? '',
            reply['reason'] ?? '',
          ]),
        ),
    ],
  );
}
