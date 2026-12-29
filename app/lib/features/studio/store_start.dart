import 'dart:io';

import 'package:flutter/material.dart';
import '../../l10n/strings.dart';
import '../../services/remote_engine.dart';
import '../../services/slicing_server_settings.dart';
import 'app_preferences.dart';
import 'slicing_server_pairing_dialog.dart';
import 'studio_controller.dart';
import 'studio_screen.dart';
import '../device/device_panel.dart';

/// An unconfigured Store client has no machine definitions bundled with it.
/// Let the user configure the service before any printer wizard is displayed.
class StoreStart extends StatefulWidget {
  const StoreStart({super.key});
  @override
  State<StoreStart> createState() => _StoreStartState();
}

class _StoreStartState extends State<StoreStart> {
  StudioController? _ready;
  bool _connecting = true;
  String? _error;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _connect());
  }

  Future<void> _connect() async {
    if (!mounted) return;
    setState(() {
      _connecting = true;
      _error = null;
    });
    final settings = SlicingServerSettings.instance;
    await settings.load();
    if (!mounted) return;
    final server = settings.config;
    StudioController? inProgress;
    try {
      if (server == null) return;
      await RemoteEngine.probe(server);
      if (!mounted) return;
      await loadSlicerStrings(Localizations.localeOf(context).languageCode);
      final controller = inProgress = StudioController();
      await controller.initialize(restoreSavedPrinter: true);
      if (!mounted) return;
      if (controller.catalog == null || controller.fields.isEmpty) {
        throw const RemoteEngineError(
          'The slicing server returned an invalid response.',
        );
      }
      _ready = controller;
      inProgress = null; // StudioScreen now owns the controller.
    } on RemoteEngineError catch (error) {
      _error = error.message;
    } catch (_) {
      _error =
          'Cannot reach the slicing server. Check the connection in Settings.';
    } finally {
      inProgress?.dispose();
      if (mounted) setState(() => _connecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _ready;
    if (active != null) {
      return StudioScreen(controller: active, showFirstRunWizard: true);
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Image.asset(
                      'assets/icons/brand/mobile_slicer_icon.png',
                      width: 84,
                      height: 84,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'Mobile Slicer',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  if (_connecting)
                    const LinearProgressIndicator()
                  else ...[
                    Text(
                      context.tr(
                        _error ?? 'Connect this iPad to Mobile Slicer Helper.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 18),
                    if (Platform.isIOS) ...[
                      FilledButton.icon(
                        key: const Key('pair-slicing-server'),
                        onPressed: () async {
                          final paired = await showSlicingServerPairing(
                            context,
                            SlicingServerSettings.instance,
                          );
                          if (paired && mounted) await _connect();
                        },
                        icon: const Icon(Icons.computer_outlined),
                        label: Text(context.tr('Find a computer')),
                      ),
                      const SizedBox(height: 10),
                    ],
                    OutlinedButton.icon(
                      key: const Key('setup-slicing-server'),
                      onPressed: () async {
                        await showPreferences(context, server: true);
                        if (mounted) await _connect();
                      },
                      icon: const Icon(Icons.dns_outlined),
                      label: Text(context.tr('Manual server setup')),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('open-printer-lan'),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const _LanPage(),
                        ),
                      ),
                      icon: const Icon(Icons.wifi),
                      label: Text(context.tr('Bambu Lab LAN')),
                    ),
                    if (_error != null)
                      TextButton(
                        onPressed: _connect,
                        child: Text(context.tr('Retry')),
                      ),
                    TextButton(
                      onPressed: () async {
                        await showPreferences(context, info: true);
                        if (mounted) await _connect();
                      },
                      child: Text(context.tr('Info')),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// LAN access without loading the slicing catalog or project storage.
class _LanPage extends StatefulWidget {
  const _LanPage();
  @override
  State<_LanPage> createState() => _LanPageState();
}

class _LanPageState extends State<_LanPage> {
  final studio = StudioController();
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onPause: studio.network.suspend);
    studio.loadPrinterConnections();
  }

  @override
  void dispose() {
    lifecycle.dispose();
    studio.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Bambu Lab LAN'))),
    body: SafeArea(child: DevicePanel(studio: studio, standaloneLan: true)),
  );
}
