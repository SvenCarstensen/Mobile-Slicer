import 'package:flutter/widgets.dart';
import 'package:plate_studio/l10n/strings.dart';

extension DeviceMessage on BuildContext {
  String trDeviceMessage(String message, {int depth = 0}) {
    if (depth >= 4 || message.length > 4096) return message;
    for (final (prefix, template) in const [
      ('Bad state: ', 'Bad state: {0}'),
      ('FormatException: ', 'FormatException: {0}'),
      ('HttpException: ', 'HttpException: {0}'),
      ('Connection test failed: ', 'Connection test failed: {0}'),
      ('Command failed: ', 'Command failed: {0}'),
      ('Upload failed: ', 'Upload failed: {0}'),
      ('Request failed: ', 'Request failed: {0}'),
      ('Printer message: ', 'Printer message: {0}'),
    ]) {
      if (!message.startsWith(prefix)) continue;
      final detail = message.substring(prefix.length);
      final translated = prefix == 'Printer message: '
          ? detail.split(' · ').map(tr).join(' · ')
          : trDeviceMessage(detail, depth: depth + 1);
      return tr(template, [translated]);
    }
    return tr(message);
  }
}
