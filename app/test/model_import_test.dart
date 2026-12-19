import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart' show Size, SnackBar, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/model_file_format.dart';
import 'package:plate_studio/domain/print_settings.dart';
import 'package:plate_studio/domain/scene.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';
import 'package:plate_studio/main.dart';
import 'package:plate_studio/services/workspace_engine.dart';

/// Builds a valid uncompressed ZIP32 archive containing [entries].
Uint8List _buildZip(Map<String, Uint8List> entries, {bool zip64 = false}) {
  final out = BytesBuilder();
  final central = BytesBuilder();
  var entryCount = 0;

  for (final e in entries.entries) {
    final nameBytes = utf8.encode(e.key);
    final payload = e.value;
    final localOffset = out.length;

    final lfh = ByteData(30);
    lfh.setUint32(0, 0x04034B50, Endian.little); // PK\x03\x04
    lfh.setUint16(4, 20, Endian.little); // version needed
    lfh.setUint16(6, 0, Endian.little); // flags
    lfh.setUint16(8, 0, Endian.little); // store (uncompressed)
    lfh.setUint32(18, payload.length, Endian.little);
    lfh.setUint32(22, payload.length, Endian.little);
    lfh.setUint16(26, nameBytes.length, Endian.little);
    lfh.setUint16(28, 0, Endian.little);
    out.add(lfh.buffer.asUint8List());
    out.add(nameBytes);
    out.add(payload);

    final cdfh = ByteData(46);
    cdfh.setUint32(0, 0x02014B50, Endian.little); // PK\x01\x02
    cdfh.setUint16(4, 20, Endian.little);
    cdfh.setUint16(6, 20, Endian.little);
    cdfh.setUint32(20, payload.length, Endian.little);
    cdfh.setUint32(24, payload.length, Endian.little);
    cdfh.setUint16(28, nameBytes.length, Endian.little);
    cdfh.setUint32(42, localOffset, Endian.little);
    central.add(cdfh.buffer.asUint8List());
    central.add(nameBytes);
    entryCount++;
  }

  final cdOffset = out.length;
  final cdBytes = central.toBytes();
  out.add(cdBytes);

  if (zip64) {
    final zip64EocdOffset = out.length;
    final z64 = ByteData(56);
    z64.setUint32(0, 0x06064B50, Endian.little); // PK\x06\x06
    z64.setUint32(4, 44, Endian.little); // remaining size
    z64.setUint16(12, 45, Endian.little);
    z64.setUint16(14, 45, Endian.little);
    z64.setUint32(24, entryCount, Endian.little);
    z64.setUint32(32, entryCount, Endian.little);
    z64.setUint32(40, cdBytes.length, Endian.little);
    z64.setUint32(48, cdOffset, Endian.little);
    out.add(z64.buffer.asUint8List());

    final loc = ByteData(20);
    loc.setUint32(0, 0x07064B50, Endian.little); // PK\x06\x07
    loc.setUint32(8, zip64EocdOffset, Endian.little);
    loc.setUint32(16, 1, Endian.little);
    out.add(loc.buffer.asUint8List());
  }

  final eocd = ByteData(22);
  eocd.setUint32(0, 0x06054B50, Endian.little); // PK\x05\x06
  eocd.setUint16(8, entryCount, Endian.little);
  eocd.setUint16(10, entryCount, Endian.little);
  eocd.setUint32(12, zip64 ? 0xFFFFFFFF : cdBytes.length, Endian.little);
  eocd.setUint32(16, zip64 ? 0xFFFFFFFF : cdOffset, Endian.little);
  out.add(eocd.buffer.asUint8List());
  return out.toBytes();
}

Uint8List _sample3mfZip({bool zip64 = false}) => _buildZip({
  '[Content_Types].xml': Uint8List.fromList(utf8.encode('<Types/>')),
  '3D/3dmodel.model': Uint8List.fromList(utf8.encode('<model/>')),
}, zip64: zip64);

class _FakeWorkspaceEngine extends WorkspaceEngine {
  final Future<Map<String, dynamic>> Function(Map<String, Object?> request)
  handler;
  final List<Map<String, Object?>> calls = [];

  _FakeWorkspaceEngine(this.handler);

