part 'generated_printers.dart';

class PrinterProfile {
  final String label, id, presetName, vendor, gcodeFlavor;
  final double originX, originY;
  final List<List<double>> bedShape;
  bool get isBambu => vendor == 'BBL';
  bool get isSnapmakerU1 =>
      vendor == 'Snapmaker' && label == 'Snapmaker U1' && extruders == 4;
  List<List<double>> get localBedShape => bedShape.isEmpty
      ? [
          [0, 0],
          [bed, 0],
          [bed, depth],
          [0, depth],
        ]
      : bedShape.map((p) => [p[0] - originX, p[1] - originY]).toList();

  bool containsPoint(double x, double y) {
    final points = localBedShape;
    var inside = false;
    for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
      final a = points[j], b = points[i];
      final dx = b[0] - a[0], dy = b[1] - a[1];
      final length2 = dx * dx + dy * dy;
      if (length2 > 0) {
        final t = (((x - a[0]) * dx + (y - a[1]) * dy) / length2).clamp(0, 1);
        final ex = x - a[0] - t * dx, ey = y - a[1] - t * dy;
        if (ex * ex + ey * ey <= .0001) return true;
      }
      if ((a[1] > y) != (b[1] > y) &&
          x < (b[0] - a[0]) * (y - a[1]) / (b[1] - a[1]) + a[0]) {
        inside = !inside;
      }
    }
    return inside;
  }

  bool containsRect(List<double> rect) {
    if (!containsPoint(rect[0], rect[1]) ||
        !containsPoint(rect[2], rect[1]) ||
        !containsPoint(rect[2], rect[3]) ||
        !containsPoint(rect[0], rect[3])) {
      return false;
    }
    // A concave outline may enter a rectangle whose four corners are inside.
    // Reject boundary segments crossing its interior, while allowing contact.
    final points = localBedShape;
    for (var i = 0; i < points.length; i++) {
      final a = points[i], b = points[(i + 1) % points.length];
      var lower = 0.0, upper = 1.0, intersects = true;
      for (var axis = 0; axis < 2; axis++) {
        final low = rect[axis] + .001, high = rect[axis + 2] - .001;
        final delta = b[axis] - a[axis];
        if (high <= low) {
          intersects = false;
          break;
        }
        if (delta.abs() < 1e-10) {
          if (a[axis] <= low || a[axis] >= high) {
            intersects = false;
            break;
          }
        } else {
          final t0 = (low - a[axis]) / delta, t1 = (high - a[axis]) / delta;
          final enter = t0 < t1 ? t0 : t1, leave = t0 > t1 ? t0 : t1;
          if (enter > lower) lower = enter;
          if (leave < upper) upper = leave;
          if (lower >= upper) {
            intersects = false;
            break;
          }
        }
      }
      if (intersects) return false;
    }
    return true;
  }

  final double bed, height, depth, nozzle, defaultLayer;
  final int extruders;
  const PrinterProfile(
    this.label,
    this.id,
    this.bed,
    this.height, [
    double? depth,
    this.nozzle = .4,
    this.extruders = 1,
    this.presetName = '',
    this.defaultLayer = .2,
    this.vendor = 'BBL',
    this.originX = 0,
    this.originY = 0,
    this.bedShape = const [],
    this.gcodeFlavor = 'marlin',
  ]) : depth = depth ?? bed;
  static const p1s = PrinterProfile(
    'Bambu Lab P1S',
    'p1s',
    256,
    256,
    256,
    .4,
    1,
    'Bambu Lab P1S 0.4 nozzle',
  );
  static const x1c = PrinterProfile(
    'Bambu Lab X1 Carbon',
    'x1c',
    256,
    256,
    256,
    .4,
    1,
    'Bambu Lab X1 Carbon 0.4 nozzle',
  );
  static const a1 = PrinterProfile(
    'Bambu Lab A1',
    'a1',
    256,
    256,
    256,
    .4,
    1,
    'Bambu Lab A1 0.4 nozzle',
  );
  static const a1mini = PrinterProfile(
    'Bambu Lab A1 mini',
    'a1mini',
    180,
    180,
    180,
    .4,
    1,
    'Bambu Lab A1 mini 0.4 nozzle',
  );
  static List<PrinterProfile>? _serverPrinters;
  static List<PrinterProfile> get values => _serverPrinters ?? _allPrinters;

  static void loadServerPrinters(List<Map<String, dynamic>> machines) {
    if (machines.isEmpty || machines.length > 5000) {
      throw const FormatException('Invalid printer catalog.');
    }
    final identifiers = <String>{};
    final printers = machines
        .map((record) {
          final id = record['id'] as String;
          if (!RegExp(r'^[A-Za-z0-9._-]{1,250}$').hasMatch(id) ||
              !identifiers.add(id)) {
            throw const FormatException('Invalid printer identifier.');
          }
          double length(String key) {
            final n = (record[key] as num).toDouble();
            if (!n.isFinite || n <= 0 || n > 10000) {
              throw const FormatException('Invalid printer size.');
            }
            return n;
          }

          double coordinate(Object? value) {
            final n = (value as num).toDouble();
            if (!n.isFinite || n.abs() > 100000) {
              throw const FormatException('Invalid printer geometry.');
            }
            return n;
          }

          final count = record['extruders'] as int;
          final shape = record['bedShape'] as List;
          if (count < 1 || count > 32 || shape.length > 4096) {
            throw const FormatException('Invalid printer geometry.');
          }
          return PrinterProfile(
            record['model'] as String,
            id,
            length('width'),
            length('height'),
            length('depth'),
            length('nozzle'),
            count,
            record['name'] as String,
            length('layerHeight'),
            record['vendor'] as String,
            coordinate(record['originX']),
            coordinate(record['originY']),
            [
              for (final point in shape)
                [coordinate(point[0]), coordinate(point[1])],
            ],
            record['gcodeFlavor'] as String,
          );
        })
        .toList(growable: false);
    _serverPrinters = List.unmodifiable(printers);
  }

  @override
  bool operator ==(Object other) => other is PrinterProfile && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

class PrintSettings {
  final PrinterProfile printer;
  final double layerHeight;
  final int infill, walls;
  final bool supports;
  const PrintSettings({
    this.printer = PrinterProfile.p1s,
    this.layerHeight = 0.2,
    this.infill = 15,
    this.walls = 2,
    this.supports = false,
  });
  PrintSettings copyWith({
    PrinterProfile? printer,
    double? layerHeight,
    int? infill,
    int? walls,
    bool? supports,
  }) => PrintSettings(
    printer: printer ?? this.printer,
    layerHeight: layerHeight ?? this.layerHeight,
    infill: infill ?? this.infill,
    walls: walls ?? this.walls,
    supports: supports ?? this.supports,
  );
  Map<String, Object> toJson() => {
    'layer_height': layerHeight,
    'infill': infill,
    'walls': walls,
    'supports': supports,
  };
}
