import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/device/device_panel.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/bambu/lan.dart';
import 'package:plate_studio/services/printer_connection_store.dart';

const _printerHost = '192.168.11.20';
const _printerSerial = 'TESTSERIAL20';
const _printerCode = 'AbTest20';
const _otherHost = '192.168.11.21';
const _otherSerial = 'TESTSERIAL21';
const _otherCode = 'AbTest21';
const _x2d = 'Bambu Lab X2D';
const _secureSaveError =
    'Could not securely update printer settings. Unlock your device and retry.';

class _RecordingBambuLan extends BambuLan {
  final connections = <Map<String, Object?>>[];
  Future<void>? pendingAuthentication;
  bool rejectLogin = false;

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    switch (request['operation']) {
      case 'connect':
        connections.add(Map.of(request));
        await pendingAuthentication;
        if (rejectLogin) throw StateError('Test authentication rejected');
        return {};
      case 'poll':
        return {'connection': 'connected'};
      case 'cancel':
      case 'disconnect':
        return {};
      default:
        throw StateError('Unexpected LAN operation: ${request['operation']}');
    }
  }
}

class _LanPrinter extends PrinterController {
  final _api = _RecordingBambuLan();

  @override
  _RecordingBambuLan get api => _api;
}

class _LanStudio extends StudioController {
  _LanStudio({
    required super.connectionStore,
    required PrinterProfile profile,
  }) {
    printer = profile;
  }

  final _network = _LanPrinter();

  @override
  _LanPrinter get network => _network;
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

final _model = find.byType(DropdownButtonFormField<String>);
final _remember = find.byType(Checkbox);
final _forget = find.text('Forget remembered printer');

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  fail('Timed out waiting for the Device connection or protected storage');
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.runAsync(() => tester.tap(target));
  await tester.pump();
}

Future<void> _enter(WidgetTester tester, String label, String value) async {
  final field = _field(label);
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
}

Future<void> _enterAddress(
  WidgetTester tester, {
  String host = _printerHost,
  String serial = _printerSerial,
  String code = _printerCode,
}) async {
  await _enter(tester, 'IP address', host);
  await _enter(tester, 'Serial number', serial);
  await _enter(tester, 'LAN access code', code);
}

String _fieldValue(WidgetTester tester, String label) => tester
    .widget<EditableText>(
      find.descendant(of: _field(label), matching: find.byType(EditableText)),
    )
    .controller
    .text;

void _expectAddress(
  WidgetTester tester, {
  String host = _printerHost,
  String serial = _printerSerial,
  String code = _printerCode,
}) {
  expect(_fieldValue(tester, 'IP address'), host);
  expect(_fieldValue(tester, 'Serial number'), serial);
  expect(_fieldValue(tester, 'LAN access code'), code);
  expect(
    tester.widget<TextField>(_field('LAN access code')).obscureText,
    isTrue,
  );
}

