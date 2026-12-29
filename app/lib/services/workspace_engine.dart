import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'remote_engine.dart';
import 'slicing_server_settings.dart';
import 'dart:isolate';
import 'package:ffi/ffi.dart';
import 'slicer_engine.dart';

/// This interface has no printer sessions or account credentials.
class WorkspaceEngine {
  const WorkspaceEngine();
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    if (Platform.isIOS) {
      final settings = SlicingServerSettings.instance;
      await settings.load();
      if (settings.useRemote) {
        return RemoteEngine(
          settings.config ?? (throw serverRequired),
        ).workspace(request);
      }
    }
    return _dispatch(jsonEncode(request));
  }
}

Future<Map<String, dynamic>> _dispatch(String request) => Isolate.run(() {
  final library = NativeBindings().library;
  final call = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('bs_workspace');
  final input = request.toNativeUtf8();
  try {
    final response =
        jsonDecode(call(input).toDartString()) as Map<String, dynamic>;
    if (response['error'] != null) {
      throw StateError(response['error'] as String);
    }
    return response['result'] as Map<String, dynamic>;
  } finally {
    calloc.free(input);
  }
});
