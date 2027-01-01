import 'dart:convert';
import 'dart:typed_data';

import '../../../domain/app_failure.dart';
import '../../../domain/audio_quality.dart';
import '../../../domain/video.dart';
import '../../pgc/domain/pgc_repository.dart';
import '../../playback/domain/playback_repository.dart';

enum DownloadStatus {
  queued,
  resolving,
  downloading,
  verifying,
  muxing,
  paused,
  failed,
  completed,
}

enum DownloadTrackKind {
  video,
  audio;

  String get fileName => '$name.m4s';
}

enum DownloadOutput {
  separate,
  mp4,
  mkv;

  bool get isMerged => this != separate;
  String get fileName => switch (this) {
    separate => throw StateError('Separate tracks have no merged file'),
    mp4 => 'media.mp4',
    mkv => 'media.mkv',
  };
  String get label => switch (this) {
    separate => '音视频分轨',
    mp4 => '合并 MP4',
    mkv => '合并 MKV',
  };
}

/// Permanent content identity. Signed URLs and credentials are never stored.
final class DownloadItem {
  const DownloadItem({
    required this.video,
    required this.part,
    this.aid,
    this.episodeId,
    this.seasonId,
    this.work,
    this.section,
    this.episodeTitle,
    this.episodeLongTitle,
  });
  final VideoSummary video;
  final VideoPart part;
  final String? aid, episodeId, seasonId;
  final DownloadWork? work;
  final String? section, episodeTitle, episodeLongTitle;

  /// PGC downloads may also carry a BV, but belong on the episode page.
  Uri? get onlineLocation {
    if (!isValid) return null;
    if (episodeId != null) return Uri(path: '/pgc/episode/$episodeId');
    return Uri(
      path: '/video/${video.id.value}',
      queryParameters: {'cid': part.cid},
    );
  }

  String get displayPartTitle {
    final short = episodeTitle?.trim() ?? '',
        long = episodeLongTitle?.trim() ?? '';
    if (short.isEmpty) return long.isEmpty ? part.title : long;
    final label = RegExp(r'^[0-9]+$').hasMatch(short) ? '第 $short 集' : short;
    return long.isEmpty || short == long ? label : '$label · $long';
  }

  String get workKey => seasonId != null
      ? 'season:$seasonId'
      : episodeId != null
      ? 'episode:$episodeId'
      : 'video:${video.id.value}';
  DownloadCategory category(DownloadWork? metadata) => episodeId == null
      ? DownloadCategory.video
      : switch (metadata?.seasonType) {
          1 => DownloadCategory.bangumi,
          4 => DownloadCategory.guochuang,
          _ => DownloadCategory.cinema,
        };
  String get key =>
      '${episodeId == null ? 'video:${video.id.value}' : 'episode:$episodeId'}:${part.cid}';
  bool get isValid =>
      (episodeId != null || video.id.isValid) &&
      RegExp(r'^[1-9][0-9]*$').hasMatch(part.cid) &&
      (episodeId == null || RegExp(r'^[1-9][0-9]*$').hasMatch(episodeId ?? ''));

  static List<DownloadItem> fromVideo(VideoDetail detail) {
    final collection = detail.collection;
    final position =
        collection?.entries.indexWhere(
          (entry) => entry.id == detail.summary.id,
        ) ??
        -1;
    return _videoParts(
      detail,
      collection: position < 0 ? null : collection,
      position: position < 0 ? null : position,
    );
  }

  static List<DownloadItem> _videoParts(
    VideoDetail detail, {
    required VideoCollection? collection,
    required int? position,
  }) {
    final seen = <String>{};
    final parts = detail.parts.where((part) => seen.add(part.cid)).toList();
    final work = DownloadWork(
      description: detail.description,
      partCount: parts.length,
      collectionId: collection?.id,
      collectionTitle: collection?.title,
      collectionPosition: position,
    );
    return List.unmodifiable([
      for (final part in parts)
        DownloadItem(
          video: detail.summary,
          part: part,
          aid: detail.aid,
          work: work,
        ),
    ]);
  }

