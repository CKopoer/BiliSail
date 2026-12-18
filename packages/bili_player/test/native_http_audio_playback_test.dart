import 'dart:io';
import 'dart:math' as math;

import 'package:bili_player/src/native_media_options.dart';
import 'package:bili_player/src/native_playback_policy.dart';
import 'package:bili_player/src/native_player_properties.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

// Real SDK/libmpv regression; null outputs verify packet delivery and decoding.
// tool/test-windows-http-audio.ps1 generates the public, synthetic fixtures.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['BILI_TEST_NATIVE_MPV'];
  final directory = Platform.environment['BILI_TEST_HTTP_AUDIO_DIR'];
  test(
    'HTTP ranges preserve audio and video after repeated partial responses',
    () async {
      mk.MediaKit.ensureInitialized(libmpv: library);
      final media = {
        '/video': await File('$directory/video.mp4').readAsBytes(),
        '/audio': await File('$directory/audio.m4a').readAsBytes(),
      };
      const cutoff = 1024 * 1024 + 32768;
      const initial = 320000;
      const videoLimit = 64 * 1024;
      expect(media['/audio']!.length, greaterThan(initial + cutoff * 6));
      final audioOffsets = <int>[];
      final videoOffsets = <int>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serving = server.listen((request) async {
        try {
          final bytes = media[request.uri.path]!;
          final range = RegExp(r'^bytes=(\d+)-(\d+)$')
              .firstMatch(request.headers.value(HttpHeaders.rangeHeader) ?? '');
          if (range == null) {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            return;
          }
          final start = int.parse(range[1]!);
          if (start >= bytes.length) {
            request.response.statusCode = 416;
            await request.response.close();
            return;
          }
          final audio = request.uri.path == '/audio';
          (audio ? audioOffsets : videoOffsets).add(start);
          // A CDN can legitimately return a shorter range than requested.
          final end = math.min(
            int.parse(range[2]!),
            audio
                ? bytes.length - 1
                : math.min(bytes.length - 1, start + videoLimit - 1),
          );
          request.response
            ..statusCode = 206
            ..contentLength = end - start + 1
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/${bytes.length}',
            );
          final socket = await request.response.detachSocket();
          // Interrupt each long audio response before its advertised end.
          // Neither native path sees a synthetic error/event injection.
          socket.add(
            bytes.sublist(
              start,
              math.min(end + 1, start + (audio ? cutoff : bytes.length)),
            ),
          );
          await socket.flush();
          await socket.close();
        } on IOException {
          // Source disposal cancels outstanding native reads.
        }
      });
      final player = await createNativePlayer();
      final logs = <mk.PlayerLog>[];
      final subscription = player.stream.log.listen(logs.add);
      try {
        await player.setPropertyAsync('vo', 'null');
        await player.setPropertyAsync('ao', 'null');
        await player.setPropertyAsync('vid', 'auto');
        expect(await player.getPropertyAsync('curl-enabled'), anyOf('', 'no'));
        await player.setVolume(0);
        await player.setRate(4);
        Uri uri(String track) =>
            Uri.parse('http://127.0.0.1:${server.port}/$track');
        MediaTrack track(String name) => MediaTrack(
          uri: uri(name),
          requestPolicy: MediaRequestPolicy(),
          bandwidth: 320000,
        );
        final plan = ValidatedSource.validate(
          DashPairSource(video: track('video'), audio: track('audio')),
          const OpenOptions(rate: 4),
          1,
        );
        player.registerFileOptions({
          ...nativeHttpOptions(plan),
          ...nativeCacheOptions(
            live: false,
            window: const Duration(seconds: 16),
            rate: 4,
          ),
        });
        await player.open(mk.Media(nativeMediaUri(uri('video'), uri('audio'))));
        final watch = Stopwatch()..start();
        const target = Duration(seconds: 230);
        while (player.state.position < target) {
          if (watch.elapsed > const Duration(seconds: 80)) {
            fail('Native playback did not reach the audio regression window.');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        final audioPts = double.tryParse(
          await player.getPropertyAsync('audio-pts'),
        );
        final audioDecodeErrors = logs.where(
          (log) =>
              log.prefix == 'ad' && log.text.contains('Error decoding audio'),
        );
        expect(audioOffsets.take(8), [
          0,
          for (var i = 0; i <= 6; i++) initial + cutoff * i,
        ]);
        expect(videoOffsets.length, greaterThan(24));
        expect(videoOffsets, [
          for (var i = 0; i < videoOffsets.length; i++) i * videoLimit,
        ]);
        expect(audioPts, isNotNull);
        expect(audioPts!, greaterThan(229));
        expect(audioDecodeErrors, isEmpty);
        expect(logs.any((log) => log.prefix == 'curl'), false);
        expect(player.state.completed, false);
        expect(
          player.state.tracks.video.any(
            (track) => track.id != 'auto' && track.id != 'no',
          ),
          true,
        );
      } finally {
        await subscription.cancel();
        await player.dispose();
        await serving.cancel();
        await server.close(force: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: library == null || directory == null
        ? 'Use tool/test-windows-http-audio.ps1'
        : false,
  );

  test(
    'bounded DASH ranges advance, seek, and unload before live playback',
    () async {
      mk.MediaKit.ensureInitialized(libmpv: library);
      final media = {
        '/video': await File('$directory/video.mp4').readAsBytes(),
        '/audio': await File('$directory/audio.m4a').readAsBytes(),
      };
      final requests = <String, List<String>>{};
      final connections = <String, List<int?>>{};
      final rejected = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serving = server.listen((request) async {
        final path = request.uri.path;
        final live = path == '/live';
        final bytes = media[live ? '/audio' : path];
        final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
        (requests[path] ??= []).add(range);
        (connections[path] ??= []).add(request.connectionInfo?.remotePort);
        final match = RegExp(r'^bytes=(\d+)-(\d*)$').firstMatch(range);
        try {
          if (bytes == null ||
              match == null ||
              match[2]!.isEmpty != live ||
              request.uri.query != 'sig=a;b,c') {
            rejected.add('$path $range');
            request.response.statusCode = HttpStatus.forbidden;
          } else {
            final start = int.parse(match[1]!);
            final last = bytes.length - 1;
            final end = math.min(int.tryParse(match[2]!) ?? last, last);
            if (start > last) {
              request.response.statusCode =
                  HttpStatus.requestedRangeNotSatisfiable;
            } else {
              request.response
                ..statusCode = HttpStatus.partialContent
                ..contentLength = end - start + 1
                ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
                ..headers.set(
                  HttpHeaders.contentRangeHeader,
                  'bytes $start-$end/${bytes.length}',
                )
                ..add(bytes.sublist(start, end + 1));
            }
          }
          await request.response.close();
        } on IOException {
          // A seek or stop may cancel an in-flight response.
        }
      });
      final player = await createNativePlayer();
      MediaTrack track(String path) => MediaTrack(
        uri: Uri.parse('http://127.0.0.1:${server.port}/$path?sig=a;b,c'),
        requestPolicy: MediaRequestPolicy(),
        bandwidth: path == 'video' ? 300000 : 128000,
      );
      Future<void> until(bool Function() ready) async {
        final watch = Stopwatch()..start();
        while (!ready()) {
          if (rejected.isNotEmpty ||
              watch.elapsed > const Duration(seconds: 8)) {
            fail(
              'position=${player.state.position} requests=$requests rejected=$rejected',
            );
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      try {
        await player.setPropertyAsync('vo', 'null');
        await player.setPropertyAsync('ao', 'null');
        await player.setPropertyAsync('vid', 'auto');
        final video = track('video'), audio = track('audio');
        final plan = ValidatedSource.validate(
          DashPairSource(video: video, audio: audio),
          const OpenOptions(),
          1,
        );
        final hook = player.registerFileOptions({
          ...nativeHttpOptions(plan),
          ...nativeCacheOptions(
            live: false,
            window: const Duration(seconds: 32),
            rate: 1,
          ),
          'demuxer-max-back-bytes': '0',
        });
        await player.open(mk.Media(nativeMediaUri(video.uri, audio.uri)));
        await until(
          () => media.keys.every((path) => (requests[path]?.length ?? 0) >= 2),
        );
        for (final path in media.keys) {
          final ports = connections[path]!;
          expect(ports.first, isNotNull);
          expect(ports[1], ports.first);
          expect(requests[path]!.take(2), [
            'bytes=0-204799',
            'bytes=204800-804799',
          ]);
        }
        for (final target in [235, 10]) {
          final before = {
            for (final path in media.keys) path: requests[path]!.length,
          };
          await player.seek(Duration(seconds: target));
          await until(
            () =>
                (player.state.position.inSeconds - target).abs() <= 1 &&
                media.keys.every(
                  (path) => requests[path]!.length > before[path]!,
                ),
          );
          await until(() => player.state.position.inSeconds > target);
          final audioPts = double.parse(
            await player.getPropertyAsync('audio-pts'),
          );
          expect(
            audioPts,
            closeTo(player.state.position.inMilliseconds / 1000, 1),
          );
        }
        await player.stop();
        player.native.onLoadHooks.remove(hook);
        final live = track('live');
        player.registerFileOptions(
          nativeHttpOptions(
            ValidatedSource.validate(
              ProgressiveSource(live, isLive: true),
              const OpenOptions(),
              2,
            ),
          ),
        );
        await player.open(mk.Media(live.uri.toString()));
        await until(() => requests.containsKey('/live'));
        expect(requests['/live']!.first, 'bytes=0-');
        expect(
          await player.getPropertyAsync('stream-lavf-o'),
          'rw_timeout=5000000',
        );
        expect(rejected, isEmpty);
      } finally {
        await player.dispose();
        await serving.cancel();
        await server.close(force: true);
      }
    },
    skip: library == null || directory == null
        ? 'Use tool/test-windows-http-audio.ps1'
        : false,
  );
}
