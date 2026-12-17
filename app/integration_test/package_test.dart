import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/services/slicer_engine.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final packages = <String, String>{};
  binding.reportData = {'packages': packages};
  for (final id in [
    'p1s',
    'p2s-0-4-nozzle',
    'x1c',
    'h2d-0-4-nozzle',
    'h3c-0-4-nozzle',
    'a1',
    'a1mini',
  ]) {
    testWidgets('printer package $id', (tester) async {
      final printer = PrinterProfile.values.firstWhere((p) => p.id == id);
      final dir = Platform.isIOS
          ? await Directory.systemTemp.createTemp('remote-package-')
          : await getApplicationDocumentsDirectory();
      if (Platform.isIOS) addTearDown(() => dir.delete(recursive: true));
      final profile = File('${dir.path}/$id.json');
      await profile.writeAsString(
        await rootBundle.loadString('assets/profiles/$id.json'),
      );
      final vertices = MeshData.demo().transformed(.2, 0, printer.bed);
      for (var i = 1; i < vertices.length; i += 3) {
        vertices[i] += (printer.depth - printer.bed) / 2;
      }
      final output = '${dir.path}/$id.gcode', package = '$output.3mf';
      await SlicerEngine().slice(
        vertices,
        profile.path,
        jsonEncode({
          'layer_height': printer.defaultLayer,
          'package_path': package,
        }),
        output,
        (_) {},
      );
      final bytes = await File(package).readAsBytes();
      expect(bytes.take(2), [80, 75]);
      expect(bytes.length, greaterThan(1000));
      packages[id] = base64Encode(bytes);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
