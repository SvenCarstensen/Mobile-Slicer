import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'standalone multi-object project, slice package, preview and device UI',
    (tester) async {
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      expect(c.fields.length, greaterThan(300));
      c.demo();
      c.editObject(
        name: 'Part A',
        position: [60, 60, 0],
        rotation: [0, 0, 30],
        scale: [.5, .5, .5],
      );
      c.setSetting('wall_loops', '3', perObject: true);
      c.duplicate();
      c.arrange();
      c.addPlate();
      c.demo();
      c.editObject(name: 'Second plate', scale: [.4, .4, .4]);
      c.selectPlate(0);
      c.configurePlate(name: 'Main plate', locked: true);
      final state = c.objects
          .map(
            (o) => [
              o.name,
              o.plate,
              o.position,
              o.rotation,
              o.scale,
              o.overrides,
            ],
          )
          .toList();
      final saved = await c.saveProject();
      expect(c.error, isNull);
      expect(saved, isNotNull);
      c.newProject();
      await c.importFiles([XFile(saved!)]);
      expect(c.error, isNull);
      expect(c.plates.length, 2);
      expect(c.plates.first, 'Main plate');
      expect(c.lockedPlates, {0});
      expect(
        c.objects
            .map(
              (o) => [
                o.name,
                o.plate,
                o.position,
                o.rotation,
                o.scale,
                o.overrides,
              ],
            )
            .toList(),
        state,
      );
      await tester.pumpWidget(PlateStudioApp(controller: c));
      await tester.pumpAndSettle();
      expect(find.text('Mobile Slicer'), findsOneWidget);
      expect(find.text('Part A'), findsOneWidget);
      await binding.takeScreenshot('studio-prepare');
      await capture('prepare');
      await tester.tap(find.text('Slice plate'));
      final end = DateTime.now().add(const Duration(minutes: 2));
      while (c.busy && DateTime.now().isBefore(end)) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(c.error, isNull);
      expect(c.output, isNotNull);
      expect(c.printPackage, isNotNull);
      expect(await File(c.printPackage!).length(), greaterThan(1000));
      expect(c.toolpath!.layers.length, greaterThan(20));
      expect(c.selectedTab, 1);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      c.setPreviewLayer(10);
      await tester.pumpAndSettle();
      await binding.takeScreenshot('studio-preview');
      await capture('preview');
      c.setPreviewLayer(c.toolpath!.layers.length - 1);
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await binding.takeScreenshot('studio-preview-3d');
      await capture('preview3d');
      c.setTab(2);
      await tester.pumpAndSettle();
      expect(
        find.text('Direct LAN connection · Open Bamboo Networking'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await binding.takeScreenshot('studio-device');
      await capture('device');
      c.setTab(3);
      await tester.pumpAndSettle();
      expect(find.text('Second plate'), findsOneWidget);
      expect(tester.takeException(), isNull);
      binding.reportData ??= {};
      binding.reportData!['gcode'] = {
        'workspace': await File(c.output!).readAsString(),
      };
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Future<void> capture(String name) async {
  if (const bool.fromEnvironment('CAPTURE_NATIVE')) {
    debugPrint('CAPTURE_NATIVE:$name');
    await Future<void>.delayed(const Duration(seconds: 4));
  }
}
