import 'dart:math';

import 'package:bili_player/bili_player.dart';

import '../domain/playback_history_repository.dart';

/// One recommendation playback visit. Seek distance and buffering never count
/// as watch time. The rate applies to the interval preceding the next sample.
final class MobilePlaybackTiming {
  MobilePlaybackTiming(Duration now)
    : _last = now,
      startedAtSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static final _random = Random.secure();
  final session = List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  final int startedAtSeconds;
  Duration _last;
  Duration _elapsed = Duration.zero,
      _played = Duration.zero,
      _actualPlayed = Duration.zero,
      _paused = Duration.zero,
      _maxPosition = Duration.zero;
  double _rate = 0;
  bool _isPaused = false;
  bool _active = false;

  void _advance(Duration now) {
    final interval = now - _last;
    _last = now;
    if (!_active || interval <= Duration.zero) return;
    _elapsed += interval;
    if (_rate > 0) {
      _played += interval;
      _actualPlayed += interval * _rate;
    } else if (_isPaused) {
      _paused += interval;
    }
  }

  void observe(PlaybackSnapshot value, Duration now) {
    _advance(now);
    _active =
        value.phase != PlaybackPhase.ended &&
        value.phase != PlaybackPhase.failed &&
        value.phase != PlaybackPhase.disposed &&
        value.phase != PlaybackPhase.idle;
    _isPaused = value.phase == PlaybackPhase.paused;
    _rate =
        value.phase == PlaybackPhase.playing &&
            !value.isBuffering &&
            !value.isSeeking &&
            value.rate.isFinite
        ? value.rate
        : 0;
    if (!value.isSeeking && value.position > _maxPosition) {
      _maxPosition = value.position;
    }
  }

  void suspend(Duration now) {
    _advance(now);
    _active = false;
  }

  MobilePlaybackObservation snapshot({
    required int quality,
    required bool vertical,
  }) => (
    session: session,
    startedAtSeconds: startedAtSeconds,
    elapsed: _elapsed,
    played: _played,
    actualPlayed: _actualPlayed,
    paused: _paused,
    maxPosition: _maxPosition,
    quality: quality,
    vertical: vertical,
  );
}
