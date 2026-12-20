part of 'studio_screen.dart';

extension _ModelEditing on _StudioScreenState {
  Widget _paintBar() => ColoredBox(
    color: studioPanel,
    child: Column(
      children: [
        Row(
          children: [
            Expanded(child: _paintModeControls()),
            IconButton(
              tooltip: context.tr('Finish painting'),
              onPressed: () => c.configurePaint(tool: 'none'),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        _paintSelectionControls(),
      ],
    ),
  );

  Widget _paintModeControls() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          const Icon(Icons.brush),
          const SizedBox(width: 12),
          DropdownButton<String>(
            value: c.paintTool,
            items: [
              for (final e in {
                'material': 'Filament',
                'support': 'Supports',
                'seam': 'Seam',
                'fuzzy': 'Fuzzy Skin',
              }.entries)
                DropdownMenuItem(
                  value: e.key,
                  child: Text(context.tr(e.value)),
                ),
            ],
            onChanged: c.busy
                ? null
                : (v) => c.configurePaint(tool: v, value: 1),
          ),
          const SizedBox(width: 12),
          if (c.paintTool == 'material') ...[
            ChoiceChip(
              label: Text(
                context.tr('Eraser'),
                style: const TextStyle(fontSize: 11),
              ),
              selected: c.paintValue == 0,
              visualDensity: VisualDensity.compact,
              onSelected: c.busy ? null : (_) => c.configurePaint(value: 0),
            ),
            const SizedBox(width: 6),
            for (var i = 0; i < c.filamentNames.length; i++) ...[
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: InkWell(
                  key: Key('paint-filament-${i + 1}'),
                  borderRadius: BorderRadius.circular(4),
                  onTap: c.busy ? null : () => c.configurePaint(value: i + 1),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: c.filamentColors[i],
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: c.paintValue == i + 1
                            ? Colors.white
                            : Colors.white24,
                        width: c.paintValue == i + 1 ? 2.2 : 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          c.filamentIsMixedFlags[i]
                              ? 'M'
                              : c.isMultiExtruder
                              ? '${i + 1} · ${c.toolheadLabelForSlot(i, compact: true)}'
                              : '${i + 1}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: FilamentPalette.contrastText(
                              c.filamentColors[i],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (c.isDynamicMultiMaterial && c.filamentNames.length < 16)
              IconButton(
                tooltip: context.tr('Add filament'),
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                onPressed: c.busy ? null : () => c.addQuickFilament(),
                icon: const Icon(Icons.add_circle_outline),
              ),
          ] else
            DropdownButton<int>(
              value: c.paintValue.clamp(0, 2),
              items: [
                DropdownMenuItem(value: 0, child: Text(context.tr('Eraser'))),
                DropdownMenuItem(value: 1, child: Text(context.tr('Enforce'))),
                DropdownMenuItem(value: 2, child: Text(context.tr('Block'))),
              ],
              onChanged: c.busy ? null : (v) => c.configurePaint(value: v),
            ),
          const SizedBox(width: 12),
          TextButton(
            onPressed: c.selection == null || c.busy ? null : c.clearPaint,
            child: Text(context.tr('Clear painting')),
          ),
        ],
      ),
    ),
  );

  Widget _paintSelectionControls() {
    final mode = c.paintSelection;
    final heights = c.paintHeights;
    String millimeters(double value) => '${value.toStringAsFixed(1)} mm';
    String degrees(double value) => '${value.round()}°';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          DropdownButton<PaintSelection>(
            key: const Key('paint-selection'),
            value: mode,
            items: [
              for (final (option, label) in [
                (PaintSelection.brush, context.tr('Brush')),
                (PaintSelection.smartFill, context.tr('Smart Fill')),
                (PaintSelection.bucket, context.tr('Paint Bucket')),
                (PaintSelection.heightRange, context.tr('Height Range')),
              ])
                DropdownMenuItem(value: option, child: Text(label)),
            ],
            onChanged: c.busy ? null : (v) => c.configurePaint(selection: v),
          ),
          if (mode == PaintSelection.brush) ...[
            SizedBox(
              width: 180,
              child: Slider(
                value: c.brushRadius,
                min: .5,
                max: 30,
                semanticFormatterCallback: millimeters,
                onChanged: c.busy ? null : (v) => c.configurePaint(radius: v),
              ),
            ),
            Text(millimeters(c.brushRadius)),
          ],
          if (mode == PaintSelection.smartFill) ...[
            Semantics(
              label: context.tr('Smart Fill angle'),
              child: SizedBox(
                width: 180,
                child: Slider(
                  key: const Key('smart-fill-angle'),
                  value: c.smartFillAngle,
                  max: 180,
                  divisions: 180,
                  label: degrees(c.smartFillAngle),
                  semanticFormatterCallback: degrees,
                  onChanged: c.busy ? null : (v) => c.configurePaint(angle: v),
                ),
              ),
            ),
            Text(degrees(c.smartFillAngle)),
          ],
          if (mode == PaintSelection.heightRange) ...[
            Semantics(
              label: context.tr('Height range above the build plate'),
              child: SizedBox(
                width: 180,
                child: RangeSlider(
                  key: const Key('paint-height-range'),
                  values: RangeValues(heights.start, heights.end),
                  max: c.paintHeightLimit,
                  labels: RangeLabels(
                    millimeters(heights.start),
                    millimeters(heights.end),
                  ),
                  semanticFormatterCallback: millimeters,
                  onChanged: c.busy
                      ? null
                      : (v) => c.configurePaint(
                          heights: (start: v.start, end: v.end),
                        ),
                ),
              ),
            ),
            Text(
              '${heights.start.toStringAsFixed(1)}–${millimeters(heights.end)}',
            ),
          ],
          const SizedBox(width: 16),
          Text(
            mode == PaintSelection.brush
                ? context.tr('Facet brush · Two fingers: view')
                : context.tr('Tap a facet · Two fingers: view'),
          ),
        ],
      ),
    );
  }

  Future<void> _volumeDialog() async {
    final object = c.selection;
    if (object == null) return;
    final editing = object.parentId != null;
    var kind = editing ? object.volumeType : 'modifier', shape = 'cube';
    final size = TextEditingController(text: '10'),
        height = TextEditingController(text: '10');
    final infill = TextEditingController(
      text:
          object.overrides['sparse_infill_density']?.replaceAll('%', '') ??
          '50',
    );
    final walls = TextEditingController(
      text: object.overrides['wall_loops'] ?? '3',
    );
    String? error;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(
            editing
                ? context.tr('Edit additional volume')
                : context.tr('Add additional volume'),
          ),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    isExpanded: true,
                    items: [
                      for (final e in StudioController.volumeLabels.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Text(context.tr(e.value)),
                        ),
                    ],
                    onChanged: (v) => set(() => kind = v!),
                  ),
                  if (!editing) ...[
                    DropdownButtonFormField<String>(
                      initialValue: shape,
                      isExpanded: true,
                      items: [
                        for (final e in {
                          'cube': 'Cube',
                          'sphere': 'Sphere',
                          'cylinder': 'Cylinder',
                        }.entries)
                          DropdownMenuItem(
                            value: e.key,
                            child: Text(context.tr(e.value)),
                          ),
                      ],
                      onChanged: (v) => set(() => shape = v!),
                    ),
                    TextField(
                      controller: size,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr('Width / diameter (mm)'),
                      ),
                    ),
                    TextField(
                      controller: height,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: context.tr('Height (mm)'),
                      ),
                    ),
                  ],
                  if (kind == 'modifier') ...[
                    TextField(
                      controller: infill,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.tr('Infill density (%)'),
                      ),
                    ),
                    TextField(
                      controller: walls,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: context.tr('Wall loops'),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                      'Use the model handles to adjust position, rotation, and size afterward. More local settings are available under “Object”.',
                    ),
                  ),
                  if (error != null)
                    Text(
                      context.tr(error!),
                      style: const TextStyle(color: Colors.orange),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            FilledButton(
              onPressed: () {
                final a = double.tryParse(size.text.replaceAll(',', '.')),
                    b = double.tryParse(height.text.replaceAll(',', '.')),
                    density = double.tryParse(infill.text.replaceAll(',', '.')),
                    count = int.tryParse(walls.text);
                if (a == null ||
                    b == null ||
                    !a.isFinite ||
                    !b.isFinite ||
                    a < .1 ||
                    b < .1 ||
                    a > 1000 ||
                    b > 1000 ||
                    (kind == 'modifier' &&
                        (density == null ||
                            !density.isFinite ||
                            density < 0 ||
                            density > 100 ||
                            count == null ||
                            count < 0 ||
                            count > 100))) {
                  set(() => error = 'Enter valid values.');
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
    if (apply == true && mounted) {
      if (editing) {
        c.changeVolumeType(kind);
      } else {
        await c.addVolume(
          kind,
          shape: shape,
          size: double.parse(size.text.replaceAll(',', '.')),
          height: double.parse(height.text.replaceAll(',', '.')),
        );
      }
      if (c.error == null && kind == 'modifier') {
        c.setSetting(
          'sparse_infill_density',
          '${infill.text.replaceAll(',', '.')}%',
          perObject: true,
        );
        c.setSetting('wall_loops', walls.text, perObject: true);
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    for (final controller in [size, height, infill, walls]) {
      controller.dispose();
    }
  }

  Widget _cutBar() {
    final plane = c.cutPlane!;
    final connectorIssue = plane.connectorIssue;
    return Material(
      color: const Color(0xff30363b),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              context.tr('Cut plane'),
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ChoiceChip(
              label: Text(context.tr('Move plane')),
              selected: plane.tool == 'move',
              onSelected: c.busy ? null : (_) => c.setCutTool('move'),
            ),
            ChoiceChip(
              label: Text(context.tr('Tilt plane')),
              selected: plane.tool == 'rotate',
              onSelected: c.busy ? null : (_) => c.setCutTool('rotate'),
            ),
            DropdownButton<String>(
              value: plane.connectorType,
              items: [
                DropdownMenuItem(
                  value: 'none',
                  child: Text(context.tr('No connectors')),
                ),
                DropdownMenuItem(
                  value: 'dowel',
                  child: Text(context.tr('Dowels')),
                ),
                DropdownMenuItem(
                  value: 'dovetail',
                  child: Text(context.tr('Dovetail')),
                ),
              ],
              onChanged: c.busy ? null : (v) => c.setCutConnectorType(v!),
            ),
            ChoiceChip(
              label: Text(context.tr('Position connectors')),
              selected: plane.tool == 'connector',
              onSelected: c.busy || plane.connectorType == 'none'
                  ? null
                  : (_) => c.setCutTool('connector'),
            ),
            if (plane.connectorType == 'dowel') ...[
              DropdownButton<int>(
                value: plane.activeConnector,
                items: [
                  for (var i = 0; i < plane.connectorPositions.length; i++)
                    DropdownMenuItem(
                      value: i,
                      child: Text(context.tr('Dowel {0}', [i + 1])),
                    ),
                ],
                onChanged: c.busy ? null : (i) => c.selectCutConnector(i!),
              ),
              IconButton(
                tooltip: context.tr('Add dowel'),
                icon: const Icon(Icons.add_circle_outline),
                onPressed: c.busy || plane.connectorPositions.length >= 16
                    ? null
                    : c.addCutConnector,
              ),
              IconButton(
                tooltip: context.tr('Remove selected dowel'),
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: c.busy || plane.connectorPositions.length < 2
                    ? null
                    : c.removeCutConnector,
              ),
            ],
            TextButton.icon(
              onPressed: c.busy ? null : _advancedCutDialog,
              icon: const Icon(Icons.tune, size: 18),
              label: Text(context.tr('Cut options')),
            ),
            IconButton(
              tooltip: context.tr('Reset cut plane'),
              onPressed: c.busy ? null : c.resetCutPlane,
              icon: const Icon(Icons.restart_alt),
            ),
            TextButton(
              onPressed: c.busy ? null : c.cancelCut,
              child: Text(context.tr('Cancel')),
            ),
            FilledButton.icon(
              onPressed: c.busy || !plane.intersects || connectorIssue != null
                  ? null
                  : c.applyCut,
              icon: const Icon(Icons.content_cut, size: 18),
              label: Text(context.tr('Cut')),
            ),
            Text(
              connectorIssue != null
                  ? context.tr(connectorIssue)
                  : (!plane.intersects
                        ? context.tr('Cut plane outside the model')
                        : plane.tool == 'connector'
                        ? context.tr('Drag markers · U/V: axis handles · {0}', [
                            context.tr(
                              plane.connectorType == 'dovetail'
                                  ? 'Orange: rotate direction'
                                  : 'Tap a dowel to select',
                            ),
                          ])
                        : context.tr(
                            'Drag handles · Blue: upper half · Orange: lower half · Z {0} mm',
                            [plane.origin[2].toStringAsFixed(2)],
                          )),
              style: TextStyle(
                fontSize: 12,
                color: plane.intersects && connectorIssue == null
                    ? Colors.white70
                    : Colors.orangeAccent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _advancedCutDialog() async {
    final draft = c.cutPlane;
    if (draft == null) return;
    final options = draft.options;
    final angles = draft.angles;
    final connector = options['connectorType'] as String? ?? 'none';
    final values = [
      TextEditingController(text: draft.origin[2].toStringAsFixed(3)),
      TextEditingController(text: angles[0].toStringAsFixed(3)),
      TextEditingController(text: angles[1].toStringAsFixed(3)),
      TextEditingController(
        text:
            '${options[connector == 'dowel' ? 'connectorDiameter' : 'dovetailWidth'] ?? 4}',
      ),
      TextEditingController(
        text:
            '${options[connector == 'dowel' ? 'connectorDepth' : 'dovetailDepth'] ?? 4}',
      ),
      TextEditingController(text: '${options['connectorClearance'] ?? .2}'),
      TextEditingController(
        text: '${draft.connectorPositions[draft.activeConnector][0]}',
      ),
      TextEditingController(
        text: '${draft.connectorPositions[draft.activeConnector][1]}',
      ),
      TextEditingController(text: '${options['dovetailAngle'] ?? 60}'),
      TextEditingController(text: '${options['dovetailDirection'] ?? 0}'),
      TextEditingController(text: '${options['dovetailDepthClearance'] ?? .2}'),
      TextEditingController(text: draft.origin[0].toStringAsFixed(3)),
      TextEditingController(text: draft.origin[1].toStringAsFixed(3)),
    ];
    var lower = options['keepLower'] as bool? ?? true,
        upper = options['keepUpper'] as bool? ?? true,
        flat = options['layFlat'] as bool? ?? false;
    var connection = connector;
    String? error;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(context.tr('Cut options')),
          content: SizedBox(
            width: 470,
            height: 520,
            child: ListView(
              children: [
                Text(
                  context.tr(
                    'Preview position and tilt. The handles move only the plane; the cut is applied on the build plate afterward.',
                  ),
                ),
                for (final i in [11, 12, 0, 1, 2])
                  TextField(
                    controller: values[i],
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: true,
                    ),
                    decoration: InputDecoration(
                      labelText: {
                        0: context.tr('Plane height (mm)'),
                        1: context.tr('Tilt X (°)'),
                        2: context.tr('Tilt Y (°)'),
                        11: context.tr('Position X (mm)'),
                        12: context.tr('Position Y (mm)'),
                      }[i],
                    ),
                  ),
                CheckboxListTile(
                  value: lower,
                  onChanged: (v) => set(() => lower = v!),
                  title: Text(context.tr('Keep lower half')),
                ),
                CheckboxListTile(
                  value: upper,
                  onChanged: (v) => set(() => upper = v!),
                  title: Text(context.tr('Keep upper half')),
                ),
                CheckboxListTile(
                  value: flat,
                  onChanged: (v) => set(() => flat = v!),
                  title: Text(context.tr('Lay on cut faces')),
                ),
                DropdownButtonFormField<String>(
                  initialValue: connection,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: context.tr('Connector'),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'none',
                      child: Text(context.tr('No connectors')),
                    ),
                    DropdownMenuItem(
                      value: 'dowel',
                      child: Text(context.tr('Dowel with sockets')),
                    ),
                    DropdownMenuItem(
                      value: 'dovetail',
                      child: Text(context.tr('Dovetail')),
                    ),
                  ],
                  onChanged: (v) => set(() => connection = v!),
                ),
                if (connection == 'dovetail')
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      context.tr(
                        'Through dovetail joint: slide the halves together from the side. Width refers to the narrow side; height covers the entire joint.',
                      ),
                    ),
                  ),
                if (connection == 'dowel')
                  Text(
                    context.tr(
                      'Position of dowel {0}; other dowels are preserved.',
                      [draft.activeConnector + 1],
                    ),
                  ),
                if (connection != 'none')
                  for (final i in [
                    3,
                    4,
                    5,
                    6,
                    7,
                    if (connection == 'dovetail') ...[8, 9, 10],
                  ])
                    TextField(
                      controller: values[i],
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      decoration: InputDecoration(
                        labelText: {
                          3: connection == 'dovetail'
                              ? context.tr('Narrow width (mm)')
                              : context.tr('Dowel diameter (mm)'),
                          4: connection == 'dovetail'
                              ? context.tr('Connector height (mm)')
                              : context.tr('Insertion depth per half (mm)'),
                          5: connection == 'dovetail'
                              ? context.tr('Width clearance (mm)')
                              : context.tr('Diameter clearance (mm)'),
                          6: context.tr('Connector X on plane (mm)'),
                          7: context.tr('Connector Y on plane (mm)'),
                          8: context.tr('Flank angle (30–80°)'),
                          9: context.tr('Orientation on plane (°)'),
                          10: context.tr('Depth clearance (mm)'),
                        }[i],
                      ),
                    ),
                Text(
                  context.tr(
                    'Arrange the parts after cutting. Painting and layer height profiles are reset for the new geometry; Undo restores the original.',
                  ),
                ),
                if (error != null)
                  Text(
                    context.tr(error!),
                    style: const TextStyle(color: Colors.orange),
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
                final parsed = values
                    .map((c) => double.tryParse(c.text.replaceAll(',', '.')))
                    .toList();
                if (parsed.any((v) => v == null || !v.isFinite) ||
                    (!lower && !upper) ||
                    (connection != 'none' && (!lower || !upper))) {
                  set(
                    () => error =
                        'Enter valid values; connectors require both halves.',
                  );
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
    if (apply == true && mounted) {
      final v = values
              .map((c) => double.parse(c.text.replaceAll(',', '.')))
              .toList(),
          a = double.parse(values[1].text.replaceAll(',', '.')) * math.pi / 180,
          b = double.parse(values[2].text.replaceAll(',', '.')) * math.pi / 180;
      c.updateCutPlane(
        draft.id,
        draft.revision,
        draft.version,
        [v[11], v[12], v[0]],
        [math.sin(b) * math.cos(a), -math.sin(a), math.cos(b) * math.cos(a)],
        options: {
          ...draft.options,
          'keepLower': lower,
          'keepUpper': upper,
          'layFlat': flat,
          'connectorType': connection,
          if (connection == 'dowel') 'connectorDiameter': v[3],
          'dovetailWidth': v[3],
          'dovetailDepth': v[4],
          'dovetailAngle': v[8],
          'dovetailDirection': v[9],
          'dovetailDepthClearance': v[10],
          if (connection == 'dovetail') ...{
            'dovetailX': v[6],
            'dovetailY': v[7],
          },
          'connectorDepth': v[4],
          'connectorClearance': v[5],
          if (connection == 'dowel')
            'connectorPositions': [
              for (
                var i = 0;
                i <
                    (connector == 'dowel'
                        ? draft.connectorPositions.length
                        : 1);
                i++
              )
                if (i == (connector == 'dowel' ? draft.activeConnector : 0))
                  [v[6], v[7]]
                else
                  draft.connectorPositions[i],
            ],
        },
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    for (final controller in values) {
      controller.dispose();
    }
  }
}
