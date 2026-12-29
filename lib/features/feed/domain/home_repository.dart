import '../../../domain/content_filter.dart';
import '../../../domain/dynamic_post.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/favorite_content_filter.dart';
import '../../../domain/video_access.dart';
import '../../../domain/request_cancellation.dart';
import 'home_channel.dart';

enum HomeEntryKind { video, season, live, dynamic, folder, collection }

final class HomeEntry {
  const HomeEntry({
    required this.id,
    this.dynamicPost,
    required this.title,
    required this.kind,
    this.coverUrl,
    this.cover43Url,
    this.subtitle = '',
    this.progress = '',
    this.badges = const [],
    this.description = '',
    this.bvid,
    this.aid,
    this.previewCid,
    this.isPgc = false,
    this.partCount,
    this.access = const VideoAccess(),
    this.url,
    this.authorName = '',
    this.authorAvatarUrl,
    this.authorMid,
    this.duration,
    this.publishedAt,
    this.timelineDay,
    this.publishText = '',
    this.playCountText = '',
    this.danmakuCountText = '',
    this.popularityText = '',
    this.areaName = '',
    this.contentCount,
    this.viewCount,
    this.isPrivate,
    this.createdAt,
    this.children = const [],
  });
  final DynamicPost? dynamicPost;

  bool blockedDynamicBy(ContentFilter filter) =>
      dynamicPost?.blockedBy(filter) ??
      (filter.matches(title) || filter.matches(description));

  final String id;
  final String title;
  final HomeEntryKind kind;
  final Uri? coverUrl;
  final Uri? cover43Url;
  final String subtitle;
  final String progress;
  final List<String> badges;
  final String description;
  final String? bvid;
  final String? aid;
  final String? previewCid;
  final bool isPgc;
  final int? partCount;
  final VideoAccess access;
  final Uri? url;
  final String authorName;
  final Uri? authorAvatarUrl;
  final String? authorMid;
  final Duration? duration;
  final DateTime? publishedAt;
  final String? timelineDay;
  final String publishText;
  final String playCountText;
  final String danmakuCountText;
  final String popularityText;
  final String areaName;
  final int? contentCount;
  final int? viewCount;
  final bool? isPrivate;
  final DateTime? createdAt;
  final List<HomeEntry> children;
}

typedef PgcTimelineDay = ({String date, bool isToday, int? dayOfWeek});

final class HomePage {
  const HomePage(
    this.items, {
    required this.hasMore,
    this.nextCursor,
    this.favoriteFolderId,
    this.timelineDays = const [],
  });
  final List<HomeEntry> items;
  final bool hasMore;
  final String? nextCursor;
  // Keep the server folder identity separate from local snapshot cursors.
  final String? favoriteFolderId;
  // Preserve dates with no releases so the calendar still opens on today.
  final List<PgcTimelineDay> timelineDays;
}

typedef HomeQuery = ({
  HomeChannel channel,
  String section,
  String scope,
  String? folderId,
});

abstract interface class HomeRepository {
  String get accountScope;
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  });
}

abstract interface class HomeFavoriteContentRepository {
  Future<HomePage> loadFilteredFavorites(
    HomeQuery query,
    FavoriteContentFilter filter, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  });
}

extension HomeFavoriteContentReads on HomeRepository {
  Future<HomePage> loadWithFavoriteFilter(
    HomeQuery query, {
    FavoriteContentFilter filter = defaultFavoriteContentFilter,
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) {
    if (filter == defaultFavoriteContentFilter) {
      return load(
        query,
        page: page,
        cursor: cursor,
        cancellation: cancellation,
      );
    }
    final repository = this;
    if (repository is! HomeFavoriteContentRepository) {
      throw const AppFailure(AppFailureKind.protocol, '当前无法筛选收藏内容');
    }
    return (repository as HomeFavoriteContentRepository).loadFilteredFavorites(
      query,
      filter,
      page: page,
      cursor: cursor,
      cancellation: cancellation,
    );
  }
}

/// Optional write capability of the account's collected folders/UGC collections.
abstract interface class HomeSubscriptionRepository {
  Future<void> unsubscribeFavorite(
    HomeEntry entry, {
    required String scope,
    required RequestCancellation cancellation,
  });
}

abstract interface class HomeFavoriteRepository {
  Future<void> removeFavorite(
    HomeEntry entry, {
    required String folderId,
    required String scope,
    required RequestCancellation cancellation,
  });

  Future<void> deleteFavoriteFolder(
    HomeEntry entry, {
    required String scope,
    required RequestCancellation cancellation,
  });
}

abstract interface class HomeWatchLaterRepository {
  Future<void> removeWatchLater(
    HomeEntry entry, {
    required String scope,
    required RequestCancellation cancellation,
  });
}

enum WatchLaterClear { all, watched }

abstract interface class HomeWatchLaterCleanupRepository {
  Future<void> clearWatchLater(
    WatchLaterClear mode, {
    required String scope,
    required RequestCancellation cancellation,
  });
}
