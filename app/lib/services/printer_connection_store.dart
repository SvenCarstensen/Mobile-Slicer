import 'dart:convert';
import 'dart:io';
import '../domain/printer_connection.dart';

/// Local JSON persistence for per-printer Wi-Fi connection settings across iOS and Android.
class PrinterConnectionStore {
  final File file;
  PrinterConnectionStore(this.file);

  Future<Map<String, PrinterConnectionConfig>> read() async {
    if (!await file.exists()) return const {};
    try {
      return decode(await file.readAsString());
    } catch (_) {
      return const {};
    }
  }

  static Map<String, PrinterConnectionConfig> decode(String text) {
    if (text.length > 2 * 1024 * 1024) {
      throw const FormatException('Printer connections file is too large.');
    }
    final data = jsonDecode(text);
    if (data is! Map || data['version'] != 1) {
      throw const FormatException('Invalid printer connections file.');
    }
    final raw = data['connections'];
    if (raw is! Map) {
      throw const FormatException('Invalid connections map.');
    }
    final out = <String, PrinterConnectionConfig>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) continue;
      final parsed = PrinterConnectionConfig.fromJson(entry.value);
      if (parsed != null) out[entry.key as String] = parsed;
    }
    return Map.unmodifiable(out);
  }

  static String encode(Map<String, PrinterConnectionConfig> connections) =>
      jsonEncode({
        'version': 1,
        'connections': {
          for (final entry in connections.entries)
            entry.key: entry.value.toJson(),
        },
      });

  Future<void> write(Map<String, PrinterConnectionConfig> connections) async {
    final text = encode(connections);
    decode(text);
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.partial');
    await temporary.writeAsString(text, flush: true);
    await temporary.rename(file.path);
  }
}
