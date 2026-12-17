import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'l10n/language.dart';
import 'store_client.dart';
import 'features/studio/store_start.dart';
import 'l10n/strings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'features/studio/settings_panel.dart';
import 'features/studio/studio_screen.dart';
import 'features/studio/studio_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Mobile Slicer client',
    ], await rootBundle.loadString('assets/licenses/Mobile-Slicer-MIT.txt'));
    yield LicenseEntryWithLineBreaks([
      'Material Icons by Google',
    ], await rootBundle.loadString('assets/licenses/MaterialIcons.txt'));
    yield LicenseEntryWithLineBreaks([
      'characters Unicode data',
    ], await rootBundle.loadString('assets/licenses/Characters-Unicode.txt'));
    yield LicenseEntryWithLineBreaks([
      'OpenSSL and printer trust anchors',
    ], await rootBundle.loadString('assets/licenses/PrinterTLS.txt'));
    if (storeClient) return;
    yield LicenseEntryWithLineBreaks([
      'OrcaSlicer / Bambu Studio / PrusaSlicer / Slic3r',
    ], await rootBundle.loadString('assets/licenses/OrcaSlicer-AGPL-3.0.txt'));
    yield LicenseEntryWithLineBreaks([
      'Native slicing dependencies',
    ], await rootBundle.loadString('assets/licenses/Native-Dependencies.txt'));
  });
  await LanguagePreference.current.restore();
  runApp(const PlateStudioApp());
}

class PlateStudioApp extends StatelessWidget {
  final StudioController? controller;
  final bool? showFirstRunWizard;
  final LanguagePreference? language;
  const PlateStudioApp({
    super.key,
    this.controller,
    this.showFirstRunWizard,
    this.language,
  });
  @override
  Widget build(BuildContext context) {
    final preference = language ?? LanguagePreference.current;
    return LanguageScope(
      preference: preference,
      child: ValueListenableBuilder<String?>(
        valueListenable: preference,
        builder: (_, code, _) => MaterialApp(
          title: 'Mobile Slicer',
          locale: code == null ? null : Locale(code),
          supportedLocales: [
            for (final code in supportedLanguages) Locale(code),
          ],
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            SlicerDelegate(),
          ],
          localeListResolutionCallback: (devices, _) =>
              resolveLanguage(devices, override: code),
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: Brightness.dark,
            colorScheme: ColorScheme.fromSeed(
              seedColor: studioAccent,
              brightness: Brightness.dark,
              primary: studioAccent,
              onPrimary: studioChrome,
              primaryContainer: studioAccentSurface,
              onPrimaryContainer: studioText,
              secondaryContainer: studioSelection,
              onSecondaryContainer: studioText,
              surface: studioPanel,
              onSurface: studioText,
              onSurfaceVariant: studioMutedText,
              surfaceContainerLow: studioChrome,
              surfaceContainer: studioPanel,
              surfaceContainerHigh: studioRaised,
              outline: studioOutline,
              outlineVariant: studioDivider,
            ),
            scaffoldBackgroundColor: studioChrome,
            dividerColor: studioDivider,
            fontFamily: defaultTargetPlatform == TargetPlatform.iOS
                ? 'Helvetica Neue'
                : null,
            dialogTheme: DialogThemeData(
              backgroundColor: studioRaised,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: studioOutline),
              ),
            ),
            popupMenuTheme: PopupMenuThemeData(
              color: studioRaised,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
                side: const BorderSide(color: studioOutline),
              ),
            ),
            checkboxTheme: CheckboxThemeData(
              fillColor: WidgetStateProperty.resolveWith(
                (s) => s.contains(WidgetState.selected)
                    ? studioAccent
                    : studioField,
              ),
              checkColor: const WidgetStatePropertyAll(studioChrome),
              side: const BorderSide(color: studioOutline, width: 1.2),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: studioAccentSurface,
                foregroundColor: studioText,
                minimumSize: const Size(44, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                foregroundColor: studioText,
                side: const BorderSide(color: studioOutline),
                minimumSize: const Size(44, 36),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: studioField,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(4),
                borderSide: const BorderSide(color: studioOutline),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(4),
                borderSide: const BorderSide(color: studioOutline),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(4),
                borderSide: const BorderSide(color: studioAccent),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
            ),
          ),
          home: storeClient && controller == null
              ? const StoreStart()
              : StudioScreen(
                  controller: controller,
                  showFirstRunWizard: showFirstRunWizard,
                ),
        ),
      ),
    );
  }
}
