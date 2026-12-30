import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming;

import 'package:bili_player/bili_player.dart';
import 'package:flutter/widgets.dart';

int _cpuTicks() {
  final stat = File('/proc/self/stat').readAsStringSync();
  // Fields 14 and 15. The process name (field 2) can contain spaces.
  final fields = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
  return int.parse(fields[11]) + int.parse(fields[12]);
}

double? _delta(double? before, double? after) =>
    before == null || after == null ? null : after - before;

int? _drops(int? before, int? after) =>
    before == null || after == null ? null : after - before;

Future<void> _measure(
  MediaKitEngine engine,
  DashPairSource source,
  NativeVideoOutputMode mode, {
  required bool wayland,
  required bool physical,
  required int tickRate,
}) async {
  final expectLayer = wayland && mode != NativeVideoOutputMode.compatible;
  final requireDirect =
      physical &&
      Platform.environment['BILISAIL_REQUIRE_DMABUF'] == '1' &&
      mode == NativeVideoOutputMode.layered;
  await engine.open(source, OpenOptions(nativeVideoOutput: mode));
  await engine.seek(const Duration(milliseconds: 750));
  await engine.play();
  Map<String, Object?> config = {};
  for (var i = 0; i < 80; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    config = await engine.inspectNativeOutputConfiguration();
    if (config['layeredSurface'] == expectLayer &&
        (!requireDirect || config['directVideo'] == true) &&
        engine.currentSnapshot.position >= const Duration(milliseconds: 1500)) {
      break;
    }
  }
  final info = await engine.inspectPlaybackInformation();
  final direct = config['directVideo'] == true;
  if (config['layeredSurface'] != expectLayer ||
      config['nativeHdrSurface'] == true ||
      (expectLayer && config['videoOutput'] != 'gpu-next') ||
      (requireDirect && !direct) ||
      (direct &&
          (!expectLayer ||
              mode != NativeVideoOutputMode.layered ||
              info?.hardwareDecoder != 'vaapi' ||
              config['targetTransfer'] != 'bt.1886')) ||
      (expectLayer && !direct && config['targetTransfer'] != 'srgb') ||
      info?.colorMatrix != 'bt.709' ||
      info?.colorPrimaries != 'bt.709') {
    throw StateError(
      'SDR ${mode.name} $config decoder=${info?.hardwareDecoder} '
      'matrix=${info?.colorMatrix} primaries=${info?.colorPrimaries}',
    );
  }

  final raster = <int>[];
  void timings(List<FrameTiming> frames) {
    raster.addAll(frames.map((frame) => frame.rasterDuration.inMicroseconds));
  }

  final before = await engine.inspectNativePlaybackTiming(
    includeRateClocks: true,
  );
  final ticks = _cpuTicks();
  final watch = Stopwatch()..start();
  final avsync = <double>[];
  WidgetsBinding.instance.addTimingsCallback(timings);
  try {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final sample = await engine.inspectNativePlaybackTiming();
      if (sample.avsyncSeconds case final double value) avsync.add(value.abs());
    }
  } finally {
    WidgetsBinding.instance.removeTimingsCallback(timings);
  }
  final elapsed = watch.elapsedMicroseconds / 1e6;
  final cpu = (_cpuTicks() - ticks) / tickRate;
  final after = await engine.inspectNativePlaybackTiming(
    includeRateClocks: true,
  );
  final finalConfig = await engine.inspectNativeOutputConfiguration();
  final audio = _delta(before.audioPositionSeconds, after.audioPositionSeconds);
  final video = _delta(before.videoPositionSeconds, after.videoPositionSeconds);
  avsync.sort();
  raster.sort();
  final result = {
    'mode': mode.name,
    'backend': Platform.environment['GDK_BACKEND'],
    'physical': physical,
    'decoder': info?.hardwareDecoder,
    'vo': config['videoOutput'],
    'layered': config['layeredSurface'],
    'direct': direct,
    'directAtEnd': finalConfig['directVideo'],
    'wallSeconds': elapsed,
    'audioSeconds': audio,
    'videoSeconds': video,
    'processCpuPercent': cpu / elapsed * 100,
    'rssMiB': ProcessInfo.currentRss / (1024 * 1024),
    'flutterFrames': raster.length,
    'rasterP95us': raster.isEmpty
        ? null
        : raster[(raster.length * .95).ceil() - 1],
    'maxAbsAvsyncMs': avsync.isEmpty ? null : avsync.last * 1000,
    'outputDrops': _drops(before.frameDrops, after.frameDrops),
    'decoderDrops': _drops(before.decoderDrops, after.decoderDrops),
  };
  stdout.writeln('LINUX_LAYER ${jsonEncode(result)}');
  if (audio == null ||
      video == null ||
      audio < elapsed * .7 ||
      video < elapsed * .7 ||
      (audio - video).abs() > .5 ||
      config['layeredSurface'] != finalConfig['layeredSurface'] ||
      (requireDirect && finalConfig['directVideo'] != true)) {
    throw StateError('SDR progress or presentation failed: $result');
  }
  await engine.pause();
  await engine.seek(const Duration(milliseconds: 250));
  for (var i = 0; i < 60; i++) {
    final clock = await engine.inspectNativePlaybackTiming(
      includeRateClocks: true,
    );
    final position = clock.videoPositionSeconds;
    if (!engine.currentSnapshot.desiredPlaying &&
        position != null &&
        (position - .25).abs() < .1) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  throw StateError('Paused backward seek failed for ${mode.name}');
}

