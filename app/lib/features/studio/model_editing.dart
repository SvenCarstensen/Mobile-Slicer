part of 'studio_screen.dart';

extension _ModelEditing on _StudioScreenState {
  Widget _paintBar() => ColoredBox(
    color: panelColor,
    child: SingleChildScrollView(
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
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: c.busy
                  ? null
                  : (v) => c.configurePaint(tool: v, value: 1),
            ),
            const SizedBox(width: 12),
            if (c.paintTool == 'material') ...[
              ChoiceChip(
                label: const Text('Eraser', style: TextStyle(fontSize: 11)),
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
                    onTap: c.busy
                        ? null
                        : () => c.configurePaint(value: i + 1),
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
                  tooltip: 'Add filament',
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  onPressed: c.busy ? null : () => c.addQuickFilament(),
                  icon: const Icon(Icons.add_circle_outline),
                ),
            ] else
              DropdownButton<int>(
                value: c.paintValue.clamp(0, 2),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Eraser')),
                  DropdownMenuItem(value: 1, child: Text('Enforce')),
                  DropdownMenuItem(value: 2, child: Text('Block')),
                ],
                onChanged: c.busy ? null : (v) => c.configurePaint(value: v),
              ),
            SizedBox(
              width: 180,
              child: Slider(
                value: c.brushRadius,
                min: .5,
                max: 30,
                onChanged: c.busy ? null : (v) => c.configurePaint(radius: v),
              ),
            ),
            Text('${c.brushRadius.toStringAsFixed(1)} mm'),
            const SizedBox(width: 16),
            const Text('Facet brush · Two fingers: view'),
            const SizedBox(width: 12),
            TextButton(
              onPressed: c.selection == null || c.busy ? null : c.clearPaint,
              child: const Text('Clear painting'),
            ),
            IconButton(
              tooltip: 'Finish painting',
              onPressed: () => c.configurePaint(tool: 'none'),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      ),
    ),
  );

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
            editing ? 'Edit additional volume' : 'Add additional volume',
          ),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    items: [
                      for (final e in StudioController.volumeLabels.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: (v) => set(() => kind = v!),
                  ),
                  if (!editing) ...[
                    DropdownButtonFormField<String>(
                      initialValue: shape,
                      items: [
                        for (final e in {
                          'cube': 'Cube',
                          'sphere': 'Sphere',
                          'cylinder': 'Cylinder',
                        }.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => set(() => shape = v!),
                    ),
                    TextField(
                      controller: size,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Width / diameter (mm)',
                      ),
                    ),
                    TextField(
                      controller: height,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Height (mm)',
                      ),
                    ),
                  ],
                  if (kind == 'modifier') ...[
                    TextField(
                      controller: infill,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Infill density (%)',
                      ),
                    ),
                    TextField(
                      controller: walls,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Wall loops',
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  const Text(
                    'Use the model handles to adjust position, rotation, and size afterward. More local settings are available under “Object”.',
                  ),
                  if (error != null)
                    Text(error!, style: const TextStyle(color: Colors.orange)),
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
              child: const Text('Apply'),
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
    return Material(
      color: const Color(0xff30363b),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text(
              'Cut plane',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            ChoiceChip(
              label: const Text('Move plane'),
              selected: plane.tool == 'move',
              onSelected: c.busy ? null : (_) => c.setCutTool('move'),
            ),
            ChoiceChip(
              label: const Text('Tilt plane'),
              selected: plane.tool == 'rotate',
              onSelected: c.busy ? null : (_) => c.setCutTool('rotate'),
            ),
            DropdownButton<String>(
              value: plane.connectorType,
              items: const [
                DropdownMenuItem(value: 'none', child: Text('No connectors')),
                DropdownMenuItem(value: 'dowel', child: Text('Dowels')),
                DropdownMenuItem(value: 'dovetail', child: Text('Dovetail')),
              ],
              onChanged: c.busy ? null : (v) => c.setCutConnectorType(v!),
            ),
            ChoiceChip(
              label: const Text('Position connectors'),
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
                    DropdownMenuItem(value: i, child: Text('Dowel ${i + 1}')),
                ],
                onChanged: c.busy ? null : (i) => c.selectCutConnector(i!),
              ),
              IconButton(
                tooltip: 'Add dowel',
                icon: const Icon(Icons.add_circle_outline),
                onPressed: c.busy || plane.connectorPositions.length >= 16
                    ? null
                    : c.addCutConnector,
              ),
              IconButton(
                tooltip: 'Remove selected dowel',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: c.busy || plane.connectorPositions.length < 2
                    ? null
                    : c.removeCutConnector,
              ),
            ],
            TextButton.icon(
              onPressed: c.busy ? null : _advancedCutDialog,
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Cut options'),
            ),
            IconButton(
              tooltip: 'Reset cut plane',
              onPressed: c.busy ? null : c.resetCutPlane,
              icon: const Icon(Icons.restart_alt),
            ),
            TextButton(
              onPressed: c.busy ? null : c.cancelCut,
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed:
                  c.busy || !plane.intersects || plane.connectorIssue != null
                  ? null
                  : c.applyCut,
              icon: const Icon(Icons.content_cut, size: 18),
              label: const Text('Cut'),
            ),
            Text(
              plane.connectorIssue ??
                  (!plane.intersects
                      ? 'Cut plane outside the model'
                      : plane.tool == 'connector'
                      ? 'Drag markers · U/V: axis handles · ${plane.connectorType == 'dovetail' ? 'Orange: rotate direction' : 'Tap a dowel to select'}'
                      : 'Drag handles · Blue: upper half · Orange: lower half · Z ${plane.origin[2].toStringAsFixed(2)} mm'),
              style: TextStyle(
                fontSize: 12,
                color: plane.intersects && plane.connectorIssue == null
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
          title: const Text('Cut options'),
          content: SizedBox(
            width: 470,
            height: 520,
            child: ListView(
              children: [
                const Text(
                  'Preview position and tilt. The handles move only the plane; the cut is applied on the build plate afterward.',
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
                        0: 'Plane height (mm)',
                        1: 'Tilt X (°)',
                        2: 'Tilt Y (°)',
                        11: 'Position X (mm)',
                        12: 'Position Y (mm)',
                      }[i],
                    ),
                  ),
                CheckboxListTile(
                  value: lower,
                  onChanged: (v) => set(() => lower = v!),
                  title: const Text('Keep lower half'),
                ),
                CheckboxListTile(
                  value: upper,
                  onChanged: (v) => set(() => upper = v!),
                  title: const Text('Keep upper half'),
                ),
                CheckboxListTile(
                  value: flat,
                  onChanged: (v) => set(() => flat = v!),
                  title: const Text('Lay on cut faces'),
                ),
                DropdownButtonFormField<String>(
                  initialValue: connection,
                  decoration: const InputDecoration(labelText: 'Connector'),
                  items: const [
                    DropdownMenuItem(
                      value: 'none',
                      child: Text('No connectors'),
                    ),
                    DropdownMenuItem(
                      value: 'dowel',
                      child: Text('Dowel with sockets'),
                    ),
                    DropdownMenuItem(
                      value: 'dovetail',
                      child: Text('Dovetail'),
                    ),
                  ],
                  onChanged: (v) => set(() => connection = v!),
                ),
                if (connection == 'dovetail')
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Through dovetail joint: slide the halves together from the side. Width refers to the narrow side; height covers the entire joint.',
                    ),
                  ),
                if (connection == 'dowel')
                  Text(
                    'Position of dowel ${draft.activeConnector + 1}; other dowels are preserved.',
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
                              ? 'Narrow width (mm)'
                              : 'Dowel diameter (mm)',
                          4: connection == 'dovetail'
                              ? 'Connector height (mm)'
                              : 'Insertion depth per half (mm)',
                          5: connection == 'dovetail'
                              ? 'Width clearance (mm)'
                              : 'Diameter clearance (mm)',
                          6: 'Connector X on plane (mm)',
                          7: 'Connector Y on plane (mm)',
                          8: 'Flank angle (30–80°)',
                          9: 'Orientation on plane (°)',
                          10: 'Depth clearance (mm)',
                        }[i],
                      ),
                    ),
                const Text(
                  'Arrange the parts after cutting. Painting and layer height profiles are reset for the new geometry; Undo restores the original.',
                ),
                if (error != null)
                  Text(error!, style: const TextStyle(color: Colors.orange)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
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
              child: const Text('Apply'),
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
