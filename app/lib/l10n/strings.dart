import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import '../store_client.dart';
import '../services/remote_engine.dart';
import 'device.dart';
import 'editing.dart';
import 'fields.dart';
import 'messages.dart';
import 'preferences.dart';
import 'printers.dart';
import 'remote.dart';
import 'settings.dart';
import 'studio.dart';
import 'workflows.dart';

export 'fields.dart' show SettingTextRole;

const supportedLanguages = ['en', 'de', 'fr', 'es'];
const languageNames = {
  'en': 'English',
  'de': 'Deutsch',
  'fr': 'Français',
  'es': 'Español',
};

final translationTables = [
  preferencesStrings,
  remoteStrings,
  studioStrings,
  settingsStrings,
  printersStrings,
  deviceStrings,
  editingStrings,
  messagesStrings,
  workflowStrings,
];
final _app = {for (final table in translationTables) ...table};
final _orca = <String, Map<String, String>>{};
final _slot = RegExp(r'\{(\d+)\}');

Future<void> loadSlicerStrings(String code) async {
  if (code == 'en' ||
      !supportedLanguages.contains(code) ||
      _orca.containsKey(code)) {
    return;
  }
  if (storeClient) {
    // All app-owned strings remain available during offline onboarding.
    try {
      final data = await RemoteEngine.asset('orca_$code.json');
      _orca[code] = Map<String, String>.from(data);
    } catch (_) {
      // The English setting name remains a useful fallback.
    }
    return;
  }
  final raw = await rootBundle.loadString('assets/l10n/orca_$code.json');
  _orca[code] = (jsonDecode(raw) as Map).cast<String, String>();
}

String _insert(String template, List<Object?> args) =>
    template.replaceAllMapped(_slot, (match) {
      final i = int.parse(match[1]!);
      return i < args.length ? '${args[i]}' : match[0]!;
    });

/// Some asynchronous services return a rendered English status. Only match
/// app-owned templates with a fixed literal and preserve each runtime value.
class _Template {
  final String source;
  final List<String> literals;
  final List<int> indices;
  _Template(this.source)
    : literals = source.split(_slot),
      indices = _slot.allMatches(source).map((m) => int.parse(m[1]!)).toList();

  List<Object?>? extract(String value) {
    if (!value.startsWith(literals.first) || !value.endsWith(literals.last)) {
      return null;
    }
    final result = List<Object?>.filled(indices.length, null);
    var offset = literals.first.length;
    for (var i = 0; i < indices.length; i++) {
      final sep = literals[i + 1];
      if (indices[i] >= result.length ||
          (sep.isEmpty && i + 1 < indices.length)) {
        return null;
      }
      final end = i == indices.length - 1
          ? value.length - sep.length
          : value.indexOf(sep, offset);
      if (end < offset) return null;
      result[indices[i]] = value.substring(offset, end);
      offset = end + sep.length;
    }
    return result;
  }
}

final _templates = [
  for (final k in _app.keys)
    if (_slot.hasMatch(k) && k.replaceAll(_slot, '').trim().length >= 3)
      _Template(k),
]..sort((a, b) => b.source.length.compareTo(a.source.length));

String translate(
  String language,
  String source, [
  List<Object?> args = const [],
]) {
  final index = supportedLanguages.indexOf(language) - 1;
  if (index < 0 || source.isEmpty) {
    return args.isEmpty ? source : _insert(source, args);
  }
  final translated = _app[source]?[index] ?? _orca[language]?[source];
  if (translated != null) {
    return args.isEmpty ? translated : _insert(translated, args);
  }
  if (args.isNotEmpty) return _insert(source, args);
  if (source.length < 2048) {
    for (final template in _templates) {
      final values = template.extract(source);
      if (values != null) return _insert(_app[template.source]![index], values);
    }
  }
  return source;
}

String translateSettingText(
  String language,
  String key,
  SettingTextRole role,
  String schemaText,
) =>
    settingTextOverride(language, key, role) ?? translate(language, schemaText);

extension MobileStrings on BuildContext {
  String plateName(String value) {
    final match = RegExp(r'^Plate ([1-9][0-9]*)$').firstMatch(value);
    return match == null ? value : tr('Plate {0}', [match[1]]);
  }

  String tr(String english, [List<Object?> args = const []]) => translate(
    Localizations.maybeLocaleOf(this)?.languageCode ?? 'en',
    english,
    args,
  );
}
