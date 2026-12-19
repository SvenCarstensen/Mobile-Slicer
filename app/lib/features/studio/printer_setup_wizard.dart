import '../../l10n/strings.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'studio_icon.dart' show studioAccent;
import '../../domain/print_settings.dart';
import '../../domain/printer_models.dart';

const _wizardAccent = studioAccent;
const _wizardSurface = Color(0xff2e2f34);
const _wizardHeader = Color(0xff24252a);
const _wizardBorder = Color(0xff45464c);

class PrinterSetupResult {
  final List<String> selectedPresetIds;
  final String activePresetId;

  const PrinterSetupResult({
    required this.selectedPresetIds,
    required this.activePresetId,
  });
}

/// First-run and re-configurable setup wizard for choosing printer models and
/// nozzle diameters per model across iOS and Android tablets.
Future<PrinterSetupResult?> showPrinterSetupWizard(
  BuildContext context, {
  List<PrinterProfile>? catalog,
  List<String> initialPresetIds = const [],
  String? initialActivePresetId,
  bool firstRun = true,
}) => showDialog<PrinterSetupResult>(
  context: context,
  barrierDismissible: !firstRun,
  builder: (_) => PrinterSetupWizardDialog(
    catalog: catalog,
    initialPresetIds: initialPresetIds,
    initialActivePresetId: initialActivePresetId,
    firstRun: firstRun,
  ),
);

class PrinterSetupWizardDialog extends StatefulWidget {
  final List<PrinterProfile>? catalog;
  final List<String> initialPresetIds;
  final String? initialActivePresetId;
  final bool firstRun;

  const PrinterSetupWizardDialog({
    super.key,
    this.catalog,
    this.initialPresetIds = const [],
    this.initialActivePresetId,
    this.firstRun = true,
  });

  @override
  State<PrinterSetupWizardDialog> createState() =>
      _PrinterSetupWizardDialogState();
}

class _PrinterSetupWizardDialogState extends State<PrinterSetupWizardDialog> {
  static const _allVendors = '__all__';

  late final List<PrinterModelGroup> _allModels;
  late final Map<String, PrinterModelGroup> _modelsByKey;
  late final List<String> _vendors;

  /// Selected model keys -> set of selected PrinterProfile.id values for that model.
  final Map<String, Set<String>> _selection = {};
  final TextEditingController _searchController = TextEditingController();

  int _step = 0; // 0 = select printer models, 1 = configure nozzles per model
  String _selectedVendor = _allVendors;
  String _query = '';
  bool _selectedOnly = false;
  String? _activePresetId;

