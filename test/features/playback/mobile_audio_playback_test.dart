import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/core/platform/playback_audio_focus.dart';
import 'package:bilisail/core/platform/system_media_controls.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/content_playback.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/playback/presentation/playback_audio_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/system_media_playback_fixture.dart';
import '../../support/video_card_fake_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('full player can restore sound and PiP only shows status', (
    tester,
  ) async {
    final session = _MutedSession();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              PlaybackAudioNotice(session: session),
              PlaybackAudioNotice(
                session: session,
                compact: true,
                interactive: false,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('静音播放'), findsOneWidget);
    expect(find.text('恢复声音'), findsOneWidget);
    await tester.tap(find.text('恢复声音'));
    expect(session.restoreCalls, 1);
  });

  for (final kind in [
    PlaybackMediaKind.liveHls,
    PlaybackMediaKind.liveFlv,
    PlaybackMediaKind.dash,
  ]) {
    group('issue 250 / ${kind.name}', () {
      late StreamController<PlaybackAudioEvent> events;
      late List<bool> activations;
      late bool available;
      late Duration now;
      late _Player player;
      late _Controls controls;
      late PlaybackSession session;
      late int checks;
      late RequestCancellation pending;
      Completer<bool>? probe;
      Completer<bool>? grant;
      setUp(() async {
        events = StreamController.broadcast(sync: true);
        activations = [];
        available = true;
        now = Duration.zero;
        checks = 0;
        probe = grant = null;
        final focus = PlaybackAudioFocus(
          events: events.stream,
          abandonBeforeReclaim: true,
          setActive: (active) async {
            activations.add(active);
            if (active && grant != null) return grant!.future;
            return !active || available;
          },
        );
        player = _Player();
        controls = _Controls();
        final manager = PlaybackManager(
          systemMediaControls: controls,
          createSession: (timer) => PlaybackSession(
            audioFocus: focus,
            startupNow: () => now,
            isRoomLive: (target, token) async {
              checks++;
              pending = token;
              return probe?.future ?? Future.value(true);
            },
            sleepTimer: timer,
            engine: player,
            repository: SystemMediaFixtureRepository(),
            contentRepository: _LiveContent(kind),
            progress: SystemMediaFixtureProgress(),
            accountScope: () => 'guest',
            sessionEpoch: () => 0,
          ),
        );
        addTearDown(events.close);
        addTearDown(manager.close);
        session = manager.acquire('target');
        await manager.updateWorkspace(
          allowConcurrent: false,
          activeTabId: 'target',
        );
      });

      Future<void> open({bool mix = false}) async {
        session.configureSettings(AppSettings(allowAudioMixing: mix));
        if (kind == PlaybackMediaKind.dash) {
          await session.open(systemMediaVideo('video'), systemMediaPart);
        } else {
          await session.open(
            null,
            null,
            target: const LivePlaybackTarget('42'),
          );
        }
        expect(controls.state?.playing, isTrue, reason: session.error);
        await session.setVolume(73);
      }

      Future<void> send(PlaybackAudioEvent event) async {
        events.add(event);
        await Future<void>.delayed(Duration.zero);
      }

      Future<void> interrupt() async {
        available = false;
        await send(PlaybackAudioEvent.interrupt);
        expect(player.snapshot.phase, PlaybackPhase.paused);
        expect(controls.state?.playing, isFalse);
        expect(activations, [true]);
      }

      for (final system in [true, false]) {
        test(
          'denied ${system ? 'PiP' : 'page'} play mutes first and requires explicit sound restoration',
          () async {
            await open();
            final generation = session.sourceGeneration;
            final plays = player.plays;
            player.advance(const Duration(seconds: 8));
            await interrupt();
            if (system) {
              await controls.play();
            } else {
              await session.togglePlaying();
            }
            expect(controls.state?.playing, isTrue);
            expect(player.playedVolumes.last, 0);
            expect(session.temporarilyMuted, isTrue);
            expect(session.commandVolume, 73);
            expect(session.error, isNull);
            await session.restoreAudio();
            expect(player.snapshot.volume, 0);
            available = true;
            await send(PlaybackAudioEvent.resume);
            expect(player.snapshot.volume, 0);
            await session.restoreAudio();
            expect(session.temporarilyMuted, isFalse);
            expect(player.snapshot.volume, 73);
            expect(player.snapshot.position, const Duration(seconds: 8));
            expect(checks, 0);
            expect(player.plays, plays + 1);
            expect(session.sourceGeneration, generation);
            expect(player.opens, 1);
            expect(player.seeks, 0);
          },
        );
      }

      test('a late denial cannot bypass a newer pause', () async {
        await open();
        await interrupt();
        grant = Completer<bool>();
        final play = session.play();
        await Future<void>.delayed(Duration.zero);
        final pause = session.pause();
        grant!.complete(false);
        await Future.wait([play, pause]);
        expect(controls.state?.playing, isFalse);
        expect(player.snapshot.volume, 73);
        expect(session.temporarilyMuted, isFalse);
      });

      for (final manual in [false, true]) {
        test(
          'transient gain resumes only an untouched owner, manual pause=$manual',
          () async {
            await open();
            await interrupt();
            if (manual) await session.pause();
            available = true;
            await send(PlaybackAudioEvent.resume);
            expect(controls.state?.playing, !manual);
            expect(player.snapshot.volume, 73);
            expect(player.opens, 1);
          },
        );
      }

      test('permanent loss needs user input', () async {
        await open();
        await send(PlaybackAudioEvent.stop);
        await send(PlaybackAudioEvent.resume);
        expect(controls.state?.playing, isFalse);
        available = false;
        await session.play();
        expect(session.temporarilyMuted, isTrue);
      });

      test('a muted tab releases focus and keeps its own mute', () async {
        await open();
        await session.toggleMute(tabOnly: true);
        expect(activations, [true, false]);
        available = false;
        await send(PlaybackAudioEvent.interrupt);
        expect(controls.state?.playing, isTrue);
        await session.pause();
        await controls.play();
        expect(activations, [true, false]);
        expect(player.snapshot.volume, 0);
        expect(session.temporarilyMuted, isFalse);
      });

      for (final enabled in [true, false]) {
        test(
          'Android mixing enabled at open=$enabled, disabling requires a new grant',
          () async {
            await open(mix: enabled);
            if (!enabled) {
              session.configureSettings(AppSettings(allowAudioMixing: true));
              await Future<void>.delayed(Duration.zero);
            }
            expect(activations, enabled ? isEmpty : [true, false]);
            expect(controls.state?.playing, isTrue);
            expect(player.opens, 1);
            available = false;
            session.configureSettings(const AppSettings.defaults());
            await Future<void>.delayed(Duration.zero);
            expect(controls.state?.playing, isFalse);
            expect(session.temporarilyMuted, isFalse);
          },
        );
      }

      if (kind == PlaybackMediaKind.dash) return;

      void eof() {
        player.publish(player.snapshot.copyWith(phase: PlaybackPhase.ended));
        expect(controls.state?.id, isNotNull);
        expect(controls.state?.playing, isFalse);
      }

      for (final disconnected in [true, false]) {
        test(
          'manual resume at live edge starts muted from the first frame, EOF=$disconnected',
          () async {
            await open();
            await interrupt();
            final oldId = controls.state!.id;
            if (disconnected) {
              eof();
            } else {
              now = const Duration(seconds: 31);
            }
            await controls.play();
            expect(checks, 1);
            expect(player.opens, 2);
            expect(player.options?.volume, 0);
            expect(player.options?.startPosition, Duration.zero);
            expect(session.commandVolume, 73);
            expect(controls.state?.playing, isTrue);
            await controls.onCommand!(
              SystemMediaCommand(oldId, SystemMediaAction.pause),
            );
            expect(controls.state?.playing, isTrue);
          },
        );
      }

      for (final failed in [false, true]) {
        test(
          'gain checks the room and reopens a lost reader, failure=$failed',
          () async {
            await open();
            await interrupt();
            if (failed) {
              player.publish(
                player.snapshot.copyWith(phase: PlaybackPhase.failed),
              );
              player.errors.add(
                PlayerFailure(
                  PlayerFailureKind.liveReadTerminated,
                  '断流',
                  player.snapshot.generation,
                ),
              );
            } else {
              eof();
            }
            available = true;
            await send(PlaybackAudioEvent.resume);
            expect(checks, 1);
            expect(player.opens, 2);
            expect(controls.state?.playing, isTrue);
            expect(session.temporarilyMuted, isFalse);
          },
        );
      }

      test('confirmed offline removes the media target', () async {
        await open();
        await interrupt();
        eof();
        probe = Completer<bool>()..complete(false);
        await controls.play();
        expect(session.roomOffline, isTrue);
        expect(controls.state, isNull);
        expect(player.opens, 1);
      });

      test('pause cancels an in-flight room probe', () async {
        await open();
        await interrupt();
        eof();
        probe = Completer<bool>();
        final resume = controls.play();
        await Future<void>.delayed(Duration.zero);
        await session.pause();
        expect(pending.isCancelled, isTrue);
        probe!.complete(true);
        await resume;
        expect(player.opens, 1);
        expect(controls.state?.playing, isFalse);
      });
    });
  }
}

