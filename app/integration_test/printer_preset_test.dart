import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/orca_printer_import.dart';
import 'package:plate_studio/services/printer_selection.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

import 'remote_test_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'a local Klipper preset survives relaunch and changes generated G-code',
    (_) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }
      final dir = await Directory.systemTemp.createTemp('desktop-profile-');
      addTearDown(() => dir.delete(recursive: true));
      final setup = PrinterSetupStore(File('${dir.path}/setup.json'));
      Future<StudioController> launch() async {
        final c = StudioController(setupStore: setup);
        addTearDown(c.dispose);
        await c.initialize(restoreSavedPrinter: true);
        expect(c.error, isNull);
        return c;
      }

      final c = await launch();
      const model = 'Elegoo Centauri Carbon 0.4 nozzle';
      final stock = PrinterProfile.values.singleWhere(
        (p) => p.presetName == model,
      );
      await c.applyPrinterSetup([stock.id]);
      expect(c.error, isNull);
      final previous = c.baseProfile['machine_start_gcode'];
      const literalStart = r'; MOBILE_SLICER_LITERAL_START \n literal';
      const literalEnd = r'; MOBILE_SLICER_LITERAL_END \r literal';
      const start = '; MOBILE_SLICER_START_CHECK\n$literalStart\nG90';
      const end = 'M400\n$literalEnd\n; MOBILE_SLICER_END_CHECK';
      final file = File('${dir.path}/klipper.json');
      await file.writeAsString(
        jsonEncode({
          'from': 'User',
          'name': 'Tablet Klipper test',
          'inherits': model,
          'gcode_flavor': 'klipper',
          'machine_start_gcode': start,
          'machine_end_gcode': end,
          'print_host': 'ignored.invalid',
          'post_process': 'ignored',
        }),
      );
      final preset = (await readOrcaPrinters(
        XFile(file.path),
        PrinterProfile.values,
      )).single;
      await c.importPrinterPreset(preset);
      expect(c.printerIsImported, isTrue);
      expect(c.activePrinterConnection, isNull);
      expect(c.baseProfile['machine_start_gcode'], start);
      expect(c.configuredPrinters, containsAll([stock, c.printer]));
      expect(await setup.file.readAsString(), isNot(contains('ignored')));
      final restored = await launch();
      expect(restored.printer, c.printer);
      expect(restored.baseProfile['machine_end_gcode'], end);
      expect(restored.processes, isNotEmpty);
      expect(restored.filaments, isNotEmpty);
      restored.demo();
      restored.editObject(scale: List.filled(3, 2 / 3));
      await restored.slice();
      expect(restored.error, isNull);
      final code = await File(restored.output!).readAsString();
      expect(code, contains('\n$literalStart\n'));
      expect(code, contains('\n$literalEnd\n'));
      final first = code.indexOf('\n; MOBILE_SLICER_START_CHECK\n');
      final last = code.indexOf('\n; MOBILE_SLICER_END_CHECK\n');
      expect(first, greaterThan(0));
      expect(last, greaterThan(first));
      expect(
        code.substring(first, last),
        contains(RegExp(r'^G1 .*E', multiLine: true)),
      );
      final project = await restored.saveProject();
      expect(restored.error, isNull);
      expect(project, isNotNull);
      restored.newProject();
      await restored.importFiles([XFile(project!)]);
      expect(restored.error, isNull);
      expect(restored.printer, c.printer);
      expect(restored.baseProfile['machine_start_gcode'], start);
      await restored.removeImportedPrinter();
      expect(restored.printer, stock);
      expect(restored.baseProfile['machine_start_gcode'], previous);
      expect(restored.output, isNull);
      expect((await setup.read()).imported, isEmpty);
      // Other devices can open the project without installing a printer into
      // their library or mistaking its custom firmware settings for defaults.
      final other = await launch();
      await other.importFiles([XFile(project)]);
      expect(other.error, isNull);
      expect(other.printer, stock);
      expect(other.baseProfile['machine_end_gcode'], end);
      expect((await setup.read()).imported, isEmpty);
      await other.slice();
      expect(other.error, isNull);
      final reopenedCode = await File(other.output!).readAsString();
      expect(reopenedCode, contains('\n$literalStart\n'));
      expect(reopenedCode, contains('\n$literalEnd\n'));
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
