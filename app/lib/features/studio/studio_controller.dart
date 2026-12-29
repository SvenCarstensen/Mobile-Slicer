import '../../store_client.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import '../../domain/mesh.dart';
import '../../domain/filament_setting.dart';
import '../../domain/model_file_format.dart';
import '../../domain/plate_layout.dart';
import '../../domain/cut_plane.dart';
import '../../domain/scene.dart';
import '../../domain/object_transform.dart';
import '../../domain/facet_paint.dart';
import '../../domain/paint_selection.dart';
import '../../domain/selection_tools.dart';
import '../../domain/print_settings.dart';
import '../../domain/multicolor.dart';
import '../../domain/printer_connection.dart';
import '../../domain/preset_catalog.dart';
import '../../domain/toolpath.dart';
import '../../domain/layer_events.dart';
import '../../services/slicer_engine.dart';
import '../../services/profile_assets.dart';
import '../../services/slicing_server_settings.dart';
import '../../services/remote_engine.dart';
import '../../services/workspace_engine.dart';
import '../../services/user_presets.dart';
import '../../services/portable_settings.dart';
import '../../services/work_files.dart';
import '../../services/printer_selection.dart';
import '../../services/imported_printer.dart';
import '../../services/orca_printer_import.dart';
import '../../services/printer_connection_store.dart';
import '../../services/print_host_client.dart';
import '../device/printer_controller.dart';

enum U1FilamentSyncOutcome { unavailable, readFailed, stale, noMatch, synced }

typedef U1FilamentSyncResult = ({U1FilamentSyncOutcome outcome, int count});

typedef _ProfileSchema = ({
  Set<String> filamentKeys,
  Set<String> processKeys,
  List<Map<String, dynamic>> fields,
  Map<String, String> values,
});

class StudioController extends ChangeNotifier {
  StudioController({
    this.setupStore,
    this.connectionStore,
    this.hostClient = const PrintHostClient(),
    WorkspaceEngine? workspaceEngine,
  }) : _native = workspaceEngine ?? const WorkspaceEngine();
  final PrintHostClient hostClient;
  final _work = WorkFiles();
  static const _printerConnectionsUnavailable =
      'Unlock your device to load saved printer connections and retry.';
  bool _settingsUnavailable = false;
  bool get savedPrinterConnectionsUnavailable => _settingsUnavailable;
  bool _printerConnectionsLoaded = false;
  Future<void>? _printerConnectionsLoad;
  bool get loadingPrinterConnections => _printerConnectionsLoad != null;
  Future<void> _connectionWrites = Future<void>.value();
  Object? _u1SyncRequest;
  bool get syncingU1Filaments => _u1SyncRequest != null;
  bool get canSyncU1Filaments =>
      printer.isSnapmakerU1 &&
      activePrinterConnection?.canReadU1Filaments == true;

  List<SceneObject> objects = [];
  List<String> plates = ['Plate 1'];
  Set<int> lockedPlates = {};
  Set<String> _selectedIds = {};
  String? _selectedId;
  String? get selectedId => _selectedId;
  set selectedId(String? value) {
    _selectedId = value;
    _selectedIds = value == null ? {} : {value};
  }

  Set<String> get selectedIds => Set.unmodifiable({
    ..._selectedIds,
    for (final o in objects)
      if (o.parentId != null && _selectedIds.contains(o.parentId)) o.id,
  });
  List<SceneObject> printableObjects(int plate) => objects
      .where(
        (o) =>
            o.plate == plate &&
            o.printable &&
            (o.parentId == null ||
                objects.any(
                  (p) => p.id == o.parentId && p.plate == plate && p.printable,
                )),
      )
      .toList();
  bool hasAttachments(String id) => objects.any((o) => o.parentId == id);
  CutPlaneDraft? _cutPlane;
  int _cutVersion = 0;
  CutPlaneDraft? get cutPlane => _cutPlane;
  @override
  void notifyListeners() {
    final plane = _cutPlane;
    if (plane != null &&
        (plane.revision != revision ||
            selection?.id != plane.id ||
            selectedTab != 0 ||
            selection?.plate != activePlate ||
            paintTool != 'none')) {
      _cutPlane = null;
    }
    if (!_disposed) super.notifyListeners();
  }

  bool beginCut() {
    final object = selection;
    if (busy ||
        object == null ||
        !object.printable ||
        object.parentId != null ||
        hasAttachments(object.id)) {
      error = 'Select a printable parent object without additional volumes.';
      notifyListeners();
      return false;
    }
    paintTool = 'none';
    selectedTab = 0;
    error = null;
    _cutPlane = CutPlaneDraft(
      id: object.id,
      revision: revision,
      version: ++_cutVersion,
      origin: object.transformPivot,
      normal: const [0, 0, 1],
      bounds: object.bounds,
    );
    notifyListeners();
    return true;
  }

  void cancelCut() {
    _cutPlane = null;
    notifyListeners();
  }

  void resetCutPlane() {
    final plane = _cutPlane;
    if (busy || plane == null) return;
    _cutPlane = plane.copyWith(
      version: ++_cutVersion,
      origin: selection!.transformPivot,
      normal: const [0, 0, 1],
    );
    notifyListeners();
  }

  void setCutTool(String tool) {
    if (busy ||
        _cutPlane == null ||
        !['move', 'rotate', 'connector'].contains(tool)) {
      return;
    }
    if (tool == 'connector' && _cutPlane!.connectorType == 'none') return;
    _cutPlane = _cutPlane!.copyWith(version: ++_cutVersion, tool: tool);
    notifyListeners();
  }

  void setCutConnectorType(String type) {
    final p = _cutPlane;
    if (busy || p == null || !['none', 'dowel', 'dovetail'].contains(type)) {
      return;
    }
    _cutPlane = p.copyWith(
      version: ++_cutVersion,
      selectedConnector: 0,
      tool: type == 'none' ? 'move' : 'connector',
      options: {
        'connectorDiameter': 4.0,
        'connectorDepth': 4.0,
        'connectorClearance': .2,
        'connectorPositions': [
          [0.0, 0.0],
        ],
        'dovetailWidth': 4.0,
        'dovetailDepth': 4.0,
        'dovetailAngle': 60.0,
        'dovetailDirection': 0.0,
        'dovetailX': 0.0,
        'dovetailY': 0.0,
        ...p.options,
        'connectorType': type,
        if (type != 'none') ...{'keepLower': true, 'keepUpper': true},
      },
    );
    error = null;
    notifyListeners();
  }

  void selectCutConnector(int index) {
    final p = _cutPlane;
    if (busy ||
        p == null ||
        index < 0 ||
        index >= p.connectorPositions.length) {
      return;
    }
    _cutPlane = p.copyWith(
      version: ++_cutVersion,
      selectedConnector: index,
      tool: 'connector',
    );
    notifyListeners();
  }

  void addCutConnector() {
    final p = _cutPlane;
    if (busy ||
        p == null ||
        p.connectorType != 'dowel' ||
        p.connectorPositions.length >= 16) {
      return;
    }
    final positions = p.connectorPositions, last = positions[p.activeConnector];
    positions.add([
      last[0] +
          p.value('connectorDiameter', 4) +
          p.value('connectorClearance', .2) +
          2,
      last[1],
    ]);
    _cutPlane = p.copyWith(
      version: ++_cutVersion,
      selectedConnector: positions.length - 1,
      tool: 'connector',
      options: {...p.options, 'connectorPositions': positions},
    );
    notifyListeners();
  }

  void removeCutConnector() {
    final p = _cutPlane;
    if (busy ||
        p == null ||
        p.connectorType != 'dowel' ||
        p.connectorPositions.length < 2) {
      return;
    }
    final positions = p.connectorPositions..removeAt(p.activeConnector);
    _cutPlane = p.copyWith(
      version: ++_cutVersion,
      selectedConnector: math.min(p.activeConnector, positions.length - 1),
      options: {...p.options, 'connectorPositions': positions},
    );
    notifyListeners();
  }

  bool updateCutConnector(Map<String, dynamic> args) {
    final p = _cutPlane,
        position = args['position'],
        angle = args['direction'],
        index = args['index'];
    if (busy ||
        p == null ||
        p.tool != 'connector' ||
        selectedTab != 0 ||
        selection?.id != p.id ||
        args['id'] != p.id ||
        args['revision'] != revision ||
        args['version'] != p.version ||
        args['kind'] != p.connectorType ||
        index is! int ||
        index < 0 ||
        index >= p.connectorPositions.length ||
        position is! List ||
        position.length != 2 ||
        position.any((v) => v is! num || !v.isFinite || v.abs() > 10000) ||
        angle is! num ||
        !angle.isFinite ||
        angle.abs() > 360) {
      return false;
    }
    final uv = position.map((v) => (v as num).toDouble()).toList();
    final positions = p.connectorPositions;
    positions[index] = uv;
    _cutPlane = p.copyWith(
      version: ++_cutVersion,
      selectedConnector: index,
      options: {
        ...p.options,
        if (p.connectorType == 'dowel') 'connectorPositions': positions,
        if (p.connectorType == 'dovetail') ...{
          'dovetailX': uv[0],
          'dovetailY': uv[1],
          'dovetailDirection': angle.toDouble(),
        },
      },
    );
    error = null;
    notifyListeners();
    return true;
  }

  bool updateCutPlane(
    String id,
    int sceneRevision,
    int version,
    List<double> origin,
    List<double> normal, {
    Map<String, Object?>? options,
    bool viewportCoordinates = false,
  }) {
    final plane = _cutPlane;
    if (busy ||
        plane == null ||
        plane.id != id ||
        selection?.id != id ||
        revision != sceneRevision ||
        plane.version != version ||
        selectedTab != 0 ||
        origin.length != 3 ||
        normal.length != 3 ||
        [...origin, ...normal].any((n) => !n.isFinite || n.abs() > 100000)) {
      return false;
    }
    final length = math.sqrt(normal.fold(0.0, (v, n) => v + n * n));
    if (length < .000001) return false;
    final plateOffset = PlateLayout.plateOffset(
      activePlate,
      plates.length,
      printer.bed,
      printer.depth,
    );
    _cutPlane = plane.copyWith(
      version: ++_cutVersion,
      origin: [
        origin[0] +
            (viewportCoordinates ? printer.bed / 2 - plateOffset[0] : 0),
        origin[1] +
            (viewportCoordinates ? printer.depth / 2 - plateOffset[1] : 0),
        origin[2],
      ],
      normal: normal.map((n) => n / length).toList(),
      options: options,
      tool: options?['connectorType'] == 'none' && plane.tool == 'connector'
          ? 'move'
          : plane.tool,
    );
    error = null;
    notifyListeners();
    return true;
  }

  Map<String, Object?>? get cutViewport {
    final plane = _cutPlane;
    if (plane == null) return null;
    final plateOffset = PlateLayout.plateOffset(
      activePlate,
      plates.length,
      printer.bed,
      printer.depth,
    );
    return {
      'id': plane.id,
      'revision': plane.revision,
      'version': plane.version,
      'origin': [
        plane.origin[0] + plateOffset[0] - printer.bed / 2,
        plane.origin[1] + plateOffset[1] - printer.depth / 2,
        plane.origin[2],
      ],
      'normal': plane.normal,
      'connectors': plane.options,
      'selectedConnector': plane.activeConnector,
      'radius': plane.radius,
      'tool': plane.tool,
      'enabled': !busy,
    };
  }

  Future<void> applyCut() async {
    final plane = _cutPlane;
    if (busy ||
        plane == null ||
        selection?.id != plane.id ||
        revision != plane.revision ||
        selectedTab != 0) {
      return;
    }
    if (!plane.intersects || plane.connectorIssue != null) {
      error = plane.connectorIssue ?? 'The cut plane is outside the model.';
      notifyListeners();
      return;
    }
    await geometryAction(
      'cut',
      options: {
        ...plane.options,
        'origin': plane.origin,
        'normal': plane.normal,
        'planeXAxis': plane.axisU,
      },
    );
  }

  String paintTool = 'none';
  int paintValue = 1;
  double brushRadius = 4;
  PaintSelection paintSelection = PaintSelection.brush;
  double smartFillAngle = 30;
  double _paintHeightStart = 0, _paintHeightEnd = 10;
  int paintConfiguration = 0;
  bool _resolvingPaint = false;

  double get paintHeightLimit {
    var limit = 1.0;
    for (final range in _viewportObjects) {
      if (range['plate'] == activePlate &&
          range['volumeType'] == 'part' &&
          (range['count'] as int) > 0) {
        limit = math.max(limit, (range['bounds'] as List<double>)[5]);
      }
    }
    return limit;
  }

  ({double start, double end}) get paintHeights {
    final limit = paintHeightLimit;
    return (
      start: math.min(_paintHeightStart, limit),
      end: math.min(_paintHeightEnd, limit),
    );
  }

  void configurePaint({
    String? tool,
    int? value,
    double? radius,
    PaintSelection? selection,
    double? angle,
    ({double start, double end})? heights,
  }) {
    if (busy) return;
    if (tool != null &&
        ['none', 'material', 'support', 'seam', 'fuzzy'].contains(tool)) {
      paintTool = tool;
    }
    paintValue = (value ?? paintValue).clamp(
      0,
      paintTool == 'material' ? filamentNames.length : 2,
    );
    if (radius != null && radius.isFinite) brushRadius = radius.clamp(.5, 30);
    if (selection != null) paintSelection = selection;
    if (angle != null && angle.isFinite) smartFillAngle = angle.clamp(0, 180);
    if (heights != null &&
        heights.start.isFinite &&
        heights.end.isFinite &&
        heights.start <= heights.end) {
      final limit = paintHeightLimit;
      _paintHeightStart = heights.start.clamp(0, limit);
      _paintHeightEnd = heights.end.clamp(0, limit);
    }
    paintConfiguration++;
    notifyListeners();
  }

  SceneObject? _paintTarget(
    String id,
    String tool,
    int value,
    int sceneRevision,
  ) {
    if (_disposed ||
        busy ||
        revision != sceneRevision ||
        tool != paintTool ||
        value != paintValue ||
        !['material', 'support', 'seam', 'fuzzy'].contains(tool) ||
        value < 0 ||
        value > (tool == 'material' ? filamentNames.length : 2)) {
      return null;
    }
    return objects
        .where(
          (o) =>
              o.id == id &&
              o.plate == activePlate &&
              o.printable &&
              o.volumeType == 'part',
        )
        .firstOrNull;
  }

  Future<bool> paintRegion(
    String id,
    int seed,
    String tool,
    int value,
    int sceneRevision,
    int configuration,
  ) async {
    if (_resolvingPaint ||
        selectedTab != 0 ||
        paintSelection == PaintSelection.brush ||
        paintConfiguration != configuration) {
      return false;
    }
    final object = _paintTarget(id, tool, value, sceneRevision);
    if (object == null || seed < 0 || seed >= object.mesh.triangleCount) {
      return false;
    }
    final paint = object.paint[tool];
    Uint8List? barriers;
    if (paintSelection == PaintSelection.bucket &&
        paint != null &&
        paint.isNotEmpty) {
      final unpainted = tool == 'material' ? object.filament : 0;
      final seedState = paint[seed] ?? unpainted;
      barriers = Uint8List(object.mesh.triangleCount);
      if (seedState != unpainted) barriers.fillRange(0, barriers.length, 1);
      for (final entry in paint.entries) {
        barriers[entry.key] = entry.value == seedState ? 0 : 1;
      }
    }
    final heights = paintHeights;
    _resolvingPaint = true;
    try {
      final faces = await compute(selectPaintRegion, (
        vertices: object.mesh.vertices,
        selection: paintSelection,
        seed: seed,
        angle: smartFillAngle,
        scale: object.scale,
        rotation: object.rotation,
        positionZ: object.position[2],
        minimumZ: heights.start,
        maximumZ: heights.end,
        bucketBarriers: barriers,
      ));
      if (selectedTab != 0 ||
          paintConfiguration != configuration ||
          _paintTarget(id, tool, value, sceneRevision) != object) {
        return false;
      }
      return _applyPaint(object, faces, tool, value);
    } finally {
      _resolvingPaint = false;
    }
  }

  bool paintFaces(
    String id,
    List<int> faces,
    String tool,
    int value,
    int sceneRevision,
  ) {
    final o = _paintTarget(id, tool, value, sceneRevision);
    if (paintSelection != PaintSelection.brush ||
        o == null ||
        faces.any((f) => f < 0 || f >= o.mesh.triangleCount)) {
      return false;
    }
    return _applyPaint(o, faces, tool, value);
  }

  bool _applyPaint(SceneObject o, List<int> faces, String tool, int value) {
    final previous = o.paint[tool] ?? const <int, int>{};
    final data = updateFacetPaint(previous, o.mesh.triangleCount, faces, value);
    if (identical(data, previous)) return false;
    _checkpoint();
    if (tool == 'support' && value > 0) {
      overrides = {...overrides, 'enable_support': '1'};
    }
    final updated = o.copyWith(
      paint: Map.unmodifiable({
        ...o.paint,
        tool: data,
      }),
    );
    _replace(updated);
    _changed(paintUpdate: updated);
    return true;
  }

  void clearPaint() {
    final object = selection;
    if (busy || object == null || object.paint.isEmpty) return;
    _checkpoint();
    final updated = object.copyWith(paint: const {});
    _replace(updated);
    _changed(paintUpdate: updated);
  }

  bool get hasSelection => _selectedIds.isNotEmpty;
  bool get plateLocked => lockedPlates.contains(activePlate);
  int activePlate = 0, revision = 0, selectedTab = 0, previewLayer = 0;
  int previewFirstLayer = 0;
  String? error, output, projectPath;
  String projectName = 'Untitled',
      status = 'Ready',
      processName = '',
      filamentName = '';
  PrinterProfile printer = PrinterProfile.p1s;
  Map<String, String> overrides = {};
  Map<String, dynamic> baseProfile = {};
  Set<String> filamentKeys = {};
  Set<String> processKeys = {};
  List<Map<String, dynamic>> userPresets = [];
  UserPresets? _userLibrary;
  PrinterSetupStore? setupStore;
  PrinterConnectionStore? connectionStore;
  Map<String, PrinterConnectionConfig> printerConnections = const {};

  // The Device form remembers a physical printer independently of the
  // Wi-Fi settings that tie a print job destination to a slicing profile.
  static String _bambuDeviceKey(String? printerId) =>
      ':bambu-device:${printerId ?? ''}';

  PrinterConnectionConfig? rememberedBambuLanConnection(String? printerId) {
    final config = printerConnections[_bambuDeviceKey(printerId)];
    return config?.hostType == PrintHostType.bambuLan ? config : null;
  }

  PrinterConnectionConfig? get activePrinterConnection {
    final active = printerConnections[printer.id];
    if (active == null ||
        (active.hostType == PrintHostType.bambuLan) != printer.isBambu) {
      return null;
    }
    return active;
  }

  /// Whether the active printer has a configured or active network connection
  /// (Bambu Lab LAN or an OrcaSlicer Wi-Fi print host).
  bool get hasNetworkPrinter =>
      (printer.isBambu && network.connected) || activePrinterConnection != null;

  /// Bambu accepts a LAN file transfer only. Other hosts may start jobs.
  bool get supportsDirectPrintUpload {
    if (printer.isBambu && network.connected) return true;
    final type = activePrinterConnection?.hostType;
    if (type == null) return false;
    return switch (type) {
      PrintHostType.moonraker ||
      PrintHostType.octoprint ||
      PrintHostType.prusaLink ||
      PrintHostType.duet ||
      PrintHostType.bambuLan => true,
      _ => false,
    };
  }

  String? _importedGcodePath;
  String? _importedGcodeName;
  bool _importedProjectProfile = false;
  bool get hasImportedGcode => output != null && output == _importedGcodePath;

  bool get canPrintToNetwork =>
      !busy &&
      !network.busy &&
      (_printSelection() != null ||
          (!supportsDirectPrintUpload && hasNetworkPrinter && output != null));

  _PrintSelection? _printSelection({
    bool hostOnly = false,
    bool connectedLanOnly = false,
  }) {
    final connection = activePrinterConnection;
    if (printer.isBambu && hostOnly || !printer.isBambu && connectedLanOnly) {
      return null;
    }
    final useLan = printer.isBambu;
    final lan = useLan ? network.printDestination : null;
    if (useLan) {
      if (lan == null) {
        if (connectedLanOnly ||
            network.connected ||
            connection == null ||
            connection.hostType != PrintHostType.bambuLan ||
            connection.validate() != null) {
          return null;
        }
      } else if (network.model != printer.label) {
        return null;
      }
    }
    if (!useLan &&
        (connection?.normalizedBaseUri() == null ||
            !const {
              PrintHostType.moonraker,
              PrintHostType.octoprint,
              PrintHostType.prusaLink,
              PrintHostType.duet,
            }.contains(connection?.hostType))) {
      return null;
    }
    final path = output;
    if (path == null) return null;
    if (useLan &&
        (!path.toLowerCase().endsWith('.gcode') ||
            (hasImportedGcode && !_validLanFileName(_importedGcodeName)))) {
      return null;
    }
    return (
      path: path,
      project: projectName,
      imported: hasImportedGcode,
      importedName: hasImportedGcode ? _importedGcodeName : null,
      importedProjectProfile: _importedProjectProfile,
      process: processName,
      materials: filamentNames.join(', '),
      layerHeight: setting('layer_height'),
      profile: printer,
      revision: revision,
      plate: activePlate,
      connection: connection,
      lan: lan,
      useLan: useLan,
    );
  }

  Future<PrintJob?> preparePrintJob({
    bool hostOnly = false,
    bool connectedLanOnly = false,
  }) async {
    if (busy || network.busy) return null;
    final selection = _printSelection(
      hostOnly: hostOnly,
      connectedLanOnly: connectedLanOnly,
    );
    if (selection == null) return null;
    try {
      final digest = await _printDigest(
        selection.path,
        plainGcode: selection.useLan,
      );
      if (_disposed ||
          busy ||
          network.busy ||
          selection !=
              _printSelection(
                hostOnly: hostOnly,
                connectedLanOnly: connectedLanOnly,
              )) {
        return null;
      }
      return PrintJob._(this, selection, digest, hostOnly, connectedLanOnly);
    } catch (e) {
      error = e is FormatException
          ? e.message
          : 'The print file is unavailable.';
      notifyListeners();
      return null;
    }
  }

