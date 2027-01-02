import 'dart:async';

import 'package:bilisail/domain/recommendation_playback_context.dart';

import 'package:bili_danmaku/bili_danmaku.dart';

import 'package:bilisail/domain/playback_rates.dart';
import 'package:bilisail/domain/playback_network.dart';
import 'package:bilisail/domain/media_cdn.dart';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:bilisail/domain/audio_normalization.dart';
import 'package:bilisail/core/input/input_stroke.dart';
import 'package:bilisail/core/logging/playback_diagnostic_log.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/playback/application/playback_shortcut_controller.dart';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/application/vod_route_health.dart';
import 'package:bilisail/features/playback/application/featured_prepared_engine.dart';
import 'package:bilisail/features/playback/application/card_preview_playback.dart';
import 'package:bilisail/features/playback/application/playback_listening_mode.dart';
import 'package:bilisail/features/playback/application/playback_startup_diagnostics.dart';
import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/application/playback_rate_memory.dart';
import 'package:bilisail/features/playback/application/playback_volume_memory.dart';
import 'package:bilisail/features/video/application/watch_later_queue_playback.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/playback/domain/high_energy_trend.dart';
import 'package:bilisail/features/playback/domain/content_playback.dart';
import 'package:bilisail/features/playback/domain/sponsor_repository.dart';
import 'package:bilisail/features/playback/domain/playback_history_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/video_card_fake_engine.dart';

void main() {
  group('network quality', () {
    late ValueNotifier<PlaybackNetwork> network;
    late _FakeRepository repository;
    late _FakeContentRepository content;
    late _FakeEngine engine;
    late PlaybackSession session;
    final owner = Object();

    setUp(() {
      network = ValueNotifier(PlaybackNetwork.wifi);
      repository = _FakeRepository(autoResolve: true);
      content = _FakeContentRepository();
      engine = _FakeEngine();
      session =
          PlaybackSession(
              engine: engine,
              playbackNetwork: network,
              repository: repository,
              contentRepository: content,
              progress: _FakeProgress(),
              accountScope: () => 'guest',
              featuredStandby: FeaturedPreparedEngine(
                createEngine: () => _FakeEngine(),
              ),
              resolveFeatured: repository.resolve,
            )
            ..attach(owner)
            ..configureSettings(
              AppSettings(
                preferredMobileQuality: 64,
                preferredMobileLiveQuality: 0,
              ),
            );
      addTearDown(network.dispose);
      addTearDown(session.close);
    });

    test(
      'anime defaults, per-item override, live isolation and global toggles',
      () async {
        await session.activate(owner, _detail('11'), _part('11'));
        expect(session.videoEnhancements, noVideoEnhancements);
        final settings = AppSettings(
          superResolution: SuperResolution.quality,
          frameInterpolation: true,
        );
        session.configureSettings(settings);
        expect(session.videoEnhancements.superResolution, SuperResolution.off);
        expect(session.videoEnhancements.interpolation, isTrue);
        session.setCurrentSuperResolution(SuperResolution.efficiency);
        expect(
          session.videoEnhancements.superResolution,
          SuperResolution.efficiency,
        );
        expect(engine.sources, hasLength(1));
        await session.retry();
        expect(
          session.videoEnhancements.superResolution,
          SuperResolution.efficiency,
        );
        await session.open(
          null,
          null,
          target: const PgcPlaybackTarget('4', isAnimation: true),
        );
        expect(
          session.videoEnhancements.superResolution,
          SuperResolution.quality,
        );
        session.setCurrentSuperResolution(SuperResolution.off);
        expect(session.videoEnhancements.superResolution, SuperResolution.off);
        await session.open(null, null, target: const PgcPlaybackTarget('5'));
        expect(session.videoEnhancements.superResolution, SuperResolution.off);
        session.configureSettings(
          settings.copyWith(animeOnlySuperResolution: false),
        );
        expect(
          session.videoEnhancements.superResolution,
          SuperResolution.quality,
        );
        await session.open(null, null, target: const LivePlaybackTarget('2'));
        expect(session.videoEnhancements, noVideoEnhancements);
        session.setCurrentSuperResolution(SuperResolution.efficiency);
        expect(session.videoEnhancements, noVideoEnhancements);
      },
    );

    test('handover leaves playback alone, reselects defaults and retains manual choices', () async {
      await session.activate(owner, _detail('11'), _part('11'));
      network.value = PlaybackNetwork.mobile;
      expect(engine.sources, hasLength(1));
      expect(session.mobileDowngrade, 64);
      expect(session.requestedQuality, 80);
      await session.retry();
      expect(session.requestedQuality, 80);
      await session.activate(owner, _detail('22'), _part('22'));
      expect(session.requestedQuality, 64);
      await session.changeQuality(80);
      await session.activate(owner, _detail('22'), _part('23'));
      expect(session.requestedQuality, 80);
      await session.activate(owner, _detail('11'), _part('11'));
      expect(session.requestedQuality, 64);
      await session.activate(owner, _detail('22'), _part('22'));
      expect(session.requestedQuality, 80);
      network.value = PlaybackNetwork.wifi;
      await session.activate(owner, _detail('33'), _part('33'));
      expect(session.requestedQuality, 80);
    });

    test('default follows the new path if playurl is still pending', () async {
      repository.autoResolve = false;
      final pending = session.open(_detail('11'), _part('11'));
      await _flush();
      network.value = PlaybackNetwork.mobile;
      repository.autoResolve = true;
      repository.completeResolve('11');
      await pending;
      expect(repository.qualities, [80, 64]);
      expect(engine.sources, hasLength(1));
      expect(session.media?.quality, 64);
    });

    test(
      'live auto remains zero, PGC follows network, local media is excluded',
      () async {
        await session.activate(
          owner,
          null,
          null,
          target: const LivePlaybackTarget('1'),
        );
        expect(content.qualities, [10000]);
        network.value = PlaybackNetwork.mobile;
        expect(session.mobileDowngrade, isNull);
        await session.activate(
          owner,
          null,
          null,
          target: const LivePlaybackTarget('2'),
        );
        expect(content.qualities.last, 0);
        expect(session.media?.quality, 400);
        await session.activate(
          owner,
          null,
          null,
          target: const PgcPlaybackTarget('3'),
        );
        expect(content.qualities.last, 64);
        network.value = PlaybackNetwork.unknown;
        await session.open(null, null, target: const PgcPlaybackTarget('4'));
        expect(content.qualities.last, 64);
        network.value = PlaybackNetwork.wired;
        await session.open(null, null, target: const PgcPlaybackTarget('5'));
        expect(content.qualities.last, 80);
        network.value = PlaybackNetwork.mobile;
        await session.open(
          null,
          null,
          target: const OfflinePlaybackTarget('6'),
        );
        expect(content.qualities.last, 80);
        expect(session.networkInfo, isNull);
      },
    );

    test('featured abandons the previous network standby without reopening foreground', () async {
      final a = _detail('11'), b = _detail('22');
      session.setFeaturedNeighbor(
        owner,
        (a.summary.id, '11'),
        (b.summary.id, '22'),
      );
      await session.open(a, a.parts.single, desiredPlaying: true);
      await _flush();
      expect(repository.qualities, [80, 80]);
      final old = repository.resolveCancellations['22'];
      network.value = PlaybackNetwork.mobile;
      await _flush();
      expect(old?.isCancelled, isTrue);
      expect(repository.qualities, [80, 80, 64]);
      expect(engine.sources, hasLength(1));
    });

    test(
      'changing mobile traffic policy only replaces the featured standby',
      () async {
        network.value = PlaybackNetwork.mobile;
        final a = _detail('11'), b = _detail('22');
        session.setFeaturedNeighbor(
          owner,
          (a.summary.id, '11'),
          (b.summary.id, '22'),
        );
        await session.open(a, a.parts.single, desiredPlaying: true);
        await _flush();
        final old = repository.resolveCancellations['22'];
        session.configureSettings(
          AppSettings(
            preferredMobileQuality: 64,
            preferredMobileLiveQuality: 0,
            directedTrafficEnabled: true,
          ),
        );
        await _flush();
        expect(old?.isCancelled, isTrue);
        expect(repository.qualities, [64, 64, 64]);
        expect(engine.sources, hasLength(1));
      },
    );

    test(
      'TF route reports the selected fallback and preserves expiry',
      () async {
        final expiry = DateTime.utc(2100);
        final original = Uri.https(
          'edge.mcdn.bilivideo.cn:4483',
          '/v1/resource/file.m4s',
          {'deadline': (expiry.millisecondsSinceEpoch ~/ 1000).toString()},
        );
        final track = PlaybackTrack.online(
          urls: [original],
          preference: AppSettings(directedTrafficEnabled: true)
              .mediaCdnFor(PlaybackNetwork.mobile),
          codec: 'avc1',
          bandwidth: 1,
        );
        final route = (video: track.urls.first, audio: null);
        expect(
          vodRouteNeedsRefresh(
            route,
            expiry.subtract(const Duration(seconds: 60)),
          ),
          isTrue,
        );
        expect(
          vodRouteNeedsRefresh(
            route,
            expiry.subtract(const Duration(seconds: 61)),
          ),
          isFalse,
        );
        final base = _media('11', 64, const Duration(minutes: 1));
        repository.resolvedMedia = PlaybackMedia(
          video: track,
          audio: base.audio,
          quality: 64,
          qualities: [64],
          duration: base.duration,
          headers: base.headers,
        );
        network.value = PlaybackNetwork.mobile;
        await session.open(_detail('11'), _part('11'));
        expect(session.networkInfo?.video, 'B站 TF 代理');
        expect(session.auxiliaryMessage, isNull);
        engine.nextOpenFailure = PlayerFailureKind.networkRejected;
        await session.open(_detail('22'), _part('22'));
        expect(engine.openedUris.last, original);
        expect(session.networkInfo?.video, '普通线路（已回退）');
        expect(session.auxiliaryMessage, '已切回普通线路，可能消耗通用流量');
      },
    );

    test(
      'displays selected track markers, never just the candidate list',
      () async {
        final tf = Uri.https('upos-tf-all-hw.bilivideo.com', '/upgcxcode/file');
        final original = Uri.https(
          'upos-sz-mirrorcos.bilivideo.com',
          '/upgcxcode/file',
        );
        final track = PlaybackTrack.online(
          urls: [original],
          preference: MediaCdnPreference.tfHw,
          codec: 'avc1',
          bandwidth: 1,
        );
        expect(track.urls, [tf, original]);
        expect(track.routeLabel(track.urls.first), 'TF 地址（手动镜像）');
        expect(track.routeLabel(original), '未识别到 TF 标记');
        expect(
          track.routeLabel(
            Uri.https('upos-tf-all-hw.bilivideo.com.example', '/'),
          ),
          '未识别到 TF 标记',
        );
        final base = _media('11', 80, const Duration(minutes: 1));
        repository.resolvedMedia = PlaybackMedia(
          video: track,
          audio: base.audio,
          quality: 80,
          qualities: [80],
          duration: base.duration,
          headers: base.headers,
        );
        await session.open(_detail('11'), _part('11'));
        expect(session.networkInfo?.video, 'TF 地址（手动镜像）');
        expect(session.networkInfo?.audio, '未识别到 TF 标记');
        network.value = PlaybackNetwork.mobile;
        expect(session.networkInfo?.path, PlaybackNetwork.mobile);
        expect(engine.sources, hasLength(1));
        engine.nextOpenFailure = PlayerFailureKind.networkOpen;
        await session.open(_detail('22'), _part('22'));
        expect(engine.openedUris.last, original);
        expect(session.networkInfo?.video, '未识别到 TF 标记');
      },
    );
  });
  testWidgets(
    'pinning the active live line during a scheduled retry keeps that line',
    (tester) async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: _FakeContentRepository()..liveLineCount = 2,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      final first = engine.openedUris.single;
      for (var attempt = 0; attempt < 2; attempt++) {
        engine._failures.add(
          PlayerFailure(
            PlayerFailureKind.liveReadTerminated,
            'EOF',
            engine.currentSnapshot.generation,
          ),
        );
        if (attempt == 1) {
          await session.changeLiveLine(0);
          expect(engine.cacheRecoveryDisabled, true);
          expect(engine.sources.length, 2);
        }
        await tester.pump(const Duration(seconds: 3));
      }
      expect(engine.openedUris, [first, first, first]);
      expect(engine.openOptions.last.hasNetworkAlternative, false);
    },
  );
  testWidgets(
    'live cache underruns switch once and keep the backup on subsequent disconnects',
    (tester) async {
      final content = _FakeContentRepository()..liveLineCount = 2;
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      final backup = session.media!.video.urls[1];
      expect(engine.openOptions.last.hasNetworkAlternative, true);
      for (final kind in [
        PlayerFailureKind.cacheUnderrun,
        PlayerFailureKind.networkRead,
      ]) {
        engine._failures.add(
          PlayerFailure(kind, 'read', engine.currentSnapshot.generation),
        );
        await tester.pump(Duration.zero);
        expect(session.liveLine, 1);
        expect(engine.openedUris.last, backup);
        expect(engine.openOptions.last.hasNetworkAlternative, false);
      }
      expect(content.targets.length, 1);
    },
  );
  testWidgets(
    'automatic live reconnect stays on the selected stream then rotates returned lines',
    (tester) async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 3;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        isRoomLive: (_, _) async => true,
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      final urls = session.media!.video.urls;
      for (final index in [0, 1, 2]) {
        engine._failures.add(
          PlayerFailure(
            PlayerFailureKind.liveReadTerminated,
            'EOF',
            engine.currentSnapshot.generation,
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        expect(session.liveLine, index);
        expect(engine.openedUris.last, urls[index]);
      }
      expect(engine.openOptions.last.hasNetworkAlternative, false);
      engine._failures.add(
        PlayerFailure(
          PlayerFailureKind.networkRead,
          'read',
          engine.currentSnapshot.generation,
        ),
      );
      await tester.pump(const Duration(seconds: 4));
      expect(engine.sources.length, 4);
      expect(content.targets.length, 1);
    },
  );

  for (final switchNetwork in [true, false]) {
    testWidgets(
      'passive route observation discards late network identity: $switchNetwork',
      (tester) async {
        final engine = _FakeEngine();
        final network = ValueNotifier(PlaybackNetwork.wifi);
        addTearDown(network.dispose);
        final fingerprint = Completer<int?>();
        var queries = 0;
        final health = VodRouteHealth(
          readNetwork: () {
            queries++;
            return fingerprint.future;
          },
        );
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true)
            ..resolvedMedia = _backupMedia(),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          playbackNetwork: network,
          vodRouteHealth: health,
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'), desiredPlaying: true);
        expect(queries, 0);
        for (var i = 1; i <= 20; i++) {
          engine.emit(
            engine.currentSnapshot.copyWith(
              position: Duration(seconds: i),
              buffered: Duration(seconds: 16 + i),
            ),
          );
        }
        expect(queries, 1);
        if (switchNetwork) network.value = PlaybackNetwork.mobile;
        fingerprint.complete(7);
        await tester.pump();
        expect(health.hasObservations, !switchNetwork);
        expect(engine.sources, hasLength(1));
      },
    );
  }
  testWidgets('audio starvation keeps video and waits for stable 2x progress', (
    tester,
  ) async {
    final engine = _FakeEngine(openBufferAhead: Duration.zero);
    final media = _backupMedia();
    final health = VodRouteHealth(readNetwork: () async => 7);
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true)..resolvedMedia = media,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      vodRouteHealth: health,
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'), desiredPlaying: true);
    engine.emit(
      engine.currentSnapshot.copyWith(
        position: const Duration(seconds: 10),
        rate: 2,
      ),
    );
    engine._failures.add(
      PlayerFailure(
        PlayerFailureKind.cacheUnderrun,
        'audio',
        engine.currentSnapshot.generation,
        starvedTrack: StarvedTrack.audio,
      ),
    );
    await tester.pump(Duration.zero);
    final pair = engine.sources.last as DashPairSource;
    expect(pair.video.uri, media.video.urls.first);
    expect(pair.audio?.uri, media.audio!.urls[1]);
    for (var i = 11; i <= 20; i++) {
      engine.emit(
        engine.currentSnapshot.copyWith(position: Duration(seconds: i)),
      );
      if (i < 18) expect(health.hasObservations, false);
    }
    expect(health.hasObservations, true);
  });
  testWidgets(
    'successful VOD underrun recovery scopes the next automatic open',
    (tester) async {
      final engine = _FakeEngine();
      final media = _backupMedia();
      final repository = _FakeRepository(autoResolve: true)
        ..resolvedMedia = media;
      var network = 1;
      var elapsed = Duration.zero;
      var lookups = 0;
      final health = VodRouteHealth(
        readNetwork: () async {
          lookups++;
          return network;
        },
        now: () => elapsed,
      );
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        vodRouteHealth: health,
      );
      addTearDown(session.close);
      Future<void> open(String id) =>
          session.open(_detail(id), _part(id), desiredPlaying: true);
      await open('one');
      expect(lookups, 0);
      engine.emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(seconds: 25),
          rate: 2,
        ),
      );
      engine._failures.add(
        PlayerFailure(
          PlayerFailureKind.cacheUnderrun,
          'slow',
          engine.currentSnapshot.generation,
        ),
      );
      expect(session.isRecovering, true);
      await tester.pump(Duration.zero);
      expect(engine.openedUris, [media.video.urls[0], media.video.urls[1]]);
      expect(
        engine.openOptions.last.startPosition,
        const Duration(seconds: 25),
      );
      expect(engine.openOptions.last.rate, 2);
      expect(engine.openOptions.last.retainPresentation, true);
      expect(engine.openOptions.last.hasNetworkAlternative, false);
      expect(repository.qualities.length, 1);
      expect(health.hasObservations, false);
      for (var i = 26; i <= 31; i++) {
        engine.emit(
          engine.currentSnapshot.copyWith(position: Duration(seconds: i)),
        );
      }
      expect(health.hasObservations, true);
      await open('two');
      expect(engine.openedUris.last, media.video.urls[1]);
      network++;
      await open('three');
      expect(engine.openedUris.last, media.video.urls.first);
      network--;
      session.configureSettings(
        AppSettings(mediaCdn: MediaCdnPreference.regular),
      );
      await open('four');
      expect(engine.openedUris.last, media.video.urls.first);
      session.configureSettings(const AppSettings.defaults());
      elapsed = const Duration(seconds: 60);
      await open('five');
      expect(engine.openedUris.last, media.video.urls.first);
    },
  );
  for (final swipe in [false, true]) {
    test(
      'featured standby waits for foreground buffer or an actual swipe (swipe=$swipe)',
      () async {
        final primary = _FakeEngine(openBufferAhead: Duration.zero);
        final spare = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true);
        final session = PlaybackSession(
          engine: primary,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
          resolveFeatured: repository.resolve,
        );
        addTearDown(session.close);
        final owner = Object();
        final a = _detail('11'), b = _detail('22');
        final next = (b.summary.id, '22');
        session.setFeaturedNeighbor(owner, (a.summary.id, '11'), next);
        await session.open(a, a.parts.single, desiredPlaying: true, rate: 2);
        primary.emit(
          primary.currentSnapshot.copyWith(
            position: const Duration(seconds: 3),
            buffered: const Duration(seconds: 12),
          ),
        );
        await _flush();
        expect(spare.sources, isEmpty);
        if (swipe) {
          session.setFeaturedSwipePreview(owner, next);
        } else {
          primary.emit(
            primary.currentSnapshot.copyWith(
              buffered: const Duration(seconds: 13),
              isBuffering: true,
            ),
          );
          await _flush();
          expect(spare.sources, isEmpty);
          primary.emit(primary.currentSnapshot.copyWith(isBuffering: false));
        }
        await _flush();
        expect(spare.sources, hasLength(1));
        expect(spare.currentSnapshot.volume, 0);
      },
    );
  }

  group('featured foreground priority', () {
    final owner = Object(), panel = Object();
    final a = _detail('11'), b = _detail('22');
    final next = (b.summary.id, '22');
    late PlaybackSession session;
    late _FakeEngine primary;
    late List<_FakeEngine> spares;
    late Duration now;
    Completer<void>? openGate;

    setUp(() async {
      now = Duration.zero;
      openGate = null;
      spares = [];
      primary = _FakeEngine(openBufferAhead: Duration.zero);
      final repo = _FakeRepository(autoResolve: true);
      session = PlaybackSession(
        engine: primary,
        repository: repo,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        startupNow: () => now,
        featuredStandby: FeaturedPreparedEngine(
          createEngine: () {
            final spare = _FakeEngine()..nextOpen = openGate;
            spares.add(spare);
            return spare;
          },
        ),
        resolveFeatured: repo.resolve,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(defaultPlaybackRate: 3));
      session.attach(panel);
      session.setFeaturedNeighbor(owner, (a.summary.id, '11'), next);
      await session.activate(panel, a, a.parts.single, featured: true);
      await _flush();
    });

    Future<void> sample(
      int elapsed,
      int position,
      int buffered, {
      bool buffering = false,
      bool seeking = false,
    }) async {
      now = Duration(milliseconds: elapsed);
      primary.emit(
        primary.currentSnapshot.copyWith(
          position: Duration(milliseconds: position),
          buffered: Duration(milliseconds: buffered),
          isBuffering: buffering,
          isSeeking: seeking,
        ),
      );
      await _flush();
    }

    test(
      'a growing reserve starts early at 3x without altering the foreground',
      () async {
        await sample(300, 900, 12000);
        expect(spares, isEmpty);
        await sample(500, 1500, 13000);
        expect(spares.single.openOptions.single.rate, 3);
        expect(spares.single.currentSnapshot.volume, 0);
        expect(primary.currentSnapshot.phase, PlaybackPhase.playing);
        expect(primary.pauseCount, 0);
        expect(primary.seekTargets, isEmpty);
        expect(primary.sources, hasLength(1));
      },
    );

    test(
      'low, slow, seeking or buffering foreground keeps its normal reserve',
      () async {
        await sample(500, 1500, 10000);
        expect(spares, isEmpty);
        await sample(600, 1800, 13000, seeking: true);
        await sample(700, 2100, 13000);
        await sample(1200, 3600, 14500);
        expect(spares, isEmpty);
        await sample(1400, 4200, 20200, buffering: true);
        expect(spares, isEmpty);
        await sample(1500, 4500, 19500);
        expect(spares, hasLength(1));
        await sample(2000, 5000, 5000, buffering: true);
        expect(spares.single.disposed, isFalse);
      },
    );

    test(
      'underrun releases a pending standby and retries only after recovery',
      () async {
        final gate = openGate = Completer<void>();
        await sample(500, 1500, 13000);
        expect(spares.single.sources, hasLength(1));
        await sample(1000, 3000, 3000, buffering: true);
        expect(spares.single.disposed, isTrue);
        gate.complete();
        openGate = null;
        await sample(1500, 4500, 8000);
        expect(spares, hasLength(1));
        await sample(2000, 6000, 21000);
        expect(spares, hasLength(2));
        expect(primary.sources, hasLength(1));
        expect(primary.pauseCount, 0);
      },
    );

    test('slow standby rate changes never block foreground commands', () async {
      await sample(500, 1500, 18000);
      final spare = spares.single;
      final gate = spare.nextRate = Completer<void>();
      await session.setRate(2);
      await session.setRate(1.5);
      expect(primary.currentSnapshot.rate, 1.5);
      expect(primary.pauseCount, 0);
      expect(spare.rateCalls, [2]);
      session.setFeaturedNeighbor(owner, next, null);
      final handoff = session.activate(
        panel,
        b,
        b.parts.single,
        featured: true,
      );
      await _flush();
      expect(session.engine, same(primary));
      gate.complete();
      await handoff;
      expect(session.engine, same(spare));
      expect(spare.rateCalls, [2, 1.5]);
      expect(spare.openOptions, hasLength(1));
      expect(session.snapshots.value.rate, 1.5);
    });

    for (final opening in [false, true]) {
      test(
        'speed changes preserve the standby and temporary holds stay local (opening=$opening)',
        () async {
          if (opening) openGate = Completer<void>();
          await sample(500, 1500, 18000);
          final spare = spares.single;
          await session.beginTemporaryRate(4);
          await session.endTemporaryRate();
          expect(spare.rateCalls, isEmpty);
          await session.setRate(2);
          openGate?.complete();
          await _flush();
          expect(spare.currentSnapshot.rate, 2);
          expect(spare.currentSnapshot.volume, 0);
          session.setFeaturedNeighbor(owner, next, null);
          await session.activate(panel, b, b.parts.single, featured: true);
          expect(session.engine, same(spare));
          expect(spare.openOptions, hasLength(1));
          expect(spare.seekTargets, isEmpty);
          expect(session.snapshots.value.rate, 2);
        },
      );
    }
  });

  group('featured route recovery', () {
    final owner = Object();
    final a = _detail('11'), b = _detail('22');
    final next = (b.summary.id, '22');
    final media = _backupMedia();
    late _FakeEngine primary, spare;
    late _FakeRepository repository;
    late PlaybackSession session;
    late VodRouteHealth health;
    late List<OpenedPlaybackRoute> opened;
    late List<_FakeEngine> spares;
    late int epoch;

    setUp(() {
      primary = _FakeEngine();
      spare = _FakeEngine();
      spares = [];
      opened = [];
      epoch = 0;
      repository = _FakeRepository(autoResolve: true)..resolvedMedia = media;
      health = VodRouteHealth(readNetwork: () async => 1);
      session = PlaybackSession(
        engine: primary,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        sessionEpoch: () => epoch,
        vodRouteHealth: health,
        onRouteOpened: (_, route) => opened.add(route),
        featuredStandby: FeaturedPreparedEngine(
          createEngine: () {
            spares.add(spares.isEmpty ? spare : _FakeEngine());
            return spares.last;
          },
        ),
        resolveFeatured: repository.resolve,
      );
      addTearDown(session.close);
    });

    Future<void> prepare() async {
      session.setFeaturedNeighbor(owner, (a.summary.id, '11'), next);
      await session.open(a, a.parts.single, desiredPlaying: true);
      await _flush();
    }

    Future<void> select() async {
      session.setFeaturedNeighbor(owner, next, null);
      await session.open(b, b.parts.single, desiredPlaying: true);
    }

    test(
      'opens the backup once and adopts it without disturbing playback',
      () async {
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        // Native open publishes the same failure before its Future throws.
        spare.onOpenFailure = () => spare._failures.add(
          PlayerFailure(
            PlayerFailureKind.networkOpen,
            'open',
            spare.currentSnapshot.generation,
          ),
        );
        await prepare();
        expect(spare.openedUris, media.video.urls.take(2));
        expect(
          (spare.sources.last as DashPairSource).audio?.uri,
          media.audio!.urls[1],
        );
        expect(spare.openOptions.map((o) => o.hasNetworkAlternative), [
          true,
          false,
        ]);
        expect(
          spare.openOptions.every((o) => o.preload && !o.play && o.volume == 0),
          isTrue,
        );
        expect(
          spare.openOptions.last.openTimeout,
          lessThanOrEqualTo(const Duration(seconds: 12)),
        );
        expect(session.engine, same(primary));
        expect(primary.currentSnapshot.phase, PlaybackPhase.playing);
        expect(primary.openedUris, [media.video.urls.first]);
        expect(opened, hasLength(1));
        expect(health.hasObservations, isFalse);
        session.setFeaturedSwipePreview(owner, next);
        await _flush();
        expect(spare.currentSnapshot.desiredPlaying, isTrue);
        expect(spare.currentSnapshot.volume, 0);
        await select();
        expect(session.engine, same(spare));
        expect(spares, hasLength(1));
        expect(spare.sources, hasLength(2));
        expect(opened.last.videoIndex, 1);
        expect(opened.last.audioIndex, 1);
        expect(opened.last.recovery, isTrue);
        expect(health.hasObservations, isFalse);
        for (var i = 1; i <= 6; i++) {
          spare.emit(
            spare.currentSnapshot.copyWith(position: Duration(seconds: i)),
          );
        }
        expect(health.hasObservations, isTrue);
        expect(spare.confirmedRoutes, [true]);
      },
    );

    test(
      'reverse swipes retain the backup pair on the parked player',
      () async {
        final panel = Object();
        session.attach(panel);
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        session.setFeaturedNeighbor(owner, (a.summary.id, '11'), next);
        await session.activate(panel, a, a.parts.single, featured: true);
        await _flush();
        Future<void> visit(VideoDetail clip) async {
          final part = clip.parts.single;
          session.setFeaturedNeighbor(owner, (clip.summary.id, part.cid), null);
          await session.activate(panel, clip, part, featured: true);
        }

        await visit(b);
        expect(session.engine, same(spare));
        await visit(a);
        expect(session.engine, same(primary));
        await visit(b);
        expect(session.engine, same(spare));
        expect(spare.sources, hasLength(2));
        expect(opened.last.videoIndex, 1);
        expect(opened.last.audioIndex, 1);
      },
    );

    test('uses the same automatic health choice as the foreground', () async {
      final routes = vodRoutes(media, audioOnly: false);
      health.recovered('guest', 0, 1, routes.first, routes[1]);
      await prepare();
      expect(primary.openedUris, [media.video.urls[1]]);
      expect(spare.openedUris, [media.video.urls[1]]);
      await select();
      expect(session.engine, same(spare));
      expect(opened.last.videoIndex, 1);
      expect(opened.last.recovery, isFalse);
    });

    test(
      'manual CDN keeps its first choice despite automatic health history',
      () async {
        final routes = vodRoutes(media, audioOnly: false);
        health.recovered('guest', 0, 1, routes.first, routes[1]);
        session.configureSettings(
          AppSettings(mediaCdn: MediaCdnPreference.regular),
        );
        await prepare();
        await select();
        expect(session.engine, same(spare));
        expect(spare.openedUris, [media.video.urls.first]);
        expect(opened.last.recovery, isFalse);
      },
    );

    test(
      'a claimed primary failure switches directly in the foreground',
      () async {
        final gate = spare.nextOpen = Completer<void>();
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        await prepare();
        final opening = select();
        await _flush();
        expect(session.isResolving, isTrue);
        gate.complete();
        await opening;
        expect(spare.openedUris, [media.video.urls.first]);
        expect(spare.disposed, isTrue);
        expect(spares.last.openedUris, [media.video.urls[1]]);
        expect(spares.last.openOptions.single.hasNetworkAlternative, isFalse);
        expect(opened.last.videoIndex, 1);
        expect(opened.last.recovery, isTrue);
      },
    );

    test(
      'a swipe can claim an in-flight backup without reopening it',
      () async {
        final gate = Completer<void>();
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        spare.onOpenFailure = () => spare.nextOpen = gate;
        await prepare();
        final opening = select();
        await _flush();
        expect(spare.openedUris, media.video.urls.take(2));
        expect(session.isResolving, isTrue);
        gate.complete();
        await opening;
        expect(session.engine, same(spare));
        expect(spare.sources, hasLength(2));
        expect(opened.last.videoIndex, 1);
        expect(opened.last.recovery, isTrue);
      },
    );

    test(
      'leaving while the backup opens releases it and leaves no health record',
      () async {
        final gate = Completer<void>();
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        spare.onOpenFailure = () => spare.nextOpen = gate;
        await prepare();
        expect(spare.openedUris, media.video.urls.take(2));
        session.leaveFeatured(owner);
        gate.complete();
        await _flush();
        expect(spare.disposed, isTrue);
        expect(health.hasObservations, isFalse);
        expect(session.engine, same(primary));
        expect(primary.currentSnapshot.phase, PlaybackPhase.playing);
        expect(opened, hasLength(1));
      },
    );

    test(
      'two failed routes cannot loop when the same neighbor is nominated again',
      () async {
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        spare.onOpenFailure = () =>
            spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        await prepare();
        session.setFeaturedSwipePreview(owner, next);
        await _flush();
        expect(spare.openedUris, media.video.urls.take(2));
        expect(spare.disposed, isTrue);
        expect(spares, hasLength(1));
        expect(health.hasObservations, isFalse);
        await select();
        expect(spares.last.openOptions.single.preload, isFalse);
        expect(session.error, isNull);
      },
    );

    test(
      'a different primary invalidates the whole speculative result',
      () async {
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        await prepare();
        final changed = _backupMedia();
        changed.audio!.urls[0] = changed.audio!.urls[0].replace(query: 'k=new');
        repository.resolvedMedia = changed;
        await select();
        expect(spare.disposed, isTrue);
        expect(spares.last.openedUris, [changed.video.urls.first]);
        expect(opened.last.recovery, isFalse);
      },
    );

    test('a changed signed backup cannot be claimed', () async {
      spare.nextOpenFailure = PlayerFailureKind.networkOpen;
      await prepare();
      final changed = _backupMedia();
      changed.video.urls[1] = changed.video.urls[1].replace(query: 'k=new');
      repository.resolvedMedia = changed;
      await select();
      expect(spare.disposed, isTrue);
      expect(session.engine, isNot(same(spare)));
      expect(spares.last.openedUris, [changed.video.urls[1]]);
      expect(opened.last.recovery, isTrue);
    });

    test(
      'a non-network failure never triggers a speculative route change',
      () async {
        spare.nextOpenFailure = PlayerFailureKind.nativePlayback;
        await prepare();
        expect(spare.openedUris, [media.video.urls.first]);
        expect(spare.disposed, isTrue);
        await select();
        expect(spares.last.openedUris, [media.video.urls.first]);
        expect(opened.last.recovery, isFalse);
      },
    );

    test(
      'a late open failure cannot start a backup for an old session',
      () async {
        final gate = spare.nextOpen = Completer<void>();
        spare.nextOpenFailure = PlayerFailureKind.networkOpen;
        await prepare();
        epoch++;
        gate.complete();
        await _flush();
        expect(spare.openedUris, [media.video.urls.first]);
        expect(spare.disposed, isTrue);
        expect(health.hasObservations, isFalse);
      },
    );

    test('a near-expiry track cannot open a same-batch backup', () async {
      final expiring = _backupMedia();
      final until = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 45;
      expiring.audio!.urls[0] = expiring.audio!.urls[0].replace(
        query: 'deadline=$until',
      );
      repository.resolvedMedia = expiring;
      spare.nextOpenFailure = PlayerFailureKind.networkOpen;
      await prepare();
      expect(spare.openedUris, [expiring.video.urls.first]);
      expect(spare.openOptions.single.hasNetworkAlternative, isFalse);
      expect(spare.disposed, isTrue);
    });
  });

  test('featured slots use the target engine while foreground resolution is pending', () async {
    final primary = _FakeEngine();
    final spare = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true);
    final preparer = _FakeRepository(autoResolve: true);
    final screen = Object();
    var epoch = 0;
    final session = PlaybackSession(
      engine: primary,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      sessionEpoch: () => epoch,
      featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
      resolveFeatured: preparer.resolve,
    );
    addTearDown(session.close);
    final a = _detail('11'), b = _detail('22');
    final panel = Object();
    session.attach(panel);
    session.setFeaturedNeighbor(
      screen,
      (a.summary.id, '11'),
      (b.summary.id, '22'),
    );
    await session.activate(panel, a, a.parts.single);
    await _flush();

    repository.autoResolve = false;
    session.setFeaturedNeighbor(screen, (b.summary.id, null), null);
    final opening = session.activate(panel, b, b.parts.single);
    await _flush();
    expect(session.isResolving, isTrue);
    expect(session.engine, same(primary));
    expect(
      session.featuredSlotEngine(
        screen,
        a.summary.id,
        '11',
        allowPreview: true,
      ),
      same(primary),
    );
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      same(spare),
    );
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '11',
        allowPreview: true,
      ),
      isNull,
    );
    expect(
      session.featuredSlotEngine(
        Object(),
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      isNull,
    );

    repository.completeResolve('22');
    await opening;
    expect(session.engine, same(spare));
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      same(spare),
    );
    session.clearFeaturedVisits(screen);
    session.setFeaturedNeighbor(screen, (b.summary.id, null), null);
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      same(spare),
    );
    await session.activate(panel, b, b.parts.single);
    expect(session.engine, same(spare));
    expect(spare.sources, hasLength(1));
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      same(spare),
    );
    repository.autoResolve = true;
    await session.setAudioOnly(true);
    expect(session.audioOnly, isTrue);
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      isNull,
    );
    await session.setAudioOnly(false);
    epoch++;
    expect(
      session.featuredSlotEngine(
        screen,
        b.summary.id,
        '22',
        allowPreview: true,
      ),
      isNull,
    );
  });

  test('featured navigation adopts the already opened DASH engine, retaining one session and playback intent', () async {
    final primary = _FakeEngine();
    final spare = _FakeEngine();
    final previews = _FakeRepository(autoResolve: true);
    final foreground = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: primary,
      repository: foreground,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
      resolveFeatured: previews.resolve,
    );
    addTearDown(session.close);
    final owner = Object();
    final a = _detail('11'), b = _detail('22');
    session.setFeaturedNeighbor(
      owner,
      (a.summary.id, '11'),
      (b.summary.id, '22'),
    );
    expect(spare.sources, isEmpty);
    await session.open(a, a.parts.single);
    await _flush();
    final pendingComments = foreground.pendingComments['22:1']!;
    expect(spare.openOptions.single.play, isFalse);
    expect(spare.openOptions.single.volume, 0);
    expect(
      (spare.sources.single as DashPairSource).audio?.uri.path,
      '/22-audio.m4s',
    );
    expect(session.engine, same(primary));
    // The old panel may detach a frame before delayed details mount the next.
    await session.stop(clearCheckpoints: false);
    expect(spare.disposed, isFalse);
    // The newly selected page rebuilds before its foreground open starts.
    session.setFeaturedNeighbor(owner, (b.summary.id, '22'), null);
    await session.open(b, b.parts.single, desiredPlaying: false, volume: 37);
    expect(session.engine, same(spare));
    expect(foreground.pendingComments['22:1'], same(pendingComments));
    expect(session.snapshots.value.desiredPlaying, isFalse);
    expect(spare.currentSnapshot.volume, 37);
    expect(spare.sources, hasLength(1));
    await _flush();
    expect(primary.disposed, isTrue);
    session.leaveFeatured(owner);
  });

  test(
    'a cold featured switch loads the resume segment during native open',
    () async {
      const resume = Duration(minutes: 7);
      final engine = _FakeEngine();
      final repository = _FakeRepository(
        autoResolve: true,
        mediaDuration: const Duration(minutes: 10),
      );
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        featuredStandby: FeaturedPreparedEngine(createEngine: _FakeEngine.new),
        resolveFeatured: repository.resolve,
        danmakuNow: () => Duration.zero,
      );
      addTearDown(session.close);
      final screen = Object();
      final a = _detail('11'), b = _detail('22');
      session.setFeaturedNeighbor(screen, (a.summary.id, '11'), null);
      await session.open(a, a.parts.single);
      session.danmaku.setViewport(width: 800, height: 450);
      await session.stop(clearCheckpoints: false);

      session.setFeaturedNeighbor(screen, (b.summary.id, '22'), null);
      final nativeOpen = engine.nextOpen = Completer<void>();
      final opening = session.open(b, b.parts.single, position: resume);
      await _flush();
      expect(session.isResolving, isTrue);
      expect(engine.openOptions.last.startPosition, resume);
      expect(repository.pendingComments.keys, contains('22:2'));
      expect(repository.pendingComments.keys, isNot(contains('22:1')));
      repository.pendingComments['22:2']!.complete([
        const TimedComment(
          id: 'target',
          position: resume,
          text: 'target',
          mode: 5,
          color: 0xffffff,
          fontSize: 24,
        ),
      ]);
      await _flush();
      expect(session.danmaku.frame(), isEmpty);
      nativeOpen.complete();
      await opening;
      expect(session.danmaku.frame().single.event.id, 'target');
    },
  );

  for (final enabled in [false, true]) {
    test(
      'returning to a finished featured clip starts at zero with autoplay=$enabled',
      () async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          featuredStandby: FeaturedPreparedEngine(
            createEngine: _FakeEngine.new,
          ),
        );
        addTearDown(session.close);
        session.configureSettings(AppSettings(featuredAutoPlay: enabled));
        final screen = Object(), panel = Object();
        session.attach(panel);
        Future<void> select(String cid) async {
          final video = _detail(cid);
          session.setFeaturedNeighbor(screen, (video.summary.id, cid), null);
          await session.activate(
            panel,
            video,
            video.parts.single,
            featured: true,
          );
        }

        await select('11');
        if (!enabled) await session.play();
        engine.emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.ended,
            position: const Duration(seconds: 20),
            desiredPlaying: false,
          ),
        );
        await select('22');
        await select('11');
        expect(session.snapshots.value.position, Duration.zero);
        expect(session.snapshots.value.desiredPlaying, enabled);
      },
    );
    test(
      'featured autoplay=$enabled controls new clips and swipe previews',
      () async {
        final spare = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true);
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
          resolveFeatured: repository.resolve,
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(autoPlay: !enabled, featuredAutoPlay: enabled),
        );
        final screen = Object(), panel = Object();
        final a = _detail('11'), b = _detail('22');
        final first = (a.summary.id, '11'), second = (b.summary.id, '22');
        session.attach(panel);
        session.setFeaturedNeighbor(screen, first, second);
        await session.activate(panel, a, a.parts.single, featured: true);
        await _flush();
        expect(session.snapshots.value.desiredPlaying, enabled);

        // The next clip uses its mode's setting even after a manual command.
        if (enabled) {
          await session.pause();
        } else {
          await session.play();
        }
        session.setFeaturedSwipePreview(screen, second);
        await _flush();
        expect(
          spare.currentSnapshot.phase,
          enabled ? PlaybackPhase.playing : PlaybackPhase.paused,
        );
        expect(spare.currentSnapshot.volume, 0);
        session.setFeaturedNeighbor(screen, second, first);
        session.setFeaturedSwipePreview(screen, null, keepSelected: true);
        await session.activate(panel, b, b.parts.single, featured: true);
        expect(session.snapshots.value.desiredPlaying, enabled);

        session.setFeaturedNeighbor(screen, first, second);
        await session.activate(panel, a, a.parts.single, featured: true);
        expect(session.snapshots.value.desiredPlaying, !enabled);
      },
    );
  }

  for (final muteDuringHandoff in [false, true]) {
    test(
      'featured swipe rewinds on cancellation and keeps the moving preview through the audio handoff (mute=$muteDuringHandoff)',
      () async {
        final primary = _FakeEngine(), spare = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true);
        final progress = _FakeProgress();
        final session = PlaybackSession(
          engine: primary,
          repository: repository,
          progress: progress,
          accountScope: () => 'guest',
          featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
          resolveFeatured: repository.resolve,
        );
        addTearDown(session.close);
        session.configureSettings(
          const AppSettings.defaults().copyWith(autoPlay: true),
        );
        final screen = Object(), panel = Object();
        final a = _detail('11'), b = _detail('22');
        final incoming = (b.summary.id, '22');
        session.attach(panel);
        session.setFeaturedNeighbor(screen, (a.summary.id, '11'), incoming);
        await session.activate(panel, a, a.parts.single);
        await _flush();
        expect(spare.currentSnapshot.phase, PlaybackPhase.paused);

        session.setFeaturedSwipePreview(screen, incoming);
        await _flush();
        expect(spare.currentSnapshot.phase, PlaybackPhase.playing);
        expect(spare.currentSnapshot.volume, 0);
        spare.emit(
          spare.currentSnapshot.copyWith(position: const Duration(seconds: 3)),
        );
        session.setFeaturedSwipePreview(screen, null);
        await _flush();
        expect(spare.currentSnapshot.phase, PlaybackPhase.paused);
        expect(spare.currentSnapshot.position, Duration.zero);
        expect(progress.writes.where((write) => write.cid == '22'), isEmpty);

        session.setFeaturedSwipePreview(screen, incoming);
        await _flush();
        spare.emit(
          spare.currentSnapshot.copyWith(position: const Duration(seconds: 2)),
        );
        final plays = spare.playCount;
        final oldPaused = primary.nextPause = Completer<void>();
        final framePresented = spare.nextPresentation = Completer<void>();
        addTearDown(() {
          if (!oldPaused.isCompleted) oldPaused.complete();
          if (!framePresented.isCompleted) framePresented.complete();
        });
        session.setFeaturedNeighbor(screen, incoming, null);
        session.setFeaturedSwipePreview(screen, null, keepSelected: true);
        final opening = session.activate(panel, b, b.parts.single);
        await _flush();
        expect(primary.currentSnapshot.phase, PlaybackPhase.playing);
        expect(spare.currentSnapshot.phase, PlaybackPhase.playing);
        expect(spare.currentSnapshot.volume, 0);

        oldPaused.complete();
        await _flush();
        expect(session.isResolving, isTrue);
        expect(session.engine, same(primary));
        expect(
          session.featuredSlotEngine(
            screen,
            b.summary.id,
            '22',
            allowPreview: true,
          ),
          same(spare),
        );
        expect(spare.currentSnapshot.volume, 0);
        if (muteDuringHandoff) await session.toggleMute(tabOnly: true);
        framePresented.complete();
        await opening;
        expect(session.engine, same(spare));
        expect(primary.currentSnapshot.phase, PlaybackPhase.paused);
        expect(primary.currentSnapshot.volume, 0);
        expect(spare.currentSnapshot.phase, PlaybackPhase.playing);
        expect(
          spare.currentSnapshot.volume,
          muteDuringHandoff ? 0 : greaterThan(0),
        );
        expect(spare.currentSnapshot.position, const Duration(seconds: 2));
        expect(spare.playCount, plays);
        expect(spare.sources, hasLength(1));
      },
    );
  }

  test(
    'featured reverse navigation reuses the paused engine and card intent',
    () async {
      final primary = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final screen = Object();
      final session = PlaybackSession(
        engine: primary,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        featuredStandby: FeaturedPreparedEngine(createEngine: _FakeEngine.new),
      );
      addTearDown(session.close);
      session.configureSettings(
        const AppSettings.defaults(
          navigationMode: WorkspaceNavigationMode.multipleTabs,
        ),
      );

      Object? previousPanel;
      Future<void> select(String cid, {bool waitForDetails = false}) async {
        final video = _detail(cid);
        final panel = Object();
        session.setFeaturedNeighbor(screen, (video.summary.id, cid), null);
        if (previousPanel case final previous?) session.detach(previous);
        if (waitForDetails) {
          await _flush();
          await session.setPlaybackAllowed(false);
          await session.setPlaybackAllowed(true);
          await session.play();
          expect(session.snapshots.value.phase, PlaybackPhase.paused);
        }
        session.attach(panel);
        await session.activate(panel, video, video.parts.single);
        previousPanel = panel;
      }

      await select('11');
      await session.seek(const Duration(seconds: 4));
      await session.setRate(1.25);
      await session.setVolume(37);
      await session.pause();
      await select('22', waitForDetails: true);
      final second = session.engine as _FakeEngine;
      expect(second, isNot(same(primary)));
      expect(primary.currentSnapshot.phase, PlaybackPhase.paused);
      expect(primary.currentSnapshot.volume, 0);
      expect(
        session.featuredPreview(_detail('11').summary.id, '11'),
        same(primary),
      );
      session.setFeaturedSwipePreview(screen, (_detail('11').summary.id, '11'));
      await _flush();
      expect(primary.currentSnapshot.phase, PlaybackPhase.paused);
      expect(primary.currentSnapshot.position, const Duration(seconds: 4));
      final resolutions = repository.qualities.length;
      await select('11');
      expect(session.engine, same(primary));
      expect(repository.qualities, hasLength(resolutions));
      expect(primary.sources, hasLength(1));
      expect(primary.currentSnapshot.position, const Duration(seconds: 4));
      expect(primary.currentSnapshot.rate, 1.25);
      expect(primary.currentSnapshot.volume, 37);
      expect(primary.currentSnapshot.phase, PlaybackPhase.paused);
      expect(second.currentSnapshot.phase, PlaybackPhase.paused);
      expect(second.currentSnapshot.volume, 0);
      await session.setPlaybackAllowed(false);
      await _flush();
      expect(second.disposed, isTrue);
    },
  );

  for (final (mode, audioOnly) in [
    (WorkspaceNavigationMode.multipleTabs, false),
    (WorkspaceNavigationMode.multipleTabs, true),
    (WorkspaceNavigationMode.singlePage, false),
    (WorkspaceNavigationMode.dualTabs, false),
  ]) {
    test(
      'featured retains eight visits and reopens cold clips with cached tracks ($mode, audioOnly=$audioOnly)',
      () async {
        final repository = _FakeRepository(autoResolve: true);
        var epoch = 0;
        final screen = Object();
        final listening = PlaybackListeningMode();
        await listening.select(audioOnly);
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          sessionEpoch: () => epoch,
          listeningMode: listening,
          featuredStandby: FeaturedPreparedEngine(
            createEngine: _FakeEngine.new,
          ),
        );
        addTearDown(session.close);
        final panel = Object();
        session.configureSettings(AppSettings.defaults(navigationMode: mode));
        session.attach(panel);
        Future<void> select(int i) async {
          final cid = '$i';
          final video = _detail(cid);
          session.setFeaturedNeighbor(screen, (video.summary.id, cid), null);
          await session.activate(panel, video, video.parts.single);
        }

        for (var i = 1; i <= 9; i++) {
          await select(i);
          await session.seek(Duration(seconds: i));
        }
        expect(session.hasFeaturedVisit(_detail('1').summary.id, '1'), isFalse);
        for (var i = 2; i <= 9; i++) {
          expect(
            session.hasFeaturedVisit(_detail('$i').summary.id, '$i'),
            isTrue,
          );
        }
        final resolutions = repository.qualities.length;
        await select(2);
        expect(repository.qualities, hasLength(resolutions));
        expect(session.audioOnly, audioOnly);
        expect(session.snapshots.value.position, const Duration(seconds: 2));
        await select(1);
        expect(repository.qualities, hasLength(resolutions + 1));
        expect(session.snapshots.value.position, Duration.zero);
        epoch++;
        expect(session.hasFeaturedVisit(_detail('2').summary.id, '2'), isFalse);
        session.clearFeaturedVisits(screen);
        await select(3);
        expect(repository.qualities, hasLength(resolutions + 2));
      },
    );
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Android audio changes during opening and playback preserve the source',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: _FakeContentRepository(),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final first = defaultAndroidAudioOutput.copyWith(
        driver: AndroidAudioDriver.opensles,
      );
      final second = defaultAndroidAudioOutput.copyWith(
        mode: AndroidAudioPerformanceMode.lowLatency,
      );
      session.configureSettings(AppSettings(androidAudioOutput: first));
      final gate = engine.nextOpen = Completer<void>();
      final opening = session.open(
        null,
        null,
        target: const PgcPlaybackTarget('7'),
      );
      await _flush();
      expect(engine.openOptions.single.androidAudioOutput, first);
      session.configureSettings(AppSettings(androidAudioOutput: second));
      expect(engine.audioOutputUpdates, isEmpty);
      gate.complete();
      await opening;
      expect(engine.audioOutputUpdates, [second]);
      session.configureSettings(AppSettings(androidAudioOutput: first));
      await _flush();
      expect(engine.audioOutputUpdates, [second, first]);
      expect(engine.openOptions, hasLength(1));
    },
  );
  test(
    'cache preferences apply on open and update without reopening',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: _FakeContentRepository(),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final settings = AppSettings(
        playbackCache: (
          videoForwardMiB: 32,
          videoBackwardMiB: 10,
          liveForwardMiB: 24,
        ),
      );
      session.configureSettings(settings);
      final openGate = engine.nextOpen = Completer<void>();
      final opening = session.open(
        null,
        null,
        target: const PgcPlaybackTarget('7'),
      );
      await _flush();
      expect(engine.openOptions.single.cacheLimits, (
        forwardMiB: 32,
        backwardMiB: 10,
      ));
      final updated = settings.copyWith(
        playbackCache: (
          videoForwardMiB: 64,
          videoBackwardMiB: 0,
          liveForwardMiB: 24,
        ),
      );
      session.configureSettings(updated);
      expect(engine.cacheUpdates, isEmpty);
      openGate.complete();
      await opening;
      expect(engine.cacheUpdates, [(forwardMiB: 64, backwardMiB: 0)]);

      await session.open(null, null, target: const LivePlaybackTarget('8'));
      expect(engine.openOptions.last.cacheLimits, (
        forwardMiB: 24,
        backwardMiB: 0,
      ));
      session.configureSettings(
        updated.copyWith(
          playbackCache: (
            videoForwardMiB: 64,
            videoBackwardMiB: 0,
            liveForwardMiB: 48,
          ),
        ),
      );
      await _flush();
      expect(engine.cacheUpdates.last, (forwardMiB: 48, backwardMiB: 0));
      expect(engine.openOptions, hasLength(2));

      engine.rejectCacheUpdate = true;
      session.configureSettings(updated);
      await _flush();
      expect(session.auxiliaryMessage, '更新缓存失败');
      expect(session.error, isNull);
      expect(engine.openOptions, hasLength(2));
    },
  );
  test(
    'foreground open waits for an already cancelled preview to dispose',
    () async {
      final releasing = Completer<void>();
      final disposing = Completer<void>();
      final previewEngine = CardFakeEngine()
        ..releasing = releasing
        ..disposing = disposing;
      final previews = CardPreviewPlayback(createEngine: () => previewEngine);
      final token = RequestCancellation();
      await previews.start(cardPreviewMedia(), token);
      token.cancel();
      final engine = _FakeEngine();
      var now = Duration.zero;
      final session = PlaybackSession(
        engine: engine,
        cardPreviews: previews,
        startupNow: () => now,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      try {
        final opening = session.open(_detail('one'), _part('one'));
        await _flush();
        expect(previewEngine.stops, 1);
        expect(previewEngine.disposals, 0);
        expect(engine.openOptions, isEmpty);
        releasing.complete();
        await _flush();
        expect(previewEngine.disposals, 1);
        expect(engine.openOptions, isEmpty);
        // The user can select another video while Windows unregisters the texture.
        await session.seek(const Duration(seconds: 30));
        final newest = session.open(_detail('two'), _part('two'));
        await _flush();
        expect(session.commandPosition, Duration.zero);
        now += const Duration(seconds: 4);
        await session.seek(const Duration(seconds: 12));
        disposing.complete();
        await Future.wait([opening, newest]);
        expect(engine.openedUris.single.path, contains('two-video'));
        expect(
          engine.openOptions.single.openTimeout,
          const Duration(seconds: 31),
        );
        expect(
          engine.openOptions.single.startPosition,
          const Duration(seconds: 12),
        );
      } finally {
        if (!releasing.isCompleted) releasing.complete();
        if (!disposing.isCompleted) disposing.complete();
        await session.close();
        await previews.close();
      }
    },
  );
  test(
    'only a depleted foreground buffer releases the competing card preview',
    () async {
      final previews = CardPreviewPlayback(createEngine: CardFakeEngine.new);
      addTearDown(previews.close);
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        cardPreviews: previews,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'), desiredPlaying: true);
      final token = RequestCancellation();
      await previews.start(cardPreviewMedia(), token);
      final playing = engine.currentSnapshot;
      final buffering = playing.copyWith(
        phase: PlaybackPhase.buffering,
        isBuffering: true,
      );
      engine.emit(buffering);
      expect(token.isCancelled, isFalse);
      engine.emit(playing);
      engine.emit(
        buffering.copyWith(buffered: playing.position, isSeeking: true),
      );
      expect(token.isCancelled, isFalse);
      engine.emit(playing);
      engine.emit(buffering.copyWith(buffered: playing.position));
      expect(token.isCancelled, isTrue);
      expect(engine.sources, hasLength(1));
    },
  );
  test('audio-only open leaves the preview video output alone', () async {
    final previews = CardPreviewPlayback(createEngine: CardFakeEngine.new);
    addTearDown(previews.close);
    final token = RequestCancellation();
    await previews.start(cardPreviewMedia(), token);
    final mode = PlaybackListeningMode();
    await mode.select(true);
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      cardPreviews: previews,
      listeningMode: mode,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    expect((engine.sources.single as ProgressiveSource).isAudioOnly, isTrue);
    expect(token.isCancelled, isFalse);
  });
  test(
    'changing the reporting interface applies to the active playback visit',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      final settings = AppSettings(resumePlayback: false);
      session.configureSettings(settings);
      await session.open(_detail('11'), _part('11'));
      await _flush();
      final initial = history.reports.last;
      expect(initial.reporting, PlaybackProgressReporting.automatic);
      expect(initial.startedAtSeconds, isPositive);
      final opens = engine.openOptions.length;

      session.configureSettings(
        settings.copyWith(
          playbackProgressReporting: PlaybackProgressReporting.app,
        ),
      );
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 12)),
      );
      await session.pause();
      await _flush();
      final next = history.reports.last;
      expect(next.reporting, PlaybackProgressReporting.app);
      expect(next.position, const Duration(seconds: 12));
      expect(next.startedAtSeconds, initial.startedAtSeconds);
      expect(engine.openOptions, hasLength(opens));
    },
  );

  test('recommendation attribution survives quality changes and clears for another video or account', () async {
    var epoch = 0;
    final engine = _FakeEngine();
    final history = _FakeHistory();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      historyRepository: history,
      accountScope: () => 'user:1',
      sessionEpoch: () => epoch,
    );
    addTearDown(session.close);
    session.configureSettings(AppSettings(resumePlayback: false));
    final video = _detail('11');
    final attribution = RecommendationPlaybackContext(
      videoId: video.summary.id.value,
      trackId: 'from-feed',
      appIdentityRevision: 1,
      sessionEpoch: 0,
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(
      owner,
      video,
      _part('11'),
      recommendation: attribution,
    );
    await _flush();
    expect(history.reports.last.recommendation, same(attribution));
    final initialSession = history.reports.last.mobile!.session;
    final nextAttribution = RecommendationPlaybackContext(
      videoId: video.summary.id.value,
      trackId: 'from-next-feed-click',
      appIdentityRevision: 1,
      sessionEpoch: 0,
    );
    final opens = engine.openOptions.length;
    await session.activate(
      owner,
      video,
      _part('11'),
      recommendation: nextAttribution,
    );
    expect(engine.openOptions, hasLength(opens));
    await session.open(video, _part('11'), quality: 64, force: true);
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 10)),
    );
    await session.pause();
    await _flush();
    expect(history.reports.last.recommendation, same(nextAttribution));
    expect(history.reports.last.mobile!.session, isNot(initialSession));
    await session.activate(owner, video, _part('11'));
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
    );
    await session.pause();
    await _flush();
    expect(history.reports.last.mobile, isNull);
    expect(history.reports.last.recommendation, isNull);
    await session.open(_detail('12'), _part('12'));
    await _flush();
    expect(history.reports.last.recommendation, isNull);
    epoch++;
    await session.open(
      video,
      _part('11'),
      recommendation: attribution,
      force: true,
    );
    await _flush();
    expect(history.reports.last.recommendation, isNull);
  });
  test(
    'content link position overrides resume and seeks a retained owner once',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = const Duration(seconds: 60),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final owner = Object();
      session.attach(owner);
      await session.activate(
        owner,
        _detail('one'),
        _part('one'),
        position: const Duration(seconds: 12),
      );
      expect(
        engine.openOptions.last.startPosition,
        const Duration(seconds: 12),
      );
      await session.pause();
      final opens = engine.openOptions.length;
      await session.activate(
        owner,
        _detail('one'),
        _part('one'),
        position: const Duration(seconds: 24),
      );
      expect(engine.openOptions, hasLength(opens));
      expect(engine.currentSnapshot.position, const Duration(seconds: 24));
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.activate(owner, _detail('one'), _part('one'));
      expect(engine.openOptions, hasLength(opens));
      expect(engine.currentSnapshot.position, const Duration(seconds: 24));
    },
  );
  for (final action in [
    ShortcutAction.seekBack,
    ShortcutAction.seekForward,
    ShortcutAction.seekLarge,
  ]) {
    test(
      'rapid $action accumulates before the backend confirms position',
      () async {
        final engine = _FakeEngine(openDuration: const Duration(minutes: 10));
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 60),
          ),
        );
        final shortcuts = PlaybackShortcutController(
          session: session,
          settings: () => const ShortcutSettings.defaults(),
          active: () => true,
          fullscreen: () => false,
          toggleFullscreen: () {},
          toggleDanmaku: () {},
          volumeFeedback: (_) {},
        );
        addTearDown(shortcuts.dispose);
        final gates = <Completer<void>>[];
        final commands = <Future<Object?>>[];
        for (var index = 0; index < 3; index++) {
          final gate = Completer<void>();
          gates.add(gate);
          engine.nextSeek = gate;
          // Right-arrow short taps commit on release; left-arrow also repeats.
          if (action == ShortcutAction.seekForward) {
            await shortcuts.execute(
              action,
              InputStroke(
                identity: 'seek',
                device: InputDevice.keyboard,
                phase: InputPhase.down,
                sequence: index * 2,
                chord: const ShortcutChord('ArrowRight'),
              ),
            );
          }
          commands.add(
            shortcuts.execute(
              action,
              InputStroke(
                identity: 'seek',
                device: InputDevice.keyboard,
                phase: action == ShortcutAction.seekForward
                    ? InputPhase.up
                    : index == 0
                    ? InputPhase.down
                    : InputPhase.repeat,
                sequence: index * 2 + 1,
              ),
            ),
          );
        }
        final step = switch (action) {
          ShortcutAction.seekBack => -3,
          ShortcutAction.seekLarge => 90,
          _ => 3,
        };
        final expected = List.generate(
          3,
          (index) => Duration(seconds: 60 + step * (index + 1)),
        );
        expect(engine.seekTargets, expected);
        expect(engine.currentSnapshot.position, const Duration(seconds: 60));
        for (final gate in gates) {
          gate.complete();
        }
        await Future.wait(commands);
        expect(engine.currentSnapshot.position, expected.last);
      },
    );
  }
  for (final boundary in [
    (start: 1, step: -3, target: 0),
    (start: 119, step: 3, target: 120),
  ]) {
    test(
      'relative seek does not restart preparation at ${boundary.target}s',
      () async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: Duration(seconds: boundary.start),
          ),
        );
        final gate = Completer<void>();
        engine.nextSeek = gate;
        final seeking = session.seekBy(Duration(seconds: boundary.step));
        for (var index = 0; index < 20; index++) {
          await session.seekBy(Duration(seconds: boundary.step));
        }
        expect(engine.seekTargets, [Duration(seconds: boundary.target)]);
        gate.complete();
        await seeking;
        await session.seekBy(Duration(seconds: boundary.step));
        expect(engine.seekTargets, hasLength(1));
        await session.seekBy(Duration(seconds: -boundary.step));
        expect(
          engine.currentSnapshot.position,
          Duration(seconds: boundary.target - boundary.step),
        );
      },
    );
  }
  test('relative seek follows absolute targets, direction changes and confirmed playback', () async {
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 60)),
    );
    final absoluteGate = Completer<void>();
    engine.nextSeek = absoluteGate;
    final absolute = session.seek(const Duration(seconds: 20));
    final backwardGate = Completer<void>();
    engine.nextSeek = backwardGate;
    final backward = session.seekBy(const Duration(seconds: -3));
    absoluteGate.complete();
    await absolute;
    final forwardGate = Completer<void>();
    engine.nextSeek = forwardGate;
    final forward = session.seekBy(const Duration(seconds: 3));
    expect(engine.seekTargets, [
      const Duration(seconds: 20),
      const Duration(seconds: 17),
      const Duration(seconds: 20),
    ]);
    backwardGate.complete();
    await backward;
    forwardGate.complete();
    await forward;
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 25)),
    );
    await session.seekBy(const Duration(seconds: -3));
    expect(engine.seekTargets.last, const Duration(seconds: 22));
  });
  test(
    'relative seek ignores old source targets and late completion',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 60)),
      );
      final oldGate = Completer<void>();
      engine.nextSeek = oldGate;
      final old = session.seekBy(const Duration(seconds: -3));
      await session.open(
        _detail('two'),
        _part('two'),
        position: const Duration(seconds: 30),
      );
      final currentGate = Completer<void>();
      engine.nextSeek = currentGate;
      final current = session.seekBy(const Duration(seconds: -3));
      oldGate.complete();
      await old;
      final latestGate = Completer<void>();
      engine.nextSeek = latestGate;
      final latest = session.seekBy(const Duration(seconds: -3));
      expect(engine.seekTargets, [
        const Duration(seconds: 57),
        const Duration(seconds: 27),
        const Duration(seconds: 24),
      ]);
      currentGate.complete();
      await current;
      latestGate.complete();
      await latest;
      expect(engine.currentSnapshot.position, const Duration(seconds: 24));
    },
  );
  for (final failure in [
    const PlayerFailure(
      PlayerFailureKind.nativePlayback,
      'fixture seek failure',
      0,
    ),
    StateError('fixture seek error'),
  ]) {
    test(
      'relative seek discards target after ${failure.runtimeType}',
      () async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 60),
          ),
        );
        final gate = Completer<void>();
        engine.nextSeek = gate;
        final seeking = session.seekBy(const Duration(seconds: -3));
        final result = failure is PlayerFailure
            ? expectLater(seeking, completes)
            : expectLater(seeking, throwsA(same(failure)));
        gate.completeError(failure);
        await result;
        await session.seekBy(const Duration(seconds: -3));
        expect(engine.seekTargets, [
          const Duration(seconds: 57),
          const Duration(seconds: 57),
        ]);
      },
    );
  }
  test(
    'superseded seek completion does not save an obsolete checkpoint',
    () async {
      final engine = _FakeEngine();
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      progress.writes.clear();
      final firstGate = Completer<void>();
      engine.nextSeek = firstGate;
      final first = session.seek(const Duration(seconds: 20));
      final latestGate = Completer<void>();
      engine.nextSeek = latestGate;
      final latest = session.seek(const Duration(seconds: 40));
      firstGate.complete();
      await first;
      expect(progress.writes, isEmpty);
      latestGate.complete();
      await latest;
      expect(progress.writes, hasLength(1));
      expect(engine.currentSnapshot.position, const Duration(seconds: 40));
    },
  );
  test(
    'member echoes retain style and obey display and color filters',
    () async {
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => Duration.zero,
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      session.danmaku.setViewport(width: 1280, height: 720);
      session.showSentDanmaku(
        cid: 'one',
        generation: session.sourceGeneration,
        id: 'member',
        text: 'member',
        position: Duration.zero,
        mode: 1,
        color: 0xffffff,
        colorful: true,
      );
      expect(session.danmaku.frame().single.event.isColorful, isTrue);
      session.configureSettings(AppSettings(danmakuShowVip: false));
      expect(session.danmaku.frame().single.event.isColorful, isFalse);
      session.configureSettings(AppSettings(danmakuShowVip: true));
      expect(session.danmaku.frame().single.event.isColorful, isTrue);
      session.configureSettings(AppSettings(danmakuBlockColored: true));
      expect(session.danmaku.frame(), isEmpty);
    },
  );
  test(
    'video output defaults reach the player and respect saved overrides',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.nativePlayback;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      expect(
        engine.openOptions.single.nativeVideoOutput,
        NativeVideoOutputMode.layered,
      );
      expect(
        engine.openOptions.single.androidVideoOutput,
        AndroidVideoOutputMode.layeredSurface,
      );
      expect(session.hasVideoPlaybackError, isTrue);
      session.configureSettings(
        AppSettings(
          nativeVideoLayer: false,
          androidVideoOutput: AndroidVideoOutputPreference.renderedTexture,
        ),
      );
      engine.nextOpenFailure = PlayerFailureKind.audioOutput;
      await session.retry();
      expect(
        engine.openOptions.last.nativeVideoOutput,
        NativeVideoOutputMode.compatible,
      );
      expect(
        engine.openOptions.last.androidVideoOutput,
        AndroidVideoOutputMode.renderedTexture,
      );
      expect(session.error, 'fixture open failure');
      expect(session.hasVideoPlaybackError, isFalse);
    },
  );

  for (final target in <ContentPlaybackTarget?>[
    null,
    const PgcPlaybackTarget('12'),
    const OfflinePlaybackTarget('hdr-download'),
  ]) {
    test(
      'selected HDR hint follows source changes without rewriting direct output target=$target',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true)
          ..mediaForQuality = _colorMedia;
        final content = _FakeContentRepository()..mediaForQuality = _colorMedia;
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          contentRepository: content,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          const AppSettings.defaults().copyWith(
            androidVideoOutput: AndroidVideoOutputPreference.directTexture,
            nativeVideoLayer: true,
          ),
        );
        await session.open(_detail('one'), _part('one'), target: target);
        for (final quality in [80, 125, 126, 129, 80]) {
          await session.changeQuality(quality);
          expect(session.error, isNull);
          final source = engine.sources.last as DashPairSource;
          expect(
            source.video.isHdr,
            quality == 125 || quality == 126 || quality == 129,
          );
          expect(source.audio?.isHdr, isFalse);
          expect(source.video.isDolbyVision, quality == 126);
          expect(
            engine.openOptions.last.nativeVideoOutput,
            NativeVideoOutputMode.layered,
          );
          expect(
            engine.openOptions.last.androidVideoOutput,
            AndroidVideoOutputMode.directTexture,
          );
          expect(session.media?.quality, quality);
        }
      },
    );
    if (target is OfflinePlaybackTarget) continue;
    for (final playing in [false, true]) {
      test(
        'unsupported video color falls back once with transport retained target=$target playing=$playing',
        () async {
          final engine = _FakeEngine()
            ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
          final repository = _FakeRepository(autoResolve: true)
            ..mediaForQuality = _colorMedia;
          final content = _FakeContentRepository()
            ..mediaForQuality = _colorMedia;
          final session = PlaybackSession(
            engine: engine,
            repository: repository,
            contentRepository: content,
            progress: _FakeProgress(),
            accountScope: () => 'guest',
          );
          addTearDown(session.close);
          session.configureSettings(
            const AppSettings.defaults().copyWith(
              preferredVideoCodec: VideoCodecPreference.dolbyVision,
            ),
          );
          await session.open(
            _detail('one'),
            _part('one'),
            target: target,
            quality: 126,
            desiredPlaying: playing,
            position: const Duration(seconds: 17),
            rate: 1.5,
            volume: 36,
          );
          expect(engine.openOptions, hasLength(2));
          expect(session.media?.quality, 125);
          expect(session.media?.video.codec, 'hev1');
          expect(session.error, isNull);
          expect(session.auxiliaryMessage, contains('兼容视频流'));
          expect(engine.currentSnapshot.position, const Duration(seconds: 17));
          expect(engine.currentSnapshot.rate, 1.5);
          expect(engine.currentSnapshot.volume, 36);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          expect(target == null ? repository.qualities : content.qualities, [
            126,
            125,
          ]);
          expect(target == null ? repository.codecs : content.codecs, [
            VideoCodecPreference.dolbyVision,
            VideoCodecPreference.h264,
          ]);
          expect(engine.maxSimultaneousPlayers, 1);
          await session.retry();
          expect(
            (target == null ? repository.codecs : content.codecs).last,
            VideoCodecPreference.h264,
          );
          expect(session.error, isNull);
        },
      );
    }
  }

  test(
    'only a compatible same-part switch can hand off a paused backend',
    () async {
      final engine = _FakeEngine()..canReuseBackend = true;
      final repository = _FakeRepository(autoResolve: true)
        ..mediaForQuality = _colorMedia;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      final stops = engine.stopCount;
      await session.changeQuality(64);
      expect(engine.pauseCount, 1);
      expect(engine.stopCount, stops);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.changeQuality(125);
      expect(engine.stopCount, stops + 1);
      await session.changeQuality(80);
      expect(engine.stopCount, stops + 2);
      await session.open(_detail('two'), _part('two'));
      expect(engine.stopCount, stops + 3);
      repository.failNextResolve = true;
      await session.changeQuality(64);
      expect(session.error, isNotNull);
      expect(engine.stopCount, stops + 4);
      expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
      expect(engine.maxSimultaneousPlayers, 1);
    },
  );

  test(
    'HDR output hint uses the actual quality after a resolver fallback',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true)
          ..resolvedMedia = _colorMedia(80),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'), quality: 125);
      expect(session.media?.quality, 80);
      expect((engine.sources.single as DashPairSource).video.isHdr, isFalse);
    },
  );

  test(
    'compatibility resolution cannot open the rejected DV stream again',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
      final repository = _FakeRepository(autoResolve: true)
        ..resolvedMedia = _colorMedia(126);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'), quality: 126);
      expect(repository.qualities, [126, 125]);
      expect(engine.openOptions, hasLength(1));
      expect(session.error, contains('未取得兼容视频流'));
    },
  );

  test(
    'a failed compatibility stream does not recurse or retry a CDN',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
      engine.onOpenFailure = () =>
          engine.nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
      final repository = _FakeRepository(autoResolve: true)
        ..mediaForQuality = _colorMedia;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'), quality: 126);
      await _flush();
      expect(engine.openOptions, hasLength(2));
      expect(repository.qualities, [126, 125]);
      expect(session.error, contains('未取得兼容视频流'));
      expect(session.media, isNull);
    },
  );

  test('compatible source retains the remaining startup budget', () async {
    var now = Duration.zero;
    final engine = _FakeEngine()
      ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor
      ..onOpenFailure = () => now = const Duration(seconds: 20);
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true)
        ..mediaForQuality = _colorMedia,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      startupNow: () => now,
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'), quality: 126);
    expect(session.error, isNull);
    expect(engine.openOptions, hasLength(2));
    expect(engine.openOptions.last.openTimeout, const Duration(seconds: 15));
  });

  test(
    'unsupported offline color never resolves an online replacement',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
      final repository = _FakeRepository(autoResolve: true);
      final content = _FakeContentRepository()..mediaForQuality = _colorMedia;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(
        null,
        null,
        target: const OfflinePlaybackTarget('download'),
        quality: 126,
      );
      expect(engine.openOptions, hasLength(1));
      expect(repository.qualities, isEmpty);
      expect(content.qualities, [126]);
      expect(session.error, contains('此离线视频的杜比视界格式'));
    },
  );

  test(
    'a replacement source cancels a pending compatible video response',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.unsupportedVideoColor;
      final repository = _FakeRepository(autoResolve: true)
        ..mediaForQuality = _colorMedia;
      engine.onOpenFailure = () => repository.autoResolve = false;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final opening = session.open(_detail('one'), _part('one'), quality: 126);
      await _flush();
      expect(repository.qualities, [126, 125]);
      final pending = repository.pendingResolves['one']!;
      final cancellation = repository.resolveCancellations['one']!;
      repository.autoResolve = true;
      await session.open(_detail('two'), _part('two'));
      expect(cancellation.isCancelled, isTrue);
      pending.complete(_colorMedia(125));
      await opening;
      expect(session.part?.cid, 'two');
      expect(engine.openOptions, hasLength(2));
      expect(session.auxiliaryMessage, isNull);
    },
  );
  for (final target in <ContentPlaybackTarget?>[
    null,
    const PgcPlaybackTarget('12'),
  ]) {
    for (final playing in [false, true]) {
      test(
        'manual audio quality retains transport and listening state target=$target playing=$playing',
        () async {
          final engine = _FakeEngine();
          final repository = _FakeRepository(autoResolve: true)
            ..resolvedMedia = _audioMedia();
          final content = _FakeContentRepository()
            ..resolvedMedia = _audioMedia();
          final session = PlaybackSession(
            engine: engine,
            repository: repository,
            contentRepository: content,
            progress: _FakeProgress(),
            accountScope: () => 'guest',
          );
          addTearDown(session.close);
          await session.open(
            _detail('one'),
            _part('one'),
            target: target,
            desiredPlaying: playing,
          );
          await session.setRate(1.5);
          await session.setVolume(36);
          await session.seek(const Duration(seconds: 45));
          await session.changeAudioQuality(AudioQualityPreference.lossless);
          void expectChoice() {
            expect(
              session.media?.audioQuality,
              AudioQualityPreference.lossless,
            );
            expect(
              engine.currentSnapshot.position,
              const Duration(seconds: 45),
            );
            expect(engine.currentSnapshot.rate, 1.5);
            expect(engine.currentSnapshot.volume, 36);
            expect(engine.currentSnapshot.desiredPlaying, playing);
          }

          expectChoice();
          expect((engine.sources.last as DashPairSource).audio?.codec, 'fLaC');
          await session.changeQuality(64);
          expectChoice();
          await session.retry();
          expectChoice();
          await session.setAudioOnly(true);
          expectChoice();
          expect(
            (engine.sources.last as ProgressiveSource).media.codec,
            'fLaC',
          );
          await session.setAudioOnly(false);
          expectChoice();
          final opens = engine.sources.length;
          await session.changeAudioQuality(AudioQualityPreference.lossless);
          await session.changeAudioQuality(AudioQualityPreference.dolby);
          expect(engine.sources, hasLength(opens));
        },
      );
    }
  }
  test('audio choice restores with navigation and falls back if the track disappears', () async {
    final repository = _FakeRepository(autoResolve: true)
      ..resolvedMedia = _audioMedia();
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    await session.changeAudioQuality(AudioQualityPreference.lossless);
    await session.activate(owner, _detail('two'), _part('two'));
    expect(session.media?.audioQuality, AudioQualityPreference.aac192);
    await session.activate(owner, _detail('one'), _part('one'));
    expect(session.media?.audioQuality, AudioQualityPreference.lossless);
    repository.resolvedMedia = _audioMedia(lossless: false);
    await session.retry();
    expect(session.media?.audioQuality, AudioQualityPreference.aac192);
    expect(session.auxiliaryMessage, contains('音质当前不可用'));
  });
  test('late audio change cannot replace a new source', () async {
    final repository = _FakeRepository(autoResolve: true)
      ..resolvedMedia = _audioMedia();
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    repository.autoResolve = false;
    final changing = session.changeAudioQuality(
      AudioQualityPreference.lossless,
    );
    await _flush();
    repository.autoResolve = true;
    await session.open(_detail('two'), _part('two'));
    final opens = engine.sources.length;
    repository.pendingResolves['one']!.complete(_audioMedia());
    await changing;
    expect(session.part?.cid, 'two');
    expect(session.media?.audioQuality, AudioQualityPreference.aac192);
    expect(engine.sources, hasLength(opens));
  });
  test('global send style follows new sessions, source changes and a settings restart', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    ProviderContainer container() => ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SqliteSettingsRepository(database),
        ),
      ],
    );
    final firstRun = container();
    addTearDown(firstRun.dispose);
    await firstRun.read(settingsControllerProvider.future);
    PlaybackSession session() {
      final created = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(created.close);
      return created;
    }

    final first = session(), second = session();
    firstRun.listen(settingsControllerProvider, (_, next) {
      if (next.value case final settings?) {
        first.configureSettings(settings);
        second.configureSettings(settings);
      }
    });
    const chosen = (mode: 4, color: 0x0012ab, colorful: false);
    await firstRun
        .read(settingsControllerProvider.notifier)
        .setDanmakuSendStyle(chosen);
    await Future<void>.delayed(Duration.zero);
    expect(first.danmakuSendStyle.value, chosen);
    expect(second.danmakuSendStyle.value, chosen);
    await first.open(_detail('one'), _part('one'));
    await first.open(_detail('two'), _part('two'));
    expect(first.danmakuSendStyle.value, chosen);
    await first.close();
    await second.close();
    firstRun.dispose();

    final nextRun = container();
    addTearDown(nextRun.dispose);
    final reloaded = await nextRun.read(settingsControllerProvider.future);
    final reopened = session()..configureSettings(reloaded);
    expect(reopened.danmakuSendStyle.value, chosen);
    reopened.configureSettings(
      reloaded.copyWith(theme: AppThemePreference.dark),
    );
    expect(reopened.danmakuSendStyle.value, chosen);
    reopened.configureSettings(const AppSettings.defaults());
    expect(reopened.danmakuSendStyle.value, (
      mode: 1,
      color: 0xffffff,
      colorful: false,
    ));
  });

  for (final (mode, expected) in [
    (1, DanmakuMode.scroll),
    (4, DanmakuMode.bottom),
    (5, DanmakuMode.top),
  ]) {
    test(
      'acknowledged $mode send keeps style, reconciles ID and rejects stale source',
      () async {
        final repository = _FakeRepository(autoResolve: true);
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          danmakuNow: () => Duration.zero,
        );
        addTearDown(session.close);
        session.configureSettings(AppSettings(danmakuMinimumWeight: 5));
        await session.open(_detail('one'), _part('one'));
        session.danmaku.setViewport(width: 1280, height: 720);
        final generation = session.sourceGeneration;
        session.showSentDanmaku(
          cid: 'one',
          generation: generation,
          id: '9007199254740993',
          text: 'styled',
          position: Duration.zero,
          mode: mode,
          color: 0x123456,
        );
        final visible = session.danmaku.frame().single;
        expect(visible.event.mode, expected);
        expect(visible.event.color.toARGB32(), 0xff123456);
        repository.pendingComments['one:1']!.complete([
          TimedComment(
            id: '9007199254740993',
            position: Duration.zero,
            text: 'styled',
            mode: mode,
            color: 0x123456,
            fontSize: 25,
            weight: 8,
          ),
        ]);
        await _flush();
        expect(session.danmaku.frame(), hasLength(1));
        await session.open(_detail('two'), _part('two'));
        session.showSentDanmaku(
          cid: 'one',
          generation: generation,
          text: 'late',
          position: Duration.zero,
          mode: mode,
          color: 0xffffff,
        );
        expect(session.danmaku.frame(), isEmpty);
      },
    );
  }
  test(
    'network default resolves once per room, explicit qn bypasses detection',
    () async {
      final content = _FakeContentRepository();
      var reads = 0;
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(),
        progress: _FakeProgress(),
        contentRepository: content,
        accountScope: () => 'guest',
        defaultLiveQuality: () async {
          reads++;
          return 250;
        },
      );
      addTearDown(session.close);
      final owner = Object();
      session.attach(owner);
      await session.activate(
        owner,
        null,
        null,
        target: const LivePlaybackTarget('12'),
      );
      expect(content.qualities, [250]);
      expect(session.requestedQuality, 250);
      await session.changeQuality(0);
      await session.retry();
      expect(content.qualities, [250, 0, 0]);
      session.configureSettings(AppSettings(preferredLiveQuality: 10000));
      await session.activate(
        owner,
        null,
        null,
        target: const LivePlaybackTarget('34'),
      );
      expect(content.qualities.last, 10000);
      expect(reads, 1);
    },
  );

  test(
    'pause and navigation revoke autoplay during a live native open',
    () async {
      final gate = Completer<void>();
      final engine = _FakeEngine()..nextOpen = gate;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        progress: _FakeProgress(),
        contentRepository: _FakeContentRepository(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final opening = session.open(
        null,
        null,
        target: const LivePlaybackTarget('12'),
      );
      await _flush();
      expect(engine.openOptions.single.play, true);
      await session.setPlaybackAllowed(false);
      expect(engine.pauseCount, greaterThan(0));
      await session.pause();
      final plays = engine.playCount;
      await session.setPlaybackAllowed(true);
      expect(engine.playCount, plays);
      await session.play();
      expect(engine.playCount, plays + 1);
      await session.pause();
      gate.complete();
      await opening;
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    },
  );

  test(
    'same-quality format and CDN changes reuse the returned addresses',
    () async {
      LivePlaybackStream stream(String protocol, String format) =>
          LivePlaybackStream(
            preference: LiveStreamPreference(
              protocol: protocol,
              format: format,
              codec: 'avc',
            ),
            urls: [
              for (final host in ['one.example', 'two.example'])
                Uri.https(host, '/$format'),
            ],
            quality: 250,
            qualities: const [250],
          );
      final hls = stream('http_hls', 'ts');
      final flv = stream('http_stream', 'flv');
      final content = _PreferredLiveRepository()
        ..resolvedMedia = PlaybackMedia.live(
          roomId: '12345',
          stream: hls,
          streams: [hls, flv],
          qualityLabels: const {},
          headers: const {},
        );
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        progress: _FakeProgress(),
        contentRepository: content,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(
        null,
        null,
        quality: 10000,
        target: const LivePlaybackTarget('12'),
      );
      await session.changeLiveStream(flv.preference, quality: 250, line: 1);
      expect(engine.openedUris.last, flv.urls.last);
      expect(engine.sources.last, isA<ProgressiveSource>());
      expect(session.media?.liveRoomId, '12345');
      expect(content.qualities, [10000]);
      await session.changeQuality(400);
      expect(content.qualities, [10000, 400]);
    },
  );

  test('live stream preference follows room changes, switches and navigation checkpoints', () async {
    const saved = LiveStreamPreference(
      protocol: 'http_hls',
      format: 'ts',
      codec: 'hevc',
    );
    const manual = LiveStreamPreference(
      protocol: 'http_stream',
      format: 'flv',
      codec: 'avc',
    );
    final engine = _FakeEngine();
    final content = _PreferredLiveRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      contentRepository: content,
    );
    addTearDown(session.close);
    session.configureSettings(AppSettings(liveStreamPreference: saved));
    final live = Object(), video = Object();
    session.attach(live);
    session.attach(video);
    await session.activate(
      live,
      null,
      null,
      target: const LivePlaybackTarget('42'),
    );
    expect(content.preferences.last, saved);
    await session.pause();
    await session.setVolume(31);
    await session.changeLiveStream(manual, quality: 400, line: 0);
    expect(content.preferences.last, manual);
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    expect(engine.currentSnapshot.volume, 31);
    await session.changeQuality(10000);
    expect(content.preferences.last, manual);
    await session.activate(video, _detail('one'), _part('one'));
    await session.activate(
      live,
      null,
      null,
      target: const LivePlaybackTarget('42'),
    );
    expect(content.preferences.last, manual);
    await session.activate(
      live,
      null,
      null,
      target: const LivePlaybackTarget('99'),
    );
    expect(content.preferences.last, saved);
  });

  group('VOD recovery per interruption', () {
    late _FakeEngine engine;
    late _FakeRepository repository;
    late _FakeContentRepository content;
    late PlaybackSession session;

    void setupSession() {
      engine = _FakeEngine(openDuration: const Duration(hours: 9));
      repository = _FakeRepository(autoResolve: true)
        ..resolvedMedia = _backupMedia();
      content = _FakeContentRepository();
      session = PlaybackSession(
        engine: engine,
        repository: repository,
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      session.configureSettings(
        AppSettings(autoPlay: true, resumePlayback: false),
      );
      addTearDown(session.close);
    }

    Future<void> open() => session.open(_detail('one'), _part('one'));

    void advance(int seconds) {
      engine.emit(
        engine.currentSnapshot.copyWith(position: Duration(seconds: seconds)),
      );
    }

    void fail(PlayerFailureKind kind) {
      engine.emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.failed,
          desiredPlaying: false,
        ),
      );
      engine._failures.add(
        PlayerFailure(kind, 'read failed', engine.currentSnapshot.generation),
      );
    }

    testWidgets(
      'a rejected proxy retries the original once at the confirmed position',
      (tester) async {
        setupSession();
        final original = Uri.https(
          'upos-sz-mirrorali.bilivideo.com',
          '/upgcxcode/track.m4s',
        );
        final base = _backupMedia();
        repository.resolvedMedia = PlaybackMedia(
          video: PlaybackTrack.online(
            urls: [original],
            preference: const DirectedTrafficCdn(),
            codec: base.video.codec,
            bandwidth: base.video.bandwidth,
          ),
          audio: base.audio,
          quality: base.quality,
          qualities: base.qualities,
          duration: base.duration,
          headers: base.headers,
        );
        await open();
        expect(engine.openedUris.single.host, 'proxy-tf-all-ws.bilivideo.com');
        advance(17);
        fail(PlayerFailureKind.networkRejected);
        await tester.pump(Duration.zero);
        expect(engine.openedUris.last, original);
        expect(
          engine.openOptions.last.startPosition,
          const Duration(seconds: 17),
        );
        fail(PlayerFailureKind.networkRejected);
        await tester.pump(Duration.zero);
        expect(engine.sources, hasLength(2));
        expect(repository.qualities, hasLength(1));
      },
    );

    testWidgets(
      'initial network failure prefers another host over a second signature',
      (tester) async {
        setupSession();
        final source = _backupMedia();
        PlaybackTrack signed(PlaybackTrack track) => PlaybackTrack(
          urls: [
            track.urls.first,
            track.urls.first.replace(query: 'k=other'),
            track.urls.last,
          ],
          codec: track.codec,
          bandwidth: track.bandwidth,
        );
        repository.resolvedMedia = PlaybackMedia(
          video: signed(source.video),
          audio: signed(source.audio!),
          quality: source.quality,
          qualities: source.qualities,
          duration: source.duration,
          headers: source.headers,
        );
        engine.nextOpenFailure = PlayerFailureKind.networkOpen;
        await open();
        expect(engine.openedUris, [
          source.video.urls.first,
          source.video.urls.last,
        ]);
        expect(
          (engine.sources.last as DashPairSource).audio!.uri,
          source.audio!.urls.last,
        );
      },
    );

    for (final otherHost in [true, false]) {
      testWidgets(
        'VOD underrun prefers a different host pair when available ($otherHost)',
        (tester) async {
          setupSession();
          final original = _backupMedia();
          PlaybackTrack withSignatures(PlaybackTrack track) => PlaybackTrack(
            urls: [
              track.urls.first,
              track.urls.first.replace(query: 'k=second'),
              if (otherHost) track.urls.last,
            ],
            codec: track.codec,
            bandwidth: track.bandwidth,
          );
          final media = PlaybackMedia(
            video: withSignatures(original.video),
            audio: withSignatures(original.audio!),
            quality: original.quality,
            qualities: original.qualities,
            duration: original.duration,
            headers: original.headers,
          );
          repository.resolvedMedia = media;
          await open();
          expect(engine.openedUris.single, media.video.urls.first);
          advance(27);
          fail(PlayerFailureKind.cacheUnderrun);
          await tester.pump(Duration.zero);
          final backup = engine.sources.last as DashPairSource;
          expect(backup.video.uri, media.video.urls.last);
          expect(backup.audio!.uri, media.audio!.urls.last);
          expect(
            engine.openOptions.last.startPosition,
            const Duration(seconds: 27),
          );
          expect(engine.openOptions.last.hasNetworkAlternative, isFalse);
          expect(repository.qualities, hasLength(1));
        },
      );
    }

    for (final startup in [true, false]) {
      testWidgets(
        'a later independent failure gets one retry after startup=$startup',
        (tester) async {
          setupSession();
          if (startup) engine.nextOpenFailure = PlayerFailureKind.networkOpen;
          await open();
          if (!startup) {
            advance(20);
            fail(PlayerFailureKind.cacheUnderrun);
            await tester.pump(Duration.zero);
          }
          expect(engine.sources, hasLength(2));
          expect(engine.confirmedRoutes, isEmpty);
          advance(21);
          advance(25);
          expect(engine.confirmedRoutes, [true]);
          fail(PlayerFailureKind.networkRead);
          await tester.pump(Duration.zero);
          expect(engine.sources, hasLength(3));
          expect(
            engine.openOptions.last.startPosition,
            const Duration(seconds: 25),
          );
          expect(repository.qualities, hasLength(1));
          fail(PlayerFailureKind.networkRejected);
          await tester.pump(const Duration(seconds: 4));
          expect(engine.sources, hasLength(3));
          expect(repository.qualities, hasLength(1));
          expect(session.error, isNotNull);
        },
      );
    }

    for (final stable in [false, true]) {
      testWidgets(
        'slowing down cannot retroactively confirm a retry (stable=$stable)',
        (tester) async {
          setupSession();
          await session.open(_detail('one'), _part('one'), rate: 2);
          advance(20);
          fail(PlayerFailureKind.networkRead);
          await tester.pump(Duration.zero);
          expect(engine.sources, hasLength(2));
          for (final pos in [20, 22, 24]) {
            engine.emit(
              engine.currentSnapshot.copyWith(
                position: Duration(seconds: pos),
                buffered: Duration(seconds: pos + 1),
              ),
            );
          }
          expect(engine.currentSnapshot.rate, 2);
          await session.setRate(1);
          expect(engine.confirmedRoutes, isEmpty);
          if (stable) {
            advance(25);
            expect(engine.confirmedRoutes, isEmpty);
            advance(26);
            expect(engine.confirmedRoutes, [true]);
          }
          fail(PlayerFailureKind.networkRead);
          await tester.pump(Duration.zero);
          expect(engine.sources, hasLength(stable ? 3 : 2));
          expect(repository.qualities, hasLength(1));
        },
      );
    }

    testWidgets('buffering interrupts the four seconds of confirmed progress', (
      tester,
    ) async {
      setupSession();
      await open();
      advance(20);
      fail(PlayerFailureKind.networkRead);
      await tester.pump(Duration.zero);
      advance(22);
      engine.emit(engine.currentSnapshot.copyWith(isBuffering: true));
      engine.emit(engine.currentSnapshot.copyWith(isBuffering: false));
      advance(25);
      expect(engine.confirmedRoutes, isEmpty);
      advance(26);
      expect(engine.confirmedRoutes, [true]);
    });

    testWidgets(
      'replaying cached frames up to the stall does not reset the retry',
      (tester) async {
        setupSession();
        await open();
        advance(30);
        fail(PlayerFailureKind.networkRead);
        await tester.pump(Duration.zero);
        await session.seek(const Duration(seconds: 20));
        advance(21);
        advance(29);
        advance(30);
        fail(PlayerFailureKind.networkRead);
        await tester.pump(Duration.zero);
        expect(engine.confirmedRoutes, isEmpty);
        expect(engine.sources, hasLength(2));
        expect(session.error, isNotNull);
      },
    );

    for (final kind in [
      PlayerFailureKind.networkRead,
      PlayerFailureKind.cacheUnderrun,
      PlayerFailureKind.videoInterrupted,
      PlayerFailureKind.networkRejected,
    ]) {
      testWidgets('refreshes both tracks at the confirmed position on $kind', (
        tester,
      ) async {
        setupSession();
        repository.resolvedMedia = _signedMedia(
          'old',
          expiredAudio: kind != PlayerFailureKind.networkRejected,
        );
        await open();
        await session.setRate(2);
        await session.setVolume(35);
        advance(7300);
        repository.resolvedMedia = _signedMedia('fresh');
        fail(kind);
        await tester.pump(Duration.zero);
        expect(repository.qualities, [80, 64]);
        expect(repository.codecs.last, VideoCodecPreference.hevc);
        final source = engine.sources.last as DashPairSource;
        expect(source.video.uri.host, 'fresh.example.test');
        expect(source.audio!.uri.path, '/high.m4s');
        expect(source.audio!.uri.host, 'fresh.example.test');
        final options = engine.openOptions.last;
        expect(options.startPosition, const Duration(seconds: 7300));
        expect(options.volume, 35);
        expect(options.rate, 2);
        expect(options.retainPresentation, true);
        expect(engine.currentSnapshot.desiredPlaying, true);
        expect(engine.sources, hasLength(2));
        advance(7301);
        advance(7305);
        expect(engine.confirmedRoutes, [false]);
        fail(PlayerFailureKind.networkRejected);
        await tester.pump(Duration.zero);
        expect(repository.qualities, hasLength(3));
      });
    }

    testWidgets(
      'an expired opening pair bypasses its backup and cannot recurse',
      (tester) async {
        setupSession();
        repository.resolvedMedia = _signedMedia('old', expiredAudio: true);
        engine.nextOpenFailure = PlayerFailureKind.networkOpen;
        engine.onOpenFailure = () {
          repository.resolvedMedia = _backupMedia();
          engine.nextOpenFailure = PlayerFailureKind.networkOpen;
        };
        await open();
        await tester.pump(const Duration(seconds: 3));
        await tester.pump(const Duration(seconds: 5));
        expect(repository.qualities, hasLength(2));
        expect(engine.openedUris.last, _backupMedia().video.urls.first);
        expect(engine.sources, hasLength(2));
        expect(session.error, isNotNull);
      },
    );

    testWidgets('a late refreshed pair cannot replace a new part', (
      tester,
    ) async {
      setupSession();
      await open();
      repository.autoResolve = false;
      fail(PlayerFailureKind.networkRejected);
      await tester.pump(Duration.zero);
      final request = repository.resolveCancellations['one']!;
      repository.autoResolve = true;
      await session.open(_detail('two'), _part('two'));
      expect(request.isCancelled, true);
      repository.pendingResolves['one']!.complete(_signedMedia('late'));
      await tester.pump();
      expect(session.part!.cid, 'two');
      expect(engine.openedUris, hasLength(2));
      expect(engine.openedUris.last.host, isNot('late.example.test'));
    });

    testWidgets('PGC refresh keeps the episode and respects a pending pause', (
      tester,
    ) async {
      setupSession();
      const episode = PgcPlaybackTarget('7');
      content.resolvedMedia = _signedMedia('old', expiredAudio: true);
      await session.open(null, null, target: episode);
      final pending = content.pending = Completer<PlaybackMedia>();
      fail(PlayerFailureKind.networkRead);
      await tester.pump(Duration.zero);
      await session.pause();
      pending.complete(_signedMedia('fresh'));
      await tester.pump();
      expect(content.targets, [episode, episode]);
      expect(repository.qualities, isEmpty);
      expect(engine.openedUris.last.host, 'fresh.example.test');
      expect(engine.currentSnapshot.desiredPlaying, false);
    });
  });

  group('interrupted DASH video recovery', () {
    late _FakeEngine engine;
    late _FakeRepository repository;
    late PlaybackSession session;
    var scope = 'guest';
    var epoch = 0;

    setUp(() async {
      scope = 'guest';
      epoch = 0;
      engine = _FakeEngine();
      repository = _FakeRepository(autoResolve: true);
      session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => scope,
        sessionEpoch: () => epoch,
      );
      session.configureSettings(
        AppSettings(autoPlay: true, resumePlayback: false),
      );
      await session.open(_detail('one'), _part('one'), quality: 64);
      await session.setRate(2);
      await session.setVolume(35);
    });
    tearDown(() => session.close());

    void interrupt({
      int? generation,
      PlayerFailureKind kind = PlayerFailureKind.networkRead,
    }) {
      engine.emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.failed,
          desiredPlaying: false,
          position: const Duration(seconds: 20),
        ),
      );
      engine._failures.add(
        PlayerFailure(
          kind,
          'video interrupted',
          generation ?? engine.currentSnapshot.generation,
        ),
      );
    }

    test(
      'reopens the current pair at the confirmed position without resolving',
      () async {
        final resolved = repository.qualities.length;
        interrupt();
        await _flush();
        expect(engine.openedUris.last, engine.openedUris.first);
        expect(engine.openOptions, hasLength(2));
        expect(repository.qualities.length, resolved);
        expect(
          engine.openOptions.last.startPosition,
          const Duration(seconds: 20),
        );
        expect(engine.openOptions.last.rate, 2);
        expect(engine.openOptions.last.volume, 35);
        expect(engine.openOptions.last.retainPresentation, true);
        expect(session.media?.quality, 64);
        expect(session.error, isNull);
      },
    );
    for (final kind in [
      PlayerFailureKind.nativePlayback,
      PlayerFailureKind.videoInterrupted,
    ]) {
      test('a terminal $kind offers manual retry', () async {
        interrupt(kind: kind);
        await _flush();
        expect(engine.openOptions, hasLength(1));
        expect(session.error, isNotNull);
        await session.retry();
        expect(engine.openOptions, hasLength(2));
        expect(session.error, isNull);
      });
    }
    for (final action in [
      'pause',
      'permission',
      'stop',
      'replace',
      'scope',
      'epoch',
      'close',
    ]) {
      test('$action cancels a queued recovery', () async {
        interrupt();
        switch (action) {
          case 'pause':
            await session.pause();
          case 'permission':
            await session.setPlaybackAllowed(false);
          case 'stop':
            await session.stop();
          case 'replace':
            await session.open(_detail('two'), _part('two'));
          case 'scope':
            scope = 'another';
          case 'epoch':
            epoch++;
          case 'close':
            await session.close();
        }
        await _flush();
        expect(engine.openOptions, hasLength(action == 'replace' ? 2 : 1));
      });
    }

    for (final allowed in [true, false]) {
      test(
        'pause/permission during resolution preserves user intent ($allowed)',
        () async {
          final pending = engine.nextOpen = Completer<void>();
          interrupt();
          await _flush();
          if (allowed) {
            await session.pause();
          } else {
            await session.setPlaybackAllowed(false);
          }
          pending.complete();
          await _flush();
          expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
          expect(engine.currentSnapshot.desiredPlaying, false);
        },
      );
    }

    test('stale native failure cannot reload the current source', () async {
      interrupt(generation: engine.currentSnapshot.generation - 1);
      await _flush();
      expect(engine.openOptions, hasLength(1));
    });
  });

  for (final (detached, initialMode, returnMode) in [
    for (final detached in [false, true])
      for (final (initialMode, returnMode) in [
        (WorkspaceNavigationMode.dualTabs, WorkspaceNavigationMode.dualTabs),
        (
          WorkspaceNavigationMode.singlePage,
          WorkspaceNavigationMode.singlePage,
        ),
        (WorkspaceNavigationMode.dualTabs, WorkspaceNavigationMode.singlePage),
      ])
        (detached, initialMode, returnMode),
  ]) {
    test(
      'media Back restores checkpoints from $initialMode to $returnMode after owner detached=$detached',
      () async {
        var epoch = 0;
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(
            navigationMode: initialMode,
            autoPlay: true,
            resumePlayback: false,
          ),
        );
        var owner = Object();
        session.attach(owner);
        await session.activate(owner, _detail('one'), _part('one'));
        await session.seek(const Duration(seconds: 24));
        await session.setRate(1.5);
        await session.pause();
        if (detached) {
          session.detach(owner);
          await _flush();
          owner = Object();
          session.attach(owner);
        }
        await session.activate(owner, _detail('two'), _part('two'));
        session.configureSettings(
          AppSettings(navigationMode: returnMode, resumePlayback: false),
        );
        await session.activate(owner, _detail('one'), _part('one'));
        expect(
          engine.openOptions.last.startPosition,
          const Duration(seconds: 24),
        );
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.maxSimultaneousPlayers, 1);
        await session.activate(owner, _detail('two'), _part('two'));
        epoch++;
        await session.activate(owner, _detail('one'), _part('one'));
        expect(
          engine.openOptions.last.startPosition,
          isNot(const Duration(seconds: 24)),
        );
      },
    );
  }

  for (final kind in [PlaybackMediaKind.progressive, PlaybackMediaKind.dash]) {
    test(
      'single local file uses progressive open; missing DASH audio still fails: $kind',
      () async {
        final engine = _FakeEngine();
        final pending = Completer<PlaybackMedia>()
          ..complete(
            PlaybackMedia(
              video: PlaybackTrack(
                urls: [Uri.file('C:/offline/media.mp4', windows: true)],
                codec: 'avc1',
                bandwidth: 1000,
              ),
              audio: null,
              quality: 80,
              qualities: const [80],
              duration: const Duration(minutes: 2),
              headers: const {},
              kind: kind,
            ),
          );
        final content = _FakeContentRepository()..pending = pending;
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(),
          contentRepository: content,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(
          _detail('1'),
          _part('101'),
          target: const OfflinePlaybackTarget('merged'),
        );
        if (kind == PlaybackMediaKind.progressive) {
          expect(session.error, isNull);
          expect(engine.sources.single, isA<ProgressiveSource>());
          expect(engine.openedUris.single.scheme, 'file');
          await session.togglePlaying();
          await session.seek(const Duration(seconds: 5));
          await session.pause();
          expect(engine.currentSnapshot.position, const Duration(seconds: 5));
        } else {
          expect(session.error, '未取得点播音频轨道');
          expect(engine.sources, isEmpty);
        }
      },
    );
  }

  for (final playing in [false, true]) {
    test(
      'confirmed silent DASH preserves playback intent=$playing and seek',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true)
          ..resolvedMedia = PlaybackMedia(
            video: PlaybackTrack(
              urls: [Uri.https('cdn.example', '/silent.mp4')],
              codec: 'avc1',
              bandwidth: 1000,
            ),
            audio: null,
            isIntentionallySilent: true,
            quality: 80,
            qualities: const [80],
            duration: const Duration(minutes: 2),
            headers: const {},
          );
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(
          _detail('one'),
          _part('one'),
          desiredPlaying: playing,
        );
        expect(session.error, isNull);
        final source = engine.sources.single as DashPairSource;
        expect(source.isIntentionallySilent, isTrue);
        expect(source.audio, isNull);
        expect(session.canListen, isFalse);
        expect(engine.currentSnapshot.desiredPlaying, playing);
        await session.seek(const Duration(seconds: 5));
        expect(engine.currentSnapshot.position, const Duration(seconds: 5));
      },
    );
  }

  for (final cause in [
    'chapters',
    'chapterFailure',
    'metadataFailure',
    'disabled',
    'hidden',
    'offline',
    'live',
  ]) {
    test(
      'high energy waits for chapters, never blocks open, and skips $cause',
      () async {
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          contentRepository: _FakeContentRepository(),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(highEnergyProgressEnabled: cause != 'disabled'),
        );
        session.setHighEnergySurfaceVisible(Object(), cause != 'hidden');
        await session.open(
          _detail('one'),
          _part('one'),
          target: switch (cause) {
            'offline' => const OfflinePlaybackTarget('1'),
            'live' => const LivePlaybackTarget('1'),
            _ => null,
          },
        );
        expect(session.media, isNotNull);
        expect(metadata.highEnergyPending, isEmpty);
        if (cause == 'metadataFailure') {
          metadata.metadataPending['one']?.completeError(
            const AppFailure(AppFailureKind.network, 'metadata failed'),
          );
        } else {
          metadata.metadataPending['one']?.complete(
            PlaybackMetadata(
              subtitles: const [],
              chapters: cause == 'chapters'
                  ? _timelineMetadata.chapters
                  : const [],
              chapterFailure: cause == 'chapterFailure'
                  ? const AppFailure(AppFailureKind.protocol, 'bad chapters')
                  : null,
            ),
          );
        }
        await _flush();
        await session.ensureHighEnergy();
        expect(metadata.highEnergyPending, isEmpty);
        expect(session.highEnergy.value, isNull);
      },
    );
  }
  for (final cause in [
    'source',
    'setting',
    'hidden',
    'account',
    'epoch',
    'stop',
  ]) {
    test('late high energy is rejected after $cause', () async {
      var scope = 'guest';
      var epoch = 0;
      final surface = Object();
      final metadata = _FakeMetadataRepository();
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => scope,
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(highEnergyProgressEnabled: true));
      session.setHighEnergySurfaceVisible(surface, true);
      await session.open(_detail('one'), _part('one'));
      metadata.metadataPending['one']?.complete(
        const PlaybackMetadata(subtitles: [], chapters: []),
      );
      await _flush();
      expect(metadata.highEnergyPending, hasLength(1));
      switch (cause) {
        case 'source':
          await session.open(_detail('two'), _part('two'));
        case 'setting':
          session.configureSettings(
            AppSettings(highEnergyProgressEnabled: false),
          );
        case 'hidden':
          session.setHighEnergySurfaceVisible(surface, false);
        case 'account':
          scope = 'other';
        case 'epoch':
          epoch++;
        case 'stop':
          await session.stop();
      }
      if (cause != 'account' && cause != 'epoch') {
        expect(metadata.highEnergyTokens['one']?.isCancelled, isTrue);
      }
      metadata.highEnergyPending['one']?.complete(_highEnergyTrend);
      await _flush();
      expect(session.highEnergy.value, isNull);
    });
  }
  test('high energy uses only its notifier, reuses seeks and rejects span mismatch', () async {
    final metadata = _FakeMetadataRepository();
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: _FakeRepository(autoResolve: true),
      metadataRepository: metadata,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    session.configureSettings(AppSettings(highEnergyProgressEnabled: true));
    session.setHighEnergySurfaceVisible(Object(), true);
    await session.open(_detail('one'), _part('one'));
    metadata.metadataPending['one']?.complete(
      const PlaybackMetadata(subtitles: [], chapters: []),
    );
    await _flush();
    var notifications = 0;
    session.addListener(() => notifications++);
    metadata.highEnergyPending['one']?.complete(_highEnergyTrend);
    await _flush();
    expect(session.highEnergy.value, same(_highEnergyTrend));
    expect(notifications, 0);
    await session.seek(const Duration(seconds: 15));
    await session.ensureHighEnergy();
    expect(metadata.highEnergyCalls, ['one']);
    await session.open(_detail('two'), _part('two'));
    metadata.metadataPending['two']?.complete(
      const PlaybackMetadata(subtitles: [], chapters: []),
    );
    await _flush();
    metadata.highEnergyPending['two']?.complete(
      HighEnergyTrend(
        step: const Duration(seconds: 45),
        span: const Duration(seconds: 4479),
        points: _highEnergyTrend.points,
      ),
    );
    await _flush();
    expect(session.highEnergy.value, isNull);
    expect(session.error, isNull);
  });

  for (final scenario in [
    'timeout',
    'network',
    'unchanged',
    'expired backup',
    'pin during refresh',
    'different room',
    'offline',
    'permission',
    'unconfirmed',
    'pause',
    'switch',
  ]) {
    testWidgets('live refresh fallback after rejection: $scenario', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final urls = [
        Uri.parse('https://primary.test/stream.m3u8'),
        Uri.parse(
          'https://backup.test/stream.m3u8${scenario == 'expired backup' ? '?deadline=1' : ''}',
        ),
      ];
      PlaybackMedia live(List<Uri> lines, {String room = '42'}) =>
          PlaybackMedia(
            liveRoomId: room,
            video: PlaybackTrack(urls: lines, codec: 'avc', bandwidth: 0),
            audio: null,
            quality: 400,
            qualities: const [400],
            duration: Duration.zero,
            headers: const {},
            kind: PlaybackMediaKind.liveHls,
          );
      final content = _FakeContentRepository()..resolvedMedia = live(urls);
      var checks = 0;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        isRoomLive: scenario == 'unconfirmed'
            ? null
            : (_, _) async {
                checks++;
                return true;
              },
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      final response = content.pending = Completer<PlaybackMedia>();
      void reject() => engine._failures.add(
        PlayerFailure(
          PlayerFailureKind.networkRejected,
          '403',
          engine.currentSnapshot.generation,
        ),
      );
      reject();
      await tester.pump(Duration.zero);
      reject();
      await tester.pump(Duration.zero);
      expect(content.targets, hasLength(2));
      expect(checks, scenario == 'unconfirmed' ? 0 : 1);
      final cancellation = content.cancellations.last;
      if (scenario == 'pin during refresh') await session.changeLiveLine(0);
      if (scenario == 'pause') await session.pause();
      if (scenario == 'switch') {
        content.resolvedMedia = live(urls, room: '43');
        await session.open(null, null, target: const LivePlaybackTarget('43'));
      }
      switch (scenario) {
        case 'timeout':
          await tester.pump(const Duration(seconds: 9));
          response.complete(live([Uri.parse('https://late.test/new.m3u8')]));
        case 'unchanged':
          response.complete(live([urls.first]));
        case 'different room':
          response.complete(live(urls, room: '43'));
        case 'offline':
          response.completeError(
            const AppFailure(AppFailureKind.playback, 'off air'),
          );
        case 'permission':
          response.completeError(
            const AppFailure(AppFailureKind.permission, 'denied'),
          );
        default:
          response.completeError(
            const AppFailure(AppFailureKind.network, 'unavailable'),
          );
      }
      await tester.pump(const Duration(seconds: 1));
      expect(cancellation.isCancelled, isTrue);
      expect(session.isRecovering, isFalse);
      final fallback = ['timeout', 'network', 'unchanged'].contains(scenario);
      expect(engine.openedUris, [
        urls.first,
        if (fallback) urls.last,
        if (scenario == 'switch') urls.first,
      ]);
      if (fallback) {
        expect(session.error, isNull);
        expect(session.liveLine, 1);
        reject();
        await tester.pump(const Duration(seconds: 1));
        expect(engine.openedUris, urls);
        expect(content.targets, hasLength(2));
        expect(checks, 1);
      }
    });
  }

  testWidgets(
    'live third retry renews exhausted URLs and charges one attempt',
    (tester) async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 2;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        isRoomLive: (_, _) async => true,
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      final urls = session.media!.video.urls;
      void failRead() => engine._failures.add(
        PlayerFailure(
          PlayerFailureKind.networkRead,
          'read',
          engine.currentSnapshot.generation,
        ),
      );
      for (final uri in urls) {
        failRead();
        await tester.pump(Duration.zero);
        expect(engine.openedUris.last, uri);
      }
      expect(content.targets, hasLength(1));
      content.liveLineCount = 3;
      failRead();
      await tester.pump(const Duration(milliseconds: 400));
      expect(content.targets, hasLength(1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(content.targets, hasLength(2));
      expect(engine.openedUris.last.path, '/live-2.m3u8');
      failRead();
      await tester.pump(const Duration(seconds: 5));
      expect(engine.sources, hasLength(4));
      expect(content.targets, hasLength(2));
      expect(session.error, isNotNull);
    },
  );
  for (final scenario in [
    'reordered',
    'missing',
    'quality',
    'protocol',
    'pause',
    'timeout',
    'expired',
    'unchanged',
  ]) {
    testWidgets('live refresh keeps the pinned endpoint: $scenario', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 2;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        isRoomLive: (_, _) async => true,
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      await session.changeLiveLine(1);
      final source = session.media!;
      final selected = engine.openedUris.last;
      final renewed = selected.replace(query: 'sign=renewed');
      final opens = engine.sources.length;
      final resolutions = content.targets.length;
      final response = content.pending = Completer<PlaybackMedia>();
      final rejection = PlayerFailure(
        PlayerFailureKind.networkRejected,
        '403',
        engine.currentSnapshot.generation,
      );
      engine._failures.add(rejection);
      await tester.pump(Duration.zero);
      engine._failures.add(rejection);
      await tester.pump(Duration.zero);
      expect(content.targets.length, resolutions + 1);
      expect(content.qualities.last, source.quality);
      if (scenario == 'pause') await session.pause();
      if (scenario == 'timeout') await tester.pump(const Duration(seconds: 9));
      response.complete(
        PlaybackMedia(
          video: PlaybackTrack(
            urls: [
              if (scenario == 'unchanged')
                selected
              else if (scenario == 'expired')
                selected.replace(query: 'deadline=1')
              else if (scenario != 'missing')
                renewed,
              source.video.urls.first,
            ],
            codec: source.video.codec,
            bandwidth: 0,
          ),
          audio: null,
          quality: scenario == 'quality' ? 999 : source.quality,
          qualities: source.qualities,
          duration: Duration.zero,
          headers: const {},
          kind: scenario == 'protocol'
              ? PlaybackMediaKind.liveFlv
              : source.kind,
        ),
      );
      await tester.pump();
      expect(session.isRecovering, isFalse);
      expect(content.cancellations.last.isCancelled, isTrue);
      expect(engine.sources.length, opens + (scenario == 'reordered' ? 1 : 0));
      if (scenario == 'reordered') {
        expect(session.liveLine, 0);
        expect(engine.openedUris.last, renewed);
      } else if (scenario != 'pause') {
        expect(session.error, isNotNull);
      }
    });
  }
  testWidgets(
    'terminal live reads retry the selected line with a bound and respect pause',
    (tester) async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 2;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      await session.changeLiveLine(1);
      final resolutions = content.targets.length;
      final initialOpens = engine.sources.length;
      final selected = engine.openedUris.last;
      void terminateRead() {
        engine.emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.failed,
            desiredPlaying: false,
          ),
        );
        engine._failures.add(
          PlayerFailure(
            PlayerFailureKind.liveReadTerminated,
            '直播读取中断',
            engine.currentSnapshot.generation,
          ),
        );
      }

      for (var i = 0; i < 3; i++) {
        terminateRead();
        expect(session.isRecovering, isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(engine.sources.length, initialOpens + i);
        await tester.pump(const Duration(seconds: 1));
        expect(engine.openedUris.last, selected);
        expect(engine.sources.length, initialOpens + i + 1);
        expect(engine.openOptions.last.startPosition, Duration.zero);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
      }
      terminateRead();
      expect(session.isRecovering, isFalse);
      expect(session.error, isNotNull);
      expect(content.targets.length, resolutions + 1);
      await session.retry();
      terminateRead();
      expect(session.isRecovering, isTrue);
      await session.pause();
      final opensBeforePause = engine.sources.length;
      await tester.pump(const Duration(seconds: 4));
      expect(engine.sources.length, opensBeforePause);
      expect(session.isRecovering, isFalse);
    },
  );

  for (final kind in [
    PlaybackMediaKind.liveHls,
    PlaybackMediaKind.liveFlv,
    PlaybackMediaKind.progressive,
  ]) {
    for (final outcome in ['on air', 'offline', 'pause', 'unavailable']) {
      testWidgets('live $kind EOF checks room status once: $outcome', (
        tester,
      ) async {
        final engine = _FakeEngine();
        final response = Completer<bool>();
        final requests = <RequestCancellation>[];
        final roomIds = <String>[];
        final decisions = <(int, LiveRecoveryOutcome)>[];
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(),
          contentRepository: _FakeContentRepository()..liveKind = kind,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
          isRoomLive: (room, token) {
            roomIds.add(room.roomId);
            requests.add(token);
            return response.future;
          },
          onLiveRecovery: (generation, decision) =>
              decisions.add((generation, decision)),
        );
        addTearDown(session.close);
        await session.open(null, null, target: const LivePlaybackTarget('42'));
        final opens = engine.sources.length;
        final generation = engine.currentSnapshot.generation;
        expect(
          engine.currentSnapshot.phase,
          PlaybackPhase.playing,
          reason: session.error,
        );
        engine.emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.ended,
            desiredPlaying: false,
          ),
        );
        expect(
          session.isRecovering,
          isTrue,
          reason:
              'kind=${session.media?.kind} phase=${session.snapshots.value.phase}',
        );
        await tester.pump(const Duration(seconds: 3));
        expect(roomIds, [
          '42',
        ], reason: 'recovering=${session.isRecovering} error=${session.error}');
        expect(requests, hasLength(1));
        if (outcome == 'pause') {
          await session.pause();
          expect(requests.single.isCancelled, isTrue);
        }
        if (outcome == 'unavailable') {
          response.completeError(TimeoutException('room status'));
        } else {
          response.complete(outcome != 'offline');
        }
        await tester.pump();
        expect(engine.sources.length, opens + (outcome == 'on air' ? 1 : 0));
        expect(session.isRecovering, isFalse);
        expect(session.error != null, outcome == 'unavailable');
        expect(decisions, switch (outcome) {
          'on air' => [(generation, LiveRecoveryOutcome.roomLive)],
          'offline' => [(generation, LiveRecoveryOutcome.roomOffline)],
          'unavailable' => [
            (generation, LiveRecoveryOutcome.statusUnavailable),
          ],
          _ => isEmpty,
        });
      });
    }
  }

  testWidgets(
    'FLV EOF before first frame also uses the remaining reconnect budget',
    (tester) async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.liveReadTerminated;
      engine.onOpenFailure = () =>
          engine.nextOpenFailure = PlayerFailureKind.liveReadTerminated;
      final content = _FakeContentRepository()
        ..liveKind = PlaybackMediaKind.liveFlv;
      final outcomes = <LiveRecoveryOutcome>[];
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        isRoomLive: (_, _) async => true,
        onLiveRecovery: (_, outcome) => outcomes.add(outcome),
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      for (var retry = 0; retry < 3; retry++) {
        expect(session.isRecovering, isTrue);
        await tester.pump(const Duration(seconds: 3));
      }
      await tester.pump(const Duration(seconds: 6));
      expect(outcomes, [
        ...List.filled(3, LiveRecoveryOutcome.roomLive),
        LiveRecoveryOutcome.retryLimit,
      ]);
      expect(engine.sources, hasLength(4));
      expect(engine.openedUris.toSet(), hasLength(1));
      expect(content.targets, hasLength(2));
      expect(session.isRecovering, isFalse);
      expect(session.error, isNotNull);
    },
  );

  for (final kind in [PlaybackMediaKind.liveHls, PlaybackMediaKind.liveFlv]) {
    test('live buffering identity reaches the backend: $kind', () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()
        ..pending = (Completer<PlaybackMedia>()
          ..complete(
            PlaybackMedia(
              video: PlaybackTrack(
                urls: [Uri.parse('https://example.test/live')],
                codec: 'avc',
                bandwidth: 0,
              ),
              audio: null,
              quality: 400,
              qualities: const [400],
              duration: Duration.zero,
              headers: const {},
              kind: kind,
            ),
          ));
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('42'));
      expect(session.error, isNull);
      final source = engine.sources.single;
      expect(switch (source) {
        ManifestSource(:final isLive) ||
        ProgressiveSource(:final isLive) => isLive,
        _ => false,
      }, isTrue);
    });
  }

  for (final quality in AppSettings.supportedQualities) {
    test(
      'new video and PGC owners use configured default qn $quality',
      () async {
        final repository = _FakeRepository(autoResolve: true);
        final content = _FakeContentRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: repository,
          contentRepository: content,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(preferredQuality: quality, resumePlayback: false),
        );
        final video = Object(), pgc = Object();
        session.attach(video);
        session.attach(pgc);
        await session.activate(video, _detail('video'), _part('video'));
        expect(repository.qualities.single, quality);
        await session.activate(
          pgc,
          null,
          null,
          target: const PgcPlaybackTarget('7'),
        );
        expect(content.qualities.single, quality);
        expect(session.requestedQuality, quality);
      },
    );
  }

  for (final quality in [0, 250, 400, 20000]) {
    test('new live owner uses its own default qn $quality', () async {
      final content = _FakeContentRepository();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: repository,
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(preferredQuality: 120, preferredLiveQuality: quality),
      );
      final video = Object(), live = Object(), pgc = Object();
      for (final owner in [video, live, pgc]) {
        session.attach(owner);
      }
      await session.activate(video, _detail('video'), _part('video'));
      expect(repository.qualities.last, 120);
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('42'),
      );
      expect(content.qualities.last, quality);
      expect(session.requestedQuality, quality);
      await session.activate(
        pgc,
        null,
        null,
        target: const PgcPlaybackTarget('7'),
      );
      expect(content.qualities.last, 120);
    });
  }

  test(
    'live default changes affect new rooms and preserve retained selections',
    () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 2;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final live = Object(), other = Object();
      session.attach(live);
      session.attach(other);
      session.configureSettings(AppSettings(preferredLiveQuality: 250));
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('42'),
      );
      await session.changeQuality(400);
      await session.changeLiveLine(1);
      final opens = engine.sources.length;
      session.configureSettings(AppSettings(preferredLiveQuality: 0));
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('42'),
      );
      expect(engine.sources.length, opens);
      expect(session.requestedQuality, 400);
      expect(session.liveLine, 1);
      await session.activate(other, _detail('video'), _part('video'));
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('42'),
      );
      expect(content.qualities.last, 400);
      expect(session.liveLine, 1);
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('43'),
      );
      expect(content.qualities.last, 0);
      expect(session.liveLine, 0);
      session.configureSettings(AppSettings(preferredLiveQuality: 10000));
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('44'),
      );
      expect(content.qualities.last, 10000);
    },
  );

  test(
    'new live rooms play with VOD autoplay off, subject to permission',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository(),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(autoPlay: false));
      final video = Object(), live = Object();
      session.attach(video);
      session.attach(live);
      await session.activate(video, _detail('video'), _part('video'));
      expect(engine.currentSnapshot.desiredPlaying, isFalse);

      const firstRoom = LivePlaybackTarget('42');
      await session.activate(live, null, null, target: firstRoom);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.pause();

      await session.setPlaybackAllowed(false);
      await session.activate(
        live,
        null,
        null,
        target: const LivePlaybackTarget('43'),
      );
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      await session.setPlaybackAllowed(true);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);

      await session.activate(live, null, null, target: firstRoom);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
    },
  );

  test(
    'live line and quality switches preserve pause, volume and server order',
    () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 3;
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: progress,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(mediaCdn: MediaCdnPreference.tencent),
      );
      await session.open(
        null,
        null,
        quality: 10000,
        target: const LivePlaybackTarget('8'),
      );
      await session.pause();
      await session.setVolume(37);
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 45)),
      );
      await session.changeLiveLine(2);
      expect(session.liveLine, 2);
      expect(content.qualities, [10000]);
      expect(engine.openedUris.last.path, '/live-2.m3u8');
      expect(engine.openOptions.last.startPosition, Duration.zero);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.currentSnapshot.volume, 37);
      expect(engine.currentSnapshot.rate, 1);
      await session.changeQuality(400);
      expect(content.qualities.last, 400);
      expect(session.media?.quality, 400);
      expect(session.liveLine, 2);
      await session.changeQuality(0);
      expect(content.qualities.last, 0);
      expect(session.requestedQuality, 0);
      expect(session.media?.quality, 400);
      expect(session.liveLine, 2);
      final opens = engine.openOptions.length;
      await session.changeLiveLine(-1);
      await session.changeLiveLine(3);
      await session.changeLiveLine(2);
      expect(engine.openOptions.length, opens);
      content.liveLineCount = 1;
      await session.retry();
      expect(session.liveLine, 0);
      expect(session.auxiliaryMessage, contains('主线'));
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.open(null, null, target: const LivePlaybackTarget('9'));
      expect(session.liveLine, 0);
      expect(progress.writes, isEmpty);
      expect(engine.seekTargets, isEmpty);
      expect(engine.maxSimultaneousPlayers, 1);
    },
  );

  test(
    'live failed line preserves the selected server for manual retry',
    () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 3;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(
        null,
        null,
        quality: 400,
        target: const LivePlaybackTarget('8'),
      );
      engine.nextOpenFailure = PlayerFailureKind.nativePlayback;
      await session.changeLiveLine(1);
      expect(engine.openedUris.map((uri) => uri.path), [
        '/live-0.m3u8',
        '/live-1.m3u8',
      ]);
      expect(session.liveLine, 1);
      expect(session.error, isNotNull);
    },
  );

  for (final invalidation in ['new-room', 'account', 'close']) {
    test('pending live switch cannot outlive $invalidation', () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository()..liveLineCount = 2;
      var epoch = 0;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      await session.open(null, null, target: const LivePlaybackTarget('8'));
      final gate = Completer<void>();
      engine.nextStop = gate;
      final switching = session.changeLiveLine(1);
      await _flush();
      expect(content.qualities, hasLength(1));
      if (invalidation == 'new-room') {
        await session.open(null, null, target: const LivePlaybackTarget('9'));
      } else if (invalidation == 'account') {
        epoch++;
      } else {
        await session.close();
      }
      final opens = engine.openOptions.length;
      gate.complete();
      await switching;
      expect(engine.openOptions.length, opens);
      if (invalidation == 'new-room') {
        expect(session.contentTarget, const LivePlaybackTarget('9'));
        expect(session.liveLine, 0);
      }
    });
  }

  const loudness = AudioLoudness(
    measuredI: -16.7,
    normalTargetI: -14,
    highDynamicTargetI: -24,
    undersizedTargetI: -28,
  );
  for (final pgc in [false, true]) {
    test(
      'normalization preserves playback and follows source changes: PGC=$pgc',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository(autoResolve: true)
          ..loudness = loudness;
        final content = _FakeContentRepository()..loudness = loudness;
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          contentRepository: content,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        var settings = AppSettings(
          audioNormalization: AudioNormalizationMode.standard,
        );
        session.configureSettings(settings);
        Future<void> open(String id) => pgc
            ? session.open(null, null, target: PgcPlaybackTarget(id))
            : session.open(_detail(id), _part(id));
        await open('one');
        expect(engine.openOptions.last.audioGainDb, closeTo(2.7, 1e-9));
        expect(engine.audioGainDb, closeTo(2.7, 1e-9));
        await session.setVolume(35);
        await session.setRate(1.5);
        await session.seek(const Duration(seconds: 9));
        await session.pause();
        final generation = engine.currentSnapshot.generation;
        settings = settings.copyWith(
          audioNormalization: AudioNormalizationMode.highDynamic,
        );
        session.configureSettings(settings);
        await _flush();
        expect(engine.audioGainDb, closeTo(-7.3, 1e-9));
        expect(engine.openOptions.length, 1);
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.currentSnapshot.volume, 35);
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.position, const Duration(seconds: 9));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        await session.changeQuality(64);
        expect(engine.openOptions.last.audioGainDb, closeTo(-7.3, 1e-9));
        expect(engine.currentSnapshot.volume, 35);
        repository.loudness = null;
        content.loudness = null;
        await open('two');
        expect(engine.audioGainDb, 0);
        expect(engine.openOptions.last.audioGainDb, 0);
        await session.open(null, null, target: const LivePlaybackTarget('3'));
        expect(engine.audioGainDb, 0);
      },
    );
  }

  test(
    'settings changed during native open win before playback begins',
    () async {
      final gate = Completer<void>();
      final engine = _FakeEngine()..nextOpen = gate;
      final repository = _FakeRepository(autoResolve: true)
        ..loudness = loudness;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(audioNormalization: AudioNormalizationMode.standard),
      );
      final opening = session.open(_detail('one'), _part('one'));
      await _flush();
      expect(engine.openOptions.single.audioGainDb, closeTo(2.7, 1e-9));
      session.configureSettings(
        AppSettings(audioNormalization: AudioNormalizationMode.highDynamic),
      );
      gate.complete();
      await opening;
      expect(engine.audioGainDb, closeTo(-7.3, 1e-9));
      expect(engine.playCount, 1);
    },
  );

  test('rapid gain changes coalesce and stale completion cannot affect a new source', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true)..loudness = loudness;
    var scope = 'first';
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => scope,
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    engine.gainCalls.clear();
    final gate = Completer<void>();
    engine.nextGain = gate;
    session.configureSettings(
      AppSettings(audioNormalization: AudioNormalizationMode.standard),
    );
    session.configureSettings(
      AppSettings(audioNormalization: AudioNormalizationMode.highDynamic),
    );
    session.configureSettings(
      AppSettings(audioNormalization: AudioNormalizationMode.off),
    );
    expect(engine.gainCalls.length, 1);
    gate.complete();
    await _flush();
    expect(engine.gainCalls.length, 2);
    expect(engine.audioGainDb, 0);
    final stale = Completer<void>();
    engine.nextGain = stale;
    session.configureSettings(
      AppSettings(audioNormalization: AudioNormalizationMode.standard),
    );
    await _flush();
    scope = 'second';
    await session.stop();
    repository.loudness = null;
    final opening = session.open(_detail('two'), _part('two'));
    await _flush();
    stale.completeError(
      const PlayerFailure(
        PlayerFailureKind.nativePlayback,
        'old gain failure',
        1,
      ),
    );
    await opening;
    expect(engine.audioGainDb, 0);
    expect(session.error, isNull);
  });

  test(
    'startup overlaps independent stages but waits before native open',
    () async {
      var now = Duration.zero;
      final diagnostics = PlaybackStartupDiagnostics(now: () => now);
      final stopped = Completer<void>();
      final local = Completer<Duration?>();
      final engine = _FakeEngine()..nextStop = stopped;
      final repository = _FakeRepository();
      final progress = _FakeProgress()..nextRead = local;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: progress,
        accountScope: () => 'guest',
        startupDiagnostics: diagnostics,
      );
      addTearDown(session.close);
      final opening = session.open(_detail('one'), _part('one'));
      await _flush();
      expect(repository.pendingResolves, contains('one'));
      expect(progress.nextRead, isNull);
      now = const Duration(milliseconds: 5);
      local.complete(const Duration(seconds: 7));
      await _flush();
      expect(engine.openOptions, isEmpty);
      now = const Duration(milliseconds: 10);
      stopped.complete();
      await _flush();
      expect(repository.pendingResolves, contains('one'));
      expect(engine.openOptions, isEmpty);
      now = const Duration(milliseconds: 20);
      repository.completeResolve('one');
      await _flush();
      expect(progress.nextRead, isNull);
      await opening;
      expect(
        engine.openOptions.single.startPosition,
        const Duration(seconds: 7),
      );
      expect(diagnostics.samples.map((s) => s.stage), [
        PlaybackStartupStage.saveProgress,
        PlaybackStartupStage.localResumeRead,
        PlaybackStartupStage.stopPrevious,
        PlaybackStartupStage.resolve,
        PlaybackStartupStage.nativeOpen,
        PlaybackStartupStage.playAndAudioReady,
      ]);
      expect(diagnostics.samples.map((s) => s.elapsed.inMilliseconds), [
        0,
        5,
        10,
        20,
        0,
        0,
      ]);
      expect(
        diagnostics.samples
            .singleWhere((s) => s.stage == PlaybackStartupStage.nativeOpen)
            .startedAt,
        const Duration(milliseconds: 20),
      );
      for (final sample in diagnostics.samples.where(
        (s) =>
            s.stage == PlaybackStartupStage.stopPrevious ||
            s.stage == PlaybackStartupStage.resolve ||
            s.stage == PlaybackStartupStage.localResumeRead,
      )) {
        expect(sample.startedAt, Duration.zero);
      }
      expect(engine.maxSimultaneousPlayers, 1);
    },
  );

  test(
    'startup waits for release after data is ready and preserves pause intent',
    () async {
      final stopped = Completer<void>();
      final engine = _FakeEngine()..nextStop = stopped;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = const Duration(seconds: 11),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final opening = session.open(_detail('one'), _part('one'));
      await _flush();
      expect(engine.openedUris, isEmpty);
      await session.pause();
      stopped.complete();
      await opening;
      expect(
        engine.openOptions.single.startPosition,
        const Duration(seconds: 11),
      );
      expect(engine.playCount, 0);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.maxSimultaneousPlayers, 1);
    },
  );

  test(
    'startup settles all failing operations before reporting a failure',
    () async {
      final stopped = Completer<void>();
      final local = Completer<Duration?>();
      final engine = _FakeEngine()..nextStop = stopped;
      final repository = _FakeRepository();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress()..nextRead = local,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      var finished = false;
      final opening = session
          .open(_detail('one'), _part('one'))
          .then((_) => finished = true);
      await _flush();
      repository.pendingResolves['one']!.completeError(
        StateError('resolve failed'),
      );
      local.completeError(StateError('read failed'));
      await _flush();
      expect(finished, isFalse);
      expect(engine.openedUris, isEmpty);
      stopped.completeError(StateError('release failed'));
      await opening;
      expect(finished, isTrue);
      expect(session.error, isNotNull);
      expect(
        session.startupDiagnostics.samples.where((s) => !s.completed),
        hasLength(3),
      );
    },
  );

  test('startup late errors from a superseded source cannot replace the new source', () async {
    final stopped = Completer<void>();
    final engine = _FakeEngine()..nextStop = stopped;
    final repository = _FakeRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    final old = session.open(_detail('one'), _part('one'));
    await _flush();
    final current = session.open(_detail('two'), _part('two'));
    await _flush();
    expect(repository.resolveCancellations['one']!.isCancelled, isTrue);
    repository.completeResolve('two');
    await current;
    repository.pendingResolves['one']!.completeError(
      StateError('late resolution'),
    );
    stopped.completeError(StateError('late release'));
    await old;
    expect(session.part?.cid, 'two');
    expect(session.error, isNull);
    expect(engine.openedUris, hasLength(1));
    expect(engine.maxSimultaneousPlayers, 1);
  });

  for (final fail in [false, true]) {
    test(
      'startup discards obsolete account epoch after parallel work fail=$fail',
      () async {
        var epoch = 1;
        final stopped = Completer<void>();
        final engine = _FakeEngine()..nextStop = stopped;
        final repository = _FakeRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'user:1',
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        final opening = session.open(_detail('one'), _part('one'));
        await _flush();
        epoch++;
        if (fail) {
          repository.pendingResolves['one']!.completeError(
            StateError('old account'),
          );
        } else {
          repository.completeResolve('one');
        }
        stopped.complete();
        await opening;
        expect(engine.openedUris, isEmpty);
        expect(engine.playCount, 0);
        expect(session.error, isNull);
      },
    );
  }

  test(
    'startup retains the progress save barrier before parallel work',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: progress,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      final saved = Completer<void>();
      final local = Completer<Duration?>();
      progress.nextWrite = saved;
      progress.nextRead = local;
      final stops = engine.stopCount;
      final resolves = repository.qualities.length;
      final opening = session.open(_detail('two'), _part('two'));
      await _flush();
      expect(engine.stopCount, stops);
      expect(repository.qualities.length, resolves);
      expect(progress.nextRead, same(local));
      saved.complete();
      await _flush();
      expect(engine.stopCount, stops + 1);
      expect(repository.qualities.length, resolves + 1);
      expect(progress.nextRead, isNull);
      local.complete(const Duration(seconds: 8));
      await opening;
      expect(engine.openOptions.last.startPosition, const Duration(seconds: 8));
    },
  );

  test('startup reads local resume when enabled during resolution', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository();
    final local = Completer<Duration?>();
    final progress = _FakeProgress()..nextRead = local;
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: progress,
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    session.configureSettings(AppSettings(resumePlayback: false));
    final opening = session.open(_detail('one'), _part('one'));
    await _flush();
    expect(progress.nextRead, same(local));
    session.configureSettings(AppSettings(resumePlayback: true));
    repository.completeResolve('one');
    await _flush();
    expect(progress.nextRead, isNull);
    expect(engine.openedUris, isEmpty);
    local.complete(const Duration(seconds: 23));
    await opening;
    expect(
      engine.openOptions.single.startPosition,
      const Duration(seconds: 23),
    );
  });

  test(
    'identical settings leave danmaku scheduling and caches untouched',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => Duration.zero,
      );
      addTearDown(session.close);
      final settings = AppSettings(danmakuBlockedWords: ['blocked', 'Visible']);
      session.configureSettings(settings);
      await session.open(_detail('one'), _part('one'));
      repository.pendingComments['one:1']!.complete([_comment('visible', 0)]);
      await _flush();
      session.danmaku.setViewport(width: 800, height: 450);
      final visible = session.danmaku.frame().single;
      final builds = session.danmaku.textLayoutBuildCount;
      var notifications = 0;
      session.danmaku.addListener(() => notifications++);
      session.configureSettings(settings.copyWith());
      session.configureSettings(
        settings.copyWith(showCollapsedProgress: false),
      );
      expect(notifications, 0);
      expect(session.danmaku.frame().single.event.id, visible.event.id);
      expect(session.danmaku.textLayoutBuildCount, builds);
      session.configureSettings(
        settings.copyWith(danmakuBlockedWords: ['blocked', 'visible']),
      );
      expect(session.danmaku.frame(), isEmpty);
      expect(notifications, 1);
    },
  );

  test(
    'hidden playback cancels comment work and restores the confirmed window',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(
        autoResolve: true,
        mediaDuration: const Duration(minutes: 30),
      );
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => Duration.zero,
      );
      addTearDown(session.close);
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, _detail('one'), _part('one'));
      repository.pendingComments['one:1']!.complete([_comment('old', 0)]);
      await _flush();
      session.danmaku.setViewport(width: 800, height: 450);
      expect(session.danmaku.frame().single.event.id, 'old');
      final late = repository.pendingComments['one:2']!;
      final lateToken = repository.commentCancellations['one:2']!;
      await session.deactivate(owner);
      expect(lateToken.isCancelled, isTrue);
      var notifications = 0;
      session.danmaku.addListener(() => notifications++);
      final requests = repository.pendingComments.length;
      final generation = engine.currentSnapshot.generation;
      for (var second = 30; second <= 750; second += 30) {
        engine.emit(
          engine.currentSnapshot.copyWith(position: Duration(seconds: second)),
        );
      }
      late.complete([_comment('late-hidden', 750)]);
      await _flush();
      expect(notifications, 0);
      expect(repository.pendingComments.length, requests);
      expect(session.snapshots.value.position, const Duration(seconds: 750));
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.activate(owner, _detail('one'), _part('one'));
      expect(repository.pendingComments.keys, containsAll(['one:3', 'one:4']));
      repository.pendingComments['one:3']!.complete([
        _comment('expired', 730),
        _comment('current', 749),
        _comment('future', 751),
      ]);
      await _flush();
      expect(session.danmaku.frame().map((item) => item.event.id), ['current']);
      expect(engine.currentSnapshot.generation, generation);
      expect(engine.openedUris, hasLength(1));
      expect(session.snapshots.value.position, const Duration(seconds: 750));
    },
  );

  test('pressure trims only inactive neighboring segments and resumes the paused source in place', () async {
    const duration = Duration(minutes: 30);
    const position = Duration(seconds: 361);
    final engine = _FakeEngine(openDuration: duration);
    final repository = _FakeRepository(
      autoResolve: true,
      mediaDuration: duration,
    );
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      danmakuNow: () => Duration.zero,
    );
    addTearDown(session.close);
    final owner = Object();
    session.attach(owner);
    await session.activate(
      owner,
      _detail('one'),
      _part('one'),
      position: position,
    );
    await session.pause();
    session.danmaku.setViewport(width: 800, height: 450);
    final requests = repository.pendingComments;
    expect(requests.keys, unorderedEquals(['one:1', 'one:2', 'one:3']));
    requests['one:1']!.complete([_comment('previous', 359)]);
    requests['one:2']!.complete([_comment('current', 361)]);
    requests['one:3']!.complete([_comment('next', 720)]);
    await _flush();
    requests.clear();
    final generation = engine.currentSnapshot.generation;
    Iterable<String> visible() =>
        session.danmaku.frame().map((item) => item.event.id);
    expect(visible(), unorderedEquals(['previous', 'current']));

    // Pressure on an active owner must not evict either neighbor.
    session.trimInactiveComments();
    await session.deactivate(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    expect(requests, isEmpty);
    expect(visible(), unorderedEquals(['previous', 'current']));

    await session.deactivate(owner);
    session.trimInactiveComments();
    session.trimInactiveComments();
    expect(requests, isEmpty);
    await session.activate(owner, _detail('one'), _part('one'));
    // The tail of the previous segment is still visible. Even a slow or
    // failed network must not leave a hole when the page comes back.
    expect(requests.keys, ['one:3']);
    expect(visible(), unorderedEquals(['previous', 'current']));
    requests['one:3']!.complete([_comment('next', 720)]);
    await _flush();
    expect(visible(), unorderedEquals(['previous', 'current']));
    expect(engine.openedUris, hasLength(1));
    expect(engine.currentSnapshot.generation, generation);
    expect(engine.currentSnapshot.position, position);
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
  });

  test('equal snapshots suppress notifications while confirmed positions remain precise', () async {
    var now = Duration.zero;
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      danmakuNow: () => now,
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    var notifications = 0;
    session.snapshots.addListener(() => notifications++);
    engine.emit(engine.currentSnapshot.copyWith());
    expect(notifications, 0);
    for (var ms = 1; ms <= 20; ms++) {
      now = Duration(milliseconds: ms);
      engine.emit(engine.currentSnapshot.copyWith(position: now));
      expect(session.danmaku.position, now);
    }
    expect(notifications, 20);
    var commentNotifications = 0;
    session.danmaku.addListener(() => commentNotifications++);
    engine.emit(
      engine.currentSnapshot.copyWith(buffered: const Duration(seconds: 20)),
    );
    engine.emit(engine.currentSnapshot.copyWith(volume: 25));
    expect(commentNotifications, 0);
    expect(notifications, 22);
    expect(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1280, 720),
      ),
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1280, 720),
      ),
    );
  });

  test(
    'failed first play after paused open retains the video error hint',
    () async {
      final engine = _FakeEngine()..playFailuresRemaining = 1;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'), desiredPlaying: false);
      expect(engine.playCount, 0);
      await session.play();
      expect(session.hasVideoPlaybackError, isTrue);
      await session.retry();
      expect(session.hasVideoPlaybackError, isFalse);
      expect(session.error, isNull);
    },
  );

  test('first audio decode failure leaves the selected source available for manual retry', () async {
    final engine = _FakeEngine()..playFailuresRemaining = 1;
    final repository = _FakeRepository(autoResolve: true)
      ..resolvedMedia = _backupMedia();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    expect(engine.sources, hasLength(1));
    expect(session.error, isNotNull);
    await session.retry();
    expect(engine.openedUris, [
      _backupMedia().video.urls.first,
      _backupMedia().video.urls.first,
    ]);
    expect(session.error, isNull);
  });

  test('terminal network open tries the returned DASH backup once within the original budget', () async {
    final engine = _FakeEngine()
      ..nextOpenFailure = PlayerFailureKind.networkOpen;
    engine.onOpenFailure = () =>
        engine.nextOpenFailure = PlayerFailureKind.networkOpen;
    final repository = _FakeRepository(autoResolve: true)
      ..resolvedMedia = _backupMedia();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    await session.open(_detail('one'), _part('one'));
    expect(engine.sources, hasLength(2));
    expect(repository.qualities, hasLength(1));
    final backup = engine.sources.last as DashPairSource;
    expect(backup.video.uri, _backupMedia().video.urls[1]);
    expect(backup.audio!.uri, _backupMedia().audio!.urls[1]);
    expect(engine.openOptions.first.hasNetworkAlternative, true);
    expect(engine.openOptions.last.hasNetworkAlternative, false);
    expect(
      engine.openOptions.last.openTimeout,
      lessThanOrEqualTo(engine.openOptions.first.openTimeout),
    );
    expect(session.error, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 3100));
    expect(engine.sources, hasLength(2));
    await session.close();
  });

  for (final manual in [true, false]) {
    test(
      'pause interrupts first play and waits for native pause manual=$manual',
      () async {
        final play = Completer<void>();
        final pause = Completer<void>();
        final engine = _FakeEngine()
          ..nextPlay = play
          ..nextPause = pause;
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        final opening = session.open(_detail('one'), _part('one'));
        await _flush();
        expect(engine.playCount, 1);
        var done = false;
        final suspending =
            (manual
                    ? session.togglePlaying()
                    : session.setPlaybackAllowed(false))
                .whenComplete(() {
                  done = true;
                });
        await _flush();
        expect(engine.pauseCount, 1);
        play.complete();
        await _flush();
        expect(done, isFalse);
        pause.complete();
        await Future.wait([opening, suspending]);
        expect(engine.pauseCount, 1);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        if (!manual) {
          await session.setPlaybackAllowed(true);
          expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        }
      },
    );
  }

  for (final action in ['stop', 'close', 'replace', 'account', 'epoch']) {
    test(
      'audio failure cannot recover an obsolete source after $action',
      () async {
        var scope = 'old';
        var epoch = 1;
        final pending = Completer<void>();
        final engine = _FakeEngine()..nextPlay = pending;
        final repository = _FakeRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => scope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        final opening = session.open(_detail('one'), _part('one'));
        await _flush();
        repository.pendingResolves['one']!.complete(_backupMedia());
        await _flush();
        expect(engine.playCount, 1);
        Future<void>? changed;
        switch (action) {
          case 'stop':
            changed = session.stop();
          case 'close':
            changed = session.close();
          case 'replace':
            changed = session.open(_detail('two'), _part('two'));
          case 'account':
            scope = 'new';
          case 'epoch':
            epoch++;
        }
        pending.completeError(
          const PlayerFailure(
            PlayerFailureKind.nativePlayback,
            'fixture audio decode failure',
            1,
          ),
        );
        await opening;
        expect(engine.openOptions, hasLength(1));
        if (action == 'replace') {
          await _flush();
          repository.completeResolve('two');
          await changed;
          expect(engine.openOptions, hasLength(2));
          expect(session.error, isNull);
        } else {
          await changed;
        }
      },
    );
  }

  test(
    'account replacement after a native failure cannot start the backup',
    () async {
      var scope = 'old';
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.nativePlayback
        ..onOpenFailure = () => scope = 'new';
      final repository = _FakeRepository();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => scope,
      );
      addTearDown(session.close);
      final opening = session.open(_detail('one'), _part('one'));
      await _flush();
      repository.pendingResolves['one']!.complete(_backupMedia());
      await opening;
      expect(engine.openOptions, hasLength(1));
      expect(session.media, isNull);
    },
  );

  for (final action in ['close', 'replace', 'account', 'epoch']) {
    test(
      'terminal failure cannot retry an obsolete source after $action',
      () async {
        var scope = 'user:old';
        var epoch = 1;
        final engine = _FakeEngine()
          ..nextOpenFailure = PlayerFailureKind.nativePlayback;
        final repository = _FakeRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => scope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        Future<void>? replacement;
        engine.onOpenFailure = () {
          switch (action) {
            case 'close':
              replacement = session.close();
            case 'replace':
              replacement = session.open(_detail('two'), _part('two'));
            case 'account':
              scope = 'user:new';
            case 'epoch':
              epoch++;
          }
        };
        final opening = session.open(_detail('one'), _part('one'));
        await _flush();
        repository.pendingResolves['one']!.complete(_backupMedia());
        await opening;
        await _flush();
        expect(engine.openOptions, hasLength(1));
        if (action == 'replace') {
          repository.completeResolve('two');
          await replacement;
          expect(engine.openedUris.last.toString(), contains('/two-video.m4s'));
          expect(engine.openOptions, hasLength(2));
          expect(session.error, isNull);
        } else {
          await replacement;
          expect(session.media, isNull);
        }
      },
    );
  }

  test(
    'single URL uses at most 35 seconds before refreshing its URL',
    () async {
      final engine = _FakeEngine()
        ..nextOpenFailure = PlayerFailureKind.nativePlayback;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      expect(engine.openOptions, hasLength(1));
      expect(
        engine.openOptions.single.openTimeout.inMilliseconds,
        inInclusiveRange(34000, 35000),
      );
    },
  );

  test('voice switching preserves playback options, subtitle intent, refresh and owner checkpoints', () async {
    final engine = _FakeEngine();
    final repository = _VoiceRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    session.configureSettings(
      AppSettings(subtitlePreference: SubtitlePreference.preferNonAi),
    );
    final first = Object(), second = Object();
    session.attach(first);
    session.attach(second);
    await session.activate(first, _detail('one'), _part('one'));
    await _flush();
    await session.pause();
    await session.seek(const Duration(seconds: 35));
    await session.setRate(1.5);
    await session.setVolume(30);
    await session.changeVoice(_VoiceRepository.english);
    await _flush();
    expect(session.selectedVoice.key, '2:en');
    expect(session.selectedSubtitle, 1);
    expect(engine.sources.last, isA<DashPairSource>());
    expect(engine.currentSnapshot.position, const Duration(seconds: 35));
    expect(engine.currentSnapshot.rate, 1.5);
    expect(engine.currentSnapshot.volume, 30);
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    await session.selectSubtitle(0);
    await session.changeQuality(64);
    await _flush();
    expect(session.media?.quality, 64);
    expect(session.selectedVoice.key, '2:en');
    expect(session.selectedSubtitle, 0);
    await session.retry();
    await _flush();
    expect(session.selectedVoice.key, '2:en');
    await session.activate(second, _detail('two'), _part('two'));
    expect(session.selectedVoice.isOriginal, isTrue);
    await session.activate(first, _detail('one'), _part('one'));
    await _flush();
    expect(session.selectedVoice.key, '2:en');
    expect(engine.currentSnapshot.position, const Duration(seconds: 35));
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    await session.selectSubtitle(-1);
    await session.changeVoice(_VoiceRepository.japanese);
    await _flush();
    expect(session.selectedSubtitle, -1);
    await session.changeVoice(const PlaybackVoice.original());
    await _flush();
    expect(session.selectedVoice.isOriginal, isTrue);
    expect(session.selectedSubtitle, -1);
    expect(engine.maxSimultaneousPlayers, 1);
  });

  test('late voice responses cannot replace a newer language or lose the pending position', () async {
    final engine = _FakeEngine();
    final repository = _VoiceRepository()..delayVoices = true;
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    await session.pause();
    await session.seek(const Duration(seconds: 35));
    await session.setRate(1.5);
    await _flush();
    await session.selectSubtitle(0);
    final english = session.changeVoice(_VoiceRepository.english);
    await _flush();
    final japanese = session.changeVoice(_VoiceRepository.japanese);
    await _flush();
    expect(repository.voiceCancellations['en']?.isCancelled, isTrue);
    repository.completeVoice('ja');
    await japanese;
    repository.completeVoice('en');
    await english;
    await _flush();
    expect(session.selectedVoice.key, '2:ja');
    expect(session.selectedSubtitle, 2);
    expect(engine.openedUris.last.path, '/video/ja');
    expect(engine.currentSnapshot.position, const Duration(seconds: 35));
    expect(engine.currentSnapshot.rate, 1.5);
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
  });

  test(
    'voice response from an old account epoch does not open media',
    () async {
      var epoch = 1;
      final engine = _FakeEngine();
      final repository = _VoiceRepository()..delayVoices = true;
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'same-account',
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      final voice = session.changeVoice(_VoiceRepository.english);
      await _flush();
      epoch++;
      repository.completeVoice('en');
      await voice;
      expect(engine.openedUris, hasLength(1));
      expect(session.media, isNull);
    },
  );

  test('subtitle loading, failure, empty body, retry and stale responses have distinct states', () async {
    final repository = _VoiceRepository()..delayCues = true;
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('one'), _part('one'));
    await _flush();
    final first = session.selectSubtitle(0);
    expect(session.subtitleLoading, isTrue);
    repository.cues.last.completeError(
      const AppFailure(AppFailureKind.network, 'failed'),
    );
    await first;
    expect(session.subtitleLoading, isFalse);
    expect(session.subtitleMessage, contains('加载失败'));
    final retry = session.selectSubtitle(0);
    expect(session.subtitleMessage, isNull);
    repository.cues.last.complete([]);
    await retry;
    expect(session.subtitleMessage, contains('没有可显示'));
    final stale = session.selectSubtitle(0);
    final fresh = session.selectSubtitle(1);
    repository.cues.last.complete([
      const SubtitleCue(Duration.zero, Duration(seconds: 3), 'fresh'),
    ]);
    await fresh;
    repository.cues[2].completeError(
      const AppFailure(AppFailureKind.network, 'stale'),
    );
    await stale;
    expect(session.subtitleMessage, isNull);
    expect(session.subtitleCues.single.text, 'fresh');
    await session.selectSubtitle(-1);
    expect(session.subtitleCues, isEmpty);
    expect(session.subtitleMessage, isNull);
  });

  test('relative media targets accumulate on a delayed engine with bounded pending work', () async {
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('1'), _part('1'));
    final gate = Completer<void>();
    engine.nextRate = gate;
    final first = session.setRate(PlaybackRates.faster(session.commandRate));
    final second = session.setRate(PlaybackRates.faster(session.commandRate));
    expect(session.commandRate, 1.5);
    expect(engine.currentSnapshot.rate, 1);
    gate.complete();
    await Future.wait([first, second]);
    expect(engine.currentSnapshot.rate, 1.5);
    await session.setVolume(50);
    final volumeGate = Completer<void>();
    engine.nextVolume = volumeGate;
    final changes = <Future<void>>[
      session.setVolume(session.commandVolume + 5),
    ];
    for (var i = 0; i < 8; i++) {
      changes.add(session.setVolume(session.commandVolume + 5));
    }
    expect(session.commandVolume, 95);
    final calls = engine.volumeCalls;
    volumeGate.complete();
    await Future.wait(changes);
    expect(engine.currentSnapshot.volume, 95);
    expect(engine.volumeCalls, calls + 1);
  });
  testWidgets(
    'long hold release during delayed begin restores without a short seek',
    (tester) async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      await tester.runAsync(() => session.open(_detail('1'), _part('1')));
      final shortcuts = PlaybackShortcutController(
        session: session,
        settings: () => const ShortcutSettings.defaults(),
        active: () => true,
        fullscreen: () => false,
        toggleFullscreen: () {},
        toggleDanmaku: () {},
        volumeFeedback: (_) {},
      );
      final gate = Completer<void>();
      engine.nextRate = gate;
      const down = InputStroke(
        identity: 'right',
        device: InputDevice.keyboard,
        phase: InputPhase.down,
        sequence: 1,
        chord: ShortcutChord('ArrowRight'),
      );
      await shortcuts.execute(ShortcutAction.seekForward, down);
      await tester.pump(const Duration(milliseconds: 401));
      await shortcuts.execute(
        ShortcutAction.seekForward,
        const InputStroke(
          identity: 'right',
          device: InputDevice.keyboard,
          phase: InputPhase.up,
          sequence: 2,
        ),
      );
      gate.complete();
      await tester.pump();
      await tester.pump();
      expect(engine.currentSnapshot.rate, 1);
      expect(engine.seekTargets, isEmpty);
      shortcuts.dispose();
      await tester.runAsync(session.close);
    },
  );
  for (final phase in [
    PlaybackPhase.playing,
    PlaybackPhase.paused,
    PlaybackPhase.buffering,
  ]) {
    testWidgets(
      'keyboard hold changes rate at its deadline without interrupting $phase',
      (tester) async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        await tester.runAsync(() => session.open(_detail('1'), _part('1')));
        engine.emit(
          engine.currentSnapshot.copyWith(
            phase: phase,
            desiredPlaying: phase != PlaybackPhase.paused,
            isBuffering: phase == PlaybackPhase.buffering,
          ),
        );
        final before = engine.currentSnapshot;
        final playCount = engine.playCount, pauseCount = engine.pauseCount;
        final shortcuts = PlaybackShortcutController(
          session: session,
          settings: () => const ShortcutSettings.defaults(),
          active: () => true,
          fullscreen: () => false,
          toggleFullscreen: () {},
          toggleDanmaku: () {},
          volumeFeedback: (_) {},
        );
        const down = InputStroke(
          identity: 'right',
          device: InputDevice.keyboard,
          phase: InputPhase.down,
          sequence: 1,
          chord: ShortcutChord('ArrowRight'),
        );
        await shortcuts.execute(ShortcutAction.seekForward, down);
        await tester.pump(const Duration(milliseconds: 399));
        expect(engine.rateCalls, isEmpty);
        await shortcuts.execute(
          ShortcutAction.seekForward,
          const InputStroke(
            identity: 'right',
            device: InputDevice.keyboard,
            phase: InputPhase.repeat,
            sequence: 2,
            chord: ShortcutChord('ArrowRight'),
          ),
        );
        await tester.pump(const Duration(milliseconds: 1));
        expect(engine.rateCalls, [2]);
        expect(shortcuts.isHoldingRate, isTrue);
        await shortcuts.execute(
          ShortcutAction.seekForward,
          const InputStroke(
            identity: 'right',
            device: InputDevice.keyboard,
            phase: InputPhase.up,
            sequence: 3,
          ),
        );
        await tester.pump();
        expect(engine.rateCalls, [2, 1]);
        expect(engine.seekTargets, isEmpty);
        expect(engine.playCount, playCount);
        expect(engine.pauseCount, pauseCount);
        expect(engine.currentSnapshot, before);
        shortcuts.dispose();
        await tester.runAsync(session.close);
      },
    );
  }
  test(
    'same-rate hold and restoration do not send redundant native commands',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('1'), _part('1'));
      await session.beginTemporaryRate(1);
      await session.endTemporaryRate();
      expect(engine.rateCalls, isEmpty);
    },
  );
  test(
    'pinning an active touch hold remembers rate without applying it twice',
    () async {
      final engine = _FakeEngine();
      final memory = PlaybackRateMemory();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        rateMemory: memory,
      );
      addTearDown(session.close);
      await session.open(_detail('1'), _part('1'));
      final shortcuts = PlaybackShortcutController(
        session: session,
        settings: () => const ShortcutSettings.defaults(),
        active: () => true,
        fullscreen: () => false,
        toggleFullscreen: () {},
        toggleDanmaku: () {},
        volumeFeedback: (_) {},
      );
      addTearDown(shortcuts.dispose);
      shortcuts.prepareTouchHold();
      shortcuts.beginTouchHold();
      // The recognizer already waited; begin must not introduce another timer.
      expect(engine.rateCalls, [2]);
      await _flush();
      shortcuts.moveTouchHold(dx: 0, dy: -60);
      await _flush();
      shortcuts.endTouchHold();
      await _flush();
      expect(engine.rateCalls, [2]);
      expect(memory.rateFor(1), 2);
      expect(shortcuts.isRateFixed, isTrue);
      await session.open(_detail('2'), _part('2'));
      expect(engine.currentSnapshot.rate, 2);
    },
  );
  for (final (openingRate, holdRate) in [(1.5, 2.0), (2.0, 1.0), (3.0, 1.0)]) {
    test('touch hold on a new video opened at ${openingRate}x', () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      await first.setRate(openingRate);

      final next = manager.acquire('next');
      await next.open(_detail('2'), _part('2'));
      expect(next.snapshots.value.rate, openingRate);
      final shortcuts = PlaybackShortcutController(
        session: next,
        settings: () => const ShortcutSettings.defaults(),
        active: () => true,
        fullscreen: () => false,
        toggleFullscreen: () {},
        toggleDanmaku: () {},
        volumeFeedback: (_) {},
      );
      addTearDown(shortcuts.dispose);

      shortcuts.prepareTouchHold();
      shortcuts.beginTouchHold();
      await _flush();
      expect(next.snapshots.value.rate, holdRate);
      shortcuts.endTouchHold();
      await _flush();
      expect(next.snapshots.value.rate, openingRate);

      shortcuts.prepareTouchHold();
      shortcuts.beginTouchHold();
      shortcuts.moveTouchHold(dx: 0, dy: -60);
      shortcuts.endTouchHold();
      await _flush();
      expect(next.snapshots.value.rate, holdRate);
      expect(shortcuts.isRateFixed, holdRate > 1);
      await next.open(_detail('3'), _part('3'));
      expect(next.snapshots.value.rate, holdRate);
    });
  }
  test(
    'release of a queued hold skips its cancelled rate and redundant restore',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('1'), _part('1'));
      final gate = Completer<void>();
      engine.nextRate = gate;
      final permanent = session.setRate(2);
      final hold = session.beginTemporaryRate(3);
      final release = session.endTemporaryRate();
      gate.complete();
      await Future.wait([permanent, hold, release]);
      expect(engine.rateCalls, [2]);
      expect(engine.currentSnapshot.rate, 2);
      expect(engine.seekTargets, isEmpty);
    },
  );
  test('permanent rate chosen during pending temporary speed survives restoration and inheritance', () async {
    final manager = _manager();
    addTearDown(manager.close);
    final session = manager.acquire('first');
    await session.open(_detail('1'), _part('1'));
    final gate = Completer<void>();
    (session.engine as _FakeEngine).nextRate = gate;
    final begin = session.beginTemporaryRate(3);
    final permanent = session.setRate(2);
    final end = session.endTemporaryRate();
    gate.complete();
    await Future.wait([begin, permanent, end]);
    expect(session.snapshots.value.rate, 2);
    final next = manager.acquire('next');
    await next.open(_detail('2'), _part('2'));
    expect(next.snapshots.value.rate, 2);
  });
  test('failed rate drains pending choices without replaying them', () async {
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    await session.open(_detail('1'), _part('1'));
    final gate = Completer<void>();
    engine.nextRate = gate;
    final first = session.setRate(1.25);
    final second = session.setRate(1.5);
    gate.completeError(
      PlayerFailure(
        PlayerFailureKind.nativePlayback,
        'rate failed',
        engine.currentSnapshot.generation,
      ),
    );
    await Future.wait([first, second]);
    expect(engine.currentSnapshot.rate, 1);
    expect(session.commandRate, 1);
    expect(session.error, 'rate failed');
  });

  test('offline content keeps local PGC progress without cloud reads, reports or sponsor requests', () async {
    final history = _FakeHistory();
    final progress = _FakeProgress()..readValue = null;
    final sponsor = _FakeSponsor();
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: _FakeRepository(),
      contentRepository: _FakeContentRepository(),
      historyRepository: history,
      sponsorRepository: sponsor,
      progress: progress,
      accountScope: () => 'user:1',
    );
    addTearDown(session.close);
    session.configureSettings(
      AppSettings(autoPlay: false, sponsorBlockMode: SponsorBlockMode.manual),
    );
    await session.open(
      _detail('1'),
      _part('101'),
      target: const OfflinePlaybackTarget('local-task', episodeId: '7'),
    );
    expect(session.error, isNull);
    await session.togglePlaying();
    await session.seek(const Duration(seconds: 5));
    await session.stop();
    expect(history.reads, isEmpty);
    expect(history.reports, isEmpty);
    expect(sponsor.pending, isEmpty);
    expect(progress.writes.last.episodeId, '7');
  });

  for (final concurrent in [false, true]) {
    test(
      'new videos inherit the latest rate with concurrent playback: $concurrent',
      () async {
        final manager = _manager();
        addTearDown(manager.close);
        final first = manager.acquire('first');
        // An already-created page must read the rate when its video is opened.
        final second = manager.acquire('second');
        final owner = Object();
        first.attach(owner);
        first.configureSettings(AppSettings(defaultPlaybackRate: 1.25));
        second.configureSettings(AppSettings(defaultPlaybackRate: 1.25));
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'first',
        );
        await first.activate(owner, _detail('1'), _part('1'));
        expect(first.snapshots.value.rate, 1.25);
        await first.setRate(2);
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'second',
        );
        await second.open(_detail('2'), _part('2'));
        expect(second.snapshots.value.rate, 2);
        await second.setRate(.75);
        expect(first.snapshots.value.rate, 2);
        await first.changeQuality(64);
        expect(first.snapshots.value.rate, 2);
        await first.activate(owner, _detail('1'), _part('next-part'));
        expect(first.snapshots.value.rate, .75);
        manager.release('first', first);
        manager.release('second', second);
        await _flush();
        final third = manager.acquire('third');
        third.configureSettings(AppSettings(defaultPlaybackRate: 1.25));
        await third.open(_detail('3'), _part('3'));
        expect(third.snapshots.value.rate, .75);
      },
    );
  }

  for (final concurrent in [false, true]) {
    test(
      'disabled rate memory uses defaults for new sources: $concurrent',
      () async {
        final manager = _manager();
        addTearDown(manager.close);
        final settings = AppSettings(
          rememberPlaybackRate: false,
          defaultPlaybackRate: 1.25,
        );
        final first = manager.acquire('first')..configureSettings(settings);
        final second = manager.acquire('second')..configureSettings(settings);
        final owner = Object();
        first.attach(owner);
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'first',
        );
        await first.activate(owner, _detail('1'), _part('1'));
        await first.setRate(2);
        await first.changeQuality(64);
        expect(first.snapshots.value.rate, 2);
        await first.deactivate(owner);
        await first.activate(owner, _detail('1'), _part('1'));
        expect(first.snapshots.value.rate, 2);
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'second',
        );
        await second.open(_detail('2'), _part('2'));
        expect(second.snapshots.value.rate, 1.25);
        await second.setRate(.75);
        expect(first.snapshots.value.rate, 2);
        await first.activate(owner, _detail('1'), _part('next-part'));
        expect(first.snapshots.value.rate, 1.25);
        await first.setRate(3);
        await first.open(_detail('3'), _part('3'));
        expect(first.snapshots.value.rate, 1.25);
      },
    );
  }

  test(
    'rate memory toggles preserve current rate and discard late choices',
    () async {
      final rates = PlaybackRateMemory();
      final manager = _manager(rateMemory: rates);
      addTearDown(manager.close);
      final first = manager.acquire('first');
      final settings = AppSettings(defaultPlaybackRate: 1.25);
      first.configureSettings(settings);
      await first.open(_detail('1'), _part('1'));
      await first.setRate(2);
      final gate = Completer<void>();
      (first.engine as _FakeEngine).nextRate = gate;
      final pending = first.setRate(3);
      await _flush();
      first.configureSettings(settings.copyWith(rememberPlaybackRate: false));
      expect(first.snapshots.value.rate, 2);
      first.configureSettings(settings);
      gate.complete();
      await pending;
      expect(first.snapshots.value.rate, 3);
      await first.open(_detail('2'), _part('2'));
      expect(first.snapshots.value.rate, 1.25);
      await first.setRate(1.5);
      await first.open(_detail('3'), _part('3'));
      expect(first.snapshots.value.rate, 1.5);
    },
  );

  test('disabled rate memory covers PGC, offline and live playback', () async {
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: _FakeRepository(autoResolve: true),
      contentRepository: _FakeContentRepository(),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    session.configureSettings(
      AppSettings(rememberPlaybackRate: false, defaultPlaybackRate: 1.25),
    );
    await session.open(null, null, target: const PgcPlaybackTarget('1'));
    expect(session.snapshots.value.rate, 1.25);
    await session.setRate(2);
    await session.open(null, null, target: const PgcPlaybackTarget('2'));
    expect(session.snapshots.value.rate, 1.25);
    await session.setRate(3);
    await session.open(
      _detail('offline'),
      _part('offline'),
      target: const OfflinePlaybackTarget('local-task'),
    );
    expect(session.snapshots.value.rate, 1.25);
    await session.setRate(.75);
    await session.open(null, null, target: const LivePlaybackTarget('42'));
    expect(session.snapshots.value.rate, 1);
    await session.setRate(2);
    await session.open(null, null, target: const PgcPlaybackTarget('3'));
    expect(session.snapshots.value.rate, 1.25);
  });

  test('a fresh application run uses the saved default instead of the previous run rate', () async {
    final settings = AppSettings(defaultPlaybackRate: 1.25);
    final previousRun = _manager();
    addTearDown(previousRun.close);
    final previous = previousRun.acquire('video');
    previous.configureSettings(settings);
    await previous.open(_detail('1'), _part('1'));
    await previous.setRate(2);
    await previousRun.close();

    final newRun = _manager();
    addTearDown(newRun.close);
    final current = newRun.acquire('video');
    current.configureSettings(settings);
    await current.open(_detail('2'), _part('2'));
    expect(current.snapshots.value.rate, 1.25);
    expect(settings.defaultPlaybackRate, 1.25);
  });

  test(
    'temporary speed and its restoration do not replace the shared rate',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      await first.setRate(1.5);
      await first.beginTemporaryRate(3);
      final second = manager.acquire('second');
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.rate, 1.5);
      await second.setRate(2);
      await first.endTemporaryRate();
      expect(first.snapshots.value.rate, 1.5);
      final third = manager.acquire('third');
      await third.open(_detail('3'), _part('3'));
      expect(third.snapshots.value.rate, 2);
    },
  );

  test(
    'late rate completion in another tab cannot replace a newer choice',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      final second = manager.acquire('second');
      await first.open(_detail('1'), _part('1'));
      await second.open(_detail('2'), _part('2'));
      final gate = Completer<void>();
      (first.engine as _FakeEngine).nextRate = gate;
      final slowChange = first.setRate(1.5);
      await second.setRate(2);
      gate.complete();
      await slowChange;
      final third = manager.acquire('third');
      await third.open(_detail('3'), _part('3'));
      expect(first.snapshots.value.rate, 1.5);
      expect(third.snapshots.value.rate, 2);
    },
  );

  test(
    'failed or stale rate commands leave the last successful shared rate',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      await first.setRate(1.5);
      final engine = first.engine as _FakeEngine;
      final failure = Completer<void>();
      engine.nextRate = failure;
      final failedChange = first.setRate(3);
      failure.completeError(
        PlayerFailure(
          PlayerFailureKind.nativePlayback,
          'rate failed',
          engine.currentSnapshot.generation,
        ),
      );
      await failedChange;
      final stale = Completer<void>();
      engine.nextRate = stale;
      final staleChange = first.setRate(2);
      await first.open(_detail('next'), _part('next'));
      stale.complete();
      await staleChange;
      final second = manager.acquire('second');
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.rate, 1.5);
    },
  );

  test('PGC inherits the shared rate while live and changed defaults cannot replace it', () async {
    final rates = PlaybackRateMemory();
    final manager = _manager(rateMemory: rates);
    addTearDown(manager.close);
    final video = manager.acquire('video');
    await video.open(_detail('video'), _part('video'));
    await video.setRate(2);
    final content = PlaybackSession(
      engine: _FakeEngine(),
      repository: _FakeRepository(autoResolve: true),
      contentRepository: _FakeContentRepository(),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      rateMemory: rates,
    );
    addTearDown(content.close);
    await content.open(null, null, target: const PgcPlaybackTarget('1'));
    expect(content.snapshots.value.rate, 2);
    await content.open(null, null, target: const LivePlaybackTarget('42'));
    await content.setRate(.5);
    expect(content.snapshots.value.rate, 1);
    content.configureSettings(AppSettings(defaultPlaybackRate: 1.25));
    await content.open(null, null, target: const PgcPlaybackTarget('2'));
    expect(content.snapshots.value.rate, 2);
    content.configureSettings(AppSettings(defaultPlaybackRate: 1.5));
    await _flush();
    expect(content.snapshots.value.rate, 2);
  });

  test('changing defaults before a manual rate choice does not become a session override', () async {
    final manager = _manager();
    addTearDown(manager.close);
    final first = manager.acquire('first');
    await first.open(_detail('1'), _part('1'));
    first.configureSettings(AppSettings(defaultPlaybackRate: 1.5));
    await _flush();
    expect(first.snapshots.value.rate, 1.5);
    final second = manager.acquire('second');
    second.configureSettings(AppSettings(defaultPlaybackRate: 2));
    await second.open(_detail('2'), _part('2'));
    expect(second.snapshots.value.rate, 2);
  });

  test(
    'tab mute survives source changes and leaves shared volume alone',
    () async {
      final writes = <double>[];
      final memory = PlaybackVolumeMemory(
        saveVolume: (v) async => writes.add(v),
      );
      final manager = _manager(volumeMemory: memory);
      addTearDown(manager.close);
      final settings = AppSettings(
        defaultVolume: 60,
        rememberVolumeGlobally: true,
      );
      final first = manager.acquire('first')..configureSettings(settings);
      await first.open(_detail('1'), _part('1'));
      await first.setVolume(37);
      await first.toggleMute(tabOnly: true);
      final second = manager.acquire('second')..configureSettings(settings);
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.volume, 37);
      await second.setVolume(52);
      await first.open(_detail('3'), _part('3'));
      expect(first.snapshots.value.volume, 0);
      await first.toggleMute(tabOnly: true);
      expect(first.snapshots.value.volume, 37);
      expect(second.snapshots.value.volume, 52);
      expect(memory.volumeFor(60), 52);
      await memory.flush();
      expect(writes, isNot(contains(0)));
      expect(writes.last, 52);
    },
  );

  test(
    'rapid tab mute clicks restore the volume and player controls can unmute',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final session = manager.acquire('video');
      await session.open(_detail('1'), _part('1'));
      await session.setVolume(43);
      final engine = session.engine as _FakeEngine;
      final gate = Completer<void>();
      engine.nextVolume = gate;
      final mute = session.toggleMute(tabOnly: true);
      final unmute = session.toggleMute(tabOnly: true);
      gate.complete();
      await Future.wait([mute, unmute]);
      expect(engine.currentSnapshot.volume, 43);
      await session.toggleMute(tabOnly: true);
      await session.toggleMute();
      expect(engine.currentSnapshot.volume, 43);
      await session.toggleMute(tabOnly: true);
      await session.setVolume(19);
      await session.open(_detail('2'), _part('2'));
      expect(engine.currentSnapshot.volume, 19);
    },
  );

  test(
    'global volume ignores defaults and preserves each existing source',
    () async {
      final writes = <double>[];
      final memory = PlaybackVolumeMemory(
        savedVolume: 32.5,
        saveVolume: (volume) async => writes.add(volume),
      );
      final manager = _manager(volumeMemory: memory);
      addTearDown(manager.close);
      final settings = AppSettings(
        defaultVolume: 60,
        rememberVolumeGlobally: true,
      );
      final first = manager.acquire('first')..configureSettings(settings);
      await first.open(_detail('1'), _part('1'));
      expect(first.snapshots.value.volume, 32.5);
      first.configureSettings(settings.copyWith(defaultVolume: 80));
      await _flush();
      expect(first.snapshots.value.volume, 32.5);
      await first.setVolume(0);
      final second = manager.acquire('second')..configureSettings(settings);
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.volume, 0);
      await second.setVolume(25);
      expect(first.snapshots.value.volume, 0);
      await first.changeQuality(64);
      expect(first.snapshots.value.volume, 0);
      await first.open(_detail('next'), _part('next'));
      expect(first.snapshots.value.volume, 25);
      await memory.flush();
      expect(writes.last, 25);
      expect(settings.defaultVolume, 60);
    },
  );

  for (final concurrent in [false, true]) {
    test(
      'later sources inherit run volume with concurrent playback $concurrent',
      () async {
        final manager = _manager();
        addTearDown(manager.close);
        final first = manager.acquire('first');
        // Existing empty pages read the shared volume only when opening media.
        final second = manager.acquire('second');
        final owner = Object();
        first.attach(owner);
        final settings = AppSettings(defaultVolume: 60);
        first.configureSettings(settings);
        second.configureSettings(settings);
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'first',
        );
        await first.activate(owner, _detail('1'), _part('1'));
        expect(first.snapshots.value.volume, 60);
        await first.setVolume(32.5);
        await manager.updateWorkspace(
          allowConcurrent: concurrent,
          activeTabId: 'second',
        );
        await second.open(_detail('2'), _part('2'));
        expect(second.snapshots.value.volume, 32.5);
        await second.setVolume(0);
        expect(first.snapshots.value.volume, 32.5);
        await first.changeQuality(64);
        expect(first.snapshots.value.volume, 32.5);
        await first.retry();
        expect(first.snapshots.value.volume, 32.5);
        await first.activate(owner, _detail('1'), _part('next-part'));
        expect(first.snapshots.value.volume, 0);
        manager.release('first', first);
        manager.release('second', second);
        await _flush();
        final third = manager.acquire('third');
        third.configureSettings(settings);
        await third.open(_detail('3'), _part('3'));
        expect(third.snapshots.value.volume, 0);
        expect(settings.defaultVolume, 60);
      },
    );
  }

  test('a fresh application run restores default volume', () async {
    final settings = AppSettings(defaultVolume: 60);
    final previousRun = _manager();
    addTearDown(previousRun.close);
    final previous = previousRun.acquire('video');
    previous.configureSettings(settings);
    await previous.open(_detail('1'), _part('1'));
    expect(previous.snapshots.value.volume, 60);
    await previous.setVolume(25);
    await previousRun.close();

    final newRun = _manager();
    addTearDown(newRun.close);
    final current = newRun.acquire('video');
    current.configureSettings(settings);
    await current.open(_detail('2'), _part('2'));
    expect(current.snapshots.value.volume, 60);
    expect(settings.defaultVolume, 60);
  });

  test(
    'restoring an owner preserves its volume without replacing run volume',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final session = manager.acquire('video');
      final firstOwner = Object();
      final secondOwner = Object();
      session.attach(firstOwner);
      session.attach(secondOwner);
      await session.activate(firstOwner, _detail('1'), _part('1'));
      await session.setVolume(25);
      await session.activate(secondOwner, _detail('2'), _part('2'));
      expect(session.snapshots.value.volume, 25);
      await session.setVolume(40);
      await session.activate(firstOwner, _detail('1'), _part('1'));
      expect(session.snapshots.value.volume, 25);
      await session.open(_detail('3'), _part('3'));
      expect(session.snapshots.value.volume, 40);
      await session.stop();
      await session.open(_detail('4'), _part('4'));
      expect(session.snapshots.value.volume, 40);
    },
  );

  test(
    'late volume completion cannot replace a newer choice in another tab',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      final second = manager.acquire('second');
      await first.open(_detail('1'), _part('1'));
      await second.open(_detail('2'), _part('2'));
      final gate = Completer<void>();
      (first.engine as _FakeEngine).nextVolume = gate;
      final slowChange = first.setVolume(25);
      await second.setVolume(40);
      gate.complete();
      await slowChange;
      final third = manager.acquire('third');
      await third.open(_detail('3'), _part('3'));
      expect(first.snapshots.value.volume, 25);
      expect(third.snapshots.value.volume, 40);
    },
  );

  test(
    'coalesced volume changes remember the latest successful target',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      final engine = first.engine as _FakeEngine;
      final gate = Completer<void>();
      engine.nextVolume = gate;
      final changes = [first.setVolume(25)];
      for (var volume = 30.0; volume <= 100; volume += 5) {
        changes.add(first.setVolume(volume));
      }
      expect(first.commandVolume, 100);
      gate.complete();
      await Future.wait(changes);
      expect(engine.volumeCalls, 2);
      final second = manager.acquire('second');
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.volume, 100);
    },
  );

  test(
    'failed, stale and closed volume commands preserve the last shared choice',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      await first.setVolume(25);
      final engine = first.engine as _FakeEngine;
      final failure = Completer<void>();
      engine.nextVolume = failure;
      final failedChange = first.setVolume(40);
      final discardedChange = first.setVolume(50);
      failure.completeError(
        PlayerFailure(
          PlayerFailureKind.nativePlayback,
          'volume failed',
          engine.currentSnapshot.generation,
        ),
      );
      await Future.wait([failedChange, discardedChange]);
      expect(engine.volumeCalls, 2);
      final stale = Completer<void>();
      engine.nextVolume = stale;
      final staleChange = first.setVolume(60);
      await first.open(_detail('next'), _part('next'));
      stale.complete();
      await staleChange;
      expect(first.snapshots.value.volume, 25);
      final closed = Completer<void>();
      engine.nextVolume = closed;
      final closedChange = first.setVolume(70);
      await first.close();
      closed.complete();
      await closedChange;
      await first.setVolume(80);
      final second = manager.acquire('second');
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.volume, 25);
    },
  );

  test('PGC and live share manual volume with ordinary videos', () async {
    final volumes = PlaybackVolumeMemory();
    final manager = _manager(volumeMemory: volumes);
    addTearDown(manager.close);
    final video = manager.acquire('video');
    await video.open(_detail('video'), _part('video'));
    await video.setVolume(25);
    final content = PlaybackSession(
      engine: _FakeEngine(),
      repository: _FakeRepository(autoResolve: true),
      contentRepository: _FakeContentRepository(),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      volumeMemory: volumes,
    );
    addTearDown(content.close);
    await content.open(null, null, target: const PgcPlaybackTarget('1'));
    expect(content.snapshots.value.volume, 25);
    await content.setVolume(40);
    await content.open(null, null, target: const LivePlaybackTarget('42'));
    expect(content.snapshots.value.volume, 40);
    await content.setVolume(0);
    await content.open(null, null, target: const PgcPlaybackTarget('2'));
    expect(content.snapshots.value.volume, 0);
    await video.open(_detail('next'), _part('next'));
    expect(video.snapshots.value.volume, 0);
  });

  test(
    'volume defaults apply until a manual choice and do not become overrides',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await first.open(_detail('1'), _part('1'));
      first.configureSettings(AppSettings(defaultVolume: 25));
      await _flush();
      expect(first.snapshots.value.volume, 25);
      final second = manager.acquire('second');
      second.configureSettings(AppSettings(defaultVolume: 40));
      await second.open(_detail('2'), _part('2'));
      expect(second.snapshots.value.volume, 40);
      await second.setVolume(60);
      final changedSettings = AppSettings(defaultVolume: 80);
      second.configureSettings(changedSettings);
      await _flush();
      expect(second.snapshots.value.volume, 60);
      final third = manager.acquire('third');
      third.configureSettings(changedSettings);
      await third.open(_detail('3'), _part('3'));
      expect(third.snapshots.value.volume, 60);
      expect(changedSettings.defaultVolume, 80);
    },
  );

  test(
    'multiple tabs keep independent sources and release only the closed tab',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      await manager.updateWorkspace(
        allowConcurrent: true,
        activeTabId: 'first',
      );
      await first.open(_detail('1'), _part('1'));
      await first.seek(const Duration(milliseconds: 1250));
      await first.setRate(1.5);
      final generation = first.sourceGeneration;
      final second = manager.acquire('second');
      await manager.updateWorkspace(
        allowConcurrent: true,
        activeTabId: 'second',
      );
      await second.open(_detail('2'), _part('2'));
      expect(first.snapshots.value.phase, PlaybackPhase.playing);
      expect(second.snapshots.value.phase, PlaybackPhase.playing);
      expect(first.sourceGeneration, generation);
      expect(
        first.snapshots.value.position,
        const Duration(milliseconds: 1250),
      );
      expect(first.snapshots.value.rate, 1.5);
      manager.release('first', first);
      await _flush();
      expect((first.engine as _FakeEngine).disposed, isTrue);
      expect(second.snapshots.value.phase, PlaybackPhase.playing);
      await manager.stop();
      expect(second.media, isNull);
    },
  );

  test(
    'pausing all sessions keeps sources, position and manual pause intent',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final first = manager.acquire('first');
      final second = manager.acquire('second');
      await first.open(_detail('1'), _part('1'));
      await second.open(_detail('2'), _part('2'));
      const position = Duration(seconds: 12);
      await first.seek(position);
      final firstMedia = first.media;
      final secondMedia = second.media;
      expect(first.snapshots.value.phase, PlaybackPhase.playing);
      expect(second.snapshots.value.phase, PlaybackPhase.playing);

      await manager.pauseAll();
      await manager.updateWorkspace(
        allowConcurrent: false,
        activeTabId: 'second',
      );
      await manager.updateWorkspace(
        allowConcurrent: true,
        activeTabId: 'first',
      );
      expect(first.media, same(firstMedia));
      expect(second.media, same(secondMedia));
      expect(first.snapshots.value.position, position);
      expect(first.snapshots.value.phase, PlaybackPhase.paused);
      expect(second.snapshots.value.phase, PlaybackPhase.paused);
      await first.play();
      expect(first.snapshots.value.phase, PlaybackPhase.playing);
      expect(second.snapshots.value.phase, PlaybackPhase.paused);
    },
  );

  test('pause all revokes autoplay while a source is resolving', () async {
    final repository = _FakeRepository();
    final manager = _manager(repository: repository);
    addTearDown(manager.close);
    final session = manager.acquire('first');
    final open = session.open(_detail('1'), _part('1'));
    await _flush();
    await manager.pauseAll();
    repository.pendingResolves['1']!.complete(
      _media('1', 80, const Duration(minutes: 2)),
    );
    await open;
    expect((session.engine as _FakeEngine).playCount, 0);
    expect(session.snapshots.value.phase, PlaybackPhase.paused);
  });

  test('featured playback pauses offscreen even with concurrent tabs and resumes user intent', () async {
    final manager = _manager();
    addTearDown(manager.close);
    final feed = manager.acquire('featured', foregroundOnly: true);
    await manager.updateWorkspace(
      allowConcurrent: true,
      activeTabId: 'featured',
    );
    await feed.open(_detail('1'), _part('1'));
    await feed.seek(const Duration(seconds: 7));
    final generation = feed.sourceGeneration;
    await manager.updateWorkspace(
      allowConcurrent: true,
      activeTabId: 'browser',
    );
    expect(feed.snapshots.value.phase, PlaybackPhase.paused);
    await manager.updateWorkspace(
      allowConcurrent: true,
      activeTabId: 'featured',
    );
    expect(feed.snapshots.value.phase, PlaybackPhase.playing);
    expect(feed.snapshots.value.position, const Duration(seconds: 7));
    expect(feed.sourceGeneration, generation);
    await feed.pause();
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'browser',
    );
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'featured',
    );
    expect(feed.snapshots.value.phase, PlaybackPhase.paused);
  });

  test(
    'exclusive workspace waits for stop while the closing player disposes',
    () async {
      final manager = _manager();
      addTearDown(manager.close);
      final featured = manager.acquire('featured', foregroundOnly: true);
      await manager.updateWorkspace(
        allowConcurrent: false,
        activeTabId: 'featured',
      );
      await featured.open(_detail('1'), _part('1'));
      final detached = manager.acquire('window');
      await manager.updateWorkspace(
        allowConcurrent: false,
        activeTabId: 'window',
      );
      final owner = Object();
      detached.attach(owner);
      await detached.activate(owner, _detail('2'), _part('2'));
      final stopping = Completer<void>();
      final disposing = Completer<void>();
      final engine = detached.engine as _FakeEngine
        ..nextStop = stopping
        ..nextDispose = disposing;
      addTearDown(() {
        if (!stopping.isCompleted) stopping.complete();
        if (!disposing.isCompleted) disposing.complete();
      });
      detached.detach(owner);
      manager.release('window', detached);
      var released = false;
      final release = manager.drainReleases().then((_) => released = true);
      final stopCount = engine.stopCount;
      final restore = manager.updateWorkspace(
        allowConcurrent: false,
        activeTabId: 'featured',
      );
      await _flush();
      expect(engine.stopCount, stopCount + 1);
      expect(featured.snapshots.value.phase, PlaybackPhase.paused);
      stopping.complete();
      await _flush();
      expect(featured.snapshots.value.phase, PlaybackPhase.playing);
      expect(released, isFalse);
      disposing.complete();
      await restore;
      expect(await release, isTrue);
    },
  );

  test('exclusive workspace policy suspends other sources and preserves manual pause and preferences', () async {
    final manager = _manager();
    addTearDown(manager.close);
    final first = manager.acquire('first');
    await manager.updateWorkspace(allowConcurrent: false, activeTabId: 'first');
    await first.open(_detail('1'), _part('1'));
    await first.seek(const Duration(milliseconds: 1234));
    await first.setRate(1.5);
    await first.setVolume(25);
    final generation = first.sourceGeneration;
    final second = manager.acquire('second');
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'second',
    );
    await second.open(_detail('2'), _part('2'));
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    expect(second.snapshots.value.phase, PlaybackPhase.playing);
    await manager.updateWorkspace(allowConcurrent: false, activeTabId: 'first');
    expect(second.snapshots.value.phase, PlaybackPhase.paused);
    expect(first.snapshots.value.phase, PlaybackPhase.playing);
    expect(first.sourceGeneration, generation);
    expect(first.snapshots.value.position, const Duration(milliseconds: 1234));
    expect(first.snapshots.value.rate, 1.5);
    expect(first.snapshots.value.volume, 25);
    await first.pause();
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'second',
    );
    await manager.updateWorkspace(allowConcurrent: false, activeTabId: 'first');
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    await manager.updateWorkspace(allowConcurrent: true, activeTabId: 'first');
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    expect(second.snapshots.value.phase, PlaybackPhase.playing);
  });

  test('exclusive workspace policy blocks late resolution and keeps one source behind ordinary pages', () async {
    final repository = _FakeRepository();
    final manager = _manager(repository: repository);
    addTearDown(manager.close);
    final first = manager.acquire('first');
    await manager.updateWorkspace(allowConcurrent: false, activeTabId: 'first');
    final firstOpen = first.open(_detail('1'), _part('1'));
    await _flush();
    final second = manager.acquire('second');
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'second',
    );
    final secondOpen = second.open(_detail('2'), _part('2'));
    await _flush();
    repository.pendingResolves['2']!.complete(
      _media('2', 80, const Duration(minutes: 2)),
    );
    await secondOpen;
    repository.pendingResolves['1']!.complete(
      _media('1', 80, const Duration(minutes: 2)),
    );
    await firstOpen;
    expect((first.engine as _FakeEngine).playCount, 0);
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    expect(second.snapshots.value.phase, PlaybackPhase.playing);
    await manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'settings',
    );
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    expect(second.snapshots.value.phase, PlaybackPhase.playing);
  });

  test('exclusive workspace policy waits for an outgoing native pause and rejects a stale selection', () async {
    final manager = _manager();
    addTearDown(manager.close);
    final first = manager.acquire('first');
    await first.open(_detail('1'), _part('1'));
    final second = manager.acquire('second');
    await second.open(_detail('2'), _part('2'));
    await second.pause();
    final third = manager.acquire('third');
    await third.open(_detail('3'), _part('3'));
    await third.pause();
    final engine = first.engine as _FakeEngine;
    final pause = Completer<void>();
    engine.nextPause = pause;
    final selectSecond = manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'second',
    );
    await _flush();
    final secondPlayCount = (second.engine as _FakeEngine).playCount;
    final selectThird = manager.updateWorkspace(
      allowConcurrent: false,
      activeTabId: 'third',
    );
    // Preserve play intent while permission is blocked.
    await second.togglePlaying();
    await third.togglePlaying();
    expect((second.engine as _FakeEngine).playCount, secondPlayCount);
    expect(third.snapshots.value.phase, PlaybackPhase.paused);
    pause.complete();
    await Future.wait([selectSecond, selectThird]);
    expect(first.snapshots.value.phase, PlaybackPhase.paused);
    expect(second.snapshots.value.phase, PlaybackPhase.paused);
    expect(third.snapshots.value.phase, PlaybackPhase.playing);
  });

  test(
    'account stop cancels every pending source and close disposes every engine',
    () async {
      final repository = _FakeRepository();
      final manager = _manager(repository: repository);
      final first = manager.acquire('first');
      final second = manager.acquire('second');
      final opens = [
        first.open(_detail('1'), _part('1')),
        second.open(_detail('2'), _part('2')),
      ];
      await _flush();
      await manager.stop();
      for (final id in ['1', '2']) {
        repository.pendingResolves[id]!.complete(
          _media(id, 80, const Duration(minutes: 2)),
        );
      }
      await Future.wait(opens);
      expect(first.media, isNull);
      expect(second.media, isNull);
      expect((first.engine as _FakeEngine).playCount, 0);
      expect((second.engine as _FakeEngine).playCount, 0);
      await manager.close();
      expect((first.engine as _FakeEngine).disposed, isTrue);
      expect((second.engine as _FakeEngine).disposed, isTrue);
    },
  );

  test('featured standby and foreground agree on the playurl start', () async {
    final spare = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true)
      ..resolvedMedia = _media(
        '22',
        80,
        const Duration(minutes: 2),
        cloudPosition: const Duration(seconds: 42),
      );
    final history = _FakeHistory();
    final session = PlaybackSession(
      engine: _FakeEngine(),
      repository: repository,
      progress: _FakeProgress()..readValue = const Duration(seconds: 8),
      historyRepository: history,
      accountScope: () => 'user:1',
      featuredStandby: FeaturedPreparedEngine(createEngine: () => spare),
      resolveFeatured: repository.resolve,
    );
    addTearDown(session.close);
    final owner = Object();
    final a = _detail('11'), b = _detail('22');
    session.setFeaturedNeighbor(
      owner,
      (a.summary.id, '11'),
      (b.summary.id, '22'),
    );
    await session.open(a, a.parts.single);
    await _flush();
    expect(spare.openOptions.single.startPosition, const Duration(seconds: 42));
    expect(history.reports.map((record) => record.target.cid), ['11']);
    session.setFeaturedNeighbor(owner, (b.summary.id, '22'), null);
    await session.open(b, b.parts.single);
    expect(session.engine, same(spare));
    expect(spare.seekTargets, isEmpty);
    expect(history.reads, isEmpty);
  });

  for (final (cloud, local, explicit, remember, scope, expected) in [
    (42, 8, null, true, 'user:1', 42),
    (8, 42, null, true, 'user:1', 8),
    (42, 0, null, true, 'user:1', 42),
    (0, 42, null, true, 'user:1', 0),
    (115, 42, null, true, 'user:1', 0),
    (42, 8, 13, true, 'user:1', 13),
    (42, 8, 0, true, 'user:1', 0),
    (42, 8, null, false, 'user:1', 0),
    (42, 8, null, true, 'guest', 8),
  ]) {
    test(
      'playurl start: cloud=$cloud local=$local link=$explicit remember=$remember $scope',
      () async {
        final engine = _FakeEngine();
        final history = _FakeHistory();
        final progress = _FakeProgress()..readValue = Duration(seconds: local);
        final repository = _FakeRepository(autoResolve: true)
          ..resolvedMedia = _media(
            '11',
            80,
            const Duration(minutes: 2),
            cloudPosition: Duration(seconds: cloud),
          );
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: progress,
          historyRepository: history,
          accountScope: () => scope,
        );
        addTearDown(session.close);
        session.configureSettings(AppSettings(resumePlayback: remember));
        await session.open(
          _detail('11'),
          _part('11'),
          position: explicit == null ? null : Duration(seconds: explicit),
        );
        await _flush();
        final start = Duration(seconds: expected);
        expect(engine.openOptions.single.startPosition, start);
        expect(engine.seekTargets, isEmpty);
        expect(history.reads, isEmpty);
        if (scope == 'guest') {
          expect(history.reports, isEmpty);
        } else {
          expect(history.reports.first.position, start);
        }
        await session.pause();
        expect(progress.writes.last.position, start);
      },
    );
  }

  for (final (playurl, fromPlayer, expected) in [
    (null, 8, 8),
    (null, 0, 0),
    (42, 8, 42),
    (0, 8, 0),
    (999, 8, 8),
  ]) {
    test(
      'parallel player/v2=$fromPlayer, playurl=$playurl opens at $expected without seek',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository();
        final metadata = _FakeMetadataRepository();
        final history = _FakeHistory();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress()..readValue = const Duration(seconds: 65),
          historyRepository: history,
          metadataRepository: metadata,
          accountScope: () => 'user:1',
        );
        addTearDown(session.close);
        final opening = session.open(_detail('11'), _part('11'));
        await _flush();
        expect(repository.pendingResolves, contains('11'));
        expect(metadata.metadataCalls, ['11']);
        metadata.metadataPending['11']!.complete(
          PlaybackMetadata(
            loginMid: '1',
            cloudPosition: Duration(seconds: fromPlayer),
            subtitles: const [],
            chapters: const [],
          ),
        );
        await _flush();
        expect(engine.sources, isEmpty);
        expect(history.reports, isEmpty);
        repository.pendingResolves['11']!.complete(
          _media(
            '11',
            80,
            const Duration(minutes: 2),
            cloudPosition: playurl == null ? null : Duration(seconds: playurl),
          ),
        );
        await opening;
        await _flush();
        final start = Duration(seconds: expected);
        expect(engine.openOptions.single.startPosition, start);
        expect(engine.seekTargets, isEmpty);
        expect(history.reads, isEmpty);
        expect(metadata.metadataCalls, ['11']);
        expect(history.reports.single.position, start);
        final actual = start + const Duration(seconds: 2);
        engine.emit(engine.currentSnapshot.copyWith(position: actual));
        await session.close();
        expect(history.reports.map((r) => r.position), [start, actual]);
      },
    );
  }

  test(
    'playurl starts before slow player/v2 and ignores its later position',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true)
        ..resolvedMedia = _media(
          '11',
          80,
          const Duration(minutes: 2),
          cloudPosition: const Duration(seconds: 30),
        );
      final metadata = _FakeMetadataRepository();
      final history = _FakeHistory();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress()..readValue = const Duration(seconds: 80),
        historyRepository: history,
        metadataRepository: metadata,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      await session
          .open(_detail('11'), _part('11'))
          .timeout(const Duration(seconds: 1));
      await _flush();
      expect(history.reports.single.position, const Duration(seconds: 30));
      metadata.metadataPending['11']!.complete(
        const PlaybackMetadata(
          cloudPosition: Duration(seconds: 80),
          subtitles: [],
          chapters: [
            VideoChapter(
              start: Duration.zero,
              end: Duration(seconds: 15),
              title: 'Intro',
            ),
          ],
        ),
      );
      await _flush();
      expect(session.chapters.single.title, 'Intro');
      expect(engine.seekTargets, isEmpty);
      expect(metadata.metadataCalls, ['11']);
      expect(history.reads, isEmpty);
    },
  );

  for (final failure in ['network', 'other account', 'anonymous', 'unknown']) {
    test(
      'early player/v2 $failure reports only new playback after local resume',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository();
        final metadata = _FakeMetadataRepository();
        final history = _FakeHistory();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress()..readValue = const Duration(seconds: 20),
          historyRepository: history,
          metadataRepository: metadata,
          accountScope: () => 'user:1',
        );
        addTearDown(session.close);
        final opening = session.open(_detail('11'), _part('11'));
        await _flush();
        final request = metadata.metadataPending['11']!;
        if (failure == 'network') {
          request.completeError(
            const AppFailure(AppFailureKind.network, 'offline'),
          );
        } else {
          request.complete(
            PlaybackMetadata(
              loginMid: failure == 'other account'
                  ? '2'
                  : failure == 'anonymous'
                  ? '0'
                  : '1',
              cloudPosition: failure == 'unknown' ? null : Duration.zero,
              subtitles: const [],
              chapters: const [],
            ),
          );
        }
        await _flush();
        repository.completeResolve('11');
        await opening;
        await _flush();
        expect(session.error, isNull);
        if (failure == 'network') expect(session.chaptersMessage, 'offline');
        expect(
          engine.openOptions.single.startPosition,
          const Duration(seconds: 20),
        );
        expect(engine.seekTargets, isEmpty);
        expect(history.reports, isEmpty);
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 21),
          ),
        );
        await session.pause();
        await session.close();
        expect(history.reports.single.position, const Duration(seconds: 21));
        expect(metadata.metadataCalls, ['11']);
        expect(history.reads, isEmpty);
      },
    );
  }

  for (final manual in [false, true]) {
    test(
      'pending metadata shares one read and respects manual seek=$manual',
      () async {
        final engine = _FakeEngine();
        final metadata = _FakeMetadataRepository();
        final history = _FakeHistory();
        final progress = _FakeProgress()
          ..readValue = const Duration(seconds: 68);
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: progress,
          historyRepository: history,
          accountScope: () => 'user:1',
        );
        addTearDown(session.close);
        await session
            .open(_detail('11'), _part('11'))
            .timeout(const Duration(seconds: 1));
        await session.pause();
        expect(
          engine.openOptions.single.startPosition,
          const Duration(seconds: 68),
        );
        expect(history.reads, isEmpty);
        expect(metadata.metadataCalls, ['11']);
        expect(history.reports, isEmpty);
        expect(progress.writes, isEmpty);
        if (manual) await session.seek(const Duration(seconds: 23));
        metadata.metadataPending['11']!.complete(
          const PlaybackMetadata(
            cloudPosition: Duration(seconds: 12),
            subtitles: [],
            chapters: [],
          ),
        );
        await _flush();
        final expected = Duration(seconds: manual ? 23 : 12);
        expect(engine.seekTargets, [expected]);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(history.reports.map((report) => report.position), [expected]);
        expect(progress.writes.last.position, expected);
      },
    );
  }

  for (final seeking in [false, true]) {
    test(
      'close during player/v2 or unconfirmed seek ($seeking) never reports the old offset',
      () async {
        final engine = _FakeEngine();
        final metadata = _FakeMetadataRepository();
        final history = _FakeHistory();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: _FakeProgress()..readValue = const Duration(seconds: 20),
          historyRepository: history,
          accountScope: () => 'user:1',
        );
        await session.open(_detail('11'), _part('11'));
        final gate = Completer<void>();
        if (seeking) engine.nextSeek = gate;
        final manual = seeking
            ? session.seek(const Duration(seconds: 40))
            : null;
        await session.close().timeout(const Duration(seconds: 1));
        expect(metadata.metadataTokens['11']!.isCancelled, isTrue);
        gate.complete();
        await manual;
        metadata.metadataPending['11']!.complete(
          const PlaybackMetadata(
            cloudPosition: Duration(seconds: 80),
            subtitles: [],
            chapters: [],
          ),
        );
        await _flush();
        expect(history.reports, isEmpty);
        expect(
          engine.seekTargets,
          seeking ? [const Duration(seconds: 40)] : isEmpty,
        );
      },
    );
  }

  test(
    'two seconds of fresh playback survive an unavailable history read',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory()
        ..readFailure = const AppFailure(AppFailureKind.network, 'offline');
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      await session.open(_detail('11'), _part('11'));
      await _flush();
      expect(history.reports, isEmpty);
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 2)),
      );
      await session.close();
      expect(history.reports.single.position, const Duration(seconds: 2));
    },
  );

  test('switching quality while cloud is pending cannot publish the provisional start', () async {
    final engine = _FakeEngine();
    final pending = Completer<Duration?>();
    final history = _FakeHistory()..nextRead = pending;
    final repository = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress()..readValue = const Duration(seconds: 20),
      historyRepository: history,
      accountScope: () => 'user:1',
    );
    addTearDown(session.close);
    await session.open(_detail('11'), _part('11'), desiredPlaying: false);
    repository.resolvedMedia = _media(
      '11',
      64,
      const Duration(minutes: 2),
      cloudPosition: const Duration(seconds: 60),
    );
    await session.changeQuality(64);
    expect(history.reads.single.cancellation.isCancelled, isTrue);
    pending.complete(const Duration(seconds: 44));
    await _flush();
    expect(engine.openOptions.last.startPosition, const Duration(seconds: 20));
    expect(engine.seekTargets, isEmpty);
    expect(history.reports, isEmpty);
    await session.seek(const Duration(seconds: 22));
    await _flush();
    expect(history.reports.single.position, const Duration(seconds: 22));
  });

  for (final (local, remote, remember, scope, expected)
      in <(Duration?, Duration?, bool, String, Duration)>[
        (
          const Duration(seconds: 8),
          const Duration(seconds: 42),
          true,
          'user:1',
          const Duration(seconds: 42),
        ),
        (
          Duration.zero,
          const Duration(seconds: 42),
          true,
          'user:1',
          const Duration(seconds: 42),
        ),
        (
          const Duration(seconds: 42),
          const Duration(seconds: 8),
          true,
          'user:1',
          const Duration(seconds: 8),
        ),
        (
          const Duration(seconds: 42),
          Duration.zero,
          true,
          'user:1',
          Duration.zero,
        ),
        (
          const Duration(seconds: 42),
          const Duration(seconds: 118),
          true,
          'user:1',
          Duration.zero,
        ),
        (
          const Duration(seconds: 42),
          null,
          true,
          'user:1',
          const Duration(seconds: 42),
        ),
        (
          null,
          const Duration(milliseconds: 42678),
          true,
          'user:1',
          const Duration(milliseconds: 42678),
        ),
        (null, null, true, 'user:1', Duration.zero),
        (null, const Duration(seconds: 118), true, 'user:1', Duration.zero),
        (null, const Duration(seconds: 42), false, 'user:1', Duration.zero),
        (null, const Duration(seconds: 42), true, 'guest', Duration.zero),
      ]) {
    test(
      'resume precedence: local=$local remote=$remote remember=$remember scope=$scope',
      () async {
        final engine = _FakeEngine();
        final history = _FakeHistory()..readValue = remote;
        final progress = _FakeProgress()..readValue = local;
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: progress,
          historyRepository: history,
          accountScope: () => scope,
        );
        addTearDown(session.close);
        session.configureSettings(AppSettings(resumePlayback: remember));
        await session.open(_detail('11'), _part('11'));
        await _flush();
        expect(engine.openOptions.single.startPosition, local ?? Duration.zero);
        expect(engine.currentSnapshot.position, expected);
        expect(history.reads.length, remember && scope == 'user:1' ? 1 : 0);
        if (scope == 'guest') expect(history.reports, isEmpty);
      },
    );
  }

  for (final local in [null, Duration.zero, const Duration(seconds: 19)]) {
    test('selected PGC episode prefers cloud position over $local', () async {
      final engine = _FakeEngine();
      final progress = _FakeProgress()..readValue = local;
      final history = _FakeHistory()..readValue = const Duration(seconds: 42);
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository(),
        progress: progress,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      await session.open(
        _detail('22'),
        _part('22'),
        target: const PgcPlaybackTarget('2', cid: '22', seasonId: '42'),
      );
      await _flush();
      expect(engine.openOptions.single.startPosition, local ?? Duration.zero);
      expect(engine.currentSnapshot.position, const Duration(seconds: 42));
      expect(history.reads.single.target.episodeId, '2');
      expect(history.reads.single.target.seasonId, '42');
      expect(history.reads.single.target.cid, '22');
      expect(engine.openedUris, hasLength(1));
    });
  }

  test(
    'cloud read failure starts at zero without failing media preparation',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory()
        ..readFailure = const AppFailure(AppFailureKind.network, 'offline');
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      await session.open(_detail('11'), _part('11'));
      expect(engine.openOptions.single.startPosition, Duration.zero);
      expect(session.media, isNotNull);
      expect(session.error, isNull);
      expect(session.auxiliaryMessage, '云端进度读取失败，本次从头播放');
    },
  );

  for (final failed in [true, false]) {
    test(
      'unverified local start is not reported on pause or close (failed=$failed)',
      () async {
        final engine = _FakeEngine();
        final history = _FakeHistory();
        if (failed) {
          history.readFailure = const AppFailure(
            AppFailureKind.network,
            'offline',
          );
        }
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress()..readValue = const Duration(seconds: 20),
          historyRepository: history,
          accountScope: () => 'user:1',
        );
        await session.open(_detail('11'), _part('11'));
        await session.pause();
        expect(engine.currentSnapshot.position, const Duration(seconds: 20));
        if (failed) expect(session.auxiliaryMessage, contains('本地进度'));
        await session.close();
        expect(history.reports, isEmpty);
      },
    );
  }

  for (final action in ['pause', 'close', 'switch']) {
    test(
      'local fallback resumes periodic reports and flushes on $action',
      () async {
        const duration = Duration(minutes: 30);
        var now = Duration.zero;
        final engine = _FakeEngine(openDuration: duration);
        final history = _FakeHistory()
          ..readFailure = const AppFailure(AppFailureKind.network, 'offline');
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(
            autoResolve: true,
            mediaDuration: duration,
          ),
          progress: _FakeProgress()..readValue = const Duration(minutes: 5),
          historyRepository: history,
          historyNow: () => now,
          accountScope: () => 'user:1',
        );
        addTearDown(session.close);
        await session.open(_detail('11'), _part('11'));
        await _flush();
        expect(engine.currentSnapshot.position, const Duration(minutes: 5));
        expect(history.reports, isEmpty);
        Future<void> playTo(int seconds) async {
          now = Duration(seconds: seconds - 300);
          engine.emit(
            engine.currentSnapshot.copyWith(
              position: Duration(seconds: seconds),
            ),
          );
          await _flush();
        }

        Iterable<int> reported() =>
            history.reports.map((r) => r.position.inSeconds);
        await playTo(301);
        await playTo(315);
        expect(reported(), [301]);
        await playTo(316);
        await playTo(900);
        await playTo(902);
        expect(reported(), [301, 316, 900]);
        switch (action) {
          case 'pause':
            await session.pause();
          case 'close':
            await session.close();
          case 'switch':
            await session.open(_detail('12'), _part('12'));
        }
        await _flush();
        expect(reported(), [301, 316, 900, 902]);
        expect(history.reports.last.target.cid, '11');
        expect(engine.seekTargets, isEmpty);
      },
    );
  }

  test(
    'buffering, seeking and sub-second samples do not verify an old position',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = const Duration(seconds: 20),
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      await session.open(_detail('11'), _part('11'));
      engine.emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(milliseconds: 20950),
        ),
      );
      engine.emit(
        engine.currentSnapshot.copyWith(
          isBuffering: true,
          position: const Duration(seconds: 21),
        ),
      );
      engine.emit(engine.currentSnapshot.copyWith(isBuffering: false));
      engine.emit(
        engine.currentSnapshot.copyWith(
          isSeeking: true,
          position: const Duration(seconds: 30),
        ),
      );
      engine.emit(engine.currentSnapshot.copyWith(isSeeking: false));
      await session.pause();
      await session.close();
      expect(history.reports, isEmpty);
    },
  );

  test(
    'automatic sponsor seek alone cannot publish a local fallback',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final history = _FakeHistory();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = const Duration(seconds: 10),
        sponsorRepository: sponsor,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      session.configureSettings(
        AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
      );
      await session.open(_detail('11'), _part('11'));
      sponsor.pending['11']!.complete([_sponsorSegment]);
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
      await session.close();
      expect(history.reports, isEmpty);
    },
  );

  testWidgets('timed out fallback cannot jump or upload stale progress', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final pending = Completer<Duration?>();
    final history = _FakeHistory()..nextRead = pending;
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress()..readValue = const Duration(seconds: 20),
      historyRepository: history,
      accountScope: () => 'user:1',
    );
    addTearDown(session.close);
    await session.open(_detail('11'), _part('11'));
    await tester.pump(const Duration(seconds: 4));
    expect(history.reads.single.cancellation.isCancelled, isTrue);
    pending.complete(const Duration(seconds: 42));
    await tester.pump();
    expect(engine.seekTargets, isEmpty);
    expect(history.reports, isEmpty);
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 26)),
    );
    await tester.pump();
    expect(history.reports.single.position, const Duration(seconds: 26));
    await session.seek(const Duration(seconds: 12));
    await tester.pump();
    expect(history.reports.last.position, const Duration(seconds: 12));
  });

  testWidgets('cloud timeout releases actual progress observed while waiting', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final history = _FakeHistory()..nextRead = Completer<Duration?>();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress()..readValue = const Duration(seconds: 20),
      historyRepository: history,
      accountScope: () => 'user:1',
    );
    addTearDown(session.close);
    await session.open(_detail('11'), _part('11'));
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 22)),
    );
    await session.pause();
    await tester.pump();
    expect(history.reports, isEmpty);
    await tester.pump(const Duration(seconds: 4));
    expect(history.reports.single.position, const Duration(seconds: 22));
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
  });

  test('old cloud progress cannot open a replacement part', () async {
    final engine = _FakeEngine();
    final history = _FakeHistory()..nextRead = Completer<Duration?>();
    final gate = history.nextRead!;
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress()..readValue = null,
      historyRepository: history,
      accountScope: () => 'user:1',
    );
    addTearDown(session.close);
    final old = session.open(_detail('11'), _part('11'));
    await _flush();
    await session.open(_detail('12'), _part('12'));
    expect(history.reads.first.cancellation.isCancelled, isTrue);
    gate.complete(const Duration(seconds: 55));
    await old;
    await _flush();
    expect(engine.openOptions, hasLength(2));
    expect(engine.openOptions.last.startPosition, Duration.zero);
    expect(engine.seekTargets, isEmpty);
    expect(session.part?.cid, '12');
  });

  test(
    'same account with a new session epoch rejects late cloud progress',
    () async {
      var epoch = 1;
      final engine = _FakeEngine();
      final history = _FakeHistory()..nextRead = Completer<Duration?>();
      final gate = history.nextRead!;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      final opening = session.open(_detail('11'), _part('11'));
      await _flush();
      epoch++;
      gate.complete(const Duration(seconds: 55));
      await opening;
      await _flush();
      expect(engine.openOptions, hasLength(1));
      expect(engine.seekTargets, isEmpty);
      expect(history.reports, isEmpty);
    },
  );

  test(
    'media starts while cloud progress is pending without saving zero',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory()..nextRead = Completer<Duration?>();
      final gate = history.nextRead!;
      final progress = _FakeProgress()..readValue = null;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      await session
          .open(_detail('11'), _part('11'))
          .timeout(const Duration(seconds: 1));
      expect(session.isResolving, isFalse);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(engine.currentSnapshot.position, Duration.zero);
      expect(history.reports, isEmpty);
      await session.pause();
      expect(progress.writes, isEmpty);
      gate.complete(const Duration(seconds: 42));
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 42)]);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      expect(history.reports.first.position, const Duration(seconds: 42));
      expect(progress.writes, isNotEmpty);
    },
  );

  test(
    'early cloud response waits for the native source to be ready',
    () async {
      final engine = _FakeEngine()..nextOpen = Completer<void>();
      final nativeReady = engine.nextOpen!;
      final history = _FakeHistory()..readValue = const Duration(seconds: 42);
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      final opening = session.open(_detail('11'), _part('11'));
      await _flush();
      expect(history.reads, hasLength(1));
      expect(engine.seekTargets, isEmpty);
      nativeReady.complete();
      await opening;
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 42)]);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    },
  );

  test(
    'closing during native preparation rejects an early cloud response',
    () async {
      final engine = _FakeEngine()..nextOpen = Completer<void>();
      final nativeReady = engine.nextOpen!;
      final history = _FakeHistory()..readValue = const Duration(seconds: 42);
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      final opening = session.open(_detail('11'), _part('11'));
      await _flush();
      await session.close();
      nativeReady.complete();
      await opening;
      await _flush();
      expect(engine.disposed, isTrue);
      expect(engine.seekTargets, isEmpty);
      expect(history.reports, isEmpty);
    },
  );

  test(
    'a cloud read failure after closing cannot notify a disposed session',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory()..nextRead = Completer<Duration?>();
      final gate = history.nextRead!;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      await session.open(_detail('11'), _part('11'));
      await session.close();
      gate.completeError(
        const AppFailure(AppFailureKind.network, 'late failure'),
      );
      await _flush();
      expect(session.auxiliaryMessage, isNull);
      expect(engine.seekTargets, isEmpty);
      expect(history.reports, isEmpty);
    },
  );

  for (final action in [
    'seek',
    'replay',
    'stop',
    'close',
    'disable',
    'account',
  ]) {
    test('late cloud progress is discarded after $action', () async {
      var scope = 'user:1';
      final engine = _FakeEngine();
      final history = _FakeHistory()..nextRead = Completer<Duration?>();
      final gate = history.nextRead!;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => scope,
      );
      addTearDown(session.close);
      await session.open(_detail('11'), _part('11'));
      switch (action) {
        case 'seek':
          await session.seek(const Duration(seconds: 10));
        case 'replay':
          engine.emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.ended,
              position: engine.currentSnapshot.duration,
            ),
          );
          await session.togglePlaying();
        case 'stop':
          await session.stop();
        case 'close':
          await session.close();
        case 'disable':
          session.configureSettings(AppSettings(resumePlayback: false));
          session.configureSettings(AppSettings(resumePlayback: true));
        case 'account':
          scope = 'user:2';
      }
      if (action != 'account') {
        expect(history.reads.single.cancellation.isCancelled, isTrue);
      }
      gate.complete(const Duration(seconds: 42));
      await _flush();
      expect(engine.seekTargets, switch (action) {
        'seek' => [const Duration(seconds: 10)],
        'replay' => [Duration.zero],
        _ => isEmpty,
      });
      expect(session.error, isNull);
      if (action == 'stop' || action == 'close' || action == 'account') {
        expect(history.reports, isEmpty);
      }
    });
  }

  test(
    'manual seek during a local progress read prevents a cloud resume',
    () async {
      final engine = _FakeEngine();
      final progress = _FakeProgress()..nextRead = Completer<Duration?>();
      final gate = progress.nextRead!;
      final history = _FakeHistory()..readValue = const Duration(seconds: 42);
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      final opening = session.open(_detail('11'), _part('11'));
      await _flush();
      await session.seek(const Duration(seconds: 10));
      await session.seekBy(const Duration(seconds: 5));
      expect(session.commandPosition, const Duration(seconds: 15));
      gate.complete(const Duration(seconds: 45));
      await opening;
      await _flush();
      expect(history.reads, isEmpty);
      expect(engine.seekTargets, isEmpty);
      expect(
        engine.openOptions.single.startPosition,
        const Duration(seconds: 15),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 15));
    },
  );

  test(
    'pending seek is clamped to the new source and does not carry over',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final opening = session.open(_detail('one'), _part('one'));
      await session.seek(const Duration(hours: 1));
      await opening;
      expect(engine.openOptions.single.startPosition, session.media!.duration);
      await session.open(_detail('two'), _part('two'));
      expect(engine.openOptions.last.startPosition, Duration.zero);
    },
  );

  test(
    'local read error preserves playback and a paused unread record',
    () async {
      final gate = Completer<Duration?>();
      final progress = _FakeProgress()..nextRead = gate;
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final opening = session.open(
        _detail('one'),
        _part('one'),
        desiredPlaying: false,
      );
      await _flush();
      gate.completeError(StateError('local read failed'));
      await opening;
      expect(session.error, isNull);
      expect(session.auxiliaryMessage, contains('本地进度读取失败'));
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.stop();
      expect(progress.writes, isEmpty);
    },
  );

  for (final remote in [
    Duration.zero,
    const Duration(seconds: -1),
    const Duration(seconds: 118),
    const Duration(seconds: 5),
  ]) {
    test(
      'cloud resume does not rewind or restore an invalid position: $remote',
      () async {
        final engine = _FakeEngine();
        final history = _FakeHistory()..nextRead = Completer<Duration?>();
        final gate = history.nextRead!;
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress()..readValue = null,
          historyRepository: history,
          accountScope: () => 'user:1',
        );
        addTearDown(session.close);
        await session.open(_detail('11'), _part('11'));
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 10),
          ),
        );
        gate.complete(remote);
        await _flush();
        expect(engine.seekTargets, isEmpty);
        expect(engine.currentSnapshot.position, const Duration(seconds: 10));
        expect(history.reports.last.position, const Duration(seconds: 10));
      },
    );
  }

  test(
    'a failed native open releases an early cloud response without seeking',
    () async {
      final engine = _FakeEngine()..nextOpen = Completer<void>();
      final nativeReady = engine.nextOpen!;
      final history = _FakeHistory()..readValue = const Duration(seconds: 42);
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress()..readValue = null,
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      final opening = session.open(
        _detail('11'),
        _part('11'),
        desiredPlaying: false,
      );
      await _flush();
      nativeReady.completeError(
        const PlayerFailure(
          PlayerFailureKind.nativePlayback,
          'native failure',
          1,
        ),
      );
      await opening;
      await _flush();
      expect(engine.seekTargets, isEmpty);
      expect(history.reports, isEmpty);
      expect(session.error, 'native failure');
    },
  );

  test(
    'reports every 15 seconds and flushes backward seek, pause and completion',
    () async {
      var now = Duration.zero;
      final engine = _FakeEngine();
      final history = _FakeHistory();
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        historyRepository: history,
        accountScope: () => 'user:1',
        historyNow: () => now,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(resumePlayback: false));
      await session.open(_detail('11'), _part('11'));
      await _flush();
      for (final seconds in [5, 10, 14]) {
        now = Duration(seconds: seconds);
        engine.emit(engine.currentSnapshot.copyWith(position: now));
        await _flush();
      }
      expect(history.reports, hasLength(1));
      now = const Duration(seconds: 15);
      engine.emit(engine.currentSnapshot.copyWith(position: now));
      await _flush();
      expect(history.reports.last.position, now);
      expect(history.reports, hasLength(2));
      await session.seek(const Duration(seconds: 3));
      await _flush();
      expect(history.reports.last.position, const Duration(seconds: 3));
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 4)),
      );
      await session.pause();
      await _flush();
      expect(history.reports.last.position, const Duration(seconds: 4));
      engine.emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(seconds: 120),
          phase: PlaybackPhase.ended,
        ),
      );
      await _flush();
      expect(history.reports.last.completed, isTrue);
      expect(progress.writes, isNotEmpty);
    },
  );

  test(
    'switch, stop and PGC preserve the captured old progress identity',
    () async {
      final engine = _FakeEngine();
      final history = _FakeHistory();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository(),
        progress: _FakeProgress(),
        historyRepository: history,
        accountScope: () => 'user:1',
      );
      addTearDown(session.close);
      await session.open(_detail('11'), _part('11'));
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 9)),
      );
      await session.open(
        _detail('12'),
        _part('12'),
        target: const PgcPlaybackTarget('7', cid: '12', seasonId: '8'),
      );
      await _flush();
      expect(
        history.reports.any(
          (r) => r.target.cid == '11' && r.position.inSeconds == 9,
        ),
        isTrue,
      );
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await session.stop();
      await _flush();
      expect(history.reports.last.target.episodeId, '7');
      expect(history.reports.last.target.seasonId, '8');
      expect(history.reports.last.position.inSeconds, 11);
    },
  );

  for (final target in <ContentPlaybackTarget?>[
    null,
    const PgcPlaybackTarget('7', cid: 'one'),
  ]) {
    test(
      'storyboard preloads during resolution without delaying playback; target=${target?.key}',
      () async {
        final metadata = _FakeMetadataRepository();
        final repository = _FakeRepository();
        final contentReady = Completer<PlaybackMedia>();
        final content = _FakeContentRepository()..pending = contentReady;
        final nativeReady = Completer<void>();
        final engine = _FakeEngine()..nextOpen = nativeReady;
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          contentRepository: content,
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        final opening = session.open(
          _detail('one'),
          _part('one'),
          target: target,
        );
        await _flush();
        expect(metadata.storyboardCalls, ['one']);
        expect(session.storyboardLoading, isTrue);
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, hasLength(1));
        await _flush();
        expect(engine.sources, isEmpty);
        expect(session.media, isNull);

        if (target == null) {
          repository.completeResolve('one');
        } else {
          contentReady.complete(_media('one', 80, const Duration(minutes: 2)));
        }
        await _flush();
        expect(engine.sources, hasLength(1));
        expect(session.media, isNull);
        expect(session.storyboardLoading, isTrue);

        nativeReady.complete();
        await opening;
        expect(session.media, isNotNull);
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        expect(session.storyboardLoading, isTrue);
        metadata.storyboardPending['one']?.complete(_storyboard);
        await _flush();
        expect(session.storyboard, same(_storyboard));
        expect(session.storyboardLoading, isFalse);
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, hasLength(1));
        expect(engine.seekTargets, isEmpty);
      },
    );
  }

  for (final target in const [
    LivePlaybackTarget('8'),
    OfflinePlaybackTarget('task'),
  ]) {
    test(
      '${target.key} skips storyboard preloading and preview reads',
      () async {
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: _FakeRepository(),
          contentRepository: _FakeContentRepository(),
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'), target: target);
        await session.ensureStoryboard();
        expect(session.media, isNotNull);
        expect(metadata.storyboardCalls, isEmpty);
        expect(session.storyboardLoading, isFalse);
      },
    );
  }

  test(
    'optional timeline failures preserve media and single-flight reads',
    () async {
      final metadata = _FakeMetadataRepository();
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      metadata.metadataPending['one']?.completeError(
        const AppFailure(AppFailureKind.network, 'metadata unavailable'),
      );
      await _flush();
      await session.ensureStoryboard();
      expect(metadata.storyboardCalls, ['one']);
      metadata.storyboardPending['one']?.completeError(
        const AppFailure(AppFailureKind.timeout, 'preview unavailable'),
      );
      await _flush();
      expect(session.storyboardLoading, isFalse);
      expect(session.storyboardMessage, '缩略图暂时不可用');
      expect(session.media, isNotNull);
      expect(session.chapters, isEmpty);
      expect(session.error, isNull);
    },
  );

  for (final kind in [
    null,
    AppFailureKind.network,
    AppFailureKind.timeout,
    AppFailureKind.authentication,
    AppFailureKind.permission,
    AppFailureKind.rateLimited,
    AppFailureKind.notFound,
    AppFailureKind.protocol,
  ]) {
    test(
      'storyboard preload $kind retries on the next preview entry without cooldown',
      () async {
        final engine = _FakeEngine();
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        expect(metadata.storyboardCalls, ['one']);
        if (kind == null) {
          metadata.storyboardPending['one']?.complete(null);
        } else {
          metadata.storyboardPending['one']?.completeError(
            AppFailure(kind, 'preview unavailable'),
          );
        }
        await _flush();
        expect(metadata.storyboardCalls, ['one']);
        expect(session.storyboardMessage, kind == null ? null : '缩略图暂时不可用');
        expect(session.error, isNull);

        final retry = session.ensureStoryboard();
        expect(metadata.storyboardCalls, ['one', 'one']);
        expect(session.storyboardLoading, isTrue);
        expect(session.storyboardMessage, isNull);
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, hasLength(2));
        metadata.storyboardPending['one']?.complete(_storyboard);
        await retry;
        expect(session.storyboard, same(_storyboard));
        expect(session.storyboardLoading, isFalse);
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, hasLength(2));
        expect(engine.seekTargets, isEmpty);
      },
    );
  }

  test(
    'storyboard can recover after more than three failed preview entries',
    () async {
      final metadata = _FakeMetadataRepository();
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      for (var attempt = 0; attempt < 4; attempt++) {
        final pending = session.ensureStoryboard();
        metadata.storyboardPending['one']?.complete(null);
        await pending;
        await _flush();
        expect(metadata.storyboardCalls, hasLength(attempt + 1));
      }
      final retry = session.ensureStoryboard();
      metadata.storyboardPending['one']?.complete(_storyboard);
      await retry;
      expect(metadata.storyboardCalls, hasLength(5));
      expect(session.storyboard, same(_storyboard));
      expect(session.error, isNull);
    },
  );

  for (final empty in [false, true]) {
    test(
      'late storyboard failure cannot reset a replacement source; empty=$empty',
      () async {
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        await session.open(_detail('two'), _part('two'));
        expect(metadata.storyboardTokens['one']?.isCancelled, isTrue);
        expect(metadata.storyboardCalls, ['one', 'two']);
        if (empty) {
          metadata.storyboardPending['one']?.complete(null);
        } else {
          metadata.storyboardPending['one']?.completeError(
            const AppFailure(AppFailureKind.timeout, 'late preview failure'),
          );
        }
        await _flush();
        expect(session.storyboardLoading, isTrue);
        expect(session.storyboardMessage, isNull);
        metadata.storyboardPending['two']?.complete(_storyboard);
        await _flush();
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, ['one', 'two']);
        expect(session.storyboard, same(_storyboard));
      },
    );
  }

  for (final changeScope in [false, true]) {
    test(
      'storyboard retries cannot cross an account transition; scope=$changeScope',
      () async {
        var epoch = 0;
        var scope = 'account';
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => scope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        metadata.storyboardPending['one']?.completeError(
          const AppFailure(AppFailureKind.timeout, 'preview unavailable'),
        );
        await _flush();
        if (changeScope) {
          scope = 'replacement';
        } else {
          epoch++;
        }
        await session.ensureStoryboard();
        expect(metadata.storyboardCalls, ['one']);
      },
    );
  }

  test(
    'timeline loads chapters and storyboard independently without seek',
    () async {
      final metadata = _FakeMetadataRepository();
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      metadata.metadataPending['one']?.complete(_timelineMetadata);
      await _flush();
      expect(repository.pendingSubtitles, isEmpty);
      expect(session.chapters.single.title, 'Chapter one');
      expect(metadata.storyboardCalls, ['one']);
      await session.ensureStoryboard();
      expect(metadata.storyboardPending, hasLength(1));
      expect(session.storyboardLoading, isTrue);
      metadata.storyboardPending['one']?.complete(_storyboard);
      await _flush();
      expect(session.storyboard, same(_storyboard));
      expect(session.storyboardLoading, isFalse);
      expect(engine.seekTargets, isEmpty);
    },
  );

  test(
    'old chapter and storyboard responses cannot change a new source',
    () async {
      final metadata = _FakeMetadataRepository();
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      await session.open(_detail('two'), _part('two'));
      expect(metadata.storyboardTokens['one']?.isCancelled, isTrue);
      metadata.metadataPending['one']?.complete(_timelineMetadata);
      metadata.storyboardPending['one']?.complete(_storyboard);
      await _flush();
      expect(session.chapters, isEmpty);
      expect(session.storyboard, isNull);
      metadata.metadataPending['two']?.complete(_timelineMetadata);
      await _flush();
      expect(session.chapters, hasLength(1));
      await session.stop();
      expect(metadata.storyboardTokens['two']?.isCancelled, isTrue);
      metadata.storyboardPending['two']?.complete(_storyboard);
      await _flush();
      expect(session.chapters, isEmpty);
      expect(session.storyboard, isNull);
      await session.ensureStoryboard();
      expect(metadata.storyboardCalls, ['one', 'two']);
    },
  );

  test(
    'closing cancels storyboard preloading and ignores late results',
    () async {
      final metadata = _FakeMetadataRepository();
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _FakeRepository(autoResolve: true),
        metadataRepository: metadata,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      await session.close();
      expect(metadata.storyboardTokens['one']?.isCancelled, isTrue);
      metadata.storyboardPending['one']?.complete(_storyboard);
      await _flush();
      expect(session.storyboard, isNull);
      expect(session.storyboardLoading, isFalse);
      await session.ensureStoryboard();
      expect(metadata.storyboardCalls, ['one']);
    },
  );

  for (final changeScope in [false, true]) {
    test(
      'timeline rejects preloaded responses after account changes; scope=$changeScope',
      () async {
        var scope = 'guest';
        var epoch = 0;
        final metadata = _FakeMetadataRepository();
        final session = PlaybackSession(
          engine: _FakeEngine(),
          repository: _FakeRepository(autoResolve: true),
          metadataRepository: metadata,
          progress: _FakeProgress(),
          accountScope: () => scope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        await session.open(_detail('one'), _part('one'));
        if (changeScope) {
          scope = 'account-two';
        } else {
          epoch++;
        }
        metadata.metadataPending['one']?.complete(_timelineMetadata);
        metadata.storyboardPending['one']?.complete(_storyboard);
        await _flush();
        expect(session.chapters, isEmpty);
        expect(session.storyboard, isNull);
      },
    );
  }

  for (final target in const [
    PgcPlaybackTarget('7'),
    LivePlaybackTarget('8'),
  ]) {
    test(
      'content target ${target.key} receives the configured decoder',
      () async {
        final engine = _FakeEngine();
        final content = _FakeContentRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(),
          contentRepository: content,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(
            preferredVideoCodec: VideoCodecPreference.av1,
            videoDecoding: VideoDecodingPreference.software,
          ),
        );
        await session.open(null, null, target: target);
        expect(content.codecs, [VideoCodecPreference.av1]);
        expect(
          engine.openOptions.single.maxBufferAhead,
          const Duration(seconds: 16),
        );
        expect(
          engine.openOptions.single.videoDecoding,
          VideoDecodingMode.software,
        );
      },
    );
  }

  test(
    'codec and decoder settings stay consistent within a source generation',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(
          preferredVideoCodec: VideoCodecPreference.hevc,
          videoDecoding: VideoDecodingPreference.software,
        ),
      );
      final opening = session.open(_detail('codec'), _part('codec'));
      await _flush();
      expect(repository.codecs, [VideoCodecPreference.hevc]);
      session.configureSettings(
        AppSettings(preferredVideoCodec: VideoCodecPreference.av1),
      );
      repository.completeResolve('codec');
      await opening;
      expect(engine.openOptions.last.videoDecoding, VideoDecodingMode.software);
      final generation = session.sourceGeneration;
      await session.pause();
      await session.seek(const Duration(seconds: 25));
      await session.setRate(1.5);
      await session.setVolume(35);
      final retry = session.retry();
      await _flush();
      repository.completeResolve('codec');
      await retry;
      expect(session.sourceGeneration, greaterThan(generation));
      expect(repository.codecs.last, VideoCodecPreference.av1);
      expect(
        engine.openOptions.last.videoDecoding,
        VideoDecodingMode.automatic,
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 25));
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.currentSnapshot.rate, 1.5);
      expect(engine.currentSnapshot.volume, 35);
    },
  );

  test(
    'PGC target cid renders without a UGC detail and preserves filters',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        contentRepository: _FakeContentRepository(),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      session.configureSettings(
        AppSettings(
          autoPlay: false,
          danmakuBlockedWords: ['blocked'],
          danmakuTopEnabled: false,
          danmakuMaxPerSecond: 1,
        ),
      );
      await session.open(
        null,
        null,
        target: const PgcPlaybackTarget('7', cid: '101'),
      );
      expect(repository.pendingComments.keys, ['101:1']);
      repository.pendingComments['101:1']!.complete([
        for (final (id, text, mode, second) in const [
          ('blocked', 'blocked text', 1, 1),
          ('top', 'top', 5, 1),
          ('scroll', 'scroll', 1, 1),
          ('density', 'density', 1, 1),
          ('bottom', 'bottom', 4, 2),
        ])
          TimedComment(
            id: id,
            position: Duration(seconds: second),
            text: text,
            mode: mode,
            color: 0xffffff,
            fontSize: 24,
          ),
      ]);
      await _flush();
      session.danmaku.setViewport(width: 800, height: 450);
      await session.seek(const Duration(seconds: 2));
      expect(session.danmaku.frame().map((item) => item.event.id).toSet(), {
        'scroll',
        'bottom',
      });
      await session.close();
    },
  );

  test(
    'fast playback keeps visible comments across media window refreshes',
    () async {
      var now = Duration.zero;
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => now,
      );
      addTearDown(session.close);
      await session.open(_detail('one'), _part('one'));
      repository.pendingComments['one:1']!.complete([
        _comment('ongoing', 10),
        _comment('future', 31),
      ]);
      await _flush();
      session.danmaku.setViewport(width: 800, height: 450);
      await session.pause();
      await session.setRate(3);
      await session.togglePlaying();
      session.danmaku.frame();
      for (var halfSecond = 1; halfSecond <= 20; halfSecond++) {
        now = Duration(milliseconds: halfSecond * 500);
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: Duration(milliseconds: halfSecond * 1500),
          ),
        );
        await _flush();
        final frame = session.danmaku.frame();
        expect(
          frame.map((p) => p.event.id),
          halfSecond < 7 ? <String>[] : ['ongoing'],
        );
      }
      expect(session.danmaku.pendingCount, 1);
      await session.pause();
      await session.seek(const Duration(seconds: 30));
      expect(session.danmaku.frame().single.event.id, 'ongoing');
      expect(repository.pendingComments.keys, ['one:1']);
    },
  );

  test(
    'dense VOD keeps admitting new comments between 15s boundaries',
    () async {
      var now = Duration.zero;
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => now,
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(danmakuMaxPerSecond: 0, danmakuMaxOnScreen: 0),
      );
      await session.open(_detail('one'), _part('one'));
      // 80 per media second. The old 500-item queue stopped at 19.68s
      // after its 15s refresh, despite having the whole segment in memory.
      repository.pendingComments['one:1']!.complete([
        for (var i = 0; i < 80 * 40; i++)
          TimedComment(
            id: '$i',
            text: 'message',
            position: Duration(microseconds: 12500 * i),
            mode: 1,
            color: 0xffffff,
            fontSize: 24,
          ),
      ]);
      await _flush();
      final dm = session.danmaku..setViewport(width: 800, height: 450);
      for (var tick = 0; tick < 350; tick++) {
        now = Duration(milliseconds: tick * 100);
        engine.emit(engine.currentSnapshot.copyWith(position: now));
        final frame = dm.frame();
        expect(frame, isNotEmpty, reason: 'empty at $now');
        expect(
          now - frame.last.event.at,
          lessThan(const Duration(seconds: 2)),
          reason: 'no recent arrivals at $now',
        );
        expect(frame.map((p) => p.event.id).toSet(), hasLength(frame.length));
      }
      expect(engine.seekTargets, isEmpty);
      expect(repository.pendingComments.keys, ['one:1']);
      // Only an animation lifetime and the short look-ahead remain.
      expect(dm.retainedEventCount, lessThanOrEqualTo(13 * 80));
    },
  );

  test(
    'empty slices, fractional rate and offset preserve whole-second limits',
    () async {
      var now = Duration.zero;
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => now,
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(
          danmakuMaxPerSecond: 1,
          danmakuOffset: const Duration(milliseconds: 500),
        ),
      );
      await session.open(_detail('one'), _part('one'));
      await session.setRate(1.25);
      repository.pendingComments['one:1']!.complete([
        for (final ms in [10000, 10999, 11000, 60000])
          TimedComment(
            id: '$ms',
            position: Duration(milliseconds: ms),
            text: '$ms',
            mode: 1,
            color: 0xffffff,
            fontSize: 24,
          ),
      ]);
      await _flush();
      final dm = session.danmaku..setViewport(width: 800, height: 450);
      expect(dm.pendingCount, 0);
      for (var i = 1; i <= 23; i++) {
        now = Duration(milliseconds: i * 400);
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: Duration(milliseconds: i * 500),
          ),
        );
        expect(dm.frame().map((p) => p.event.id), [
          if (i >= 21) '10000',
          if (i >= 23) '11000',
        ]);
      }
      // A large unsolicited clock movement and a confirmed backwards seek
      // both need a fresh slice, even though the segment itself is cached.
      engine.emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(milliseconds: 60500),
        ),
      );
      expect(dm.frame().single.event.id, '60000');
      await session.seek(const Duration(milliseconds: 10500));
      expect(dm.frame().single.event.id, '10000');
      expect(repository.pendingComments.keys, ['one:1']);
    },
  );

  test(
    'dense timeline still authoritatively retains active comments',
    () async {
      var now = Duration.zero;
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        danmakuNow: () => now,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(danmakuMaxPerSecond: 0));
      await session.open(_detail('one'), _part('one'));
      repository.pendingComments['one:1']!.complete([
        _comment('ongoing', 0),
        for (var i = 0; i < 10000; i++) _comment('dense-$i', 1),
      ]);
      await _flush();
      session.danmaku.setViewport(width: 800, height: 450);
      await session.setRate(3);
      expect(session.danmaku.pendingCount, 10001);
      expect(session.danmaku.frame().single.event.id, 'ongoing');
      for (var step = 1; step <= 10; step++) {
        now = Duration(milliseconds: step * 500);
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: Duration(milliseconds: step * 1500),
          ),
        );
        session.danmaku.frame();
      }
      expect(
        session.danmaku.frame().map((item) => item.event.id),
        contains('ongoing'),
      );
      expect(session.danmaku.pendingCount, 0);
      session.configureSettings(
        AppSettings(danmakuMaxPerSecond: 0, danmakuBlockedWords: ['ongoing']),
      );
      expect(
        session.danmaku.frame().map((item) => item.event.id),
        isNot(contains('ongoing')),
      );
    },
  );

  test('PGC seek and episode switches cancel old comment windows', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      contentRepository: _FakeContentRepository(
        duration: const Duration(minutes: 20),
      ),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    await session.open(
      null,
      null,
      target: const PgcPlaybackTarget('7', cid: '101'),
    );
    final oldSegment = repository.pendingComments['101:1']!;
    final oldSegmentToken = repository.commentCancellations['101:1']!;
    await session.seek(const Duration(minutes: 12));
    expect(oldSegmentToken.isCancelled, isTrue);
    expect(repository.pendingComments.keys, containsAll(['101:3', '101:4']));
    oldSegment.complete([_comment('old-seek', 720)]);
    await _flush();
    expect(session.danmaku.pendingCount, 0);
    final oldEpisode = repository.pendingComments['101:3']!;
    final oldEpisodeToken = repository.commentCancellations['101:3']!;
    await session.open(
      null,
      null,
      target: const PgcPlaybackTarget('8', cid: '102'),
    );
    expect(oldEpisodeToken.isCancelled, isTrue);
    oldEpisode.complete([_comment('old-episode', 0)]);
    repository.pendingComments['102:1']!.complete([_comment('new-episode', 0)]);
    await _flush();
    session.danmaku.setViewport(width: 800, height: 450);
    expect(session.danmaku.frame().map((item) => item.event.id), [
      'new-episode',
    ]);
    expect(session.danmakuCid, '102');
    await session.close();
  });

  test(
    'video, PGC and live share one engine and preserve their own intent',
    () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository();
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: content,
        progress: progress,
        accountScope: () => 'guest',
      );
      final videoOwner = Object(), liveOwner = Object(), pgcOwner = Object();
      for (final owner in [videoOwner, liveOwner, pgcOwner]) {
        session.attach(owner);
      }
      await session.activate(videoOwner, _detail('video'), _part('video'));
      await session.seek(const Duration(seconds: 19));
      await session.pause();
      await session.activate(
        pgcOwner,
        _detail('pgc'),
        _part('pgc'),
        target: const PgcPlaybackTarget('7'),
      );
      expect(content.targets.last, const PgcPlaybackTarget('7'));
      await session.seek(const Duration(seconds: 12));
      await session.pause();
      expect(progress.writes.last.episodeId, '7');
      await session.activate(
        pgcOwner,
        _detail('pgc-next'),
        _part('pgc-next'),
        target: const PgcPlaybackTarget('8'),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.openOptions.last.startPosition, Duration.zero);
      await session.seek(const Duration(seconds: 12));
      await session.changeQuality(64);
      expect(content.targets.last, const PgcPlaybackTarget('8'));
      expect(
        engine.openOptions.last.startPosition,
        const Duration(seconds: 12),
      );
      await session.activate(
        liveOwner,
        null,
        null,
        target: const LivePlaybackTarget('42'),
        title: '直播测试',
      );
      expect(engine.sources.last, isA<ManifestSource>());
      expect((engine.sources.last as ManifestSource).isLive, isTrue);
      expect(content.qualities.last, 10000);
      expect(session.title, '直播测试');
      final seeks = engine.seekTargets.length, writes = progress.writes.length;
      await session.seek(const Duration(seconds: 9));
      await session.setRate(2);
      await session.beginTemporaryRate(3);
      expect(engine.seekTargets.length, seeks);
      expect(engine.currentSnapshot.rate, 1);
      expect(progress.writes.length, writes);
      await session.pause();
      await session.changeQuality(400);
      expect(content.qualities.last, 400);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.openOptions.last.startPosition, Duration.zero);
      await session.activate(videoOwner, _detail('video'), _part('video'));
      expect(
        engine.openOptions.last.startPosition,
        const Duration(seconds: 19),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.activate(
        liveOwner,
        null,
        null,
        target: const LivePlaybackTarget('42'),
      );
      expect(content.qualities.last, 400);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.maxSimultaneousPlayers, 1);
      final beforeRestart = engine.sources.length;
      final seeksBeforeRestart = engine.seekTargets.length;
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      await session.togglePlaying();
      expect(engine.sources.length, beforeRestart + 1);
      expect(engine.seekTargets.length, seeksBeforeRestart);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.close();
    },
  );

  test(
    'late PGC resolution cannot replace live and stop cancels content requests',
    () async {
      final engine = _FakeEngine();
      final content = _FakeContentRepository();
      final gate = Completer<PlaybackMedia>();
      content.pending = gate;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: content,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = session.open(
        null,
        null,
        target: const PgcPlaybackTarget('1'),
      );
      await _flush();
      final oldRequest = content.cancellations.first;
      await session.open(null, null, target: const LivePlaybackTarget('2'));
      gate.complete(_media('old', 80, const Duration(minutes: 2)));
      await first;
      expect(oldRequest.isCancelled, isTrue);
      expect(session.contentTarget, const LivePlaybackTarget('2'));
      expect(engine.sources.length, 1);
      await session.stop();
      expect(content.cancellations.last.isCancelled, isTrue);
      expect(session.contentTarget, isNull);
      await session.close();
    },
  );

  test(
    'temporary speed never becomes a checkpoint or refresh source rate',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = Object();
      final second = Object();
      session.attach(first);
      session.attach(second);
      await session.activate(first, _detail('one'), _part('one'));
      await session.setRate(1.5);
      await session.beginTemporaryRate(3);
      final oldGeneration = session.snapshots.value.generation;
      await session.retry();
      expect(session.snapshots.value.rate, 1.5);
      await session.endTemporaryRate(expectedGeneration: oldGeneration);
      expect(session.snapshots.value.rate, 1.5);
      await session.beginTemporaryRate(3);
      await session.activate(second, _detail('two'), _part('two'));
      expect(session.snapshots.value.rate, 1.5);
      await session.activate(first, _detail('one'), _part('one'));
      expect(session.snapshots.value.rate, 1.5);
      await session.beginTemporaryRate(3);
      await session.deactivate(first);
      expect(session.snapshots.value.rate, 1.5);
      await session.activate(first, _detail('one'), _part('one'));
      expect(session.snapshots.value.rate, 1.5);
      await session.close();
    },
  );

  test(
    'danmaku settings filter words, modes and density and can restore events',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      session.configureSettings(
        AppSettings(
          autoPlay: false,
          danmakuBlockedWords: ['blocked'],
          danmakuTopEnabled: false,
          danmakuMaxPerSecond: 1,
        ),
      );
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, _detail('one'), _part('one'));
      TimedComment comment(String id, String text, int mode, int second) =>
          TimedComment(
            id: id,
            position: Duration(seconds: second),
            text: text,
            mode: mode,
            color: 0xffffff,
            fontSize: 24,
          );
      repository.pendingComments['one:1']!.complete([
        comment('bad', 'blocked message', 1, 1),
        comment('top', 'top', 5, 1),
        comment('one', 'one', 1, 1),
        comment('two', 'two', 1, 1),
        comment('bottom', 'bottom', 4, 2),
      ]);
      await _flush();
      expect(session.danmaku.pendingCount, 2);
      session.configureSettings(AppSettings(autoPlay: false));
      expect(session.danmaku.pendingCount, 5);
      await session.close();
    },
  );

  test('color and weight filtering, unlimited density and offset apply without reopening media', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    final settings = AppSettings(
      autoPlay: false,
      danmakuBlockColored: true,
      danmakuMinimumWeight: 5,
      danmakuOffset: const Duration(seconds: 2),
      danmakuMaxPerSecond: 0,
    );
    session.configureSettings(settings);
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    repository.pendingComments['one:1']!.complete([
      const TimedComment(
        id: 'color',
        position: Duration(seconds: 1),
        text: 'red',
        mode: 1,
        color: 0xff0000,
        fontSize: 24,
        weight: 10,
      ),
      const TimedComment(
        id: 'low',
        position: Duration(seconds: 1),
        text: 'low',
        mode: 1,
        color: 0xffffff,
        fontSize: 24,
        weight: 4,
      ),
      for (var i = 0; i < 25; i++)
        TimedComment(
          id: '$i',
          position: const Duration(seconds: 1),
          text: '$i',
          mode: 1,
          color: 0xffffff,
          fontSize: 24,
          weight: 5,
        ),
    ]);
    await _flush();
    session.danmaku.setViewport(width: 800, height: 450);
    expect(session.danmaku.pendingCount, 25);
    await session.seek(const Duration(seconds: 2));
    expect(session.danmaku.frame(), isEmpty);
    await session.seek(const Duration(seconds: 3));
    expect(
      session.danmaku.frame().map((p) => p.event.id),
      isNot(contains('color')),
    );
    expect(
      session.danmaku.frame().map((p) => p.event.id),
      isNot(contains('low')),
    );
    session.configureSettings(
      settings.copyWith(
        danmakuBlockColored: false,
        danmakuMinimumWeight: 0,
        danmakuOffset: Duration.zero,
      ),
    );
    expect(session.danmaku.pendingCount, 27);
    expect(engine.openedUris, hasLength(1));
  });

  test(
    'default sponsor mode queries all categories and waits for manual skip',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        sponsorRepository: sponsor,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings());
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, _detail('one'), _part('one'));
      expect(sponsor.requestedCategories['one'], [
        'sponsor',
        'intro',
        'outro',
        'selfpromo',
        'interaction',
        'preview',
      ]);
      sponsor.pending['one']!.complete([_sponsorSegment]);
      await _flush();
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await _flush();
      expect(session.currentSponsor, _sponsorSegment);
      expect(engine.seekTargets, isEmpty);
      await session.skipSponsor(_sponsorSegment);
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
    },
  );

  test('changing sponsor server replaces the in-flight query for the current video', () async {
    final engine = _FakeEngine();
    final sponsor = _FakeSponsor();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      sponsorRepository: sponsor,
    );
    addTearDown(session.close);
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    expect(sponsor.serverUrls['one'], isNull);
    final defaultRequest = sponsor.pending['one']!;
    final defaultCancellation = sponsor.cancellations['one']!;

    const customUrl = 'https://example.com/sponsor';
    session.configureSettings(AppSettings(sponsorBlockServerUrl: customUrl));
    expect(defaultCancellation.isCancelled, isTrue);
    expect(sponsor.serverUrls['one'], Uri.parse(customUrl));
    defaultRequest.complete([_sponsorSegment]);
    await _flush();
    expect(session.sponsorSegments, isEmpty);
    expect(session.sponsorLoading, isTrue);

    sponsor.pending['one']!.complete([_sponsorSegment]);
    await _flush();
    expect(session.sponsorSegments, [_sponsorSegment]);
    expect(session.sponsorLoading, isFalse);

    session.configureSettings(const AppSettings.defaults());
    expect(sponsor.serverUrls['one'], isNull);
    expect(session.sponsorSegments, isEmpty);
    sponsor.pending['one']!.complete(const []);
    await _flush();
    expect(engine.openedUris, hasLength(1));
  });

  test(
    'PGC loads community segments using the selected real bvid and cid',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository(),
        sponsorRepository: sponsor,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings());
      await session.open(
        _detail('one'),
        _part('one'),
        target: const PgcPlaybackTarget('7', cid: 'one'),
      );
      expect(sponsor.requestedVideos['one'], _detail('one').summary.id);
      sponsor.pending['one']!.complete([_sponsorSegment]);
      await _flush();
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await _flush();
      expect(session.currentSponsor, _sponsorSegment);
      expect(engine.seekTargets, isEmpty);
      await session.skipSponsor(_sponsorSegment);
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
    },
  );

  test(
    'skip shortcut follows the official PGC intro and outro boundaries',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository()
          ..resolvedMedia = _media(
            'pgc',
            80,
            const Duration(minutes: 2),
            pgcSkipSegments: const [_officialIntro, _officialOutro],
          ),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final shortcuts = PlaybackShortcutController(
        session: session,
        settings: () => const ShortcutSettings.defaults(),
        active: () => true,
        fullscreen: () => false,
        toggleFullscreen: () {},
        toggleDanmaku: () {},
        volumeFeedback: (_) {},
      );
      addTearDown(shortcuts.dispose);
      await session.open(null, null, target: const PgcPlaybackTarget('7'));
      for (final second in [9, 10, 20, 89, 90, 110]) {
        engine.emit(
          engine.currentSnapshot.copyWith(position: Duration(seconds: second)),
        );
        await shortcuts.execute(
          ShortcutAction.skipSegment,
          InputStroke(
            identity: 'J',
            device: InputDevice.keyboard,
            phase: InputPhase.down,
            sequence: second,
            chord: const ShortcutChord('J'),
          ),
        );
      }
      expect(engine.seekTargets, [_officialIntro.end, _officialOutro.end]);
    },
  );

  for (final officialAuto in [false, true]) {
    test(
      'PGC automatic mode prefers official OP and ED ($officialAuto)',
      () async {
        final engine = _FakeEngine();
        final sponsor = _FakeSponsor();
        final content = _FakeContentRepository()
          ..resolvedMedia = _media(
            'pgc',
            80,
            const Duration(minutes: 2),
            pgcSkipSegments: const [_officialIntro, _officialOutro],
          );
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          contentRepository: content,
          sponsorRepository: sponsor,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(
            autoSkipPgcIntroOutro: officialAuto,
            sponsorBlockMode: SponsorBlockMode.automatic,
          ),
        );
        await session.open(
          _detail('one'),
          _part('one'),
          target: const PgcPlaybackTarget('7', cid: 'one'),
        );
        sponsor.pending['one']!.complete(const [
          SponsorSegment(
            id: 'community-op',
            category: 'intro',
            start: Duration(seconds: 5),
            end: Duration(seconds: 40),
            videoDuration: Duration.zero,
          ),
          SponsorSegment(
            id: 'community-ed',
            category: 'outro',
            start: Duration(seconds: 85),
            end: Duration(seconds: 120),
            videoDuration: Duration.zero,
          ),
          SponsorSegment(
            id: 'ad',
            category: 'sponsor',
            start: Duration(seconds: 60),
            end: Duration(seconds: 65),
            videoDuration: Duration.zero,
          ),
        ]);
        await _flush();
        expect(session.sponsorSegments.map((s) => s.id), [
          'official-op',
          'official-ed',
          'ad',
        ]);
        for (final pos in [6, 11, 60, 86, 95]) {
          engine.emit(
            engine.currentSnapshot.copyWith(position: Duration(seconds: pos)),
          );
          await _flush();
        }
        expect(engine.seekTargets, const [
          Duration(seconds: 20),
          Duration(seconds: 65),
          Duration(seconds: 110),
        ]);
        await session.seek(const Duration(seconds: 12));
        await _flush();
        expect(engine.seekTargets.last, const Duration(seconds: 12));
        expect(engine.seekTargets, hasLength(4));
      },
    );
  }

  test(
    'PGC official intro leaves community outro as a category fallback',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository()
          ..resolvedMedia = _media(
            'pgc',
            80,
            const Duration(minutes: 2),
            pgcSkipSegments: const [_officialIntro],
          ),
        sponsorRepository: sponsor,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
      );
      await session.open(
        _detail('one'),
        _part('one'),
        target: const PgcPlaybackTarget('7'),
      );
      const outro = SponsorSegment(
        id: 'community-ed',
        category: 'outro',
        start: Duration(seconds: 100),
        end: Duration(seconds: 120),
        videoDuration: Duration.zero,
      );
      sponsor.pending['one']!.complete([outro]);
      await _flush();
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 101)),
      );
      await _flush();
      expect(session.sponsorSegments, [_officialIntro, outro]);
      expect(engine.seekTargets, [const Duration(seconds: 120)]);
    },
  );

  for (final mode in SponsorBlockMode.values) {
    test('official auto skip works without community data ($mode)', () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository()
          ..resolvedMedia = _media(
            'pgc',
            80,
            const Duration(minutes: 2),
            pgcSkipSegments: const [_officialIntro],
          ),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(
          autoSkipPgcIntroOutro: true,
          sponsorBlockMode: mode,
          sponsorBlockCategories: [],
        ),
      );
      await session.open(null, null, target: const PgcPlaybackTarget('7'));
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
    });
  }

  for (final guard in [
    'paused',
    'buffering',
    'seeking',
    'disable',
    'account',
    'epoch',
    'source',
  ]) {
    test(
      'official automatic skip rechecks $guard before deferred seek',
      () async {
        var scope = 'guest';
        var epoch = 0;
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          contentRepository: _FakeContentRepository()
            ..resolvedMedia = _media(
              'pgc',
              80,
              const Duration(minutes: 2),
              pgcSkipSegments: const [_officialIntro],
            ),
          progress: _FakeProgress(),
          accountScope: () => scope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        final settings = AppSettings(
          autoSkipPgcIntroOutro: true,
          sponsorBlockMode: SponsorBlockMode.disabled,
        );
        session.configureSettings(settings);
        await session.open(null, null, target: const PgcPlaybackTarget('7'));
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 11),
          ),
        );
        switch (guard) {
          case 'paused':
            await session.pause();
          case 'buffering':
            engine.emit(engine.currentSnapshot.copyWith(isBuffering: true));
          case 'seeking':
            engine.emit(engine.currentSnapshot.copyWith(isSeeking: true));
          case 'disable':
            session.configureSettings(
              settings.copyWith(autoSkipPgcIntroOutro: false),
            );
          case 'account':
            scope = 'other';
          case 'epoch':
            epoch++;
          case 'source':
            await session.open(
              null,
              null,
              target: const PgcPlaybackTarget('8'),
            );
        }
        await _flush();
        expect(engine.seekTargets, isEmpty);
      },
    );
  }

  test(
    'official skip setting applies immediately and keeps manual rewind',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository()
          ..resolvedMedia = _media(
            'pgc',
            80,
            const Duration(minutes: 2),
            pgcSkipSegments: const [_officialIntro],
          ),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final settings = AppSettings(sponsorBlockMode: SponsorBlockMode.disabled);
      session.configureSettings(settings);
      await session.open(null, null, target: const PgcPlaybackTarget('7'));
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await _flush();
      expect(session.currentSponsor, isNull);
      session.configureSettings(settings.copyWith(autoSkipPgcIntroOutro: true));
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
      session.configureSettings(settings);
      await session.seek(const Duration(seconds: 11));
      session.configureSettings(settings.copyWith(autoSkipPgcIntroOutro: true));
      await _flush();
      expect(engine.seekTargets, [
        const Duration(seconds: 20),
        const Duration(seconds: 11),
      ]);
    },
  );

  test(
    'PGC community late response skips current segment and ignores old episode',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        contentRepository: _FakeContentRepository(),
        sponsorRepository: sponsor,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
      );
      await session.open(
        _detail('one'),
        _part('one'),
        target: const PgcPlaybackTarget('7'),
      );
      await session.open(
        _detail('two'),
        _part('two'),
        target: const PgcPlaybackTarget('8'),
      );
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      sponsor.pending['one']!.complete([_sponsorSegment]);
      await _flush();
      expect(engine.seekTargets, isEmpty);
      sponsor.pending['two']!.complete([_sponsorSegment]);
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
    },
  );

  test('official opening skips at zero while community lookup fails', () async {
    final engine = _FakeEngine();
    final sponsor = _FakeSponsor();
    const intro = SponsorSegment(
      id: 'official-zero',
      category: 'intro',
      start: Duration.zero,
      end: Duration(seconds: 16),
      videoDuration: Duration(minutes: 2),
      isOfficial: true,
    );
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      contentRepository: _FakeContentRepository()
        ..resolvedMedia = _media(
          'pgc',
          80,
          const Duration(minutes: 2),
          pgcSkipSegments: const [intro],
        ),
      sponsorRepository: sponsor,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    addTearDown(session.close);
    session.configureSettings(
      AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
    );
    await session.open(
      _detail('one'),
      _part('one'),
      target: const PgcPlaybackTarget('7'),
    );
    await _flush();
    expect(engine.seekTargets, [const Duration(seconds: 16)]);
    sponsor.pending['one']!.completeError(StateError('offline'));
    await _flush();
    expect(session.sponsorSegments, [intro]);
    expect(session.sponsorState, SponsorLoadState.failed);
    expect(session.error, isNull);
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
  });

  for (final invalidOfficial in [false, true]) {
    test(
      'PGC respects excluded categories and validates official bounds: $invalidOfficial',
      () async {
        final engine = _FakeEngine();
        final sponsor = _FakeSponsor();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          contentRepository: _FakeContentRepository()
            ..resolvedMedia = _media(
              'pgc',
              80,
              const Duration(minutes: 2),
              pgcSkipSegments: [
                if (invalidOfficial)
                  const SponsorSegment(
                    id: 'invalid',
                    category: 'intro',
                    start: Duration(seconds: 10),
                    end: Duration(seconds: 130),
                    videoDuration: Duration.zero,
                    isOfficial: true,
                  )
                else
                  _officialIntro,
              ],
            ),
          sponsorRepository: sponsor,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(
            sponsorBlockMode: SponsorBlockMode.automatic,
            sponsorBlockCategories: invalidOfficial ? ['intro'] : ['sponsor'],
          ),
        );
        await session.open(
          _detail('one'),
          _part('one'),
          target: const PgcPlaybackTarget('7'),
        );
        const intro = SponsorSegment(
          id: 'community-op',
          category: 'intro',
          start: Duration(seconds: 10),
          end: Duration(seconds: 30),
          videoDuration: Duration.zero,
        );
        sponsor.pending['one']!.complete([intro]);
        await _flush();
        engine.emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(seconds: 11),
          ),
        );
        await _flush();
        expect(
          engine.seekTargets,
          invalidOfficial ? [const Duration(seconds: 30)] : isEmpty,
        );
      },
    );
  }

  test('pause before deferred automatic skip prevents seek', () async {
    final engine = _FakeEngine();
    final sponsor = _FakeSponsor();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      sponsorRepository: sponsor,
    );
    session.configureSettings(
      AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    sponsor.pending['one']!.complete([_sponsorSegment]);
    await _flush();
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
    );
    await session.pause();
    await _flush();
    expect(engine.seekTargets, isEmpty);
    await session.close();
  });

  test(
    'automatic sponsor skip follows the playing owner on an ordinary tab',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        sponsorRepository: sponsor,
      );
      session.configureSettings(
        AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
      );
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, _detail('one'), _part('one'));
      sponsor.pending['one']!.complete([_sponsorSegment]);
      await _flush();
      await session.deactivate(owner);
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
      );
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.close();
    },
  );

  group('automatic subtitles', () {
    final generated = SubtitleTrack(
      '中文',
      Uri.https('example.test', '/ai'),
      type: 1,
    );
    final translated = SubtitleTrack(
      'English',
      Uri.https('example.test', '/en'),
      languageCode: 'ai-en',
      aiType: 1,
    );
    final manual = SubtitleTrack(
      '中文',
      Uri.https('example.test', '/cc'),
      languageCode: 'zh-CN',
      type: 0,
      aiType: 0,
      aiStatus: 2,
    );
    final mixed = [
      generated,
      translated,
      manual,
      SubtitleTrack('CC', Uri.https('example.test', '/other')),
    ];
    final onlyAi = [generated, translated];
    late _FakeRepository repository;

    Future<PlaybackSession> open(
      SubtitlePreference preference,
      List<SubtitleTrack> tracks, {
      double volume = 100,
      Future<double> Function()? readVolume,
    }) async {
      repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        readSystemVolume: readVolume,
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(subtitlePreference: preference, defaultVolume: volume),
      );
      await session.open(_detail('one'), _part('one'));
      repository.pendingSubtitles['one']!.complete(tracks);
      await _flush();
      return session;
    }

    for (final preference in SubtitlePreference.values) {
      test(
        '$preference preserves order and prefers non-AI even when AI comes first',
        () async {
          final session = await open(
            preference,
            mixed,
            readVolume: () => fail('unnecessary volume read'),
          );
          expect(
            session.selectedSubtitle,
            preference == SubtitlePreference.off ? -1 : 2,
          );
          expect(session.subtitleTracks, mixed);
          await session.selectSubtitle(1);
          await session.changeQuality(64);
          repository.pendingSubtitles['one']!.complete(mixed);
          await _flush();
          expect(session.selectedSubtitle, 1);
        },
      );
    }

    test('policy changes apply without reopening and only allow AI fallback when specified', () async {
      final session = await open(SubtitlePreference.off, onlyAi);
      expect(session.selectedSubtitle, -1);
      for (final (preference, expected) in [
        (SubtitlePreference.preferNonAi, 0),
        (SubtitlePreference.skipAi, -1),
        (SubtitlePreference.allowAiWhenMuted, -1),
        (SubtitlePreference.preferNonAi, 0),
        (SubtitlePreference.off, -1),
      ]) {
        session.configureSettings(AppSettings(subtitlePreference: preference));
        await _flush();
        expect(session.selectedSubtitle, expected);
      }
      expect(repository.qualities, hasLength(1));
    });

    test(
      'muted player allows AI but does not pin it across an audible reopen',
      () async {
        final session = await open(
          SubtitlePreference.allowAiWhenMuted,
          onlyAi,
          volume: 0,
        );
        expect(session.selectedSubtitle, 0);
        await session.setVolume(50);
        await session.changeQuality(64);
        repository.pendingSubtitles['one']!.complete(onlyAi);
        await _flush();
        expect(session.selectedSubtitle, -1);
        await session.toggleMute(tabOnly: true);
        await session.changeQuality(80);
        repository.pendingSubtitles['one']!.complete(onlyAi);
        await _flush();
        expect(session.selectedSubtitle, 0);
      },
    );

    for (final volume in [0.0, .1, null]) {
      test(
        'only a confirmed silent system allows AI (volume: $volume)',
        () async {
          final session = await open(
            SubtitlePreference.allowAiWhenMuted,
            onlyAi,
            readVolume: () async =>
                volume ?? (throw TimeoutException('volume')),
          );
          expect(session.selectedSubtitle, volume == 0 ? 0 : -1);
        },
      );
    }

    test('late mute checks cannot replace a manual selection or affect another source', () async {
      final first = Completer<double>();
      final second = Completer<double>();
      final pending = [first, second];
      final session = await open(
        SubtitlePreference.allowAiWhenMuted,
        onlyAi,
        readVolume: () => pending.removeAt(0).future,
      );
      await session.selectSubtitle(1);
      first.complete(0);
      await _flush();
      expect(session.selectedSubtitle, 1);
      await session.open(_detail('two'), _part('two'));
      repository.pendingSubtitles['two']!.complete(onlyAi);
      await _flush();
      expect(pending, isEmpty);
      await session.open(_detail('three'), _part('three'));
      repository.pendingSubtitles['three']!.complete(mixed);
      await _flush();
      second.complete(0);
      await _flush();
      expect(session.selectedSubtitle, 2);
    });

    test('returning to muted mode ignores the previous volume read', () async {
      final first = Completer<double>();
      final latest = Completer<double>();
      final pending = [first, latest];
      final session = await open(
        SubtitlePreference.allowAiWhenMuted,
        onlyAi,
        readVolume: () => pending.removeAt(0).future,
      );
      session.configureSettings(
        AppSettings(subtitlePreference: SubtitlePreference.skipAi),
      );
      session.configureSettings(
        AppSettings(subtitlePreference: SubtitlePreference.allowAiWhenMuted),
      );
      latest.complete(.5);
      await _flush();
      first.complete(0);
      await _flush();
      expect(session.selectedSubtitle, -1);
    });

    test('voice-linked AI tracks obey skip AI', () async {
      final session = PlaybackSession(
        engine: _FakeEngine(),
        repository: _VoiceRepository(),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(subtitlePreference: SubtitlePreference.skipAi),
      );
      await session.open(_detail('one'), _part('one'));
      await session.changeVoice(_VoiceRepository.english);
      await _flush();
      expect(session.selectedSubtitle, -1);
    });
  });

  test('explicit subtitle off survives quality change with default subtitles enabled', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    session.configureSettings(
      AppSettings(subtitlePreference: SubtitlePreference.preferNonAi),
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    final tracks = [SubtitleTrack('中文', Uri.https('example.com', '/subtitle'))];
    repository.pendingSubtitles['one']!.complete(tracks);
    await _flush();
    expect(session.selectedSubtitle, 0);
    await session.selectSubtitle(-1);
    await session.changeQuality(64);
    repository.pendingSubtitles['one']!.complete(tracks);
    await _flush();
    expect(session.selectedSubtitle, -1);
    await session.close();
  });

  test('new owner uses configured playback defaults and disabled sponsor never requests', () async {
    final engine = _FakeEngine();
    final sponsor = _FakeSponsor();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      sponsorRepository: sponsor,
    );
    session.configureSettings(
      AppSettings(
        autoPlay: false,
        resumePlayback: false,
        preferredQuality: 64,
        defaultPlaybackRate: 1.5,
        defaultVolume: 35,
        sponsorBlockMode: SponsorBlockMode.disabled,
      ),
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    expect(engine.openOptions.single.play, false);
    expect(engine.openOptions.single.rate, 1.5);
    expect(engine.openOptions.single.volume, 35);
    expect(
      engine.openOptions.single.maxBufferAhead,
      const Duration(seconds: 16),
    );
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    expect(sponsor.pending, isEmpty);
    await session.close();
  });

  test(
    'automatic sponsor skip is once per source and manual seek back stays',
    () async {
      final engine = _FakeEngine();
      final sponsor = _FakeSponsor();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
        sponsorRepository: sponsor,
      );
      session.configureSettings(
        AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
      );
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, _detail('one'), _part('one'));
      sponsor.pending['one']!.complete([_sponsorSegment]);
      await _flush();
      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 10)),
      );
      await _flush();
      expect(engine.seekTargets, [const Duration(seconds: 20)]);
      await session.seek(const Duration(seconds: 12));
      await _flush();
      expect(engine.seekTargets, [
        const Duration(seconds: 20),
        const Duration(seconds: 12),
      ]);
      await session.close();
    },
  );

  test('stale sponsor source response cannot seek new part; duration mismatch excluded', () async {
    final engine = _FakeEngine();
    final sponsor = _FakeSponsor();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      sponsorRepository: sponsor,
    );
    session.configureSettings(
      AppSettings(sponsorBlockMode: SponsorBlockMode.automatic),
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    await session.activate(owner, _detail('two'), _part('two'));
    sponsor.pending['one']!.complete([_sponsorSegment]);
    sponsor.pending['two']!.complete([
      const SponsorSegment(
        id: 'bad',
        category: 'sponsor',
        start: Duration(seconds: 10),
        end: Duration(seconds: 20),
        videoDuration: Duration(seconds: 125),
      ),
    ]);
    await _flush();
    engine.emit(
      engine.currentSnapshot.copyWith(position: const Duration(seconds: 11)),
    );
    await _flush();
    expect(session.sponsorSegments, isEmpty);
    expect(engine.seekTargets, isEmpty);
    await session.close();
  });

  test('workspace owners preserve sub-five-second progress and playback preferences', () async {
    final engine = _FakeEngine(openDuration: const Duration(seconds: 3));
    final repository = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    final first = Object();
    final second = Object();
    session.attach(first);
    session.attach(second);
    await session.activate(first, _detail('one'), _part('one'));
    await session.seek(const Duration(milliseconds: 1234));
    await session.setRate(1.5);
    await session.setVolume(42);
    await session.changeQuality(64);
    await session.pause();
    await session.deactivate(first);
    await session.activate(second, _detail('two'), _part('two'));
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    await session.activate(first, _detail('one'), _part('one'));
    expect(
      engine.openOptions.last.startPosition,
      const Duration(milliseconds: 1234),
    );
    expect(engine.currentSnapshot.rate, 1.5);
    expect(engine.currentSnapshot.volume, 42);
    expect(repository.qualities.last, 64);
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    expect(engine.maxSimultaneousPlayers, 1);
    session.detach(second);
    await _flush();
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    session.detach(first);
    await _flush();
    expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
    await session.close();
  });

  test(
    'failed owner restoration retains the last confirmed progress and intent',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = Object();
      final second = Object();
      session.attach(first);
      session.attach(second);
      await session.activate(first, _detail('one'), _part('one'));
      await session.seek(const Duration(milliseconds: 1700));
      await session.setRate(1.5);
      await session.setVolume(42);
      await session.pause();
      await session.activate(second, _detail('two'), _part('two'));
      repository.failNextResolve = true;
      await session.activate(first, _detail('one'), _part('one'));
      expect(session.error, isNotNull);
      expect(session.media, isNull);
      expect(engine.currentSnapshot.position, Duration.zero);
      await session.activate(second, _detail('two'), _part('two'));
      await session.activate(first, _detail('one'), _part('one'));
      expect(
        engine.currentSnapshot.position,
        const Duration(milliseconds: 1700),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.currentSnapshot.rate, 1.5);
      expect(engine.currentSnapshot.volume, 42);
      await session.close();
    },
  );

  test(
    'retry after failed restoration retains pending position and quality',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = Object();
      final second = Object();
      session.attach(first);
      session.attach(second);
      await session.activate(first, _detail('one'), _part('one'));
      await session.seek(const Duration(milliseconds: 1700));
      await session.setRate(1.5);
      await session.setVolume(42);
      await session.changeQuality(64);
      await session.pause();
      await session.activate(second, _detail('two'), _part('two'));
      repository.failNextResolve = true;
      await session.activate(first, _detail('one'), _part('one'));
      expect(session.error, isNotNull);
      await session.retry();
      expect(
        engine.currentSnapshot.position,
        const Duration(milliseconds: 1700),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.currentSnapshot.rate, 1.5);
      expect(engine.currentSnapshot.volume, 42);
      expect(repository.qualities.last, 64);
      // After a source was accepted, retry uses the new confirmed location.
      await session.seek(const Duration(milliseconds: 2400));
      await session.retry();
      expect(
        engine.currentSnapshot.position,
        const Duration(milliseconds: 2400),
      );
      await session.close();
    },
  );

  for (final mode in [
    WorkspaceNavigationMode.singlePage,
    WorkspaceNavigationMode.dualTabs,
  ]) {
    test(
      'restores the first source after many detached owners in $mode',
      () async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        )..configureSettings(AppSettings.defaults(navigationMode: mode));
        addTearDown(session.close);
        final original = Object();
        session.attach(original);
        await session.activate(original, _detail('00'), _part('00'));
        await session.seek(const Duration(milliseconds: 1700));
        await session.setRate(1.5);
        await session.pause();
        var previous = original;
        for (var index = 1; index <= 80; index++) {
          final next = Object();
          session.attach(next);
          await session.activate(next, _detail('$index'), _part('$index'));
          session.detach(previous);
          previous = next;
        }
        final restored = Object();
        session.attach(restored);
        await session.activate(restored, _detail('00'), _part('00'));
        expect(
          engine.currentSnapshot.position,
          const Duration(milliseconds: 1700),
        );
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(engine.currentSnapshot.rate, 1.5);
      },
    );
  }

  test('closing suspended owner retains unclosed owner checkpoints', () async {
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    final first = Object();
    final second = Object();
    session.attach(first);
    session.attach(second);
    await session.activate(first, _detail('one'), _part('one'));
    await session.seek(const Duration(milliseconds: 1700));
    await session.pause();
    await session.activate(second, _detail('two'), _part('two'));
    await session.deactivate(second);
    session.detach(second);
    await _flush();
    expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
    await session.activate(first, _detail('one'), _part('one'));
    expect(engine.currentSnapshot.position, const Duration(milliseconds: 1700));
    expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    await session.close();
  });

  for (final paused in [false, true]) {
    test(
      'ordinary tab keeps the same source and intent while paused=$paused',
      () async {
        final engine = _FakeEngine();
        final session = PlaybackSession(
          engine: engine,
          repository: _FakeRepository(autoResolve: true),
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        final owner = Object();
        session.attach(owner);
        await session.activate(owner, _detail('one'), _part('one'));
        await session.seek(const Duration(milliseconds: 321));
        if (paused) await session.pause();
        final generation = engine.currentSnapshot.generation;
        final playCount = engine.playCount;
        final pauseCount = engine.pauseCount;
        final stopCount = engine.stopCount;
        await session.deactivate(owner);
        expect(session.ownsPlayback(owner), isTrue);
        expect(
          engine.currentSnapshot.phase,
          paused ? PlaybackPhase.paused : PlaybackPhase.playing,
        );
        // Confirm that return uses the live engine location, not the checkpoint
        // captured when the video tab first became hidden.
        final retainedPosition = Duration(milliseconds: paused ? 321 : 1987);
        engine.emit(
          engine.currentSnapshot.copyWith(position: retainedPosition),
        );
        await session.activate(owner, _detail('one'), _part('one'));
        expect(
          engine.currentSnapshot.phase,
          paused ? PlaybackPhase.paused : PlaybackPhase.playing,
        );
        expect(engine.currentSnapshot.position, retainedPosition);
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.openedUris, hasLength(1));
        expect(engine.seekTargets, [const Duration(milliseconds: 321)]);
        expect(engine.playCount, playCount);
        expect(engine.pauseCount, pauseCount);
        expect(engine.stopCount, stopCount);
        expect(engine.maxSimultaneousPlayers, 1);
        await session.close();
      },
    );
  }

  for (final paused in [false, true]) {
    test(
      'hidden resolution completes with the intended paused=$paused state',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository();
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => 'guest',
        );
        session.configureSettings(AppSettings(autoPlay: !paused));
        final owner = Object();
        session.attach(owner);
        final pending = session.activate(owner, _detail('one'), _part('one'));
        await _flush();
        await session.deactivate(owner);
        repository.completeResolve('one');
        await pending;
        expect(
          engine.currentSnapshot.phase,
          paused ? PlaybackPhase.paused : PlaybackPhase.playing,
        );
        expect(session.ownsPlayback(owner), isTrue);
        expect(engine.openedUris, hasLength(1));
        await session.close();
      },
    );
  }

  test('fast hidden owner switching isolates late responses', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    final first = Object();
    final second = Object();
    session.attach(first);
    session.attach(second);
    final pending = session.activate(first, _detail('one'), _part('one'));
    await _flush();
    final oldFirst = repository.pendingResolves['one'];
    await session.deactivate(first);
    final next = session.activate(second, _detail('two'), _part('two'));
    await _flush();
    final latest = session.activate(first, _detail('one'), _part('one'));
    await _flush();
    repository.completeResolve('one');
    await latest;
    repository.completeResolve('two');
    oldFirst?.complete(_media('one', 80, const Duration(minutes: 2)));
    await Future.wait([pending, next]);
    expect(session.part?.cid, 'one');
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    expect(engine.openedUris, hasLength(1));
    expect(engine.maxSimultaneousPlayers, 1);
    expect(session.ownsPlayback(first), isTrue);
    expect(session.ownsPlayback(second), isFalse);
    await session.close();
  });

  test(
    'switching from an ordinary tab captures its latest background position',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = Object();
      final second = Object();
      session.attach(first);
      session.attach(second);
      await session.activate(first, _detail('one'), _part('one'));
      await session.seek(const Duration(milliseconds: 1234));
      await session.deactivate(first);
      engine.emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(milliseconds: 4567),
        ),
      );
      await session.activate(second, _detail('two'), _part('two'));
      await session.pause();
      await session.seek(const Duration(milliseconds: 2345));
      await session.activate(first, _detail('one'), _part('one'));
      expect(
        engine.openOptions.last.startPosition,
        const Duration(milliseconds: 4567),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      await session.activate(second, _detail('two'), _part('two'));
      expect(
        engine.openOptions.last.startPosition,
        const Duration(milliseconds: 2345),
      );
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(engine.maxSimultaneousPlayers, 1);
      await session.close();
    },
  );

  test(
    'overlapping temporary rate restorations cannot save or change a new owner',
    () async {
      final engine = _FakeEngine();
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: progress,
        accountScope: () => 'guest',
      );
      final first = Object();
      final second = Object();
      session.attach(first);
      session.attach(second);
      await session.activate(first, _detail('one'), _part('one'));
      await session.setRate(1.5);
      await session.beginTemporaryRate(3);
      final sourceGeneration = engine.currentSnapshot.generation;
      final releaseGate = Completer<void>();
      engine.nextRate = releaseGate;
      final release = session.endTemporaryRate(
        expectedGeneration: sourceGeneration,
      );
      final restoreGate = Completer<void>();
      engine.nextRate = restoreGate;
      final hiding = session.deactivate(first);
      await _flush();
      await session.activate(second, _detail('two'), _part('two'));
      progress.writes.clear();
      releaseGate.complete();
      restoreGate.complete();
      await Future.wait([release, hiding]);
      expect(progress.writes, isEmpty);
      expect(session.ownsPlayback(second), isTrue);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(engine.currentSnapshot.rate, 1.5);
      await session.activate(first, _detail('one'), _part('one'));
      expect(engine.currentSnapshot.rate, 1.5);
      expect(engine.maxSimultaneousPlayers, 1);
      await session.close();
    },
  );

  test(
    'closing another tab leaves background playback; closing its owner stops',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final owner = Object();
      final other = Object();
      session.attach(owner);
      session.attach(other);
      await session.activate(owner, _detail('one'), _part('one'));
      await session.deactivate(owner);
      final generation = engine.currentSnapshot.generation;
      session.detach(other);
      await _flush();
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(engine.currentSnapshot.generation, generation);
      expect(session.ownsPlayback(owner), isTrue);
      session.detach(owner);
      await _flush();
      expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
      expect(session.ownsPlayback(owner), isFalse);
      await session.close();
    },
  );

  for (final accountChanged in [false, true]) {
    test(
      'hidden pending source cannot play after ${accountChanged ? 'account stop' : 'owner close'}',
      () async {
        final engine = _FakeEngine();
        final repository = _FakeRepository();
        var scope = 'first-account';
        final session = PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _FakeProgress(),
          accountScope: () => scope,
        );
        final owner = Object();
        session.attach(owner);
        final pending = session.activate(owner, _detail('one'), _part('one'));
        await _flush();
        await session.deactivate(owner);
        if (accountChanged) {
          scope = 'second-account';
          await session.stop();
        } else {
          session.detach(owner);
          await _flush();
        }
        repository.completeResolve('one');
        await pending;
        expect(engine.openedUris, isEmpty);
        expect(engine.playCount, 0);
        expect(engine.currentSnapshot.phase, PlaybackPhase.idle);
        expect(session.ownsPlayback(owner), isFalse);
        await session.close();
      },
    );
  }

  test('account stop discards workspace checkpoints', () async {
    final engine = _FakeEngine();
    var scope = 'first-account';
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => scope,
    );
    final owner = Object();
    session.attach(owner);
    await session.activate(owner, _detail('one'), _part('one'));
    await session.seek(const Duration(milliseconds: 4567));
    await session.deactivate(owner);
    await session.stop();
    scope = 'second-account';
    await session.activate(owner, _detail('one'), _part('one'));
    expect(engine.openOptions.last.startPosition, Duration.zero);
    await session.close();
  });

  test(
    'rapid open accepts only the latest resolution and late failure is ignored',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final first = session.open(_detail('one'), _part('one'));
      await _flush();
      final oldGeneration = engine.currentSnapshot.generation;
      final second = session.open(_detail('two'), _part('two'));
      await _flush();
      repository.completeResolve('two');
      await second;
      repository.completeResolve('one');
      await first;
      engine.emitFailure(oldGeneration);
      expect(session.part?.cid, 'two');
      expect(session.error, isNull);
      expect(engine.openedUris, hasLength(1));
      expect(engine.openedUris.single.path, contains('two'));
      await session.close();
    },
  );

  test(
    'old progress write keeps its scope and failure cannot mark the new source',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final progress = _FakeProgress();
      var scope = 'old-account';
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: progress,
        accountScope: () => scope,
      );
      await session.open(_detail('one'), _part('one'));
      progress.writes.clear();
      final lateWrite = Completer<void>();
      progress.nextWrite = lateWrite;
      final oldSave = session.seek(const Duration(seconds: 9));
      await _flush();
      scope = 'new-account';
      await session.open(_detail('two'), _part('two'));
      expect(progress.writes.first.scope, 'old-account');
      expect(progress.writes.first.cid, 'one');
      lateWrite.completeError(StateError('disk full'));
      await oldSave;
      expect(session.part?.cid, 'two');
      expect(session.auxiliaryMessage, isNull);
      await session.close();
    },
  );

  test(
    'quality change preserves paused intent, position, rate, and volume',
    () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      await session.open(_detail('one'), _part('one'));
      await session.pause();
      await session.setRate(1.5);
      await session.setVolume(42);
      await session.seek(const Duration(seconds: 23));
      await session.changeQuality(64);
      expect(repository.qualities.last, 64);
      expect(
        engine.openOptions.last.startPosition,
        const Duration(seconds: 23),
      );
      expect(engine.openOptions.last.rate, 1.5);
      expect(engine.openOptions.last.volume, 42);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.close();
    },
  );

  test('late comments and subtitle results from old source cannot enter new source', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true);
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    await session.open(_detail('one'), _part('one'));
    await _flush();
    final oldComment = repository.pendingComments['one:1'];
    final oldSubtitle = repository.pendingSubtitles['one'];
    await session.open(_detail('two'), _part('two'));
    oldComment?.complete([
      const TimedComment(
        id: 'old',
        position: Duration.zero,
        text: 'old',
        mode: 1,
        color: 0xffffff,
        fontSize: 24,
      ),
    ]);
    oldSubtitle?.complete([
      SubtitleTrack('old', Uri.parse('https://example.test/old')),
    ]);
    await _flush();
    expect(session.subtitleTracks, isEmpty);
    expect(
      session.danmaku.frame().map((e) => e.event.id),
      isNot(contains('old')),
    );
    await session.close();
  });

  test('old stop waiting for progress cannot clear a later reopen', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository(autoResolve: true);
    final progress = _FakeProgress();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: progress,
      accountScope: () => 'guest',
    );
    await session.open(_detail('one'), _part('one'));
    final writeGate = Completer<void>();
    progress.nextWrite = writeGate;
    final oldStop = session.stop();
    await _flush();
    await session.open(_detail('two'), _part('two'));
    writeGate.complete();
    await oldStop;
    expect(session.part?.cid, 'two');
    expect(session.media, isNotNull);
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    await session.close();
  });

  for (final paused in [false, true]) {
    test('same source can reopen during stop while paused=$paused', () async {
      final engine = _FakeEngine();
      final repository = _FakeRepository(autoResolve: true);
      final progress = _FakeProgress();
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: progress,
        accountScope: () => 'guest',
      );
      await session.open(_detail('one'), _part('one'));
      if (paused) await session.pause();
      final writesBeforeStop = progress.writes.length;
      final writeGate = Completer<void>();
      progress.nextWrite = writeGate;
      final oldStop = session.stop();
      await _flush();
      expect(progress.writes, hasLength(writesBeforeStop + 1));
      expect(progress.writes.last.cid, 'one');
      await session.open(_detail('one'), _part('one'));
      final stopsAfterReopen = engine.stopCount;
      // Complete the older progress write only after the new source is ready.
      writeGate.complete();
      await oldStop;
      expect(engine.openedUris, hasLength(2));
      expect(session.media, isNotNull);
      expect(
        engine.currentSnapshot.phase,
        paused ? PlaybackPhase.paused : PlaybackPhase.playing,
      );
      expect(engine.stopCount, stopsAfterReopen);
      expect(engine.maxSimultaneousPlayers, 1);
      await session.stop();
      expect(session.media, isNull);
      expect(engine.stopCount, stopsAfterReopen + 1);
      await session.close();
      expect(engine.disposed, isTrue);
      expect(engine.subscriptionsActiveAtDispose, isFalse);
    });
  }

  test('stop invalidates a same-source resolution before it yields', () async {
    final engine = _FakeEngine();
    final repository = _FakeRepository();
    final session = PlaybackSession(
      engine: engine,
      repository: repository,
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    final firstOpen = session.open(_detail('one'), _part('one'));
    await _flush();
    final firstResolution = repository.pendingResolves['one'];
    final oldStop = session.stop();
    final reopened = session.open(_detail('one'), _part('one'));
    await _flush();
    expect(repository.qualities, hasLength(2));
    repository.completeResolve('one');
    await reopened;
    firstResolution?.complete(_media('one', 80, const Duration(minutes: 2)));
    await Future.wait([firstOpen, oldStop]);
    expect(session.media, isNotNull);
    expect(engine.openedUris, hasLength(1));
    expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
    expect(engine.maxSimultaneousPlayers, 1);
    await session.close();
  });

  test(
    'repeated stop and temporary owner transfer leave a single engine',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      final oldOwner = Object();
      final newOwner = Object();
      session.attach(oldOwner);
      await session.open(_detail('one'), _part('one'));
      final before = engine.stopCount;
      session.detach(oldOwner);
      session.attach(newOwner);
      await _flush();
      expect(engine.stopCount, before);
      await Future.wait([session.stop(), session.stop()]);
      expect(engine.stopCount, before + 1);
      expect(session.media, isNull);
      await session.open(_detail('two'), _part('two'));
      expect(engine.maxSimultaneousPlayers, 1);
      await session.close();
    },
  );

  test(
    'short video does not prefetch a segment beyond resolved duration',
    () async {
      final engine = _FakeEngine(openDuration: Duration.zero);
      final repository = _FakeRepository(
        autoResolve: true,
        mediaDuration: const Duration(seconds: 267),
      );
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      await session.open(_detail('short'), _part('short'));
      expect(repository.pendingComments.keys, contains('short:1'));
      expect(repository.pendingComments.keys, isNot(contains('short:2')));
      expect(session.auxiliaryMessage, isNull);
      await session.close();
    },
  );

  test(
    'prefetch failure stays quiet and current segment failure is reported',
    () async {
      final engine = _FakeEngine(openDuration: Duration.zero);
      final repository = _FakeRepository(
        autoResolve: true,
        mediaDuration: const Duration(minutes: 8),
      );
      final session = PlaybackSession(
        engine: engine,
        repository: repository,
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      await session.open(_detail('long'), _part('long'));
      final prefetch = repository.pendingComments['long:2'];
      expect(prefetch, isNotNull);
      prefetch?.completeError(StateError('prefetch unavailable'));
      await _flush();
      expect(session.auxiliaryMessage, isNull);

      engine.emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 361)),
      );
      final current = repository.pendingComments['long:2'];
      expect(current, isNot(same(prefetch)));
      current?.completeError(StateError('current unavailable'));
      await _flush();
      expect(session.auxiliaryMessage, contains('弹幕暂时不可用'));
      await session.close();
    },
  );

  for (final desiredPlaying in [false, true]) {
    for (final systemPlay in [false, true]) {
      test(
        'replay after completion starts at zero with desiredPlaying=$desiredPlaying and systemPlay=$systemPlay',
        () async {
          final engine = _FakeEngine();
          final session = PlaybackSession(
            engine: engine,
            repository: _FakeRepository(autoResolve: true),
            progress: _FakeProgress(),
            accountScope: () => 'guest',
          );
          addTearDown(session.close);
          await session.open(_detail('ended'), _part('ended'));
          await session.setRate(1.5);
          await session.setVolume(35);
          final generation = engine.currentSnapshot.generation;
          final plays = engine.playCount;
          engine.emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.ended,
              position: const Duration(minutes: 2),
              desiredPlaying: desiredPlaying,
            ),
          );
          await (systemPlay ? session.play() : session.togglePlaying());
          expect(engine.seekTargets.last, Duration.zero);
          expect(engine.currentSnapshot.position, Duration.zero);
          expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
          expect(engine.playCount, plays + 1);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.currentSnapshot.rate, 1.5);
          expect(engine.currentSnapshot.volume, 35);
          expect(engine.openOptions, hasLength(1));
          engine.emit(
            engine.currentSnapshot.copyWith(
              position: const Duration(seconds: 10),
            ),
          );
          await session.togglePlaying();
          expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
          await session.togglePlaying();
          expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
          expect(engine.currentSnapshot.position, const Duration(seconds: 10));
          expect(engine.seekTargets, [Duration.zero]);
        },
      );
    }
  }

  for (final action in ['pause', 'permission']) {
    test('replay respects $action while seeking from EOF', () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      await session.open(_detail('ended'), _part('ended'));
      engine.emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.ended,
          position: const Duration(minutes: 2),
        ),
      );
      final plays = engine.playCount;
      final seeking = Completer<void>();
      engine.nextSeek = seeking;
      final replay = session.togglePlaying();
      await _flush();
      if (action == 'pause') {
        await session.pause();
      } else {
        await session.setPlaybackAllowed(false);
      }
      seeking.complete();
      await replay;
      expect(engine.playCount, plays);
      expect(engine.currentSnapshot.position, Duration.zero);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      if (action == 'pause') {
        await session.play();
      } else {
        await session.setPlaybackAllowed(true);
      }
      expect(engine.playCount, plays + 1);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(engine.seekTargets, [Duration.zero]);
    });
  }

  test('close releases resources even when stop throws', () async {
    final engine = _FakeEngine();
    final session = PlaybackSession(
      engine: engine,
      repository: _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
    );
    await session.open(_detail('one'), _part('one'));
    engine.failStop = true;
    await expectLater(session.close(), throwsA(isA<StateError>()));
    expect(engine.disposed, isTrue);
    expect(engine.subscriptionsActiveAtDispose, isFalse);
  });

  test(
    'watch-later completion runs remaining parts then next video once',
    () async {
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'user:7',
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(autoPlay: false));
      final first = VideoDetail(
        summary: _detail('one').summary,
        description: '',
        parts: [_part('one'), _part('one-p2')],
      );
      final second = _detail('two');
      final queue = WatchLaterQueue(
        id: 'test',
        scope: 'user:7',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: first.summary),
          WatchLaterQueueItem(video: second.summary),
        ],
      );
      final playback = WatchLaterQueuePlayback();
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, first, first.parts.first);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.togglePlaying();
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      final nextPart = playback.completed(queue, session, first.summary.id);
      expect(nextPart?.part?.cid, 'one-p2');
      expect(nextPart?.video, isNull);
      expect(playback.completed(queue, session, first.summary.id), isNull);
      await session.deactivate(owner);
      await session.activate(owner, first, first.parts.last);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      playback.reset();
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      final nextVideo = playback.completed(queue, session, first.summary.id);
      expect(nextVideo?.video, second.summary.id);
      expect(playback.completed(queue, session, first.summary.id), isNull);
      await session.activate(owner, second, second.parts.first);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      playback.reset();
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      expect(playback.completed(queue, session, second.summary.id), isNull);
      expect(session.engine, same(engine));
      expect(engine.maxSimultaneousPlayers, 1);
    },
  );

  for (final autoPlay in [true, false]) {
    test('watch-later selection uses autoplay=$autoPlay', () async {
      var scope = 'user:7';
      var epoch = 4;
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => scope,
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(autoPlay: autoPlay));
      final first = _detail('one');
      final second = _detail('two');
      final queue = WatchLaterQueue(
        id: 'test',
        scope: scope,
        sessionEpoch: epoch,
        items: [
          WatchLaterQueueItem(video: first.summary),
          WatchLaterQueueItem(video: second.summary),
        ],
      );
      final playback = WatchLaterQueuePlayback();
      final owner = Object();
      session.attach(owner);
      await session.activate(owner, first, first.parts.first);
      await session.togglePlaying();
      expect(
        engine.currentSnapshot.phase,
        autoPlay ? PlaybackPhase.paused : PlaybackPhase.playing,
      );
      expect(playback.select(queue, session, second.summary.id), isTrue);
      await session.activate(owner, second, second.parts.first);
      expect(session.detail?.summary.id, second.summary.id);
      expect(
        engine.currentSnapshot.phase,
        autoPlay ? PlaybackPhase.playing : PlaybackPhase.paused,
      );
      expect(
        playback.adjacent(queue, session, second.summary.id, -1),
        first.summary.id,
      );
      epoch++;
      expect(playback.select(queue, session, first.summary.id), isFalse);
      expect(playback.adjacent(queue, session, second.summary.id, -1), isNull);
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      expect(playback.completed(queue, session, second.summary.id), isNull);
      scope = 'user:8';
      expect(playback.select(queue, session, first.summary.id), isFalse);
    });
  }

  test(
    'watch-later pending play intent cannot cross a session epoch',
    () async {
      var epoch = 4;
      final engine = _FakeEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakeRepository(autoResolve: true),
        progress: _FakeProgress(),
        accountScope: () => 'user:7',
        sessionEpoch: () => epoch,
      );
      addTearDown(session.close);
      session.configureSettings(AppSettings(autoPlay: false));
      final owner = Object();
      session.attach(owner);
      final first = _detail('one');
      final second = _detail('two');
      await session.activate(owner, first, first.parts.first);
      await session.togglePlaying();
      engine.emit(engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended));
      expect(
        session.prepareNextVideo(
          first.summary.id,
          first.parts.first.cid,
          nextId: second.summary.id,
          completed: true,
        ),
        isTrue,
      );
      epoch++;
      await session.activate(owner, second, second.parts.first);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      await session.togglePlaying();
      expect(
        session.prepareNextVideo(
          second.summary.id,
          second.parts.first.cid,
          nextId: first.summary.id,
        ),
        isTrue,
      );
      await session.stop();
      await session.activate(owner, first, first.parts.first);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
    },
  );
}

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

PlaybackManager _manager({
  PlaybackRepository? repository,
  PlaybackRateMemory? rateMemory,
  PlaybackVolumeMemory? volumeMemory,
}) {
  final rates = rateMemory ?? PlaybackRateMemory();
  final volumes = volumeMemory ?? PlaybackVolumeMemory();
  return PlaybackManager(
    createSession: (sleepTimer) => PlaybackSession(
      sleepTimer: sleepTimer,
      engine: _FakeEngine(),
      repository: repository ?? _FakeRepository(autoResolve: true),
      progress: _FakeProgress(),
      accountScope: () => 'guest',
      rateMemory: rates,
      volumeMemory: volumes,
    ),
  );
}

final _highEnergyTrend = HighEnergyTrend(
  step: const Duration(seconds: 1),
  span: const Duration(minutes: 2),
  points: const [
    HighEnergyPoint(0, 0),
    HighEnergyPoint(.5, 1),
    HighEnergyPoint(1, .3),
  ],
);

const _timelineMetadata = PlaybackMetadata(
  subtitles: [],
  chapters: [
    VideoChapter(
      start: Duration.zero,
      end: Duration(seconds: 20),
      title: 'Chapter one',
    ),
  ],
);
final _storyboard = VideoStoryboard(
  columns: 1,
  rows: 1,
  tileWidth: 160,
  tileHeight: 90,
  images: [Uri.parse('https://i0.hdslb.com/story.jpg')],
  times: [Duration.zero],
);

final class _FakeMetadataRepository
    implements PlaybackMetadataRepository, HighEnergyRepository {
  final highEnergyPending = <String, Completer<HighEnergyTrend?>>{};
  final highEnergyTokens = <String, RequestCancellation>{};
  final highEnergyCalls = <String>[];
  @override
  Future<HighEnergyTrend?> highEnergy(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  }) {
    highEnergyCalls.add(part.cid);
    highEnergyTokens[part.cid] = cancellation;
    final gate = Completer<HighEnergyTrend?>();
    highEnergyPending[part.cid] = gate;
    return gate.future;
  }

  final metadataPending = <String, Completer<PlaybackMetadata>>{};
  final metadataCalls = <String>[];
  final metadataTokens = <String, RequestCancellation>{};
  final storyboardPending = <String, Completer<VideoStoryboard?>>{};
  final storyboardTokens = <String, RequestCancellation>{};
  final storyboardCalls = <String>[];
  @override
  Future<PlaybackMetadata> metadata(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  }) {
    final gate = Completer<PlaybackMetadata>();
    metadataCalls.add(part.cid);
    metadataTokens[part.cid] = cancellation;
    metadataPending[part.cid] = gate;
    return gate.future;
  }

  @override
  Future<VideoStoryboard?> storyboard(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) {
    storyboardCalls.add(cid);
    final gate = Completer<VideoStoryboard?>();
    storyboardPending[cid] = gate;
    storyboardTokens[cid] = cancellation;
    return gate.future;
  }
}

VideoDetail _detail(String id) => VideoDetail(
  summary: VideoSummary(
    id: VideoId('BV12345678$id'),
    title: id,
    coverUrl: '',
    author: '',
    duration: const Duration(minutes: 2),
  ),
  description: '',
  parts: [_part(id)],
);

VideoPart _part(String id) => VideoPart(
  cid: id,
  page: 1,
  title: id,
  duration: const Duration(minutes: 2),
);

PlaybackMedia _media(
  String id,
  int quality,
  Duration duration, {
  AudioLoudness? loudness,
  Duration? cloudPosition,
  List<SponsorSegment> pgcSkipSegments = const [],
}) => PlaybackMedia(
  cloudPosition: cloudPosition,
  pgcSkipSegments: pgcSkipSegments,
  loudness: loudness,
  video: PlaybackTrack(
    urls: [Uri.parse('https://cdn.example/$id-video.m4s')],
    codec: 'avc1',
    bandwidth: 1000,
  ),
  audio: PlaybackTrack(
    urls: [Uri.parse('https://cdn.example/$id-audio.m4s')],
    codec: 'mp4a',
    bandwidth: 128,
  ),
  quality: quality,
  qualities: const [64, 80],
  duration: duration,
  headers: const {'Referer': 'https://www.bilibili.com'},
);

PlaybackMedia _audioMedia({bool lossless = true}) {
  final aac = PlaybackTrack(
    urls: [Uri.https('example.test', '/aac.m4a')],
    codec: 'mp4a.40.2',
    bandwidth: 192000,
  );
  final flac = PlaybackTrack(
    urls: [Uri.https('example.test', '/flac.m4a')],
    codec: 'fLaC',
    bandwidth: 900000,
  );
  return PlaybackMedia(
    video: _media('one', 80, const Duration(minutes: 2)).video,
    audio: aac,
    audioTracks: [
      PlaybackAudioTrack(quality: AudioQualityPreference.aac192, track: aac),
      if (lossless)
        PlaybackAudioTrack(
          quality: AudioQualityPreference.lossless,
          track: flac,
        ),
    ],
    quality: 80,
    qualities: const [64, 80],
    duration: const Duration(minutes: 2),
    headers: const {},
  );
}

PlaybackMedia _colorMedia(int quality) {
  final base = _media('color', quality, const Duration(minutes: 2));
  return PlaybackMedia(
    video: PlaybackTrack(
      urls: base.video.urls,
      codec: quality == 126 ? 'dvh1.05.06' : 'hev1',
      bandwidth: 1000,
    ),
    audio: base.audio,
    quality: quality,
    qualities: const [80, 125, 126],
    duration: base.duration,
    headers: base.headers,
  );
}

PlaybackMedia _signedMedia(String host, {bool expiredAudio = false}) {
  PlaybackTrack track(String name, {bool expired = false}) => PlaybackTrack(
    urls: [
      for (final node in [host, if (expiredAudio) 'backup'])
        Uri.https('$node.example.test', '/$name.m4s', {
          'deadline': expired ? '1600000000' : '4102444800',
        }),
    ],
    codec: name == 'video' ? 'hvc1' : 'mp4a',
    bandwidth: 1000,
  );
  final low = track('low');
  final high = track('high', expired: expiredAudio);
  return PlaybackMedia(
    video: track('video'),
    audio: host == 'old' ? high : low,
    audioTracks: [
      PlaybackAudioTrack(quality: AudioQualityPreference.aac64, track: low),
      PlaybackAudioTrack(quality: AudioQualityPreference.aac192, track: high),
    ],
    quality: 64,
    qualities: const [64],
    duration: const Duration(hours: 9),
    headers: const {},
  );
}

PlaybackMedia _backupMedia() => PlaybackMedia(
  video: PlaybackTrack(
    urls: [
      Uri.parse('https://primary.mcdn.bilivideo.cn/v.m4s?k=primary'),
      Uri.parse('https://node.edge.mountaintoys.cn/v.m4s?k=edge'),
      Uri.parse('https://upos-sz-mirrorcos.bilivideo.com/v%2F1.m4s?k=regular'),
    ],
    codec: 'avc1',
    bandwidth: 1000,
  ),
  audio: PlaybackTrack(
    urls: [
      Uri.parse('https://audio.mcdn.bilivideo.cn/a.m4s?k=primary'),
      Uri.parse('https://audio.edge.mountaintoys.cn/a.m4s?k=edge'),
      Uri.parse('https://upos-sz-mirrorhw.bilivideo.com/a.m4s?k=regular'),
    ],
    codec: 'mp4a',
    bandwidth: 100,
  ),
  quality: 80,
  qualities: const [80],
  duration: const Duration(minutes: 2),
  headers: const {},
);

final class _FakeRepository implements PlaybackRepository {
  _FakeRepository({
    this.autoResolve = false,
    this.mediaDuration = const Duration(minutes: 2),
  });
  bool autoResolve;
  PlaybackMedia? resolvedMedia;
  PlaybackMedia Function(int quality)? mediaForQuality;
  AudioLoudness? loudness;
  bool failNextResolve = false;
  final Duration mediaDuration;
  final pendingResolves = <String, Completer<PlaybackMedia>>{};
  final resolveCancellations = <String, RequestCancellation>{};
  final pendingComments = <String, Completer<List<TimedComment>>>{};
  final commentCancellations = <String, RequestCancellation>{};
  final pendingSubtitles = <String, Completer<List<SubtitleTrack>>>{};
  final qualities = <int>[];
  final codecs = <VideoCodecPreference>[];

  void completeResolve(String cid) => pendingResolves[cid]?.complete(
    _media(cid, qualities.last, mediaDuration, loudness: loudness),
  );

  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) {
    qualities.add(quality);
    resolveCancellations[cid] = cancellation;
    codecs.add(preferredCodec);
    if (failNextResolve) {
      failNextResolve = false;
      return Future.error(StateError('resolution failed'));
    }
    if (autoResolve) {
      return Future.value(
        mediaForQuality?.call(quality) ??
            resolvedMedia ??
            _media(cid, quality, mediaDuration, loudness: loudness),
      );
    }
    final gate = Completer<PlaybackMedia>();
    pendingResolves[cid] = gate;
    return gate.future;
  }

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) {
    final gate = Completer<List<TimedComment>>();
    pendingComments['$cid:$segment'] = gate;
    commentCancellations['$cid:$segment'] = cancellation;
    return gate.future;
  }

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) {
    final gate = Completer<List<SubtitleTrack>>();
    pendingSubtitles[cid] = gate;
    return gate.future;
  }

  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) => Future.value(const []);
}

final class _VoiceRepository extends Fake
    implements PlaybackRepository, VoicePlaybackRepository {
  static const english = PlaybackVoice(
    languageCode: 'en',
    label: 'English',
    productionType: 2,
    subtitleLanguage: 'ai-en',
  );
  static const japanese = PlaybackVoice(
    languageCode: 'ja',
    label: '日本語',
    productionType: 2,
    subtitleLanguage: 'ai-ja',
  );
  bool delayVoices = false, delayCues = false;
  final pending = <String, Completer<PlaybackMedia>>{};
  final voiceCancellations = <String, RequestCancellation>{};
  final requestedQualities = <String, int>{};
  final cues = <Completer<List<SubtitleCue>>>[];
  PlaybackMedia _resolved(int quality, PlaybackVoice voice) => PlaybackMedia(
    video: PlaybackTrack(
      urls: [Uri.https('example.test', '/video/${voice.languageCode}')],
      codec: 'avc1',
      bandwidth: 1000,
    ),
    audio: PlaybackTrack(
      urls: [Uri.https('example.test', '/audio/${voice.languageCode}')],
      codec: 'mp4a',
      bandwidth: 128,
    ),
    quality: quality,
    qualities: const [64, 80],
    duration: const Duration(minutes: 2),
    headers: const {},
    voices: const [english, japanese],
    voice: voice,
  );
  void completeVoice(String language) => pending[language]!.complete(
    _resolved(
      requestedQualities[language]!,
      language == 'en' ? english : japanese,
    ),
  );
  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => _resolved(quality, const PlaybackVoice.original());
  @override
  Future<PlaybackMedia> resolveVoice(
    VideoId video,
    String cid, {
    required PlaybackVoice voice,
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
  }) {
    voiceCancellations[voice.languageCode] = cancellation;
    requestedQualities[voice.languageCode] = quality;
    if (!delayVoices) return Future.value(_resolved(quality, voice));
    final gate = Completer<PlaybackMedia>();
    pending[voice.languageCode] = gate;
    return gate.future;
  }

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => [
    SubtitleTrack(
      '中文',
      Uri.https('example.test', '/zh'),
      languageCode: 'ai-zh',
    ),
    SubtitleTrack(
      'English',
      Uri.https('example.test', '/en'),
      languageCode: 'ai-en',
    ),
    SubtitleTrack(
      '日本語',
      Uri.https('example.test', '/ja'),
      languageCode: 'ai-ja',
    ),
  ];
  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) {
    if (!delayCues) return Future.value([]);
    final gate = Completer<List<SubtitleCue>>();
    cues.add(gate);
    return gate.future;
  }
}

final class _ProgressWrite {
  const _ProgressWrite(this.scope, this.cid, this.episodeId, this.position);
  final Duration position;
  final String scope;
  final String cid;
  final String? episodeId;
}

final class _FakeHistory implements PlaybackHistoryRepository {
  Duration? readValue;
  AppFailure? readFailure;
  Completer<Duration?>? nextRead;
  final reads =
      <({PlaybackHistoryTarget target, RequestCancellation cancellation})>[];
  final reports = <PlaybackHistoryRecord>[];
  @override
  Future<Duration?> read(
    PlaybackHistoryTarget target, {
    required String scope,
    required RequestCancellation cancellation,
  }) {
    reads.add((target: target, cancellation: cancellation));
    final pending = nextRead;
    nextRead = null;
    if (readFailure != null) return Future.error(readFailure!);
    return pending?.future ?? Future.value(readValue);
  }

  @override
  Future<void> report(
    PlaybackHistoryRecord record, {
    required String scope,
    required RequestCancellation cancellation,
  }) async {
    reports.add(record);
  }
}

final class _FakeProgress implements PlaybackProgressStore {
  final writes = <_ProgressWrite>[];
  Completer<void>? nextWrite;
  Duration? readValue = Duration.zero;
  Completer<Duration?>? nextRead;

  @override
  Future<Duration?> read(String scope, VideoId video, String cid) {
    final pending = nextRead;
    nextRead = null;
    return pending?.future ?? Future.value(readValue);
  }

  @override
  Future<void> write(
    String scope,
    VideoSummary video,
    VideoPart part,
    Duration position,
    Duration duration, {
    String? episodeId,
  }) {
    writes.add(_ProgressWrite(scope, part.cid, episodeId, position));
    final gate = nextWrite;
    nextWrite = null;
    return gate?.future ?? Future.value();
  }
}

final class _FakeEngine
    implements
        PlayerEngine,
        PlaybackRouteControl,
        AudioGainControl,
        PlaybackCacheControl,
        AndroidAudioOutputControl,
        PlaybackPresentationControl {
  _FakeEngine({
    this.openDuration = const Duration(minutes: 2),
    this.openBufferAhead = const Duration(seconds: 16),
  });
  final Duration openDuration;
  final Duration openBufferAhead;
  bool cacheRecoveryDisabled = false;
  final confirmedRoutes = <bool>[];
  @override
  void confirmNetworkRecovery({required bool hasNetworkAlternative}) =>
      confirmedRoutes.add(hasNetworkAlternative);
  @override
  void disableCacheUnderrunRecovery() => cacheRecoveryDisabled = true;
  final _snapshots = StreamController<PlaybackSnapshot>.broadcast(sync: true);
  final _failures = StreamController<PlayerFailure>.broadcast(sync: true);
  PlaybackSnapshot _current = const PlaybackSnapshot(
    phase: PlaybackPhase.idle,
    generation: 0,
  );
  int stopCount = 0;
  int playCount = 0;
  int pauseCount = 0;
  int maxSimultaneousPlayers = 0;
  bool failStop = false;
  bool disposed = false;
  bool subscriptionsActiveAtDispose = false;
  int _players = 0;
  int _playRevision = 0;
  final openedUris = <Uri>[];
  final openOptions = <OpenOptions>[];
  final audioOutputUpdates = <AndroidAudioOutput>[];
  @override
  Future<void> setAndroidAudioOutput(AndroidAudioOutput output) async {
    audioOutputUpdates.add(output);
  }

  final cacheUpdates = <PlaybackCacheLimits>[];
  bool rejectCacheUpdate = false;

  @override
  Future<void> setCacheLimits(PlaybackCacheLimits limits) async {
    if (rejectCacheUpdate) {
      throw PlayerFailure(
        PlayerFailureKind.nativePlayback,
        '更新缓存失败',
        _current.generation,
      );
    }
    cacheUpdates.add(limits);
  }

  final sources = <ResolvedMediaSource>[];
  final seekTargets = <Duration>[];
  Completer<void>? nextRate;
  final rateCalls = <double>[];
  Completer<void>? nextVolume;
  Completer<void>? nextGain;
  final gainCalls = <double>[];
  double audioGainDb = 0;
  @override
  Future<void> setAudioGain(double value) async {
    final generation = _current.generation;
    final pending = nextGain;
    nextGain = null;
    gainCalls.add(value);
    if (pending != null) await pending.future;
    if (!disposed && generation == _current.generation) audioGainDb = value;
  }

  int volumeCalls = 0;
  Completer<void>? nextPause;
  Completer<void>? nextPresentation;
  Completer<void>? nextOpen;
  Completer<void>? nextStop;
  Completer<void>? nextDispose;
  PlayerFailureKind? nextOpenFailure;
  void Function()? onOpenFailure;
  Completer<void>? nextPlay;
  Completer<void>? nextSeek;
  int playFailuresRemaining = 0;
  PlayerFailureKind playFailureKind = PlayerFailureKind.nativePlayback;

  @override
  PlaybackSnapshot get currentSnapshot => _current;
  @override
  Stream<PlaybackSnapshot> get snapshots => _snapshots.stream;
  @override
  Stream<PlayerFailure> get failures => _failures.stream;
  bool canReuseBackend = false;
  @override
  PlayerCapabilities get capabilities => PlayerCapabilities(
    externalAudio: true,
    externalAudioHeaders: true,
    canReuseBackend: canReuseBackend,
  );

  @override
  Future<void> confirmPreparedPresentation(Duration timeout) async {
    final pending = nextPresentation;
    nextPresentation = null;
    await pending?.future;
  }

  void emit(PlaybackSnapshot value) {
    _current = value;
    _snapshots.add(value);
  }

  void emitFailure(int generation) => _failures.add(
    PlayerFailure(PlayerFailureKind.nativePlayback, 'old failure', generation),
  );

  @override
  Future<void> open(ResolvedMediaSource source, OpenOptions options) async {
    ++_playRevision;
    // Same-source recovery delegates replacement/release to PlayerEngine.open.
    if (options.retainPresentation ||
        canReuseBackend && _current.phase == PlaybackPhase.paused) {
      _players = 0;
    }
    _players++;
    if (_players > maxSimultaneousPlayers) maxSimultaneousPlayers = _players;
    sources.add(source);
    openedUris.add(switch (source) {
      DashPairSource(:final video) => video.uri,
      DashVideoSource(:final video) => video.uri,
      ManifestSource(:final media) => media.uri,
      ProgressiveSource(:final media) => media.uri,
    });
    openOptions.add(options);
    audioGainDb = options.audioGainDb;
    final pending = nextOpen;
    nextOpen = null;
    final generation = _current.generation;
    if (pending != null) await pending.future;
    if (disposed || generation != _current.generation) return;
    final failure = nextOpenFailure;
    nextOpenFailure = null;
    if (failure != null) {
      _players--;
      emit(
        _current.copyWith(
          phase: PlaybackPhase.failed,
          generation: generation + 1,
        ),
      );
      onOpenFailure?.call();
      throw PlayerFailure(failure, 'fixture open failure', _current.generation);
    }
    emit(
      PlaybackSnapshot(
        phase: options.play ? PlaybackPhase.playing : PlaybackPhase.paused,
        generation: _current.generation + 1,
        position: options.startPosition,
        duration: openDuration,
        buffered: options.startPosition + openBufferAhead < openDuration
            ? options.startPosition + openBufferAhead
            : openDuration,
        rate: options.rate,
        volume: options.volume,
        desiredPlaying: options.play,
      ),
    );
  }

  @override
  Future<void> play() async {
    playCount++;
    final revision = ++_playRevision;
    final generation = _current.generation;
    final pending = nextPlay;
    nextPlay = null;
    if (pending != null) await pending.future;
    if (disposed ||
        generation != _current.generation ||
        revision != _playRevision) {
      return;
    }
    if (playFailuresRemaining > 0) {
      playFailuresRemaining--;
      emit(
        _current.copyWith(phase: PlaybackPhase.failed, desiredPlaying: true),
      );
      final failure = PlayerFailure(
        playFailureKind,
        'fixture audio decode failure',
        generation,
      );
      _failures.add(failure);
      throw failure;
    }
    emit(_current.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true));
  }

  @override
  Future<void> pause() async {
    ++_playRevision;
    pauseCount++;
    final pending = nextPause;
    nextPause = null;
    if (pending != null) await pending.future;
    emit(_current.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false));
  }

  @override
  Future<void> seek(Duration target) async {
    seekTargets.add(target);
    final generation = _current.generation;
    final pending = nextSeek;
    nextSeek = null;
    if (pending != null) await pending.future;
    if (disposed || generation != _current.generation) return;
    emit(
      _current.copyWith(
        position: target,
        phase: _current.phase == PlaybackPhase.ended
            ? PlaybackPhase.paused
            : _current.phase,
      ),
    );
  }

  @override
  Future<void> setRate(double rate) async {
    rateCalls.add(rate);
    final generation = _current.generation;
    final gate = nextRate;
    nextRate = null;
    if (gate != null) await gate.future;
    // Match the native adapter's generation-scoped command contract.
    if (generation == _current.generation) emit(_current.copyWith(rate: rate));
  }

  @override
  Future<void> setVolume(double volume) async {
    volumeCalls++;
    final generation = _current.generation;
    final gate = nextVolume;
    nextVolume = null;
    if (gate != null) await gate.future;
    if (generation == _current.generation) {
      emit(_current.copyWith(volume: volume));
    }
  }

  @override
  Future<void> stop() async {
    ++_playRevision;
    stopCount++;
    if (failStop) throw StateError('stop failed');
    _players = 0;
    emit(
      PlaybackSnapshot(
        phase: PlaybackPhase.idle,
        generation: _current.generation + 1,
      ),
    );
    final pending = nextStop;
    nextStop = null;
    if (pending != null) await pending.future;
  }

  @override
  Future<void> dispose() async {
    subscriptionsActiveAtDispose =
        _snapshots.hasListener || _failures.hasListener;
    if (nextDispose case final pending?) await pending.future;
    disposed = true;
    await _snapshots.close();
    await _failures.close();
  }
}

const _officialIntro = SponsorSegment(
  id: 'official-op',
  category: 'intro',
  start: Duration(seconds: 10),
  end: Duration(seconds: 20),
  videoDuration: Duration(minutes: 2),
  isOfficial: true,
);
const _officialOutro = SponsorSegment(
  id: 'official-ed',
  category: 'outro',
  start: Duration(seconds: 90),
  end: Duration(seconds: 110),
  videoDuration: Duration(minutes: 2),
  isOfficial: true,
);

const _sponsorSegment = SponsorSegment(
  id: 'skip',
  category: 'sponsor',
  start: Duration(seconds: 10),
  end: Duration(seconds: 20),
  videoDuration: Duration.zero,
);

final class _FakeSponsor implements SponsorRepository {
  final requestedVideos = <String, VideoId>{};
  final pending = <String, Completer<List<SponsorSegment>>>{};
  final requestedCategories = <String, List<String>>{};
  final serverUrls = <String, Uri?>{};
  final cancellations = <String, RequestCancellation>{};
  @override
  Future<List<SponsorSegment>> segments(
    VideoId video,
    String cid, {
    required List<String> categories,
    Uri? serverUrl,
    required RequestCancellation cancellation,
  }) {
    final result = Completer<List<SponsorSegment>>();
    pending[cid] = result;
    requestedVideos[cid] = video;
    requestedCategories[cid] = List.of(categories);
    serverUrls[cid] = serverUrl;
    cancellations[cid] = cancellation;
    return result.future;
  }
}

final class _PreferredLiveRepository extends _FakeContentRepository
    implements LiveStreamPlaybackRepository {
  final preferences = <LiveStreamPreference>[];
  @override
  Future<PlaybackMedia> resolveLive(
    LivePlaybackTarget target, {
    required int quality,
    required LiveStreamPreference preference,
    required RequestCancellation cancellation,
  }) {
    preferences.add(preference);
    return resolve(target, quality: quality, cancellation: cancellation);
  }
}

final class _FakeContentRepository implements ContentPlaybackRepository {
  _FakeContentRepository({this.duration = const Duration(minutes: 2)});
  final Duration duration;
  AudioLoudness? loudness;
  PlaybackMedia? resolvedMedia;
  PlaybackMedia Function(int quality)? mediaForQuality;
  int liveLineCount = 1;
  PlaybackMediaKind liveKind = PlaybackMediaKind.liveHls;
  final targets = <ContentPlaybackTarget>[];
  final qualities = <int>[];
  final codecs = <VideoCodecPreference>[];
  final cancellations = <RequestCancellation>[];
  Completer<PlaybackMedia>? pending;
  @override
  Future<PlaybackMedia> resolve(
    ContentPlaybackTarget target, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) {
    targets.add(target);
    qualities.add(quality);
    codecs.add(preferredCodec);
    cancellations.add(cancellation);
    final gate = pending;
    pending = null;
    if (gate != null) return gate.future;
    if (mediaForQuality case final factory?) {
      return Future.value(factory(quality));
    }
    if (resolvedMedia case final media?) return Future.value(media);
    if (target is OfflinePlaybackTarget) {
      return Future.value(_media('offline', quality, duration));
    }
    if (target is PgcPlaybackTarget) {
      return Future.value(
        _media(target.episodeId, quality, duration, loudness: loudness),
      );
    }
    return Future.value(
      PlaybackMedia(
        video: PlaybackTrack(
          urls: List.generate(
            liveLineCount,
            (line) => Uri.parse(
              'https://example.test/live-$line.${liveKind == PlaybackMediaKind.liveFlv ? 'flv' : 'm3u8'}',
            ),
          ),
          codec: 'avc',
          bandwidth: 0,
        ),
        audio: null,
        quality: quality == 0 ? 400 : quality,
        qualities: const [400, 10000],
        duration: Duration.zero,
        headers: const {},
        kind: liveKind,
      ),
    );
  }
}

TimedComment _comment(String id, int second) => TimedComment(
  id: id,
  position: Duration(seconds: second),
  text: id,
  mode: 1,
  color: 0xffffff,
  fontSize: 24,
);
