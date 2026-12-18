import 'dart:math' as math;

import '../playback_cache_limits.dart';
import 'player_contract.dart';

/// In-memory preparation plan. Never serialize media addresses or headers.
final class ValidatedSource {
  const ValidatedSource({
    required this.source,
    required this.options,
    required this.media,
    this.audio,
    this.requiresVideo = false,
    this.audioOnly = false,
    this.silent = false,
    this.live = false,
  });

  final ResolvedMediaSource source;
  final OpenOptions options;
  final MediaTrack media;
  final MediaTrack? audio;
  final bool requiresVideo, audioOnly, silent, live;

  /// A single mpv EDL has one set of HTTP options. Size both streams for
  /// the faster track, with independent offsets managed by each reader.
  ({int initialBytes, int requestBytes})? get vodHttpRanges {
    if (live || source is ManifestSource) return null;
    int? bandwidth;
    for (final track in [media, ?audio]) {
      if (track.uri.scheme == 'http' || track.uri.scheme == 'https') {
        bandwidth = math.max(bandwidth ?? 0, track.bandwidth ?? 0);
      }
    }
    if (bandwidth == null) return null;

    // At normal speed, 16 seconds is twice the numeric bitrate in bit/s.
    // Probe with a shorter window, then let the transport continue at the
    // steady size. Respect a shorter media cache window (e.g. previews).
    const mib = 1024 * 1024;
    const minimumBitrate = 204800;
    final bytesPerSecond = math.max(minimumBitrate, bandwidth) / 8;
    final budget =
        (options.cacheLimits ?? defaultVodCacheLimits).forwardMiB * mib;
    final rate = options.requestedBufferAhead == null ? options.rate : 1.0;
    final seconds = math.min(16.0, options.maxBufferAhead.inMicroseconds / 1e6);
    final requestBytes = (bytesPerSecond * seconds * rate)
        .clamp(400 * 1024, budget)
        .round();
    final initialBytes = (bytesPerSecond * 2 * rate)
        .clamp(200 * 1024, math.min(mib, requestBytes))
        .round();
    return (initialBytes: initialBytes, requestBytes: requestBytes);
  }

  static bool validGain(double value) =>
      value.isFinite && value >= -60 && value <= 30;

  static ValidatedSource validate(
    ResolvedMediaSource source,
    OpenOptions options,
    int generation, {
    Set<String> schemes = const {'http', 'https', 'file'},
  }) {
    Never invalid(
      String message, [
      PlayerFailureKind kind = PlayerFailureKind.invalidSource,
    ]) => throw PlayerFailure(kind, message, generation);
    final cacheLimits = options.cacheLimits;
    if (options.startPosition < Duration.zero ||
        options.openTimeout <= Duration.zero ||
        !options.rate.isFinite ||
        options.rate <= 0 ||
        !options.volume.isFinite ||
        options.volume < 0 ||
        options.volume > 100 ||
        !validGain(options.audioGainDb) ||
        options.maxBufferAhead <= Duration.zero ||
        options.maxBufferAhead > OpenOptions.maximumBufferAhead ||
        (cacheLimits != null && !isValidPlaybackCacheLimits(cacheLimits))) {
      invalid('无效的播放参数');
    }
    final (
      media,
      audio,
      requiresVideo,
      audioOnly,
      silent,
      live,
    ) = switch (source) {
      ProgressiveSource(:final media, :final isAudioOnly, :final isLive) => (
        media,
        null,
        // A combined download or HDR video cannot become an audio-only
        // success when the platform skips an unsupported video track.
        !isAudioOnly && (media.embeddedAudioCodec != null || media.isHdr),
        isAudioOnly,
        false,
        isLive,
      ),
      ManifestSource(:final media, :final isLive) => (
        media,
        null,
        false,
        false,
        false,
        isLive,
      ),
      DashPairSource(
        :final video,
        :final audio,
        :final isIntentionallySilent,
      ) =>
        (
          video,
          audio,
          true,
          false,
          audio == null && isIntentionallySilent,
          false,
        ),
      DashVideoSource(:final video) => (video, null, true, false, true, false),
    };
    if (source is DashPairSource && audio == null && !silent) {
      invalid('DASH 音轨缺失');
    }
    if (source is DashVideoSource && options.volume != 0) invalid('无音轨预览必须静音');
    for (final track in [media, ?audio]) {
      if (!schemes.contains(track.uri.scheme) ||
          track.uri.userInfo.isNotEmpty ||
          (track.uri.scheme != 'file' && track.uri.host.isEmpty)) {
        invalid('不支持的媒体地址');
      }
      final names = <String>{};
      for (final entry in track.requestPolicy.headers.entries) {
        final name = entry.key.toLowerCase();
        if (!{'user-agent', 'referer', 'origin', 'accept'}.contains(name) ||
            !names.add(name) ||
            entry.key.contains(RegExp(r'[\r\n]')) ||
            entry.value.contains(RegExp(r'[\r\n]'))) {
          invalid('不支持的媒体请求头', PlayerFailureKind.unsupportedHeaders);
        }
      }
    }
    Map<String, String> headers(MediaTrack track) => {
      for (final entry in track.requestPolicy.headers.entries)
        entry.key.toLowerCase(): entry.value,
    };
    final first = headers(media);
    if (audio != null) {
      final second = headers(audio);
      if (first.length != second.length ||
          first.entries.any((entry) => second[entry.key] != entry.value)) {
        invalid('分轨请求头必须相同', PlayerFailureKind.unsupportedHeaders);
      }
    }
    const previewWindow = Duration(seconds: 5);
    // MediaCodec direct output bypasses mpv's color conversion. Flutter's
    // texture has no HDR passthrough contract, so use the GPU renderer while
    // retaining the requested decoder. Normalize before allocation/reuse.
    final androidOutput = !audioOnly && media.isHdr
        ? AndroidVideoOutputMode.renderedTexture
        : options.androidVideoOutput;
    final effectiveOptions =
        live ||
            androidOutput != options.androidVideoOutput ||
            (source is DashVideoSource &&
                options.maxBufferAhead > previewWindow)
        ? OpenOptions(
            startPosition: live ? Duration.zero : options.startPosition,
            play: options.play,
            rate: live ? 1 : options.rate,
            volume: options.volume,
            audioGainDb: options.audioGainDb,
            videoDecoding: options.videoDecoding,
            androidVideoOutput: androidOutput,
            openTimeout: options.openTimeout,
            hasNetworkAlternative: options.hasNetworkAlternative,
            androidAudioOutput: options.androidAudioOutput,
            cacheLimits: options.cacheLimits,
            retainPresentation: options.retainPresentation,
            preload: options.preload,
            maxBufferAhead: source is DashVideoSource
                ? previewWindow
                : options.requestedBufferAhead,
          )
        : options;
    return ValidatedSource(
      source: source,
      options: effectiveOptions,
      media: media,
      audio: audio,
      requiresVideo: requiresVideo,
      audioOnly: audioOnly,
      silent: silent,
      live: live,
    );
  }
}
