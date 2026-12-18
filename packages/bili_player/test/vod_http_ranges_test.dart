import 'package:bili_player/src/native_playback_policy.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter_test/flutter_test.dart';

MediaTrack track(String url, [int? bitrate]) => MediaTrack(
  uri: Uri.parse(url),
  requestPolicy: MediaRequestPolicy(
    headers: const {'Referer': 'https://test/'},
  ),
  bandwidth: bitrate,
);

ValidatedSource plan(
  ResolvedMediaSource source, [
  OpenOptions options = const OpenOptions(volume: 0),
]) => ValidatedSource.validate(
  source,
  options,
  1,
  schemes: const {'http', 'https', 'file', 'content'},
);

void main() {
  final video = track('https://one.test/video?sig=a%2Fb;c', 2000000);
  final audio = track('http://two.test/audio', 128000);
  final pair = DashPairSource(video: video, audio: audio);

  test('both DASH streams use one host-independent bounded lavf policy', () {
    final expected = {
      'stream-lavf-o': 'rw_timeout=5000000,multiple_requests=1,initial_request_size=500000,request_size=4000000',
    };
    for (final source in [
      pair,
      DashPairSource(video: video, audio: null, isIntentionallySilent: true),
      DashPairSource(
        video: track('https://three.test/v', 120000),
        audio: track('https://four.test/a', 2000000),
      ),
      ProgressiveSource(video),
    ]) {
      expect(nativeHttpOptions(plan(source)), expected);
    }
    expect(video.uri.toString(), 'https://one.test/video?sig=a%2Fb;c');
    expect(video.requestPolicy.headers, {'Referer': 'https://test/'});
    expect(audio.requestPolicy.headers, video.requestPolicy.headers);
  });

  test('recalculate on each open for rate, cache, preview and new quality', () {
    expect(plan(pair, const OpenOptions(rate: 2)).vodHttpRanges, (
      initialBytes: 1000000,
      requestBytes: 8000000,
    ));
    expect(
      plan(
        pair,
        const OpenOptions(rate: 2, maxBufferAhead: Duration(seconds: 3)),
      ).vodHttpRanges,
      (initialBytes: 500000, requestBytes: 750000),
    );
    expect(plan(DashVideoSource(video)).vodHttpRanges, (
      initialBytes: 500000,
      requestBytes: 1250000,
    ));
    final high = ProgressiveSource(track('https://one.test/video', 50000000));
    expect(
      plan(
        high,
        const OpenOptions(cacheLimits: (forwardMiB: 2, backwardMiB: 0)),
      ).vodHttpRanges,
      (initialBytes: 1048576, requestBytes: 2097152),
    );
    expect(
      plan(
        high,
        const OpenOptions(
          maxBufferAhead: Duration(seconds: 1),
          cacheLimits: (forwardMiB: 1, backwardMiB: 0),
        ),
      ).vodHttpRanges,
      (initialBytes: 1048576, requestBytes: 1048576),
    );
  });

  test('audio-only, missing or invalid bitrate still bounds every request', () {
    for (final bitrate in [audio.bandwidth, null, 0, -1]) {
      final source = ProgressiveSource(
        track('https://audio.test/a', bitrate),
        isAudioOnly: true,
      );
      expect(plan(source).vodHttpRanges, (
        initialBytes: 204800,
        requestBytes: 409600,
      ));
    }
  });

  test(
    'live, manifests and local tracks keep the global transport defaults',
    () {
      for (final source in [
        ProgressiveSource(video, isLive: true),
        ManifestSource(video, isLive: true),
        ManifestSource(video),
        ProgressiveSource(track('content://storage/item')),
        DashPairSource(
          video: track('file:///video'),
          audio: track('file:///audio'),
        ),
      ]) {
        expect(plan(source).vodHttpRanges, isNull);
        expect(nativeHttpOptions(plan(source)), isEmpty);
      }
    },
  );
}
