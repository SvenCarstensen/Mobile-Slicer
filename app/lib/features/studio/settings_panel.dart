import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'multicolor_dialogs.dart';
import 'printer_connection_dialog.dart';
import 'printer_picker.dart';
import 'printer_setup_wizard.dart';
import 'studio_controller.dart';
import '../../domain/multicolor.dart';
import '../../domain/printer_models.dart';

const orcaAccent = Color(0xff009688),
    orcaAccentDark = Color(0xff00675b),
    orcaTitleBar = Color(0xff242428),
    orcaTabBar = Color(0xff2d2d30),
    panelColor = Color(0xff2d2d31),
    orcaSectionBg = Color(0xff36363c),
    orcaInputBg = Color(0xff242428),
    orcaInputBorder = Color(0xff4a4a51),
    orcaActiveFill = Color(0xff223c3c),
    orcaModifiedColor = Color(0xffff8a3d),
    lineColor = Color(0xff4c4c55);

class SettingsPanel extends StatefulWidget {
  final StudioController controller;
  const SettingsPanel({super.key, required this.controller});
  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  String category = 'Quality', query = '';
  bool advanced = true, objectMode = false;
  StudioController get c => widget.controller;

  Future<void> _syncDeviceFilaments() async {
    if (!mounted) return;
    if (c.printer.isBambu) {
      if (c.network.connected && c.network.trays.isNotEmpty) {
        final count = await c.syncFilamentsFromAms();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Synchronized $count filaments from AMS.')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Connect your Bambu Lab printer in the Device tab to sync AMS trays.',
            ),
            action: SnackBarAction(
              label: 'Device',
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
        title: Text('${c.printer.label} · Toolheads'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.isFixedMultiExtruder
                    ? 'This Orca profile provides ${c.printer.extruders} fixed physical toolheads (T0–T${c.printer.extruders - 1}).'
                    : 'Multi-material slots mapped across ${c.printer.extruders} extruder(s).',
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
                          color: orcaAccent,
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
              label: const Text('Nozzle sizes (Exp.)'),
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
              child: const Text('Reset 1:1 mapping'),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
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
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Opacity(
        opacity: onPressed == null ? 0.35 : 1.0,
        child: SvgPicture.asset(
          'assets/icons/filament/$asset.svg',
          width: 16,
          height: 16,
        ),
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
            color: orcaSectionBg,
            border: Border.symmetric(
              horizontal: BorderSide(color: Color(0xff232327)),
            ),
          ),
          child: Row(
            children: [
              SvgPicture.asset(
                'assets/icons/filament/filament.svg',
                width: 16,
                height: 16,
              ),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  'Filament',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xffefeff0),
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
                _svgHeaderAction(
                  key: const Key('filament-sync-btn'),
                  asset: 'ams_fila_sync',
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
                    border: Border.all(color: orcaInputBorder),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SvgPicture.asset(
                        'assets/icons/filament/add_filament.svg',
                        width: 15,
                        height: 15,
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'Add Mixed Filament',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xffd8d8dc),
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
                const Expanded(
                  child: Text(
                    'Mixed Filament',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xffb2b3b5),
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
        ? 'Mixed Filament $mixedNumber ($label)'
        : c.isMultiExtruder
        ? 'Filament ${slot + 1} · ${c.toolheadLabelForSlot(slot)} · $label'
        : 'Filament ${slot + 1} · $label';

    void openEditor() => showFilamentSlotDialog(
      context,
      c,
      slot,
      onChoosePreset: () => _selectPreset(c.filaments, true, slot: slot),
      onSavePreset: () => _savePreset(true, slot),
    );

    return Row(
      children: [
        Tooltip(
          message: '$tooltipText (tap to change color)',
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
              color: orcaInputBg,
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
                    border: Border.all(color: orcaInputBorder),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.keyboard_arrow_down,
                        size: 13,
                        color: Color(0xff9a9aa2),
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xffefeff0),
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
            tooltip: 'Edit filament ${slot + 1}',
            padding: EdgeInsets.zero,
            onPressed: c.busy ? null : openEditor,
            icon: SvgPicture.asset(
              'assets/icons/filament/edit.svg',
              width: 14,
              height: 14,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openPrinterSetup() async {
    if (!mounted) return;
    final result = await showPrinterSetupWizard(
      context,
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
  static const tabs = [
    'Quality',
    'Strength',
    'Speed',
    'Supports',
    'Other',
    'Filament',
    'Printer',
  ];
  String _category(Map<String, dynamic> f) {
    final k = f['key'] as String, cat = (f['category'] as String).toLowerCase();
    if (k.contains('gcode') ||
        k.startsWith('printer') ||
        k.startsWith('machine') ||
        k.contains('printable') ||
        k.contains('bed_type')) {
      return 'Printer';
    }
    if (k.startsWith('filament') ||
        k.contains('temperature') ||
        k.endsWith('_temp') ||
        k.startsWith('nozzle_temperature')) {
      return 'Filament';
    }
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

  @override
  Widget build(BuildContext context) {
    final filtered = c.fields
        .where(
          (f) =>
              f['key'] != 'extruder' &&
              (advanced || (f['mode'] as int) == 0) &&
              (query.isNotEmpty
                  ? '${f['label']} ${f['key']} ${f['tooltip']}'
                        .toLowerCase()
                        .contains(query.toLowerCase())
                  : _category(f) == category),
        )
        .toList();
    const order = [
      'layer_height',
      'initial_layer_print_height',
      'line_width',
      'outer_wall_line_width',
      'inner_wall_line_width',
      'seam_position',
      'wall_loops',
      'top_shell_layers',
      'bottom_shell_layers',
      'sparse_infill_density',
      'sparse_infill_pattern',
      'enable_support',
      'support_type',
      'support_style',
    ];
    int rank(Map<String, dynamic> f) {
      final i = order.indexOf(f['key'] as String);
      return i < 0 ? 1000 : i;
    }

    filtered.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r == 0
          ? (a['label'] as String).compareTo(b['label'] as String)
          : r;
    });
    return ColoredBox(
      color: panelColor,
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
                          onTap: c.busy
                              ? null
                              : () async {
                                  var openSetup = false;
                                  final selected = await showPrinterPicker(
                                    context,
                                    c.printer,
                                    configured: c.configuredPrinters,
                                    onConfigurePrinters: () => openSetup = true,
                                  );
                                  if (openSetup && context.mounted) {
                                    await _openPrinterSetup();
                                  } else if (selected != null) {
                                    await c.changePrinter(selected);
                                  }
                                },
                          child: Row(
                            children: [
                              const Icon(
                                Icons.keyboard_arrow_down,
                                size: 16,
                                color: Color(0xff9a9aa2),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  c.printer.presetName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xffefeff0),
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
                          color: c.activePrinterConnection != null
                              ? orcaActiveFill
                              : orcaInputBg,
                          border: Border.all(
                            color: c.activePrinterConnection != null
                                ? orcaAccent
                                : orcaInputBorder,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: IconButton(
                          key: const Key('sidebar-printer-wifi'),
                          tooltip: 'Printer Wi-Fi connection',
                          padding: EdgeInsets.zero,
                          onPressed: c.busy ? null : _openPrinterConnection,
                          icon: Icon(
                            Icons.wifi,
                            size: 18,
                            color: c.activePrinterConnection != null
                                ? orcaAccent
                                : const Color(0xffd0d0d5),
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
                          '${c.printer.bed.toInt()} × ${c.printer.depth.toInt()} × ${c.printer.height.toInt()} mm · ${c.nozzleSummaryLabel} · '
                          '${c.isFixedMultiExtruder ? 'Toolheads: ${c.printer.extruders}' : c.isMultiExtruder ? 'Nozzles: ${c.printer.extruders} + AMS' : c.supportsMultiColor ? 'AMS / Multi-color' : 'Single color'}',
                          style: TextStyle(
                            fontSize: 11,
                            color: c.hasMixedNozzleSizes
                                ? const Color(0xffffb74d)
                                : const Color(0xff9a9aa2),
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
                                    : orcaInputBg,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: c.hasMixedNozzleSizes
                                      ? const Color(0xffff9800)
                                      : orcaInputBorder,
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
                                    'Nozzles',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: c.hasMixedNozzleSizes
                                          ? const Color(0xffffcc80)
                                          : const Color(0xffd0d0d5),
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
                        const Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              size: 15,
                              color: Color(0xffffb74d),
                            ),
                            SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                'EXPERIMENTAL: Mixed nozzles active',
                                style: TextStyle(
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
                          'Shared layer height ≤ ${MixedNozzleHelper.recommendedMaxLayerHeight(c.minNozzleDiameter).toStringAsFixed(2)} mm · Prime Tower experimental. Verify Preview & offsets before printing.',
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
                              child: const Text(
                                'Edit',
                                style: TextStyle(fontSize: 11),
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
                              child: const Text(
                                'Reset',
                                style: TextStyle(fontSize: 11),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                  child: Row(
                    children: [
                      if (objectMode && c.selection != null)
                        Expanded(
                          child: Text(
                            c.selection!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: orcaAccent,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      const Text(
                        'Advanced',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xffb2b3b5),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 24,
                        child: FittedBox(
                          fit: BoxFit.contain,
                          child: Switch(
                            value: advanced,
                            activeThumbColor: Colors.white,
                            activeTrackColor: orcaAccent,
                            inactiveThumbColor: const Color(0xffd8d9d9),
                            inactiveTrackColor: const Color(0xff242428),
                            onChanged: (v) => setState(() => advanced = v),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                _preset(
                  c.processName.isEmpty ? 'Select process' : c.processName,
                  c.processes,
                  false,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
                  child: SizedBox(
                    height: 34,
                    child: TextField(
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xffefeff0),
                      ),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(
                          Icons.search,
                          size: 16,
                          color: Color(0xff9a9aa2),
                        ),
                        prefixIconConstraints: BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 0,
                        ),
                        hintText: 'Search settings',
                        hintStyle: TextStyle(
                          fontSize: 12,
                          color: Color(0xff818183),
                        ),
                      ),
                      onChanged: (v) => setState(() => query = v),
                    ),
                  ),
                ),
                Container(
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: Color(0xff44444c))),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: tabs
                          .map(
                            (t) => InkWell(
                              onTap: () => setState(() => category = t),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  border: Border(
                                    bottom: BorderSide(
                                      color: t == category
                                          ? orcaAccent
                                          : Colors.transparent,
                                      width: 2,
                                    ),
                                  ),
                                ),
                                child: Text(
                                  t,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: t == category
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                    color: t == category
                                        ? Colors.white
                                        : const Color(0xff9a9aa2),
                                  ),
                                ),
                              ),
                            ),
                          )
                          .toList(),
                    ),
                  ),
                ),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      c.fields.isEmpty
                          ? 'Loading presets …'
                          : 'No matching settings.',
                    ),
                  ),
                for (final field in filtered) _field(field),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: const BoxDecoration(
              color: orcaTitleBar,
              border: Border(top: BorderSide(color: Color(0xff3e3e45))),
            ),
            child: Row(
              children: [
                const Icon(Icons.tune, size: 14, color: Color(0xff8e8e93)),
                const SizedBox(width: 6),
                Text(
                  '${c.fields.length} engine settings',
                  style: const TextStyle(
                    fontSize: 10,
                    color: Color(0xff8e8e93),
                  ),
                ),
              ],
            ),
          ),
        ],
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
          color: active ? orcaAccentDark : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: onTap == null
                ? Colors.white24
                : (active ? Colors.white : const Color(0xff9a9aa2)),
          ),
        ),
      ),
    );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: orcaInputBg,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: orcaInputBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(
            'Global',
            !objectMode,
            () => setState(() => objectMode = false),
          ),
          seg(
            'Objects',
            objectMode,
            c.selection == null ? null : () => setState(() => objectMode = true),
          ),
        ],
      ),
    );
  }

  Widget _comboBox({required VoidCallback? onTap, required Widget child}) =>
      Material(
        color: orcaInputBg,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              border: Border.all(color: orcaInputBorder),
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
      color: orcaSectionBg,
      border: Border.symmetric(
        horizontal: BorderSide(color: Color(0xff42424a)),
      ),
    ),
    child: Row(
      children: [
        Icon(icon, size: 15, color: orcaAccent),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 12,
              color: Color(0xffefeff0),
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
        : orcaAccent;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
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
              onTap: c.busy || entries.isEmpty
                  ? null
                  : () => _selectPreset(entries, filament, slot: slot),
              child: Row(
                children: [
                  const Icon(
                    Icons.keyboard_arrow_down,
                    size: 16,
                    color: Color(0xff9a9aa2),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xffefeff0),
                      ),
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
              tooltip: filament
                  ? 'Save filament preset'
                  : 'Save process preset',
              padding: EdgeInsets.zero,
              icon: const Icon(
                Icons.save_outlined,
                size: 16,
                color: Color(0xffb2b3b5),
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
      text:
          '${filament ? c.filamentNames[slot] : c.processName} · Custom preset',
    );
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(filament ? 'Save filament preset' : 'Save process preset'),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 80,
            decoration: const InputDecoration(
              labelText: 'Name',
              helperText:
                  'Using the same name replaces the custom preset for this printer.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save'),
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
          title: Text(filament ? 'Filament preset' : 'Process preset'),
          content: SizedBox(
            width: 580,
            height: 470,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search presets',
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
                                    defaultTargetPlatform ==
                                            TargetPlatform.android
                                        ? 'Custom preset · On this tablet'
                                        : 'Custom preset · On this iPad',
                                  )
                                : null,
                            trailing: e['user'] == true
                                ? IconButton(
                                    tooltip: 'Delete custom preset',
                                    icon: const Icon(Icons.delete_outline),
                                    onPressed: () async {
                                      final remove = await showDialog<bool>(
                                        context: ctx,
                                        builder: (dialog) => AlertDialog(
                                          title: const Text(
                                            'Delete user preset?',
                                          ),
                                          content: Text(e['name'] as String),
                                          actions: [
                                            TextButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog),
                                              child: const Text('Cancel'),
                                            ),
                                            FilledButton(
                                              onPressed: () =>
                                                  Navigator.pop(dialog, true),
                                              child: const Text('Delete'),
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
              child: const Text('Close'),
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

  Widget _field(Map<String, dynamic> f) {
    final key = f['key'] as String,
        value = c.setting(key, perObject: objectMode),
        type = f['type'] as int,
        unit = (f['unit'] as String?) ?? '';
    final modified = objectMode
        ? c.selection?.overrides.containsKey(key) ?? false
        : c.overrides.containsKey(key);
    final disabled = c.busy || f['readonly'] == true;
    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xff38383f))),
      ),
      padding: const EdgeInsets.fromLTRB(10, 4, 6, 4),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: f['tooltip'] as String,
              child: Text(
                f['label'] as String,
                style: TextStyle(
                  fontSize: 12,
                  color: modified
                      ? orcaModifiedColor
                      : const Color(0xffd6d6da),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (type == 8)
            SizedBox(
              width: 108,
              height: 28,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Checkbox(
                  value: value == '1',
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: disabled
                      ? null
                      : (v) => c.setSetting(
                          key,
                          v == true ? '1' : '0',
                          perObject: objectMode,
                        ),
                ),
              ),
            )
          else
            SizedBox(
              width: 108,
              child: Material(
                color: disabled ? const Color(0xff333337) : orcaInputBg,
                borderRadius: BorderRadius.circular(3),
                child: InkWell(
                  borderRadius: BorderRadius.circular(3),
                  onTap: disabled ? null : () => _edit(f, value),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: modified ? orcaModifiedColor : orcaInputBorder,
                      ),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: Row(
                      children: [
                        if (type == 9) ...[
                          const Icon(
                            Icons.keyboard_arrow_down,
                            size: 13,
                            color: Color(0xff9a9aa2),
                          ),
                          const SizedBox(width: 3),
                        ],
                        Expanded(
                          child: Text(
                            value.replaceAll('\n', ' ↵ '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: disabled
                                  ? const Color(0xff818183)
                                  : const Color(0xffefeff0),
                            ),
                          ),
                        ),
                        if (unit.isNotEmpty && type != 9) ...[
                          const SizedBox(width: 4),
                          Text(
                            unit,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Color(0xff8e8e93),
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
                    tooltip: 'Reset to preset value',
                    onPressed: () => c.resetSetting(key, perObject: objectMode),
                    icon: const Icon(
                      Icons.undo,
                      size: 14,
                      color: orcaModifiedColor,
                    ),
                  )
                : null,
          ),
        ],
      ),
    );
  }

  Future<void> _edit(Map<String, dynamic> f, String value) async {
    final controller = TextEditingController(text: value);
    String? validation;
    final choices = (f['enumValues'] as List).cast<String>();
    final type = f['type'] as int;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(f['label'] as String),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    f['tooltip'] as String,
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 18),
                  if (type == 9 && choices.contains(controller.text))
                    DropdownButtonFormField<String>(
                      initialValue: controller.text,
                      isExpanded: true,
                      items: choices
                          .map(
                            (v) => DropdownMenuItem(
                              value: v,
                              child: Text(v, overflow: TextOverflow.ellipsis),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => controller.text = v!,
                    )
                  else
                    TextField(
                      controller: controller,
                      autofocus: true,
                      minLines: f['multiline'] == true ? 5 : 1,
                      maxLines: f['multiline'] == true ? 12 : 1,
                      decoration: InputDecoration(
                        labelText: f['unit'] as String,
                        errorText: validation,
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
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if ([1, 2, 4, 5].contains(type)) {
                  final number = double.tryParse(
                    controller.text.replaceAll('%', ''),
                  );
                  if (number == null ||
                      !number.isFinite ||
                      (f['min'] != null && number < (f['min'] as num)) ||
                      (f['max'] != null && number > (f['max'] as num))) {
                    set(() => validation = 'Value is outside the valid range');
                    return;
                  }
                }
                Navigator.pop(ctx, controller.text);
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (result != null) {
      c.setSetting(f['key'] as String, result, perObject: objectMode);
    }
    controller.dispose();
  }
}
