import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/printer_import.dart';
import 'package:plate_studio/features/studio/printer_picker.dart';
import 'package:plate_studio/services/orca_printer_import.dart';

void main() {
  testWidgets('review displays a preset and returns it only on confirmation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 560);
    addTearDown(tester.view.reset);
    const start = 'G28\nG92 E0';
    const end = 'M104 S0\nM140 S0';
    final preset = validateOrcaPrinter('Workshop P1S', PrinterProfile.p1s, {
      'machine_start_gcode': start,
      'machine_end_gcode': end,
      'retraction_length': ['0.8'],
      'filament_settings_id': 'Desk PLA',
    });
    OrcaPrinterPreset? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showOrcaPrinterImportReview(context, [preset]);
              },
              child: const Text('Open review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();

    expect(find.text('Workshop P1S'), findsOneWidget);
    expect(find.text(PrinterProfile.p1s.presetName), findsOneWidget);
    expect(find.text('0.4 mm'), findsOneWidget);
    expect(find.textContaining('sources you trust'), findsOneWidget);
    expect(find.text('Skipped keys'), findsOneWidget);
    expect(find.text('filament_settings_id'), findsOneWidget);
    expect(find.text('Desk PLA'), findsNothing);
    expect(find.text('retraction_length'), findsOneWidget);
    expect(find.text('["0.8"]'), findsOneWidget);

    for (final (key, gcode) in [
      ('machine_start_gcode', start),
      ('machine_end_gcode', end),
    ]) {
      final tile = find.text(key);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text(gcode), findsOneWidget);
    }

    expect(selected, isNull);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(selected, isNull);

    await tester.tap(find.text('Open review'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import and select'));
    await tester.pumpAndSettle();
    expect(selected, same(preset));
    expect(tester.takeException(), isNull);
  });

  testWidgets('iPad review requires choosing one preset from a bundle', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 800);
    addTearDown(tester.view.reset);
    final first = validateOrcaPrinter('First machine', PrinterProfile.p1s, {
      'retraction_length': ['0.8'],
    });
    final second = validateOrcaPrinter('Second machine', PrinterProfile.a1, {
      'retraction_length': ['0.6'],
    });
    OrcaPrinterPreset? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showOrcaPrinterImportReview(context, [
                  first,
                  second,
                ]);
              },
              child: const Text('Open bundle review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open bundle review'));
    await tester.pumpAndSettle();

    final confirm = find.widgetWithText(FilledButton, 'Import and select');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second machine').last);
    await tester.pumpAndSettle();
    expect(find.text(PrinterProfile.a1.presetName), findsOneWidget);
    expect(find.text(PrinterProfile.p1s.presetName), findsNothing);
    expect(
      find.textContaining('sent to the configured slicer'),
      findsOneWidget,
    );
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(selected, same(second));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the narrow printer picker can open the import flow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 460);
    addTearDown(tester.view.reset);
    var openedImport = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPrinterPicker(
                context,
                PrinterProfile.p1s,
                configured: [PrinterProfile.p1s],
                onConfigurePrinters: () {},
                onImportPrinterPreset: () => openedImport = true,
              ),
              child: const Text('Open picker'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import OrcaSlicer printer preset …'));
    await tester.pumpAndSettle();

    expect(openedImport, isTrue);
    expect(find.text('Select printer'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
