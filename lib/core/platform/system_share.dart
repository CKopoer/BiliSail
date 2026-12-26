import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

typedef SystemShare = Future<bool> Function(int viewId, String text);

/// A chooser handoff never implies that the user sent anything.
final systemShareProvider = Provider<SystemShare?>((ref) {
  final desktop = Platform.isWindows || Platform.isMacOS;
  if (!desktop && !Platform.isAndroid && !Platform.isIOS) return null;
  final channel = MethodChannel(
    desktop ? 'bilisail/desktop_window' : 'bilisail/share',
  );
  return (viewId, text) async {
    try {
      return await channel.invokeMethod<bool>('shareText', {
            'viewId': viewId,
            'text': text,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  };
});
