import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Resolved 3D model / project file metadata used before invoking Dart STL
/// parsing or the native OrcaSlicer workspace bridge.
class DetectedModelFile {
  final String extension;
  final String displayName;
  final String baseName;

  const DetectedModelFile({
    required this.extension,
    required this.displayName,
    required this.baseName,
  });

  bool get is3mf => extension == '3mf';
  bool get isStl => extension == 'stl';
}

/// Robust file-format detection for imported 3D models and 3MF projects.
///
/// Android's `file_selector_android` rewrites copied filenames to match the
/// platform MIME map (for example, `.3mf` -> `.bin` or `.zip` because Android
/// reports `application/octet-stream` or `application/zip`). Inspecting ZIP
/// headers and file signatures guarantees reliable format detection regardless
/// of provider-mangled filenames.
class ModelFileFormat {
  static const supportedExtensions = <String>{
    '3mf',
    'stl',
    'obj',
    'step',
    'stp',
    'amf',
    'svg',
  };

  /// Extensions commonly injected by Android's `MimeTypeMap` when the original
  /// 3D model extension is unknown to the OS.
  static const _syntheticExtensions = <String>{
    'bin',
    'zip',
    'txt',
    'xml',
    'dat',
    'octet-stream',
  };

  /// Detects the true 3D format of [bytes], combining container/header sniffing
  /// with filename, path, and MIME metadata. Returns `null` if unsupported.
  static DetectedModelFile? detect({
    required Uint8List bytes,
    String? name,
    String? path,
    String? mimeType,
  }) {
    final rawName = _extractLeafName(name, path);

    // 1. Sniff ZIP containers first: 3MF archives (including OrcaSlicer/Bambu
    //    ZIP64 3MFs and `.gcode.3mf`) are often renamed to `.zip` or `.bin`
    //    by Android's content provider copy helper.
    if (_startsWithZipSignature(bytes)) {
      final entries = _readZipEntryNames(bytes);
      if (_looksLike3mfEntries(entries)) {
        return _build('3mf', rawName);
      }
      if (entries.any((e) => e.endsWith('.amf'))) {
        return _build('amf', rawName);
      }
      // If a ZIP didn't expose recognizable 3MF entries, still honor explicit
      // `.3mf` naming or 3MF MIME type (e.g. unusual/corrupt 3MF).
      final explicit = _extensionFromName(name) ?? _extensionFromName(path);
      if (explicit == '3mf' || _extensionFromMime(mimeType) == '3mf') {
        return _build('3mf', rawName);
      }
      return null;
    }

    // 2. Explicit known 3D extension in filename or path.
    final explicit = _extensionFromName(name) ?? _extensionFromName(path);
    if (explicit != null) {
      return _build(explicit, rawName);
    }

    // 3. Recognized 3D MIME type.
    final fromMime = _extensionFromMime(mimeType);
    if (fromMime != null) {
      return _build(fromMime, rawName);
    }

    // 4. Content / header sniffing (recovers `.stl`, `.step`, `.svg`, `.amf`,
    //    and `.obj` files rewritten to `.bin` / `.txt` / `.xml`).
    final sniffed = _sniffNonZipBytes(bytes);
    if (sniffed != null) {
      return _build(sniffed, rawName);
    }

    return null;
  }

