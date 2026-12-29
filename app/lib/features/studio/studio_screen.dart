import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/store_client.dart';
import 'package:share_plus/share_plus.dart';
import '../../platform/model_viewport.dart';
import '../../l10n/strings.dart';
import 'app_preferences.dart';
import '../../domain/mesh.dart';
import '../../domain/multicolor.dart';
import '../../domain/object_transform.dart';
import '../../domain/paint_selection.dart';
import '../../domain/printer_connection.dart' show PrintHostType;
import '../../domain/printer_models.dart';
import 'studio_controller.dart';
import 'settings_panel.dart';
import 'printer_import.dart';
import 'printer_setup_wizard.dart';
import 'plate_toolbar.dart';
import 'studio_icon.dart';
import 'print_job_details.dart';
import 'toolpath_view.dart';
import '../device/device_panel.dart';
import '../device/device_message.dart';

part 'desktop_actions.dart';
part 'desktop_toolbar_dialogs.dart';
part 'model_editing.dart';

// The engine can report one placement issue per object. Keep user-supplied
// names intact and translate only the known plate prefix and error text.
String _studioMessage(BuildContext context, String message) {
  if (message.length > 16384) return message;
  return message
      .split('\n')
      .map((line) {
        if (line.endsWith(': outside the build volume') ||
            line.endsWith(': in a restricted bed area')) {
          final split = line.indexOf(': ');
          if (split > 0) {
            final plate = context.plateName(line.substring(0, split));
            return '$plate: ${context.tr(line.substring(split + 2))}';
          }
        }
        return context.trDeviceMessage(line);
      })
      .join('\n');
}