/// Runs the production GTK host, VideoSurface and playback session together.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initializePlayerBackend();
  final engine = MediaKitEngine();
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 640,
          height: 360,
          child: VideoSurface(engine: engine),
        ),
      ),
    ),
  );
  await WidgetsBinding.instance.endOfFrame;
  final physical = Platform.environment['BILISAIL_REQUIRE_HDR_HDMI'] == '1';
  var success = false;
  try {
    final fixtures = Directory(
      Platform.environment['BILISAIL_MEDIA_FIXTURES']!,
    );
    MediaTrack track(String filename, {bool hdr = false, bool dolby = false}) =>
        MediaTrack(
          uri: fixtures.uri.resolve(filename),
          requestPolicy: MediaRequestPolicy(),
          isHdr: hdr,
          isDolbyVision: dolby,
        );
    final wayland = Platform.environment['GDK_BACKEND'] == 'wayland';
    final ticks = await Process.run('getconf', ['CLK_TCK']);
    final tickRate = int.parse(ticks.stdout.toString().trim());
    final sdr = DashPairSource(
      video: track('bt709.mp4'),
      audio: track('audio.m4a'),
    );
    final modes = NativeVideoOutputMode.values;
    for (final mode in wayland ? [...modes, ...modes.reversed] : modes) {
      await _measure(
        engine,
        sdr,
        mode,
        wayland: wayland,
        physical: physical,
        tickRate: tickRate,
      );
    }
    for (final sample in ['p5-joc', 'p84', 'hdr10', 'hlg']) {
      final dolby = sample == 'p5-joc' || sample == 'p84';
      final video = track('$sample.mp4', hdr: true, dolby: dolby);
      final source = sample == 'p5-joc'
          ? ProgressiveSource(video)
          : DashPairSource(video: video, audio: track('audio.m4a'));
      await engine.open(
        source,
        const OpenOptions(nativeVideoOutput: NativeVideoOutputMode.layered),
      );
      await engine.seek(const Duration(milliseconds: 750));
      Map<String, Object?> config = {};
      PlayerPlaybackInformation? info;
      var ready = false;
      for (var i = 0; i < 100; i++) {
        config = await engine.inspectNativeOutputConfiguration();
        info = await engine.inspectPlaybackInformation();
        final frame = config['dolbyFrame'] as String?;
        final pts = frame == null
            ? null
            : double.tryParse(frame.split('/').first);
        final hasRpu =
            pts != null &&
            (pts - .75).abs() < .06 &&
            config['videoOutputMatrix'] == 'dolbyvision';
        final hdr = config['nativeHdrSurface'] == true;
        final hdmi = info?.audioOutputFormat == 'spdif-eac3';
        final hardware = await engine.inspectHardwareDecoder();
        ready =
            info != null &&
            config['directVideo'] == false &&
            (!dolby || hasRpu) &&
            (!physical ||
                (hdr &&
                    config['videoOutput'] == 'gpu-next' &&
                    {'pq', 'hlg'}.contains(config['targetTransfer']) &&
                    hardware != null &&
                    hardware.isNotEmpty &&
                    hardware != 'no')) &&
            (physical || !hdr) &&
            (sample != 'p5-joc' || (info.atmosSource && hdmi == physical));
        if (ready) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      if (!ready || engine.currentSnapshot.desiredPlaying) {
        throw StateError(
          '$sample: $config, decoder=${info?.hardwareDecoder}, '
          'Atmos=${info?.atmosSource}, AO format=${info?.audioOutputFormat}',
        );
      }
      stdout.writeln(
        'LINUX_MEDIA $sample $config decoder=${info?.hardwareDecoder} '
        'audio=${info?.audioOutputFormat}',
      );
      await engine.play();
      final initial = engine.currentSnapshot.position;
      for (
        var i = 0;
        i < 60 && engine.currentSnapshot.position <= initial;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      if (engine.currentSnapshot.position <= initial) {
        throw StateError('Clock stalled');
      }
      await engine.pause();
    }
    success = true;
  } catch (error, stack) {
    stderr.writeln('$error\n$stack');
  } finally {
    await engine.dispose().timeout(const Duration(seconds: 15));
  }
  exit(success ? 0 : 1);
}
