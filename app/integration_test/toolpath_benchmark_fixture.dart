import 'dart:math' as math;

import 'dart:ui';
import 'package:plate_studio/domain/plate_layout.dart';
import 'package:plate_studio/domain/toolpath.dart';
import 'package:plate_studio/features/studio/studio_controller.dart';

// Shared synthetic toolpaths for the host and native GPU orbit benchmarks.
double sixPlateSpatialScale(Size size, StudioController controller) {
  final count = controller.plates.length;
  final bed = controller.printer.bed, depth = controller.printer.depth;
  final totalW =
      bed + (PlateLayout.columns(count) - 1) * PlateLayout.stepX(bed);
  final totalD =
      depth + (PlateLayout.rows(count) - 1) * PlateLayout.stepY(depth);
  return math.min((size.width - 36) / totalW, (size.height - 36) / totalD) * .8;
}

Offset knightAnchor(Offset center, double scale, StudioController controller) {
  final plate = PlateLayout.plateOffset(
    controller.activePlate,
    controller.plates.length,
    controller.printer.bed,
    controller.printer.depth,
  );
  // Center the synthetic part on plate 5 at the shallow starting orbit.
  const yaw = .55, pitch = .17;
  return center +
      Offset(
            plate[0] * math.cos(yaw) - plate[1] * math.sin(yaw),
            -(plate[0] * math.sin(yaw) + plate[1] * math.cos(yaw)) *
                    math.sin(pitch) -
                35.7 * math.cos(pitch),
          ) *
          scale;
}

List<double> _move(
  Offset start,
  Offset end,
  double z, {
  double? startZ,
  double width = .45,
  double role = 2,
}) => [start.dx, start.dy, startZ ?? z, end.dx, end.dy, z, width, role, 0, 60];

