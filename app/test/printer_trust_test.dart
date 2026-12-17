import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/services/bambu/printer_trust.dart';

void main() {
  final roots = File('assets/trust/bambu-roots.pem').readAsBytesSync();
  late Directory temp;
  late PrinterTrust trust;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('printer-trust-test-');
    trust = PrinterTrust(directory: () async => temp);
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    'setup is explicit and the cache is revalidated on every load',
    () async {
      await expectLater(trust.load(), throwsStateError);
      expect(temp.listSync(), isEmpty);
      await trust.install(
        Stream.fromIterable([roots.sublist(0, 500), roots.sublist(500)]),
      );
      final verified = await trust.load();
      expect(
        'BEGIN CERTIFICATE'.allMatches(ascii.decode(verified)),
        hasLength(3),
      );
      expect(PrinterTrust.verifiedRoots(verified), verified);
      final cache = temp.listSync().single as File;
      await cache.writeAsString('changed');
      await expectLater(trust.load(), throwsStateError);
      await trust.install(Stream.value(roots));
      expect(await trust.load(), verified);
    },
  );

  test(
    'rejects unknown, incomplete, duplicate, or oversized input without replacing trust',
    () async {
      await trust.install(Stream.value(roots));
      final verified = await trust.load();
      final corrupt = roots.toList();
      final start = ascii.decode(roots).indexOf('MI');
      expect(start, greaterThan(0));
      corrupt[start] = 65;
      for (final invalid in [
        <int>[],
        corrupt,
        roots.sublist(0, roots.length ~/ 2),
        [...roots, ...roots],
        [...roots, ...ascii.encode('unexpected trailing data')],
        List<int>.filled(PrinterTrust.maxBytes + 1, 0),
      ]) {
        await expectLater(
          trust.install(Stream.value(invalid)),
          throwsFormatException,
        );
        expect(await trust.load(), verified);
      }
    },
  );
}
