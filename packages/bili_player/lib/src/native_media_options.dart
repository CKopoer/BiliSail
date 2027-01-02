import 'dart:convert';
import 'dart:math' as math;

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

/// Expand only the default online window, never the user's byte budget.
/// Position deltas avoid counting time spent paused or waiting for the network.
final class NativeVodCache {
  NativeVodCache({
    required this.bitsPerSecond,
    required this.limits,
    required double rate,
  }) : _rate = rate,
       _applied = 16 * rate;

  final int bitsPerSecond;
  PlaybackCacheLimits limits;
  double _rate, _applied;
  double _played = 0, _atRate = 0;
  Duration? _position;
  (int, double, int)? _lastPlan;

  void interrupt() {
    _position = null;
    _atRate = 0;
  }

  Map<String, String>? advance(PlaybackSnapshot snapshot) {
    if (snapshot.phase != PlaybackPhase.playing ||
        !snapshot.desiredPlaying ||
        snapshot.isSeeking ||
        snapshot.isBuffering) {
      interrupt();
      return null;
    }
    final previous = _position;
    _position = snapshot.position;
    final rate = snapshot.rate;
    if (rate != _rate) {
      _rate = rate;
      _atRate = 0;
      return null;
    }
    if (previous == null) return null;
    final elapsed =
        (snapshot.position - previous).inMicroseconds / (rate * 1e6);
    if (elapsed <= 0 || elapsed > 2) {
      if (elapsed != 0) _atRate = 0;
      return null;
    }
    _played += elapsed;
    _atRate += elapsed;
    // Debounce speed gestures. A pause or seek never shrinks a full window.
    if (_atRate < 2) return null;
    final seconds =
        _played >= 60 && snapshot.duration >= const Duration(minutes: 3)
        ? 60
        : _played >= 12
        ? 30
        : 16;
    final plan = (seconds, rate, limits.forwardMiB);
    if (_lastPlan == plan) return null;
    _lastPlan = plan;
    final capacity = bitsPerSecond > 0
        ? limits.forwardMiB * 8 * 1024 * 1024 / bitsPerSecond
        : 0.0;
    // Keep the original floor for VBR. mpv enforces the hard byte ceiling.
    final target = math.max(
      16 * rate,
      math.min(capacity, math.min(120.0, seconds * rate)),
    );
    // Adjust prefetch independently of the fixed native resume threshold.
    if (target == _applied) return null;
    _applied = target;
    return nativeCacheWindowOptions(
      Duration(microseconds: (target * 1e6).round()),
      1,
    );
  }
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
