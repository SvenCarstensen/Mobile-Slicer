import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/studio/slicing_server_preferences.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

const isolatedRemoteTest = bool.fromEnvironment('ISOLATED_REMOTE_TEST');

Future<Finder> revealSlicingSetting(
  WidgetTester tester,
  Finder target, {
  bool scrollUp = false,
}) async {
  final scrollable = find.descendant(
    of: find.byType(SlicingServerPreferences),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    ),
  );
  final visible = target.hitTestable();
  await tester.scrollUntilVisible(
    visible,
    scrollUp ? -120 : 120,
    scrollable: scrollable,
    maxScrolls: 12,
  );
  await tester.pumpAndSettle();
  expect(visible, findsOneWidget);
  return visible;
}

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
  expect(settings.useRemote, storeClient);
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