  static List<DownloadItem> fromSeason(PgcSeason season) {
    final work = DownloadWork(
      description: season.description,
      seasonType: season.type,
    );
    return List.unmodifiable([
      for (final (index, episode) in season.episodes.indexed)
        if (episode.available &&
            RegExp(r'^[1-9][0-9]*$').hasMatch(episode.cid ?? ''))
          DownloadItem(
            video: VideoSummary(
              id: VideoId(episode.bvid ?? ''),
              title: season.title,
              coverUrl: (episode.coverUrl ?? season.coverUrl)?.toString() ?? '',
              author: season.title,
              duration: episode.duration ?? Duration.zero,
            ),
            part: VideoPart(
              cid: episode.cid ?? '',
              page: index + 1,
              title: episode.displayTitle,
              duration: episode.duration ?? Duration.zero,
            ),
            aid: episode.aid,
            episodeId: episode.episodeId,
            seasonId: season.seasonId,
            work: work,
            section: pgcEpisodeSection(episode),
            episodeTitle: episode.title,
            episodeLongTitle: episode.longTitle,
          ),
    ]);
  }
}

/// Freeze the name at enqueue time. Shared work metadata can change when
/// another part is downloaded, and old tasks must keep their original paths.
final class DownloadFileNames {
  const DownloadFileNames._(this.stem);
  static const legacy = DownloadFileNames._(null);
  final String? stem;

  factory DownloadFileNames.forItem(DownloadItem item) {
    final title = item.video.title.trim();
    final part = item.displayPartTitle.trim();
    var label = '';
    if (item.episodeId != null) {
      if (part != title) label = part;
    } else if ((item.work?.partCount ?? 1) > 1 || item.part.page > 1) {
      final page = 'P${item.part.page}';
      label = part.isEmpty || part == page || part == title
          ? page
          : '$page $part';
    }
    final base = title.isEmpty ? item.video.id.value : title;
    final detail = label.isEmpty ? '' : ' - ${_safeStem(label, 72)}';
    final main = _safeStem(base, _maxBytes - utf8.encode(detail).length);
    return DownloadFileNames._('$main$detail');
  }

  static const _maxBytes = 180;

  factory DownloadFileNames.restore(String? value) {
    if (value == null) return legacy;
    if (value != _safeStem(value, _maxBytes)) {
      throw const FormatException('Invalid download file stem');
    }
    return DownloadFileNames._(value);
  }

  static final _reserved = RegExp(
    r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(?:\.|$)',
    caseSensitive: false,
  );

  static String _safeStem(String title, int limit) {
    final clean = title
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f\x7f-\x9f]+'), '_')
        .replaceFirst(RegExp(r'^[.\s]+'), '');
    // Leave room for track, collision and temporary suffixes on byte-limited
    // filesystems. Cut only at a UTF-8 character boundary.
    final bytes = utf8.encode(_reserved.hasMatch(clean) ? '_$clean' : clean);
    var end = bytes.length;
    if (end > limit) {
      end = limit;
      while (bytes[end] & 0xc0 == 0x80) {
        end--;
      }
    }
    final value = utf8.decoder
        .convert(bytes, 0, end)
        .replaceFirst(RegExp(r'[.\s]+$'), '');
    if (value.isEmpty) return '视频';
    return _reserved.hasMatch(value) ? '_$value' : value;
  }

  String track(DownloadTrackKind kind) =>
      stem == null ? kind.fileName : '$stem.${kind.fileName}';

  String merged(DownloadOutput output) =>
      stem == null ? output.fileName : '$stem.${output.name}';
}

/// A collection row can exist before its CIDs are known. Only resolved parts
/// have download identities and can enter the queue.
final class DownloadVideoGroup {
  const DownloadVideoGroup._(this.id, this.title, this.items, this.position);

  final VideoId id;
  final String title;
  final List<DownloadItem> items;
  final int? position;

