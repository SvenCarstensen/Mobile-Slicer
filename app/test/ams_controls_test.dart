import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:plate_studio/features/device/ams_controls.dart';
import 'package:plate_studio/features/device/printer_controller.dart';

class _FakePrinter extends PrinterController {
  final List<Map<String, Object?>> commands = [];
  _FakePrinter({String gcode = 'IDLE', List<Map<String, dynamic>>? trays}) {
    state = {
      'connection': 'connected',
      'telemetry': {
        'print': {
          'gcode_state': gcode,
          'nozzle_temper': 27.4,
          'ams': {
            'ams':
                trays ??
                [
                  {
                    'id': '0',
                    'tray': [
                      {'id': '0', 'tray_type': 'PLA', 'remain': 76},
                    ],
                  },
                  {
                    'id': '3',
                    'tray': [
                      {'id': '2', 'nozzle_temp_min': 240},
                    ],
                  },
                ],
          },
        },
      },
    };
  }
  @override
  Future<void> control(Map<String, Object?> options) async =>
      commands.add(Map<String, Object?>.from(options));
}

Widget sheet(PrinterController p, [String language = 'en']) {
  addTearDown(p.dispose);
  return MaterialApp(
    locale: Locale(language),
    supportedLocales: [Locale(language)],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: Scaffold(
      body: SingleChildScrollView(child: AmsControls(printer: p)),
    ),
  );
}

Future<void> tapInDialog(WidgetTester t, String label) async {
  await t.tap(
    find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, label),
    ),
  );
}

void main() {
  testWidgets('renders placeholder without AMS data', (t) async {
    final p = _FakePrinter();
    p.state = {
      'connection': 'connected',
      'telemetry': {'print': {}},
    };
    await t.pumpWidget(sheet(p));
    expect(
      find.text('No AMS data received from the printer yet.'),
      findsOneWidget,
    );
    expect(find.text('Load'), findsNothing);
    expect(p.commands, isEmpty);
  });

  testWidgets(
    'Spanish tray control localizes validation and preserves material',
    (t) async {
      final p = _FakePrinter(
        trays: [
          {
            'id': '0',
            'tray': [
              {'id': '0', 'tray_type': 'Unknown', 'remain': 43},
            ],
          },
        ],
      );
      await t.pumpWidget(sheet(p, 'es'));
      await t.pumpAndSettle();
      expect(find.text('AMS 1 · 1 · Unknown'), findsOneWidget);
      expect(find.text('Queda el 43 %'), findsOneWidget);
      await t.tap(find.widgetWithText(TextButton, 'Cargar'));
      await t.pumpAndSettle();
      expect(find.text('Cargar AMS 1 · 1'), findsOneWidget);
      await t.enterText(find.byType(TextField), '100');
      await tapInDialog(t, 'Cargar');
      await t.pumpAndSettle();
      expect(find.text('Introduce entre 170 y 320 °C'), findsOneWidget);
      expect(p.commands, isEmpty);
    },
  );

  testWidgets('load validates 170–320 and sends slot with extruder', (t) async {
    final p = _FakePrinter();
    await t.pumpWidget(sheet(p));
    final load = find.widgetWithText(TextButton, 'Load').last;
    await t.ensureVisible(load);
    await t.tap(load);
    await t.pumpAndSettle();
    for (final bad in ['169', '321', 'abc']) {
      await t.enterText(find.byType(TextField), bad);
      await tapInDialog(t, 'Load');
      await t.pump();
      expect(find.text('Enter 170–320 °C'), findsOneWidget);
    }
    await t.enterText(find.byType(TextField), '200');
    await t.tap(
      find.widgetWithText(DropdownButton<int>, 'Active extruder').first,
    );
    await t.pumpAndSettle();
    await t.tap(
      find
          .widgetWithText(DropdownMenuItem<int>, 'Extruder 1 (dual nozzle)')
          .first,
    );
    await t.pumpAndSettle();
    await tapInDialog(t, 'Load');
    await t.pump(const Duration(milliseconds: 350));
    expect(p.commands.single, {
      'action': 'amsLoad',
      'ams': 3,
      'slot': 2,
      'temperature': 200,
      'current': 27,
      'extruder': 1,
    });
  });

  testWidgets('unload uses tray default temperature and cancels cleanly', (
    t,
  ) async {
    final p = _FakePrinter(
      trays: [
        {
          'id': '2',
          'tray': [
            {'id': '1', 'tray_type': 'PETG', 'nozzle_temp_min': 245},
          ],
        },
      ],
    );
    await t.pumpWidget(sheet(p));
    expect(find.text('AMS 3 · 2 · PETG'), findsOneWidget);
    await t.tap(find.widgetWithText(TextButton, 'Unload'));
    await t.pumpAndSettle();
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, '245');
    await t.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Cancel'),
      ),
    );
    await t.pump(const Duration(milliseconds: 350));
    expect(p.commands, isEmpty);
    await t.tap(find.widgetWithText(TextButton, 'Unload'));
    await t.pumpAndSettle();
    await tapInDialog(t, 'Unload');
    await t.pump(const Duration(milliseconds: 350));
    expect(p.commands.single, {
      'action': 'amsUnload',
      'ams': 2,
      'slot': 1,
      'temperature': 245,
      'current': 27,
    });
  });

  testWidgets(
    'busy and active jobs disable tray controls and reader settings',
    (t) async {
      for (final (state, busy) in [
        ('IDLE', true),
        ('PAUSE', false),
        ('RUNNING', false),
        ('PREPARE', false),
      ]) {
        final p = _FakePrinter(gcode: state)..busy = busy;
        await t.pumpWidget(sheet(p));
        for (final label in [
          'Load',
          'Unload',
          'Read RFID',
          'Configure AMS 1',
        ]) {
          final f = find.widgetWithText(TextButton, label).first;
          await t.ensureVisible(f);
          expect(t.widget<TextButton>(f).onPressed, isNull, reason: label);
        }
      }
    },
  );

  testWidgets('RFID, reader settings and spool switching send commands', (
    t,
  ) async {
    final p = _FakePrinter();
    await t.pumpWidget(sheet(p));
    await t.ensureVisible(find.text('Read RFID').last);
    await t.tap(find.text('Read RFID').last);
    await t.pumpAndSettle();
    expect(p.commands.single, {'action': 'amsRfid', 'ams': 3, 'slot': 2});
    await t.tap(find.widgetWithText(TextButton, 'Configure AMS 1'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(CheckboxListTile, 'Read at startup'));
    await t.pumpAndSettle();
    await tapInDialog(t, 'Apply');
    await t.pump(const Duration(milliseconds: 350));
    expect(p.commands.last, {
      'action': 'amsSettings',
      'ams': 0,
      'startup': true,
      'insertion': true,
      'remaining': true,
    });
    await t.tap(find.text('Automatic spool switching'));
    await t.pumpAndSettle();
    await t.tap(
      find.widgetWithText(PopupMenuItem<bool>, 'Disable spool switching').first,
    );
    await t.pumpAndSettle();
    expect(p.commands.last, {'action': 'amsBackup', 'enabled': false});
  });
}
