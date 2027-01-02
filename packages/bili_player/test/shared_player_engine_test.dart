import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/playback_backend.dart';
import 'package:bili_player/src/shared_player_engine.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final class _Output implements FlutterVideoOutput, VideoFrameReadiness {
  final ready = ValueNotifier(true);
  @override
  ValueListenable<bool> get frameReady => ready;
  @override
  void attach(Object owner) {}
  @override
  void detach(Object owner) {}
  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {}
  @override
  Widget buildVideoSurface() => const ColoredBox(color: Color(0xFF123456));
}

class _Backend extends Fake implements PlaybackBackend {
  final signals = StreamController<BackendEvent>.broadcast(sync: true);
  final writes = <String>[];
  final seeks = <(Duration, Completer<Duration>)>[];
  Completer<void>? video, audio, presentation, preparing, releasing, pausing;
  Completer<void>? retiring;
  bool holdSeeks = false,
      playing = false,
      released = false,
      failRelease = false;
  double volume = 0, gain = 0;
  int disposals = 0;
  int audioConfirmations = 0, presentationConfirmations = 0;
  bool failInterrupt = false;
  bool failRetirement = false;
  bool endOnPlay = false;
  bool pauseConfirmed = true;
  PreparedTracks tracks = const PreparedTracks(
    hasVideo: true,
    hasAudio: true,
    externalAudioSelected: true,
    duration: Duration(seconds: 20),
    dimensions: VideoDimensions(320, 180),
  );
  @override
  Duration? buffered;
  @override
  bool? pausedForCache;
  ValidatedSource? preparedPlan;
  @override
  VideoOutput get videoOutput => _output;
  final _output = _Output();
  @override
  Stream<BackendEvent> get events => signals.stream;
  @override
  Duration get seekTimeout => const Duration(seconds: 1);
  @override
  Future<PreparedTracks> prepare(
    ValidatedSource plan,
    PlaybackOperation operation, {
    Future<void> Function()? onLiveLoaded,
  }) async {
    writes.add('prepare');
    preparedPlan = plan;
    volume = plan.options.volume;
    if (onLiveLoaded != null) await onLiveLoaded();
    await preparing?.future;
    return tracks;
  }

  @override
  Future<VideoDimensions?> confirmVideo(PlaybackOperation operation) async {
    await video?.future;
    return tracks.dimensions;
  }

  @override
  Future<void> confirmAudio(PlaybackOperation operation) async {
    audioConfirmations++;
    await audio?.future;
  }

  @override
  Future<void> confirmPresentation(PlaybackOperation operation) async {
    presentationConfirmations++;
    await presentation?.future;
  }

  @override
  Future<void> play() async {
    playing = true;
    writes.add('play');
    if (endOnPlay) {
      signals.add(
        BackendEvent(BackendEventKind.ended, position: tracks.duration),
      );
    }
  }

  @override
  Future<bool> pauseAndWait() async {
    if (pauseConfirmed) playing = false;
    writes.add('pause');
    await pausing?.future;
    return pauseConfirmed;
  }

  @override
  Future<void> setVolume(double volume) async {
    this.volume = volume;
    writes.add('volume:$volume');
  }

  @override
  Future<void> setRate(double rate) async {
    writes.add('rate:$rate');
  }

  @override
  Future<void> setGainDb(double gainDb) async {
    gain = gainDb;
    writes.add('gain:$gainDb');
  }

  @override
  Future<Duration> seekTo(Duration target, PlaybackOperation operation) async {
    await pauseAndWait();
    final done = Completer<Duration>();
    seeks.add((target, done));
    final position = holdSeeks ? await done.future : target;
    await audio?.future;
    return position;
  }

  @override
  Future<void> cancelSeek() {
    writes.add('cancelSeek');
    if (failRetirement) throw StateError('native cancellation rejected');
    return retiring?.future ?? Future.value();
  }

  @override
  void interrupt() {
    playing = false;
    writes.add('interrupt');
    if (failInterrupt) throw StateError('native stop rejected');
  }

  @override
  Future<PlayerPlaybackInformation?> inspectPlaybackInformation(
    int generation,
  ) async => null;
  @override
  Future<void> dispose() async {
    disposals++;
    await releasing?.future;
    if (failRelease) throw StateError('uncertain native release');
    released = true;
    await signals.close();
  }
}

final class _CacheBackend extends _ReusableBackend
    implements NativeCacheReader {
  int samples = 0;
  NativePlaybackState? cache;
  Completer<NativePlaybackState?>? pendingSample;
  void Function(int)? onSample;

  @override
  Future<NativePlaybackState?> sampleCache() async {
    samples++;
    onSample?.call(samples);
    if (pendingSample case final pending?) return pending.future;
    return cache;
  }
}

final class _ReusableBackend extends _Backend
    implements ReusablePlaybackBackend {
  int resets = 0;
  bool compatible = true;
  bool failReset = false;
  Completer<void>? resetGate;
  @override
  bool canReuse(ValidatedSource plan) => compatible;
  @override
  Future<void> resetForNextSource(PlaybackOperation operation) async {
    resets++;
    playing = false;
    await resetGate?.future;
    if (failReset) throw StateError('unconfirmed stop');
  }
}

Future<void> tick() => Future<void>.delayed(Duration.zero);

MediaTrack track(String name) => MediaTrack(
  uri: Uri.parse('https://example.com/$name'),
  requestPolicy: MediaRequestPolicy(),
);

