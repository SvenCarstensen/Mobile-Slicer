import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/printer_connection.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/services/portable_settings.dart';
import 'package:plate_studio/services/portable_fields.g.dart';
import 'package:plate_studio/services/remote_engine.dart';
import 'package:plate_studio/services/printer_connection_store.dart';
import 'package:plate_studio/services/user_presets.dart';
import 'package:plate_studio/services/work_files.dart';

class _Store extends PrinterConnectionStore {
  _Store() : super(File('unused'));
  bool locked = true;
  bool rejectWrite = false;
  Map<String, PrinterConnectionConfig> data = const {
    'previous': PrinterConnectionConfig(
      hostType: PrintHostType.octoprint,
      host: 'old.local',
    ),
  };
  @override
  Future<Map<String, PrinterConnectionConfig>> read() async {
    if (locked) throw StateError('unavailable');
    return data;
  }

  @override
  Future<void> write(Map<String, PrinterConnectionConfig> connections) async {
    if (rejectWrite) throw StateError('unavailable');
    data = Map.of(connections);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'server field identifiers must exactly match the reviewed client set',
    () {
      final catalog =
          jsonDecode(File('test/fixtures/core_fields.json').readAsStringSync())
              as Map<String, dynamic>;
      final approved = verifyProfileFields(catalog);
      expect(approved, equals(portableFields));
      expect(approved, contains('wall_loops'));
      expect(() => approved.add('token'), throwsUnsupportedError);
      for (final fields in [
        null,
        [],
        [...approved, 'printhost_apikey'],
        [...approved, 'wall_loops'],
        approved.skip(1).toList(),
        [1],
      ]) {
        expect(
          () => verifyProfileFields({'fields': fields}),
          throwsA(isA<RemoteEngineError>()),
        );
      }
    },
  );

  test('private desktop settings never round-trip into shared data', () {
    const unsafe = {
      'printhost_apikey': 'test-marker',
      'printhost_user': 'test-marker',
      'printhost_password': 'test-marker',
      'flashforge_serial_number': 'test-marker',
      'print_host_webui': 'test-marker',
      'printhost_cafile': 'test-marker',
      'print_host': 'test-marker',
      'notes': 'test-marker',
      'unknown_extra': 'test-marker',
      'wall_loops': '3',
    };
    expect(portableSettings({...unsafe, 'post_process': 'test-marker'}), {
      'wall_loops': '3',
    });
    expect(
      portableSettings({
        'layer_height': {'x': 'test-marker'},
      }),
      isEmpty,
    );
    final raw = <String, dynamic>{
      'name': 'Fine',
      'kind': 'process',
      'id': 'sample',
      'compatible': ['demo'],
      'config': unsafe,
      'extra': {'secret': 'test-marker'},
    };
    final json = UserPresets.encode([raw]);
    expect(json, isNot(contains('test-marker')));
    final incoming = UserPresets.decode(
      jsonEncode({
        'version': 1,
        'presets': [raw],
      }),
    );
    expect(incoming.single['config'], {'wall_loops': '3'});
    expect(incoming.single.containsKey('extra'), isFalse);
    expect(UserPresets.decode(json), incoming);
  });

  test(
    'session cleanup never deletes a user file or an active session',
    () async {
      final cache = await Directory.systemTemp.createTemp('work-files-test-');
      addTearDown(() => cache.delete(recursive: true));
      final owner = WorkFiles(cache: cache);
      final session = await owner.directory;
      final active = await File('${session.path}/example.gcode').create();
      final selected = await File('${cache.path}/user.gcode').create();
      final saved = await File(
        '${cache.path}/project-1765950000000000-1.3mf',
      ).create();
      final legacy = await File(
        '${cache.path}/plate-2-1765950000000000-5.gcode',
      ).create();
      await WorkFiles.cleanLegacy(cache);
      expect(legacy.existsSync(), isFalse);
      await owner.discard(selected.path);
      final other = WorkFiles(cache: cache);
      await other.directory;
      await other.discard(active.path);
      expect(active.existsSync(), isTrue);
      await owner.discard(active.path);
      expect(active.existsSync(), isFalse);
      await owner.close();
      await other.close();
      expect(session.existsSync(), isFalse);
      expect(selected.existsSync(), isTrue);
      expect(saved.existsSync(), isTrue);
    },
  );

  test(
    'protected settings retry a locked vault and publish only committed changes',
    () async {
      final store = _Store();
      final c = StudioController(connectionStore: store);
      addTearDown(c.dispose);
      await c.initialize();
      expect(c.error, contains('Unlock'));
      expect(c.baseProfile, isNotEmpty);
      const config = PrinterConnectionConfig(
        hostType: PrintHostType.bambuLan,
        host: 'new.local',
        serialNumber: 'TESTPRINTER',
        accessCode: 'testcode',
      );
      await c.savePrinterConnection(config);
      expect(c.activePrinterConnection, isNull);
      store.locked = false;
      await c.savePrinterConnection(config);
      expect(c.activePrinterConnection, config);
      expect(c.printerConnections, contains('previous'));
      store.rejectWrite = true;
      await c.clearPrinterConnection();
      expect(c.activePrinterConnection, config);
      expect(c.error, contains('securely'));
      store.rejectWrite = false;
      await Future.wait([
        c.clearPrinterConnection(),
        c.savePrinterConnection(config),
      ]);
      expect(store.data, c.printerConnections);
      expect(c.printerConnections, hasLength(2));
    },
  );
}
