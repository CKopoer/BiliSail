import 'dart:convert';

import '../playback_cache_limits.dart';
import 'player_contract.dart';

/// The pinned backend takes User-Agent and Referer separately from header fields.
({String? userAgent, String? referer, Map<String, String> fields})
nativeMediaHeaders(Map<String, String> headers) {
  String? userAgent, referer;
  final fields = <String, String>{};
  for (final entry in headers.entries) {
    switch (entry.key.toLowerCase()) {
      case 'user-agent':
        userAgent = entry.value;
      case 'referer':
        referer = entry.value;
      default:
        fields[entry.key] = entry.value;
    }
  }
  return (
    userAgent: userAgent,
    referer: referer,
    fields: Map.unmodifiable(fields),
  );
}

/// One mpv timeline with independent video/audio streams. Length prefixes are
/// UTF-8 byte counts: signed URLs and local names may contain EDL delimiters.
String nativeMediaUri(Uri video, [Uri? audio]) {
  if (audio == null) return video.toString();
  String entry(Uri uri) {
    final value = uri.toString();
    return '%${utf8.encode(value).length}%$value';
  }

  return 'edl://!no_chapters;${entry(video)};'
      '!new_stream;!no_chapters;${entry(audio)}';
}

/// mpv restores file-local cache options when a reused player unloads a source.
Map<String, String> nativeCacheOptions({
  required bool live,
  required Duration? window,
  required double rate,
  bool preview = false,
  PlaybackCacheLimits? limits,
}) {
  final budget =
      limits ?? (live ? defaultLiveCacheLimits : defaultVodCacheLimits);
  return {
    'cache': 'yes',
    'cache-on-disk': 'no',
    if (!live && !preview) 'cache-pause-wait': '5',
    ...nativeCacheByteOptions(budget, live: live),
    if (window != null) ...nativeCacheWindowOptions(window, rate),
  };
}

Map<String, String> nativeCacheWindowOptions(Duration window, double rate) {
  final seconds = window.inMicroseconds / 1e6 * rate;
  return {
    'cache-secs': seconds.toStringAsFixed(3),
    'demuxer-hysteresis-secs': (seconds / 1.5).toStringAsFixed(3),
  };
}

/// A muted standby limits readahead until its first presentation. Only the
/// default window is in wall-clock time. Explicit durations are media time.
final class NativeStandbyCache {
  NativeStandbyCache(OpenOptions options)
    : _foreground = options.maxBufferAhead,
      _rate = options.requestedBufferAhead == null ? options.rate : null;

  static const window = Duration(seconds: 5);
  final Duration _foreground;
  double? _rate;

  Map<String, String> retune(double rate) {
    if (_rate == null || _rate == rate) return const {};
    _rate = rate;
    return nativeCacheWindowOptions(window, rate);
  }

  Map<String, String> get foreground =>
      nativeCacheWindowOptions(_foreground, _rate ?? 1);
}

Map<String, String> nativeCacheByteOptions(
  PlaybackCacheLimits limits, {
  required bool live,
}) {
  const mib = 1024 * 1024;
  return {
    'demuxer-max-bytes': (limits.forwardMiB * mib).toString(),
    'demuxer-max-back-bytes': (live ? 0 : limits.backwardMiB * mib).toString(),
  };
}

bool isNativeNetworkError(String message) =>
    message.startsWith('tcp: ffurl_read returned ') ||
    message.startsWith('Failed to open https://') ||
    message.startsWith('Can not open external file https://') ||
    message.startsWith('Failed to open http://') ||
    message.startsWith('Can not open external file http://');
