import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';

const isolatedRemoteTest = bool.fromEnvironment('ISOLATED_REMOTE_TEST');

SlicingServerConfig remoteTestConfig() {
  const endpoint = String.fromEnvironment('REMOTE_TEST_URL');
  const token = String.fromEnvironment('REMOTE_TEST_TOKEN');
  expect(
    endpoint.isNotEmpty && token.isNotEmpty,
    isTrue,
    reason: 'Provide REMOTE_TEST_URL and REMOTE_TEST_TOKEN.',
  );
  return SlicingServerConfig.parse(
    endpoint: endpoint,
    token: token,
    allowInsecureHttp: endpoint.toLowerCase().startsWith('http://'),
  );
}

void expectBlankServerSettings(SlicingServerSettings settings) {
  expect(settings.storageUnavailable, isFalse);
  expect(
    settings.config == null,
    isTrue,
    reason:
        'This test requires a disposable installation with empty server settings.',
  );
  expect(settings.useRemote, Platform.isIOS);
}

Future<void> forgetTestServer(SlicingServerSettings settings) async {
  await settings.forget();
  final reloaded = SlicingServerSettings();
  try {
    await reloaded.load();
    expectBlankServerSettings(reloaded);
  } finally {
    reloaded.dispose();
  }
}
