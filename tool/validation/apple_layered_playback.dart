import 'dart:convert';
import 'dart:io';
import 'dart:ui' show FrameTiming, instantiateImageCodec;

import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _channel = MethodChannel('bilisail/hdr_video');

// simctl captures stdout and stderr. Flutter's debug log can instead go only
// to a VM service without an attached debugger.
void reportAppleOutputErrors() {
  final previous = debugPrint;
  debugPrint = (message, {wrapWidth}) {
    if (message?.startsWith('HDR output unavailable') == true ||
        message?.startsWith('Could not refresh HDR display') == true) {
      stderr.writeln('APPLE_OUTPUT $message');
    } else {
      previous(message, wrapWidth: wrapWidth);
    }
  };
}

Future<void> checkAppleHost(int view) async {
  final transfer = await _channel.invokeMethod<String>('supported', {
    'view': view,
    'layered': true,
    'transfer': 'srgb',
  });
  stdout.writeln('APPLE_HOST view=$view display=$transfer');
  if (transfer != 'srgb') throw StateError('Missing Apple SDR display');
  final id = await _channel.invokeMethod<int>('create', {
    'view': view,
    'layered': true,
    'transfer': transfer,
    'width': 320,
    'height': 180,
  });
  if (id == null) throw StateError('Cannot create Apple video plane');
  try {
    for (final owner in [1, 2]) {
      final ok = await _channel.invokeMethod<bool>('place', {
        'id': id,
        'view': view,
        'owner': owner,
        'x': 0,
        'y': 0,
        'width': 320 * owner,
        'height': 180 * owner,
      });
      if (ok != true) throw StateError('Cannot place video plane $owner');
    }
    for (final owner in [2, 1]) {
      await _channel.invokeMethod<void>('hide', {'id': id, 'owner': owner});
      final attached = await _channel.invokeMethod<bool>('attached', id);
      if (attached != (owner == 2)) {
        throw StateError('Incorrect handoff $owner');
      }
    }
    stdout.writeln('APPLE_HOST placement and handoff passed');
  } finally {
    await _channel.invokeMethod<void>('release', id);
  }
}

