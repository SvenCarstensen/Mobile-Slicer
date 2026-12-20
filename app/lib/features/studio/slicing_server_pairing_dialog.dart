import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../services/remote_engine.dart';
import '../../services/slicing_server_pairing.dart';
import '../../services/slicing_server_settings.dart';
import '../../services/slicing_server_transport.dart';

Future<bool> showSlicingServerPairing(
  BuildContext context,
  SlicingServerSettings settings,
) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PairingDialog(settings: settings),
    ) ??
    false;

class _PairingDialog extends StatefulWidget {
  const _PairingDialog({required this.settings});

  final SlicingServerSettings settings;

  @override
  State<_PairingDialog> createState() => _PairingDialogState();
}

class _PairingDialogState extends State<_PairingDialog> {
  List<DiscoveredSlicingServer> _servers = const [];
  DiscoveredSlicingServer? _scanned;
  SlicingServerPairing? _pairing;
  String? _code;
  String? _error;
  bool _finding = false;
  bool _scanning = false;
  bool _saving = false;
  bool _approved = false;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _browse();
  }

  @override
  void dispose() {
    _pairing?.close();
    super.dispose();
  }

  Future<void> _browse() async {
    setState(() {
      _finding = true;
      _error = null;
    });
    try {
      final found = await DiscoveredSlicingServer.browse();
      if (mounted) setState(() => _servers = found);
    } catch (_) {
      if (mounted) setState(() => _servers = const []);
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  Future<void> _scan() async {
    final cancel = context.tr('Cancel');
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final server = await SlicingServerPairing.scan(cancel);
      if (mounted && server != null) setState(() => _scanned = server);
    } on FormatException {
      _showError('That QR code is not a Mobile Slicer pairing code.');
    } catch (_) {
      _showError(
        'The camera is unavailable. Check camera access in iPad Settings.',
      );
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _showError(String error) {
    if (mounted) setState(() => _error = error);
  }

  Future<void> _pair(DiscoveredSlicingServer server) async {
    if (_pairing != null || _scanning || _leaving) return;
    final pairing = SlicingServerPairing(server);
    setState(() {
      _pairing = pairing;
      _error = null;
      _code = null;
      _approved = false;
    });
    try {
      final code = await pairing.start();
      if (!mounted || _leaving) return;
      setState(() => _code = code);
      final config = await pairing.waitForApproval();
      if (!mounted || _leaving) return;
      setState(() => _approved = true);
      await RemoteEngine.probe(config);
      if (!mounted || _leaving) return;
      setState(() => _saving = true);
      try {
        await widget.settings.save(config);
      } catch (_) {
        _showError('Could not save the protected server settings.');
        return;
      }
      if (mounted) Navigator.of(context).pop(true);
    } on SlicingServerPairingError catch (error) {
      _showError(error.message);
    } on RemoteEngineError catch (error) {
      _showError(error.message);
    } catch (_) {
      _showError('Could not verify or reach this computer.');
    } finally {
      pairing.close();
      if (mounted) {
        setState(() {
          _pairing = null;
          _saving = false;
        });
      }
    }
  }

  Widget _serverTile(DiscoveredSlicingServer server) => ListTile(
    key: ValueKey(('slicing-server-candidate', server.identity.fingerprint)),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.computer_outlined),
    title: Text(server.identity.name),
    subtitle: server.endpoints.length == 1
        ? Text(server.endpoints.single.authority)
        : null,
    trailing: const Icon(Icons.chevron_right),
    onTap: _scanning ? null : () => _pair(server),
  );

  @override
  Widget build(BuildContext context) {
    final paired = _pairing;
    final code = _code;
    final scanned = _scanned;
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_saving && !_scanning,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _leaving = true;
          _pairing?.close();
        }
      },
      child: AlertDialog(
        scrollable: true,
        title: Text(context.tr('Pair with a computer')),
        content: SizedBox(
          width: 410,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (paired == null) ...[
                Text(
                  context.tr(
                    'Open Mobile Slicer Helper on a computer connected to the same network as this iPad.',
                  ),
                ),
                const SizedBox(height: 12),
                if (_finding) ...[
                  Text(context.tr('Finding computers on your network…')),
                  const SizedBox(height: 8),
                  const LinearProgressIndicator(),
                ] else if (_servers.isEmpty && scanned == null)
                  Text(
                    context.tr(
                      'No computers found. Try again or scan the pairing QR code shown on your computer.',
                    ),
                  ),
                if (scanned != null) _serverTile(scanned),
                for (final server in _servers)
                  if (server.identity.fingerprint !=
                      scanned?.identity.fingerprint)
                    _serverTile(server),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _scanning ? null : _scan,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: Text(context.tr('Scan pairing QR code')),
                    ),
                    TextButton(
                      onPressed: _finding || _scanning ? null : _browse,
                      child: Text(context.tr('Search again')),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  paired.server.identity.name,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                if (_approved)
                  Text(context.tr('Checking the slicing server connection…'))
                else if (code == null)
                  Text(context.tr('Requesting a pairing code…'))
                else ...[
                  Text(
                    context.tr(
                      'Compare this code with the code on your computer. Approve the request there only if the codes match.',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    label: code.split('').join(' '),
                    excludeSemantics: true,
                    child: Text(
                      code,
                      key: const Key('slicing-server-pairing-code'),
                      textAlign: TextAlign.center,
                      style: Theme.of(
                        context,
                      ).textTheme.displaySmall?.copyWith(letterSpacing: 6),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
              if (_error case final message?) ...[
                const SizedBox(height: 12),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context.tr(message),
                    style: TextStyle(color: scheme.error),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving || _scanning
                ? null
                : () => Navigator.pop(context),
            child: Text(context.tr('Cancel')),
          ),
        ],
      ),
    );
  }
}