  @override
  Future<Map<String, dynamic>> call(Map<String, Object?> request) async {
    calls.add(request);
    return handler(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ModelFileFormat.detect', () {
    test(
      'identifies 3MF ZIP even when Android rewrote extension to .bin or .zip',
      () {
        final bytes = _sample3mfZip();
        final asBin = ModelFileFormat.detect(
          bytes: bytes,
          name: 'benchy.bin',
          path: '/data/user/0/app/cache/uuid/benchy.bin',
          mimeType: 'application/octet-stream',
        );
        expect(asBin, isNotNull);
        expect(asBin!.extension, '3mf');
        expect(asBin.is3mf, isTrue);
        expect(asBin.displayName, 'benchy.3mf');
        expect(asBin.baseName, 'benchy');

        final asZip = ModelFileFormat.detect(
          bytes: bytes,
          name: 'plate.gcode.zip',
          mimeType: 'application/zip',
        );
        expect(asZip, isNotNull);
        expect(asZip!.extension, '3mf');
        expect(asZip.displayName, 'plate.gcode.3mf');
        expect(asZip.baseName, 'plate');
      },
    );

    test('identifies ZIP64 3MF archives written by OrcaSlicer/Bambu Studio', () {
      final bytes = _sample3mfZip(zip64: true);
      final detected = ModelFileFormat.detect(
        bytes: bytes,
        name: 'msf%3A10000042.bin',
        mimeType: 'application/octet-stream',
      );
      expect(detected, isNotNull);
      expect(detected!.extension, '3mf');
      expect(detected.is3mf, isTrue);
    });

    test('rejects regular non-3MF ZIP files (e.g. DOCX or plain archives)', () {
      final docx = _buildZip({
        '[Content_Types].xml': Uint8List.fromList(utf8.encode('<Types/>')),
        'word/document.xml': Uint8List.fromList(utf8.encode('<document/>')),
      });
      expect(
        ModelFileFormat.detect(
          bytes: docx,
          name: 'notes.zip',
          mimeType: 'application/zip',
        ),
        isNull,
      );
    });

    test('sniffs binary STL, ASCII STL, STEP, SVG, AMF, and OBJ when mangled', () {
      final binStl = binaryStl(MeshData.demo().vertices);
      final dBin = ModelFileFormat.detect(
        bytes: binStl,
        name: 'cube.bin',
        mimeType: 'application/octet-stream',
      );
      expect(dBin?.extension, 'stl');
      expect(dBin?.displayName, 'cube.stl');

      final asciiStl = Uint8List.fromList(
        utf8.encode(
          'solid box\nfacet normal 0 0 1\nouter loop\n'
          'vertex 0 0 0\nvertex 1 0 0\nvertex 0 1 0\n'
          'endloop\nendfacet\nendsolid box\n',
        ),
      );
      expect(
        ModelFileFormat.detect(bytes: asciiStl, name: 'box.txt')?.extension,
        'stl',
      );

      final step = Uint8List.fromList(utf8.encode('ISO-10303-21;\nHEADER;\n'));
      expect(
        ModelFileFormat.detect(bytes: step, name: 'part.bin')?.extension,
        'step',
      );

      final svg = Uint8List.fromList(
        utf8.encode('<?xml version="1.0"?><svg width="10" height="10"></svg>'),
      );
      expect(
        ModelFileFormat.detect(bytes: svg, name: 'logo.xml')?.extension,
        'svg',
      );

      final amf = Uint8List.fromList(
        utf8.encode('<?xml version="1.0"?><amf unit="millimeter"></amf>'),
      );
      expect(
        ModelFileFormat.detect(bytes: amf, name: 'part.xml')?.extension,
        'amf',
      );

      final obj = Uint8List.fromList(
        utf8.encode('v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n'),
      );
      expect(
        ModelFileFormat.detect(bytes: obj, name: 'mesh.txt')?.extension,
        'obj',
      );
    });

    test('handles uppercase extensions and OS duplicate suffixes', () {
      final detected = ModelFileFormat.detect(
        bytes: Uint8List(0),
        name: 'My Part.3MF (1)',
      );
      expect(detected?.extension, '3mf');
      expect(detected?.displayName, 'My Part.3MF');
      expect(detected?.baseName, 'My Part');
    });

    test('parses OrcaSlicer filament_colour strings', () {
      expect(
        ModelFileFormat.parseFilamentColors('#00ae42;#2850e0; #ff5500ff'),
        ['#00AE42', '#2850E0', '#FF5500'],
      );
      expect(
        ModelFileFormat.parseFilamentColors('["#112233","#445566"]'),
        ['#112233', '#445566'],
      );
    });
  });

