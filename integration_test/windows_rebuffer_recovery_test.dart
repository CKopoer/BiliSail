import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

enum _Fault {
  temporaryGap,
  repeatedGaps,
  slowStart,
  brokenRead,
  slowAfterStartup,
  lostAudio,
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  Future<void> run(WidgetTester tester, _Fault fault) async {
    initializePlayerBackend();
    final directory = Platform.environment['BILI_TEST_BUFFER_DIR'];
    expect(directory, isNotNull, reason: 'Use tool/test-windows-buffer.ps1');
    final root = Directory(directory!).uri;
    final lostAudio = fault == _Fault.lostAudio;
    final repeated = fault == _Fault.repeatedGaps;
    final cutoffs = repeated ? [6, 16, 26, 32.5, 36, 40] : [4, 7, 14];
    final files = <String, Uint8List>{};
    final stops = <String, List<int>>{};
    for (final name in ['video.mp4', 'audio.m4a']) {
      final file = File.fromUri(root.resolve(name));
      files[name] = await file.readAsBytes();
      final result = await Process.run('ffprobe', [
        '-v',
        'error',
        '-show_packets',
        '-show_entries',
        'packet=pts_time,pos,size',
        '-of',
        'json',
        file.path,
      ]);
      expect(result.exitCode, 0);
      final data = jsonDecode(result.stdout as String) as Map<String, Object?>;
      final packets = (data['packets'] as List<Object?>)
          .cast<Map<String, Object?>>();
      stops[name] = [
        if (fault == _Fault.slowStart)
          int.parse(packets.first['pos'] as String),
        for (final second in cutoffs)
          packets
              .where((p) => double.parse(p['pts_time'] as String) < second)
              .map(
                (p) =>
                    int.parse(p['pos'] as String) +
                    int.parse(p['size'] as String),
              )
              .reduce((a, b) => a > b ? a : b),
      ];
      if (lostAudio && name == 'audio.m4a') {
        // Leave a partial AAC packet even after lavf retries the same offset.
        stops[name]![0] -= 40;
      }
    }
    final bursts = List.generate(cutoffs.length - 1, (_) => Completer<void>());
    final finish = Completer<void>();
    final sockets = <Socket>{};
    var badRequests = 0, goodRequests = 0;
    final backupTracks = <String>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serving = server.listen((request) async {
      final parts = request.uri.pathSegments;
      if (parts.length != 2 || !files.containsKey(parts.last)) {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      final bad = parts.first == 'bad';
      if (bad) {
        badRequests++;
      } else {
        goodRequests++;
        backupTracks.add(parts.last);
      }
      final bytes = files[parts.last]!;
      final match = RegExp(r'^bytes=(\d+)-(\d*)$')
          .firstMatch(request.headers.value('range') ?? '');
      final start = int.tryParse(match?[1] ?? '') ?? 0;
      final end = (int.tryParse(match?[2] ?? '') ?? bytes.length - 1).clamp(
        start,
        bytes.length - 1,
      );
      final response = request.response;
      // Each detached socket serves exactly one range. Do not let the
      // next burst wait behind a completed range on a reused connection.
      if (repeated) response.persistentConnection = false;
      response.contentLength = end - start + 1;
      response.headers.set('Accept-Ranges', 'bytes');
      if (match != null) {
        response.statusCode = 206;
        response.headers.set(
          'Content-Range',
          'bytes $start-$end/${bytes.length}',
        );
      }
      final socket = await response.detachSocket();
      sockets.add(socket);
      try {
        var offset = start;
        if (bad && end > start && (!lostAudio || parts.last == 'audio.m4a')) {
          final limits = stops[parts.last]!;
          final first = limits.first.clamp(offset, end + 1);
          socket.add(bytes.sublist(offset, first));
          await socket.flush();
          offset = first;
          if (fault == _Fault.brokenRead || lostAudio) {
            // Close before Content-Length, including on every Range reconnect.
            await Future<void>.delayed(const Duration(milliseconds: 200));
            return;
          }
          if (fault == _Fault.slowStart) {
            // Deliver MP4 metadata, then only a trickle of the first sample.
            while (!finish.isCompleted && offset < end) {
              socket.add([bytes[offset++]]);
              await socket.flush();
              await Future<void>.delayed(const Duration(milliseconds: 100));
            }
            return;
          }
          if (fault == _Fault.slowAfterStartup) {
            // Deliver a playable opening, then keep both Range reads alive
            // at about one quarter of the normal media consumption rate.
            final chunk = bytes.length ~/ (720 * 16);
            while (!finish.isCompleted && offset <= end) {
              final next = (offset + chunk).clamp(offset, end + 1);
              socket.add(bytes.sublist(offset, next));
              await socket.flush();
              offset = next;
              await Future<void>.delayed(const Duration(milliseconds: 250));
            }
            return;
          }
          for (final (index, gate) in bursts.indexed) {
            if (offset > end) break;
            await gate.future;
            final next = limits[index + 1].clamp(offset, end + 1);
            socket.add(bytes.sublist(offset, next));
            await socket.flush();
            offset = next;
          }
          if (offset <= end) await finish.future;
        }
        socket.add(bytes.sublist(offset, end + 1));
        await socket.flush();
        await socket.close();
      } on IOException {
        // Native reconnection/cleanup can close a previous HTTP reader.
      } finally {
        sockets.remove(socket);
        socket.destroy();
      }
    });
    final repository = _Repository(server.port);
    final diagnostics = <PlayerDiagnosticEvent>[];
    final engine = MediaKitEngine(onDiagnostic: diagnostics.add);
    final session =
        PlaybackSession(
          engine: engine,
          repository: repository,
          progress: _Progress(),
          accountScope: () => 'guest',
        )..configureSettings(
          AppSettings(
            autoPlay: true,
            resumePlayback: false,
            // The small synthetic video must fill the forward queue before EOF.
            playbackCache: lostAudio
                ? (videoForwardMiB: 2, videoBackwardMiB: 1, liveForwardMiB: 16)
                : AppSettings.defaultPlaybackCache,
          ),
        );
    // libav's process-wide log callback belongs to the first mpv instance.
    // The playing instance must recover without receiving FFmpeg read errors.
    final idle = lostAudio ? MediaKitEngine() : null;
    try {
      if (idle != null) {
        await _frames(
          tester,
          idle.open(
            ProgressiveSource(
              MediaTrack(
                uri: root.resolve('audio.m4a'),
                requestPolicy: MediaRequestPolicy(),
              ),
              isAudioOnly: true,
            ),
            const OpenOptions(volume: 0),
          ),
        );
      }
      await tester.pumpWidget(MaterialApp(home: VideoSurface(engine: engine)));
      await _frames(tester, session.open(_detail, _part, rate: 2, volume: 0));
      if (repeated) {
        final generation = engine.currentSnapshot.generation;
        Future<void> waitForGap(int after) async {
          await _until(
            tester,
            () =>
                engine.currentSnapshot.generation != generation ||
                engine.currentSnapshot.isBuffering &&
                    engine.currentSnapshot.position > Duration(seconds: after),
          );
          expect(engine.currentSnapshot.generation, generation);
          debugPrint(
            'DASH_GAP positionMs=${engine.currentSnapshot.position.inMilliseconds} '
            'bad=$badRequests good=$goodRequests',
          );
        }

        for (var i = 0; i < 3; i++) {
          await waitForGap(2 + 10 * i);
          await tester.pump(const Duration(seconds: 3));
          bursts[i].complete();
        }
        // Supply only 6.5 media seconds. A raised 8s resume threshold would
        // leave the third pause blocked until another burst arrives.
        await _until(
          tester,
          () =>
              !engine.currentSnapshot.isBuffering &&
              engine.currentSnapshot.position > const Duration(seconds: 27),
        );
        bursts[3].complete();
        await waitForGap(33);
        final stalled = engine.currentSnapshot.position;
        await tester.pump(const Duration(milliseconds: 850));
        bursts[4].complete();
        // On sample one of the fourth pause the reader is already refilling.
        await tester.pump(const Duration(milliseconds: 1800));
        final partial = engine.currentSnapshot.buffered - stalled;
        expect(partial, greaterThan(const Duration(seconds: 2)));
        expect(engine.currentSnapshot.isBuffering, true);
        finish.complete();
        await _until(
          tester,
          () =>
              engine.currentSnapshot.position >
              stalled + const Duration(seconds: 4),
        );
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.currentSnapshot.rate, 2);
        expect(engine.inspectDiagnostics().hasDecodedVideo, true);
        expect(engine.inspectDiagnostics().hasDecodedAudio, true);
        expect(
          diagnostics.where((e) => e.kind == PlayerDiagnosticKind.failed),
          isEmpty,
        );
        expect(session.error, isNull);
        expect(repository.resolutions, 1);
        expect(goodRequests, 0);
        debugPrint(
          'REPEATED_GAPS_RECOVERED partialMs=${partial.inMilliseconds} '
          'resumedMs=${engine.currentSnapshot.position.inMilliseconds} '
          'good=$goodRequests resolves=${repository.resolutions}',
        );
        return;
      }
      if (fault != _Fault.temporaryGap) {
        await _until(
          tester,
          () =>
              goodRequests > 0 &&
              engine.currentSnapshot.position > const Duration(seconds: 6),
        );
        expect(repository.resolutions, 1);
        expect(engine.inspectDiagnostics().hasDecodedVideo, true);
        expect(engine.inspectDiagnostics().hasDecodedAudio, true);
        expect(engine.currentSnapshot.rate, 2);
        expect(session.error, isNull);
        final failures = diagnostics.where(
          (e) => e.kind == PlayerDiagnosticKind.failed,
        );
        expect(failures.map((e) => e.failureKind), [
          switch (fault) {
            _Fault.slowStart => PlayerFailureKind.networkOpen,
            _Fault.slowAfterStartup => PlayerFailureKind.cacheUnderrun,
            _ => PlayerFailureKind.networkRead,
          },
        ]);
        if (lostAudio) {
          expect(backupTracks, {'audio.m4a'});
          final stall = diagnostics.singleWhere(
            (event) => event.stallReason == PlaybackStallReason.audioClock,
          );
          expect(
            stall.snapshot.position,
            greaterThan(const Duration(seconds: 1)),
          );
          expect(stall.nativeState?.audioPositionMs, isNull);
          expect(
            engine.currentSnapshot.generation,
            greaterThan(stall.snapshot.generation),
          );
          Future<double> audioClock() async {
            final sample = await engine.inspectNativePlaybackTiming(
              includeRateClocks: true,
            );
            final audio = sample.audioPositionSeconds;
            expect(audio, isNotNull);
            expect(
              audio,
              closeTo(
                engine.currentSnapshot.position.inMilliseconds / 1000,
                0.6,
              ),
            );
            return audio!;
          }

          final before = await audioClock();
          await tester.pump(const Duration(milliseconds: 600));
          final after = await audioClock();
          expect(after, greaterThan(before + 0.5));
          expect(engine.currentSnapshot.volume, 0);
          debugPrint(
            'DASH_AUDIO_RECOVERED ${stall.toJson()} audio=$before->$after',
          );
        }
        return;
      }
      await _until(
        tester,
        () =>
            engine.currentSnapshot.isBuffering &&
            engine.currentSnapshot.position > const Duration(seconds: 1),
      );
      final generation = engine.currentSnapshot.generation;
      final firstPosition = engine.currentSnapshot.position;
      await tester.pump(const Duration(seconds: 7));
      expect(repository.resolutions, 1, reason: 'One gap must keep its source');
      expect(
        diagnostics.any((e) => e.nativeState?.pausedForCache == true),
        true,
      );
      bursts[0].complete();
      await _until(
        tester,
        () =>
            engine.currentSnapshot.buffered >
            firstPosition + const Duration(seconds: 2),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(engine.currentSnapshot.isBuffering, true);
      expect(engine.currentSnapshot.position, firstPosition);
      bursts[1].complete();
      await _until(
        tester,
        () =>
            !engine.currentSnapshot.isBuffering &&
            engine.currentSnapshot.position > firstPosition,
      );
      await _until(
        tester,
        () =>
            engine.currentSnapshot.isBuffering &&
            engine.currentSnapshot.position >
                firstPosition + const Duration(seconds: 2),
      );
      final secondPosition = engine.currentSnapshot.position;
      await tester.pump(const Duration(seconds: 7));
      expect(engine.currentSnapshot.generation, generation);
      finish.complete();
      await _until(
        tester,
        () =>
            !engine.currentSnapshot.isBuffering &&
            engine.currentSnapshot.position >
                secondPosition + const Duration(seconds: 4),
      );
      expect(session.error, isNull);
      expect(engine.currentSnapshot.rate, 2);
      expect(engine.currentSnapshot.desiredPlaying, true);
      expect(engine.inspectDiagnostics().hasDecodedAudio, true);
      expect(engine.inspectDiagnostics().hasDecodedVideo, true);
      expect(
        diagnostics.where((e) => e.kind == PlayerDiagnosticKind.failed),
        isEmpty,
      );
      expect(engine.currentSnapshot.generation, generation);
      expect(repository.resolutions, 1);
      // lavf can reconnect a timed-out HTTP read on the selected URL. This is
      // distinct from reopening the source, resolving again or changing CDN.
      expect(badRequests, greaterThanOrEqualTo(2));
      expect(goodRequests, 0);
      debugPrint(
        'REBUFFER_RECOVERED firstMs=${firstPosition.inMilliseconds} '
        'secondMs=${secondPosition.inMilliseconds} '
        'resumedMs=${engine.currentSnapshot.position.inMilliseconds} '
        'bad=$badRequests good=$goodRequests resolves=${repository.resolutions}',
      );
      expect(tester.takeException(), isNull);
    } finally {
      for (final gate in bursts) {
        if (!gate.isCompleted) gate.complete();
      }
      if (!finish.isCompleted) finish.complete();
      await _frames(tester, session.close());
      if (idle != null) await _frames(tester, idle.dispose());
      await tester.pumpWidget(const SizedBox.shrink());
      for (final socket in sockets.toList()) {
        socket.destroy();
      }
      await serving.cancel();
      await server.close(force: true);
    }
  }

  for (final fault in _Fault.values) {
    testWidgets(
      'DASH route recovery: ${fault.name}',
      (tester) => run(tester, fault),
    );
  }
}

const _part = VideoPart(
  cid: 'rebuffer',
  page: 1,
  title: 'rebuffer',
  duration: Duration(minutes: 12),
);
final _detail = VideoDetail(
  summary: VideoSummary(
    id: VideoId('BV1234567890'),
    title: 'rebuffer',
    coverUrl: '',
    author: '',
    duration: _part.duration,
  ),
  description: '',
  parts: const [_part],
);

final class _Repository implements PlaybackRepository {
  _Repository(this.port);
  final int port;
  int resolutions = 0;
  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async {
    resolutions++;
    PlaybackTrack track(String name, String codec) => PlaybackTrack(
      urls: [
        for (final origin in ['bad', 'good'])
          Uri.parse('http://127.0.0.1:$port/$origin/$name'),
      ],
      codec: codec,
      bandwidth: 100000,
    );
    return PlaybackMedia(
      video: track('video.mp4', 'avc1'),
      audio: track('audio.m4a', 'mp4a'),
      quality: quality,
      qualities: [quality],
      duration: _part.duration,
      headers: const {},
    );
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
  }) async => [];
  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) async => [];
}

final class _Progress implements PlaybackProgressStore {
  @override
  Future<Duration?> read(String scope, VideoId video, String cid) async => null;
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

Future<void> _frames(WidgetTester tester, Future<void> work) async {
  var done = false;
  final result = work.whenComplete(() => done = true);
  while (!done) {
    await tester.pump(const Duration(milliseconds: 20));
  }
  await result;
}

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  final watch = Stopwatch()..start();
  while (!ready() && watch.elapsed < const Duration(seconds: 18)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(ready(), true, reason: 'Native DASH rebuffer loop did not recover');
}