  @override
  void initState() {
    super.initState();
    _allModels = widget.catalog == null
        ? PrinterModelGroup.all()
        : PrinterModelGroup.groupProfiles(widget.catalog!);
    _modelsByKey = {for (final m in _allModels) m.key: m};
    final vendorSet = <String>{for (final m in _allModels) m.vendor};
    _vendors = vendorSet.toList()
      ..sort(
        (a, b) => PrinterModelGroup.formatVendorName(a).toLowerCase().compareTo(
          PrinterModelGroup.formatVendorName(b).toLowerCase(),
        ),
      );

    final initialSet = widget.initialPresetIds.toSet();
    if (initialSet.isNotEmpty) {
      for (final model in _allModels) {
        final matched = model.presets
            .where((p) => initialSet.contains(p.id))
            .map((p) => p.id)
            .toSet();
        if (matched.isNotEmpty) {
          _selection[model.key] = matched;
        }
      }
    }
    _activePresetId = widget.initialActivePresetId;
    _syncActivePreset();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<PrinterModelGroup> get _selectedModels => [
    for (final m in _allModels)
      if (_selection.containsKey(m.key)) m,
  ];

  List<PrinterProfile> get _selectedPresets => [
    for (final m in _selectedModels)
      for (final p in m.presets)
        if (_selection[m.key]?.contains(p.id) ?? false) p,
  ];

  bool get _everySelectedModelHasNozzle =>
      _selection.isNotEmpty && _selection.values.every((ids) => ids.isNotEmpty);

  int _selectedModelCountForVendor(String vendor) =>
      _selection.keys.where((k) => _modelsByKey[k]?.vendor == vendor).length;

  void _syncActivePreset() {
    final presets = _selectedPresets;
    if (presets.isEmpty) {
      _activePresetId = null;
      return;
    }
    if (_activePresetId == null ||
        !presets.any((p) => p.id == _activePresetId)) {
      _activePresetId = presets.first.id;
    }
  }

  void _toggleModel(PrinterModelGroup model) {
    setState(() {
      if (_selection.containsKey(model.key)) {
        _selection.remove(model.key);
      } else {
        _selection[model.key] = {model.defaultPreset.id};
      }
      _syncActivePreset();
    });
  }

  void _toggleNozzle(PrinterModelGroup model, PrinterProfile preset) {
    setState(() {
      final ids = _selection.putIfAbsent(model.key, () => <String>{});
      if (!ids.remove(preset.id)) {
        ids.add(preset.id);
      }
      _syncActivePreset();
    });
  }

  void _selectAllNozzles(PrinterModelGroup model) {
    setState(() {
      _selection[model.key] = {for (final p in model.presets) p.id};
      _syncActivePreset();
    });
  }

  void _removeModel(PrinterModelGroup model) {
    setState(() {
      _selection.remove(model.key);
      if (_selection.isEmpty && _step == 1) {
        _step = 0;
      }
      _syncActivePreset();
    });
  }

  void _finish() {
    if (!_everySelectedModelHasNozzle) return;
    final presets = _selectedPresets;
    if (presets.isEmpty) return;
    final active =
        _activePresetId != null && presets.any((p) => p.id == _activePresetId)
        ? _activePresetId!
        : presets.first.id;
    Navigator.of(context).pop(
      PrinterSetupResult(
        selectedPresetIds: [for (final p in presets) p.id],
        activePresetId: active,
      ),
    );
  }

  void _skipWithDefault() {
    Navigator.of(context).pop(
      PrinterSetupResult(
        selectedPresetIds: [PrinterProfile.p1s.id],
        activePresetId: PrinterProfile.p1s.id,
      ),
    );
  }

  List<PrinterModelGroup> _filteredModels() {
    final words = _query
        .toLowerCase()
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    return _allModels.where((m) {
      if (_selectedOnly && !_selection.containsKey(m.key)) return false;
      if (_selectedVendor != _allVendors && m.vendor != _selectedVendor) {
        return false;
      }
      if (words.isEmpty) return true;
      final haystack = '${m.vendorDisplayName} ${m.vendor} ${m.modelName}'
          .toLowerCase();
      return words.every(haystack.contains);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(960.0, math.max(320.0, media.width - 32));
    final dialogHeight = math.min(720.0, math.max(420.0, media.height - 32));
    final wide = dialogWidth >= 680;

    return PopScope(
      canPop: !widget.firstRun && _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == 1) {
          setState(() => _step = 0);
        }
      },
      child: Dialog(
        backgroundColor: _wizardSurface,
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _wizardBorder),
        ),
        child: SizedBox(
          width: dialogWidth,
          height: dialogHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(),
              const Divider(height: 1, color: _wizardBorder),
              Expanded(
                child: _step == 0 ? _buildModelStep(wide) : _buildNozzleStep(),
              ),
              const Divider(height: 1, color: _wizardBorder),
              _buildFooter(wide),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() => Container(
    color: _wizardHeader,
    padding: const EdgeInsets.fromLTRB(20, 16, 16, 14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.asset(
                'assets/icons/brand/mobile_slicer_icon.png',
                width: 26,
                height: 26,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.firstRun
                    ? context.tr('Welcome to Mobile Slicer')
                    : context.tr('Configure Printers & Nozzles'),
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (!widget.firstRun)
              IconButton(
                tooltip: context.tr('Close'),
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          _step == 0
              ? context.tr(
                  'Select the printer models you use. In the next step you will choose nozzle diameters for each model.',
                )
              : context.tr(
                  'Choose the nozzle diameters for each selected printer model. You can update this list anytime.',
                ),
          style: const TextStyle(fontSize: 13, color: Colors.white70),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _stepPill(
              index: 0,
              label: context.tr('1. Select printer models'),
              enabled: true,
            ),
            const Icon(Icons.chevron_right, size: 18, color: Colors.white38),
            _stepPill(
              index: 1,
              label: context.tr('2. Configure nozzle diameters'),
              enabled: _selection.isNotEmpty,
            ),
          ],
        ),
      ],
    ),
  );

  Widget _stepPill({
    required int index,
    required String label,
    required bool enabled,
  }) {
    final active = _step == index;
    final done = _step > index;
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: enabled ? () => setState(() => _step = index) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? _wizardAccent
              : done
              ? _wizardAccent.withValues(alpha: 0.22)
              : const Color(0xff34353b),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active || done ? _wizardAccent : _wizardBorder,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (done) ...[
              const Icon(Icons.check, size: 15, color: Colors.white),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: enabled ? Colors.white : Colors.white38,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModelStep(bool wide) {
    final models = _filteredModels();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('wizard-model-search'),
                      controller: _searchController,
                      decoration: InputDecoration(
                        labelText: context.tr(
                          'Search manufacturer or printer model',
                        ),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                tooltip: context.tr('Clear search'),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                                icon: const Icon(Icons.close, size: 18),
                              )
                            : null,
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilterChip(
                    selected: _selectedOnly,
                    selectedColor: _wizardAccent.withValues(alpha: 0.35),
                    checkmarkColor: Colors.white,
                    label: Text(
                      context.tr('Selected ({0})', [_selection.length]),
                    ),
                    onSelected: (v) => setState(() => _selectedOnly = v),
                  ),
                ],
              ),
              if (!wide) ...[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _selectedVendor,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('Manufacturer'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: _allVendors,
                      child: Text(context.tr('All manufacturers')),
                    ),
                    for (final v in _vendors)
                      DropdownMenuItem(
                        value: v,
                        child: Text(PrinterModelGroup.formatVendorName(v)),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedVendor = v);
                  },
                ),
              ],
              const SizedBox(height: 8),
              Text(
                context.tr('{0} shown · {1} models from {2} manufacturers', [
                  models.length,
                  _allModels.length,
                  _vendors.length,
                ]),
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: _wizardBorder),
        Expanded(
          child: models.isEmpty
              ? Center(
                  child: Text(
                    context.tr('No matching printer models'),
                    style: TextStyle(color: Colors.white60),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: models.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, color: Color(0xff3a3b41)),
                  itemBuilder: (_, i) {
                    final m = models[i];
                    final isSelected = _selection.containsKey(m.key);
                    final chosenCount = _selection[m.key]?.length ?? 0;
                    final nozzlesSummary = m.presets
                        .map(
                          (p) =>
                              PrinterModelGroup.formatNozzleDiameter(p.nozzle),
                        )
                        .toSet()
                        .join(', ');
                    return CheckboxListTile(
                      value: isSelected,
                      activeColor: _wizardAccent,
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: (_) => _toggleModel(m),
                      title: Text(
                        m.modelName,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: Text(
                        context.tr('{0} · {1} mm · Nozzles: {2}', [
                          m.vendorDisplayName,
                          '${m.primary.bed.toStringAsFixed(0)} × ${m.primary.depth.toStringAsFixed(0)} × ${m.primary.height.toStringAsFixed(0)}',
                          nozzlesSummary,
                        ]),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.white60,
                        ),
                      ),
                      secondary: isSelected
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: _wizardAccent.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _wizardAccent),
                              ),
                              child: Text(
                                '$chosenCount/${m.presets.length}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          : null,
                    );
                  },
                ),
        ),
      ],
    );

    if (!wide) return content;

    return Row(
      children: [
        SizedBox(
          width: 230,
          child: Material(
            color: const Color(0xff292a2f),
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                _vendorTile(
                  value: _allVendors,
                  label: context.tr('All manufacturers'),
                  count: _selection.length,
                ),
                const Divider(height: 1, color: _wizardBorder),
                for (final v in _vendors)
                  _vendorTile(
                    value: v,
                    label: PrinterModelGroup.formatVendorName(v),
                    count: _selectedModelCountForVendor(v),
                  ),
              ],
            ),
          ),
        ),
        const VerticalDivider(width: 1, color: _wizardBorder),
        Expanded(child: content),
      ],
    );
  }

  Widget _vendorTile({
    required String value,
    required String label,
    required int count,
  }) {
    final selected = _selectedVendor == value;
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: _wizardAccent.withValues(alpha: 0.2),
      title: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? Colors.white : Colors.white70,
        ),
      ),
      trailing: count > 0
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: _wizardAccent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '$count',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            )
          : null,
      onTap: () => setState(() => _selectedVendor = value),
    );
  }

  Widget _buildNozzleStep() {
    final models = _selectedModels;
    final allSelectedPresets = _selectedPresets;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: models.isEmpty
              ? Center(
                  child: Text(
                    context.tr(
                      'No printer models selected. Go back to pick at least one model.',
                    ),
                    style: TextStyle(color: Colors.white60),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: models.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) {
                    final model = models[i];
                    final chosen = _selection[model.key] ?? const <String>{};
                    final missingNozzle = chosen.isEmpty;
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xff26272c),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: missingNozzle
                              ? const Color(0xffe57373)
                              : _wizardBorder,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(
                                Icons.print_outlined,
                                size: 20,
                                color: _wizardAccent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      model.modelName,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${model.vendorDisplayName} · ${model.primary.bed.toStringAsFixed(0)} × ${model.primary.depth.toStringAsFixed(0)} × ${model.primary.height.toStringAsFixed(0)} mm · ${model.primary.extruders == 1 ? context.tr('1 extruder') : context.tr('{0} extruders', [model.primary.extruders])}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white60,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (model.presets.length > 1 &&
                                  chosen.length < model.presets.length)
                                TextButton(
                                  onPressed: () => _selectAllNozzles(model),
                                  child: Text(context.tr('Select all')),
                                ),
                              IconButton(
                                tooltip: context.tr('Remove {0}', [
                                  model.modelName,
                                ]),
                                onPressed: () => _removeModel(model),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 20,
                                  color: Colors.white60,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final preset in model.presets)
                                FilterChip(
                                  key: Key('wizard-nozzle-${preset.id}'),
                                  selected: chosen.contains(preset.id),
                                  selectedColor: _wizardAccent,
                                  checkmarkColor: Colors.white,
                                  label: Text(model.nozzleLabel(preset)),
                                  onSelected: (_) =>
                                      _toggleNozzle(model, preset),
                                ),
                            ],
                          ),
                          if (missingNozzle) ...[
                            const SizedBox(height: 8),
                            Text(
                              context.tr(
                                'Select at least one nozzle diameter or remove this model.',
                              ),
                              style: TextStyle(
                                fontSize: 12,
                                color: Color(0xffef9a9a),
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (allSelectedPresets.length > 1) ...[
          const Divider(height: 1, color: _wizardBorder),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: DropdownButtonFormField<String>(
              key: const Key('wizard-default-printer'),
              initialValue:
                  allSelectedPresets.any((p) => p.id == _activePresetId)
                  ? _activePresetId
                  : allSelectedPresets.first.id,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: context.tr('Default active printer'),
                prefixIcon: Icon(Icons.star_outline),
              ),
              items: [
                for (final p in allSelectedPresets)
                  DropdownMenuItem(
                    value: p.id,
                    child: Text(p.presetName, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _activePresetId = v);
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFooter(bool wide) {
    final modelCount = _selection.length;
    final nozzleCount = _selectedPresets.length;
    final summary = modelCount == 0
        ? context.tr('Select at least one printer model')
        : context.tr('Models: {0} · Nozzle presets: {1}', [
            modelCount,
            nozzleCount,
          ]);

    final leadingButton = _step == 0
        ? TextButton(
            onPressed: widget.firstRun
                ? _skipWithDefault
                : () => Navigator.of(context).pop(),
            child: Text(
              widget.firstRun
                  ? context.tr('Skip (use default)')
                  : context.tr('Cancel'),
            ),
          )
        : OutlinedButton.icon(
            onPressed: () => setState(() => _step = 0),
            icon: const Icon(Icons.arrow_back, size: 18),
            label: Text(context.tr('Back')),
          );

    final primaryButton = _step == 0
        ? FilledButton.icon(
            key: const Key('wizard-next'),
            onPressed: modelCount > 0 ? () => setState(() => _step = 1) : null,
            icon: const Icon(Icons.arrow_forward, size: 18),
            label: Text(context.tr('Next: Nozzles')),
          )
        : FilledButton.icon(
            key: const Key('wizard-finish'),
            onPressed: _everySelectedModelHasNozzle ? _finish : null,
            icon: const Icon(Icons.check, size: 18),
            label: Text(context.tr('Finish')),
          );

    return Container(
      color: _wizardHeader,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: wide
          ? Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(flex: 3, child: leadingButton),
                const SizedBox(width: 12),
                Expanded(
                  flex: 4,
                  child: Text(
                    summary,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(flex: 3, child: primaryButton),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  summary,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  spacing: 8,
                  children: [leadingButton, primaryButton],
                ),
              ],
            ),
    );
  }
}
