import 'dart:async';

import 'models/app_feedback.dart';
import 'models/video_access.dart';
import 'models/message_models.dart';
import 'models/audio_loudness.dart';
export 'models/audio_loudness.dart';
export 'models/video_access.dart';
export 'models/app_feedback.dart';

enum ApiFailureCategory {
  cancelled,
  timeout,
  network,
  http,
  rateLimited,
  authentication,
  permission,
  notFound,
  protocol,
  unavailable,
}

final class ApiFailure implements Exception {
  const ApiFailure(
    this.category,
    this.endpointId, {
    this.httpStatus,
    this.businessCode,
    this.retryAfter,
    this.videoAccessKind,
    this.requiresVerification = false,
  });

  final ApiFailureCategory category;
  final String endpointId;
  final int? httpStatus;
  final int? businessCode;
  final Duration? retryAfter;
  final ApiVideoAccessKind? videoAccessKind;
  final bool requiresVerification;

  @override
  String toString() =>
      'ApiFailure($category, $endpointId, '
      'httpStatus: $httpStatus, businessCode: $businessCode, '
      'videoAccessKind: $videoAccessKind)';
}

final class ApiCancellation {
  final Completer<void> _cancelled = Completer<void>();
  final Set<void Function()> _listeners = {};
  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  // Attempt signals need immediate propagation and detach after completion.
  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }

  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    for (final listener in _listeners.toList()) {
      listener();
    }
    _listeners.clear();
  }
}

final class ApiRequestContext {
  const ApiRequestContext({
    this.cancellation,
    this.deadline,
    this.sessionEpoch,
  });
  final ApiCancellation? cancellation;
  final DateTime? deadline;
  final int? sessionEpoch;
}

final class ApiPage<T> {
  const ApiPage(
    this.items, {
    required this.hasMore,
    this.nextCursor,
    this.totalCount,
  });
  final List<T> items;
  final bool hasMore;
  final String? nextCursor;
  final int? totalCount;
}

final class ApiSessionPage extends ApiPage<ApiInboxEntry> {
  const ApiSessionPage(
    super.items, {
    required super.hasMore,
    super.nextCursor,
    required this.canReadAll,
  });
  final bool canReadAll;
}

final class ApiVideoSummary {
  const ApiVideoSummary({
    required this.bvid,
    this.aid,
    required this.title,
    required this.coverUrl,
    required this.ownerName,
    required this.duration,
    this.cover43Url,
    this.playCount,
    this.likeCount,
    this.categoryName,
    this.isFollowed,
    this.danmakuCount,
    this.publishedAt,
    this.ownerAvatarUrl,
    this.ownerMid,
    this.recommendationReason,
    this.recommendationFeedback,
    this.featuredTrackId,
    this.storyFeedback,
    this.previewCid,
    this.partCount,
    this.access = const ApiVideoAccess(),
  });
  final String bvid;
  final String? aid;
  final String title;
  final Uri? coverUrl;
  final Uri? cover43Url;
  final String ownerName;
  final Duration duration;
  final int? playCount;
  final int? likeCount;
  final String? categoryName;
  final bool? isFollowed;
  final int? danmakuCount;
  final DateTime? publishedAt;
  final Uri? ownerAvatarUrl;
  final String? ownerMid;
  final String? recommendationReason;
  final ApiRecommendationFeedback? recommendationFeedback;
  final String? featuredTrackId;
  final ({String goto, List<ApiAppFeedbackReason> reasons})? storyFeedback;
  final String? previewCid;
  final int? partCount;
  final ApiVideoAccess access;
}

enum ApiRecommendationFeedbackReason {
  content('1'),
  uploader('4');

  const ApiRecommendationFeedbackReason(this.id);
  final String id;
}

final class ApiRecommendationFeedback {
  const ApiRecommendationFeedback({
    required this.aid,
    required this.goto,
    required this.trackId,
    required this.ownerMid,
    this.reason = ApiRecommendationFeedbackReason.content,
  });
  final String aid, goto, trackId, ownerMid;
  final ApiRecommendationFeedbackReason reason;
}

final class ApiVideoPage {
  const ApiVideoPage({
    required this.cid,
    required this.page,
    required this.title,
    required this.duration,
  });
  final String cid;
  final int page;
  final String title;
  final Duration duration;
}

enum ApiCommentSort { hot, latest }

/// Subject-wide controls, independent of an individual comment's visibility.
final class ApiCommentControl {
  const ApiCommentControl({
    this.readOnly = false,
    this.inputDisabled = false,
    this.webSelection = false,
    this.rootInputText,
    this.childInputText,
  });

  final bool readOnly, inputDisabled, webSelection;
  final String? rootInputText, childInputText;
}

final class ApiCommentPage extends ApiPage<ApiVideoComment> {
  const ApiCommentPage(
    super.items, {
    required super.hasMore,
    super.nextCursor,
    super.totalCount,
    this.upperMid,
    this.control = const ApiCommentControl(),
  });
  final String? upperMid;
  final ApiCommentControl control;
}

