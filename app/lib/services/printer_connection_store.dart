import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import '../domain/printer_connection.dart';

/// Device-local encrypted printer settings with one-time migration from JSON.
class PrinterConnectionStore {
  static const _mobile = MethodChannel('plate_studio/mobile');
  static const _maximumBytes = 2 * 1024 * 1024;
  final File file;
  Future<void> _pending = Future<void>.value();

  /// [file] is the legacy plaintext location, used only for migration.
  PrinterConnectionStore(this.file);

  File get _partial => File('${file.path}.partial');

  Future<Map<String, PrinterConnectionConfig>> read() => _serialize(() async {
    final stored = await _readAndMigrate();
    return stored == null ? const {} : _decodeConnections(stored);
  });

  Future<Map<String, dynamic>?> _readAndMigrate() async {
    try {
      final secured = await _mobile.invokeMethod<String>(
        'printerConnectionsRead',
      );
      if (secured != null) {
        final entries = _readEntries(secured);
        _decodeConnections(entries, validateEntries: true);
        await _deleteLegacy();
        return entries;
      }

      // The old store committed via rename. Recover a valid staging file
      // only when there is no committed file or secure copy.
      final value = await _readLegacy(file) ?? await _readLegacy(_partial);
      if (value == null) return null;
      final entries = _readEntries(value);
      _decodeConnections(entries, validateEntries: true);
      // Preserve the exact data for host types this version cannot open.
      await _mobile.invokeMethod<void>('printerConnectionsWrite', value);
      if (await _mobile.invokeMethod<String>('printerConnectionsRead') !=
          value) {
        throw StateError(
          'The protected printer settings could not be verified.',
        );
      }
      await _deleteLegacy();
      return entries;
    } catch (_) {
      throw StateError('Could not read or migrate the saved printer settings.');
    }
  }

  Future<String?> _readLegacy(File source) async {
    try {
      if (await source.length() > _maximumBytes) {
        throw const FormatException('Printer connections file is too large.');
      }
      return await source.readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  Future<void> _deleteLegacy() async {
    for (final legacy in [_partial, file]) {
      try {
        await legacy.delete();
      } on PathNotFoundException {
        // The legacy file may already have been removed.
      }
    }
  }

  Future<T> _serialize<T>(Future<T> Function() task) {
    final work = _pending.then((_) => task());
    _pending = work.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return work;
  }

  static Map<String, PrinterConnectionConfig> decode(String text) =>
      _decodeConnections(_readEntries(text));

  static Map<String, dynamic> _readEntries(String text) {
    if (utf8.encode(text).length > _maximumBytes) {
      throw const FormatException('Printer connections file is too large.');
    }
    final data = jsonDecode(text);
    if (data is! Map || data['version'] != 1) {
      throw const FormatException('Invalid printer connections file.');
    }
    final raw = data['connections'];
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('Invalid connections map.');
    }
    return raw;
  }

  static Map<String, PrinterConnectionConfig> _decodeConnections(
    Map<String, dynamic> entries, {
    bool validateEntries = false,
  }) {
    final out = <String, PrinterConnectionConfig>{};
    for (final entry in entries.entries) {
      final raw = entry.value;
      if (validateEntries &&
          (raw is! Map ||
              raw['hostType'] is! String ||
              (!_isUnsupported(raw) && raw['host'] is! String))) {
        throw const FormatException('Invalid printer connection.');
      }
      final parsed = PrinterConnectionConfig.fromJson(raw);
      if (parsed != null) out[entry.key] = parsed;
    }
    return Map.unmodifiable(out);
  }

  static bool _isUnsupported(Object? raw) =>
      raw is Map &&
      raw['hostType'] is String &&
      PrintHostType.fromId(raw['hostType'] as String) == null;

  static String encode(Map<String, PrinterConnectionConfig> connections) =>
      _encodeEntries({
        for (final entry in connections.entries)
          entry.key: entry.value.toJson(),
      });

  static String _encodeEntries(Map<String, dynamic> entries) =>
      jsonEncode({'version': 1, 'connections': entries});

  Future<void> write(Map<String, PrinterConnectionConfig> connections) {
    final updated = {
      for (final entry in connections.entries) entry.key: entry.value.toJson(),
    };
    return _serialize(() async {
      try {
        // Keep the legacy source recoverable until migration has completed,
        // even when a write is requested immediately after app startup.
        final stored = await _readAndMigrate();
        final value = _encodeEntries({
          if (stored != null)
            for (final entry in stored.entries)
              if (_isUnsupported(entry.value)) entry.key: entry.value,
          ...updated,
        });
        _readEntries(value);
        await _mobile.invokeMethod<void>('printerConnectionsWrite', value);
      } catch (_) {
        throw StateError('Could not securely save the printer settings.');
      }
    });
  }
}