/// Run the same local file forwards and in reverse order to expose warm-cache
/// effects. Keep the viewport stationary while collecting process/VO counters.
Future<bool> verifyAppleLayers(
  MediaKitEngine engine,
  Uri fixture,
  ValueNotifier<Size> viewport,
  ValueNotifier<bool> marker, {
  int fps = 60,
}) async {
  final http = HttpClient()..connectionTimeout = const Duration(seconds: 5);
  final temp = await Directory.systemTemp.createTemp('bilisail-layered-');
  final inline = viewport.value;
  var compositesPassed = true;
  try {
    final response = await (await http.getUrl(fixture)).close();
    if (response.statusCode != 200) {
      throw StateError('Layer fixture HTTP ${response.statusCode}');
    }
    final file = File('${temp.path}/layered.mp4');
    await response.pipe(file.openWrite()).timeout(const Duration(seconds: 40));
    final source = ProgressiveSource(
      MediaTrack(uri: file.uri, requestPolicy: MediaRequestPolicy()),
    );
    const modes = NativeVideoOutputMode.values;
    final captured = <NativeVideoOutputMode>{};
    final passes = fps == 60
        ? [modes, modes.reversed]
        : [
            const [NativeVideoOutputMode.layered],
          ];
    for (final pass in passes) {
      for (final mode in pass) {
        viewport.value = inline;
        final open = Stopwatch()..start();
        await engine.open(
          source,
          OpenOptions(play: false, volume: 0, nativeVideoOutput: mode),
        );
        open.stop();
        final config = await engine.inspectNativeOutputConfiguration();
        var direct = config['directVideo'] == true;
        final layered = mode != NativeVideoOutputMode.compatible;
        var decoder = await engine.inspectHardwareDecoder();
        var driver = config['videoOutput'];
        if (config['layeredSurface'] != layered ||
            (direct &&
                (mode != NativeVideoOutputMode.layered ||
                    decoder != 'videotoolbox' ||
                    driver != 'apple-samplebuffer')) ||
            (layered && !direct && driver != 'gpu-next')) {
          throw StateError('Unexpected SDR output for $mode: $config');
        }
        if (mode == NativeVideoOutputMode.layered && !direct) {
          stdout.writeln('APPLE_DIRECT_FALLBACK fps=$fps at=open $config');
          if (const bool.fromEnvironment('APPLE_REQUIRE_DIRECT')) {
            throw StateError('Expected direct VideoToolbox presentation');
          }
        }
        viewport.value = Size.infinite;
        await WidgetsBinding.instance.endOfFrame;
        await engine.seek(const Duration(seconds: 1));
        if (engine.currentSnapshot.desiredPlaying) {
          throw StateError('Paused resize resumed playback');
        }
        final pressure = (await _readCounters())['pressureFallbacks'];
        await engine.play();
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!await _measure(
          engine,
          mode,
          decoder,
          driver,
          open.elapsedMilliseconds,
          fps,
        )) {
          // Never combine an overloaded direct renderer and a newly opened
          // GPU renderer in the same CPU, timing or drop-count interval.
          if (!direct || const bool.fromEnvironment('APPLE_REQUIRE_DIRECT')) {
            throw StateError('Unexpected output transition from $driver');
          }
          final fallback = await _waitForMetal(engine);
          direct = false;
          driver = fallback['videoOutput'];
          decoder = await engine.inspectHardwareDecoder();
          final overloaded =
              (await _readCounters())['pressureFallbacks'] != pressure;
          stdout.writeln(
            'APPLE_DIRECT_FALLBACK fps=$fps at=play pressure=$overloaded $fallback',
          );
          if (!engine.currentSnapshot.desiredPlaying ||
              !engine.inspectDiagnostics().hasDecodedAudio) {
            throw StateError(
              'The direct renderer handoff interrupted playback',
            );
          }
          await engine.seek(const Duration(seconds: 1));
          await Future<void>.delayed(const Duration(milliseconds: 900));
          if (!await _measure(
            engine,
            mode,
            decoder,
            driver,
            open.elapsedMilliseconds,
            fps,
            afterHandoff: true,
          )) {
            throw StateError('Unstable output after Metal handoff');
          }
        }
        await engine.pause();
        final firstPass = captured.add(mode);
        if (Platform.isIOS &&
            const bool.fromEnvironment('APPLE_SIMULATOR_CAPTURE') &&
            firstPass) {
          marker.value = true;
          await WidgetsBinding.instance.endOfFrame;
          await Future<void>.delayed(const Duration(milliseconds: 250));
          final uri = fixture.resolve(
            'capture/${mode.name}${fps == 60 ? '' : fps}',
          );
          final capture = await (await http.postUrl(uri))
              .close()
              .timeout(const Duration(seconds: 60));
          await capture.drain<void>();
          marker.value = false;
          if (capture.statusCode != 204) {
            compositesPassed = false;
            stderr.writeln('APPLE_LAYER_COMPOSITE_FAILED $mode fps=$fps');
          } else {
            stdout.writeln('APPLE_LAYER_COMPOSITE $mode fps=$fps');
          }
        }
        if (firstPass) {
          stdout.writeln('APPLE_LAYER_EXPORTING $mode');
          await stdout.flush();
          await _verifyScreenshot(engine, mode);
        }
        viewport.value = inline;
        await WidgetsBinding.instance.endOfFrame;
        final after = await engine.inspectNativeOutputConfiguration();
        if (after['videoOutput'] != driver || after['directVideo'] != direct) {
          throw StateError('Output changed during measurement: $after');
        }
      }
    }
    return compositesPassed;
  } finally {
    viewport.value = inline;
    marker.value = false;
    http.close(force: true);
    await temp.delete(recursive: true);
  }
}

