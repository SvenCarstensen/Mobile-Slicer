"""Keep local printer transports and isolate remote workspace operations on iPad."""

from pathlib import Path


def _replace(source: str, original: str, replacement: str = "") -> str:
    if source.count(original) != 1:
        raise ValueError(f"Expected one staged device match for {original.splitlines()[0]!r}")
    return source.replace(original, replacement, 1)


def _replace_section(
    source: str, start: str, end: str, replacement: str = ""
) -> str:
    if source.count(start) != 1:
        raise ValueError(f"Expected one staged device section starting with {start!r}")
    first = source.index(start)
    last = source.find(end, first + len(start))
    if last < 0:
        raise ValueError(f"Could not find end of staged device section {end!r}")
    return source[:first] + replacement + source[last:]


def _write(path: Path, source: str) -> None:
    path.write_text(source, encoding="utf-8")


def _stage_slicer_engine(path: Path) -> None:
    source = path.read_text(encoding="utf-8")
    for line in (
        "import 'dart:async';\n",
        "import 'dart:ffi';\n",
        "import 'dart:io';\n",
        "import 'dart:isolate';\n",
        "import 'package:ffi/ffi.dart';\n",
        "  final NativeBindings _bindings = NativeBindings();\n",
    ):
        source = _replace(source, line)
    source = _replace_section(
        source, "/// Local job bindings are shared by Android and iOS builds with the engine.", "class SlicingCancelled",
    )
    source = _replace_section(
        source,
        "  Pointer<Void>? _job;",
        "  void cancel() {",
        """  String get version => throw StateError('The iPad app requires a slicing server.');

  Future<String> engineVersion() async {
    await _settings.load();
    return RemoteEngine.probe(_settings.config ?? (throw serverRequired));
  }

""",
    )
    source = _replace(source, "    final job = _job;\n    if (job != null) _bindings.cancel(job);\n")
    source = _replace_section(
        source,
        "      if (_settings.useRemote) {",
        "    } on RemoteCancelled {",
        """      final remote = _remote = RemoteEngine(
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
""",
    )
    marker = "\n  Future<String> _localSlice("
    if source.count(marker) != 1:
        raise ValueError("Expected a single native slicing method in the staging source")
    _write(path, source[:source.index(marker)].rstrip() + "\n}\n")


def isolate_devices(destination: Path) -> None:
    """Keep the original app-owned printer adapters, isolate the slicer."""
    services = destination / "lib/services"
    _stage_slicer_engine(services / "slicer_engine.dart")
    _write(services / "workspace_engine.dart", """import 'remote_engine.dart';
import 'slicing_server_settings.dart';

class WorkspaceEngine {
  const WorkspaceEngine();

  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    final settings = SlicingServerSettings.instance;
    await settings.load();
    return RemoteEngine(
      settings.config ?? (throw serverRequired),
    ).workspace(request);
  }
}
""")