final class ApiVideoComment {
  const ApiVideoComment({
    required this.id,
    required this.author,
    required this.avatarUrl,
    required this.message,
    required this.likeCount,
    required this.publishedAt,
    this.ipLocation,
    this.liked = false,
    this.isPinned = false,
    this.isUpPinned = false,
    this.isUpAuthor = false,
    this.upLiked = false,
    this.upReplied = false,
    this.replyCount = 0,
    this.rootId,
    this.parentId,
    this.replies = const [],
    this.level,
    this.verifyType,
    this.vipLabel,
    this.nicknameColor,
    this.medalName,
    this.medalLevel,
    this.pendantUrl,
    this.decorationImageUrl,
    this.decorationName,
    this.decorationFanNumber,
    this.decorationFanColor,
    this.emotes = const {},
    this.mentionedUsers = const {},
    this.linkTitles = const {},
    this.hasGoodsLink = false,
    this.pictures = const [],
    this.authorMid,
    this.state,
    this.invisible = false,
    this.submissionMessage,
  });
  final int? state;
  final bool invisible;
  final String? submissionMessage;
  final int? level, verifyType, medalLevel;
  final String? vipLabel, medalName;
  // Optional 24-bit RGB nickname color supplied by the response.
  final int? nicknameColor;
  final Uri? pendantUrl, decorationImageUrl;
  final String? decorationName, decorationFanNumber;

  /// Optional 24-bit RGB color of the decoration's fan serial number.
  final int? decorationFanColor;
  final Map<String, Uri> emotes;

  /// Server-supplied mention names mapped to decimal user IDs.
  final Map<String, String> mentionedUsers;
  final Map<String, String> linkTitles;
  final bool hasGoodsLink;
  final List<Uri> pictures;
  final bool liked;
  final bool isPinned, isUpPinned, isUpAuthor, upLiked, upReplied;
  final int replyCount;
  final String? rootId;
  final String? parentId;
  final List<ApiVideoComment> replies;
  final String id;
  final String author;
  final String? authorMid;
  final Uri? avatarUrl;
  final String message;
  final int likeCount;
  final DateTime? publishedAt;

  /// Server-supplied display text from reply_control.location.
  final String? ipLocation;
}

final class ApiVideoCollection {
  const ApiVideoCollection({
    required this.id,
    required this.title,
    required this.entries,
    this.playCount,
  });
  final String id;
  final String title;
  final List<ApiVideoCollectionEntry> entries;
  final int? playCount;
}

final class ApiVideoCollectionEntry {
  const ApiVideoCollectionEntry({
    required this.bvid,
    required this.title,
    this.pages = const [],
    this.duration,
    this.aid,
    this.coverUrl,
    this.ownerName,
    this.description,
  });
  final String bvid;
  final String title;
  final Duration? duration;
  final String? aid, ownerName, description;
  final Uri? coverUrl;

  /// Empty when the collection response omits parts; load video detail lazily.
  final List<ApiVideoPage> pages;
}

/// A member of a video's joint submission, in server-supplied credit order.
final class ApiVideoStaffMember {
  const ApiVideoStaffMember({
    required this.name,
    required this.title,
    this.mid,
    this.avatarUrl,
    this.highlightedRole = false,
    this.nicknameColor,
  });

  final String name, title;
  final String? mid;
  final Uri? avatarUrl;
  final bool highlightedRole;
  final String? nicknameColor;
}

final class ApiVideoDetail {
  const ApiVideoDetail({
    required this.aid,
    required this.bvid,
    required this.title,
    required this.description,
    required this.coverUrl,
    required this.ownerName,
    required this.pages,
    this.playCount,
    this.danmakuCount,
    this.publishedAt,
    this.ownerAvatarUrl,
    this.ownerMid,
    this.likeCount,
    this.coinCount,
    this.coinLimit = 2,
    this.favoriteCount,
    this.shareCount,
    this.collection,
    this.replyCount,
    this.staff = const [],
    this.access = const ApiVideoAccess(),
    this.isInteractive = false,
  });
  final bool isInteractive;
  final String aid;
  final String bvid;
  final String title;
  final String description;
  final Uri? coverUrl;
  final String ownerName;
  final List<ApiVideoPage> pages;
  final int? playCount;
  final int? danmakuCount;
  final DateTime? publishedAt;
  final Uri? ownerAvatarUrl;
  final String? ownerMid;
  final int? likeCount;
  final int? coinCount;
  final int coinLimit;
  final int? favoriteCount;
  final int? shareCount;
  final ApiVideoCollection? collection;
  final int? replyCount;
  final List<ApiVideoStaffMember> staff;
  final ApiVideoAccess access;
}

