import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/material.dart';
import '../../domain/multicolor.dart';
import '../../domain/printer_models.dart';
import 'settings_panel.dart';
import 'studio_controller.dart';

/// Opens the OrcaSlicer-style filament color, nozzle/toolhead, and preset
/// editor for project filament [slot].
Future<void> showFilamentSlotDialog(
  BuildContext context,
  StudioController c,
  int slot, {
  required VoidCallback onChoosePreset,
  required VoidCallback onSavePreset,
  required ValueChanged<BuildContext> onOpenSettings,
}) async {
  if (slot < 0 || slot >= c.filamentNames.length) return;
  final isMixed = c.filamentIsMixedFlags[slot];
  var selectedColor = c.filamentColors[slot];
  var selectedExtruder = c.filamentExtruderMap[slot];
  final hexController = TextEditingController(
    text: FilamentPalette.toHex(selectedColor),
  );
  final diameters = c.nozzleDiameters;

  final apply = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        key: const Key('filament-slot-dialog'),
        title: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selectedColor,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: Colors.white24),
              ),
              child: Text(
                isMixed ? 'M' : '${slot + 1}',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: FilamentPalette.contrastText(selectedColor),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                isMixed
                    ? context.tr('Mixed Filament · {0}', [
                        c.filamentNames[slot],
                      ])
                    : context.tr('Filament {0}', [slot + 1]),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.filamentNames[slot],
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      key: Key('filament-settings-$slot'),
                      onPressed: () => onOpenSettings(ctx),
                      icon: const Icon(Icons.tune, size: 16),
                      label: Text(ctx.tr('Filament settings')),
                    ),
                    if (!isMixed) ...[
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx, false);
                          onChoosePreset();
                        },
                        icon: const Icon(Icons.swap_horiz, size: 16),
                        label: Text(context.tr('Change preset')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx, false);
                          onSavePreset();
                        },
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: Text(context.tr('Save custom preset')),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  context.tr('Filament color'),
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final swatch in FilamentPalette.pickerSwatches)
                      Tooltip(
                        message: '${ctx.tr(swatch.name)} (${swatch.hex})',
                        child: InkWell(
                          key: Key('swatch-${swatch.hex}'),
                          borderRadius: BorderRadius.circular(4),
                          onTap: () => set(() {
                            selectedColor = swatch.color;
                            hexController.text = swatch.hex;
                          }),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: swatch.color,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color:
                                    FilamentPalette.toHex(selectedColor) ==
                                        swatch.hex
                                    ? orcaAccent
                                    : Colors.white24,
                                width:
                                    FilamentPalette.toHex(selectedColor) ==
                                        swatch.hex
                                    ? 2.2
                                    : 1,
                              ),
                            ),
                            child:
                                FilamentPalette.toHex(selectedColor) ==
                                    swatch.hex
                                ? Icon(
                                    Icons.check,
                                    size: 16,
                                    color: FilamentPalette.contrastText(
                                      swatch.color,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('filament-hex-field'),
                  controller: hexController,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: context.tr('Hex color'),
                    hintText: '#FF7C00',
                  ),
                  onChanged: (v) {
                    final trimmed = v.trim().replaceFirst('#', '');
                    if (trimmed.length == 6 &&
                        int.tryParse(trimmed, radix: 16) != null) {
                      set(() => selectedColor = FilamentPalette.parseHex(v));
                    }
                  },
                ),
                if (c.isMultiExtruder && !isMixed) ...[
                  const SizedBox(height: 18),
                  Text(
                    c.printer.isBambu
                        ? context.tr('Assigned nozzle')
                        : context.tr('Assigned toolhead / extruder'),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var ext = 1; ext <= c.printer.extruders; ext++)
                        ChoiceChip(
                          key: Key('filament-extruder-$ext'),
                          label: Text(
                            '${ctx.tr(FilamentPalette.toolheadLabel(ext, c.printer.extruders, isBambu: c.printer.isBambu))} · ${PrinterModelGroup.formatNozzleDiameter(diameters[ext - 1])}',
                          ),
                          selected: selectedExtruder == ext,
                          onSelected: (_) => set(() => selectedExtruder = ext),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('filament-slot-mixed-nozzles'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        foregroundColor: const Color(0xffffb74d),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () {
                        Navigator.pop(ctx, false);
                        showMixedNozzlesDialog(context, c);
                      },
                      icon: const Icon(Icons.warning_amber_rounded, size: 15),
                      label: Text(
                        context.tr(
                          'Configure nozzle sizes per extruder (Experimental)',
                        ),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            key: const Key('filament-slot-apply'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Apply')),
          ),
        ],
      ),
    ),
  );
  hexController.dispose();
  if (apply == true) {
    c.setFilamentColor(slot, selectedColor);
    if (c.isMultiExtruder && !isMixed) {
      c.setFilamentExtruder(slot, selectedExtruder);
    }
  }
}

