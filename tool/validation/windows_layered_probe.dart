import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bili_player/bili_player.dart';
import 'package:bilisail/core/platform/detached_playback_window.dart';
import 'package:bilisail/core/presentation/bili_widgets_binding.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

// Uses the real application output and detached window with generated media.
// Never initializes accounts, persistent settings, network or automatic HDR.
Future<void> main() async {
  final binding = BiliWidgetsBinding.ensureInitialized();
  initializePlayerBackend();
  await windowManager.ensureInitialized();
  await windowManager.setSize(const Size(1100, 700));
  await windowManager.center();
  final env = Platform.environment;
  final label = env['BILI_GPU_LABEL'];
  final source = env['BILI_GPU_MEDIA'];
  if (label == null || source == null || !File(source).existsSync()) {
    throw ArgumentError('A local media file and label are required');
  }
  final mode = NativeVideoOutputMode.values.byName(
    env['BILI_LAYER_MODE'] ?? 'layeredGpu',
  );
  final seconds = int.parse(env['BILI_GPU_SECONDS'] ?? '10');
  final useFullscreen = env['BILI_LAYER_FULLSCREEN'] == '1';
  final file = File('build/validation/windows-gpu-playback-$label.jsonl');
  final engine = MediaKitEngine();
  const channel = MethodChannel('bilisail/hdr_video');
  final clock = Stopwatch()..start();
  final chat = DanmakuController(monotonicNow: () => clock.elapsed)
    ..configure(area: 0.75, speed: 1);
  final overlay = ValueNotifier(false);
  final fullscreen = ValueNotifier(false);
  final detached = ValueNotifier(false);
  final timings = <FrameTiming>[];
  void onTimings(List<FrameTiming> frames) => timings.addAll(frames);
  SchedulerBinding.instance.addTimingsCallback(onTimings);
  final sub = engine.snapshots.listen((snapshot) {
    chat.sync(
      confirmedPosition: snapshot.position,
      playing: snapshot.phase == PlaybackPhase.playing,
      buffering: snapshot.isBuffering,
      seeking: snapshot.isSeeking,
      rate: snapshot.rate,
    );
  });
  Widget video() => MaterialApp(
    home: Scaffold(
      body: Center(
        child: ValueListenableBuilder<bool>(
          valueListenable: fullscreen,
          builder: (_, expand, child) => SizedBox(
            width: expand ? double.infinity : 960,
            height: expand ? double.infinity : 540,
            child: child,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoSurface(engine: engine),
              // The fixture is white behind both swatches and at both edges.
              const Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox.square(
                      dimension: 40,
                      child: ColoredBox(color: Color(0x80000000)),
                    ),
                    SizedBox.square(
                      dimension: 40,
                      child: ColoredBox(color: Color(0xff0000ff)),
                    ),
                  ],
                ),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: overlay,
                builder: (_, show, _) => show
                    ? Opacity(
                        opacity: 0.8,
                        child: DanmakuOverlay(
                          controller: chat,
                          bottomInset: 48,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  Object? windowError;
  runApp(
    ValueListenableBuilder<bool>(
      valueListenable: detached,
      builder: (_, separate, _) => DesktopPlaybackWindow(
        playback: separate ? video() : null,
        onCloseRequested: () => detached.value = false,
        onError: (error) => windowError = error,
        child: separate ? const SizedBox.shrink() : video(),
      ),
    ),
  );
  await windowManager.show();
  await windowManager.setAlwaysOnTop(true);
  await windowManager.focus();
  await binding.waitUntilFirstFrameRasterized;
  Future<void> expand(bool value) async {
    if (!useFullscreen) return;
    await windowManager.setFullScreen(value);
    fullscreen.value = value;
    await binding.endOfFrame;
  }

  // A fixed sleep can expire while the desktop sampler is still reading
  // pixels. Hold paused geometry until the sampler confirms the whole chart.
  Future<void> waitForChart(String stage) async {
    if (env['BILI_LAYER_CHECK_CHART'] != '1') return;
    final confirmed = File('${file.path}.$stage.chart-ok');
    final timer = Stopwatch()..start();
    while (!await confirmed.exists()) {
      if (timer.elapsed >= const Duration(seconds: 8)) {
        throw StateError('No matching desktop chart in $stage');
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Future<void> record(String stage, {int? readyMs}) async {
    final snapshot = engine.currentSnapshot;
    final output = await engine.inspectNativeOutputConfiguration();
    final config = await engine.inspectNativePlaybackTiming(
      includeRateClocks: true,
    );
    final dec = await engine.inspectHardwareDecoder();
    final diag = engine.inspectDiagnostics();
    final stats = await channel.invokeListMethod<Object?>('windowsVideoStats');
    final frames = timings.toList();
    timings.clear();
    final data = {
      'stage': stage,
      'pid': pid,
      'timeUtc': DateTime.now().toUtc().toIso8601String(),
      'mode': mode.name,
      'views': binding.platformDispatcher.views.length,
      'dpr': binding.platformDispatcher.implicitView?.devicePixelRatio,
      'readyMs': ?readyMs,
      'positionMs': snapshot.position.inMilliseconds,
      'audioPts': config.audioPositionSeconds,
      'videoPts': config.videoPositionSeconds,
      'phase': snapshot.phase.name,
      'buffering': snapshot.isBuffering,
      'generation': snapshot.generation,
      'hwdec': dec,
      'audioDecoded': diag.hasDecodedAudio,
      'decodedWidth': diag.videoWidth,
      'decodedHeight': diag.videoHeight,
      'outputWidth': diag.outputWidth,
      'outputHeight': diag.outputHeight,
      'avsyncSeconds': config.avsyncSeconds,
      'frameDrops': config.frameDrops,
      'decoderDrops': config.decoderDrops,
      'uiUs': frames.map((f) => f.buildDuration.inMicroseconds).toList(),
      'rasterUs': frames.map((f) => f.rasterDuration.inMicroseconds).toList(),
      'visible': chat.visibleCount,
      'planes': stats,
      ...output,
    };
    await file.writeAsString('${jsonEncode(data)}\n', mode: FileMode.append);
    if (windowError != null ||
        output['textureCreated'] !=
            (mode == NativeVideoOutputMode.compatible) ||
        output['videoSync'] != 'audio' ||
        output['layeredSurface'] !=
            (mode != NativeVideoOutputMode.compatible) ||
        (stage == 'video' || stage == 'danmaku') &&
            (output['directVideo'] != (mode == NativeVideoOutputMode.layered) ||
                snapshot.phase != PlaybackPhase.playing ||
                snapshot.isBuffering ||
                dec != 'd3d11va')) {
      throw StateError('Unexpected output or playback state in $stage');
    }
  }

  Future<void> sample(String stage) async {
    await Future<void>.delayed(const Duration(seconds: 3));
    await record('$stage-warmup');
    for (var i = 0; i < seconds; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      await record(stage);
    }
  }

  Future<void> checkSourceChanges() async {
    final report = <Map<String, Object?>>[];
    final display = await channel.invokeMethod<String>('supported', {
      'view': binding.platformDispatcher.implicitView?.viewId,
    });
    final policy = MediaRequestPolicy();
    for (final name in [
      'video',
      'video_preview',
      'hdr10',
      'hlg',
      'p84',
      'video',
    ]) {
      final hdr = name != 'video' && name != 'video_preview';
      final old = engine.currentSnapshot.generation;
      await engine.open(
        DashPairSource(
          video: MediaTrack(
            uri: File('test/fixtures/media/$name.mp4').absolute.uri,
            requestPolicy: policy,
          ),
          audio: MediaTrack(
            uri: File('test/fixtures/media/audio.m4a').absolute.uri,
            requestPolicy: policy,
          ),
        ),
        OpenOptions(volume: 0, nativeVideoOutput: mode),
      );
      final output = await engine.inspectNativeOutputConfiguration();
      final diag = engine.inspectDiagnostics();
      final snapshot = engine.currentSnapshot;
      final planes = await channel.invokeListMethod<Object?>(
        'windowsVideoStats',
      );
      final native = !hdr || display == 'pq';
      if (snapshot.generation == old ||
          snapshot.phase != PlaybackPhase.paused ||
          !diag.hasDecodedAudio ||
          !diag.hasDecodedVideo ||
          (!hdr && diag.videoWidth != (name == 'video' ? 320 : 160)) ||
          (hdr && output['directVideo'] == true) ||
          output['nativeHdrSurface'] != (native && hdr) ||
          output['textureCreated'] != !native ||
          output['videoSync'] != 'audio' ||
          planes?.length != (native ? 1 : 0)) {
        throw StateError('Unexpected output on $name: $output, planes=$planes');
      }
      report.add({
        'source': name,
        'width': diag.videoWidth,
        'planes': planes,
        ...output,
      });
    }
    await File('build/validation/windows-layered-$label.switches.json')
        .writeAsString(jsonEncode(report));
  }

  try {
    final ready = Stopwatch()..start();
    await engine.open(
      ProgressiveSource(
        MediaTrack(
          uri: File(source).absolute.uri,
          requestPolicy: MediaRequestPolicy(),
        ),
      ),
      OpenOptions(volume: 0, nativeVideoOutput: mode),
    );
    final readiness = engine.videoOutput as VideoFrameReadiness;
    while (!readiness.frameReady.value && ready.elapsed.inSeconds < 10) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    if (!readiness.frameReady.value) throw StateError('No first frame');
    await record('first', readyMs: ready.elapsedMilliseconds);
    await waitForChart('first');
    await Future<void>.delayed(const Duration(milliseconds: 850));
    await expand(true);
    await engine.play();
    await sample('video');
    await engine.pause();
    await engine.seek(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await record('seek');
    final exporter = engine.videoOutput as VideoFrameExporter;
    final bytes = await exporter.exportFrame();
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Missing screenshot after paused seek');
    }
    await expand(false);
    await windowManager.setAlwaysOnTop(false);
    detached.value = true;
    await Future<void>.delayed(const Duration(seconds: 2));
    await record('detached');
    if (binding.platformDispatcher.views.length != 2) {
      throw StateError('Playback window did not open');
    }
    await waitForChart('detached');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    detached.value = false;
    await windowManager.setAlwaysOnTop(true);
    await Future<void>.delayed(const Duration(seconds: 2));
    await record('inline');
    if (binding.platformDispatcher.views.length != 1) {
      throw StateError('Playback window did not close');
    }
    await waitForChart('inline');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    chat.replaceEvents([
      for (var i = 0; i < (seconds + 10) * 20; i++)
        DanmakuEvent(
          id: '$i',
          at: Duration(milliseconds: i * 50),
          text: '本地弹幕测试 $i',
          fontSize: 25,
          mode: DanmakuMode.scroll,
        ),
    ], sorted: true);
    await expand(true);
    overlay.value = true;
    await engine.play();
    await sample('danmaku');
    await engine.pause();
    await expand(false);
    if (mode == NativeVideoOutputMode.layered) await checkSourceChanges();
  } on Object catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exitCode = 1;
  } finally {
    await sub.cancel();
    SchedulerBinding.instance.removeTimingsCallback(onTimings);
    runApp(const SizedBox.shrink());
    await binding.endOfFrame;
    overlay.dispose();
    fullscreen.dispose();
    detached.dispose();
    chat.dispose();
    await engine.dispose();
    final planes = await channel.invokeListMethod<Object?>('windowsVideoStats');
    if (planes == null || planes.isNotEmpty) exitCode = 1;
  }
  exit(exitCode);
}
