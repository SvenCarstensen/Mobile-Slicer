import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/multicolor.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';

void main() {
  group('Multi-color domain helpers', () {
    test('FlushVolumeCalculator sets 0 mm³ across independent toolheads and scales same-nozzle contrast', () {
      const black = Color(0xFF181A1F);
      const white = Color(0xFFF4F6F8);

      // Same nozzle (AMS): Black -> White requires more purge than White -> Black.
      final amsMatrix = FlushVolumeCalculator.computeMatrix(
        colors: const [black, white],
        extruderMap: const [1, 1],
      );
      expect(amsMatrix[0], 0); // Black -> Black
      expect(amsMatrix[3], 0); // White -> White
      expect(amsMatrix[1], greaterThan(amsMatrix[2])); // Black->White > White->Black
      expect(amsMatrix[1], greaterThan(400));

      // Separate physical toolheads (T0 & T1): 0 mm³ flush in both directions.
      final toolchangerMatrix = FlushVolumeCalculator.computeMatrix(
        colors: const [black, white],
        extruderMap: const [1, 2],
      );
      expect(toolchangerMatrix, const [0, 0, 0, 0]);
    });

    test('AmsTrayMatcher matches trays by material family and closest spool color', () {
      final trays = [
        {'slot': 0, 'label': 'AMS 1 · 1', 'tray_type': 'PETG', 'tray_color': '0000FFFF'},
        {'slot': 1, 'label': 'AMS 1 · 2', 'tray_type': 'PLA', 'tray_color': 'E53935FF'},
        {'slot': 2, 'label': 'AMS 1 · 3', 'tray_type': 'PLA', 'tray_color': 'F4F6F8FF'},
      ];
      final matched = AmsTrayMatcher.matchTrays(
        filamentNames: const ['Bambu PLA Basic', 'Bambu PETG HF', 'Generic PLA Matte'],
        filamentColors: const [
          Color(0xFFF0F2F5), // white PLA -> slot 2
          Color(0xFF1030EE), // blue PETG -> slot 0
          Color(0xFFDD2222), // red PLA -> slot 1
        ],
        trays: trays,
      );
      expect(matched, const [2, 0, 1]);
    });
  });

  group('Orca profile multi-color detection & Filament panel UI', () {
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform_views, (call) async {
            if (call.method == 'create') return 1;
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform_views, null);
    });

    testWidgets(
      'Snapmaker U1 (4 fixed toolheads) shows desktop-style 2-column Filament grid, Add Mixed Filament, color/toolhead editor, and flush dialog',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.reset);

        final u1 = PrinterProfile.values.firstWhere(
          (p) => p.presetName == 'Snapmaker U1 (0.4 nozzle)',
        );
        final c = StudioController();
        await tester.runAsync(c.initialize);
        await tester.runAsync(() => c.changePrinter(u1));

        expect(c.supportsMultiColor, isTrue);
        expect(c.isFixedMultiExtruder, isTrue);
        expect(c.isDynamicMultiMaterial, isFalse);
        expect(c.physicalFilamentCount, 4);
        expect(c.filamentExtruderMap, const [1, 2, 3, 4]);
        expect(c.flushVolumesMatrix.every((v) => v == 0), isTrue);

        await tester.pumpWidget(
          PlateStudioApp(controller: c, showFirstRunWizard: false),
        );
        await tester.pumpAndSettle();

        // Fixed 4-toolhead header matches desktop OrcaSlicer screenshot:
        // Filament title, Sync & Settings icons, NO dynamic + / - buttons.
        expect(find.text('Filament'), findsWidgets);
        expect(find.byKey(const Key('filament-sync-btn')), findsOneWidget);
        expect(find.byKey(const Key('filament-settings-btn')), findsOneWidget);
        expect(find.byKey(const Key('filament-add-btn')), findsNothing);
        expect(find.byKey(const Key('filament-remove-btn')), findsNothing);

        // 4 colored filament slots arranged in 2 columns + full-width Add Mixed Filament button.
        for (var i = 0; i < 4; i++) {
          expect(find.byKey(Key('filament-color-$i')), findsOneWidget);
          expect(find.byKey(Key('filament-preset-$i')), findsOneWidget);
          expect(find.byKey(Key('filament-edit-$i')), findsOneWidget);
        }
        expect(find.byKey(const Key('add-mixed-filament-btn')), findsOneWidget);
        expect(find.text('Add Mixed Filament'), findsOneWidget);

        // Change slot 0 color via swatch dialog and verify live update.
        final beforeVer = c.filamentColorVersion;
        await tester.tap(find.byKey(const Key('filament-color-0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('filament-slot-dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('swatch-#F57C00')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('filament-slot-apply')));
        await tester.pumpAndSettle();
        expect(c.filamentColorHexes[0], '#F57C00');
        expect(c.filamentColorVersion, greaterThan(beforeVer));

        // Add a virtual mixed filament via "+ Add Mixed Filament".
        await tester.tap(find.byKey(const Key('add-mixed-filament-btn')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('add-mixed-filament-dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('add-mixed-filament-confirm')));
        await tester.pumpAndSettle();
        expect(c.mixedFilamentIndices.length, 1);
        expect(c.baseProfile['filament_is_mixed'], const ['0', '0', '0', '0', '1']);
        expect(c.mixedComponentsForSlot(4), const [1, 2]);
        expect(find.text('Mixed Filament'), findsOneWidget);

        // Open Flushing Volumes & Prime Tower dialog.
        await tester.tap(find.byKey(const Key('filament-settings-btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('flush-volumes-dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('flush-volumes-apply')));
        await tester.pumpAndSettle();

        // Add example cube and reassign its toolhead to Filament 2 (T1) in Objects list.
        await tester.tap(find.byTooltip('Example cube'));
        await tester.pumpAndSettle();
        final cubeId = c.plateObjects.first.id;
        await tester.tap(find.byKey(Key('object-filament-$cubeId')));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('T1 ·').last);
        await tester.pumpAndSettle();
        expect(c.plateObjects.first.filament, 2);
        expect(c.usedFilamentsOnActivePlate, const {2});
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Bambu Lab P1S supports dynamic AMS filaments & AMS sync while single-color profiles hide multi-color controls',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.reset);

        final c = StudioController();
        await tester.runAsync(c.initialize);

        // Default Bambu Lab P1S -> dynamic multi-material AMS mode.
        expect(c.supportsMultiColor, isTrue);
        expect(c.isDynamicMultiMaterial, isTrue);
        expect(c.isFixedMultiExtruder, isFalse);

        await tester.pumpWidget(
          PlateStudioApp(controller: c, showFirstRunWizard: false),
        );
        await tester.pumpAndSettle();

        // Dynamic + button appears on Bambu P1S; tapping adds a 2nd AMS slot.
        expect(find.byKey(const Key('filament-add-btn')), findsOneWidget);
        await tester.tap(find.byKey(const Key('filament-add-btn')));
        await tester.pumpAndSettle();
        expect(c.physicalFilamentCount, 2);
        expect(find.byKey(const Key('filament-remove-btn')), findsOneWidget);
        expect(find.byKey(const Key('add-mixed-filament-btn')), findsOneWidget);

        // Mock connected Bambu AMS trays and sync project filaments from AMS.
        c.network.state = {
          'connection': 'connected',
          'telemetry': {
            'print': {
              'gcode_state': 'IDLE',
              'ams': {
                'ams': [
                  {
                    'id': '0',
                    'tray': [
                      {'id': '0', 'tray_type': 'PLA', 'tray_color': 'E53935FF'},
                      {'id': '1', 'tray_type': 'PLA', 'tray_color': '181A1FFF'},
                      {'id': '2', 'tray_type': 'PLA', 'tray_color': 'F4F6F8FF'},
                    ],
                  },
                ],
              },
            },
          },
        };
        final synced = await tester.runAsync(() => c.syncFilamentsFromAms());
        await tester.pumpAndSettle();
        expect(synced, 3);
        expect(c.filamentColorHexes, const ['#E53935', '#181A1F', '#F4F6F8']);

        // Switch to a single-color-only Orca profile (Chuanying X1: 1 ext, semm=0).
        final singleColor = PrinterProfile.values.firstWhere(
          (p) => p.presetName.contains('Chuanying X1'),
        );
        await tester.runAsync(() => c.changePrinter(singleColor));
        await tester.pumpAndSettle();
        expect(c.supportsMultiColor, isFalse);
        expect(c.isDynamicMultiMaterial, isFalse);
        expect(c.isFixedMultiExtruder, isFalse);
        expect(c.physicalFilamentCount, 1);
        expect(find.byKey(const Key('filament-add-btn')), findsNothing);
        expect(find.byKey(const Key('filament-sync-btn')), findsNothing);
        expect(find.byKey(const Key('filament-settings-btn')), findsNothing);
        expect(find.byKey(const Key('add-mixed-filament-btn')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
