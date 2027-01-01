import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/app/shortcut_coordinator.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/core/presentation/bili_widgets_binding.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/bili_icons.dart';
import 'package:bilisail/shared/ui/player_picture.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/video_extras_repository.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'android_4k60_probe.dart' show Android4kRepository, Android4kProgress;

// Public, video-only Jellyfin test clips by Gnattu (CC BY-SA 4.0).
// The phone requests the original files via HTTPS. Only silent AAC uses
// the loopback test server. No login, history or saved settings.
Map<int, PlaybackMedia> _publicStreams(bool low) {
  const base = 'https://mirror.lzu.edu.cn/jellyfin/test-videos/';
  final audio = PlaybackTrack(
    urls: [Uri.parse('http://127.0.0.1:19875/silent.m4a')],
    codec: 'mp4a',
    bandwidth: 128000,
  );
  PlaybackMedia source(int q, String file, int mbps) => PlaybackMedia(
    video: PlaybackTrack(
      urls: [Uri.parse('$base$file')],
      codec: 'hvc1',
      bandwidth: mbps * 1000000,
    ),
    audio: audio,
    quality: q,
    qualities: const [125, 80],
    duration: const Duration(milliseconds: 29950),
    headers: const {},
  );
  return {
    125: low
        ? source(125, 'HDR/HDR10/HEVC/Test Jellyfin 1080p HEVC HDR10 5M.mp4', 5)
        : source(125, 'HDR/HDR10/HEVC/Test Jellyfin 4K HEVC HDR10 40M.mp4', 40),
    80: source(80, 'SDR/HEVC 8bit/Test Jellyfin 1080p HEVC 8bit 5M.mp4', 5),
  };
}

