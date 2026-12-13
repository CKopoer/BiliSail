import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../../../domain/video.dart';
import '../../../shared/data/video_access_mapper.dart';
import '../domain/library_repository.dart';

final class ApiLibraryRepository
    implements LibraryRepository, WatchHistoryMutations {
  ApiLibraryRepository(
    this.client,
    this.requests, {
    required String Function() accountScope,
    // Keep the public callback name descriptive.
    // ignore: prefer_initializing_formals
  }) : _accountScope = accountScope;
  final WatchHistoryClient client;
  final ApiRequests requests;
  final String Function() _accountScope;
  @override
  String get accountScope => _accountScope();

  @override
  Future<WatchHistoryPage> loadHistory({
    HistoryCategory category = HistoryCategory.all,
    String keyword = '',
    String? cursor,
    required RequestCancellation cancellation,
  }) {
    final scope = accountScope;
    return requests.run((context) async {
      if (!scope.startsWith('user:')) {
        throw const AppFailure(AppFailureKind.authentication, '请先登录后查看云端观看历史');
      }
      void checkCurrent() {
        if (cancellation.isCancelled ||
            scope != accountScope ||
            context.sessionEpoch != requests.sessionEpoch) {
          throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
        }
      }

      checkCurrent();
      final page = await client.load(
        type: switch (category) {
          HistoryCategory.all => ApiHistoryType.all,
          HistoryCategory.video => ApiHistoryType.archive,
          HistoryCategory.live => ApiHistoryType.live,
          HistoryCategory.article => ApiHistoryType.article,
        },
        keyword: keyword,
        cursor: cursor,
        context: context,
      );
      checkCurrent();
      return WatchHistoryPage(
        List.unmodifiable(
          page.items.map((item) {
            if (item.contentId case final id?) {
              return WatchHistoryEntry.content(
                type: switch (item.business) {
                  'live' => HistoryContentType.live,
                  'article' => HistoryContentType.article,
                  'article-list' => HistoryContentType.articleList,
                  _ => HistoryContentType.course,
                },
                id: id,
                title: item.title,
                coverUrl: item.coverUrl?.toString() ?? '',
                author: item.author,
                authorId: UserId.tryParse(item.authorMid),
                episodeTitle: item.business == 'cheese' ? item.showTitle : null,
                watchedAt: item.watchedAt,
                deletionKey: item.deletionKey,
                isLive: item.isLive,
                courseSeason: item.courseSeason,
                collectionArticleId:
                    item.business == 'article-list' && item.cid.isNotEmpty
                    ? item.cid
                    : null,
              );
            }
            return WatchHistoryEntry(
              video: VideoSummary(
                id: VideoId(item.bvid),
                access: mapVideoAccess(item.access),
                title: item.title,
                coverUrl: item.coverUrl?.toString() ?? '',
                author: item.author,
                authorId: UserId.tryParse(item.authorMid),
                authorAvatarUrl: item.authorAvatarUrl,
                duration: item.duration,
                previewCid: item.cid.isEmpty ? null : item.cid,
                // The history card displays watchedAt, not a publication date.
              ),
              part: VideoPart(
                cid: item.cid,
                page: item.page,
                title: item.partTitle,
                duration: item.duration,
              ),
              position: item.position,
              watchedAt: item.watchedAt,
              episodeId: item.episodeId,
              episodeTitle: item.business == 'pgc' ? item.showTitle : null,
              deletionKey: item.deletionKey,
            );
          }),
        ),
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
      );
    }, cancellation: cancellation);
  }

  @override
  Future<void> deleteHistory(
    String deletionKey, {
    required RequestCancellation cancellation,
  }) => _write(
    (context) => client.delete(deletionKey, context: context),
    cancellation,
  );

  @override
  Future<void> clearHistory({required RequestCancellation cancellation}) =>
      _write((context) => client.clear(context: context), cancellation);

  Future<void> _write(
    Future<void> Function(ApiRequestContext) operation,
    RequestCancellation cancellation,
  ) {
    final scope = accountScope;
    return requests.run((context) async {
      void checkCurrent() {
        if (cancellation.isCancelled ||
            scope != accountScope ||
            context.sessionEpoch != requests.sessionEpoch) {
          throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
        }
      }

      checkCurrent();
      if (!scope.startsWith('user:')) {
        throw const AppFailure(AppFailureKind.authentication, '请先登录');
      }
      try {
        await operation(context);
      } on ApiFailure catch (failure) {
        checkCurrent();
        if ({
          ApiFailureCategory.network,
          ApiFailureCategory.timeout,
          ApiFailureCategory.http,
          ApiFailureCategory.protocol,
        }.contains(failure.category)) {
          throw const HistoryWriteUncertain();
        }
        rethrow;
      }
      checkCurrent();
    }, cancellation: cancellation);
  }
}
