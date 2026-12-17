import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'device_message.dart';
import 'cloud_controller.dart';

class CloudPanel extends StatelessWidget {
  final CloudController cloud;
  final void Function(Map<String, dynamic>) onUseLan;
  const CloudPanel({super.key, required this.cloud, required this.onUseLan});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: cloud,
    builder: (_, _) => Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.cloud_outlined),
                SizedBox(width: 10),
                Text(
                  'Bambu Cloud',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (cloud.logoutPending)
              TextButton(
                onPressed: cloud.busy ? null : cloud.logout,
                child: Text(context.tr('Retry sign-out')),
              )
            else if (!cloud.loggedIn) ...[
              Text(
                defaultTargetPlatform == TargetPlatform.android
                    ? context.tr(
                        'Sign in directly with Bambu Lab. Your session is stored in Android Keystore on this device.',
                      )
                    : context.tr(
                        'Sign in directly with Bambu Lab. Your session is stored in the keychain on this iPad.',
                      ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 16,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<String>(
                    value: cloud.region,
                    items: [
                      DropdownMenuItem(
                        value: 'GLOBAL',
                        child: Text(context.tr('Global')),
                      ),
                      DropdownMenuItem(
                        value: 'CN',
                        child: Text(context.tr('China')),
                      ),
                    ],
                    onChanged: cloud.busy
                        ? null
                        : (v) {
                            cloud.region = v!;
                            cloud.notifyListeners();
                          },
                  ),
                  FilledButton.icon(
                    onPressed: cloud.busy
                        ? null
                        : () => cloud.login(
                            language: Localizations.localeOf(
                              context,
                            ).languageCode,
                            receivedPage: context.tr(
                              'Sign-in received. You can close this window.',
                            ),
                          ),
                    icon: const Icon(Icons.login),
                    label: Text(context.tr('Sign in with Bambu Lab')),
                  ),
                ],
              ),
            ] else ...[
              Text(
                '${cloud.accountName ?? context.tr('Bambu account')} · ${context.tr(cloud.connection == 'connected' ? 'Cloud connected' : 'Cloud disconnected')}',
              ),
              Wrap(
                spacing: 12,
                children: [
                  TextButton.icon(
                    onPressed: cloud.busy ? null : cloud.refreshDevices,
                    icon: const Icon(Icons.refresh),
                    label: Text(context.tr('Load printers')),
                  ),
                  TextButton(
                    onPressed: cloud.busy ? null : cloud.logout,
                    child: Text(context.tr('Sign out')),
                  ),
                ],
              ),
              for (final device in cloud.devices)
                Builder(
                  builder: (_) {
                    final id = device['dev_id'] as String? ?? '';
                    final telemetry = cloud.telemetry(id);
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                device['online'] == true
                                    ? Icons.print
                                    : Icons.print_disabled,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  '${device['name'] ?? device['dev_product_name'] ?? id}',
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${device['dev_product_name'] ?? ''} · $id\n${context.tr('{0} · {1} % · Nozzle {2} °C', [telemetry['gcode_state'] ?? context.tr(device['online'] == true ? 'Online' : 'Offline'), telemetry['mc_percent'] ?? 0, telemetry['nozzle_temper'] ?? '–'])}',
                          ),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              TextButton(
                                onPressed: () => onUseLan(device),
                                child: Text(context.tr('Use LAN credentials')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ExpansionTile(
                title: Text(context.tr('Cloud print history')),
                onExpansionChanged: (open) {
                  if (open && !cloud.historyLoaded && !cloud.busy) {
                    cloud.loadHistory();
                  }
                },
                children: [
                  DropdownButton<String>(
                    value:
                        cloud.devices.any(
                          (d) => d['dev_id'] == cloud.historyDevice,
                        )
                        ? cloud.historyDevice
                        : '',
                    isExpanded: true,
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(context.tr('All printers')),
                      ),
                      for (final d in cloud.devices)
                        DropdownMenuItem(
                          value: '${d['dev_id']}',
                          child: Text('${d['name'] ?? d['dev_id']}'),
                        ),
                    ],
                    onChanged: cloud.busy
                        ? null
                        : (v) => cloud.loadHistory(device: v),
                  ),
                  for (final task in cloud.history)
                    ListTile(
                      leading: Icon(
                        task['status'] == 2
                            ? Icons.check_circle_outline
                            : task['status'] == 3
                            ? Icons.error_outline
                            : Icons.print_outlined,
                      ),
                      title: Text(
                        '${task['title'] ?? task['designTitle'] ?? context.tr('Print job')}',
                      ),
                      subtitle: Text(
                        '${task['deviceName'] ?? task['deviceId'] ?? ''} · ${task['startTime'] ?? ''}\n${context.tr(switch (task['status']) {
                          1 => 'Printing',
                          2 => 'Completed',
                          3 => 'Failed',
                          4 => 'Print active',
                          _ => context.tr('Status {0}', [task['status'] ?? context.tr('unknown')]),
                        })}',
                      ),
                    ),
                  if (cloud.historyLoaded && cloud.history.isEmpty)
                    Text(context.tr('No print jobs found.')),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                        tooltip: context.tr('Previous page'),
                        onPressed: cloud.busy || cloud.historyOffset == 0
                            ? null
                            : () => cloud.loadHistory(
                                offset: (cloud.historyOffset - 20).clamp(
                                  0,
                                  100000,
                                ),
                              ),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text(
                        context.tr('{0}–{1} of {2}', [
                          cloud.historyOffset + (cloud.history.isEmpty ? 0 : 1),
                          cloud.historyOffset + cloud.history.length,
                          cloud.historyTotal,
                        ]),
                      ),
                      IconButton(
                        tooltip: context.tr('Next page'),
                        onPressed:
                            cloud.busy ||
                                cloud.historyOffset + 20 >= cloud.historyTotal
                            ? null
                            : () => cloud.loadHistory(
                                offset: cloud.historyOffset + 20,
                              ),
                        icon: const Icon(Icons.chevron_right),
                      ),
                      TextButton(
                        onPressed: cloud.busy
                            ? null
                            : () => cloud.loadHistory(
                                offset: cloud.historyOffset,
                              ),
                        child: Text(context.tr('Refresh')),
                      ),
                    ],
                  ),
                ],
              ),
              Text(
                context.tr(
                  'Use the LAN connection for print transfer and live camera viewing.',
                ),
                style: const TextStyle(color: Colors.white60),
              ),
            ],
            if (cloud.busy) const LinearProgressIndicator(),
            if (cloud.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(
                  context.trDeviceMessage(cloud.error!),
                  style: const TextStyle(color: Colors.orangeAccent),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