final class ApiInteractiveVideoChoice {
  const ApiInteractiveVideoChoice({
    required this.edgeId,
    required this.cid,
    required this.label,
  });

  final String edgeId;
  final String cid;
  final String label;
}

final class ApiMediaTrack {
  const ApiMediaTrack({
    required this.id,
    required this.url,
    required this.backupUrls,
    required this.bandwidth,
    required this.mimeType,
    required this.codecs,
  });
  final int id;
  final Uri url;
  final List<Uri> backupUrls;
  final int bandwidth;
  final String mimeType;
  final String codecs;
}

final class ApiPlayInfo {
  const ApiPlayInfo({
    required this.duration,
    this.cloudPosition,
    required this.dashVideo,
    required this.dashAudio,
    required this.acceptQuality,
    this.progressive,
    this.isIntentionallySilent = false,
    this.isPreview = false,
    this.isDrm = false,
    this.voices = const [],
    this.currentLanguage = '',
    this.productionType = 0,
    this.loudness,
    this.pgcSkipSegments = const [],
  });

  /// Null if the response has no progress for this part or episode.
  final Duration? cloudPosition;
  final Duration duration;
  final List<ApiMediaTrack> dashVideo;
  final List<ApiMediaTrack> dashAudio;

  /// A complete single-file stream supplied instead of separate DASH tracks.
  final ApiMediaTrack? progressive;
  final ApiAudioLoudness? loudness;
  final List<int> acceptQuality;

  /// Whether all DASH audio variants were explicitly absent in the response.
  final bool isIntentionallySilent;

  /// The playback response explicitly identifies protected media.
  final bool isDrm;

  /// The server supplied only a preview clip, not a complete episode.
  final bool isPreview;
  final List<ApiPlaybackVoice> voices;
  final String currentLanguage;
  final int productionType;
  final List<ApiPgcSkipSegment> pgcSkipSegments;
}

enum ApiPgcSkipType { intro, outro }

final class ApiPgcSkipSegment {
  const ApiPgcSkipSegment(this.type, this.start, this.end);
  final ApiPgcSkipType type;
  final Duration start, end;
}

final class ApiPlaybackVoice {
  const ApiPlaybackVoice({
    required this.languageCode,
    required this.label,
    required this.productionType,
    this.subtitleLanguage = '',
    this.videoDetext = false,
    this.videoMouthShapeChange = false,
  });
  final String languageCode, label, subtitleLanguage;
  final int productionType;
  final bool videoDetext, videoMouthShapeChange;
}

final class ApiSubtitleTrack {
  const ApiSubtitleTrack({
    required this.languageCode,
    required this.label,
    required this.url,
    this.id = '',
    this.type,
    this.aiType,
    this.aiStatus,
  });
  final String languageCode;
  final String label;
  final Uri url;
  final String id;
  final int? type, aiType, aiStatus;
}

final class ApiSubtitleCue {
  const ApiSubtitleCue({
    required this.start,
    required this.end,
    required this.text,
  });
  final Duration start;
  final Duration end;
  final String text;
}

final class ApiDanmakuItem {
  const ApiDanmakuItem({
    required this.id,
    required this.progress,
    required this.mode,
    required this.fontSize,
    required this.color,
    required this.content,
    this.interactionCid,
    this.weight = 0,
    this.colorful = 0,
  });
  final String id;
  final Duration progress;
  final int mode;
  final int fontSize;
  final int color;
  final String content;
  final int? interactionCid;
  final int weight;
  final int colorful;
}

final class ApiQrCode {
  const ApiQrCode({required this.url, required this.key});
  final Uri url;
  final String key;
}

enum ApiQrStatus { waitingScan, waitingConfirm, expired, confirmed }

final class ApiQrPollResult {
  const ApiQrPollResult(this.status);
  final ApiQrStatus status;
}

final class ApiNavInfo {
  const ApiNavInfo({
    required this.isLogin,
    this.isVip = false,
    this.mid,
    this.name,
    this.avatarUrl,
  });
  final bool isLogin;
  final bool isVip;
  final String? mid;
  final String? name;
  final Uri? avatarUrl;
}

final class ApiCommentPicture {
  const ApiCommentPicture(this.url, this.width, this.height, this.sizeKiB);
  final Uri url;
  final int width, height;
  final double sizeKiB;
  Map<String, Object> toJson() => {
    'img_src': url.toString(),
    'img_width': width,
    'img_height': height,
    'img_size': sizeKiB,
  };
}

final class ApiCommentMention {
  const ApiCommentMention(this.mid, this.name, this.avatarUrl);
  final String mid, name;
  final Uri? avatarUrl;
}

final class ApiCommentEmotePackage {
  const ApiCommentEmotePackage(this.name, this.items);
  final String name;
  final List<ApiCommentEmote> items;
}

final class ApiCommentEmote {
  const ApiCommentEmote(this.text, this.imageUrl);
  final String text;
  final Uri? imageUrl;
}
