import 'package:flutter/material.dart';
import '../../domain/print_settings.dart';
import '../../domain/printer_connection.dart';
import 'settings_panel.dart';

class PrinterConnectionDialogResult {
  final PrinterConnectionConfig? config;
  final bool cleared;
  const PrinterConnectionDialogResult.saved(this.config) : cleared = false;
  const PrinterConnectionDialogResult.cleared()
    : config = null,
      cleared = true;
}

Future<PrinterConnectionDialogResult?> showPrinterConnectionDialog(
  BuildContext context, {
  required PrinterProfile printer,
  PrinterConnectionConfig? initial,
  PrintHostType? defaultHostType,
  PrinterConnectionTester tester = testPrinterConnection,
}) => showDialog<PrinterConnectionDialogResult>(
  context: context,
  builder: (_) => PrinterConnectionDialog(
    printer: printer,
    initial: initial,
    defaultHostType: defaultHostType,
    tester: tester,
  ),
);

/// Desktop-OrcaSlicer-style Physical Printer Wi-Fi / Network connection dialog
/// supporting all 17 OrcaSlicer 2.5.3 print host types plus Bambu Lab LAN.
class PrinterConnectionDialog extends StatefulWidget {
  final PrinterProfile printer;
  final PrinterConnectionConfig? initial;
  final PrintHostType? defaultHostType;
  final PrinterConnectionTester tester;

  const PrinterConnectionDialog({
    super.key,
    required this.printer,
    this.initial,
    this.defaultHostType,
    this.tester = testPrinterConnection,
  });

  @override
  State<PrinterConnectionDialog> createState() =>
      _PrinterConnectionDialogState();
}

class _PrinterConnectionDialogState extends State<PrinterConnectionDialog> {
  static const _cloudDefaults = {
    'https://connect.prusa3d.com',
    'https://app.obico.io',
    'https://simplyprint.io',
    'https://simplyprint.io/panel',
    'https://cloud.3dprinteros.com',
  };

  late PrintHostType _hostType;
  late PrintHostAuthType _authType;
  late bool _useWebUiInDeviceTab;

  late final TextEditingController _host;
  late final TextEditingController _webUi;
  late final TextEditingController _apiKey;
  late final TextEditingController _user;
  late final TextEditingController _password;
  late final TextEditingController _portOrPrinter;
  late final TextEditingController _serial;
  late final TextEditingController _accessCode;
  late final TextEditingController _caFile;

  bool _hideSecret = true;
  bool _testing = false;
  ConnectionTestResult? _testResult;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _hostType =
        initial?.hostType ??
        widget.defaultHostType ??
        PrintHostType.defaultForVendor(
          widget.printer.vendor,
          isBambu: widget.printer.isBambu,
        );
    _authType = initial?.authType ?? PrintHostAuthType.apiKey;
    _useWebUiInDeviceTab = initial?.useWebUiInDeviceTab ?? false;