  static bool _validLanFileName(String? name) =>
      name != null &&
      name.length > 6 &&
      name.length <= 255 &&
      name.toLowerCase().endsWith('.gcode') &&
      !RegExp(
        r'[\x00-\x1f\x7f-\x9f/\\\u202a-\u202e\u2066-\u2069]',
      ).hasMatch(name);

  /// Preview and slicing services are intentionally bypassed for an already
  /// sliced file chosen on the standalone LAN page. Bind consent to both the
  /// original bytes and the authenticated connection for the entire dialog.
  Future<PrintJob?> prepareStandaloneGcode(XFile file) async {
    if (_disposed || busy || network.busy) return null;
    final destination = network.printDestination;
    final model = network.model;
    if (destination == null || model == null) return null;
    if (!_validLanFileName(file.name)) {
      error = 'Choose a plain .gcode file for Bambu LAN.';
      return null;
    }
    error = null;
    try {
      final digest = await _printDigest(
        file.path,
        picked: file,
        plainGcode: true,
      );
      if (_disposed ||
          busy ||
          network.busy ||
          destination != network.printDestination ||
          model != network.model) {
        return null;
      }
      final _PrintSelection selection = (
        path: file.path,
        project: file.name.substring(0, file.name.length - 6),
        imported: true,
        importedName: file.name,
        importedProjectProfile: false,
        process: '',
        materials: '',
        layerHeight: '',
        profile: printer,
        revision: revision,
        plate: activePlate,
        connection: null,
        lan: destination,
        useLan: true,
      );
      return PrintJob._(this, selection, digest, false, true, file, model);
    } on FormatException catch (e) {
      error = e.message;
    } on Exception {
      error = 'The print file is unavailable.';
    }
    return null;
  }

  Future<PrintHostActionResult> printToNetwork(
    PrintJob job, {
    bool start = true,
    bool acceptImported = false,
  }) async {
    const changed = PrintHostActionResult(
      false,
      'The print file or printer connection changed. Review the job again.',
    );
    final selection = job._selection;
    bool matchesSelection() {
      if (_disposed) return false;
      if (job._picked != null) {
        return selection.useLan &&
            selection.imported &&
            selection.lan != null &&
            selection.lan == network.printDestination &&
            job._model == network.model;
      }
      return selection ==
          _printSelection(
            hostOnly: job._hostOnly,
            connectedLanOnly: job._connectedLanOnly,
          );
    }

    if (selection.useLan && start) {
      return const PrintHostActionResult(
        false,
        'Start the print on the Bambu printer after upload.',
      );
    }
    if (busy ||
        network.busy ||
        job._owner != this ||
        job._used ||
        !matchesSelection()) {
      return changed;
    }
    if ((selection.useLan || start) &&
        job.requiresCompatibilityApproval &&
        !acceptImported) {
      return const PrintHostActionResult(
        false,
        'Confirm printer compatibility for this job first.',
      );
    }

    job._used = true;
    busy = true;
    error = null;
    status = start
        ? 'Preparing confirmed print job …'
        : 'Preparing print file …';
    notifyListeners();
    Directory? staging;
    try {
      final parent = job._picked == null
          ? File(selection.path).parent
          : await _work.directory;
      staging = await parent.createTemp('print-job-');
      final artifact = File('${staging.path}/job.gcode');
      final copy = await artifact.open(mode: FileMode.writeOnly);
      final Digest digest;
      try {
        digest = await _printDigest(
          selection.path,
          picked: job._picked,
          plainGcode: selection.useLan,
          copy: copy,
        );
      } finally {
        await copy.close();
      }
      if (job._digest != digest || !matchesSelection()) return changed;

      final connection = selection.connection;
      if (!selection.useLan) {
        final result = await hostClient.uploadGcode(
          connection!,
          artifact.path,
          job.fileName,
          startPrint: start,
        );
        status = result.ok ? result.message : 'Print upload failed';
        error = result.ok ? null : result.message;
        return result;
      }

      var destination = selection.lan;
      if (destination == null) {
        await network.connect(
          host: connection!.host,
          serial: connection.serialNumber,
          code: connection.accessCode,
          printer: selection.profile.label,
        );
        destination = network.printDestination;
        if (destination == null ||
            destination.host != connection.host.trim() ||
            destination.serial != connection.serialNumber.trim()) {
          return PrintHostActionResult(
            false,
            network.error ?? 'Could not connect to the confirmed printer.',
          );
        }
        if (selection != _printSelection()?.withLanRemoved()) return changed;
      }
      if (network.busy ||
          destination != network.printDestination ||
          network.model != (job._model ?? selection.profile.label)) {
        return changed;
      }
      await network.sendPrint(
        artifact.path,
        job.fileName,
        start: false,
        expectedDestination: destination,
      );
      if (_disposed || destination != network.printDestination) return changed;
      error = network.error;
      status = error ?? 'Print file uploaded.';
      return PrintHostActionResult(error == null, status);
    } on FileSystemException {
      return changed;
    } on FormatException catch (e) {
      return PrintHostActionResult(false, e.message);
    } finally {
      if (staging != null) {
        await staging.delete(recursive: true).catchError((_) => staging!);
      }
      if (status.startsWith('Preparing ')) status = 'Print job was not sent';
      busy = false;
      notifyListeners();
    }
  }

  static Future<Digest> _printDigest(
    String path, {
    RandomAccessFile? copy,
    XFile? picked,
    required bool plainGcode,
  }) => sha256
      .bind(
        _printBytes(path, picked: picked, copy: copy, plainGcode: plainGcode),
      )
      .single;

  static Stream<List<int>> _printBytes(
    String path, {
    RandomAccessFile? copy,
    XFile? picked,
    required bool plainGcode,
  }) async* {
    const maxBytes = 512 * 1024 * 1024;
    var size = 0;
    await for (final chunk in picked?.openRead() ?? File(path).openRead()) {
      size += chunk.length;
      if (size > maxBytes) {
        throw const FormatException('Print files must not exceed 512 MB.');
      }
      // Reject common binary containers before showing a LAN confirmation.
      // FTPS also enforces a complete text check immediately before transfer.
      if (plainGcode && chunk.contains(0)) {
        throw const FormatException(
          'Choose a plain .gcode file for Bambu LAN.',
        );
      }
      if (copy != null) await copy.writeFrom(chunk);
      yield chunk;
    }
    if (size == 0) throw const FormatException('The print file is empty.');
  }

  List<String> configuredPrinterIds = [];
  List<ImportedPrinter> _importedPrinters = const [];
  List<PrinterProfile> get availablePrinters => _importedPrinters.isEmpty
      ? PrinterProfile.values
      : [...PrinterProfile.values, ..._importedPrinters];
  bool get printerIsImported => printer is ImportedPrinter;
  PrinterProfile get _catalogPrinter => switch (printer) {
    ImportedPrinter p => p.source.base,
    _ => printer,
  };
  bool needsPrinterSetup = false;
  List<PrinterProfile> get configuredPrinters {
    if (configuredPrinterIds.isEmpty) return const [];
    final byId = {for (final p in availablePrinters) p.id: p};
    return [
      for (final id in configuredPrinterIds)
        if (byId.containsKey(id)) byId[id]!,
    ];
  }

  List<SceneObject> _clipboard = [];
  bool get canPaste => _clipboard.isNotEmpty && !busy;
  List<SceneObject> get selectedObjects =>
      plateObjects.where((o) => selectedIds.contains(o.id)).toList();
  final Map<int, PlateSlice> plateSlices = {};
  Map<int, List<LayerEvent>> _layerEvents = {};
  final _layerEventDraftPreviews = <int, String>{};
  final _layerEventNumbers = <int, Map<int, int>>{};

  int? layerEventNumber(int height) => _layerEventNumbers[activePlate]?[height];

  List<LayerEvent> get layerEvents => _layerEvents[activePlate] ?? const [];
  bool get layerEventsNeedSlice =>
      _layerEventDraftPreviews.containsKey(activePlate);
  bool get canEditLayerEvents =>
      !busy &&
      !hasImportedGcode &&
      toolpath != null &&
      (plateSlices[activePlate]?.gcode == output && output != null ||
          layerEventsNeedSlice);

  String? layerEventCommandFor(LayerEventKind kind, {int? plate}) {
    String effective(String key) =>
        overrides[key] ?? baseProfile[key]?.toString() ?? '';
    if (effective('print_sequence') == 'by object' ||
        effective('spiral_mode') == '1' ||
        (kind == LayerEventKind.filamentChange &&
            usedFilamentsOnPlate(plate ?? activePlate).length != 1)) {
      return null;
    }
    return layerEventCommand(
      kind,
      pauseGcode: effective('machine_pause_gcode'),
      flavor: effective('gcode_flavor'),
      bambu: printer.isBambu,
    );
  }

  void setLayerEvent(LayerEventKind kind, {String? color}) {
    final layers = toolpath?.layers;
    if (!canEditLayerEvents ||
        layers == null ||
        previewLayer < 0 ||
        previewLayer >= layers.length ||
        layerEventCommandFor(kind) == null) {
      return;
    }
    final height = LayerEvent.heightFor(layers[previewLayer].z);
    if ((layerEventNumber(height) ?? 0) <= 1) return;
    if (layerEvents.any((event) =>
        event.height == height && event.kind == kind && event.color == color)) {
      return;
    }
    final event = LayerEvent.fromJson(
      LayerEvent(height, kind, color: color).toJson(),
    );
    final updated = [
      ...layerEvents.where((event) => event.height != height),
      event,
    ];
    if (updated.length > LayerEvent.maximumCount) return;
    updated.sort((a, b) => a.height.compareTo(b.height));
    _editLayerEvents(updated);
  }

  void removeLayerEvent(int height) {
    if (busy ||
        hasImportedGcode ||
        !layerEvents.any((event) => event.height == height)) {
      return;
    }
    _editLayerEvents(
      layerEvents.where((event) => event.height != height).toList(),
    );
  }

  void _editLayerEvents(List<LayerEvent> events) {
    _checkpoint();
    if (events.isEmpty) {
      _layerEvents.remove(activePlate);
    } else {
      _layerEvents[activePlate] = List.unmodifiable(events);
    }
    final result = plateSlices.remove(activePlate);
    if (result != null) {
      _layerEventDraftPreviews[activePlate] = result.preview;
      unawaited(_work.discard(result.gcode));
      unawaited(_work.discard(result.package));
    }
    revision++;
    output = null;
    printPackage = null;
    error = null;
    status = 'Slice this plate to apply layer events.';
    notifyListeners();
  }

  List<String> get filamentNames =>
      (baseProfile['filament_settings_id'] as List? ?? [filamentName])
          .cast<String>();

  int _filamentColorVersion = 0;
  int get filamentColorVersion => _filamentColorVersion;

  bool get isMultiExtruder => printer.extruders > 1;

  bool get isSingleExtruderMultiMaterial {
    final raw = baseProfile['single_extruder_multi_material'];
    if (raw == null) return printer.isBambu;
    return '$raw' == '1' || raw == true;
  }

  /// Matches OrcaSlicer's `Sidebar::should_show_SEMM_buttons()`:
  /// dynamic AMS / MMU / CFS / ACE multi-material printers allow adding and
  /// removing filament slots freely (up to 16).
  bool get isDynamicMultiMaterial =>
      isSingleExtruderMultiMaterial || printer.isBambu;

  /// Matches OrcaSlicer's fixed multi-extruder / toolchanger / IDEX mode:
  /// physical extruder slots match `printer.extruders` (e.g. 4 on Snapmaker U1).
  bool get isFixedMultiExtruder =>
      printer.extruders > 1 && !isDynamicMultiMaterial;

  /// Derived directly from the active OrcaSlicer printer profile: true when the
  /// printer has multiple nozzles/toolheads OR single-extruder multi-material
  /// (AMS / MMU / CFS / ACE) support.
  bool get supportsMultiColor =>
      printer.extruders > 1 || isDynamicMultiMaterial;

  /// Per-slot virtual mixed-filament flags (`filament_is_mixed`).
  List<bool> get filamentIsMixedFlags {
    final count = math.max(1, filamentNames.length);
    final raw = baseProfile['filament_is_mixed'];
    return List<bool>.generate(count, (i) {
      if (raw is List && i < raw.length) {
        return '${raw[i]}' == '1' || raw[i] == true;
      }
      return false;
    });
  }

  List<int> get physicalFilamentIndices {
    final flags = filamentIsMixedFlags;
    return [
      for (var i = 0; i < flags.length; i++)
        if (!flags[i]) i,
    ];
  }

  List<int> get mixedFilamentIndices {
    final flags = filamentIsMixedFlags;
    return [
      for (var i = 0; i < flags.length; i++)
        if (flags[i]) i,
    ];
  }

  int get physicalFilamentCount => physicalFilamentIndices.length;

  /// Returns 1-based physical component slot indices for mixed filament [slot].
  List<int> mixedComponentsForSlot(int slot) {
    final raw = baseProfile['filament_mixed_components'];
    if (raw is! List || slot < 0 || slot >= raw.length) return const [];
    return '${raw[slot]}'
        .split(',')
        .map((s) => int.tryParse(s.trim()))
        .whereType<int>()
        .toList();
  }

  /// Returns component mixing ratios (summing to 1.0) for mixed filament [slot].
  List<double> mixedRatiosForSlot(int slot) {
    final raw = baseProfile['filament_mixed_sublayer_ratios'];
    if (raw is! List || slot < 0 || slot >= raw.length) return const [];
    return '${raw[slot]}'
        .split(',')
        .map((s) => double.tryParse(s.trim()))
        .whereType<double>()
        .toList();
  }

  /// Adds an OrcaSlicer 2.5.4 virtual mixed-color filament composed of 2–3
  /// physical filaments (`oneBasedComponents`) with [ratios] summing to 1.0.
  Future<void> addMixedFilament({
    required List<int> oneBasedComponents,
    required List<double> ratios,
    String? customName,
  }) async {
    if (busy ||
        !supportsMultiColor ||
        filamentNames.length >= 16 ||
        oneBasedComponents.length < 2 ||
        oneBasedComponents.length > 3 ||
        oneBasedComponents.length != ratios.length) {
      return;
    }
    final physCount = physicalFilamentCount;
    if (physCount < 2) return;
    final cleanComponents = [
      for (final c in oneBasedComponents) c.clamp(1, filamentNames.length),
    ];
    final sum = ratios.fold(0.0, (a, b) => a + math.max(0.05, b));
    final normRatios = [
      for (final r in ratios) math.max(0.05, r) / (sum > 0 ? sum : 1.0),
    ];
    final currentColors = filamentColors;
    var rSum = 0.0, gSum = 0.0, bSum = 0.0;
    for (var i = 0; i < cleanComponents.length; i++) {
      final col = currentColors[cleanComponents[i] - 1];
      rSum += col.r * normRatios[i];
      gSum += col.g * normRatios[i];
      bSum += col.b * normRatios[i];
    }
    final blended = Color.from(
      alpha: 1.0,
      red: rSum.clamp(0.0, 1.0),
      green: gSum.clamp(0.0, 1.0),
      blue: bSum.clamp(0.0, 1.0),
    );
    final mixedHex = FilamentPalette.toHex(blended);
    final label = customName?.trim().isNotEmpty == true
        ? customName!.trim()
        : 'Mix ${cleanComponents.join('+')}';

    _checkpoint();
    final next = Map<String, dynamic>.from(baseProfile);
    final names = [...filamentNames, label];
    final targetCount = names.length;
    final seedIndex = cleanComponents.first - 1;

    for (final key in next.keys.toList()) {
      if (key == 'filament_settings_id' ||
          key == 'filament_colour' ||
          key == 'filament_map' ||
          key == 'flush_volumes_matrix' ||
          key == 'flush_volumes_vector' ||
          key == 'filament_is_mixed' ||
          key == 'filament_mixed_components' ||
          key == 'filament_mixed_sublayer_ratios' ||
          key == 'nozzle_diameter' ||
          key == 'extruder_colour' ||
          key == 'extruder_offset' ||
          key == 'printable_area' ||
          key == 'extruder_printable_area') {
        continue;
      }
      final val = next[key];
      if (val is List &&
          val.length == targetCount - 1 &&
          (filamentKeys.contains(key) || key.startsWith('filament_'))) {
        final seed = val.isNotEmpty
            ? val[seedIndex.clamp(0, val.length - 1)]
            : '0';
        next[key] = [...val, seed];
      }
    }

    final colors = [...filamentColorHexes, mixedHex];
    final mapInts = [...filamentExtruderMap, filamentExtruderMap[seedIndex]];
    final isMixed = [
      for (final flag in filamentIsMixedFlags) flag ? '1' : '0',
      '1',
    ];
    final compList = List<String>.generate(targetCount, (i) {
      if (i == targetCount - 1) return cleanComponents.join(',');
      final existing = baseProfile['filament_mixed_components'];
      return existing is List && i < existing.length ? '${existing[i]}' : '';
    });
    final ratioList = List<String>.generate(targetCount, (i) {
      if (i == targetCount - 1) {
        return normRatios.map((v) => v.toStringAsFixed(2)).join(',');
      }
      final existing = baseProfile['filament_mixed_sublayer_ratios'];
      return existing is List && i < existing.length ? '${existing[i]}' : '';
    });

    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: [for (final hex in colors) FilamentPalette.parseHex(hex)],
      extruderMap: mapInts,
    );