  /// Parses OrcaSlicer / Bambu Studio `filament_colour` strings (e.g.
  /// `"#00AE42;#2850E0"` or comma-separated values) into normalized `#RRGGBB`
  /// hex colors.
  static List<String> parseFilamentColors(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final trimmed = raw.trim();
    List<String> tokens;
    if (trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          tokens = [for (final item in decoded) '$item'];
        } else {
          tokens = trimmed.split(RegExp(r'[;,\s]+'));
        }
      } catch (_) {
        tokens = trimmed.split(RegExp(r'[;,\s]+'));
      }
    } else {
      tokens = trimmed.split(RegExp(r'[;,\s]+'));
    }

    final result = <String>[];
    for (final token in tokens) {
      final clean = token.trim().replaceAll('"', '').replaceAll("'", '');
      if (clean.isEmpty) continue;
      final normalized = clean.startsWith('#') ? clean : '#$clean';
      if (RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(normalized)) {
        result.add(normalized.toUpperCase());
      } else if (RegExp(r'^#[0-9A-Fa-f]{8}$').hasMatch(normalized)) {
        result.add('#${normalized.substring(1, 7).toUpperCase()}');
      }
    }
    return result;
  }

  static DetectedModelFile _build(String ext, String rawName) {
    final cleanLeaf = rawName.trim().isEmpty ? 'model.$ext' : rawName.trim();
    final lower = cleanLeaf.toLowerCase();

    // Strip trailing OS duplicate counters like `model.3mf (1)` for extension check.
    final withoutCopy = cleanLeaf.replaceFirst(RegExp(r'\s*\(\d+\)$'), '');
    final lowerNoCopy = withoutCopy.toLowerCase();

    String displayName;
    if (lowerNoCopy.endsWith('.$ext') ||
        (ext == 'amf' && lowerNoCopy.endsWith('.amf.xml'))) {
      displayName = withoutCopy;
    } else {
      final dot = withoutCopy.lastIndexOf('.');
      if (dot > 0) {
        final trailing = withoutCopy.substring(dot + 1).toLowerCase();
        if (_syntheticExtensions.contains(trailing)) {
          final stem = withoutCopy.substring(0, dot);
          // Preserve double extensions like `benchy.gcode.bin` -> `benchy.gcode.3mf`.
          displayName = '$stem.$ext';
        } else {
          displayName = '$withoutCopy.$ext';
        }
      } else {
        displayName = '$withoutCopy.$ext';
      }
    }

    var base = displayName;
    if (base.toLowerCase().endsWith('.gcode.3mf')) {
      base = base.substring(0, base.length - '.gcode.3mf'.length);
    } else if (base.toLowerCase().endsWith('.amf.xml')) {
      base = base.substring(0, base.length - '.amf.xml'.length);
    } else if (base.toLowerCase().endsWith('.$ext')) {
      base = base.substring(0, base.length - ext.length - 1);
    } else if (lower.contains('.')) {
      base = base.substring(0, base.lastIndexOf('.'));
    }
    base = base.trim();
    if (base.isEmpty) base = 'Model';

    return DetectedModelFile(
      extension: ext,
      displayName: displayName,
      baseName: base,
    );
  }

  static String _extractLeafName(String? name, String? path) {
    String candidate = (name ?? '').trim();
    if (candidate.isEmpty && path != null && path.trim().isNotEmpty) {
      candidate = path.trim();
    }
    if (candidate.isEmpty) return '';
    // Drop URI query/fragment parts if present.
    candidate = candidate.split('?').first.split('#').first;
    // Decode percent-encoded Android document names when valid.
    try {
      candidate = Uri.decodeComponent(candidate);
    } catch (_) {}
    final segments = candidate.split(RegExp(r'[/\\:]'));
    for (var i = segments.length - 1; i >= 0; i--) {
      final part = segments[i].trim();
      if (part.isNotEmpty) return part;
    }
    return candidate;
  }

  static String? _extensionFromName(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    var leaf = _extractLeafName(raw, null);
    leaf = leaf.replaceFirst(RegExp(r'\s*\(\d+\)$'), '').toLowerCase();
    if (leaf.endsWith('.amf.xml')) return 'amf';
    final dot = leaf.lastIndexOf('.');
    if (dot < 0 || dot == leaf.length - 1) return null;
    final ext = leaf.substring(dot + 1);
    return supportedExtensions.contains(ext) ? ext : null;
  }

  static String? _extensionFromMime(String? mimeType) {
    if (mimeType == null || mimeType.trim().isEmpty) return null;
    final mime = mimeType.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'model/3mf' ||
      'application/vnd.ms-package.3dmanufacturing-3dmodel+xml' => '3mf',
      'model/stl' || 'application/sla' || 'application/vnd.ms-pki.stl' => 'stl',
      'model/obj' || 'application/x-tgif' => 'obj',
      'model/step' || 'application/step' || 'application/sla+step' => 'step',
      'image/svg+xml' => 'svg',
      'application/x-amf' => 'amf',
      _ => null,
    };
  }

  static bool _startsWithZipSignature(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      ((bytes[2] == 0x03 && bytes[3] == 0x04) ||
          (bytes[2] == 0x05 && bytes[3] == 0x06));

  static bool _looksLike3mfEntries(List<String> entries) {
    for (final raw in entries) {
      final name = raw.replaceAll('\\', '/').toLowerCase();
      final normalized = name.startsWith('/') ? name.substring(1) : name;
      if (normalized.endsWith('.model') ||
          normalized.startsWith('3d/') ||
          normalized == 'metadata/ipad-studio.json' ||
          normalized == 'metadata/model_settings.config' ||
          normalized == 'metadata/project_settings.config' ||
          normalized == 'metadata/slice_info.config') {
        return true;
      }
    }
    return false;
  }

  /// Extracts entry paths from ZIP32, data-descriptor, and ZIP64 archives
  /// without decompressing entry payloads.
  static List<String> _readZipEntryNames(Uint8List bytes) {
    final names = <String>[];
    final data = ByteData.sublistView(bytes);

    // 1. Locate End of Central Directory (PK\x05\x06) near the tail.
    if (bytes.length >= 22) {
      final minPos = math.max(0, bytes.length - 65557);
      var eocd = -1;
      for (var i = bytes.length - 22; i >= minPos; i--) {
        if (bytes[i] == 0x50 &&
            bytes[i + 1] == 0x4B &&
            bytes[i + 2] == 0x05 &&
            bytes[i + 3] == 0x06) {
          eocd = i;
          break;
        }
      }

      if (eocd >= 0) {
        var cdSize = data.getUint32(eocd + 12, Endian.little);
        var cdOffset = data.getUint32(eocd + 16, Endian.little);

        // Handle ZIP64 archives (used by OrcaSlicer / Bambu Studio 3MF writer).
        if ((cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) && eocd >= 20) {
          final loc = eocd - 20;
          if (bytes[loc] == 0x50 &&
              bytes[loc + 1] == 0x4B &&
              bytes[loc + 2] == 0x06 &&
              bytes[loc + 3] == 0x07) {
            final zip64EocdOffset = _readUint64(data, loc + 8);
            if (zip64EocdOffset >= 0 &&
                zip64EocdOffset + 56 <= bytes.length &&
                bytes[zip64EocdOffset] == 0x50 &&
                bytes[zip64EocdOffset + 1] == 0x4B &&
                bytes[zip64EocdOffset + 2] == 0x06 &&
                bytes[zip64EocdOffset + 3] == 0x06) {
              cdSize = _readUint64(data, zip64EocdOffset + 40);
              cdOffset = _readUint64(data, zip64EocdOffset + 48);
            }
          }
        }

        if (cdOffset >= 0 &&
            cdSize > 0 &&
            cdOffset < bytes.length &&
            cdOffset + cdSize <= bytes.length) {
          var pos = cdOffset;
          final end = cdOffset + cdSize;
          var guard = 0;
          while (pos + 46 <= end && guard++ < 4096) {
            if (bytes[pos] != 0x50 ||
                bytes[pos + 1] != 0x4B ||
                bytes[pos + 2] != 0x01 ||
                bytes[pos + 3] != 0x02) {
              break;
            }
            final nameLen = data.getUint16(pos + 28, Endian.little);
            final extraLen = data.getUint16(pos + 30, Endian.little);
            final commentLen = data.getUint16(pos + 32, Endian.little);
            final next = pos + 46 + nameLen + extraLen + commentLen;
            if (pos + 46 + nameLen > end || next <= pos) break;
            names.add(
              utf8.decode(
                bytes.sublist(pos + 46, pos + 46 + nameLen),
                allowMalformed: true,
              ),
            );
            pos = next;
          }
          if (names.isNotEmpty) return names;
        }
      }
    }

    // 2. Fallback: walk local file headers if EOCD was absent or truncated.
    var pos = 0;
    var guard = 0;
    while (pos + 30 <= bytes.length && guard++ < 128) {
      if (bytes[pos] != 0x50 ||
          bytes[pos + 1] != 0x4B ||
          bytes[pos + 2] != 0x03 ||
          bytes[pos + 3] != 0x04) {
        break;
      }
      final flags = data.getUint16(pos + 6, Endian.little);
      final compSize = data.getUint32(pos + 18, Endian.little);
      final nameLen = data.getUint16(pos + 26, Endian.little);
      final extraLen = data.getUint16(pos + 28, Endian.little);
      if (pos + 30 + nameLen > bytes.length) break;
      names.add(
        utf8.decode(
          bytes.sublist(pos + 30, pos + 30 + nameLen),
          allowMalformed: true,
        ),
      );
      // If data descriptor bit is set or ZIP64 size sentinel, stop walking.
      if ((flags & 0x08) != 0 || compSize == 0xFFFFFFFF) break;
      final next = pos + 30 + nameLen + extraLen + compSize;
      if (next <= pos || next > bytes.length) break;
      pos = next;
    }

    return names;
  }

  static int _readUint64(ByteData data, int offset) {
    final lo = data.getUint32(offset, Endian.little);
    final hi = data.getUint32(offset + 4, Endian.little);
    if (hi > 0x001FFFFF) return -1;
    return lo + hi * 0x100000000;
  }

  static String? _sniffNonZipBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;

    // Binary STL: 80-byte header + uint32 triangle count + 50 bytes/triangle.
    if (bytes.length >= 84) {
      final count = ByteData.sublistView(bytes).getUint32(80, Endian.little);
      if (count > 0 && 84 + count * 50 == bytes.length) {
        return 'stl';
      }
    }

    final headLen = math.min(bytes.length, 4096);
    final head = utf8.decode(
      bytes.sublist(0, headLen),
      allowMalformed: true,
    );
    final trimmed = head.trimLeft();
    final lower = trimmed.toLowerCase();

    if (lower.startsWith('iso-10303-21;')) {
      return 'step';
    }
    if (lower.startsWith('<svg') ||
        (lower.startsWith('<?xml') && lower.contains('<svg'))) {
      return 'svg';
    }
    if (lower.startsWith('<amf') ||
        (lower.startsWith('<?xml') && lower.contains('<amf'))) {
      return 'amf';
    }
    if (lower.startsWith('solid') &&
        lower.contains('facet') &&
        lower.contains('vertex')) {
      return 'stl';
    }

    var hasVertex = false;
    var hasObjMeta = false;
    for (final line in const LineSplitter().convert(trimmed)) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      if (RegExp(r'^v\s+[-+\d.]+\s+[-+\d.]+\s+[-+\d.]+').hasMatch(l)) {
        hasVertex = true;
      } else if (l.startsWith('f ') ||
          l.startsWith('vn ') ||
          l.startsWith('vt ') ||
          l.startsWith('o ') ||
          l.startsWith('g ') ||
          l.startsWith('mtllib ')) {
        hasObjMeta = true;
      }
      if (hasVertex && hasObjMeta) return 'obj';
    }
    if (hasVertex) return 'obj';

    return null;
  }
}