    final initialHost = initial?.host.isNotEmpty == true
        ? initial!.host
        : (_hostType.defaultHost ?? '');
    _host = TextEditingController(text: initialHost);
    _webUi = TextEditingController(text: initial?.webUiUrl ?? '');
    _apiKey = TextEditingController(text: initial?.apiKey ?? '');
    _user = TextEditingController(text: initial?.username ?? '');
    _password = TextEditingController(text: initial?.password ?? '');
    _portOrPrinter = TextEditingController(text: initial?.portOrPrinter ?? '');
    _serial = TextEditingController(text: initial?.serialNumber ?? '');
    _accessCode = TextEditingController(text: initial?.accessCode ?? '');
    _caFile = TextEditingController(text: initial?.caFile ?? '');
  }

  @override
  void dispose() {
    _host.dispose();
    _webUi.dispose();
    _apiKey.dispose();
    _user.dispose();
    _password.dispose();
    _portOrPrinter.dispose();
    _serial.dispose();
    _accessCode.dispose();
    _caFile.dispose();
    super.dispose();
  }

  void _onHostTypeChanged(PrintHostType? next) {
    if (next == null || next == _hostType) return;
    setState(() {
      _hostType = next;
      _testResult = null;
      final current = _host.text.trim();
      if (_cloudDefaults.contains(current)) {
        _host.text = '';
      }
      if (next.defaultHost != null &&
          (_host.text.trim().isEmpty || next.hostReadOnly)) {
        _host.text = next.defaultHost!;
      }
    });
  }

  PrinterConnectionConfig _currentConfig() => PrinterConnectionConfig(
    hostType: _hostType,
    host: _host.text.trim(),
    webUiUrl: _hostType.supportsSimplyPrintWebUiToggle
        ? (_useWebUiInDeviceTab ? 'https://simplyprint.io/panel' : '')
        : _webUi.text.trim(),
    authType: _authType,
    apiKey: _apiKey.text.trim(),
    username: _user.text.trim(),
    password: _password.text,
    portOrPrinter: _portOrPrinter.text.trim(),
    serialNumber: _serial.text.trim(),
    accessCode: _accessCode.text.trim(),
    caFile: _caFile.text.trim(),
    useWebUiInDeviceTab: _useWebUiInDeviceTab,
  );

  Future<void> _runTest() async {
    if (_testing) return;
    final cfg = _currentConfig();
    final err = cfg.validate();
    if (err != null) {
      setState(() => _testResult = ConnectionTestResult(false, err));
      return;
    }
    setState(() {
      _testing = true;
      _testResult = null;
    });
    final res = await widget.tester(cfg);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _testResult = res;
    });
  }

  void _save() {
    final cfg = _currentConfig();
    final err = cfg.validate();
    if (err != null) {
      setState(() => _testResult = ConnectionTestResult(false, err));
      return;
    }
    Navigator.pop(context, PrinterConnectionDialogResult.saved(cfg));
  }

  @override
  Widget build(BuildContext context) {
    final showApiKey =
        _hostType.supportsApiKey &&
        (!_hostType.supportsAuthorizationType ||
            _authType == PrintHostAuthType.apiKey);
    final showUserPassword =
        _hostType.usesUserPasswordOnly ||
        (_hostType.supportsAuthorizationType &&
            _authType == PrintHostAuthType.httpDigest);

    final apiKeyLabel = switch (_hostType) {
      PrintHostType.flashforge => 'API Key / Check Code',
      PrintHostType.duet || PrintHostType.flashAir => 'Password / API Key',
      PrintHostType.obico => 'Auth Token / API Key',
      _ => 'API Key / Password',
    };

    return Dialog(
      backgroundColor: panelColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: orcaInputBorder),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 740),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
              child: Row(
                children: [
                  const Icon(Icons.wifi, color: orcaAccent, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Printer Wi-Fi connection',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.printer.presetName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: lineColor),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DropdownButtonFormField<PrintHostType>(
                      key: const Key('wifi-host-type'),
                      initialValue: _hostType,
                      isExpanded: true,
                      menuMaxHeight: 420,
                      decoration: const InputDecoration(
                        labelText: 'Host Type',
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.router_outlined),
                      ),
                      items: [
                        for (final type in PrintHostType.values)
                          DropdownMenuItem(
                            value: type,
                            child: Text(
                              type.label,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _testing ? null : _onHostTypeChanged,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _hostType.description,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('wifi-host-field'),
                            controller: _host,
                            readOnly: _hostType.hostReadOnly,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: InputDecoration(
                              labelText: _hostType == PrintHostType.bambuLan
                                  ? 'Printer IP or hostname'
                                  : 'Hostname, IP or URL',
                              hintText: _hostType == PrintHostType.bambuLan
                                  ? '192.168.1.42'
                                  : 'http://192.168.1.50 or mainsail.local',
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 54,
                          child: OutlinedButton.icon(
                            key: const Key('wifi-test-button'),
                            onPressed: _testing ? null : _runTest,
                            icon: _testing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.network_check, size: 18),
                            label: const Text('Test'),
                          ),
                        ),
                      ],
                    ),
                    if (_hostType == PrintHostType.bambuLan) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-serial-field'),
                        controller: _serial,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Serial number',
                          hintText: '01P00A000000000',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-access-code-field'),
                        controller: _accessCode,
                        obscureText: _hideSecret,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: 'LAN access code',
                          hintText: '8-character code from printer screen',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _hideSecret ? 'Show' : 'Hide',
                            onPressed: () =>
                                setState(() => _hideSecret = !_hideSecret),
                            icon: Icon(
                              _hideSecret
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Enable LAN Mode (and Developer Mode on current firmware) on your Bambu Lab printer. Saved credentials also pre-fill the Device tab.',
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                    ],
                    if (_hostType.supportsWebUi) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-webui-field'),
                        controller: _webUi,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Device UI URL (optional)',
                          hintText: 'http://192.168.1.50',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (_hostType.supportsSimplyPrintWebUiToggle) ...[
                      const SizedBox(height: 10),
                      SwitchListTile(
                        key: const Key('wifi-simplyprint-webui'),
                        contentPadding: EdgeInsets.zero,
                        title: const Text('View print host webui in Device tab'),
                        subtitle: const Text(
                          'Show https://simplyprint.io/panel in the Device tab',
                          style: TextStyle(fontSize: 12, color: Colors.white60),
                        ),
                        value: _useWebUiInDeviceTab,
                        onChanged: (v) =>
                            setState(() => _useWebUiInDeviceTab = v),
                      ),
                    ],
                    if (_hostType.supportsAuthorizationType) ...[
                      const SizedBox(height: 14),
                      DropdownButtonFormField<PrintHostAuthType>(
                        key: const Key('wifi-auth-type'),
                        initialValue: _authType,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Authorization Type',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final auth in PrintHostAuthType.values)
                            DropdownMenuItem(
                              value: auth,
                              child: Text(auth.label),
                            ),
                        ],
                        onChanged: (v) {
                          if (v != null) setState(() => _authType = v);
                        },
                      ),
                    ],
                    if (showApiKey) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-apikey-field'),
                        controller: _apiKey,
                        obscureText: _hideSecret,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: apiKeyLabel,
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _hideSecret ? 'Show' : 'Hide',
                            onPressed: () =>
                                setState(() => _hideSecret = !_hideSecret),
                            icon: Icon(
                              _hideSecret
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (showUserPassword) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-user-field'),
                        controller: _user,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _hostType == PrintHostType.ultimaker
                              ? 'Username / API ID'
                              : 'Username',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-password-field'),
                        controller: _password,
                        obscureText: _hideSecret,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _hostType == PrintHostType.ultimaker
                              ? 'Password / API Key'
                              : 'Password',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _hideSecret ? 'Show' : 'Hide',
                            onPressed: () =>
                                setState(() => _hideSecret = !_hideSecret),
                            icon: Icon(
                              _hideSecret
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (_hostType.supportsFlashforgeSerial) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-ff-serial-field'),
                        controller: _serial,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Flashforge serial number',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (_hostType.supportsMultiplePrinters) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-port-field'),
                        controller: _portOrPrinter,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _hostType == PrintHostType.repetier
                              ? 'Printer slug / Port'
                              : 'Printer / Port',
                          hintText: _hostType == PrintHostType.repetier
                              ? 'MyPrinter'
                              : 'Printer name or [ID]',
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (_hostType.supportsCaFile) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-cafile-field'),
                        controller: _caFile,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'HTTPS CA file (optional)',
                          hintText: 'Leave empty to use system certificates',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    if (_testResult != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        key: const Key('wifi-test-banner'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _testResult!.ok
                              ? const Color(0x33009688)
                              : const Color(0x33ff9800),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _testResult!.ok
                                ? orcaAccent
                                : Colors.orangeAccent,
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _testResult!.ok
                                  ? Icons.check_circle_outline
                                  : Icons.warning_amber_rounded,
                              size: 18,
                              color: _testResult!.ok
                                  ? orcaAccent
                                  : Colors.orangeAccent,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _testResult!.message,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: lineColor),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.initial != null)
                    TextButton.icon(
                      key: const Key('wifi-clear-button'),
                      onPressed: _testing
                          ? null
                          : () => Navigator.pop(
                              context,
                              const PrinterConnectionDialogResult.cleared(),
                            ),
                      icon: const Icon(Icons.link_off, size: 16),
                      label: const Text('Remove'),
                    ),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                  FilledButton.icon(
                    key: const Key('wifi-save-button'),
                    onPressed: _testing ? null : _save,
                    icon: const Icon(Icons.check, size: 16),
                    label: const Text('Save'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
