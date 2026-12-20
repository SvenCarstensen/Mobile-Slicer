import 'package:flutter/material.dart';

import '../../domain/layer_events.dart';
import '../../domain/multicolor.dart';
import '../../l10n/strings.dart';
import 'studio_controller.dart';

class LayerEventsButton extends StatelessWidget {
  final StudioController controller;
  final VoidCallback? onFilamentChange;

  const LayerEventsButton({
    super.key,
    required this.controller,
    this.onFilamentChange,
  });

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
    key: const Key('layer-events-open'),
    onPressed: controller.busy
        ? null
        : () async {
            final changedColor = await showDialog<bool>(
              context: context,
              builder: (_) => _LayerEventsDialog(controller),
            );
            if (changedColor == true) onFilamentChange?.call();
          },
    icon: const Icon(Icons.flag_outlined),
    label: Text(
      controller.layerEvents.isEmpty
          ? context.tr('Layer events')
          : context.tr('Layer events ({0})', [controller.layerEvents.length]),
    ),
  );
}

class _LayerEventsDialog extends StatefulWidget {
  final StudioController controller;
  const _LayerEventsDialog(this.controller);

  @override
  State<_LayerEventsDialog> createState() => _LayerEventsDialogState();
}

class _LayerEventsDialogState extends State<_LayerEventsDialog> {
  String? _color;
  int? _selectedHeight;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final layers = c.toolpath?.layers ?? [];
      final current = c.previewLayer;
      final height = c.canEditLayerEvents && current < layers.length
          ? LayerEvent.heightFor(layers[current].z)
          : null;
      final number = height == null ? null : c.layerEventNumber(height);
      final events = c.layerEvents;
      final eventHeights = events.map((event) => event.height).toSet();
      final layerIndices = <int, int>{};
      for (
        var index = 0;
        index < layers.length && eventHeights.isNotEmpty;
        index++
      ) {
        final z = LayerEvent.heightFor(layers[index].z);
        if (eventHeights.remove(z)) layerIndices[z] = index;
      }
      final matching = events
          .where((event) => event.height == height)
          .firstOrNull;
      if (_selectedHeight != height) {
        _selectedHeight = height;
        _color = matching?.color ?? FilamentPalette.pickerSwatches[18].hex;
      }
      final pause = c.layerEventCommandFor(LayerEventKind.pause);
      final change = c.layerEventCommandFor(LayerEventKind.filamentChange);
      final canSet =
          height != null &&
          (number ?? 0) > 1 &&
          (matching != null || events.length < LayerEvent.maximumCount);

      return AlertDialog(
        scrollable: true,
        title: Text(context.tr('Layer events')),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (height != null && number != null)
                Text(
                  context.tr('Before layer {0} · Z {1} mm', [
                    number,
                    _z(height),
                  ]),
                ),
              if (number == 1)
                Text(context.tr('Select a layer after the first layer.')),
              if (number == null &&
                  height != null &&
                  (pause != null || change != null))
                Text(
                  context.tr(
                    'Select a preview height that matches a printed layer.',
                  ),
                ),
              if (pause == null && change == null && height != null)
                Text(
                  context.tr(
                    'Layer events are unavailable for this printer or print mode.',
                  ),
                ),
              if (canSet && (pause != null || change != null)) ...[
                const SizedBox(height: 8),
                if (pause != null)
                  OutlinedButton.icon(
                    key: const Key('layer-event-pause'),
                    onPressed: () {
                      c.setLayerEvent(LayerEventKind.pause);
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.pause_outlined),
                    label: Text(context.tr('Pause print')),
                  ),
                if (change != null) ...[
                  Text(
                    context.tr(
                      'The printer pauses for you to change filament and resume the print.',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(context.tr('Preview color')),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final swatch in FilamentPalette.pickerSwatches)
                        Tooltip(
                          message: context.tr(swatch.name),
                          child: ChoiceChip(
                            key: Key('layer-event-color-${swatch.hex}'),
                            selected: _color == swatch.hex,
                            selectedColor: swatch.color,
                            backgroundColor: swatch.color,
                            checkmarkColor: FilamentPalette.contrastText(
                              swatch.color,
                            ),
                            label: const SizedBox(width: 8),
                            onSelected: (_) =>
                                setState(() => _color = swatch.hex),
                          ),
                        ),
                    ],
                  ),
                  OutlinedButton.icon(
                    key: const Key('layer-event-filament-change'),
                    onPressed: () {
                      c.setLayerEvent(
                        LayerEventKind.filamentChange,
                        color: _color,
                      );
                      Navigator.of(context).pop(true);
                    },
                    icon: const Icon(Icons.swap_horiz),
                    label: Text(context.tr('Change filament')),
                  ),
                ],
              ],
              if (events.isNotEmpty) ...[
                const Divider(),
                for (final event in events)
                  _eventTile(context, c, event, layerIndices[event.height]),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(context.tr('Close')),
          ),
        ],
      );
    },
  );

  Widget _eventTile(
    BuildContext context,
    StudioController c,
    LayerEvent event,
    int? index,
  ) {
    final title = event.kind == LayerEventKind.pause
        ? context.tr('Pause print')
        : context.tr('Change filament');
    final color = event.color;
    final number = c.layerEventNumber(event.height);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      enabled: !c.busy,
      leading: color == null
          ? const Icon(Icons.pause_outlined)
          : Icon(Icons.circle, color: FilamentPalette.parseHex(color)),
      title: Text(title),
      subtitle: Text(
        number != null
            ? context.tr('Before layer {0} · Z {1} mm', [
                number,
                _z(event.height),
              ])
            : context.tr('Z {0} mm', [_z(event.height)]),
      ),
      onTap: index != null ? () => c.setPreviewLayer(index) : null,
      trailing: IconButton(
        key: Key('remove-layer-event-${event.height}'),
        tooltip: context.tr('Remove layer event'),
        onPressed: c.busy ? null : () => c.removeLayerEvent(event.height),
        icon: const Icon(Icons.delete_outline),
      ),
    );
  }

  static String _z(int height) => (height / 10000).toString();
}
