import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/features/studio/settings_panel.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/l10n/language.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'language changes preserve the open project and show Orca credits',
    (tester) async {
      final work = await Directory.systemTemp.createTemp('language-test-');
      addTearDown(() => work.delete(recursive: true));
      final file = File('${work.path}/locale');
      final language = LanguagePreference(file: file, initial: 'en');
      final c = StudioController();
      await c.initialize();
      expect(c.error, isNull);
      c.demo();
      final selected = c.selection!.id;
      await tester.pumpWidget(
        PlateStudioApp(
          controller: c,
          language: language,
          showFirstRunWizard: false,
        ),
      );
      await tester.pumpAndSettle();
      for (final (code, prepare, info, advanced) in [
        ('de', 'Vorbereiten', 'Info', 'Erweiterte Einstellungen'),
        ('fr', 'Préparer', 'Infos', 'Paramètres avancés'),
        ('es', 'Preparar', 'Información', 'Ajustes avanzados'),
        ('en', 'Prepare', 'Info', 'Advanced settings'),
      ]) {
        await tester.tap(find.byKey(const Key('app-preferences')));
        await tester.pumpAndSettle();
        final tile = find.byKey(Key('language-$code'));
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        for (var i = 0; i < 100 && find.text(prepare).evaluate().isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        await tester.pumpAndSettle();
        expect(find.text(prepare), findsWidgets);
        expect(find.text(info), findsOneWidget);
        final saved = LanguagePreference(file: file);
        await saved.restore();
        expect(saved.value, code);
        await tester.tap(find.byKey(const Key('preferences-info')));
        await tester.pumpAndSettle();
        expect(find.text('OrcaSlicer 2.5.4'), findsOneWidget);
        expect(
          find.textContaining(
            RegExp('community|Community|communauté|comunidad'),
          ),
          findsWidgets,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byIcon(Icons.close),
          ),
        );
        await tester.pumpAndSettle();
        expect(c.selection!.id, selected);
        final panel = find.byType(SettingsPanel);
        final needsDrawer = panel.evaluate().isEmpty;
        if (needsDrawer) {
          tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
          await tester.pumpAndSettle();
        }
        expect(
          find.descendant(
            of: panel,
            matching: find.byKey(const Key('expert-mode-switch')),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: panel, matching: find.text(advanced)),
          findsOneWidget,
        );
        if (needsDrawer) {
          tester.state<ScaffoldState>(find.byType(Scaffold)).closeDrawer();
          await tester.pumpAndSettle();
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      language.dispose();
    },
  );

  testWidgets('Snapmaker U1 pencils open German printer and slot settings', (
    tester,
  ) async {
    final c = StudioController()
      ..printer = PrinterProfile.values.firstWhere(
        (profile) => profile.presetName == 'Snapmaker U1 (0.4 nozzle)',
      );
    await c.initialize();
    expect(c.error, isNull);
    expect(c.filamentNames, hasLength(4));

    final language = LanguagePreference(initial: 'de');
    addTearDown(language.dispose);
    await tester.pumpWidget(
      PlateStudioApp(
        controller: c,
        language: language,
        showFirstRunWizard: false,
      ),
    );
    await tester.pumpAndSettle();
    final panel = find.byType(SettingsPanel);
    if (panel.evaluate().isEmpty) {
      tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await tester.pumpAndSettle();
    }

    final printerEdit = find.byKey(const Key('printer-edit'));
    await tester.ensureVisible(printerEdit);
    await tester.tap(printerEdit);
    await tester.pumpAndSettle();

    final dialog = find.byType(AlertDialog).last;
    for (final label in [
      'Druckereinstellungen',
      'Minimale Schichthöhe',
      'Maximale Schichthöhe',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tap(
      find.descendant(of: dialog, matching: find.text('Schließen')),
    );
    await tester.pumpAndSettle();

    final slotEdit = find.byKey(const Key('filament-edit-1'));
    await tester.ensureVisible(slotEdit);
    await tester.tap(slotEdit);
    await tester.pumpAndSettle();
    final slotSettings = find.byKey(const Key('filament-settings-1'));
    await tester.ensureVisible(slotSettings);
    await tester.tap(slotSettings);
    await tester.pumpAndSettle();

    for (final label in [
      'Filamenteinstellungen',
      '2 · ${c.filamentNames[1]}',
      'Minimale Lüftergeschwindigkeit',
      'Maximale Lüftergeschwindigkeit',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
