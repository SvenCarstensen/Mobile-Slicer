import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/l10n/language.dart';
import 'package:plate_studio/features/studio/app_preferences.dart';
import 'package:plate_studio/l10n/strings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Info version matches the packaged release', () {
    final parts = RegExp(
      r'^version: ([^+]+)\+(\d+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(appVersion, '${parts[1]} (${parts[2]})');
  });
  test('regional locales use the device language with English fallback', () {
    for (final code in supportedLanguages) {
      expect(resolveLanguage([Locale(code, 'CH')]).languageCode, code);
    }
    expect(
      resolveLanguage([const Locale('nl'), const Locale('de')]).languageCode,
      'en',
    );
    expect(resolveLanguage([], override: 'es').languageCode, 'es');
    expect(resolveLanguage(null).languageCode, 'en');
  });
  for (final (device, language, title) in const [
    (Locale('fr', 'CA'), 'fr', 'Bienvenue dans Mobile Slicer'),
    (Locale('de', 'AT'), 'de', 'Willkommen bei Mobile Slicer'),
    (Locale('es', 'MX'), 'es', 'Te damos la bienvenida a Mobile Slicer'),
    (Locale('nl', 'NL'), 'en', 'Welcome to Mobile Slicer'),
  ]) {
    testWidgets('first launch on $device opens the $language wizard', (
      tester,
    ) async {
      final dispatcher = tester.platformDispatcher;
      dispatcher.localesTestValue = [device];
      addTearDown(dispatcher.clearLocalesTestValue);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(834, 1194);
      addTearDown(tester.view.reset);
      await tester.runAsync(() => loadSlicerStrings(language));
      final c = StudioController()..needsPrinterSetup = true;
      await tester.pumpWidget(
        PlateStudioApp(
          controller: c,
          showFirstRunWizard: true,
          language: LanguagePreference(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
    });
  }
  test('manual setting persists and can return to device language', () async {
    final dir = await Directory.systemTemp.createTemp('mobile-language-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/choice');
    final choice = LanguagePreference(file: file);
    await choice.restore();
    expect(choice.value, isNull);
    await choice.select('de');
    final reopened = LanguagePreference(file: file);
    await reopened.restore();
    expect(reopened.value, 'de');
    await reopened.select(null);
    await choice.restore();
    expect(choice.value, isNull);
    await file.writeAsString('xx');
    await choice.restore();
    expect(choice.value, isNull);
  });
  test(
    'every app translation has three alternatives and keeps placeholders',
    () {
      final slot = RegExp(r'\{\d+\}');
      Set<String> slots(String s) =>
          slot.allMatches(s).map((m) => m[0]!).toSet();
      for (final table in translationTables) {
        for (final entry in table.entries) {
          expect(entry.value, hasLength(3), reason: entry.key);
          for (final v in entry.value) {
            expect(v.trim(), isNotEmpty, reason: entry.key);
            expect(slots(v), slots(entry.key), reason: entry.key);
          }
        }
      }
    },
  );
  test(
    'Orca field labels and mobile interpolation work in all locales',
    () async {
      for (final code in ['de', 'fr', 'es']) {
        await loadSlicerStrings(code);
        expect(translate(code, 'Layer height'), isNot('Layer height'));
        expect(
          translate(code, 'Welcome to Mobile Slicer'),
          isNot('Welcome to Mobile Slicer'),
        );
        final caption = translate(code, 'Position {0} · {1}', [4, 'Test {1}']);
        expect(caption, contains('4 · Test {1}'));
        expect(
          translate(code, 'This is a user-provided 0.4.2 string'),
          'This is a user-provided 0.4.2 string',
        );
      }
      expect(
        translate('en', 'Position {0} · {1}', [4, 'Test']),
        'Position 4 · Test',
      );
    },
  );

  test('setting text overrides cover both roles in every app language', () {
    const keys = [
      'default_nozzle_volume_type',
      'extruder_ams_count',
      'extruder_nozzle_stats',
      'extruder_type',
      'extruder_variant_list',
      'filament_dev_value_count',
      'filament_extruder_variant',
      'filament_map_2',
      'filament_map_mode',
      'filament_self_index',
      'fins_extrude_safe_temp',
      'head_wrap_detect_zone',
      'master_extruder_id',
      'nozzle_volume_type',
      'physical_extruder_map',
      'print_extruder_id',
      'print_extruder_variant',
      'printer_extruder_id',
      'printer_extruder_variant',
    ];
    const schemaText = 'Unrelated wording supplied by the server';
    for (final key in keys) {
      for (final role in SettingTextRole.values) {
        final localized = {
          for (final language in supportedLanguages)
            translateSettingText(language, key, role, schemaText),
        };
        expect(
          localized,
          hasLength(supportedLanguages.length),
          reason: '$key $role',
        );
        expect(localized, everyElement(isNotEmpty), reason: '$key $role');
        expect(localized, isNot(contains(schemaText)), reason: '$key $role');
      }
    }
    expect(
      translateSettingText(
        'en',
        'nozzle_volume_type',
        SettingTextRole.label,
        schemaText,
      ),
      'Nozzle flow class',
    );
    expect(
      translateSettingText(
        'fr',
        'nozzle_volume_type',
        SettingTextRole.help,
        schemaText,
      ),
      'Précise la classe de débit utilisée par chaque extrudeur.',
    );
  });

  test('settings without overrides still use server labels and help', () async {
    await loadSlicerStrings('de');
    const help = 'New help supplied by the server';
    expect(
      translateSettingText(
        'de',
        'layer_height',
        SettingTextRole.label,
        'Layer height',
      ),
      translate('de', 'Layer height'),
    );
    expect(
      translateSettingText('de', 'layer_height', SettingTextRole.help, help),
      help,
    );
  });
}
