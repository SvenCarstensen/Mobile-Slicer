import 'dart:io';
import 'package:path_provider/path_provider.dart';

/// Disposable, app-owned copies. Never delete a selected file or a user save.
class WorkFiles {
  WorkFiles({this.cache});
  final Directory? cache;
  Future<Directory>? _session;
  static final _active = <String>{};

  Future<Directory> get directory async {
    final session = await (_session ??= _create());
    // The OS may reclaim the cache between foreground sessions.
    return session.create(recursive: true);
  }

  Future<Directory> _create() async {
    final root = cache ?? await getTemporaryDirectory();
    final work = await Directory(
      '${root.path}/mobile-slicer-work',
    ).create(recursive: true);
    final current = await work.createTemp('session-');
    _active.add(current.path);
    try {
      await for (final item in work.list(followLinks: false)) {
        if (item is Directory &&
            item.path.startsWith('${work.path}/session-') &&
            !_active.contains(item.path) &&
            DateTime.now().difference((await item.stat()).modified) >
                const Duration(hours: 12)) {
          await _remove(item);
        }
      }
    } on FileSystemException {
      // Retry stale work cleanup on the next launch.
    }
    return current;
  }

  /// Legacy generated copies have a timestamp and an internal counter.
  /// Saved 3MF documents, arbitrary G-code, and preset libraries are retained.
  static Future<void> cleanLegacy(Directory documents) async {
    final generated = RegExp(
      r'^(?:plate-\d+-\d{16}-\d+\.gcode(?:\.3mf)?|import-\d{16}-\d+\.gcode)$',
    );
    try {
      await for (final item in documents.list(followLinks: false)) {
        if (item is! File) continue;
        final name = item.uri.pathSegments.last;
        if (name == 'studio-profile.json' || generated.hasMatch(name)) {
          await _remove(item);
        }
      }
    } on FileSystemException {
      // A locked device can defer cleanup until the next launch.
    }
  }

  Future<void> discard(String? path) async {
    final pending = _session;
    if (path == null || pending == null) return;
    final file = File(path);
    if (file.parent.path == (await pending).path) {
      await _remove(file);
    }
  }

  Future<void> close() async {
    final pending = _session;
    if (pending == null) return;
    _session = null;
    try {
      final current = await pending;
      _active.remove(current.path);
      await _remove(current);
    } on FileSystemException {
      // Session creation itself failed.
    }
  }

  static Future<void> _remove(FileSystemEntity item) async {
    try {
      await item.delete(recursive: item is Directory);
    } on FileSystemException {
      // Already purged, locked or in use. Stale sessions are retried on startup.
    }
  }
}
