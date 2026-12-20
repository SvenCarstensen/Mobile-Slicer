import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'slicing_server_settings.dart';
import 'slicing_server_transport.dart';

const serverRequired = RemoteEngineError(
  'Set up a slicing server in Settings.',
);
const _mib = 1024 * 1024;
const _limit = 256 * _mib;
const _invalid = RemoteEngineError(
  'The slicing server returned an invalid response.',
);
const _tooLarge = RemoteEngineError(
  'The slicing job exceeds the server size limit.',
);
const _unavailable = RemoteEngineError(
  'Cannot reach the slicing server. Check the connection in Settings.',
);

class RemoteEngineError implements Exception {
  final String message;
  const RemoteEngineError(this.message);
  @override
  String toString() => message;
}

class RemoteCancelled implements Exception {}

/// Only explicitly selected inputs cross the network. The on-device filenames
/// never become server paths, and no response can choose a local destination.
class _Upload {
  final String name;
  final int size;
  final Stream<List<int>> Function() open;
  const _Upload(this.name, this.size, this.open);
}

class _Payload {
  final Map<String, Object?> request;
  final files = <_Upload>[];
  _Payload(this.request);

  // Avoid uploading a model unless the server understands its annotations.
  void checkFeatures(Object? features) {
    bool supported(String name) => features is List && features.contains(name);
    final options = request['options'];
    if (options is Map &&
        options.containsKey('layer_events') &&
        !supported('layer_events')) {
      throw const RemoteEngineError(
        'Update the slicing server to use layer pauses and filament changes.',
      );
    }
    if (supported('dense_facet_paint')) return;
    for (final section in [request, options, request['tablet']]) {
      if (section is! Map || section['objects'] is! List) continue;
      for (final object in section['objects'] as List) {
        final paint = object is Map ? object['paint'] : null;
        if (paint is Map && paint.values.any((value) => value is String)) {
          throw const RemoteEngineError(
            'Update the slicing server to process large painted regions.',
          );
        }
      }
    }
  }

  Future<void> attach(Map<String, Object?> owner, String key) async {
    final path = owner[key] as String?;
    if (path == null || path.isEmpty) return;
    final file = File(path);
    final ext = file.uri.pathSegments.last.split('.').last.toLowerCase();
    if (!const {
      'stl',
      '3mf',
      'amf',
      'step',
      'stp',
      'svg',
      'obj',
      'gcode',
      'json',
    }.contains(ext)) {
      throw const RemoteEngineError('Unsupported slicing input.');
    }
    final name = 'f${files.length}.$ext';
    final size = await file.length();
    if (size > 100 * _mib) throw _tooLarge;
    files.add(_Upload(name, size, () => file.openRead(0, size)));
    owner[key] = name;
  }

  void mesh(Float32List vertices) {
    if (vertices.isEmpty ||
        vertices.length % 9 != 0 ||
        Endian.host != Endian.little) {
      throw const RemoteEngineError('Unsupported slicing input.');
    }
    final data = vertices.buffer.asUint8List(
      vertices.offsetInBytes,
      vertices.lengthInBytes,
    );
    final name = 'f${files.length}.bin';
    files.add(_Upload(name, data.length, () => Stream.value(data)));
    request['vertices'] = name;
  }

  Future<void> send(HttpClientRequest req) async {
    final header = utf8.encode(
      jsonEncode({
        'request': request,
        'files': [
          for (final file in files) {'name': file.name, 'size': file.size},
        ],
      }),
    );
    final length = files.fold<int>(
      4 + header.length,
      (total, file) => total + file.size,
    );
    if (header.length > 32 * _mib || files.length > 4097 || length > _limit) {
      throw _tooLarge;
    }
    req.headers.contentType = ContentType.binary;
    req.contentLength = length;
    req.add((ByteData(4)..setUint32(0, header.length)).buffer.asUint8List());
    req.add(header);
    for (final file in files) {
      await req.addStream(file.open());
    }
  }
}

