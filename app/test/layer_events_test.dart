import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:plate_studio/domain/layer_events.dart';
import 'package:plate_studio/domain/toolpath.dart';

void main() {
  const pause = LayerEvent(4000, LayerEventKind.pause);
  const change = LayerEvent(
    6000,
    LayerEventKind.filamentChange,
    color: '#AABBCC',
  );
  const preview = Toolpath(
    [ToolpathLayer(.2, []), ToolpathLayer(.4, []), ToolpathLayer(.6, [])],
    20,
    3,
  );

  test(
    'saved events are sorted, scoped to their plate, and strictly typed',
    () {
      final plates = LayerEvent.readPlates({
        '1': [change.toJson(), pause.toJson()],
      }, 3);
      expect(plates.keys, [1]);
      expect(plates[1]!.map((event) => event.toJson()), [
        pause.toJson(),
        change.toJson(),
      ]);
      expect(LayerEvent.readPlates(null, 3), isEmpty);
      for (final invalid in [
        {
          '3': [pause.toJson()],
        },
        {
          '1': [pause.toJson(), pause.toJson()],
        },
        {
          '1': [
            {...pause.toJson(), 'gcode': 'G0'},
          ],
        },
        {
          '1': [
            {...change.toJson(), 'color': '#abcdef'},
          ],
        },
        {
          '1': [
            {...pause.toJson(), 'z': .4},
          ],
        },
        {'1': List.filled(LayerEvent.maximumCount + 1, pause.toJson())},
      ]) {
        expect(() => LayerEvent.readPlates(invalid, 3), throwsFormatException);
      }
    },
  );

  test('profile commands distinguish a pause from a manual filament swap', () {
    String? command(
      LayerEventKind kind,
      String gcode,
      String flavor, {
      bool bambu = false,
    }) => layerEventCommand(
      kind,
      pauseGcode: gcode,
      flavor: flavor,
      bambu: bambu,
    );
    expect(
      command(
        LayerEventKind.pause,
        '; header\nM400 U1\n',
        'marlin',
        bambu: true,
      ),
      'M400 U1',
    );
    expect(
      command(LayerEventKind.filamentChange, 'M400 U1', 'marlin', bambu: true),
      isNull,
    );
    expect(command(LayerEventKind.pause, 'M600', 'klipper'), isNull);
    expect(command(LayerEventKind.filamentChange, 'M600', 'klipper'), 'M600');
    expect(command(LayerEventKind.pause, ' M601 ; pause', 'klipper'), 'M601');
    expect(command(LayerEventKind.pause, 'PAUSE', 'klipper'), 'PAUSE');
    expect(command(LayerEventKind.filamentChange, 'PAUSE', 'klipper'), 'PAUSE');
    expect(command(LayerEventKind.pause, 'PAUSE', 'repetier'), isNull);
    expect(command(LayerEventKind.pause, 'M400 U1', 'marlin'), isNull);
    expect(command(LayerEventKind.pause, 'PAUSE\nG0 Z20', 'klipper'), isNull);
    expect(command(LayerEventKind.pause, 'G0 Z20', 'klipper'), isNull);
  });

  test(
    'output verification requires one exact layer and executable command per event',
    () async {
      final dir = await Directory.systemTemp.createTemp('layer-event-test-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/test.gcode');
      final lines = [
        '; CHANGE_LAYER',
        '; Z_HEIGHT: 0.2',
        '; CHANGE_LAYER',
        '; Z_HEIGHT: 0.4',
        pause.marker,
        'PAUSE',
        '; CHANGE_LAYER',
        '; Z_HEIGHT: 0.6',
        change.marker,
        'M600',
      ];
      Future<Map<int, int>> check(
        String code, {
        Toolpath toolpath = preview,
      }) async {
        await file.writeAsString(code);
        return readLayerEventOutput(
          file.path,
          toolpath,
          [pause, change],
          {
            LayerEventKind.pause: 'PAUSE',
            LayerEventKind.filamentChange: 'M600',
          },
        );
      }

      final valid = lines.join('\r\n');
      expect(await check(valid), {2000: 1, 4000: 2, 6000: 3});
      expect(
        await check(
          valid,
          toolpath: const Toolpath(
            [
              ToolpathLayer(.2, []),
              ToolpathLayer(.28, []),
              ToolpathLayer(.4, []),
              ToolpathLayer(.6, []),
            ],
            20,
            4,
          ),
        ),
        {2000: 1, 4000: 2, 6000: 3},
      );
      await check(
        valid
            .replaceAll('; CHANGE_LAYER', ';LAYER_CHANGE')
            .replaceAll('; Z_HEIGHT: ', ';Z:'),
      );
      for (final invalid in [
        valid.replaceFirst(pause.marker, '; ignored event'),
        valid.replaceFirst('PAUSE', '; PAUSE'),
        valid.replaceFirst('0.4', '0.41'),
        '$valid\n; CHANGE_LAYER\n; Z_HEIGHT: 0.4\n',
        valid.replaceFirst(change.marker, pause.marker),
        valid.replaceFirst('M600', ''),
      ]) {
        await expectLater(check(invalid), throwsFormatException);
      }
      await expectLater(
        check(
          valid,
          toolpath: const Toolpath(
            [ToolpathLayer(.2, []), ToolpathLayer(.6, [])],
            20,
            2,
          ),
        ),
        throwsFormatException,
      );
    },
  );
}
