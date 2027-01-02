import 'dart:convert';

import 'package:bili_player/src/native_media_options.dart';
import 'package:bili_player/src/player_contract.dart';
import 'package:bili_player/src/player_diagnostics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final limited in [false, true]) {
    test(
      'repeated cache waits retune only the next refill, byte pressure=$limited',
      () {
        final cache = NativeVodCache(
          bitsPerSecond: 2000000,
          rate: 2,
          limits: (forwardMiB: 16, backwardMiB: 8),
        );
        final waits = <String>[];
        void play(int start, int end) {
          for (var i = start; i <= end; i++) {
            final options = cache.advance(
              PlaybackSnapshot(
                phase: PlaybackPhase.playing,
                desiredPlaying: true,
                generation: 1,
                position: Duration(seconds: i * 2),
                duration: const Duration(minutes: 3),
                rate: 2,
              ),
            );
            if (options?['cache-pause-wait'] case final wait?) waits.add(wait);
          }
        }

        void pause() {
          cache.interrupt();
          for (var i = 0; i < 3; i++) {
            cache.observeWait(
              NativePlaybackState(
                pausedForCache: true,
                cacheReading: true,
                cacheEof: false,
                cacheDurationMs: 0,
                cacheBytes: limited ? 16000000 : 1024,
              ),
            );
          }
        }

        play(0, 6);
        pause();
        play(7, 12);
        expect(waits, isEmpty);
        pause();
        play(13, 14);
        expect(waits, isEmpty);
        play(15, 65);
        expect(waits, limited ? isEmpty : ['8', '6', '5']);
      },
    );
  }
  test('default VOD readahead grows with playback, honors bytes and ignores short speed gestures', () {
    final cache = NativeVodCache(
      bitsPerSecond: 2 * 1024 * 1024,
      rate: 1,
      limits: (forwardMiB: 16, backwardMiB: 8),
    );
    Map<String, String>? tick(int position, [double rate = 1]) => cache.advance(
      PlaybackSnapshot(
        phase: PlaybackPhase.playing,
        desiredPlaying: true,
        generation: 1,
        position: Duration(seconds: position),
        duration: const Duration(minutes: 5),
        rate: rate,
      ),
    );
    for (var i = 0; i < 12; i++) {
      expect(tick(i), isNull);
    }
    expect(tick(12), {
      'cache-secs': '30.000',
      'demuxer-hysteresis-secs': '20.000',
    });
    cache.interrupt();
    expect(tick(100), isNull);
    expect(tick(101, 3), isNull);
    expect(tick(104, 3), isNull);
    for (var i = 105; i < 150; i++) {
      expect(tick(i), isNull);
    }
    expect(tick(150, 2), isNull);
    expect(tick(152, 2), isNull);
    expect(tick(154, 2)?['cache-secs'], '60.000');
    expect(tick(156, 2)?['cache-secs'], '64.000');
    cache.limits = (forwardMiB: 1, backwardMiB: 0);
    expect(tick(158, 2)?['cache-secs'], '32.000');
    expect(tick(160, 2), isNull);
  });
  test('only SDK network read and network open errors can request a retry', () {
    for (final message in [
      'tcp: ffurl_read returned -5',
      'Failed to open https://media.test',
      'Can not open external file http://media.test',
    ]) {
      expect(isNativeNetworkError(message), true);
    }
    for (final message in [
      'tcp: connection established',
      'Invalid NAL unit size',
      'Failed to open file:///offline.mp4',
      'Could not open codec',
      'End of file',
    ]) {
      expect(isNativeNetworkError(message), false);
    }
  });
  test('VOD scales the time window and live only reserves forward bytes', () {
    final vod = nativeCacheOptions(
      live: false,
      window: const Duration(seconds: 16),
      rate: 2,
    );
    expect(vod['cache-secs'], '32.000');
    expect(vod['demuxer-hysteresis-secs'], '21.333');
    expect(vod['cache-pause-wait'], '5');
    expect(vod['demuxer-max-bytes'], '16777216');
    expect(vod['demuxer-max-back-bytes'], '8388608');
    final live = nativeCacheOptions(live: true, window: null, rate: 1);
    expect(live.containsKey('cache-pause-wait'), false);
    expect(live.containsKey('cache-secs'), false);
    expect(live.containsKey('demuxer-hysteresis-secs'), false);
    expect(live['demuxer-max-bytes'], '16777216');
    expect(live['demuxer-max-back-bytes'], '0');
  });
  test(
    'standby and promotion use the latest rate without changing byte limits',
    () {
      final cache = NativeStandbyCache(
        const OpenOptions(rate: 2, preload: true),
      );
      expect(cache.retune(2), isEmpty);
      expect(cache.retune(3), {
        'cache-secs': '15.000',
        'demuxer-hysteresis-secs': '10.000',
      });
      expect(cache.retune(3), isEmpty);
      expect(cache.foreground, {
        'cache-secs': '48.000',
        'demuxer-hysteresis-secs': '32.000',
      });
    },
  );
  test('an explicit standby window stays in media time', () {
    final cache = NativeStandbyCache(
      const OpenOptions(
        rate: 2,
        preload: true,
        maxBufferAhead: Duration(seconds: 9),
      ),
    );
    expect(cache.retune(3), isEmpty);
    expect(cache.foreground['cache-secs'], '9.000');
  });
  test('card previews use the native default rebuffer threshold', () {
    final preview = nativeCacheOptions(
      live: false,
      window: const Duration(seconds: 5),
      rate: 1,
      preview: true,
    );
    expect(preview.containsKey('cache-pause-wait'), false);
  });
  test('per-source limits use MiB and live discards backward data', () {
    const limits = (forwardMiB: 24, backwardMiB: 9);
    final vod = nativeCacheOptions(
      live: false,
      window: null,
      rate: 1,
      limits: limits,
    );
    final live = nativeCacheOptions(
      live: true,
      window: null,
      rate: 1,
      limits: limits,
    );
    expect(vod['demuxer-max-bytes'], '25165824');
    expect(vod['demuxer-max-back-bytes'], '9437184');
    expect(live['demuxer-max-bytes'], '25165824');
    expect(live['demuxer-max-back-bytes'], '0');
  });
  test(
    'native headers split special fields without changing signed values',
    () {
      final headers = nativeMediaHeaders({
        'uSeR-AgEnT': 'BiliSail test',
        'REFERER': 'https://example.test/a?x=1%2F2',
        'Range': 'bytes=0-',
        'X-Test': 'a,b;c',
      });
      expect(headers.userAgent, 'BiliSail test');
      expect(headers.referer, 'https://example.test/a?x=1%2F2');
      expect(headers.fields, {'Range': 'bytes=0-', 'X-Test': 'a,b;c'});
      expect(() => headers.fields.clear(), throwsUnsupportedError);
      expect(nativeMediaHeaders({}).userAgent, isNull);
    },
  );

  test(
    'EDL entries preserve signed URL delimiters and local Unicode paths',
    () {
      for (final (video, audio) in [
        (
          Uri.parse('https://cdn.example:4483/a%2Fb.m4s?k=1;2&v=x:y%2Fz'),
          Uri.parse('https://cdn.example/a.m4s?sig=a,b;%25'),
        ),
        (Uri.file('/媒体/视频;1.mp4'), Uri.file('/媒体/音频,2.m4a')),
        (Uri.parse('fd://12'), Uri.parse('fd://13')),
      ]) {
        final edl = nativeMediaUri(video, audio);
        final bytes = utf8.encode(edl);
        var offset = utf8.encode('edl://!no_chapters;').length;
        String entry() {
          expect(bytes[offset++], 37);
          final start = offset;
          while (bytes[offset] != 37) {
            offset++;
          }
          final length = int.parse(utf8.decode(bytes.sublist(start, offset++)));
          final value = utf8.decode(bytes.sublist(offset, offset + length));
          offset += length;
          return value;
        }

        expect(entry(), video.toString());
        const separator = ';!new_stream;!no_chapters;';
        expect(
          utf8.decode(bytes.sublist(offset, offset + separator.length)),
          separator,
        );
        offset += separator.length;
        expect(entry(), audio.toString());
        expect(offset, bytes.length);
      }
    },
  );
  test('single-track, live and audio-only inputs keep the original URI', () {
    for (final uri in [
      Uri.parse('https://example.test/live.m3u8?a=1;2'),
      Uri.file('/媒体/音频.m4a'),
    ]) {
      expect(nativeMediaUri(uri), uri.toString());
    }
  });
}