void main() {
  final pair = DashPairSource(video: track('v'), audio: track('a'));
  TestWidgetsFlutterBinding.ensureInitialized();
  const rejected = BackendEvent(
    BackendEventKind.networkError,
    failureKind: PlayerFailureKind.networkRejected,
  );
  const buffering = BackendEvent(BackendEventKind.buffering, value: true);
  const resumed = BackendEvent(BackendEventKind.buffering, value: false);
  const audioWarning = BackendEvent(BackendEventKind.audioReadWarning);
  NativePlaybackState videoOnly(int position, {int? audio, int? ahead = 0}) =>
      NativePlaybackState(
        coreIdle: false,
        pausedForCache: false,
        cacheReading: false,
        audioCacheDurationMs: ahead,
        videoCacheDurationMs: 16000,
        nativePositionMs: position,
        audioPositionMs: audio,
      );

  testWidgets('a lost DASH clock pauses both tracks and retries from the gap', (
    tester,
  ) async {
    final backend = _CacheBackend()..cache = videoOnly(4500);
    final events = <PlayerDiagnosticEvent>[];
    final engine = SharedPlayerEngine(
      createBackend: () => backend,
      onDiagnostic: events.add,
    );
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(pair, const OpenOptions(play: true, rate: 2));
    const gap = Duration(seconds: 4);
    backend.signals.add(
      const BackendEvent(BackendEventKind.sample, position: gap),
    );
    backend.signals.add(buffering);
    backend.signals.add(audioWarning);
    await tester.pump(const Duration(seconds: 10));
    expect(backend.samples, 0);
    backend.signals.add(resumed);
    await tester.pump(const Duration(milliseconds: 250));
    expect(failures, isEmpty);
    backend.signals.add(audioWarning);
    backend.signals.add(
      const BackendEvent(
        BackendEventKind.sample,
        position: Duration(seconds: 5),
      ),
    );
    backend.cache = videoOnly(5000);
    await tester.pump(const Duration(milliseconds: 250));
    expect(failures.single.kind, PlayerFailureKind.networkRead);
    expect(failures.single.starvedTrack, StarvedTrack.audio);
    expect(
      events.where((e) => e.stallReason == PlaybackStallReason.audioClock),
      hasLength(1),
    );
    expect(engine.currentSnapshot.position, gap);
    expect(backend.playing, isFalse);
    await tester.runAsync(engine.dispose);
  });

  testWidgets(
    'audio evidence must be consecutive even if a sample is unavailable',
    (tester) async {
      final backend = _CacheBackend()..cache = videoOnly(4500, audio: 4000);
      final engine = SharedPlayerEngine(createBackend: () => backend);
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(audioWarning);
      await tester.pump(const Duration(milliseconds: 250));
      backend.cache = null;
      await tester.pump(const Duration(milliseconds: 250));
      backend.cache = videoOnly(5000, audio: 4000);
      await tester.pump(const Duration(milliseconds: 250));
      expect(backend.playing, isTrue);
      backend.cache = videoOnly(5250, audio: 4000);
      await tester.pump(const Duration(milliseconds: 250));
      expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
      expect(backend.samples, 4);
      await tester.runAsync(engine.dispose);
    },
  );

  testWidgets(
    'normal playback, resumed audio, unknown samples and tails stay native',
    (tester) async {
      final backend = _CacheBackend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      await engine.open(pair, const OpenOptions(play: true));
      await tester.pump(const Duration(seconds: 30));
      expect(backend.samples, 0);
      for (final next in [
        videoOnly(5000, audio: 4980),
        videoOnly(5000, ahead: 8000),
        videoOnly(5000, ahead: null),
        videoOnly(4500),
        videoOnly(19000),
        null,
      ]) {
        backend.cache = videoOnly(4500);
        backend.signals.add(audioWarning);
        await tester.pump(const Duration(milliseconds: 250));
        backend.cache = next;
        await tester.pump(const Duration(seconds: 2));
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      }
      final reads = backend.samples;
      await tester.pump(const Duration(seconds: 5));
      expect(backend.samples, reads);
      await tester.runAsync(engine.dispose);
    },
  );

  test(
    'a replacement on the same backend rejects the old audio sample',
    () async {
      final backend = _CacheBackend()..cache = videoOnly(4500);
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final reading = Completer<void>();
      final pending = Completer<NativePlaybackState?>();
      backend.onSample = (count) {
        if (count == 2) {
          backend.pendingSample = pending;
          reading.complete();
        }
      };
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(audioWarning);
      await reading.future.timeout(const Duration(seconds: 3));
      await engine.open(pair, const OpenOptions(play: true));
      expect(backend.resets, 1);
      pending.complete(videoOnly(5000));
      await tick();
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(backend.playing, true);
    },
  );

  for (final action in ['pause', 'seek', 'buffer']) {
    testWidgets('late DASH audio samples cannot interrupt $action', (
      tester,
    ) async {
      final backend = _CacheBackend()..cache = videoOnly(4500);
      final engine = SharedPlayerEngine(createBackend: () => backend);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(audioWarning);
      await tester.pump(const Duration(milliseconds: 250));
      final pending = backend.pendingSample = Completer<NativePlaybackState?>();
      await tester.pump(const Duration(milliseconds: 250));
      expect(backend.samples, 2);
      switch (action) {
        case 'pause':
          await engine.pause();
        case 'seek':
          await engine.seek(const Duration(seconds: 8));
        case 'buffer':
          backend.signals.add(buffering);
      }
      pending.complete(videoOnly(5000));
      await tester.pump(const Duration(seconds: 1));
      expect(failures, isEmpty);
      expect(backend.samples, 2);
      await tester.runAsync(engine.dispose);
    });
  }

  testWidgets('a rejected prefetch waits for confirmed starvation', (
    tester,
  ) async {
    final backend = _Backend()..pausedForCache = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(pair, const OpenOptions(play: true));
    backend.signals.add(rejected);
    await tester.pump(const Duration(seconds: 3));
    expect(failures, isEmpty);
    backend.signals.add(buffering);
    backend.signals.add(const BackendEvent(BackendEventKind.networkError));
    await tester.pump(const Duration(seconds: 2));
    expect(failures, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(failures.single.kind, PlayerFailureKind.networkRejected);
    await tester.runAsync(engine.dispose);
  });

  testWidgets('a real refill during the rejection check lets mpv continue', (
    tester,
  ) async {
    final backend = _Backend()..pausedForCache = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(pair, const OpenOptions(play: true));
    backend.signals.add(buffering);
    backend.signals.add(rejected);
    backend.signals.add(
      const BackendEvent(
        BackendEventKind.sample,
        buffered: Duration(seconds: 2),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(failures, isEmpty);
    await tester.runAsync(engine.dispose);
  });

  testWidgets('pause cancels a rejected read check, resume rechecks it', (
    tester,
  ) async {
    final backend = _Backend()..pausedForCache = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(pair, const OpenOptions(play: true));
    backend.signals.add(buffering);
    backend.signals.add(rejected);
    await engine.pause();
    await tester.pump(const Duration(seconds: 3));
    expect(failures, isEmpty);
    await engine.play();
    await tester.pump(const Duration(seconds: 3));
    expect(failures.single.kind, PlayerFailureKind.networkRejected);
    await tester.runAsync(engine.dispose);
  });

  test(
    'an HTTP denial during initial load survives terminal open failure',
    () async {
      final gate = Completer<void>();
      final backend = _Backend()..preparing = gate;
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final opening = engine.open(pair, const OpenOptions(play: true));
      await tick();
      backend.signals.add(rejected);
      gate.completeError(StateError('load failed'));
      await expectLater(
        opening,
        throwsA(
          isA<PlayerFailure>().having(
            (failure) => failure.kind,
            'kind',
            PlayerFailureKind.networkRejected,
          ),
        ),
      );
    },
  );

  for (final action in ['eof', 'refill', 'replace']) {
    test('rejected reads are scoped to the stalled reader ($action)', () async {
      final backend = _ReusableBackend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(rejected);
      if (action == 'refill') {
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            buffered: Duration(seconds: 8),
          ),
        );
      } else if (action == 'replace') {
        await engine.open(pair, const OpenOptions(play: true));
      }
      backend.signals.add(const BackendEvent(BackendEventKind.ended));
      await tick();
      expect(
        failures.single.kind,
        action == 'eof'
            ? PlayerFailureKind.networkRejected
            : PlayerFailureKind.videoInterrupted,
      );
      await engine.dispose();
    });
  }

  for (final backup in [true, false]) {
    testWidgets('repeated empty DASH pauses with backup=$backup', (
      tester,
    ) async {
      final backend = _CacheBackend()
        ..cache = const NativePlaybackState(
          pausedForCache: true,
          cacheReading: true,
          cacheEof: false,
          cacheDurationMs: 0,
        );
      final engine = SharedPlayerEngine(createBackend: () => backend);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(
        pair,
        OpenOptions(play: true, rate: 2, hasNetworkAlternative: backup),
      );
      for (final ms in [27920, 62760]) {
        backend.signals.add(
          BackendEvent(
            BackendEventKind.sample,
            position: Duration(milliseconds: ms),
            duration: const Duration(minutes: 17),
          ),
        );
        backend.signals.add(buffering);
        await tester.pump(const Duration(seconds: 8));
        if (ms == 27920) {
          expect(failures, isEmpty);
          backend.signals.add(
            const BackendEvent(BackendEventKind.buffering, value: false),
          );
          await tester.pump(const Duration(seconds: 17));
        }
      }
      expect(backend.samples, backup ? 8 : 0);
      expect(failures.map((failure) => failure.kind), [
        if (backup) PlayerFailureKind.cacheUnderrun,
      ]);
      await tester.runAsync(engine.dispose);
    });
  }

  testWidgets('a recovered VOD can monitor later underruns again', (
    tester,
  ) async {
    final backend = _CacheBackend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    await engine.open(
      pair,
      const OpenOptions(play: true, retainPresentation: true),
    );
    for (var i = 1; i <= 2; i++) {
      if (i == 2) engine.confirmNetworkRecovery(hasNetworkAlternative: true);
      backend.signals.add(
        BackendEvent(BackendEventKind.sample, position: Duration(seconds: i)),
      );
      backend.signals.add(buffering);
      await tester.pump(const Duration(seconds: 2));
      expect(backend.samples, i - 1);
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: false),
      );
    }
    await tester.runAsync(engine.dispose);
  });

  for (final source in [
    ManifestSource(track('hls'), isLive: true),
    ProgressiveSource(track('flv'), isLive: true),
  ]) {
    test(
      'live ${source.runtimeType} follows intent before tracks and first frame',
      () async {
        final tracks = Completer<void>(), frame = Completer<void>();
        final backend = _Backend()
          ..preparing = tracks
          ..presentation = frame;
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final opening = engine.open(
          source,
          const OpenOptions(play: true, volume: 32),
        );
        await tick();
        expect(backend.playing, true);
        expect(backend.volume, 32);
        expect(engine.currentSnapshot.phase, PlaybackPhase.opening);
        await engine.pause();
        tracks.complete();
        await tick();
        expect(backend.playing, false);
        await engine.play();
        expect(backend.playing, true);
        frame.complete();
        await opening;
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        expect(backend.writes.where((w) => w == 'play'), hasLength(2));
      },
    );
  }

  test('a terminal live read interrupts first-frame readiness', () async {
    final backend = _Backend()..presentation = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final opening = engine.open(
      ManifestSource(track('hls'), isLive: true),
      const OpenOptions(play: true),
    );
    await tick();
    expect(backend.playing, true);
    expect(backend.presentationConfirmations, 1);
    backend.signals.add(const BackendEvent(BackendEventKind.ended));
    await expectLater(
      opening,
      throwsA(
        isA<PlayerFailure>().having(
          (failure) => failure.kind,
          'kind',
          PlayerFailureKind.liveReadTerminated,
        ),
      ),
    );
    expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
    expect(backend.playing, false);
    backend.presentation!.complete();
  });

  test('a paused live load never starts before explicit play', () async {
    final backend = _Backend()..video = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final opening = engine.open(
      ManifestSource(track('hls'), isLive: true),
      const OpenOptions(),
    );
    await tick();
    expect(backend.writes, isNot(contains('play')));
    backend.video!.complete();
    await opening;
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    backend.audio = Completer<void>();
    final resume = engine.play();
    await tick();
    expect(backend.playing, true);
    backend.audio!.complete();
    await resume;
  });

  for (final refill in [false, true]) {
    test(
      'live rejection waits for terminal evidence and clears on refill: $refill',
      () async {
        final backend = _Backend();
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        await engine.open(
          ManifestSource(track('live'), isLive: true),
          const OpenOptions(play: true),
        );
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.networkError,
            failureKind: PlayerFailureKind.networkRejected,
          ),
        );
        await tick();
        expect(failures, isEmpty);
        if (refill) {
          backend.signals.add(
            const BackendEvent(
              BackendEventKind.sample,
              buffered: Duration(minutes: 2),
            ),
          );
        }
        backend.signals.add(const BackendEvent(BackendEventKind.ended));
        await tick();
        if (refill) {
          expect(failures, isEmpty);
        } else {
          expect(failures.single.kind, PlayerFailureKind.networkRejected);
        }
      },
    );
  }
  for (final pendingReadError in [false, true]) {
    test(
      'live playback EOF with pending network error: $pendingReadError',
      () async {
        final backend = _Backend();
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        await engine.open(
          ManifestSource(track('live'), isLive: true),
          const OpenOptions(play: true),
        );
        if (pendingReadError) {
          backend.signals.add(
            const BackendEvent(BackendEventKind.networkError),
          );
        }
        backend.signals.add(const BackendEvent(BackendEventKind.ended));
        await tick();
        if (pendingReadError) {
          expect(failures.single.kind, PlayerFailureKind.liveReadTerminated);
          expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
        } else {
          expect(failures, isEmpty);
          expect(engine.currentSnapshot.phase, PlaybackPhase.ended);
        }
      },
    );
  }
  test('a live network error followed by native failure terminates the reader once', () async {
    final backend = _Backend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(
      ProgressiveSource(track('live'), isLive: true),
      const OpenOptions(play: true),
    );
    backend.signals.add(const BackendEvent(BackendEventKind.networkError));
    backend.signals.add(const BackendEvent(BackendEventKind.failure));
    backend.signals.add(const BackendEvent(BackendEventKind.ended));
    await tick();
    expect(failures.map((failure) => failure.kind), [
      PlayerFailureKind.liveReadTerminated,
    ]);
    expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
  });

  for (final refilled in [true, false]) {
    testWidgets('live cached progress after a read error: refilled=$refilled', (
      tester,
    ) async {
      final backend = _Backend()..buffered = const Duration(seconds: 10);
      final engine = SharedPlayerEngine(createBackend: () => backend);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(
        ProgressiveSource(track('live'), isLive: true),
        const OpenOptions(play: true),
      );
      for (var i = 0; i < 2; i++) {
        backend.signals.add(const BackendEvent(BackendEventKind.networkError));
      }
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 3),
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      expect(failures, isEmpty);
      if (refilled) {
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            buffered: Duration(seconds: 14),
          ),
        );
      }
      backend.signals.add(buffering);
      await tester.pump(const Duration(seconds: 2));
      expect(failures, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(failures.map((e) => e.kind), [
        if (!refilled) PlayerFailureKind.networkRead,
      ]);
      await tester.runAsync(engine.dispose);
    });
  }
  for (final scenario in ['active', 'eof', 'pause', 'replaced']) {
    test(
      'live reader that emits final packets after a TCP error: $scenario',
      () async {
        final backend = _CacheBackend()..buffered = const Duration(seconds: 11);
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        await engine.open(
          ProgressiveSource(track('live'), isLive: true),
          const OpenOptions(play: true),
        );
        final gate = backend.pendingSample = Completer<NativePlaybackState?>();
        final sampling = Completer<void>();
        backend.onSample = (_) => sampling.complete();
        backend.signals.add(const BackendEvent(BackendEventKind.networkError));
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            position: Duration(seconds: 3),
            buffered: Duration(seconds: 12),
          ),
        );
        await sampling.future.timeout(const Duration(seconds: 6));
        expect(backend.samples, 1);
        if (scenario == 'pause') await engine.pause();
        if (scenario == 'replaced') {
          await engine.open(pair, const OpenOptions(play: true));
        }
        gate.complete(
          NativePlaybackState(
            cacheEof: scenario != 'active',
            cacheReading: scenario == 'active',
          ),
        );
        await tick();
        expect(failures.map((e) => e.kind), [
          if (scenario == 'eof') PlayerFailureKind.networkRead,
        ]);
      },
    );
  }
  for (final paused in [true, false, null]) {
    testWidgets(
      'live read error allows a progressing native reader to recover (paused=$paused)',
      (tester) async {
        final backend = _Backend()
          ..pausedForCache = paused
          ..buffered = const Duration(seconds: 20);
        final engine = SharedPlayerEngine(createBackend: () => backend);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        await engine.open(
          ProgressiveSource(track('live'), isLive: true),
          const OpenOptions(play: true),
        );
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            position: Duration(seconds: 10),
            buffered: Duration(seconds: 20),
          ),
        );
        backend.signals.add(
          const BackendEvent(BackendEventKind.buffering, value: true),
        );
        backend.signals.add(
          BackendEvent(
            BackendEventKind.networkError,
            failureKind: paused == true
                ? PlayerFailureKind.networkRead
                : PlayerFailureKind.networkRejected,
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        backend.pausedForCache = false;
        backend.signals.add(
          const BackendEvent(BackendEventKind.buffering, value: false),
        );
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            position: Duration(seconds: 13),
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        final phase = engine.currentSnapshot.phase;
        await tester.runAsync(engine.dispose);
        expect(failures, isEmpty);
        expect(phase, PlaybackPhase.playing);
      },
    );
  }

  for (final live in [false, true]) {
    test(
      'network retry checks the current source after 3s (live=$live)',
      () async {
        final backend = _Backend()..buffered = Duration.zero;
        final engine = SharedPlayerEngine(createBackend: () => backend);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        final source = live
            ? ProgressiveSource(track('live'), isLive: true)
            : pair;
        await engine.open(source, const OpenOptions(play: true));
        backend.signals.add(
          const BackendEvent(BackendEventKind.buffering, value: true),
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(failures, isEmpty);
        for (var i = 0; i < 3; i++) {
          backend.signals.add(
            const BackendEvent(BackendEventKind.networkError),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(failures, isEmpty);
        if (live) {
          backend.buffered = const Duration(seconds: 10);
          backend.signals.add(
            const BackendEvent(BackendEventKind.buffering, value: false),
          );
        }
        await Future<void>.delayed(const Duration(seconds: 3));
        expect(failures.single.kind, PlayerFailureKind.networkRead);
        await engine.dispose();
      },
    );
  }
  for (final cachePaused in [true, false]) {
    test(
      'read failure checks native cache pause at a nonzero position ($cachePaused)',
      () async {
        final backend = _Backend()
          ..pausedForCache = cachePaused
          ..buffered = const Duration(milliseconds: 4360);
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final failures = <PlayerFailure>[];
        engine.failures.listen(failures.add);
        await engine.open(pair, const OpenOptions(play: true));
        backend.signals.add(
          const BackendEvent(
            BackendEventKind.sample,
            position: Duration(milliseconds: 3080),
          ),
        );
        backend.signals.add(
          const BackendEvent(BackendEventKind.buffering, value: true),
        );
        backend.signals.add(const BackendEvent(BackendEventKind.networkError));
        await Future<void>.delayed(const Duration(milliseconds: 3100));
        expect(
          failures.map((e) => e.kind),
          cachePaused ? [PlayerFailureKind.networkRead] : isEmpty,
        );
      },
    );
  }
  for (final action in [
    'refill',
    'resume',
    'pause',
    'seek',
    'replace',
    'dispose',
  ]) {
    test('a delayed read error is harmless after $action', () async {
      final backend = _ReusableBackend()..buffered = Duration.zero;
      final engine = SharedPlayerEngine(createBackend: () => backend);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: true),
      );
      backend.signals.add(const BackendEvent(BackendEventKind.networkError));
      switch (action) {
        case 'refill':
          backend.buffered = const Duration(seconds: 4);
        case 'resume':
          backend.signals.add(
            const BackendEvent(BackendEventKind.buffering, value: false),
          );
        case 'pause':
          await engine.pause();
          await engine.play();
        case 'seek':
          await engine.seek(const Duration(seconds: 2));
        case 'replace':
          await engine.open(pair, const OpenOptions(play: true));
        case 'dispose':
          await engine.dispose();
      }
      await Future<void>.delayed(const Duration(milliseconds: 3100));
      expect(failures, isEmpty);
      await engine.dispose();
    });
  }
  test(
    'publishes cache filled during paused preparation and first audio decode',
    () async {
      final backend = _Backend()..buffered = const Duration(seconds: 16);
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 16));
      backend.buffered = const Duration(seconds: 18);
      await engine.play();
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 18));
    },
  );
  test(
    'event backend reuses a stopped source and never polls native health',
    () async {
      final backend = _ReusableBackend();
      var allocations = 0;
      final engine = SharedPlayerEngine(
        createBackend: () {
          allocations++;
          return backend;
        },
      );
      await engine.open(pair, const OpenOptions(play: false));
      await engine.open(
        pair,
        const OpenOptions(play: true, rate: 1.5, volume: 32),
      );
      expect(allocations, 1);
      expect(backend.resets, 1);
      expect(backend.disposals, 0);
      expect(engine.currentSnapshot.generation, 2);
      expect(engine.currentSnapshot.rate, 1.5);
      expect(backend.volume, 32);
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 3),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      await engine.dispose();
      expect(backend.disposals, 1);
    },
  );
  test(
    'a failed reuse barrier disposes before allowing any replacement',
    () async {
      final first = _ReusableBackend();
      final next = _Backend();
      var allocations = 0;
      final engine = SharedPlayerEngine(
        createBackend: () => ++allocations == 1 ? first : next,
      );
      await engine.open(pair, const OpenOptions(play: false));
      first.failReset = true;
      await expectLater(
        engine.open(pair, const OpenOptions(play: false)),
        throwsA(isA<PlayerFailure>()),
      );
      expect(first.disposals, 1);
      expect(allocations, 1);
      await engine.open(pair, const OpenOptions(play: false));
      expect(allocations, 2);
      await engine.dispose();
    },
  );
  test('incompatible source configuration retires reusable backend', () async {
    final first = _ReusableBackend();
    final next = _Backend();
    var allocations = 0;
    final engine = SharedPlayerEngine(
      createBackend: () => ++allocations == 1 ? first : next,
    );
    await engine.open(pair, const OpenOptions(play: false));
    first.compatible = false;
    await engine.open(
      pair,
      const OpenOptions(play: false, videoDecoding: VideoDecodingMode.software),
    );
    expect(first.resets, 0);
    expect(first.disposals, 1);
    expect(allocations, 2);
    await engine.dispose();
  });
  test(
    'superseding a source reset never prepares a cancelled source',
    () async {
      final first = _ReusableBackend();
      final next = _Backend();
      var allocations = 0;
      final engine = SharedPlayerEngine(
        createBackend: () => ++allocations == 1 ? first : next,
      );
      await engine.open(pair, const OpenOptions(play: false));
      first.resetGate = Completer<void>();
      final obsolete = engine.open(pair, const OpenOptions(play: true));
      await tick();
      final replacement = engine.open(pair, const OpenOptions(play: false));
      await obsolete;
      first.resetGate!.complete();
      await replacement;
      expect(first.writes.where((e) => e == 'prepare'), hasLength(1));
      expect(first.disposals, 1);
      expect(engine.currentSnapshot.generation, 3);
      expect(engine.currentSnapshot.desiredPlaying, false);
      await engine.dispose();
    },
  );

  test(
    'native preparation receives the original tracks, headers and window',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      const options = OpenOptions(maxBufferAhead: Duration(seconds: 5));
      final policy = MediaRequestPolicy(
        headers: {'Referer': 'https://example.com/'},
      );
      final source = DashPairSource(
        video: MediaTrack(
          uri: Uri.parse('https://example.com/video?sign=v'),
          requestPolicy: policy,
        ),
        audio: MediaTrack(
          uri: Uri.parse('https://example.com/audio?sign=a'),
          requestPolicy: policy,
        ),
      );
      await engine.open(source, options);
      expect(backend.preparedPlan!.media, same(source.video));
      expect(backend.preparedPlan!.audio, same(source.audio));
      expect(backend.preparedPlan!.options, same(options));
      expect(backend.preparedPlan!.media.requestPolicy, same(policy));
    },
  );

  test(
    'native events accept a shrinking cache without moving progress',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 4),
          buffered: Duration(seconds: 18),
        ),
      );
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          buffered: Duration(seconds: 8),
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 4));
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 8));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          buffered: Duration(seconds: 6),
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 4));
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 6));
      expect(backend.seeks, isEmpty);
      expect(backend.writes.where((w) => w == 'prepare'), hasLength(1));
    },
  );

  test(
    'native timeline endpoints stay within confirmed duration and position',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 3),
          buffered: Duration(seconds: 40),
        ),
      );
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 20));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          buffered: Duration(seconds: -1),
        ),
      );
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 3));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: -1),
          buffered: Duration(seconds: -2),
        ),
      );
      expect(engine.currentSnapshot.position, Duration.zero);
      expect(engine.currentSnapshot.buffered, Duration.zero);
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 22),
          buffered: Duration(seconds: 40),
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 20));
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 20));
    },
  );

  test(
    'backward seek resets old cache until the new native endpoint arrives',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 15),
          buffered: Duration(seconds: 20),
        ),
      );
      await engine.seek(const Duration(seconds: 2));
      expect(engine.currentSnapshot.position, const Duration(seconds: 2));
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 2));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          buffered: Duration(seconds: 7),
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 2));
      expect(engine.currentSnapshot.buffered, const Duration(seconds: 7));
    },
  );

  test(
    'opening target clamps once the native duration becomes known',
    () async {
      final backend = _Backend()..preparing = Completer<void>();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final opening = engine.open(pair, const OpenOptions());
      final seeking = engine.seek(const Duration(seconds: 90));
      backend.preparing!.complete();
      await Future.wait([opening, seeking]);
      expect(backend.seeks.single.$1, const Duration(seconds: 20));
      expect(engine.currentSnapshot.position, const Duration(seconds: 20));
      expect(engine.currentSnapshot.desiredPlaying, false);
    },
  );

  test(
    'a large seek burst retires once and releases superseded pending callers',
    () async {
      final backend = _Backend()
        ..holdSeeks = true
        ..retiring = Completer<void>();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      final first = engine.seek(const Duration(seconds: 19));
      await tick();
      final discarded = <Future<void>>[];
      for (var i = 0; i < 1000; i++) {
        discarded.add(engine.seek(Duration(milliseconds: i)));
      }
      final latest = engine.seek(const Duration(seconds: 3));
      await Future.wait([first, ...discarded])
          .timeout(const Duration(seconds: 1));
      expect(backend.seeks, hasLength(1));
      expect(backend.writes.where((w) => w == 'cancelSeek'), hasLength(1));
      backend.retiring!.complete();
      await tick();
      expect(backend.seeks.map((s) => s.$1), [
        const Duration(seconds: 19),
        const Duration(seconds: 3),
      ]);
      backend.seeks.last.$2.complete(const Duration(seconds: 3));
      await latest;
      backend.seeks.first.$2.complete(const Duration(seconds: 19));
      await tick();
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
    },
  );

  test(
    'queued gestures ignore old progress and stop releases the pending caller',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(
        createBackend: () => backend,
        seekCoalescingDelay: const Duration(milliseconds: 40),
      );
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      final seeking = engine.seek(const Duration(seconds: 2));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 19),
          buffered: Duration(seconds: 20),
        ),
      );
      expect(engine.currentSnapshot.position, Duration.zero);
      await engine.stop();
      await seeking;
      expect(backend.seeks, isEmpty);
      expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
    },
  );

  test(
    'source replacement during gesture delay waits for the new preparation',
    () async {
      var backend = _Backend();
      final first = backend;
      final engine = SharedPlayerEngine(
        createBackend: () => backend,
        seekCoalescingDelay: const Duration(milliseconds: 40),
      );
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions());
      final old = engine.seek(const Duration(seconds: 9));
      await tick();
      backend = _Backend()..preparing = Completer<void>();
      final opening = engine.open(pair, const OpenOptions());
      final current = engine.seek(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(backend.seeks, isEmpty);
      backend.preparing!.complete();
      await Future.wait([old, opening, current]);
      expect(first.seeks, isEmpty);
      expect(backend.seeks.single.$1, const Duration(seconds: 2));
      expect(engine.currentSnapshot.position, const Duration(seconds: 2));
    },
  );

  test(
    'rejected retirement fails the latest request without stranding callers',
    () async {
      final backend = _Backend()
        ..holdSeeks = true
        ..failRetirement = true;
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      final first = engine.seek(const Duration(seconds: 9));
      await tick();
      final latest = engine.seek(const Duration(seconds: 2));
      await expectLater(latest, throwsA(isA<PlayerFailure>()));
      await first;
      expect(backend.playing, false);
      expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
      expect(backend.seeks, hasLength(1));
      backend.seeks.first.$2.complete(const Duration(seconds: 9));
    },
  );

  test(
    'natural EOF after the confirmed seek target is not discarded',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      backend.endOnPlay = true;
      var endings = 0;
      engine.snapshots.listen((s) {
        if (s.phase == PlaybackPhase.ended) endings++;
      });
      await engine.seek(const Duration(seconds: 20));
      expect(engine.currentSnapshot.phase, PlaybackPhase.ended);
      expect(engine.currentSnapshot.desiredPlaying, false);
      expect(endings, 1);
    },
  );

  test(
    'opening seek plays only after the latest target is confirmed',
    () async {
      final backend = _Backend()..preparing = Completer<void>();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final positions = <Duration>[];
      engine.snapshots.listen((s) {
        if (s.phase == PlaybackPhase.playing) positions.add(s.position);
      });
      final opening = engine.open(pair, const OpenOptions(play: true));
      final seeking = engine.seek(const Duration(seconds: 2));
      backend.preparing!.complete();
      await Future.wait([opening, seeking]);
      expect(backend.writes.where((w) => w == 'play'), hasLength(1));
      expect(positions, [const Duration(seconds: 2)]);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    },
  );

  test(
    'recovery keeps the timeline through release and paused preparation',
    () async {
      final first = _Backend();
      final replacement = _Backend()
        ..preparing = Completer<void>()
        ..audio = Completer<void>()
        ..tracks = const PreparedTracks(
          hasVideo: true,
          hasAudio: true,
          externalAudioSelected: true,
          position: Duration(seconds: 7),
          duration: Duration(seconds: 20),
          dimensions: VideoDimensions(320, 180),
        );
      var allocations = 0;
      final engine = SharedPlayerEngine(
        createBackend: () {
          if (allocations++ == 0) return first;
          expect(first.released, true);
          return replacement;
        },
      );
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      first.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 7),
          buffered: Duration(seconds: 15),
        ),
      );
      first.signals.add(const BackendEvent(BackendEventKind.failure));
      await tick();
      expect(first.playing, false);
      final snapshots = <PlaybackSnapshot>[];
      engine.snapshots.listen(snapshots.add);
      first.releasing = Completer<void>();
      final reopening = engine.open(
        pair,
        const OpenOptions(
          startPosition: Duration(seconds: 7),
          retainPresentation: true,
        ),
      );
      await tick();
      expect(allocations, 1);
      expect(engine.currentSnapshot.duration, const Duration(seconds: 20));
      expect(engine.currentSnapshot.position, const Duration(seconds: 7));
      first.releasing!.complete();
      await tick();
      expect(allocations, 2);
      expect(engine.currentSnapshot.duration, const Duration(seconds: 20));
      replacement.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration.zero,
          duration: Duration.zero,
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 7));
      expect(engine.currentSnapshot.duration, const Duration(seconds: 20));
      replacement.preparing!.complete();
      await reopening;
      final playing = engine.play();
      await tick();
      expect(replacement.volume, 100);
      replacement.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 8),
        ),
      );
      replacement.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: false),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 7));
      expect(engine.currentSnapshot.phase, PlaybackPhase.buffering);
      replacement.audio!.complete();
      await playing;
      expect(
        snapshots.every(
          (s) =>
              s.position == const Duration(seconds: 7) &&
              s.duration == const Duration(seconds: 20),
        ),
        true,
      );
      await engine.stop();
      expect(engine.currentSnapshot.position, Duration.zero);
      expect(engine.currentSnapshot.duration, Duration.zero);
    },
  );

  test('autoplay waits for decoded tracks and presentation, using the latest volume', () async {
    final backend = _Backend()
      ..video = Completer<void>()
      ..audio = Completer<void>()
      ..presentation = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final phases = <PlaybackPhase>[];
    engine.snapshots.listen((s) => phases.add(s.phase));
    final opening = engine.open(
      pair,
      const OpenOptions(play: true, volume: 37),
    );
    await tick();
    expect(backend.playing, false);
    await engine.setVolume(63);
    backend.video!.complete();
    await tick();
    expect(backend.playing, false);
    expect(backend.volume, 37);
    backend.audio!.complete();
    await tick();
    expect(backend.volume, 37);
    backend.presentation!.complete();
    await opening;
    expect(backend.volume, 63);
    expect(phases.where((p) => p == PlaybackPhase.ready), hasLength(1));
    expect(phases.last, PlaybackPhase.playing);
  });

  test('paused open also gates first play and pause cancels a blocked audio confirmation', () async {
    final backend = _Backend()..audio = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    await engine.open(pair, const OpenOptions(volume: 37));
    final playing = engine.play();
    await tick();
    expect(backend.playing, false);
    expect(backend.volume, 37);
    await engine.setVolume(24);
    expect(backend.volume, 24);
    await engine.pause();
    await playing;
    backend.audio!.complete();
    await tick();
    expect(backend.playing, false);
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    await engine.play();
    expect(backend.volume, 24);
  });

  test('a preloaded source confirms both tracks before waiting for its visible frame', () async {
    final backend = _Backend()
      ..audio = Completer<void>()
      ..presentation = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final opening = engine.open(
      pair,
      const OpenOptions(volume: 0, preload: true),
    );
    await tick();
    expect(backend.audioConfirmations, 1);
    expect(backend.playing, isFalse);
    expect(engine.currentSnapshot.phase, PlaybackPhase.opening);

    backend.audio!.complete();
    await opening;
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    expect(backend.presentationConfirmations, 0);
    final playing = engine.play();
    await tick();
    expect(backend.playing, isFalse);
    expect(backend.presentationConfirmations, 1);
    backend.presentation!.complete();
    await playing;
    expect(backend.audioConfirmations, 1);
    expect(backend.presentationConfirmations, 1);
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    expect(backend.volume, 0);
  });

  test(
    'a preloaded paused source waits for presentation without starting',
    () async {
      final backend = _Backend()..presentation = Completer<void>();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(volume: 0, preload: true));
      final presenting = engine.confirmPreparedPresentation(
        const Duration(seconds: 1),
      );
      expect(backend.presentationConfirmations, 1);
      expect(backend.playing, isFalse);
      backend.presentation!.complete();
      await presenting;
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(backend.volume, 0);
      await engine.play();
      expect(backend.presentationConfirmations, 1);
      expect(backend.audioConfirmations, 1);
    },
  );

  test('play arriving during paused presentation stays paused until audio is ready', () async {
    final backend = _Backend()
      ..presentation = Completer<void>()
      ..audio = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final opening = engine.open(pair, const OpenOptions(volume: 37));
    await tick();
    await engine.play();
    backend.presentation!.complete();
    await tick();
    expect(backend.playing, false);
    expect(backend.volume, 37);
    backend.audio!.complete();
    await opening;
    expect(backend.volume, 37);
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
  });

  test(
    'resuming a ready source dispatches play without preparing or muting again',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true, volume: 37));
      await engine.pause();
      backend.audio = Completer<void>();
      final before = backend.writes.length;
      await engine.play();
      expect(backend.playing, true);
      expect(backend.volume, 37);
      expect(engine.currentSnapshot.isBuffering, false);
      expect(backend.writes.skip(before), ['play']);
    },
  );

  test('new seek retires old completion, EOF, sample and failure; latest play intent wins', () async {
    final backend = _Backend()..holdSeeks = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    await engine.open(pair, const OpenOptions(play: true));
    final old = engine.seek(const Duration(seconds: 19));
    await tick();
    final latest = engine.seek(const Duration(seconds: 2));
    await tick();
    await old;
    backend.signals.add(
      const BackendEvent(
        BackendEventKind.ended,
        position: Duration(seconds: 20),
      ),
    );
    backend.signals.add(const BackendEvent(BackendEventKind.failure));
    backend.signals.add(
      const BackendEvent(
        BackendEventKind.sample,
        position: Duration(seconds: 19),
      ),
    );
    expect(engine.currentSnapshot.position, Duration.zero);
    expect(engine.currentSnapshot.isSeeking, true);
    await engine.pause();
    await engine.play();
    backend.seeks.first.$2.completeError(StateError('retired seek'));
    backend.seeks.last.$2.complete(const Duration(seconds: 2));
    await latest;
    expect(engine.currentSnapshot.position, const Duration(seconds: 2));
    expect(backend.playing, true);
  });

  test('seek waits for backend target readiness before resuming', () async {
    final backend = _Backend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    await engine.open(pair, const OpenOptions(play: true));
    backend.audio = Completer<void>();
    var done = false;
    final seeking = engine
        .seek(const Duration(seconds: 5))
        .then((_) => done = true);
    await tick();
    expect(done, false);
    expect(backend.playing, false);
    expect(backend.volume, 100);
    backend.audio!.complete();
    await seeking;
    expect(backend.volume, 100);
    expect(engine.currentSnapshot.position, const Duration(seconds: 5));
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
  });

  for (final playing in [false, true]) {
    test(
      'confirmed native seek reuses readiness and cache, playing=$playing',
      () async {
        final backend = _Backend()..buffered = const Duration(seconds: 18);
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        await engine.open(pair, OpenOptions(play: playing));
        final audio = backend.audioConfirmations;
        final video = backend.presentationConfirmations;
        final before = backend.writes.length;
        final states = <PlaybackSnapshot>[];
        engine.snapshots.listen(states.add);
        await engine.seek(const Duration(seconds: 5));
        expect(backend.audioConfirmations, audio);
        expect(backend.presentationConfirmations, video);
        expect(
          backend.writes.skip(before),
          playing ? ['pause', 'play'] : ['pause'],
        );
        expect(states.any((s) => s.isBuffering), false);
        expect(engine.currentSnapshot.buffered, const Duration(seconds: 18));
        expect(
          engine.currentSnapshot.phase,
          playing ? PlaybackPhase.playing : PlaybackPhase.paused,
        );
        if (!playing) {
          final afterSeek = backend.writes.length;
          await engine.play();
          expect(backend.writes.skip(afterSeek), ['play']);
          expect(backend.audioConfirmations, audio);
        }
      },
    );
  }

  test('replacement seeks wait for native retirement and coalesce to the latest target', () async {
    final backend = _Backend()
      ..holdSeeks = true
      ..retiring = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    await engine.open(pair, const OpenOptions());
    final old = engine.seek(const Duration(seconds: 9));
    await tick();
    final intermediate = engine.seek(const Duration(seconds: 7));
    await tick();
    final latest = engine.seek(const Duration(seconds: 2));
    await tick();
    expect(backend.seeks.length, 1);
    backend.retiring!.complete();
    await tick();
    expect(backend.seeks.map((s) => s.$1), [
      const Duration(seconds: 9),
      const Duration(seconds: 2),
    ]);
    backend.seeks.last.$2.complete(const Duration(seconds: 2));
    await Future.wait([old, intermediate, latest]);
    expect(engine.currentSnapshot.position, const Duration(seconds: 2));
    expect(engine.currentSnapshot.desiredPlaying, false);
  });

  test('rapid input merges before dispatching a native seek', () async {
    final backend = _Backend();
    final engine = SharedPlayerEngine(
      createBackend: () => backend,
      seekCoalescingDelay: const Duration(milliseconds: 40),
    );
    addTearDown(engine.dispose);
    await engine.open(pair, const OpenOptions());
    final first = engine.seek(const Duration(seconds: 9));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final second = engine.seek(const Duration(seconds: 7));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final latest = engine.seek(const Duration(seconds: 2));
    expect(backend.seeks, isEmpty);
    await Future.wait([first, second, latest]);
    expect(backend.seeks.map((s) => s.$1), [const Duration(seconds: 2)]);
    expect(engine.currentSnapshot.position, const Duration(seconds: 2));
  });

  test(
    'EOF during input coalescing cannot revoke the requested seek play intent',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(
        createBackend: () => backend,
        seekCoalescingDelay: const Duration(milliseconds: 40),
      );
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      final seeking = engine.seek(const Duration(seconds: 2));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.ended,
          position: Duration(seconds: 20),
        ),
      );
      expect(engine.currentSnapshot.desiredPlaying, true);
      await seeking;
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(engine.currentSnapshot.position, const Duration(seconds: 2));
    },
  );

  test('opening seeks coalesce and preserve a manual pause', () async {
    final backend = _Backend()..preparing = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final opening = engine.open(pair, const OpenOptions(play: true));
    final old = engine.seek(const Duration(seconds: 9));
    final latest = engine.seek(const Duration(seconds: 2));
    await engine.pause();
    backend.preparing!.complete();
    await Future.wait([opening, old, latest]);
    expect(backend.seeks.map((s) => s.$1), [const Duration(seconds: 2)]);
    expect(backend.playing, false);
  });

  test(
    'premature playback completion still reports a recoverable interruption',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      final failure = engine.failures.first;
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.ended,
          position: Duration(seconds: 10),
        ),
      );
      expect((await failure).kind, PlayerFailureKind.videoInterrupted);
      expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
      expect(backend.playing, false);
    },
  );

  test(
    'DASH EOF preserves the last video position and buffer endpoint',
    () async {
      const duration = Duration(milliseconds: 16113);
      const lastVideoPosition = Duration(milliseconds: 15760);
      const buffered = Duration(milliseconds: 15900);
      final backend = _Backend()
        ..tracks = const PreparedTracks(
          hasVideo: true,
          hasAudio: true,
          externalAudioSelected: true,
          duration: duration,
        );
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: lastVideoPosition,
          buffered: buffered,
        ),
      );
      expect(engine.currentSnapshot.position, lastVideoPosition);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);

      final completed = engine.snapshots.firstWhere(
        (snapshot) => snapshot.phase == PlaybackPhase.ended,
      );
      backend.signals.add(
        const BackendEvent(BackendEventKind.ended, position: lastVideoPosition),
      );

      final snapshot = await completed;
      expect(snapshot.position, lastVideoPosition);
      expect(snapshot.duration, duration);
      expect(snapshot.buffered, buffered);
      expect(snapshot.desiredPlaying, isFalse);
    },
  );

  test(
    'audio-only EOF completes even when the sampled clock trails the end',
    () async {
      const duration = Duration(seconds: 12);
      final backend = _Backend()
        ..tracks = const PreparedTracks(
          hasVideo: false,
          hasAudio: true,
          duration: duration,
        );
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final failures = <PlayerFailure>[];
      engine.failures.listen(failures.add);
      await engine.open(
        ProgressiveSource(track('audio'), isAudioOnly: true),
        const OpenOptions(play: true, rate: 3),
      );
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.ended,
          position: Duration(milliseconds: 10700),
        ),
      );
      await tick();

      expect(engine.currentSnapshot.phase, PlaybackPhase.ended);
      expect(engine.currentSnapshot.position, duration);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      expect(failures, isEmpty);
    },
  );

  test('natural EOF emits once, ignores trailing events, and replay resumes native events', () async {
    final backend = _Backend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    var ended = 0;
    engine.snapshots.listen((s) {
      if (s.phase == PlaybackPhase.ended) ended++;
    });
    await engine.open(pair, const OpenOptions(play: true));
    for (var replay = 0; replay < 2; replay++) {
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.ended,
          position: Duration(seconds: 20),
        ),
      );
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.ended,
          position: Duration(seconds: 20),
        ),
      );
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: true),
      );
      backend.signals.add(
        const BackendEvent(BackendEventKind.playing, value: true),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.ended);
      expect(engine.currentSnapshot.isBuffering, false);
      await engine.seek(Duration.zero);
      await engine.play();
      backend.signals.add(
        const BackendEvent(
          BackendEventKind.sample,
          position: Duration(seconds: 1),
        ),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 1));
    }
    expect(ended, 2);
  });

  test(
    'pause stays paused through native buffering and delayed playing',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(play: true));
      await engine.pause();
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: true),
      );
      backend.signals.add(
        const BackendEvent(BackendEventKind.playing, value: true),
      );
      await tick();
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(backend.playing, false);
    },
  );

  test('failure stream and command share one failure after native pause acknowledgement', () async {
    final backend = _Backend()..holdSeeks = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    final failures = <PlayerFailure>[];
    engine.failures.listen(failures.add);
    await engine.open(pair, const OpenOptions(play: true));
    final seeking = engine.seek(const Duration(seconds: 4));
    Object? commandFailure;
    final completed = seeking.catchError((Object error) {
      commandFailure = error;
    });
    await tick();
    backend.seeks.single.$2.completeError(StateError('I/O failure'));
    await completed;
    backend.signals.add(const BackendEvent(BackendEventKind.failure));
    await tick();
    expect(failures, hasLength(1));
    expect(identical(commandFailure, failures.single), true);
    expect(backend.playing, false);
  });

  test('reentrant ready listener can stop without publishing stale playing or sound', () async {
    final backend = _Backend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    Future<void>? stopping;
    engine.snapshots.listen((s) {
      if (s.phase == PlaybackPhase.ready) stopping = engine.stop();
    });
    await engine.open(pair, const OpenOptions(play: true));
    await stopping;
    expect(backend.released, true);
    expect(backend.playing, false);
    expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
  });

  test(
    'cancelled factory stays owned and a replacement waits for its release',
    () async {
      final first = _Backend()..releasing = Completer<void>();
      final second = _Backend();
      final factory = Completer<PlaybackBackend>();
      var creates = 0;
      final engine = SharedPlayerEngine(
        createBackend: () => creates++ == 0 ? factory.future : second,
      );
      addTearDown(engine.dispose);
      final opening = engine.open(pair, const OpenOptions());
      await tick();
      final replacement = engine.open(pair, const OpenOptions());
      await opening;
      factory.complete(first);
      await tick();
      expect(creates, 1);
      first.releasing!.complete();
      await replacement;
      expect(creates, 2);
      expect(first.released, true);
    },
  );

  test('duplicate dispose shares the release future; uncertain release blocks allocation', () async {
    final backend = _Backend()..releasing = Completer<void>();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    await engine.open(pair, const OpenOptions());
    final first = engine.dispose(), second = engine.dispose();
    expect(identical(first, second), true);
    await tick();
    expect(backend.disposals, 1);
    backend.releasing!.complete();
    await first;

    final broken = _Backend()..failRelease = true;
    var creates = 0;
    final blocked = SharedPlayerEngine(
      createBackend: () {
        creates++;
        return broken;
      },
    );
    await blocked.open(pair, const OpenOptions());
    await expectLater(blocked.stop(), throwsStateError);
    await expectLater(
      blocked.open(pair, const OpenOptions()),
      throwsStateError,
    );
    expect(creates, 1);
    await expectLater(blocked.dispose(), throwsStateError);
    await broken.signals.close();
  });

  for (final tracks in [
    const PreparedTracks(hasVideo: false, hasAudio: true),
    const PreparedTracks(hasVideo: true, hasAudio: true),
    const PreparedTracks(hasVideo: false, hasAudio: false),
  ]) {
    test(
      'progressive track discovery: video=${tracks.hasVideo}, audio=${tracks.hasAudio}',
      () async {
        final backend = _Backend()..tracks = tracks;
        final engine = SharedPlayerEngine(createBackend: () => backend);
        addTearDown(engine.dispose);
        final opening = engine.open(
          ProgressiveSource(track('mixed')),
          const OpenOptions(),
        );
        if (!tracks.hasVideo && !tracks.hasAudio) {
          await expectLater(opening, throwsA(isA<PlayerFailure>()));
        } else {
          await opening;
          expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        }
      },
    );
  }

  test('live stays at 1x and bypasses seek; preview stays muted after volume changes', () async {
    var backend = _Backend();
    final engine = SharedPlayerEngine(createBackend: () => backend);
    addTearDown(engine.dispose);
    await engine.open(
      ManifestSource(track('live'), isLive: true),
      const OpenOptions(rate: 2),
    );
    await engine.setRate(3);
    await engine.seek(const Duration(seconds: 2));
    expect(engine.currentSnapshot.rate, 1);
    expect(engine.currentSnapshot.duration, Duration.zero);
    backend.signals.add(
      const BackendEvent(
        BackendEventKind.sample,
        duration: Duration(seconds: 20),
      ),
    );
    expect(engine.currentSnapshot.duration, Duration.zero);
    expect(backend.seeks, isEmpty);
    backend = _Backend();
    await engine.open(
      DashVideoSource(track('preview')),
      const OpenOptions(volume: 0),
    );
    await engine.setVolume(90);
    expect(backend.volume, 0);
  });

  test(
    'gain target replacement cancels the old ramp without changing base volume',
    () async {
      final backend = _Backend();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      await engine.open(pair, const OpenOptions(volume: 37));
      final old = engine.setAudioGain(-8);
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await engine.setAudioGain(4);
      await old;
      expect(backend.gain, 4);
      expect(backend.volume, 37);
      expect(engine.currentSnapshot.volume, 37);
    },
  );

  test(
    'an opening listener can replace the source before lifecycle dispatch',
    () async {
      final backend = _Backend();
      var creates = 0;
      final engine = SharedPlayerEngine(
        createBackend: () {
          creates++;
          return backend;
        },
      );
      Future<void>? replacement;
      engine.snapshots.listen((snapshot) {
        if (snapshot.generation == 1 &&
            snapshot.phase == PlaybackPhase.opening) {
          replacement = engine.open(pair, const OpenOptions());
        }
      });
      await engine.open(pair, const OpenOptions(play: true));
      await replacement;
      expect(creates, 1);
      expect(backend.released, false);
      expect(engine.currentSnapshot.generation, 2);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await engine.dispose();
    },
  );

  test(
    'buffering observed during prepare survives the ready transition',
    () async {
      final backend = _Backend()..video = Completer<void>();
      final engine = SharedPlayerEngine(createBackend: () => backend);
      addTearDown(engine.dispose);
      final opening = engine.open(pair, const OpenOptions(play: true));
      await tick();
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: true),
      );
      backend.video!.complete();
      await opening;
      expect(engine.currentSnapshot.phase, PlaybackPhase.buffering);
      expect(engine.currentSnapshot.isBuffering, true);
      backend.signals.add(
        const BackendEvent(BackendEventKind.buffering, value: false),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    },
  );

  test(
    'an unconfirmed native pause releases the whole pipeline before failure',
    () async {
      final backend = _Backend()..pauseConfirmed = false;
      final engine = SharedPlayerEngine(createBackend: () => backend);
      await engine.open(pair, const OpenOptions(play: true));
      final failure = engine.failures.first;
      backend.signals.add(const BackendEvent(BackendEventKind.failure));
      await failure;
      expect(backend.released, true);
      expect(backend.playing, false);
      expect(engine.currentSnapshot.phase, PlaybackPhase.failed);
      await engine.dispose();
    },
  );

  test('a rejected native stop still reaches confirmed disposal', () async {
    final backend = _Backend()..failInterrupt = true;
    final engine = SharedPlayerEngine(createBackend: () => backend);
    await engine.open(pair, const OpenOptions());
    await engine.stop();
    expect(backend.released, true);
    expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
    await engine.dispose();
  });

  test('factory timeout returns within budget while late release blocks replacement', () async {
    final factory = Completer<PlaybackBackend>();
    final late = _Backend();
    final next = _Backend();
    var calls = 0;
    final engine = SharedPlayerEngine(
      createBackend: () => calls++ == 0 ? factory.future : next,
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine
          .open(
            pair,
            const OpenOptions(openTimeout: Duration(milliseconds: 60)),
          )
          .timeout(const Duration(milliseconds: 500)),
      throwsA(isA<PlayerFailure>()),
    );
    final replacement = engine.open(pair, const OpenOptions());
    await tick();
    expect(calls, 1);
    factory.complete(late);
    await replacement;
    expect(late.released, true);
    expect(calls, 2);
  });
}
