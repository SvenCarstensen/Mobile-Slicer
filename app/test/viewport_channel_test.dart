import 'dart:async';
import 'dart:typed_data' show Int32List;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/mesh.dart';
import 'package:plate_studio/domain/object_transform.dart';
import 'package:plate_studio/domain/paint_selection.dart';
import 'package:plate_studio/platform/model_viewport.dart';

// Emulate only the native end. Flutter still creates and updates the platform
// view, serializes the parameters and dispatches incoming method calls.
class _ViewportHost {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late String channel;
  late Map creation;

  _ViewportHost() {
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
      call,
    ) async {
      if (call.method != 'create') return null;
      final args = call.arguments as Map;
      expect(args['viewType'], 'plate_studio/viewport');
      channel = 'plate_studio/viewport/${args['id']}';
      creation =
          const StandardMessageCodec().decodeMessage(
                ByteData.sublistView(args['params'] as Uint8List),
              )
              as Map;
      messenger.setMockMethodCallHandler(MethodChannel(channel), (
        outgoing,
      ) async {
        calls.add(outgoing);
        return null;
      });
      return 1;
    });
  }

  Future<Object?> send(String method, Object args) async {
    const codec = StandardMethodCodec();
    final reply = Completer<ByteData?>();
    await messenger.handlePlatformMessage(
      channel,
      codec.encodeMethodCall(MethodCall(method, args)),
      reply.complete,
    );
    final data = await reply.future;
    return data == null ? null : codec.decodeEnvelope(data);
  }
}

