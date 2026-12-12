import 'package:flutter/material.dart';
import '../../domain/print_settings.dart';
import '../../domain/printer_models.dart';

/// The full Orca catalog stays searchable instead of creating a 1,200-row menu.
/// When the user has completed printer setup, their selected models and nozzles
/// appear first, with an instant toggle to browse the full catalog or re-open setup.
Future<PrinterProfile?> showPrinterPicker(
  BuildContext context,
  PrinterProfile selected, {
  List<PrinterProfile> configured = const [],
  VoidCallback? onConfigurePrinters,
}) => showDialog<PrinterProfile>(
  context: context,
  builder: (_) => _PrinterPicker(
    selected: selected,
    configured: configured,
    onConfigurePrinters: onConfigurePrinters,
  ),
);

class _PrinterPicker extends StatefulWidget {
  final PrinterProfile selected;
  final List<PrinterProfile> configured;
  final VoidCallback? onConfigurePrinters;
  const _PrinterPicker({
    required this.selected,
    this.configured = const [],
    this.onConfigurePrinters,
  });
  @override
  State<_PrinterPicker> createState() => _PrinterPickerState();
}

class _PrinterPickerState extends State<_PrinterPicker> {
  String query = '', vendor = 'All manufacturers';
  late bool showConfiguredOnly = widget.configured.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final source = showConfiguredOnly && widget.configured.isNotEmpty
        ? widget.configured
        : PrinterProfile.values;
    final vendors = source.map((p) => p.vendor).toSet().toList()..sort();
    final effectiveVendor =
        vendor == 'All manufacturers' || vendors.contains(vendor)
        ? vendor
        : 'All manufacturers';
    final words = query.toLowerCase().trim().split(RegExp(r'\s+'));
    final matches = source
        .where(
          (p) =>
              (effectiveVendor == 'All manufacturers' ||
                  p.vendor == effectiveVendor) &&
              words.every(
                (word) =>
                    '${p.vendor} ${PrinterModelGroup.formatVendorName(p.vendor)} ${p.presetName}'
                        .toLowerCase()
                        .contains(word),
              ),
        )
        .toList();
    return Dialog(
      child: SizedBox(
        width: 720,
        height: 640,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Select printer',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (widget.onConfigurePrinters != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(context);
                        widget.onConfigurePrinters!();
                      },
                      icon: const Icon(Icons.tune, size: 18),
                      label: const Text('Setup printers & nozzles'),
                    ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Text(
                '${PrinterProfile.values.length} printer and nozzle presets · OrcaSlicer 2.5.3 + Bambu additions',
                style: const TextStyle(color: Colors.white60),
              ),
              if (widget.configured.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      selected: showConfiguredOnly,
                      label: Text('My printers (${widget.configured.length})'),
                      onSelected: (_) => setState(() {
                        showConfiguredOnly = true;
                        vendor = 'All manufacturers';
                      }),
                    ),
                    ChoiceChip(
                      selected: !showConfiguredOnly,
                      label: Text(
                        'All catalog (${PrinterProfile.values.length})',
                      ),
                      onSelected: (_) => setState(() {
                        showConfiguredOnly = false;
                        vendor = 'All manufacturers';
                      }),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Search printer or nozzle',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (v) => setState(() => query = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('$showConfiguredOnly:$effectiveVendor'),
                initialValue: effectiveVendor,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Manufacturer'),
                items: ['All manufacturers', ...vendors]
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text(
                          v == 'All manufacturers'
                              ? v
                              : PrinterModelGroup.formatVendorName(v),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => vendor = v!),
              ),
              const SizedBox(height: 12),
              Text('${matches.length} presets'),
              const Divider(),
              Expanded(
                child: matches.isEmpty
                    ? const Center(child: Text('No matching printers'))
                    : ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, i) {
                          final p = matches[i];
                          return ListTile(
                            selected: p == widget.selected,
                            leading: const Icon(Icons.print_outlined),
                            title: Text(p.presetName),
                            subtitle: Text(
                              '${PrinterModelGroup.formatVendorName(p.vendor)} · ${PrinterModelGroup.formatNozzleDiameter(p.nozzle)} · ${p.bed.toStringAsFixed(0)} × ${p.depth.toStringAsFixed(0)} × ${p.height.toStringAsFixed(0)} mm · ${p.gcodeFlavor}',
                            ),
                            trailing: p == widget.selected
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () => Navigator.pop(context, p),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
