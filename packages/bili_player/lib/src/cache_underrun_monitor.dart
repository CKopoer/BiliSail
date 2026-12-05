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
  final void Function(NativePlaybackState) onUnderrun;
  final Duration Function() now;
  final _episodes = <Duration>[];
  Timer? _timer;
  bool _advanced = false;

  void advanced() => _advanced = true;

  void reset() {
    _timer?.cancel();
    _timer = null;
    _advanced = false;
    _episodes.clear();
  }

  void bufferingChanged(bool buffering) {
    if (!buffering) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (!_advanced || _timer != null) return;
    _advanced = false;
    int? previousAhead;
    Duration? previousTime;
    var slowIntervals = 0, confirmedSamples = 0;
    var counted = false, sampling = false;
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
          (!live &&
              (current.duration - current.position).inMilliseconds <=
                  5000 * current.rate)) {
        previousAhead = null;
        slowIntervals = confirmedSamples = 0;
        return;
      }
      if (elapsed != null && elapsed > const Duration(seconds: 4)) {
        slowIntervals = confirmedSamples = 0;
        return;
      }
      confirmedSamples++;
      if (!live && elapsed != null && before != null) {
        // Media time acquired per wall second accounts for VBR and DASH's
        // limiting track. A motionless cache is left to native reconnect.
        final growth = ahead - before;
        if (growth > 0 &&
            growth < elapsed.inMilliseconds * current.rate * .75) {
          slowIntervals++;
        } else {
          slowIntervals = 0;
        }
      }
      _episodes.removeWhere((t) => time - t >= const Duration(seconds: 45));
      if (!counted && (live ? confirmedSamples >= 2 : slowIntervals >= 1)) {
        _episodes.add(time);
        counted = true;
      }
      final recover = live
          ? confirmedSamples >= 2 && _episodes.length >= 3
          : ahead < 5000 &&
                ahead / current.rate < 3000 &&
                (slowIntervals >= 3 ||
                    slowIntervals >= 2 && _episodes.length >= 2);
      if (recover) {
        reset();
        onUnderrun(state);
      }
    });
  }
}