/// Default runs use local media only. Online runs retain inert progress,
/// synthetic comments and silent audio while using the CDN video byte stream.
Future<void> main() async {
  BiliWidgetsBinding.ensureInitialized();
  initializePlayerBackend();
  const base = String.fromEnvironment('LAYER_FILES');
  if (base.isEmpty || !Platform.isAndroid) {
    throw StateError('Missing local fixture directory');
  }
  final root = Directory(base);
  var errors = 0;
  FlutterError.onError = (details) {
    errors++;
    FlutterError.presentError(details);
  };
  final cases = await File('${root.path}/cases.txt').readAsLines();

  for (final line in cases.where((l) => l.isNotEmpty)) {
    final name = line.trim();
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(name)) {
      throw FormatException('Invalid case name');
    }
    final key = name.split('-').first;
    final online = key == 'online'
        ? _publicStreams(name.contains('low'))
        : null;
    final vision = key == 'p5' || key == 'p84';
    final hdr = const {
      'hdr10',
      'hlg',
      'pq4k',
      'hlg4k',
      'hdr10k',
      'chart',
      'hlgchart',
      'online',
      'longhdr',
    }.contains(key);
    final joc = name.contains('joc');
    final sdr = !vision && !hdr;
    final mode = name.contains('compat')
        ? AndroidVideoOutputPreference.renderedTexture
        : name.contains('texture')
        ? AndroidVideoOutputPreference.directTexture
        : AndroidVideoOutputPreference.layeredSurface;
    final duration =
        online?[125]?.duration ??
        Duration(
          seconds: key == 'longhdr'
              ? 660
              : sdr && !joc
              ? 120
              : 14,
        );
    final engine = MediaKitEngine(
      experimentalAndroidHdr: name.contains('-gpu')
          ? AndroidHdrExperiment.gpuNext
          : name.contains('-media3')
          ? AndroidHdrExperiment.media3
          : null,
    );
    final session = PlaybackSession(
      engine: engine,
      repository: Android4kRepository(
        key == 'longhdr'
            ? Uri.parse('http://127.0.0.1:19875/longhdr.mp4')
            : Uri.file('$base/${key == 'sdr' ? 'surface-video' : key}.mp4'),
        key == 'longhdr'
            ? Uri.parse('http://127.0.0.1:19875/silent.m4a')
            : Uri.file('$base/${joc ? 'joc' : 'surface-audio'}.m4a'),
        false,
        name.contains('clean') ? 0 : 12,
        codec: vision
            ? 'dvhe'
            : hdr
            ? 'hev1'
            : 'avc1',
        duration: duration,
        withSubtitles: true,
        representations: online ?? const {},
        audioCodec: joc ? 'ec-3' : 'mp4a',
        videoQuality: vision
            ? 126
            : hdr
            ? 125
            : 120,
      ),
      progress: Android4kProgress(),
      accountScope: () => 'guest',
    );
    final input = ShortcutCoordinator();
    final navigator = GlobalKey<NavigatorState>();
    final window = WindowService();
    final settings = const AppSettings.defaults().copyWith(
      autoPlay: true,
      preferredQuality: hdr ? 125 : 120,
      resumePlayback: false,
      continuousPlayback: false,
      defaultVolume: joc || vision ? 1 : 0,
      videoDecoding: name.contains('soft')
          ? VideoDecodingPreference.software
          : VideoDecodingPreference.automatic,
      danmakuEnabled: true,
      subtitlePreference: SubtitlePreference.preferNonAi,
      androidVideoOutput: mode,
    );
    final detail = VideoDetail(
      summary: VideoSummary(
        id: const VideoId('BV1abc123456'),
        title: '播放验证 · $name',
        coverUrl: '',
        author: 'BiliSail',
        duration: duration,
      ),
      description: 'Android 视频输出验证',
      parts: [
        VideoPart(cid: '123', page: 1, title: '测试样片', duration: duration),
      ],
    );
    Future<void> waitFor(bool Function() ok) async {
      final timer = Stopwatch()..start();
      while (!ok()) {
        if (timer.elapsed.inSeconds > 25 ||
            engine.currentSnapshot.phase == PlaybackPhase.failed) {
          throw StateError(
            'Playback ${engine.currentSnapshot.phase.name} ${session.error}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    }

    Future<void> mark(String phase) async {
      final info = await engine.inspectPlaybackInformation();
      final native = await engine.inspectNativeOutputConfiguration();
      final snapshot = engine.currentSnapshot;
      final timing = await engine.inspectNativePlaybackTiming();
      debugPrint(
        'LayerPage ${jsonEncode({'case': name, 'phase': phase, 'quality': session.media?.quality, 'decoderDrops': timing.decoderDrops, 'frameDrops': timing.frameDrops, 'avsync': timing.avsyncSeconds, 'state': snapshot.phase.name, 'ms': snapshot.position.inMilliseconds, 'durationMs': snapshot.duration.inMilliseconds, 'backend': info?.backend, 'vo': info?.videoOutput, 'decoder': info?.hardwareDecoder, 'video': info?.videoCodec, 'audio': info?.audioCodec, 'audioDecoder': info?.audioDecoder, 'atmos': info?.atmosSource, 'output': info?.audioOutputFormat, 'transfer': info?.transferFunction, 'layered': native['layeredSurface'], 'audioReady': info?.diagnostics?.hasDecodedAudio, 'videoReady': info?.diagnostics?.hasVideoOutput, 'errors': errors})}',
      );
    }

    try {
      debugPrint('LayerPage start $name');
      runApp(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_Guest.new),
            videoRepositoryProvider.overrideWithValue(_Videos(detail)),
            videoExtrasRepositoryProvider.overrideWithValue(_Extras()),
            playbackSessionProvider.overrideWithValue(session),
          ],
          child: MaterialApp(
            navigatorKey: navigator,
            theme: BiliTheme.light(),
            navigatorObservers: [input.routes],
            builder: (_, child) => AppInputHost<Object>(
              dispatcher: input,
              routes: input.routes,
              child: child ?? const SizedBox(),
            ),
            home: Scaffold(
              body: VideoScreen(
                id: detail.summary.id,
                playerBuilder: (_, item, part) => PlaybackPanel(
                  detail: item,
                  part: part,
                  settings: settings,
                  onToggleComments: () {},
                  window: window,
                ),
              ),
            ),
          ),
        ),
      );
      await waitFor(
        () =>
            engine.currentSnapshot.phase == PlaybackPhase.playing &&
            engine.currentSnapshot.position.inMilliseconds > 600,
      );
      await mark('playing');
      await Future<void>.delayed(const Duration(milliseconds: 1450));
      await session.pause();
      await session.seek(const Duration(seconds: 3));
      await waitFor(
        () =>
            engine.currentSnapshot.phase == PlaybackPhase.paused &&
            !engine.currentSnapshot.isSeeking &&
            (engine.currentSnapshot.position.inMilliseconds - 3000).abs() < 450,
      );
      await Future<void>.delayed(const Duration(milliseconds: 380));
      await mark('paused');
      Future<void> roundTrip(bool paused) async {
        for (final q in [80, 125]) {
          final before = engine.currentSnapshot.position;
          await session.changeQuality(q);
          await waitFor(
            () =>
                session.media?.quality == q &&
                engine.currentSnapshot.phase ==
                    (paused ? PlaybackPhase.paused : PlaybackPhase.playing) &&
                !engine.currentSnapshot.isSeeking,
          );
          await Future<void>.delayed(const Duration(milliseconds: 550));
          await mark('switch-$q');
          if ((engine.currentSnapshot.position - before).abs() >
              const Duration(seconds: 2)) {
            throw StateError('Position lost');
          }
        }
      }

      if (name.contains('switch')) await roundTrip(true);
      final output = engine.videoOutput;
      if (output is VideoFrameExporter) {
        final export = output as VideoFrameExporter;
        final bytes = export.canExportFrame.value
            ? await export.exportFrame()
            : null;
        if (bytes != null) {
          await File('$base/$name-frame.jpg').writeAsBytes(bytes);
        }
        debugPrint('LayerPage export $name ${bytes?.length}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 1250));
      if (_fullButton() == null) {
        final target = _find(
          (e) =>
              e.widget is Semantics &&
              (e.widget as Semantics).properties.label == '视频播放器',
        )?.widget;
        (target as Semantics?)?.properties.onTap?.call();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      _fullButton()?.onPressed?.call();
      await waitFor(() => window.isFullScreen);
      await Future<void>.delayed(const Duration(milliseconds: 1150));
      await mark('full');
      await Future<void>.delayed(const Duration(milliseconds: 1300));
      if (name.contains('zoom')) {
        final picture = _find((e) => e.widget is PlayerPicture)?.widget;
        if (picture is! PlayerPicture) throw StateError('No picture control');
        picture.controller.value = (
          scale: 1.5,
          offset: const Offset(-.25, -.25),
        );
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await mark('zoom');
        await Future<void>.delayed(const Duration(milliseconds: 1300));
        picture.controller.reset();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      await session.play();
      await waitFor(
        () => engine.currentSnapshot.position.inMilliseconds > 3900,
      );
      await mark('resumed');
      if (name.contains('switch')) await roundTrip(false);
      if (name.contains('soak')) {
        final elapsed = Stopwatch()..start();
        for (var i = 0; i <= 10; i++) {
          await Future<void>.delayed(Duration(minutes: i) - elapsed.elapsed);
          await mark('soak-$i');
          await Future<void>.delayed(const Duration(seconds: 7));
          await mark('sampled-$i');
        }
      }
      if (name.contains('bench')) {
        // Keep screenshots, export and navigation outside the measured interval.
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        await mark('measure');
        await Future<void>.delayed(const Duration(seconds: 7));
        await mark('measured');
      }
      if (name.contains('hold')) {
        await Future<void>.delayed(const Duration(seconds: 28));
      }
      await navigator.currentState?.maybePop();
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      await mark(window.isFullScreen ? 'still-full' : 'returned');
      await Future<void>.delayed(const Duration(milliseconds: 1150));
    } catch (error, stack) {
      debugPrint(
        'LayerPage failed $name ${error.runtimeType} ${stack.toString().split('\n').first}',
      );
    } finally {
      await session.close();
      runApp(const SizedBox.shrink());
      await Future<void>.delayed(const Duration(milliseconds: 750));
      input.dispose();
      debugPrint('LayerPage closed $name');
    }
  }
  debugPrint('LayerPage complete $errors');
}

IconButton? _fullButton() =>
    _find(
          (e) =>
              e.widget is IconButton &&
              (e.widget as IconButton).icon is Icon &&
              ((e.widget as IconButton).icon as Icon).icon ==
                  BiliIcons.fullscreen,
        )?.widget
        as IconButton?;

Element? _find(bool Function(Element) predicate) {
  Element? result;
  void visit(Element element) {
    if (result != null) return;
    if (predicate(element)) {
      result = element;
      return;
    }
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);
  return result;
}

final class _Guest extends AuthController {
  @override
  AuthState build() => const AuthState();
}

final class _Videos implements VideoRepository {
  _Videos(this.detail);
  final VideoDetail detail;
  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async => detail;
}

final class _Extras implements VideoExtrasRepository {
  @override
  Future<List<String>> loadTags(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<List<VideoSummary>> loadRelated(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<VideoCommentsPage> loadComments(
    VideoId id, {
    required int page,
    required RequestCancellation cancellation,
  }) async => const VideoCommentsPage(comments: [], hasMore: false);
}
