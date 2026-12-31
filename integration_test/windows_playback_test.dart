import '../test/support/material_tooltip_finder.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher, PointerDeviceKind;

import 'package:bili_api/bili_api.dart';
import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/app/workspace_playback_window.dart';
import 'package:bilisail/core/platform/detached_playback_window.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/core/platform/desktop_window_chrome.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:bilisail/core/platform/window_size_policy.dart';
import 'package:bilisail/core/storage/credential_store.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/data/api_playback_repository.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/application/playback_rate_memory.dart';
import 'package:bilisail/features/playback/application/playback_volume_memory.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/playback/domain/playback_history_repository.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/video/data/api_video_repository.dart';
import 'package:bili_player/bili_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:window_manager/window_manager.dart' show windowManager;

import 'support/multi_view_binding.dart';

import '../test/support/input_test_app.dart';
import '../test/support/system_media_playback_fixture.dart';
import 'support/native_playback_window.dart';

void main() {
  MultiViewIntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'Windows native playback inherits run rate and volume and a new run restores defaults',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      PlaybackManager createManager() {
        final rates = PlaybackRateMemory();
        final volumes = PlaybackVolumeMemory();
        return PlaybackManager(
          createSession: (sleepTimer) => PlaybackSession(
            sleepTimer: sleepTimer,
            rateMemory: rates,
            volumeMemory: volumes,
            engine: MediaKitEngine(),
            repository: _FakePlaybackRepository(
              File('$fixturePath/video.mp4').uri,
              File('$fixturePath/audio.m4a').uri,
            ),
            progress: _NoopProgressStore(),
            accountScope: () => 'guest',
          ),
        );
      }

      final detail = VideoDetail(
        summary: const VideoSummary(
          id: VideoId('BV1abc123456'),
          title: '会话倍速与音量本地视频',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: const [
          VideoPart(
            cid: 'run-rate',
            page: 1,
            title: '本地分轨',
            duration: Duration(seconds: 12),
          ),
        ],
      );
      final settings = AppSettings(
        autoPlay: false,
        defaultPlaybackRate: 1.25,
        defaultVolume: 60,
      );
      Future<void> open(PlaybackSession session) async {
        session.configureSettings(settings);
        final owner = Object();
        session.attach(owner);
        await session.activate(owner, detail, detail.parts.first);
        expect(session.error, isNull);
      }

      final manager = createManager();
      final restarted = createManager();
      try {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox())),
        );
        final first = manager.acquire('first');
        await open(first);
        await _until(tester, () => first.engine.currentSnapshot.rate == 1.25);
        expect(first.engine.currentSnapshot.volume, 60);
        await first.setRate(2);
        await first.setVolume(32.5);
        await first.beginTemporaryRate(3);
        final second = manager.acquire('second');
        await open(second);
        await _until(tester, () => second.engine.currentSnapshot.rate == 2);
        expect(second.engine.currentSnapshot.volume, 32.5);
        await second.setRate(1.5);
        await second.setVolume(0);
        await first.endTemporaryRate();
        await _until(tester, () => first.engine.currentSnapshot.rate == 2);
        expect(first.engine.currentSnapshot.volume, 32.5);
        manager.release('first', first);
        manager.release('second', second);
        final third = manager.acquire('third');
        await open(third);
        await _until(tester, () => third.engine.currentSnapshot.rate == 1.5);
        expect(third.engine.currentSnapshot.volume, 0);
        await manager.close();
        final fresh = restarted.acquire('fresh');
        await open(fresh);
        await _until(tester, () => fresh.engine.currentSnapshot.rate == 1.25);
        expect(fresh.engine.currentSnapshot.volume, 60);
        expect(settings.defaultPlaybackRate, 1.25);
        expect(settings.defaultVolume, 60);
        expect(tester.takeException(), isNull);
      } finally {
        await manager.close();
        await restarted.close();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'SDR quality switches reuse the native player and replace both tracks',
    (tester) async {
      initializePlayerBackend();
      final path = Platform.environment['BILI_TEST_MEDIA_DIR']!;
      final engine = MediaKitEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakePlaybackRepository(
          File('$path/video.mp4').uri,
          File('$path/audio.m4a').uri,
          lowVideo: File('$path/video_preview.mp4').uri,
        ),
        progress: _NoopProgressStore(),
        accountScope: () => 'guest',
      );
      const part = VideoPart(
        cid: 'switch',
        page: 1,
        title: 'local',
        duration: Duration(seconds: 12),
      );
      final detail = VideoDetail(
        summary: const VideoSummary(
          id: VideoId('BV1abc123456'),
          title: 'quality',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: const [part],
      );
      try {
        await tester.pumpWidget(
          MaterialApp(home: VideoSurface(engine: engine)),
        );
        await session.open(detail, part, desiredPlaying: false, volume: 0);
        expect(session.error, isNull);
        await session.seek(const Duration(seconds: 2));
        final backend = engine.activeBackend;
        expect(backend, isNotNull);
        expect(engine.currentSnapshot.videoDimensions?.width, 320);
        await session.changeQuality(64);
        expect(session.error, isNull);
        expect(engine.activeBackend, same(backend));
        expect(engine.currentSnapshot.videoDimensions?.width, 160);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(
          (engine.currentSnapshot.position.inMilliseconds - 2000).abs(),
          lessThan(300),
        );
        await session.play();
        await _until(
          tester,
          () => engine.currentSnapshot.position.inMilliseconds > 2300,
        );
        final before = engine.currentSnapshot.position;
        await session.changeQuality(80);
        expect(session.error, isNull);
        expect(engine.activeBackend, same(backend));
        expect(engine.currentSnapshot.videoDimensions?.width, 320);
        expect(
          engine.currentSnapshot.position,
          greaterThanOrEqualTo(before - const Duration(milliseconds: 300)),
        );
        await _until(
          tester,
          () =>
              engine.currentSnapshot.position >
              before + const Duration(milliseconds: 300),
        );
        expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
        expect(engine.inspectDiagnostics().hasDecodedVideo, isTrue);
      } finally {
        await session.close();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'Windows independent tabs decode concurrently and exclusive playback pauses other streams',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final manager = PlaybackManager(
        createSession: (sleepTimer) => PlaybackSession(
          sleepTimer: sleepTimer,
          engine: MediaKitEngine(),
          repository: _FakePlaybackRepository(
            File('$fixturePath/video.mp4').uri,
            File('$fixturePath/audio.m4a').uri,
          ),
          progress: _NoopProgressStore(),
          accountScope: () => 'guest',
        ),
      );
      VideoDetail detail(String id) => VideoDetail(
        summary: VideoSummary(
          id: VideoId(id),
          title: '多标签本地视频',
          coverUrl: '',
          author: 'fixture',
          duration: const Duration(seconds: 12),
        ),
        description: '',
        parts: const [
          VideoPart(
            cid: 'independent-tabs',
            page: 1,
            title: '本地分轨',
            duration: Duration(seconds: 12),
          ),
        ],
      );
      final first = manager.acquire('first');
      final second = manager.acquire('second');
      final firstEngine = first.engine as MediaKitEngine;
      final secondEngine = second.engine as MediaKitEngine;
      try {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: SizedBox())),
        );
        await manager.updateWorkspace(
          allowConcurrent: true,
          activeTabId: 'first',
        );
        for (final (session, id) in [
          (first, 'BV1abc123456'),
          (second, 'BV1abc654321'),
        ]) {
          session.configureSettings(AppSettings(defaultVolume: 0));
          final video = detail(id);
          await session.open(video, video.parts.first, volume: 0);
        }
        await _until(
          tester,
          () =>
              firstEngine.inspectDiagnostics().hasDecodedVideo &&
              firstEngine.inspectDiagnostics().hasDecodedAudio &&
              secondEngine.inspectDiagnostics().hasDecodedVideo &&
              secondEngine.inspectDiagnostics().hasDecodedAudio &&
              firstEngine.currentSnapshot.position >
                  const Duration(milliseconds: 300) &&
              secondEngine.currentSnapshot.position >
                  const Duration(milliseconds: 300),
        );
        final firstGeneration = firstEngine.currentSnapshot.generation;
        final secondGeneration = secondEngine.currentSnapshot.generation;
        final firstBefore = firstEngine.currentSnapshot.position;
        final secondBefore = secondEngine.currentSnapshot.position;
        await _until(
          tester,
          () =>
              firstEngine.currentSnapshot.position >
                  firstBefore + const Duration(milliseconds: 400) &&
              secondEngine.currentSnapshot.position >
                  secondBefore + const Duration(milliseconds: 400),
        );
        await manager.updateWorkspace(
          allowConcurrent: false,
          activeTabId: 'second',
        );
        await _until(
          tester,
          () =>
              firstEngine.currentSnapshot.phase == PlaybackPhase.paused &&
              secondEngine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        final pausedPosition = firstEngine.currentSnapshot.position;
        final secondPlayingPosition = secondEngine.currentSnapshot.position;
        await _until(
          tester,
          () =>
              secondEngine.currentSnapshot.position >
              secondPlayingPosition + const Duration(milliseconds: 400),
        );
        expect(
          firstEngine.currentSnapshot.position.inMilliseconds,
          closeTo(pausedPosition.inMilliseconds, 100),
        );
        await manager.updateWorkspace(
          allowConcurrent: false,
          activeTabId: 'first',
        );
        await _until(
          tester,
          () =>
              secondEngine.currentSnapshot.phase == PlaybackPhase.paused &&
              firstEngine.currentSnapshot.position >
                  pausedPosition + const Duration(milliseconds: 400),
        );
        expect(firstEngine.currentSnapshot.generation, firstGeneration);
        expect(secondEngine.currentSnapshot.generation, secondGeneration);
        await first.pause();
        await manager.updateWorkspace(
          allowConcurrent: true,
          activeTabId: 'second',
        );
        await _until(
          tester,
          () => secondEngine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        expect(firstEngine.currentSnapshot.phase, PlaybackPhase.paused);
        manager.release('first', first);
        final retained = secondEngine.currentSnapshot.position;
        await _until(
          tester,
          () =>
              secondEngine.currentSnapshot.position >
              retained + const Duration(milliseconds: 400),
        );
        expect(secondEngine.currentSnapshot.generation, secondGeneration);
        expect(tester.takeException(), isNull);
      } finally {
        await manager.close();
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'Windows native DASH pair: headers, redirects, ranges, seek and lifecycle',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final video = await File('$fixturePath/video.mp4').readAsBytes();
      final audio = await File('$fixturePath/audio.m4a').readAsBytes();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final observed = <String, List<String?>>{};
      server.listen((request) async {
        final path = request.uri.path;
        observed
            .putIfAbsent(path, () => [])
            .add(request.headers.value('range'));
        if (request.headers.value('referer') != 'https://www.bilibili.com/' ||
            request.headers.value('user-agent') !=
                'BiliSail-Native-Validation') {
          request.response.statusCode = 403;
        } else if (path.startsWith('/redirect-')) {
          request.response.statusCode = 302;
          request.response.headers.set(
            'Location',
            path == '/redirect-video' ? '/video.mp4' : '/audio.m4a',
          );
        } else {
          final bytes = path == '/video.mp4' ? video : audio;
          request.response.headers.set('Accept-Ranges', 'bytes');
          request.response.headers.contentType = ContentType('video', 'mp4');
          final range = request.headers.value('range');
          final match = range == null
              ? null
              : RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
          final start = match == null ? 0 : int.parse(match.group(1)!);
          final requestedEnd = match?.group(2);
          final end = requestedEnd == null || requestedEnd.isEmpty
              ? bytes.length - 1
              : int.parse(requestedEnd);
          if (start >= bytes.length || end < start) {
            request.response.statusCode = 416;
          } else {
            final safeEnd = end.clamp(start, bytes.length - 1);
            if (match != null) {
              request.response.statusCode = 206;
              request.response.headers.set(
                'Content-Range',
                'bytes $start-$safeEnd/${bytes.length}',
              );
            }
            request.response.contentLength = safeEnd - start + 1;
            request.response.add(bytes.sublist(start, safeEnd + 1));
          }
        }
        await request.response.close();
      });
      final engine = MediaKitEngine();
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoSurface(engine: engine)),
        ),
      );
      final policy = MediaRequestPolicy(
        headers: {
          'Referer': 'https://www.bilibili.com/',
          'User-Agent': 'BiliSail-Native-Validation',
        },
      );
      final root = 'http://127.0.0.1:${server.port}';
      final source = DashPairSource(
        video: MediaTrack(
          uri: Uri.parse('$root/redirect-video'),
          requestPolicy: policy,
        ),
        audio: MediaTrack(
          uri: Uri.parse('$root/redirect-audio'),
          requestPolicy: policy,
        ),
      );
      await engine.open(source, const OpenOptions(play: true, volume: 5));
      debugPrint(
        'CONTROLLED_OPEN ${engine.inspectDiagnostics()} paths=${observed.keys.join(',')}',
      );
      await _until(
        tester,
        () =>
            engine.inspectDiagnostics().hasDecodedVideo &&
            engine.inspectDiagnostics().hasDecodedAudio &&
            engine.currentSnapshot.position > const Duration(seconds: 1),
        onTimeout: () => debugPrint(
          'CONTROLLED_TIMEOUT ${engine.inspectDiagnostics()} phase=${engine.currentSnapshot.phase} paths=$observed',
        ),
      );
      expect(observed.containsKey('/video.mp4'), isTrue);
      expect(observed.containsKey('/audio.m4a'), isTrue);
      await engine.pause();
      final paused = engine.currentSnapshot.position;
      await tester.pump(const Duration(milliseconds: 700));
      expect(
        (engine.currentSnapshot.position - paused).inMilliseconds.abs(),
        lessThan(300),
      );
      await engine.seek(const Duration(seconds: 7));
      await engine.setRate(2);
      await engine.play();
      await _until(
        tester,
        () => engine.currentSnapshot.position >= const Duration(seconds: 7),
      );
      expect(engine.currentSnapshot.rate, 2);
      for (final ranges in observed.values) {
        expect(ranges, everyElement(matches(r'^bytes=(\d+)-(\d+)$')));
      }
      final generation = engine.currentSnapshot.generation;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 240,
                child: VideoSurface(engine: engine),
              ),
            ),
          ),
        ),
      );
      expect(engine.currentSnapshot.generation, generation);
      final diagnostics = engine.inspectDiagnostics();
      debugPrint(
        'CONTROLLED_MEDIA video=${diagnostics.videoWidth}x${diagnostics.videoHeight} audioChannels=${diagnostics.audioChannels} audioHz=${diagnostics.audioSampleRate} videoRange=true audioRange=true',
      );
      await engine.stop();
      await engine.open(source, const OpenOptions(play: true, volume: 5));
      await _until(
        tester,
        () =>
            engine.currentSnapshot.position > const Duration(milliseconds: 300),
      );
      expect(engine.currentSnapshot.generation, greaterThan(generation));
      await engine.stop();
    },
  );

  testWidgets('Windows secure store writes and deletes an isolated probe', (
    tester,
  ) async {
    final key = 'bilisail.validation.${DateTime.now().microsecondsSinceEpoch}';
    final storage = SystemCredentialStore(keyPrefix: key);
    try {
      await storage.write('synthetic-validation-value');
      expect(await storage.read(), 'synthetic-validation-value');
      await storage.write('synthetic-validation-updated');
      expect(await storage.read(), 'synthetic-validation-updated');
    } finally {
      await storage.delete();
    }
    expect(await storage.read(), isNull);
  });

  testWidgets('Windows guest UGC resolves and decodes both native tracks', (
    tester,
  ) async {
    const online = bool.fromEnvironment('BILI_ONLINE_SMOKE');
    if (!online) return;
    initializePlayerBackend();
    final requests = ApiRequests();
    final api = BiliApiClient(sessionProvider: requests);
    addTearDown(api.close);
    final list = await api.getPopular();
    final selected = list.items.firstWhere(
      (item) => item.duration > const Duration(seconds: 40),
    );
    final detail = await ApiVideoRepository(
      api,
      requests,
    ).loadDetail(VideoId(selected.bvid), cancellation: RequestCancellation());
    final engine = MediaKitEngine();
    final repo = ApiPlaybackRepository(api, requests);
    final session = PlaybackSession(
      engine: engine,
      repository: repo,
      progress: _NoopProgressStore(),
      accountScope: () => 'guest',
    );
    session.configureComments(enabled: false, fontScale: 1);
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: VideoSurface(engine: engine)),
        ),
      );
      // The first CDN may consume its native timeout before the one backup
      // attempt. Keep the entire online playback assertion bounded.
      final deadline = DateTime.now().add(const Duration(seconds: 85));
      await session
          .open(detail, detail.parts.first)
          .timeout(deadline.difference(DateTime.now()));
      expect(session.error, isNull);
      expect(session.media, isNotNull);
      await _until(
        tester,
        () =>
            engine.inspectDiagnostics().hasDecodedVideo &&
            engine.inspectDiagnostics().hasDecodedAudio &&
            engine.currentSnapshot.position > const Duration(seconds: 2),
        deadline: deadline,
        onTimeout: () => debugPrint(
          'ONLINE_TIMEOUT ${engine.inspectDiagnostics()} phase=${engine.currentSnapshot.phase} error=${session.error}',
        ),
      );
      await session
          .seek(const Duration(seconds: 10))
          .timeout(deadline.difference(DateTime.now()));
      expect(session.error, isNull);
      await _until(
        tester,
        () => engine.currentSnapshot.position >= const Duration(seconds: 10),
        deadline: deadline,
      );
      final diagnostics = engine.inspectDiagnostics();
      debugPrint(
        'ONLINE_UGC bvid=${detail.summary.id.value} quality=${session.media?.quality} video=${diagnostics.videoWidth}x${diagnostics.videoHeight} audioChannels=${diagnostics.audioChannels} audioHz=${diagnostics.audioSampleRate}',
      );
      await session.pause();
      expect(session.error, isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await session.close();
    }
  });

  testWidgets(
    'Windows native progress: local fallback reports only after playback advances',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final engine = MediaKitEngine();
      final history = _FixtureHistory()..failMetadata = true;
      final progress = _FixtureProgress()
        ..position = const Duration(seconds: 2);
      final session = PlaybackSession(
        engine: engine,
        repository: SystemMediaFixtureRepository(directory: fixturePath),
        progress: progress,
        historyRepository: history,
        metadataRepository: history,
        accountScope: () => 'user:1',
      );
      final video = systemMediaVideo('Local fallback');
      try {
        await tester.pumpWidget(
          MaterialApp(home: VideoSurface(engine: engine)),
        );
        await session.open(
          video,
          systemMediaPart,
          desiredPlaying: false,
          volume: 0,
        );
        expect(session.auxiliaryMessage, contains('本地进度'));
        await session.stop();
        expect(history.reports, isEmpty);

        await session.open(
          video,
          systemMediaPart,
          desiredPlaying: true,
          volume: 0,
        );
        await _until(tester, () => history.reports.isNotEmpty);
        final first = history.reports.first.position.inSeconds;
        expect(first, greaterThan(2));
        await _until(
          tester,
          () => engine.currentSnapshot.position.inSeconds > first,
        );
        await session.pause();
        await _until(
          tester,
          () => history.reports.last.position.inSeconds > first,
        );
        expect(
          history.reports.last.position.inSeconds,
          progress.position?.inSeconds,
        );
        debugPrint(
          'NATIVE_FALLBACK immediateStop=false first=$first pause=${history.reports.last.position.inSeconds}',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await session.close();
      }
    },
  );

  testWidgets(
    'Windows native progress: cloud fallback, playurl precedence and heartbeat',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final engine = MediaKitEngine();
      final history = _FixtureHistory();
      final progress = _FixtureProgress();
      Duration? playurlPosition;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakePlaybackRepository(
          File('$fixturePath/video.mp4').uri,
          File('$fixturePath/audio.m4a').uri,
          cloudPosition: () => playurlPosition,
        ),
        progress: progress,
        historyRepository: history,
        metadataRepository: history,
        accountScope: () => 'user:1',
      );
      const part = VideoPart(
        cid: '123',
        page: 1,
        title: 'fixture',
        duration: Duration(seconds: 12),
      );
      const detail = VideoDetail(
        summary: VideoSummary(
          id: VideoId('BV1abc123456'),
          title: 'fixture',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: [part],
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: VideoSurface(engine: engine)),
          ),
        );
        await session.open(detail, part, volume: 5);
        await _until(
          tester,
          () =>
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio &&
              engine.currentSnapshot.position >
                  const Duration(milliseconds: 200),
        );
        expect(history.reports, isEmpty);
        expect(progress.position, isNull);
        await session.pause();
        final generation = engine.currentSnapshot.generation;
        expect(history.metadataReads, 1);
        history.cloudReady.complete(const Duration(seconds: 2));
        await _until(
          tester,
          () =>
              engine.currentSnapshot.position >= const Duration(seconds: 2) &&
              engine.currentSnapshot.phase == PlaybackPhase.paused,
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        await session.togglePlaying();
        await _until(
          tester,
          () =>
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio &&
              engine.currentSnapshot.position >= const Duration(seconds: 3),
        );
        await session.pause();
        final saved = progress.position;
        expect(saved, isNotNull);
        expect(saved, greaterThanOrEqualTo(const Duration(seconds: 3)));
        expect(history.reads, 0);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          history.reports.any((r) => r.position >= const Duration(seconds: 3)),
          isTrue,
        );
        await session.stop();
        playurlPosition = const Duration(seconds: 1);
        await session.open(detail, part, desiredPlaying: false);
        expect(
          (engine.currentSnapshot.position - playurlPosition).inMilliseconds
              .abs(),
          lessThan(400),
        );
        expect(history.metadataReads, 2);
        expect(history.reads, 0);
        session.configureSettings(AppSettings(resumePlayback: false));
        await session.open(detail, part, force: true, desiredPlaying: false);
        expect(
          engine.currentSnapshot.position,
          lessThan(const Duration(milliseconds: 400)),
        );
        expect(history.metadataReads, 3);
        expect(history.reads, 0);
        expect(session.error, isNull);
        debugPrint(
          'NATIVE_PROGRESS cloudFallback=true sharedMetadata=true nonBlocking=true preservesPause=true playurlPrecedence=true rememberOff=true heartbeat=true',
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await session.close();
      }
    },
  );

  testWidgets(
    'Windows native touch hold pins and unpins playback rate inline and fullscreen',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final window = WindowService();
      await window.initialize();
      await window.setFullScreen(false);
      final engine = MediaKitEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakePlaybackRepository(
          File('$fixturePath/video.mp4').uri,
          File('$fixturePath/audio.m4a').uri,
        ),
        progress: _NoopProgressStore(),
        accountScope: () => 'guest',
      );
      const part = VideoPart(
        cid: 'touch-rate',
        page: 1,
        title: '触摸固定倍速',
        duration: Duration(seconds: 12),
      );
      const detail = VideoDetail(
        summary: VideoSummary(
          id: VideoId('BV1abc123456'),
          title: '触摸固定倍速本地分轨',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: [part],
      );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackSessionProvider.overrideWithValue(session)],
            child: InputTestApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 640,
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: PlaybackPanel(
                        detail: detail,
                        part: part,
                        settings: const AppSettings.defaults(),
                        onToggleComments: () {},
                        window: window,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _until(
          tester,
          () =>
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio,
        );
        await session.setVolume(0);
        await session.pause();
        final generation = engine.currentSnapshot.generation;
        final position = engine.currentSnapshot.position;
        Future<TestGesture> hold(double rate, String hint) async {
          final target = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          final gesture = await tester.startGesture(
            tester.getTopLeft(target) + const Offset(130, 70),
          );
          await _until(
            tester,
            () =>
                engine.currentSnapshot.rate == rate &&
                find.text(hint).evaluate().isNotEmpty,
          );
          return gesture;
        }

        for (final fullscreen in [false, true]) {
          if (fullscreen) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
            await _until(
              tester,
              () =>
                  window.isFullScreen &&
                  find
                          .byKey(const ValueKey('player-surface-tap-target'))
                          .evaluate()
                          .length ==
                      1,
            );
          }
          await session.setRate(1.5);
          final pin = await hold(2, '上滑固定倍速');
          await pin.moveBy(const Offset(0, -60));
          await _until(tester, () => find.text('已固定倍速').evaluate().isNotEmpty);
          await pin.up();
          await _until(
            tester,
            () => find.text('固定倍速 2.0x').evaluate().isNotEmpty,
          );
          expect(engine.currentSnapshot.rate, 2);
          final normal = await hold(1, '上滑解除固定');
          await normal.up();
          await _until(tester, () => engine.currentSnapshot.rate == 2);
          final unpin = await hold(1, '上滑解除固定');
          await unpin.moveBy(const Offset(0, -60));
          await _until(tester, () => find.text('已解除固定').evaluate().isNotEmpty);
          await unpin.up();
          await _until(
            tester,
            () => find.text('播放速度 1.0x').evaluate().isNotEmpty,
          );
          expect(engine.currentSnapshot.rate, 1);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.generation, generation);
          expect(
            (engine.currentSnapshot.position - position).abs(),
            lessThan(const Duration(milliseconds: 250)),
          );
          expect(tester.takeException(), isNull);
          // Paused rate state alone cannot catch the reported playback stall.
          // Exercise both hold inputs with real decoded audio/video advancing.
          await session.seek(const Duration(seconds: 1));
          await session.play();
          Future<void> advancingAt(double rate) async {
            await _until(tester, () => engine.currentSnapshot.rate == rate);
            final start = engine.currentSnapshot.position;
            await _until(
              tester,
              () =>
                  engine.currentSnapshot.position >
                  start + const Duration(milliseconds: 100),
            );
            expect(engine.currentSnapshot.desiredPlaying, isTrue);
            expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
            expect(engine.currentSnapshot.generation, generation);
          }

          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
          await advancingAt(2);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
          await advancingAt(1);
          final target = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          final touch = await tester.startGesture(
            tester.getTopLeft(target) + const Offset(150, 100),
            kind: PointerDeviceKind.touch,
          );
          await advancingAt(2);
          await touch.up();
          await advancingAt(1);
          await session.pause();
          await session.seek(position);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
        await window.setFullScreen(false);
        await session.close();
      }
    },
    // Focus changes or competing input can cancel the hold by design. Keep
    // this acceptance check opt-in; widget tests cover the gesture rules.
    skip: !const bool.fromEnvironment('BILI_DESKTOP_INTERACTION'),
  );

  testWidgets(
    'Windows native responsive controls, fullscreen and Esc preserve one playback source',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull, reason: 'Use tool/test-windows-media.ps1');
      final videoFile = File('$fixturePath/video.mp4');
      final audioFile = File('$fixturePath/audio.m4a');
      expect(await videoFile.exists(), isTrue);
      expect(await audioFile.exists(), isTrue);

      final window = WindowService();
      await window.initialize();
      await window.setFullScreen(false);
      final engine = MediaKitEngine();
      var danmakuNow = Duration.zero;
      final session = PlaybackSession(
        engine: engine,
        repository: _FakePlaybackRepository(videoFile.uri, audioFile.uri),
        progress: _NoopProgressStore(),
        accountScope: () => 'guest',
        danmakuNow: () => danmakuNow,
      );
      final semantics = tester.ensureSemantics();
      final panelWidth = ValueNotifier(640.0);
      const part = VideoPart(
        cid: 'fixture-1',
        page: 1,
        title: '本地分轨测试',
        duration: Duration(seconds: 12),
      );
      const detail = VideoDetail(
        summary: VideoSummary(
          id: VideoId('BV1abc123456'),
          title: '本地测试视频',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: [part],
      );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackSessionProvider.overrideWithValue(session)],
            child: InputTestApp(
              home: Scaffold(
                body: Center(
                  child: ValueListenableBuilder<double>(
                    valueListenable: panelWidth,
                    builder: (context, width, child) => SizedBox(
                      width: width,
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: PlaybackPanel(
                          detail: detail,
                          part: part,
                          settings: AppSettings(danmakuMaxOnScreen: 1),
                          onToggleComments: () {},
                          window: window,
                          danmakuComposerBuilder: (_) => const SizedBox(
                            height: 36,
                            child: TextField(
                              decoration: InputDecoration(hintText: '测试弹幕草稿'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _until(
          tester,
          () =>
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio &&
              engine.currentSnapshot.position >
                  const Duration(milliseconds: 300),
        );
        await session.setVolume(0);
        await session.pause();
        final generation = engine.currentSnapshot.generation;
        expect(generation, greaterThan(0));
        final dimensions = engine.currentSnapshot.videoDimensions;
        expect(dimensions, isNotNull);
        expect(dimensions?.width, engine.inspectDiagnostics().videoWidth);
        expect(dimensions?.height, engine.inspectDiagnostics().videoHeight);
        expect(tester.takeException(), isNull);

        final resizePosition = engine.currentSnapshot.position;
        final surfaceTarget = find.byKey(
          const ValueKey('player-surface-tap-target'),
        );
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
        final progress = tester.widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('player-collapsed-progress')),
        );
        expect(
          progress.value,
          closeTo(
            engine.currentSnapshot.position.inMilliseconds /
                engine.currentSnapshot.duration.inMilliseconds,
            .01,
          ),
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        // Match the widget fixture's empty-picture point, outside toolbar hits.
        await tester.tapAt(
          tester.getTopLeft(surfaceTarget) + const Offset(130, 70),
        );
        await tester.pump(const Duration(milliseconds: 400));
        for (final width in [940.0, 320.0, 300.0, 940.0, 320.0]) {
          panelWidth.value = width;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            find.byKey(
              ValueKey(
                width >= 940
                    ? 'standard-control-row'
                    : 'small-window-control-row',
              ),
            ),
            findsOneWidget,
          );
          expect(find.byType(VideoSurface), findsOneWidget);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(
            (engine.currentSnapshot.position - resizePosition).abs(),
            lessThan(const Duration(milliseconds: 250)),
          );
          expect(tester.takeException(), isNull);
        }
        await tester.tap(findMaterialTooltip('播放（空格）'));
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await tester.pump();
        await tester.tap(findMaterialTooltip('暂停（空格）'));
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.paused,
        );

        // Inline activation must focus the player before any picture click.
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _until(tester, () => engine.currentSnapshot.rate == 1.25);
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await _until(tester, () => engine.currentSnapshot.rate == 1);
        await session.setRate(1.5);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _until(tester, () => engine.currentSnapshot.rate == 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _until(tester, () => engine.currentSnapshot.rate == 3);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await tester.pump(const Duration(milliseconds: 200));
        expect(engine.currentSnapshot.rate, 3);
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await _until(tester, () => engine.currentSnapshot.rate == 2);
        // Windows VK 222 produces quote. quoteSingle normalization is covered
        // by constructed key events because this simulator cannot map it.
        await tester.sendKeyEvent(LogicalKeyboardKey.quote);
        await _until(tester, () => engine.currentSnapshot.rate == 3);
        await tester.sendKeyEvent(LogicalKeyboardKey.semicolon);
        await _until(tester, () => engine.currentSnapshot.rate == 2);
        await session.setRate(0.5);
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await tester.pump(const Duration(milliseconds: 200));
        expect(engine.currentSnapshot.rate, 0.5);
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        await session.setRate(1);

        // Tapping the picture only changes the overlay, never playback intent.
        final tapTarget = find.byKey(
          const ValueKey('player-surface-tap-target'),
        );
        await tester.tapAt(
          tester.getTopLeft(tapTarget) + const Offset(130, 70),
        );
        // Native animation ticks follow rendered frames rather than pump's
        // requested delay; wait for the fade to actually remove the controls.
        await _until(
          tester,
          () =>
              find.byKey(const ValueKey('player-controls')).evaluate().isEmpty,
        );
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(engine.currentSnapshot.generation, generation);
        await tester.tapAt(
          tester.getTopLeft(tapTarget) + const Offset(130, 70),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.paused,
        );
        expect(engine.currentSnapshot.generation, generation);

        await session.setRate(1.5);
        await _until(tester, () => engine.currentSnapshot.rate == 1.5);
        final pausedPosition = engine.currentSnapshot.position;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await _until(tester, () => engine.currentSnapshot.rate == 2);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await _until(tester, () => engine.currentSnapshot.rate == 1.5);
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(
          (engine.currentSnapshot.position - pausedPosition).abs(),
          lessThan(const Duration(milliseconds: 250)),
          reason: 'Releasing a long press must not also perform a short seek',
        );

        Future<void> touchHold({required bool cancel}) async {
          final position = engine.currentSnapshot.position;
          final gesture = await tester.startGesture(
            tester.getTopLeft(surfaceTarget) + const Offset(130, 70),
            kind: PointerDeviceKind.touch,
          );
          await _until(
            tester,
            () =>
                engine.currentSnapshot.rate == 2 &&
                find.text('长按倍速 2.0x').evaluate().isNotEmpty,
          );
          expect(find.text('长按倍速 2.0x'), findsOneWidget);
          if (cancel) {
            await gesture.cancel();
          } else {
            await gesture.up();
          }
          await _until(
            tester,
            () =>
                engine.currentSnapshot.rate == 1.5 &&
                find.textContaining('长按倍速').evaluate().isEmpty,
          );
          expect(find.textContaining('长按倍速'), findsNothing);
          expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.generation, generation);
          expect(
            (engine.currentSnapshot.position - position).abs(),
            lessThan(const Duration(milliseconds: 250)),
          );
        }

        await touchHold(cancel: false);
        await touchHold(cancel: true);

        await session.seek(const Duration(seconds: 5));
        await _until(
          tester,
          () =>
              (engine.currentSnapshot.position - const Duration(seconds: 5))
                  .abs() <
              const Duration(milliseconds: 250),
        );
        session.danmaku.replaceEvents(const [
          DanmakuEvent(
            id: 'warmup',
            at: Duration.zero,
            text: 'warmup',
            mode: DanmakuMode.top,
          ),
          DanmakuEvent(
            id: 'dropped',
            at: Duration(seconds: 1),
            text: 'dropped',
          ),
          DanmakuEvent(
            id: 'visible',
            at: Duration(seconds: 4),
            text: 'visible',
          ),
          DanmakuEvent(id: 'future', at: Duration(seconds: 10), text: 'future'),
        ]);
        session.danmaku.seekConfirmed(Duration.zero);
        // Animation age uses elapsed playing time, not paused media corrections.
        // Feed sub-700ms clock samples, then freeze at the actual paused source.
        for (var halfSecond = 0; halfSecond <= 10; halfSecond++) {
          danmakuNow = Duration(milliseconds: halfSecond * 500);
          session.danmaku.sync(
            confirmedPosition: danmakuNow,
            playing: true,
            buffering: false,
            seeking: false,
            rate: 1,
          );
          session.danmaku.frame();
        }
        session.danmaku.sync(
          confirmedPosition: engine.currentSnapshot.position,
          playing: false,
          buffering: false,
          seeking: false,
          rate: 1,
        );
        final pendingDanmaku = session.danmaku.pendingCount;
        final droppedDanmaku = session.danmaku.dropped;
        expect(pendingDanmaku, 1);
        expect(droppedDanmaku, 1);
        void expectDanmakuPreserved() {
          expect(session.danmaku.visibleCount, 1);
          expect(session.danmaku.pendingCount, pendingDanmaku);
          expect(session.danmaku.frame().single.event.id, 'visible');
          expect(session.danmaku.dropped, droppedDanmaku);
          expect(find.byType(DanmakuOverlay), findsOneWidget);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
        }

        expectDanmakuPreserved();

        for (var cycle = 0; cycle < 6; cycle++) {
          if (cycle.isEven) {
            await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          } else {
            await tester.tap(findMaterialTooltip('全屏（F）'));
          }
          await _until(
            tester,
            () =>
                window.isFullScreen &&
                findMaterialTooltip('退出全屏（Esc）').evaluate().length == 1,
          );
          expect(findMaterialTooltip('退出全屏（Esc）'), findsOneWidget);
          if (cycle == 0) {
            await touchHold(cancel: false);
            await touchHold(cancel: true);
          }
          expectDanmakuPreserved();
          expect(engine.currentSnapshot.generation, generation);
          expect(tester.takeException(), isNull);

          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await _until(
            tester,
            () =>
                !window.isFullScreen &&
                findMaterialTooltip('全屏（F）').evaluate().length == 1,
          );
          expect(findMaterialTooltip('全屏（F）'), findsOneWidget);
          expectDanmakuPreserved();
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.inspectDiagnostics().generation, generation);
          expect(tester.takeException(), isNull);
        }
        Future<void> doubleClickSurface() async {
          final point =
              tester.getTopLeft(surfaceTarget) + const Offset(130, 70);
          await tester.tapAt(point, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tapAt(point, kind: PointerDeviceKind.mouse);
        }

        for (final visible in [true, false]) {
          final controls = find.byKey(const ValueKey('player-controls'));
          if (!visible) {
            await tester.tapAt(
              tester.getTopLeft(surfaceTarget) + const Offset(130, 70),
              kind: PointerDeviceKind.mouse,
            );
            await _until(tester, () => controls.evaluate().isEmpty);
          }
          final expectedControls = visible ? findsOneWidget : findsNothing;
          expect(controls, expectedControls);
          await doubleClickSurface();
          await _until(
            tester,
            () => window.isFullScreen && surfaceTarget.evaluate().length == 1,
          );
          await _until(tester, () => controls.evaluate().isNotEmpty == visible);
          expect(controls, expectedControls);
          expectDanmakuPreserved();
          await doubleClickSurface();
          await _until(
            tester,
            () => !window.isFullScreen && surfaceTarget.evaluate().length == 1,
          );
          await _until(tester, () => controls.evaluate().isNotEmpty == visible);
          expect(controls, expectedControls);
          expectDanmakuPreserved();
          expect(find.byType(VideoSurface), findsOneWidget);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(tester.takeException(), isNull);
        }
        expect(window.isFullScreen, isFalse);
      } finally {
        await window.setFullScreen(false);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 100));
        await session.close();
        semantics.dispose();
        panelWidth.dispose();
      }
    },
  );
  testWidgets(
    'Windows workspace continues hidden playback and retains video checkpoints',
    (tester) async {
      initializePlayerBackend();
      final fixturePath = Platform.environment['BILI_TEST_MEDIA_DIR'];
      expect(fixturePath, isNotNull);
      final window = WindowService();
      await window.initialize();
      // This test clicks multiple desktop tabs. They need to be visible at
      // the same time even when the last saved main window was phone-sized.
      final main = NativePlaybackWindow(0);
      if (!main.isMaximized &&
          main.outerSize.width / tester.view.devicePixelRatio < 1000) {
        main.maximize();
        addTearDown(() async {
          main.restore();
          // Let the runner's 250 ms geometry save finish before test exit.
          await Future<void>.delayed(const Duration(milliseconds: 350));
        });
        await _until(tester, () => main.isMaximized);
      }
      final engine = MediaKitEngine();
      final session = PlaybackSession(
        engine: engine,
        repository: _FakePlaybackRepository(
          File('$fixturePath/video.mp4').uri,
          File('$fixturePath/audio.m4a').uri,
        ),
        progress: _NoopProgressStore(),
        accountScope: () => 'guest',
      );
      const part = VideoPart(
        cid: 'workspace-fixture',
        page: 1,
        title: '本地分轨',
        duration: Duration(seconds: 12),
      );
      const detail = VideoDetail(
        summary: VideoSummary(
          id: VideoId('BV1abc123456'),
          title: '工作区本地视频',
          coverUrl: '',
          author: 'fixture',
          duration: Duration(seconds: 12),
        ),
        description: '',
        parts: [part],
      );
      final navigationMode = ValueNotifier(
        WorkspaceNavigationMode.multipleTabs,
      );
      final router = GoRouter(
        observers: [],
        routes: [
          ShellRoute(
            observers: [],
            builder: (context, state, child) => ValueListenableBuilder(
              valueListenable: navigationMode,
              builder: (context, mode, _) => BiliAppShell(
                navigationMode: mode,
                onWindowTitleChanged: window.setTitle,
                onActivateBrowser: () => unawaited(window.activate()),
                playbackWindowBuilder:
                    (
                      context, {
                      required child,
                      required playback,
                      required playbackTitle,
                      required keepPlaybackMounted,
                      required activationToken,
                      required onClose,
                      required onBack,
                      required onHome,
                      required onError,
                    }) => DesktopPlaybackWindow(
                      title: playbackTitle,
                      keepPlaybackMounted: keepPlaybackMounted,
                      activationToken: activationToken,
                      onCloseRequested: onClose,
                      onError: onError,
                      playback: playback == null
                          ? null
                          : WorkspacePlaybackWindow(
                              title: playbackTitle,
                              theme: BiliTheme.light(),
                              shortcuts: const AppSettings.defaults().shortcuts,
                              onBack: onBack,
                              onHome: onHome,
                              onClose: onClose,
                              onActivateBrowser: () =>
                                  unawaited(window.activate()),
                              child: playback,
                            ),
                      child: child,
                    ),
                location: state.uri.toString(),
                windowControlsBuilder: (_) => const DesktopWindowControls(),
                dragRegionBuilder: (_, child) =>
                    DesktopDragRegion(child: child),
                pageBuilder: (context, tab) {
                  if (!tab.isVideo) return const Center(child: Text('本地工作区首页'));
                  WorkspacePageNavigation.maybeOf(context)?.updateMediaTitle
                      ?.call(detail.summary.title);
                  return Row(
                    children: [
                      Expanded(
                        child: Center(
                          child: SizedBox(
                            width: 640,
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: Builder(
                                builder: (context) => PlaybackPanel(
                                  detail: VideoDetail(
                                    summary: VideoSummary(
                                      id: VideoId(
                                        tab.location.pathSegments.last,
                                      ),
                                      title: detail.summary.title,
                                      coverUrl: '',
                                      author: 'fixture',
                                      duration: part.duration,
                                    ),
                                    description: '',
                                    parts: [part],
                                  ),
                                  part: part,
                                  settings: AppSettings(
                                    navigationMode: mode,
                                    danmakuEnabled: false,
                                  ),
                                  onToggleComments: () {},
                                  window:
                                      WindowServiceScope.maybeOf(context) ??
                                      window,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      TextButton(onPressed: () {}, child: const Text('推荐视频测试')),
                    ],
                  );
                },
                child: child,
              ),
            ),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox()),
              GoRoute(
                path: '/video/:bvid',
                builder: (_, _) => const SizedBox(),
              ),
            ],
          ),
        ],
      );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackSessionProvider.overrideWithValue(session)],
            child: InputTestApp.router(
              builder: AppNoticeHost.builder,
              theme: BiliTheme.light(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pump();
        router.go('/video/BV1abc123456');
        await _until(
          tester,
          () =>
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio &&
              engine.currentSnapshot.position >
                  const Duration(milliseconds: 300),
        );
        await session.setVolume(0);
        final generation = engine.currentSnapshot.generation;
        await session.pause();
        final sidebarFocus = Focus.of(tester.element(find.text('推荐视频测试')));
        sidebarFocus.requestFocus();
        await _until(tester, () => sidebarFocus.hasPrimaryFocus);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _until(tester, () => engine.currentSnapshot.rate == 1.25);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await _until(tester, () => engine.currentSnapshot.volume == 5);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _until(tester, () => engine.currentSnapshot.volume == 0);
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await _until(tester, () => engine.currentSnapshot.rate == 1);
        expect(sidebarFocus.hasPrimaryFocus, isTrue);
        await session.togglePlaying();
        await session.seek(const Duration(milliseconds: 1700));
        await session.setRate(1.5);
        expect(find.byType(PlaybackPanel), findsOneWidget);
        expect(await windowManager.getTitle(), '工作区本地视频 - BiliSail');
        final beforeHiding = engine.currentSnapshot.position;
        await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
        await _until(
          tester,
          () =>
              engine.currentSnapshot.phase == PlaybackPhase.playing &&
              engine.currentSnapshot.position >
                  beforeHiding + const Duration(milliseconds: 400),
        );
        final retainedPosition = engine.currentSnapshot.position;
        expect(await windowManager.getTitle(), '首页 - BiliSail');
        expect(
          retainedPosition,
          greaterThanOrEqualTo(const Duration(milliseconds: 1700)),
        );
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsOneWidget);
        expect(find.byType(VideoSurface, skipOffstage: false), findsNothing);
        expect(engine.currentSnapshot.generation, generation);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump(const Duration(milliseconds: 200));
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.volume, 0);
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
        await _until(
          tester,
          () =>
              engine.currentSnapshot.phase == PlaybackPhase.playing &&
              find
                      .byType(VideoSurface, skipOffstage: false)
                      .evaluate()
                      .length ==
                  1,
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(
          engine.currentSnapshot.position,
          greaterThanOrEqualTo(retainedPosition),
        );
        expect(engine.currentSnapshot.rate, 1.5);
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);

        await session.seek(const Duration(milliseconds: 1700));
        await session.pause();
        router.go('/video/BV1abc654321');
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc654321' &&
              engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await session.seek(const Duration(milliseconds: 4000));
        expect(
          find.byType(PlaybackPanel, skipOffstage: false),
          findsNWidgets(2),
        );
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc123456' &&
              engine.currentSnapshot.phase == PlaybackPhase.paused &&
              !session.isResolving,
        );
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          closeTo(1700, 150),
        );
        expect(engine.currentSnapshot.rate, 1.5);
        await tester.tap(
          find.byKey(const ValueKey('close-workspace-tab-tab-2')),
        );
        await tester.pump();
        expect(session.detail?.summary.id.value, 'BV1abc123456');
        expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsOneWidget);
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);

        await session.togglePlaying();
        await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
        await tester.pump();
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        expect(find.byType(VideoSurface, skipOffstage: false), findsNothing);
        await tester.tap(
          find.byKey(const ValueKey('close-workspace-tab-tab-1')),
        );
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.idle,
        );
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsNothing);
        expect(find.text('本地工作区首页'), findsOneWidget);

        navigationMode.value = WorkspaceNavigationMode.multipleTabs;
        router.go('/video/BV1abc123456');
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await session.setVolume(0);
        await session.seek(const Duration(milliseconds: 1700));
        await session.setRate(1.5);
        await session.pause();
        final retainedPanel = tester.state(find.byType(PlaybackPanel));
        final retainedGeneration = engine.currentSnapshot.generation;
        final mainViewCount = PlatformDispatcher.instance.views.length;
        final mainViewId = PlatformDispatcher.instance.implicitView!.viewId;
        bool panelPresented({required bool detached}) {
          final panels = find.byType(PlaybackPanel).evaluate();
          return panels.length == 1 &&
              (View.of(panels.single).viewId != mainViewId) == detached;
        }

        navigationMode.value = WorkspaceNavigationMode.dualTabs;
        await _until(
          tester,
          // Native view creation completes before the next frame reparents the
          // retained panel out of the adapter's temporary Offstage subtree.
          () =>
              PlatformDispatcher.instance.views.length == mainViewCount + 1 &&
              panelPresented(detached: true),
        );
        expect(tester.state(find.byType(PlaybackPanel)), same(retainedPanel));
        expect(engine.currentSnapshot.generation, retainedGeneration);
        await _until(
          tester,
          () =>
              find
                  .byType(VideoSurface, skipOffstage: false)
                  .evaluate()
                  .length ==
              1,
        );
        navigationMode.value = WorkspaceNavigationMode.multipleTabs;
        await _until(
          tester,
          () =>
              PlatformDispatcher.instance.views.length == mainViewCount &&
              panelPresented(detached: false) &&
              find.byType(VideoSurface).evaluate().length == 1,
        );
        expect(tester.state(find.byType(PlaybackPanel)), same(retainedPanel));
        expect(engine.currentSnapshot.generation, retainedGeneration);
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          closeTo(1700, 150),
        );
        expect(engine.currentSnapshot.rate, 1.5);
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsOneWidget);
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);
        debugPrint(
          'NATIVE_WORKSPACE_TRANSFER samePanel=true sameGeneration=true '
          'mainToDetachedToMain=true',
        );
        await tester.tap(
          find.byWidgetPredicate((widget) {
            final key = widget.key;
            return key is ValueKey<String> &&
                key.value.startsWith('close-workspace-tab-');
          }),
        );
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.idle,
        );
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsNothing);
        expect(find.text('本地工作区首页'), findsOneWidget);
        expect(tester.takeException(), isNull);

        navigationMode.value = WorkspaceNavigationMode.dualTabs;
        final primaryView = PlatformDispatcher.instance.implicitView;
        final viewCount = PlatformDispatcher.instance.views.length;
        router.go('/video/BV1abc123456');
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await session.setVolume(0);
        await session.seek(const Duration(milliseconds: 1700));
        await session.setRate(1.5);
        await session.pause();
        expect(PlatformDispatcher.instance.views.length, viewCount + 1);
        expect(find.text('本地工作区首页'), findsOneWidget);
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        final playbackView = View.of(
          tester.element(find.byType(PlaybackPanel)),
        );
        await tester.tapAt(
          tester.getTopLeft(
                find.byKey(const ValueKey('player-surface-tap-target')),
              ) +
              const Offset(130, 70),
          view: playbackView,
        );
        await _until(
          tester,
          () => findMaterialTooltip('全屏（F）').evaluate().isNotEmpty,
        );
        final nativeWindow = NativePlaybackWindow(playbackView.viewId);
        expect(nativeWindow.title, '工作区本地视频 - BiliSail');
        expect(await windowManager.getTitle(), '首页 - BiliSail');
        // Saved geometry can reopen this fixture maximized. Establish the
        // normal-window case explicitly before testing fullscreen restoration.
        nativeWindow.restore();
        await _until(tester, () => !nativeWindow.isMaximized);
        // SetWindowPos uses physical pixels; the minimum is in logical pixels.
        final requested =
            WindowSizePolicy.desktopConstraints.constrain(
              const Size(1000, 700) / playbackView.devicePixelRatio,
            ) *
            playbackView.devicePixelRatio;
        nativeWindow.resize(requested.width.ceil(), requested.height.ceil());
        await tester.pump(const Duration(milliseconds: 150));
        final userSize = nativeWindow.outerSize;
        expect(
          userSize,
          Size(requested.width.ceilToDouble(), requested.height.ceilToDouble()),
        );
        expect(playbackView.viewId, isNot(primaryView?.viewId));
        final playbackWindow = WindowServiceScope.maybeOf(
          tester.element(find.byType(PlaybackPanel)),
        );
        expect(playbackWindow, isNotNull);
        Future<void> verifyDetachedFullscreen({required bool maximized}) async {
          final generation = engine.currentSnapshot.generation;
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _until(
            tester,
            () =>
                playbackWindow!.isFullScreen &&
                find.byType(Dialog).evaluate().length == 1,
          );
          final fullscreen = tester.element(find.byType(Dialog));
          expect(View.of(fullscreen).viewId, playbackView.viewId);
          expect(
            tester.getRect(
              find.byKey(const ValueKey('player-surface-tap-target')),
            ),
            Offset.zero &
                (playbackView.physicalSize / playbackView.devicePixelRatio),
          );
          expect(nativeWindow.outerSize, playbackView.display.size);
          expect(engine.currentSnapshot.generation, generation);
          expect(find.byType(VideoSurface), findsOneWidget);
          await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
          await _until(tester, () => !playbackWindow!.isFullScreen);
          expect(nativeWindow.isMaximized, maximized);
        }

        await verifyDetachedFullscreen(maximized: false);
        router.go('/video/BV1abc654321');
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc654321' &&
              !session.isResolving,
        );
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsOneWidget);
        expect(nativeWindow.outerSize, userSize);
        nativeWindow.maximize();
        await tester.pump(const Duration(milliseconds: 200));
        expect(nativeWindow.isMaximized, isTrue);
        await verifyDetachedFullscreen(maximized: true);
        debugPrint(
          'NATIVE_DETACHED_FULLSCREEN: own view and complete viewport passed',
        );
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);
        await session.seek(const Duration(milliseconds: 4000));
        expect(
          View.of(tester.element(find.byType(PlaybackPanel))).viewId,
          playbackView.viewId,
        );
        // Main-window browsing leaves the second window and its session alive.
        router.go('/');
        await tester.pump();
        expect(find.byType(PlaybackPanel), findsOneWidget);
        expect(PlatformDispatcher.instance.views.length, viewCount + 1);
        nativeWindow.back();
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc123456' &&
              engine.currentSnapshot.phase == PlaybackPhase.paused &&
              !session.isResolving,
        );
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          closeTo(1700, 150),
        );
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.inspectDiagnostics().hasDecodedAudio, isTrue);
        expect(engine.inspectDiagnostics().hasDecodedVideo, isTrue);
        expect(nativeWindow.isMaximized, isTrue);
        nativeWindow.minimize();
        await tester.pump(const Duration(milliseconds: 100));
        expect(nativeWindow.isMinimized, isTrue);
        router.go('/video/BV1abc654321');
        await _until(
          tester,
          () =>
              !nativeWindow.isMinimized &&
              session.detail?.summary.id.value == 'BV1abc654321',
        );
        expect(nativeWindow.isMaximized, isTrue);
        nativeWindow.close();
        await _until(
          tester,
          () =>
              engine.currentSnapshot.phase == PlaybackPhase.idle &&
              find
                  .byType(PlaybackPanel, skipOffstage: false)
                  .evaluate()
                  .isEmpty &&
              PlatformDispatcher.instance.views.length == viewCount,
        );
        expect(find.text('本地工作区首页'), findsOneWidget);
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsNothing);
        expect(PlatformDispatcher.instance.views.length, viewCount);
        for (var reopen = 0; reopen < 2; reopen++) {
          router.go('/video/BV1abc123456');
          await _until(
            tester,
            () =>
                panelPresented(detached: true) &&
                !session.isResolving &&
                (engine.currentSnapshot.phase == PlaybackPhase.playing ||
                    engine.currentSnapshot.phase == PlaybackPhase.paused),
          );
          final reopenedView = View.of(
            tester.element(find.byType(PlaybackPanel)),
          );
          final reopenedWindow = NativePlaybackWindow(reopenedView.viewId);
          expect(reopenedView.viewId, isNot(playbackView.viewId));
          // The Dart view mounts before the engine's first-frame ShowWindow.
          // Native first-show tests separately reject any visible normal size.
          await _until(tester, () => reopenedWindow.isMaximized);
          expect(reopenedWindow.isMaximized, isTrue);
          expect(
            find.byType(VideoSurface, skipOffstage: false),
            findsOneWidget,
          );
          reopenedWindow.close();
          await _until(
            tester,
            () =>
                engine.currentSnapshot.phase == PlaybackPhase.idle &&
                PlatformDispatcher.instance.views.length == viewCount &&
                find
                    .byType(PlaybackPanel, skipOffstage: false)
                    .evaluate()
                    .isEmpty,
          );
        }
        debugPrint(
          'NATIVE_DUAL_WINDOWS oneSession=true twoViews=true reusedWindow=true restoredPosition=true restoredPause=true restoredRate=true preservesResize=true preservesMaximize=true nativeBack=true closeReturnsToBrowse=true maximizedReopenTwice=true',
        );
        expect(tester.takeException(), isNull);

        navigationMode.value = WorkspaceNavigationMode.singlePage;
        await tester.pump();
        router.go('/video/BV1abc111111');
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc111111' &&
              engine.currentSnapshot.phase == PlaybackPhase.playing,
        );
        await session.setVolume(0);
        await session.pause();
        await session.seek(const Duration(milliseconds: 2700));
        await session.setRate(1.5);
        final firstGeneration = session.sourceGeneration;
        router.go('/video/BV1abc222222');
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc222222' &&
              !session.isResolving &&
              engine.inspectDiagnostics().hasDecodedVideo,
        );
        expect(session.sourceGeneration, greaterThan(firstGeneration));
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsOneWidget);
        await tester.binding.handlePopRoute();
        await _until(
          tester,
          () =>
              session.detail?.summary.id.value == 'BV1abc111111' &&
              !session.isResolving &&
              !engine.currentSnapshot.desiredPlaying &&
              engine.inspectDiagnostics().hasDecodedVideo &&
              engine.inspectDiagnostics().hasDecodedAudio,
        );
        expect(
          engine.currentSnapshot.position.inMilliseconds,
          closeTo(2700, 150),
        );
        expect(engine.currentSnapshot.rate, 1.5);
        expect(find.byType(VideoSurface, skipOffstage: false), findsOneWidget);
        await tester.binding.handlePopRoute();
        await _until(
          tester,
          () => engine.currentSnapshot.phase == PlaybackPhase.idle,
        );
        expect(find.byType(PlaybackPanel, skipOffstage: false), findsNothing);
        expect(find.text('本地工作区首页'), findsOneWidget);
        debugPrint(
          'NATIVE_SINGLE_WORKSPACE restoredPosition=true restoredPause=true restoredRate=true',
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await session.close();
        router.dispose();
        navigationMode.dispose();
      }
    },
  );
}

