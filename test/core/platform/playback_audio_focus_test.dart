import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:bilisail/core/platform/playback_audio_focus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'iOS mixing keeps playback category, activation and interruption hints',
    () async {
      final session = _AudioSession();
      final focus = PlaybackAudioFocus.fromSession(session, android: false);
      final received = <PlaybackAudioEvent>[];
      final listener = received.add;
      await focus.configure(true);
      expect(await focus.acquire(listener), PlaybackAudioAccess.granted);
      expect(
        session.configurations.single.avAudioSessionCategory,
        AVAudioSessionCategory.playback,
      );
      expect(
        session.configurations.single.avAudioSessionMode,
        AVAudioSessionMode.moviePlayback,
      );
      expect(
        session.configurations.single.avAudioSessionCategoryOptions,
        AVAudioSessionCategoryOptions.mixWithOthers,
      );
      expect(session.activations, [true]);
      session.interruptions.add(
        AudioInterruptionEvent(true, AudioInterruptionType.pause),
      );
      session.interruptions.add(
        AudioInterruptionEvent(false, AudioInterruptionType.unknown),
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, [
        PlaybackAudioEvent.interrupt,
        PlaybackAudioEvent.endWithoutResume,
      ]);
      await focus.configure(false);
      expect(
        session.configurations.last.avAudioSessionCategoryOptions,
        AVAudioSessionCategoryOptions.none,
      );
      await focus.release(listener);
      await session.interruptions.close();
      await session.noisy.close();
    },
  );

  test(
    'iOS insufficient priority is distinct from an unrelated plugin failure',
    () async {
      for (final code in ['561017449', '560557684', '500']) {
        final focus = PlaybackAudioFocus(
          events: const Stream.empty(),
          setActive: (active) async {
            if (active) throw PlatformException(code: code);
            return true;
          },
        );
        final listener = <PlaybackAudioEvent>[].add;
        expect(
          await focus.acquire(listener),
          code == '500'
              ? PlaybackAudioAccess.unavailable
              : PlaybackAudioAccess.denied,
        );
        await focus.release(listener);
      }
    },
  );

  test(
    'Android mixing watches calls and noisy routes until the last owner leaves',
    () async {
      const channel = MethodChannel('test/playback_audio');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'watch' ? false : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> send(String method, [bool? arg]) async {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, arg)),
          (_) {},
        );
      }

      final activations = <bool>[];
      final focus = PlaybackAudioFocus(
        events: const Stream.empty(),
        setActive: (active) async {
          activations.add(active);
          return true;
        },
        abandonBeforeReclaim: true,
        androidMonitor: channel,
      );
      final received = <PlaybackAudioEvent>[];
      final first = received.add;
      final other = <PlaybackAudioEvent>[].add;
      await focus.configure(true);
      expect(await focus.acquire(first), PlaybackAudioAccess.granted);
      expect(await focus.acquire(other), PlaybackAudioAccess.granted);
      await send('call', true);
      expect(await focus.acquire(first), PlaybackAudioAccess.interrupted);
      await focus.release(other);
      expect(calls, ['watch']);
      await send('call', false);
      await send('noisy');
      expect(received, [
        PlaybackAudioEvent.interrupt,
        PlaybackAudioEvent.resume,
        PlaybackAudioEvent.stop,
      ]);
      await focus.release(first);
      expect(calls, ['watch', 'stop']);
      expect(activations, isEmpty);
    },
  );

  for (final android in [false, true]) {
    test(
      'OS interruption mapping and headphone removal, android=$android',
      () async {
        final session = _AudioSession();
        final focus = PlaybackAudioFocus.fromSession(session, android: android);
        final received = <PlaybackAudioEvent>[];
        final listener = received.add;
        expect(await focus.request(listener), isTrue);
        expect(
          session.fallback.avAudioSessionCategory,
          AVAudioSessionCategory.playback,
        );
        expect(
          session.fallback.avAudioSessionMode,
          android
              ? AVAudioSessionMode.defaultMode
              : AVAudioSessionMode.moviePlayback,
        );
        for (final (begin, type) in [
          (true, AudioInterruptionType.unknown),
          (false, AudioInterruptionType.pause),
          (true, AudioInterruptionType.pause),
          (false, AudioInterruptionType.unknown),
          (true, AudioInterruptionType.duck),
          (false, AudioInterruptionType.duck),
        ]) {
          session.interruptions.add(AudioInterruptionEvent(begin, type));
        }
        session.noisy.add(null);
        await Future<void>.delayed(Duration.zero);
        expect(received, [
          android ? PlaybackAudioEvent.stop : PlaybackAudioEvent.interrupt,
          PlaybackAudioEvent.resume,
          PlaybackAudioEvent.interrupt,
          PlaybackAudioEvent.endWithoutResume,
          PlaybackAudioEvent.duck,
          PlaybackAudioEvent.unduck,
          PlaybackAudioEvent.stop,
        ]);
        await focus.release(listener);
        expect(session.activations, [true, false]);
        expect(session.interruptions.hasListener, isFalse);
        expect(session.noisy.hasListener, isFalse);
        await session.interruptions.close();
        await session.noisy.close();
      },
    );
  }

  test('loss during activation invalidates a late grant', () async {
    final events = StreamController<PlaybackAudioEvent>.broadcast(sync: true);
    final started = Completer<void>();
    final grant = Completer<bool>();
    final focus = PlaybackAudioFocus(
      events: events.stream,
      setActive: (active) async {
        if (!active) return true;
        started.complete();
        return grant.future;
      },
    );
    final listener = <PlaybackAudioEvent>[].add;
    final pending = focus.request(listener);
    await started.future;
    events.add(PlaybackAudioEvent.interrupt);
    grant.complete(true);
    expect(await pending, isFalse);
    await focus.release(listener);
    await events.close();
  });
}

class _AudioSession extends Fake implements AudioSession {
  final interruptions = StreamController<AudioInterruptionEvent>.broadcast(
    sync: true,
  );
  final noisy = StreamController<void>.broadcast(sync: true);
  final activations = <bool>[];
  late AudioSessionConfiguration fallback;
  final configurations = <AudioSessionConfiguration>[];
  @override
  Future<void> configure(AudioSessionConfiguration configuration) async {
    configurations.add(configuration);
  }

  @override
  Stream<AudioInterruptionEvent> get interruptionEventStream =>
      interruptions.stream;
  @override
  Stream<void> get becomingNoisyEventStream => noisy.stream;
  @override
  Future<bool> setActive(
    bool active, {
    AVAudioSessionSetActiveOptions? avAudioSessionSetActiveOptions,
    AndroidAudioFocusGainType? androidAudioFocusGainType,
    AndroidAudioAttributes? androidAudioAttributes,
    bool? androidWillPauseWhenDucked,
    AudioSessionConfiguration fallbackConfiguration =
        const AudioSessionConfiguration.music(),
  }) async {
    fallback = fallbackConfiguration;
    activations.add(active);
    return true;
  }
}
