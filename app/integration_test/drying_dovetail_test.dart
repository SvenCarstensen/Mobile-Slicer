import 'package:plate_studio/services/bambu/lan.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:plate_studio/features/device/ams_drying.dart';
import 'package:plate_studio/features/device/printer_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/domain/object_transform.dart';
import 'package:plate_studio/domain/scene.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

class OfflineDryer extends PrinterController {
  final calls = <Map<String, dynamic>>[];
  static const sample = {
    'fun2': '20',
    'gcode_state': 'IDLE',
    'ams': {
      'ams': [
        {
          'id': '0',
          'info': '03',
          'temp': '25',
          'humidity_raw': '40',
          'dry_time': 0,
        },
      ],
    },
  };
  @override
  Future<void> control(Map<String, Object?> options) async {
    calls.add(
      await api.call({
        'operation': 'build_control',
        'telemetry': sample,
        ...options,
      }),
    );
  }
}

double volume(SceneObject object) {
  final v = object.transformed();
  var sum = 0.0;
  for (var i = 0; i < v.length; i += 9) {
    sum +=
        v[i] * (v[i + 4] * v[i + 8] - v[i + 5] * v[i + 7]) -
        v[i + 1] * (v[i + 3] * v[i + 8] - v[i + 5] * v[i + 6]) +
        v[i + 2] * (v[i + 3] * v[i + 7] - v[i + 4] * v[i + 6]);
  }
  return sum.abs() / 6;
}

