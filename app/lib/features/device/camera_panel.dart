import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'package:plate_studio/services/bambu/camera.dart';
import 'printer_controller.dart';
import '../../services/bambu/printer_protocol.dart';

class CameraPanel extends StatefulWidget {
  final PrinterController printer;
  final bool fullscreen;
  const CameraPanel({
    super.key,
    required this.printer,
    this.fullscreen = false,
  });
  @override
  State<CameraPanel> createState() => _CameraPanelState();
}

class _CameraPanelState extends State<CameraPanel> with WidgetsBindingObserver {
  String mode = 'auto';
  int revision = 0;
  String? diagnostics;
  MethodChannel? channel;
  BambuCameraSession? session;
  LanPrintDestination? destination;

  bool get playing => session != null;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.printer.addListener(_printerChanged);
  }

  @override
  void didUpdateWidget(CameraPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.printer != oldWidget.printer) {
      oldWidget.printer.removeListener(_printerChanged);
      widget.printer.addListener(_printerChanged);
      _close();
    }
  }

  void _printerChanged() {
    if (playing && widget.printer.printDestination != destination) {
      stop();
    }
    if (widget.fullscreen && mounted) setState(() {});
  }

  void _close() {
    session?.close();
    session = null;
    final nativeView = channel;
    channel = null;
    if (nativeView != null) unawaited(_nativeStatus(nativeView, 'stop'));
  }

  Future<void> _nativeStatus(
    MethodChannel view,
    String method, [
    String? key,
  ]) async {
    try {
      await view.invokeMethod<void>(method, key);
    } on MissingPluginException {
      // Navigation may already have disposed the view.
    } on PlatformException {
      // The view releases its decoder during disposal.
    }
  }

  void start() {
    final printer = widget.printer;
    final target = printer.printDestination;
    final transport = switch (printer.cameraParameters(mode)['mode']) {
      'jpeg' => BambuCameraMode.jpeg,
      'rtsps' => BambuCameraMode.rtsps,
      _ => null,
    };
    if (target == null || transport == null) return;
    setState(() {
      destination = target;
      diagnostics = null;
      revision++;
      session = BambuCameraSession(
        mode: transport,
        connect: printer.openCameraSocket,
        accessCode: printer.cameraPassword,
      );
    });
  }

  Future<void> _viewCreated(int id, BambuCameraSession camera) async {
    if (session != camera) return;
    final view = channel = MethodChannel('plate_studio/camera/$id');
    try {
      await camera.run(
        (frame) async => await view.invokeMethod<bool>('frame', frame) ?? false,
      );
    } on BambuCameraFailure catch (failure) {
      if (session == camera) {
        await _nativeStatus(view, 'status', failure.statusKey);
      }
    }
  }

  void stop() {
    if (playing) setState(_close);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.printer.removeListener(_printerChanged);
    _close();
    super.dispose();
  }

  Widget _preview(BuildContext context) {
    final camera = session;
    if (camera != null) {
      final args = {
        'mode': camera.mode.name,
        'language': Localizations.localeOf(context).languageCode,
      };
      switch (defaultTargetPlatform) {
        case TargetPlatform.iOS:
          return UiKitView(
            key: ValueKey(revision),
            viewType: 'plate_studio/camera',
            creationParams: args,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: (id) => unawaited(_viewCreated(id, camera)),
          );
        case TargetPlatform.android:
          return AndroidView(
            key: ValueKey(revision),
            viewType: 'plate_studio/camera',
            creationParams: args,
            creationParamsCodec: const StandardMessageCodec(),
            onPlatformViewCreated: (id) => unawaited(_viewCreated(id, camera)),
          );
        default:
          break;
      }
    }
    return const ColoredBox(
      color: Colors.black,
      child: Center(
        child: Icon(
          Icons.videocam_off_outlined,
          size: 48,
          color: Colors.white38,
        ),
      ),
    );
  }

  Future<void> _readDiagnostics() async {
    final view = channel;
    if (view == null) return;
    try {
      final data = await view.invokeMapMethod<String, dynamic>('diagnostics');
      if (mounted && channel == view) {
        setState(
          () => diagnostics =
              '${data?['width'] ?? 0} × ${data?['height'] ?? 0} · ${data?['framesAccepted'] ?? 0} frames received',
        );
      }
    } on PlatformException {
      if (mounted && channel == view) {
        setState(() => diagnostics = 'Camera is unreachable.');
      }
    } on MissingPluginException {
      if (mounted && channel == view) {
        setState(() => diagnostics = 'Camera is unreachable.');
      }
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.videocam_outlined),
              const SizedBox(width: 8),
              Text(context.tr('Camera'), style: const TextStyle(fontSize: 18)),
              const Spacer(),
              IconButton(
                tooltip: context.tr(
                  widget.fullscreen ? 'Exit full screen' : 'Full screen',
                ),
                icon: Icon(
                  widget.fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                ),
                onPressed: () async {
                  stop();
                  if (widget.fullscreen) {
                    Navigator.pop(context);
                    return;
                  }
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        body: SafeArea(
                          child: ListView(
                            children: [
                              CameraPanel(
                                printer: widget.printer,
                                fullscreen: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              DropdownButton<String>(
                value: mode,
                items: [
                  DropdownMenuItem(
                    value: 'auto',
                    child: Text(context.tr('Automatic')),
                  ),
                  DropdownMenuItem(value: 'mjpeg', child: Text('MJPEG')),
                  DropdownMenuItem(
                    value: 'rtsps',
                    child: Text('RTSPS / H.264'),
                  ),
                ],
                onChanged: playing ? null : (v) => setState(() => mode = v!),
              ),
            ],
          ),
          AspectRatio(aspectRatio: 16 / 9, child: _preview(context)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in [
                (
                  'cameraRecord',
                  'Set Recording on the printer',
                  'Enable Recording',
                  'Disable Recording',
                  'Recording on the printer',
                ),
                (
                  'cameraTimelapse',
                  'Set Timelapse on the printer',
                  'Enable Timelapse',
                  'Disable Timelapse',
                  'Timelapse on the printer',
                ),
              ])
                PopupMenuButton<bool>(
                  enabled:
                      widget.printer.connected &&
                      !widget.printer.busy &&
                      !PrinterProtocol.requiresSignedCommands(
                        widget.printer.telemetry,
                      ),
                  tooltip: context.tr(item.$2),
                  onSelected: (v) =>
                      widget.printer.control({'action': item.$1, 'enabled': v}),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: true,
                      child: Text(context.tr(item.$3)),
                    ),
                    PopupMenuItem(
                      value: false,
                      child: Text(context.tr(item.$4)),
                    ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(context.tr(item.$5)),
                  ),
                ),
              TextButton(
                onPressed: !playing ? null : _readDiagnostics,
                child: Text(context.tr('Connection information')),
              ),
            ],
          ),
          Text(
            context.tr(
              'Recordings are saved on the printer. Availability and timelapse depend on the model, memory card, and print job.',
            ),
            style: const TextStyle(color: Colors.white60, fontSize: 12),
          ),
          if (diagnostics != null) Text(context.tr(diagnostics!)),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: playing
                    ? stop
                    : widget.printer.connected &&
                          (defaultTargetPlatform == TargetPlatform.iOS ||
                              defaultTargetPlatform == TargetPlatform.android)
                    ? start
                    : null,
                icon: Icon(playing ? Icons.stop : Icons.play_arrow),
                label: Text(
                  context.tr(playing ? 'Stop camera' : 'Start live view'),
                ),
              ),
              Text(
                context.tr('LAN live view must be enabled on the printer.'),
                style: const TextStyle(color: Colors.white60),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
