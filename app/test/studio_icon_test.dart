import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/plate_toolbar.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/studio_icon.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/store_client.dart';

void main() {
  test('studio artwork comes from the current build variant', () {
    const icons = {
      'toolbar': {
        'add',
        'add_plate',
        'orient',
        'arrange',
        'instance_add',
        'instance_remove',
        'split_objects',
        'split_parts',
        'variable_layer_height',
        'move',
        'rotate',
        'scale',
        'lay_on_face',
        'cut',
        'mesh_boolean',
        'support_paint',
        'seam_paint',
        'fuzzy_skin_paint',
        'color_paint',
        'texture_displacement',
        'text_shape',
        'measure',
        'assemble',
        'brim_ears',
        'assembly_view',
      },
      'plate': {'close', 'orient', 'arrange', 'locked', 'unlocked', 'settings'},
      'filament': {
        'filament',
        'delete_filament',
        'add_filament',
        'ams_fila_sync',
        'menu_filament',
        'settings',
        'edit',
      },
    };
    for (final entry in icons.entries) {
      for (final name in entry.value) {
        final widget = studioIcon(entry.key, name, size: 22);
        expect(
          widget,
          storeClient ? isA<Icon>() : isA<SvgPicture>(),
          reason: '${entry.key}/$name',
        );
      }
    }
  });

  testWidgets('plate overlay keeps all active plate commands accessible', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlateToolbar(
            locked: false,
            onRemove: () => actions.add('remove'),
            onOrient: () => actions.add('orient'),
            onArrange: () => actions.add('arrange'),
            onLock: () => actions.add('lock'),
            onSettings: () => actions.add('settings'),
          ),
        ),
      ),
    );
    for (final tooltip in [
      'Remove build plate',
      'Auto orient',
      'Arrange objects on the build plate',
      'Lock build plate',
      'Plate settings',
    ]) {
      await tester.tap(find.byTooltip(tooltip));
    }
    expect(actions, ['remove', 'orient', 'arrange', 'lock', 'settings']);
    if (storeClient) {
      expect(find.byType(SvgPicture), findsNothing);
      expect(find.byIcon(Icons.lock_open), findsOneWidget);
    }
  });

  test('studio controls and text retain contrast on the dark surfaces', () {
    double contrast(Color a, Color b) {
      final values = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (values.last + 0.05) / (values.first + 0.05);
    }

    expect(contrast(studioAccent, studioSelection), greaterThanOrEqualTo(4.5));
    expect(contrast(studioMutedText, studioChrome), greaterThanOrEqualTo(4.5));
    expect(
      contrast(studioText, studioAccentSurface),
      greaterThanOrEqualTo(4.5),
    );
    expect(contrast(studioOutline, studioField), greaterThanOrEqualTo(3));
  });

  testWidgets('active plate bar switches plates and retains every action', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    final actions = <Object>[];
    var active = 0;
    var locked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) => ActivePlateBar(
              plates: const ['Plate 1', 'Plate 2'],
              activePlate: active,
              locked: locked,
              onSelect: (index) {
                actions.add(index);
                setState(() => active = index);
              },
              onArrange: () => actions.add('arrange'),
              onOrient: () => actions.add('orient'),
              onLock: () {
                actions.add('lock');
                setState(() => locked = true);
              },
              onSettings: () => actions.add('settings'),
              onRemove: () => actions.add('remove'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('active-plate-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckedPopupMenuItem<int>).at(1));
    await tester.pumpAndSettle();
    expect(find.text('Plate 2'), findsOneWidget);

    for (final tooltip in [
      'Arrange objects on the build plate',
      'Auto orient',
      'Lock build plate',
    ]) {
      final control = find.byTooltip(tooltip);
      expect(tester.getSize(control).shortestSide, greaterThanOrEqualTo(44));
      await tester.tap(control);
      await tester.pump();
    }
    expect(find.byTooltip('Unlock build plate'), findsOneWidget);
    for (final title in ['Plate settings', 'Remove build plate']) {
      await tester.tap(find.byKey(const Key('active-plate-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }
    expect(actions, [1, 'arrange', 'orient', 'lock', 'settings', 'remove']);
    expect(tester.takeException(), isNull);
  });

  for (final size in [
    const Size(320, 568),
    const Size(568, 320),
    const Size(1024, 768),
    const Size(834, 1194),
  ]) {
    testWidgets('store dock is reachable at ${size.width} × ${size.height}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final c = StudioController();
      await tester.pumpWidget(PlateStudioApp(controller: c));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Prepare at launch');

      final dock = find.byKey(const Key('workspace-dock'));
      expect(dock, findsOneWidget);
      expect(tester.getBottomLeft(dock).dy, greaterThan(size.height * 0.8));
      var previousX = 0.0;
      for (final (label, tab) in [
        ('Project', 3),
        ('Prepare', 0),
        ('Preview', 1),
        ('Device', 2),
        ('Calibration', 4),
      ]) {
        final destination = find.descendant(
          of: dock,
          matching: find.byTooltip(label),
        );
        expect(
          tester.getSize(destination).shortestSide,
          greaterThanOrEqualTo(44),
        );
        final x = tester.getCenter(destination).dx;
        expect(x, greaterThan(previousX));
        previousX = x;
        await tester.tap(destination);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(c.selectedTab, tab);
        expect(tester.takeException(), isNull, reason: label);
      }
    }, skip: !storeClient);
  }
}
