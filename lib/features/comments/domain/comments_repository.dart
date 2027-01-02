import '../../../domain/user.dart';
import '../../../domain/content_filter.dart';
import '../../../domain/request_cancellation.dart';
import 'comment_composer.dart';
import '../../../domain/content_link.dart';

enum CommentSort {
  hot,
  latest,

  /// Only available within a reply thread.
  earliest,
}

enum CommentVisibility { unknown, normal, restricted }

final class CommentEntry {
  const CommentEntry({
    required this.id,
    required this.author,
    required this.message,
    this.avatarUrl,
    this.authorId,
    this.publishedAt,
    this.ipLocation,
    this.likeCount = 0,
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
    this.visibility = CommentVisibility.unknown,
    this.submissionMessage,
  });
  final CommentVisibility visibility;
  final String? submissionMessage;
  final int? level, verifyType, medalLevel;
  final String? vipLabel, medalName;
  // Optional 24-bit RGB; presentation supplies the opaque alpha channel.
  final int? nicknameColor;
  final Uri? pendantUrl, decorationImageUrl;
  final String? decorationName, decorationFanNumber;

  /// 24-bit RGB; Flutter colors are constructed only in presentation.
  final int? decorationFanColor;
  final Map<String, Uri> emotes;
  final Map<String, UserId> mentionedUsers;
  final Map<String, String> linkTitles;
  final bool hasGoodsLink;
  final List<Uri> pictures;
  final String id, author, message;
  final Uri? avatarUrl;
  final UserId? authorId;
  final DateTime? publishedAt;
  final String? ipLocation;
  final int likeCount, replyCount;
  final bool liked;
  final bool isPinned, isUpPinned, isUpAuthor, upLiked, upReplied;
  final String? rootId, parentId;
  final List<CommentEntry> replies;
  bool blockedBy(ContentFilter filter) =>
      filter.matches(message) ||
      filter.blockGoods &&
          (hasGoodsLink ||
              message.contains('https://gaoneng.bilibili.com/tetris'));

  CommentEntry withLike(bool value) => _copy(
    likes: (likeCount + (value ? 1 : -1)).clamp(0, 1 << 31),
    liked: value,
  );
  CommentEntry withReplies(List<CommentEntry> value, {int? count}) =>
      _copy(replies: List.unmodifiable(value), count: count);
  CommentEntry withUpPin(bool value) => _copy(upPinned: value);

  CommentEntry _copy({
    int? likes,
    bool? liked,
    bool? upPinned,
    int? count,
    List<CommentEntry>? replies,
  }) => CommentEntry(
    id: id,
    author: author,
    message: message,
    visibility: visibility,
    submissionMessage: submissionMessage,
    level: level,
    verifyType: verifyType,
    vipLabel: vipLabel,
    nicknameColor: nicknameColor,
    medalName: medalName,
    medalLevel: medalLevel,
    pendantUrl: pendantUrl,
    decorationImageUrl: decorationImageUrl,
    decorationName: decorationName,
    decorationFanNumber: decorationFanNumber,
    decorationFanColor: decorationFanColor,
    emotes: emotes,
    mentionedUsers: mentionedUsers,
    linkTitles: linkTitles,
    hasGoodsLink: hasGoodsLink,
    pictures: pictures,
    avatarUrl: avatarUrl,
    authorId: authorId,
    publishedAt: publishedAt,
    ipLocation: ipLocation,
    likeCount: likes ?? likeCount,
    liked: liked ?? this.liked,
    isPinned: upPinned ?? isPinned,
    isUpPinned: upPinned ?? isUpPinned,
    isUpAuthor: isUpAuthor,
    upLiked: upLiked,
    upReplied: upReplied,
    replyCount: count ?? replyCount,
    rootId: rootId,
    parentId: parentId,
    replies: replies ?? this.replies,
  );
}

