import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'strings.dart';

Locale resolveLanguage(List<Locale>? devices, {String? override}) {
  final candidate = override ?? devices?.firstOrNull?.languageCode;
  return Locale(supportedLanguages.contains(candidate) ? candidate! : 'en');
}

class LanguagePreference extends ValueNotifier<String?> {
  LanguagePreference({this.file, String? initial}) : super(initial);
  final File? file;
  static final current = LanguagePreference();

  Future<File> _location() async =>
      file ??
      File(
        '${(await getApplicationSupportDirectory()).path}/interface-language',
      );

  Future<void> restore() async {
    try {
      final code = (await (await _location()).readAsString()).trim();
      value = supportedLanguages.contains(code) ? code : null;
    } on Exception {
      value = null;
    }
  }

  Future<void> select(String? code) async {
    if (code != null && !supportedLanguages.contains(code)) {
      throw ArgumentError.value(code);
    }
    final location = await _location();
    await location.parent.create(recursive: true);
    final staging = File('${location.path}.partial');
    await staging.writeAsString(code ?? 'system', flush: true);
    await staging.rename(location.path);
    value = code;
  }
}

class LanguageScope extends InheritedNotifier<LanguagePreference> {
  const LanguageScope({
    super.key,
    required LanguagePreference preference,
    required super.child,
  }) : super(notifier: preference);
  static LanguagePreference of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LanguageScope>()?.notifier ??
      LanguagePreference.current;
}

/// Delay a locale change until its slicer labels and tooltips are available.
class SlicerLocale {
  final String code;
  const SlicerLocale(this.code);
}

class SlicerDelegate extends LocalizationsDelegate<SlicerLocale> {
  const SlicerDelegate();
  @override
  bool isSupported(Locale locale) =>
      supportedLanguages.contains(locale.languageCode);
  @override
  Future<SlicerLocale> load(Locale locale) {
    final code = locale.languageCode;
    if (code == 'en') return SynchronousFuture(const SlicerLocale('en'));
    return loadSlicerStrings(code).then((_) => SlicerLocale(code));
  }

  @override
  bool shouldReload(SlicerDelegate old) => false;
}
