import 'user.dart';
import 'recommendation_card.dart';
import 'recommendation_source.dart';
import 'video_access.dart';
import 'recommendation_playback_context.dart';
export 'video_access.dart';

final class VideoId {
  const VideoId(this.value);

  final String value;

  bool get isValid => RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(value);

  @override
  bool operator ==(Object other) => other is VideoId && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

final class VideoSummary {
  const VideoSummary({
    required this.id,
    this.aid,
    required this.title,
    required this.coverUrl,
    required this.author,
    required this.duration,
    this.cover43Url,
    this.playCount,
    this.likeCount,
    this.categoryName,
    this.isFollowed,
    this.danmakuCount,
    this.publishedAt,
    this.authorAvatarUrl,
    this.authorId,
    this.recommendationReason,
    this.recommendationFeedback,
    this.recommendationCard,
    this.recommendationTarget,
    this.recommendationPlayback,
    this.previewCid,
    this.partCount,
    this.access = const VideoAccess(),
  });

  final VideoId id;
  final String? aid;
  final String title;
  final String coverUrl;
  final Uri? cover43Url;
  final String author;
  final Duration duration;
  final int? playCount;
  final int? likeCount;
  final String? categoryName;
  final bool? isFollowed;
  final int? danmakuCount;
  final DateTime? publishedAt;
  final Uri? authorAvatarUrl;
  final UserId? authorId;
  final String? recommendationReason;
  final RecommendationFeedback? recommendationFeedback;
  final RecommendationCard? recommendationCard;
  final RecommendationTarget? recommendationTarget;
  final RecommendationPlaybackContext? recommendationPlayback;

  /// Optional page ID already supplied by a list, avoiding a detail read.
  final String? previewCid;
  final int? partCount;
  final VideoAccess access;
}

enum RecommendationTargetKind {
  video,
  episode,
  season,
  live,
  dynamic,
  external,
  unsupported,
}

final class RecommendationTarget {
  const RecommendationTarget({
    required this.kind,
    this.id = '',
    this.url,
    this.story = false,
    this.storyAid,
  });
  final bool story;
  final String? storyAid;
  final RecommendationTargetKind kind;
  final String id;
  final Uri? url;
}

enum RecommendationFeedbackTarget { content, uploader }

/// Recommendation context and selected feedback, kept in memory.
final class RecommendationFeedback {
  const RecommendationFeedback({
    required this.aid,
    required this.goto,
    required this.trackId,
    required this.ownerMid,
    this.source = RecommendationSource.web,
    this.target = RecommendationFeedbackTarget.content,
  }) : assert(source != RecommendationSource.app),
       videoSpmid = null,
       fromSpmid = '',
       reasons = const [],
       selectedReason = null,
       identityRevision = 0;
  RecommendationFeedback.app({
    required this.aid,
    required this.ownerMid,
    required List<RecommendationFeedbackReason> reasons,
    required this.identityRevision,
    this.selectedReason,
    this.goto = 'av',
    this.trackId = '',
    this.videoSpmid,
    this.fromSpmid = '',
  }) : source = RecommendationSource.app,
       target = selectedReason?.target ?? RecommendationFeedbackTarget.content,
       reasons = List.unmodifiable(reasons);
  final String aid, goto, trackId, ownerMid;
  final String? videoSpmid;
  final String fromSpmid;
  final RecommendationSource source;
  final RecommendationFeedbackTarget target;
  final List<RecommendationFeedbackReason> reasons;
  final RecommendationFeedbackReason? selectedReason;
  final int identityRevision;

  RecommendationFeedbackReason? get _uploaderReason => reasons
      .where((reason) => reason.target == RecommendationFeedbackTarget.uploader)
      .firstOrNull;

  bool get supportsUploaderFeedback => source == RecommendationSource.app
      ? _uploaderReason != null
      : UserId.tryParse(ownerMid) != null;

