import '../../l10n/strings.dart';
import '../device/device_message.dart';
import 'package:flutter/material.dart';
import '../../domain/print_settings.dart';
import '../../domain/printer_connection.dart';
import 'settings_panel.dart';

class PrinterConnectionDialogResult {
  final PrinterConnectionConfig? config;
  final bool cleared;
  const PrinterConnectionDialogResult.saved(this.config) : cleared = false;
  const PrinterConnectionDialogResult.cleared() : config = null, cleared = true;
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
/// supporting all 17 OrcaSlicer 2.5.4 print host types plus Bambu Lab LAN.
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
  String? _hostOrigin;
  String? _approvedHttpOrigin;
  String? _approvedWebUiHttpOrigin;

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
    _hostOrigin = _originForInput(initialHost);
    _approvedHttpOrigin = initial?.approvedHttpOrigin;
    _approvedWebUiHttpOrigin = initial?.approvedWebUiHttpOrigin;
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
    super.dispose();
  }

  void _onHostTypeChanged(PrintHostType? next) {
    if (next == null || next == _hostType) return;
    setState(() {
      _hostType = next;
      _testResult = null;
      _authType = PrintHostAuthType.apiKey;
      _clearHttpCredentials();
      _webUi.clear();
      _portOrPrinter.clear();
      _serial.clear();
      _accessCode.clear();
      _approvedHttpOrigin = null;
      _approvedWebUiHttpOrigin = null;
      _useWebUiInDeviceTab = false;
      final current = _host.text.trim();
      if (_cloudDefaults.contains(current)) {
        _host.text = '';
      }
      if (next.defaultHost != null &&
          (_host.text.trim().isEmpty || next.hostReadOnly)) {
        _host.text = next.defaultHost!;
      }
      _hostOrigin = _originForInput(_host.text);
    });
  }

  void _clearHttpCredentials() {
    _apiKey.clear();
    _user.clear();
    _password.clear();
  }

  String? _originForInput(String input) => _hostType == PrintHostType.bambuLan
      ? input.trim().toLowerCase()
      : parsePrintHostUri(input)?.origin;

  void _onHostChanged(String input) {
    final origin = _originForInput(input);
    setState(() {
      if (_hostOrigin != origin) {
        _clearHttpCredentials();
        if (_hostType == PrintHostType.bambuLan) {
          _serial.clear();
          _accessCode.clear();
        }
        _approvedHttpOrigin = null;
        _hostOrigin = origin;
      }
      _testResult = null;
    });
  }

  bool get _showApiKey =>
      _hostType.supportsApiKey &&
      (!_hostType.supportsAuthorizationType ||
          _authType == PrintHostAuthType.apiKey);

  bool get _showUserPassword =>
      _hostType.usesUserPasswordOnly ||
      (_hostType.supportsAuthorizationType &&
          _authType == PrintHostAuthType.httpDigest);

  PrinterConnectionConfig _currentConfig() => PrinterConnectionConfig(
    hostType: _hostType,
    host: _host.text.trim(),
    webUiUrl: _hostType.supportsSimplyPrintWebUiToggle
        ? (_useWebUiInDeviceTab ? 'https://simplyprint.io/panel' : '')
        : _hostType.supportsWebUi
        ? _webUi.text.trim()
        : '',
    authType: _authType,
    apiKey: _showApiKey ? _apiKey.text.trim() : '',
    username: _showUserPassword ? _user.text.trim() : '',
    password: _showUserPassword ? _password.text : '',
    portOrPrinter: _hostType.supportsMultiplePrinters
        ? _portOrPrinter.text.trim()
        : '',
    serialNumber:
        _hostType == PrintHostType.bambuLan ||
            _hostType.supportsFlashforgeSerial
        ? _serial.text.trim()
        : '',
    accessCode: _hostType == PrintHostType.bambuLan
        ? _accessCode.text.trim()
        : '',
    approvedHttpOrigin: _approvedHttpOrigin,
    approvedWebUiHttpOrigin: _approvedWebUiHttpOrigin,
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
    final hostUri = parsePrintHostUri(_host.text);
    final webUiUri = parsePrintHostUri(_webUi.text);

    final apiKeyLabel = switch (_hostType) {
      PrintHostType.flashforge => context.tr('API Key / Check Code'),
      PrintHostType.duet ||
      PrintHostType.flashAir => context.tr('Password / API Key'),
      PrintHostType.obico => context.tr('Auth Token / API Key'),
      _ => context.tr('API Key / Password'),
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
                        Text(
                          context.tr('Printer Wi-Fi connection'),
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
                    tooltip: context.tr('Close'),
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
                      decoration: InputDecoration(
                        labelText: context.tr('Host Type'),
                        border: OutlineInputBorder(),
                        prefixIcon: Icon(Icons.router_outlined),
                      ),
                      items: [
                        for (final type in PrintHostType.values)
                          DropdownMenuItem(
                            value: type,
                            child: Text(
                              context.tr(type.label),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _testing ? null : _onHostTypeChanged,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      context.tr(_hostType.description),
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
                            readOnly: _hostType.hostReadOnly || _testing,
                            onChanged: _onHostChanged,
                            keyboardType: TextInputType.url,
                            autocorrect: false,
                            decoration: InputDecoration(
                              labelText: _hostType == PrintHostType.bambuLan
                                  ? context.tr('Printer IP or hostname')
                                  : context.tr('Hostname, IP or URL'),
                              hintText: _hostType == PrintHostType.bambuLan
                                  ? '192.168.1.42'
                                  : context.tr(
                                      'https://mainsail.local or 192.168.1.50',
                                    ),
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
                            label: Text(context.tr('Test')),
                          ),
                        ),
                      ],
                    ),
                    if (_hostType != PrintHostType.bambuLan &&
                        hostUri != null &&
                        isLanHttpUri(hostUri))
                      CheckboxListTile(
                        key: const Key('wifi-allow-http'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          context.tr('Allow HTTP for this local printer'),
                        ),
                        subtitle: Text(
                          context.tr(
                            'HTTP sends requests and credentials without encryption.',
                          ),
                        ),
                        value: _approvedHttpOrigin == hostUri.origin,
                        onChanged: _testing
                            ? null
                            : (allow) => setState(() {
                                _approvedHttpOrigin = allow == true
                                    ? hostUri.origin
                                    : null;
                                _testResult = null;
                              }),
                      ),
                    if (_hostType == PrintHostType.bambuLan) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-serial-field'),
                        controller: _serial,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: context.tr('Serial number'),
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
                          labelText: context.tr('LAN access code'),
                          hintText: context.tr(
                            '8-character code from printer screen',
                          ),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _hideSecret
                                ? context.tr('Show')
                                : context.tr('Hide'),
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
                      Text(
                        context.tr(
                          'Enable LAN Mode (and Developer Mode on current firmware) on your Bambu Lab printer. Saved credentials also pre-fill the Device tab.',
                        ),
                        style: TextStyle(fontSize: 12, color: Colors.white60),
                      ),
                    ],
                    if (_hostType.supportsWebUi) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-webui-field'),
                        controller: _webUi,
                        readOnly: _testing,
                        onChanged: (input) => setState(() {
                          if (parsePrintHostUri(input)?.origin !=
                              _approvedWebUiHttpOrigin) {
                            _approvedWebUiHttpOrigin = null;
                          }
                          _testResult = null;
                        }),
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: context.tr('Device UI URL (optional)'),
                          hintText: 'https://mainsail.local',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      if (webUiUri != null &&
                          isLanHttpUri(webUiUri, requireIp: true) &&
                          _approvedHttpOrigin != webUiUri.origin)
                        CheckboxListTile(
                          key: const Key('wifi-allow-web-http'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            context.tr('Allow HTTP for this local Device UI'),
                          ),
                          subtitle: Text(
                            context.tr(
                              'HTTP sends page data and sign-in information without encryption.',
                            ),
                          ),
                          value: _approvedWebUiHttpOrigin == webUiUri.origin,
                          onChanged: _testing
                              ? null
                              : (allow) => setState(() {
                                  _approvedWebUiHttpOrigin = allow == true
                                      ? webUiUri.origin
                                      : null;
                                  _testResult = null;
                                }),
                        ),
                    ],
                    if (_hostType.supportsSimplyPrintWebUiToggle) ...[
                      const SizedBox(height: 10),
                      SwitchListTile(
                        key: const Key('wifi-simplyprint-webui'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          context.tr('View print host webui in Device tab'),
                        ),
                        subtitle: Text(
                          context.tr(
                            'Show https://simplyprint.io/panel in the Device tab',
                          ),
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
                        decoration: InputDecoration(
                          labelText: context.tr('Authorization Type'),
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final auth in PrintHostAuthType.values)
                            DropdownMenuItem(
                              value: auth,
                              child: Text(context.tr(auth.label)),
                            ),
                        ],
                        onChanged: _testing
                            ? null
                            : (value) {
                                if (value == null || value == _authType) return;
                                setState(() {
                                  _clearHttpCredentials();
                                  _authType = value;
                                  _testResult = null;
                                });
                              },
                      ),
                    ],
                    if (_showApiKey) ...[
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
                            tooltip: _hideSecret
                                ? context.tr('Show')
                                : context.tr('Hide'),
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
                    if (_showUserPassword) ...[
                      const SizedBox(height: 14),
                      TextField(
                        key: const Key('wifi-user-field'),
                        controller: _user,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: _hostType == PrintHostType.ultimaker
                              ? context.tr('Username / API ID')
                              : context.tr('Username'),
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
                              ? context.tr('Password / API Key')
                              : context.tr('Password'),
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                            tooltip: _hideSecret
                                ? context.tr('Show')
                                : context.tr('Hide'),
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
                        decoration: InputDecoration(
                          labelText: context.tr('Flashforge serial number'),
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
                              ? context.tr('Printer slug / Port')
                              : context.tr('Printer / Port'),
                          hintText: _hostType == PrintHostType.repetier
                              ? 'MyPrinter'
                              : context.tr('Printer name or [ID]'),
                          border: const OutlineInputBorder(),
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
                                context.trDeviceMessage(_testResult!.message),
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
                      label: Text(context.tr('Remove')),
                    ),
                  OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.tr('Cancel')),
                  ),
                  FilledButton.icon(
                    key: const Key('wifi-save-button'),
                    onPressed: _testing ? null : _save,
                    icon: const Icon(Icons.check, size: 16),
                    label: Text(context.tr('Save')),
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