void main() {
  final mobile = TargetPlatformVariant(<TargetPlatform>{
    TargetPlatform.iOS,
    TargetPlatform.android,
  });
  testWidgets(
    'Android forwards wheel zoom with the cursor in viewport coordinates',
    (t) async {
      final host = _ViewportHost();
      await t.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SizedBox(
              width: 300,
              height: 200,
              child: ModelViewport(
                scale: 1,
                rotation: 0,
                bed: 256,
                revision: 0,
                cameraReset: 0,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final origin = t.getTopLeft(find.byType(AndroidView));
      final position = origin + const Offset(45, 70);
      for (final delta in [
        const Offset(0, -48),
        const Offset(0, 24),
        const Offset(32, 0),
      ]) {
        await t.sendEventToBinding(
          PointerScrollEvent(position: position, scrollDelta: delta),
        );
      }
      await t.pump();
      expect(
        host.calls
            .where((c) => c.method == 'zoomAtPointer')
            .map((c) => c.arguments),
        [
          {'x': 45.0, 'y': 70.0, 'scrollDeltaY': -48.0},
          {'x': 45.0, 'y': 70.0, 'scrollDeltaY': 24.0},
        ],
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  testWidgets(
    'a current native paint seed commits packed annotations without replacing geometry',
    (t) async {
      final host = _ViewportHost();
      final mesh = MeshData.demo();
      final events = <Object>[];
      final painted = Int32List.fromList([66, 98]);
      Widget build(int revision) => MaterialApp(
        home: ModelViewport(
          mesh: mesh,
          objects: [
            {
              'id': 'part',
              'paint': revision == 3 ? const {} : {'seam': painted},
            },
          ],
          scale: 1,
          rotation: 0,
          bed: 256,
          revision: revision,
          cameraReset: 0,
          paintTool: 'seam',
          paintValue: 2,
          paintSelection: PaintSelection.smartFill,
          paintConfiguration: 4,
          onPaintRegion: (id, facet, tool, value, rev, config) async {
            events.add((id, facet, tool, value, rev, config));
            return true;
          },
        ),
      );
      await t.pumpWidget(build(3));
      await t.pumpAndSettle();
      expect(host.creation['paintSelection'], 'smartFill');
      expect(host.creation['paintConfiguration'], 4);
      const event = {
        'id': 'part',
        'facet': 2,
        'tool': 'seam',
        'value': 2,
        'revision': 3,
        'configuration': 4,
      };
      for (final invalid in [
        {'configuration': 2},
        {'revision': 1},
        {'value': 1},
        {'facet': -1},
        {'facet': 2.0},
      ]) {
        expect(await host.send('paintRegion', {...event, ...invalid}), isFalse);
      }
      expect(await host.send('paintRegion', event), isTrue);
      expect(events, [('part', 2, 'seam', 2, 3, 4)]);
      host.calls.clear();
      await t.pumpWidget(build(4));
      await t.pump();
      final update = host.calls.single;
      expect(update.method, 'setPaintAnnotations');
      expect(update.arguments, {
        'revision': 4,
        'objects': [
          {
            'id': 'part',
            'paint': {'seam': painted},
          },
        ],
      });
    },
    variant: mobile,
  );

  testWidgets(
    'a view refresh updates changed parameters without replacing the mesh',
    (t) async {
      final host = _ViewportHost();
      Widget build(int revision, bool changed) => MaterialApp(
        home: ModelViewport(
          scale: changed ? 2 : 1,
          rotation: changed ? 30 : 0,
          bed: 256,
          depth: 220,
          revision: revision,
          cameraReset: changed ? 1 : 0,
          camera: changed ? 'top' : 'iso',
          plateCount: 2,
          selectedId: changed ? 'cube' : null,
          selectedIds: changed ? const {'cube'} : const {},
          plateStates: [
            {'locked': changed},
          ],
          showLabels: changed,
          filamentColorVersion: changed ? 1 : 0,
          filamentColors: changed
              ? const [
                  [1, 0, 0, 1],
                ]
              : const [],
        ),
      );
      await t.pumpWidget(build(0, false));
      await t.pumpAndSettle();
      await t.pumpWidget(build(0, true));
      await t.pump();
      final changes = {
        for (final call in host.calls) call.method: call.arguments,
      };
      expect(changes.containsKey('setMesh'), isFalse);
      expect(changes['setTransform'], {
        'scale': 2,
        'rotation': 30,
        'bed': 256,
        'depth': 220,
      });
      expect(changes['setSelection']['selected'], 'cube');
      expect(changes['setShowLabels'], isTrue);
      expect(changes['setPlateStates'], [
        {'locked': true},
      ]);
      expect(changes['setFilamentColors'], [
        [1, 0, 0, 1],
      ]);
      expect(changes['setCamera'], 'top');
      host.calls.clear();
      await t.pumpWidget(build(1, true));
      await t.pump();
      expect(host.calls.single.method, 'setMesh');
      expect(host.calls.single.arguments['revision'], 1);
      host.calls.clear();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(host.calls.map((c) => c.method), contains('redraw'));
    },
    variant: mobile,
  );

  testWidgets(
    'group transformation and drag messages enforce selection and tool',
    (t) async {
      final host = _ViewportHost();
      final changes = <Object>[];
      Widget view(bool enabled) => MaterialApp(
        home: ModelViewport(
          scale: 1,
          rotation: 0,
          bed: 256,
          revision: 4,
          cameraReset: 0,
          movementEnabled: enabled,
          selectedIds: const {'a', 'b'},
          transformTool: TransformTool.rotate,
          onMove: (id, dx, dy, rev) {
            changes.add((id, dx, dy, rev));
            return true;
          },
          onTransform: (ids, tool, delta, rev) {
            changes.add([ids, tool, delta, rev]);
            return true;
          },
        ),
      );
      await t.pumpWidget(view(true));
      await t.pumpAndSettle();
      expect(host.creation['movementEnabled'], true);
      expect(host.creation['gizmoTool'], 'rotate');
      const transform = {
        'ids': ['b', 'a'],
        'tool': 'rotate',
        'delta': [0, 0, 45],
        'revision': 4,
      };
      const move = {'id': 'a', 'dx': 1, 'dy': -2, 'revision': 4};
      for (final invalid in [
        {
          'ids': ['a', 'a'],
        },
        {
          'ids': ['b'],
        },
        {'tool': 'move'},
        {'tool': 'none'},
        {
          'delta': [1, 2],
        },
        {
          'delta': [double.nan, 0, 1],
        },
        {'revision': '4'},
      ]) {
        expect(
          await host.send('transformObject', {...transform, ...invalid}),
          false,
        );
      }
      expect(await host.send('transformObject', transform), true);
      expect(await host.send('moveObject', move), true);
      await t.pumpWidget(view(false));
      await t.pump();
      expect(await host.send('moveObject', move), false);
      expect(await host.send('transformObject', transform), false);
      expect(changes, [
        [
          {'a', 'b'},
          TransformTool.rotate,
          [0.0, 0.0, 45.0],
          4,
        ],
        ('a', 1.0, -2.0, 4),
      ]);
    },
    variant: mobile,
  );

  testWidgets('reject stale cut handles and malformed face selections', (
    t,
  ) async {
    final host = _ViewportHost();
    const plane = {
      'id': 'p',
      'revision': 7,
      'version': 3,
      'enabled': true,
      'tool': 'connector',
    };
    final events = <Object>[];
    await t.pumpWidget(
      MaterialApp(
        home: ModelViewport(
          scale: 1,
          rotation: 0,
          bed: 256,
          revision: 7,
          cameraReset: 0,
          cutPlane: plane,
          onCutPlane: (id, rev, version, origin, normal) {
            events.add([id, origin, normal]);
            return true;
          },
          onCutConnector: (args) {
            events.add(args['version'] as int);
            return true;
          },
          onPaint: (id, faces, tool, value, rev) {
            events.add([id, faces, tool, value, rev]);
            return true;
          },
        ),
      ),
    );
    await t.pumpAndSettle();
    const coordinates = {
      ...plane,
      'origin': [1, 2, 3],
      'normal': [0, 0, 1],
    };
    for (final invalid in [
      {'id': 'other'},
      {'revision': 6},
      {'version': 2},
    ]) {
      for (final method in ['cutPlaneChanged', 'cutConnectorChanged']) {
        expect(await host.send(method, {...coordinates, ...invalid}), false);
      }
    }
    for (final normal in [
      [0, 0],
      [1, 0, double.infinity],
    ]) {
      expect(
        await host.send('cutPlaneChanged', {...coordinates, 'normal': normal}),
        false,
      );
    }
    expect(await host.send('cutPlaneChanged', coordinates), true);
    expect(await host.send('cutConnectorChanged', plane), true);
    const paint = {
      'id': 'p',
      'faces': [0, 1],
      'tool': 'seam',
      'value': 1,
      'revision': 7,
    };
    expect(
      await host.send('paintFaces', {
        ...paint,
        'faces': ['0'],
      }),
      false,
    );
    expect(await host.send('paintFaces', paint), true);
    expect(events, [
      [
        'p',
        [1, 2, 3],
        [0, 0, 1],
      ],
      3,
      [
        'p',
        [0, 1],
        'seam',
        1,
        7,
      ],
    ]);
  }, variant: mobile);

  testWidgets(
    'plate layout filters invalid projections and forwards global menu position',
    (t) async {
      final host = _ViewportHost();
      final events = <Object>[];
      late List<PlateControlLayout> controls;
      await t.pumpWidget(
        MaterialApp(
          home: Padding(
            padding: const EdgeInsets.only(left: 20, top: 15),
            child: ModelViewport(
              scale: 1,
              rotation: 0,
              bed: 256,
              revision: 0,
              cameraReset: 0,
              plateCount: 2,
              onSelect: events.add,
              onMoveStart: events.add,
              onPlateContextMenu: events.add,
              onSelectPlate: (p, id) => events.add((p, id)),
              onPlateAction: (p, a) => events.add((p, a)),
              onPlateControls: (values) => controls = values,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final layout = {
        'plate': 1,
        'active': true,
        'minIconAxis': 12,
        'anchor': [10, 20],
        'matrix': Matrix4.identity().storage.toList(),
        'corners': [
          [0, 0],
          [1, 0],
          [1, 1],
          [0, 1],
        ],
      };
      await host.send('plateControls', [
        null,
        layout,
        {...layout, 'plate': 2},
        {...layout, 'matrix': List.filled(16, double.nan)},
        {
          ...layout,
          'corners': [
            [0, 0],
            [],
            [1, 1],
            [1, 0],
          ],
        },
      ]);
      expect(controls.single.plate, 1);
      expect(controls.single.anchor, const Offset(10, 20));
      expect(controls.single.corners.last, const Offset(0, 1));
      await host.send('selected', 'a');
      await host.send('moveStarted', 'b');
      for (final p in [-1, 1, 2]) {
        await host.send('selectPlate', {'plate': p, 'objectId': 'a'});
        await host.send('plateAction', {'plate': p, 'action': 'lock'});
      }
      await host.send('plateContextMenu', {'x': double.nan, 'y': 20});
      await host.send('plateContextMenu', {'x': 4, 'y': 6});
      expect(events, ['a', 'b', (1, 'a'), (1, 'lock'), const Offset(24, 21)]);
    },
    variant: mobile,
  );
}
