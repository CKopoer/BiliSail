import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/cache_underrun_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'two low-speed pauses use the shorter window only after actual playback',
    (tester) async {
      final start = tester.binding.clock.now();
      var ahead = 0, recoveries = 0;
      final monitor = CacheUnderrunMonitor(
        live: false,
        now: () => tester.binding.clock.now().difference(start),
        snapshot: () => const PlaybackSnapshot(
          phase: PlaybackPhase.buffering,
          desiredPlaying: true,
          generation: 1,
          duration: Duration(minutes: 2),
        ),
        sample: () async => NativePlaybackState(
          pausedForCache: true,
          cacheReading: true,
          cacheEof: false,
          cacheDurationMs: ahead += 400,
        ),
        onUnderrun: (_) => recoveries++,
      );
      for (final expected in [0, 1]) {
        monitor.advanced();
        monitor.bufferingChanged(true);
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(seconds: 2));
        }
        expect(recoveries, expected);
        monitor.bufferingChanged(false);
      }
      monitor.reset();
    },
  );
  for (final scenario in [
    'slow',
    'no progress',
    'fast refill',
    'near EOF',
    'native idle',
    'cache EOF',
    'no pause',
    'unknown',
    'startup',
    'reset',
    'refilled',
  ]) {
    testWidgets('VOD cache recovery: $scenario', (tester) async {
      final start = tester.binding.clock.now();
      var calls = 0, underruns = 0;
      final monitor = CacheUnderrunMonitor(
        live: false,
        now: () => tester.binding.clock.now().difference(start),
        snapshot: () => PlaybackSnapshot(
          phase: PlaybackPhase.buffering,
          generation: 1,
          desiredPlaying: true,
          rate: 2,
          position: const Duration(seconds: 50),
          duration: Duration(seconds: scenario == 'near EOF' ? 55 : 90),
        ),
        sample: () async {
          calls++;
          return NativePlaybackState(
            pausedForCache: scenario != 'no pause',
            cacheReading: scenario != 'native idle',
            cacheEof: scenario == 'cache EOF',
            cacheDurationMs: switch (scenario) {
              'unknown' => null,
              'no progress' => 0,
              'fast refill' => calls * 3200,
              _ => calls * 450,
            },
          );
        },
        onUnderrun: (_) => underruns++,
      );
      if (scenario != 'startup') monitor.advanced();
      monitor.bufferingChanged(true);
      for (var i = 0; i < 6; i++) {
        if (i == 2 && scenario == 'reset') monitor.reset();
        if (i == 2 && scenario == 'refilled') monitor.bufferingChanged(false);
        await tester.pump(const Duration(seconds: 2));
      }
      expect(underruns, scenario == 'slow' ? 1 : 0);
      if (scenario == 'startup') expect(calls, 0);
      monitor.reset();
    });
  }

  testWidgets('late cache sample from a superseded pause is ignored', (
    tester,
  ) async {
    final state = Completer<NativePlaybackState?>();
    var calls = 0;
    final monitor = CacheUnderrunMonitor(
      live: false,
      now: () => Duration.zero,
      snapshot: () => throw StateError('stale sample reached the player'),
      sample: () {
        calls++;
        return state.future;
      },
      onUnderrun: (_) => fail('stale'),
    );
    monitor.advanced();
    monitor.bufferingChanged(true);
    await tester.pump(const Duration(seconds: 2));
    monitor.reset();
    state.complete(const NativePlaybackState());
    await tester.pump();
    expect(calls, 1);
  });

  for (final gap in [2, 46]) {
    testWidgets(
      'live requires three recent pauses separated by playback: gap $gap',
      (tester) async {
        final start = tester.binding.clock.now();
        var underruns = 0;
        final monitor = CacheUnderrunMonitor(
          live: true,
          now: () => tester.binding.clock.now().difference(start),
          snapshot: () => const PlaybackSnapshot(
            phase: PlaybackPhase.buffering,
            generation: 1,
            desiredPlaying: true,
          ),
          sample: () async => const NativePlaybackState(
            pausedForCache: true,
            cacheReading: true,
            cacheEof: false,
            cacheDurationMs: 0,
          ),
          onUnderrun: (_) => underruns++,
        );
        for (var i = 0; i < 3; i++) {
          monitor.advanced();
          monitor.bufferingChanged(true);
          await tester.pump(const Duration(seconds: 2));
          await tester.pump(const Duration(seconds: 2));
          monitor.bufferingChanged(false);
          await tester.pump(Duration(seconds: gap));
        }
        expect(underruns, gap == 2 ? 1 : 0);
        monitor.reset();
      },
    );
  }
}
