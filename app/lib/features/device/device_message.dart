import 'package:flutter/widgets.dart';
import 'package:plate_studio/l10n/strings.dart';

extension DeviceMessage on BuildContext {
  String trDeviceMessage(String message, {int depth = 0}) {
    if (depth >= 4 || message.length > 4096) return message;
    final rejection = RegExp(
      r'^The printer rejected the FTP ([A-Z]{3,5}) \(FTP (\d{3})\)\.$',
    ).firstMatch(message);
    if (rejection != null) {
      return tr('The printer rejected the FTP {0} (FTP {1}).', [
        rejection[1]!,
        rejection[2]!,
      ]);
    }
    for (final (prefix, template) in const [
      ('Bad state: ', 'Bad state: {0}'),
      ('FormatException: ', 'FormatException: {0}'),
      ('HttpException: ', 'HttpException: {0}'),
      ('Connection test failed: ', 'Connection test failed: {0}'),
      ('Command failed: ', 'Command failed: {0}'),
      ('Upload failed: ', 'Upload failed: {0}'),
      ('Request failed: ', 'Request failed: {0}'),
    ]) {
      if (!message.startsWith(prefix)) continue;
      final detail = message.substring(prefix.length);
      return tr(template, [trDeviceMessage(detail, depth: depth + 1)]);
    }
    return tr(message);
  }
}
