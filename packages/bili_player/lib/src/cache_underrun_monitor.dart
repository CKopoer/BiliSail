import 'dart:async';

import 'player_contract.dart';
import 'player_diagnostics.dart';

/// Observes an already-playing native reader only while its cache is paused.
final class CacheUnderrunMonitor {
  CacheUnderrunMonitor({
    required this.live,
    required this.sample,
    required this.snapshot,
    required this.onUnderrun,
    required this.now,
  });

  final bool live;
  final Future<NativePlaybackState?> Function() sample;
  final PlaybackSnapshot Function() snapshot;
  final void Function(NativePlaybackState, StarvedTrack?) onUnderrun;
  final Duration Function() now;
  static const _window = Duration(seconds: 45);
  final _episodes = <Duration>[];
  final _stalls = <Duration>[];
  final _waits = <({Duration end, Duration duration})>[];
  Duration? _waitingSince, _lastLow;
  Timer? _timer;
  bool _advanced = false;

  void advanced() => _advanced = true;

  void reset() {
    _timer?.cancel();
    _timer = null;
    _advanced = false;
    _episodes.clear();
    _stalls.clear();
    _waits.clear();
    _waitingSince = _lastLow = null;
  }

  void bufferingChanged(bool buffering) {
    if (!buffering) {
      if (_timer == null) return;
      final end = now();
      final start = _waitingSince;
      final last = _lastLow;
      if (start != null &&
          last != null &&
          end - last <= const Duration(seconds: 3) &&
          end - start >= const Duration(seconds: 2)) {
        _waits.add((end: end, duration: end - start));
      }
      _waitingSince = _lastLow = null;
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (!_advanced || _timer != null) return;
    _advanced = false;
    int? previousAhead;
    Duration? previousTime;
    StarvedTrack? previousTrack;
    final started = now();
    var firstLowAhead = 0;
    var slowIntervals = 0, stalledIntervals = 0, confirmedSamples = 0;
    var counted = false, countedStall = false, sampling = false;
    _timer = Timer.periodic(const Duration(seconds: 2), (timer) async {
      if (sampling) return;
      sampling = true;
      final state = await sample();
      sampling = false;
      if (!identical(timer, _timer)) return;
      final current = snapshot();
      final ahead = state?.cacheDurationMs;
      final time = now();
      final elapsed = previousTime == null ? null : time - previousTime!;
      final before = previousAhead;
      previousTime = time;
      previousAhead = ahead;
      if (state == null ||
          !current.desiredPlaying ||
          current.phase != PlaybackPhase.buffering ||
          current.isSeeking ||
          state.pausedForCache != true ||
          state.cacheReading != true ||
          state.cacheEof != false ||
          ahead == null ||
          ahead < 0 ||
          (elapsed != null && elapsed > const Duration(seconds: 4)) ||
          (!live &&
              (current.duration - current.position).inMilliseconds <=
                  5000 * current.rate)) {
        previousAhead = null;
        previousTrack = null;
        _waitingSince = _lastLow = null;
        slowIntervals = stalledIntervals = confirmedSamples = 0;
        return;
      }
      confirmedSamples++;
      final lowCache = ahead < 5000 && ahead / current.rate < 3000;
      final track = switch ((
        state.audioCacheDurationMs ?? -1,
        state.videoCacheDurationMs ?? -1,
      )) {
        (0, >= 2000) => StarvedTrack.audio,
        (>= 2000, 0) => StarvedTrack.video,
        _ => null,
      };
      final confirmedTrack = track == previousTrack ? track : null;
      previousTrack = track;
      // Count confirmed pauses shorter than two samples, but only act while
      // the current reader is still starved. A real refill breaks the streak.
      final refilling =
          before != null &&
          elapsed != null &&
          ahead - before >= elapsed.inMilliseconds * current.rate * .75;
      // Earlier gaps cannot tell whether this pause is already recovering.
      // Require two consecutive low, flat samples before using their history.
      final stillStalled = _waitingSince != null && lowCache && before == ahead;
      var prolonged = false, frequent = false;
      if (!lowCache || refilling || (before != null && ahead < before)) {
        _waitingSince = _lastLow = null;
      } else {
        if (_waitingSince == null) {
          _waitingSince =
              timer.tick == 1 && time - started <= const Duration(seconds: 3)
              ? started
              : time;
          firstLowAhead = ahead;
        }
        _lastLow = time;
        final waited = time - _waitingSince!;
        prolonged =
            waited >= const Duration(seconds: 14) &&
            ahead - firstLowAhead < waited.inMilliseconds * current.rate * .25;
        _waits.removeWhere((wait) => time - wait.end >= _window);
        frequent =
            stillStalled &&
            _waits.length >= 3 &&
            _waits.fold(waited, (total, wait) => total + wait.duration) >=
                const Duration(seconds: 10);
      }
      if (!live && elapsed != null && before != null) {
        // Media time acquired per wall second accounts for VBR and DASH's
        // limiting track. Keep a flat cache separate from a slow trickle.
        final growth = ahead - before;
        if (growth > 0 &&
            growth < elapsed.inMilliseconds * current.rate * .75) {
          slowIntervals++;
        } else {
          slowIntervals = 0;
        }
        stalledIntervals = lowCache && growth == 0 ? stalledIntervals + 1 : 0;
        _stalls.removeWhere((t) => time - t >= _window);
        if (!countedStall && stalledIntervals > 0) {
          _stalls.add(time);
          countedStall = true;
        }
      }
      _episodes.removeWhere((t) => time - t >= _window);
      if (!counted && (live ? confirmedSamples >= 2 : slowIntervals >= 1)) {
        _episodes.add(time);
        counted = true;
      }
      // Leave isolated gaps and two short outages to mpv. Require four
      // consecutive flat samples on the second stall, two on the third.
      final repeatedStall =
          stalledIntervals >= 3 && _stalls.length >= 2 ||
          stalledIntervals >= 1 && _stalls.length >= 3;
      final recover = live
          ? stillStalled && _episodes.length >= 3
          : lowCache &&
                (repeatedStall ||
                    slowIntervals >= 3 ||
                    slowIntervals >= 2 && _episodes.length >= 2);
      if (recover || prolonged || frequent) {
        reset();
        onUnderrun(state, confirmedTrack);
      }
    });
  }
}