    next['filament_settings_id'] = names;
    next['filament_colour'] = colors;
    next['filament_map'] = [for (final e in mapInts) '$e'];
    next['filament_is_mixed'] = isMixed;
    next['filament_mixed_components'] = compList;
    next['filament_mixed_sublayer_ratios'] = ratioList;
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      targetCount,
    );
    _updateFilamentProfile(next, cloneSlot: seedIndex);
    _filamentColorVersion++;
    _changed();
    status = 'Added mixed filament ($label)';
    await _run('Adding mixed filament …', _refreshSchema);
  }

  /// Removes the last virtual mixed filament slot (never removes fixed physical
  /// toolheads).
  Future<void> removeLastMixedFilament() async {
    final mixed = mixedFilamentIndices;
    if (busy || mixed.isEmpty) return;
    await removeLastFilament();
  }

  /// Parsed per-extruder nozzle diameters (e.g. `[0.4, 0.4, 0.4, 0.4]` on
  /// Snapmaker U1 or `[0.4, 0.6, 0.4, 0.6]` on mixed-nozzle setups).
  List<double> get nozzleDiameters {
    final raw =
        overrides['nozzle_diameter']?.split(',') ??
        baseProfile['nozzle_diameter'];
    final count = math.max(1, printer.extruders);
    if (raw is List && raw.isNotEmpty) {
      return List<double>.generate(count, (i) {
        final item = raw[i < raw.length ? i : raw.length - 1];
        return double.tryParse('$item') ?? printer.nozzle;
      });
    }
    return List<double>.filled(count, printer.nozzle);
  }

  /// True when a multi-extruder printer has at least two different nozzle sizes
  /// configured in this project (experimental OrcaSlicer 2.5.4 mode).
  bool get hasMixedNozzleSizes =>
      printer.extruders > 1 && MixedNozzleHelper.hasMixedSizes(nozzleDiameters);

  double get minNozzleDiameter =>
      MixedNozzleHelper.minDiameter(nozzleDiameters, fallback: printer.nozzle);

  double get maxNozzleDiameter =>
      MixedNozzleHelper.maxDiameter(nozzleDiameters, fallback: printer.nozzle);

  String get nozzleSummaryLabel =>
      MixedNozzleHelper.summaryLabel(nozzleDiameters);

  String get perToolheadNozzleSummary => MixedNozzleHelper.perToolheadSummary(
    nozzleDiameters,
    isBambu: printer.isBambu,
  );

  /// True when the active plate actually prints with at least two different
  /// physical nozzle diameters.
  bool plateUsesMixedNozzles(int plate) {
    if (!hasMixedNozzleSizes) return false;
    final used = usedFilamentsOnPlate(plate);
    if (used.length < 2) return false;
    final map = filamentExtruderMap;
    final diameters = nozzleDiameters;
    final activeDiameters = <double>[
      for (final slot in used)
        diameters[(map[(slot - 1).clamp(0, map.length - 1)] - 1).clamp(
          0,
          diameters.length - 1,
        )],
    ];
    return MixedNozzleHelper.hasMixedSizes(activeDiameters);
  }

  Map<String, String?>? _preMixedNozzleOverrides;

  /// Hex color strings (`#RRGGBB`) for each project filament slot.
  List<String> get filamentColorHexes {
    final count = math.max(1, filamentNames.length);
    final raw = baseProfile['filament_colour'];
    return List<String>.generate(count, (i) {
      if (raw is List && i < raw.length && '${raw[i]}'.trim().isNotEmpty) {
        return FilamentPalette.toHex(
          FilamentPalette.parseHex(
            '${raw[i]}',
            fallback: FilamentPalette.parseHex(
              FilamentPalette.defaultHexForSlot(i),
            ),
          ),
        );
      }
      return FilamentPalette.defaultHexForSlot(i);
    });
  }

  /// Flutter `Color` objects for each project filament slot.
  List<Color> get filamentColors => [
    for (final hex in filamentColorHexes) FilamentPalette.parseHex(hex),
  ];

  /// Normalized RGBA `[r, g, b, 1.0]` lists passed to OpenGL / Metal viewports.
  List<List<double>> get filamentColorRgba => [
    for (final color in filamentColors) FilamentPalette.toRgbaList(color),
  ];

  /// 1-based physical extruder / toolhead index (`1..printer.extruders`) for
  /// every project filament slot.
  List<int> get filamentExtruderMap {
    final count = math.max(1, filamentNames.length);
    final maxExt = math.max(1, printer.extruders);
    final raw = baseProfile['filament_map'];
    return List<int>.generate(count, (i) {
      if (raw is List && i < raw.length) {
        final parsed = int.tryParse('${raw[i]}');
        if (parsed != null && parsed >= 1 && parsed <= maxExt) {
          return parsed;
        }
      }
      return maxExt > 1 ? (i % maxExt) + 1 : 1;
    });
  }

  /// `N × N` flushing / purge volume matrix in mm³.
  List<int> get flushVolumesMatrix {
    final n = math.max(1, filamentNames.length);
    final raw = baseProfile['flush_volumes_matrix'];
    if (raw is List && raw.length == n * n) {
      return [
        for (final entry in raw) (int.tryParse('$entry') ?? 0).clamp(0, 1200),
      ];
    }
    return FlushVolumeCalculator.computeMatrix(
      colors: filamentColors,
      extruderMap: filamentExtruderMap,
    );
  }

  bool get primeTowerEnabled {
    if (overrides.containsKey('enable_prime_tower')) {
      return overrides['enable_prime_tower'] == '1';
    }
    return usedFilamentsOnPlate(activePlate).length > 1;
  }

  /// Set of 1-based project filament slots actually referenced by objects or
  /// color-painted facets on [plate].
  Set<int> usedFilamentsOnPlate(int plate) {
    final maxSlot = math.max(1, filamentNames.length);
    final used = <int>{};
    for (final o in printableObjects(plate)) {
      if (o.volumeType == 'part') {
        final base = o.filament.clamp(1, maxSlot);
        used.add(base);
        final painted = o.paint['material'];
        if (painted != null) {
          for (final slot in painted.values) {
            if (slot >= 1 && slot <= maxSlot) used.add(slot);
          }
        }
      }
    }
    if (used.isEmpty) used.add(1);
    return used;
  }

  Set<int> get usedFilamentsOnActivePlate => usedFilamentsOnPlate(activePlate);

  String toolheadLabelForSlot(int zeroBasedSlot, {bool compact = false}) {
    final map = filamentExtruderMap;
    final ext = zeroBasedSlot < map.length ? map[zeroBasedSlot] : 1;
    return FilamentPalette.toolheadLabel(
      ext,
      printer.extruders,
      isBambu: printer.isBambu,
      compact: compact,
    );
  }

  List<Map<String, dynamic>> fields = [];
  Map<String, String> values = {};
  PresetCatalog? catalog;
  bool busy = false, slicing = false, _disposed = false, _cancel = false;
  bool orienting = false, showLabels = false;
  bool get canAutoOrient =>
      !busy &&
      !plateLocked &&
      plateObjects.any((o) => o.printable && o.parentId == null);
  double progress = 0;
  Toolpath? toolpath;
  MeshData? renderedMesh;
  final network = PrinterController();
  String? printPackage;
  final _slicer = SlicerEngine();
  final slicingServer = SlicingServerSettings.instance;
  RemoteEngineError? _remoteError;
  bool get needsSlicingServer =>
      slicingServer.useRemote && slicingServer.config == null;
  bool get canRecoverOnDevice =>
      Platform.isIOS &&
      !slicingServer.requiredRemote &&
      slicingServer.useRemote &&
      (needsSlicingServer ||
          (error != null && _remoteError?.message == error));

  Future<void> useOnDeviceSlicing() async {
    if (_disposed || busy || slicingServer.requiredRemote) return;
    await _run('Loading preset …', () async {
      try {
        await slicingServer.useOnDevice();
      } catch (_) {
        throw const FormatException(
          'Could not save the protected server settings.',
        );
      }
      await _applyProfileSchema(checkCompatibility: true);
    });
  }

  Future<void> refreshSlicingServer() async {
    if (_disposed || busy) return;
    if (Platform.isIOS) {
      await _run(
        'Loading preset …',
        () => _applyProfileSchema(checkCompatibility: true),
      );
    } else {
      if (error == serverRequired.message) error = null;
      notifyListeners();
    }
  }

  final WorkspaceEngine _native;
  final List<_Snapshot> _undo = [], _redo = [];
  SceneObject? get selection => _selectedIds.length == 1
      ? objects.where((o) => o.id == selectedId).firstOrNull
      : null;
  List<SceneObject> get plateObjects =>
      objects.where((o) => o.plate == activePlate).toList();
  bool get canUndo => _undo.isNotEmpty && !busy;
  bool get canRedo => _redo.isNotEmpty && !busy;
  List<Map<String, dynamic>> get processes =>
      catalog?.compatible([
        ...catalog!.processes,
        ...userPresets.where((p) => p['kind'] == 'process'),
      ], _catalogPrinter.presetName) ??
      [];
  List<Map<String, dynamic>> get filaments =>
      catalog?.compatible([
        ...catalog!.filaments,
        ...userPresets.where((p) => p['kind'] == 'filament'),
      ], _catalogPrinter.presetName) ??
      [];
  @override
  void dispose() {
    _disposed = true;
    _cancel = true;
    _slicer.cancel();
    unawaited(_work.close());
    network.dispose();
    super.dispose();
  }

  Future<void> initialize({bool restoreSavedPrinter = false}) async {
    busy = true;
    try {
      await loadPrinterConnections();
      await slicingServer.load();
      catalog = await PresetCatalog.load();
      if (storeClient) {
        await loadProfileFields();
        PrinterProfile.loadServerPrinters(catalog!.machines);
        printer = PrinterProfile.values.firstWhere(
          (p) => p.id == printer.id,
          orElse: () => PrinterProfile.values.first,
        );
      }
      if (setupStore == null && (Platform.isIOS || Platform.isAndroid)) {
        final docs = await getApplicationDocumentsDirectory();
        await WorkFiles.cleanLegacy(docs);
        setupStore = PrinterSetupStore(File('${docs.path}/printer-setup.json'));
      }
      if (setupStore != null) {
        final setup = await setupStore!.read();
        _importedPrinters = setup.imported;
        configuredPrinterIds = setup.selectedPresetIds;
        needsPrinterSetup = !setup.completed;
        if (restoreSavedPrinter && setup.completed) {
          final preferred = setup.resolveActive();
          if (preferred != null) printer = preferred;
        }
      }
      try {
        await _loadProfile();
      } on RemoteEngineError catch (failure) {
        _setOperationError(failure);
      }
      if (Platform.isIOS || Platform.isAndroid) {
        _userLibrary = UserPresets(
          File(
            '${(await getApplicationDocumentsDirectory()).path}/user-presets.json',
          ),
        );
        userPresets = await _userLibrary!.read();
      }
    } catch (e) {
      _setOperationError(e);
    } finally {
      busy = false;
    }
    notifyListeners();
    if (error == null) await _autoSyncU1Filaments();
  }

  Future<PrinterConnectionStore?> _openPrinterConnectionStore() async {
    if (connectionStore == null && (Platform.isIOS || Platform.isAndroid)) {
      final docs = await getApplicationDocumentsDirectory();
      connectionStore = PrinterConnectionStore(
        File('${docs.path}/printer-connections.json'),
      );
    }
    return connectionStore;
  }

  Future<void> loadPrinterConnections() {
    final pending = _printerConnectionsLoad;
    if (pending != null) return pending;
    final load = _connectionWrites.then((_) async {
      try {
        if (_disposed) return;
        final store = await _openPrinterConnectionStore();
        if (store != null) printerConnections = await store.read();
        _printerConnectionsLoaded = true;
        _settingsUnavailable = false;
        if (error == _printerConnectionsUnavailable) error = null;
      } catch (_) {
        _settingsUnavailable = true;
        error = _printerConnectionsUnavailable;
      } finally {
        _printerConnectionsLoad = null;
        notifyListeners();
      }
    });
    _printerConnectionsLoad = load;
    notifyListeners();
    return load;
  }

  Future<void> applyPrinterSetup(
    List<String> presetIds, {
    String? activePresetId,
  }) async {
    final validById = {for (final p in availablePrinters) p.id: p};
    final seen = <String>{};
    final filtered = <String>[
      for (final id in presetIds)
        if (validById.containsKey(id) && seen.add(id)) id,
    ];
    final effective = filtered.isNotEmpty ? filtered : [PrinterProfile.p1s.id];
    final targetId =
        activePresetId != null && validById.containsKey(activePresetId)
        ? activePresetId
        : effective.first;
    configuredPrinterIds = List.unmodifiable(effective);
    needsPrinterSetup = false;
    if (setupStore != null) {
      try {
        await setupStore!.write(
          PrinterSetupData(
            imported: _importedPrinters,
            completed: true,
            selectedPresetIds: configuredPrinterIds,
            activePresetId: targetId,
          ),
        );
      } catch (e) {
        error = e.toString();
      }
    }
    final target = validById[targetId]!;
    if (target != printer) {
      await changePrinter(target);
    } else {
      notifyListeners();
    }
  }

  Future<void> savePrinterConnection(PrinterConnectionConfig config) async {
    if ((config.hostType == PrintHostType.bambuLan) != printer.isBambu) {
      error = 'The print profile does not match the connected printer model.';
      notifyListeners();
      return;
    }
    await _changeConnection(printer.id, config);
    if (error == null && identical(activePrinterConnection, config)) {
      await _autoSyncU1Filaments();
    }
  }

  Future<void> clearPrinterConnection() async {
    await _changeConnection(printer.id, null);
  }

  Future<bool> rememberBambuLanConnection(
    String? printerId,
    PrinterConnectionConfig config,
  ) => _changeConnection(_bambuDeviceKey(printerId), config);

  Future<bool> forgetBambuLanConnection(String? printerId) =>
      _changeConnection(_bambuDeviceKey(printerId), null);

  Future<bool> _changeConnection(String id, PrinterConnectionConfig? config) {
    // Capture the selected printer now, but compute each update from the last
    // successfully committed map. Never overwrite an unreadable vault.
    final loading = _printerConnectionsLoad;
    final change = _connectionWrites.then((_) async {
      if (loading != null) await loading;
      if (_disposed) return false;
      try {
        final store = await _openPrinterConnectionStore();
        if (store != null &&
            (!_printerConnectionsLoaded || _settingsUnavailable)) {
          printerConnections = await store.read();
          _printerConnectionsLoaded = true;
          _settingsUnavailable = false;
        }
        final next = Map<String, PrinterConnectionConfig>.of(
          printerConnections,
        );
        if (config != null) {
          next[id] = config;
        } else if (next.remove(id) == null) {
          return true;
        }
        await store?.write(next);
        printerConnections = Map.unmodifiable(next);
        status = config == null
            ? 'Wi-Fi settings removed'
            : '${config.hostType.label} Wi-Fi settings saved';
        error = null;
        return true;
      } catch (_) {
        status = 'Wi-Fi settings unchanged';
        error =
            'Could not securely update printer settings. Unlock your device and retry.';
        return false;
      } finally {
        notifyListeners();
      }
    });
    _connectionWrites = change.then<void>((_) {});
    return change;
  }

  Future<void> _loadProfile() async {
    await catalog?.loadForPrinter(printer.vendor);
    final stock = await profileAsset('${_catalogPrinter.id}.json');
    baseProfile = {
      ...stock,
      if (printer case ImportedPrinter p) ...{
        ...p.source.config,
        'printer_settings_id': p.presetName,
      },
    };
    _normalizeMultiColorProfile(initToolheads: true);
    processName = baseProfile['print_settings_id'] as String;
    filamentName =
        (baseProfile['filament_settings_id'] as List).first as String;
    await _applyProfileSchema(checkCompatibility: true);
  }

  Future<void> _applyProfileSchema({bool checkCompatibility = false}) async {
    if (checkCompatibility) catalog?.acceptedIds = null;
    if (Platform.isIOS && needsSlicingServer) {
      fields = [];
      values = {};
      filamentKeys = {};
      processKeys = {};
      return;
    }
    if (Platform.isIOS || Platform.isAndroid) {
      final path = await _profileFile();
      _setProfileSchema(await _readProfileSchema(path));
      if (checkCompatibility && catalog != null) {
        final compatible = await _native.call({
          'operation': 'compatible_presets',
          'profile': path,
          'printer': _catalogPrinter.presetName,
          'presets': catalog!.compatibilityMetadata,
        });
        catalog!.acceptedIds = (compatible['ids'] as List)
            .cast<String>()
            .toSet();
      }
    }
  }

  Future<_ProfileSchema> _readProfileSchema(String path) async {
    final data = await _native.call({'operation': 'schema', 'profile': path});
    return (
      filamentKeys: (data['filamentKeys'] as List? ?? [])
          .cast<String>()
          .toSet(),
      fields: (data['fields'] as List)
          .cast<Map<String, dynamic>>()
          .where((f) => allowedProfileFields.contains(f['key']))
          .toList(),
      processKeys: (data['processKeys'] as List? ?? []).cast<String>().toSet(),
      values: portableSettings(Map<String, String>.from(data['values'] as Map)),
    );
  }

  void _setProfileSchema(_ProfileSchema schema) {
    filamentKeys = schema.filamentKeys;
    processKeys = schema.processKeys;
    fields = schema.fields;
    values = schema.values;
  }

  Future<String> _profileFile({
    Map<String, dynamic>? profile,
    String name = 'studio-profile.json',
  }) async {
    final directory = await _work.directory;
    final file = File('${directory.path}/$name');
    await file.writeAsString(
      jsonEncode(
        escapeOrcaMachineGcode(portableSettings(profile ?? baseProfile)),
      ),
      flush: true,
    );
    return file.path;
  }

  void clearError() {
    error = null;
    notifyListeners();
  }

  void setTab(int index) {
    selectedTab = index;
    notifyListeners();
  }

  void select(String id) {
    if (busy || !plateObjects.any((o) => o.id == id)) return;
    selectedId = id;
    notifyListeners();
  }

  void toggleSelection(String id) {
    if (busy || !plateObjects.any((o) => o.id == id)) return;
    _selectedIds = {..._selectedIds};
    if (!_selectedIds.remove(id)) _selectedIds.add(id);
    _selectedId = _selectedIds.firstOrNull;
    notifyListeners();
  }

  void clearSelection() {
    if (busy) return;
    selectedId = null;
    notifyListeners();
  }

  void selectForDrag(String id) {
    if (!_selectedIds.contains(id)) select(id);
  }

  void selectAllOnPlate() {
    if (busy) return;
    _selectedIds = plateObjects.map((o) => o.id).toSet();
    _selectedId = _selectedIds.firstOrNull;
    notifyListeners();
  }

  void toggleLabels() {
    showLabels = !showLabels;
    notifyListeners();
  }

  void _checkpoint([_Snapshot? snapshot]) {
    _undo.add(snapshot ?? _Snapshot(this));
    if (_undo.length > 20) _undo.removeAt(0);
    _redo.clear();
  }

  void _changed({bool clearSlices = true, SceneObject? paintUpdate}) {
    revision++;
    if (clearSlices) {
      for (final slice in plateSlices.values) {
        _discardSlice(slice);
      }
      plateSlices.clear();
      for (final preview in _layerEventDraftPreviews.values) {
        unawaited(_work.discard(preview));
      }
      _layerEventDraftPreviews.clear();
      _layerEventNumbers.clear();
      unawaited(_work.discard(output));
      unawaited(_work.discard(printPackage));
    }
    output = null;
    printPackage = null;
    toolpath = null;
    error = null;
    status = 'Modified';
    if (paintUpdate == null) {
      _render();
    } else {
      _viewportObjects = [
        for (final range in _viewportObjects)
          if (range['id'] == paintUpdate.id)
            {...range, 'paint': _viewportPaint(paintUpdate)}
          else
            range,
      ];
    }
    notifyListeners();
    if (!clearSlices && layerEventsNeedSlice) {
      unawaited(_restoreLayerEventDraft(activePlate));
    }
  }

  void _render() {
    final items = objects;
    _viewportObjects = [];
    if (items.isEmpty) {
      renderedMesh = null;
      return;
    }
    final v = Float32List(
      items.fold(0, (n, o) => n + (o.printable ? o.mesh.vertices.length : 0)),
    );
    var cursor = 0;
    for (final o in items) {
      final p = o.printable
          ? Float32List.sublistView(v, cursor, cursor + o.mesh.vertices.length)
          : null;
      final pivot = o.transformPivot;
      final plateOffset = PlateLayout.plateOffset(
        o.plate,
        plates.length,
        printer.bed,
        printer.depth,
      );
      final shiftX = plateOffset[0] - printer.bed / 2;
      final shiftY = plateOffset[1] - printer.depth / 2;
      final bounds = p == null
          ? o.bounds
          : List<double>.generate(
              6,
              (k) => k < 3 ? double.infinity : double.negativeInfinity,
            );
      if (p != null) {
        o.transformInto(p);
        for (var i = 0; i < p.length; i++) {
          final k = i % 3;
          bounds[k] = math.min(bounds[k], p[i]);
          bounds[k + 3] = math.max(bounds[k + 3], p[i]);
        }
      }
      _viewportObjects.add({
        'id': o.id,
        'name': o.name,
        'plate': o.plate,
        'volumeType': o.volumeType,
        'paint': _viewportPaint(o),
        'start': cursor ~/ 3,
        'count': o.printable ? o.mesh.triangleCount * 3 : 0,
        'filament': o.filament,
        'pivot': [pivot[0] + shiftX, pivot[1] + shiftY, pivot[2]],
        'rotation': o.rotation,
        'bounds': [
          for (var k = 0; k < 6; k++)
            bounds[k] +
                (k % 3 == 0
                    ? shiftX
                    : k % 3 == 1
                    ? shiftY
                    : 0),
        ],
      });
      if (p == null) continue;
      for (var i = 0; i < p.length; i += 3) {
        p[i] += shiftX;
        p[i + 1] += shiftY;
      }
      cursor += p.length;
    }
    renderedMesh = MeshData(projectName, v, [
      printer.bed,
      printer.depth,
      printer.height,
    ]);
  }

  List<Map<String, Object?>> _viewportObjects = [];
  List<Map<String, Object?>> get viewportObjects => _viewportObjects;

  // The native renderer needs only a facet index and a five-bit paint state.
  // A typed payload also avoids boxing each facet in the platform channel.
  Map<String, Int32List> _viewportPaint(SceneObject object) =>
      object.paint.map((tool, faces) {
        final words = Int32List(faces.length);
        var index = 0;
        for (final entry in faces.entries) {
          words[index++] = (entry.key << 5) | entry.value;
        }
        return MapEntry(tool, words);
      });

  void undo() {
    if (!canUndo) return;
    _redo.add(_Snapshot(this));
    _undo.removeLast().restore(this);
    _changed();
  }

  void redo() {
    if (!canRedo) return;
    _undo.add(_Snapshot(this));
    _redo.removeLast().restore(this);
    _changed();
  }

  Future<void> changePrinter(PrinterProfile value) async {
    if (busy) return;
    try {
      if (value is ImportedPrinter && !_importedPrinters.contains(value)) {
        throw const FormatException('Unknown printer preset in the project.');
      }
      await _activatePrinter(value);
    } catch (e) {
      error = e.toString();
      notifyListeners();
    }
  }

  Future<void> importPrinterPreset(OrcaPrinterPreset preset) async {
    final target = ImportedPrinter.create(preset, availablePrinters);
    final library = [..._importedPrinters];
    if (!library.contains(target)) library.add(target);
    await _activatePrinter(target, library: library);
  }

  Future<void> removeImportedPrinter() async {
    final current = printer;
    if (current is! ImportedPrinter ||
        _settingsUnavailable ||
        printerConnections.containsKey(current.id) ||
        rememberedBambuLanConnection(current.id) != null) {
      throw StateError('Remove the saved printer connection first.');
    }
    await _activatePrinter(
      current.source.base,
      library: _importedPrinters.where((p) => p != current).toList(),
      removed: current,
    );
  }

  Future<void> _activatePrinter(
    PrinterProfile value, {
    List<ImportedPrinter>? library,
    ImportedPrinter? removed,
  }) async {
    if (busy || (library != null && setupStore == null)) {
      throw StateError('Printer settings are unavailable.');
    }
    final previous = _Snapshot(this);
    final previousMixed = _preMixedNozzleOverrides;
    final previousIds = catalog?.acceptedIds;
    final previousProcesses = [...?catalog?.processes];
    final previousFilaments = [...?catalog?.filaments];
    final selected = library == null
        ? configuredPrinterIds
        : <String>{
            if (configuredPrinterIds.isEmpty && printer != removed) printer.id,
            ...configuredPrinterIds.where((id) => id != removed?.id),
            value.id,
          }.toList();
    busy = true;
    notifyListeners();
    try {
      printer = value;
      overrides = {};
      _preMixedNozzleOverrides = null;
      await _loadProfile();
      if (value is ImportedPrinter && (Platform.isIOS || Platform.isAndroid)) {
        final verified = await _native.call({
          'operation': 'validate_profile',
          'profile': await _profileFile(),
        });
        final errors = verified['errors'];
        if (errors is! Map || errors.isNotEmpty) {
          throw const FormatException('Invalid printer configuration.');
        }
      }
      if (setupStore != null && (library != null || !needsPrinterSetup)) {
        await setupStore!.write(
          PrinterSetupData(
            imported: library ?? _importedPrinters,
            completed: true,
            selectedPresetIds: selected.isEmpty ? [value.id] : selected,
            activePresetId: value.id,
          ),
        );
      }
    } catch (_) {
      previous.restore(this);
      _preMixedNozzleOverrides = previousMixed;
      catalog?.acceptedIds = previousIds;
      if (catalog?.vendors.isNotEmpty == true) {
        catalog!.processes
          ..clear()
          ..addAll(previousProcesses);
        catalog!.filaments
          ..clear()
          ..addAll(previousFilaments);
      }
      busy = false;
      notifyListeners();
      rethrow;
    }
    busy = false;
    if (library != null) {
      _importedPrinters = List.unmodifiable(library);
      configuredPrinterIds = List.unmodifiable(selected);
      needsPrinterSetup = false;
    }
    if (removed == null) {
      _checkpoint(previous);
    } else {
      _undo.removeWhere((snapshot) => snapshot.printer == removed);
      _redo.clear();
    }
    _importedProjectProfile = false;
    objects = objects.map((o) => o.copyWith(layerProfile: const [])).toList();
    _changed();
    await _autoSyncU1Filaments();
  }

  Future<void> choosePreset(Map<String, dynamic> preset, bool filament) async {
    if (busy) return;
    if (filament) {
      await setFilament(preset, 0);
      return;
    }
    _checkpoint();
    baseProfile = {
      ...baseProfile,
      ...Map<String, dynamic>.from(preset['config'] as Map),
    };
    processName = preset['name'] as String;
    baseProfile['print_settings_id'] = processName;
    overrides = {...overrides}
      ..removeWhere(
        (key, _) =>
            processKeys.contains(key) ||
            (preset['config'] as Map).containsKey(key),
      );
    if (preset['user'] == true &&
        (preset['config'] as Map).containsKey('enable_prime_tower')) {
      overrides['enable_prime_tower'] =
          preset['config']['enable_prime_tower'] as String;
    } else if (filamentNames.length > 1) {
      overrides['enable_prime_tower'] = '1';
    }
    _changed();
    await _run('Loading preset …', _refreshSchema);
  }

  void _normalizeMultiColorProfile({bool initToolheads = false}) {
    final next = Map<String, dynamic>.from(baseProfile);
    final rawNames = next['filament_settings_id'];
    final names = rawNames is List && rawNames.isNotEmpty
        ? rawNames.map((e) => '$e').toList()
        : [filamentName.isNotEmpty ? filamentName : 'Generic PLA'];
    final maxExt = math.max(1, printer.extruders);
    final targetCount = initToolheads && maxExt > 1 && names.length < maxExt
        ? math.min(maxExt, 8)
        : names.length;

    while (names.length < targetCount) {
      names.add(names.first);
    }

    // Resize every filament-vector array in baseProfile to targetCount so
    // OrcaSlicer's C++ config loader has per-slot values for every toolhead.
    const vectorFallbackKeys = {
      'filament_ids',
      'filament_type',
      'filament_vendor',
      'filament_diameter',
      'filament_density',
      'filament_cost',
      'filament_flow_ratio',
      'filament_max_volumetric_speed',
      'nozzle_temperature',
      'nozzle_temperature_initial_layer',
      'nozzle_temperature_range_low',
      'nozzle_temperature_range_high',
      'hot_plate_temp',
      'hot_plate_temp_initial_layer',
      'cool_plate_temp',
      'cool_plate_temp_initial_layer',
      'eng_plate_temp',
      'eng_plate_temp_initial_layer',
      'textured_plate_temp',
      'textured_plate_temp_initial_layer',
      'supertack_plate_temp',
      'supertack_plate_temp_initial_layer',
      'fan_min_speed',
      'fan_max_speed',
      'overhang_fan_speed',
      'additional_cooling_fan_speed',
      'close_fan_the_first_layers',
      'full_fan_speed_layer',
      'slow_down_for_layer_cooling',
      'slow_down_layer_time',
      'slow_down_min_speed',
      'reduce_fan_stop_start_freq',
      'filament_retraction_length',
      'filament_retraction_speed',
      'filament_deretraction_speed',
      'filament_z_hop',
      'filament_z_hop_types',
      'filament_start_gcode',
      'filament_end_gcode',
      'filament_shrink',
      'filament_soluble',
      'filament_is_support',
      'filament_multi_colour',
      'compatible_printers',
    };
    for (final key in {...filamentKeys, ...vectorFallbackKeys}) {
      final existing = next[key];
      if (existing is List &&
          existing.isNotEmpty &&
          existing.length < targetCount) {
        final seed = existing.first;
        next[key] = List<Object?>.generate(
          targetCount,
          (i) => i < existing.length ? existing[i] : seed,
        );
      }
    }

    final existingColors = next['filament_colour'] is List
        ? (next['filament_colour'] as List).map((e) => '$e').toList()
        : const <String>[];
    final existingExtruderColors = next['extruder_colour'] is List
        ? (next['extruder_colour'] as List).map((e) => '$e').toList()
        : const <String>[];
    final distinctExistingExtColors = existingExtruderColors.toSet().length > 1;
    final colors = List<String>.generate(targetCount, (i) {
      if (i < existingColors.length && existingColors[i].trim().isNotEmpty) {
        return existingColors[i];
      }
      if (distinctExistingExtColors &&
          i < existingExtruderColors.length &&
          existingExtruderColors[i].trim().isNotEmpty) {
        return existingExtruderColors[i];
      }
      return FilamentPalette.defaultHexForSlot(i);
    });

    final existingMap = next['filament_map'] is List
        ? (next['filament_map'] as List).map((e) => int.tryParse('$e')).toList()
        : const <int?>[];
    final mapInts = List<int>.generate(targetCount, (i) {
      if (i < existingMap.length &&
          existingMap[i] != null &&
          existingMap[i]! >= 1 &&
          existingMap[i]! <= maxExt) {
        return existingMap[i]!;
      }
      return maxExt > 1 ? (i % maxExt) + 1 : 1;
    });

    final parsedColors = [
      for (final hex in colors) FilamentPalette.parseHex(hex),
    ];
    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: parsedColors,
      extruderMap: mapInts,
    );

    next['filament_settings_id'] = names;
    next['filament_colour'] = colors;
    if (maxExt > 1) {
      next['extruder_colour'] = List<String>.generate(
        maxExt,
        (e) => e < colors.length
            ? colors[e]
            : FilamentPalette.defaultHexForSlot(e),
      );
    }
    next['filament_map'] = [for (final e in mapInts) '$e'];
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      targetCount,
    );
    baseProfile = next;
    _filamentColorVersion++;
  }

  /// Adds a new project filament slot immediately by cloning the active preset
  /// with a distinct color and sensible default nozzle/toolhead mapping.
  Future<void> addQuickFilament({int? extruder}) async {
    if (busy || filamentNames.length >= 16) return;
    final names = [...filamentNames];
    final newIndex = names.length;
    final maxExt = math.max(1, printer.extruders);
    final chosenExtruder =
        (extruder ?? (maxExt > 1 ? (newIndex % maxExt) + 1 : 1)).clamp(
          1,
          maxExt,
        );

    final matching = filaments
        .where((p) => p['name'] == names.first)
        .firstOrNull;
    if (matching != null) {
      await setFilament(
        matching,
        newIndex,
        extruder: chosenExtruder,
        colorHex: FilamentPalette.defaultHexForSlot(newIndex),
      );
      return;
    }

    _checkpoint();
    final next = Map<String, dynamic>.from(baseProfile);
    names.add(names.first);
    final targetCount = names.length;
    for (final key in next.keys.toList()) {
      if (key == 'filament_settings_id' ||
          key == 'filament_colour' ||
          key == 'filament_map' ||
          key == 'flush_volumes_matrix' ||
          key == 'flush_volumes_vector' ||
          key == 'nozzle_diameter' ||
          key == 'extruder_colour' ||
          key == 'extruder_offset' ||
          key == 'printable_area' ||
          key == 'extruder_printable_area') {
        continue;
      }
      final val = next[key];
      if (val is List &&
          val.length == targetCount - 1 &&
          (filamentKeys.contains(key) || key.startsWith('filament_'))) {
        next[key] = [...val, val.isNotEmpty ? val.first : '0'];
      }
    }
    final colors = [
      ...filamentColorHexes,
      FilamentPalette.defaultHexForSlot(newIndex),
    ];
    final mapInts = [...filamentExtruderMap, chosenExtruder];
    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: [for (final hex in colors) FilamentPalette.parseHex(hex)],
      extruderMap: mapInts,
    );
    next['filament_settings_id'] = names;
    next['filament_colour'] = colors;
    next['filament_map'] = [for (final e in mapInts) '$e'];
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      targetCount,
    );
    _updateFilamentProfile(next, cloneSlot: 0);
    _filamentColorVersion++;
    _changed();
    await _run('Adding filament …', _refreshSchema);
  }

  /// Sets per-extruder nozzle diameters for multi-extruder printers.
  ///
  /// When mixed nozzle sizes are selected (experimental OrcaSlicer 2.5.4 mode),
  /// fixed-mm line widths are converted to nozzle-relative percentages (`%`)
  /// and layer heights exceeding the smallest nozzle's limit are clamped so
  /// OrcaSlicer can slice every extruder at its physical nozzle width.
  Future<void> setExtruderNozzleDiameters(
    List<double> diameters, {
    bool convertLineWidthsToPercent = true,
  }) async {
    final count = math.max(1, printer.extruders);
    if (busy || count <= 1 || diameters.length != count) return;
    final cleaned = [
      for (final d in diameters)
        double.parse(d.clamp(0.15, 2.0).toStringAsFixed(2)),
    ];
    final wasMixed = hasMixedNozzleSizes;
    final nowMixed = MixedNozzleHelper.hasMixedSizes(cleaned);

    _checkpoint();
    final next = Map<String, dynamic>.from(baseProfile);
    next['nozzle_diameter'] = [
      for (final d in cleaned) MixedNozzleHelper.formatDiameter(d),
    ];
    next['min_layer_height'] = [
      for (final d in cleaned)
        MixedNozzleHelper.minLayerHeightFor(d).toStringAsFixed(2),
    ];
    next['max_layer_height'] = [
      for (final d in cleaned)
        MixedNozzleHelper.maxLayerHeightFor(d).toStringAsFixed(2),
    ];
    baseProfile = next;
    // The dedicated nozzle editor just set these three coupled values. Older
    // printer overrides must not shadow them in the summary or the slicer.
    overrides = {...overrides}
      ..remove('nozzle_diameter')
      ..remove('min_layer_height')
      ..remove('max_layer_height');

    if (nowMixed && convertLineWidthsToPercent) {
      final adjusted = MixedNozzleHelper.buildNozzleAgnosticOverrides(
        existingOverrides: overrides,
        baseProfile: baseProfile,
        schemaValues: values,
        referenceNozzle: printer.nozzle,
        diameters: cleaned,
      );
      if (!wasMixed) {
        _preMixedNozzleOverrides = {
          for (final key in adjusted.keys)
            if (overrides[key] != adjusted[key]) key: overrides[key],
        };
      }
      overrides = adjusted;
    } else if (!nowMixed && wasMixed && _preMixedNozzleOverrides != null) {
      final restored = Map<String, String>.from(overrides);
      for (final entry in _preMixedNozzleOverrides!.entries) {
        if (entry.value == null) {
          restored.remove(entry.key);
        } else {
          restored[entry.key] = entry.value!;
        }
      }
      overrides = restored;
      _preMixedNozzleOverrides = null;
    }

    status = nowMixed
        ? 'Experimental mixed nozzles active ($perToolheadNozzleSummary)'
        : 'Nozzle diameters set to ${MixedNozzleHelper.formatDiameter(cleaned.first)} mm';
    _changed();
    await _run('Updating nozzle configuration …', _refreshSchema);
  }

  /// Resets all physical extruders back to the printer profile's uniform
  /// default nozzle diameter and restores any auto-adjusted overrides.
  Future<void> resetUniformNozzleDiameters() => setExtruderNozzleDiameters(
    List<double>.filled(math.max(1, printer.extruders), printer.nozzle),
    convertLineWidthsToPercent: false,
  );

  /// Updates the display/3MF/purge color of project filament [slot].
  void setFilamentColor(int slot, Color color) {
    if (busy || slot < 0 || slot >= filamentNames.length) return;
    _checkpoint();
    final hex = FilamentPalette.toHex(color);
    final colors = [...filamentColorHexes];
    colors[slot] = hex;
    final next = Map<String, dynamic>.from(baseProfile);
    next['filament_colour'] = colors;
    if (printer.extruders > 1) {
      final extIdx = filamentExtruderMap[slot] - 1;
      final extColors = next['extruder_colour'] is List
          ? (next['extruder_colour'] as List).map((e) => '$e').toList()
          : List<String>.generate(
              printer.extruders,
              (i) => FilamentPalette.defaultHexForSlot(i),
            );
      while (extColors.length < printer.extruders) {
        extColors.add(FilamentPalette.defaultHexForSlot(extColors.length));
      }
      if (extIdx >= 0 && extIdx < extColors.length) {
        extColors[extIdx] = hex;
      }
      next['extruder_colour'] = extColors;
    }
    baseProfile = next;
    _filamentColorVersion++;
    status = 'Filament ${slot + 1} color updated ($hex)';
    notifyListeners();
  }

  /// Maps project filament [slot] (0-based) to a physical extruder/toolhead
  /// (`1..printer.extruders`) and updates flushing volumes accordingly.
  void setFilamentExtruder(int slot, int oneBasedExtruder) {
    final maxExt = math.max(1, printer.extruders);
    if (busy || slot < 0 || slot >= filamentNames.length || maxExt <= 1) return;
    final clamped = oneBasedExtruder.clamp(1, maxExt);
    final mapInts = [...filamentExtruderMap];
    if (mapInts[slot] == clamped) return;
    _checkpoint();
    mapInts[slot] = clamped;
    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: filamentColors,
      extruderMap: mapInts,
    );
    final next = Map<String, dynamic>.from(baseProfile);
    next['filament_map'] = [for (final e in mapInts) '$e'];
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      filamentNames.length,
    );
    baseProfile = next;
    overrides = {...overrides, 'filament_map_mode': 'Manual'};
    _changed();
    status =
        'Filament ${slot + 1} assigned to ${FilamentPalette.toolheadLabel(clamped, maxExt, isBambu: printer.isBambu)}';
    notifyListeners();
  }

  /// Updates the `N × N` flushing volumes matrix and optional prime-tower /
  /// flush-into-infill / flush-into-support settings.
  void setFlushVolumes(
    List<int> matrix, {
    bool? enablePrimeTower,
    bool? flushIntoInfill,
    bool? flushIntoSupport,
  }) {
    final n = filamentNames.length;
    if (busy || matrix.length != n * n) return;
    _checkpoint();
    final clamped = [for (final v in matrix) v.clamp(0, 1200)];
    final next = Map<String, dynamic>.from(baseProfile);
    next['flush_volumes_matrix'] = [for (final v in clamped) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      clamped,
      n,
    );
    baseProfile = next;
    final nextOverrides = {...overrides};
    if (enablePrimeTower != null) {
      nextOverrides['enable_prime_tower'] = enablePrimeTower ? '1' : '0';
    }
    if (flushIntoInfill != null) {
      nextOverrides['flush_into_infill'] = flushIntoInfill ? '1' : '0';
    }
    if (flushIntoSupport != null) {
      nextOverrides['flush_into_support'] = flushIntoSupport ? '1' : '0';
    }
    overrides = nextOverrides;
    _changed();
    status = 'Flushing volumes updated';
    notifyListeners();
  }

  /// Auto-calculates flushing volumes from current filament colors and physical
  /// nozzle/toolhead assignments (0 mm³ across independent nozzles).
  void autoCalculateFlushVolumes({double multiplier = 1.0}) {
    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: filamentColors,
      extruderMap: filamentExtruderMap,
      multiplier: multiplier,
    );
    setFlushVolumes(matrix);
  }

  /// Assigns 1-based [filament] slot to [objectId] or all currently selected
  /// printable objects on the active plate.
  void setSelectionFilament(int filament, {String? objectId}) {
    final clamped = filament
        .clamp(1, math.max(1, filamentNames.length))
        .toInt();
    final targets = objectId != null ? {objectId} : selectedIds;
    if (busy || targets.isEmpty) return;
    var anyChanged = false;
    final updated = [
      for (final o in objects)
        if (targets.contains(o.id) &&
            o.volumeType == 'part' &&
            o.filament != clamped)
          () {
            anyChanged = true;
            return o.copyWith(filament: clamped);
          }()
        else
          o,
    ];
    if (!anyChanged) return;
    _checkpoint();
    objects = updated;
    _changed();
    status =
        'Assigned Filament $clamped (${toolheadLabelForSlot(clamped - 1, compact: true)})';
    notifyListeners();
  }

  Future<void> _autoSyncU1Filaments() async {
    if (activePrinterConnection?.autoSyncU1Filaments == true) {
      await syncFilamentsFromU1(automatic: true);
    }
  }

  /// Matches loaded physical toolheads to the project's existing filament map.
  Future<U1FilamentSyncResult> syncFilamentsFromU1({
    bool automatic = false,
  }) async {
    const unavailable = (outcome: U1FilamentSyncOutcome.unavailable, count: 0);
    const stale = (outcome: U1FilamentSyncOutcome.stale, count: 0);
    const failed = (outcome: U1FilamentSyncOutcome.readFailed, count: 0);
    if (_disposed || busy || !canSyncU1Filaments) return unavailable;

    final pendingConnections = _connectionWrites;
    final connection = activePrinterConnection!;
    final selectedPrinter = printer;
    final profile = baseProfile;
    final initialRevision = revision;
    final token = Object();
    _u1SyncRequest = token;
    bool isCurrent() =>
        !_disposed &&
        !busy &&
        revision == initialRevision &&
        identical(baseProfile, profile) &&
        identical(printer, selectedPrinter) &&
        identical(activePrinterConnection, connection) &&
        identical(_connectionWrites, pendingConnections) &&
        identical(_u1SyncRequest, token);
    notifyListeners();

    try {
      await pendingConnections;
      if (!isCurrent() || (automatic && !connection.autoSyncU1Filaments)) {
        return stale;
      }
      final read = await hostClient.fetchU1Filaments(connection);
      if (!isCurrent()) return stale;
      if (read == null) return failed;

      final toolheads = {
        for (final filament in read) filament.toolhead: filament,
      };
      final names = filamentNames;
      final types = profile['filament_type'];
      if (types is! List || types.isEmpty) return failed;
      final colors = filamentColorHexes;
      final map = filamentExtruderMap;
      final rawExtruderColors = profile['extruder_colour'];
      final extruderColors = List<String>.generate(
        selectedPrinter.extruders,
        (i) => rawExtruderColors is List && i < rawExtruderColors.length
            ? '${rawExtruderColors[i]}'
            : FilamentPalette.defaultHexForSlot(i),
      );
      final availablePresets = filaments;
      final next = Map<String, dynamic>.of(baseProfile);
      final matchedToolheads = <int>{};
      final changedPresetKeys = <String>{};
      var changed = false;
      for (final slot in physicalFilamentIndices) {
        final loaded = toolheads[map[slot] - 1];
        if (loaded == null) continue;
        final sameMaterial =
            slot < types.length &&
            '${types[slot]}'.trim().toUpperCase() == loaded.material;
        if (!sameMaterial) {
          final preset = _u1PresetForMaterial(
            availablePresets,
            loaded.material,
          );
          if (preset == null) continue;
          final config = preset['config'] as Map;
          for (final entry in config.entries) {
            final supplied = entry.value;
            final existing = next[entry.key];
            if (supplied is! List ||
                supplied.isEmpty ||
                existing is! List ||
                existing.isEmpty) {
              continue;
            }
            final key = entry.key as String;
            final vector = List<Object?>.of(existing);
            while (vector.length <= slot) {
              vector.add(existing.first);
            }
            if (vector[slot] == supplied.first) continue;
            vector[slot] = supplied.first;
            next[key] = vector;
            changedPresetKeys.add(key);
          }
          names[slot] = preset['name'] as String;
        }
        changed |=
            colors[slot] != loaded.colorHex ||
            extruderColors[loaded.toolhead] != loaded.colorHex;
        colors[slot] = loaded.colorHex;
        extruderColors[loaded.toolhead] = loaded.colorHex;
        matchedToolheads.add(loaded.toolhead);
      }

      if (matchedToolheads.isEmpty) {
        return (outcome: U1FilamentSyncOutcome.noMatch, count: 0);
      }
      final result = (
        outcome: U1FilamentSyncOutcome.synced,
        count: matchedToolheads.length,
      );
      if (!changed && changedPresetKeys.isEmpty) return result;
      next['filament_settings_id'] = names;
      next['filament_colour'] = colors;
      next['extruder_colour'] = extruderColors;
      _ProfileSchema? schema;
      if (changedPresetKeys.isNotEmpty &&
          (Platform.isAndroid || (Platform.isIOS && !needsSlicingServer))) {
        final path = await _profileFile(
          profile: next,
          name: 'u1-sync-${_id()}.json',
        );
        try {
          if (!isCurrent()) return stale;
          schema = await _readProfileSchema(path);
        } finally {
          await _work.discard(path);
        }
        if (!isCurrent()) return stale;
      }

      _checkpoint();
      _updateFilamentProfile(next, changedKeys: changedPresetKeys);
      if (schema != null) _setProfileSchema(schema);
      filamentName = names.first;
      _filamentColorVersion++;
      _changed();
      return result;
    } catch (_) {
      return isCurrent() ? failed : stale;
    } finally {
      if (identical(_u1SyncRequest, token)) {
        _u1SyncRequest = null;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Map<String, dynamic>? _u1PresetForMaterial(
    List<Map<String, dynamic>> presets,
    String material,
  ) {
    final matching = presets.where((preset) {
      final config = preset['config'];
      final types = config is Map ? config['filament_type'] : null;
      return types is List &&
          types.isNotEmpty &&
          '${types.first}'.trim().toUpperCase() == material;
    });
    for (final prefix in ['GENERIC $material', 'SNAPMAKER $material']) {
      final first = matching
          .where(
            (preset) =>
                '${preset['name']}'.toUpperCase().split(' @').first == prefix,
          )
          .firstOrNull;
      if (first != null) return first;
    }
    return matching.firstOrNull;
  }

  /// Synchronizes project filament slots, material presets, and spool colors
  /// from loaded Bambu Lab AMS trays.
  Future<int> syncFilamentsFromAms() async {
    if (busy) return 0;
    final activeTrays = network.trays
        .where(
          (t) =>
              '${t['tray_type'] ?? ''}'.trim().isNotEmpty &&
              '${t['tray_type']}'.toUpperCase() != 'EMPTY',
        )
        .take(16)
        .toList();
    if (activeTrays.isEmpty) return 0;

    final availablePresets = filaments;
    final defaultPreset = availablePresets.firstOrNull;
    for (var i = 0; i < activeTrays.length; i++) {
      final tray = activeTrays[i];
      final mat = AmsTrayMatcher.extractMaterial('${tray['tray_type'] ?? ''}');
      final hex = FilamentPalette.toHex(
        FilamentPalette.parseHex(
          tray['tray_color'] as String?,
          fallback: FilamentPalette.parseHex(
            FilamentPalette.defaultHexForSlot(i),
          ),
        ),
      );
      final matched = mat.isNotEmpty
          ? availablePresets
                .where(
                  (p) => AmsTrayMatcher.extractMaterial('${p['name']}') == mat,
                )
                .firstOrNull
          : null;
      final preset = matched ?? defaultPreset;
      if (preset != null) {
        await setFilament(preset, i, colorHex: hex);
      } else {
        while (filamentNames.length <= i) {
          await addQuickFilament();
        }
        setFilamentColor(i, FilamentPalette.parseHex(hex));
      }
    }
    while (filamentNames.length > activeTrays.length) {
      await removeLastFilament();
    }
    status = 'Synced ${activeTrays.length} filaments from AMS';
    notifyListeners();
    return activeTrays.length;
  }

  // Preset replacement, adding a slot and removing the last slot must
  // preserve sibling overrides as overrides, so Reset still has a baseline.
  void _updateFilamentProfile(
    Map<String, dynamic> profile, {
    int? replacedSlot,
    int? cloneSlot,
    Set<String>? changedKeys,
  }) {
    final oldCount = filamentNames.length;
    final count = (profile['filament_settings_id'] as List).length;
    final editedKeys = overrides.keys
        .where(
          (key) =>
              filamentKeys.contains(key) &&
              (changedKeys?.contains(key) ?? true),
        )
        .toList();
    if (editedKeys.isNotEmpty) {
      overrides = {...overrides};
      values = {...values};
      for (final key in editedKeys) {
        final previous = _filamentSetting(key);
        if (previous == null) continue;
        final next = FilamentSetting(
          count: count,
          strings: previous.strings,
          preset: profile[key] ?? previous.initial.take(count).toList(),
          override: null,
        );
        for (var i = 0; i < math.min(oldCount, count); i++) {
          if (i != replacedSlot && previous.modified(i)) {
            next.values[i] = previous.values[i];
          }
        }
        if (cloneSlot != null &&
            count > oldCount &&
            previous.modified(cloneSlot)) {
          next.values[oldCount] = previous.values[cloneSlot];
        }
        values[key] = next.serializedPreset;
        _storeVector(key, next);
      }
    }
    baseProfile = profile;
  }

  Future<void> setFilament(
    Map<String, dynamic> preset,
    int index, {
    int? extruder,
    String? colorHex,
  }) async {
    if (busy || index < 0 || index > 15) return;
    await _run('Loading filament …', () async {
      final current = baseProfile;
      _checkpoint();
      final config = Map<String, dynamic>.from(preset['config'] as Map);
      final names = [...filamentNames];
      while (names.length <= index) {
        names.add(preset['name'] as String);
      }
      names[index] = preset['name'] as String;
      final next = Map<String, dynamic>.from(current);
      final keys = {
        ...filamentKeys,
        ...config.keys.where((k) => config[k] is List),
        'filament_ids',
        'filament_colour',
      };
      for (final key in keys) {
        final supplied = config[key], existing = current[key];
        if (supplied is! List && existing is! List) continue;
        final fallback = existing is List && existing.isNotEmpty
            ? existing.first
            : supplied is List && supplied.isNotEmpty
            ? supplied.first
            : '0';
        final vector = List<Object?>.generate(
          names.length,
          (i) =>
              existing is List && i < existing.length ? existing[i] : fallback,
        );
        if (supplied is List && supplied.isNotEmpty) {
          vector[index] = supplied.first;
        }
        next[key] = vector;
      }
      final existingColors = current['filament_colour'] is List
          ? (current['filament_colour'] as List).map((e) => '$e').toList()
          : const <String>[];
      final colors = List<String>.generate(names.length, (i) {
        if (i == index && colorHex != null && colorHex.trim().isNotEmpty) {
          return colorHex;
        }
        if (i == index &&
            i < existingColors.length &&
            existingColors[i].trim().isNotEmpty) {
          return existingColors[i];
        }
        if (i == index &&
            config['filament_colour'] is List &&
            (config['filament_colour'] as List).isNotEmpty &&
            '${config['filament_colour'][0]}'.trim().isNotEmpty) {
          return '${config['filament_colour'][0]}';
        }
        if (i < existingColors.length && existingColors[i].trim().isNotEmpty) {
          return existingColors[i];
        }
        return FilamentPalette.defaultHexForSlot(i);
      });
      final maxExt = math.max(1, printer.extruders);
      final existingMap = current['filament_map'] is List
          ? (current['filament_map'] as List)
                .map((e) => int.tryParse('$e'))
                .toList()
          : const <int?>[];
      final mapInts = List<int>.generate(names.length, (i) {
        if (i == index && extruder != null) {
          return extruder.clamp(1, maxExt);
        }
        if (i < existingMap.length &&
            existingMap[i] != null &&
            existingMap[i]! >= 1 &&
            existingMap[i]! <= maxExt) {
          return existingMap[i]!;
        }
        return maxExt > 1 ? (i % maxExt) + 1 : 1;
      });
      final matrix = FlushVolumeCalculator.computeMatrix(
        colors: [for (final hex in colors) FilamentPalette.parseHex(hex)],
        extruderMap: mapInts,
      );
      next['filament_colour'] = colors;
      next['filament_settings_id'] = names;
      next['filament_map'] = [for (final e in mapInts) '$e'];
      next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
        matrix,
        names.length,
      );
      next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
      _updateFilamentProfile(next, replacedSlot: index);
      filamentName = names.first;
      _filamentColorVersion++;
      _changed();
      await _refreshSchema();
    });
  }

  Future<void> removeLastFilament() async {
    final minCount = isFixedMultiExtruder ? math.max(1, printer.extruders) : 1;
    if (busy || filamentNames.length <= minCount) return;
    _checkpoint();
    final count = filamentNames.length - 1;
    final next = Map<String, dynamic>.from(baseProfile);
    for (final key in {
      ...filamentKeys,
      'filament_ids',
      'filament_colour',
      'filament_settings_id',
      'filament_map',
      'filament_is_mixed',
      'filament_mixed_components',
      'filament_mixed_sublayer_ratios',
    }) {
      final value = next[key];
      if (value is List && value.length > count) {
        next[key] = value.take(count).toList();
      }
    }
    final trimmedColors = [for (var i = 0; i < count; i++) filamentColors[i]];
    final trimmedMap = filamentExtruderMap.take(count).toList();
    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: trimmedColors,
      extruderMap: trimmedMap,
    );
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      count,
    );
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    _updateFilamentProfile(next);
    _filamentColorVersion++;
    objects = objects
        .map(
          (o) => o.copyWith(
            filament: o.filament > count ? 1 : o.filament,
            paint: {
              ...o.paint,
              if (o.paint.containsKey('material'))
                'material': {
                  for (final e in o.paint['material']!.entries)
                    e.key: e.value > count ? 1 : e.value,
                },
            },
          ),
        )
        .toList();
    _changed();
    await _run('Removing filament …', _refreshSchema);
  }

  Future<void> _refreshSchema() async {
    try {
      await _applyProfileSchema();
      notifyListeners();
    } catch (e) {
      _setOperationError(e);
      notifyListeners();
    }
  }

  Future<void> saveUserPreset(
    String name, {
    bool filament = false,
    int slot = 0,
  }) async {
    final label = name.trim();
    if (busy || _userLibrary == null) return;
    if (label.isEmpty || label.length > 80) {
      error = 'A preset name must contain 1 to 80 characters.';
      notifyListeners();
      return;
    }
    await _run('Saving user preset …', () async {
      final result = await _native.call({
        'operation': 'capture_preset',
        'profile': await _profileFile(),
        'settings': portableSettings(overrides),
        'filament': filament,
        'slot': slot,
      });
      final kind = filament ? 'filament' : 'process';
      final same = userPresets
          .where(
            (p) =>
                p['kind'] == kind &&
                p['name'] == label &&
                (p['compatible'] as List).contains(_catalogPrinter.presetName),
          )
          .firstOrNull;
      final preset = <String, dynamic>{
        'id': same?['id'] ?? _id(),
        'name': label,
        'kind': kind,
        'compatible': [_catalogPrinter.presetName],
        'config': result['config'],
        'user': true,
      };
      final next = [
        ...userPresets.where((p) => p['id'] != preset['id']),
        preset,
      ];
      await _userLibrary!.write(next);
      userPresets = next;
      status = 'User preset saved';
    });
  }

  Future<void> deleteUserPreset(String id) async {
    if (busy || _userLibrary == null) return;
    await _run('Removing user preset …', () async {
      final next = userPresets.where((p) => p['id'] != id).toList();
      await _userLibrary!.write(next);
      userPresets = next;
      status = 'User preset removed';
    });
  }

  Future<String?> exportUserPresets() async {
    const filename = 'Mobile-Slicer-Presets.json';
    final file = File('${(await _work.directory).path}/$filename');
    await file.writeAsString(UserPresets.encode(userPresets));
    return file.path;
  }

  Future<void> importUserPresets({String? label}) async {
    if (busy || _userLibrary == null) return;
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: label ?? (isAndroid ? 'User presets' : 'iPad user presets'),
          extensions: const ['json'],
          mimeTypes: isAndroid ? const ['application/json', '*/*'] : null,
          uniformTypeIdentifiers: const ['public.json'],
        ),
      ],
    );
    if (file == null) return;
    await _run('Importing user presets …', () async {
      if (await file.length() > 8 * 1024 * 1024) {
        throw const FormatException('The preset library is too large.');
      }
      final incoming = UserPresets.decode(await file.readAsString());
      // Import as independent copies; never overwrite existing presets silently.
      final next = [
        ...userPresets,
        for (final p in incoming) {...p, 'id': _id()},
      ];
      await _userLibrary!.write(next);
      userPresets = next;
      status = '${incoming.length} user presets imported';
    });
  }

  Future<void> adaptiveLayers({double quality = .5, int smoothing = 0}) async {
    final object = selection;
    if (busy || object == null) return;
    await _run('Calculating adaptive layer heights …', () async {
      final temp = await (await getTemporaryDirectory()).createTemp(
        'adaptive-',
      );
      try {
        final file = File('${temp.path}/model.stl');
        await file.writeAsBytes(await compute(_orientationInput, object));
        final data = await _native.call({
          'operation': 'adaptive_layers',
          'path': file.path,
          'profile': await _profileFile(),
          'settings': portableSettings(overrides),
          'objectSettings': object.overrides,
          'filament': object.filament,
          'quality': quality,
          'smooth': smoothing,
        });
        final profile = (data['profile'] as List)
            .map((v) => (v as num).toDouble())
            .toList();
        _checkpoint();
        _replace(
          object.copyWith(
            layerRanges: const [],
            layerProfile: List.unmodifiable(profile),
          ),
        );
        _changed();
        status = 'Adaptive layer heights calculated';
      } finally {
        await temp.delete(recursive: true);
      }
    });
  }

  void resetLayerProfile() {
    if (busy || selection == null) return;
    _checkpoint();
    _replace(
      selection!.copyWith(layerRanges: const [], layerProfile: const []),
    );
    _changed();
  }

  // The native schema exposes scalar and vector options together. Only
  // vector options use the filament index, never the active model selection.
  FilamentSetting? _filamentSetting(String key) {
    final field = fields.where((f) => f['key'] == key).firstOrNull;
    final type = field?['type'] as int? ?? 0;
    final preset = baseProfile[key];
    if ((type & 0x4000) == 0 && preset is! List) return null;
    return FilamentSetting(
      count: filamentNames.length,
      strings: (type & ~0x4000) == 3,
      preset: values[key] ?? preset ?? field?['value'],
      override: overrides[key],
    );
  }

  bool _validSlot(int index) => index >= 0 && index < filamentNames.length;

  void _storeVector(String key, FilamentSetting vector) {
    final encoded = vector.serialize();
    if (encoded == null) {
      overrides.remove(key);
    } else {
      overrides[key] = encoded;
    }
  }

  void setSetting(
    String key,
    String value, {
    bool perObject = false,
    int? filamentSlot,
  }) {
    if (busy) return;
    if (filamentSlot != null) {
      if (!_validSlot(filamentSlot)) return;
      final vector = _filamentSetting(key);
      if (vector == null || (!vector.strings && value.contains(','))) return;
      if (vector.values[filamentSlot] == value) return;
      _checkpoint();
      vector.values[filamentSlot] = value;
      overrides = {...overrides};
      _storeVector(key, vector);
      _changed();
      return;
    }
    _checkpoint();
    if (perObject && selection != null) {
      _replace(
        selection!.copyWith(overrides: {...selection!.overrides, key: value}),
      );
    } else {
      overrides = {...overrides, key: value};
    }
    _changed();
  }

  void resetSetting(String key, {bool perObject = false, int? filamentSlot}) {
    if (busy) return;
    if (filamentSlot != null) {
      if (!_validSlot(filamentSlot)) return;
      final vector = _filamentSetting(key);
      if (vector == null) return;
      setSetting(key, vector.initial[filamentSlot], filamentSlot: filamentSlot);
      return;
    }
    _checkpoint();
    if (perObject && selection != null) {
      final v = {...selection!.overrides}..remove(key);
      _replace(selection!.copyWith(overrides: v));
    } else {
      overrides = {...overrides}..remove(key);
    }
    _changed();
  }

  bool isSettingModified(
    String key, {
    bool perObject = false,
    int? filamentSlot,
  }) {
    if (filamentSlot != null) {
      if (!_validSlot(filamentSlot) || !overrides.containsKey(key)) {
        return false;
      }
      return _filamentSetting(key)?.modified(filamentSlot) ?? false;
    }
    return perObject
        ? selection?.overrides.containsKey(key) ?? false
        : overrides.containsKey(key);
  }

  String setting(String key, {bool perObject = false, int? filamentSlot}) {
    if (filamentSlot != null) {
      if (!_validSlot(filamentSlot)) return '';
      final vector = _filamentSetting(key);
      if (vector != null) return vector.values[filamentSlot];
    }
    return (filamentSlot == null && perObject
            ? selection?.overrides[key]
            : null) ??
        overrides[key] ??
        values[key] ??
        baseProfile[key]?.toString() ??
        '';
  }

  void _replace(SceneObject item) {
    final old = objects.where((o) => o.id == item.id).firstOrNull;
    if (old != null &&
        old.parentId == null &&
        (!listEquals(old.position, item.position) ||
            !listEquals(old.rotation, item.rotation) ||
            !listEquals(old.scale, item.scale) ||
            old.plate != item.plate)) {
      objects = [
        for (final o in objects)
          if (o.parentId == old.id)
            followParent(o, old, item).copyWith(plate: item.plate)
          else
            o,
      ];
    }
    objects = [
      for (final o in objects)
        if (o.id == item.id) item else o,
    ];
  }

  void editObject({
    String? name,
    List<double>? position,
    List<double>? rotation,
    List<double>? scale,
    bool? printable,
    int? plate,
    int? filament,
  }) {
    final o = selection;
    if (busy || o == null) return;
    if (o.parentId != null && plate != null && plate != o.plate) {
      error =
          'Move additional volumes to another plate together with their parent object.';
      notifyListeners();
      return;
    }
    _checkpoint();
    final edited = o.copyWith(
      name: name,
      position: position,
      rotation: rotation,
      scale: scale,
      printable: printable,
      plate: plate,
      filament: filament,
    );
    _replace(edited);
    _changed();
  }

  /// The viewport previews the drag locally, then commits one undoable move.
  /// A scene revision prevents a delayed gesture from changing a newer project.
  bool moveObjectOnPlate(String id, double dx, double dy, int sceneRevision) {
    if (_disposed ||
        busy ||
        revision != sceneRevision ||
        !dx.isFinite ||
        !dy.isFinite ||
        (dx.abs() < .0001 && dy.abs() < .0001)) {
      return false;
    }
    final object = objects.where((o) => o.id == id).firstOrNull;
    if (object == null || object.plate != activePlate || !object.printable) {
      return false;
    }
    _checkpoint();
    final moving = selectedIds.contains(id)
        ? selectedIds
        : {
            id,
            for (final o in objects)
              if (o.parentId == id) o.id,
          };
    final movingItems = plateObjects
        .where((o) => moving.contains(o.id))
        .toList();
    final canTransferPlate =
        plates.length > 1 &&
        !movingItems.any(
          (o) => o.parentId != null && !moving.contains(o.parentId),
        );
    final dropPlate = canTransferPlate
        ? PlateLayout.plateAt(
            object.position[0] + dx,
            object.position[1] + dy,
            activePlate,
            plates.length,
            printer.bed,
            printer.depth,
          )
        : null;
    if (dropPlate != null &&
        dropPlate != activePlate &&
        !lockedPlates.contains(dropPlate)) {
      final rel = PlateLayout.relativeOffset(
        dropPlate,
        activePlate,
        plates.length,
        printer.bed,
        printer.depth,
      );
      for (final item in movingItems) {
        _replace(
          item.copyWith(
            plate: dropPlate,
            position: [
              item.position[0] + dx - rel[0],
              item.position[1] + dy - rel[1],
              item.position[2],
            ],
          ),
        );
      }
      activePlate = dropPlate;
      if (!_selectedIds.contains(id)) selectedId = id;
      status = 'Moved to ${plates[dropPlate]}';
      _changed();
      return true;
    }
    for (final item in movingItems) {
      _replace(
        item.copyWith(
          position: [
            item.position[0] + dx,
            item.position[1] + dy,
            item.position[2],
          ],
        ),
      );
    }
    if (!_selectedIds.contains(id)) selectedId = id;
    _changed();
    return true;
  }

  bool transformObject(
    String id,
    TransformTool tool,
    List<double> delta,
    int sceneRevision,
  ) => transformSelection({id}, tool, delta, sceneRevision);

  /// Commit the captured selection atomically, including non-printable parts.
  /// Selection changes do not increment revision, so compare both independently.
  bool transformSelection(
    Set<String> ids,
    TransformTool tool,
    List<double> delta,
    int sceneRevision,
  ) {
    final selected = objects.where((o) => ids.contains(o.id)).toList();
    if (_disposed ||
        busy ||
        revision != sceneRevision ||
        ids.isEmpty ||
        !setEquals(ids, selectedIds) ||
        selected.length != ids.length ||
        selected.any((o) => o.plate != activePlate) ||
        tool == TransformTool.none ||
        delta.length != 3 ||
        delta.every(
          (v) => (v - (tool == TransformTool.scale ? 1 : 0)).abs() < .000001,
        )) {
      return false;
    }
    try {
      final changed = transformObjects(selected, tool, delta);
      for (final next in changed) {
        if (next.position.any((v) => !v.isFinite || v.abs() > 100000) ||
            next.rotation.any((v) => !v.isFinite) ||
            next.scale.any(
              (v) => !v.isFinite || v.abs() < .0001 || v.abs() > 1000,
            )) {
          return false;
        }
      }
      _checkpoint();
      final replacements = {for (final next in changed) next.id: next};
      objects = [
        for (final object in objects) replacements[object.id] ?? object,
      ];
      _changed();
      return true;
    } on FormatException {
      return false;
    }
  }

  void setLayerRanges(List<List<double>> ranges) {
    if (busy || selection == null) return;
    var last = 0.0;
    for (final r in ranges) {
      if (r.length != 3 ||
          r.any((v) => !v.isFinite) ||
          r[0] < last ||
          r[1] <= r[0] ||
          r[2] < .01 ||
          r[2] > 1) {
        throw const FormatException('Invalid or overlapping height ranges.');
      }
      last = r[1];
    }
    _checkpoint();
    _replace(
      selection!.copyWith(
        layerRanges: ranges.map((r) => List<double>.unmodifiable(r)).toList(),
        layerProfile: const [],
      ),
    );
    _changed();
  }

  void ground() {
    _editSelection(
      (items) => items.map((o) => o.grounded()).toList(),
      assemblies: true,
    );
  }

  void mirror(int axis) {
    final o = selection;
    if (o == null) return;
    final s = [...o.scale];
    s[axis] *= -1;
    editObject(scale: s);
  }

  void rotate(int axis, double degrees) {
    final o = selection;
    if (o == null) return;
    final r = [...o.rotation];
    r[axis] += degrees;
    editObject(rotation: r);
    ground();
  }

  void duplicate() {
    if (busy || !hasSelection) return;
    _pasteObjects(selectedObjects);
  }

  void copySelection({bool cut = false}) {
    if (busy || !hasSelection) return;
    _clipboard = List.unmodifiable(selectedObjects);
    if (cut) {
      remove();
    } else {
      status = '${_clipboard.length} objects copied';
      notifyListeners();
    }
  }

  void pasteSelection() {
    if (canPaste) _pasteObjects(_clipboard);
  }

  void _pasteObjects(List<SceneObject> source) {
    if (source.isEmpty) return;
    if (source.any(
      (o) =>
          o.parentId != null &&
          !source.any((p) => p.id == o.parentId) &&
          !objects.any((p) => p.id == o.parentId && p.plate == activePlate),
    )) {
      error = 'Copy additional volumes with their parent object.';
      notifyListeners();
      return;
    }
    final limitError = _meshAdditionError(
      _triangleCount(source),
      volumes: source.length,
    );
    if (limitError != null) {
      error = limitError;
      notifyListeners();
      return;
    }
    final copyIds = {for (final o in source) o.id: _id()};
    final copies = [
      for (final o in source)
        o.copyWith(
          id: copyIds[o.id],
          parentId: copyIds[o.parentId] ?? o.parentId,
          name: '${o.name} copy',
          plate: activePlate,
          position: [o.position[0] + 10, o.position[1] + 10, o.position[2]],
        ),
    ];
    _checkpoint();
    objects = [...objects, ...copies];
    _selectedIds = copies.map((o) => o.id).toSet();
    _selectedId = copies.first.id;
    _changed();
  }

  void _editSelection(
    List<SceneObject> Function(List<SceneObject>) edit, {
    bool assemblies = false,
  }) {
    if (busy || !hasSelection) return;
    try {
      final next = edit(
        assemblies
            ? selectedObjects
                  .where(
                    (o) =>
                        o.parentId == null || !selectedIds.contains(o.parentId),
                  )
                  .toList()
            : selectedObjects,
      );
      _checkpoint();
      for (final o in next) {
        _replace(o);
      }
      _changed();
    } on FormatException catch (e) {
      error = e.message;
      notifyListeners();
    }
  }

  void alignSelection(int axis, int edge) => _editSelection(
    (items) => alignObjects(items, axis, edge),
    assemblies: true,
  );
  void distributeSelection(int axis) => _editSelection(
    (items) => distributeObjects(items, axis),
    assemblies: true,
  );
  void moveSelectionToPlate(int plate) {
    if (plate < 0 || plate >= plates.length || plate == activePlate) return;
    if (selectedObjects.any(
      (o) => o.parentId != null && !selectedIds.contains(o.parentId),
    )) {
      error = 'Include the parent object in the selection.';
      notifyListeners();
      return;
    }
    _editSelection(
      (items) => items.map((o) => o.copyWith(plate: plate)).toList(),
    );
    selectedId = null;
    notifyListeners();
  }

  void centerSelection() => _editSelection((items) {
    final b = selectionBounds(items), a = usableArea;
    return transformObjects(items, TransformTool.move, [
      (a[0] + a[2] - b[0] - b[3]) / 2,
      (a[1] + a[3] - b[1] - b[4]) / 2,
      -b[2],
    ]);
  });
  void scaleSelectionBy(double factor) => _editSelection((items) {
    if (!factor.isFinite || factor <= 0) {
      throw const FormatException('Invalid scale.');
    }
    return transformObjects(items, TransformTool.scale, List.filled(3, factor));
  });
  void fitSelection() => _editSelection((items) {
    final b = selectionBounds(items), a = usableArea;
    final factor = [
      (a[2] - a[0] - 16) / (b[3] - b[0]),
      (a[3] - a[1] - 16) / (b[4] - b[1]),
      (printer.height - 2) / (b[5] - b[2]),
    ].reduce(math.min);
    final scaled = transformObjects(
      items,
      TransformTool.scale,
      List.filled(3, factor),
    );
    final box = selectionBounds(scaled);
    final next = transformObjects(scaled, TransformTool.move, [
      (a[0] + a[2] - box[0] - box[3]) / 2,
      (a[1] + a[3] - box[1] - box[4]) / 2,
      -box[2],
    ]);
    if (next.any((o) {
      final p = o.bounds;
      return exclusionAreas.any(
        (e) => _overlap([p[0], p[1], p[3], p[4]], e, 2),
      );
    })) {
      throw const FormatException(
        'The fitted model touches a restricted bed area. Scale it manually.',
      );
    }
    return next;
  });

  void remove() {
    if (busy || !hasSelection) return;
    _checkpoint();
    objects = objects.where((o) => !selectedIds.contains(o.id)).toList();
    selectedId = plateObjects.firstOrNull?.id;
    _changed();
  }

  void demo() {
    if (busy) return;
    try {
      addMesh(MeshData.demo());
    } on FormatException catch (e) {
      error = e.message;
      notifyListeners();
    }
  }

  static const _maxImportVolumes = 2048;
  static const _volumeLimitMessage =
      'Reduce the number of model volumes and try again.';
  static const _maxImportBytes = 100 * 1024 * 1024;
  static const _maxImportBatchBytes = 256 * 1024 * 1024;
  static const _maxImportFiles = 32;

  static int _triangleCount(Iterable<SceneObject> items) =>
      items.fold(0, (n, o) => n + o.mesh.triangleCount);

  int get _remainingTriangles =>
      MeshData.maxTriangles - _triangleCount(objects);

  void addMesh(MeshData mesh) {
    _validateMeshAddition(mesh.triangleCount);
    _checkpoint();
    _appendMesh(mesh);
    _changed();
  }

  String? _meshAdditionError(int triangles, {int volumes = 1}) {
    if (triangles > _remainingTriangles) return MeshData.triangleLimitMessage;
    if (objects.length + volumes > _maxImportVolumes) {
      return _volumeLimitMessage;
    }
    return null;
  }

  void _validateMeshAddition(int triangles) {
    final limitError = _meshAdditionError(triangles);
    if (limitError != null) throw FormatException(limitError);
  }

  void _appendMesh(MeshData mesh) {
    final o = SceneObject(
      id: _id(),
      name: mesh.name,
      mesh: mesh,
      plate: activePlate,
      position: [printer.bed / 2, printer.depth / 2, 0],
    );
    objects = [...objects, o];
    selectedId = o.id;
  }

  void moveObjectToPlate(String id, int plate) {
    if (busy || plate < 0 || plate >= plates.length) return;
    final target = objects.where((o) => o.id == id).firstOrNull;
    if (target == null || target.plate == plate) return;
    if (target.parentId != null) {
      error = 'Move the parent object to another plate.';
      notifyListeners();
      return;
    }
    _checkpoint();
    final ids = {
      id,
      for (final o in objects)
        if (o.parentId == id) o.id,
    };
    objects = [
      for (final o in objects)
        if (ids.contains(o.id)) o.copyWith(plate: plate) else o,
    ];
    activePlate = plate;
    selectedId = id;
    status = 'Moved to ${plates[plate]}';
    _changed();
  }

  void addPlate() {
    if (busy) return;
    _checkpoint();
    plates = [...plates, 'Plate ${plates.length + 1}'];
    activePlate = plates.length - 1;
    selectedId = null;
    _changed(clearSlices: false);
  }

  void selectPlate(int i, {String? objectId}) {
    if (busy || i < 0 || i >= plates.length) return;
    exitAssemblyView();
    if (i == activePlate) {
      if (objectId != null) select(objectId);
      return;
    }
    activePlate = i;
    if (objectId != null &&
        objects.any((o) => o.id == objectId && o.plate == i)) {
      selectedId = objectId;
    } else {
      selectedId = plateObjects.firstOrNull?.id;
    }
    final result = plateSlices[i];
    output = result?.gcode;
    printPackage = result?.package;
    toolpath = null;
    error = null;
    notifyListeners();
    if (result != null) {
      unawaited(_restorePreview(i, result));
    } else {
      unawaited(_restoreLayerEventDraft(i));
    }
  }

  void removePlate() => removePlateAt(activePlate);

  void removePlateAt(int index) {
    if (busy || plates.length == 1 || index < 0 || index >= plates.length) {
      return;
    }
    _checkpoint();
    objects = [
      for (final o in objects)
        if (o.plate != index)
          o.copyWith(plate: o.plate > index ? o.plate - 1 : o.plate),
    ];
    plates = [...plates]..removeAt(index);
    lockedPlates = {
      for (final i in lockedPlates)
        if (i != index) i > index ? i - 1 : i,
    };
    _layerEvents = {
      for (final entry in _layerEvents.entries)
        if (entry.key != index)
          (entry.key > index ? entry.key - 1 : entry.key): entry.value,
    };
    unawaited(_work.discard(_layerEventDraftPreviews.remove(index)));
    final shiftedDrafts = {
      for (final entry in _layerEventDraftPreviews.entries)
        (entry.key > index ? entry.key - 1 : entry.key): entry.value,
    };
    _layerEventDraftPreviews
      ..clear()
      ..addAll(shiftedDrafts);
    final shiftedEventNumbers = {
      for (final entry in _layerEventNumbers.entries)
        if (entry.key != index)
          (entry.key > index ? entry.key - 1 : entry.key): entry.value,
    };
    _layerEventNumbers
      ..clear()
      ..addAll(shiftedEventNumbers);
    final removed = plateSlices[index];
    if (removed != null) _discardSlice(removed);
    final shiftedSlices = <int, PlateSlice>{
      for (final entry in plateSlices.entries)
        if (entry.key != index)
          (entry.key > index ? entry.key - 1 : entry.key): entry.value,
    };
    plateSlices
      ..clear()
      ..addAll(shiftedSlices);
    if (activePlate == index) {
      activePlate = math.min(activePlate, plates.length - 1);
    } else if (activePlate > index) {
      activePlate--;
    }
    selectedId = plateObjects.firstOrNull?.id;
    _changed(clearSlices: false);
    final result = plateSlices[activePlate];
    if (result != null) {
      output = result.gcode;
      printPackage = result.package;
      notifyListeners();
      unawaited(_restorePreview(activePlate, result));
    }
  }

  void clearPlate() {
    if (busy || plateObjects.isEmpty) return;
    _checkpoint();
    objects = objects.where((o) => o.plate != activePlate).toList();
    _layerEvents.remove(activePlate);
    selectedId = null;
    _changed();
  }

  void configurePlate({String? name, bool? locked}) =>
      configurePlateAt(activePlate, name: name, locked: locked);

  void configurePlateAt(int index, {String? name, bool? locked}) {
    if (busy || index < 0 || index >= plates.length) return;
    final label = name?.trim() ?? plates[index];
    final currentLock = lockedPlates.contains(index);
    final lock = locked ?? currentLock;
    if (label.isEmpty ||
        label.length > 80 ||
        (label == plates[index] && lock == currentLock)) {
      return;
    }
    _checkpoint();
    plates = [...plates]..[index] = label;
    lockedPlates = {...lockedPlates};
    if (lock) {
      lockedPlates.add(index);
    } else {
      lockedPlates.remove(index);
    }
    _changed(clearSlices: false);
  }

  void movePlate(int destination) {
    if (busy ||
        destination < 0 ||
        destination >= plates.length ||
        destination == activePlate) {
      return;
    }
    _checkpoint();
    final order = List.generate(plates.length, (i) => i);
    order.insert(destination, order.removeAt(activePlate));
    final indices = {for (var i = 0; i < order.length; i++) order[i]: i};
    plates = order.map((i) => plates[i]).toList();
    objects = objects.map((o) => o.copyWith(plate: indices[o.plate]!)).toList();
    lockedPlates = lockedPlates.map((i) => indices[i]!).toSet();
    _layerEvents = {
      for (final entry in _layerEvents.entries)
        indices[entry.key]!: entry.value,
    };
    activePlate = destination;
    _changed();
  }

  List<double> get usableArea {
    final area = [0.0, 0.0, printer.bed, printer.depth];
    // Shared reachable region keeps a single-filament plate valid on either extruder.
    for (final raw in baseProfile['extruder_printable_area'] as List? ?? []) {
      final points = '$raw'
          .split(',')
          .map((p) => p.split('x').map(double.parse).toList())
          .toList();
      if (points.isEmpty) continue;
      area[0] = math.max(
        area[0],
        points.map((p) => p[0] - printer.originX).reduce(math.min),
      );
      area[1] = math.max(
        area[1],
        points.map((p) => p[1] - printer.originY).reduce(math.min),
      );
      area[2] = math.min(
        area[2],
        points.map((p) => p[0] - printer.originX).reduce(math.max),
      );
      area[3] = math.min(
        area[3],
        points.map((p) => p[1] - printer.originY).reduce(math.max),
      );
    }
    return area;
  }

  List<List<double>> get exclusionAreas {
    final result = <List<double>>[];
    for (final key in ['bed_exclude_area', 'wrapping_exclude_area']) {
      final raw = baseProfile[key];
      final points = (raw is List ? raw : [?raw])
          .expand((p) => '$p'.split(','))
          .map((p) => p.split('x').map(double.parse).toList())
          .toList();
      if (points.isNotEmpty) {
        result.add([
          points.map((p) => p[0] - printer.originX).reduce(math.min),
          points.map((p) => p[1] - printer.originY).reduce(math.min),
          points.map((p) => p[0] - printer.originX).reduce(math.max),
          points.map((p) => p[1] - printer.originY).reduce(math.max),
        ]);
      }
    }
    return result;
  }

  static bool _overlap(List<double> a, List<double> b, double gap) =>
      a[0] < b[2] + gap &&
      a[2] > b[0] - gap &&
      a[1] < b[3] + gap &&
      a[3] > b[1] - gap;
  void arrange() {
    if (busy || plateLocked || plateObjects.isEmpty) return;
    _checkpoint();
    final area = usableArea,
        excluded = exclusionAreas,
        occupied = <List<double>>[];
    for (final old in plateObjects.where(
      (o) => o.printable && o.parentId == null,
    )) {
      final o = old.grounded(), b = o.bounds, w = b[3] - b[0], d = b[4] - b[1];
      List<double>? spot;
      for (
        double y = area[1] + 8;
        y + d <= area[3] - 8 && spot == null;
        y += 8
      ) {
        for (double x = area[0] + 8; x + w <= area[2] - 8; x += 8) {
          final rect = [x, y, x + w, y + d];
          if (!printer.containsRect(rect)) continue;
          if ([...excluded, ...occupied].any((e) => _overlap(rect, e, 8))) {
            continue;
          }
          spot = rect;
          break;
        }
      }
      if (spot == null) {
        _undo.removeLast().restore(this);
        _render();
        error =
            'Not all objects fit in the usable build volume. Add another plate.';
        notifyListeners();
        return;
      }
      occupied.add(spot);
      _replace(
        o.copyWith(
          position: [
            o.position[0] + spot[0] - b[0],
            o.position[1] + spot[1] - b[1],
            o.position[2],
          ],
        ),
      );
    }
    // Centre the packed group if that translation also avoids excluded regions.
    if (occupied.isNotEmpty) {
      final dx =
          (area[0] +
              area[2] -
              occupied.map((b) => b[0]).reduce(math.min) -
              occupied.map((b) => b[2]).reduce(math.max)) /
          2;
      final dy =
          (area[1] +
              area[3] -
              occupied.map((b) => b[1]).reduce(math.min) -
              occupied.map((b) => b[3]).reduce(math.max)) /
          2;
      if (!occupied.any(
        (b) => excluded.any(
          (e) => _overlap([b[0] + dx, b[1] + dy, b[2] + dx, b[3] + dy], e, 8),
        ),
      )) {
        for (final o in plateObjects.where(
          (o) => o.printable && o.parentId == null,
        )) {
          _replace(
            o.copyWith(
              position: [o.position[0] + dx, o.position[1] + dy, o.position[2]],
            ),
          );
        }
      }
    }
    _changed();
  }

  Future<void> autoOrient() async {
    if (!canAutoOrient) return;
    final items = plateObjects
        .where((o) => o.printable && o.parentId == null)
        .toList();
    final sceneRevision = revision;
    _cancel = false;
    orienting = true;
    progress = 0;
    await _run('Automatically orienting objects …', () async {
      Directory? temp;
      try {
        temp = await (await getTemporaryDirectory()).createTemp('orient-');
        final profile = await _profileFile();
        final replacements = <String, SceneObject>{};
        for (var i = 0; i < items.length; i++) {
          if (_cancel || _disposed) break;
          final object = items[i];
          status = 'Orienting ${i + 1}/${items.length}: ${object.name}';
          notifyListeners();
          final file = File('${temp.path}/object-$i.stl');
          await file.writeAsBytes(await compute(_orientationInput, object));
          if (_cancel || _disposed) break;
          final result = await _native.call({
            'operation': 'orient',
            'path': file.path,
            'profile': profile,
            'settings': portableSettings(overrides),
            'rotation': object.rotation,
            if (object.overrides.containsKey('support_threshold_angle'))
              'overhangAngle': double.parse(
                object.overrides['support_threshold_angle']!,
              ),
          });
          if (_cancel || _disposed) break;
          final rotation = (result['rotation'] as List)
              .map((v) => (v as num).toDouble())
              .toList();
          final position = await compute(_orientationPosition, (
            object,
            rotation,
          ));
          replacements[object.id] = object.copyWith(
            rotation: rotation,
            position: position,
          );
          progress = (i + 1) / items.length;
          notifyListeners();
        }
        if (_cancel || _disposed || revision != sceneRevision) {
          status = 'Orientation cancelled';
          return;
        }
        // Commit all results together, so cancellation/failure leaves the scene
        // intact and one Undo restores every object and its original settings.
        _checkpoint();
        objects = [
          for (final object in objects)
            replacements[object.id] ??
                (object.parentId != null &&
                        replacements.containsKey(object.parentId)
                    ? followParent(
                        object,
                        objects.firstWhere((o) => o.id == object.parentId),
                        replacements[object.parentId]!,
                      )
                    : object),
        ];
        _changed();
        status = placementErrors.isEmpty
            ? 'Objects oriented'
            : 'Objects oriented · Check the build volume';
      } finally {
        orienting = false;
        progress = 0;
        if (temp != null) await temp.delete(recursive: true);
      }
    });
  }

  List<String> get placementErrors => placementErrorsFor(activePlate);

  List<String> placementErrorsFor(int plate) {
    final result = <String>[];
    final items = printableObjects(plate).where((o) => o.volumeType == 'part');
    for (final o in items) {
      final b = o.bounds, area = usableArea;
      if (!printer.containsRect([b[0], b[1], b[3], b[4]]) ||
          b[0] < area[0] - .01 ||
          b[1] < area[1] - .01 ||
          b[2] < -.01 ||
          b[3] > area[2] + .01 ||
          b[4] > area[3] + .01 ||
          b[5] > printer.height + .01) {
        result.add('${o.name}: outside the build volume');
      }
      if (exclusionAreas.any((e) => _overlap([b[0], b[1], b[3], b[4]], e, 2))) {
        result.add('${o.name}: in a restricted bed area');
      }
    }
    return result;
  }

  Future<void> addVolume(
    String kind, {
    String shape = 'cube',
    double size = 10,
    double height = 10,
  }) async {
    final parent = selection;
    if (busy || parent == null || parent.parentId != null) return;
    if (![
      'part',
      'negative',
      'modifier',
      'supportEnforcer',
      'supportBlocker',
    ].contains(kind)) {
      return;
    }
    await _run('Creating additional volume …', () async {
      final temp = await (await getTemporaryDirectory()).createTemp('volume-');
      try {
        final data = await _native.call({
          'operation': 'geometry',
          'action': shape,
          'size': size,
          'height': height,
          'directory': temp.path,
        });
        final raw = (data['objects'] as List).first;
        _validateMeshAddition(0);
        final mesh = await compute(_readBinaryStl, (
          raw['path'] as String,
          kind,
          _remainingTriangles,
        ));
        _validateMeshAddition(mesh.triangleCount);
        final centre = parent.transformPivot;
        final child = SceneObject(
          id: _id(),
          name: volumeLabels[kind]!,
          mesh: mesh,
          parentId: parent.id,
          volumeType: kind,
          plate: parent.plate,
          filament: kind == 'part' ? parent.filament : 0,
          position: [centre[0], centre[1], centre[2] - mesh.dimensions[2] / 2],
          overrides: kind == 'modifier'
              ? const {'sparse_infill_density': '50%'}
              : const {},
        );
        _checkpoint();
        objects = [...objects, child];
        selectedId = child.id;
        if (kind == 'supportEnforcer') {
          overrides = {...overrides, 'enable_support': '1'};
        }
        _changed();
      } finally {
        await temp.delete(recursive: true);
      }
    });
  }

  static const volumeLabels = {
    'part': 'Part',
    'negative': 'Negative volume',
    'modifier': 'Parameter modifier',
    'supportEnforcer': 'Support enforcer',
    'supportBlocker': 'Support blocker',
  };
  void changeVolumeType(String kind) {
    final object = selection;
    if (busy ||
        object == null ||
        object.parentId == null ||
        !volumeLabels.containsKey(kind)) {
      return;
    }
    _checkpoint();
    _replace(object.copyWith(volumeType: kind, paint: const {}));
    if (kind == 'supportEnforcer') {
      overrides = {...overrides, 'enable_support': '1'};
    }
    _changed();
  }

  Map<String, List<double>>? _assemblyOrigins;
  bool get assemblyViewActive => _assemblyOrigins != null;
  bool get canAssemblyView =>
      !busy && (assemblyViewActive || plateObjects.length >= 2);

  void toggleAssemblyView() {
    if (busy) return;
    if (_assemblyOrigins != null) {
      exitAssemblyView(notify: true);
      return;
    }
    final items = plateObjects;
    if (items.length < 2) return;
    final origins = <String, List<double>>{};
    var cx = 0.0, cy = 0.0, cz = 0.0;
    for (final o in items) {
      origins[o.id] = List<double>.from(o.position);
      final b = o.bounds;
      cx += (b[0] + b[3]) / 2.0;
      cy += (b[1] + b[4]) / 2.0;
      cz += (b[2] + b[5]) / 2.0;
    }
    cx /= items.length;
    cy /= items.length;
    cz /= items.length;
    _assemblyOrigins = origins;
    final updated = <SceneObject>[];
    var idx = 0;
    for (final o in objects) {
      if (o.plate != activePlate) {
        updated.add(o);
        continue;
      }
      final b = o.bounds;
      final ox = (b[0] + b[3]) / 2.0;
      final oy = (b[1] + b[4]) / 2.0;
      final oz = (b[2] + b[5]) / 2.0;
      var dx = (ox - cx) * 0.45;
      var dy = (oy - cy) * 0.45;
      var dz = math.max(0.0, (oz - cz) * 0.55);
      if (dx.abs() < 2.0 && dy.abs() < 2.0 && dz.abs() < 2.0) {
        final angle = (idx / items.length) * math.pi * 2.0;
        dx = math.cos(angle) * 18.0;
        dy = math.sin(angle) * 18.0;
        dz = idx * 8.0;
      }
      idx++;
      updated.add(
        o.copyWith(
          position: [
            o.position[0] + dx,
            o.position[1] + dy,
            math.max(0.0, o.position[2] + dz),
          ],
        ),
      );
    }
    objects = updated;
    status = 'Assembly view enabled';
    _changed(clearSlices: false);
  }

  void exitAssemblyView({bool notify = false}) {
    final origins = _assemblyOrigins;
    if (origins == null) return;
    _assemblyOrigins = null;
    objects = [
      for (final o in objects)
        origins.containsKey(o.id)
            ? o.copyWith(position: List<double>.from(origins[o.id]!))
            : o,
    ];
    if (notify) {
      status = 'Assembly view closed';
      _changed(clearSlices: false);
    }
  }

  /// Rotates the selected object so the chosen principal face rests flush on Z = 0.
  void layOnFace(String face) {
    final o = selection;
    if (busy || o == null) return;
    exitAssemblyView();
    final yaw = o.rotation[2];
    final nextRot = switch (face) {
      'top' => [180.0, 0.0, yaw],
      'front' => [-90.0, 0.0, yaw],
      'back' => [90.0, 0.0, yaw],
      'left' => [0.0, 90.0, yaw],
      'right' => [0.0, -90.0, yaw],
      _ => [0.0, 0.0, yaw],
    };
    _checkpoint();
    final rotated = o.copyWith(rotation: nextRot);
    final dropZ = rotated.position[2] - rotated.bounds[2];
    _replace(
      rotated.copyWith(
        position: [rotated.position[0], rotated.position[1], dropZ],
      ),
    );
    status = 'Object placed flat on $face face';
    _changed();
  }

  /// Stacks [topId] directly on top of [bottomId], centred in X/Y.
  void stackObjects(String bottomId, String topId) {
    if (busy || bottomId == topId) return;
    exitAssemblyView();
    final bottom = objects.where((o) => o.id == bottomId).firstOrNull;
    final top = objects.where((o) => o.id == topId).firstOrNull;
    if (bottom == null || top == null || bottom.plate != top.plate) return;
    final bb = bottom.bounds;
    final tb = top.bounds;
    final dx = (bb[0] + bb[3]) / 2.0 - (tb[0] + tb[3]) / 2.0;
    final dy = (bb[1] + bb[4]) / 2.0 - (tb[1] + tb[4]) / 2.0;
    final dz = bb[5] - tb[2];
    _checkpoint();
    _replace(
      top.copyWith(
        position: [
          top.position[0] + dx,
          top.position[1] + dy,
          top.position[2] + dz,
        ],
      ),
    );
    status = 'Stacked "${top.name}" on "${bottom.name}"';
    _changed();
  }

  /// Attaches thin first-layer brim-ear helper discs at bottom corners of the
  /// selected root object so the OrcaSlicer engine slices real mouse ears.
  void addBrimEars({
    double diameter = 16.0,
    double height = 0.2,
    Set<String> corners = const {'fl', 'fr', 'bl', 'br'},
  }) {
    final sel = selection;
    if (busy || sel == null || corners.isEmpty) return;
    exitAssemblyView();
    final root = sel.parentId == null
        ? sel
        : objects.where((o) => o.id == sel.parentId).firstOrNull;
    if (root == null) return;
    final b = root.bounds;
    final coords = <String, List<double>>{
      'fl': [b[0], b[1]],
      'fr': [b[3], b[1]],
      'bl': [b[0], b[4]],
      'br': [b[3], b[4]],
    };
    final mesh = MeshData.cylinder('Brim ear', diameter, height);
    final added = <SceneObject>[];
    for (final key in ['fl', 'fr', 'bl', 'br']) {
      if (!corners.contains(key)) continue;
      final pt = coords[key]!;
      added.add(
        SceneObject(
          id: _id(),
          name: 'Brim ear ${key.toUpperCase()}',
          mesh: mesh,
          plate: root.plate,
          position: [pt[0], pt[1], 0.0],
          filament: root.filament,
          parentId: root.id,
          volumeType: 'part',
        ),
      );
    }
    if (added.isEmpty) return;
    final limitError = _meshAdditionError(
      _triangleCount(added),
      volumes: added.length,
    );
    if (limitError != null) {
      error = limitError;
      notifyListeners();
      return;
    }
    _checkpoint();
    objects = [...objects, ...added];
    status = 'Added ${added.length} brim ear${added.length == 1 ? '' : 's'}';
    _changed();
  }

  Future<void> geometryAction(
    String action, {
    String? otherId,
    double size = 20,
    double height = 20,
    double? z,
    int? triangles,
    String text = '',
    bool splitAsParts = false,
    Map<String, Object?> options = const {},
  }) async {
    if (busy) return;
    exitAssemblyView();
    final original = selection;
    final create = ['cube', 'sphere', 'cylinder', 'text'].contains(action);
    if (!create && original == null) return;
    if (!create &&
        (original!.parentId != null || hasAttachments(original.id))) {
      error =
          'Geometry tools require a parent object without additional volumes. Additional volumes can still be transformed individually.';
      notifyListeners();
      return;
    }
    await _run('Calculating geometry …', () async {
      final temp = await (await getTemporaryDirectory()).createTemp(
        'geometry-',
      );
      try {
        final request = <String, Object?>{
          'operation': 'geometry',
          'action': action,
          'directory': temp.path,
          'size': size,
          'height': height,
          'text': text,
          ...options,
          'triangles': ?triangles,
        };
        if (!create) {
          final input = File('${temp.path}/input.stl');
          await input.writeAsBytes(binaryStl(original!.transformed()));
          request['path'] = input.path;
          if (z != null) request['z'] = z;
        }
        if (otherId != null) {
          final other = objects.firstWhere((o) => o.id == otherId);
          if (other.parentId != null || hasAttachments(other.id)) {
            throw const FormatException(
              'Boolean operations require two parent objects without additional volumes.',
            );
          }
          final input = File('${temp.path}/other.stl');
          await input.writeAsBytes(binaryStl(other.transformed()));
          request['other'] = input.path;
        }
        final result = await _native.call(request);
        final retained = create
            ? objects
            : objects
                  .where((o) => o.id != original!.id && o.id != otherId)
                  .toList();
        final rawObjects = result['objects'] as List;
        if (rawObjects.isEmpty) {
          throw const FormatException(
            'The operation produces no printable geometry.',
          );
        }
        if (retained.length + rawObjects.length > _maxImportVolumes) {
          throw const FormatException(_volumeLimitMessage);
        }
        var remainingTriangles =
            MeshData.maxTriangles - _triangleCount(retained);
        final generated = <SceneObject>[];
        for (final raw in rawObjects) {
          final mesh = await compute(_readBinaryStl, (
            raw['path'] as String,
            create
                ? (action == 'text' ? text : action)
                : '${original!.name} ${generated.length + 1}',
            remainingTriangles,
          ));
          remainingTriangles -= mesh.triangleCount;
          final position = create
              ? [printer.bed / 2, printer.depth / 2, 0.0]
              : (raw['center'] as List)
                    .map((v) => (v as num).toDouble())
                    .toList();
          generated.add(
            SceneObject(
              id: _id(),
              name: mesh.name,
              mesh: mesh,
              plate: activePlate,
              position: position,
              filament: create ? 1 : original!.filament,
              overrides: create ? {} : original!.overrides,
            ),
          );
        }
        if (splitAsParts && generated.length > 1) {
          final rootId = generated.first.id;
          for (var i = 1; i < generated.length; i++) {
            generated[i] = generated[i].copyWith(
              parentId: rootId,
              volumeType: 'part',
            );
          }
        }
        _checkpoint();
        objects = [...retained, ...generated];
        selectedId = generated.first.id;
        _changed();
        status = 'Geometry updated';
      } finally {
        await temp.delete(recursive: true);
      }
    });
  }

  Future<void> importModels({String label = '3D models and projects'}) async {
    if (busy) return;
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _importAndroidModels();
      return;
    }
    final files = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: label,
          extensions: const ['stl', '3mf', 'step', 'stp', 'obj', 'amf', 'svg'],
          uniformTypeIdentifiers: const ['public.data'],
        ),
      ],
    );
    if (files.isEmpty) return;
    await importFiles(files);
  }

  bool _pickingAndroidModels = false;

  Future<void> _importAndroidModels() async {
    if (_pickingAndroidModels) return;
    _pickingAndroidModels = true;
    Directory? directory;
    try {
      directory = await (await getTemporaryDirectory()).createTemp(
        'model-import-',
      );
      final paths = await const MethodChannel(
        'plate_studio/mobile',
      ).invokeListMethod<String>('openModelDocuments', directory.path);
      if (!_disposed && paths != null && paths.isNotEmpty) {
        await importFiles([for (final path in paths) XFile(path)]);
      }
    } catch (failure) {
      if (!_disposed) {
        error = switch (failure) {
          PlatformException(code: 'modelCount') =>
            'Select up to 32 files at a time.',
          PlatformException(code: 'modelFileSize') =>
            'Files must not exceed 100 MB.',
          PlatformException(code: 'modelBatchSize') =>
            'The selected files exceed 256 MB in total.',
          _ => 'Could not open the selected model files.',
        };
        status = 'Operation failed';
        notifyListeners();
      }
    } finally {
      try {
        await directory?.delete(recursive: true);
      } on FileSystemException {
        // Cache cleanup is best effort. The native picker may have already removed it.
      } finally {
        _pickingAndroidModels = false;
      }
    }
  }

  void _applyImportedFilaments(
    int requiredSlots, {
    required List<String> importedColors,
    required bool applyExistingColors,
  }) {
    if (!supportsMultiColor || baseProfile.isEmpty) return;
    final names = [...filamentNames];
    if (names.isEmpty) return;
    final maxAllowed = isFixedMultiExtruder
        ? math.max(1, printer.extruders)
        : 16;
    final targetCount = requiredSlots
        .clamp(names.length, maxAllowed)
        .clamp(1, maxAllowed);
    final needsExpand = targetCount > names.length;
    final canColorExisting = applyExistingColors && importedColors.isNotEmpty;
    if (!needsExpand && !canColorExisting) return;

    final next = Map<String, dynamic>.from(baseProfile);
    final oldCount = names.length;
    if (needsExpand) {
      while (names.length < targetCount) {
        names.add(names.first);
      }
      for (final key in next.keys.toList()) {
        if (key == 'filament_settings_id' ||
            key == 'filament_colour' ||
            key == 'filament_map' ||
            key == 'flush_volumes_matrix' ||
            key == 'flush_volumes_vector' ||
            key == 'nozzle_diameter' ||
            key == 'extruder_colour' ||
            key == 'extruder_offset' ||
            key == 'printable_area' ||
            key == 'extruder_printable_area') {
          continue;
        }
        final val = next[key];
        if (val is List &&
            val.length == oldCount &&
            (filamentKeys.contains(key) || key.startsWith('filament_'))) {
          final seed = val.isNotEmpty ? val.first : '0';
          next[key] = [
            ...val,
            for (var i = oldCount; i < targetCount; i++) seed,
          ];
        }
      }
    }

    final existingColors = [...filamentColorHexes];
    final colors = List<String>.generate(targetCount, (i) {
      if ((canColorExisting || i >= oldCount) && i < importedColors.length) {
        return importedColors[i];
      }
      if (i < existingColors.length) return existingColors[i];
      return FilamentPalette.defaultHexForSlot(i);
    });

    final maxExt = math.max(1, printer.extruders);
    final existingMap = [...filamentExtruderMap];
    final mapInts = List<int>.generate(targetCount, (i) {
      if (i < existingMap.length) return existingMap[i].clamp(1, maxExt);
      return maxExt > 1 ? (i % maxExt) + 1 : 1;
    });

    final matrix = FlushVolumeCalculator.computeMatrix(
      colors: [for (final hex in colors) FilamentPalette.parseHex(hex)],
      extruderMap: mapInts,
    );
    next['filament_settings_id'] = names;
    next['filament_colour'] = colors;
    next['filament_map'] = [for (final e in mapInts) '$e'];
    next['flush_volumes_matrix'] = [for (final v in matrix) '$v'];
    next['flush_volumes_vector'] = FlushVolumeCalculator.vectorFromMatrix(
      matrix,
      targetCount,
    );
    if (printer.extruders > 1) {
      next['extruder_colour'] = List<String>.generate(
        printer.extruders,
        (extIdx) => extIdx < colors.length
            ? colors[extIdx]
            : FilamentPalette.defaultHexForSlot(extIdx),
      );
    }
    baseProfile = next;
    _filamentColorVersion++;
  }

  List<SceneObject> _normalizeImportedPlacement(
    List<SceneObject> imported, {
    required bool preserveInBoundsPosition,
  }) {
    if (imported.isEmpty) return imported;
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = double.negativeInfinity,
        maxY = double.negativeInfinity,
        maxZ = double.negativeInfinity;
    for (final o in imported) {
      final b = o.bounds;
      minX = math.min(minX, b[0]);
      minY = math.min(minY, b[1]);
      minZ = math.min(minZ, b[2]);
      maxX = math.max(maxX, b[3]);
      maxY = math.max(maxY, b[4]);
      maxZ = math.max(maxZ, b[5]);
    }
    final dz = minZ.abs() > 0.01 ? -minZ : 0.0;
    final area = usableArea;
    final outOfBed =
        !preserveInBoundsPosition ||
        !printer.containsRect([minX, minY, maxX, maxY]) ||
        minX < area[0] - 0.01 ||
        minY < area[1] - 0.01 ||
        maxX > area[2] + 0.01 ||
        maxY > area[3] + 0.01;
    final dx = outOfBed ? printer.bed / 2 - (minX + maxX) / 2 : 0.0;
    final dy = outOfBed ? printer.depth / 2 - (minY + maxY) / 2 : 0.0;
    if (dx == 0.0 && dy == 0.0 && dz == 0.0) return imported;
    return [
      for (final o in imported)
        o.copyWith(
          position: [
            o.position[0] + dx,
            o.position[1] + dy,
            o.position[2] + dz,
          ],
        ),
    ];
  }

  static Stream<Uint8List> _boundedImport(
    XFile file,
    int maximum,
    String message,
  ) async* {
    if (await file.length() > maximum) throw FormatException(message);
    var size = 0;
    await for (final chunk in file.openRead()) {
      size += chunk.length;
      if (size > maximum) throw FormatException(message);
      yield chunk;
    }
  }

  String? _importWarning;

  String? takeImportWarning() {
    final warning = _importWarning;
    _importWarning = null;
    return warning;
  }

  Future<void> importFiles(List<XFile> files) async {
    if (busy || files.isEmpty) return;
    _importWarning = null;
    await _run('Import models', () async {
      if (files.length > _maxImportFiles) {
        throw const FormatException('Select up to 32 files at a time.');
      }
      final previous = _Snapshot(this);
      final colorVersion = _filamentColorVersion;
      try {
        final (message, notice) = await _importModelFiles(files);
        _checkpoint(previous);
        _changed();
        status = message;
        error = notice;
        if (_triangleCount(objects) >= 500000) {
          _importWarning =
              'This project contains at least 500,000 triangles. Editing and slicing may be slower.';
        }
      } catch (_) {
        previous.restore(this);
        _filamentColorVersion = colorVersion;
        rethrow;
      }
    });
  }

  Future<(String, String?)> _importModelFiles(List<XFile> files) async {
    final temp = await getTemporaryDirectory();
    var totalBytes = 0;
    var message = 'Geometry imported';
    String? notice;
    for (final file in files) {
      final buffer = BytesBuilder(copy: false);
      await for (final chunk in _boundedImport(
        file,
        _maxImportBytes,
        'Files must not exceed 100 MB.',
      )) {
        totalBytes += chunk.length;
        if (totalBytes > _maxImportBatchBytes) {
          throw const FormatException(
            'The selected files exceed 256 MB in total.',
          );
        }
        buffer.add(chunk);
      }
      final bytes = buffer.takeBytes();
      final detected = ModelFileFormat.detect(
        bytes: bytes,
        name: file.name,
        path: file.path,
        mimeType: file.mimeType,
      );
      if (detected == null) {
        throw const FormatException(
          'Unsupported file format. Supported formats: 3MF, STL, STEP, OBJ, AMF, SVG.',
        );
      }
      if (detected.isStl) {
        _validateMeshAddition(0);
        final mesh = await compute(_parseStl, (
          bytes,
          detected.displayName,
          _remainingTriangles,
        ));
        _validateMeshAddition(mesh.triangleCount);
        _appendMesh(mesh);
        message = 'Geometry imported';
        notice = null;
      } else {
        final source = File(
          '${temp.path}/${_id()}-import.${detected.extension}',
        );
        final extractDir = Directory('${temp.path}/${_id()}');
        try {
          await source.writeAsBytes(bytes);
          final result = await _native.call({
            'operation': 'import',
            'path': source.path,
            'directory': extractDir.path,
          });
          final rawObjects = result['objects'] as List;
          if (rawObjects.isEmpty) {
            throw const FormatException(
              'The selected file contains no printable geometry.',
            );
          }
          var loaded = <SceneObject>[];
          final tablet = result['tablet'] as Map<String, dynamic>?;
          if (rawObjects.length + (tablet == null ? objects.length : 0) >
              _maxImportVolumes) {
            throw const FormatException(_volumeLimitMessage);
          }
          var remainingTriangles = tablet == null
              ? _remainingTriangles
              : MeshData.maxTriangles;
          final names = tablet == null
              ? plates
              : List<String>.from(tablet['plates'] as List);
          if (names.isEmpty || names.length > 100) {
            throw const FormatException('Invalid build plates.');
          }
          final importedIds = {
            for (final raw in rawObjects)
              if (raw['id'] is String) raw['id'] as String: _id(),
          };
          var hasUnimportedDesktopFeatures = false;
          var maxImportedFilament = 1;
          for (var i = 0; i < rawObjects.length; i++) {
            final raw = rawObjects[i] as Map;
            if (raw['parentId'] != null &&
                !importedIds.containsKey(raw['parentId'])) {
              throw const FormatException(
                'The parent object of a volume is missing.',
              );
            }
            final rawName = (raw['name'] as String? ?? '').trim();
            final objectName = rawName.isNotEmpty
                ? rawName
                : rawObjects.length == 1
                ? detected.baseName
                : '${detected.baseName} ${i + 1}';
            final mesh = await compute(_readBinaryStl, (
              raw['path'] as String,
              objectName,
              remainingTriangles,
            ));
            remainingTriangles -= mesh.triangleCount;
            List<double> vector(String key, List<double> fallback) {
              final v = raw[key] == null
                  ? fallback
                  : (raw[key] as List)
                        .map((v) => (v as num).toDouble())
                        .toList();
              if (v.length != 3 || v.any((v) => !v.isFinite)) {
                throw const FormatException('Invalid object coordinates.');
              }
              return v;
            }

            final index = tablet == null ? activePlate : raw['plate'] as int;
            if (index < 0 || index >= names.length) {
              throw const FormatException('Invalid object plate.');
            }
            final position = tablet != null
                ? vector('position', [0, 0, 0])
                : vector('center', [printer.bed / 2, printer.depth / 2, 0]);
            final rawOverrides = portableSettings(
              Map<String, String>.from(raw['settings'] as Map? ?? {}),
            );
            var objectFilament = raw['filament'] as int? ?? 1;
            if (tablet == null) {
              final extStr = rawOverrides.remove('extruder');
              final parsedExt = extStr == null ? null : int.tryParse(extStr);
              if (raw['filament'] == null &&
                  parsedExt != null &&
                  parsedExt >= 1) {
                objectFilament = parsedExt;
              }
              if (objectFilament > maxImportedFilament) {
                maxImportedFilament = objectFilament;
              }
              final details = raw['volumeDetails'] as List? ?? const [];
              for (final d in details) {
                if (d is Map &&
                    (d['materialPaint'] == true ||
                        d['supportPaint'] == true ||
                        d['seamPaint'] == true ||
                        d['fuzzyPaint'] == true)) {
                  hasUnimportedDesktopFeatures = true;
                }
              }
            }
            loaded.add(
              SceneObject(
                id: importedIds[raw['id']] ?? _id(),
                parentId: raw['parentId'] == null
                    ? null
                    : importedIds[raw['parentId']],
                volumeType: raw['volumeType'] as String? ?? 'part',
                paint: SceneObject.readPaint(raw['paint'], mesh.triangleCount),
                name: mesh.name,
                mesh: mesh,
                plate: index,
                position: position,
                rotation: vector('rotation', [0, 0, 0]),
                scale: vector('scale', [1, 1, 1]),
                printable: raw['printable'] as bool? ?? true,
                filament: objectFilament,
                layerRanges: (raw['layerRanges'] as List? ?? [])
                    .map(
                      (r) => (r as List)
                          .map((v) => (v as num).toDouble())
                          .toList(),
                    )
                    .toList(),
                layerProfile: (raw['layerProfile'] as List? ?? [])
                    .map((v) => (v as num).toDouble())
                    .toList(),
                overrides: rawOverrides,
              ),
            );
          }
          for (final object in loaded) {
            if (![
                  'part',
                  'negative',
                  'modifier',
                  'supportEnforcer',
                  'supportBlocker',
                ].contains(object.volumeType) ||
                (object.parentId == null && object.volumeType != 'part') ||
                (object.parentId != null &&
                    !loaded.any(
                      (p) =>
                          p.id == object.parentId &&
                          p.parentId == null &&
                          p.plate == object.plate,
                    ))) {
              throw const FormatException('Invalid volume assignment.');
            }
          }
          if (tablet != null) {
            final profile =
                _importedPrinters
                    .where(
                      (p) =>
                          p.id == tablet['localPrinter'] &&
                          p.source.base.id == tablet['printer'],
                    )
                    .firstOrNull ??
                PrinterProfile.values
                    .where((p) => p.id == tablet['printer'])
                    .firstOrNull;
            if (profile == null) {
              throw const FormatException(
                'Unknown printer preset in the project.',
              );
            }
            printer = profile;
            plates = names;
            _layerEvents = LayerEvent.readPlates(
              tablet['layerEvents'],
              names.length,
            );
            final locks = tablet['lockedPlates'];
            lockedPlates = (locks is List ? locks : const [])
                .whereType<int>()
                .where((i) => i >= 0 && i < names.length)
                .toSet();
            activePlate = (tablet['activePlate'] as int).clamp(
              0,
              plates.length - 1,
            );
            objects = loaded;
            projectName = tablet['name'] as String;
            baseProfile = portableSettings(
              Map<String, dynamic>.from(tablet['profile'] as Map),
            );
            _importedProjectProfile = true;
            overrides = portableSettings(
              Map<String, String>.from(tablet['settings'] as Map),
            );
            processName = baseProfile['print_settings_id'] as String;
            filamentName =
                (baseProfile['filament_settings_id'] as List).first as String;
            _filamentColorVersion++;
            await _refreshSchema();
          } else {
            if (detected.is3mf) {
              final hadObjects = objects.isNotEmpty;
              final importedColors = ModelFileFormat.parseFilamentColors(
                (result['settings'] as Map?)?['filament_colour'] as String?,
              );
              _applyImportedFilaments(
                maxImportedFilament,
                importedColors: importedColors,
                applyExistingColors: !hadObjects,
              );
              final maxSlot = math.max(1, filamentNames.length);
              loaded = [
                for (final o in loaded)
                  o.copyWith(
                    filament: supportsMultiColor
                        ? o.filament.clamp(1, maxSlot)
                        : 1,
                  ),
              ];
              loaded = _normalizeImportedPlacement(
                loaded,
                preserveInBoundsPosition: true,
              );
            } else {
              loaded = _normalizeImportedPlacement(
                loaded,
                preserveInBoundsPosition: false,
              );
            }
            objects = [...objects, ...loaded];
          }
          selectedId =
              loaded.where((o) => o.plate == activePlate).firstOrNull?.id ??
              plateObjects.firstOrNull?.id;
          message = tablet != null
              ? 'Project opened'
              : detected.is3mf
              ? (loaded.length == 1
                    ? '3MF imported'
                    : '3MF imported (${loaded.length} objects)')
              : 'Geometry imported';
          notice =
              tablet == null && detected.is3mf && hasUnimportedDesktopFeatures
              ? 'Face painting from the 3MF was skipped during import.'
              : null;
        } finally {
          if (await source.exists()) {
            await source.delete().catchError((_) => source);
          }
          if (await extractDir.exists()) {
            await extractDir
                .delete(recursive: true)
                .catchError((_) => extractDir);
          }
        }
      }
    }
    return (message, notice);
  }

  Future<void> slice() => _slicePlates([
    if (plateObjects.any((o) => o.printable && o.parentId == null)) activePlate,
  ]);

  Future<void> sliceAll() => _slicePlates([
    for (var i = 0; i < plates.length; i++)
      if (objects.any((o) => o.plate == i && o.printable)) i,
  ]);

  Future<void> _slicePlates(List<int> indices) async {
    if (busy || indices.isEmpty) return;
    if (needsSlicingServer) {
      error = serverRequired.message;
      notifyListeners();
      return;
    }
    exitAssemblyView();
    final problems = [
      for (final i in indices)
        for (final issue in placementErrorsFor(i)) '${plates[i]}: $issue',
    ];
    if (problems.isNotEmpty) {
      error = problems.join('\n');
      notifyListeners();
      return;
    }
    slicing = true;
    _cancel = false;
    progress = 0;
    for (final i in indices) {
      final previous = plateSlices.remove(i);
      if (previous != null) _discardSlice(previous);
      if (!_layerEventDraftPreviews.containsKey(i)) _layerEventNumbers.remove(i);
    }
    if (indices.contains(activePlate)) {
      if (!layerEventsNeedSlice || hasImportedGcode) toolpath = null;
      output = null;
      printPackage = null;
    }
    var completed = 0;
    try {
      await _run('Slicing build plates …', () async {
        if (needsSlicingServer) throw serverRequired;
        final remote = slicingServer.useRemote;
        final profile = await _profileFile();
        final dir = await _work.directory;
        for (final index in indices) {
          if (_cancel || _disposed) throw SlicingCancelled();
          status =
              '${plates[index]} · Slicing ${completed + 1}/${indices.length} …';
          notifyListeners();
          final items = printableObjects(index);
          final vertices = await compute(_merge, items);
          final compactPaint = SceneObject.shouldCompactPaint(items);
          var offset = 0;
          final parts = <Map<String, Object?>>[];
          for (final item in items) {
            final part = item.metadata(offset, compactPaint: compactPaint);
            if (remote) {
              part['settings'] = portableSettings(item.overrides);
            }
            parts.add(part);
            offset += item.mesh.triangleCount;
          }
          if (_cancel || _disposed) throw SlicingCancelled();
          final path = '${dir.path}/plate-${index + 1}-${_id()}.gcode';
          final usedSlots = usedFilamentsOnPlate(index);
          final layerEvents = _layerEvents[index] ?? const <LayerEvent>[];
          final layerEventCommands = <LayerEventKind, String>{};
          for (final event in layerEvents) {
            final command = layerEventCommandFor(event.kind, plate: index);
            if (command == null) {
              throw const FormatException(
                'The printer preset does not support this layer event.',
              );
            }
            layerEventCommands[event.kind] = command;
          }
          var sliceOverrides = <String, String>{...overrides};
          if (hasMixedNozzleSizes) {
            sliceOverrides = MixedNozzleHelper.buildNozzleAgnosticOverrides(
              existingOverrides: sliceOverrides,
              baseProfile: baseProfile,
              schemaValues: values,
              referenceNozzle: printer.nozzle,
              diameters: nozzleDiameters,
            );
          }
          if (usedSlots.length > 1 &&
              !sliceOverrides.containsKey('enable_prime_tower')) {
            sliceOverrides['enable_prime_tower'] = '1';
          }
          if (printer.extruders > 1 &&
              !sliceOverrides.containsKey('filament_map_mode')) {
            sliceOverrides['filament_map_mode'] = 'Manual';
          }
          final effectiveLayerHeight =
              double.tryParse(
                sliceOverrides['layer_height'] ?? setting('layer_height'),
              ) ??
              printer.defaultLayer;
          final data = {
            'objects': parts,
            if (layerEvents.isNotEmpty)
              'layer_events': layerEvents
                  .map((event) => event.toJson())
                  .toList(),
            if (printer.isBambu) 'package_path': '$path.3mf',
            'origin': [printer.originX, printer.originY],
            'layer_height': effectiveLayerHeight,
            'walls': int.tryParse(setting('wall_loops')) ?? 2,
            'infill':
                int.tryParse(
                  setting('sparse_infill_density').replaceAll('%', ''),
                ) ??
                15,
            'supports': setting('enable_support') == '1',
            'overrides': remote
                ? portableSettings(sliceOverrides)
                : sliceOverrides,
          };
          String? target;
          late final Toolpath preview;
          try {
            // An iPad using the helper receives its preview with the G-code.
            if (Platform.isIOS && remote) {
              target = '${dir.path}/preview-${_id()}.json';
            }
            await _slicer.slice(vertices, profile, jsonEncode(data), path, (p) {
              if (_disposed) return;
              progress = (completed + p) / indices.length;
              notifyListeners();
            }, preview: target);
            if (_cancel || _disposed) throw SlicingCancelled();
            target ??= await _previewFile(path);
            preview = await compute(_parsePreviewFile, target);
            Map<int, int>? numbers;
            if (layerEvents.isNotEmpty ||
                LayerEventKind.values.any(
                  (kind) => layerEventCommandFor(kind, plate: index) != null,
                )) {
              numbers = await readLayerEventOutput(
                path,
                preview,
                layerEvents,
                layerEventCommands,
              );
            }
            if (_cancel || _disposed) throw SlicingCancelled();
            unawaited(_work.discard(_layerEventDraftPreviews.remove(index)));
            _layerEventNumbers.remove(index);
            if (numbers != null) _layerEventNumbers[index] = numbers;
            plateSlices[index] = PlateSlice(
              path,
              printer.isBambu ? '$path.3mf' : null,
              target,
              preview.seconds,
            );
          } catch (_) {
            await _work.discard(target);
            await _work.discard(path);
            await _work.discard('$path.3mf');
            rethrow;
          }
          if (index == activePlate) {
            output = path;
            printPackage = printer.isBambu ? '$path.3mf' : null;
            toolpath = preview;
            previewFirstLayer = 0;
            previewLayer = math.max(0, preview.layers.length - 1);
          }
          completed++;
          progress = completed / indices.length;
          notifyListeners();
        }
        if (plateSlices[activePlate] == null) {
          activePlate = indices.first;
          selectedId = plateObjects.firstOrNull?.id;
          revision++;
          _render();
          await _restorePreview(activePlate, plateSlices[activePlate]!);
        }
        selectedTab = 1;
        status = completed == 1
            ? 'Print file is ready'
            : '$completed build plates are ready';
      }, keepSlicingMode: true);
    } finally {
      slicing = false;
      if (_cancel) {
        status =
            'Slicing cancelled · $completed/${indices.length} plates complete';
      }
      if (toolpath == null && output == null && layerEventsNeedSlice) {
        unawaited(_restoreLayerEventDraft(activePlate));
      }
      notifyListeners();
    }
  }

  void _discardSlice(PlateSlice slice) {
    for (final path in [slice.gcode, slice.package, slice.preview]) {
      unawaited(_work.discard(path));
    }
  }

  Future<void> finishShare(String path) async {
    // Active slices stay available for preview and printing.
    if (path == output ||
        path == printPackage ||
        plateSlices.values.any((s) => path == s.gcode || path == s.package)) {
      return;
    }
    await _work.discard(path);
    if (projectPath == path) projectPath = null;
  }

  Future<String> _previewFile(String path) async {
    final directory = await _work.directory;
    final target = '${directory.path}/preview-${_id()}.json';
    try {
      await _native.call({
        'operation': 'preview',
        'path': path,
        'output': target,
      });
    } catch (_) {
      await _work.discard(target);
      rethrow;
    }
    return target;
  }

  Future<void> _loadPreview(String path) async {
    final target = await _previewFile(path);
    try {
      toolpath = await compute(_parsePreviewFile, target);
    } finally {
      await _work.discard(target);
    }
    previewFirstLayer = 0;
    previewLayer = math.max(0, toolpath!.layers.length - 1);
  }

  Future<void> _restorePreview(int plate, PlateSlice result) async {
    final version = revision;
    try {
      final data = await compute(_parsePreviewFile, result.preview);
      if (_disposed ||
          revision != version ||
          activePlate != plate ||
          plateSlices[plate] != result) {
        return;
      }
      output = result.gcode;
      printPackage = result.package;
      toolpath = data;
      previewFirstLayer = 0;
      previewLayer = math.max(0, data.layers.length - 1);
    } catch (e) {
      if (_disposed || revision != version || activePlate != plate) return;
      plateSlices.remove(plate);
      output = null;
      printPackage = null;
      toolpath = null;
      error = 'Preview is no longer available. Slice this plate again.';
    }
    notifyListeners();
  }

  Future<void> _restoreLayerEventDraft(int plate) async {
    final path = _layerEventDraftPreviews[plate];
    if (path == null) return;
    final version = revision;
    bool current() =>
        !_disposed &&
        revision == version &&
        activePlate == plate &&
        _layerEventDraftPreviews[plate] == path &&
        output == null;
    try {
      final data = await compute(_parsePreviewFile, path);
      if (!current()) return;
      toolpath = data;
      previewFirstLayer = 0;
      previewLayer = math.max(0, data.layers.length - 1);
    } catch (_) {
      if (!current()) return;
      _layerEventDraftPreviews.remove(plate);
      unawaited(_work.discard(path));
    }
    notifyListeners();
  }

  Future<void> importGcode() async {
    if (busy) return;
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'G-Code',
          extensions: isAndroid ? null : const ['gcode'],
          mimeTypes: isAndroid ? const ['*/*'] : null,
          uniformTypeIdentifiers: const ['public.data'],
        ),
      ],
    );
    if (file != null) await importGcodeFile(file);
  }

  Future<void> importGcodeFile(XFile file) async {
    if (busy) return;
    await _run('Open G-code …', () async {
      final dir = await _work.directory;
      final local = File('${dir.path}/import-${_id()}.gcode');
      try {
        final sink = local.openWrite();
        try {
          await sink.addStream(
            _boundedImport(
              file,
              _maxImportBytes,
              'G-code must not exceed 100 MB.',
            ),
          );
        } finally {
          await sink.close();
        }
        await _loadPreview(local.path);
      } catch (_) {
        await _work.discard(local.path);
        rethrow;
      }
      await _work.discard(_importedGcodePath);
      printPackage = null;
      output = local.path;
      _importedGcodePath = local.path;
      _importedGcodeName = file.name.split(RegExp(r'[/\\]')).last;
      selectedTab = 1;
      status = 'G-code opened';
    });
  }

  Future<String?> saveProject() async {
    if (busy || objects.isEmpty) return null;
    String? saved;
    await _run('Saving project …', () async {
      final dir = await _work.directory;
      final temp = await (await getTemporaryDirectory()).createTemp('project-');
      final path = '${dir.path}/project-${_id()}.3mf';
      try {
        final entries = <Map<String, Object?>>[];
        final compactPaint = SceneObject.shouldCompactPaint(objects);
        final annotations = {
          for (final object in objects)
            object.id: object.paintMetadata(compact: compactPaint),
        };
        for (final o in objects) {
          final file = File('${temp.path}/world-${o.id}.stl');
          final local = File('${temp.path}/local-${o.id}.stl');
          await file.writeAsBytes(binaryStl(o.transformed()));
          await local.writeAsBytes(binaryStl(o.mesh.vertices));
          entries.add({
            'path': file.path,
            'localPath': local.path,
            'id': o.id,
            'parentId': ?o.parentId,
            'volumeType': o.volumeType,
            'paint': annotations[o.id],
            'name': o.name,
            'filament': o.filament,
            'settings': portableSettings(o.overrides),
            'layerRanges': o.layerRanges,
            'layerProfile': o.layerProfile,
          });
        }
        await _native.call({
          'operation': 'project',
          'path': path,
          'profile': await _profileFile(),
          'settings': portableSettings(overrides),
          'objects': entries,
          'tablet': {
            'version': 2,
            'name': projectName,
            'plates': plates,
            'lockedPlates': lockedPlates.toList()..sort(),
            if (_layerEvents.isNotEmpty)
              'layerEvents': {
                for (final entry in _layerEvents.entries)
                  '${entry.key}': entry.value
                      .map((event) => event.toJson())
                      .toList(),
              },
            'activePlate': activePlate,
            'printer': _catalogPrinter.id,
            if (printerIsImported) 'localPrinter': printer.id,
            'profile': portableSettings(baseProfile),
            'settings': portableSettings(overrides),
            'objects': [
              for (final o in objects)
                {
                  'id': o.id,
                  'parentId': ?o.parentId,
                  'volumeType': o.volumeType,
                  'paint': annotations[o.id],
                  'name': o.name,
                  'plate': o.plate,
                  'filament': o.filament,
                  'printable': o.printable,
                  'position': o.position,
                  'rotation': o.rotation,
                  'scale': o.scale,
                  'settings': portableSettings(o.overrides),
                  'layerRanges': o.layerRanges,
                  'layerProfile': o.layerProfile,
                },
            ],
          },
        });
        projectPath = saved = path;
        status = '3MF ready to share';
      } finally {
        if (saved == null) await _work.discard(path);
        await _work.discard('$path.partial.3mf');
        await temp.delete(recursive: true);
      }
    });
    return saved;
  }

  Future<String?> exportStl() async {
    final items = printableObjects(activePlate);
    if (items.any((o) => o.volumeType != 'part')) {
      error =
          'This project contains additional volumes. Save as 3MF to preserve cutouts and local settings.';
      notifyListeners();
      return null;
    }
    if (items.isEmpty) return null;
    final directory = await _work.directory;
    final file = File('${directory.path}/plate.stl');
    await file.writeAsBytes(binaryStl(await compute(_merge, items)));
    return file.path;
  }

  void cancel() {
    _cancel = true;
    if (!orienting) _slicer.cancel();
    status = orienting
        ? 'Orientation will be cancelled after the current object …'
        : 'Cancelling …';
    notifyListeners();
  }

  void newProject() {
    if (busy) return;
    _checkpoint();
    objects = [];
    plates = ['Plate 1'];
    lockedPlates = {};
    _layerEvents = {};
    activePlate = 0;
    selectedId = null;
    projectName = 'Untitled';
    projectPath = null;
    _changed();
  }

  void setPreviewLayer(int i) {
    setPreviewRange(previewFirstLayer, i);
  }

  void setPreviewRange(int first, int last) {
    final maximum = math.max(0, (toolpath?.layers.length ?? 0) - 1);
    previewLayer = last.clamp(0, maximum);
    previewFirstLayer = first.clamp(0, previewLayer);
    notifyListeners();
  }

  Future<void> _run(
    String message,
    Future<void> Function() action, {
    bool keepSlicingMode = false,
  }) async {
    busy = true;
    error = null;
    _remoteError = null;
    status = message;
    notifyListeners();
    try {
      if (keepSlicingMode) {
        await slicingServer.runWithStableSelection(action);
      } else {
        await action();
      }
    } on SlicingCancelled {
      status = 'Slicing cancelled';
    } catch (e) {
      _setOperationError(e);
      status = 'Operation failed';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  void _setOperationError(Object failure) {
    _remoteError = failure is RemoteEngineError ? failure : null;
    error = failure is FormatException ? failure.message : failure.toString();
  }

  static int _nextId = 0;
  static String _id() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_nextId++}';
}

