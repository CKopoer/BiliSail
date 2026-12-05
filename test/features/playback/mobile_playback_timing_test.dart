import 'package:bili_player/bili_player.dart';
import 'package:bilisail/features/playback/application/mobile_playback_timing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('watch time uses the previous phase and rate independently of timeline jumps', () {
    final timing = MobilePlaybackTiming(Duration.zero);
    void observe(
      int seconds,
      PlaybackPhase phase,
      int position, {
      double rate = 1,
      bool buffering = false,
      bool seeking = false,
    }) => timing.observe(
      PlaybackSnapshot(
        phase: phase,
        generation: 1,
        position: Duration(seconds: position),
        duration: const Duration(minutes: 3),
        rate: rate,
        isBuffering: buffering,
        isSeeking: seeking,
      ),
      Duration(seconds: seconds),
    );
    observe(0, PlaybackPhase.playing, 32, rate: 2);
    observe(5, PlaybackPhase.playing, 42, seeking: true);
    observe(7, PlaybackPhase.playing, 100, buffering: true);
    observe(9, PlaybackPhase.playing, 100);
    observe(12, PlaybackPhase.paused, 103);
    observe(18, PlaybackPhase.playing, 20);
    timing.suspend(const Duration(seconds: 20));
    observe(40, PlaybackPhase.playing, 22);
    observe(41, PlaybackPhase.ended, 23);
    observe(60, PlaybackPhase.ended, 23);
    final result = timing.snapshot(quality: 80, vertical: false);
    expect(result.elapsed.inSeconds, 21);
    expect(result.played.inSeconds, 11);
    expect(result.actualPlayed.inSeconds, 16);
    expect(result.paused.inSeconds, 6);
    expect(result.maxPosition.inSeconds, 103);
    expect(result.session, matches(RegExp('^[a-f0-9]{32}\$')));
    expect(result.startedAtSeconds, isPositive);
    expect(
      timing.snapshot(quality: 64, vertical: true).session,
      result.session,
    );
  });
}
