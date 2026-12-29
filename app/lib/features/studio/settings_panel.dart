import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'multicolor_dialogs.dart';
import 'printer_connection_dialog.dart';
import 'printer_import.dart';
import 'printer_picker.dart';
import 'printer_setup_wizard.dart';
import 'studio_controller.dart';
import 'studio_icon.dart';
import '../../domain/multicolor.dart';
import '../../domain/printer_models.dart';
import '../../services/expert_mode_preference.dart';

export 'studio_icon.dart'
    show
        studioAccent,
        studioAccentSurface,
        studioCanvas,
        studioChrome,
        studioPanel,
        studioRaised,
        studioField,
        studioOutline,
        studioDivider,
        studioSelection,
        studioText,
        studioMutedText,
        studioChanged,
        studioErrorSurface;

const orcaAccent = studioAccent;

class SettingsPanel extends StatefulWidget {
  final StudioController controller;
  final ExpertModePreference? expertModePreference;

  const SettingsPanel({
    super.key,
    required this.controller,
    this.expertModePreference,
  });

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  static const _processInset = 10.0;
  static const _defaultValueWidth = 108.0;

  static const _fieldLabels = {
    'fan_min_speed': 'Minimum Fan Speed',
    'fan_max_speed': 'Maximum Fan Speed',
    'min_layer_height': 'Minimum Layer Height',
    'max_layer_height': 'Maximum Layer Height',
  };

  final _search = TextEditingController();
  String category = 'Quality';
  bool objectMode = false;
  StudioController get c => widget.controller;
  ExpertModePreference get _expertMode =>
      widget.expertModePreference ?? ExpertModePreference.local;

  @override
  void initState() {
    super.initState();
    unawaited(_expertMode.load());
  }

  @override
  void didUpdateWidget(SettingsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expertModePreference != widget.expertModePreference) {
      unawaited(_expertMode.load());
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _syncU1Filaments() async {
    final result = await c.syncFilamentsFromU1();
    if (!mounted) return;
    final message = switch (result.outcome) {
      U1FilamentSyncOutcome.unavailable => context.tr(
        'Save a local Moonraker connection for this Snapmaker U1 in Wi-Fi settings.',
      ),
      U1FilamentSyncOutcome.readFailed => context.tr(
        'Could not read Snapmaker U1 filaments.',
      ),
      U1FilamentSyncOutcome.noMatch => context.tr(
        'No loaded Snapmaker U1 filaments matched this profile.',
      ),
      U1FilamentSyncOutcome.stale => context.tr(
        'Filament synchronization stopped because the project or connection changed.',
      ),
      U1FilamentSyncOutcome.synced => context.tr(
        'Synchronized {0} filaments from Snapmaker U1.',
        [result.count],
      ),
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        action: result.outcome == U1FilamentSyncOutcome.unavailable
            ? SnackBarAction(
                label: context.tr('Printer Wi-Fi connection'),
                onPressed: _openPrinterConnection,
              )
            : null,
      ),
    );
  }

