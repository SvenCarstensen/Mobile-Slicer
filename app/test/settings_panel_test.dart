import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/settings_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/l10n/strings.dart';
import 'package:plate_studio/services/expert_mode_preference.dart';

Map<String, dynamic> _field(
  String key,
  String label,
  String tooltip,
  int type, {
  String unit = '',
  List<String>? enumValues,
  double? min,
  double? max,
  int mode = 0,
  bool readonly = false,
  bool printerOption = false,
}) => {
  'key': key,
  'label': label,
  'tooltip': tooltip,
  'type': type,
  'mode': mode,
  'category': 'Quality',
  'unit': unit,
  'enumValues': enumValues ?? <String>[],
  'min': ?min,
  'max': ?max,
  if (readonly) 'readonly': true,
  if (printerOption) 'printerOption': true,
};

final _fields = [
  _field(
    'layer_height',
    'Layer Height',
    'height of each layer',
    1,
    unit: 'mm',
    min: 0.05,
    max: 0.6,
  ),
  _field('wall_loops', 'Wall Loops', 'number of walls', 1, min: 0, max: 10),
  _field('example_boolean', 'Example Boolean', 'toggle support', 8, mode: 2),
  _field(
    'seam_position',
    'Seam Position',
    'where seam goes',
    9,
    enumValues: ['aligned', 'rear', 'random'],
  ),
  _field('extruder', 'Extruder', 'always hidden', 1),
  _field('frozen_key', 'Frozen', 'readonly choice', 9, readonly: true),
  _field('outer_wall_speed', 'Outer Wall Speed', 'speed of outer walls', 1),
  _field('enable_support', 'Enable Support', 'generate supports', 8),
  _field('brim_type', 'Brim Type', 'adhesion at the base', 9),
  _field(
    'fan_min_speed',
    'Minimum Fan Speed',
    'minimum cooling speed',
    0x4000 | 2,
    min: 0,
    max: 100,
  ),
  _field(
    'curr_bed_type',
    'Build Plate Type',
    'surface of the build plate',
    9,
    enumValues: ['Smooth PEI Plate', 'Textured PEI Plate'],
    printerOption: true,
  ),
];

