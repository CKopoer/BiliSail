import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Shares the window-wide screen lock across mobile and Windows video surfaces.
final class VideoScreenWakeLock with WidgetsBindingObserver {
  VideoScreenWakeLock._();

  static final instance = VideoScreenWakeLock._();

  static bool get managedBySurface =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  final _owners = <Object>{};
  bool _syncScheduled = false;
  bool _requested = false;

  void update(Object owner, {required bool playing}) {
    final wasEmpty = _owners.isEmpty;
    if (playing) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    if (wasEmpty == _owners.isEmpty) return;
    if (_owners.isEmpty) {
      WidgetsBinding.instance.removeObserver(this);
    } else {
      WidgetsBinding.instance.addObserver(this);
    }
    _scheduleSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _scheduleSync();

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    // A presentation can replace another surface in the same frame.
    scheduleMicrotask(() {
      _syncScheduled = false;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final visible =
          lifecycle == AppLifecycleState.resumed ||
          lifecycle == AppLifecycleState.inactive;
      final enabled = visible && _owners.isNotEmpty;
      if (_requested == enabled) return;
      _requested = enabled;
      unawaited(_toggle(enabled));
    });
  }

  Future<void> _toggle(bool enabled) async {
    try {
      await WakelockPlus.toggle(enable: enabled);
    } on PlatformException catch (error) {
      debugPrint(
        'Could not update the playback screen wake lock: ${error.code}',
      );
    } on MissingPluginException {
      // An embedder can run without the optional screen lock plugin.
    }
  }
}