void closed(SceneObject object) {
  final vertices = object.mesh.vertices;
  final edges = <String, int>{};
  String vertex(int i) => [
    vertices[i],
    vertices[i + 1],
    vertices[i + 2],
  ].map((v) => (v * 10000).round()).join(',');
  for (var i = 0; i < vertices.length; i += 9) {
    final p = [vertex(i), vertex(i + 3), vertex(i + 6)];
    // Quantization may collapse a sub-micron sliver from the exact boolean.
    // Such a collapsed triangle contributes no surface or boundary.
    if (p.toSet().length < 3) continue;
    for (var k = 0; k < 3; k++) {
      final pair = [p[k], p[(k + 1) % 3]]..sort();
      if (pair[0] == pair[1]) continue;
      final key = pair.join('/');
      edges[key] = (edges[key] ?? 0) + 1;
    }
  }
  expect(
    edges.entries.where((e) => e.value != 2).take(8).toList(),
    isEmpty,
    reason: 'Closed, manifold connector surfaces',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'AMS drying dialog starts and stops through native offline protocol on iPad',
    (tester) async {
      final p = OfflineDryer();
      addTearDown(p.dispose);
      p.state = {
        'connection': 'connected',
        ...await p.api.call({
          'operation': 'drying_state',
          'telemetry': OfflineDryer.sample,
        }),
      };
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              title: const Text('AMS drying · Offline-Simulatortest'),
            ),
            body: SingleChildScrollView(child: AmsDryingPanel(printer: p)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Configure drying'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), '60');
      await tester.tap(find.text('Start drying'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 100 && p.calls.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(p.calls.single['print']['temp'], 60);
      p.state['dryers'] = [
        {
          ...(p.state['dryers'] as List).single as Map,
          'status': 2,
          'startable': false,
          'minutes': 240,
        },
      ];
      p.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('240 min'), findsOneWidget);
      await tester.tap(find.text('Stop drying'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 100 && p.calls.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(p.calls.last['print']['mode'], 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'native dovetail produces two closed mating halves, clearance and sliceable paths',
    (tester) async {
      final c = StudioController();
      addTearDown(c.dispose);
      await c.initialize();
      await c.geometryAction('cube', size: 24, height: 24);
      expect(c.error, isNull);
      final original = c.selection!;
      await c.geometryAction(
        'cut',
        options: {
          'origin': original.transformPivot,
          'normal': [0, 0, 1],
          'connectorType': 'dovetail',
          'dovetailWidth': 8.0,
          'dovetailDepth': 4.0,
          'dovetailAngle': 60.0,
          'connectorClearance': .2,
          'dovetailDepthClearance': .2,
        },
      );
      expect(c.error, isNull);
      expect(c.objects.length, 2);
      expect(c.objects.first.bounds[5], closeTo(14, .05));
      expect(c.objects.last.bounds[2], closeTo(10.2, .05));
      final combined = c.objects.map(volume).reduce((a, b) => a + b);
      expect(combined, lessThan(volume(original)));
      expect(combined, greaterThan(volume(original) * .95));
      for (final o in c.objects) {
        closed(o);
      }
      c.arrange();
      await c.slice();
      expect(c.error, isNull);
      expect(c.toolpath!.layers, isNotEmpty);
      // Undo the layout, then undo the cut as a single transaction.
      c.undo();
      c.undo();
      expect(c.objects.length, 1);
      expect(c.selection!.mesh, original.mesh);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
  testWidgets(
    'oblique dovetail with rotated guide and invalid parameters is atomic',
    (tester) async {
      final c = StudioController();
      addTearDown(c.dispose);
      await c.initialize();
      await c.geometryAction('cube', size: 28, height: 24);
      final original = c.selection!;
      for (final extra in [
        {'dovetailAngle': 0.0},
        {'dovetailWidth': 100.0},
        {'dovetailDepthClearance': 2.0},
        {'keepLower': false},
      ]) {
        await c.geometryAction(
          'cut',
          options: {
            'origin': original.transformPivot,
            'normal': [0, 0, 1],
            'connectorType': 'dovetail',
            ...extra,
          },
        );
        expect(c.error, isNotNull);
        expect(c.objects.single, original);
      }
      await c.geometryAction(
        'cut',
        options: {
          'origin': original.transformPivot,
          'normal': [.2, .1, 1],
          'connectorType': 'dovetail',
          'dovetailWidth': 6.0,
          'dovetailDepth': 4.0,
          'dovetailAngle': 65.0,
          'dovetailDirection': 35.0,
          'dovetailX': 1.0,
          'layFlat': true,
        },
      );
      expect(c.error, isNull);
      expect(c.objects.length, 2);
      for (final o in c.objects) {
        expect(o.bounds[2], closeTo(0, .01));
        expect(volume(o), greaterThan(100));
        closed(o);
      }
      c.arrange();
      await c.slice();
      expect(c.error, isNull);
      expect(c.toolpath!.layers.length, greaterThan(10));
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
  testWidgets(
    'drying capabilities and start stop commands use actual AMS telemetry',
    (tester) async {
      final api = BambuLan();
      final telemetry = <String, dynamic>{
        'fun2': '00000020',
        'gcode_state': 'IDLE',
        'ams': {
          'ams': [
            {
              'id': '0',
              'info': '00000003',
              'temp': '25.0',
              'humidity_raw': '40',
              'dry_time': 0,
            },
            {
              'id': '128',
              'info': '00000004',
              'temp': '26.0',
              'humidity_raw': '30',
              'dry_time': 0,
            },
            {'id': '1', 'info': '00000001'},
          ],
        },
      };
      final list =
          (await api.call({
                'operation': 'drying_state',
                'telemetry': telemetry,
              }))['dryers']
              as List;
      expect(list[0]['maxTemp'], 65);
      expect(list[1]['maxTemp'], 85);
      expect(list[0]['startable'], true);
      expect(list[2]['supported'], false);
      Future<Map<String, dynamic>> send(
        Map<String, Object?> options, {
        Map<String, dynamic>? state,
      }) => api.call({
        'operation': 'build_control',
        'action': 'amsDrying',
        'ams': 0,
        'enabled': true,
        'temperature': 55,
        'hours': 4,
        'filament': 'PLA',
        'telemetry': state ?? telemetry,
        ...options,
      });
      final start = (await send({}))['print'] as Map;
      expect(start['command'], 'ams_filament_drying');
      expect(start['mode'], 1);
      expect(start['duration'], 4);
      expect(start['temp'], 55);
      expect(start['zone_id'], 0);
      expect(start['close_power_conflict'], false);
      expect(start['rotate_tray'], false);
      expect(
        int.parse(start['sequence_id'] as String),
        lessThanOrEqualTo(math.pow(2, 31) - 1),
      );
      expect(
        (await send({
          'ams': 128,
          'temperature': 85,
          'hours': 72,
          'filament': 'PA-CF',
        }))['print']['ams_id'],
        128,
      );
      for (final bad in [
        {'temperature': 66},
        {'temperature': 55.5},
        {'hours': 1.5},
        {'temperature': 44},
        {'hours': 0},
        {'hours': 73},
        {'ams': 1},
        {'ams': 99},
        {'filament': '\n'},
      ]) {
        await expectLater(send(bad), throwsA(anything));
      }
      await expectLater(
        send({}, state: {...telemetry, 'fun2': '0'}),
        throwsA(anything),
      );
      await expectLater(
        send({}, state: {...telemetry, 'gcode_state': 'RUNNING'}),
        throwsA(anything),
      );
      final active = {
        ...telemetry,
        'gcode_state': 'RUNNING',
        'ams': {
          'ams': [
            {
              'id': '0',
              'info': '23',
              'dry_time': 120,
              'dry_sf_reason': [1],
            },
          ],
        },
      };
      await expectLater(send({}, state: active), throwsA(anything));
      final stop =
          (await send({'enabled': false}, state: active))['print'] as Map;
      expect(stop['mode'], 0);
      expect(stop['temp'], 0);
      expect(stop['duration'], 0);
      expect(stop['filament'], '');
      expect(stop.containsKey('zone_id'), false);
      final blocked = {
        ...telemetry,
        'ams': {
          'ams': [
            {
              'id': '0',
              'info': '03',
              'dry_sf_reason': [8],
            },
          ],
        },
      };
      await expectLater(send({}, state: blocked), throwsA(anything));
    },
  );
}