  static List<DownloadVideoGroup> forCollection(
    VideoCollection collection,
    List<DownloadItem> current,
  ) {
    if (current.isEmpty) return const [];
    final video = current.first.video;
    final active = DownloadVideoGroup._(
      video.id,
      video.title,
      List.unmodifiable(current),
      current.first.work?.collectionPosition,
    );
    final groups = <DownloadVideoGroup>[];
    final seen = <VideoId>{};
    for (final (index, entry) in collection.entries.indexed) {
      if (!entry.id.isValid || !seen.add(entry.id)) continue;
      if (entry.id == video.id) {
        // The nested entry may omit parts of the video that is open.
        groups.add(active);
        continue;
      }
      final author = entry.author?.trim() ?? '';
      final detail = VideoDetail(
        summary: VideoSummary(
          id: entry.id,
          title: entry.title,
          coverUrl: entry.coverUrl?.toString() ?? '',
          author: author.isEmpty ? video.author : author,
          duration:
              entry.duration ??
              entry.parts.fold(
                Duration.zero,
                (sum, part) => sum + part.duration,
              ),
        ),
        description: entry.description ?? '',
        aid: entry.aid,
        parts: entry.parts,
      );
      groups.add(
        DownloadVideoGroup._(
          entry.id,
          entry.title,
          DownloadItem._videoParts(
            detail,
            collection: collection,
            position: index,
          ),
          index,
        ),
      );
    }
    if (!seen.contains(video.id)) groups.insert(0, active);
    return List.unmodifiable(groups);
  }

  DownloadVideoGroup withDetail(
    VideoCollection collection,
    VideoDetail detail,
  ) {
    if (detail.summary.id != id) {
      throw const AppFailure(AppFailureKind.protocol, '视频详情与合集条目不匹配');
    }
    final parts = DownloadItem._videoParts(
      detail,
      collection: collection,
      position: position,
    );
    if (!parts.any((item) => item.isValid)) {
      throw const AppFailure(AppFailureKind.protocol, '未取得可下载的分 P');
    }
    return DownloadVideoGroup._(id, detail.summary.title, parts, position);
  }
}

enum DownloadCategory {
  all('全部'),
  video('视频'),
  bangumi('番剧'),
  guochuang('国创'),
  cinema('影视');

  const DownloadCategory(this.label);
  final String label;
}

/// Shared by all parts of a BV or all episodes of one season in an account.
final class DownloadWork {
  const DownloadWork({
    this.description = '',
    this.partCount,
    this.seasonType,
    this.collectionId,
    this.collectionTitle,
    this.collectionPosition,
  });
  final String description;
  final int? partCount, seasonType, collectionPosition;
  final String? collectionId, collectionTitle;
}

typedef DownloadVideoOption = ({int quality, VideoCodecPreference codec});

typedef DownloadOptions = ({
  Set<DownloadVideoOption> video,
  Set<AudioQualityPreference> audio,
});

final class DownloadSelection {
  const DownloadSelection({
    this.quality = 80,
    this.codec = VideoCodecPreference.h264,
    this.allowVideoFallback = false,
    this.audioQuality,
    this.includeDanmaku = true,
    this.includeSubtitles = true,
    this.output = DownloadOutput.separate,
  });
  final int quality;
  final VideoCodecPreference codec;
  final bool allowVideoFallback;

  DownloadVideoOption get video => (quality: quality, codec: codec);

  bool acceptsVideo(DownloadVideoOption option) => allowVideoFallback
      ? option.quality > 0 && option.quality <= quality
      : option == video;

  DownloadSelection withVideoFallback(bool enabled) =>
      enabled == allowVideoFallback
      ? this
      : DownloadSelection(
          quality: quality,
          codec: codec,
          allowVideoFallback: enabled,
          audioQuality: audioQuality,
          includeDanmaku: includeDanmaku,
          includeSubtitles: includeSubtitles,
          output: output,
        );

  /// Preferred audio tier. Older tasks used the highest available AAC bitrate.
  final AudioQualityPreference? audioQuality;
  final bool includeDanmaku, includeSubtitles;
  final DownloadOutput output;
}

/// Committed local output; source track identities remain in the task index.
final class DownloadMergedMedia {
  const DownloadMergedMedia({
    required this.bytes,
    this.sha256,
    this.output = DownloadOutput.mp4,
  });
  final int bytes;
  final String? sha256;
  final DownloadOutput output;
}

