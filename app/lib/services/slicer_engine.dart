import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'slicing_server_settings.dart';
import 'remote_engine.dart';

class LocalEngineUnavailable implements Exception {
  const LocalEngineUnavailable();

  @override
  String toString() => 'On-device slicing is unavailable in this build.';
}

/// Local job bindings are shared by Android and iOS builds with the engine.
class NativeBindings {
  DynamicLibrary get library => _library;

  static final _library = _loadLibrary();

  static DynamicLibrary _loadLibrary() {
    try {
      final library = Platform.isAndroid
          ? DynamicLibrary.open('libplate_bambu.so')
          : DynamicLibrary.process();
      const symbols = [
        'bs_job_create',
        'bs_job_destroy',
        'bs_job_cancel',
        'bs_job_progress',
        'bs_job_error',
        'bs_job_run',
        'bs_engine_version',
        'bs_workspace',
      ];
      if (!symbols.every(library.providesSymbol)) {
        throw const LocalEngineUnavailable();
      }
      return library;
    } on ArgumentError {
      throw const LocalEngineUnavailable();
    }
  }

  late final create = library
      .lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>(
        'bs_job_create',
      );
  late final destroy = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('bs_job_destroy');
  late final cancel = library
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('bs_job_cancel');
  late final progress = library
      .lookupFunction<
        Float Function(Pointer<Void>),
        double Function(Pointer<Void>)
      >('bs_job_progress');
  late final error = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('bs_job_error');
  late final run = library
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Float>,
          Size,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Float>,
          int,
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
        )
      >('bs_job_run');
  late final version = library
      .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
        'bs_engine_version',
      );
}

class SlicingCancelled implements Exception {}

class SlicerEngine {
  SlicerEngine({SlicingServerSettings? settings})
    : _settings = settings ?? SlicingServerSettings.instance;
  final SlicingServerSettings _settings;
  final NativeBindings _bindings = NativeBindings();
  RemoteEngine? _remote;
  bool _active = false;
  bool _cancelled = false;
  Pointer<Void>? _job;
  String get version => _bindings.version().toDartString();

  Future<String> engineVersion() async {
    await _settings.load();
    if (_settings.useRemote) {
      return RemoteEngine.probe(_settings.config ?? (throw serverRequired));
    }
    return version;
  }

  void cancel() {
    _cancelled = true;
    _remote?.cancel();
    final job = _job;
    if (job != null) _bindings.cancel(job);
  }

  Future<String> slice(
    Float32List vertices,
    String profile,
    String options,
    String output,
    void Function(double) onProgress, {
    String? preview,
  }) async {
    if (_active) throw StateError('A slicing job is already running.');
    _active = true;
    _cancelled = false;
    try {
      await _settings.load();
      if (_cancelled) throw SlicingCancelled();
      if (_settings.useRemote) {
        final remote = _remote = RemoteEngine(
          _settings.config ?? (throw serverRequired),
        );
        return await remote.slice(
          vertices,
          profile,
          options,
          output,
          onProgress,
          preview: preview,
        );
      }
      return await _localSlice(vertices, profile, options, output, onProgress);
    } on RemoteCancelled {
      throw SlicingCancelled();
    } finally {
      _remote = null;
      _active = false;
    }
  }

  Future<String> _localSlice(
    Float32List vertices,
    String profile,
    String options,
    String output,
    void Function(double) onProgress,
  ) async {
    final job = _bindings.create();
    if (job == nullptr) throw StateError('Not enough memory.');
    _job = job;
    final timer = Timer.periodic(
      const Duration(milliseconds: 150),
      (_) => onProgress(_bindings.progress(job)),
    );
    try {
      // Only a pointer address and owned data cross the isolate boundary; the main
      // isolate retains job ownership until the native worker has returned.
      final request = (job.address, vertices, profile, options, output);
      final code = await _dispatchSlice(request);
      if (code == 2) throw SlicingCancelled();
      if (code != 0) throw StateError(_bindings.error(job).toDartString());
      onProgress(1);
      return output;
    } finally {
      timer.cancel();
      _job = null;
      _bindings.destroy(job);
    }
  }
}

// Separate closure scope prevents capture of the owner's native handles/timer.
Future<int> _dispatchSlice(
  (int, Float32List, String, String, String) request,
) => Isolate.run(() => _sliceWorker(request));

int _sliceWorker((int, Float32List, String, String, String) request) {
  final bindings = NativeBindings();
  final mesh = calloc<Float>(request.$2.length);
  final profile = request.$3.toNativeUtf8(),
      options = request.$4.toNativeUtf8(),
      output = request.$5.toNativeUtf8();
  try {
    mesh.asTypedList(request.$2.length).setAll(0, request.$2);
    return bindings.run(
      Pointer<Void>.fromAddress(request.$1),
      mesh,
      request.$2.length ~/ 9,
      profile,
      options,
      output,
    );
  } finally {
    calloc.free(mesh);
    calloc.free(profile);
    calloc.free(options);
    calloc.free(output);
  }
}
