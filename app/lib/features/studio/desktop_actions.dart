part of 'studio_screen.dart';

extension _DesktopActions on _StudioScreenState {
  Widget _selectionTools() => PopupMenuButton<String>(
    tooltip: context.tr('Selection tools'),
    enabled: !c.busy,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
    icon: const Icon(Icons.more_horiz, size: 17),
    onSelected: (action) async {
      switch (action) {
        case 'copy':
          c.copySelection();
        case 'cut':
          c.copySelection(cut: true);
        case 'paste':
          c.pasteSelection();
        case 'all':
          c.selectAllOnPlate();
        case 'none':
          c.clearSelection();
        case 'center':
          c.centerSelection();
        case 'fit':
          c.fitSelection();
        case 'inch':
          c.scaleSelectionBy(25.4);
        case 'mm':
          c.scaleSelectionBy(1 / 25.4);
        case 'align':
          await _alignDialog();
        case 'plate':
          await _selectionPlateDialog();
      }
    },
    itemBuilder: (_) => [
      for (final entry in {
        'copy': 'Copy',
        'cut': 'Cut',
        'paste': 'Paste',
        'all': 'Select all',
        'none': 'Clear selection',
        'center': 'Center on plate',
        'fit': 'Fit to build volume',
        'align': 'Align and distribute …',
        'plate': 'Move to another plate …',
        'inch': 'Inches → Millimeters',
        'mm': 'Millimeters → Inches',
      }.entries)
        PopupMenuItem(
          value: entry.key,
          enabled: switch (entry.key) {
            'paste' => c.canPaste,
            'all' => c.plateObjects.isNotEmpty,
            'align' => c.selectedIds.length >= 2,
            'plate' => c.hasSelection && c.plates.length > 1,
            _ => c.hasSelection,
          },
          child: Text(context.tr(entry.value)),
        ),
    ],
  );

  Future<void> _alignDialog() async {
    var axis = 0, mode = 0;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(context.tr('Align {0} objects', [c.selectedIds.length])),
          content: SizedBox(
            width: 350,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: axis,
                    decoration: InputDecoration(
                      labelText: context.tr('Printer axis'),
                    ),
                    items: [
                      for (var i = 0; i < 3; i++)
                        DropdownMenuItem(
                          value: i,
                          child: Text(['X', 'Y', 'Z'][i]),
                        ),
                    ],
                    onChanged: (v) => set(() => axis = v!),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<int>(
                    initialValue: mode,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: context.tr('Alignment'),
                    ),
                    items: [
                      for (var i = 0; i < 4; i++)
                        DropdownMenuItem(
                          value: i,
                          enabled: i != 3 || c.selectedIds.length >= 3,
                          child: Text(
                            [
                              context.tr('Minimum edge'),
                              context.tr('Shared center'),
                              context.tr('Maximum edge'),
                              context.tr('Equal spacing'),
                            ][i],
                          ),
                        ),
                    ],
                    onChanged: (v) => set(() => mode = v!),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Apply')),
            ),
          ],
        ),
      ),
    );
    if (apply == true && mounted) {
      if (mode == 3) {
        c.distributeSelection(axis);
      } else {
        c.alignSelection(axis, mode - 1);
      }
    }
  }

  Future<void> _selectionPlateDialog() async {
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(context.tr('Target plate')),
        children: [
          for (var i = 0; i < c.plates.length; i++)
            if (i != c.activePlate)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, i),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(ctx.plateName(c.plates[i])),
                ),
              ),
        ],
      ),
    );
    if (target != null && mounted) c.moveSelectionToPlate(target);
  }

  Future<void> _adaptiveDialog() async {
    if (c.selection == null) return;
    var quality = .5, smoothing = 0.0;
    final profile = c.selection!.layerProfile;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(context.tr('Adaptive layer heights')),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr(
                      'Model geometry determines layer heights within the printer preset limits. Existing height ranges will be replaced.',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.tr('Quality / speed: {0} %', [
                      (quality * 100).round(),
                    ]),
                  ),
                  Slider(
                    value: quality,
                    divisions: 20,
                    onChanged: (v) => set(() => quality = v),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(child: Text(context.tr('Finer'))),
                      Flexible(
                        child: Text(
                          context.tr('Faster'),
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    context.tr('Smoothing radius: {0}', [smoothing.round()]),
                  ),
                  Slider(
                    value: smoothing,
                    min: 0,
                    max: 10,
                    divisions: 10,
                    onChanged: (v) => set(() => smoothing = v),
                  ),
                  if (profile.isNotEmpty) ...[
                    Text(
                      context.tr('Saved profile · Height → Layer thickness'),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 110,
                      width: 380,
                      child: CustomPaint(
                        painter: _LayerProfilePainter(profile),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.tr('Cancel')),
            ),
            if (profile.isNotEmpty || c.selection!.layerRanges.isNotEmpty)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'reset'),
                child: Text(context.tr('Reset')),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'apply'),
              child: Text(context.tr('Calculate')),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (result == 'reset') c.resetLayerProfile();
    if (result == 'apply') {
      await c.adaptiveLayers(quality: quality, smoothing: smoothing.round());
    }
  }

  Future<void> _simplifyDialog() async {
    final object = c.selection;
    if (object == null) return;
    final total = object.mesh.triangleCount;
    if (total <= 4) return;
    var percent = 50.0;
    final apply = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(context.tr('Simplify model')),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.tr('{0} triangles → {1} triangles (target)', [
                      total,
                      (total * percent / 100).round().clamp(4, total - 1),
                    ]),
                  ),
                  Slider(
                    value: percent,
                    min: 1,
                    max: 99,
                    divisions: 98,
                    onChanged: (v) => set(() => percent = v),
                  ),
                  Text(
                    context.tr(
                      'The surface may change. Undo restores the original geometry.',
                    ),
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
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Simplify')),
            ),
          ],
        ),
      ),
    );
    if (apply == true && mounted) {
      await c.geometryAction(
        'simplify',
        triangles: (total * percent / 100).round().clamp(4, total - 1),
      );
    }
  }

  Future<void> _sharePlates() async {
    if (c.plateSlices.isEmpty) return;
    try {
      final box = context.findRenderObject() as RenderBox;
      final indices = c.plateSlices.keys.toList()..sort();
      await SharePlus.instance.share(
        ShareParams(
          files: [
            for (final i in indices)
              XFile(c.plateSlices[i]!.package ?? c.plateSlices[i]!.gcode),
          ],
          sharePositionOrigin:
              box.localToGlobal(const Offset(20, 20)) & const Size(100, 50),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('Export failed: {0}', [e]))),
        );
      }
    }
  }
}

class _LayerProfilePainter extends CustomPainter {
  final List<double> profile;
  _LayerProfilePainter(this.profile);
  @override
  void paint(Canvas canvas, Size size) {
    if (profile.length < 4) return;
    final maximumZ = profile[profile.length - 2];
    var maximum = .01;
    for (var i = 1; i < profile.length; i += 2) {
      if (profile[i] > maximum) maximum = profile[i];
    }
    final path = Path();
    for (var i = 0; i < profile.length; i += 2) {
      final x = profile[i] / maximumZ * size.width,
          y = size.height - profile[i + 1] / maximum * (size.height - 8);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xff202126),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = studioAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_LayerProfilePainter oldDelegate) =>
      oldDelegate.profile != profile;
}
