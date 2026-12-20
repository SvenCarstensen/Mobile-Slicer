import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/layer_events.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';
import 'package:plate_studio/services/orca_printer_import.dart';
import 'package:plate_studio/services/printer_selection.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

import 'remote_test_fixture.dart';

const _remoteAndroid = bool.fromEnvironment('LAYER_EVENTS_TEST_REMOTE');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'preview edits exact layer events for a Bambu package and the Snapmaker U1',
    (tester) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS || _remoteAndroid) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }
      final dir = await Directory.systemTemp.createTemp(
        'layer-events-fixture-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final c = StudioController(
        setupStore: PrinterSetupStore(File('${dir.path}/setup.json')),
      );
      addTearDown(c.dispose);
      await c.initialize(restoreSavedPrinter: true);
      expect(c.error, isNull);
      final u1 = PrinterProfile.values.singleWhere(
        (profile) => profile.presetName == 'Snapmaker U1 (0.4 nozzle)',
      );
      await c.applyPrinterSetup(['a1', u1.id]);
      expect(c.error, isNull);

      void cube() {
        c.demo();
        c.editObject(scale: List.filled(3, 1 / 3));
      }

      Future<void> tapKey(String label) async {
        final button = find.byKey(Key(label));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      cube();
      await c.slice();
      expect(c.error, isNull);
      final a1Reference = await File(c.output!).readAsString();
      final a1Selected = _selectThirdLayer(c, a1Reference);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: c,
              builder: (_, _) => ToolpathView(controller: c),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapKey('layer-events-open');
      expect(
        find.text('Before layer 3 · Z ${a1Selected / 10000} mm'),
        findsOneWidget,
      );
      await tapKey('layer-event-pause');
      expect(c.layerEvents.single.height, a1Selected);
      expect(c.output, isNull);
      expect(c.printPackage, isNull);
      expect(c.toolpath, isNotNull);

      c.addPlate();
      cube();
      expect(c.layerEvents, isEmpty);
      c.selectPlate(0);
      expect(c.layerEvents.single.height, a1Selected);
      final saved = await c.saveProject();
      expect(c.error, isNull);
      c.newProject();
      expect(c.layerEvents, isEmpty);
      await c.importFiles([XFile(saved!)]);
      expect(c.error, isNull);
      expect(c.plates, hasLength(2));
      expect(c.layerEvents.single.height, a1Selected);
      await c.slice();
      expect(c.error, isNull);
      final a1 = await File(c.output!).readAsString();
      _expectEventOnThirdLayer(a1, c.layerEvents.single, 'M400 U1');
      expect(await _packagedGcode(c.printPackage!), a1);
      c.selectPlate(1);
      expect(c.layerEvents, isEmpty);
      expect(c.output, isNull);
      await c.slice();
      expect(c.error, isNull);
      expect(
        await File(c.output!).readAsString(),
        isNot(contains('MOBILE_SLICER_LAYER_EVENT')),
      );

      c.newProject();
      await c.changePrinter(u1);
      expect(c.error, isNull);
      cube();
      await c.slice();
      expect(c.error, isNull);
      final u1Selected = _selectThirdLayer(
        c,
        await File(c.output!).readAsString(),
      );
      await tester.pumpAndSettle();
      await tapKey('layer-events-open');
      expect(find.byKey(const Key('layer-event-pause')), findsNothing);
      expect(
        find.text(
          'The printer pauses for you to change filament and resume the print.',
        ),
        findsOneWidget,
      );
      await tapKey('layer-event-color-#FACC15');
      await tapKey('layer-event-filament-change');
      expect(c.layerEvents.single.toJson(), {
        'kind': 'filament_change',
        'z': u1Selected,
        'color': '#FACC15',
      });
      expect(c.output, isNull);
      await c.slice();
      expect(c.error, isNull);
      _expectEventOnThirdLayer(
        await File(c.output!).readAsString(),
        c.layerEvents.single,
        'M600',
      );

      _selectThirdLayer(c, await File(c.output!).readAsString());
      await tester.pumpAndSettle();
      await tapKey('layer-events-open');
      await tapKey('layer-event-color-#E53935');
      await tapKey('layer-event-filament-change');
      expect(c.layerEvents.single.color, '#E53935');
      expect(c.output, isNull);
      await tester.pumpAndSettle();
      await tapKey('layer-events-open');
      await tapKey('remove-layer-event-$u1Selected');
      expect(c.layerEvents, isEmpty);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await c.slice();
      expect(c.error, isNull);
      expect(
        await File(c.output!).readAsString(),
        isNot(contains('MOBILE_SLICER_LAYER_EVENT')),
      );

      // A U1 profile can explicitly opt into the stock Klipper pause command.
      final file = File('${dir.path}/u1-pause.json');
      await file.writeAsString(
        jsonEncode({
          'from': 'User',
          'name': 'Layer event pause fixture',
          'inherits': u1.presetName,
          'gcode_flavor': 'klipper',
          'machine_pause_gcode': 'PAUSE',
        }),
      );
      final preset = (await readOrcaPrinters(
        XFile(file.path),
        PrinterProfile.values,
      )).single;
      await c.importPrinterPreset(preset);
      expect(c.error, isNull);
      await c.slice();
      expect(c.error, isNull);
      _selectThirdLayer(c, await File(c.output!).readAsString());
      c.setLayerEvent(LayerEventKind.pause);
      await c.slice();
      expect(c.error, isNull);
      _expectEventOnThirdLayer(
        await File(c.output!).readAsString(),
        c.layerEvents.single,
        'PAUSE',
      );
      c.setSetting('layer_height', '0.29');
      await c.slice();
      expect(c.error, contains(LayerEvent.unmatched));
      expect(c.output, isNull);
      expect(c.toolpath, isNull);
      c.removeLayerEvent(c.layerEvents.single.height);
      await c.slice();
      expect(c.error, isNull);
      expect(c.output, isNotNull);
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

final _layers = RegExp(
  r'^;(?: CHANGE_LAYER|LAYER_CHANGE)\r?\n;(?: Z_HEIGHT: |Z:)([\d.]+)',
  multiLine: true,
);

int _selectThirdLayer(StudioController c, String code) {
  final layers = _layers.allMatches(code).toList();
  expect(layers.length, greaterThan(4));
  final z = double.parse(layers[2].group(1)!);
  final height = LayerEvent.heightFor(z);
  expect(c.layerEventNumber(height), 3);
  final previewIndex = c.toolpath!.layers.indexWhere(
    (layer) => LayerEvent.heightFor(layer.z) == height,
  );
  expect(previewIndex, isNonNegative);
  c.setPreviewLayer(previewIndex);
  return height;
}

void _expectEventOnThirdLayer(String code, LayerEvent event, String command) {
  final layers = _layers.allMatches(code).toList();
  final third = code.substring(layers[2].start, layers[3].start);
  expect(third, contains('${event.marker}\n$command\n'));
  expect(event.height, LayerEvent.heightFor(double.parse(layers[2].group(1)!)));
  expect(
    RegExp(r'^; MOBILE_SLICER_LAYER_EVENT ', multiLine: true).allMatches(code),
    hasLength(1),
  );
  final resumed = third.substring(third.indexOf('${event.marker}\n$command\n'));
  expect(resumed, contains(RegExp(r'^G[123] .*E', multiLine: true)));
}

Future<String> _packagedGcode(String path) async {
  final zip = await File(path).readAsBytes();
  final bytes = ByteData.sublistView(zip);
  int word(int offset) => bytes.getUint16(offset, Endian.little);
  int dword(int offset) => bytes.getUint32(offset, Endian.little);
  // Orca writes an archive with a small central directory and no ZIP comment.
  final end = zip.length - 22;
  expect(dword(end), 0x06054b50);
  var offset = dword(end + 16);
  if (offset == 0xffffffff) {
    final locator = end - 20;
    expect(dword(locator), 0x07064b50);
    final zip64End = bytes.getUint64(locator + 8, Endian.little);
    expect(dword(zip64End), 0x06064b50);
    offset = bytes.getUint64(zip64End + 48, Endian.little);
  }
  while (dword(offset) == 0x02014b50) {
    final nameEnd = offset + 46 + word(offset + 28);
    final name = utf8.decode(zip.sublist(offset + 46, nameEnd));
    if (name == 'Metadata/plate_1.gcode') {
      final size = dword(offset + 20);
      final local = dword(offset + 42);
      expect(dword(local), 0x04034b50);
      final start = local + 30 + word(local + 26) + word(local + 28);
      final data = zip.sublist(start, start + size);
      final method = word(offset + 10);
      expect(method, anyOf(0, 8));
      return utf8.decode(
        method == 0 ? data : ZLibDecoder(raw: true).convert(data),
      );
    }
    offset = nameEnd + word(offset + 30) + word(offset + 32);
  }
  fail('Printer package has no first-plate G-code.');
}