class StudioScreen extends StatefulWidget {
  final StudioController? controller;
  final bool? showFirstRunWizard;
  const StudioScreen({super.key, this.controller, this.showFirstRunWizard});
  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen>
    with WidgetsBindingObserver {
  late final c = widget.controller ?? StudioController();
  final scaffold = GlobalKey<ScaffoldState>();
  int cameraReset = 0;
  String camera = 'iso';
  TransformTool transformTool = TransformTool.none;
  bool objectsExpanded = true;
  bool plateMenuOpen = false;
  bool multipleSelection = false;
  bool _reviewingDelivery = false;
  bool _wizardScheduled = false;
  bool _wizardOpen = false;
  List<PlateControlLayout> _plateControls = const [];
  bool _hasNativePlateControls = false;
  bool get _autoShowFirstRunWizard =>
      widget.showFirstRunWizard ?? (widget.controller == null);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_maybeTriggerFirstRunWizard);
    c.addListener(_showImportWarning);
    if (widget.controller == null) {
      c.initialize(restoreSavedPrinter: true);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _maybeTriggerFirstRunWizard();
        _showImportWarning();
      });
    }
  }

  Future<void> _preferences({bool info = false, bool server = false}) async {
    if (c.busy) return;
    final oldServer = c.slicingServer.config;
    final wasRemote = c.slicingServer.useRemote;
    await showPreferences(context, info: info, server: server);
    await c.slicingServer.waitForWrites();
    if (!mounted) return;
    if (server ||
        oldServer != c.slicingServer.config ||
        wasRemote != c.slicingServer.useRemote) {
      await c.refreshSlicingServer();
    }
  }

  void _maybeTriggerFirstRunWizard() {
    if (!mounted ||
        !_autoShowFirstRunWizard ||
        (c.needsSlicingServer && Platform.isIOS) ||
        c.canRecoverOnDevice ||
        _wizardScheduled ||
        _wizardOpen ||
        c.busy ||
        !c.needsPrinterSetup) {
      return;
    }
    _wizardScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !c.needsPrinterSetup) return;
      _openPrinterSetupWizard(firstRun: true);
    });
  }

  void _showImportWarning() {
    if (!mounted || c.busy) return;
    final warning = c.takeImportWarning();
    if (warning == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr(warning))),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openPrinterSetupWizard({required bool firstRun}) async {
    if (_wizardOpen || !mounted) return;
    _wizardOpen = true;
    try {
      final result = await showPrinterSetupWizard(
        context,
        catalog: c.availablePrinters,
        initialPresetIds: c.configuredPrinterIds,
        initialActivePresetId: c.printer.id,
        firstRun: firstRun,
      );
      if (result != null && mounted) {
        await c.applyPrinterSetup(
          result.selectedPresetIds,
          activePresetId: result.activePresetId,
        );
      }
    } finally {
      _wizardOpen = false;
    }
  }

  @override
  void dispose() {
    c.removeListener(_maybeTriggerFirstRunWizard);
    c.removeListener(_showImportWarning);
    WidgetsBinding.instance.removeObserver(this);
    c.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      c.network.suspend();
    }
  }

  Future<void> _importModels() =>
      c.importModels(label: context.tr('3D models and projects'));

  Future<void> share(String? path) async {
    if (path == null) return;
    try {
      if (!mounted) return;
      final box = context.findRenderObject() as RenderBox;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(path)],
          sharePositionOrigin:
              box.localToGlobal(const Offset(20, 20)) & const Size(100, 50),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('Export failed: {0}', [e]))),
        );
      }
    } finally {
      await c.finishShare(path);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c, c.network]),
    builder: (_, _) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): c.undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true):
            c.redo,
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true):
            _importModels,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () async =>
            share(await c.saveProject()),
        const SingleActivator(LogicalKeyboardKey.keyD, meta: true): c.duplicate,
        const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
            c.selectAllOnPlate,
        const SingleActivator(LogicalKeyboardKey.keyC, meta: true):
            c.copySelection,
        const SingleActivator(LogicalKeyboardKey.keyX, meta: true): () =>
            c.copySelection(cut: true),
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
            c.pasteSelection,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): c.undo,
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: true,
          shift: true,
        ): c.redo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): c.redo,
        const SingleActivator(LogicalKeyboardKey.keyO, control: true):
            _importModels,
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          control: true,
        ): () async =>
            share(await c.saveProject()),
        const SingleActivator(LogicalKeyboardKey.keyD, control: true):
            c.duplicate,
        const SingleActivator(LogicalKeyboardKey.keyA, control: true):
            c.selectAllOnPlate,
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            c.copySelection,
        const SingleActivator(LogicalKeyboardKey.keyX, control: true): () =>
            c.copySelection(cut: true),
        const SingleActivator(LogicalKeyboardKey.keyV, control: true):
            c.pasteSelection,
        const SingleActivator(LogicalKeyboardKey.escape): c.cutPlane != null
            ? c.cancelCut
            : c.clearSelection,
        const SingleActivator(LogicalKeyboardKey.delete): c.remove,
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (scaffold.currentState?.isDrawerOpen ?? false) {
            Navigator.of(context).pop();
          } else if (c.cutPlane != null) {
            c.cancelCut();
          } else if (plateMenuOpen) {
            setState(() => plateMenuOpen = false);
          } else if (c.selectedIds.isNotEmpty) {
            c.clearSelection();
          }
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: scaffold,
            drawer: Drawer(
              width: 340,
              child: SafeArea(child: SettingsPanel(controller: c)),
            ),
            body: SafeArea(
              child: Column(
                children: [
                  _titlebar(),
                  if (!storeClient) _navigation(),
                  if (c.needsSlicingServer && !c.busy)
                    Material(
                      color: studioAccentSurface,
                      child: InkWell(
                        key: const Key('setup-slicing-server'),
                        onTap: () => _preferences(server: true),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.dns_outlined, size: 19),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  context.tr(
                                    'Set up a slicing server in Settings.',
                                  ),
                                ),
                              ),
                              const Icon(Icons.chevron_right, size: 19),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (c.error != null &&
                      !(c.needsSlicingServer &&
                          c.error == 'Set up a slicing server in Settings.'))
                    Container(
                      width: double.infinity,
                      color: studioErrorSurface,
                      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _studioMessage(context, c.error!),
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                          IconButton(
                            onPressed: c.clearError,
                            icon: const Icon(Icons.close, size: 18),
                          ),
                        ],
                      ),
                    ),
                  if (c.canRecoverOnDevice && !c.busy)
                    TextButton(
                      key: const Key('recover-on-device-slicing'),
                      onPressed: c.useOnDeviceSlicing,
                      child: Text(context.tr('Use on-device slicing')),
                    ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, constraints) {
                        final editing = c.selectedTab < 2,
                            wide = constraints.maxWidth >= 780;
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (editing && wide)
                              SizedBox(
                                width: constraints.maxWidth >= 1080 ? 356 : 306,
                                child: SettingsPanel(controller: c),
                              ),
                            if (editing && wide)
                              const VerticalDivider(
                                width: 1,
                                color: studioCanvas,
                              ),
                            Expanded(
                              child: switch (c.selectedTab) {
                                0 => _prepare(!wide),
                                1 => ToolpathView(controller: c),
                                2 => _device(),
                                3 => _project(),
                                _ => _calibration(),
                              },
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                  _status(),
                  if (storeClient) _workspaceDock(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  Widget _titlebar() => Container(
    height: storeClient ? 54 : 40,
    decoration: const BoxDecoration(
      color: studioChrome,
      border: Border(bottom: BorderSide(color: studioCanvas)),
    ),
    padding: const EdgeInsets.symmetric(horizontal: storeClient ? 12 : 6),
    child: Row(
      children: [
        PopupMenuButton<String>(
          tooltip: context.tr('File'),
          padding: EdgeInsets.zero,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.menu, size: 17, color: studioText),
                SizedBox(width: 6),
                Text(
                  context.tr('File'),
                  style: TextStyle(fontSize: 12, color: studioText),
                ),
              ],
            ),
          ),
          onSelected: (v) async {
            switch (v) {
              case 'new':
                c.newProject();
              case 'import':
                await _importModels();
              case 'save':
                await share(await c.saveProject());
              case 'stl':
                await share(await c.exportStl());
              case 'gcode':
                await c.importGcode();
              case 'printer-import':
                await importOrcaPrinterPreset(context, c);
              case 'printers':
                await _openPrinterSetupWizard(firstRun: false);
              case 'preferences':
                await _preferences();
              case 'about':
                await _preferences(info: true);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'new', child: Text(context.tr('New project'))),
            PopupMenuItem(
              value: 'import',
              child: Text(context.tr('Open models / 3MF …')),
            ),
            PopupMenuItem(
              value: 'save',
              child: Text(context.tr('Save project as 3MF …')),
            ),
            PopupMenuItem(
              value: 'stl',
              child: Text(context.tr('Export plate as STL …')),
            ),
            PopupMenuItem(
              value: 'gcode',
              child: Text(context.tr('Open G-code …')),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'printer-import',
              enabled: !c.busy,
              child: Text(context.tr('Import OrcaSlicer printer preset …')),
            ),
            PopupMenuItem(
              value: 'printers',
              child: Text(context.tr('Setup printers & nozzles …')),
            ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'preferences',
              child: Text(context.tr('Settings')),
            ),
            PopupMenuItem(
              value: 'about',
              child: Text(context.tr('About Mobile Slicer')),
            ),
          ],
        ),
        Container(
          width: 1,
          height: 16,
          margin: const EdgeInsets.symmetric(horizontal: 4),
          color: studioDivider,
        ),
        IconButton(
          tooltip: context.tr('Undo'),
          visualDensity: VisualDensity.compact,
          onPressed: c.canUndo ? c.undo : null,
          icon: const Icon(Icons.undo, size: 17),
        ),
        IconButton(
          tooltip: context.tr('Redo'),
          visualDensity: VisualDensity.compact,
          onPressed: c.canRedo ? c.redo : null,
          icon: const Icon(Icons.redo, size: 17),
        ),
        Container(
          width: 1,
          height: 16,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          color: studioDivider,
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(storeClient ? 8 : 4),
          child: Image.asset(
            'assets/icons/brand/mobile_slicer_icon.png',
            width: storeClient ? 28 : 18,
            height: storeClient ? 28 : 18,
          ),
        ),
        const SizedBox(width: 6),
        const Flexible(
          child: Text(
            'Mobile Slicer',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: storeClient ? 15 : 12,
              fontWeight: FontWeight.w600,
              color: studioText,
            ),
          ),
        ),
        if (MediaQuery.sizeOf(context).width > 700) ...[
          const Spacer(),
          Flexible(
            flex: 2,
            child: Text(
              c.projectName == 'Untitled'
                  ? context.tr('Untitled')
                  : c.projectName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: studioMutedText),
            ),
          ),
          const Spacer(),
        ] else
          const Spacer(),
        IconButton(
          key: const Key('app-preferences'),
          tooltip: context.tr('Settings'),
          onPressed: c.busy ? null : () => _preferences(),
          icon: const Icon(Icons.settings_outlined, size: 19),
        ),
      ],
    ),
  );

  Widget _workspaceDock() => Material(
    color: studioChrome,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: studioDivider)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 608),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
            child: Row(
              key: const Key('workspace-dock'),
              children: [
                for (final (tab, label, icon) in const [
                  (3, 'Project', Icons.folder_open_outlined),
                  (0, 'Prepare', Icons.view_in_ar_outlined),
                  (1, 'Preview', Icons.layers_outlined),
                  (2, 'Device', Icons.print_outlined),
                  (4, 'Calibration', Icons.tune_rounded),
                ]) ...[
                  if (tab == 4)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 3),
                      child: SizedBox(
                        width: 1,
                        height: 24,
                        child: ColoredBox(color: studioDivider),
                      ),
                    ),
                  Expanded(child: _workspaceDestination(tab, label, icon)),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _workspaceDestination(int tab, String label, IconData icon) {
    final selected = c.selectedTab == tab;
    final title = context.tr(label);
    final color = selected ? studioAccent : studioMutedText;
    final radius = BorderRadius.circular(14);
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? studioSelection : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          borderRadius: radius,
          onTap: () => c.setTab(tab),
          child: Tooltip(
            message: title,
            excludeFromSemantics: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 20, color: color),
                    const SizedBox(height: 3),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navigation() => Container(
    decoration: const BoxDecoration(
      color: studioChrome,
      border: Border(bottom: BorderSide(color: studioCanvas)),
    ),
    height: 44,
    child: Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (i, tab) in [
                  (Icons.view_in_ar, 'Prepare'),
                  (Icons.layers_outlined, 'Preview'),
                  (Icons.print_outlined, 'Device'),
                  (Icons.folder_outlined, 'Project'),
                  (Icons.tune, 'Calibration'),
                ].indexed)
                  InkWell(
                    onTap: () => c.setTab(i),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: c.selectedTab == i
                            ? studioAccentSurface
                            : Colors.transparent,
                        border: Border(
                          bottom: BorderSide(
                            color: c.selectedTab == i
                                ? studioAccent
                                : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            tab.$1,
                            size: 17,
                            color: c.selectedTab == i
                                ? Colors.white
                                : studioMutedText,
                          ),
                          const SizedBox(width: 7),
                          Text(
                            context.tr(tab.$2),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: c.selectedTab == i
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: c.selectedTab == i
                                  ? Colors.white
                                  : studioText,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (MediaQuery.sizeOf(context).width >= 1080)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _sliceButtons(),
          ),
      ],
    ),
  );
  Widget _sliceButtons() {
    final height = storeClient ? 44.0 : 30.0;
    final canSlice = !c.busy && c.plateObjects.any((o) => o.printable);
    final canExport = c.output != null && !c.busy;
    final showPrint = c.hasNetworkPrinter;
    final conn = c.activePrinterConnection;
    final sendOnly = c.printer.isBambu;
    final hasLan =
        c.network.connected || conn?.hostType == PrintHostType.bambuLan;
    final canPrint =
        !_reviewingDelivery && c.canPrintToNetwork && (!sendOnly || hasLan);
    final targetLabel = c.network.connected
        ? '${c.printer.label} (Bambu Lab LAN)'
        : (conn != null ? '${conn.hostType.label} (${conn.host})' : 'printer');
    final printHint = switch ((sendOnly, hasLan, canPrint)) {
      (true, false, _) => context.tr(
        'Set up a Bambu printer for LAN transfer.',
      ),
      (true, true, true) => context.tr('Review G-code for {0}', [targetLabel]),
      (true, true, false) => context.tr(
        'Slice a plate or open G-code to send.',
      ),
      (false, _, true) => context.tr('Send G-code to {0} and start print', [
        targetLabel,
      ]),
      (false, _, false) => context.tr('Slice the plate first to print on {0}', [
        targetLabel,
      ]),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (c.slicing || c.orienting)
          SizedBox(
            height: height,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: Size(0, height),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: const StadiumBorder(),
              ),
              onPressed: c.cancel,
              child: Text(context.tr('Cancel'), style: TextStyle(fontSize: 12)),
            ),
          )
        else
          SizedBox(
            height: height,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: Size(0, height),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                backgroundColor: canSlice ? studioAccentSurface : studioDivider,
                foregroundColor: studioText,
                disabledBackgroundColor: studioDivider,
                disabledForegroundColor: studioMutedText,
                shape: StadiumBorder(
                  side: BorderSide(
                    color: canSlice ? studioAccent : studioOutline,
                  ),
                ),
              ),
              onPressed: canSlice ? c.slice : null,
              icon: const Icon(Icons.layers, size: 15),
              label: Text(
                context.tr('Slice plate'),
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        SizedBox(
          width: storeClient ? 44 : 28,
          height: height,
          child: PopupMenuButton<String>(
            tooltip: context.tr('More slicing actions'),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.keyboard_arrow_down, size: 18),
            enabled: !c.busy,
            onSelected: (action) async {
              if (action == 'all') await c.sliceAll();
              if (action == 'export') await _sharePlates();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'all',
                enabled: c.objects.any((o) => o.printable),
                child: Text(context.tr('Slice all plates')),
              ),
              PopupMenuItem(
                value: 'export',
                enabled: c.plateSlices.isNotEmpty,
                child: Text(
                  context.tr('Export {0} completed plates', [
                    c.plateSlices.length,
                  ]),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          height: height,
          child: OutlinedButton.icon(
            key: const Key('topbar-export-button'),
            style: OutlinedButton.styleFrom(
              minimumSize: Size(0, height),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              backgroundColor: canExport ? studioSelection : studioRaised,
              side: BorderSide(color: canExport ? studioAccent : studioOutline),
              shape: const StadiumBorder(),
            ),
            onPressed: canExport
                ? () => share(c.printPackage ?? c.output)
                : null,
            icon: const Icon(Icons.ios_share, size: 15),
            label: Text(context.tr('Export'), style: TextStyle(fontSize: 12)),
          ),
        ),
        if (showPrint) ...[
          const SizedBox(width: 6),
          Tooltip(
            message: printHint,
            child: SizedBox(
              height: height,
              child: FilledButton.icon(
                key: const Key('topbar-print-button'),
                style: FilledButton.styleFrom(
                  minimumSize: Size(0, height),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  backgroundColor: canPrint
                      ? studioAccentSurface
                      : studioDivider,
                  foregroundColor: studioText,
                  disabledBackgroundColor: studioDivider,
                  disabledForegroundColor: studioMutedText,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: canPrint ? studioAccent : studioOutline,
                    ),
                  ),
                ),
                onPressed: canPrint ? _reviewPrintDelivery : null,
                icon: Icon(
                  sendOnly ? Icons.upload_file : Icons.print,
                  size: 15,
                ),
                label: Text(
                  context.tr(sendOnly ? 'Send G-code' : 'Print'),
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _reviewPrintDelivery() async {
    if (_reviewingDelivery) return;
    setState(() => _reviewingDelivery = true);
    try {
      await _confirmPrintDelivery();
    } finally {
      if (mounted) setState(() => _reviewingDelivery = false);
    }
  }

  Future<void> _confirmPrintDelivery() async {
    final conn = c.activePrinterConnection;
    final sendOnly = c.printer.isBambu;

    if (!sendOnly && !c.supportsDirectPrintUpload) {
      if (!mounted) return;
      final openDevice = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.tr('Print via Device Web UI')),
          content: Text(
            context.tr(
              '{0} does not support direct printing. Open Device to upload the G-code through its web interface, or use Export.',
              [conn?.hostType.label ?? context.tr('This print host')],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Close')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Open Device')),
            ),
          ],
        ),
      );
      if (openDevice == true && mounted) {
        c.setTab(2);
      }
      return;
    }

    final job = await c.preparePrintJob();
    if (!mounted) return;
    if (job == null ||
        job.isBambuLan != sendOnly ||
        (sendOnly && !job.fileName.toLowerCase().endsWith('.gcode'))) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _studioMessage(
              context,
              c.error ?? 'The print file or printer connection changed.',
            ),
          ),
        ),
      );
      return;
    }
    final usedSlots = c.usedFilamentsOnActivePlate.toList()..sort();
    final colors = c.filamentColors;
    final diameters = c.nozzleDiameters;
    var acceptedImported = false;
    var acceptedDestination = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          key: const Key('print-confirm-dialog'),
          title: Text(
            context.tr(sendOnly ? 'Review G-code transfer' : 'Start print'),
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PrintJobDetails(
                    job,
                    acceptedImported: acceptedImported,
                    onAcceptImported: (value) =>
                        set(() => acceptedImported = value),
                  ),
                  if (!sendOnly &&
                      (c.isMultiExtruder || usedSlots.length > 1)) ...[
                    const SizedBox(height: 14),
                    Text(
                      c.isMultiExtruder
                          ? context.tr(
                              'Toolhead / nozzle assignment ({0} used)',
                              [usedSlots.length],
                            )
                          : context.tr('Filaments used on plate ({0})', [
                              usedSlots.length,
                            ]),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    for (final oneBased in usedSlots)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          children: [
                            Container(
                              width: 20,
                              height: 20,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: colors[oneBased - 1],
                                borderRadius: BorderRadius.circular(3),
                                border: Border.all(color: Colors.white24),
                              ),
                              child: Text(
                                c.filamentIsMixedFlags[oneBased - 1]
                                    ? 'M'
                                    : '$oneBased',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: FilamentPalette.contrastText(
                                    colors[oneBased - 1],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (c.isMultiExtruder) ...[
                              Text(
                                '${c.toolheadLabelForSlot(oneBased - 1, compact: true)} (${PrinterModelGroup.formatNozzleDiameter(diameters[c.filamentExtruderMap[oneBased - 1] - 1])})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: studioAccent,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                c.filamentNames[oneBased - 1],
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (c.hasMixedNozzleSizes) ...[
                    const SizedBox(height: 12),
                    Container(
                      key: const Key('print-mixed-nozzles-warning'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xff4a2511),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: const Color(0xffff9800),
                          width: 1.4,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xffffb74d),
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr(
                                'Experimental mixed nozzles ({0}). Verify the installed nozzles, tool offsets and sliced toolpaths before printing.',
                                [c.perToolheadNozzleSummary],
                              ),

                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.35,
                                color: Color(0xffffe0b2),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  if (sendOnly) ...[
                    Text(
                      context.tr(
                        'Open the uploaded file on the printer when you are ready.',
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                    CheckboxListTile(
                      key: const Key('print-accept-lan-destination'),
                      contentPadding: EdgeInsets.zero,
                      value: acceptedDestination,
                      onChanged: (value) =>
                          set(() => acceptedDestination = value ?? false),
                      title: Text(
                        context.tr(
                          'I checked that this G-code matches the destination printer, its nozzles, and the loaded materials.',
                        ),
                      ),
                    ),
                  ] else
                    Text(
                      context.tr(
                        'Clear the build plate and load the filament. Printing starts immediately after upload.',
                      ),
                      style: const TextStyle(fontSize: 13),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton.icon(
              key: Key(sendOnly ? 'print-confirm-send' : 'print-confirm-start'),
              onPressed:
                  (job.requiresCompatibilityApproval && !acceptedImported) ||
                      (sendOnly && !acceptedDestination)
                  ? null
                  : () => Navigator.pop(ctx, true),
              icon: Icon(sendOnly ? Icons.upload_file : Icons.print, size: 16),
              label: Text(context.tr(sendOnly ? 'Send G-code' : 'Start print')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    final result = await c.printToNetwork(
      job,
      start: !sendOnly,
      acceptImported: acceptedImported,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.tr(result.message)),
        action: result.ok
            ? SnackBarAction(
                label: context.tr('Device'),
                onPressed: () => c.setTab(2),
              )
            : null,
      ),
    );
  }

  Widget _toolDivider() => Container(
    width: 1,
    height: 22,
    margin: const EdgeInsets.symmetric(horizontal: 5),
    color: studioOutline,
  );

  Widget _svgTool(
    String asset,
    String tooltip,
    VoidCallback? action, {
    bool selected = false,
  }) {
    final icon = studioIcon(
      'toolbar',
      asset,
      size: 22,
      color: selected
          ? null
          : action != null
          ? const Color(0xffc6c6cc)
          : const Color(0xff626269),
      storeColor: selected ? studioAccent : null,
      excludeFromSemantics: true,
    );
    return Tooltip(
      message: context.tr(tooltip),
      child: Material(
        color: selected ? studioSelection : Colors.transparent,
        borderRadius: BorderRadius.circular(3),
        child: InkWell(
          onTap: action,
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            width: storeClient ? 44 : 30,
            height: storeClient ? 44 : 34,
            child: Center(child: icon),
          ),
        ),
      ),
    );
  }

  Widget _canvasToolbar() {
    final hasSel = c.hasSelection && !c.busy;
    final singleSel = c.selection != null && !c.busy;
    final canSplit =
        singleSel &&
        c.selection!.parentId == null &&
        !c.hasAttachments(c.selection!.id);
    final hasSecond =
        singleSel &&
        c.plateObjects.any(
          (o) => o.id != c.selection!.id && o.parentId == null,
        );
    final addTool = _svgTool('add', 'Import', c.busy ? null : _importModels);
    final addPlateTool = _svgTool(
      'add_plate',
      'Add plate',
      c.busy ? null : c.addPlate,
    );
    final orientTool = _svgTool(
      'orient',
      'Auto orient',
      c.canAutoOrient ? c.autoOrient : null,
    );
    final arrangeTool = _svgTool(
      'arrange',
      'Auto arrange',
      c.busy || c.plateLocked || c.plateObjects.isEmpty ? null : c.arrange,
    );
    final instanceAddTool = _svgTool(
      'instance_add',
      'Add instance',
      hasSel ? c.duplicate : null,
    );
    final instanceRemoveTool = _svgTool(
      'instance_remove',
      'Remove instance',
      hasSel ? c.remove : null,
    );
    final splitObjectsTool = _svgTool(
      'split_objects',
      'Split to objects',
      canSplit ? () => c.geometryAction('split') : null,
    );
    final splitPartsTool = _svgTool(
      'split_parts',
      'Split to parts',
      canSplit ? () => c.geometryAction('split', splitAsParts: true) : null,
    );
    final variableLayerHeightTool = _svgTool(
      'variable_layer_height',
      'Variable layer height',
      singleSel ? _variableLayerHeightDialog : null,
    );
    final moveTool = _svgTool(
      'move',
      'Move',
      hasSel ? () => _selectTransform(TransformTool.move) : null,
      selected: transformTool == TransformTool.move,
    );
    final rotateTool = _svgTool(
      'rotate',
      'Rotate',
      hasSel ? () => _selectTransform(TransformTool.rotate) : null,
      selected: transformTool == TransformTool.rotate,
    );
    final scaleTool = _svgTool(
      'scale',
      'Scale',
      hasSel ? () => _selectTransform(TransformTool.scale) : null,
      selected: transformTool == TransformTool.scale,
    );
    final layOnFaceTool = _svgTool(
      'lay_on_face',
      'Lay on face',
      singleSel ? _layOnFaceDialog : null,
    );
    final cutTool = _svgTool(
      'cut',
      'Cut',
      singleSel
          ? () {
              if (c.cutPlane != null) {
                c.cancelCut();
              } else {
                _geometry('cut');
              }
            }
          : null,
      selected: c.cutPlane != null,
    );
    final meshBooleanTool = _svgTool(
      'mesh_boolean',
      'Mesh Boolean',
      hasSecond ? _meshBooleanDialog : null,
    );
    final supportPaintTool = _svgTool(
      'support_paint',
      'Support painting',
      singleSel ? () => _togglePaintTool('support') : null,
      selected: c.paintTool == 'support',
    );
    final seamPaintTool = _svgTool(
      'seam_paint',
      'Seam painting',
      singleSel ? () => _togglePaintTool('seam') : null,
      selected: c.paintTool == 'seam',
    );
    final fuzzySkinPaintTool = _svgTool(
      'fuzzy_skin_paint',
      'Fuzzy skin painting',
      singleSel ? () => _togglePaintTool('fuzzy') : null,
      selected: c.paintTool == 'fuzzy',
    );
    final colorPaintTool = _svgTool(
      'color_paint',
      c.supportsMultiColor
          ? 'Color painting'
          : 'Color painting (single-color printer)',
      singleSel && c.supportsMultiColor
          ? () => _togglePaintTool('material')
          : null,
      selected: c.paintTool == 'material',
    );
    final textureDisplacementTool = _svgTool(
      'texture_displacement',
      'Texture displacement',
      singleSel ? _textureDisplacementDialog : null,
    );
    final textShapeTool = _svgTool(
      'text_shape',
      'Text shape',
      c.busy ? null : () => _geometry('text'),
    );
    final measureTool = _svgTool(
      'measure',
      'Measure',
      singleSel ? _measureDialog : null,
    );
    final assembleTool = _svgTool(
      'assemble',
      'Assemble',
      singleSel ? _assembleDialog : null,
    );
    final brimEarsTool = _svgTool(
      'brim_ears',
      'Brim ears',
      singleSel ? _brimEarsDialog : null,
    );
    final assemblyViewTool = _svgTool(
      'assembly_view',
      'Assembly view',
      c.canAssemblyView ? c.toggleAssemblyView : null,
      selected: c.assemblyViewActive,
    );

    // Keep frequent touch actions in reach on narrow iPad windows.
    final buttons = storeClient
        ? <Widget>[
            addTool,
            textShapeTool,
            addPlateTool,
            _toolDivider(),
            moveTool,
            rotateTool,
            scaleTool,
            instanceAddTool,
            instanceRemoveTool,
            _toolDivider(),
            arrangeTool,
            orientTool,
            layOnFaceTool,
            measureTool,
            _toolDivider(),
            cutTool,
            splitPartsTool,
            splitObjectsTool,
            meshBooleanTool,
            assembleTool,
            assemblyViewTool,
            _toolDivider(),
            colorPaintTool,
            seamPaintTool,
            supportPaintTool,
            fuzzySkinPaintTool,
            textureDisplacementTool,
            _toolDivider(),
            brimEarsTool,
            variableLayerHeightTool,
          ]
        : <Widget>[
            addTool,
            addPlateTool,
            orientTool,
            arrangeTool,
            instanceAddTool,
            instanceRemoveTool,
            splitObjectsTool,
            splitPartsTool,
            variableLayerHeightTool,
            _toolDivider(),
            moveTool,
            rotateTool,
            scaleTool,
            layOnFaceTool,
            cutTool,
            meshBooleanTool,
            supportPaintTool,
            seamPaintTool,
            fuzzySkinPaintTool,
            colorPaintTool,
            textureDisplacementTool,
            textShapeTool,
            measureTool,
            assembleTool,
            brimEarsTool,
            _toolDivider(),
            assemblyViewTool,
          ];
    return Container(
      key: const Key('desktop-prepare-toolbar'),
      height: storeClient ? 48 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: storeClient
          ? BoxDecoration(
              color: const Color(0xf523292e),
              border: Border.all(color: const Color(0xff455057)),
              borderRadius: BorderRadius.circular(14),
            )
          : const BoxDecoration(
              color: Color(0xf038383e),
              border: Border(
                left: BorderSide(color: Color(0xff2a2a30)),
                right: BorderSide(color: Color(0xff2a2a30)),
                bottom: BorderSide(color: Color(0xff2a2a30)),
              ),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(4)),
              boxShadow: [
                BoxShadow(
                  color: Color(0x3a000000),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(mainAxisSize: MainAxisSize.min, children: buttons),
      ),
    );
  }

  Widget _canvasUtilityPill(bool narrow) => Container(
    height: 30,
    padding: const EdgeInsets.symmetric(horizontal: 3),
    decoration: BoxDecoration(
      color: studioPanel.withValues(alpha: .92),
      border: Border.all(color: studioOutline),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (narrow)
          _tool(
            context.tr('Settings'),
            Icons.tune,
            () => scaffold.currentState!.openDrawer(),
          ),
        _tool(
          context.tr('Example cube'),
          Icons.crop_square,
          c.busy ? null : c.demo,
        ),
        _tool(
          context.tr('Multi-select'),
          Icons.checklist,
          c.busy
              ? null
              : () => setState(() => multipleSelection = !multipleSelection),
          selected: multipleSelection,
        ),
        _selectionTools(),
        PopupMenuButton<String>(
          tooltip: context.tr('Model tools'),
          icon: const Icon(Icons.handyman_outlined, size: 17),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          enabled: !c.busy,
          onSelected: _geometry,
          itemBuilder: (_) => [
            for (final entry in {
              'cube': context.tr('Add cube'),
              'cylinder': context.tr('Add cylinder'),
              'sphere': context.tr('Add sphere'),
              'text': context.tr('Add text'),
              'cut': context.tr('Cut'),
              'advancedCut': context.tr('Advanced cut / connectors'),
              'volume': context.tr('Add / edit volume'),
              'paint': context.tr('Paint model'),
              'layers': context.tr('Variable layer heights'),
              'adaptive': context.tr('Adaptive layer heights'),
              'simplify': context.tr('Simplify model'),
              'split': context.tr('Split into parts'),
              'union': context.tr('Union'),
              'difference': context.tr('Difference'),
              'intersection': context.tr('Intersection'),
            }.entries)
              PopupMenuItem(
                value: entry.key,
                enabled:
                    [
                      'cube',
                      'cylinder',
                      'sphere',
                      'text',
                    ].contains(entry.key) ||
                    c.selection != null,
                child: Text(entry.value),
              ),
          ],
        ),
        PopupMenuButton<String>(
          tooltip: context.tr('Camera'),
          icon: const Icon(Icons.view_in_ar, size: 17),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          onSelected: (v) => setState(() {
            camera = v;
            cameraReset++;
          }),
          itemBuilder: (_) => [
            for (final v in {
              'iso': context.tr('Isometric'),
              'top': context.tr('Top'),
              'front': context.tr('Front'),
              'rear': context.tr('Back'),
              'left': context.tr('Left'),
              'right': context.tr('Right'),
            }.entries)
              PopupMenuItem(value: v.key, child: Text(v.value)),
          ],
        ),
      ],
    ),
  );

  Widget _prepare(bool narrow) => Column(
    children: [
      if (storeClient)
        ActivePlateBar(
          plates: c.plates,
          activePlate: c.activePlate,
          locked: c.plateLocked,
          onSelect: c.busy ? null : c.selectPlate,
          onOrient: c.canAutoOrient ? c.autoOrient : null,
          onArrange: c.busy || c.plateLocked || c.plateObjects.isEmpty
              ? null
              : c.arrange,
          onLock: c.busy
              ? null
              : () => c.configurePlate(locked: !c.plateLocked),
          onSettings: c.busy ? null : _plateSettings,
          onRemove: c.busy || c.plates.length == 1 ? null : c.removePlate,
        ),
      if (c.paintTool != 'none') _paintBar(),
      if (c.cutPlane != null) _cutBar(),
      if (c.assemblyViewActive)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: const BoxDecoration(
            color: studioSelection,
            border: Border(bottom: BorderSide(color: studioAccent)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.extension_outlined,
                size: 15,
                color: studioAccent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr(
                    'Assembly view active · Parts are spread apart for inspection.',
                  ),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: studioText),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: c.toggleAssemblyView,
                child: Text(
                  context.tr('Restore'),
                  style: TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      if (transformTool != TransformTool.none && c.hasSelection && !c.busy)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: const BoxDecoration(
            color: studioPanel,
            border: Border(bottom: BorderSide(color: studioDivider)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  (c.selectedIds.length > 1
                          ? context.tr('{0} objects · ', [c.selectedIds.length])
                          : '') +
                      switch (transformTool) {
                        TransformTool.move => context.tr(
                          'Move · Drag the X/Y/Z handles',
                        ),
                        TransformTool.rotate => context.tr(
                          'Rotate · Drag the axis rings',
                        ),
                        _ =>
                          c.selectedIds.length > 1
                              ? context.tr(
                                  'Scale · Printer axes · White: uniform',
                                )
                              : context.tr(
                                  'Scale · Local axes · White: uniform',
                                ),
                      },
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: studioText),
                ),
              ),
              _tool(
                context.tr('Enter transform values'),
                Icons.edit_note,
                !c.hasSelection || c.busy
                    ? null
                    : () => _transform(
                        transformTool.label,
                        c.selection == null
                            ? List.filled(
                                3,
                                transformTool == TransformTool.scale
                                    ? 100.0
                                    : 0.0,
                              )
                            : switch (transformTool) {
                                TransformTool.move => c.selection!.position,
                                TransformTool.rotate => c.selection!.rotation,
                                _ =>
                                  c.selection!.scale
                                      .map((v) => v * 100)
                                      .toList(),
                              },
                      ),
              ),
            ],
          ),
        ),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final viewportSize = Size(
              constraints.maxWidth,
              constraints.maxHeight,
            );
            final validPlateControls = _plateControls
                .where((l) => l.plate >= 0 && l.plate < c.plates.length)
                .toList();
            final activeProjected = validPlateControls.any(
              (l) =>
                  l.plate == c.activePlate &&
                  PlateToolbar.isVisible(l, viewportSize),
            );
            // Desktop hosts can show an active-plate fallback without a native viewport.
            final showPlateOverlay =
                !storeClient &&
                !Platform.isAndroid &&
                !Platform.isIOS &&
                !_hasNativePlateControls &&
                !activeProjected;
            return ClipRect(
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned.fill(
                    child: ModelViewport(
                      cutPlane: c.cutViewport,
                      onCutConnector: c.updateCutConnector,
                      onCutPlane: (id, revision, version, origin, normal) =>
                          c.updateCutPlane(
                            id,
                            revision,
                            version,
                            origin,
                            normal,
                            viewportCoordinates: true,
                          ),
                      mesh: c.renderedMesh,
                      objects: c.viewportObjects,
                      selectedId: c.selectedId,
                      selectedIds: c.selectedIds,
                      onSelect: multipleSelection
                          ? c.toggleSelection
                          : c.select,
                      onSelectPlate: (plate, objectId) =>
                          c.selectPlate(plate, objectId: objectId),
                      onPlateAction: _handlePlateAction,
                      plateStates: _plateStates(),
                      onPlateControls: storeClient
                          ? null
                          : (layouts) {
                              if (mounted) {
                                setState(() {
                                  _hasNativePlateControls = true;
                                  _plateControls = layouts;
                                });
                              }
                            },
                      plateCount: c.plates.length,
                      activePlate: c.activePlate,
                      paintTool: c.busy ? 'none' : c.paintTool,
                      paintValue: c.paintValue,
                      brushRadius: c.brushRadius,
                      paintSelection: c.paintSelection,
                      paintConfiguration: c.paintConfiguration,
                      onPaint: c.paintFaces,
                      onPaintRegion: c.paintRegion,
                      onMoveStart: c.selectForDrag,
                      onPlateContextMenu: _showPlateMenu,
                      onMove: c.moveObjectOnPlate,
                      onTransform: c.transformSelection,
                      transformTool: c.paintTool == 'none'
                          ? transformTool
                          : TransformTool.none,
                      movementEnabled: !c.busy && c.cutPlane == null,
                      showLabels: c.showLabels,
                      scale: 1,
                      rotation: 0,
                      filamentColors: c.filamentColorRgba,
                      filamentColorVersion: c.filamentColorVersion,
                      bed: c.printer.bed,
                      depth: c.printer.depth,
                      bedShape: c.printer.localBedShape,
                      revision: c.revision,
                      cameraReset: cameraReset,
                      camera: camera,
                    ),
                  ),
                  if (!storeClient && !Platform.isAndroid && !Platform.isIOS)
                    for (final layout in validPlateControls)
                      ..._plateEdgeControls(layout, viewportSize),
                  if (showPlateOverlay)
                    Positioned(
                      top: 76,
                      bottom: 64,
                      right: 12,
                      width: 40,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: PlateToolbar(
                          locked: c.plateLocked,
                          onOrient: c.canAutoOrient ? c.autoOrient : null,
                          onRemove: c.busy || c.plates.length == 1
                              ? null
                              : c.removePlate,
                          onArrange:
                              c.busy || c.plateLocked || c.plateObjects.isEmpty
                              ? null
                              : c.arrange,
                          onLock: c.busy
                              ? null
                              : () => c.configurePlate(locked: !c.plateLocked),
                          onSettings: c.busy ? null : _plateSettings,
                        ),
                      ),
                    ),
                  Positioned(
                    top: 0,
                    left: 6,
                    right: 6,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: _canvasToolbar(),
                    ),
                  ),
                  Positioned(
                    top: storeClient ? 58 : 46,
                    right: 12,
                    child: _canvasUtilityPill(narrow),
                  ),
                  if (c.plateObjects.isNotEmpty)
                    Positioned(
                      left: 12,
                      bottom: 12,
                      child: Container(
                        width: 260,
                        constraints: const BoxConstraints(maxHeight: 230),
                        decoration: BoxDecoration(
                          color: studioPanel.withValues(alpha: .96),
                          border: Border.all(color: studioOutline),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            InkWell(
                              onTap: () => setState(
                                () => objectsExpanded = !objectsExpanded,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 7,
                                ),
                                decoration: const BoxDecoration(
                                  color: studioRaised,
                                  borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(4),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Text(
                                      context.tr('Objects'),
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const Spacer(),
                                    Icon(
                                      objectsExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      size: 17,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (objectsExpanded)
                              Flexible(
                                child: ListView(
                                  shrinkWrap: true,
                                  children: c.plateObjects
                                      .map(
                                        (o) => Material(
                                          color: Colors.transparent,
                                          child: ListTile(
                                            dense: true,
                                            selected: c.selectedIds.contains(
                                              o.id,
                                            ),
                                            selectedColor: Colors.white,
                                            selectedTileColor: studioSelection,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                ),
                                            leading: Checkbox(
                                              value: o.printable,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              onChanged: c.busy
                                                  ? null
                                                  : (v) {
                                                      c.select(o.id);
                                                      c.editObject(
                                                        printable: v,
                                                      );
                                                    },
                                            ),
                                            title: Text(
                                              o.parentId == null
                                                  ? o.name
                                                  : '↳ ${o.name}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                fontSize: 11,
                                              ),
                                            ),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (o.volumeType == 'part' &&
                                                    c.filamentNames.length > 1)
                                                  PopupMenuButton<int>(
                                                    key: Key(
                                                      'object-filament-${o.id}',
                                                    ),
                                                    tooltip: context.tr(
                                                      'Assign filament / toolhead',
                                                    ),
                                                    padding: EdgeInsets.zero,
                                                    enabled: !c.busy,
                                                    onSelected: (slot) {
                                                      if (c.selectedIds
                                                              .contains(o.id) &&
                                                          c.selectedIds.length >
                                                              1) {
                                                        c.setSelectionFilament(
                                                          slot,
                                                        );
                                                      } else {
                                                        c.setSelectionFilament(
                                                          slot,
                                                          objectId: o.id,
                                                        );
                                                      }
                                                    },
                                                    itemBuilder: (_) => [
                                                      for (
                                                        var i = 0;
                                                        i <
                                                            c
                                                                .filamentNames
                                                                .length;
                                                        i++
                                                      )
                                                        PopupMenuItem(
                                                          value: i + 1,
                                                          child: Row(
                                                            children: [
                                                              Container(
                                                                width: 18,
                                                                height: 18,
                                                                alignment:
                                                                    Alignment
                                                                        .center,
                                                                decoration: BoxDecoration(
                                                                  color: c
                                                                      .filamentColors[i],
                                                                  borderRadius:
                                                                      BorderRadius.circular(
                                                                        3,
                                                                      ),
                                                                  border: Border.all(
                                                                    color: Colors
                                                                        .white24,
                                                                  ),
                                                                ),
                                                                child: Text(
                                                                  c.filamentIsMixedFlags[i]
                                                                      ? 'M'
                                                                      : '${i + 1}',
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    color: FilamentPalette.contrastText(
                                                                      c.filamentColors[i],
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                              const SizedBox(
                                                                width: 8,
                                                              ),
                                                              Expanded(
                                                                child: Text(
                                                                  c.isMultiExtruder &&
                                                                          !c.filamentIsMixedFlags[i]
                                                                      ? '${c.toolheadLabelForSlot(i, compact: true)} · ${c.filamentNames[i]}'
                                                                      : c.filamentNames[i],
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                  style:
                                                                      const TextStyle(
                                                                        fontSize:
                                                                            12,
                                                                      ),
                                                                ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                    ],
                                                    child: Container(
                                                      height: 20,
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                          ),
                                                      alignment:
                                                          Alignment.center,
                                                      decoration: BoxDecoration(
                                                        color:
                                                            c.filamentColors[(o
                                                                        .filament -
                                                                    1)
                                                                .clamp(
                                                                  0,
                                                                  c.filamentColors.length -
                                                                      1,
                                                                )],
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              3,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.white24,
                                                        ),
                                                      ),
                                                      child: Text(
                                                        c.isMultiExtruder &&
                                                                !c.filamentIsMixedFlags[(o
                                                                            .filament -
                                                                        1)
                                                                    .clamp(
                                                                      0,
                                                                      c.filamentIsMixedFlags.length -
                                                                          1,
                                                                    )]
                                                            ? c.toolheadLabelForSlot(
                                                                o.filament - 1,
                                                                compact: true,
                                                              )
                                                            : '${o.filament}',
                                                        style: TextStyle(
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: FilamentPalette.contrastText(
                                                            c.filamentColors[(o
                                                                        .filament -
                                                                    1)
                                                                .clamp(
                                                                  0,
                                                                  c.filamentColors.length -
                                                                      1,
                                                                )],
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                if (c.plates.length > 1 &&
                                                    o.parentId == null)
                                                  IconButton(
                                                    tooltip: context.tr(
                                                      'Move to another plate',
                                                    ),
                                                    iconSize: 16,
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                    onPressed: c.busy
                                                        ? null
                                                        : () async {
                                                            final dest =
                                                                await _choosePlateForObject(
                                                                  o.name,
                                                                );
                                                            if (dest != null) {
                                                              c.moveObjectToPlate(
                                                                o.id,
                                                                dest,
                                                              );
                                                            }
                                                          },
                                                    icon: const Icon(
                                                      Icons
                                                          .drive_file_move_outline,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            onTap: () => multipleSelection
                                                ? c.toggleSelection(o.id)
                                                : c.select(o.id),
                                            onLongPress: () {
                                              c.select(o.id);
                                              _objectProperties();
                                            },
                                          ),
                                        ),
                                      )
                                      .toList(),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: IgnorePointer(
                      child: Text(
                        '${c.printer.label}\n${c.printer.bed.toInt()} × ${c.printer.depth.toInt()} mm',
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white54,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );

  List<Map<String, Object?>> _plateStates() => [
    for (var i = 0; i < c.plates.length; i++)
      () {
        final locked = c.lockedPlates.contains(i);
        final hasObjects = c.objects.any((o) => o.plate == i);
        final canOrient =
            !c.busy &&
            !locked &&
            c.objects.any(
              (o) => o.plate == i && o.printable && o.parentId == null,
            );
        return <String, Object?>{
          'locked': locked,
          'canRemove': !c.busy && c.plates.length > 1,
          'canOrient': canOrient,
          'canArrange': !c.busy && !locked && hasObjects,
          'canLock': !c.busy,
          'canSettings': !c.busy,
        };
      }(),
  ];

  void _handlePlateAction(int idx, String action) {
    if (c.busy || idx < 0 || idx >= c.plates.length) return;
    final locked = c.lockedPlates.contains(idx);
    final hasObjects = c.objects.any((o) => o.plate == idx);
    switch (action) {
      case 'remove':
        if (c.plates.length > 1) c.removePlateAt(idx);
      case 'orient':
        if (!locked &&
            c.objects.any(
              (o) => o.plate == idx && o.printable && o.parentId == null,
            )) {
          if (c.activePlate != idx) c.selectPlate(idx);
          c.autoOrient();
        }
      case 'arrange':
        if (!locked && hasObjects) {
          if (c.activePlate != idx) c.selectPlate(idx);
          c.arrange();
        }
      case 'lock':
        c.configurePlateAt(idx, locked: !locked);
      case 'settings':
        if (c.activePlate != idx) c.selectPlate(idx);
        _plateSettings();
    }
  }

  List<Widget> _plateEdgeControls(
    PlateControlLayout layout,
    Size viewportSize,
  ) {
    final idx = layout.plate;
    final locked = c.lockedPlates.contains(idx);
    final hasObjects = c.objects.any((o) => o.plate == idx);
    final canOrient =
        !c.busy &&
        !locked &&
        c.objects.any(
          (o) => o.plate == idx && o.printable && o.parentId == null,
        );
    return PlateToolbar.positionedForPlate(
      layout: layout,
      viewportSize: viewportSize,
      locked: locked,
      plateLabel: layout.active ? null : context.plateName(c.plates[idx]),
      onRemove: c.busy || c.plates.length == 1
          ? null
          : () => c.removePlateAt(idx),
      onOrient: canOrient
          ? () {
              if (c.activePlate != idx) c.selectPlate(idx);
              c.autoOrient();
            }
          : null,
      onArrange: c.busy || locked || !hasObjects
          ? null
          : () {
              if (c.activePlate != idx) c.selectPlate(idx);
              c.arrange();
            },
      onLock: c.busy ? null : () => c.configurePlateAt(idx, locked: !locked),
      onSettings: c.busy
          ? null
          : () {
              if (c.activePlate != idx) c.selectPlate(idx);
              _plateSettings();
            },
    );
  }

  Future<int?> _choosePlateForObject(String objectName) => showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(context.tr('Move "{0}" to plate', [objectName])),
      children: [
        for (var i = 0; i < c.plates.length; i++)
          if (i != c.activePlate)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, i),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Text(context.plateName(c.plates[i])),
              ),
            ),
      ],
    ),
  );

  void _selectTransform(TransformTool tool) {
    if (c.cutPlane != null) c.cancelCut();
    setState(
      () => transformTool = transformTool == tool ? TransformTool.none : tool,
    );
  }

  void _togglePaintTool(String tool) {
    if (c.cutPlane != null) c.cancelCut();
    setState(() => transformTool = TransformTool.none);
    if (c.paintTool == tool) {
      c.configurePaint(tool: 'none');
    } else {
      c.configurePaint(tool: tool, value: 1);
    }
  }

  Widget _tool(
    String title,
    IconData icon,
    VoidCallback? action, {
    bool selected = false,
  }) => Tooltip(
    message: context.tr(title),
    child: SizedBox(
      width: 28,
      height: 28,
      child: IconButton(
        onPressed: action,
        isSelected: selected,
        padding: EdgeInsets.zero,
        style: selected
            ? IconButton.styleFrom(
                backgroundColor: studioAccentSurface,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                  side: const BorderSide(color: studioAccent),
                ),
              )
            : IconButton.styleFrom(
                foregroundColor: studioText,
                disabledForegroundColor: Colors.white24,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
        icon: Icon(icon, size: 17),
      ),
    ),
  );

  RelativeRect _menuPosition(Offset point) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    return RelativeRect.fromRect(
      overlay.globalToLocal(point) & const Size(1, 1),
      Offset.zero & overlay.size,
    );
  }

  Future<void> _showPlateMenu(Offset point) async {
    if (plateMenuOpen || c.busy || !mounted) return;
    plateMenuOpen = true;
    final plate = c.activePlate, revision = c.revision;
    final hasObjects = c.plateObjects.isNotEmpty;
    PopupMenuItem<String> item(
      String value,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem(
      value: value,
      enabled: enabled,
      height: 44,
      child: Text(context.tr(label)),
    );
    String? action;
    try {
      action = await showMenu<String>(
        context: context,
        position: _menuPosition(point),
        color: const Color(0xff45464c),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xff77787e)),
        ),
        constraints: const BoxConstraints(minWidth: 260, maxWidth: 290),
        items: [
          item('selectAll', 'Select all', enabled: hasObjects),
          item('deleteAll', 'Delete all', enabled: hasObjects),
          item('arrange', 'Arrange', enabled: hasObjects && !c.plateLocked),
          item('orient', 'Auto orient', enabled: c.canAutoOrient),
          item('expand', 'Expand all', enabled: hasObjects),
          item('collapse', 'Collapse all', enabled: hasObjects),
          item('deletePlate', 'Delete plate', enabled: c.plates.length > 1),
          item('movePlate', 'Move plate', enabled: c.plates.length > 1),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'primitive',
            height: 44,
            child: Row(
              children: [
                Expanded(child: Text(context.tr('Add primitive'))),
                Icon(Icons.chevron_right, size: 18),
              ],
            ),
          ),
          item('lock', c.plateLocked ? 'Unlock' : 'Lock'),
          item('rename', 'Edit plate name'),
          CheckedPopupMenuItem(
            value: 'labels',
            checked: c.showLabels,
            child: Text(context.tr('Show layer labels')),
          ),
        ],
      );
    } finally {
      plateMenuOpen = false;
    }
    if (!mounted ||
        c.busy ||
        c.activePlate != plate ||
        c.revision != revision) {
      return;
    }
    switch (action) {
      case 'selectAll':
        c.selectAllOnPlate();
      case 'deleteAll':
        c.clearPlate();
      case 'arrange':
        c.arrange();
      case 'orient':
        await c.autoOrient();
      case 'labels':
        c.toggleLabels();
      case 'expand':
        setState(() => objectsExpanded = true);
      case 'collapse':
        setState(() => objectsExpanded = false);
      case 'deletePlate':
        c.removePlate();
      case 'movePlate':
        await _movePlate();
      case 'primitive':
        await _primitiveMenu(point);
      case 'lock':
        c.configurePlate(locked: !c.plateLocked);
      case 'rename':
        await _plateSettings(renameOnly: true);
    }
  }

  Future<void> _primitiveMenu(Offset point) async {
    final action = await showMenu<String>(
      context: context,
      position: _menuPosition(point),
      items: [
        PopupMenuItem(value: 'back', child: Text(context.tr('‹ Plate menu'))),
        const PopupMenuDivider(),
        for (final entry in {
          'cube': context.tr('Cube'),
          'sphere': context.tr('Sphere'),
          'cylinder': context.tr('Cylinder'),
          'text': context.tr('Text'),
        }.entries)
          PopupMenuItem(value: entry.key, child: Text(entry.value)),
      ],
    );
    if (!mounted || action == null || c.busy) return;
    if (action == 'back') {
      await _showPlateMenu(point);
    } else {
      await _geometry(action);
    }
  }

  Future<void> _plateSettings({bool renameOnly = false}) async {
    final plate = c.activePlate, revision = c.revision;
    var name = c.plates[plate];
    var locked = c.plateLocked;
    String? error;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(
            renameOnly
                ? context.tr('Edit plate name')
                : context.tr('Plate settings'),
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  onChanged: (value) => name = value,
                  autofocus: renameOnly,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: context.tr('Plate name'),
                    errorText: error,
                  ),
                ),
                if (!renameOnly)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      context.tr('Lock automatic arrangement and orientation'),
                    ),
                    subtitle: Text(
                      context.tr('Objects can still be moved manually.'),
                    ),
                    value: locked,
                    onChanged: (v) => set(() => locked = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (name.trim().isEmpty) {
                  set(() => error = context.tr('Enter a name.'));
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
    if (apply == true &&
        mounted &&
        c.activePlate == plate &&
        c.revision == revision) {
      c.configurePlate(name: name, locked: locked);
    }
  }

  Future<void> _movePlate() async {
    final plate = c.activePlate, revision = c.revision;
    final destination = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(context.tr('Move plate')),
        children: [
          for (var i = 0; i < c.plates.length; i++)
            SimpleDialogOption(
              onPressed: i == plate ? null : () => Navigator.pop(ctx, i),
              child: Text(
                context.tr('Position {0} · {1}', [
                  i + 1,
                  context.plateName(c.plates[i]),
                ]),
                style: TextStyle(color: i == plate ? Colors.white38 : null),
              ),
            ),
        ],
      ),
    );
    if (destination != null &&
        mounted &&
        c.activePlate == plate &&
        c.revision == revision) {
      c.movePlate(destination);
    }
  }

  Future<void> _layerRanges() async {
    final object = c.selection;
    if (object == null) return;
    var text = object.layerRanges.map((r) => r.join(';')).join('\n');
    String? error;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(context.tr('Variable layer heights')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  context.tr(
                    'One line per range: from Z; to Z; layer height (mm). The process settings apply outside these ranges. Leave empty to remove all ranges.',
                  ),
                ),
                TextFormField(
                  initialValue: text,
                  onChanged: (value) => text = value,
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: '0;10;0.12\n10;30;0.20',
                  ),
                ),
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final ranges = text
                      .split('\n')
                      .where((s) => s.trim().isNotEmpty)
                      .map(
                        (s) => s
                            .split(';')
                            .map(
                              (v) =>
                                  double.parse(v.trim().replaceAll(',', '.')),
                            )
                            .toList(),
                      )
                      .toList();
                  c.setLayerRanges(ranges);
                  Navigator.pop(ctx);
                } catch (e) {
                  set(
                    () => error = context.tr(
                      'Enter ascending ranges and valid layer heights.',
                    ),
                  );
                }
              },
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _geometry(String action) async {
    if (action == 'paint') {
      setState(() => transformTool = TransformTool.none);
      c.configurePaint(tool: 'material', value: 1);
      return;
    }
    if (action == 'volume') {
      await _volumeDialog();
      return;
    }
    if (action == 'advancedCut' || action == 'cut') {
      setState(() => transformTool = TransformTool.none);
      c.beginCut();
      return;
    }
    if (action == 'adaptive') {
      await _adaptiveDialog();
      return;
    }
    if (action == 'simplify') {
      await _simplifyDialog();
      return;
    }
    if (action == 'layers') {
      await _layerRanges();
      return;
    }
    final object = c.selection;
    if (action == 'split') {
      await c.geometryAction(action);
      return;
    }
    final boolean = ['union', 'difference', 'intersection'].contains(action);
    final choices = c.plateObjects.where((o) => o.id != object?.id).toList();
    if (boolean && choices.isEmpty) {
      c.error = 'This operation requires a second object.';
      c.notifyListeners();
      return;
    }
    var size = '20',
        height = action == 'text' ? '2' : '20',
        text = 'Mobile Slicer';
    var cut = object == null
        ? '10'
        : ((object.bounds[2] + object.bounds[5]) / 2).toStringAsFixed(2);
    String? other = choices.firstOrNull?.id, error;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(
            {
              'cube': context.tr('Cube'),
              'sphere': context.tr('Sphere'),
              'cylinder': context.tr('Cylinder'),
              'text': context.tr('Extruded text'),
              'cut': context.tr('Horizontal cut'),
              'union': context.tr('Union'),
              'difference': context.tr('Subtract from selected object …'),
              'intersection': context.tr('Intersection'),
            }[action]!,
          ),
          content: SizedBox(
            width: 390,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (boolean)
                  DropdownButtonFormField<String>(
                    initialValue: other,
                    items: choices
                        .map(
                          (o) => DropdownMenuItem(
                            value: o.id,
                            child: Text(o.name),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => other = v,
                  ),
                if (action == 'text')
                  TextFormField(
                    initialValue: text,
                    onChanged: (value) => text = value,
                    maxLength: 80,
                    decoration: InputDecoration(labelText: context.tr('Text')),
                  ),
                if (!boolean && action != 'cut') ...[
                  TextFormField(
                    initialValue: size,
                    onChanged: (value) => size = value,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: action == 'text'
                          ? context.tr('Font size (mm)')
                          : context.tr('Width / diameter (mm)'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (action != 'sphere')
                    TextFormField(
                      initialValue: height,
                      onChanged: (value) => height = value,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr('Height / extrusion (mm)'),
                      ),
                    ),
                ],
                if (action == 'cut') ...[
                  TextFormField(
                    initialValue: cut,
                    onChanged: (value) => cut = value,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: context.tr('Cut plane Z (mm)'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      'Both parts are kept. Then lay them flat and arrange them.',
                    ),
                  ),
                ],
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(color: Colors.orangeAccent),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                double? parse(String s) =>
                    double.tryParse(s.replaceAll(',', '.'));
                if ([
                  size,
                  height,
                  cut,
                ].any((s) => parse(s) == null || !parse(s)!.isFinite)) {
                  set(() => error = context.tr('Enter valid numbers.'));
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
    if (apply == true) {
      await c.geometryAction(
        action,
        otherId: boolean ? other : null,
        size: double.parse(size.replaceAll(',', '.')),
        height: double.parse(height.replaceAll(',', '.')),
        z: double.parse(cut.replaceAll(',', '.')),
        text: text,
      );
    }
  }

  Future<void> _transform(String title, List<double> original) async {
    final ids = c.selectedIds, revision = c.revision;
    final group = ids.length > 1;
    final inputs = original.map((v) => v.toStringAsFixed(2)).toList();
    String? error;
    final result = await showDialog<List<double>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(
            group
                ? context.tr('{0} · {1} objects', [
                    context.tr(title),
                    ids.length,
                  ])
                : context.tr(title),
          ),
          content: SizedBox(
            width: 370,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (group)
                  Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: Text(
                      context.tr(
                        'Relative change around the shared center, along the printer axes.',
                      ),
                    ),
                  ),
                for (var i = 0; i < 3; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: TextFormField(
                      initialValue: inputs[i],
                      onChanged: (value) => inputs[i] = value,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: InputDecoration(
                        labelText:
                            '${['X', 'Y', 'Z'][i]} ${title == 'Scale'
                                ? '%'
                                : title == 'Rotate'
                                ? '°'
                                : 'mm'}',
                      ),
                    ),
                  ),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.orange)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final values = inputs
                    .map((v) => double.tryParse(v.replaceAll(',', '.')))
                    .toList();
                if (values.any(
                  (v) =>
                      v == null ||
                      !v.isFinite ||
                      v.abs() > 100000 ||
                      (title == 'Scale' &&
                          (group ? v < 1 || v > 10000 : v.abs() < .01)) ||
                      (group && title == 'Rotate' && v.abs() > 3600),
                )) {
                  set(() => error = context.tr('Enter valid values.'));
                  return;
                }
                Navigator.pop(ctx, values.cast<double>());
              },
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
    if (result != null &&
        mounted &&
        c.revision == revision &&
        setEquals(c.selectedIds, ids)) {
      if (group) {
        final tool = TransformTool.values.firstWhere((t) => t.label == title);
        c.transformSelection(
          ids,
          tool,
          tool == TransformTool.scale
              ? result.map((v) => v / 100).toList()
              : result,
          revision,
        );
      } else if (title == 'Move') {
        c.editObject(position: result);
      } else if (title == 'Rotate') {
        c.editObject(rotation: result);
      } else {
        c.editObject(scale: result.map((v) => v / 100).toList());
      }
    }
  }

  Future<void> _objectProperties() async {
    final object = c.selection;
    if (object == null) return;
    var name = object.name;
    var plate = object.plate;
    var filament = object.filament;
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.tr('Object properties')),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: name,
                onChanged: (value) => name = value,
                decoration: InputDecoration(labelText: context.tr('Name')),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: plate,
                items: [
                  for (var i = 0; i < c.plates.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(context.plateName(c.plates[i])),
                    ),
                ],
                onChanged: (v) => plate = v!,
                decoration: InputDecoration(
                  labelText: context.tr('Build plate'),
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: filament,
                decoration: InputDecoration(labelText: context.tr('Filament')),
                items: [
                  for (var i = 0; i < c.filamentNames.length; i++)
                    DropdownMenuItem(
                      value: i + 1,
                      child: Text(
                        '${i + 1} · ${c.filamentNames[i]}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                isExpanded: true,
                onChanged: (v) => filament = v!,
              ),

              const SizedBox(height: 16),
              Text(
                context.tr('{0} triangles · {1} mm', [
                  object.mesh.triangleCount,
                  object.mesh.dimensions
                      .map((v) => v.toStringAsFixed(1))
                      .join(' × '),
                ]),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Apply')),
          ),
        ],
      ),
    );
    if (save == true) {
      c.editObject(name: name, plate: plate, filament: filament);
    }
  }

  Widget _project() => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      Row(
        children: [
          const Icon(Icons.folder_outlined, color: studioAccent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              c.projectName == 'Untitled'
                  ? context.tr('Untitled')
                  : c.projectName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          OutlinedButton.icon(
            onPressed: c.busy ? null : _importModels,
            icon: const Icon(Icons.folder_open),
            label: Text(context.tr('Open')),
          ),
          FilledButton.icon(
            onPressed: c.busy || c.objects.isEmpty
                ? null
                : () async => share(await c.saveProject()),
            icon: const Icon(Icons.save_outlined),
            label: Text(context.tr('Save 3MF')),
          ),
        ],
      ),
      const SizedBox(height: 24),
      Text(
        context.tr('{0} build plates · {1} objects', [
          c.plates.length,
          c.objects.length,
        ]),
      ),
      const SizedBox(height: 16),
      Wrap(
        spacing: 12,
        children: [
          OutlinedButton.icon(
            onPressed: c.busy ? null : c.sliceAll,
            icon: const Icon(Icons.layers),
            label: Text(context.tr('Slice all plates')),
          ),
          OutlinedButton.icon(
            onPressed: c.busy || c.plateSlices.isEmpty ? null : _sharePlates,
            icon: const Icon(Icons.ios_share),
            label: Text(context.tr('Export completed plates')),
          ),
          OutlinedButton(
            onPressed: c.busy
                ? null
                : () => c.importUserPresets(
                    label: context.tr(
                      defaultTargetPlatform == TargetPlatform.android
                          ? 'User presets'
                          : 'iPad user presets',
                    ),
                  ),
            child: Text(context.tr('Import user presets')),
          ),
          OutlinedButton(
            onPressed: c.busy || c.userPresets.isEmpty
                ? null
                : () async => share(await c.exportUserPresets()),
            child: Text(context.tr('Export user presets')),
          ),
        ],
      ),
      for (var i = 0; i < c.plates.length; i++)
        Card(
          child: ExpansionTile(
            initiallyExpanded: true,
            title: Text(context.plateName(c.plates[i])),
            subtitle: Text(
              context.tr(
                c.plateSlices.containsKey(i)
                    ? '{0} objects · Print file ready'
                    : '{0} objects',
                [c.objects.where((o) => o.plate == i).length],
              ),
            ),
            children: [
              for (final o in c.objects.where((o) => o.plate == i))
                ListTile(
                  leading: const Icon(Icons.view_in_ar),
                  title: Text(o.name),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: c.busy
                      ? null
                      : () {
                          c.selectPlate(i);
                          c.select(o.id);
                          _objectProperties();
                        },
                ),
              OverflowBar(
                children: [
                  TextButton(
                    onPressed: c.busy
                        ? null
                        : () {
                            c.selectPlate(i);
                            c.setTab(0);
                          },
                    child: Text(context.tr('Edit')),
                  ),
                  if (c.plateSlices.containsKey(i))
                    TextButton(
                      onPressed: c.busy
                          ? null
                          : () {
                              c.selectPlate(i);
                              c.setTab(1);
                            },
                      child: Text(context.tr('Preview')),
                    ),
                  if (c.plates.length > 1)
                    TextButton(
                      onPressed: c.busy
                          ? null
                          : () {
                              c.selectPlate(i);
                              c.removePlate();
                            },
                      child: Text(context.tr('Remove plate')),
                    ),
                ],
              ),
            ],
          ),
        ),
      OutlinedButton.icon(
        onPressed: c.busy ? null : c.addPlate,
        icon: const Icon(Icons.add),
        label: Text(context.tr('Add build plate')),
      ),
    ],
  );
  Widget _device() => DevicePanel(studio: c);
  Widget _calibration() => ListView(
    padding: const EdgeInsets.all(28),
    children: [
      Text(
        context.tr('Calibration'),
        style: TextStyle(fontSize: 25, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 20),
      Card(
        child: ListTile(
          leading: const Icon(Icons.straighten, color: studioAccent),
          title: Text(context.tr('Dimensional accuracy')),
          subtitle: Text(
            context.tr(
              'Add a 30 mm cube and slice it with the selected print profile.',
            ),
          ),
          trailing: FilledButton(
            onPressed: c.busy
                ? null
                : () {
                    c.demo();
                    c.setTab(0);
                  },
            child: Text(context.tr('Add model')),
          ),
        ),
      ),
      const SizedBox(height: 20),
      Text(
        context.tr(
          'Not yet ported: automatic flow dynamics, flow rate, and device-specific desktop calibration workflows. Advanced slicer settings are available in the Process panel.',
        ),
        style: TextStyle(color: Colors.white60),
      ),
    ],
  );
  Widget _status() {
    final width = MediaQuery.sizeOf(context).width;
    final splitActions = storeClient && width < 600;
    return Container(
      decoration: const BoxDecoration(
        color: studioChrome,
        border: Border(top: BorderSide(color: studioDivider)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Column(
        children: [
          if (c.busy)
            LinearProgressIndicator(
              value: (c.slicing || c.orienting) && c.progress > 0
                  ? c.progress
                  : null,
              minHeight: 2,
            ),
          Row(
            children: [
              if (width < 780 && c.selectedTab < 2)
                SizedBox(
                  width: 30,
                  height: 26,
                  child: IconButton(
                    tooltip: context.tr('Settings'),
                    padding: EdgeInsets.zero,
                    onPressed: () => scaffold.currentState!.openDrawer(),
                    icon: const Icon(Icons.tune, size: 17),
                  ),
                ),
              Expanded(
                child: Text(
                  _studioMessage(context, c.status),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: studioMutedText),
                ),
              ),
              if ((storeClient && !splitActions) ||
                  (!storeClient && width < 1080))
                _sliceButtons(),
              if (!storeClient && width >= 1080)
                Text(
                  context.tr('Objects: {0} · Plate {1}', [
                    c.plateObjects.length,
                    c.activePlate + 1,
                  ]),
                  style: const TextStyle(fontSize: 11, color: studioMutedText),
                ),
            ],
          ),
          if (splitActions)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: _sliceButtons(),
              ),
            ),
        ],
      ),
    );
  }
}
