import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/paint_selection.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/l10n/language.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/platform/model_viewport.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/services/workspace_engine.dart';

import 'remote_test_fixture.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'paint toolbar regions are saved to 3MF and reach the original slicer',
    (tester) async {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      expectBlankServerSettings(settings);
      if (Platform.isIOS) {
        await settings.save(remoteTestConfig());
        addTearDown(() => forgetTestServer(settings));
      }
      final directory = await Directory.systemTemp.createTemp('paint-tools-');
      addTearDown(() => directory.delete(recursive: true));
      final language = LanguagePreference(
        file: File('${directory.path}/language'),
        initial: 'en',
      );
      addTearDown(language.dispose);
      final c = StudioController();
      var mountedInStudio = false;
      addTearDown(() {
        if (!mountedInStudio) c.dispose();
      });
      await c.initialize();
      expect(c.error, isNull);
      c.demo();
      c.editObject(scale: [.4, .4, .4]);
      await c.setFilament(
        c.filaments.singleWhere((f) => f['name'] == c.filamentName),
        1,
      );
      expect(c.error, isNull);
      c.setSetting('enable_prime_tower', '0');
      c.configurePaint(tool: 'material', value: 2);
      mountedInStudio = true;
      await tester.pumpWidget(
        PlateStudioApp(
          controller: c,
          language: language,
          showFirstRunWizard: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ModelViewport), findsOneWidget);

      Future<void> choose(String label) async {
        await tester.tap(find.byKey(const Key('paint-selection')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      Future<bool> applyFacet(int facet) async {
        final viewport = tester.widget<ModelViewport>(
          find.byType(ModelViewport),
        );
        final accepted = await viewport.onPaintRegion!(
          c.selectedId!,
          facet,
          viewport.paintTool,
          viewport.paintValue,
          viewport.revision,
          viewport.paintConfiguration,
        );
        await tester.pumpAndSettle();
        return accepted;
      }

      await choose('Smart Fill');
      expect(c.paintSelection, PaintSelection.smartFill);
      expect(find.byKey(const Key('smart-fill-angle')), findsOneWidget);
      expect(await applyFacet(2), isTrue);
      expect(c.selection!.paint['material'], {2: 2, 3: 2});

      await choose('Paint Bucket');
      expect(c.paintSelection, PaintSelection.bucket);
      c.configurePaint(value: 0);
      await tester.pumpAndSettle();
      expect(await applyFacet(3), isTrue);
      expect(c.selection!.paint['material'], isEmpty);
      c.undo();
      await tester.pumpAndSettle();
      expect(c.selection!.paint['material'], {2: 2, 3: 2});

      await choose('Height Range');
      expect(c.paintSelection, PaintSelection.heightRange);
      expect(find.byKey(const Key('paint-height-range')), findsOneWidget);
      c.configurePaint(tool: 'seam', value: 1, heights: (start: 11, end: 12));
      await tester.pumpAndSettle();
      expect(await applyFacet(2), isTrue);
      expect(c.selection!.paint['seam'], {2: 1, 3: 1});
      expect(find.text('The 3D view could not be updated.'), findsNothing);
      expect(tester.takeException(), isNull);

      final annotations = c.selection!.paint;
      final project = await c.saveProject();
      expect(c.error, isNull);
      expect(project, isNotNull);
      final desktop = await const WorkspaceEngine().call({
        'operation': 'import',
        'path': project!,
        'directory': directory.path,
        'ignoreTablet': true,
      });
      final volume = (desktop['objects'] as List).single['volumeDetails'][0];
      expect(volume['materialPaint'], isTrue);
      expect(volume['seamPaint'], isTrue);

      c.newProject();
      await c.importFiles([XFile(project)]);
      expect(c.error, isNull);
      expect(c.selection!.paint, annotations);
      await c.slice();
      expect(c.error, isNull);
      expect(c.output, isNotNull);
      expect(
        c.toolpath!.layers
            .expand((layer) => layer.segments)
            .where((segment) => segment[7] >= 0)
            .map((segment) => segment[8].round())
            .toSet(),
        containsAll([0, 1]),
      );

      // Exercise the compact decoder with the same small model, without making
      // the integration test depend on slicing a densely tessellated fixture.
      final stem = directory.path;
      final fixture = File('$stem/fixture.stl');
      await fixture.writeAsBytes(
        c.selection!.mesh.toBinaryStl(.4, 0, c.printer.bed),
      );
      final compactProject = '$stem/compact.3mf';
      final meshEntry = {
        'path': fixture.path,
        'id': 'fixture',
        'name': 'Compact annotations',
      };
      final engine = const WorkspaceEngine();
      await engine.call({
        'operation': 'project',
        'path': compactProject,
        'objects': [
          {
            ...meshEntry,
            'paint': {'material': '002200000000', 'seam': '001100000000'},
          },
        ],
      });
      final compact = await engine.call({
        'operation': 'import',
        'path': compactProject,
        'directory': stem,
        'ignoreTablet': true,
      });
      final compactVolume =
          (compact['objects'] as List).single['volumeDetails'][0];
      expect(compactVolume['materialPaint'], isTrue);
      expect(compactVolume['seamPaint'], isTrue);
      await expectLater(
        engine.call({
          'operation': 'project',
          'path': '$stem/invalid.3mf',
          'objects': [
            {
              ...meshEntry,
              'paint': {'seam': '003300000000'},
            },
          ],
        }),
        throwsA(
          predicate(
            (error) => error.toString().contains('Invalid painted face.'),
          ),
        ),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    skip: !isolatedRemoteTest || !(Platform.isIOS || Platform.isAndroid),
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
