import 'dart:io';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/widgets.dart';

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
    MediaTrack track(String filename) => MediaTrack(
      uri: fixtures.uri.resolve(filename),
      requestPolicy: MediaRequestPolicy(),
    );
    for (final sample in ['p5-joc', 'p84', 'hdr10', 'hlg']) {
      final video = track('$sample.mp4');
      final source = sample == 'p5-joc'
          ? ProgressiveSource(video)
          : DashPairSource(video: video, audio: track('audio.m4a'));
      await engine.open(source, const OpenOptions(play: false, volume: 100));
      await engine.seek(const Duration(milliseconds: 750));
      final dolby = sample == 'p5-joc' || sample == 'p84';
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