/// Opens the OrcaSlicer-style Flushing Volumes & Prime Tower configuration
/// dialog for AMS, MMU, multi-nozzle, and multi-toolhead printing.
Future<void> showFlushVolumesDialog(
  BuildContext context,
  StudioController c,
) async {
  final n = c.filamentNames.length;
  final colors = c.filamentColors;
  final extMap = c.filamentExtruderMap;
  final matrix = [...c.flushVolumesMatrix];
  var primeTower = c.primeTowerEnabled;
  var flushInfill = c.setting('flush_into_infill') == '1';
  var flushSupport = c.setting('flush_into_support') == '1';
  var multiplier = 1.0;

  final modeSummary = c.isFixedMultiExtruder
      ? context.tr(
          '{0} independent toolheads (T0–T{1}) · 0 mm³ flush across separate nozzles',
          [c.printer.extruders, c.printer.extruders - 1],
        )
      : c.isMultiExtruder
      ? context.tr(
          '{0} nozzles + multi-material (AMS) · 0 mm³ flush between Left/Right nozzles',
          [c.printer.extruders],
        )
      : context.tr('Single-nozzle multi-material (AMS / MMU)');

  final apply = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        key: const Key('flush-volumes-dialog'),
        title: Text(context.tr('Flushing volumes & prime tower')),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  modeSummary,
                  style: const TextStyle(fontSize: 12, color: orcaAccent),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const Key('flush-prime-tower-switch'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(context.tr('Enable prime tower')),
                  subtitle: Text(
                    context.tr(
                      'Stabilizes nozzle pressure after tool or filament changes.',
                    ),
                    style: TextStyle(fontSize: 11),
                  ),
                  value: primeTower,
                  onChanged: (v) => set(() => primeTower = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(context.tr('Flush into objects\' infill')),
                  value: flushInfill,
                  onChanged: (v) => set(() => flushInfill = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(context.tr('Flush into objects\' support')),
                  value: flushSupport,
                  onChanged: (v) => set(() => flushSupport = v),
                ),
                if (n >= 2) ...[
                  const Divider(height: 20),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          context.tr('Multiplier'),
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: multiplier,
                          min: 0.5,
                          max: 2.0,
                          divisions: 15,
                          label: '${multiplier.toStringAsFixed(1)}×',
                          onChanged: (v) => set(() => multiplier = v),
                        ),
                      ),
                      Text(
                        '${multiplier.toStringAsFixed(1)}×',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                  OutlinedButton.icon(
                    key: const Key('flush-auto-calc-btn'),
                    onPressed: () => set(() {
                      final recomputed = FlushVolumeCalculator.computeMatrix(
                        colors: colors,
                        extruderMap: extMap,
                        multiplier: multiplier,
                      );
                      for (var i = 0; i < matrix.length; i++) {
                        matrix[i] = recomputed[i];
                      }
                    }),
                    icon: const Icon(Icons.auto_fix_high, size: 15),
                    label: Text(context.tr('Auto-calc')),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    context.tr('Flushing volumes (mm³ · From row → To column)'),
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Table(
                      defaultColumnWidth: const FixedColumnWidth(58),
                      border: TableBorder.all(color: Colors.white12),
                      children: [
                        TableRow(
                          children: [
                            const SizedBox(
                              height: 30,
                              child: Center(
                                child: Text(
                                  '→',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white54,
                                  ),
                                ),
                              ),
                            ),
                            for (var col = 0; col < n; col++)
                              SizedBox(
                                height: 30,
                                child: Center(
                                  child: _miniSlotBadge(
                                    col,
                                    colors[col],
                                    c.isMultiExtruder
                                        ? FilamentPalette.toolheadLabel(
                                            extMap[col],
                                            c.printer.extruders,
                                            isBambu: c.printer.isBambu,
                                            compact: true,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        for (var row = 0; row < n; row++)
                          TableRow(
                            children: [
                              SizedBox(
                                height: 32,
                                child: Center(
                                  child: _miniSlotBadge(
                                    row,
                                    colors[row],
                                    c.isMultiExtruder
                                        ? FilamentPalette.toolheadLabel(
                                            extMap[row],
                                            c.printer.extruders,
                                            isBambu: c.printer.isBambu,
                                            compact: true,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                              for (var col = 0; col < n; col++)
                                SizedBox(
                                  height: 32,
                                  child: row == col
                                      ? const Center(
                                          child: Text(
                                            '—',
                                            style: TextStyle(
                                              color: Colors.white30,
                                            ),
                                          ),
                                        )
                                      : InkWell(
                                          onTap: () async {
                                            final edited = await _editFlushCell(
                                              ctx,
                                              row + 1,
                                              col + 1,
                                              matrix[row * n + col],
                                            );
                                            if (edited != null) {
                                              set(
                                                () => matrix[row * n + col] =
                                                    edited,
                                              );
                                            }
                                          },
                                          child: Center(
                                            child: Text(
                                              '${matrix[row * n + col]}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    matrix[row * n + col] == 0
                                                    ? Colors.white54
                                                    : Colors.white,
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            key: const Key('flush-volumes-apply'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.tr('Apply')),
          ),
        ],
      ),
    ),
  );
  if (apply == true) {
    c.setFlushVolumes(
      matrix,
      enablePrimeTower: primeTower,
      flushIntoInfill: flushInfill,
      flushIntoSupport: flushSupport,
    );
  }
}

Widget _miniSlotBadge(int index, Color color, String? toolhead) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: Colors.white24),
      ),
      child: Text(
        '${index + 1}',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: FilamentPalette.contrastText(color),
        ),
      ),
    ),
    if (toolhead != null) ...[
      const SizedBox(width: 2),
      Text(
        toolhead,
        style: const TextStyle(fontSize: 9, color: Colors.white60),
      ),
    ],
  ],
);

Future<int?> _editFlushCell(
  BuildContext context,
  int fromSlot,
  int toSlot,
  int current,
) async {
  final ctrl = TextEditingController(text: '$current');
  final res = await showDialog<int>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        context.tr('Flush volume: Filament {0} → {1}', [fromSlot, toSlot]),
      ),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: context.tr('Volume (mm³)'),
          helperText: '0 – 1200 mm³',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(context.tr('Cancel')),
        ),
        FilledButton(
          onPressed: () {
            final parsed = int.tryParse(ctrl.text.trim());
            if (parsed != null) {
              Navigator.pop(ctx, parsed.clamp(0, 1200));
            }
          },
          child: Text(context.tr('OK')),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return res;
}

/// Opens the OrcaSlicer 2.5.4 "+ Add Mixed Filament" dialog for creating a
/// virtual blended color from 2 physical filaments.
Future<void> showAddMixedFilamentDialog(
  BuildContext context,
  StudioController c,
) async {
  final physical = c.physicalFilamentIndices;
  if (physical.length < 2) return;
  var firstSlot = physical[0] + 1; // 1-based
  var secondSlot = physical[1] + 1;
  var firstRatio = 0.5;
  final nameCtrl = TextEditingController();

  final apply = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final colors = c.filamentColors;
        final c1 = colors[firstSlot - 1];
        final c2 = colors[secondSlot - 1];
        final blended = Color.from(
          alpha: 1.0,
          red: (c1.r * firstRatio + c2.r * (1 - firstRatio)).clamp(0.0, 1.0),
          green: (c1.g * firstRatio + c2.g * (1 - firstRatio)).clamp(0.0, 1.0),
          blue: (c1.b * firstRatio + c2.b * (1 - firstRatio)).clamp(0.0, 1.0),
        );
        return AlertDialog(
          key: const Key('add-mixed-filament-dialog'),
          title: Text(context.tr('Add Mixed Filament')),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr(
                    'Create a virtual blended color realized from two physical filaments at slicing time.',
                  ),
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: blended,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: nameCtrl,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: context.tr('Name (optional)'),
                          hintText: context.tr('Mix {0}+{1}', [
                            firstSlot,
                            secondSlot,
                          ]),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: firstSlot,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('First filament'),
                  ),
                  items: [
                    for (final idx in physical)
                      DropdownMenuItem(
                        value: idx + 1,
                        child: Row(
                          children: [
                            _miniSlotBadge(idx, colors[idx], null),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                c.filamentNames[idx],
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v == null) return;
                    set(() {
                      firstSlot = v;
                      if (secondSlot == firstSlot) {
                        secondSlot =
                            physical.firstWhere((i) => i + 1 != firstSlot) + 1;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: secondSlot,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('Second filament'),
                  ),
                  items: [
                    for (final idx in physical)
                      if (idx + 1 != firstSlot)
                        DropdownMenuItem(
                          value: idx + 1,
                          child: Row(
                            children: [
                              _miniSlotBadge(idx, colors[idx], null),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  c.filamentNames[idx],
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                  ],
                  onChanged: (v) {
                    if (v != null) set(() => secondSlot = v);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Text(
                      '${(firstRatio * 100).round()}% / ${((1 - firstRatio) * 100).round()}%',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: firstRatio,
                        min: 0.1,
                        max: 0.9,
                        divisions: 16,
                        onChanged: (v) => set(() => firstRatio = v),
                      ),
                    ),
                  ],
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
              key: const Key('add-mixed-filament-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Add')),
            ),
          ],
        );
      },
    ),
  );
  final name = nameCtrl.text;
  nameCtrl.dispose();
  if (apply == true) {
    await c.addMixedFilament(
      oneBasedComponents: [firstSlot, secondSlot],
      ratios: [firstRatio, 1.0 - firstRatio],
      customName: name,
    );
  }
}

/// Opens the experimental per-extruder mixed nozzle size editor with prominent
/// safety/experimental warnings and mandatory user acknowledgement.
Future<void> showMixedNozzlesDialog(
  BuildContext context,
  StudioController c,
) async {
  if (!c.isMultiExtruder) return;
  final count = c.printer.extruders;
  final current = List<double>.from(c.nozzleDiameters);
  final selected = List<double>.from(current);
  final options = <double>{
    ...MixedNozzleHelper.standardDiameters,
    c.printer.nozzle,
    ...current,
  }.toList()..sort();

  var convertToPercent = true;
  var acknowledged = false;

  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final isMixed = MixedNozzleHelper.hasMixedSizes(selected);
        final minNozzle = MixedNozzleHelper.minDiameter(
          selected,
          fallback: c.printer.nozzle,
        );
        final maxSafeLayer = MixedNozzleHelper.recommendedMaxLayerHeight(
          minNozzle,
        );
        final canApply = !isMixed || acknowledged;

        return AlertDialog(
          key: const Key('mixed-nozzles-dialog'),
          title: Row(
            children: [
              Icon(
                Icons.warning_amber_rounded,
                color: Color(0xffffb300),
                size: 22,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.tr('Nozzle Sizes per Extruder (Experimental)'),
                  style: TextStyle(fontSize: 17),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    key: const Key('mixed-nozzles-experimental-warning'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xff4a2511),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: const Color(0xffff9800),
                        width: 1.4,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.science_outlined,
                              color: Color(0xffffcc80),
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                context.tr(
                                  'EXPERIMENTAL FEATURE — USE WITH CAUTION',
                                ),
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                  color: Color(0xffffcc80),
                                ),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 6),
                        Text(
                          context.tr(
                            'Mixed nozzle sizes within a single project are still in an experimental stage in OrcaSlicer 2.5.4 and Mobile Slicer:\n• All extruders on a plate share ONE layer height (clamped to the smallest active nozzle).\n• Prime Tower generation with mixed nozzle sizes is experimental and may behave unexpectedly.\n• Fixed-mm line widths must be converted to percentages (%) so each nozzle scales its extrusion width.\n• Always inspect the 3D Preview layer by layer and verify your physically installed nozzles, tool offsets, flow, and Pressure Advance before printing.',
                          ),
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: Color(0xffffe0b2),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.tr(
                      '{0} · {1} physical extruders (preset default: {2})',
                      [
                        c.printer.label,
                        count,
                        PrinterModelGroup.formatNozzleDiameter(
                          c.printer.nozzle,
                        ),
                      ],
                    ),
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 10),
                  for (var extIdx = 0; extIdx < count; extIdx++) ...[
                    Builder(
                      builder: (_) {
                        final oneBased = extIdx + 1;
                        final mappedSlot = c.filamentExtruderMap.indexOf(
                          oneBased,
                        );
                        final swatch =
                            mappedSlot >= 0 &&
                                mappedSlot < c.filamentColors.length
                            ? c.filamentColors[mappedSlot]
                            : FilamentPalette.parseHex(
                                FilamentPalette.defaultHexForSlot(extIdx),
                              );
                        final diffFromDefault =
                            (selected[extIdx] - c.printer.nozzle).abs() > 0.001;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xff242428),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: diffFromDefault
                                  ? const Color(0xffff9800)
                                  : const Color(0xff4a4a51),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 22,
                                height: 22,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: swatch,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: Text(
                                  FilamentPalette.toolheadLabel(
                                    oneBased,
                                    count,
                                    isBambu: c.printer.isBambu,
                                    compact: true,
                                  ),
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: FilamentPalette.contrastText(swatch),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ctx.tr(
                                        FilamentPalette.toolheadLabel(
                                          oneBased,
                                          count,
                                          isBambu: c.printer.isBambu,
                                        ),
                                      ),
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      diffFromDefault
                                          ? context.tr(
                                              'Custom nozzle (experimental)',
                                            )
                                          : context.tr('Preset default nozzle'),
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: diffFromDefault
                                            ? const Color(0xffffb74d)
                                            : Colors.white54,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 126,
                                child: DropdownButtonFormField<double>(
                                  key: Key('mixed-nozzle-dropdown-$extIdx'),
                                  initialValue: options.firstWhere(
                                    (o) => (o - selected[extIdx]).abs() < 0.001,
                                    orElse: () => options.first,
                                  ),
                                  isDense: true,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                  ),
                                  items: [
                                    for (final d in options)
                                      DropdownMenuItem(
                                        value: d,
                                        child: Text(
                                          '${MixedNozzleHelper.formatDiameter(d)} mm',
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                  ],
                                  onChanged: (v) {
                                    if (v == null) return;
                                    set(() => selected[extIdx] = v);
                                  },
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xff2b2b30),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Text(
                      isMixed
                          ? context.tr(
                              'Active configuration: {0}\nShared layer height limit: ≤ {1} mm (based on smallest nozzle {2} mm)',
                              [
                                ctx.tr(
                                  MixedNozzleHelper.summaryLabel(selected),
                                ),
                                maxSafeLayer.toStringAsFixed(2),
                                MixedNozzleHelper.formatDiameter(minNozzle),
                              ],
                            )
                          : context.tr(
                              'Uniform nozzle size: {0} mm across all {1} extruders.',
                              [
                                MixedNozzleHelper.formatDiameter(
                                  selected.first,
                                ),
                                count,
                              ],
                            ),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isMixed
                            ? const Color(0xffffcc80)
                            : Colors.white70,
                      ),
                    ),
                  ),
                  if (isMixed) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      key: const Key('mixed-nozzles-percent-checkbox'),
                      value: convertToPercent,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(
                        context.tr(
                          'Convert fixed line widths (mm) to nozzle-relative percentages (%) automatically',
                        ),
                        style: TextStyle(fontSize: 12),
                      ),
                      onChanged: (v) => set(() => convertToPercent = v ?? true),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Material(
                        color: const Color(0xff3c1f14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                          side: BorderSide(
                            color: acknowledged
                                ? const Color(0xff009688)
                                : const Color(0xffff9800),
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: CheckboxListTile(
                            key: const Key('mixed-nozzles-ack-checkbox'),
                            value: acknowledged,
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: Text(
                              context.tr(
                                'I understand mixed nozzle printing is experimental and will verify the 3D Preview, physical nozzles, and tool offsets before printing.',
                              ),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: Color(0xffffe0b2),
                              ),
                            ),
                            onChanged: (v) =>
                                set(() => acknowledged = v ?? false),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              key: const Key('mixed-nozzles-reset'),
              onPressed: () => Navigator.pop(ctx, 'reset'),
              child: Text(
                context.tr('Reset all to {0} mm', [
                  MixedNozzleHelper.formatDiameter(c.printer.nozzle),
                ]),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton.icon(
              key: const Key('mixed-nozzles-apply'),
              style: isMixed
                  ? FilledButton.styleFrom(
                      backgroundColor: const Color(0xffc76a00),
                      foregroundColor: Colors.white,
                    )
                  : null,
              onPressed: canApply ? () => Navigator.pop(ctx, 'apply') : null,
              icon: Icon(
                isMixed ? Icons.warning_amber_rounded : Icons.check,
                size: 16,
              ),
              label: Text(
                isMixed
                    ? context.tr('Apply (Experimental)')
                    : context.tr('Apply'),
              ),
            ),
          ],
        );
      },
    ),
  );

  if (result == 'reset') {
    await c.resetUniformNozzleDiameters();
  } else if (result == 'apply') {
    await c.setExtruderNozzleDiameters(
      selected,
      convertLineWidthsToPercent: convertToPercent,
    );
  }
}