  Future<void> _syncDeviceFilaments() async {
    if (!mounted) return;
    if (c.printer.isBambu) {
      if (c.network.connected && c.network.trays.isNotEmpty) {
        final count = await c.syncFilamentsFromAms();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr('Synchronized {0} filaments from AMS.', [count]),
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.tr(
                'Connect your Bambu Lab printer in the Device tab to sync AMS trays.',
              ),
            ),
            action: SnackBarAction(
              label: context.tr('Device'),
              onPressed: () => c.setTab(2),
            ),
          ),
        );
      }
      return;
    }
    final diameters = c.nozzleDiameters;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('{0} · Toolheads', [c.printer.label])),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.isFixedMultiExtruder
                    ? ctx.tr(
                        'This Orca profile provides {0} fixed physical toolheads (T0–T{1}).',
                        [c.printer.extruders, c.printer.extruders - 1],
                      )
                    : ctx.tr(
                        'Multi-material slots mapped across {0} extruder(s).',
                        [c.printer.extruders],
                      ),
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              for (final slot in c.physicalFilamentIndices)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: c.filamentColors[slot],
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: Text(
                          '${slot + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: FilamentPalette.contrastText(
                              c.filamentColors[slot],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${c.toolheadLabelForSlot(slot, compact: true)} (${PrinterModelGroup.formatNozzleDiameter(diameters[c.filamentExtruderMap[slot] - 1])})',
                        style: const TextStyle(
                          fontSize: 12,
                          color: studioAccent,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          c.filamentNames[slot],
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          if (c.isMultiExtruder)
            TextButton.icon(
              key: const Key('toolheads-dialog-mixed-nozzles'),
              onPressed: () {
                Navigator.pop(ctx);
                showMixedNozzlesDialog(context, c);
              },
              icon: const Icon(
                Icons.warning_amber_rounded,
                size: 15,
                color: Color(0xffffb74d),
              ),
              label: Text(ctx.tr('Nozzle sizes (Exp.)')),
            ),
          if (c.isMultiExtruder)
            TextButton(
              onPressed: () {
                for (final slot in c.physicalFilamentIndices) {
                  c.setFilamentExtruder(slot, (slot % c.printer.extruders) + 1);
                }
                c.autoCalculateFlushVolumes();
                Navigator.pop(ctx);
              },
              child: Text(ctx.tr('Reset 1:1 mapping')),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('Close')),
          ),
        ],
      ),
    );
  }

  Widget _svgHeaderAction({
    Key? key,
    required String asset,
    required String tooltip,
    required VoidCallback? onPressed,
  }) => SizedBox(
    width: 26,
    height: 24,
    child: IconButton(
      key: key,
      tooltip: context.tr(tooltip),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Opacity(
        opacity: onPressed == null ? 0.35 : 1.0,
        child: studioIcon('filament', asset, size: 16),
      ),
    ),
  );

  Widget _filamentSection() {
    final physical = c.physicalFilamentIndices;
    final mixed = c.mixedFilamentIndices;
    final useTwoCols = physical.length >= 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.fromLTRB(10, 5, 8, 5),
          decoration: const BoxDecoration(
            color: studioRaised,
            border: Border.symmetric(
              horizontal: BorderSide(color: Color(0xff232327)),
            ),
          ),
          child: Row(
            children: [
              studioIcon('filament', 'filament', size: 16),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  context.tr('Filament'),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: studioText,
                  ),
                ),
              ),
              if (c.isDynamicMultiMaterial) ...[
                if (physical.length > 1)
                  _svgHeaderAction(
                    key: const Key('filament-remove-btn'),
                    asset: 'delete_filament',
                    tooltip: 'Remove last filament',
                    onPressed: c.busy ? null : c.removeLastFilament,
                  ),
                _svgHeaderAction(
                  key: const Key('filament-add-btn'),
                  asset: 'add_filament',
                  tooltip: 'Add filament',
                  onPressed: c.busy || c.filamentNames.length >= 16
                      ? null
                      : () => c.addQuickFilament(),
                ),
              ],
              if (c.supportsMultiColor) ...[
                if (c.printer.isSnapmakerU1)
                  _svgHeaderAction(
                    key: const Key('filament-u1-sync-btn'),
                    asset: 'ams_fila_sync',
                    tooltip: 'Sync filament from Snapmaker U1',
                    onPressed: c.busy || c.syncingU1Filaments
                        ? null
                        : _syncU1Filaments,
                  ),
                _svgHeaderAction(
                  key: const Key('filament-sync-btn'),
                  asset: c.printer.isSnapmakerU1
                      ? 'menu_filament'
                      : 'ams_fila_sync',
                  tooltip: c.printer.isBambu
                      ? 'Synchronize filament list from AMS'
                      : 'Toolhead & filament mapping',
                  onPressed: c.busy ? null : _syncDeviceFilaments,
                ),
                _svgHeaderAction(
                  key: const Key('filament-settings-btn'),
                  asset: 'settings',
                  tooltip: 'Flushing volumes & prime tower',
                  onPressed: c.busy
                      ? null
                      : () => showFlushVolumesDialog(context, c),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
          child: useTwoCols
              ? Column(
                  children: [
                    for (var i = 0; i < physical.length; i += 2) ...[
                      if (i > 0) const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(child: _filamentGridCell(physical[i])),
                          const SizedBox(width: 8),
                          Expanded(
                            child: i + 1 < physical.length
                                ? _filamentGridCell(physical[i + 1])
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ],
                  ],
                )
              : _filamentGridCell(physical.first),
        ),
        if (c.supportsMultiColor && physical.length >= 2 && mixed.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            child: Material(
              color: const Color(0xff33343a),
              borderRadius: BorderRadius.circular(3),
              child: InkWell(
                key: const Key('add-mixed-filament-btn'),
                borderRadius: BorderRadius.circular(3),
                onTap: c.busy || c.filamentNames.length >= 16
                    ? null
                    : () => showAddMixedFilamentDialog(context, c),
                child: Container(
                  height: 28,
                  decoration: BoxDecoration(
                    border: Border.all(color: studioOutline),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      studioIcon('filament', 'add_filament', size: 15),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          context.tr('Add Mixed Filament'),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xffd8d8dc),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (mixed.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 8, 2),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('Mixed Filament'),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: studioMutedText,
                    ),
                  ),
                ),
                _svgHeaderAction(
                  key: const Key('mixed-filament-remove-btn'),
                  asset: 'delete_filament',
                  tooltip: 'Remove last mixed filament',
                  onPressed: c.busy ? null : c.removeLastMixedFilament,
                ),
                _svgHeaderAction(
                  key: const Key('mixed-filament-add-btn'),
                  asset: 'add_filament',
                  tooltip: 'Add Mixed Filament',
                  onPressed: c.busy || c.filamentNames.length >= 16
                      ? null
                      : () => showAddMixedFilamentDialog(context, c),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
            child: Column(
              children: [
                for (var i = 0; i < mixed.length; i += 2) ...[
                  if (i > 0) const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: _filamentGridCell(
                          mixed[i],
                          isMixed: true,
                          mixedNumber: i + 1,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: i + 1 < mixed.length
                            ? _filamentGridCell(
                                mixed[i + 1],
                                isMixed: true,
                                mixedNumber: i + 2,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _filamentGridCell(
    int slot, {
    bool isMixed = false,
    int mixedNumber = 1,
  }) {
    final color = c.filamentColors[slot];
    final label = c.filamentNames[slot];
    final badgeText = isMixed ? 'M$mixedNumber' : '${slot + 1}';
    final tooltipText = isMixed
        ? context.tr('Mixed Filament {0} ({1})', [mixedNumber, label])
        : c.isMultiExtruder
        ? context.tr('Filament {0} · {1} · {2}', [
            slot + 1,
            context.tr(c.toolheadLabelForSlot(slot)),
            label,
          ])
        : context.tr('Filament {0} · {1}', [slot + 1, label]);

    void openEditor() => showFilamentSlotDialog(
      context,
      c,
      slot,
      onChoosePreset: () => _selectPreset(c.filaments, true, slot: slot),
      onSavePreset: () => _savePreset(true, slot),
      onOpenSettings: (context) =>
          _openDomainSettings(context, filamentSlot: slot),
    );

    return Row(
      children: [
        Tooltip(
          message: context.tr('{0} (tap to change color)', [tooltipText]),
          child: InkWell(
            key: Key('filament-color-$slot'),
            borderRadius: BorderRadius.circular(2),
            onTap: c.busy ? null : openEditor,
            child: Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
                border: Border.all(color: Colors.white24),
              ),
              child: Text(
                badgeText,
                style: TextStyle(
                  fontSize: isMixed ? 9 : 11,
                  fontWeight: FontWeight.w700,
                  color: FilamentPalette.contrastText(color),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Tooltip(
            message: tooltipText,
            child: Material(
              color: studioField,
              borderRadius: BorderRadius.circular(2),
              child: InkWell(
                key: Key('filament-preset-$slot'),
                borderRadius: BorderRadius.circular(2),
                onTap: c.busy
                    ? null
                    : () => isMixed
                          ? openEditor()
                          : (c.filaments.isEmpty
                                ? openEditor()
                                : _selectPreset(c.filaments, true, slot: slot)),
                child: Container(
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    border: Border.all(color: studioOutline),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.keyboard_arrow_down,
                        size: 13,
                        color: studioMutedText,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: studioText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 2),
        SizedBox(
          width: 22,
          height: 24,
          child: IconButton(
            key: Key('filament-edit-$slot'),
            tooltip: context.tr('Edit filament {0}', [slot + 1]),
            padding: EdgeInsets.zero,
            onPressed: c.busy ? null : openEditor,
            icon: studioIcon('filament', 'edit', size: 14),
          ),
        ),
      ],
    );
  }

  Future<void> _openPrinterSetup() async {
    if (!mounted) return;
    final result = await showPrinterSetupWizard(
      context,
      catalog: c.availablePrinters,
      initialPresetIds: c.configuredPrinterIds,
      initialActivePresetId: c.printer.id,
      firstRun: false,
    );
    if (result != null) {
      await c.applyPrinterSetup(
        result.selectedPresetIds,
        activePresetId: result.activePresetId,
      );
    }
  }

  Future<void> _openPrinterPicker() async {
    var openSetup = false;
    var openImport = false;
    final selected = await showPrinterPicker(
      context,
      c.printer,
      catalog: c.availablePrinters,
      configured: c.configuredPrinters,
      onConfigurePrinters: () => openSetup = true,
      onImportPrinterPreset: () => openImport = true,
    );
    if (!mounted) return;
    if (openSetup) {
      await _openPrinterSetup();
    } else if (openImport) {
      await importOrcaPrinterPreset(context, c);
    } else if (selected != null) {
      await c.changePrinter(selected);
    }
  }

  Future<void> _removeImportedPrinter(BuildContext settingsContext) async {
    final printer = c.printer;
    final hasRememberedPrinter =
        c.rememberedBambuLanConnection(printer.id) != null;
    final hasConnection =
        hasRememberedPrinter || c.activePrinterConnection != null;
    final confirmed = await showDialog<bool>(
      context: settingsContext,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Remove imported printer')),
        scrollable: true,
        content: Text(
          hasRememberedPrinter
              ? context.tr(
                  'Forget the remembered printer in Device before deleting its preset.',
                )
              : hasConnection
              ? context.tr(
                  'Remove the Wi-Fi connection for this printer before deleting its preset.',
                )
              : context.tr('Remove the imported preset “{0}”?', [
                  printer.presetName,
                ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr(hasConnection ? 'Close' : 'Cancel')),
          ),
          if (!hasConnection)
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('Remove imported printer')),
            ),
        ],
      ),
    );
    if (!mounted || confirmed != true || c.printer.id != printer.id) return;
    try {
      await c.removeImportedPrinter();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('Could not remove the imported printer.')),
        ),
      );
    }
  }

  Future<void> _openPrinterConnection() async {
    if (!mounted) return;
    final result = await showPrinterConnectionDialog(
      context,
      printer: c.printer,
      initial: c.activePrinterConnection,
    );
    if (result == null) return;
    if (result.cleared) {
      await c.clearPrinterConnection();
    } else if (result.config != null) {
      await c.savePrinterConnection(result.config!);
    }
  }

  static const _processFields = {
    'Quality': [
      'layer_height',
      'initial_layer_print_height',
      'line_width',
      'seam_position',
      'wall_generator',
      'ironing_type',
    ],
    'Strength': [
      'wall_loops',
      'top_shell_layers',
      'bottom_shell_layers',
      'sparse_infill_density',
      'sparse_infill_pattern',
    ],
    'Speed': [
      'initial_layer_speed',
      'outer_wall_speed',
      'inner_wall_speed',
      'sparse_infill_speed',
      'travel_speed',
    ],
    'Supports': [
      'enable_support',
      'support_type',
      'support_style',
      'support_on_build_plate_only',
      'support_threshold_angle',
      'support_top_z_distance',
    ],
    'Other': [
      'skirt_loops',
      'brim_type',
      'brim_width',
      'enable_prime_tower',
      'print_sequence',
    ],
  };

  static const _commonFields = {
    ..._processFields,
    'Filament': [
      'nozzle_temperature',
      'nozzle_temperature_initial_layer',
      'filament_flow_ratio',
      'filament_max_volumetric_speed',
      'fan_min_speed',
      'fan_max_speed',
    ],
    'Printer': [
      'curr_bed_type',
      'nozzle_diameter',
      'printable_height',
      'min_layer_height',
      'max_layer_height',
    ],
  };

  static const _internalFields = {
    'extruder',
    'filament_dev_value_count',
    'filament_extruder_variant',
    'filament_ids',
    'filament_map',
    'filament_map_2',
    'filament_map_mode',
    'filament_self_index',
    'filament_volume_map',
    'physical_extruder_map',
    'print_extruder_variant',
    'printer_model',
    'printer_variant',
  };

  bool _isManualSetting(Map<String, dynamic> field) {
    final key = field['key'] as String;
    return !_internalFields.contains(key) && !key.endsWith('_settings_id');
  }

  static final _commonCategories = {
    for (final entry in _commonFields.entries)
      for (final key in entry.value) key: entry.key,
  };
  static final _commonRanks = Map<String, int>.fromIterables(
    _commonCategories.keys,
    Iterable<int>.generate(_commonCategories.length),
  );

  String _category(Map<String, dynamic> f) {
    final k = f['key'] as String;
    if (k == 'curr_bed_type' || f['printerOption'] == true) return 'Printer';
    if (c.filamentKeys.contains(k)) return 'Filament';
    final commonCategory = _commonCategories[k];
    if (commonCategory != null) return commonCategory;
    if (!c.processKeys.contains(k)) {
      if (k.startsWith('filament_') ||
          k.startsWith('fan_') ||
          k.contains('temperature') ||
          k.endsWith('_temp') ||
          k.contains('_plate_temp')) {
        return 'Filament';
      }
      if (k.contains('gcode') ||
          k.startsWith('printer') ||
          k.startsWith('machine') ||
          k.contains('printable') ||
          k.contains('bed_type') ||
          k == 'nozzle_diameter') {
        return 'Printer';
      }
    }
    final cat = (f['category'] as String).toLowerCase();
    if (k.startsWith('support') ||
        k == 'enable_support' ||
        cat.contains('support')) {
      return 'Supports';
    }
    if (k.contains('speed') || k.contains('accel') || cat.contains('speed')) {
      return 'Speed';
    }
    if (k.contains('infill') ||
        k.contains('wall_loops') ||
        k.contains('shell') ||
        cat.contains('strength')) {
      return 'Strength';
    }
    if (k.contains('layer') ||
        k.contains('seam') ||
        k.contains('line_width') ||
        cat.contains('quality') ||
        k.contains('precision')) {
      return 'Quality';
    }
    return 'Other';
  }

  String _fieldLabel(Map<String, dynamic> field, [String language = 'en']) =>
      translateSettingText(
        language,
        field['key'] as String,
        SettingTextRole.label,
        _fieldLabels[field['key']] ?? field['label'] as String,
      );

  String _fieldHelp(Map<String, dynamic> field, [String language = 'en']) =>
      translateSettingText(
        language,
        field['key'] as String,
        SettingTextRole.help,
        field['tooltip'] as String,
      );

  bool _matchesSearch(
    BuildContext context,
    Map<String, dynamic> field,
    String query,
  ) {
    if (query.isEmpty) return true;
    final language = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    return ('${_fieldLabel(field)} ${field['key']} ${_fieldHelp(field)} '
            '${_fieldLabel(field, language)} ${_fieldHelp(field, language)}')
        .toLowerCase()
        .contains(query);
  }

  List<Map<String, dynamic>> _visibleFields(
    Iterable<Map<String, dynamic>> matching,
    bool expertMode,
  ) {
    final fields = matching
        .where((f) => expertMode || _commonCategories.containsKey(f['key']))
        .toList();
    int rank(Map<String, dynamic> f) =>
        _commonRanks[f['key']] ?? _commonRanks.length;
    fields.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r == 0 ? _fieldLabel(a).compareTo(_fieldLabel(b)) : r;
    });
    return fields;
  }

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: _expertMode, builder: _buildPanel);

  Widget _buildPanel(BuildContext context, Widget? child) {
    final query = _search.text.trim().toLowerCase();
    final isSearching = query.isNotEmpty;
    final expertMode = _expertMode.enabled;
    final toolheads = c.isFixedMultiExtruder
        ? context.tr('Toolheads: {0}', [c.printer.extruders])
        : c.isMultiExtruder
        ? context.tr('Nozzles: {0} + AMS', [c.printer.extruders])
        : context.tr(
            c.supportsMultiColor ? 'AMS / Multi-color' : 'Single color',
          );

    final matching = c.fields.where(_isManualSetting).where((f) {
      final fieldCategory = _category(f);
      return _processFields.containsKey(fieldCategory) &&
          (isSearching
              ? _matchesSearch(context, f, query)
              : fieldCategory == category);
    });
    final filtered = _visibleFields(matching, expertMode);
    return ColoredBox(
      color: studioPanel,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                _heading('Printer', Icons.print_outlined, topMargin: 0),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _comboBox(
                          onTap: c.busy ? null : _openPrinterPicker,
                          child: Row(
                            children: [
                              const Icon(
                                Icons.keyboard_arrow_down,
                                size: 16,
                                color: studioMutedText,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  c.printer.presetName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: studioText,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: studioField,
                          border: Border.all(color: studioOutline),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: IconButton(
                          key: const Key('printer-edit'),
                          tooltip: context.tr('Printer settings'),
                          padding: EdgeInsets.zero,
                          onPressed: c.busy
                              ? null
                              : () => _openDomainSettings(context),
                          icon: const Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: studioText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c.activePrinterConnection != null
                              ? studioSelection
                              : studioField,
                          border: Border.all(
                            color: c.activePrinterConnection != null
                                ? studioAccent
                                : studioOutline,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: IconButton(
                          key: const Key('sidebar-printer-wifi'),
                          tooltip: context.tr('Printer Wi-Fi connection'),
                          padding: EdgeInsets.zero,
                          onPressed: c.busy ? null : _openPrinterConnection,
                          icon: Icon(
                            Icons.wifi,
                            size: 18,
                            color: c.activePrinterConnection != null
                                ? studioAccent
                                : studioText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${c.printer.bed.toInt()} × ${c.printer.depth.toInt()} × ${c.printer.height.toInt()} mm · ${context.tr(c.nozzleSummaryLabel)} · '
                          '$toolheads',
                          style: TextStyle(
                            fontSize: 11,
                            color: c.hasMixedNozzleSizes
                                ? const Color(0xffffb74d)
                                : studioMutedText,
                          ),
                        ),
                      ),
                      if (c.isMultiExtruder)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: InkWell(
                            key: const Key('sidebar-mixed-nozzles'),
                            onTap: c.busy
                                ? null
                                : () => showMixedNozzlesDialog(context, c),
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: c.hasMixedNozzleSizes
                                    ? const Color(0xff4a2511)
                                    : studioField,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: c.hasMixedNozzleSizes
                                      ? const Color(0xffff9800)
                                      : studioOutline,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (c.hasMixedNozzleSizes) ...[
                                    const Icon(
                                      Icons.warning_amber_rounded,
                                      size: 12,
                                      color: Color(0xffffb74d),
                                    ),
                                    const SizedBox(width: 3),
                                  ],
                                  Text(
                                    context.tr('Nozzles'),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: c.hasMixedNozzleSizes
                                          ? const Color(0xffffcc80)
                                          : studioText,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (c.hasMixedNozzleSizes)
                  Container(
                    key: const Key('mixed-nozzles-sidebar-warning'),
                    margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
                    padding: const EdgeInsets.fromLTRB(9, 7, 8, 7),
                    decoration: BoxDecoration(
                      color: const Color(0xff4a2511),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xffff9800)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              size: 15,
                              color: Color(0xffffb74d),
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                context.tr(
                                  'EXPERIMENTAL: Mixed nozzles active',
                                ),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xffffcc80),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${c.perToolheadNozzleSummary}\n'
                          '${context.tr('Shared layer height ≤ {0} mm · Prime Tower experimental. Verify Preview & offsets before printing.', [MixedNozzleHelper.recommendedMaxLayerHeight(c.minNozzleDiameter).toStringAsFixed(2)])}',
                          style: const TextStyle(
                            fontSize: 10.5,
                            height: 1.3,
                            color: Color(0xffffe0b2),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 0,
                                ),
                                minimumSize: const Size(0, 22),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: const Color(0xffffcc80),
                              ),
                              onPressed: c.busy
                                  ? null
                                  : () => showMixedNozzlesDialog(context, c),
                              child: Text(
                                context.tr('Edit'),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            const SizedBox(width: 4),
                            TextButton(
                              key: const Key('mixed-nozzles-sidebar-reset'),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 0,
                                ),
                                minimumSize: const Size(0, 22),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: Colors.white70,
                              ),
                              onPressed: c.busy
                                  ? null
                                  : c.resetUniformNozzleDiameters,
                              child: Text(
                                context.tr('Reset'),
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                _filamentSection(),
                _heading(
                  'Process',
                  Icons.layers_outlined,
                  trailing: _scopeSegmentedToggle(),
                ),
                if (objectMode && c.selection != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                    child: Text(
                      c.selection!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: studioAccent,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                _advancedToggle(context, const Key('expert-mode-switch')),
                _preset(
                  c.processName.isEmpty
                      ? context.tr('Select process')
                      : c.processName,
                  c.processes,
                  false,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 0),
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      controller: _search,
                      style: const TextStyle(fontSize: 12, color: studioText),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(
                          Icons.search,
                          size: 16,
                          color: studioMutedText,
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        suffixIcon: _search.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: context.tr('Clear search'),
                                iconSize: 16,
                                onPressed: () => setState(_search.clear),
                                icon: const Icon(Icons.close),
                              ),
                        suffixIconConstraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 34,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 0,
                        ),
                        hintText: context.tr('Search settings'),
                        hintStyle: const TextStyle(
                          fontSize: 12,
                          color: studioMutedText,
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ),
                Container(
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Color(0xff44444c)),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceEvenly,
                    children: [
                      for (final t in _processFields.keys)
                        InkWell(
                          key: ValueKey('settings-category-$t'),
                          onTap: () => setState(() {
                            category = t;
                            _search.clear();
                          }),
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 48),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4.5,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              border: Border(
                                bottom: BorderSide(
                                  color: t == category
                                      ? studioAccent
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Text(
                              context.tr(t),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: t == category
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: t == category
                                    ? Colors.white
                                    : studioMutedText,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (filtered.isEmpty)
                  _emptySettings(
                    context,
                    searching: isSearching,
                    hasHiddenMatches: matching.isNotEmpty,
                  ),
                for (final field in filtered)
                  _field(
                    context,
                    field,
                    perObject: objectMode && c.selection != null,
                  ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: const BoxDecoration(
              color: studioChrome,
              border: Border(top: BorderSide(color: studioDivider)),
            ),
            child: Row(
              children: [
                const Icon(Icons.tune, size: 14, color: studioMutedText),
                const SizedBox(width: 6),
                Text(
                  context.tr('{0} engine settings', [c.fields.length]),
                  style: const TextStyle(fontSize: 10, color: studioMutedText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _advancedToggle(BuildContext context, Key key) => Material(
    type: MaterialType.transparency,
    child: SwitchTheme(
      data: SwitchTheme.of(context).copyWith(padding: EdgeInsets.zero),
      child: SwitchListTile(
        key: key,
        value: _expertMode.enabled,
        dense: true,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: _processInset),
        activeThumbColor: Colors.white,
        activeTrackColor: studioAccent,
        inactiveThumbColor: studioText,
        inactiveTrackColor: studioField,
        onChanged: _expertMode.setEnabled,
        title: Text(
          context.tr('Advanced settings'),
          style: const TextStyle(fontSize: 12, color: studioMutedText),
        ),
      ),
    ),
  );

  Widget _emptySettings(
    BuildContext context, {
    required bool searching,
    required bool hasHiddenMatches,
  }) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.tr(
            c.fields.isEmpty
                ? 'Loading presets …'
                : searching
                ? 'No matching settings.'
                : 'No settings in this category.',
          ),
        ),
        if (hasHiddenMatches)
          Text(
            context.tr(
              searching
                  ? 'Turn on Advanced settings to search all settings.'
                  : 'Turn on Advanced settings to see more settings.',
            ),
            style: const TextStyle(fontSize: 12, color: studioMutedText),
          ),
      ],
    ),
  );

  Future<void> _openDomainSettings(
    BuildContext context, {
    int? filamentSlot,
  }) async {
    final isFilament = filamentSlot != null;
    final domain = isFilament ? 'Filament' : 'Printer';
    final listenable = Listenable.merge([c, _expertMode]);
    var query = '';
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => ListenableBuilder(
          listenable: listenable,
          builder: (context, _) {
            final matching = c.fields
                .where(_isManualSetting)
                .where(
                  (f) =>
                      _category(f) == domain &&
                      _matchesSearch(context, f, query),
                );
            final fields = _visibleFields(matching, _expertMode.enabled);
            return AlertDialog(
              title: Text(
                context.tr(
                  isFilament ? 'Filament settings' : 'Printer settings',
                ),
              ),
              content: SizedBox(
                width: 520,
                height: 440,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (filamentSlot != null &&
                        filamentSlot < c.filamentNames.length)
                      Text(
                        '${filamentSlot + 1} · ${c.filamentNames[filamentSlot]}',
                      )
                    else if (!isFilament)
                      Text(c.printer.presetName),
                    const SizedBox(height: 8),
                    TextField(
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: context.tr('Search settings'),
                      ),
                      onChanged: (value) =>
                          setState(() => query = value.trim().toLowerCase()),
                    ),
                    _advancedToggle(
                      context,
                      Key('${domain.toLowerCase()}-settings-advanced'),
                    ),
                    Expanded(
                      child: fields.isEmpty
                          ? SingleChildScrollView(
                              child: _emptySettings(
                                context,
                                searching: query.isNotEmpty,
                                hasHiddenMatches: matching.isNotEmpty,
                              ),
                            )
                          : LayoutBuilder(
                              builder: (context, constraints) {
                                final valueWidth =
                                    !isFilament && constraints.maxWidth >= 320
                                    ? 168.0
                                    : _defaultValueWidth;
                                return ListView.builder(
                                  itemCount: fields.length,
                                  itemBuilder: (context, index) => _field(
                                    context,
                                    fields[index],
                                    filamentSlot: filamentSlot,
                                    valueWidth: valueWidth,
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                if (!isFilament) ...[
                  TextButton(
                    onPressed: c.busy
                        ? null
                        : () {
                            Navigator.pop(context);
                            importOrcaPrinterPreset(this.context, c);
                          },
                    child: Text(
                      context.tr('Import OrcaSlicer printer preset …'),
                    ),
                  ),
                  if (c.printerIsImported)
                    TextButton(
                      onPressed: c.busy
                          ? null
                          : () => _removeImportedPrinter(context),
                      child: Text(context.tr('Remove imported printer')),
                    ),
                ],
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.tr('Close')),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _scopeSegmentedToggle() {
    Widget seg(String label, bool active, VoidCallback? onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(11),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: active ? studioAccentSurface : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          context.tr(label),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: onTap == null
                ? Colors.white24
                : (active ? Colors.white : studioMutedText),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: studioField,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: studioOutline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg('Global', !objectMode, () => setState(() => objectMode = false)),
          seg(
            'Objects',
            objectMode,
            c.selection == null
                ? null
                : () => setState(() => objectMode = true),
          ),
        ],
      ),
    );
  }

  Widget _comboBox({
    Key? key,
    required VoidCallback? onTap,
    required Widget child,
  }) => Material(
    key: key,
    color: studioField,
    borderRadius: BorderRadius.circular(4),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          border: Border.all(color: studioOutline),
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.centerLeft,
        child: child,
      ),
    ),
  );

  Widget _heading(
    String label,
    IconData icon, {
    Widget? trailing,
    double topMargin = 6,
  }) => Container(
    margin: EdgeInsets.only(top: topMargin),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: const BoxDecoration(
      color: studioRaised,
      border: Border.symmetric(horizontal: BorderSide(color: studioDivider)),
    ),
    child: Row(
      children: [
        Icon(icon, size: 15, color: studioAccent),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            context.tr(label),
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 12,
              color: studioText,
            ),
          ),
        ),
        ?trailing,
      ],
    ),
  );

  Widget _preset(
    String label,
    List<Map<String, dynamic>> entries,
    bool filament, {
    int slot = 0,
  }) {
    final badgeColor = filament && slot < c.filamentColors.length
        ? c.filamentColors[slot]
        : studioAccent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(_processInset, 6, _processInset, 4),
      child: Row(
        children: [
          if (filament) ...[
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: badgeColor,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                '${slot + 1}',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: _comboBox(
              key: filament ? null : const Key('process-preset'),
              onTap: c.busy || entries.isEmpty
                  ? null
                  : () => _selectPreset(entries, filament, slot: slot),
              child: Row(
                children: [
                  const Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: studioMutedText,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, color: studioText),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
          SizedBox(
            width: 30,
            height: 30,
            child: IconButton(
              tooltip: context.tr(
                filament ? 'Save filament preset' : 'Save process preset',
              ),
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.save_outlined,
                size: 16,
                color: studioMutedText,
              ),
              onPressed: c.busy ? null : () => _savePreset(filament, slot),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _savePreset(bool filament, int slot) async {
    final controller = TextEditingController(
      text: context.tr('{0} · Custom preset', [
        filament ? c.filamentNames[slot] : c.processName,
      ]),
    );
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          ctx.tr(filament ? 'Save filament preset' : 'Save process preset'),
        ),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 80,
            decoration: InputDecoration(
              labelText: ctx.tr('Name'),
              helperText: ctx.tr(
                'Using the same name replaces the custom preset for this printer.',
              ),
              helperMaxLines: 3,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('Save')),
          ),
        ],
      ),
    );
    final name = controller.text;
    // Let the closing route release its focused field before disposing it.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
    if (apply == true && mounted) {
      await c.saveUserPreset(name, filament: filament, slot: slot);
    }
  }

  Future<void> _selectPreset(
    List<Map<String, dynamic>> entries,
    bool filament, {
    int slot = 0,
  }) async {
    String search = '';
    final selected = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(ctx.tr(filament ? 'Filament preset' : 'Process preset')),
          content: SizedBox(
            width: 580,
            height: 470,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: ctx.tr('Search presets'),
                  ),
                  onChanged: (v) => set(() => search = v),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: ListView(
                    children: entries
                        .where(
                          (e) => (e['name'] as String).toLowerCase().contains(
                            search.toLowerCase(),
                          ),
                        )
                        .map(
                          (e) => ListTile(
                            title: Text(e['name'] as String),
                            subtitle: e['user'] == true
                                ? Text(
                                    ctx.tr(
                                      defaultTargetPlatform ==
                                              TargetPlatform.android
                                          ? 'Custom preset · On this tablet'
                                          : 'Custom preset · On this iPad',
                                    ),
                                  )
                                : null,
                            trailing: e['user'] == true
                                ? IconButton(
                                    tooltip: ctx.tr('Delete custom preset'),
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      final remove = await showDialog<bool>(
                                        context: ctx,
                                        builder: (dialog) => AlertDialog(
                                          title: Text(
                                            dialog.tr('Delete user preset?'),
                                          ),
                                          content: Text(e['name'] as String),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog),
                                              child: Text(dialog.tr('Cancel')),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog, true),
                                              child: Text(dialog.tr('Delete')),
                                            ),
                                          ],
                                        ),
                                      );
                                      if (remove != true) return;
                                      await c.deleteUserPreset(
                                        e['id'] as String,
                                      );
                                      if (ctx.mounted &&
                                          !c.userPresets.any(
                                            (p) => p['id'] == e['id'],
                                          )) {
                                        set(() => entries.remove(e));
                                      }
                                    },
                                  )
                                : null,
                            onTap: () => Navigator.pop(ctx, e),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.tr('Close')),
            ),
          ],
        ),
      ),
    );
    if (selected != null) {
      if (filament) {
        await c.setFilament(selected, slot);
      } else {
        await c.choosePreset(selected, false);
      }
    }
  }

  String _enumLabel(
    BuildContext context,
    Map<String, dynamic> field,
    String value,
  ) {
    final index = (field['enumValues'] as List?)?.indexOf(value) ?? -1;
    if (index < 0) return value;
    final labels = field['enumLabels'] as List?;
    final label = labels != null && index < labels.length
        ? labels[index] as String
        : '';
    return context.tr(label.isEmpty ? value : label);
  }

  Widget _field(
    BuildContext context,
    Map<String, dynamic> f, {
    bool perObject = false,
    int? filamentSlot,
    double valueWidth = _defaultValueWidth,
  }) {
    final language = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final key = f['key'] as String;
    final fieldType = f['type'] as int;
    final isVector = (fieldType & 0x4000) != 0 || c.baseProfile[key] is List;
    final slot = isVector ? filamentSlot : null;
    final shared =
        filamentSlot != null && slot == null && c.filamentNames.length > 1;
    final type = filamentSlot == null ? fieldType : fieldType & ~0x4000;
    final value = c.setting(key, perObject: perObject, filamentSlot: slot);
    final unit = context.tr((f['unit'] as String?) ?? '');
    final modified = c.isSettingModified(
      key,
      perObject: perObject,
      filamentSlot: slot,
    );
    final disabled = c.busy || f['readonly'] == true;
    void setValue(String value) =>
        c.setSetting(key, value, perObject: perObject, filamentSlot: slot);

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xff38383f))),
      ),
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: _fieldHelp(f, language),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fieldLabel(f, language),
                    style: TextStyle(
                      fontSize: 12,
                      color: modified ? studioChanged : const Color(0xffd6d6da),
                    ),
                  ),
                  if (shared)
                    Text(
                      context.tr('Shared by all filaments'),
                      style: const TextStyle(
                        fontSize: 10,
                        color: studioMutedText,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (type == 8)
            SizedBox(
              width: valueWidth,
              height: 28,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Checkbox(
                  value: value == '1',
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: disabled
                      ? null
                      : (v) => setValue(v == true ? '1' : '0'),
                ),
              ),
            )
          else
            SizedBox(
              width: valueWidth,
              child: Material(
                color: disabled ? studioPanel : studioField,
                borderRadius: BorderRadius.circular(3),
                child: InkWell(
                  borderRadius: BorderRadius.circular(3),
                  onTap: disabled
                      ? null
                      : () async {
                          final result = await _edit(
                            context,
                            f,
                            value,
                            type,
                            singleFilamentValue: slot != null,
                          );
                          if (result != null && context.mounted) {
                            setValue(result);
                          }
                        },
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: modified ? studioChanged : studioOutline,
                      ),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Row(
                      children: [
                        if (type == 9) ...[
                          const Icon(
                            Icons.keyboard_arrow_down,
                            size: 13,
                            color: studioMutedText,
                          ),
                          const SizedBox(width: 3),
                        ],
                        Expanded(
                          child: Text(
                            type == 9
                                ? _enumLabel(context, f, value)
                                : value.replaceAll('\n', ' ↵ '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: disabled ? studioMutedText : studioText,
                            ),
                          ),
                        ),
                        if (unit.isNotEmpty && type != 9) ...[
                          const SizedBox(width: 4),
                          Text(
                            unit,
                            style: const TextStyle(
                              fontSize: 10,
                              color: studioMutedText,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          SizedBox(
            width: 24,
            child: modified
                ? IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: context.tr('Reset to preset value'),
                    onPressed: disabled
                        ? null
                        : () => c.resetSetting(
                            key,
                            perObject: perObject,
                            filamentSlot: slot,
                          ),
                    icon: const Icon(
                      Icons.undo,
                      size: 14,
                      color: studioChanged,
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Future<String?> _edit(
    BuildContext context,
    Map<String, dynamic> f,
    String value,
    int type, {
    required bool singleFilamentValue,
  }) {
    final language = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    var draft = value;
    String? validation;
    final choices = (f['enumValues'] as List).cast<String>();
    final printerVector = (type & 0x4000) != 0 && _category(f) == 'Printer';
    final numericType = printerVector ? type & ~0x4000 : type;
    final isNumeric = const {1, 2, 4, 5}.contains(numericType);
    final schemaValue = c.values[f['key']] ?? f['value'] as String?;
    final presetParts = (schemaValue?.isNotEmpty == true ? schemaValue! : value)
        .split(',');
    final allowsNil =
        (printerVector || singleFilamentValue) &&
        (f['nullable'] == true ||
            value.split(',').any((part) => part.trim() == 'nil') ||
            presetParts.any((part) => part.trim() == 'nil'));

    bool validNumber(String part) {
      var literal = part.trim();
      if (allowsNil && literal == 'nil') return true;
      final allowsPercent = numericType == 4 || numericType == 5;
      if (allowsPercent && literal.endsWith('%')) {
        literal = literal.substring(0, literal.length - 1).trimRight();
      }
      final num? number = numericType == 2
          ? int.tryParse(literal, radix: 10)
          : double.tryParse(literal);
      final min = f['min'] as num?;
      final max = f['max'] as num?;
      return number != null &&
          number.isFinite &&
          (numericType != 2 ||
              (number >= -0x80000000 && number <= 0x7fffffff)) &&
          (min == null || number >= min) &&
          (max == null || number <= max);
    }

    return showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(_fieldLabel(f, language)),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _fieldHelp(f, language),
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 18),
                  if (type == 9 && choices.contains(draft))
                    DropdownButtonFormField<String>(
                      initialValue: draft,
                      isExpanded: true,
                      items: choices
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(
                                _enumLabel(ctx, f, v),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => draft = v!,
                    )
                  else
                    TextFormField(
                      initialValue: value,
                      onChanged: (v) => draft = v,
                      autofocus: true,
                      minLines: f['multiline'] == true ? 5 : 1,
                      maxLines: f['multiline'] == true ? 12 : 1,
                      decoration: InputDecoration(
                        labelText: ctx.tr(f['unit'] as String),
                        errorText: validation == null
                            ? null
                            : ctx.tr(validation!),
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    f['key'] as String,
                    style: const TextStyle(fontSize: 10, color: Colors.white38),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                if (singleFilamentValue && type != 3 && draft.contains(',')) {
                  set(() => validation = 'Value is outside the valid range');
                  return;
                }
                if (isNumeric) {
                  final parts = printerVector ? draft.split(',') : [draft];
                  if ((printerVector && parts.length != presetParts.length) ||
                      !parts.every(validNumber)) {
                    set(() => validation = 'Value is outside the valid range');
                    return;
                  }
                }
                Navigator.pop(ctx, draft);
              },
              child: Text(ctx.tr('Apply')),
            ),
          ],
        ),
      ),
    );
  }
}
