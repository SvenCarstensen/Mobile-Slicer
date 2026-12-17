import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/services/slicer_engine.dart';
import 'package:plate_studio/services/workspace_engine.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  Directory? temporary;
  setUpAll(() async {
    if (Platform.isIOS) {
      temporary = await Directory.systemTemp.createTemp('remote-catalog-');
    }
    dir = temporary ?? await getApplicationDocumentsDirectory();
  });
  tearDownAll(() async {
    await temporary?.delete(recursive: true);
  });
  testWidgets(
    'all registered Orca machine presets load in the active engine',
    (tester) async {
      final issues = <String>[];
      final warnings = <String, dynamic>{};
      for (final printer in PrinterProfile.values) {
        final profile = File('${dir.path}/${printer.id}.json');
        await profile.writeAsString(
          await rootBundle.loadString('assets/profiles/${printer.id}.json'),
        );
        try {
          final result = await const WorkspaceEngine().call({
            'operation': 'validate_profile',
            'profile': profile.path,
          });
          if ((result['errors'] as Map).isNotEmpty) {
            warnings[printer.presetName] = result['errors'];
          }
          if (result['model'] != printer.label ||
              (result['nozzles'] as List).length != printer.extruders) {
            issues.add('${printer.presetName}: $result');
          }
        } catch (e) {
          issues.add('${printer.presetName}: $e');
        }
      }
      await File(
        '${dir.path}/orca-profile-warnings.json',
      ).writeAsString(jsonEncode(warnings));
      expect(issues, isEmpty, reason: issues.join('\n'));
    },
    timeout: Timeout(Duration(minutes: Platform.isIOS ? 40 : 15)),
  );
  // Exercise every manufacturer plus distinct G-code dialects and bed origins.
  final selected = <String, PrinterProfile>{};
  for (final p in PrinterProfile.values) {
    selected.putIfAbsent(p.vendor, () => p);
    selected.putIfAbsent('flavor:${p.gcodeFlavor}', () => p);
    if (p.originX != 0 || p.originY != 0) {
      selected.putIfAbsent('origin:${p.vendor}', () => p);
    }
  }
  selected['BBL'] = PrinterProfile.p1s;
  for (final p in PrinterProfile.values.where(
    (p) => p.presetName.contains('H3C') || p.presetName.contains('P3C'),
  )) {
    selected[p.id] = p;
  }
  const allProfiles = bool.fromEnvironment('ALL_PRINTER_PROFILES');
  for (final printer
      in allProfiles ? PrinterProfile.values : selected.values.toSet()) {
    testWidgets('slices ${printer.presetName}', (tester) async {
      final profile = File('${dir.path}/${printer.id}.json');
      await profile.writeAsString(
        await rootBundle.loadString('assets/profiles/${printer.id}.json'),
      );
      final vertices = MeshData.demo().transformed(
        printer.defaultLayer > 1 ? 2 : .2,
        0,
        printer.bed,
      );
      for (var i = 1; i < vertices.length; i += 3) {
        vertices[i] += (printer.depth - printer.bed) / 2;
      }
      final output = '${dir.path}/${printer.id}.gcode';
      await SlicerEngine().slice(
        vertices,
        profile.path,
        jsonEncode({
          'layer_height': printer.defaultLayer,
          'origin': [printer.originX, printer.originY],
        }),
        output,
        (_) {},
      );
      final text = await File(output).readAsString();
      expect(
        RegExp(r'^G1 .*E', multiLine: true).allMatches(text).length,
        greaterThan(10),
      );
      expect(text, contains(printer.label));
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
  testWidgets('engine schema, project round-trip and toolpath preview', (
    tester,
  ) async {
    final api = WorkspaceEngine();
    final schema = await api.call({
      'operation': 'schema',
      'profile': '${dir.path}/p1s.json',
    });
    expect((schema['fields'] as List).length, greaterThan(300));
    final stl = File('${dir.path}/cube.stl');
    await stl.writeAsBytes(MeshData.demo().toBinaryStl(1, 0, 256));
    final multi =
        jsonDecode(await File('${dir.path}/p1s.json').readAsString())
            as Map<String, dynamic>;
    multi['filament_diameter'] = ['1.75', '1.75'];
    multi['filament_colour'] = ['#00FF00', '#0000FF'];
    multi['filament_settings_id'] = List.filled(
      2,
      (multi['filament_settings_id'] as List).first,
    );
    final multiProfile = File('${dir.path}/multi-profile.json');
    await multiProfile.writeAsString(jsonEncode(multi));
    final project = '${dir.path}/test.3mf';
    await api.call({
      'operation': 'project',
      'path': project,
      'profile': multiProfile.path,
      'objects': [
        {
          'path': stl.path,
          'name': 'Round-trip cube',
          'filament': 2,
          'layerRanges': [
            [0, 5, .1],
            [5, 20, .2],
          ],
        },
      ],
    });
    final loaded = await api.call({
      'operation': 'import',
      'path': project,
      'directory': '${dir.path}/imported',
    });
    expect(loaded['objects'], isNotEmpty);
    expect(loaded['objects'][0]['settings']['extruder'], '2');
    expect(loaded['objects'][0]['layerRanges'], [
      [0, 5, .1],
      [5, 20, .2],
    ]);
    final preview = await api.call({
      'operation': 'preview',
      'path': '${dir.path}/p1s.gcode',
      'output': '${dir.path}/preview.json',
    });
    expect(preview['layers'], greaterThan(10));
  });
}
