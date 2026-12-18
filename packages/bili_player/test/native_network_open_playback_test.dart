import 'dart:async';
import 'dart:io';

import 'package:bili_player/src/media_kit_backend.dart';
import 'package:bili_player/src/native_player_properties.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/shared_player_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['BILI_TEST_NATIVE_MPV'];
  SharedPlayerEngine audioEngine() {
    late final SharedPlayerEngine engine;
    engine = SharedPlayerEngine(
      createBackend: () => MediaKitBackend(
        snapshot: () => engine.currentSnapshot,
        createPlayer: () async {
          final player = await createNativePlayer();
          await player.setPropertyAsync('ao', 'null');
          return player;
        },
      ),
    );
    return engine;
  }

  for (final live in [false, true]) {
    test(
      'native HTTP open errors reach network retry classification (live=$live)',
      () async {
        mk.MediaKit.ensureInitialized(libmpv: library);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final ranges = <String?>[];
        final serving = server.listen((request) async {
          ranges.add(request.headers.value(HttpHeaders.rangeHeader));
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        });
        final engine = audioEngine();
        try {
          await expectLater(
            engine.open(
              ProgressiveSource(
                MediaTrack(
                  uri: Uri.parse('http://127.0.0.1:${server.port}/unavailable'),
                  requestPolicy: MediaRequestPolicy(),
                ),
                isAudioOnly: true,
                isLive: live,
              ),
              const OpenOptions(play: true),
            ),
            throwsA(
              isA<PlayerFailure>().having(
                (failure) => failure.kind,
                'network failure kind',
                PlayerFailureKind.networkOpen,
              ),
            ),
          );
          expect(ranges, isNotEmpty);
          expect(ranges.first, live ? 'bytes=0-' : 'bytes=0-204799');
        } finally {
          await engine.dispose();
          await serving.cancel();
          await server.close(force: true);
        }
      },
      skip: library == null ? 'Set BILI_TEST_NATIVE_MPV' : false,
    );
  }

  final directory = Platform.environment['BILI_TEST_HTTP_AUDIO_DIR'];
  test(
    'a rejected continuation reaches URL refresh after playback has started',
    () async {
      mk.MediaKit.ensureInitialized(libmpv: library);
      final audio = await File('$directory/audio.m4a').readAsBytes();
      final playing = Completer<void>();
      final ranges = <String?>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serving = server.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        if (range == 'bytes=0-204799') {
          request.response
            ..statusCode = HttpStatus.partialContent
            ..contentLength = 204800
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes 0-204799/${audio.length}',
            )
            ..add(audio.sublist(0, 204800));
        } else {
          await playing.future;
          request.response.statusCode = HttpStatus.forbidden;
          request.response.contentLength = 0;
        }
        await request.response.close();
      });
      final engine = audioEngine();
      try {
        await engine.open(
          ProgressiveSource(
            MediaTrack(
              uri: Uri.parse('http://127.0.0.1:${server.port}/audio'),
              requestPolicy: MediaRequestPolicy(),
            ),
            isAudioOnly: true,
          ),
          const OpenOptions(play: true),
        );
        await engine.snapshots
            .firstWhere((value) => value.position > Duration.zero)
            .timeout(const Duration(seconds: 4));
        final failure = engine.failures.first;
        playing.complete();
        final error = await failure.timeout(const Duration(seconds: 20));
        expect(error.kind, PlayerFailureKind.networkRejected);
        expect(ranges.take(2), ['bytes=0-204799', 'bytes=204800-614399']);
      } finally {
        if (!playing.isCompleted) playing.complete();
        await engine.dispose();
        await serving.cancel();
        await server.close(force: true);
      }
    },
    skip: library == null || directory == null
        ? 'Use tool/test-windows-http-audio.ps1'
        : false,
  );
}
