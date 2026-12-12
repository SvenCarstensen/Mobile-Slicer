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
                    ? 'Mixed Filament · ${c.filamentNames[slot]}'
                    : 'Filament ${slot + 1}',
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
                if (!isMixed) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx, false);
                          onChoosePreset();
                        },
                        icon: const Icon(Icons.swap_horiz, size: 16),
                        label: const Text('Change preset'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx, false);
                          onSavePreset();
                        },
                        icon: const Icon(Icons.save_outlined, size: 16),
                        label: const Text('Save custom preset'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                const Text(
                  'Filament color',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final swatch in FilamentPalette.pickerSwatches)
                      Tooltip(
                        message: '${swatch.name} (${swatch.hex})',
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
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Hex color',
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
                        ? 'Assigned nozzle'
                        : 'Assigned toolhead / extruder',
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
                            '${FilamentPalette.toolheadLabel(ext, c.printer.extruders, isBambu: c.printer.isBambu)} · ${PrinterModelGroup.formatNozzleDiameter(diameters[ext - 1])}',
                          ),
                          selected: selectedExtruder == ext,
                          onSelected: (_) =>
                              set(() => selectedExtruder = ext),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('filament-slot-apply'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apply'),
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
      ? '${c.printer.extruders} independent toolheads (T0–T${c.printer.extruders - 1}) · 0 mm³ flush across separate nozzles'
      : c.isMultiExtruder
      ? '${c.printer.extruders} nozzles + multi-material (AMS) · 0 mm³ flush between Left/Right nozzles'
      : 'Single-nozzle multi-material (AMS / MMU)';

  final apply = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        key: const Key('flush-volumes-dialog'),
        title: const Text('Flushing volumes & prime tower'),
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
                  title: const Text('Enable prime tower'),
                  subtitle: const Text(
                    'Stabilizes nozzle pressure after tool or filament changes.',
                    style: TextStyle(fontSize: 11),
                  ),
                  value: primeTower,
                  onChanged: (v) => set(() => primeTower = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text("Flush into objects' infill"),
                  value: flushInfill,
                  onChanged: (v) => set(() => flushInfill = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: const Text("Flush into objects' support"),
                  value: flushSupport,
                  onChanged: (v) => set(() => flushSupport = v),
                ),
                if (n >= 2) ...[
                  const Divider(height: 20),
                  Row(
                    children: [
                      const Text(
                        'Multiplier',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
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
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const Key('flush-auto-calc-btn'),
                        onPressed: () => set(() {
                          final recomputed =
                              FlushVolumeCalculator.computeMatrix(
                                colors: colors,
                                extruderMap: extMap,
                                multiplier: multiplier,
                              );
                          for (var i = 0; i < matrix.length; i++) {
                            matrix[i] = recomputed[i];
                          }
                        }),
                        icon: const Icon(Icons.auto_fix_high, size: 15),
                        label: const Text('Auto-calc'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Flushing volumes (mm³ · From row → To column)',
                    style: TextStyle(fontSize: 12, color: Colors.white70),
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
                                            final edited =
                                                await _editFlushCell(
                                                  ctx,
                                                  row + 1,
                                                  col + 1,
                                                  matrix[row * n + col],
                                                );
                                            if (edited != null) {
                                              set(
                                                () =>
                                                    matrix[row * n + col] =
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
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('flush-volumes-apply'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Apply'),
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
      title: Text('Flush volume: Filament $fromSlot → $toSlot'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(
          labelText: 'Volume (mm³)',
          helperText: '0 – 1200 mm³',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final parsed = int.tryParse(ctrl.text.trim());
            if (parsed != null) {
              Navigator.pop(ctx, parsed.clamp(0, 1200));
            }
          },
          child: const Text('OK'),
        ),
      ],
    ),
  );
  ctrl.dispose();
  return res;
}

/// Opens the OrcaSlicer 2.5.3 "+ Add Mixed Filament" dialog for creating a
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
          title: const Text('Add Mixed Filament'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Create a virtual blended color realized from two physical filaments at slicing time.',
                  style: TextStyle(fontSize: 12, color: Colors.white70),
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
                          labelText: 'Name (optional)',
                          hintText: 'Mix $firstSlot+$secondSlot',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<int>(
                  initialValue: firstSlot,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'First filament',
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
                  decoration: const InputDecoration(
                    labelText: 'Second filament',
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
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('add-mixed-filament-confirm'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add'),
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
