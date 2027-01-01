import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/media_cdn.dart';
import '../../../domain/video_codec.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/audio_normalization.dart';
import '../../../domain/audio_quality.dart';
import 'playback_timeline.dart';
import 'sponsor_repository.dart';
import '../../../domain/live_stream_preference.dart';

export '../../../domain/video_codec.dart';
export 'playback_timeline.dart';
export '../../../domain/live_stream_preference.dart';

final class PlaybackTrack {
  const PlaybackTrack({
    required this.urls,
    required this.codec,
    required this.bandwidth,
    this.embeddedAudioCodec,
    this.addedRouteLabel,
    this.directedRoutes = const {},
  });

  factory PlaybackTrack.online({
    required List<Uri> urls,
    required MediaCdnPolicy preference,
    required String codec,
    required int bandwidth,
  }) {
    if (preference is DirectedTrafficCdn) {
      final routes = preference.routes(urls);
      return PlaybackTrack(
        urls: List.unmodifiable(routes.keys),
        codec: codec,
        bandwidth: bandwidth,
        directedRoutes: routes,
      );
    }
    final ordered = preference.order(urls);
    return PlaybackTrack(
      urls: ordered,
      codec: codec,
      bandwidth: bandwidth,
      addedRouteLabel: ordered.isEmpty || urls.contains(ordered.first)
          ? null
          : '手动镜像',
    );
  }

  // A manual mirror can only prepend one address.
  final String? addedRouteLabel;
  final Map<Uri, DirectedRoute> directedRoutes;

  bool isCompatible(Uri uri) => directedRoutes[uri]?.action.compatible == true;

  bool fellBackToOrdinary(Uri? uri) =>
      uri != null &&
      directedRoutes.isNotEmpty &&
      isCompatible(urls.first) &&
      !isCompatible(uri);

  String? routeLabel(Uri? selected) {
    if (selected == null) return null;
    final action = directedRoutes[selected]?.action;
    if (action != null) {
      return switch (action) {
        DirectedAction.direct =>
          isTfAddress(selected) ? '接口返回的 TF 线路' : '原始线路（规则允许直连）',
        DirectedAction.proxy => 'B站 TF 代理',
        DirectedAction.mirror => 'B站 TF 镜像',
        DirectedAction.original => '普通线路（已回退）',
        DirectedAction.unsupported => '普通线路（未匹配规则）',
        DirectedAction.excluded => '普通线路（不适用）',
      };
    }
    final origin = selected == urls.firstOrNull ? addedRouteLabel : null;
    final label = isTfAddress(selected) ? 'TF 地址' : '未识别到 TF 标记';
    return origin == null ? label : '$label（$origin）';
  }

  final List<Uri> urls;
  final String codec;
  final String? embeddedAudioCodec;
  final int bandwidth;
}

enum PlaybackMediaKind { dash, progressive, liveHls, liveFlv }

final class PlaybackAudioTrack {
  const PlaybackAudioTrack({required this.quality, required this.track});

  final AudioQualityPreference quality;
  final PlaybackTrack track;
}

String liveLineLabel(int line) => line == 0 ? '主线' : '备线$line';

final class PlaybackMedia {
  const PlaybackMedia({
    required this.video,
    this.cloudPosition,
    required this.audio,
    required this.quality,
    required this.qualities,
    required this.duration,
    required this.headers,
    this.kind = PlaybackMediaKind.dash,
    this.qualityLabels = const {},
    this.voices = const [],
    this.voice = const PlaybackVoice.original(),
    this.loudness,
    this.liveStreams = const [],
    this.liveStream,
    this.liveRoomId,
    this.audioTracks = const [],
    this.isIntentionallySilent = false,
    this.pgcSkipSegments = const [],
  });
  factory PlaybackMedia.live({
    required String? roomId,
    required LivePlaybackStream stream,
    required List<LivePlaybackStream> streams,
    required Map<int, String> qualityLabels,
    required Map<String, String> headers,
  }) => PlaybackMedia(
    liveRoomId: roomId,
    liveStream: stream.preference,
    liveStreams: streams,
    video: PlaybackTrack(
      urls: stream.urls,
      codec: stream.preference.codec,
      bandwidth: 0,
    ),
    audio: null,
    quality: stream.quality,
    qualities: stream.qualities,
    qualityLabels: qualityLabels,
    duration: Duration.zero,
    headers: headers,
    kind: stream.preference.format == 'flv'
        ? PlaybackMediaKind.liveFlv
        : PlaybackMediaKind.liveHls,
  );

  final PlaybackTrack video;
  final PlaybackTrack? audio;

  /// Only applies to a new visit. A zero position explicitly restarts playback.
  final Duration? cloudPosition;

  /// Use the selected representation, including offline selections and Dolby
  /// codec hints, rather than the requested quality that may have fallen back.
  bool get isDolbyVision =>
      quality == 126 ||
      VideoCodecPreference.fromCodec(video.codec) ==
          VideoCodecPreference.dolbyVision;

  bool get isHdr => quality == 125 || quality == 129 || isDolbyVision;

  bool get hasDolbyAudio =>
      audioQuality == AudioQualityPreference.dolby ||
      AudioQualityPreference.identify(
            0,
            audio?.codec ?? video.embeddedAudioCodec ?? '',
          ) ==
          AudioQualityPreference.dolby;

  /// Whether the resolver confirmed a complete video with no audio resource.
  final bool isIntentionallySilent;
  final List<PlaybackAudioTrack> audioTracks;
  AudioQualityPreference? get audioQuality => audioTracks
      .where((option) => identical(option.track, audio))
      .firstOrNull
      ?.quality;

