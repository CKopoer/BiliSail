import 'dart:async';
import 'dart:io';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The platform never owns playback. All transport commands target the same
/// session, and a late delegate callback cannot operate on the next source.
final class PictureInPicturePlayback {
  const PictureInPicturePlayback({
    required this.snapshots,
    required this.handle,
    required this.live,
    required this.setPlaying,
    required this.seek,
    required this.restore,
    required this.close,
    required this.isCurrent,
    this.sourceRect,
  });

  final ValueListenable<PlaybackSnapshot> snapshots;
  final int? handle;
  final bool live;
  final Future<void> Function(bool) setPlaying;
  final Future<void> Function(Duration) seek;
  final Future<bool> Function() restore;
  final VoidCallback close;
  final bool Function() isCurrent;
  final Rect? sourceRect;

  Map<String, Object> get state {
    final s = snapshots.value;
    return {
      'position': s.position.inMilliseconds,
      'duration': s.duration.inMilliseconds,
      'playing': s.desiredPlaying,
      'rate': s.phase == PlaybackPhase.playing ? s.rate : 0.0,
      'live': live,
    };
  }
}

final class PictureInPictureService {
  PictureInPictureService({TargetPlatform? platform})
    : _platform =
          platform ??
          (Platform.isIOS
              ? TargetPlatform.iOS
              : Platform.isAndroid
              ? TargetPlatform.android
              : null);

  static final instance = PictureInPictureService();
  final TargetPlatform? _platform;
  static const _channel = MethodChannel('bilisail/picture_in_picture');
  final active = ValueNotifier(false);
  bool? supported;
  int _request = 0;
  PictureInPicturePlayback? _playback;
  bool get apple => _platform == TargetPlatform.iOS;

  Future<bool> isSupported() async {
    if (!apple && _platform != TargetPlatform.android) return false;
    _channel.setMethodCallHandler(_handle);
    try {
      return supported =
          await _channel
              .invokeMethod<bool>('isSupported')
              .timeout(const Duration(seconds: 2)) ??
          false;
    } on MissingPluginException {
      return supported = false;
    } on Object {
      // A transient failure is not a device capability decision.
      return supported ?? true;
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    final p = _playback;
    final args = call.arguments;
    if (p == null ||
        args is! Map ||
        args['request'] != _request ||
        !p.isCurrent()) {
      return false;
    }
    switch (call.method) {
      case 'setPlaying':
        await p.setPlaying(args['playing'] as bool);
      case 'skip':
        if (p.live) return false;
        final s = p.snapshots.value;
        final target = s.position.inMilliseconds + (args['delta'] as int);
        if (s.duration <= Duration.zero) return false;
        await p.seek(
          Duration(milliseconds: target.clamp(0, s.duration.inMilliseconds)),
        );
      case 'restore':
        _clear();
        return p.restore();
      case 'closed':
        _clear();
        p.close();
      default:
        return false;
    }
    return true;
  }

  void _sync() {
    final p = _playback;
    if (p == null || !p.isCurrent()) return;
    unawaited(
      _channel
          .invokeMethod<void>('update', {'request': _request, ...p.state})
          .catchError((Object _) {}),
    );
  }

  Future<bool> enter(
    double aspectRatio, {
    required PictureInPicturePlayback playback,
  }) async {
    if (active.value ||
        !playback.isCurrent() ||
        (apple && playback.handle == null)) {
      return false;
    }
    final request = ++_request;
    _playback = playback;
    if (apple) playback.snapshots.addListener(_sync);
    // Android can deliver onPause before the enter result.
    active.value = true;
    var entered = false;
    try {
      final rect = playback.sourceRect;
      entered =
          await _channel
              .invokeMethod<bool>('enter', {
                'request': request,
                'aspectRatio': aspectRatio.isFinite
                    ? aspectRatio.clamp(1 / 2.39, 2.39)
                    : 16 / 9,
                if (apple) ...{
                  'handle': playback.handle,
                  ...playback.state,
                  if (rect != null)
                    'rect': [rect.left, rect.top, rect.width, rect.height],
                },
              })
              .timeout(const Duration(seconds: 6)) ??
          false;
      return entered && _request == request;
    } finally {
      if (!entered && _request == request) stop();
    }
  }

  void _clear() {
    if (apple) _playback?.snapshots.removeListener(_sync);
    _playback = null;
    _request++;
    active.value = false;
  }

  void stop() {
    if (!active.value) return;
    final request = _request;
    _clear();
    unawaited(
      _channel
          .invokeMethod<void>('stop', {'request': request})
          .catchError((Object _) {}),
    );
  }
}