final class DownloadPreferences {
  const DownloadPreferences({this.directory, this.concurrency = 2});

  /// Null selects the application-owned offline directory.
  final String? directory;
  final int concurrency;
}

final class DownloadTrackSource {
  DownloadTrackSource({
    required this.identity,
    required this.kind,
    required List<Uri> urls,
    this.directedUrlCount = 0,
    required this.codec,
    required this.bandwidth,
    this.audioQuality,
  }) : urls = List.unmodifiable(urls);
  final String identity, codec;
  final DownloadTrackKind kind;
  final List<Uri> urls;
  // Only in-memory routing information. Never part of a resume checkpoint.
  final int directedUrlCount;
  final int bandwidth;
  final AudioQualityPreference? audioQuality;
}

final class DownloadResolvedSource {
  DownloadResolvedSource({
    required this.video,
    required this.audio,
    required this.quality,
    required this.duration,
    required Map<String, String> headers,
  }) : headers = Map.unmodifiable(headers);
  final DownloadTrackSource video, audio;
  final int quality;
  final Duration duration;
  final Map<String, String> headers;
}

final class DownloadedSubtitle {
  DownloadedSubtitle({
    required this.label,
    this.languageCode = '',
    this.type,
    this.aiType,
    required List<SubtitleCue> cues,
  }) : cues = List.unmodifiable(cues);
  final String label;
  final String languageCode;
  final int? type, aiType;
  final List<SubtitleCue> cues;
}

final class DownloadExtras {
  DownloadExtras({
    List<TimedComment> comments = const [],
    List<DownloadedSubtitle> subtitles = const [],
    List<String> warnings = const [],
    Uint8List? cover,
  }) : comments = List.unmodifiable(comments),
       subtitles = List.unmodifiable(subtitles),
       warnings = List.unmodifiable(warnings),
       _cover = cover == null ? null : Uint8List.fromList(cover);
  final List<TimedComment> comments;
  final List<DownloadedSubtitle> subtitles;
  final List<String> warnings;
  final Uint8List? _cover;
  Uint8List? get cover => _cover == null ? null : Uint8List.fromList(_cover);
}

final class DownloadTrackProgress {
  const DownloadTrackProgress({
    required this.kind,
    required this.identity,
    required this.fileName,
    required this.codec,
    required this.bandwidth,
    this.audioQuality,
    this.bytes = 0,
    this.totalBytes,
    this.etag,
    this.sha256,
    this.committed = false,
  });
  final DownloadTrackKind kind;
  final String identity, fileName, codec;
  final int bandwidth, bytes;
  final AudioQualityPreference? audioQuality;
  final int? totalBytes;
  final String? etag, sha256;

  /// Old records used a digest as the commit marker, never as a playback gate.
  final bool committed;
  bool get complete => committed || sha256 != null;
  DownloadTrackProgress copyWith({
    int? bytes,
    int? totalBytes,
    String? etag,
    String? sha256,
    bool? committed,
  }) => DownloadTrackProgress(
    kind: kind,
    identity: identity,
    fileName: fileName,
    codec: codec,
    bandwidth: bandwidth,
    audioQuality: audioQuality,
    bytes: bytes ?? this.bytes,
    totalBytes: totalBytes ?? this.totalBytes,
    etag: etag ?? this.etag,
    sha256: sha256 ?? this.sha256,
    committed: committed ?? this.committed,
  );
}

final class DownloadTask {
  DownloadTask({
    required this.id,
    required this.scope,
    required this.item,
    required this.selection,
    DownloadVideoOption? video,
    required this.status,
    required this.directory,
    required this.createdAt,
    required this.updatedAt,
    this.fileNames = DownloadFileNames.legacy,
    List<DownloadTrackProgress> tracks = const [],
    this.failure,
    List<String> warnings = const [],
    this.bytesPerSecond = 0,
    this.duration,
    this.mergedMedia,
    this.muxProgress,
    this.photosWarning,
    this.publicDestination,
    Map<String, String> publicFiles = const {},
  }) : video = video ?? selection.video,
       publicFiles = Map.unmodifiable(publicFiles),
       tracks = List.unmodifiable(tracks),
       warnings = List.unmodifiable(warnings);
  final String id, scope, directory;
  final DownloadFileNames fileNames;

