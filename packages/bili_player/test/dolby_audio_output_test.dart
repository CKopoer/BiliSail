import 'package:bili_player/android_audio_output.dart';
import 'package:bili_player/src/android_dolby_backend.dart';
import 'package:bili_player/src/dolby_audio_output.dart';
import 'package:bili_player/src/playback_backend.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter/services.dart';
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