typedef _PrintSelection = ({
  String path,
  String project,
  bool imported,
  String? importedName,
  bool importedProjectProfile,
  String process,
  String materials,
  String layerHeight,
  PrinterProfile profile,
  int revision,
  int plate,
  PrinterConnectionConfig? connection,
  LanPrintDestination? lan,
  bool useLan,
});

extension on _PrintSelection {
  _PrintSelection withLanRemoved() => (
    path: path,
    project: project,
    imported: imported,
    importedName: importedName,
    importedProjectProfile: importedProjectProfile,
    process: process,
    materials: materials,
    layerHeight: layerHeight,
    profile: profile,
    revision: revision,
    plate: plate,
    connection: connection,
    lan: null,
    useLan: useLan,
  );
}

class PrintJob {
  final StudioController _owner;
  final _PrintSelection _selection;
  final Digest _digest;
  final bool _hostOnly;
  final bool _connectedLanOnly;
  final XFile? _picked;
  final String? _model;
  bool _used = false;

  PrintJob._(
    this._owner,
    this._selection,
    this._digest,
    this._hostOnly,
    this._connectedLanOnly, [
    this._picked,
    this._model,
  ]);

  bool get isBambuLan => _selection.useLan;
  bool get imported => _selection.imported;
  bool get importedProjectProfile => _selection.importedProjectProfile;
  bool get requiresCompatibilityApproval => imported || importedProjectProfile;
  String get printerPreset => _model ?? _selection.profile.presetName;
  String get process => _selection.process;
  String get materials => _selection.materials;
  String get layerHeight => _selection.layerHeight;
  String get fileName => imported
      ? _selection.importedName ?? 'Imported.gcode'
      : '${_selection.project}.gcode';
  String get destination {
    final connection = _selection.connection;
    if (isBambuLan) {
      final host = _selection.lan?.host ?? connection!.host.trim();
      final serial = _selection.lan?.serial ?? connection!.serialNumber.trim();
      return 'Bambu Lab LAN · $host · $serial';
    }
    final uri = connection?.normalizedBaseUri();
    final label = connection!.hostType.label;
    return uri == null ? label : '$label · ${uri.origin}${uri.path}';
  }
}

