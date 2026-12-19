import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../domain/print_settings.dart';
import '../../domain/printer_models.dart';
import '../../l10n/strings.dart';
import '../../services/orca_printer_import.dart';
import 'studio_controller.dart';

Future<void> importOrcaPrinterPreset(
  BuildContext context,
  StudioController controller,
) async {
  if (controller.busy) return;

  void showMessage(String message, [List<Object?> args = const []]) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(context.tr(message, args))));
  }

  final List<OrcaPrinterPreset> presets;
  try {
    final file = defaultTargetPlatform == TargetPlatform.android
        ? await pickAndroidOrcaPrinterDocument()
        : await openFile(
            acceptedTypeGroups: [
              XTypeGroup(
                label: context.tr('OrcaSlicer printer presets'),
                extensions: const ['json', 'orca_printer'],
                uniformTypeIdentifiers: const ['public.data'],
              ),
            ],
          );
    if (file == null || !context.mounted) return;
    presets = await readOrcaPrinters(file, PrinterProfile.values);
  } on OrcaPrinterImportException catch (error) {
    showMessage(switch (error.reason) {
      OrcaPrinterImportError.unsupportedFile =>
        'Choose an OrcaSlicer printer JSON or .orca_printer file.',
      OrcaPrinterImportError.tooLarge =>
        'The OrcaSlicer printer file exceeds the import limits.',
      OrcaPrinterImportError.invalidJson =>
        'Invalid JSON in the OrcaSlicer printer file.',
      OrcaPrinterImportError.invalidBundle =>
        'Invalid OrcaSlicer printer bundle.',
      OrcaPrinterImportError.invalidPreset =>
        'Invalid OrcaSlicer printer preset.',
      OrcaPrinterImportError.unknownBase =>
        'The printer preset does not identify a unique printer and nozzle in the catalog.',
      OrcaPrinterImportError.incompatiblePrinter =>
        'The printer preset geometry or nozzle differs from the catalog printer.',
    });
    return;
  } catch (_) {
    showMessage('Could not open the OrcaSlicer printer file.');
    return;
  }
  if (!context.mounted) return;
  final preset = await showOrcaPrinterImportReview(context, presets);
  if (preset == null || !context.mounted) return;

  try {
    await controller.importPrinterPreset(preset);
  } catch (_) {
    showMessage('Could not import the printer preset.');
    return;
  }
  showMessage('Selected imported printer {0}.', [preset.name]);
}

Future<OrcaPrinterPreset?> showOrcaPrinterImportReview(
  BuildContext context,
  List<OrcaPrinterPreset> presets,
) => showDialog<OrcaPrinterPreset>(
  context: context,
  builder: (_) => _PrinterImportReview(presets: presets),
);

class _PrinterImportReview extends StatefulWidget {
  final List<OrcaPrinterPreset> presets;

  const _PrinterImportReview({required this.presets});

  @override
  State<_PrinterImportReview> createState() => _PrinterImportReviewState();
}

class _PrinterImportReviewState extends State<_PrinterImportReview> {
  late int? _selected = widget.presets.length == 1 ? 0 : null;

  @override
  Widget build(BuildContext context) {
    final index = _selected;
    final preset = index == null ? null : widget.presets[index];

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      scrollable: true,
      title: Text(context.tr('Review OrcaSlicer printer preset')),
      content: SizedBox(
        width: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.presets.length > 1)
              DropdownButtonFormField<int>(
                decoration: InputDecoration(
                  labelText: context.tr('Choose a printer preset'),
                ),
                isExpanded: true,
                items: [
                  for (final (index, preset) in widget.presets.indexed)
                    DropdownMenuItem(
                      value: index,
                      child: Text(
                        preset.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (value) => setState(() => _selected = value),
              ),
            if (preset != null) ...[
              const SizedBox(height: 12),
              _PrinterPresetDetails(key: ValueKey(index), preset: preset),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Cancel')),
        ),
        FilledButton(
          onPressed: preset == null
              ? null
              : () => Navigator.pop(context, preset),
          child: Text(context.tr('Import and select')),
        ),
      ],
    );
  }
}

class _PrinterPresetDetails extends StatelessWidget {
  final OrcaPrinterPreset preset;

  const _PrinterPresetDetails({super.key, required this.preset});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fields = preset.config.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    const rawStyle = TextStyle(fontFamily: 'monospace');
    final emptyValue = context.tr('Empty value');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(preset.name, style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(context.tr('Base printer'), style: theme.textTheme.titleSmall),
        Text(preset.base.presetName),
        const SizedBox(height: 8),
        Text(context.tr('Nozzle diameter'), style: theme.textTheme.titleSmall),
        Text(PrinterModelGroup.formatNozzleDiameter(preset.base.nozzle)),
        const SizedBox(height: 16),
        Text(context.tr('Only printer settings will be imported.')),
        if (defaultTargetPlatform == TargetPlatform.iOS) ...[
          const SizedBox(height: 8),
          Text(
            context.tr(
              'The file is read on this iPad. After you confirm, the printer settings are sent to the configured slicer for validation and slicing.',
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          context.tr(
            'Review any G-code and import only presets from sources you trust. Your printer can run these commands during a print.',
          ),
          style: TextStyle(color: theme.colorScheme.error),
        ),
        const SizedBox(height: 16),
        Text(
          context.tr('Settings to import'),
          style: theme.textTheme.titleMedium,
        ),
        for (final field in fields)
          if (field.key.endsWith('_gcode'))
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              expandedAlignment: Alignment.centerLeft,
              title: Text(field.key, style: rawStyle),
              children: [
                SelectableText(
                  field.value == '' ? emptyValue : field.value as String,
                  style: rawStyle,
                ),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(field.key, style: rawStyle),
                  SelectableText(jsonEncode(field.value), style: rawStyle),
                ],
              ),
            ),
        const SizedBox(height: 16),
        Text(context.tr('Skipped keys'), style: theme.textTheme.titleMedium),
        if (preset.skipped.isEmpty) Text(context.tr('No skipped keys.')),
        for (final key in preset.skipped)
          if (key == 'other fields')
            Text(context.tr('Other fields'))
          else
            Text(key, style: rawStyle),
      ],
    );
  }
}
