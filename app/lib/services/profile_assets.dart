import 'dart:convert';
import 'package:flutter/services.dart';
import '../store_client.dart';
import 'remote_engine.dart';

/// The independent client receives presets as data. It never downloads plugins,
/// executable modules or UI code. The community builds ship their own catalog.
Future<Map<String, dynamic>> profileAsset(String file) async {
  if (storeClient) return RemoteEngine.asset(file);
  return jsonDecode(await rootBundle.loadString('assets/profiles/$file'))
      as Map<String, dynamic>;
}