class PlateSlice {
  final String gcode, preview;
  final String? package;
  final double seconds;
  const PlateSlice(this.gcode, this.package, this.preview, this.seconds);
}

class _Snapshot {
  final List<SceneObject> objects;
  final List<String> plates;
  final Set<int> lockedPlates;
  final Map<int, List<LayerEvent>> layerEvents;
  final Set<String> selections;
  final int activePlate;
  final String? selection;
  final PrinterProfile printer;
  final bool importedProjectProfile;
  final Map<String, String> overrides;
  final Map<String, dynamic> profile;
  final String process, filament, name;
  final String? path;
  final Map<String, String> values;
  final Set<String> filamentKeys, processKeys;
  final List<Map<String, dynamic>> fields;
  _Snapshot(StudioController c)
    : objects = List.of(c.objects),
      plates = List.of(c.plates),
      lockedPlates = Set.of(c.lockedPlates),
      layerEvents = Map.of(c._layerEvents),
      selections = Set.of(c._selectedIds),
      activePlate = c.activePlate,
      selection = c.selectedId,
      printer = c.printer,
      importedProjectProfile = c._importedProjectProfile,
      overrides = Map.of(c.overrides),
      profile = Map.of(c.baseProfile),
      process = c.processName,
      filament = c.filamentName,
      name = c.projectName,
      path = c.projectPath,
      values = Map.of(c.values),
      filamentKeys = Set.of(c.filamentKeys),
      processKeys = Set.of(c.processKeys),
      fields = List.of(c.fields);
  void restore(StudioController c) {
    c.objects = List.of(objects);
    c.plates = List.of(plates);
    c.lockedPlates = Set.of(lockedPlates);
    c._layerEvents = Map.of(layerEvents);
    c.activePlate = activePlate;
    c.selectedId = selection;
    c._selectedIds = Set.of(selections);
    c.printer = printer;
    c._importedProjectProfile = importedProjectProfile;
    c.overrides = Map.of(overrides);
    c.baseProfile = Map.of(profile);
    c.processName = process;
    c.filamentName = filament;
    c.projectName = name;
    c.projectPath = path;
    c.values = Map.of(values);
    c.filamentKeys = Set.of(filamentKeys);
    c.processKeys = Set.of(processKeys);
    c.fields = List.of(fields);
  }
}

