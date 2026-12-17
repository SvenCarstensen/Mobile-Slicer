import 'portable_fields.g.dart';

/// Only known slicing fields cross a project or preset boundary. Unknown keys
/// and nested metadata must never be round-tripped into a new shared file.
Map<String, T> portableSettings<T>(Map<String, T> source) {
  final clean = <String, T>{};
  for (final entry in source.entries) {
    if (!portableFields.contains(entry.key)) continue;
    final value = entry.value;
    if (value is String ||
        value is num ||
        value is bool ||
        value is List &&
            value.every((v) => v is String || v is num || v is bool)) {
      clean[entry.key] = value;
    }
  }
  return clean;
}
