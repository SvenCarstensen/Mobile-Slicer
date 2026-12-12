import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'features/studio/studio_screen.dart';
import 'features/studio/studio_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'OrcaSlicer / Bambu Studio / PrusaSlicer / Slic3r',
    ], await rootBundle.loadString('assets/licenses/OrcaSlicer-AGPL-3.0.txt'));
    yield LicenseEntryWithLineBreaks(
      ['Open Bamboo Networking — Alexey Cluster and contributors'],
      await rootBundle.loadString(
        'assets/licenses/OpenBambooNetworking-AGPL-3.0.txt',
      ),
    );
    yield LicenseEntryWithLineBreaks(
      ['OpenSSL / Eclipse Mosquitto / cJSON'],
      await rootBundle.loadString(
        'assets/licenses/Networking-Dependencies.txt',
      ),
    );
    yield LicenseEntryWithLineBreaks([
      'Native slicing dependencies',
    ], await rootBundle.loadString('assets/licenses/Native-Dependencies.txt'));
  });
  runApp(const PlateStudioApp());
}

class PlateStudioApp extends StatelessWidget {
  final StudioController? controller;
  final bool? showFirstRunWizard;
  const PlateStudioApp({super.key, this.controller, this.showFirstRunWizard});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Orca Slicer Mobile',
    locale: const Locale('en'),
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xff009688),
        brightness: Brightness.dark,
        surface: const Color(0xff2d2d31),
        primary: const Color(0xff009688),
      ),
      scaffoldBackgroundColor: const Color(0xff48484e),
      dividerColor: const Color(0xff44444c),
      fontFamily: defaultTargetPlatform == TargetPlatform.iOS
          ? 'Helvetica Neue'
          : null,
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xff2d2d31),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: Color(0xff4a4a51)),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xff2d2d31),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(6),
          side: const BorderSide(color: Color(0xff4a4a51)),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? const Color(0xff009688)
              : const Color(0xff242428),
        ),
        checkColor: const WidgetStatePropertyAll(Colors.white),
        side: const BorderSide(color: Color(0xff5a5a63), width: 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xff00675b),
          foregroundColor: Colors.white,
          minimumSize: const Size(44, 36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xffefeff0),
          side: const BorderSide(color: Color(0xff4a4a51)),
          minimumSize: const Size(44, 36),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xff242428),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: Color(0xff4a4a51)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: Color(0xff4a4a51)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: const BorderSide(color: Color(0xff009688)),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    ),
    home: StudioScreen(
      controller: controller,
      showFirstRunWizard: showFirstRunWizard,
    ),
  );
}