  group('StudioController.importFiles', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('orca_3mf_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempRoot.path,
          );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    group('Android model document picker', () {
      const channel = MethodChannel('plate_studio/mobile');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late Directory pickedDirectory;

      void respondWith(Future<Object?> Function() response) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'openModelDocuments');
          pickedDirectory = Directory(call.arguments as String);
          expect(pickedDirectory.parent.path, tempRoot.path);
          expect(await pickedDirectory.exists(), isTrue);
          return response();
        });
      }

      setUp(() {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
      });

      tearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });

      test('imports multiple file paths with their original names', () async {
        respondWith(() async {
          final bytes = binaryStl(MeshData.demo().vertices);
          final paths = <String>[];
          for (final (index, name) in ['Dense Cube.stl', 'Düse.STL'].indexed) {
            final file = await File(
              '${pickedDirectory.path}/$index/$name',
            ).create(recursive: true);
            await file.writeAsBytes(bytes);
            paths.add(file.path);
          }
          return paths;
        });
        final controller = StudioController();
        addTearDown(controller.dispose);

        await controller.importModels();

        expect(controller.error, isNull);
        expect(controller.objects.map((object) => object.name), [
          'Dense Cube.stl',
          'Düse.STL',
        ]);
        expect(await pickedDirectory.exists(), isFalse);
      });

      test('cancellation cleans the dedicated temporary directory', () async {
        respondWith(() async => null);
        final controller = StudioController();
        addTearDown(controller.dispose);

        await controller.importModels();

        expect(controller.error, isNull);
        expect(controller.objects, isEmpty);
        expect(await pickedDirectory.exists(), isFalse);
      });

      test(
        'picker failures retain the import limit messages and clean up',
        () async {
          final controller = StudioController();
          addTearDown(controller.dispose);

          for (final (code, message) in [
            ('modelCount', 'Select up to 32 files at a time.'),
            ('modelFileSize', 'Files must not exceed 100 MB.'),
            ('modelBatchSize', 'The selected files exceed 256 MB in total.'),
            ('modelOpen', 'Could not open the selected model files.'),
          ]) {
            respondWith(() async {
              await File('${pickedDirectory.path}/partial.stl').create();
              throw PlatformException(code: code);
            });

            await controller.importModels();

            expect(controller.error, message);
            expect(controller.objects, isEmpty);
            expect(await pickedDirectory.exists(), isFalse);
          }
        },
      );
    });

    test('the import warning starts at exactly 500,000 triangles', () async {
      const belowThreshold = 499999;
      final singleTriangle = binaryStl(
        Float32List.fromList([0, 0, 0, 3, 0, 1, 0, 3, 2]),
      );
      final facet = Uint8List.sublistView(singleTriangle, 84);
      final dense = ByteData(MeshData.binaryStlSize(belowThreshold))
        ..setUint32(80, belowThreshold, Endian.little);
      final bytes = dense.buffer.asUint8List();
      for (var start = 84; start < bytes.length; start += facet.length) {
        bytes.setRange(start, start + facet.length, facet);
      }

      final controller = StudioController();
      addTearDown(controller.dispose);
      await controller.importFiles([XFile.fromData(bytes, name: 'dense.stl')]);
      expect(controller.error, isNull);
      expect(controller.objects.single.mesh.triangleCount, belowThreshold);
      expect(controller.takeImportWarning(), isNull);

      await controller.importFiles([
        XFile.fromData(singleTriangle, name: 'triangle.stl'),
      ]);
      expect(controller.error, isNull);
      expect(
        controller.objects.fold(0, (n, o) => n + o.mesh.triangleCount),
        500000,
      );
      expect(controller.takeImportWarning(), contains('500,000 triangles'));
      expect(controller.takeImportWarning(), isNull);
    });

    testWidgets(
      'a million-triangle STL retains its geometry and shows one warning',
      (tester) async {
        const triangleCount = 1000009;
        final demo = MeshData.demo();
        final cube = binaryStl(demo.vertices);
        final repeated = Uint8List.sublistView(cube, 84);
        final dense = ByteData(MeshData.binaryStlSize(triangleCount))
          ..setUint32(80, triangleCount, Endian.little);
        final bytes = dense.buffer.asUint8List();
        for (var i = 0; i < triangleCount ~/ demo.triangleCount; i++) {
          final start = 84 + i * repeated.length;
          bytes.setRange(start, start + repeated.length, repeated);
        }
        const lastTriangle = [-2.0, -3.0, 1.0, 2.0, -3.0, 2.0, -2.0, 3.0, 3.0];
        final lastVertexOffset = bytes.length - 50 + 12;
        for (var i = 0; i < lastTriangle.length; i++) {
          dense.setFloat32(
            lastVertexOffset + i * 4,
            lastTriangle[i],
            Endian.little,
          );
        }
        final file = File('${tempRoot.path}/dense.stl');
        final controller = StudioController();
        tester.view.physicalSize = const Size(1032, 834);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          PlateStudioApp(controller: controller, showFirstRunWizard: false),
        );
        await tester.runAsync(() async {
          await file.writeAsBytes(bytes);
          await controller.importFiles([XFile(file.path)]);
        });
        await tester.pumpAndSettle();
        expect(controller.error, isNull);
        final mesh = controller.objects.single.mesh;
        expect(mesh.triangleCount, triangleCount);
        expect(mesh.dimensions, [30, 30, 30]);
        expect(mesh.vertices.sublist(0, 9), demo.vertices.sublist(0, 9));
        expect(mesh.vertices.sublist(mesh.vertices.length - 9), lastTriangle);
        expect(controller.renderedMesh?.triangleCount, triangleCount);
        expect(controller.viewportObjects.single['count'], triangleCount * 3);

        const warning =
            'This project contains at least 500,000 triangles. Editing and slicing may be slower.';
        expect(find.widgetWithText(SnackBar, warning), findsOneWidget);
        controller.clearError();
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(SnackBar, warning), findsNothing);

        await tester.runAsync(() async {
          final exportedPath = await controller.exportStl();
          expect(exportedPath, isNotNull);
          final exported = await File(exportedPath!).open();
          try {
            expect(await exported.length(), bytes.length);
            await exported.setPosition(80);
            final count = ByteData.sublistView(await exported.read(4));
            expect(count.getUint32(0, Endian.little), triangleCount);
            await exported.setPosition(lastVertexOffset);
            final last = ByteData.sublistView(await exported.read(36));
            final position = controller.objects.single.position;
            for (var i = 0; i < lastTriangle.length; i++) {
              expect(
                last.getFloat32(i * 4, Endian.little),
                lastTriangle[i] + position[i % 3],
              );
            }
          } finally {
            await exported.close();
          }
        });
      },
      variant: TargetPlatformVariant({TargetPlatform.macOS}),
    );

    test(
      'a batch exceeding the project triangle budget leaves it intact',
      () async {
        final demo = MeshData.demo();
        final existing = SceneObject(
          id: 'existing',
          name: 'Existing mesh',
          mesh: MeshData(
            'Existing mesh',
            Float32List((MeshData.maxTriangles - demo.triangleCount) * 9),
            const [30, 30, 30],
          ),
          plate: 0,
          printable: false,
          position: const [128, 128, 0],
        );
        final engine = _FakeWorkspaceEngine((request) async {
          final directory = Directory(request['directory'] as String);
          await directory.create();
          final stl = File('${directory.path}/object-0.stl');
          await stl.writeAsBytes(binaryStl(demo.vertices));
          return {
            'objects': [
              {
                'name': 'Cube',
                'path': stl.path,
                'center': [128, 128, 0],
              },
            ],
          };
        });
        final controller = StudioController(workspaceEngine: engine)
          ..objects = [existing]
          ..output = 'previous.gcode';
        addTearDown(controller.dispose);
        final input = XFile.fromData(_sample3mfZip(), name: 'cube.3mf');

        await controller.importFiles([input, input]);
        expect(controller.error, MeshData.triangleLimitMessage);
        expect(controller.takeImportWarning(), isNull);
        expect(controller.objects.single, same(existing));
        expect(controller.output, 'previous.gcode');
        expect(controller.canUndo, isFalse);

        await controller.importFiles([input]);
        expect(controller.error, isNull);
        expect(controller.takeImportWarning(), contains('500,000 triangles'));
        expect(controller.takeImportWarning(), isNull);
        expect(controller.objects, hasLength(2));
        expect(controller.output, isNull);
        expect(controller.canUndo, isTrue);
        expect(
          controller.objects.fold(0, (n, o) => n + o.mesh.triangleCount),
          MeshData.maxTriangles,
        );
        controller.duplicate();
        expect(controller.error, MeshData.triangleLimitMessage);
        expect(controller.objects, hasLength(2));
      },
    );

    test(
      'passes normalized .3mf path to native engine, preserves multi-color extruders/colors, centers off-bed CAD 3MF, and hides notice when no paint/modifiers',
      () async {
        final demoStl = binaryStl(MeshData.demo().vertices);
        final fakeEngine = _FakeWorkspaceEngine((request) async {
          expect(request['operation'], 'import');
          final path = request['path'] as String;
          expect(path.endsWith('.3mf'), isTrue);
          expect(await File(path).exists(), isTrue);

          final outDir = Directory(request['directory'] as String);
          await outDir.create(recursive: true);
          final stl1 = File('${outDir.path}/object-0.stl');
          final stl2 = File('${outDir.path}/object-1.stl');
          await stl1.writeAsBytes(demoStl);
          await stl2.writeAsBytes(demoStl);

          return {
            'objects': [
              {
                'name': '',
                'path': stl1.path,
                // Centered around origin and dipping below Z=0 (CAD export).
                'center': [-15.0, 0.0, -5.0],
                'settings': {'extruder': '1', 'wall_loops': '3'},
                'volumeDetails': [
                  {
                    'type': 0,
                    'materialPaint': false,
                    'supportPaint': false,
                    'seamPaint': false,
                    'fuzzyPaint': false,
                  },
                ],
                'layerRanges': [],
              },
              {
                'name': 'AccentPart',
                'path': stl2.path,
                'center': [15.0, 0.0, -5.0],
                'settings': {'extruder': '2'},
                'volumeDetails': [
                  {
                    'type': 0,
                    'materialPaint': false,
                    'supportPaint': false,
                    'seamPaint': false,
                    'fuzzyPaint': false,
                  },
                ],
                'layerRanges': [],
              },
            ],
            'settings': {'filament_colour': '#FF1122;#3344FF'},
            'notice': 'Desktop 3MF imported as geometry and settings.',
          };
        });

        final controller = StudioController(workspaceEngine: fakeEngine);
        controller.printer = PrinterProfile.values.firstWhere((p) => p.isBambu);
        controller.baseProfile = {
          'single_extruder_multi_material': '1',
          'filament_settings_id': ['Generic PLA'],
          'filament_colour': ['#00AE42'],
          'filament_map': ['1'],
        };

        // Simulate Android `file_selector_android` renaming `.3mf` -> `.bin`.
        final xfile = XFile.fromData(
          _sample3mfZip(zip64: true),
          name: 'dual_color.bin',
          path: '${tempRoot.path}/dual_color.bin',
          mimeType: 'application/octet-stream',
        );

        await controller.importFiles([xfile]);

        expect(controller.error, isNull);
        expect(controller.status, '3MF imported (2 objects)');
        expect(controller.objects, hasLength(2));

        // Empty name falls back cleanly; explicit name is kept.
        expect(controller.objects[0].name, 'dual_color 1');
        expect(controller.objects[1].name, 'AccentPart');

        // Multi-color filament slots expanded and colors applied from 3MF.
        expect(controller.filamentNames, hasLength(2));
        expect(controller.filamentColorHexes, ['#FF1122', '#3344FF']);
        expect(controller.objects[0].filament, 1);
        expect(controller.objects[1].filament, 2);
        expect(controller.objects[0].overrides.containsKey('extruder'), isFalse);
        expect(controller.objects[0].overrides['wall_loops'], '3');

        // Off-plate CAD 3MF centered onto bed and grounded to Z=0, keeping 30mm spacing.
        expect(
          controller.objects[1].position[0] - controller.objects[0].position[0],
          closeTo(30.0, 0.01),
        );
        expect(controller.objects[0].position[2], closeTo(0.0, 0.01));
        expect(controller.objects[1].position[2], closeTo(0.0, 0.01));
        expect(controller.placementErrors, isEmpty);

        // Temporary source and extraction files were cleaned up.
        final passedSource = fakeEngine.calls.single['path'] as String;
        final passedDir = fakeEngine.calls.single['directory'] as String;
        expect(await File(passedSource).exists(), isFalse);
        expect(await Directory(passedDir).exists(), isFalse);
      },
    );

    test(
      'surfaces notice banner only when desktop 3MF has unimported paint/modifiers',
      () async {
        final demoStl = binaryStl(MeshData.demo().vertices);
        final fakeEngine = _FakeWorkspaceEngine((request) async {
          final outDir = Directory(request['directory'] as String);
          await outDir.create(recursive: true);
          final stl = File('${outDir.path}/object-0.stl');
          await stl.writeAsBytes(demoStl);
          return {
            'objects': [
              {
                'name': 'Painted',
                'path': stl.path,
                'center': [128.0, 128.0, 0.0],
                'settings': {},
                'volumeDetails': [
                  {
                    'type': 0,
                    'materialPaint': true,
                    'supportPaint': false,
                    'seamPaint': false,
                    'fuzzyPaint': false,
                  },
                ],
                'layerRanges': [],
              },
            ],
            'settings': {},
            'notice': 'Desktop 3MF notice',
          };
        });

        final controller = StudioController(workspaceEngine: fakeEngine);
        final xfile = XFile.fromData(
          _sample3mfZip(),
          name: 'painted.3mf',
          path: '${tempRoot.path}/painted.3mf',
        );
        await controller.importFiles([xfile]);

        expect(controller.objects, hasLength(1));
        expect(
          controller.error,
          'Face painting from the 3MF was skipped during import.',
        );
      },
    );
  });
}
