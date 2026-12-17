// Run existing engine, editing and offline device regressions against Orca.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:plate_studio/services/slicing_server_settings.dart';
import 'package:plate_studio/store_client.dart';

import 'remote_test_fixture.dart';
import 'documentation_screenshots_test.dart' as documentation;
import 'catalog_test.dart' as catalog;
import 'engine_contract_test.dart' as engine_contract;
import 'device_web_view_test.dart' as device_web_view;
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
import 'secure_storage_test.dart' as secure_storage;
import 'interface_languages_test.dart' as interface_languages;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final withRemote = Platform.isIOS && isolatedRemoteTest && !storeClient;
  if (withRemote) {
    final settings = SlicingServerSettings.instance;
    var changed = false;
    setUpAll(() async {
      final config = remoteTestConfig();
      await settings.load();
      expectBlankServerSettings(settings);
      changed = true;
      await settings.save(config);
    });
    tearDownAll(() async {
      if (changed) await forgetTestServer(settings);
    });
  }

  final workspaceSkip = storeClient
      ? 'Legacy regressions use the community client. Run remote_slicing_test.dart for the Store client.'
      : Platform.isIOS && !withRemote
      ? 'Provide the isolated slicing server test configuration for iOS.'
      : false;
  group('catalog', catalog.main, skip: workspaceSkip);
  group('engine_contract', () => engine_contract.main(withRemote: withRemote));
  group('slicing', slicing.main, skip: workspaceSkip);
  group('preset_slicing', preset_slicing.main, skip: workspaceSkip);
  group('geometry', geometry.main, skip: workspaceSkip);
  group('orientation', orientation.main, skip: workspaceSkip);
  group('model_editing', model_editing.main, skip: workspaceSkip);
  group('drying_dovetail', drying_dovetail.main, skip: workspaceSkip);
  group('cut_connector', cut_connector.main, skip: workspaceSkip);
  group('cut_plane', cut_plane.main, skip: workspaceSkip);
  group('transform', transform.main, skip: workspaceSkip);
  group('material', material.main, skip: workspaceSkip);
  group('desktop_workflows', desktop_workflows.main, skip: workspaceSkip);
  group('package', package.main, skip: workspaceSkip);
  group('toolpath', toolpath.main, skip: workspaceSkip);
  group('network', network.main);
  group('camera', camera.main);
  group('secure_storage', secure_storage.main, skip: storeClient);
  group('device_web_view', device_web_view.main, skip: storeClient);
  group('interface_languages', interface_languages.main, skip: workspaceSkip);
  group('documentation', documentation.main, skip: workspaceSkip);
}
