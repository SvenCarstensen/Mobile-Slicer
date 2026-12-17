import 'package:plate_studio/l10n/strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../platform/model_viewport.dart';

/// Touch-sized controls using the original desktop plate icons.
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
          child: SvgPicture.asset(
            'assets/icons/plate/$asset.svg',
            width: 30,
            height: 30,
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
                            child: SvgPicture.asset(
                              'assets/icons/plate/${items[i].$1}.svg',
                              width: stripWidth,
                              height: stripWidth,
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