  // Mux inputs and Android's private staging files use stable internal names.
  String trackFileName(DownloadTrackKind kind) =>
      publicDestination != null || selection.output.isMerged
      ? kind.fileName
      : fileNames.track(kind);
  String get mergedFileName => publicDestination != null
      ? selection.output.fileName
      : fileNames.merged(selection.output);

  final String? publicDestination;
  final Map<String, String> publicFiles;
  final DownloadItem item;
  final DownloadSelection selection;

  /// Actual format after resolution. The original selection remains the
  /// preference for retries and the key for duplicate requests.
  final DownloadVideoOption video;
  final DownloadStatus status;
  final DateTime createdAt, updatedAt;
  final List<DownloadTrackProgress> tracks;
  final AppFailure? failure;
  final List<String> warnings;
  final int bytesPerSecond;
  final Duration? duration;
  final DownloadMergedMedia? mergedMedia;
  final double? muxProgress;
  final String? photosWarning;
  AudioQualityPreference? get audioQuality =>
      tracks
          .where((track) => track.kind == DownloadTrackKind.audio)
          .firstOrNull
          ?.audioQuality ??
      selection.audioQuality;
  int get downloadedBytes => tracks.fold(0, (sum, track) => sum + track.bytes);
  int? get totalBytes =>
      tracks.length != 2 || tracks.any((track) => track.totalBytes == null)
      ? null
      : tracks.fold<int>(0, (sum, track) => sum + (track.totalBytes ?? 0));
  double? get progress => totalBytes == null || totalBytes == 0
      ? null
      : (downloadedBytes / (totalBytes ?? 1)).clamp(0, 1);
  bool get active => const [
    DownloadStatus.queued,
    DownloadStatus.resolving,
    DownloadStatus.downloading,
    DownloadStatus.verifying,
    DownloadStatus.muxing,
  ].contains(status);
  DownloadTask copyWith({
    DownloadStatus? status,
    DownloadVideoOption? video,
    String? directory,
    List<DownloadTrackProgress>? tracks,
    AppFailure? failure,
    bool clearFailure = false,
    List<String>? warnings,
    int? bytesPerSecond,
    DateTime? updatedAt,
    Duration? duration,
    DownloadMergedMedia? mergedMedia,
    bool clearMergedMedia = false,
    double? muxProgress,
    String? photosWarning,
    bool clearPhotosWarning = false,
    Map<String, String>? publicFiles,
  }) => DownloadTask(
    id: id,
    scope: scope,
    item: item,
    selection: selection,
    video: video ?? this.video,
    status: status ?? this.status,
    directory: directory ?? this.directory,
    fileNames: fileNames,
    publicDestination: publicDestination,
    publicFiles: publicFiles ?? this.publicFiles,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    tracks: tracks ?? this.tracks,
    failure: clearFailure ? null : failure ?? this.failure,
    warnings: warnings ?? this.warnings,
    bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
    duration: duration ?? this.duration,
    mergedMedia: clearMergedMedia ? null : mergedMedia ?? this.mergedMedia,
    muxProgress: muxProgress ?? this.muxProgress,
    photosWarning: clearPhotosWarning
        ? null
        : photosWarning ?? this.photosWarning,
  );
}

final class DownloadQueueState {
  DownloadQueueState({
    List<DownloadTask> tasks = const [],
    this.preferences = const DownloadPreferences(),
    this.initialized = false,
    this.failure,
    this.canMerge = false,
    this.hasOrdinaryFallback = false,
    this.works = const {},
  }) : tasks = List.unmodifiable(tasks);
  final List<DownloadTask> tasks;
  final DownloadPreferences preferences;
  final bool initialized;
  final AppFailure? failure;
  final bool canMerge;
  final bool hasOrdinaryFallback;
  final Map<String, DownloadWork> works;
}
