import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/bambu/lan.dart';
import 'package:plate_studio/services/workspace_engine.dart';

class _RecordingLan extends BambuLan {
  final operations = <String>[];
  final uploads = <(String, String, String)>[];

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    final operation = request['operation'] as String;
    operations.add(operation);
    if (operation != 'upload') {
      throw StateError('Unexpected LAN operation: $operation');
    }
    final file = File(request['path'] as String);
    uploads.add((
      file.uri.pathSegments.last,
      request['name'] as String,
      await file.readAsString(),
    ));
    return {'remote': request['name']};
  }
}

class _ConnectedLan extends PrinterController {
  final _RecordingLan recorder = _RecordingLan();

  @override
  _RecordingLan get api => recorder;

  @override
  LanPrintDestination? get printDestination =>
      connected ? (host: '192.0.2.7', serial: 'TESTLAN', session: 1) : null;
}

class _FixturePreview extends WorkspaceEngine {
  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    expect(request['operation'], 'preview');
    await File(
      request['output'] as String,
    ).writeAsString('{"layers":[],"seconds":0,"segments":0}');
    return {};
  }
}

class _Studio extends StudioController {
  _Studio() : super(workspaceEngine: _FixturePreview());

  final _ConnectedLan printerDouble = _ConnectedLan();

  @override
  _ConnectedLan get network => printerDouble;
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 25));
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 250));
      return;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail('Timed out waiting for the G-code workflow');
}

void main() {
  testWidgets(
    'Bambu workspace sends imported G-code only after both confirmations',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 1024);
      addTearDown(tester.view.reset);
      final directory = Directory.systemTemp.createTempSync(
        'studio-gcode-send-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => directory.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
      final studio = _Studio();
      studio.network
        ..model = studio.printer.label
        ..state = {'connection': 'connected'};
      const gcode = '; fixture part\nG90\n';
      final source = File('${directory.path}/fixture.gcode')
        ..writeAsStringSync(gcode);
      await tester.runAsync(() => studio.importGcodeFile(XFile(source.path)));
      expect(studio.hasImportedGcode, isTrue);
      await tester.pumpWidget(PlateStudioApp(controller: studio));
      await tester.pumpAndSettle();

      final workspaceSend = find.byKey(const Key('topbar-print-button'));
      expect(
        find.descendant(of: workspaceSend, matching: find.text('Send G-code')),
        findsOneWidget,
      );
      await tester.runAsync(() => tester.tap(workspaceSend));
      final details = find.byKey(const Key('print-confirm-dialog'));
      await _waitFor(tester, () => details.evaluate().isNotEmpty);
      expect(find.text('Review G-code transfer'), findsOneWidget);
      expect(find.text('Bambu Lab LAN · 192.0.2.7 · TESTLAN'), findsOneWidget);
      expect(find.text('File: fixture.gcode'), findsOneWidget);
      expect(find.text('AMS filament mapping'), findsNothing);
      expect(find.text('Start print'), findsNothing);

      final imported = find.byKey(const Key('print-accept-imported'));
      final destination = find.byKey(const Key('print-accept-lan-destination'));
      final send = find.byKey(const Key('print-confirm-send'));
      VoidCallback? confirmation() =>
          tester.widget<FilledButton>(send).onPressed;
      expect(confirmation(), isNull);
      await tester.ensureVisible(destination);
      await tester.tap(destination);
      await tester.pumpAndSettle();
      expect(confirmation(), isNull);
      await tester.ensureVisible(imported);
      await tester.tap(imported);
      await tester.pumpAndSettle();
      expect(confirmation(), isNotNull);
      expect(studio.network.api.operations, isEmpty);

      await tester.runAsync(() => tester.tap(send));
      await _waitFor(
        tester,
        () => studio.network.api.uploads.isNotEmpty && !studio.busy,
      );
      expect(studio.network.api.operations, ['upload']);
      expect(studio.network.api.uploads, [
        ('job.gcode', 'fixture.gcode', gcode),
      ]);
    },
  );

  testWidgets('Bambu workspace does not offer a non-LAN transfer', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 768);
    addTearDown(tester.view.reset);
    final studio = _Studio()..output = '/fixture/part.gcode';
    studio.printerConnections = {
      studio.printer.id: const PrinterConnectionConfig(
        hostType: PrintHostType.octoprint,
        host: 'https://printer.example',
      ),
    };
    await tester.pumpWidget(PlateStudioApp(controller: studio));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('topbar-print-button')), findsNothing);
    expect(studio.network.api.operations, isEmpty);
  });
}