final class _FakePlaybackRepository implements PlaybackRepository {
  const _FakePlaybackRepository(
    this.videoUri,
    this.audioUri, {
    this.lowVideo,
    this.cloudPosition,
  });
  final Duration? Function()? cloudPosition;
  final Uri videoUri;
  final Uri audioUri;
  final Uri? lowVideo;

  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => PlaybackMedia(
    cloudPosition: cloudPosition?.call(),
    video: PlaybackTrack(
      urls: [quality == 64 ? lowVideo ?? videoUri : videoUri],
      codec: 'avc1',
      bandwidth: 1000000,
    ),
    audio: PlaybackTrack(urls: [audioUri], codec: 'mp4a', bandwidth: 64000),
    quality: lowVideo == null ? 80 : quality,
    qualities: lowVideo == null ? const [80] : const [80, 64],
    duration: const Duration(seconds: 12),
    headers: const {},
  );

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async => const [];

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => const [];

  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) async => const [];
}

final class _FixtureHistory
    implements PlaybackHistoryRepository, PlaybackMetadataRepository {
  int reads = 0;
  int metadataReads = 0;
  bool failMetadata = false;
  final cloudReady = Completer<Duration>();
  final reports = <PlaybackHistoryRecord>[];
  @override
  Future<PlaybackMetadata> metadata(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  }) async {
    metadataReads++;
    if (failMetadata) {
      throw const AppFailure(AppFailureKind.network, 'offline');
    }
    return PlaybackMetadata(
      loginMid: '1',
      cloudPosition: await cloudReady.future,
      chapters: const [],
      subtitles: const [],
    );
  }

  @override
  Future<VideoStoryboard?> storyboard(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => null;

  @override
  Future<Duration?> read(
    PlaybackHistoryTarget target, {
    required String scope,
    required RequestCancellation cancellation,
  }) async {
    reads++;
    return null;
  }

  @override
  Future<void> report(
    PlaybackHistoryRecord record, {
    required String scope,
    required RequestCancellation cancellation,
  }) async => reports.add(record);
}

final class _FixtureProgress implements PlaybackProgressStore {
  Duration? position;
  @override
  Future<Duration?> read(String scope, VideoId video, String cid) async =>
      position;
  @override
  Future<void> write(
    String scope,
    VideoSummary video,
    VideoPart part,
    Duration position,
    Duration duration, {
    String? episodeId,
  }) async {
    this.position = position;
  }
}

final class _NoopProgressStore implements PlaybackProgressStore {
  @override
  Future<Duration> read(String scope, VideoId video, String cid) async =>
      Duration.zero;

  @override
  Future<void> write(
    String scope,
    VideoSummary video,
    VideoPart part,
    Duration position,
    Duration duration, {
    String? episodeId,
  }) async {}
}

Future<void> _until(
  WidgetTester tester,
  bool Function() condition, {
  DateTime? deadline,
  VoidCallback? onTimeout,
}) async {
  final expiresAt = deadline ?? DateTime.now().add(const Duration(seconds: 35));
  while (!condition() && DateTime.now().isBefore(expiresAt)) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (!condition()) onTimeout?.call();
  expect(
    condition(),
    isTrue,
    reason: 'Native playback did not reach the required decoded state',
  );
}
