import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum PlaybackAudioEvent {
  interrupt,
  resume,
  endWithoutResume,
  stop,
  duck,
  unduck,
}

enum PlaybackAudioAccess { granted, interrupted, denied, unavailable, stale }

typedef PlaybackAudioListener = void Function(PlaybackAudioEvent);

/// All audible tabs in a mobile process share one OS audio session.
class PlaybackAudioFocus {
  PlaybackAudioFocus({
    required this.events,
    required this.setActive,
    this.abandonBeforeReclaim = false,
    this.configureSession,
    this.androidMonitor,
  });

  final Stream<PlaybackAudioEvent> events;
  final Future<bool> Function(bool) setActive;
  final bool abandonBeforeReclaim;
  final Future<void> Function(bool)? configureSession;
  final MethodChannel? androidMonitor;
  final _owners = <PlaybackAudioListener>{};
  StreamSubscription<PlaybackAudioEvent>? _subscription;
  Future<void> _commands = Future.value();
  bool _active = false;
  bool _needsDeactivation = false;
  bool _interrupted = false;
  bool _ducked = false;
  bool _inCall = false;
  bool _watching = false;
  bool _mix = false;
  bool _configured = false;
  int _lossRevision = 0;

  // Android mixing relinquishes focus. iOS must still activate AVAudioSession.
  bool get _skipFocus => abandonBeforeReclaim && _mix;

