import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../services/bambu/ftp_tls.dart';
import '../../services/bambu/lan.dart';

typedef LanPrintDestination = ({String host, String serial, int session});

class PrinterController extends ChangeNotifier {
  final api = BambuLan();
  Map<String, dynamic> state = {};
  Map<String, String>? _lan;
  List<Map<String, dynamic>> files = [];
  List<Map<String, dynamic>> _timelapses = const [];
  List<Map<String, dynamic>> get timelapses => _timelapses;
  String? error, model;
  String message = 'No connection';
  bool busy = false, _disposed = false, _polling = false, _used = false;
  Timer? _timer;
  DateTime? _connectingSince;
  int _session = 0;
  bool get connected => state['connection'] == 'connected';
  LanPrintDestination? get printDestination {
    final lan = _lan;
    if (!connected || lan == null) return null;
    return (host: lan['host']!, serial: lan['serial']!, session: _session);
  }

  String get connection => state['connection'] as String? ?? 'disconnected';
  Map<String, dynamic> get telemetry => Map<String, dynamic>.from(
    (state['telemetry'] as Map?)?['print'] as Map? ?? {},
  );
  List<Map<String, dynamic>> get trays {
    final result = <Map<String, dynamic>>[];
    final units = (telemetry['ams'] as Map?)?['ams'] as List? ?? [];
    for (final unit in units) {
      for (final tray in unit['tray'] as List? ?? []) {
        final a = int.tryParse('${unit['id']}'),
            t = int.tryParse('${tray['id']}');
        if (a == null || t == null) continue;
        result.add({
          ...Map<String, dynamic>.from(tray as Map),
          'slot': a * 4 + t,
          'ams': a,
          'tray': t,
          'label': 'AMS ${a + 1} · ${t + 1}',
        });
      }
    }
    return result;
  }

