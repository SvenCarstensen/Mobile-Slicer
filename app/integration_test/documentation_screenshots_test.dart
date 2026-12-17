import 'package:flutter/material.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/features/studio/printer_picker.dart';
import 'package:flutter/services.dart';
import 'package:plate_studio/features/device/cloud_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/l10n/language.dart';

// Capture the real iOS compositor using scripts/capture_simulator.py.
// This demonstration uses local geometry only and never connects to a printer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('English documentation screenshots', (tester) async {
    // Show the real signed-out screen without reading or changing saved credentials.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(CloudController.mobile, (call) async {
          if (call.method == "secureRead") {
            return null;
          }
          throw MissingPluginException(
            'No account operations in screenshot captures',
          );
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(CloudController.mobile, null),
    );
    final c = StudioController();
    await c.initialize();
    await c.geometryAction('cube', size: 70, height: 60);
    c.editObject(name: 'Connector demo');
    final language = LanguagePreference(initial: 'en');
    addTearDown(language.dispose);
    await tester.pumpWidget(PlateStudioApp(controller: c, language: language));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Move').first);
    await tester.pumpAndSettle();
    await capture('prepare');
    c.beginCut();
    c.setCutConnectorType('dovetail');
    await tester.pumpAndSettle();
    await capture('cut');
    c.cancelCut();
    await c.slice();
    expect(c.error, isNull);
    expect(c.toolpath, isNotNull);
    await tester.pumpAndSettle();
    await capture('preview');
    final count = c.toolpath!.layers.length;
    c.setPreviewRange((count * .25).round(), (count * .7).round());
    await tester.pumpAndSettle();
    await capture('layer-range');
    c.setTab(2);
    await tester.pumpAndSettle();
    await capture('device');
    c.setTab(0);
    c.newProject();
    final delta = PrinterProfile.values.firstWhere(
      (p) =>
          p.presetName.toLowerCase().contains('flsun super racer') &&
          p.nozzle == .4,
    );
    await c.changePrinter(delta);
    expect(c.error, isNull);
    await c.geometryAction('cube', size: 35, height: 30);
    await tester.pumpAndSettle();
    await capture('delta-bed');
    final selection = showPrinterPicker(
      tester.element(find.byType(Scaffold).first),
      delta,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Prusa MK4');
    await tester.pumpAndSettle();
    await capture('printer-catalog');
    await tester.tap(find.byTooltip('Close').last);
    await selection;
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 8)));
}

Future<void> capture(String name) async {
  if (const bool.fromEnvironment('CAPTURE_NATIVE')) {
    debugPrint('CAPTURE_NATIVE:$name');
    await Future<void>.delayed(const Duration(seconds: 5));
  }
}