Toolpath densePath({bool noisy = false}) {
  final layers = <ToolpathLayer>[];
  for (var layer = 0; layer < 100; layer++) {
    final z = (layer + 1) * .2;
    final moves = [
      _move(const Offset(64, 64), const Offset(192, 64), z, role: 1),
      _move(const Offset(192, 64), const Offset(192, 192), z, role: 1),
      _move(const Offset(192, 192), const Offset(64, 192), z, role: 1),
      _move(const Offset(64, 192), const Offset(64, 64), z, role: 1),
    ];
    for (var row = 0; row < 100; row++) {
      // The native parser can emit a few millionths of a millimeter of
      // height drift between connected moves on an otherwise level layer.
      const zOffsets = [-2.6e-6, -.8e-6, .8e-6, 2.6e-6, .8e-6, -.8e-6];
      final driftScale = row % 8 == 0 ? 1.0 : .3;
      double heightAt(int step) => noisy
          ? z + driftScale * zOffsets[(layer + row + step) % zOffsets.length]
          : z;

      Offset point(int step) {
        final along = 66.0 + (row.isEven ? step : 5 - step) * 24.8;
        final across = 66.0 + row * 1.24;
        return layer.isEven ? Offset(along, across) : Offset(across, along);
      }

      if (row > 0) {
        final previous = moves.last;
        moves.add(
          _move(Offset(previous[3], previous[4]), point(0), z, role: -1),
        );
      }
      for (var step = 0; step < 5; step++) {
        moves.add(
          _move(
            point(step),
            point(step + 1),
            heightAt(step + 1),
            startZ: heightAt(step),
          ),
        );
      }
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return _path(layers);
}

Toolpath variedPath() {
  const centers = [Offset(103, 116), Offset(152, 118), Offset(126, 158)];
  final layers = <ToolpathLayer>[];
  for (var layer = 0; layer < 50; layer++) {
    final z = (layer + 1) * .22;
    final moves = <List<double>>[];
    for (final center in centers) {
      for (var ring = 0; ring < 5; ring++) {
        final points = List.generate(20, (point) {
          final angle = point * math.pi / 10;
          final radius =
              16 - ring * .55 + 1.3 * math.cos(angle * 3 + layer * .13);
          return center +
              Offset(math.cos(angle), .8 * math.sin(angle)) * radius;
        });
        if (moves.isNotEmpty) {
          final previous = moves.last;
          moves.add(
            _move(Offset(previous[3], previous[4]), points.first, z, role: -1),
          );
        }
        for (var point = 0; point < points.length; point++) {
          moves.add(
            _move(
              points[point],
              points[(point + 1) % points.length],
              z,
              role: ring == 0 ? 1 : 0,
              width: ring.isEven ? .4 : .62,
            ),
          );
        }
      }
    }
    if (layer > 0) {
      moves.add(
        _move(
          const Offset(120, 133),
          const Offset(135, 136),
          z,
          startZ: z - .3,
          role: 3,
        ),
      );
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return _path(layers);
}

const knightLayers = 357;
const knightSegments = 186782;

// A synthetic chess-knight-like profile, with a round plinth, narrower shaft,
// asymmetric head, a varying number of short wall segments, and concentric
// infill. No model or G-code from the tester is required.
({double radius, double shift, double stretch}) _knightSection(int layer) {
  const profile = [
    (0.0, 20.0, 0.0, 1.0),
    (3.0, 20.0, 0.0, 1.0),
    (8.0, 17.0, 0.0, 1.0),
    (14.0, 14.0, 0.0, 1.0),
    (22.0, 10.0, -2.0, .9),
    (41.0, 11.5, -2.0, .85),
    (51.0, 15.0, 1.0, .75),
    (59.0, 17.0, 4.0, .7),
    (65.0, 12.0, 5.0, .75),
    (71.4, 4.5, 1.0, .85),
  ];
  final z = (layer + 1) * .2;
  final upper = profile.indexWhere((point) => point.$1 >= z - 1e-8);
  final a = profile[upper - 1], b = profile[upper];
  final f = (z - a.$1) / (b.$1 - a.$1);
  final smooth = f * f * (3 - 2 * f);
  return (
    radius: a.$2 + (b.$2 - a.$2) * smooth,
    shift: a.$3 + (b.$3 - a.$3) * smooth,
    stretch: a.$4 + (b.$4 - a.$4) * smooth,
  );
}

Toolpath knightPath() {
  final sections = List.generate(knightLayers, _knightSection);
  // Give wider sections more segments while preserving the total move count.
  final weight = sections.fold(0.0, (total, section) => total + section.radius);
  var accumulated = 0.0, assigned = 0;
  final layers = <ToolpathLayer>[];
  for (final (layer, section) in sections.indexed) {
    accumulated += section.radius;
    final target = layer == knightLayers - 1
        ? knightSegments
        : (accumulated / weight * knightSegments).round();
    final budget = target - assigned;
    assigned = target;
    final z = (layer + 1) * .2;
    final radius = section.radius;
    final radii = [radius, radius - .42, radius - .84];
    // Dense concentric solid infill on the top and bottom, sparse inside.
    final solid = layer < 5 || layer >= knightLayers - 5;
    for (var r = radius - 1.26; r > .7; r -= solid ? .42 : 1.7) {
      radii.add(r);
    }
    final totalR = radii.fold(0.0, (total, r) => total + r);
    const minRingSegments = 4;
    final extrusions =
        budget - (radii.length - 1) - radii.length * minRingSegments;
    var accumulatedR = 0.0, assignedExtrusions = 0;
    final moves = <List<double>>[];
    for (final (ring, r) in radii.indexed) {
      accumulatedR += r;
      final targetExtrusions = ring == radii.length - 1
          ? extrusions
          : (accumulatedR / totalR * extrusions).round();
      final count = minRingSegments + targetExtrusions - assignedExtrusions;
      assignedExtrusions = targetExtrusions;
      final points = List.generate(count, (point) {
        final angle = 2 * math.pi * point / count + .13 * layer;
        final shape = 1 + .055 * math.cos(3 * angle + z * .07);
        return Offset(128 + section.shift, 128) +
            Offset(math.cos(angle), section.stretch * math.sin(angle)) *
                (r * shape);
      });
      if (moves.isNotEmpty) {
        final previous = moves.last;
        moves.add(
          _move(
            Offset(previous[3], previous[4]),
            points.first,
            z,
            width: .42,
            role: -1,
          ),
        );
      }
      for (var point = 0; point < count; point++) {
        moves.add(
          _move(
            points[point],
            points[(point + 1) % count],
            z,
            width: .42,
            role: ring == 0
                ? 2
                : ring < 3
                ? 1
                : solid
                ? 5
                : 4,
          ),
        );
      }
    }
    layers.add(ToolpathLayer(z, moves));
  }
  return _path(layers);
}

Toolpath _path(List<ToolpathLayer> layers) => Toolpath(
  layers,
  60,
  layers.fold(0, (total, layer) => total + layer.segments.length),
);
