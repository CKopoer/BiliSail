import '../../../domain/user.dart';
import '../../../domain/comment_target.dart';
import '../../../domain/content_link.dart';
import '../../../domain/app_failure.dart';

import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/comments_repository.dart';
import '../domain/comment_composer.dart';

final class ApiCommentsRepository
    implements
        CommentModerationRepository,
        CommentLocationRepository,
        CommentEmotesRepository,
        CommentComposerRepository {
  ApiCommentsRepository(
    this.api,
    this.requests, {
    required String Function() accountScope,
    this.type = CommentTargetType.video,
  }) : _scope = accountScope;
  final BiliApiClient api;
  final CommentTargetType type;
  final ApiRequests requests;
  final String Function() _scope;
  @override
  String get accountScope => _scope();
  @override
  int get sessionEpoch => requests.sessionEpoch;
  static CommentEntry _entry(ApiVideoComment v) => CommentEntry(
    id: v.id,
    author: v.author,
    authorId: UserId.tryParse(v.authorMid),
    message: v.message,
    visibility: v.invisible || (v.state != null && v.state != 0)
        ? CommentVisibility.restricted
        : v.state == 0
        ? CommentVisibility.normal
        : CommentVisibility.unknown,
    submissionMessage: v.submissionMessage,
    level: v.level,
    verifyType: v.verifyType,
    vipLabel: v.vipLabel,
    nicknameColor: v.nicknameColor,
    medalName: v.medalName,
    medalLevel: v.medalLevel,
    pendantUrl: v.pendantUrl,
    decorationImageUrl: v.decorationImageUrl,
    decorationName: v.decorationName,
    decorationFanNumber: v.decorationFanNumber,
    decorationFanColor: v.decorationFanColor,
    emotes: v.emotes,
    linkTitles: v.linkTitles,
    hasGoodsLink: v.hasGoodsLink,
    mentionedUsers: Map.unmodifiable({
      for (final entry in v.mentionedUsers.entries)
        entry.key: ?UserId.tryParse(entry.value),
    }),
    pictures: v.pictures,
    avatarUrl: v.avatarUrl,
    publishedAt: v.publishedAt,
    ipLocation: v.ipLocation,
    likeCount: v.likeCount,
    liked: v.liked,
    isPinned: v.isPinned,
    isUpPinned: v.isUpPinned,
    isUpAuthor: v.isUpAuthor,
    upLiked: v.upLiked,
    upReplied: v.upReplied,
    replyCount: v.replyCount,
    rootId: v.rootId,
    parentId: v.parentId,
    replies: List.unmodifiable(v.replies.map(_entry)),
  );
  static CommentAccess _access(ApiCommentControl control) {
    final readOnly = control.readOnly || control.inputDisabled;
    // Ordinary placeholders and the generic level-up guide are not gates.
    // A posting condition in the prompt alone is advisory, never a ban.
    String? notice(String? text) {
      if (text == null) return null;
      if (control.inputDisabled || (!readOnly && control.webSelection)) {
        return text;
      }
      return _postingCondition.hasMatch(text) ? text : null;
    }

    return CommentAccess(
      readOnly: readOnly,
      selected: control.webSelection,
      rootNotice: notice(control.rootInputText),
      replyNotice: notice(control.childInputText),
    );
  }

  static final _postingCondition = RegExp(
    r'才[能可]|可(?:以)?(?:发|评论|回复|留言)|可见|仅限|不可新增|禁止评论|需要?关注',
  );

  static CommentPage _page(ApiCommentPage p) => CommentPage(
    access: _access(p.control),
    upperId: UserId.tryParse(p.upperMid),
    items: List.unmodifiable(p.items.map(_entry)),
    hasMore: p.hasMore,
    totalCount: p.totalCount,
    nextCursor: p.nextCursor,
  );
  @override
  Future<List<CommentEmotePackage>> emotes(RequestCancellation cancellation) =>
      requests.run(
        (ctx) async => List.unmodifiable(
          (await api.getCommentEmotes(context: ctx)).map(
            (p) => CommentEmotePackage(
              p.name,
              List.unmodifiable(
                p.items.map((e) => CommentEmote(e.text, e.imageUrl)),
              ),
            ),
          ),
        ),
        cancellation: cancellation,
      );
  static ApiCommentSort _sort(CommentSort sort) => switch (sort) {
    CommentSort.hot => ApiCommentSort.hot,
    CommentSort.latest => ApiCommentSort.latest,
    CommentSort.earliest => throw ArgumentError.value(
      sort,
      'sort',
      'Oldest-first order is only available for replies',
    ),
  };

  Future<T> _request<T>(
    Future<T> Function(ApiRequestContext) operation, {
    required RequestCancellation cancellation,
    bool write = false,
  }) => requests.run((ctx) async {
    try {
      return await operation(ctx);
    } on ApiFailure catch (error) {
      if (ctx.cancellation?.isCancelled == true) rethrow;
      if (error.endpointId != 'wbi_key' &&
          const {12002, 12052, 12061}.contains(error.businessCode)) {
        throw const CommentSectionClosed();
      }
      if (error.endpointId == 'comment_add') {
        final reason = switch (error.businessCode) {
          12003 => '当前评论不允许回复',
          12035 => '你已被 UP 主加入评论黑名单',
          12045 => '购买后才能发表评论',
          _ => null,
        };
        if (reason != null) throw AppFailure(AppFailureKind.permission, reason);
      }
      if (write &&
          const {
            ApiFailureCategory.network,
            ApiFailureCategory.timeout,
            ApiFailureCategory.protocol,
            ApiFailureCategory.http,
          }.contains(error.category)) {
        throw const CommentWriteUncertain();
      }
      rethrow;
    }
  }, cancellation: cancellation);

  @override
  Future<CommentPage> load(
    String oid,
    int page,
    CommentSort sort,
    RequestCancellation cancellation, {
    String? cursor,
  }) => _request(
    (ctx) async => _page(
      type == CommentTargetType.video
          ? await api.getVideoCommentsByCursor(
              oid,
              cursor: cursor,
              sort: _sort(sort),
              context: ctx,
            )
          : await api.getVideoComments(
              oid,
              commentType: type.value,
              page: page,
              sort: _sort(sort),
              context: ctx,
            ),
    ),
    cancellation: cancellation,
  );
  @override
  Future<CommentPage> replies(
    String oid,
    CommentEntry thread,
    int page,
    RequestCancellation cancellation, {
    required CommentSort? sort,
    String? cursor,
  }) => _request(
    (ctx) async => _page(
      sort == null || sort == CommentSort.earliest
          ? await api.getVideoReplies(
              oid,
              thread.id,
              page: page,
              commentType: type.value,
              context: ctx,
            )
          : await api.getVideoRepliesByCursor(
              oid,
              thread.id,
              replyCount: thread.replyCount,
              sort: _sort(sort),
              cursor: cursor,
              commentType: type.value,
              context: ctx,
            ),
    ),
    cancellation: cancellation,
  );

  @override
  Future<LocatedCommentThread> locate(
    String oid,
    CommentLocation location,
    RequestCancellation cancellation,
  ) async {
    // Both direct reads share cancellation, account identity and one deadline.
    final untrack = requests.trackLifetime(cancellation);
    try {
      return await _locate(oid, location, cancellation).timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          cancellation.cancel();
          throw const AppFailure(AppFailureKind.timeout, '评论定位超时，请稍后重试');
        },
      );
    } finally {
      untrack();
    }
  }

  Future<LocatedCommentThread> _locate(
    String oid,
    CommentLocation location,
    RequestCancellation cancellation,
  ) async {
    return _request((ctx) async {
      final result = await api.getVideoCommentLocation(
        oid,
        location.rootId,
        replyId: location.replyId,
        commentType: type.value,
        context: ctx,
      );
      return LocatedCommentThread(
        root: _entry(result.root),
        page: _page(result.page),
        pageNumber: result.pageNumber,
      );
    }, cancellation: cancellation);
  }

  Future<T> _write<T>(
    Future<T> Function(ApiRequestContext) operation,
    RequestCancellation cancellation,
  ) => _request(operation, cancellation: cancellation, write: true);
  @override
  Future<void> like(
    String oid,
    String id,
    bool liked,
    RequestCancellation cancellation,
  ) => _write(
    (ctx) => api.likeVideoComment(
      oid,
      id,
      liked,
      commentType: type.value,
      context: ctx,
    ),
    cancellation,
  );
  @override
  Future<void> delete(
    String oid,
    String id,
    RequestCancellation cancellation,
  ) => _write(
    (ctx) => api.deleteComment(oid, id, commentType: type.value, context: ctx),
    cancellation,
  );
  @override
  Future<void> setPinned(
    String oid,
    String id,
    bool pinned,
    RequestCancellation cancellation,
  ) => _write(
    (ctx) => api.setCommentPinned(
      oid,
      id,
      pinned,
      commentType: type.value,
      context: ctx,
    ),
    cancellation,
  );
  @override
  Future<void> report(
    String oid,
    String id,
    int reason,
    String description,
    RequestCancellation cancellation,
  ) => _write(
    (ctx) => api.reportComment(
      oid,
      id,
      commentType: type.value,
      reason: reason,
      content: description,
      context: ctx,
    ),
    cancellation,
  );

  @override
  Future<CommentEntry> send(
    String oid,
    String message, {
    String? rootId,
    String? parentId,
    List<CommentPicture> pictures = const [],
    Map<String, UserId> mentions = const {},
    bool syncToDynamic = false,
    required RequestCancellation cancellation,
  }) => _write(
    (ctx) async => _entry(
      await api.addVideoComment(
        oid,
        message,
        commentType: type.value,
        rootId: rootId,
        parentId: parentId,
        pictures: [
          for (final p in pictures)
            ApiCommentPicture(p.url, p.width, p.height, p.sizeKiB),
        ],
        mentions: {for (final e in mentions.entries) e.key: e.value.value},
        syncToDynamic: syncToDynamic,
        context: ctx,
      ),
    ),
    cancellation,
  );

  @override
  Future<List<CommentMention>> searchMentions(
    String keyword,
    RequestCancellation cancellation,
  ) => requests.run(
    (ctx) async => List.unmodifiable([
      for (final user in await api.searchCommentMentions(keyword, context: ctx))
        CommentMention(UserId(user.mid), user.name, avatarUrl: user.avatarUrl),
    ]),
    cancellation: cancellation,
  );

  @override
  Future<CommentPicture> uploadPicture(
    CommentLocalImage image,
    RequestCancellation cancellation,
  ) => requests.run((ctx) async {
    final p = await api.uploadCommentPicture(
      image.bytes,
      image.mimeType,
      context: ctx,
    );
    return CommentPicture(p.url, p.width, p.height, p.sizeKiB);
  }, cancellation: cancellation);
}
