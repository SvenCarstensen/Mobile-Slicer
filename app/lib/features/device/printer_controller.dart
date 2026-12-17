import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../services/workspace_engine.dart';

typedef LanPrintDestination = ({String host, String serial, int session});

class PrinterController extends ChangeNotifier {
  final api = const WorkspaceEngine(entry: 'bs_network');
  Map<String, dynamic> state = {};
  Map<String, String>? _lan;
  List<Map<String, dynamic>> files = [];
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
    await _run('Establishing connection …', () async {
      _session++;
      final dir = await getApplicationSupportDirectory();
      final ca = File('${dir.path}/printer.cer');
      await ca.writeAsBytes(
        (await rootBundle.load('assets/cert/printer.cer')).buffer.asUint8List(),
        flush: true,
      );
      _used = true;
      await api.call({
        'operation': 'connect',
        'host': host.trim(),
        'serial': serial.trim(),
        'code': code.trim(),
        'ca': ca.path,
      });
      _lan = {
        'host': host.trim(),
        'serial': serial.trim(),
        'code': code.trim(),
        'ca': ca.path,
      };
      model = printer;
      _connectingSince = DateTime.now();
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => poll());
      await poll();
    });
  }

  Future<void> poll() async {
    if (_polling || _disposed) return;
    _polling = true;
    try {
      state = await api.call({'operation': 'poll'});
      if (state['error'] != null) error = state['error'] as String;
      if (connected) {
        _connectingSince = null;
      } else if (_connectingSince != null &&
          DateTime.now().difference(_connectingSince!).inSeconds > 20) {
        _timer?.cancel();
        await api.call({'operation': 'disconnect'});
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

  Future<void> disconnect() async {
    _timer?.cancel();
    if (!_used) return;
    await _run('Disconnected', () async {
      _session++;
      await api.call({'operation': 'disconnect'});
      state = {};
      _lan = null;
      files = [];
    });
  }

  Future<void> control(Map<String, Object?> options) =>
      _run('Device command sent — Check the printer response', () async {
        await api.call({'operation': 'control', ...options});
      });

  Future<void> command(String command) => _run('Command sent', () async {
    await api.call({'operation': 'command', 'command': command});
  });
  Future<void> loadFiles() => _run('File list loaded', () async {
    files = ((await api.call({'operation': 'files'}))['files'] as List)
        .cast<Map<String, dynamic>>();
  });
  Future<void> sendPrint(
    String path,
    String name, {
    required bool start,
    required List<int> amsMapping,
    required bool leveling,
    LanPrintDestination? expectedDestination,
  }) => _run(
    start ? 'Print job sent — Check the printer response' : 'Upload print file',
    () async {
      void checkDestination() {
        if (expectedDestination != null &&
            expectedDestination != printDestination) {
          throw StateError('The printer connection changed. Review the job again.');
        }
      }

      checkDestination();
      final options = {
        'name': name,
        'useAms': amsMapping.isNotEmpty && amsMapping.every((s) => s >= 0),
        'amsMapping': amsMapping,
        'bedLeveling': leveling,
      };
      final uploaded = await api.call({
        'operation': 'upload',
        'path': path,
        ...options,
      });
      if (start) {
        checkDestination();
        await api.call({
          'operation': 'print',
          'remote': uploaded['remote'],
          ...options,
        });
      }
    },
  );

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
    final query = Uri(
      queryParameters: {
        'port': rtsp ? '322' : '6000',
        'user': 'bblp',
        'passwd': lan['code']!,
        'device': lan['serial']!,
      },
    ).query;
    return {
      'url': rtsp
          ? 'bambu:///rtsps___${lan['host']}:322/streaming/live/1?$query'
          : 'bambu:///local/${lan['host']}?$query',
      'ca': lan['ca']!,
    };
  }

  Future<void> cancel() async {
    if (_used) await api.call({'operation': 'cancel'});
  }

  Future<void> suspend() async {
    if (!_used) return;
    _timer?.cancel();
    try {
      await cancel();
      await api.call({'operation': 'disconnect'});
      state = {};
      _lan = null;
      message = 'Disconnected after moving to the background';
    } catch (e) {
      error = e.toString();
    }
    notifyListeners();
  }

  Future<void> _run(String success, Future<void> Function() work) async {
    if (busy) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await work();
      message = success;
    } catch (e) {
      error = e.toString();
      message = 'Operation failed';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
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
