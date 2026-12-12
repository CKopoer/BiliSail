import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef AndroidCapabilities = ({
  bool leanback,
  bool television,
  bool touchscreen,
  bool lowRam,
  int api,
  List<String> abis,
});

/// An absent profile means that detection failed, not that touch is absent.
final class AndroidDevice extends ValueNotifier<AndroidCapabilities?> {
  AndroidDevice({
    this._channel = const MethodChannel('dev.bilisail.bilisail/device'),
  }) : super(null);

  final MethodChannel _channel;
  int _revision = 0;

  Future<void> initialize() async {
    final request = ++_revision;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'capabilitiesChanged') {
        final profile = _parse(call.arguments);
        if (profile != null) {
          ++_revision;
          _apply(profile);
        }
      }
    });
    try {
      final result = await _channel
          .invokeMethod<Object?>('capabilities')
          .timeout(const Duration(seconds: 1));
      if (request == _revision) _apply(_parse(result));
    } on MissingPluginException {
      // The ordinary Android UI remains usable on unsupported embeddings.
    } on PlatformException {
      // Manual selection stays available even if system services fail.
    } on TimeoutException {
      // The late reply is ignored. Future configuration events remain valid.
    }
  }

  void _apply(AndroidCapabilities? profile) {
    final current = value;
    if (profile == null ||
        (current != null &&
            current.api == profile.api &&
            current.leanback == profile.leanback &&
            current.television == profile.television &&
            current.touchscreen == profile.touchscreen &&
            current.lowRam == profile.lowRam &&
            listEquals(current.abis, profile.abis))) {
      return;
    }
    value = profile;
  }

  static AndroidCapabilities? _parse(Object? result) {
    if (result
        case {
          'leanback': final bool leanback,
          'television': final bool television,
          'touchscreen': final bool touchscreen,
          'lowRam': final bool lowRam,
          'api': final int api,
          'abis': final List<Object?> abis,
        }
        when api > 0 &&
            abis.isNotEmpty &&
            abis.every((e) => e is String && e.isNotEmpty)) {
      return (
        leanback: leanback,
        television: television,
        touchscreen: touchscreen,
        lowRam: lowRam,
        api: api,
        abis: List<String>.unmodifiable(abis),
      );
    }
    return null;
  }

  @override
  void dispose() {
    ++_revision;
    _channel.setMethodCallHandler(null);
    super.dispose();
  }
}
