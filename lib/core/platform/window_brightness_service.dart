import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Owns a temporary Android window or iOS screen brightness adjustment.
class WindowBrightnessService {
  static const _channel = MethodChannel('bilisail/window_brightness');
  static int _nextOwner = DateTime.now().microsecondsSinceEpoch;
  int? _owner;
  Future<void> _writes = Future<void>.value();

  bool get isNative => switch (defaultTargetPlatform) {
    TargetPlatform.android || TargetPlatform.iOS => true,
    _ => false,
  };

  // Opening Control Center makes iOS inactive while the player is still visible.
  bool get resetOnInactive => defaultTargetPlatform != TargetPlatform.iOS;

  Future<double> read() async {
    final value = await _channel
        .invokeMethod<double>('get')
        .timeout(const Duration(seconds: 2));
    if (value == null || !value.isFinite || value < 0 || value > 1) {
      throw const FormatException('Invalid window brightness');
    }
    return value;
  }

  Future<void> set(double value) =>
      _write('set', _owner ??= ++_nextOwner, value: value);

  Future<void> reset() async {
    final owner = _owner;
    if (owner == null) return;
    _owner = null;
    await _write('reset', owner);
  }

  Future<void> _write(String method, int owner, {double? value}) {
    final result = _writes.then(
      (_) => _channel
          .invokeMethod<void>(method, {'owner': owner, 'value': ?value})
          .timeout(const Duration(seconds: 2)),
    );
    _writes = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}
