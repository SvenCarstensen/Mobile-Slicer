import 'dart:convert';
import 'dart:io';
import '../domain/print_settings.dart';
import 'imported_printer.dart';

/// Persisted result of the first-run printer and nozzle setup wizard.
class PrinterSetupData {
  final bool completed;
  final List<String> selectedPresetIds;
  final String? activePresetId;
  final List<ImportedPrinter> imported;

  const PrinterSetupData({
    required this.completed,
    required this.selectedPresetIds,
    this.activePresetId,
    this.imported = const [],
  });

  static const unconfigured = PrinterSetupData(
    completed: false,
    selectedPresetIds: [],
  );

  List<PrinterProfile> resolveProfiles([List<PrinterProfile>? catalog]) {
    final all = [...(catalog ?? PrinterProfile.values), ...imported];
    final byId = {for (final p in all) p.id: p};
    return [
      for (final id in selectedPresetIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  PrinterProfile? resolveActive([List<PrinterProfile>? catalog]) {
    final all = [...(catalog ?? PrinterProfile.values), ...imported];
    if (activePresetId != null) {
      for (final p in all) {
        if (p.id == activePresetId) return p;
      }
    }
    final selected = resolveProfiles(catalog);
    return selected.isNotEmpty ? selected.first : null;
  }
}

/// Local JSON persistence for configured printer models and nozzle diameters.
/// Stored in the app's documents directory on both iOS and Android.
class PrinterSetupStore {
  final File file;
  PrinterSetupStore(this.file);

  Future<PrinterSetupData> read([List<PrinterProfile>? catalog]) async {
    if (!await file.exists()) return PrinterSetupData.unconfigured;
    try {
      return decode(await file.readAsString(), catalog);
    } catch (_) {
      return PrinterSetupData.unconfigured;
    }
  }

  static PrinterSetupData decode(String text, [List<PrinterProfile>? catalog]) {
    if (text.length > 2 * 1024 * 1024) {
      throw const FormatException('Printer setup file is too large.');
    }
    final data = jsonDecode(text);
    if (data is! Map || data['version'] != 1) {
      throw const FormatException('Invalid printer setup file.');
    }
    final completed = data['completed'] == true;
    final rawIds = data['selectedPresetIds'];
    if (rawIds is! List || !rawIds.every((v) => v is String)) {
      throw const FormatException('Invalid selected printer list.');
    }
    final imported = ImportedPrinter.readAll(
      data['importedPrinters'],
      catalog ?? PrinterProfile.values,
    );
    final validIds = {
      for (final p in imported) p.id,
      for (final p in (catalog ?? PrinterProfile.values)) p.id,
    };
    final seen = <String>{};
    final filtered = <String>[
      for (final id in rawIds.cast<String>())
        if (validIds.contains(id) && seen.add(id)) id,
    ];
    final activeRaw = data['activePresetId'];
    final active = activeRaw is String && validIds.contains(activeRaw)
        ? activeRaw
        : (filtered.isNotEmpty ? filtered.first : null);
    return PrinterSetupData(
      imported: imported,
      completed: completed,
      selectedPresetIds: List.unmodifiable(filtered),
      activePresetId: active,
    );
  }

  static String encode(PrinterSetupData setup) => jsonEncode({
    'version': 1,
    if (setup.imported.isNotEmpty) 'importedPrinters': setup.imported,
    'completed': setup.completed,
    'selectedPresetIds': setup.selectedPresetIds,
    if (setup.activePresetId != null) 'activePresetId': setup.activePresetId,
  });

  Future<void> write(PrinterSetupData setup) async {
    final text = encode(setup);
    decode(text);
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.partial');
    await temporary.writeAsString(text, flush: true);
    await temporary.rename(file.path);
  }
}
