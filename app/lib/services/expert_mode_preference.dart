import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class ExpertModePreference extends ChangeNotifier {
  ExpertModePreference(this._resolveFile);

  static final local = ExpertModePreference(() async {
    final directory = await getApplicationSupportDirectory();
    return File('${directory.path}/expert-mode');
  });

  final Future<File> Function() _resolveFile;
  bool _enabled = false;
  bool _hasChanged = false;
  Future<void>? _load;
  Future<void> _pendingWrite = Future<void>.value();

  bool get enabled => _enabled;

  Future<void> load() => _load ??= _read();

  Future<void> _read() async {
    try {
      final file = await _resolveFile();
      final enabled = (await file.readAsString()).trim() == '1';
      if (!_hasChanged && _enabled != enabled) {
        _enabled = enabled;
        notifyListeners();
      }
    } on Exception {
      // Start in basic mode if the preference is missing or unreadable.
    }
  }

  Future<void> setEnabled(bool enabled) {
    if (_enabled == enabled) return _pendingWrite;
    _hasChanged = true;
    _enabled = enabled;
    _pendingWrite = _pendingWrite.then((_) => _write(enabled));
    notifyListeners();
    return _pendingWrite;
  }

  Future<void> _write(bool enabled) async {
    try {
      final file = await _resolveFile();
      await file.parent.create(recursive: true);
      final temporary = File('${file.path}.partial');
      await temporary.writeAsString(enabled ? '1' : '0', flush: true);
      await temporary.rename(file.path);
    } on Exception {
      // Keep honoring the user's choice for the current app session.
    }
  }
}
