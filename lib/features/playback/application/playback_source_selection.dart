import 'package:bili_player/bili_player.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/media_cdn.dart';
import '../domain/playback_repository.dart';
import 'vod_route_health.dart';

/// Re-signed lines may have moved. A pinned stream must still have the
/// original endpoint and media path, never just the same array index.
int? refreshedLiveLine(
  PlaybackMedia previous,
  PlaybackMedia fresh, {
  required Uri? pinned,
  required Set<Uri> tried,
  required bool requireNewAddress,
}) {
  if (fresh.liveRoomId != previous.liveRoomId ||
      fresh.kind != previous.kind ||
      fresh.quality != previous.quality ||
      fresh.liveStream != previous.liveStream ||
      fresh.video.codec != previous.video.codec) {
    return null;
  }
  int? fallback;
  final now = DateTime.now();
  for (final (index, uri) in fresh.video.urls.indexed) {
    if (mediaAddressNeedsRefresh(uri, now)) continue;
    if (pinned != null &&
        (uri.host != pinned.host ||
            uri.port != pinned.port ||
            uri.scheme != pinned.scheme ||
            uri.path != pinned.path)) {
      continue;
    }
    if (!tried.contains(uri)) return index;
    if (!requireNewAddress) fallback ??= index;
  }
  return fallback;
}

/// Selects the actual CDN line and media tracks for one resolved request.
({ResolvedMediaSource source, int liveLineIndex}) selectPlaybackSource(
  PlaybackMedia resolved, {
  required bool requestedAudioOnly,
  required bool isLive,
  required int requestedLiveLine,
  VodRoute? vodRoute,
}) {
  final policy = MediaRequestPolicy(headers: resolved.headers);
  final audio = resolved.audio;
  final audioUri = vodRoute?.audio ?? audio?.urls.firstOrNull;
  final audioTrack = audio != null && audioUri != null
      ? MediaTrack(
          uri: audioUri,
          requestPolicy: policy,
          codec: audio.codec,
          bandwidth: audio.bandwidth,
        )
      : null;
  if (requestedAudioOnly) {
    if (isLive ||
        resolved.kind != PlaybackMediaKind.dash ||
        audioTrack == null) {
      throw const AppFailure(AppFailureKind.playback, '当前内容没有独立音轨，请返回视频播放');
    }
    return (
      source: ProgressiveSource(audioTrack, isAudioOnly: true),
      liveLineIndex: 0,
    );
  }
  if (resolved.video.urls.isEmpty) {
    throw const AppFailure(AppFailureKind.playback, '未取得视频播放地址');
  }
  if (resolved.kind == PlaybackMediaKind.dash &&
      audioTrack == null &&
      !resolved.isIntentionallySilent) {
    throw const AppFailure(AppFailureKind.playback, '未取得点播音频轨道');
  }
  // Live lines follow url_info order, independently of VOD CDN preferences.
  final liveLineIndex =
      isLive &&
          requestedLiveLine >= 0 &&
          requestedLiveLine < resolved.video.urls.length
      ? requestedLiveLine
      : 0;
  final video = MediaTrack(
    uri: vodRoute?.video ?? resolved.video.urls[liveLineIndex],
    requestPolicy: policy,
    codec: resolved.video.codec,
    embeddedAudioCodec: resolved.video.embeddedAudioCodec,
    bandwidth: resolved.video.bandwidth,
    isHdr: resolved.isHdr,
    isDolbyVision: resolved.isDolbyVision,
  );
  final source = switch (resolved.kind) {
    PlaybackMediaKind.dash => DashPairSource(
      video: video,
      audio: audioTrack,
      isIntentionallySilent: resolved.isIntentionallySilent,
      duration: resolved.duration,
    ),
    PlaybackMediaKind.liveHls => ManifestSource(video, isLive: true),
    PlaybackMediaKind.liveFlv ||
    PlaybackMediaKind.progressive => ProgressiveSource(video, isLive: isLive),
  };
  return (source: source, liveLineIndex: liveLineIndex);
}
