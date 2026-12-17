import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/features/device/camera_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/platform/model_viewport.dart';
import 'package:plate_studio/services/bambu/ftp_tls.dart';
import 'package:plate_studio/services/bambu/lan.dart';

class _OfflineLan extends BambuLan {
  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async =>
      switch (request['operation']) {
        'connect' || 'cancel' || 'disconnect' => {},
        'poll' => {'connection': 'connected'},
        _ => throw StateError('Unexpected LAN operation'),
      };

  @override
  Future<PrinterSocket> openCameraSocket(int port) async =>
      throw StateError('Camera transport is disabled in this platform test');
}

class _OfflinePrinter extends PrinterController {
  final _lanApi = _OfflineLan();
  @override
  BambuLan get api => _lanApi;
}

void main() {
  testWidgets('ModelViewport mounts AndroidView on Android', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ModelViewport(
            scale: 1,
            rotation: 0,
            bed: 256,
            revision: 1,
            cameraReset: 0,
          ),
        ),
      ),
    );

    final view = tester.widget<AndroidView>(find.byType(AndroidView));
    expect(view.viewType, 'plate_studio/viewport');
    expect(find.byType(UiKitView), findsNothing);
  });

  testWidgets(
    'CameraPanel mounts AndroidView when live view starts on Android',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final printer = _OfflinePrinter();
      addTearDown(printer.dispose);
      await printer.connect(
        host: '192.0.2.1',
        serial: 'TESTPRINTER',
        code: 'testcode',
        printer: 'Bambu Lab A1',
      );
      try {
        expect(printer.printDestination?.serial, 'TESTPRINTER');
        expect(printer.cameraPassword, 'testcode');

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: CameraPanel(printer: printer)),
            ),
          ),
        );

        expect(find.byType(AndroidView), findsNothing);
        await tester.ensureVisible(find.text('Start live view'));
        await tester.tap(find.text('Start live view'));
        await tester.pump();

        final view = tester.widget<AndroidView>(find.byType(AndroidView));
        expect(view.viewType, 'plate_studio/camera');
        expect(view.creationParams, {'mode': 'jpeg', 'language': 'en'});
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await printer.disconnect();
      }
    },
  );

  for (final size in [
    const Size(1280, 800), // 10-inch Android tablet landscape
    const Size(800, 1280), // 10-inch Android tablet portrait
    const Size(1480, 925), // 11-inch Android tablet landscape
    const Size(1600, 1000), // 12.4-inch Android tablet landscape
  ]) {
    testWidgets(
      'Android tablet fits ${size.width} × ${size.height} with Bambu LAN',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final controller = StudioController();
        await tester.runAsync(controller.initialize);
        await tester.pumpWidget(PlateStudioApp(controller: controller));
        expect(find.text('Mobile Slicer'), findsOneWidget);
        expect(find.byType(AndroidView), findsOneWidget);

        await tester.tap(find.byTooltip('Example cube'));
        await tester.pumpAndSettle();
        expect(find.text('Calibration-cube.stl'), findsOneWidget);
        expect(tester.takeException(), isNull);

        controller.setTab(2);
        await tester.pumpAndSettle();
        expect(
          find.text('Bambu Lab LAN connection · Mobile Slicer'),
          findsOneWidget,
        );
        expect(find.text('Wi-Fi setup'), findsOneWidget);
        expect(
          find.text('Connect a printer on the same network'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('bambu-upload-gcode')), findsNothing);
        expect(find.text('Bambu Cloud'), findsNothing);
        expect(find.text('Sign in with Bambu Lab'), findsNothing);
        expect(find.textContaining('Android Keystore'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
