/// One OrcaSlicer configuration vector. Numeric values are comma-separated.
/// String vectors (including custom G-code) use quoted, C-escaped elements
/// separated by semicolons. User input is always a single element.
class FilamentSetting {
  FilamentSetting({
    required int count,
    required this.strings,
    required Object? preset,
    required String? override,
  }) {
    final defaults = preset is List
        ? preset.map((value) => value.toString()).toList()
        : _decode(preset?.toString() ?? '');
    final current = override == null ? defaults : _decode(override);
    // Keep trailing values for presets with additional extruder variants.
    final length = [
      count,
      defaults.length,
      current.length,
    ].reduce((a, b) => a > b ? a : b);
    initial = _expand(defaults, length);
    values = _expand(current, length);
  }

  final bool strings;
  late final List<String> initial;
  late final List<String> values;

  static List<String> _expand(List<String> source, int length) => List.generate(
    length,
    (i) => i < source.length ? source[i] : source.firstOrNull ?? '',
  );

  bool modified(int slot) => values[slot] != initial[slot];

  String _encode(List<String> items) =>
      strings ? items.map(_quote).join(';') : items.join(',');

  String get serializedPreset => _encode(initial);

  /// Return null once the last modified element is restored.
  String? serialize() {
    if (!values.asMap().keys.any(modified)) return null;
    return _encode(values);
  }

  static String _quote(String text) {
    final escaped = text
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\r', '\\r')
        .replaceAll('\n', '\\n');
    return '"$escaped"';
  }

  List<String> _decode(String text) {
    if (text.isEmpty) return [];
    if (!strings) return text.split(',');
    final parts = <String>[];
    final part = StringBuffer();
    var quoted = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '"' && (quoted || part.isEmpty)) {
        quoted = !quoted;
      } else if (quoted && ch == '\\' && i + 1 < text.length) {
        final next = text[++i];
        part.write(switch (next) {
          'n' => '\n',
          'r' => '\r',
          _ => next,
        });
      } else if (!quoted && ch == ';') {
        parts.add(part.toString());
        part.clear();
      } else {
        part.write(ch);
      }
    }
    parts.add(part.toString());
    return parts;
  }
}
