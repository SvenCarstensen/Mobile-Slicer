import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../store_client.dart';
import 'portable_fields.g.dart';
import 'remote_engine.dart';

Set<String> _verifiedFields = const {};
Set<String> get allowedProfileFields =>
    storeClient ? _verifiedFields : portableFields;

/// Fail closed if a server tries to add an identifier that has not been
/// reviewed for this version of the client. Never merge with an earlier set.
Set<String> verifyProfileFields(Map<String, dynamic> data) {
  final fields = data['fields'];
  if (fields is! List ||
      fields.isEmpty ||
      fields.length > 5000 ||
      !fields.every((v) => v is String && v.length <= 256) ||
      sha256.convert(utf8.encode(jsonEncode(fields))).toString() !=
          portableFieldDigest) {
    throw const RemoteEngineError(
      'The slicing server is incompatible. Update the server and the app.',
    );
  }
  return Set<String>.unmodifiable(fields.cast<String>());
}

Future<void> loadProfileFields() async {
  if (storeClient && _verifiedFields.isEmpty) {
    _verifiedFields = verifyProfileFields(
      await RemoteEngine.asset('fields.json'),
    );
  }
}

/// Only known slicing fields cross a project or preset boundary. Unknown keys
/// and nested metadata must never be round-tripped into a new shared file.
Map<String, T> portableSettings<T>(Map<String, T> source) {
  final clean = <String, T>{};
  for (final entry in source.entries) {
    if (!allowedProfileFields.contains(entry.key)) continue;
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
