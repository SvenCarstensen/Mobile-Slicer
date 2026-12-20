import 'dart:convert';
import 'dart:io';

import 'toolpath.dart';

enum LayerEventKind {
  pause('pause'),
  filamentChange('filament_change');

  final String wireName;
  const LayerEventKind(this.wireName);
}

class LayerEvent {
  static const maximumCount = 256;
  static const _maximumHeight = 100000000;
  static final _colorPattern = RegExp(r'^#[0-9A-F]{6}$');
  static const unmatched =
      "A layer event no longer matches an exact printed layer. Review the plate's layer events.";

  final int height;
  final LayerEventKind kind;
  final String? color;

  const LayerEvent(this.height, this.kind, {this.color});

  double get z => height / 10000;
  static int heightFor(double z) => (z * 10000).round();
  String get marker => '; MOBILE_SLICER_LAYER_EVENT ${kind.wireName} $height';

  Map<String, Object> toJson() => {
    'z': height,
    'kind': kind.wireName,
    'color': ?color,
  };

  static LayerEvent fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Invalid layer events.');
    final height = value['z'];
    final kind = LayerEventKind.values
        .where((kind) => kind.wireName == value['kind'])
        .firstOrNull;
    final color = value['color'];
    if (height is! int ||
        height <= 0 ||
        height > _maximumHeight ||
        kind == null ||
        (kind == LayerEventKind.pause && value.length != 2) ||
        (kind == LayerEventKind.filamentChange &&
            (value.length != 3 ||
                color is! String ||
                !_colorPattern.hasMatch(color)))) {
      throw const FormatException('Invalid layer events.');
    }
    return LayerEvent(height, kind, color: color as String?);
  }

  static Map<int, List<LayerEvent>> readPlates(Object? raw, int plateCount) {
    if (raw == null) return {};
    if (raw is! Map) throw const FormatException('Invalid layer events.');
    final plates = <int, List<LayerEvent>>{};
    for (final entry in raw.entries) {
      final plate = int.tryParse('${entry.key}');
      final records = entry.value;
      if (plate == null ||
          plate < 0 ||
          plate >= plateCount ||
          plates.containsKey(plate) ||
          records is! List ||
          records.isEmpty ||
          records.length > maximumCount) {
        throw const FormatException('Invalid layer events.');
      }
      final events = records.map(fromJson).toList()
        ..sort((a, b) => a.height.compareTo(b.height));
      if (events.map((event) => event.height).toSet().length != events.length) {
        throw const FormatException('Invalid layer events.');
      }
      plates[plate] = List.unmodifiable(events);
    }
    return plates;
  }
}

/// These choices mirror the native allowlist. The native slicer also checks
/// the effective print config and final number of filaments after slicing.
String? layerEventCommand(
  LayerEventKind kind, {
  required String pauseGcode,
  required String flavor,
  required bool bambu,
}) {
  final commands = const LineSplitter()
      .convert(pauseGcode)
      .map(
        (line) => line.split(';').first.trim().replaceAll(RegExp(r'\s+'), ' '),
      )
      .where((line) => line.isNotEmpty);
  if (commands.length != 1) return null;
  final command = commands.single;
  final marlin = flavor == 'marlin' || flavor == 'marlin2';
  final klipper = flavor == 'klipper';
  final reprap = flavor == 'reprapfirmware';
  final supported = switch (kind) {
    LayerEventKind.filamentChange =>
      !bambu &&
          ((klipper && command == 'PAUSE') ||
              ((marlin || klipper) && {'M600', 'M600 B10'}.contains(command))),
    LayerEventKind.pause =>
      bambu
          ? marlin && command == 'M400 U1'
          : (klipper && {'PAUSE', 'M25', 'M601'}.contains(command)) ||
                (marlin && {'M0', 'M25', 'M601'}.contains(command)) ||
                (reprap && {'M25', 'M226', 'M601'}.contains(command)),
  };
  return supported ? command : null;
}

/// Confirm the reported layers and final generated file before enabling export.
/// In particular, a remote bridge that ignores events cannot return a usable
/// print file when an event was requested.
Future<Map<int, int>> readLayerEventOutput(
  String path,
  Toolpath preview,
  List<LayerEvent> events,
  Map<LayerEventKind, String> commands,
) async {
  final layers = preview.layers
      .map((layer) => LayerEvent.heightFor(layer.z))
      .toSet();
  if (events.any((event) => !layers.contains(event.height))) {
    throw const FormatException(LayerEvent.unmatched);
  }
  final expected = {for (final event in events) event.marker: event};
  final seen = <String>{};
  final heights = <int, int>{};
  int? height;
  String? nextCommand;
  var firstInLayer = false;
  var layer = 0;
  final lines = File(
    path,
  ).openRead().transform(latin1.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    if (nextCommand != null) {
      if (line != nextCommand) {
        throw const FormatException(LayerEvent.unmatched);
      }
      nextCommand = null;
      continue;
    }
    if (line == ';LAYER_CHANGE' || line == '; CHANGE_LAYER') {
      layer++;
      height = null;
      firstInLayer = true;
      continue;
    }
    if (firstInLayer) {
      firstInLayer = false;
      if (line.startsWith(';Z:') || line.startsWith('; Z_HEIGHT:')) {
        final z = double.tryParse(line.substring(line.indexOf(':') + 1));
        if (z != null &&
            z.isFinite &&
            z > 0 &&
            z <= LayerEvent._maximumHeight / 10000) {
          height = LayerEvent.heightFor(z);
          heights.update(height, (_) => 0, ifAbsent: () => layer);
        }
      }
    }
    if (expected.isEmpty || !line.startsWith('; MOBILE_SLICER_LAYER_EVENT ')) {
      continue;
    }
    final event = expected[line];
    if (event == null ||
        layer < 2 ||
        event.height != height ||
        !seen.add(line)) {
      throw const FormatException(LayerEvent.unmatched);
    }
    nextCommand = commands[event.kind];
    if (nextCommand == null) throw const FormatException(LayerEvent.unmatched);
  }
  if (nextCommand != null ||
      seen.length != expected.length ||
      events.any((event) => (heights[event.height] ?? 0) <= 1)) {
    throw const FormatException(LayerEvent.unmatched);
  }
  return {
    for (final entry in heights.entries)
      if (entry.value > 0) entry.key: entry.value,
  };
}