  List<Map<String, dynamic>> get dryers => (state['dryers'] as List? ?? [])
      .whereType<Map>()
      .map((d) => Map<String, dynamic>.from(d))
      .toList();

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Future<void> connect({
    required String host,
    required String serial,
    required String code,
    required String printer,
  }) async {
    if (busy) return;
    final session = ++_session;
    await _run('Connected via Bambu Lab LAN.', () async {
      _timer?.cancel();
      state = {};
      _lan = null;
      files = [];
      _timelapses = const [];
      _used = true;
      await api.call({
        'operation': 'connect',
        'host': host.trim(),
        'serial': serial.trim(),
        'code': code.trim(),
        'model': printer,
      });
      if (_disposed || session != _session) return;
      _lan = {
        'host': host.trim(),
        'serial': serial.trim(),
        'code': code.trim(),
        'model': printer,
      };
      model = printer;
      _connectingSince = DateTime.now();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => poll());
      await poll();
    }, session: session);
  }

  Future<void> poll() async {
    if (_polling || _disposed) return;
    _polling = true;
    final session = _session;
    try {
      final result = await api.call({'operation': 'poll'});
      if (session != _session || _disposed) return;
      state = result;
      if (state['error'] != null) error = state['error'] as String;
      if (connected) {
        _connectingSince = null;
      } else if (_lan != null && connection == 'disconnected') {
        _timer?.cancel();
        _session++;
        _lan = null;
        files = [];
        _timelapses = const [];
        message = 'Disconnected';
        await api.call({'operation': 'disconnect'});
      } else if (_connectingSince != null &&
          DateTime.now().difference(_connectingSince!).inSeconds > 20) {
        _timer?.cancel();
        await api.call({'operation': 'disconnect'});
        _session++;
        _lan = null;
        files = [];
        _timelapses = const [];
        state['connection'] = 'disconnected';
        error =
            'Unable to connect. Check the IP address, serial number, access code, and local network permission.';
      }
    } catch (e) {
      error = e.toString();
    } finally {
      _polling = false;
      notifyListeners();
    }
  }

  Future<void> refreshStatus() async {
    if (!connected || busy) return;
    final session = _session;
    await _run('Printer status requested.', () async {
      await api.call({'operation': 'refresh_status'});
      if (session == _session) await poll();
    }, session: session);
  }

  Future<void> disconnect() async {
    _timer?.cancel();
    if (!_used) return;
    await _run('Disconnected', () async {
      _session++;
      await api.call({'operation': 'disconnect'});
      state = {};
      _lan = null;
      files = [];
      _timelapses = const [];
    });
  }

  Future<void> control(Map<String, Object?> options) =>
      _run('Device command sent — Check the printer response', () async {
        await api.call({...options, 'operation': 'control'});
      });

  Future<void> command(String command) => _run('Command sent', () async {
    await api.call({'operation': 'command', 'command': command});
  });
  Future<void> loadFiles() => _run('File list loaded', () async {
    files = ((await api.call({'operation': 'files'}))['files'] as List)
        .cast<Map<String, dynamic>>();
  });

  Future<void> loadTimelapses() async {
    final destination = printDestination;
    if (_disposed || destination == null || busy) return;
    _timelapses = const [];
    await _run('Printer timelapse list loaded.', () async {
      final response = await api.call({'operation': 'timelapses'});
      if (_disposed || printDestination != destination) return;
      _timelapses = List.unmodifiable([
        for (final entry in (response['timelapses'] as List).cast<Map>())
          Map<String, dynamic>.unmodifiable(entry),
      ]);
    }, session: destination.session);
  }

  /// The caller can remove the app-owned directory after sharing the file.
  Future<File?> downloadTimelapse(String name) async {
    final destination = printDestination;
    if (_disposed || destination == null || busy) return null;
    File? result;
    await _run('Printer timelapse downloaded.', () async {
      if (!_timelapses.any((entry) => entry['name'] == name)) {
        throw StateError('Refresh the printer timelapse list first.');
      }
      final response = await api.call({
        'operation': 'download_timelapse',
        'name': name,
      });
      final file = response['file'] as File;
      if (_disposed || printDestination != destination) {
        try {
          await file.parent.delete(recursive: true);
        } on FileSystemException {
          // The temporary directory may already have been reclaimed.
        }
        return;
      }
      result = file;
    }, session: destination.session);
    return result;
  }

  Future<void> sendPrint(
    String path,
    String name, {
    required bool start,
    LanPrintDestination? expectedDestination,
  }) {
    final session = _session;
    return _run('Upload print file', () async {
      if (start) {
        throw StateError('Start the print on the Bambu printer after upload.');
      }
      if (expectedDestination != null &&
          expectedDestination != printDestination) {
        throw StateError(
          'The printer connection changed. Review the job again.',
        );
      }
      await api.call({'operation': 'upload', 'path': path, 'name': name});
    }, session: session);
  }

  Map<String, String> cameraParameters(String mode) {
    final lan = _lan;
    if (lan == null) return {};
    final rtsp =
        mode == 'rtsps' ||
        (mode == 'auto' &&
            [
              'X1',
              'X2',
              'P2',
              'P3',
              'H2',
              'H3',
            ].any((s) => model?.contains(s) ?? false));
    return {'mode': rtsp ? 'rtsps' : 'jpeg'};
  }

  String get cameraPassword => _lan?['code'] ?? '';
  Future<PrinterSocket> openCameraSocket(int port) =>
      api.openCameraSocket(port);

  Future<void> cancel() async {
    if (_used) await api.call({'operation': 'cancel'});
  }

  Future<void> suspend() async {
    if (!_used) return;
    _session++;
    _timer?.cancel();
    try {
      await cancel();
      await api.call({'operation': 'disconnect'});
      state = {};
      _lan = null;
      files = [];
      _timelapses = const [];
      message = 'Disconnected after moving to the background';
    } catch (e) {
      error = e.toString();
    }
    notifyListeners();
  }

  Future<void> _run(
    String success,
    Future<void> Function() work, {
    int? session,
  }) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await work();
      if (session == null || session == _session) {
        message = success;
      }
    } catch (e) {
      if (session == null || session == _session) {
        error = e.toString();
        message = 'Operation failed';
      }
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _session++;
    _lan = null;
    _timelapses = const [];
    _timer?.cancel();
    if (_used) {
      api
          .call({'operation': 'cancel'})
          .then((_) => api.call({'operation': 'disconnect'}))
          .catchError((_) => <String, dynamic>{});
    }
    super.dispose();
  }
}
