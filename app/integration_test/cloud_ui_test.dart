import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/features/device/cloud_controller.dart';

// Opt-in: opens the real official login page without entering credentials.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('native cloud session round trip', (tester) async {
    // Never overwrite an existing account when a developer reuses this bundle.
    if (await CloudController.mobile.invokeMethod<String>('secureRead') !=
        null) {
      markTestSkipped('Existing account is preserved');
      return;
    }
    const fixture =
        '{"accessToken":"local-fixture","refreshToken":"local-refresh"}';
    try {
      await CloudController.mobile.invokeMethod<void>('secureWrite', fixture);
      expect(
        await CloudController.mobile.invokeMethod<String>('secureRead'),
        fixture,
      );
    } finally {
      await CloudController.mobile.invokeMethod<void>('secureDelete');
    }
    expect(
      await CloudController.mobile.invokeMethod<String>('secureRead'),
      isNull,
    );
  }, skip: !const bool.fromEnvironment('ISOLATED_SECURITY_STORAGE_TEST'));
  testWidgets('official login window can open and cancel', (tester) async {
    final c = StudioController();
    await c.initialize();
    await tester.pumpWidget(PlateStudioApp(controller: c));
    await tester.pumpAndSettle();
    c.setTab(2);
    await tester.pumpAndSettle();
    final login = c.cloud.login();
    await Future<void>.delayed(const Duration(seconds: 15));
    debugPrint('CAPTURE_NATIVE:cloud-login');
    await Future<void>.delayed(const Duration(seconds: 4));
    await CloudController.mobile.invokeMethod<void>('cloudFinish');
    await login;
    await tester.pumpAndSettle();
    expect(c.cloud.busy, false);
    expect(c.cloud.error, isNull);
  }, skip: !const bool.fromEnvironment('LIVE_LOGIN_PAGE'));
}