/// Selection delays public visibility but still allows submissions.
final class CommentAccess {
  const CommentAccess({
    this.closed = false,
    this.readOnly = false,
    this.selected = false,
    this.rootNotice,
    this.replyNotice,
  });

  final bool closed, readOnly, selected;
  final String? rootNotice, replyNotice;
  bool get canPost => !closed && !readOnly;
  static const closedNotice = '评论区已关闭';

  String? notice({required bool replying}) {
    if (closed) return closedNotice;
    final text = replying ? replyNotice ?? rootNotice : rootNotice;
    if (readOnly) return text ?? '当前评论区仅供浏览，暂时无法发表评论';
    if (selected) return text ?? '评论经 UP 主精选后才会公开显示';
    return text;
  }

  // A thread or continuation may omit the controls from the first page.
  CommentAccess withPage(CommentAccess next) {
    if (closed || next.closed) return const CommentAccess(closed: true);
    if (readOnly != next.readOnly) return readOnly ? this : next;
    if (selected != next.selected) return selected ? this : next;
    if (next.rootNotice == null && next.replyNotice == null) return this;
    return CommentAccess(
      readOnly: readOnly,
      selected: selected,
      rootNotice: next.rootNotice ?? rootNotice,
      replyNotice: next.replyNotice ?? replyNotice,
    );
  }
}

final class CommentSectionClosed implements Exception {
  const CommentSectionClosed();
}

final class CommentPage {
  const CommentPage({
    required this.items,
    required this.hasMore,
    this.totalCount,
    this.nextCursor,
    this.upperId,
    this.access = const CommentAccess(),
  });
  final UserId? upperId;
  final CommentAccess access;
  final List<CommentEntry> items;
  final bool hasMore;
  final int? totalCount;
  final String? nextCursor;
}

final class CommentWriteUncertain implements Exception {
  const CommentWriteUncertain();
}

abstract interface class CommentsRepository {
  String get accountScope;
  int get sessionEpoch;
  Future<CommentPage> load(
    String oid,
    int page,
    CommentSort sort,
    RequestCancellation cancellation, {
    String? cursor,
  });

  /// Earliest uses forward pages starting at 1. A null sort continues from
  /// the page of a message jump. Hot and latest use the previous cursor.
  Future<CommentPage> replies(
    String oid,
    CommentEntry thread,
    int page,
    RequestCancellation cancellation, {
    required CommentSort? sort,
    String? cursor,
  });
  Future<void> like(
    String oid,
    String id,
    bool liked,
    RequestCancellation cancellation,
  );
  Future<CommentEntry> send(
    String oid,
    String message, {
    String? rootId,
    String? parentId,
    List<CommentPicture> pictures = const [],
    Map<String, UserId> mentions = const {},
    bool syncToDynamic = false,
    required RequestCancellation cancellation,
  });
}

final class LocatedCommentThread {
  const LocatedCommentThread({
    required this.root,
    required this.page,
    required this.pageNumber,
  });
  final CommentEntry root;
  final CommentPage page;
  final int pageNumber;
}

abstract interface class CommentLocationRepository {
  Future<LocatedCommentThread> locate(
    String oid,
    CommentLocation location,
    RequestCancellation cancellation,
  );
}

final class CommentEmotePackage {
  const CommentEmotePackage(this.name, this.items);
  final String name;
  final List<CommentEmote> items;
}

final class CommentEmote {
  const CommentEmote(this.text, this.imageUrl);
  final String text;
  final Uri? imageUrl;
}

abstract interface class CommentEmotesRepository {
  Future<List<CommentEmotePackage>> emotes(RequestCancellation cancellation);
}

abstract interface class CommentModerationRepository
    implements CommentsRepository {
  Future<void> delete(String oid, String id, RequestCancellation cancellation);
  Future<void> setPinned(
    String oid,
    String id,
    bool pinned,
    RequestCancellation cancellation,
  );
  Future<void> report(
    String oid,
    String id,
    int reason,
    String description,
    RequestCancellation cancellation,
  );
}