  PlaybackMedia selectAudioQuality(AudioQualityPreference preference) {
    if (kind != PlaybackMediaKind.dash || audioTracks.isEmpty) return this;
    final selected = preference.fallbackOrder
        .map(
          (quality) => audioTracks
              .where((option) => option.quality == quality)
              .firstOrNull,
        )
        .whereType<PlaybackAudioTrack>()
        .firstOrNull;
    if (selected == null || identical(selected.track, audio)) return this;
    return PlaybackMedia(
      video: video,
      cloudPosition: cloudPosition,
      audio: selected.track,
      audioTracks: audioTracks,
      kind: kind,
      quality: quality,
      qualities: qualities,
      qualityLabels: qualityLabels,
      duration: duration,
      headers: headers,
      voices: voices,
      voice: voice,
      loudness: loudness,
      liveStreams: liveStreams,
      liveStream: liveStream,
      liveRoomId: liveRoomId,
      pgcSkipSegments: pgcSkipSegments,
    );
  }

  final PlaybackMediaKind kind;
  final Map<int, String> qualityLabels;
  final int quality;
  final List<int> qualities;
  final Duration duration;
  final Map<String, String> headers;
  final List<PlaybackVoice> voices;
  final PlaybackVoice voice;
  final AudioLoudness? loudness;
  final List<LivePlaybackStream> liveStreams;
  final LiveStreamPreference? liveStream;
  final String? liveRoomId;
  final List<SponsorSegment> pgcSkipSegments;
}

final class LivePlaybackStream {
  const LivePlaybackStream({
    required this.preference,
    required this.urls,
    required this.quality,
    required this.qualities,
  });
  final LiveStreamPreference preference;
  final List<Uri> urls;
  final int quality;
  final List<int> qualities;

  static LivePlaybackStream? select(
    List<LivePlaybackStream> streams,
    LiveStreamPreference preference,
  ) {
    if (preference.isAutomatic) return streams.firstOrNull;
    final protocols = streams.where(
      (s) => s.preference.protocol == preference.protocol,
    );
    final formats = protocols.where(
      (s) => s.preference.format == preference.format,
    );
    return formats
            .where((s) => s.preference.codec == preference.codec)
            .firstOrNull ??
        formats.firstOrNull ??
        protocols.firstOrNull ??
        streams.firstOrNull;
  }
}

final class PlaybackVoice {
  const PlaybackVoice({
    required this.languageCode,
    required this.label,
    required this.productionType,
    this.subtitleLanguage = '',
    this.videoDetext = false,
    this.videoMouthShapeChange = false,
  });
  const PlaybackVoice.original()
    : languageCode = '',
      label = '原声',
      productionType = 0,
      subtitleLanguage = '',
      videoDetext = false,
      videoMouthShapeChange = false;
  final String languageCode, label, subtitleLanguage;
  final int productionType;
  final bool videoDetext, videoMouthShapeChange;
  bool get isOriginal => productionType == 0 && languageCode.isEmpty;
  String get key => '$productionType:$languageCode';
}

final class TimedComment {
  const TimedComment({
    required this.id,
    required this.position,
    required this.text,
    required this.mode,
    required this.color,
    required this.fontSize,
    this.interactionCid,
    this.weight = 0,
    this.colorful = false,
  });
  final String id;
  final Duration position;
  final String text;
  final int mode;
  final int color;
  final double fontSize;
  final int? interactionCid;
  final int weight;
  final bool colorful;
}

final class SubtitleTrack {
  const SubtitleTrack(
    this.label,
    this.uri, {
    this.id = '',
    this.languageCode = '',
    this.type,
    this.aiType,
    this.aiStatus,
  });
  final String label;
  final Uri uri;
  final String id, languageCode;
  final int? type, aiType, aiStatus;
  bool get isAi => type == 1 || languageCode.toLowerCase().startsWith('ai-');
  String get preferenceKey => languageCode.isEmpty ? label : languageCode;
}

/// Optional online capability; offline and content resolvers keep their contract.
abstract interface class VoicePlaybackRepository {
  /// Resolve a fresh pair for this voice, even for the original language.
  Future<PlaybackMedia> resolveVoice(
    VideoId video,
    String cid, {
    required PlaybackVoice voice,
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
  });
}

final class SubtitleCue {
  const SubtitleCue(this.start, this.end, this.text);
  final Duration start;
  final Duration end;
  final String text;
}

final class PlaybackMetadata {
  const PlaybackMetadata({
    required this.subtitles,
    required this.chapters,
    this.cloudPosition,
    this.loginMid,
    this.subtitleFailure,
    this.chapterFailure,
  });
  final List<SubtitleTrack> subtitles;
  final List<VideoChapter> chapters;
  final Duration? cloudPosition;
  final String? loginMid;
  final AppFailure? subtitleFailure, chapterFailure;

  Duration? positionFor(String scope) =>
      loginMid == null || (loginMid != '0' && scope == 'user:$loginMid')
      ? cloudPosition
      : null;
}

abstract interface class PlaybackMetadataRepository {
  Future<PlaybackMetadata> metadata(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  });
  Future<VideoStoryboard?> storyboard(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  });
}

abstract interface class PlaybackViewerRepository {
  Future<String?> onlineViewers(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  });
}

abstract interface class PlaybackRepository {
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  });
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  });
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  });
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  });
}

abstract interface class PlaybackProgressStore {
  /// Null means no record; zero is an existing rewind/completed record.
  Future<Duration?> read(String scope, VideoId video, String cid);
  Future<void> write(
    String scope,
    VideoSummary video,
    VideoPart part,
    Duration position,
    Duration duration, {
    String? episodeId,
  });
}
