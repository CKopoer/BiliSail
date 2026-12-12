import 'dart:async';

import 'package:bili_player/src/native_load_observer.dart';
import 'package:bili_player/src/native_readiness.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;

void main() {
  test('observer failures preserve explicit errors and never imply DV', () {
    final state = NativeLoadState()
      ..failPreparation(error: StateError('observer'));
    addTearDown(state.dispose);
    for (final mapping in [false, true]) {
      final failure = state.loadFailure(
        2,
        networkOpenError: false,
        mappingVideoColor: mapping,
      );
      expect(failure?.kind, PlayerFailureKind.nativePlayback);
      expect(failure?.generation, 2);
    }
    const typed = PlayerFailure(PlayerFailureKind.audioOutput, 'audio', 2);
    final explicit = NativeLoadState()..failPreparation(error: typed);
    addTearDown(explicit.dispose);
    expect(
      explicit.loadFailure(2, networkOpenError: false, mappingVideoColor: true),
      same(typed),
    );
  });

  test(
    'mapped video keeps terminal network, video and audio failures distinct',
    () {
      PlayerFailureKind? classify(
        int code, {
        bool network = false,
        bool mapping = true,
      }) {
        final state = NativeLoadState()
          ..started(1)
          ..ended(entryId: 1, reason: 4, error: code);
        addTearDown(state.dispose);
        return state
            .loadFailure(
              2,
              networkOpenError: network,
              mappingVideoColor: mapping,
            )
            ?.kind;
      }

      const load = mpv.mpv_error.MPV_ERROR_LOADING_FAILED;
      const vo = mpv.mpv_error.MPV_ERROR_VO_INIT_FAILED;
      expect(classify(load, network: true), PlayerFailureKind.networkOpen);
      expect(classify(load), PlayerFailureKind.nativePlayback);
      expect(classify(vo), PlayerFailureKind.unsupportedVideoColor);
      expect(classify(vo, mapping: false), PlayerFailureKind.nativePlayback);
      expect(
        classify(mpv.mpv_error.MPV_ERROR_AO_INIT_FAILED),
        PlayerFailureKind.audioOutput,
      );
    },
  );

  test('paused track readiness belongs to the current load and seek', () async {
    final state = NativeLoadState();
    addTearDown(state.dispose);
    expect(state.tracksReady, false);
    state.started(1);
    expect(state.tracksReady, false);
    state.playbackRestarted();
    expect(state.tracksReady, true);
    state.seekStarted();
    expect(state.tracksReady, false);
    state.playbackRestarted();
    expect(state.tracksReady, true);
    state.started(2);
    expect(state.tracksReady, false);
  });
  test('replacement loads require their own playback restart', () async {
    final state = NativeLoadState();
    addTearDown(state.dispose);
    state.started(1);
    state.playbackRestarted();
    final previous = state.loadCount;
    state.started(2);
    expect(state.loadCount, greaterThan(previous));
    expect(state.restartedLoadCount, lessThan(state.loadCount));
    state.playbackRestarted();
    expect(state.restartedLoadCount, state.loadCount);
    await state.dispose();
    state.started(3);
    expect(state.loadCount, 2);
  });
  test('seek readiness requires a new seek and its playback restart', () async {
    final state = NativeLoadState();
    addTearDown(state.dispose);
    state.playbackRestarted();
    final before = state.seekCount;
    var ready = false;
    final waiting = waitForNativeState(
      ready: () =>
          state.seekCount > before &&
          state.restartedSeekCount == state.seekCount,
      superseded: () => false,
      changes: [state.changes],
      timeout: const Duration(seconds: 1),
    ).then((_) => ready = true);
    state.playbackRestarted();
    await Future<void>.delayed(Duration.zero);
    expect(ready, isFalse);
    state.seekStarted();
    await Future<void>.delayed(Duration.zero);
    expect(ready, isFalse);
    state.playbackRestarted();
    await waiting;
    expect(ready, isTrue);
    state.seekStarted();
    expect(state.restartedSeekCount, lessThan(state.seekCount));
  });

  test('seek restarts cannot cross source disposal', () async {
    final state = NativeLoadState();
    state.seekStarted();
    state.playbackRestarted();
    await state.dispose();
    state.seekStarted();
    state.playbackRestarted();
    expect(state.seekCount, 1);
    expect(state.restartedSeekCount, 1);
    final replacement = NativeLoadState();
    addTearDown(replacement.dispose);
    expect(replacement.seekCount, 0);
    expect(replacement.restartedSeekCount, 0);
  });

  test('output color confirmation can follow decoded dimensions', () async {
    final state = NativeLoadState();
    addTearDown(state.dispose);
    var ready = false;
    final waiting = waitForNativeState(
      ready: () => state.videoOutputMatrix == 'bt.709',
      superseded: () => false,
      changes: [state.changes],
      timeout: const Duration(seconds: 1),
    ).then((_) => ready = true);
    state.outputChanged(NativeOutputProperty.colorMatrix, 'dolbyvision');
    await Future<void>.delayed(Duration.zero);
    expect(ready, isFalse);
    state.outputChanged(NativeOutputProperty.colorMatrix, 'bt.709');
    await waiting;
    expect(ready, isTrue);
  });

  test(
    'source replacement and disposal cannot inherit output confirmation',
    () async {
      final old = NativeLoadState();
      old.outputChanged(NativeOutputProperty.driver, 'gpu-next');
      final next = NativeLoadState();
      addTearDown(next.dispose);
      expect(next.videoOutputDriver, isNull);
      expect(next.videoOutputMatrix, isNull);
      await old.dispose();
      old.outputChanged(NativeOutputProperty.driver, 'gpu');
      expect(old.videoOutputDriver, 'gpu-next');
    },
  );
  test(
    'preparation keeps the original failure and ignores late errors',
    () async {
      final state = NativeLoadState();
      final outputFailure = StateError('surface unavailable');
      state.failPreparation(error: outputFailure);
      state.failPreparation(error: StateError('late reply'));
      expect(state.preparationFailed, isTrue);
      expect(state.preparationError, same(outputFailure));
      await state.dispose();
      state.failPreparation(error: StateError('disposed'));
      expect(state.preparationError, same(outputFailure));
    },
  );

  test('preparation failure interrupts readiness and is not revived', () async {
    final state = NativeLoadState();
    final waiting = waitForNativeState(
      ready: () => false,
      superseded: () => false,
      changes: [state.changes],
      timeout: const Duration(seconds: 6),
      failure: () => state.preparationFailed ? StateError('preparation') : null,
    );
    state.failPreparation();
    await expectLater(
      waiting.timeout(const Duration(milliseconds: 100)),
      throwsStateError,
    );
    await state.dispose();
    state.failPreparation();
    expect(state.preparationFailed, isTrue);
  });

  test('matching error end interrupts readiness before its deadline', () async {
    final state = NativeLoadState()..started(7);
    addTearDown(state.dispose);
    final waiting = waitForNativeState(
      ready: () => false,
      superseded: () => false,
      changes: [state.changes],
      timeout: const Duration(seconds: 6),
      failure: () => state.errorCode == null ? null : StateError('terminal'),
    );
    state.ended(entryId: 7, reason: 4, error: -13);
    await expectLater(
      waiting.timeout(const Duration(milliseconds: 100)),
      throwsA(isA<StateError>()),
    );
    expect(state.errorCode, -13);
  });

  for (final reason in [0, 2, 3, 5, 100]) {
    test('end reason $reason does not abort readiness', () async {
      final state = NativeLoadState()..started(7);
      addTearDown(state.dispose);
      var ready = false;
      final changes = StreamController<void>.broadcast(sync: true);
      addTearDown(changes.close);
      final waiting = waitForNativeState(
        ready: () => ready,
        superseded: () => false,
        changes: [state.changes, changes.stream],
        timeout: const Duration(seconds: 1),
        failure: () => state.errorCode,
      );
      expect(state.ended(entryId: 7, reason: reason, error: -13), false);
      ready = true;
      changes.add(null);
      await waiting;
      expect(state.errorCode, isNull);
    });
  }

  test('unknown, replaced and duplicate file ends are ignored', () async {
    final state = NativeLoadState();
    addTearDown(state.dispose);
    expect(state.ended(entryId: 7, reason: 4, error: -13), false);
    state.started(7);
    state.started(8);
    expect(state.ended(entryId: 7, reason: 4, error: -13), false);
    expect(state.ended(entryId: 8, reason: 4, error: 0), false);
    expect(state.ended(entryId: 8, reason: 4, error: -13), true);
    expect(state.ended(entryId: 8, reason: 4, error: -14), false);
    expect(state.errorCode, -13);
  });

  test('already received termination beats a ready predicate', () async {
    final state = NativeLoadState()..started(7);
    addTearDown(state.dispose);
    state.ended(entryId: 7, reason: 4, error: -13);
    await expectLater(
      waitForNativeState(
        ready: () => true,
        superseded: () => false,
        changes: [state.changes],
        timeout: const Duration(seconds: 1),
        failure: () => state.errorCode,
      ),
      throwsA(-13),
    );
  });

  test(
    'audio output failure wakes readiness with or without error END_FILE',
    () async {
      for (final endsFile in [true, false]) {
        final state = NativeLoadState()..started(7);
        addTearDown(state.dispose);
        final waiting = waitForNativeState(
          ready: () => state.audioOutputFailed,
          superseded: () => false,
          changes: [state.changes],
          timeout: const Duration(seconds: 1),
        );
        if (endsFile) {
          expect(state.ended(entryId: 6, reason: 4, error: -14), false);
          expect(state.audioOutputFailed, false);
          state.ended(entryId: 7, reason: 4, error: -14);
        } else {
          state.audioDeviceUnavailable();
          expect(state.errorCode, isNull);
        }
        await waiting;
      }
      final other = NativeLoadState()..started(8);
      addTearDown(other.dispose);
      other.ended(entryId: 8, reason: 4, error: -17);
      expect(other.audioOutputFailed, false);
    },
  );

  test('superseding wins over a simultaneous terminal failure', () async {
    final state = NativeLoadState()..started(7);
    addTearDown(state.dispose);
    var superseded = false;
    final waiting = waitForNativeSignal(
      signal: Completer<void>().future,
      superseded: () => superseded,
      changes: [state.changes],
      timeout: const Duration(seconds: 1),
      failure: () => state.errorCode,
    );
    superseded = true;
    state.ended(entryId: 7, reason: 4, error: -13);
    await expectLater(waiting, throwsA(isA<SourceSuperseded>()));
  });

  test('late ends after disposal never revive the old failure', () async {
    final state = NativeLoadState()..started(7);
    await state.dispose();
    state.started(8);
    expect(state.ended(entryId: 7, reason: 4, error: -13), false);
    expect(state.ended(entryId: 8, reason: 4, error: -13), false);
    expect(state.errorCode, isNull);
  });
}