class RemoteEngine {
  RemoteEngine(this.config);
  final SlicingServerConfig config;
  late final _transport = SlicingServerTransport(config);
  bool _cancelled = false;
  String? _job;
  static const _transferTimeout = Duration(minutes: 5);
  static const _pollTimeout = Duration(seconds: 25);

  // The protocol fixes both the bridge version and the profile format.
  static Future<String> probe(SlicingServerConfig config) async {
    final instance = RemoteEngine(config);
    try {
      return await instance._health().timeout(
        config.identity == null ? const Duration(seconds: 12) : _pollTimeout,
      );
    } on RemoteEngineError {
      rethrow;
    } catch (_) {
      throw _unavailable;
    } finally {
      instance._transport.close();
    }
  }

  Future<String> _health({_Payload? job}) async {
    final status = await _json('GET', '/v1/health');
    final engine = status['engine'];
    if (status['protocol'] != 1 ||
        engine is! String ||
        !RegExp(r'^OrcaSlicer 2\.5\.4(?: |$)').hasMatch(engine) ||
        engine.length > 150) {
      throw const RemoteEngineError(
        'The slicing server is incompatible. Update the server and the app.',
      );
    }
    job?.checkFeatures(status['features']);
    return engine;
  }

  /// Download only named, non-executable JSON data from the configured origin.
  static Future<Map<String, dynamic>> asset(String name) async {
    if (!RegExp(r'^[A-Za-z0-9._-]{1,250}\.json$').hasMatch(name)) {
      throw _invalid;
    }
    final settings = SlicingServerSettings.instance;
    await settings.load();
    final engine = RemoteEngine(settings.config ?? (throw serverRequired));
    try {
      return await engine
          ._json('GET', '/v1/assets/$name', limit: 32 * _mib)
          .timeout(_transferTimeout);
    } on RemoteEngineError {
      rethrow;
    } catch (_) {
      throw _unavailable;
    } finally {
      engine._transport.close();
    }
  }

  void cancel() {
    _cancelled = true;
    _transport.close();
  }

  void _checkCancelled() {
    if (_cancelled) throw RemoteCancelled();
  }

