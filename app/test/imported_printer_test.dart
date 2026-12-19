import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/imported_printer.dart';
import 'package:plate_studio/services/orca_printer_import.dart';
import 'package:plate_studio/services/printer_selection.dart';

final _base = PrinterProfile.values.firstWhere(
  (printer) => printer.presetName == 'Elegoo Centauri Carbon 0.4 nozzle',
);
const _name = 'Local Centauri';
const _start = 'M117 Local fixture\n';
const _end = 'M117 Finished\n';
const _settings = <String, dynamic>{
  'gcode_flavor': 'klipper',
  'machine_start_gcode': _start,
  'machine_end_gcode': _end,
  'retraction_length': ['0.71'],
};

OrcaPrinterPreset _preset({
  String name = _name,
  Map<String, dynamic> settings = _settings,
}) => validateOrcaPrinter(name, _base, settings);

class _FailingPrinterSetupStore extends PrinterSetupStore {
  _FailingPrinterSetupStore(super.file);

  bool failWrites = false;

  @override
  Future<void> write(PrinterSetupData setup) async {
    if (failWrites) throw const FileSystemException('Injected write failure');
    await super.write(setup);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FailingPrinterSetupStore store;

  Future<void> saveStock(PrinterProfile printer) => store.write(
    PrinterSetupData(
      completed: true,
      selectedPresetIds: [printer.id],
      activePresetId: printer.id,
    ),
  );

  Future<StudioController> launch() async {
    final controller = StudioController(setupStore: store);
    addTearDown(controller.dispose);
    await controller.initialize(restoreSavedPrinter: true);
    expect(controller.error, isNull);
    expect(controller.needsPrinterSetup, isFalse);
    return controller;
  }

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('orca-local-printer-');
    addTearDown(() => dir.delete(recursive: true));
    store = _FailingPrinterSetupStore(File('${dir.path}/printer-setup.json'));
    await saveStock(_base);
  });

  test(
    'restores a local printer and keeps stock profiles and connections separate',
    () async {
      final controller = await launch();
      final stockProfile = Map.of(controller.baseProfile);
      final stockProcesses = controller.processes;
      final stockFilaments = controller.filaments;
      for (final choices in [stockProcesses, stockFilaments]) {
        expect(
          choices.any(
            (preset) =>
                (preset['compatible'] as List?)?.contains(_base.presetName) ??
                false,
          ),
          isTrue,
        );
      }
      const stockConnection = PrinterConnectionConfig(
        hostType: PrintHostType.moonraker,
        host: 'http://printer.example.invalid',
      );
      controller.printerConnections = {_base.id: stockConnection};
      expect(controller.activePrinterConnection, same(stockConnection));

      const skipped = {
        'print_host': 'https://discarded.example.invalid',
        'printhost_apikey': 'discarded-test-api-key',
        'printhost_password': 'discarded-test-password',
        'post_process': ['discarded-test-script'],
        'bed_custom_model': '/discarded-test-model.stl',
        'wall_loops': 'discarded-test-wall-setting',
      };
      await controller.importPrinterPreset(
        _preset(settings: {..._settings, ...skipped}),
      );
      final imported = controller.printer as ImportedPrinter;
      expect(imported.id, isNot(_base.id));
      expect(imported.presetName, _name);
      expect(imported.source.base, same(_base));
      expect(imported.bedShape, _base.bedShape);
      expect(imported.nozzle, _base.nozzle);
      expect(imported.extruders, _base.extruders);
      expect(controller.baseProfile, {
        ...stockProfile,
        ..._settings,
        'printer_settings_id': _name,
      });
      expect(controller.processes, stockProcesses);
      expect(controller.filaments, stockFilaments);
      expect(controller.activePrinterConnection, isNull);
      expect(controller.printerConnections, {_base.id: stockConnection});
      expect(PrinterProfile.values, isNot(contains(imported)));

      final saved = await store.read();
      expect(saved.resolveProfiles(), [_base, imported]);
      expect(saved.resolveActive(), imported);
      expect(saved.imported.single.source.config, _settings);
      final raw = await store.file.readAsString();
      final records = (jsonDecode(raw) as Map)['importedPrinters'] as List;
      expect((records.single as Map)['config'], _settings);
      for (final field in skipped.keys) {
        expect(raw, isNot(contains(field)));
      }
      expect(raw, isNot(contains('discarded')));
      expect(raw, isNot(contains(stockConnection.host)));

      final restored = await launch();
      expect(restored.printer, imported);
      expect(restored.configuredPrinters, [_base, imported]);
      expect(restored.baseProfile, controller.baseProfile);
      expect(restored.processes, stockProcesses);
      expect(restored.filaments, stockFilaments);

      await controller.changePrinter(_base);
      expect(controller.error, isNull);
      expect(controller.baseProfile, stockProfile);
      expect(controller.processes, stockProcesses);
      expect(controller.filaments, stockFilaments);
      expect(controller.activePrinterConnection, same(stockConnection));
      final stockLaunch = await launch();
      expect(stockLaunch.printer, _base);
      expect(stockLaunch.configuredPrinters, [_base, imported]);
      expect(stockLaunch.baseProfile, stockProfile);
    },
  );

  test(
    'deduplicates equivalent imports and preserves names for distinct variants',
    () async {
      final controller = await launch();
      await controller.importPrinterPreset(_preset(name: _base.presetName));
      final first = controller.printer as ImportedPrinter;
      final firstName = '${_base.presetName} (2)';
      expect(first.presetName, firstName);

      await controller.importPrinterPreset(
        _preset(
          name: _base.presetName,
          settings: Map.fromEntries(_settings.entries.toList().reversed),
        ),
      );
      expect(controller.printer.id, first.id);
      expect(controller.availablePrinters.whereType<ImportedPrinter>(), [
        first,
      ]);
      expect((await store.read()).imported, [first]);

      const differentStart = 'M117 Second local fixture\n';
      await controller.importPrinterPreset(
        _preset(
          name: _base.presetName,
          settings: {..._settings, 'machine_start_gcode': differentStart},
        ),
      );
      final second = controller.printer as ImportedPrinter;
      final secondName = '${_base.presetName} (3)';
      expect(second.id, isNot(first.id));
      expect(second.presetName, secondName);
      expect(controller.baseProfile['machine_start_gcode'], differentStart);
      expect(controller.availablePrinters.whereType<ImportedPrinter>(), [
        first,
        second,
      ]);

      final restored = await launch();
      expect(restored.configuredPrinters, [_base, first, second]);
      expect(restored.printer, second);
      expect(restored.printer.presetName, secondName);
      await restored.changePrinter(restored.configuredPrinters[1]);
      expect(restored.printer, first);
      expect(restored.printer.presetName, firstName);
      expect(restored.baseProfile['machine_start_gcode'], _start);
      await restored.removeImportedPrinter();

      final afterRemoval = await launch();
      expect(afterRemoval.configuredPrinters, [_base, second]);
      await afterRemoval.changePrinter(afterRemoval.configuredPrinters.last);
      expect(afterRemoval.error, isNull);
      expect(afterRemoval.printer.presetName, secondName);
      expect(afterRemoval.baseProfile['printer_settings_id'], secondName);
      expect(afterRemoval.baseProfile['machine_start_gcode'], differentStart);
    },
  );

  test(
    'a failed setup write restores the printer, project and catalog',
    () async {
      await saveStock(PrinterProfile.p1s);
      final controller = await launch();
      controller.demo();
      controller.objects = [
        controller.objects.single.copyWith(layerProfile: const [0, .2, 30, .1]),
      ];
      controller.setSetting('layer_height', '0.16');
      final model = controller.objects.single;
      final rendered = controller.renderedMesh;
      final revision = controller.revision;
      final profile = Map.of(controller.baseProfile);
      final processes = controller.processes;
      final filaments = controller.filaments;
      final processName = controller.processName;
      final filamentName = controller.filamentName;
      final savedBefore = await store.file.readAsString();

      store.failWrites = true;
      await expectLater(
        controller.importPrinterPreset(_preset()),
        throwsA(isA<FileSystemException>()),
      );
      expect(controller.busy, isFalse);
      expect(controller.printer, PrinterProfile.p1s);
      expect(
        controller.availablePrinters.whereType<ImportedPrinter>(),
        isEmpty,
      );
      expect(controller.configuredPrinters, [PrinterProfile.p1s]);
      expect(controller.baseProfile, profile);
      expect(controller.processes, processes);
      expect(controller.filaments, filaments);
      expect(controller.processName, processName);
      expect(controller.filamentName, filamentName);
      expect(controller.overrides, {'layer_height': '0.16'});
      expect(controller.objects.single, same(model));
      expect(controller.selection, same(model));
      expect(controller.renderedMesh, same(rendered));
      expect(controller.revision, revision);
      expect(await store.file.readAsString(), savedBefore);

      store.failWrites = false;
      await controller.importPrinterPreset(_preset());
      expect(controller.printerIsImported, isTrue);
      expect(controller.objects.single.mesh, same(model.mesh));
      expect(controller.objects.single.layerProfile, isEmpty);
      expect((await store.read()).resolveActive(), controller.printer);
    },
  );

  test(
    'deleting a local printer restores stock and discards stale selections',
    () async {
      final controller = await launch();
      final stockProfile = Map.of(controller.baseProfile);
      controller.demo();
      await controller.importPrinterPreset(_preset());
      final removed = controller.printer as ImportedPrinter;
      controller.setSetting('layer_height', '0.14');
      controller.setSetting('layer_height', '0.16');
      controller.undo();
      expect(controller.canUndo, isTrue);
      expect(controller.canRedo, isTrue);

      await controller.removeImportedPrinter();
      expect(controller.printer, _base);
      expect(controller.baseProfile, stockProfile);
      expect(controller.configuredPrinters, [_base]);
      expect(controller.availablePrinters, isNot(contains(removed)));
      expect(controller.canRedo, isFalse);
      while (controller.canUndo) {
        controller.undo();
        expect(controller.printer, _base);
      }
      while (controller.canRedo) {
        controller.redo();
        expect(controller.printer, _base);
      }

      await controller.changePrinter(removed);
      expect(controller.printer, _base);
      expect(controller.error, isNotNull);
      final saved = await store.read();
      expect(saved.imported, isEmpty);
      expect(saved.activePresetId, _base.id);
      expect(saved.selectedPresetIds, [_base.id]);
      final restored = await launch();
      expect(restored.printer, _base);
      expect(restored.baseProfile, stockProfile);
      expect(restored.availablePrinters.whereType<ImportedPrinter>(), isEmpty);
    },
  );
}