MeshData _parseStl((Uint8List, String, int) request) {
  final (bytes, name, triangleLimit) = request;
  return MeshData.fromStl(bytes, name, triangleLimit: triangleLimit);
}

Future<MeshData> _readBinaryStl((String, String, int) request) async {
  final (path, name, triangleLimit) = request;
  final maxBytes = MeshData.binaryStlSize(triangleLimit);
  final file = await File(path).open();
  try {
    final length = await file.length();
    if (length > maxBytes) {
      throw const FormatException(MeshData.triangleLimitMessage);
    }
    final bytes = await file.read(length + 1);
    if (bytes.length > maxBytes) {
      throw const FormatException(MeshData.triangleLimitMessage);
    }
    if (bytes.length != length) {
      throw const FormatException(
        'The binary STL file is damaged or incomplete.',
      );
    }
    return MeshData.fromStl(bytes, name, triangleLimit: triangleLimit);
  } finally {
    await file.close();
  }
}

Uint8List _orientationInput(SceneObject object) =>
    binaryStl(object.transformed());
List<double> _orientationPosition((SceneObject, List<double>) request) =>
    request.$1.oriented(request.$2).position;
Float32List _merge(List<SceneObject> objects) {
  final out = Float32List(
    objects.fold(0, (n, o) => n + o.mesh.vertices.length),
  );
  var offset = 0;
  for (final o in objects) {
    final end = offset + o.mesh.vertices.length;
    o.transformInto(Float32List.sublistView(out, offset, end));
    offset = end;
  }
  return out;
}

Future<Toolpath> _parsePreviewFile(String path) async {
  final file = File(path);
  if (await file.length() > 96 * 1024 * 1024) {
    throw const FormatException('The toolpath preview exceeds 96 MB.');
  }
  return Toolpath.fromJson(
    jsonDecode(await file.readAsString()) as Map<String, dynamic>,
  );
}
