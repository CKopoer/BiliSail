import 'dart:async';

import 'package:flutter/services.dart';

typedef PlayerBattery = ({int percent, bool charging});

/// A missing reading (e.g. iOS Simulator) must not look like a dead battery.
Future<PlayerBattery?> readPlayerBattery() async {
  try {
    final state = await const MethodChannel('bilisail/player_battery')
        .invokeMapMethod<String, Object?>('read')
        .timeout(const Duration(seconds: 2));
    if (state case {'percent': int level, 'charging': bool charging}
        when level >= 0 && level <= 100) {
      return (percent: level, charging: charging);
    }
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } on TimeoutException {
    return null;
  }
  return null;
}
