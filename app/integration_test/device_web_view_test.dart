import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/platform/device_web_view.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('embedded device browser navigates and reloads a local host', (
    tester,
  ) async {
    final paths = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      paths.add(request.uri.path);
      request.response.headers.contentType = ContentType.html;
      request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      request.response.write('<html><body>Offline test</body></html>');
      await request.response.close();
    });
    final host = '127.0.0.1:${server.port}';
    final field = find.byKey(const Key('device-webview-url-field'));
    Future<void> waitFor(String path, int count) async {
      final timer = Stopwatch()..start();
      while (timer.elapsed < const Duration(seconds: 10)) {
        await tester.pump(const Duration(milliseconds: 50));
        // The loopback server can respond before Android posts the native
        // navigation callbacks. Require the browser's URL as well as the request.
        if (paths.where((p) => p == path).length >= count &&
            tester.widget<TextField>(field).controller!.text ==
                'http://$host$path' &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          return;
        }
      }
      fail('Expected $count requests to $path and a finished load. Saw $paths');
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeviceWebView(
            url: 'http://$host/start',
            title: 'Local printer',
          ),
        ),
      ),
    );
    await waitFor('/start', 1);
    await tester.enterText(field, '$host/status');
    await tester.tap(find.byTooltip('Open URL'));
    await waitFor('/status', 1);
    expect(
      tester.widget<TextField>(field).controller!.text,
      'http://$host/status',
    );
    await tester.tap(find.byTooltip('Reload'));
    await waitFor('/status', 2);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