  static Future<PlaybackAudioFocus?> mobile() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    return PlaybackAudioFocus.fromSession(
      await AudioSession.instance,
      android: Platform.isAndroid,
      androidMonitor: Platform.isAndroid
          ? const MethodChannel('bilisail/playback_audio')
          : null,
    );
  }

  factory PlaybackAudioFocus.fromSession(
    AudioSession session, {
    required bool android,
    MethodChannel? androidMonitor,
  }) {
    return PlaybackAudioFocus(
      abandonBeforeReclaim: android,
      androidMonitor: androidMonitor,
      configureSession: android
          ? null
          : (mix) => session.configure(
              AudioSessionConfiguration(
                avAudioSessionCategory: AVAudioSessionCategory.playback,
                avAudioSessionMode: AVAudioSessionMode.moviePlayback,
                avAudioSessionCategoryOptions: mix
                    ? AVAudioSessionCategoryOptions.mixWithOthers
                    : AVAudioSessionCategoryOptions.none,
              ),
            ),
      setActive: (active) => session.setActive(
        active,
        fallbackConfiguration: android
            ? const AudioSessionConfiguration.music()
            : const AudioSessionConfiguration(
                avAudioSessionCategory: AVAudioSessionCategory.playback,
                avAudioSessionMode: AVAudioSessionMode.moviePlayback,
              ),
      ),
      events: Stream.multi((controller) {
        final interruptions = session.interruptionEventStream.listen((event) {
          controller.add(switch ((event.begin, event.type)) {
            (true, AudioInterruptionType.duck) => PlaybackAudioEvent.duck,
            (false, AudioInterruptionType.duck) => PlaybackAudioEvent.unduck,
            (false, AudioInterruptionType.pause) => PlaybackAudioEvent.resume,
            (false, AudioInterruptionType.unknown) =>
              PlaybackAudioEvent.endWithoutResume,
            (true, AudioInterruptionType.unknown) when android =>
              PlaybackAudioEvent.stop,
            _ => PlaybackAudioEvent.interrupt,
          });
        });
        final noisy = session.becomingNoisyEventStream.listen(
          (_) => controller.add(PlaybackAudioEvent.stop),
        );
        controller.onCancel = () async {
          await Future.wait([interruptions.cancel(), noisy.cancel()]);
        };
      }, isBroadcast: true),
    );
  }

  void _onEvent(PlaybackAudioEvent event) {
    if (event == PlaybackAudioEvent.interrupt ||
        event == PlaybackAudioEvent.stop) {
      _active = false;
      _interrupted = true;
      _ducked = false;
      ++_lossRevision;
    } else if (event == PlaybackAudioEvent.resume ||
        event == PlaybackAudioEvent.endWithoutResume) {
      if (_skipFocus && _inCall && event == PlaybackAudioEvent.resume) return;
      _interrupted = false;
    } else {
      _ducked = event == PlaybackAudioEvent.duck;
    }
    for (final listener in _owners.toList()) {
      listener(event);
    }
  }

  Future<PlaybackAudioAccess> _activate(bool active) async {
    // The plugin can cache even a denied Android request. Drop it once,
    // without deactivating on behalf of an owner that never requested focus.
    if (!active && !_needsDeactivation) return PlaybackAudioAccess.granted;
    _needsDeactivation = active;
    try {
      final ok = await setActive(active).timeout(const Duration(seconds: 3));
      return ok ? PlaybackAudioAccess.granted : PlaybackAudioAccess.denied;
    } on PlatformException catch (error) {
      // AVAudioSession reports CannotInterruptOthers (!int) and
      // InsufficientPriority (!pri) as NSError codes, not a false return.
      if (active &&
          !abandonBeforeReclaim &&
          const {'560557684', '561017449'}.contains(error.code)) {
        return PlaybackAudioAccess.denied;
      }
      return PlaybackAudioAccess.unavailable;
    } on Exception {
      debugPrint('Unable to change mobile playback audio focus.');
      return PlaybackAudioAccess.unavailable;
    }
  }

  /// Configure before opening even a paused iOS source. mpv may initialize
  /// its output before the first play command.
  Future<void> configure(bool mix) =>
      _commands = _commands.then((_) => _configure(mix));

  Future<void> _configure(bool mix) async {
    if (_configured && _mix == mix) return;
    _mix = mix;
    _configured = false;
    if (!_skipFocus && _watching) await _stopWatching();
    if (_skipFocus) {
      _active = false;
      _interrupted = false;
      if (_ducked) _onEvent(PlaybackAudioEvent.unduck);
      await _activate(false);
    }
    if (configureSession != null) _active = false;
    try {
      await configureSession?.call(mix).timeout(const Duration(seconds: 3));
      _configured = true;
    } on Exception {
      debugPrint('Unable to configure the mobile audio session.');
    }
  }

  // audio_session unregisters ACTION_AUDIO_BECOMING_NOISY when abandoning
  // focus. Keep a separate engine-scoped subscription while mixing.
  Future<void> _watchAndroid(MethodChannel channel) async {
    channel.setMethodCallHandler((call) async {
      if (!_watching) return;
      if (call.method == 'noisy') {
        _onEvent(PlaybackAudioEvent.stop);
      } else if (call.method == 'call') {
        final active = call.arguments == true;
        if (_inCall == active) return;
        _inCall = active;
        if (_skipFocus) {
          _onEvent(
            active ? PlaybackAudioEvent.interrupt : PlaybackAudioEvent.resume,
          );
        }
      }
    });
    _watching = true;
    _inCall =
        await channel
            .invokeMethod<bool>('watch')
            .timeout(const Duration(seconds: 3)) ??
        false;
  }

  Future<bool> request(PlaybackAudioListener owner) async =>
      await acquire(owner) == PlaybackAudioAccess.granted;

  Future<PlaybackAudioAccess> acquire(PlaybackAudioListener owner) {
    if (_owners.add(owner) && _ducked) owner(PlaybackAudioEvent.duck);
    _subscription ??= events.listen((event) {
      // A late focus loss from the abandoned Android request must not
      // interrupt mixing. Route changes arrive on the independent channel.
      if (!_skipFocus) _onEvent(event);
    });
    final revision = _lossRevision;
    bool stale() => !_owners.contains(owner) || revision != _lossRevision;
    final operation = _commands.then((_) async {
      if (stale()) return PlaybackAudioAccess.stale;
      if (!_configured) {
        await _configure(_mix);
        if (stale()) return PlaybackAudioAccess.stale;
        if (!_configured) return PlaybackAudioAccess.unavailable;
      }
      if (_skipFocus && !_watching && androidMonitor != null) {
        try {
          await _watchAndroid(androidMonitor!);
        } on Exception {
          await _stopWatching();
          return PlaybackAudioAccess.unavailable;
        }
      }
      if (stale()) return PlaybackAudioAccess.stale;
      if (_skipFocus && _inCall) return PlaybackAudioAccess.interrupted;
      if (!_skipFocus && androidMonitor != null) {
        try {
          if (await androidMonitor!
                  .invokeMethod<bool>('inCall')
                  .timeout(const Duration(seconds: 1)) ==
              true) {
            return PlaybackAudioAccess.interrupted;
          }
        } on Exception {
          // The ordinary system focus request is still authoritative.
        }
        if (stale()) return PlaybackAudioAccess.stale;
      }
      if (_skipFocus || _active) return PlaybackAudioAccess.granted;
      // Android caches a transiently lost request. Only reclaim it after
      // ruling out an active call, for which the picture can proceed muted.
      if (_interrupted && abandonBeforeReclaim) await _activate(false);
      if (stale()) return PlaybackAudioAccess.stale;
      _interrupted = false;
      final result = await _activate(true);
      if (result != PlaybackAudioAccess.granted && abandonBeforeReclaim) {
        await _activate(false);
      }
      if (revision != _lossRevision) return PlaybackAudioAccess.stale;
      _active = result == PlaybackAudioAccess.granted;
      return stale() ? PlaybackAudioAccess.stale : result;
    });
    _commands = operation.then((_) {});
    return operation;
  }

  Future<void> _stopWatching() async {
    _watching = _inCall = false;
    androidMonitor?.setMethodCallHandler(null);
    if (androidMonitor case final channel?) {
      try {
        await channel
            .invokeMethod<void>('stop')
            .timeout(const Duration(seconds: 3));
      } on Exception {
        debugPrint('Unable to stop the playback audio monitor.');
      }
    }
  }

  Future<void> release(PlaybackAudioListener owner) {
    if (!_owners.remove(owner) || _owners.isNotEmpty) return _commands;
    return _commands = _commands.then((_) async {
      if (_owners.isNotEmpty) return;
      final subscription = _subscription;
      _subscription = null;
      _active = _interrupted = _ducked = _inCall = false;
      if (_watching) await _stopWatching();
      await subscription?.cancel();
      if (!_skipFocus) await _activate(false);
    });
  }
}
