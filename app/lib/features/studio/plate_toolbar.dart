import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/material.dart';
import '../../platform/model_viewport.dart';
import 'studio_icon.dart';

/// Keeps the selected plate and its tools together above the viewport.
class ActivePlateBar extends StatelessWidget {
  const ActivePlateBar({
    super.key,
    required this.plates,
    required this.activePlate,
    required this.locked,
    this.onSelect,
    this.onArrange,
    this.onOrient,
    this.onLock,
    this.onSettings,
    this.onRemove,
  });

  final List<String> plates;
  final int activePlate;
  final bool locked;
  final ValueChanged<int>? onSelect;
  final VoidCallback? onArrange, onOrient, onLock, onSettings, onRemove;

  @override
  Widget build(BuildContext context) {
    final plate = context.plateName(plates[activePlate]);
    final choosePlate = context.tr('Build plate');
    final settings = context.tr('Plate settings');
    final remove = context.tr('Remove build plate');
    final radius = BorderRadius.circular(14);

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: Material(
        color: studioRaised,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: studioDivider),
          borderRadius: radius,
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: PopupMenuButton<int>(
                  key: const Key('active-plate-picker'),
                  tooltip: choosePlate,
                  enabled: onSelect != null && plates.length > 1,
                  onSelected: onSelect,
                  initialValue: activePlate,
                  itemBuilder: (menuContext) => [
                    for (final (index, name) in plates.indexed)
                      CheckedPopupMenuItem(
                        value: index,
                        checked: index == activePlate,
                        child: Text(menuContext.plateName(name)),
                      ),
                  ],
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: 10,
                        end: 4,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.space_dashboard_outlined,
                            color: studioAccent,
                            size: 19,
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              plate,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: const TextStyle(
                                color: studioText,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (plates.length > 1)
                            const Icon(
                              Icons.expand_more,
                              color: studioMutedText,
                              size: 18,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(
                width: 1,
                height: 24,
                child: ColoredBox(color: studioDivider),
              ),
              _action(
                context.tr('Arrange objects on the build plate'),
                Icons.grid_view_rounded,
                onArrange,
              ),
              _action(
                context.tr('Auto orient'),
                Icons.screen_rotation_alt_outlined,
                onOrient,
              ),
              _action(
                context.tr(locked ? 'Unlock build plate' : 'Lock build plate'),
                locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                onLock,
                active: locked,
              ),
              PopupMenuButton<VoidCallback>(
                key: const Key('active-plate-actions'),
                tooltip: settings,
                enabled: onSettings != null || onRemove != null,
                onSelected: (action) => action(),
                icon: const Icon(Icons.more_horiz, color: studioText, size: 22),
                constraints: const BoxConstraints(minWidth: 200),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: onSettings,
                    enabled: onSettings != null,
                    child: Text(settings),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: onRemove,
                    enabled: onRemove != null,
                    child: Text(remove),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(
    String tooltip,
    IconData icon,
    VoidCallback? onPressed, {
    bool active = false,
  }) => IconButton(
    tooltip: tooltip,
    onPressed: onPressed,
    style: IconButton.styleFrom(
      minimumSize: const Size.square(44),
      padding: EdgeInsets.zero,
      backgroundColor: active ? studioSelection : null,
      foregroundColor: active ? studioAccent : studioText,
    ),
    icon: Icon(icon, size: 20),
  );
}

/// Touch-sized controls for the active build plate.
class PlateToolbar extends StatelessWidget {
  final bool locked;
  final VoidCallback? onRemove, onOrient, onArrange, onLock, onSettings;
  const PlateToolbar({
    super.key,
    required this.locked,
    this.onRemove,
    this.onOrient,
    this.onArrange,
    this.onLock,
    this.onSettings,
  });

  Widget _button(String asset, String label, VoidCallback? action) =>
      IconButton(
        tooltip: label,
        onPressed: action,
        padding: const EdgeInsets.all(3),
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        icon: Opacity(
          opacity: action == null ? .45 : 1,
          child: studioIcon(
            'plate',
            asset,
            size: 30,
            excludeFromSemantics: true,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button('close', context.tr('Remove build plate'), onRemove),
        const SizedBox(height: 3),
        _button('orient', context.tr('Auto orient'), onOrient),
        const SizedBox(height: 3),
        _button(
          'arrange',
          context.tr('Arrange objects on the build plate'),
          onArrange,
        ),
        const SizedBox(height: 3),
        _button(
          locked ? 'locked' : 'unlocked',
          context.tr(locked ? 'Unlock build plate' : 'Lock build plate'),
          onLock,
        ),
        const SizedBox(height: 3),
        _button('settings', context.tr('Plate settings'), onSettings),
      ],
    ),
  );

  static const double stripWidth = 40.0;
  static const double iconGap = 12.0;
  static const double stripHeight = 5 * stripWidth + 4 * iconGap; // 248.0

  /// Returns true when the projected in-plane icon strip overlaps the viewport.
  static bool isVisible(PlateControlLayout layout, Size viewportSize) =>
      layout.corners.any(
        (p) =>
            p.dx >= -16 &&
            p.dx <= viewportSize.width + 16 &&
            p.dy >= -16 &&
            p.dy <= viewportSize.height + 16,
      );

  /// Builds a perspective-transformed 5-icon strip lying strictly in the 3D
  /// plane of the build plate and rotating with it (matching desktop OrcaSlicer).
  static List<Widget> positionedForPlate({
    required PlateControlLayout layout,
    required Size viewportSize,
    required bool locked,
    String? plateLabel,
    VoidCallback? onRemove,
    VoidCallback? onOrient,
    VoidCallback? onArrange,
    VoidCallback? onLock,
    VoidCallback? onSettings,
  }) {
    if (layout.matrix.length != 16 ||
        viewportSize.isEmpty ||
        layout.matrix.any((v) => !v.isFinite)) {
      return const [];
    }

    final items = <(String, String, VoidCallback?)>[
      (
        'close',
        plateLabel == null ? 'Remove build plate' : 'Remove {0}',
        onRemove,
      ),
      (
        'orient',
        plateLabel == null ? 'Auto orient' : 'Auto orient ({0})',
        onOrient,
      ),
      (
        'arrange',
        plateLabel == null
            ? 'Arrange objects on the build plate'
            : 'Arrange objects on {0}',
        onArrange,
      ),
      (
        locked ? 'locked' : 'unlocked',
        plateLabel == null
            ? (locked ? 'Unlock build plate' : 'Lock build plate')
            : (locked ? 'Unlock {0}' : 'Lock {0}'),
        onLock,
      ),
      (
        'settings',
        plateLabel == null ? 'Plate settings' : 'Plate settings ({0})',
        onSettings,
      ),
    ];

    final plateOpacity = layout.active ? 1.0 : 0.78;
    return [
      Positioned(
        key: ValueKey('plate-${layout.plate}-plane-controls'),
        left: 0,
        top: 0,
        width: stripWidth,
        height: stripHeight,
        child: Transform(
          alignment: Alignment.topLeft,
          transform: Matrix4.fromList(layout.matrix),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: iconGap),
                SizedBox(
                  key: ValueKey('plate-${layout.plate}-icon-${items[i].$1}'),
                  width: stripWidth,
                  height: stripWidth,
                  child: Builder(
                    builder: (context) => Tooltip(
                      message: context.tr(items[i].$2, [
                        if (plateLabel != null) context.plateName(plateLabel),
                      ]),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(4),
                          onTap: items[i].$3,
                          child: Opacity(
                            opacity:
                                (items[i].$3 == null ? 0.45 : 1.0) *
                                plateOpacity,
                            child: studioIcon(
                              'plate',
                              items[i].$1,
                              size: stripWidth,
                              excludeFromSemantics: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ];
  }
}
