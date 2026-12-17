import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// Public CA fingerprints for printer connections only. No account, device
/// address, serial or access code is used to retrieve the public certificates.
class PrinterTrust {
  PrinterTrust({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  static final instance = PrinterTrust();
  final Future<Directory> Function() _directory;
  static const source =
      'https://raw.githubusercontent.com/bambulab/BambuStudio/'
      'cf1945fdbcd4b12545b6c32d6d1bc220a032834e/resources/cert/printer.cer';
  static const maxBytes = 64 * 1024;
  static const missing = 'Set up the printer certificates first.';
  static const _roots = {
    'e98f19578b3f124ace6b8a247ffeda52dc99c89fd4e7d20c82829977b7f33502',
    '1f99d846718c8d333ac319cb8e70919ab63236090fbadde909ba4a6f0867a683',
    '030bca81cece18b7eff3cfd2b75d09d3efca893bc069609e37fa04257fe4d840',
  };
  // The upstream file also contains two cross-certificates. Accept the file
  // with or without these entries, but never trust or cache them.
  static const _cross = {
    '3d13019b45a4fa8a6cb8dc0fd7becbb19bb2bf0c2fcb9434a9345fa58680da0b',
    'e898483224f9092f575d627433bb21ed9d125a77e3635b0da6fc18fe850a02d7',
  };

  static Uint8List verifiedRoots(List<int> data) {
    const invalid = FormatException('Unexpected printer certificates.');
    if (data.isEmpty || data.length > maxBytes) throw invalid;
    final text = ascii.decode(data);
    final pem = RegExp(
      r'-----BEGIN CERTIFICATE-----\s+([A-Za-z0-9+/][A-Za-z0-9+/=\s]*)-----END CERTIFICATE-----',
    );
    final seen = <String>{};
    final blocks = <String, String>{};
    var offset = 0;
    for (final m in pem.allMatches(text)) {
      if (text.substring(offset, m.start).trim().isNotEmpty) throw invalid;
      offset = m.end;
      final der = base64Decode(m[1]!.replaceAll(RegExp(r'\s'), ''));
      final hash = sha256.convert(der).toString();
      if (!seen.add(hash)) throw invalid;
      if (_cross.contains(hash)) continue;
      if (!_roots.contains(hash)) throw invalid;
      final lines = RegExp(
        '.{1,64}',
      ).allMatches(base64Encode(der)).map((m) => m[0]);
      blocks[hash] =
          '-----BEGIN CERTIFICATE-----\n${lines.join('\n')}\n-----END CERTIFICATE-----\n';
    }
    if (blocks.length != _roots.length ||
        text.substring(offset).trim().isNotEmpty) {
      throw invalid;
    }
    return ascii.encode(_roots.map((hash) => blocks[hash]!).join());
  }

  Future<File> _file() async =>
      File('${(await _directory()).path}/printer-roots-v1.pem');

  Future<Uint8List> load() async {
    try {
      final file = await _file();
      if (await file.length() <= maxBytes) {
        return verifiedRoots(await file.readAsBytes());
      }
    } on FileSystemException {
      // First use or inaccessible storage.
    } on FormatException {
      // A damaged cache requires the same explicit setup as first use.
    }
    throw StateError(missing);
  }

  Future<void> install(Stream<List<int>> sourceBytes) async {
    final bytes = BytesBuilder();
    await for (final chunk in sourceBytes) {
      if (chunk.length > maxBytes - bytes.length) {
        throw const FormatException('Printer certificate file is too large.');
      }
      bytes.add(chunk);
    }
    final roots = verifiedRoots(bytes.takeBytes());
    final target = await _file();
    final work = await target.parent.createTemp('roots-');
    try {
      final incoming = File('${work.path}/verified.pem');
      await incoming.writeAsBytes(roots, flush: true);
      await incoming.rename(target.path);
    } finally {
      await work.delete(recursive: true);
    }
  }

  Future<void> download() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(source));
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok ||
          response.contentLength > maxBytes) {
        throw const HttpException('Public certificates unavailable.');
      }
      await install(response.timeout(const Duration(seconds: 15)));
    } finally {
      client.close(force: true);
    }
  }
}
