import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/multicolor.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/settings_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/studio/toolpath_view.dart';

void main() {
  group('MixedNozzleHelper', () {
    test('detects mixed sizes and formats concise summaries', () {
      expect(MixedNozzleHelper.hasMixedSizes([0.4, 0.4, 0.4, 0.4]), isFalse);
      expect(MixedNozzleHelper.hasMixedSizes([0.4, 0.6, 0.4, 0.4]), isTrue);
      expect(MixedNozzleHelper.summaryLabel([0.4, 0.4, 0.4, 0.4]), '0.4 mm');
      expect(
        MixedNozzleHelper.summaryLabel([0.6, 0.25, 0.4, 0.4]),
        '0.25 / 0.4 / 0.6 mm (Experimental)',
      );
      expect(
        MixedNozzleHelper.perToolheadSummary([
          0.4,
          0.6,
          0.4,
          0.8,
        ], isBambu: false),
        'T0 0.4 mm · T1 0.6 mm · T2 0.4 mm · T3 0.8 mm',
      );
      expect(
        MixedNozzleHelper.perToolheadSummary([0.4, 0.6], isBambu: true),
        'L 0.4 mm · R 0.6 mm',
      );
    });

    test(
      'converts fixed-mm line widths to percentages and clamps layer heights for smallest nozzle',
      () {
        final adjusted = MixedNozzleHelper.buildNozzleAgnosticOverrides(
          existingOverrides: const {
            'outer_wall_line_width': '0.42',
            'sparse_infill_line_width': '115%',
            'bridge_line_width': '0.45',
            'layer_height': '0.20',
            'initial_layer_print_height': '0.25',
          },
          baseProfile: const {
            'line_width': '0.44',
            'inner_wall_line_width': '0.45',
          },
          schemaValues: const {'top_surface_line_width': '0.42'},
          referenceNozzle: 0.4,
          diameters: const [0.2, 0.6],
        );

        expect(adjusted['line_width'], '110%');
        expect(adjusted['outer_wall_line_width'], '105%');
        expect(adjusted['inner_wall_line_width'], '113%');
        expect(adjusted['top_surface_line_width'], '105%');
        // Already a percentage: left untouched.
        expect(adjusted['sparse_infill_line_width'], '115%');
        // Bridge line width must not exceed nozzle diameter -> 100%.
        expect(adjusted['bridge_line_width'], '100%');
        // Smallest nozzle is 0.2 mm -> safe shared max layer height is 0.14 mm.
        expect(adjusted['layer_height'], '0.14');
        expect(adjusted['initial_layer_print_height'], '0.14');
      },
    );
  });

  group('StudioController & UI experimental mixed nozzles', () {
    StudioController makeSnapmakerController() {
      final snapmaker = PrinterProfile.values.firstWhere(
        (p) =>
            p.label.contains('Snapmaker U1') &&
            p.extruders == 4 &&
            (p.nozzle - 0.4).abs() < 0.01,
      );
      final c = StudioController();
      c.printer = snapmaker;
      c.baseProfile = {
        'nozzle_diameter': ['0.4', '0.4', '0.4', '0.4'],
        'min_layer_height': ['0.08', '0.08', '0.08', '0.08'],
        'max_layer_height': ['0.28', '0.28', '0.28', '0.28'],
        'filament_settings_id': [
          'Snapmaker PLA',
          'Snapmaker PLA',
          'Snapmaker PLA',
          'Snapmaker PLA',
        ],
        'filament_colour': ['#40BF6B', '#3B82F6', '#F59E0B', '#C04FD8'],
        'filament_map': ['1', '2', '3', '4'],
        'line_width': '0.42',
        'outer_wall_line_width': '0.42',
        'layer_height': '0.2',
        'initial_layer_print_height': '0.25',
      };
      c.values = {
        'line_width': '0.42',
        'outer_wall_line_width': '0.42',
        'layer_height': '0.2',
        'initial_layer_print_height': '0.25',
      };
      return c;
    }

    test(
      'dedicated nozzle settings replace a printer editor override',
      () async {
        final c = makeSnapmakerController();
        addTearDown(c.dispose);

        c.setSetting('nozzle_diameter', '0.4,0.6,0.4,0.6');
        expect(c.nozzleDiameters, [0.4, 0.6, 0.4, 0.6]);
        expect(c.hasMixedNozzleSizes, isTrue);
        expect(c.isSettingModified('nozzle_diameter'), isTrue);

        await c.setExtruderNozzleDiameters([0.6, 0.6, 0.6, 0.6]);
        expect(c.error, isNull);
        expect(c.nozzleDiameters, [0.6, 0.6, 0.6, 0.6]);
        expect(c.hasMixedNozzleSizes, isFalse);
        expect(c.overrides.containsKey('nozzle_diameter'), isFalse);
      },
    );

    test(
      'setExtruderNozzleDiameters updates profile/overrides and reset restores clean state',
      () async {
        final c = makeSnapmakerController();
        expect(c.hasMixedNozzleSizes, isFalse);

        await c.setExtruderNozzleDiameters([0.2, 0.6, 0.4, 0.4]);
        expect(c.hasMixedNozzleSizes, isTrue);
        expect(c.nozzleDiameters, [0.2, 0.6, 0.4, 0.4]);
        expect(c.baseProfile['nozzle_diameter'], ['0.2', '0.6', '0.4', '0.4']);
        expect(c.overrides['line_width'], '105%');
        expect(c.overrides['layer_height'], '0.14');
        expect(c.overrides['initial_layer_print_height'], '0.14');

        await c.resetUniformNozzleDiameters();
        expect(c.hasMixedNozzleSizes, isFalse);
        expect(c.nozzleDiameters, [0.4, 0.4, 0.4, 0.4]);
        expect(c.overrides.containsKey('line_width'), isFalse);
        expect(c.overrides.containsKey('layer_height'), isFalse);
      },
    );

    testWidgets(
      'dialog shows prominent experimental warning, requires acknowledgement checkbox before applying, and displays persistent sidebar warning',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final c = makeSnapmakerController();
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 360,
                child: AnimatedBuilder(
                  animation: c,
                  builder: (_, _) => SettingsPanel(controller: c),
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('sidebar-mixed-nozzles')), findsOneWidget);
        expect(
          find.byKey(const Key('mixed-nozzles-sidebar-warning')),
          findsNothing,
        );

        // Open experimental mixed nozzle dialog.
        await tester.tap(find.byKey(const Key('sidebar-mixed-nozzles')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('mixed-nozzles-experimental-warning')),
          findsOneWidget,
        );
        expect(
          find.textContaining('EXPERIMENTAL FEATURE — USE WITH CAUTION'),
          findsOneWidget,
        );

        // Change Toolhead T1 (index 1) from 0.4 mm to 0.6 mm.
        await tester.tap(find.byKey(const Key('mixed-nozzle-dropdown-1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('0.6 mm').last);
        await tester.pumpAndSettle();

        // Apply button must be DISABLED until user explicitly acknowledges experimental warning.
        final applyBtnBefore = tester.widget<FilledButton>(
          find.byKey(const Key('mixed-nozzles-apply')),
        );
        expect(applyBtnBefore.onPressed, isNull);

        // Check mandatory acknowledgement checkbox.
        final ackFinder = find.byKey(const Key('mixed-nozzles-ack-checkbox'));
        await tester.ensureVisible(ackFinder);
        await tester.tap(ackFinder);
        await tester.pumpAndSettle();

        final applyBtnAfter = tester.widget<FilledButton>(
          find.byKey(const Key('mixed-nozzles-apply')),
        );
        expect(applyBtnAfter.onPressed, isNotNull);

        await tester.tap(find.byKey(const Key('mixed-nozzles-apply')));
        await tester.pumpAndSettle();

        expect(c.hasMixedNozzleSizes, isTrue);
        expect(
          find.byKey(const Key('mixed-nozzles-sidebar-warning')),
          findsOneWidget,
        );
        expect(
          find.textContaining('EXPERIMENTAL: Mixed nozzles active'),
          findsOneWidget,
        );

        // Reset from sidebar banner clears experimental state cleanly.
        await tester.tap(find.byKey(const Key('mixed-nozzles-sidebar-reset')));
        await tester.pumpAndSettle();
        expect(c.hasMixedNozzleSizes, isFalse);
        expect(
          find.byKey(const Key('mixed-nozzles-sidebar-warning')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'ToolpathView shows experimental mixed nozzle warning banner and nozzle sizes in legend',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final c = makeSnapmakerController();
        await c.setExtruderNozzleDiameters([0.4, 0.6, 0.4, 0.4]);
        c.toolpath = Toolpath(
          [
            ToolpathLayer(0.2, [
              Float32List.fromList([0, 0, 0.2, 20, 0, 0.2, 0.42, 1, 0, 60]),
              Float32List.fromList([20, 0, 0.2, 20, 20, 0.2, 0.63, 1, 1, 60]),
            ]),
          ],
          120,
          2,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(body: ToolpathView(controller: c)),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('preview-mixed-nozzles-warning')),
          findsOneWidget,
        );
        expect(find.textContaining('T0 (0.4 mm)'), findsOneWidget);
        expect(find.textContaining('T1 (0.6 mm)'), findsOneWidget);
      },
    );
  });
}
