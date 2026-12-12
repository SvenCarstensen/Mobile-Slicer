part of 'studio_screen.dart';

extension _DesktopToolbarDialogs on _StudioScreenState {
  Future<void> _variableLayerHeightDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    final hasProfile = obj.layerProfile.isNotEmpty || obj.layerRanges.isNotEmpty;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Variable layer height'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Configure adaptive or manual Z-range layer heights for "${obj.name}".',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, 'adaptive'),
                icon: const Icon(Icons.auto_graph, size: 18),
                label: const Text('Adaptive layer height …'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.pop(ctx, 'ranges'),
                icon: const Icon(Icons.view_agenda_outlined, size: 18),
                label: Text(
                  obj.layerRanges.isEmpty
                      ? 'Manual height ranges …'
                      : 'Manual height ranges (${obj.layerRanges.length}) …',
                ),
              ),
              if (hasProfile) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => Navigator.pop(ctx, 'reset'),
                  icon: const Icon(Icons.restart_alt, size: 18),
                  label: const Text('Reset layer height profile'),
                ),
              ],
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
    );
    if (!mounted || action == null) return;
    if (action == 'adaptive') await _adaptiveDialog();
    if (action == 'ranges') await _layerRanges();
    if (action == 'reset') c.resetLayerProfile();
  }

  Future<void> _layOnFaceDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lay on face'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Choose which face of "${obj.name}" rests flat on the build plate:',
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final entry in {
                    'bottom': 'Bottom (Z-)',
                    'top': 'Top (Z+)',
                    'front': 'Front (Y-)',
                    'back': 'Back (Y+)',
                    'left': 'Left (X-)',
                    'right': 'Right (X+)',
                  }.entries)
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, entry.key),
                      child: Text(entry.value),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'ground'),
                    icon: const Icon(Icons.vertical_align_bottom, size: 16),
                    label: const Text('Drop to bed'),
                  ),
                  FilledButton.icon(
                    onPressed: c.canAutoOrient
                        ? () => Navigator.pop(ctx, 'auto')
                        : null,
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('Auto orient'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'ground') {
      c.ground();
    } else if (choice == 'auto') {
      await c.autoOrient();
    } else {
      c.layOnFace(choice);
    }
  }

  Future<void> _meshBooleanDialog() async {
    final object = c.selection;
    if (object == null) return;
    final choices = c.plateObjects
        .where((o) => o.id != object.id && o.parentId == null)
        .toList();
    if (choices.isEmpty) {
      c.error = 'Mesh Boolean requires a second object on the build plate.';
      c.notifyListeners();
      return;
    }
    var op = 'union';
    var otherId =
        choices
            .where((o) => c.selectedIds.contains(o.id))
            .firstOrNull
            ?.id ??
        choices.first.id;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Mesh Boolean'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Primary object: ${object.name}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: op,
                  decoration: const InputDecoration(labelText: 'Operation'),
                  items: const [
                    DropdownMenuItem(value: 'union', child: Text('Union (A + B)')),
                    DropdownMenuItem(
                      value: 'difference',
                      child: Text('Difference (A − B)'),
                    ),
                    DropdownMenuItem(
                      value: 'intersection',
                      child: Text('Intersection (A ∩ B)'),
                    ),
                  ],
                  onChanged: (v) => set(() => op = v!),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: otherId,
                  decoration: const InputDecoration(labelText: 'Second object (B)'),
                  items: choices
                      .map(
                        (o) => DropdownMenuItem(
                          value: o.id,
                          child: Text(o.name, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => set(() => otherId = v!),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    if (apply == true && mounted) {
      await c.geometryAction(op, otherId: otherId);
    }
  }

  Future<void> _textureDisplacementDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    var mode = c.setting('fuzzy_skin', perObject: true);
    if (!['none', 'external', 'all', 'allwalls'].contains(mode)) mode = 'none';
    final thickness = TextEditingController(
      text: c.setting('fuzzy_skin_thickness', perObject: true).isEmpty
          ? '0.3'
          : c.setting('fuzzy_skin_thickness', perObject: true),
    );
    final distance = TextEditingController(
      text: c.setting('fuzzy_skin_point_distance', perObject: true).isEmpty
          ? '0.8'
          : c.setting('fuzzy_skin_point_distance', perObject: true),
    );
    String? error;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Surface texture & displacement'),
          content: SizedBox(
            width: 430,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Configure fuzzy-skin surface displacement for "${obj.name}" or paint textured regions directly.',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: const InputDecoration(
                      labelText: 'Surface displacement mode',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'none', child: Text('None')),
                      DropdownMenuItem(
                        value: 'external',
                        child: Text('Contour (outer wall)'),
                      ),
                      DropdownMenuItem(
                        value: 'allwalls',
                        child: Text('All walls'),
                      ),
                      DropdownMenuItem(
                        value: 'all',
                        child: Text('Contour and holes'),
                      ),
                    ],
                    onChanged: (v) => set(() => mode = v!),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: thickness,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Displacement amplitude / thickness (mm)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: distance,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Point distance (mm)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'paint'),
                        icon: const Icon(Icons.brush, size: 16),
                        label: const Text('Paint regions'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'volume'),
                        icon: const Icon(Icons.layers_outlined, size: 16),
                        label: const Text('Modifier volume'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'simplify'),
                        icon: const Icon(Icons.auto_fix_normal, size: 16),
                        label: const Text('Simplify mesh'),
                      ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: Colors.orange)),
                  ],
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
                final t = double.tryParse(thickness.text.replaceAll(',', '.'));
                final d = double.tryParse(distance.text.replaceAll(',', '.'));
                if (t == null || d == null || t <= 0 || d <= 0 || t > 5 || d > 20) {
                  set(() => error = 'Enter valid positive millimetre values.');
                  return;
                }
                Navigator.pop(ctx, 'apply');
              },
              child: const Text('Apply'),
            ),
          ],
        ),
      ),
    );
    final tStr = thickness.text.replaceAll(',', '.').trim();
    final dStr = distance.text.replaceAll(',', '.').trim();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    thickness.dispose();
    distance.dispose();
    if (!mounted || result == null) return;
    if (result == 'apply') {
      c.setSetting('fuzzy_skin', mode, perObject: true);
      c.setSetting('fuzzy_skin_thickness', tStr, perObject: true);
      c.setSetting('fuzzy_skin_point_distance', dStr, perObject: true);
    } else if (result == 'paint') {
      _togglePaintTool('fuzzy');
    } else if (result == 'volume') {
      await _volumeDialog();
    } else if (result == 'simplify') {
      await _simplifyDialog();
    }
  }

  Future<void> _measureDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    final others = c.plateObjects
        .where((o) => o.id != obj.id && o.parentId != obj.id)
        .toList();
    String? secondId =
        others.where((o) => c.selectedIds.contains(o.id)).firstOrNull?.id ??
        others.firstOrNull?.id;
    final b1 = obj.bounds;
    final dx1 = b1[3] - b1[0];
    final dy1 = b1[4] - b1[1];
    final dz1 = b1[5] - b1[2];
    final diag1 = math.sqrt(dx1 * dx1 + dy1 * dy1 + dz1 * dz1);
    final volCm3 = MeshData.signedVolumeMm3(obj.transformed()) / 1000.0;

    Widget metric(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xffefeff0),
            ),
          ),
        ],
      ),
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final other = secondId == null
              ? null
              : others.where((o) => o.id == secondId).firstOrNull;
          double? centerDist, gapX, gapY, gapZ, minGap;
          if (other != null) {
            final b2 = other.bounds;
            final cx1 = (b1[0] + b1[3]) / 2, cy1 = (b1[1] + b1[4]) / 2, cz1 = (b1[2] + b1[5]) / 2;
            final cx2 = (b2[0] + b2[3]) / 2, cy2 = (b2[1] + b2[4]) / 2, cz2 = (b2[2] + b2[5]) / 2;
            centerDist = math.sqrt(
              math.pow(cx2 - cx1, 2) + math.pow(cy2 - cy1, 2) + math.pow(cz2 - cz1, 2),
            );
            gapX = math.max(0.0, math.max(b1[0] - b2[3], b2[0] - b1[3]));
            gapY = math.max(0.0, math.max(b1[1] - b2[4], b2[1] - b1[4]));
            gapZ = math.max(0.0, math.max(b1[2] - b2[5], b2[2] - b1[5]));
            minGap = math.sqrt(gapX * gapX + gapY * gapY + gapZ * gapZ);
          }
          return AlertDialog(
            title: const Text('Measure'),
            content: SizedBox(
              width: 420,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      obj.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: orcaAccent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    metric(
                      'Size (X × Y × Z)',
                      '${dx1.toStringAsFixed(2)} × ${dy1.toStringAsFixed(2)} × ${dz1.toStringAsFixed(2)} mm',
                    ),
                    metric('Bounding diagonal', '${diag1.toStringAsFixed(2)} mm'),
                    metric(
                      'Center (X, Y, Z)',
                      '${((b1[0] + b1[3]) / 2).toStringAsFixed(2)}, ${((b1[1] + b1[4]) / 2).toStringAsFixed(2)}, ${((b1[2] + b1[5]) / 2).toStringAsFixed(2)} mm',
                    ),
                    metric(
                      'Z range',
                      '${b1[2].toStringAsFixed(2)} .. ${b1[5].toStringAsFixed(2)} mm',
                    ),
                    metric('Estimated volume', '${volCm3.toStringAsFixed(2)} cm³'),
                    metric('Triangles', '${obj.mesh.triangleCount}'),
                    if (others.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      const Divider(height: 1),
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String>(
                        initialValue: secondId,
                        decoration: const InputDecoration(
                          labelText: 'Measure distance to',
                        ),
                        items: others
                            .map(
                              (o) => DropdownMenuItem(
                                value: o.id,
                                child: Text(o.name, overflow: TextOverflow.ellipsis),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => set(() => secondId = v),
                      ),
                      if (centerDist != null && minGap != null) ...[
                        const SizedBox(height: 8),
                        metric(
                          'Center-to-center distance',
                          '${centerDist.toStringAsFixed(2)} mm',
                        ),
                        metric(
                          'Minimum bounding gap',
                          minGap == 0
                              ? '0.00 mm (touching / overlapping)'
                              : '${minGap.toStringAsFixed(2)} mm',
                        ),
                        metric(
                          'Axis clearance (X / Y / Z)',
                          '${gapX!.toStringAsFixed(2)} / ${gapY!.toStringAsFixed(2)} / ${gapZ!.toStringAsFixed(2)} mm',
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _assembleDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    final others = c.plateObjects
        .where((o) => o.id != obj.id && o.parentId == null)
        .toList();
    var targetId =
        others.where((o) => c.selectedIds.contains(o.id)).firstOrNull?.id ??
        others.firstOrNull?.id;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Assemble'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Selected: ${obj.name}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                if (others.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: targetId,
                    decoration: const InputDecoration(
                      labelText: 'Base object for stacking',
                    ),
                    items: others
                        .map(
                          (o) => DropdownMenuItem(
                            value: o.id,
                            child: Text(o.name, overflow: TextOverflow.ellipsis),
                          ),
                        )
                        .toList(),
                    onChanged: (v) => set(() => targetId = v),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: targetId == null
                        ? null
                        : () => Navigator.pop(ctx, 'stack'),
                    icon: const Icon(Icons.layers, size: 17),
                    label: const Text('Stack selected on top of base'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(ctx, 'align'),
                    icon: const Icon(Icons.align_horizontal_center, size: 17),
                    label: const Text('Align & distribute …'),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, 'center'),
                      child: const Text('Center on plate'),
                    ),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, 'fit'),
                      child: const Text('Fit to plate'),
                    ),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, 'mirror'),
                      child: const Text('Mirror X'),
                    ),
                    OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, 'volume'),
                      child: const Text('Add / edit volume'),
                    ),
                  ],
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
    if (!mounted || action == null) return;
    switch (action) {
      case 'stack':
        if (targetId != null) c.stackObjects(targetId!, obj.id);
      case 'align':
        await _alignDialog();
      case 'center':
        c.centerSelection();
      case 'fit':
        c.fitSelection();
      case 'mirror':
        c.mirror(0);
      case 'volume':
        await _volumeDialog();
    }
  }

  Future<void> _brimEarsDialog() async {
    final obj = c.selection;
    if (obj == null) return;
    final firstLayer =
        double.tryParse(c.setting('initial_layer_print_height')) ?? 0.2;
    final diameter = TextEditingController(text: '16');
    final height = TextEditingController(text: firstLayer.toStringAsFixed(2));
    final corners = <String>{'fl', 'fr', 'bl', 'br'};
    String? error;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Brim ears'),
          content: SizedBox(
            width: 410,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Attach thin helper discs at the bottom corners of "${obj.name}" to prevent warping.',
                    style: const TextStyle(fontSize: 12, color: Colors.white70),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: diameter,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Brim ear diameter (mm)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: height,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Brim ear height (mm)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Corners',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final e in {
                        'fl': 'Front-left',
                        'fr': 'Front-right',
                        'bl': 'Back-left',
                        'br': 'Back-right',
                      }.entries)
                        FilterChip(
                          label: Text(e.value),
                          selected: corners.contains(e.key),
                          onSelected: (v) => set(() {
                            if (v) {
                              corners.add(e.key);
                            } else {
                              corners.remove(e.key);
                            }
                          }),
                        ),
                    ],
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(error!, style: const TextStyle(color: Colors.orange)),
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
              onPressed: () {
                final d = double.tryParse(diameter.text.replaceAll(',', '.'));
                final h = double.tryParse(height.text.replaceAll(',', '.'));
                if (d == null || h == null || d < 2 || d > 80 || h < 0.05 || h > 5) {
                  set(() => error = 'Enter diameter (2–80 mm) and height (0.05–5 mm).');
                  return;
                }
                if (corners.isEmpty) {
                  set(() => error = 'Select at least one corner.');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Add brim ears'),
            ),
          ],
        ),
      ),
    );
    final dVal = double.tryParse(diameter.text.replaceAll(',', '.'));
    final hVal = double.tryParse(height.text.replaceAll(',', '.'));
    await Future<void>.delayed(const Duration(milliseconds: 250));
    diameter.dispose();
    height.dispose();
    if (apply == true && dVal != null && hVal != null && mounted) {
      c.addBrimEars(diameter: dVal, height: hVal, corners: corners);
    }
  }
}