Future<Map<String, Object?>> _waitForMetal(MediaKitEngine engine) async {
  Map<String, Object?> config = {};
  for (var attempt = 0; attempt < 60; ++attempt) {
    config = await engine.inspectNativeOutputConfiguration();
    if (config['videoOutput'] == 'gpu-next' &&
        config['layeredSurface'] == true &&
        config['directVideo'] == false &&
        config['targetTransfer'] == 'srgb') {
      return config;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('Failed to restore the Metal layer: $config');
}

Future<void> _verifyScreenshot(
  MediaKitEngine engine,
  NativeVideoOutputMode mode,
) async {
  final output = engine.videoOutput as VideoFrameExporter;
  for (var i = 0; i < 20 && !output.canExportFrame.value; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  final bytes = await output.exportFrame().timeout(const Duration(seconds: 8));
  if (bytes == null) throw StateError('Screenshot failed for $mode');
  final codec = await instantiateImageCodec(bytes);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final size = engine.currentSnapshot.videoDimensions;
      if (size == null ||
          image.width != size.width ||
          image.height != size.height) {
        throw StateError('Wrong screenshot size for $mode');
      }
      stdout.writeln(
        'APPLE_LAYER_SCREENSHOT $mode ${image.width}x${image.height}',
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

Future<Map<String, int>> _readCounters() async {
  final values = await _channel.invokeMapMethod<String, int>('measure');
  if (values == null) throw StateError('Missing native counters');
  return values;
}

Future<bool> _measure(
  MediaKitEngine engine,
  NativeVideoOutputMode requested,
  String? decoder,
  Object? driver,
  int openMs,
  int fps, {
  bool afterHandoff = false,
}) async {
  final frames = <int>[];
  void timings(List<FrameTiming> batch) {
    frames.addAll(batch.map((frame) => frame.rasterDuration.inMicroseconds));
  }

  final first = await engine.inspectNativePlaybackTiming();
  final position = engine.currentSnapshot.position;
  final start = await _readCounters();
  final watch = Stopwatch()..start();
  WidgetsBinding.instance.addTimingsCallback(timings);
  try {
    await Future<void>.delayed(const Duration(seconds: 4));
  } finally {
    WidgetsBinding.instance.removeTimingsCallback(timings);
  }
  watch.stop();
  final end = await _readCounters();
  final last = await engine.inspectNativePlaybackTiming();
  final progress = (engine.currentSnapshot.position - position).inMilliseconds;
  final actual = await engine.inspectNativeOutputConfiguration();
  if (actual['videoOutput'] != driver ||
      actual['directVideo'] != (driver == 'apple-samplebuffer')) {
    return false;
  }
  final expected = requested == NativeVideoOutputMode.compatible ? 0 : 1;
  final submitted = end['submitted']! - start['submitted']!;
  if (progress < 3000 ||
      start['attached'] != expected ||
      end['attached'] != expected ||
      !engine.inspectDiagnostics().hasDecodedAudio ||
      (driver == 'apple-samplebuffer' && submitted < 60)) {
    throw StateError(
      'Playback did not advance reliably: $progress $start $end',
    );
  }
  int? delta(int? before, int? after) =>
      before != null && after != null ? after - before : null;
  frames.sort();
  final report = {
    'platform': Platform.operatingSystem,
    'version': Platform.operatingSystemVersion,
    'fps': fps,
    'afterHandoff': afterHandoff,
    'release': kReleaseMode,
    'requested': requested.name,
    'vo': driver,
    'decoder': decoder,
    'openMs': openMs,
    'elapsedMs': watch.elapsedMilliseconds,
    'progressMs': progress,
    'cpuPercent':
        (end['cpuUs']! - start['cpuUs']!) * 100 / watch.elapsedMicroseconds,
    'rssMiB': ProcessInfo.currentRss / (1024 * 1024),
    'flutterFrames': frames.length,
    if (frames.isNotEmpty)
      'rasterP95Us': frames[((frames.length - 1) * .95).round()],
    'frameDrops': delta(first.frameDrops, last.frameDrops),
    'decoderDrops': delta(first.decoderDrops, last.decoderDrops),
    'avSyncSeconds': last.avsyncSeconds,
    if (driver == 'apple-samplebuffer') ...{
      'submitted': submitted,
      'coalesced': end['skipped']! - start['skipped']!,
      'rendererFrames': delta(start['rendererFrames'], end['rendererFrames']),
      'rendererDrops': delta(start['rendererDrops'], end['rendererDrops']),
    },
  };
  stdout.writeln('APPLE_LAYER_METRICS ${jsonEncode(report)}');
  return true;
}
