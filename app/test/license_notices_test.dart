import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/main.dart' as app;

void main() {
  testWidgets('app startup registers the complete characters Unicode notice', (
    tester,
  ) async {
    LicenseRegistry.reset();
    addTearDown(LicenseRegistry.reset);

    final entry =
        await tester.runAsync(() async {
              await app.main();
              return LicenseRegistry.licenses.firstWhere(
                (entry) => entry.packages.contains('characters Unicode data'),
              );
            })
            as LicenseEntryWithLineBreaks;

    // The pinned characters 1.4.1 notice is under third_party/Unicode_Consortium.
    expect(
      sha256.convert(utf8.encode(entry.text)).toString(),
      'f5062c9a188d81dfe66b56db4182dcf9e4b17c0d9b0d311a8e20b3a1b075c443',
    );
  });
}