  RecommendationFeedback? selectUploader() {
    if (source == RecommendationSource.app) {
      final reason = _uploaderReason;
      return reason == null ? null : selectReason(reason);
    }
    if (!supportsUploaderFeedback) return null;
    return RecommendationFeedback(
      aid: aid,
      goto: goto,
      trackId: trackId,
      ownerMid: ownerMid,
      source: source,
      target: RecommendationFeedbackTarget.uploader,
    );
  }

  RecommendationFeedback selectReason(RecommendationFeedbackReason reason) {
    final matchingReason = reasons
        .where(
          (item) =>
              item.id == reason.id &&
              item.kind == reason.kind &&
              item.tagId == reason.tagId &&
              item.mid == reason.mid &&
              item.rid == reason.rid,
        )
        .firstOrNull;
    if (matchingReason == null) {
      throw ArgumentError('Unknown recommendation feedback reason');
    }
    return RecommendationFeedback.app(
      aid: aid,
      goto: goto,
      ownerMid: ownerMid,
      reasons: reasons,
      identityRevision: identityRevision,
      selectedReason: matchingReason,
      trackId: trackId,
      videoSpmid: videoSpmid,
      fromSpmid: fromSpmid,
    );
  }
}

enum RecommendationFeedbackReasonKind { dislike, feedback }

final class RecommendationFeedbackReason {
  const RecommendationFeedbackReason({
    required this.id,
    required this.name,
    required this.kind,
    this.target = RecommendationFeedbackTarget.content,
    this.mid,
    this.rid,
    this.tagId,
    this.toast,
  });
  final String id, name;
  final String? mid, rid, tagId, toast;
  final RecommendationFeedbackReasonKind kind;
  final RecommendationFeedbackTarget target;
}

final class VideoPart {
  const VideoPart({
    required this.cid,
    required this.page,
    required this.title,
    required this.duration,
    this.interactiveEdgeId,
    this.courseEpisodeId,
  });

  final String cid;
  final int page;
  final String title;
  final Duration duration;
  final String? interactiveEdgeId;
  final String? courseEpisodeId;

  (String, String?) get playbackKey => (cid, interactiveEdgeId);
}

final class VideoStaffMember {
  const VideoStaffMember({
    required this.name,
    required this.title,
    this.id,
    this.avatarUrl,
    this.highlightedRole = false,
    this.nicknameColor,
  });

  final String name, title;
  final UserId? id;
  final Uri? avatarUrl;
  final bool highlightedRole;
  final String? nicknameColor;
}

final class VideoDetail {
  const VideoDetail({
    required this.summary,
    required this.description,
    required this.parts,
    this.tags = const [],
    this.aid,
    this.authorMid,
    this.likeCount,
    this.coinCount,
    this.coinLimit = 2,
    this.favoriteCount,
    this.shareCount,
    this.replyCount,
    this.collection,
    this.staff = const [],
    this.isInteractive = false,
  });

  final VideoSummary summary;
  final String description;
  final List<VideoPart> parts;
  final List<String> tags;
  final String? aid;
  final String? authorMid;
  final int? likeCount;
  final int? coinCount;
  final int coinLimit;
  final int? favoriteCount;
  final int? shareCount;
  final int? replyCount;
  final VideoCollection? collection;
  final List<VideoStaffMember> staff;
  final bool isInteractive;
}

final class VideoCollection {
  const VideoCollection({
    required this.id,
    required this.title,
    required this.entries,
    this.playCount,
  });
  final String id;
  final String title;
  final List<VideoCollectionEntry> entries;
  final int? playCount;
}

final class VideoCollectionEntry {
  const VideoCollectionEntry({
    required this.id,
    required this.title,
    required this.parts,
    this.duration,
    this.aid,
    this.coverUrl,
    this.author,
    this.description,
  });
  final VideoId id;
  final String title;
  final List<VideoPart> parts;
  final Duration? duration;
  final String? aid, author, description;
  final Uri? coverUrl;
}