Future<StudioController> _pumpWidget(
  WidgetTester t, {
  double width = 370,
  Locale locale = const Locale('en'),
  List<String> filamentNames = const ['Test PLA'],
}) async {
  final c = StudioController()
    ..fields = List<Map<String, dynamic>>.from(_fields)
    ..baseProfile = {
      'filament_settings_id': filamentNames,
      'fan_min_speed': ['30', if (filamentNames.length > 1) '60'],
    }
    ..filamentKeys = {'fan_min_speed'}
    ..processKeys = {
      for (final field in _fields)
        if (field['printerOption'] != true && field['key'] != 'fan_min_speed')
          field['key'] as String,
    }
    ..values = {
      'layer_height': '0.2',
      'wall_loops': '2',
      'example_boolean': '0',
      'seam_position': 'aligned',
      'frozen_key': 'aligned',
      'curr_bed_type': 'Smooth PEI Plate',
    };
  final preference = ExpertModePreference(
    () async => throw const FileSystemException('Test storage is unavailable.'),
  );
  addTearDown(c.dispose);
  addTearDown(preference.dispose);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1200, 1100);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [
        Locale('en'),
        Locale('de'),
        Locale('fr'),
        Locale('es'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: 900,
            child: ColoredBox(
              color: Colors.black,
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => SettingsPanel(
                  controller: c,
                  expertModePreference: preference,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return c;
}

Finder _row(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(Row)).first;

final _expertSwitch = find.byKey(const Key('expert-mode-switch'));
final _processPreset = find.byKey(const Key('process-preset'));

Future<void> _toggleExpertMode(WidgetTester t) async {
  await t.tap(_expertSwitch);
  await t.pumpAndSettle();
}

void main() {
  test('expert preference keeps the latest selection after restart', () async {
    final temporary = await Directory.systemTemp.createTemp('expert-mode-');
    addTearDown(() => temporary.delete(recursive: true));
    final file = File('${temporary.path}/test/expert-mode');
    final preference = ExpertModePreference(() async => file);
    addTearDown(preference.dispose);
    await preference.load();
    expect(preference.enabled, isFalse);

    await Future.wait([
      preference.setEnabled(true),
      preference.setEnabled(false),
      preference.setEnabled(true),
    ]);
    final reopened = ExpertModePreference(() async => file);
    addTearDown(reopened.dispose);
    await reopened.load();
    expect(reopened.enabled, isTrue);
  });

  for (final (language, advanced) in const [
    ('en', 'Advanced settings'),
    ('de', 'Erweiterte Einstellungen'),
    ('fr', 'Paramètres avancés'),
    ('es', 'Ajustes avanzados'),
  ]) {
    for (final width in [306.0, 340.0, 356.0]) {
      testWidgets(
        'the switch and process tabs fit in $language at ${width.toInt()} px',
        (t) async {
          await _pumpWidget(t, locale: Locale(language), width: width);

          final control = find.descendant(
            of: _expertSwitch,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Semantics && widget.properties.toggled != null,
              description: 'the advanced settings switch control',
            ),
          );
          final switchBounds = t.getRect(control);
          final label = t.getRect(find.text(advanced));
          final preset = t.getRect(_processPreset);
          expect(switchBounds.left, closeTo(preset.left, 1));
          expect(switchBounds.right, lessThanOrEqualTo(label.left));
          expect(switchBounds.center.dy, closeTo(label.center.dy, 1));
          expect(switchBounds.bottom, lessThanOrEqualTo(preset.top));

          final panel = t.getRect(find.byType(SettingsPanel));
          for (final category in [
            'Quality',
            'Strength',
            'Speed',
            'Supports',
            'Other',
          ]) {
            final tab = t.getRect(
              find.byKey(ValueKey('settings-category-$category')),
            );
            expect(
              tab.left,
              greaterThanOrEqualTo(panel.left - 0.01),
              reason: category,
            );
            expect(
              tab.right,
              lessThanOrEqualTo(panel.right + 0.01),
              reason: category,
            );
          }

          expect(find.text('Example Boolean'), findsNothing);
          await t.tap(control);
          await t.pumpAndSettle();
          expect(find.text('Example Boolean'), findsOneWidget);
          await t.tap(control);
          await t.pumpAndSettle();
          expect(find.text('Example Boolean'), findsNothing);
        },
      );
    }
  }

  testWidgets('boolean toggle sets override then shows reset', (t) async {
    final c = await _pumpWidget(t);
    expect(find.text('Example Boolean'), findsNothing);
    expect(find.text('Layer Height'), findsOneWidget);
    await _toggleExpertMode(t);
    final Finder checkbox = find.descendant(
      of: _row('Example Boolean'),
      matching: find.byType(Checkbox),
    );
    expect(c.values['example_boolean'], '0');
    await t.tap(checkbox);
    await t.pump();
    expect(c.overrides['example_boolean'], '1');
    await _toggleExpertMode(t);
    expect(find.text('Example Boolean'), findsNothing);
    expect(c.overrides['example_boolean'], '1');
    await _toggleExpertMode(t);
    expect(t.widget<Checkbox>(checkbox).value, isTrue);
    expect(find.byIcon(Icons.undo), findsOneWidget);
    await t.tap(find.byIcon(Icons.undo));
    await t.pump();
    expect(c.overrides.containsKey('example_boolean'), isFalse);
  });

  testWidgets('numeric dialog rejects out of range and NaN, accepts valid', (
    t,
  ) async {
    final c = await _pumpWidget(t);
    await t.tap(
      find.descendant(of: _row('Layer Height'), matching: find.text('0.2')),
    );
    await t.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    for (final invalid in ['0.9', '-1', 'NaN', 'abc']) {
      await t.enterText(
        find.descendant(of: dialog, matching: find.byType(TextField)),
        invalid,
      );
      await t.tap(find.text('Apply'));
      await t.pump();
      expect(find.text('Value is outside the valid range'), findsOneWidget);
      expect(c.overrides.containsKey('layer_height'), isFalse);
    }
    await t.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      '0.3',
    );
    await t.tap(find.text('Apply'));
    await t.pumpAndSettle();
    expect(c.overrides['layer_height'], '0.3');
  });

  testWidgets('choice field applies enum selection', (t) async {
    final c = await _pumpWidget(t);
    await t.tap(
      find.descendant(
        of: _row('Seam Position'),
        matching: find.text('aligned'),
      ),
    );
    await t.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final dropdown = find.descendant(
      of: dialog,
      matching: find.byType(DropdownButtonFormField<String>),
    );
    await t.tap(dropdown);
    await t.pumpAndSettle();
    await t.tap(find.text('rear').last);
    await t.pumpAndSettle();
    await t.tap(find.descendant(of: dialog, matching: find.text('Apply')));
    await t.pumpAndSettle();
    expect(c.overrides['seam_position'], 'rear');
  });

  testWidgets('search respects mode and keeps the query while toggling', (
    t,
  ) async {
    await _pumpWidget(t);
    final search = find.byType(TextField).first;
    await t.enterText(search, 'Toggle Support');
    await t.pump();
    expect(find.text('Example Boolean'), findsNothing);
    expect(find.text('No matching settings.'), findsOneWidget);
    expect(
      find.text('Turn on Advanced settings to search all settings.'),
      findsOneWidget,
    );
    await _toggleExpertMode(t);
    expect(find.text('Example Boolean'), findsOneWidget);
    await t.enterText(search, 'frozen_key');
    await t.pump();
    expect(find.text('Wall Loops'), findsNothing);
    expect(find.text('Frozen'), findsOneWidget);
    await t.enterText(search, 'number of walls');
    await t.pump();
    expect(find.text('Wall Loops'), findsOneWidget);
    await _toggleExpertMode(t);
    expect(find.text('Wall Loops'), findsOneWidget);
    await t.enterText(search, 'zzz');
    await t.pump();
    expect(find.text('No matching settings.'), findsOneWidget);
    await t.tap(find.byTooltip('Clear search'));
    await t.pump();
    expect(find.text('Layer Height'), findsOneWidget);
  });

  testWidgets('the Process panel has five categories in both modes', (t) async {
    await _pumpWidget(t, width: 306);
    final categories = find.byWidgetPredicate((widget) {
      final key = widget.key;
      return key is ValueKey<String> &&
          key.value.startsWith('settings-category-');
    });
    for (final advanced in [false, true]) {
      if (advanced) await _toggleExpertMode(t);
      expect(categories, findsNWidgets(5));
      for (final (category, label) in [
        ('Quality', 'Layer Height'),
        ('Strength', 'Wall Loops'),
        ('Speed', 'Outer Wall Speed'),
        ('Supports', 'Enable Support'),
        ('Other', 'Brim Type'),
      ]) {
        final tab = find.byKey(ValueKey('settings-category-$category'));
        await t.ensureVisible(tab);
        await t.tap(tab);
        await t.pumpAndSettle();
        expect(find.text(label), findsOneWidget);
      }
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('process search excludes printer and filament settings', (
    t,
  ) async {
    await _pumpWidget(t, width: 306);
    final search = find.byType(TextField).first;
    for (final advanced in [false, true]) {
      if (advanced) await _toggleExpertMode(t);
      for (final (query, label) in [
        ('fan_min_speed', 'Minimum Fan Speed'),
        ('build plate type', 'Build Plate Type'),
      ]) {
        await t.enterText(search, query);
        await t.pump();
        expect(find.text(label), findsNothing);
        expect(find.text('No matching settings.'), findsOneWidget);
        expect(
          find.text('Turn on Advanced settings to search all settings.'),
          findsNothing,
        );
      }
    }
  });

  testWidgets('the printer pencil opens editable printer settings', (t) async {
    final c = await _pumpWidget(t, width: 306);

    await t.tap(find.byKey(const Key('printer-edit')));
    await t.pumpAndSettle();
    expect(find.text('Printer settings'), findsOneWidget);
    expect(find.text('Build Plate Type'), findsOneWidget);
    expect(find.text('Minimum Fan Speed'), findsNothing);
    await t.tap(find.text('Smooth PEI Plate'));
    await t.pumpAndSettle();

    await t.tap(find.byType(DropdownButtonFormField<String>));
    await t.pumpAndSettle();
    await t.tap(find.text('Textured PEI Plate').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Apply'));
    await t.pumpAndSettle();
    expect(c.setting('curr_bed_type'), 'Textured PEI Plate');

    final reset = find.descendant(
      of: _row('Build Plate Type'),
      matching: find.byTooltip('Reset to preset value'),
    );
    await t.tap(reset);
    await t.pumpAndSettle();
    expect(c.setting('curr_bed_type'), 'Smooth PEI Plate');
    expect(find.text('Smooth PEI Plate'), findsOneWidget);
  });

  testWidgets('printer settings validate every nozzle diameter', (t) async {
    const key = 'nozzle_diameter';
    const initial = '0.4,0.4,0.6,0.6';
    const updated = '0.4,0.6,0.6,0.4';
    final c = await _pumpWidget(t, width: 306);
    c.fields.add(
      _field(
        key,
        'Nozzle diameter',
        'The diameter of nozzle.',
        0x4001,
        unit: 'mm',
        max: 100,
        printerOption: true,
      ),
    );
    c.values[key] = initial;

    await t.tap(find.byKey(const Key('printer-edit')));
    await t.pumpAndSettle();
    await t.tap(
      find.descendant(
        of: _row('Nozzle diameter'),
        matching: find.text(initial),
      ),
    );
    await t.pumpAndSettle();

    final editor = find.byType(TextFormField);
    final apply = find.text('Apply');
    for (final invalid in [
      '0.4',
      '0.4,0.4,0.6,',
      '0.4,abc,0.6,0.6',
      '0.4,101,0.6,0.6',
      '0.4,NaN,0.6,0.6',
      '0.4,Infinity,0.6,0.6',
    ]) {
      await t.enterText(editor, invalid);
      await t.tap(apply);
      await t.pump();
      expect(find.text('Value is outside the valid range'), findsOneWidget);
      expect(c.setting(key), initial);
    }

    await t.enterText(editor, updated);
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(editor, findsNothing);
    expect(c.setting(key), updated);
    expect(find.text(updated), findsOneWidget);
  });

  testWidgets('filament settings edit and reset only the selected slot', (
    t,
  ) async {
    final c = await _pumpWidget(
      t,
      width: 306,
      filamentNames: const ['Test PLA', 'Test PETG'],
    );
    c.setSetting('fan_min_speed', '35', filamentSlot: 0);
    await t.pump();

    await t.tap(find.byKey(const Key('filament-edit-1')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('filament-settings-1')));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.text('Filament settings'),
      ),
      findsOneWidget,
    );
    expect(find.text('2 · Test PETG'), findsOneWidget);
    expect(find.text('Minimum Fan Speed'), findsOneWidget);
    expect(find.text('Build Plate Type'), findsNothing);
    await t.tap(find.text('60'));
    await t.pumpAndSettle();
    final editor = find.byType(TextFormField);
    expect(editor, findsOneWidget);
    final apply = find.text('Apply').last;
    await t.enterText(editor, '101');
    await t.tap(apply);
    await t.pump();
    expect(find.text('Value is outside the valid range'), findsOneWidget);
    expect(c.setting('fan_min_speed', filamentSlot: 1), '60');

    await t.enterText(editor, '80');
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(c.setting('fan_min_speed', filamentSlot: 0), '35');
    expect(c.setting('fan_min_speed', filamentSlot: 1), '80');
    expect(find.text('80'), findsOneWidget);

    final reset = find.descendant(
      of: _row('Minimum Fan Speed'),
      matching: find.byTooltip('Reset to preset value'),
    );
    await t.tap(reset);
    await t.pumpAndSettle();
    expect(c.setting('fan_min_speed', filamentSlot: 0), '35');
    expect(c.setting('fan_min_speed', filamentSlot: 1), '60');
    expect(find.text('60'), findsOneWidget);
  });

  testWidgets(
    'translated settings are searchable by localized and English labels',
    (t) async {
      await t.runAsync(() => loadSlicerStrings('de'));
      await _pumpWidget(t, locale: const Locale('de'), width: 306);
      expect(find.text('Erweiterte Einstellungen'), findsOneWidget);
      expect(find.text('Qualität'), findsOneWidget);
      expect(find.text('Schichthöhe'), findsOneWidget);

      final search = find.byType(TextField).first;
      for (final query in ['Schichthöhe', 'Layer Height', 'layer_height']) {
        await t.enterText(search, query);
        await t.pump();
        expect(
          find.byWidgetPredicate(
            (widget) => widget is Text && widget.data == 'Schichthöhe',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Keine passenden Einstellungen gefunden.'),
          findsNothing,
        );
      }
    },
  );

  testWidgets('extruder hidden via key filter; readonly value no dialog', (
    t,
  ) async {
    await _pumpWidget(t);
    await _toggleExpertMode(t);
    expect(find.text('Extruder'), findsNothing);
    expect(
      find.descendant(of: _row('Frozen'), matching: find.text('aligned')),
      findsOneWidget,
    );
    await t.tap(
      find.descendant(of: _row('Frozen'), matching: find.text('aligned')),
    );
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('footer counts all engine settings', (t) async {
    await _pumpWidget(t);
    expect(find.text('${_fields.length} engine settings'), findsOneWidget);
  });
}
