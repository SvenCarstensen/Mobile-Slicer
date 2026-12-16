import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final (nozzle, material, height) in const [
    ('0.4', 'Generic PLA @Prusa MK3.5', '0.20'),
    ('0.6', 'Elegoo ASA @System', '0.25'),
  ]) {
    testWidgets(
      'Prusa MK3.5 $nozzle mm loads presets and slices a 20 mm cube',
      (tester) async {
        final studio = StudioController();
        addTearDown(studio.dispose);
        await studio.initialize();
        expect(studio.error, isNull);
        expect(studio.fields, isNotEmpty);

        final printer = PrinterProfile.values.singleWhere(
          (p) => p.presetName == 'Prusa MK3.5 $nozzle nozzle',
        );
        await studio.changePrinter(printer);
        expect(studio.error, isNull);
        expect(studio.processName, '${height}mm Standard @MK3.5');
        final filament = studio.filaments.firstWhere(
          (f) => f['name'] == material,
        );
        await studio.choosePreset(filament, true);
        expect(studio.error, isNull);
        expect(studio.filamentNames.first, material);
        expect(studio.fields, isNotEmpty);

        studio.demo();
        studio.editObject(scale: [2 / 3, 2 / 3, 2 / 3]);
        await studio.slice();
        expect(studio.error, isNull);
        final gcode = await File(studio.output!).readAsString();
        final extrusions = RegExp(r'^G1 [XY].* E\d*\.?\d+', multiLine: true);
        expect(extrusions.allMatches(gcode).length, greaterThan(100));
        final layers = studio.toolpath!.layers;
        expect(layers.length, greaterThan(70));
        expect(layers.last.z, closeTo(20, 0.3));
      },
    );
  }
}
