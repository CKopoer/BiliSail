import '../../../domain/user.dart';
import '../../../domain/recommendation_card.dart';
import '../../../domain/recommendation_playback_context.dart';

import 'package:bili_api/bili_api.dart';

import '../../../shared/data/video_access_mapper.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/page_result.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/app_failure.dart';
import 'app_recommendation_identity_store.dart';
import '../../video/domain/video_actions_repository.dart';
import '../domain/feed_repository.dart';
import '../domain/popular_feed.dart';

class ApiFeedRepository
    implements
        FeedRepository,
        PopularFeedRepository,
        RankingFeedRepository,
        RecommendationPublicationTimeRepository,
        AppRecommendationFeedRepository,
        AppRecommendationCoverRepository,
        DesktopRecommendationFeedRepository,
        FeaturedFeedRepository,
        RecommendationReportingRepository,
        RecommendationFeedbackRepository {
  ApiFeedRepository(this.api, this.requests, {this.appIdentity});
  final AppRecommendationIdentityStore? appIdentity;
  final BiliApiClient api;
  final ApiRequests requests;

  int _recommendationIndex = 0;
  // A refresh owns a new cancellation scope. Weak keys retain failed-page
  // indices for explicit retries without retaining closed query lifetimes.
  final _recommendationPulls = Expando<_RecommendationPull>();
  final _desktopRecommendationPulls = Expando<_RecommendationPull>();
  int _desktopRecommendationIndex = 0;
  int? _desktopRecommendationEpoch;

  @override
  Future<void> reportRecommendations(
    List<RecommendationEvent> events, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    if (events.isEmpty) return;
    final card = events.first.card;
    if (events.any(
      (e) =>
          e.card.epoch != context.sessionEpoch ||
          e.card.source != card.source ||
          e.card.identityRevision != card.identityRevision,
    )) {
      return;
    }
    final store = appIdentity;
    final mobile = card.source == RecommendationSource.app;
    if (mobile && store?.revision != card.identityRevision) return;
    final device = mobile
        ? await api.appDeviceInfo(context: context)
        : const AppDeviceInfo();
    final identity = mobile ? await store?.requestIdentity() : null;
    if (mobile &&
        (identity == null || identity.revision != card.identityRevision)) {
      return;
    }
    await api.recommendationReports.send(
      [
        for (final e in events)
          ApiRecommendationEvent(
            click: e.interaction == RecommendationInteraction.click,
            id: e.card.id,
            goto: e.card.goto,
            trackId: e.interaction == RecommendationInteraction.click
                ? e.card.clickTrackId ?? e.card.trackId
                : e.card.trackId,
            cid: e.card.cid,
            cardType: e.card.cardType,
            cardGoto: e.card.cardGoto,
            freshType: e.card.freshType,
            appCardFields: e.card.appReportFields,
            viewport: e.viewport,
            position: e.card.responsePosition ?? e.position,
            row: e.row,
            column: e.column,
            timestamp: e.timestamp,
          ),
      ],
      desktop: card.source == RecommendationSource.desktop,
      appBuvid: identity?.buvid,
      appMid: identity?.accountMid,
      appDevice: device,
      context: context,
    );
  }, cancellation: cancellation);

  @override
  String get feedbackScope => 'session:${requests.sessionEpoch}';

  @override
  Future<void> rejectRecommendation(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) => _submitFeedback(feedback, undo: false, cancellation: cancellation);

  @override
  Future<void> undoRecommendationFeedback(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) => _submitFeedback(feedback, undo: true, cancellation: cancellation);

  Future<void> _submitFeedback(
    RecommendationFeedback feedback, {
    required bool undo,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    try {
      if (feedback.source == RecommendationSource.app) {
        final store = appIdentity;
        if (store == null) {
          throw const ApiFailure(
            ApiFailureCategory.unavailable,
            'app_feedback',
          );
        }
        final identity = await store.requestIdentity();
        final token = identity.accessToken;
        if (identity.revision != feedback.identityRevision) {
          throw const ApiFailure(ApiFailureCategory.cancelled, 'app_feedback');
        }
        if (token == null) {
          throw const AppFailure(
            AppFailureKind.authentication,
            '请在账号菜单重新登录后再反馈 App 推荐',
          );
        }
        final reason = feedback.selectedReason;
        await AppRecommendationClient(api).feedback(
          aid: feedback.aid,
          buvid: identity.buvid,
          accessToken: token,
          goto: feedback.goto,
          undo: undo,
          reason: reason == null
              ? null
              : ApiAppFeedbackReason(
                  id: reason.id,
                  name: reason.name,
                  kind: reason.kind == RecommendationFeedbackReasonKind.dislike
                      ? ApiAppFeedbackKind.dislike
                      : ApiAppFeedbackKind.feedback,
                ),
          context: context,
        );
        if (identity.revision != store.revision) {
          throw const ApiFailure(ApiFailureCategory.cancelled, 'app_feedback');
        }
        return;
      }
      final client = FeedCardActionsClient(api);
      final value = ApiRecommendationFeedback(
        aid: feedback.aid,
        goto: feedback.goto,
        trackId: feedback.trackId,
        ownerMid: feedback.ownerMid,
        reason: switch (feedback.target) {
          RecommendationFeedbackTarget.content =>
            ApiRecommendationFeedbackReason.content,
          RecommendationFeedbackTarget.uploader =>
            ApiRecommendationFeedbackReason.uploader,
        },
      );
      if (undo) {
        await client.undoRecommendationFeedback(value, context: context);
      } else {
        await client.rejectRecommendation(value, context: context);
      }
    } on ApiFailure catch (failure) {
      if (context.cancellation?.isCancelled != true &&
          {
            ApiFailureCategory.network,
            ApiFailureCategory.timeout,
            ApiFailureCategory.http,
            ApiFailureCategory.protocol,
          }.contains(failure.category)) {
        throw const UnknownWriteOutcome();
      }
      rethrow;
    }
  }, cancellation: cancellation);

  @override
  Future<PageResult<VideoSummary>> loadFeatured({
    required FeaturedSource source,
    required int batch,
    required bool refresh,
    FeaturedSeed? seed,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    if (source == FeaturedSource.desktop) {
      return _mapPage(
        await api.getDesktopFeatured(
          batch: batch,
          refresh: refresh,
          context: context,
        ),
      );
    }
    final store = appIdentity;
    if (source != FeaturedSource.mobile || store == null) {
      throw const ApiFailure(ApiFailureCategory.unavailable, 'story_featured');
    }
    final identity = await store.requestIdentity();
    try {
      final page = await api.getStoryFeatured(
        batch: batch,
        buvid: identity.buvid,
        accessToken: identity.accessToken,
        appAccountMid: identity.accountMid,
        context: context,
        bvid: seed?.video.value,
        aid: seed?.aid,
        cid: seed?.cid,
        trackId: seed?.trackId,
      );
      if (identity.revision != store.revision) {
        throw const ApiFailure(ApiFailureCategory.cancelled, 'story_featured');
      }
      return _mapPage(page);
    } on ApiFailure catch (failure) {
      if (failure.category == ApiFailureCategory.authentication &&
          identity.accessToken != null &&
          identity.revision == store.revision) {
        await store.invalidateAuthorization();
      }
      rethrow;
    }
  }, cancellation: cancellation);

  @override
  Future<PageResult<VideoSummary>> loadAppRecommendations({
    required AppRecommendationRequest request,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final epoch = requests.sessionEpoch;
    final store = appIdentity;
    if (store == null) {
      throw const ApiFailure(ApiFailureCategory.unavailable, 'app_recommended');
    }
    final identity = await store.requestIdentity();
    ApiPage<ApiAppRecommendation> result;
    try {
      result = await AppRecommendationClient(api).load(
        cursor: request.cursor,
        // The homepage uses the Pegasus double-column feed for both display ratios.
        standardCover: true,
        reason: switch (request.reason) {
          AppRecommendationLoadReason.initial =>
            ApiAppRecommendationLoadReason.initial,
          AppRecommendationLoadReason.tabClick =>
            ApiAppRecommendationLoadReason.tabClick,
          AppRecommendationLoadReason.pullDown =>
            ApiAppRecommendationLoadReason.pullDown,
          AppRecommendationLoadReason.refreshButton =>
            ApiAppRecommendationLoadReason.refreshButton,
          AppRecommendationLoadReason.loadMore =>
            ApiAppRecommendationLoadReason.loadMore,
          AppRecommendationLoadReason.identityChanged =>
            ApiAppRecommendationLoadReason.identityChanged,
        },
        buvid: identity.buvid,
        accessToken: identity.accessToken,
        appAccountMid: identity.accountMid,
        context: context,
      );
    } on ApiFailure catch (failure) {
      if (failure.category == ApiFailureCategory.authentication &&
          identity.accessToken != null &&
          identity.revision == store.revision) {
        await store.invalidateAuthorization();
      }
      rethrow;
    }
    if (identity.revision != store.revision) {
      throw const ApiFailure(ApiFailureCategory.cancelled, 'app_recommended');
    }
    const batchSize = BiliApiClient.maximumVideoCoverBatchSize;
    final coverBatches = [
      for (var start = 0; start < result.items.length; start += batchSize)
        List<String>.unmodifiable({
          for (final item in result.items.skip(start).take(batchSize))
            if (item.video.bvid.isNotEmpty) item.video.bvid,
        }),
    ];
    return PageResult(
      hasMore: result.hasMore,
      nextCursor: result.nextCursor,
      items: List.unmodifiable(
        result.items.indexed.map((entry) {
          final (index, item) = entry;
          final video = item.video;
          final trackId = item.trackId;
          final isVideo = video.bvid.isNotEmpty;
          final uri = item.navigationUri;
          final storyId =
              uri?.scheme == 'bilibili' &&
                  uri?.host == 'story' &&
                  uri!.userInfo.isEmpty &&
                  uri.pathSegments.length == 1
              ? uri.pathSegments.single
              : null;
          final id = isVideo
              ? video.bvid
              : VideoIdentifiers.bvidFromAid(item.param);
          final story =
              id != null &&
              ((storyId != null && (storyId == item.aid || storyId == id)) ||
                  item.cardGoto == 'vertical_av');
          final target = story
              ? RecommendationTarget(
                  kind: RecommendationTargetKind.video,
                  id: id,
                  story: true,
                  storyAid: item.aid,
                )
              : isVideo
              ? null
              : _appRecommendationTarget(item);
          final targetVideo = isVideo
              ? video.bvid
              : target?.kind == RecommendationTargetKind.video
              ? target?.id
              : null;
          final episodeId = target?.kind == RecommendationTargetKind.episode
              ? target?.id
              : null;
          return VideoSummary(
            id: VideoId(
              isVideo && item.cardGoto != 'vertical_av'
                  ? video.bvid
                  : 'app:${item.cardGoto}:${item.param}',
            ),
            recommendationCard: RecommendationCard(
              source: RecommendationSource.app,
              epoch: epoch,
              identityRevision: identity.revision,
              id: item.param,
              goto: item.goto ?? item.cardGoto,
              cardGoto: item.cardGoto,
              cardType: item.cardType,
              appCoverBatch: isVideo
                  ? coverBatches[index ~/ batchSize]
                  : const [],
              trackId: item.cardTrackId ?? trackId ?? '',
              clickTrackId: item.clickTrackId,
              responsePosition: item.responsePosition,
              appReportFields: item.reportFields,
              cid: video.previewCid,
            ),
            recommendationTarget: target,
            recommendationPlayback:
                (trackId != null || identity.accountMid != null) &&
                    (targetVideo != null || episodeId != null)
                ? RecommendationPlaybackContext(
                    videoId: targetVideo ?? '',
                    episodeId: episodeId,
                    trackId: trackId,
                    sessionEpoch: epoch,
                    appIdentityRevision: identity.accountMid == null
                        ? null
                        : identity.revision,
                  )
                : null,
            title: video.title,
            coverUrl: video.coverUrl?.toString() ?? '',
            cover43Url: video.cover43Url,
            author: video.ownerName,
            authorId: UserId.tryParse(video.ownerMid),
            duration: video.duration,
            previewCid: video.previewCid,
            playCount: video.playCount,
            danmakuCount: video.danmakuCount,
            publishedAt: video.publishedAt,
            likeCount: video.likeCount,
            categoryName: video.categoryName,
            isFollowed: video.isFollowed,
            recommendationReason: video.recommendationReason,
            recommendationFeedback: RecommendationFeedback.app(
              aid: item.param,
              goto: item.cardGoto,
              ownerMid: video.ownerMid ?? '0',
              identityRevision: identity.revision,
              reasons: item.reasons
                  .map(
                    (reason) => RecommendationFeedbackReason(
                      id: reason.id,
                      name: reason.name,
                      kind: reason.kind == ApiAppFeedbackKind.dislike
                          ? RecommendationFeedbackReasonKind.dislike
                          : RecommendationFeedbackReasonKind.feedback,
                      target: reason.targetsUploader
                          ? RecommendationFeedbackTarget.uploader
                          : RecommendationFeedbackTarget.content,
                    ),
                  )
                  .toList(),
            ),
          );
        }),
      ),
    );
  }, cancellation: cancellation);

  @override
  Future<Map<String, Uri>> loadWideCovers(
    List<String> bvids, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) => api.getVideoWideCoverUrls(bvids, context: context),
    cancellation: cancellation,
  );

  @override
  Future<DateTime?> loadPublicationTime(
    VideoId id, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) async =>
        (await api.getVideoDetail(id.value, context: context)).publishedAt,
    cancellation: cancellation,
  );

  static RecommendationTarget _appRecommendationTarget(
    ApiAppRecommendation item,
  ) {
    if (item.cardGoto == 'bangumi') {
      return RecommendationTarget(
        kind: RecommendationTargetKind.episode,
        id: item.param,
      );
    }
    if (item.liveRoomId case final roomId?) {
      return RecommendationTarget(
        kind: RecommendationTargetKind.live,
        id: roomId,
      );
    }
    final uri = item.navigationUri;
    if (uri != null && uri.userInfo.isEmpty) {
      final parts = uri.pathSegments.where((part) => part.isNotEmpty).toList();
      String? positiveId(String? value) =>
          value != null && RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(value)
          ? value
          : null;
      if (uri.scheme == 'bilibili') {
        if (uri.host == 'video' && parts.length == 1) {
          final value = parts.single;
          final bvid = VideoId(value).isValid
              ? value
              : VideoIdentifiers.bvidFromAid(value);
          if (bvid != null) {
            return RecommendationTarget(
              kind: RecommendationTargetKind.video,
              id: bvid,
            );
          }
        }
        if (uri.host == 'bangumi' &&
            parts.length == 2 &&
            parts.first == 'season') {
          final id = positiveId(parts.last);
          if (id != null) {
            return RecommendationTarget(
              kind: RecommendationTargetKind.season,
              id: id,
            );
          }
        }
        if (uri.host == 'bangumi' &&
            parts.length == 2 &&
            parts.first == 'play' &&
            parts.last.startsWith('ep')) {
          final id = positiveId(parts.last.substring(2));
          if (id != null) {
            return RecommendationTarget(
              kind: RecommendationTargetKind.episode,
              id: id,
            );
          }
        }
        if (parts.length == 1) {
          final id = positiveId(parts.single);
          if (id != null &&
              const {'following', 'opus', 'dynamic'}.contains(uri.host)) {
            return RecommendationTarget(
              kind: RecommendationTargetKind.dynamic,
              id: id,
              url: Uri.https('t.bilibili.com', '/$id'),
            );
          }
        }
      }
      if (uri.scheme == 'https' &&
          uri.port == 443 &&
          const {
            'www.bilibili.com',
            'live.bilibili.com',
            't.bilibili.com',
            'space.bilibili.com',
          }.contains(uri.host)) {
        return RecommendationTarget(
          kind: RecommendationTargetKind.external,
          url: uri,
        );
      }
    }
    return const RecommendationTarget(
      kind: RecommendationTargetKind.unsupported,
    );
  }

  @override
  Future<List<VideoCategory>> loadCategories({
    required RequestCancellation cancellation,
  }) async => const [
    VideoCategory(id: '1', name: '动画'),
    VideoCategory(id: '3', name: '音乐'),
    VideoCategory(id: '4', name: '游戏'),
    VideoCategory(id: '5', name: '娱乐'),
    VideoCategory(id: '36', name: '知识'),
    VideoCategory(id: '188', name: '科技'),
    VideoCategory(id: '160', name: '生活'),
    VideoCategory(id: '211', name: '美食'),
    VideoCategory(id: '217', name: '动物圈'),
    VideoCategory(id: '119', name: '鬼畜'),
    VideoCategory(id: '155', name: '时尚'),
    VideoCategory(id: '181', name: '影视'),
  ];

  @override
  Future<List<VideoCategory>> loadRankingCategories({
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final regions = await RankingClient(api).getRegions(context: context);
    return List.unmodifiable([
      for (final region in regions)
        VideoCategory(id: region.id, name: region.name),
    ]);
  }, cancellation: cancellation);

  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    if (categoryId != null) {
      return _mapPage(
        await api.getRegionalVideos(
          categoryId: categoryId,
          page: page,
          context: context,
        ),
      );
    }
    return _loadRecommendations(
      page: page,
      cancellation: cancellation,
      context: context,
    );
  }, cancellation: cancellation);

  @override
  Future<PageResult<VideoSummary>> loadDesktopRecommendations({
    required int page,
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) => _loadRecommendations(
      page: page,
      cancellation: cancellation,
      desktop: true,
      context: context,
    ),
    cancellation: cancellation,
  );

  Future<PageResult<VideoSummary>> _loadRecommendations({
    required int page,
    required RequestCancellation cancellation,
    bool desktop = false,
    required ApiRequestContext context,
  }) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final epoch = requests.sessionEpoch;
    if (desktop && _desktopRecommendationEpoch != epoch) {
      _desktopRecommendationEpoch = epoch;
      _desktopRecommendationIndex = 0;
    }
    final pulls = desktop ? _desktopRecommendationPulls : _recommendationPulls;
    final pending = pulls[cancellation];
    final pull =
        pending != null && pending.page == page && pending.epoch == epoch
        ? pending
        : _RecommendationPull(
            page,
            desktop ? _desktopRecommendationIndex++ : ++_recommendationIndex,
            epoch,
          );
    pulls[cancellation] = pull;
    final result = _mapPage(
      desktop
          ? await api.getDesktopRecommended(
              freshIndex: pull.index,
              loadMore: page > 1,
              context: context,
            )
          : await api.getRecommended(page: pull.index, context: context),
      source: desktop ? RecommendationSource.desktop : RecommendationSource.web,
      epoch: epoch,
      freshType: desktop && pull.index == 0
          ? 0
          : desktop && page == 1
          ? 3
          : 4,
    );
    // An empty success also consumes its sample. A late old response must not
    // clear the retry index of a newer page or account session.
    if (!cancellation.isCancelled &&
        epoch == requests.sessionEpoch &&
        identical(pulls[cancellation], pull)) {
      pulls[cancellation] = null;
    }
    return result;
  }

  @override
  Future<PageResult<VideoSummary>> loadRanking({
    required String categoryId,
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) async => _mapPage(
      await api.getRanking(categoryId: categoryId, context: context),
    ),
    cancellation: cancellation,
  );

  @override
  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final result = await api.getPopular(page: page, context: context);
    return _mapPage(result);
  }, cancellation: cancellation);

  @override
  Future<List<PopularWeek>> loadPopularWeeks({
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final weeks = await api.getPopularWeeks(context: context);
    return List.unmodifiable([
      for (final week in weeks)
        PopularWeek(
          number: week.number,
          name: week.name,
          subject: week.subject,
        ),
    ]);
  }, cancellation: cancellation);

  @override
  Future<PageResult<VideoSummary>> loadPopularWeek({
    required int number,
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) async =>
        _mapPage(await api.getPopularWeek(number: number, context: context)),
    cancellation: cancellation,
  );

  @override
  Future<PageResult<VideoSummary>> loadPrecious({
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) async => _mapPage(await api.getPreciousVideos(context: context)),
    cancellation: cancellation,
  );

  PageResult<VideoSummary> _mapPage(
    ApiPage<ApiVideoSummary> result, {
    RecommendationSource? source,
    int? epoch,
    int? freshType,
  }) => PageResult(
    items: result.items
        .map(
          (item) => VideoSummary(
            id: VideoId(item.bvid),
            access: mapVideoAccess(item.access),
            previewCid: item.previewCid,
            title: item.title,
            coverUrl: item.coverUrl?.toString() ?? '',
            cover43Url: item.cover43Url,
            author: item.ownerName,
            authorAvatarUrl: item.ownerAvatarUrl,
            authorId: UserId.tryParse(item.ownerMid),
            duration: item.duration,
            playCount: item.playCount,
            likeCount: item.likeCount,
            categoryName: item.categoryName,
            isFollowed: item.isFollowed,
            danmakuCount: item.danmakuCount,
            publishedAt: item.publishedAt,
            recommendationReason: item.recommendationReason,
            recommendationPlayback: switch (item.featuredTrackId) {
              final trackId? => RecommendationPlaybackContext(
                videoId: item.bvid,
                trackId: trackId,
                sessionEpoch: requests.sessionEpoch,
                fromSpmid: null,
              ),
              null => null,
            },
            recommendationCard: switch (item.recommendationFeedback) {
              final feedback? when source != null && epoch != null =>
                RecommendationCard(
                  source: source,
                  epoch: epoch,
                  id: feedback.aid,
                  goto: feedback.goto,
                  trackId: feedback.trackId.length <= 2048
                      ? feedback.trackId
                      : '',
                  cid: item.previewCid,
                  freshType: freshType,
                ),
              _ => null,
            },
            recommendationFeedback: switch (item.recommendationFeedback) {
              final feedback? => RecommendationFeedback(
                aid: feedback.aid,
                goto: feedback.goto,
                trackId: feedback.trackId,
                ownerMid: feedback.ownerMid,
                source: source ?? RecommendationSource.web,
              ),
              null => null,
            },
          ),
        )
        .toList(growable: false),
    hasMore: result.hasMore,
  );
}

final class _RecommendationPull {
  const _RecommendationPull(this.page, this.index, this.epoch);

  final int page;
  final int index;
  final int epoch;
}