Future<void> _mount(
  WidgetTester tester,
  _LanStudio studio, {
  bool standalone = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: DevicePanel(
          key: ObjectKey(studio),
          studio: studio,
          standaloneLan: standalone,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _selectModel(WidgetTester tester, String model) async {
  await _tap(tester, _model);
  await tester.pump(const Duration(milliseconds: 350));
  final option = find.text(model).last;
  await _tap(tester, option);
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const mobile = MethodChannel('plate_studio/mobile');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late File legacy;
  late int writes;
  late bool rejectWrite;
  String? secured;
  Completer<void>? readBarrier;

  setUp(() {
    secured = null;
    writes = 0;
    rejectWrite = false;
    readBarrier = null;
    final directory = Directory.systemTemp.createTempSync(
      'device-lan-remember-',
    );
    legacy = File('${directory.path}/printer-connections.json');
    addTearDown(() => directory.deleteSync(recursive: true));
    messenger.setMockMethodCallHandler(mobile, (call) async {
      switch (call.method) {
        case 'printerConnectionsRead':
          await readBarrier?.future;
          return secured;
        case 'printerConnectionsWrite':
          writes++;
          if (rejectWrite) throw PlatformException(code: 'printerStorage');
          secured = call.arguments as String;
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(mobile, null));
  });

  Future<_LanStudio> newStudio(
    WidgetTester tester, {
    PrinterProfile profile = PrinterProfile.p1s,
  }) async {
    tester.view.physicalSize = const Size(1024, 1950);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final studio = (await tester.runAsync(
      () async => _LanStudio(
        connectionStore: PrinterConnectionStore(legacy),
        profile: profile,
      ),
    ))!;
    addTearDown(studio.dispose);
    return studio;
  }

  Future<void> start(
    WidgetTester tester,
    _LanStudio studio, {
    bool standalone = false,
  }) async {
    await tester.runAsync(studio.loadPrinterConnections);
    await _mount(tester, studio, standalone: standalone);
  }

  for (final standalone in [false, true]) {
    final scope = standalone ? 'Standalone Device' : 'Profile Device';
    testWidgets('$scope fits the remember control on a narrow screen', (
      tester,
    ) async {
      final studio = await newStudio(tester);
      tester.view.physicalSize = const Size(320, 568);
      await start(tester, studio, standalone: standalone);
      final label = find.text('Remember printer');
      await tester.dragUntilVisible(
        label,
        find.byType(ListView),
        const Offset(0, -180),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(label);
      await tester.pump();
      expect(tester.widget<Checkbox>(_remember).value, isFalse);
    });

    testWidgets(
      '$scope restores its authenticated connection after a restart',
      (tester) async {
        final studio = await newStudio(tester);
        await start(tester, studio, standalone: standalone);
        if (standalone) {
          await _enter(tester, 'Printer model', 'x2d');
        } else {
          await _selectModel(tester, _x2d);
        }
        await _enterAddress(tester);
        expect(tester.widget<Checkbox>(_remember).value, isTrue);

        final login = Completer<void>();
        studio.network.api.pendingAuthentication = login.future;
        await _tap(tester, find.text('Connect'));
        expect(studio.network.api.connections.single, {
          'operation': 'connect',
          'host': _printerHost,
          'serial': _printerSerial,
          'code': _printerCode,
          'model': standalone ? 'X2D' : _x2d,
        });
        expect(writes, 0);
        expect(studio.network.printDestination, isNull);
        login.complete();
        final key = standalone ? null : studio.printer.id;
        await _pumpUntil(
          tester,
          () => studio.rememberedBambuLanConnection(key) != null,
        );
        expect(studio.network.connected, isTrue);
        expect(writes, 1);
        expect(legacy.existsSync(), isFalse);
        expect(File('${legacy.path}.partial').existsSync(), isFalse);

        await _tap(tester, find.text('Disconnect'));
        final restarted = await newStudio(tester);
        await start(tester, restarted, standalone: standalone);
        _expectAddress(tester);
        if (standalone) {
          expect(_fieldValue(tester, 'Printer model'), 'X2D');
        } else {
          expect(tester.state<FormFieldState<String>>(_model).value, _x2d);
        }
        expect(_remember, findsOneWidget);
        expect(_forget, findsOneWidget);
        expect(restarted.network.api.connections, isEmpty);
        expect(restarted.network.printDestination, isNull);
        expect(restarted.activePrinterConnection, isNull);
        restarted.output = (File(
          '${legacy.parent.path}/fixture.gcode',
        )..writeAsStringSync('; fixture')).path;
        expect(restarted.canPrintToNetwork, isFalse);
        expect(await tester.runAsync(restarted.preparePrintJob), isNull);

        final scoped = await newStudio(tester);
        await start(tester, scoped, standalone: !standalone);
        _expectAddress(tester, host: '', serial: '', code: '');
        expect(_forget, findsNothing);

        if (standalone) {
          await _mount(tester, restarted, standalone: true);
          await _tap(tester, _forget);
          await _pumpUntil(
            tester,
            () => restarted.rememberedBambuLanConnection(null) == null,
          );
          _expectAddress(tester, host: '', serial: '', code: '');
          expect(_fieldValue(tester, 'Printer model'), '');
          expect(secured, isNot(contains(_printerCode)));
        }
      },
    );
  }

  testWidgets('A rejected login leaves the last authenticated setup intact', (
    tester,
  ) async {
    final studio = await newStudio(tester);
    await start(tester, studio, standalone: true);
    await _enter(tester, 'Printer model', 'X2D');
    await _enterAddress(tester);
    await _tap(tester, find.text('Connect'));
    await _pumpUntil(
      tester,
      () => studio.rememberedBambuLanConnection(null) != null,
    );
    await _tap(tester, find.text('Disconnect'));
    final saved = secured;

    studio.network.api.rejectLogin = true;
    await _enter(tester, 'Printer model', 'P2S');
    await _enter(tester, 'IP address', _otherHost);
    await _enter(tester, 'Serial number', _otherSerial);
    expect(_fieldValue(tester, 'LAN access code'), isEmpty);
    await _enter(tester, 'LAN access code', _otherCode);
    await _tap(tester, find.text('Connect'));
    await _pumpUntil(tester, () => studio.network.error != null);
    expect(studio.network.printDestination, isNull);
    expect(writes, 1);
    expect(secured, saved);

    final restarted = await newStudio(tester);
    await start(tester, restarted, standalone: true);
    _expectAddress(tester);
    expect(_fieldValue(tester, 'Printer model'), 'X2D');
  });

  testWidgets('Turning off Remember printer keeps the setup session-only', (
    tester,
  ) async {
    final studio = await newStudio(tester);
    await start(tester, studio, standalone: true);
    await _enter(tester, 'Printer model', 'X2D');
    await _enterAddress(tester);
    await _tap(tester, find.text('Remember printer'));
    expect(tester.widget<Checkbox>(_remember).value, isFalse);
    await _tap(tester, find.text('Connect'));
    expect(studio.network.printDestination?.serial, _printerSerial);
    expect(studio.network.printDestination?.host, _printerHost);
    expect(writes, 0);
    expect(secured, isNull);

    await _tap(tester, find.text('Disconnect'));
    final restarted = await newStudio(tester);
    await start(tester, restarted, standalone: true);
    _expectAddress(tester, host: '', serial: '', code: '');
    expect(_fieldValue(tester, 'Printer model'), '');
    expect(_forget, findsNothing);
  });

  testWidgets(
    'Forgetting a Device setup leaves explicit Wi-Fi and other profiles intact',
    (tester) async {
      const explicit = PrinterConnectionConfig(
        hostType: PrintHostType.bambuLan,
        host: _otherHost,
        serialNumber: _otherSerial,
        accessCode: _otherCode,
      );
      secured = PrinterConnectionStore.encode({
        PrinterProfile.p1s.id: explicit,
      });
      final studio = await newStudio(tester);
      await start(tester, studio);
      _expectAddress(
        tester,
        host: _otherHost,
        serial: _otherSerial,
        code: _otherCode,
      );
      await _enterAddress(tester);
      await _tap(tester, find.text('Connect'));
      await _pumpUntil(
        tester,
        () => studio.rememberedBambuLanConnection(studio.printer.id) != null,
      );
      expect(studio.activePrinterConnection?.host, _otherHost);
      await _tap(tester, find.text('Disconnect'));

      final otherProfile = await newStudio(tester, profile: PrinterProfile.a1);
      await start(tester, otherProfile);
      _expectAddress(tester, host: '', serial: '', code: '');
      expect(_forget, findsNothing);
      await _enterAddress(
        tester,
        host: _otherHost,
        serial: _otherSerial,
        code: _otherCode,
      );
      await _tap(tester, find.text('Connect'));
      await _pumpUntil(
        tester,
        () =>
            otherProfile.rememberedBambuLanConnection(
              otherProfile.printer.id,
            ) !=
            null,
      );
      await _tap(tester, find.text('Disconnect'));

      final restarted = await newStudio(tester);
      await start(tester, restarted);
      _expectAddress(tester);
      await _tap(tester, _forget);
      await _pumpUntil(
        tester,
        () =>
            restarted.rememberedBambuLanConnection(restarted.printer.id) ==
            null,
      );
      expect(restarted.activePrinterConnection?.host, _otherHost);
      expect(
        restarted.rememberedBambuLanConnection(PrinterProfile.a1.id)?.host,
        _otherHost,
      );

      final afterForget = await newStudio(tester);
      await start(tester, afterForget);
      _expectAddress(
        tester,
        host: _otherHost,
        serial: _otherSerial,
        code: _otherCode,
      );
      expect(_forget, findsNothing);
      expect(secured, isNot(contains(_printerCode)));
    },
  );

  testWidgets('Secure write failure leaves the live connection usable', (
    tester,
  ) async {
    final studio = await newStudio(tester);
    await start(tester, studio, standalone: true);
    await _enter(tester, 'Printer model', 'X2D');
    await _enterAddress(tester);
    rejectWrite = true;
    await _tap(tester, find.text('Connect'));
    await _pumpUntil(tester, () => studio.error == _secureSaveError);
    expect(find.text(_secureSaveError), findsOneWidget);
    expect(studio.network.printDestination?.host, _printerHost);
    expect(secured, isNull);
    expect(studio.rememberedBambuLanConnection(null), isNull);
    expect(legacy.existsSync(), isFalse);
    await _tap(tester, find.text('Disconnect'));
  });

  testWidgets(
    'The Device form waits for the protected restore before accepting input',
    (tester) async {
      secured = PrinterConnectionStore.encode({
        PrinterProfile.p1s.id: const PrinterConnectionConfig(
          hostType: PrintHostType.bambuLan,
          host: _printerHost,
          serialNumber: _printerSerial,
          accessCode: _printerCode,
        ),
      });
      final studio = await newStudio(tester);
      readBarrier = Completer<void>();
      late Future<void> loading;
      await tester.runAsync(() async {
        loading = studio.loadPrinterConnections();
      });
      await _mount(tester, studio);
      expect(tester.widget<TextField>(_field('IP address')).enabled, isFalse);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Connect'))
            .onPressed,
        isNull,
      );

      readBarrier!.complete();
      await tester.runAsync(() => loading);
      await tester.pump();
      _expectAddress(tester);
      expect(tester.widget<TextField>(_field('IP address')).enabled, isTrue);
      await _enter(tester, 'IP address', _otherHost);
      expect(_fieldValue(tester, 'IP address'), _otherHost);
    },
  );
}
