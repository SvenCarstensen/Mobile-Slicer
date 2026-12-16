// Run existing engine, editing and offline device regressions against Orca.
import 'package:flutter_test/flutter_test.dart';
import 'documentation_screenshots_test.dart' as documentation;
import 'catalog_test.dart' as catalog;
import 'engine_contract_test.dart' as engine_contract;
import 'device_web_view_test.dart' as device_web_view;
import 'cloud_read_only_test.dart' as cloud_read_only;
import 'slicing_test.dart' as slicing;
import 'preset_slicing_test.dart' as preset_slicing;
import 'geometry_test.dart' as geometry;
import 'orientation_test.dart' as orientation;
import 'model_editing_test.dart' as model_editing;
import 'drying_dovetail_test.dart' as drying_dovetail;
import 'cut_connector_test.dart' as cut_connector;
import 'cut_plane_test.dart' as cut_plane;
import 'transform_test.dart' as transform;
import 'material_test.dart' as material;
import 'desktop_workflows_test.dart' as desktop_workflows;
import 'package_test.dart' as package;
import 'toolpath_test.dart' as toolpath;
import 'network_test.dart' as network;
import 'camera_test.dart' as camera;
import 'cloud_ui_test.dart' as cloud_ui;

void main() {
  group('catalog', catalog.main);
  group('engine_contract', engine_contract.main);
  group('cloud_read_only', cloud_read_only.main);
  group('slicing', slicing.main);
  group('preset_slicing', preset_slicing.main);
  group('geometry', geometry.main);
  group('orientation', orientation.main);
  group('model_editing', model_editing.main);
  group('drying_dovetail', drying_dovetail.main);
  group('cut_connector', cut_connector.main);
  group('cut_plane', cut_plane.main);
  group('transform', transform.main);
  group('material', material.main);
  group('desktop_workflows', desktop_workflows.main);
  group('package', package.main);
  group('toolpath', toolpath.main);
  group('network', network.main);
  group('camera', camera.main);
  group('cloud_ui', cloud_ui.main);
  group('device_web_view', device_web_view.main);
  group('documentation', documentation.main);
}
