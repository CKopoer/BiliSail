import 'dart:async';

import 'package:flutter/services.dart';

/// Enabled IMEs are a hint only. TV firmware may still decline to show one.
final class TextInputSettings {
  const TextInputSettings();

  static const _channel = MethodChannel('dev.bilisail.bilisail/text_input');

  Future<bool> available() => _invoke('available');
  Future<bool> openSettings() => _invoke('openSettings');

  Future<bool> _invoke(String method) async {
    try {
      return await _channel
              .invokeMethod<bool>(method)
              .timeout(const Duration(seconds: 2)) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }
}
