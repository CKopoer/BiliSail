import 'dart:async';
import 'dart:collection';
import 'dart:ffi';
import 'dart:isolate';

import 'package:bili_player/src/native_load_observer.dart';
import 'package:bili_player/src/native_readiness.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;

void main() {
  group('weak client event reader', () {
    const seek = mpv.mpv_event_id.MPV_EVENT_SEEK;
    const restart = mpv.mpv_event_id.MPV_EVENT_PLAYBACK_RESTART;
    late _EventQueue api;
    late StreamIterator<Object?> messages;
    late Future<void> worker;
    late SendPort stop;

    Future<Object?> receive() async {
      expect(
        await messages.moveNext().timeout(const Duration(seconds: 2)),
        isTrue,
      );
      return messages.current;
    }

    setUp(() async {
      api = _EventQueue()..pending.add(seek);
      final target = ReceivePort();
      messages = StreamIterator<Object?>(target);
      worker = readNativeLoadEvents(
        api,
        api.handle,
        target.sendPort,
        windowsLayerHdrHint: false,
      );
      stop = await receive() as SendPort;
      addTearDown(() async {
        stop.send(null);
        await worker.timeout(const Duration(seconds: 2));
        await messages.cancel();
        target.close();
        calloc.free(api.event);
      });
      // The initial event predates callback registration.
      expect(await receive(), seek);
    });

    test('resumes a failed preloaded hook before delivering restart', () async {
      final hook = calloc<mpv.mpv_event_hook>();
      addTearDown(() => calloc.free(hook));
      hook.ref.id = 77;
      api.event.ref
        ..data = hook.cast()
        ..reply_userdata = 4;
      api.pending.addAll([mpv.mpv_event_id.MPV_EVENT_HOOK, restart]);
      api.wakeup!(nullptr);
      expect(await receive(), restart);
      expect(api.hookReads, ['track-list/count']);
      expect(api.continued, [77]);
    });

    test(
      'one wakeup drains multiple batches in order without blocking',
      () async {
        final burst = [
          for (var i = 0; i < 80; i++) ...[restart, seek],
        ];
        api.pending.addAll(burst);
        api.wakeup!(nullptr);
        for (final id in burst) {
          expect(await receive(), id);
        }
        expect(api.timeouts, everyElement(0));
        expect(api.pending, isEmpty);
      },
    );

    test('idle reader stops without polling or another wakeup', () async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(api.timeouts, [0, 0]); // One event, then MPV_EVENT_NONE.
      stop.send(null);
      await worker.timeout(const Duration(seconds: 2));
      expect(api.wakeup, isNull);
      expect(api.timeouts, hasLength(2));
    });

    test('a wakeup queued during stop cannot read the closed client', () async {
      stop.send(null);
      api.wakeup!(nullptr);
      await worker.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(api.wakeup, isNull);
      expect(api.timeouts, hasLength(2));
    });

    test('shutdown unregisters the callback and ends the drain', () async {
      api.pending.addAll([mpv.mpv_event_id.MPV_EVENT_SHUTDOWN, restart]);
      api.wakeup!(nullptr);
      await worker.timeout(const Duration(seconds: 2));
      expect(api.wakeup, isNull);
      expect(api.pending, [restart]);
    });
  });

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

final class _EventQueue implements mpv.MPV {
  final event = calloc<mpv.mpv_event>();
  Pointer<mpv.mpv_handle> get handle => event.cast();
  final pending = Queue<int>();
  final timeouts = <double>[];
  void Function(Pointer<Void>)? wakeup;

  @override
  // Match the generated libmpv binding.
  // ignore: non_constant_identifier_names
  void mpv_set_wakeup_callback(
    Pointer<mpv.mpv_handle> ctx,
    Pointer<NativeFunction<Void Function(Pointer<Void>)>> callback,
    Pointer<Void> data,
  ) {
    expect(ctx, handle);
    wakeup = callback == nullptr
        ? null
        : callback.asFunction<void Function(Pointer<Void>)>();
  }

  @override
  // ignore: non_constant_identifier_names
  Pointer<mpv.mpv_event> mpv_wait_event(
    Pointer<mpv.mpv_handle> ctx,
    double timeout,
  ) {
    expect(ctx, handle);
    timeouts.add(timeout);
    event.ref.event_id = pending.isEmpty
        ? mpv.mpv_event_id.MPV_EVENT_NONE
        : pending.removeFirst();
    return event;
  }

  final hookReads = <String>[];
  final continued = <int>[];

  @override
  // ignore: non_constant_identifier_names
  Pointer<Int8> mpv_get_property_string(
    Pointer<mpv.mpv_handle> ctx,
    Pointer<Int8> name,
  ) {
    hookReads.add(name.cast<Utf8>().toDartString());
    throw StateError('property unavailable');
  }

  @override
  // ignore: non_constant_identifier_names
  int mpv_hook_continue(Pointer<mpv.mpv_handle> ctx, int id) {
    expect(ctx, handle);
    continued.add(id);
    return 0;
  }

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}