  Future<HttpClientResponse> _request(
    String method,
    String path, {
    _Payload? upload,
    SlicingServerTransport? cleanup,
  }) async {
    if (cleanup == null) _checkCancelled();
    final req = await (cleanup ?? _transport).open(method, path);
    req.followRedirects = false;
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${config.token}');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (upload != null) await upload.send(req);
    final response = await req.close();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const RemoteEngineError(
        'The slicing server rejected the access token.',
      );
    }
    if (response.statusCode == 413) throw _tooLarge;
    if (response.statusCode == 503 || response.statusCode == 429) {
      throw const RemoteEngineError(
        'The slicing server is busy. Please try again.',
      );
    }
    if (response.statusCode !=
        (method == 'POST'
            ? 202
            : method == 'DELETE'
            ? 204
            : 200)) {
      throw _invalid;
    }
    return response;
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    _Payload? upload,
    int limit = 65536,
  }) async {
    final response = await _request(method, path, upload: upload);
    if (response.contentLength > limit) throw _invalid;
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      if (bytes.length + part.length > limit) throw _invalid;
      bytes.add(part);
    }
    final raw = bytes.takeBytes();
    return raw.length < 128 * 1024
        ? _parse(raw)
        : Isolate.run(() => _parse(raw));
  }

  static Map<String, dynamic> _parse(Uint8List data) =>
      jsonDecode(utf8.decode(data)) as Map<String, dynamic>;

  Future<void> _release() async {
    final job = _job;
    _transport.close();
    if (job == null) return;
    final cleanup = _transport.cleanupTransport();
    try {
      final response = await _request(
        'DELETE',
        '/v1/jobs/$job',
        cleanup: cleanup,
      ).timeout(const Duration(seconds: 3));
      await response.drain<void>().timeout(const Duration(seconds: 2));
    } catch (_) {
      // The service also reaps abandoned jobs after its expiry deadline.
    } finally {
      cleanup.close();
    }
  }

  Future<Map<String, dynamic>> _execute(
    _Payload body, {
    required Map<String, String> outputs,
    String? directory,
    void Function(double)? progress,
  }) async {
    try {
      await _health(job: body).timeout(_pollTimeout);
      final submitted = await _json(
        'POST',
        '/v1/jobs',
        upload: body,
      ).timeout(_transferTimeout);
      final id = submitted['id'];
      if (id is! String || !RegExp(r'^[0-9a-f]{32}$').hasMatch(id)) {
        throw _invalid;
      }
      _job = id;
      final clock = Stopwatch()..start();
      while (true) {
        _checkCancelled();
        if (clock.elapsed > const Duration(minutes: 16)) {
          throw TimeoutException('Remote job');
        }
        final data = await _json(
          'GET',
          '/v1/jobs/$id',
          limit: 64 * _mib,
        ).timeout(_pollTimeout);
        _checkCancelled();
        switch (data['state']) {
          case 'failed':
            final detail = data['error'];
            if (detail is String &&
                detail.trim().isNotEmpty &&
                detail.length < 2048 &&
                !detail.contains(config.token)) {
              throw RemoteEngineError(detail);
            }
            throw RemoteEngineError(switch (body.request['operation']) {
              'import' =>
                'The slicing server could not open this model or project.',
              'project' => 'The slicing server could not export the project.',
              'preview' => 'The slicing server could not generate a preview.',
              'geometry' || 'orient' || 'adaptive_layers' =>
                'The slicing server could not apply the requested model change.',
              'schema' ||
              'validate_profile' ||
              'compatible_presets' ||
              'capture_preset' =>
                'The slicing server could not read the printer settings.',
              _ => 'The slicing server could not process the job.',
            });
          case 'done':
            final result = data['result'] as Map<String, dynamic>;
            await _receive(result, data['files'] as List, outputs, directory);
            _checkCancelled();
            progress?.call(1);
            return result;
          case 'running':
            final value = data['progress'] as num;
            if (!value.isFinite || value < 0 || value > 1) throw _invalid;
            progress?.call(value.toDouble() * .95);
            await Future<void>.delayed(
              Duration(milliseconds: progress == null ? 70 : 260),
            );
          default:
            throw _invalid;
        }
      }
    } catch (e) {
      _checkCancelled();
      if (e is RemoteEngineError) rethrow;
      if (e is TimeoutException) {
        throw const RemoteEngineError('The slicing server timed out.');
      }
      if (e is SocketException || e is HttpException || e is TlsException) {
        throw _unavailable;
      }
      if (e is FileSystemException) {
        throw const RemoteEngineError(
          'Could not read or save the slicing files on this device.',
        );
      }
      throw _invalid;
    } finally {
      await _release();
    }
  }

  Future<void> _receive(
    Map<String, dynamic> result,
    List files,
    Map<String, String> outputs,
    String? directory,
  ) async {
    if (files.length > 2048) throw _invalid;
    final sizes = <String, int>{};
    var total = 0;
    for (final file in files) {
      final name = file['name'] as String;
      final size = file['size'] as int;
      if (!RegExp(r'^f[0-9]{1,4}\.(?:json|3mf|gcode|stl)$').hasMatch(name) ||
          sizes.containsKey(name) ||
          size <= 0) {
        throw _invalid;
      }
      sizes[name] = size;
      total += size;
      if (size > _limit || total > _limit) throw _tooLarge;
    }
    final targets = <String, File>{};
    void mapFile(Map object, String key, String local, String extension) {
      final name = object[key] as String;
      if (!sizes.containsKey(name) ||
          !name.endsWith('.$extension') ||
          targets.containsKey(name)) {
        throw _invalid;
      }
      targets[name] = File(local);
      object[key] = local;
    }

    for (final entry in outputs.entries) {
      mapFile(result, entry.key, entry.value, entry.value.split('.').last);
    }
    Directory? extraction;
    final staged = <File, File>{};
    final committed = <File>[];
    try {
      if (directory != null) {
        final objects = result['objects'] as List;
        if (objects.length > 2048 || objects.length != files.length) {
          throw _invalid;
        }
        extraction = await (await Directory(
          directory,
        ).create(recursive: true)).createTemp('meshes-');
        for (var i = 0; i < objects.length; i++) {
          mapFile(
            objects[i] as Map,
            'path',
            '${extraction.path}/$i.stl',
            'stl',
          );
        }
      }
      if (targets.length != sizes.length) throw _invalid;
      for (final entry in targets.entries) {
        final file = entry.value;
        final temp = File('${file.path}.$_job.part');
        staged[temp] = file;
        await _download(
          entry.key,
          sizes[entry.key]!,
          temp,
        ).timeout(_transferTimeout);
      }
      _checkCancelled();
      for (final entry in staged.entries) {
        await entry.key.rename(entry.value.path);
        committed.add(entry.value);
      }
    } catch (_) {
      for (final file in [...staged.keys, ...committed]) {
        try {
          await file.delete();
        } on FileSystemException {
          /* Nothing left to discard. */
        }
      }
      if (extraction != null && await extraction.exists()) {
        await extraction.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<void> _download(String name, int size, File file) async {
    final response = await _request('GET', '/v1/jobs/$_job/files/$name');
    if (response.contentLength != size) throw _invalid;
    final sink = file.openWrite();
    try {
      await sink.addStream(response.timeout(const Duration(seconds: 45)));
    } finally {
      await sink.close();
    }
    if (await file.length() != size) throw _invalid;
  }

  Future<Map<String, dynamic>> workspace(Map<String, Object?> input) async {
    final request = Map<String, Object?>.of(input);
    final kind = request['operation'];
    final body = _Payload(request);
    final outputs = <String, String>{};
    String? directory;
    if (request.containsKey('profile')) await body.attach(request, 'profile');
    switch (kind) {
      case 'project':
        outputs['path'] = request.remove('path') as String;
        final objects = <Map<String, Object?>>[];
        for (final object in request['objects'] as List) {
          final copy = Map<String, Object?>.from(object as Map);
          await body.attach(copy, 'path');
          if (copy.containsKey('localPath')) {
            await body.attach(copy, 'localPath');
          }
          objects.add(copy);
        }
        request['objects'] = objects;
      case 'preview':
        outputs['path'] = request.remove('output') as String;
        await body.attach(request, 'path');
      case 'import':
      case 'geometry':
        directory = request.remove('directory') as String;
        await body.attach(request, 'path');
        await body.attach(request, 'other');
      case 'orient':
      case 'adaptive_layers':
        await body.attach(request, 'path');
      case 'schema':
      case 'validate_profile':
      case 'compatible_presets':
      case 'capture_preset':
        break;
      default:
        throw const RemoteEngineError('Unsupported slicing input.');
    }
    return _execute(body, outputs: outputs, directory: directory);
  }

  Future<String> slice(
    Float32List vertices,
    String profile,
    String options,
    String output,
    void Function(double) onProgress, {
    String? preview,
  }) async {
    final params = jsonDecode(options) as Map<String, dynamic>;
    final package = params.remove('package_path') as String?;
    final body = _Payload({
      'operation': 'slice',
      'profile': profile,
      'options': params,
      'package': package != null,
      'preview': preview != null,
    });
    await body.attach(body.request, 'profile');
    body.mesh(vertices);
    await _execute(
      body,
      outputs: {'path': output, 'package': ?package, 'preview': ?preview},
      progress: onProgress,
    );
    return output;
  }
}
