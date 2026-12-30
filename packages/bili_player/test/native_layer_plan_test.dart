import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/native_layer_plan.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const auto = NativeVideoOutputMode.layered;
  const compat = NativeVideoOutputMode.compatible;
  const gpu = NativeVideoOutputMode.layeredGpu;
  List<NativeLayerCandidate> plan({
    NativeVideoOutputMode mode = auto,
    bool apple = false,
    bool hdr = false,
    bool dolby = false,
    String display = 'srgb',
    String source = 'bt.1886',
    String primaries = 'bt.709',
    String? matrix,
    bool allowDirect = true,
  }) => nativeLayerCandidates(
    mode: mode,
    apple: apple,
    hdr: hdr,
    dolby: dolby,
    display: display,
    source: source,
    primaries: primaries,
    matrix: matrix ?? (hdr ? 'bt.2020-ncl' : 'bt.709'),
    allowDirect: allowDirect,
  ).toList();
  const directSdr = (transfer: 'srgb', layered: true, direct: true);
  const gpuSdr = (transfer: 'srgb', layered: true, direct: false);
  const gpuPq = (transfer: 'pq', layered: true, direct: false);
  const fallbackPq = (transfer: 'pq', layered: false, direct: false);

  test('compatible mode retains HDR but never opts SDR into a native host', () {
    expect(plan(mode: compat), isEmpty);
    expect(plan(mode: compat, hdr: true, display: 'pq'), [fallbackPq]);
    expect(plan(display: 'pq'), isEmpty);
    expect(plan(display: 'unknown', hdr: true), isEmpty);
  });
  test(
    'SDR negotiates the direct path first and can disable just the producer',
    () {
      for (final apple in [false, true]) {
        expect(plan(apple: apple), [directSdr, gpuSdr]);
        expect(plan(apple: apple, mode: gpu), [gpuSdr]);
        expect(plan(apple: apple, allowDirect: false), [gpuSdr]);
        expect(plan(apple: apple, source: 'unknown'), [gpuSdr]);
        expect(plan(apple: apple, matrix: 'bt.601'), [gpuSdr]);
        expect(plan(apple: apple, matrix: ''), [gpuSdr]);
        expect(plan(apple: apple, primaries: 'bt.2020'), [gpuSdr]);
      }
    },
  );
  test('Dolby never enters an unguarded direct renderer', () {
    for (final source in ['pq', 'hlg']) {
      for (final apple in [false, true]) {
        expect(
          plan(
            apple: apple,
            hdr: true,
            source: source,
            primaries: 'bt.2020',
            display: 'pq',
            dolby: true,
          ),
          [gpuPq, if (apple) fallbackPq],
        );
      }
    }
  });
  test(
    'Apple HLG keeps native transfer and falls back to the mapped PQ layer',
    () {
      expect(
        plan(
          apple: true,
          hdr: true,
          display: 'pq',
          source: 'hlg',
          primaries: 'bt.2020',
        ),
        [(transfer: 'hlg', layered: true, direct: true), gpuPq, fallbackPq],
      );
      expect(plan(apple: true, hdr: true, source: 'pq', primaries: 'bt.2020'), [
        gpuSdr,
        (transfer: 'srgb', layered: false, direct: false),
      ]);
      expect(
        plan(hdr: true, display: 'pq', source: 'pq', primaries: 'bt.2020'),
        [gpuPq],
      );
    },
  );
  test(
    'opening policy isolates previews, preloads, live and software playback',
    () {
      final video = MediaTrack(
        uri: Uri.parse('file:///v.mp4'),
        requestPolicy: MediaRequestPolicy(),
      );
      final audio = MediaTrack(
        uri: Uri.parse('file:///a.m4a'),
        codec: 'ec-3',
        requestPolicy: MediaRequestPolicy(),
      );
      const requested = OpenOptions(
        nativeVideoOutput: auto,
        volume: 0,
        audioGainDb: -3,
      );
      for (final source in <ResolvedMediaSource>[
        DashVideoSource(video),
        ProgressiveSource(video, isLive: true),
        ManifestSource(video, isLive: true),
        ProgressiveSource(audio, isAudioOnly: true),
      ]) {
        final options = ValidatedSource.validate(source, requested, 1).options;
        expect(options.nativeVideoOutput, compat);
        expect(options.audioGainDb, -3);
      }
      final pair = DashPairSource(video: video, audio: audio);
      for (final options in [
        const OpenOptions(nativeVideoOutput: auto, preload: true),
        const OpenOptions(
          nativeVideoOutput: auto,
          videoDecoding: VideoDecodingMode.software,
        ),
      ]) {
        expect(
          ValidatedSource.validate(pair, options, 1).options.nativeVideoOutput,
          compat,
        );
      }
      final vod = ValidatedSource.validate(pair, requested, 1);
      expect(vod.options.nativeVideoOutput, auto);
      expect(vod.audio, same(audio));
      expect(vod.options.volume, 0);
      expect(vod.options.audioGainDb, -3);
    },
  );
}