class _MutedSession extends Fake implements PlaybackSession {
  int restoreCalls = 0;
  @override
  bool get roomOffline => false;
  @override
  bool get temporarilyMuted => true;
  @override
  String get audioNotice => '音频被占用，正在静音播放';
  @override
  bool get hasPlaybackIntent => true;
  @override
  Future<void> restoreAudio() async {
    restoreCalls++;
  }
}

class _LiveContent extends Fake implements ContentPlaybackRepository {
  _LiveContent(this.kind);
  final PlaybackMediaKind kind;

  @override
  Future<PlaybackMedia> resolve(
    ContentPlaybackTarget target, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => PlaybackMedia(
    video: PlaybackTrack(
      urls: [
        Uri.https(
          'example.test',
          kind == PlaybackMediaKind.liveFlv ? '/live.flv' : '/live.m3u8',
        ),
      ],
      codec: 'avc1',
      bandwidth: 1000,
    ),
    audio: null,
    quality: 80,
    qualities: const [80],
    duration: Duration.zero,
    headers: const {},
    kind: kind,
    liveRoomId: '42',
  );
}

class _Controls extends SystemMediaControls {
  SystemMediaState? state;
  @override
  void publish(SystemMediaState? value) => state = value;
  Future<void> play() async {
    await onCommand!(SystemMediaCommand(state!.id, SystemMediaAction.play));
  }

  @override
  Future<void> close() async {}
}

class _Player extends CardFakeEngine implements AudioGainControl {
  int plays = 0;
  final playedVolumes = <double>[];
  @override
  Future<void> setAudioGain(double gainDb) async {}
  @override
  PlayerCapabilities get capabilities =>
      const PlayerCapabilities(externalAudio: true, externalAudioHeaders: true);
  @override
  Future<void> play() async {
    plays++;
    playedVolumes.add(snapshot.volume);
    publish(
      snapshot.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
    );
  }

  @override
  Future<void> pause() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
  );
  @override
  Future<void> setRate(double rate) async =>
      publish(snapshot.copyWith(rate: rate));
  @override
  Future<void> setVolume(double volume) async =>
      publish(snapshot.copyWith(volume: volume));
}
