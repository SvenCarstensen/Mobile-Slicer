import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_models.dart';
import 'package:plate_studio/features/studio/printer_picker.dart';
import 'package:plate_studio/features/studio/printer_setup_wizard.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/printer_selection.dart';

class _MemoryPrinterSetupStore extends PrinterSetupStore {
  PrinterSetupData data;
  _MemoryPrinterSetupStore([this.data = PrinterSetupData.unconfigured])
    : super(File('memory-printer-setup.json'));

  @override
  Future<PrinterSetupData> read([List<PrinterProfile>? catalog]) async => data;

  @override
  Future<void> write(PrinterSetupData setup) async {
    data = PrinterSetupStore.decode(PrinterSetupStore.encode(setup));
  }
}

void main() {
  test('printer model groups cover all catalog presets and disambiguate duplicate nozzle sizes', () {
    final groups = PrinterModelGroup.all();
    final totalPresets = groups.fold<int>(0, (sum, g) => sum + g.presets.length);
    expect(totalPresets, PrinterProfile.values.length);
    expect(groups.length, greaterThan(400));

    final p1s = groups.firstWhere(
      (g) => g.vendor == 'BBL' && g.modelName == 'Bambu Lab P1S',
    );
    expect(p1s.vendorDisplayName, 'Bambu Lab');
    expect(p1s.defaultPreset.nozzle, 0.4);
    expect(p1s.presets.map((p) => p.nozzle), containsAll([0.2, 0.4, 0.6, 0.8]));
    expect(p1s.nozzleLabel(p1s.defaultPreset), '0.4 mm');

    // Models with multiple variants at the same diameter receive distinct labels.
    final guider4 = groups.firstWhere((g) => g.modelName == 'Flashforge Guider4');
    final labels04 = guider4.presets
        .where((p) => (p.nozzle - 0.4).abs() < 0.001)
        .map(guider4.nozzleLabel)
        .toList();
    expect(labels04.length, greaterThan(1));
    expect(labels04.toSet().length, labels04.length);
  });

  test('printer setup store round-trips selected presets and ignores unknown ids', () async {
    final dir = await Directory.systemTemp.createTemp('orca-setup-test-');
    addTearDown(() => dir.delete(recursive: true));
    final store = PrinterSetupStore(File('${dir.path}/printer-setup.json'));

    final initial = await store.read();
    expect(initial.completed, isFalse);
    expect(initial.selectedPresetIds, isEmpty);

    final p1s06 = PrinterProfile.values.firstWhere(
      (p) => p.label == 'Bambu Lab P1S' && (p.nozzle - 0.6).abs() < 0.001,
    );
    final mk4 = PrinterProfile.values.firstWhere(
      (p) => p.label.contains('Prusa MK4') && (p.nozzle - 0.4).abs() < 0.001,
    );

    await store.write(
      PrinterSetupData(
        completed: true,
        selectedPresetIds: [PrinterProfile.p1s.id, p1s06.id, mk4.id],
        activePresetId: mk4.id,
      ),
    );

    final loaded = await store.read();
    expect(loaded.completed, isTrue);
    expect(loaded.selectedPresetIds, [PrinterProfile.p1s.id, p1s06.id, mk4.id]);
    expect(loaded.resolveActive(), mk4);

    // Unknown IDs from older or edited files are filtered safely.
    final decoded = PrinterSetupStore.decode(
      '{"version":1,"completed":true,"selectedPresetIds":["does-not-exist","${p1s06.id}"],"activePresetId":"missing"}',
    );
    expect(decoded.completed, isTrue);
    expect(decoded.selectedPresetIds, [p1s06.id]);
    expect(decoded.resolveActive(), p1s06);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'first-run wizard appears on ${platform.name}, saves models and nozzles, stays hidden on next launch, and can be reopened later',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform_views, (
              call,
            ) async {
              if (call.method == 'create') return 0;
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform_views, null),
        );
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.reset);

        final store = _MemoryPrinterSetupStore();
        final c = StudioController(setupStore: store);
        await tester.runAsync(() => c.initialize(restoreSavedPrinter: true));
        expect(c.needsPrinterSetup, isTrue);

        await tester.pumpWidget(
          PlateStudioApp(controller: c, showFirstRunWizard: true),
        );
        await tester.pumpAndSettle();

        // Step 1: Welcome header & model selection.
        expect(find.text('Welcome to Orca Slicer Mobile'), findsOneWidget);
        expect(find.text('1. Select printer models'), findsOneWidget);

        // Select Bambu Lab P1S.
        await tester.enterText(
          find.byKey(const Key('wizard-model-search')),
          'Bambu Lab P1S',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile).first);
        await tester.pumpAndSettle();

        // Also select a second printer model (Prusa MK4).
        await tester.enterText(
          find.byKey(const Key('wizard-model-search')),
          'Prusa MK4',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(CheckboxListTile).first);
        await tester.pumpAndSettle();

        // Proceed to step 2: Configure nozzle diameters per model.
        await tester.tap(find.byKey(const Key('wizard-next')));
        await tester.pumpAndSettle();
        expect(find.text('2. Configure nozzle diameters'), findsOneWidget);
        expect(find.text('Bambu Lab P1S'), findsOneWidget);

        // Add the 0.6 mm nozzle on Bambu Lab P1S while keeping 0.4 mm.
        final p1s06 = PrinterProfile.values.firstWhere(
          (p) => p.label == 'Bambu Lab P1S' && (p.nozzle - 0.6).abs() < 0.001,
        );
        await tester.tap(find.byKey(Key('wizard-nozzle-${p1s06.id}')));
        await tester.pumpAndSettle();

        // Finish setup.
        await tester.tap(find.byKey(const Key('wizard-finish')));
        await tester.pumpAndSettle();

        expect(find.text('Welcome to Orca Slicer Mobile'), findsNothing);
        expect(c.needsPrinterSetup, isFalse);
        expect(c.configuredPrinterIds, contains(PrinterProfile.p1s.id));
        expect(c.configuredPrinterIds, contains(p1s06.id));
        expect(c.configuredPrinterIds.length, 3);
        expect(tester.takeException(), isNull);

        // Reopen wizard later from the Select printer dialog.
        await tester.tap(find.text(c.printer.presetName));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Setup printers & nozzles'));
        await tester.pumpAndSettle();
        expect(find.text('Configure Printers & Nozzles'), findsOneWidget);
        expect(find.text('Selected (2)'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // Reopen wizard later from the File menu.
        await tester.tap(find.byTooltip('File'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Setup printers & nozzles …'));
        await tester.pumpAndSettle();
        expect(find.text('Configure Printers & Nozzles'), findsOneWidget);
        await tester.tap(find.byKey(const Key('wizard-next')));
        await tester.pumpAndSettle();
        final p1s08 = PrinterProfile.values.firstWhere(
          (p) => p.label == 'Bambu Lab P1S' && (p.nozzle - 0.8).abs() < 0.001,
        );
        await tester.tap(find.byKey(Key('wizard-nozzle-${p1s08.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('wizard-finish')));
        await tester.pumpAndSettle();
        expect(c.configuredPrinterIds, contains(p1s08.id));

        // Simulate next app launch with the same persisted setup store.
        final nextLaunch = StudioController(setupStore: store);
        await tester.runAsync(
          () => nextLaunch.initialize(restoreSavedPrinter: true),
        );
        expect(nextLaunch.needsPrinterSetup, isFalse);
        expect(nextLaunch.configuredPrinterIds, c.configuredPrinterIds);

        await tester.pumpWidget(
          PlateStudioApp(
            key: const ValueKey('second-launch'),
            controller: nextLaunch,
            showFirstRunWizard: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Welcome to Orca Slicer Mobile'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('printer picker defaults to configured printers and toggles to full catalog', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);

    final p1s06 = PrinterProfile.values.firstWhere(
      (p) => p.label == 'Bambu Lab P1S' && (p.nozzle - 0.6).abs() < 0.001,
    );
    var configureClicked = false;
    PrinterProfile? picked;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                picked = await showPrinterPicker(
                  context,
                  PrinterProfile.p1s,
                  configured: [PrinterProfile.p1s, p1s06],
                  onConfigurePrinters: () => configureClicked = true,
                );
              },
              child: const Text('Open picker'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();

    expect(find.text('My printers (2)'), findsOneWidget);
    expect(find.text('2 presets'), findsOneWidget);
    expect(find.text(p1s06.presetName), findsOneWidget);

    // Switch to full catalog view.
    await tester.tap(find.text('All catalog (${PrinterProfile.values.length})'));
    await tester.pumpAndSettle();
    expect(find.text('${PrinterProfile.values.length} presets'), findsOneWidget);

    // Switch back and select configured 0.6 mm preset.
    await tester.tap(find.text('My printers (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(p1s06.presetName));
    await tester.pumpAndSettle();
    expect(picked, p1s06);
    expect(configureClicked, isFalse);

    // Re-open and invoke setup reconfiguration shortcut.
    await tester.tap(find.text('Open picker'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Setup printers & nozzles'));
    await tester.pumpAndSettle();
    expect(configureClicked, isTrue);
  });

  testWidgets('wizard layout fits portrait and split-screen tablet dimensions without overflow', (tester) async {
    for (final size in const [Size(600, 800), Size(834, 1194), Size(1280, 800)]) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: PrinterSetupWizardDialog(
              key: ValueKey(size),
              initialPresetIds: const ['p1s'],
              initialActivePresetId: 'p1s',
              firstRun: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Step 1 overflow at $size');

      await tester.tap(find.byKey(const Key('wizard-next')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Step 2 overflow at $size');
    }
  });
}
