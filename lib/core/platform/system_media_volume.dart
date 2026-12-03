import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class SystemMediaVolume {
  const SystemMediaVolume();

  static const _channel = MethodChannel('bilisail/system_media_volume');
  static const _timeout = Duration(seconds: 2);

  static bool get isSupported => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  Future<double> read() async {
    final value = await _channel.invokeMethod<double>('get').timeout(_timeout);
    if (value == null || !value.isFinite || value < 0 || value > 1) {
      throw const FormatException('Invalid system media volume');
    }
    return value;
  }

  Future<void> set(double value) async {
    await _channel.invokeMethod<void>('set', value).timeout(_timeout);
  }
}
