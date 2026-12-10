import 'dart:async';

import 'package:bili_api/bili_api.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Reads platform facts for recommendation requests without hardware IDs.
final class AppRequestDevice {
  const AppRequestDevice();
  static const _channel = MethodChannel('dev.bilisail/app_request_device');

  Future<bool> hasDesktopWeChat() async {
    if (defaultTargetPlatform != TargetPlatform.windows) return false;
    try {
      // Only query the registered protocol handler. Never launch the app.
      return await canLaunchUrl(Uri.parse('weixin://'))
          .timeout(const Duration(seconds: 1));
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<Map<String, Object?>?> _read({
    Duration timeout = const Duration(seconds: 2),
  }) => _channel.invokeMapMethod<String, Object?>('read').timeout(timeout);

  Future<bool?> usesWifi() async {
    final facts = await _read(timeout: const Duration(seconds: 1));
    return facts == null ? null : facts['network'] == 'wifi';
  }

  Future<AppDeviceInfo> load() async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const AppDeviceInfo();
    }
    try {
      final data = await _read();
      String value(String key, String fallback) {
        final text = data?[key];
        return text is String &&
                text.isNotEmpty &&
                text.length <= 100 &&
                !RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)
            ? text
            : fallback;
      }

      final network = value('network', '');
      return AppDeviceInfo(
        model: value('model', 'android'),
        osVersion: value('osVersion', ''),
        network: const {'wifi', 'mobile'}.contains(network) ? network : '',
      );
    } on MissingPluginException {
      return const AppDeviceInfo(model: 'android', osVersion: '', network: '');
    } on TimeoutException {
      return const AppDeviceInfo(model: 'android', osVersion: '', network: '');
    } on PlatformException {
      return const AppDeviceInfo(model: 'android', osVersion: '', network: '');
    }
  }
}
