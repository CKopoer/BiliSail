import 'dart:async';

import 'package:bili_player/android_audio_output.dart';
import 'package:bili_player/src/android_dolby_backend.dart';
import 'package:bili_player/src/dolby_audio_output.dart';
import 'package:bili_player/src/native_readiness.dart';
import 'package:bili_player/src/playback_backend.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MediaTrack offline([String? audio, bool dolbyVision = false]) => MediaTrack(
    uri: Uri.file('/downloads/video.mkv'),
    codec: 'hevc',
    embeddedAudioCodec: audio,
    isDolbyVision: dolbyVision,
    requestPolicy: MediaRequestPolicy(),
  );

  test('only candidate tracks try the Android platform decoder', () {
    bool candidate(
      MediaTrack track, [
      OpenOptions options = const OpenOptions(),
    ]) => AndroidDolbyBackend.candidate(
      ValidatedSource.validate(ProgressiveSource(track), options, 1),
    );
    expect(candidate(offline('ec-3')), isTrue);
    expect(candidate(offline()), isTrue);
    expect(candidate(offline('mp4a.40.2')), isFalse);
    expect(candidate(offline('mp4a.40.2', true)), isTrue);
    expect(
      candidate(
        offline('mp4a.40.2', true),
        OpenOptions(
          androidAudioOutput: defaultAndroidAudioOutput.copyWith(
            driver: AndroidAudioDriver.aaudio,
          ),
        ),
      ),
      isFalse,
    );
    expect(
      candidate(
        offline('mp4a.40.2', true),
        const OpenOptions(videoDecoding: VideoDecodingMode.software),
      ),
      isFalse,
    );
    expect(
      candidate(offline('ec-3'), const OpenOptions(audioGainDb: -3)),
      isFalse,
    );
    expect(
      candidate(
        offline('ec-3'),
        const OpenOptions(videoDecoding: VideoDecodingMode.software),
      ),
      isFalse,
    );
  });

  testWidgets('Dolby Vision with AAC requires the native Dolby video path', (
    tester,
  ) async {
    const channel = MethodChannel('bilisail/dolby_player');
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final plan = ValidatedSource.validate(
      ProgressiveSource(offline('mp4a', true)),
      const OpenOptions(),
      1,
    );
    for (final (video, verified, audio, accepted) in [
      ('video/dolby-vision', true, 'audio/mp4a-latm', true),
      ('video/hevc', true, 'audio/mp4a-latm', false),
      ('video/dolby-vision', false, 'audio/mp4a-latm', false),
      ('video/dolby-vision', true, 'audio/eac3-joc', false),
    ]) {
      var samples = 0;
      var releases = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          expect(call.arguments['allowDolbyVideo'], true);
        }
        if (call.method == 'release') releases++;
        if (call.method != 'state') return null;
        return {
          'ready': true,
          'frame': true,
          'width': 1920,
          'height': 1080,
          'audio': audio,
          'video': video,
          'hardwareDolbyVideo': verified,
          'dolbyRenderer': false,
          'failed': ++samples > 1,
        };
      });
      final operation = PlaybackOperation(1, const Duration(seconds: 5));
      final backend = await tester.runAsync(
        () => AndroidDolbyBackend.tryOpen(plan, operation),
      );
      expect(backend != null, accepted);
      if (backend != null) {
        await backend.confirmAudio(operation);
        await backend.dispose();
      }
      expect(releases, 1);
    }
  });

  group('Android JOC admission and recovery', () {
    const channel = MethodChannel('bilisail/dolby_player');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const joc = <String, Object>{
      'ready': true,
      'audio': 'audio/eac3-joc',
      'dolbyRenderer': true,
    };
    const video = <String, Object>{
      ...joc,
      'video': 'video/hevc',
      'width': 1920,
      'height': 1080,
      'frame': true,
    };
    final audio = MediaTrack(
      uri: Uri.file('/downloads/audio.m4s'),
      codec: 'ec-3',
      requestPolicy: MediaRequestPolicy(),
    );
    final audioOnly = ProgressiveSource(audio, isAudioOnly: true);
    final combined = ProgressiveSource(offline('ec-3'));
    final dolby = ProgressiveSource(offline('ec-3', true));

    testWidgets(
      'Media3 HDR needs a selected HDR hardware track and a valid host',
      (tester) async {
        const host = MethodChannel('bilisail/hdr_video');
        addTearDown(() => messenger.setMockMethodCallHandler(host, null));
        final plan = ValidatedSource.validate(
          DashPairSource(
            video: MediaTrack(
              uri: Uri.file('/v.mp4'),
              codec: 'hvc1',
              isHdr: true,
              requestPolicy: MediaRequestPolicy(),
            ),
            audio: MediaTrack(
              uri: Uri.file('/a.m4a'),
              codec: 'mp4a',
              requestPolicy: MediaRequestPolicy(),
            ),
          ),
          const OpenOptions(
            androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
          ),
          1,
        );
        expect(AndroidDolbyBackend.candidate(plan), isFalse);
        for (final (transfer, hardware, placement, accepted) in [
          ('pq', true, true, true),
          ('hlg', true, true, true),
          ('bt.1886', true, true, false),
          ('pq', false, true, false),
          ('hlg', true, false, false),
        ]) {
          var samples = 0;
          var releases = 0;
          messenger.setMockMethodCallHandler(host, (call) async => placement);
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'open') {
              expect(call.arguments['directHdr'], true);
            }
            if (call.method == 'release') releases++;
            if (call.method != 'state') return null;
            return {
              ...video,
              'audio': 'audio/mp4a-latm',
              'surface': 42,
              'hardwareHdrVideo': hardware,
              'hdrTransfer': transfer,
              'failed': ++samples > 1,
            };
          });
          final operation = PlaybackOperation(1, const Duration(seconds: 5));
          final backend = await tester.runAsync(
            () => AndroidDolbyBackend.tryOpen(plan, operation, directHdr: true),
          );
          expect(backend != null, accepted);
          await backend?.confirmAudio(operation);
          await backend?.dispose();
          expect(releases, 1);
          expect(operation.isCancelled, isFalse);
        }
      },
    );

    for (final enabled in [false, true]) {
      testWidgets(
        'Media3 keeps its Dolby surface and capture policy, underlay=$enabled',
        (tester) async {
          const host = MethodChannel('bilisail/hdr_video');
          final calls = <MethodCall>[];
          final commands = <String>[];
          messenger.setMockMethodCallHandler(host, (call) async {
            calls.add(call);
            return call.method == 'enableUnderlay' ? enabled : null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(host, null));
          messenger.setMockMethodCallHandler(channel, (call) async {
            commands.add(call.method);
            if (call.method == 'state') {
              return {
                ...video,
                'video': 'video/dolby-vision',
                'hardwareDolbyVideo': true,
                'surface': 42,
                'canExportFrame': false,
              };
            }
            return null;
          });
          final plan = ValidatedSource.validate(
            dolby,
            const OpenOptions(
              androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
            ),
            1,
          );
          final backend = await AndroidDolbyBackend.tryOpen(
            plan,
            PlaybackOperation(1, const Duration(seconds: 5)),
          ) as AndroidDolbyBackend;
          expect(calls.single.method, 'enableUnderlay');
          expect(calls.single.arguments, 42);
          expect(backend.hasLayeredSurface, enabled);
          expect(await backend.exportFrame(), isNull);
          final widget = backend.buildVideoSurface() as Center;
          expect(
            (widget.child as AspectRatio).child is PlatformViewLink,
            !enabled,
          );
          if (enabled) {
            await tester.pumpWidget(widget);
            await tester.pumpWidget(const SizedBox.shrink());
            expect(calls.skip(1).map((c) => c.method), [
              'placeDirect',
              'placeDirect',
            ]);
            expect(calls.last.arguments['bounds'], isNull);
          }
          await backend.dispose();
          expect(backend.hasLayeredSurface, isFalse);
          expect(commands, ['open', 'state', 'release']);
        },
      );
    }

    testWidgets(
      'Media3 exports only eligible surfaces and rejects late frames',
      (tester) async {
        final plan = ValidatedSource.validate(combined, const OpenOptions(), 1);
        final operation = PlaybackOperation(1, const Duration(seconds: 5));
        final state = {...video, 'surface': 42, 'canExportFrame': false};
        var captures = 0;
        int? session;
        final pending = Completer<Uint8List>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'open') session = call.arguments['id'] as int;
          expectSync(call.arguments['id'], session);
          if (call.method == 'state') return state;
          if (call.method == 'capture') {
            captures++;
            return captures == 1
                ? Uint8List.fromList([1, 2, 3])
                : pending.future;
          }
          return null;
        });
        final backend =
            (await AndroidDolbyBackend.tryOpen(plan, operation))!
                as AndroidDolbyBackend;
        await backend.prepare(plan, operation);
        expect(backend.canExportFrame.value, isFalse);
        expect(await backend.exportFrame(), isNull);
        state['canExportFrame'] = true;
        await tester.pump(const Duration(milliseconds: 200));
        expect(backend.canExportFrame.value, isTrue);
        expect(await backend.exportFrame(), [1, 2, 3]);
        final stale = backend.exportFrame();
        await backend.seekTo(Duration.zero, operation);
        pending.complete(Uint8List(3));
        expect(await stale, isNull);
        state['frame'] = false;
        await tester.pump(const Duration(milliseconds: 200));
        expect(backend.canExportFrame.value, isFalse);
        expect(captures, 2);
        await backend.dispose();
      },
    );

    testWidgets('only HTTP tracks pass segment sizes to Media3', (
      tester,
    ) async {
      final opens = <Map<Object?, Object?>>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          opens.add(call.arguments as Map<Object?, Object?>);
        }
        return call.method == 'state' ? {'failed': true} : null;
      });
      MediaTrack network(String codec, int bitrate) => MediaTrack(
        uri: Uri.parse('https://test.example/$codec?sig=%3B'),
        requestPolicy: MediaRequestPolicy(),
        codec: codec,
        bandwidth: bitrate,
      );
      final online = DashPairSource(
        video: network('hevc', 3000000),
        audio: network('ec-3', 640000),
      );
      for (final source in [online, combined]) {
        await AndroidDolbyBackend.tryOpen(
          ValidatedSource.validate(source, const OpenOptions(), 1),
          PlaybackOperation(1, const Duration(seconds: 5)),
        );
      }
      expect(opens, hasLength(2));
      expect(opens.first['initialRequestBytes'], 750000);
      expect(opens.first['requestBytes'], 6000000);
      expect(opens.first['audio'], 'https://test.example/ec-3?sig=%3B');
      expect(opens.last, isNot(contains('initialRequestBytes')));
      expect(opens.last, isNot(contains('requestBytes')));
    });

    testWidgets('requires selected, presented video for known video sources', (
      tester,
    ) async {
      final verified = <String, Object>{
        ...video,
        'video': 'video/dolby-vision',
        'hardwareDolbyVideo': true,
      };
      final dash = DashPairSource(video: offline(), audio: audio);
      for (final (source, state, accepted) in [
        (combined, joc, false),
        (combined, {...video, 'width': 0}, false),
        (combined, {...video, 'frame': false}, false),
        (combined, video, true),
        (dolby, joc, false),
        (dolby, video, false),
        (dolby, {...verified, 'hardwareDolbyVideo': false}, false),
        (dolby, verified, true),
        (dash, joc, false),
        (dash, video, true),
        (audioOnly, joc, true),
        (audioOnly, video, false),
      ]) {
        final plan = ValidatedSource.validate(
          source,
          OpenOptions(
            androidAudioOutput: defaultAndroidAudioOutput.copyWith(
              driver: AndroidAudioDriver.aaudio,
            ),
          ),
          1,
        );
        expect(plan.requiresVideo, source != audioOnly);
        var releases = 0, samples = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'open') {
            expect(call.arguments['allowDolbyVideo'], isFalse);
          }
          if (call.method == 'release') releases++;
          if (call.method != 'state') return null;
          return {...state, 'failed': ++samples > 1};
        });
        final operation = PlaybackOperation(1, const Duration(seconds: 5));
        final pending = AndroidDolbyBackend.tryOpen(plan, operation);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 51));
        final backend = await pending;
        expect(backend != null, accepted, reason: '$source $state');
        if (backend != null) {
          final tracks = await backend.prepare(plan, operation);
          expect(tracks.hasVideo, source != audioOnly);
          await backend.dispose();
        }
        expect(releases, 1);
      }
    });

    testWidgets('terminal failures report only recognized failure kinds', (
      tester,
    ) async {
      final plan = ValidatedSource.validate(audioOnly, const OpenOptions(), 1);
      for (final (kind, expected) in [
        ('networkRejected', PlayerFailureKind.networkRejected),
        ('networkRead', PlayerFailureKind.networkRead),
        ('audioOutput', PlayerFailureKind.audioOutput),
        ('unexpected', PlayerFailureKind.nativePlayback),
        (null, PlayerFailureKind.nativePlayback),
      ]) {
        var samples = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'state') return null;
          return ++samples == 1 ? joc : {'failed': true, 'failureKind': kind};
        });
        final operation = PlaybackOperation(1, const Duration(seconds: 5));
        final backend = (await AndroidDolbyBackend.tryOpen(plan, operation))!;
        await backend.prepare(plan, operation);
        final failure = backend.events.first;
        await tester.pump(const Duration(milliseconds: 201));
        final event = await failure;
        expect(event.kind, BackendEventKind.failure);
        expect(event.failureKind, expected);
        await tester.pump(const Duration(seconds: 1));
        expect(samples, 2);
        await backend.dispose();
      }
    });

    testWidgets('probe timeout waits for release and ignores late replies', (
      tester,
    ) async {
      final plan = ValidatedSource.validate(combined, const OpenOptions(), 1);
      for (final (method, seconds, cap) in [('open', 3, 1), ('state', 30, 8)]) {
        final blocked = Completer<Object?>();
        final released = Completer<void>();
        final calls = <String>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call.method);
          if (call.method == method) return blocked.future;
          if (call.method == 'release') await released.future;
          return null;
        });
        final operation = PlaybackOperation(1, Duration(seconds: seconds));
        var done = false;
        final pending = AndroidDolbyBackend.tryOpen(
          plan,
          operation,
        ).whenComplete(() => done = true);
        await tester.pump();
        await tester.pump(Duration(seconds: cap));
        expect(calls, ['open', if (method == 'state') 'state', 'release']);
        expect(done, isFalse);
        released.complete();
        expect(await pending, isNull);
        expect(operation.isCancelled, isFalse);
        blocked.complete(method == 'state' ? video : null);
        await tester.pump();
        expect(calls.last, 'release');
      }
    });

    testWidgets('source cancellation does not become probe fallback', (
      tester,
    ) async {
      final plan = ValidatedSource.validate(combined, const OpenOptions(), 1);
      final operation = PlaybackOperation(1, const Duration(seconds: 3));
      final blocked = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'open') await blocked.future;
        return null;
      });
      final pending = AndroidDolbyBackend.tryOpen(plan, operation);
      await tester.pump();
      operation.cancel();
      await expectLater(pending, throwsA(isA<SourceSuperseded>()));
      blocked.complete();
      await tester.pump();
      expect(calls, ['open', 'release']);
    });
  });

  testWidgets('a rejected Android source releases its paused platform player', (
    tester,
  ) async {
    const channel = MethodChannel('bilisail/dolby_player');
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return call.method == 'state' ? {'failed': true} : null;
    });
    try {
      final plan = ValidatedSource.validate(
        ProgressiveSource(offline()),
        const OpenOptions(),
        1,
      );
      expect(
        await AndroidDolbyBackend.tryOpen(
          plan,
          PlaybackOperation(1, const Duration(seconds: 5)),
        ),
        isNull,
      );
      expect(calls, ['open', 'state', 'release']);
    } finally {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    }
  });

  testWidgets('pending Linux sink queries preserve the current transport', (
    tester,
  ) async {
    bool? accepts;
    final writes = <String>[];
    final output = DesktopDolbyOutput(
      probe: () async => accepts,
      write: (_, value) => writes.add(value),
      isCurrent: () => true,
      rate: 1,
      volume: 100,
      gain: 0,
    );
    try {
      await output.start();
      expect(writes, isEmpty);
      accepts = true;
      await tester.pump(const Duration(seconds: 3));
      accepts = null;
      await tester.pump(const Duration(seconds: 3));
      expect(writes, ['eac3']);
      accepts = false;
      await tester.pump(const Duration(seconds: 3));
      expect(writes, ['eac3', '']);
    } finally {
      output.stop();
    }
  });

  testWidgets('encoded output follows endpoint, volume, gain and speed', (
    tester,
  ) async {
    const channel = MethodChannel('bilisail/audio_passthrough');
    var capable = true;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => capable,
    );
    final writes = <String>[];
    final output = DesktopDolbyOutput(
      write: (key, value) => writes.add('$key=$value'),
      isCurrent: () => true,
      rate: 1,
      volume: 100,
      gain: 0,
    );
    try {
      await output.start();
      expect(writes, ['audio-spdif=eac3']);
      output.volume = 0;
      output.apply();
      output.volume = 100;
      output.rate = 2;
      output.apply();
      output.rate = 1;
      output.gain = -3;
      output.apply();
      expect(writes, ['audio-spdif=eac3', 'audio-spdif=']);
      output.gain = 0;
      output.apply();
      capable = false;
      await tester.pump(const Duration(seconds: 3));
      expect(writes, [
        'audio-spdif=eac3',
        'audio-spdif=',
        'audio-spdif=eac3',
        'audio-spdif=',
      ]);
    } finally {
      output.stop();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    }
  });
}
