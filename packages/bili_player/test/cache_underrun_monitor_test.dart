import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/cache_underrun_monitor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final live in [false, true]) {
    for (final scenario in [
      'flat',
      'bursts',
      'frequent',
      'partial refill',
      'refilling',
      'recovered',
      'idle',
      'expired',
    ]) {
      testWidgets('native cache evidence: live=$live $scenario', (
        tester,
      ) async {
        final start = tester.binding.clock.now();
        var ahead = 0, calls = 0, switches = 0;
        final monitor = CacheUnderrunMonitor(
          live: live,
          now: () => tester.binding.clock.now().difference(start),
          snapshot: () => const PlaybackSnapshot(
            generation: 1,
            phase: PlaybackPhase.buffering,
            desiredPlaying: true,
            duration: Duration(minutes: 3),
          ),
          sample: () async {
            calls++;
            if (scenario == 'bursts' && calls.isOdd) ahead += 150;
            if (scenario == 'recovered' && calls >= 7) ahead += 2500;
            return NativePlaybackState(
              pausedForCache: true,
              cacheReading: scenario != 'idle',
              cacheEof: false,
              cacheDurationMs: ahead,
            );
          },
          onUnderrun: (_, _) => switches++,
        );
        addTearDown(monitor.reset);
        if ([
          'frequent',
          'partial refill',
          'refilling',
          'expired',
        ].contains(scenario)) {
          for (var i = 0; i < 3; i++) {
            monitor.advanced();
            monitor.bufferingChanged(true);
            await tester.pump(const Duration(seconds: 3));
            monitor.bufferingChanged(false);
            expect(switches, 0);
            await tester.pump(
              Duration(seconds: scenario == 'expired' ? 15 : 1),
            );
          }
          monitor.advanced();
          monitor.bufferingChanged(true);
          if (scenario == 'partial refill') ahead = 2750;
          await tester.pump(const Duration(seconds: 2));
          expect(switches, 0, reason: 'one sample cannot establish a stall');
          if (scenario == 'partial refill') {
            monitor.bufferingChanged(false);
          }
          if (scenario == 'refilling') ahead = 1200;
          await tester.pump(const Duration(seconds: 2));
          expect(switches, scenario == 'frequent' ? 1 : 0);
        } else {
          monitor.advanced();
          monitor.bufferingChanged(true);
          for (var tick = 0; tick < 8; tick++) {
            await tester.pump(const Duration(seconds: 2));
            if (tick < 6) expect(switches, 0);
          }
          expect(switches, ['flat', 'bursts'].contains(scenario) ? 1 : 0);
        }
      });
    }
  }
  group('repeated VOD stalls', () {
    late CacheUnderrunMonitor monitor;
    late Duration elapsed;
    late int recoveries;
    StarvedTrack? starved;
    NativePlaybackState? state;
    const empty = NativePlaybackState(
      pausedForCache: true,
      cacheReading: true,
      cacheEof: false,
      cacheDurationMs: 0,
    );

    setUp(() {
      elapsed = Duration.zero;
      recoveries = 0;
      state = empty;
      monitor = CacheUnderrunMonitor(
        live: false,
        now: () => elapsed,
        snapshot: () => const PlaybackSnapshot(
          phase: PlaybackPhase.buffering,
          desiredPlaying: true,
          generation: 1,
          duration: Duration(minutes: 17),
          rate: 2,
        ),
        sample: () async => state,
        onUnderrun: (_, track) {
          recoveries++;
          starved = track;
        },
      );
    });

    Future<void> ticks(WidgetTester tester, int count) async {
      for (var i = 0; i < count; i++) {
        elapsed += const Duration(seconds: 2);
        await tester.pump(const Duration(seconds: 2));
      }
    }

    void stall({bool advanced = true}) {
      if (advanced) monitor.advanced();
      monitor.bufferingChanged(true);
    }

    for (final stable in [true, false]) {
      testWidgets(
        'two native samples required for audio attribution: $stable',
        (tester) async {
          stall();
          await ticks(tester, stable ? 5 : 6);
          state = const NativePlaybackState(
            pausedForCache: true,
            cacheReading: true,
            cacheEof: false,
            cacheDurationMs: 0,
            audioCacheDurationMs: 0,
            videoCacheDurationMs: 3200,
          );
          await ticks(tester, stable ? 2 : 1);
          expect(recoveries, 1);
          expect(starved, stable ? StarvedTrack.audio : null);
        },
      );
    }
    testWidgets('a second long empty pause recovers once after playback', (
      tester,
    ) async {
      stall();
      await ticks(tester, 5);
      expect(recoveries, 0);
      monitor.bufferingChanged(false);
      elapsed += const Duration(seconds: 17);
      stall();
      await ticks(tester, 3);
      expect(recoveries, 0);
      await ticks(tester, 1);
      expect(recoveries, 1);
      await ticks(tester, 4);
      expect(recoveries, 1);
    });

    testWidgets('two temporary gaps stay native, a third can switch', (
      tester,
    ) async {
      for (var i = 0; i < 2; i++) {
        stall();
        await ticks(tester, 3);
        await tester.pump(const Duration(seconds: 1));
        monitor.bufferingChanged(false);
        elapsed += const Duration(seconds: 6);
        expect(recoveries, 0);
      }
      stall();
      await ticks(tester, 1);
      expect(recoveries, 0);
      await ticks(tester, 1);
      expect(recoveries, 1);
    });

    for (final scenario in ['expired', 'reset', 'no playback', 'brief']) {
      testWidgets('ignores stale or unconfirmed stalls ($scenario)', (
        tester,
      ) async {
        stall();
        await ticks(tester, scenario == 'brief' ? 1 : 2);
        monitor.bufferingChanged(false);
        if (scenario == 'expired') elapsed += const Duration(seconds: 45);
        if (scenario == 'reset') monitor.reset();
        stall(advanced: scenario != 'no playback');
        await ticks(tester, 5);
        expect(recoveries, 0);
        monitor.reset();
      });
    }

    testWidgets('missing data and a refill break consecutive stalls', (
      tester,
    ) async {
      stall();
      await ticks(tester, 2);
      monitor.bufferingChanged(false);
      stall();
      await ticks(tester, 3);
      state = null;
      await ticks(tester, 1);
      state = empty;
      await ticks(tester, 3);
      state = const NativePlaybackState(
        pausedForCache: true,
        cacheReading: true,
        cacheEof: false,
        cacheDurationMs: 5200,
      );
      await ticks(tester, 5);
      expect(recoveries, 0);
      monitor.reset();
    });
  });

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
        onUnderrun: (_, _) => recoveries++,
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
        onUnderrun: (_, _) => underruns++,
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
      onUnderrun: (_, _) => fail('stale'),
    );
    monitor.advanced();
    monitor.bufferingChanged(true);
    await tester.pump(const Duration(seconds: 2));
    monitor.reset();
    state.complete(const NativePlaybackState());
    await tester.pump();
    expect(calls, 1);
  });

  for (final (gap, refilling) in [(2, false), (46, false), (2, true)]) {
    testWidgets(
      'live requires three recent pauses and a current stall: gap $gap, refilling=$refilling',
      (tester) async {
        final start = tester.binding.clock.now();
        var underruns = 0, ahead = 0;
        final monitor = CacheUnderrunMonitor(
          live: true,
          now: () => tester.binding.clock.now().difference(start),
          snapshot: () => const PlaybackSnapshot(
            phase: PlaybackPhase.buffering,
            generation: 1,
            desiredPlaying: true,
          ),
          sample: () async => NativePlaybackState(
            pausedForCache: true,
            cacheReading: true,
            cacheEof: false,
            cacheDurationMs: ahead,
          ),
          onUnderrun: (_, _) => underruns++,
        );
        for (var i = 0; i < 3; i++) {
          monitor.advanced();
          monitor.bufferingChanged(true);
          await tester.pump(const Duration(seconds: 2));
          if (refilling && i == 2) ahead = 1800;
          await tester.pump(const Duration(seconds: 2));
          monitor.bufferingChanged(false);
          await tester.pump(Duration(seconds: gap));
        }
        expect(underruns, gap == 2 && !refilling ? 1 : 0);
        monitor.reset();
      },
    );
  }
}
