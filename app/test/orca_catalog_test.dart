import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/preset_catalog.dart';
import 'package:plate_studio/features/studio/printer_picker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const version = '2.5.4';
  test(
    'Orca catalog includes every registered printer and loads vendor presets lazily',
    () async {
      final sources =
          jsonDecode(
                await rootBundle.loadString('assets/profiles/sources.json'),
              )
              as Map<String, dynamic>;
      expect(sources['version'], version);
      expect(sources['counts'], {
        'machine': 1209,
        'process': 3313,
        'filament': 8005,
      });

      final printerIds = PrinterProfile.values.map((p) => p.id);
      expect(printerIds, hasLength(1209));
      expect(printerIds.toSet(), hasLength(1209));
      final catalog = await PresetCatalog.load();
      expect(catalog.machines.map((p) => p['id']), unorderedEquals(printerIds));
      expect(
        catalog.vendors.fold<int>(0, (sum, v) => sum + (v['processes'] as int)),
        3313,
      );
      expect(
        catalog.vendors.fold<int>(0, (sum, v) => sum + (v['filaments'] as int)),
        8005,
      );
      await catalog.loadForPrinter('BBL');
      expect(catalog.processes, isNotEmpty);
      expect(catalog.filaments, isNotEmpty);
      expect(
        catalog.processes.every(
          (p) => ['BBL', 'BambuSupplement'].contains(p['vendor']),
        ),
        isTrue,
      );
      await catalog.loadForPrinter('Prusa');
      expect(catalog.processes, isNotEmpty);
      expect(catalog.processes.every((p) => p['vendor'] == 'Prusa'), isTrue);
    },
  );
  test(
    'centered and concave bed outlines reject positions outside their polygon',
    () {
      const diamond = PrinterProfile(
        'Delta',
        'delta',
        200,
        300,
        200,
        .4,
        1,
        'Delta',
        .2,
        'Delta',
        -100,
        -100,
        [
          [0, -100],
          [100, 0],
          [0, 100],
          [-100, 0],
        ],
      );
      expect(diamond.containsPoint(100, 100), isTrue);
      expect(diamond.containsPoint(100, 0), isTrue);
      expect(diamond.containsPoint(0, 0), isFalse);
      expect(diamond.containsRect([95, 95, 105, 105]), isTrue);
      expect(diamond.containsRect([0, 0, 10, 10]), isFalse);
      const notched = PrinterProfile(
        'Notched',
        'notched',
        100,
        100,
        100,
        .4,
        1,
        'Notched',
        .2,
        'Test',
        0,
        0,
        [
          [0, 0],
          [100, 0],
          [100, 100],
          [60, 100],
          [60, 40],
          [40, 40],
          [40, 100],
          [0, 100],
        ],
      );
      expect(notched.containsRect([10, 10, 90, 90]), isFalse);
      expect(notched.containsRect([10, 10, 30, 90]), isTrue);
    },
  );
  test(
    'all bundled profiles use the catalog version and valid bed limits',
    () async {
      final controller = StudioController();
      addTearDown(controller.dispose);
      for (final printer in PrinterProfile.values) {
        controller.printer = printer;
        controller.baseProfile = jsonDecode(
          await rootBundle.loadString('assets/profiles/${printer.id}.json'),
        );
        expect(
          controller.baseProfile['version'],
          version,
          reason: printer.presetName,
        );
        expect(controller.usableArea, hasLength(4), reason: printer.presetName);
        expect(
          controller.exclusionAreas,
          isA<List<List<double>>>(),
          reason: printer.presetName,
        );
      }
    },
  );
  testWidgets(
    'printer picker searches the full catalog and returns a non-Bambu profile',
    (tester) async {
      PrinterProfile? choice;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  choice = await showPrinterPicker(context, PrinterProfile.p1s);
                },
                child: const Text('Choose printer'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Choose printer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Prusa MK4 0.4');
      await tester.pumpAndSettle();
      final tile = find.byType(ListTile).first;
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(choice, isNotNull);
      expect(choice!.isBambu, isFalse);
      expect(choice!.presetName, contains('MK4'));
    },
  );
}
