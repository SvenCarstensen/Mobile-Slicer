import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/settings_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

Map<String, dynamic> _field(
  String key,
  String label,
  String tooltip,
  int type, {
  String unit = '',
  List<String>? enumValues,
  double? min,
  double? max,
  bool readonly = false,
}) => {
  'key': key,
  'label': label,
  'tooltip': tooltip,
  'type': type,
  'mode': 0,
  'category': 'Quality',
  'unit': unit,
  'enumValues': enumValues ?? <String>[],
  'min': ?min,
  'max': ?max,
  if (readonly) 'readonly': true,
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
  _field('example_boolean', 'Example Boolean', 'toggle support', 8),
  _field(
    'seam_position',
    'Seam Position',
    'where seam goes',
    9,
    enumValues: ['aligned', 'rear', 'random'],
  ),
  _field('extruder', 'Extruder', 'always hidden', 1),
  _field('frozen_key', 'Frozen', 'readonly choice', 9, readonly: true),
];

Future<StudioController> _pumpWidget(WidgetTester t) async {
  final c = StudioController()
    ..fields = List<Map<String, dynamic>>.from(_fields)
    ..values = {
      'layer_height': '0.2',
      'wall_loops': '2',
      'example_boolean': '0',
      'seam_position': 'aligned',
      'frozen_key': 'aligned',
    };
  addTearDown(c.dispose);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1200, 1100);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 370,
            height: 900,
            child: ColoredBox(
              color: Colors.black,
              child: ListenableBuilder(
                listenable: c,
                builder: (_, _) => SettingsPanel(controller: c),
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

void main() {
  testWidgets('boolean toggle sets override then shows reset', (t) async {
    final c = await _pumpWidget(t);
    final Finder checkbox = find.descendant(
      of: _row('Example Boolean'),
      matching: find.byType(Checkbox),
    );
    expect(c.values['example_boolean'], '0');
    await t.tap(checkbox);
    await t.pump();
    expect(c.overrides['example_boolean'], '1');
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

  testWidgets('search filters by label, key, tooltip; empty shows message', (
    t,
  ) async {
    await _pumpWidget(t);
    final search = find.byType(TextField).first;
    await t.enterText(search, 'Toggle Support');
    await t.pump();
    expect(find.text('Example Boolean'), findsOneWidget);
    await t.enterText(search, 'frozen_key');
    await t.pump();
    expect(find.text('Wall Loops'), findsNothing);
    expect(find.text('Frozen'), findsOneWidget);
    await t.enterText(search, 'number of walls');
    await t.pump();
    expect(find.text('Wall Loops'), findsOneWidget);
    await t.enterText(search, 'zzz');
    await t.pump();
    expect(find.text('No matching settings.'), findsOneWidget);
  });

  testWidgets('extruder hidden via key filter; readonly value no dialog', (
    t,
  ) async {
    await _pumpWidget(t);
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
    expect(find.text('6 engine settings'), findsOneWidget);
  });
}
