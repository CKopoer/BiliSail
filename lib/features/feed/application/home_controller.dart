import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/content_filter.dart';
import '../../../domain/favorite_content_filter.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/user.dart';
import '../../../shared/application/recommendation_filter_provider.dart';
import '../domain/dynamic_author.dart';
import '../../settings/application/settings_controller.dart';
import '../../../core/network/api_requests.dart';
import '../domain/home_channel.dart';
import '../domain/home_repository.dart';
import '../domain/pgc_filter.dart';
import 'watch_later_removal_controller.dart';
import 'home_repository_provider.dart';
export 'home_repository_provider.dart';

final homeControllerProvider = NotifierProvider.autoDispose
    .family<HomeController, HomeState, HomeQuery>(
      HomeController.new,
      // The workspace and each account-content list override this family.
      // Declare scoping so nested overrides fork their family directory instead
      // of redirecting sibling queries into the account list's container.
      dependencies: const [],
    );

final dynamicAuthorFeedProvider = NotifierProvider.autoDispose
    .family<HomeController, HomeState, ({HomeQuery query, UserId authorId})>(
      (request) => HomeController(request.query, authorId: request.authorId),
      dependencies: [homeControllerProvider],
    );

// A status selection must not replace the unfiltered recent follows shown
// above recommendations. Only the selected status needs a separate feed.
final pgcFollowStatusProvider = NotifierProvider.autoDispose
    .family<PgcFollowSelection, PgcFollowStatus, HomeQuery>(
      (_) => PgcFollowSelection(),
      dependencies: [homeControllerProvider],
    );

final class PgcFollowSelection extends Notifier<PgcFollowStatus> {
  @override
  PgcFollowStatus build() => PgcFollowStatus.all;

  void select(PgcFollowStatus status) => state = status;
}

final filteredFollowsProvider = NotifierProvider.autoDispose
    .family<
      HomeController,
      HomeState,
      ({HomeQuery query, PgcFollowStatus status})
    >(
      (request) => HomeController(request.query, followStatus: request.status),
      dependencies: [homeControllerProvider],
    );

final pgcFiltersProvider = FutureProvider.autoDispose
    .family<List<PgcFilterGroup>, HomeQuery>(
      (ref, query) {
        final repository = ref.watch(homeRepositoryProvider);
        if (repository is! HomePgcRepository) return const [];
        final cancellation = RequestCancellation();
        ref.onDispose(cancellation.cancel);
        return (repository as HomePgcRepository).loadPgcFilters(
          query,
          cancellation: cancellation,
        );
      },
      retry: (_, _) => null,
      dependencies: [homeControllerProvider],
    );

extension PgcHomeQuery on HomeQuery {
  bool get isPgcIndex =>
      channel.isPgc &&
      section != '时间表' &&
      section != '我的追番' &&
      section != '我的追剧';

  List<HomeQuery> pgcShelves({required bool signedIn}) {
    if (!channel.isPgc || section != '推荐') return const [];
    HomeQuery shelf(String name) =>
        (channel: channel, section: name, scope: scope, folderId: null);
    return [
      if (signedIn) shelf(channel == HomeChannel.cinema ? '我的追剧' : '我的追番'),
      if (channel != HomeChannel.cinema) shelf('时间表'),
    ];
  }
}

final class HomeState {
  const HomeState({
    this.items = const AsyncLoading(),
    this.hasMore = false,
    this.loadingMore = false,
    this.refreshing = false,
    this.limitReached = false,
    this.pageError,
    this.timelineDays = const [],
    this.timelineDay = '',
    this.unsubscribing = const {},
  });
  final AsyncValue<List<HomeEntry>> items;
  final bool hasMore;
  final bool loadingMore;
  final bool refreshing;
  final bool limitReached;
  final Object? pageError;
  final List<PgcTimelineDay> timelineDays;
  final String timelineDay;
  // Pending subscription, video and folder removals share the same card state.
  final Set<(HomeEntryKind, String)> unsubscribing;

  HomeState withActivity({
    Set<(HomeEntryKind, String)>? unsubscribing,
    bool? refreshing,
  }) => HomeState(
    items: items,
    hasMore: hasMore,
    loadingMore: refreshing == true ? false : loadingMore,
    refreshing: refreshing ?? this.refreshing,
    limitReached: limitReached,
    pageError: pageError,
    timelineDays: timelineDays,
    timelineDay: timelineDay,
    unsubscribing: unsubscribing ?? this.unsubscribing,
  );
}

final class HomeController extends Notifier<HomeState> {
  HomeController(this.query, {this.authorId, this.followStatus});
  static const maxFavoriteEntries = 500;
  // The image/text tab filters an all-types feed. Advancing empty pages are
  // valid, but a bounded scan avoids an endless layout-driven request loop.
  static const _maxPagesWithoutNewItems = 3;
  final HomeQuery query;
  bool _liveAsGuest = false;
  HomeRepository get _listRepository => ref.read(
    _liveAsGuest ? guestLiveRecommendationsProvider : homeRepositoryProvider,
  );
  final UserId? authorId;
  final PgcFollowStatus? followStatus;
  FavoriteContentFilter _favoriteFilter = defaultFavoriteContentFilter;
  FavoriteContentFilter get favoriteFilter => _favoriteFilter;
  Map<String, String> _pgcFilters = const {};
  Map<String, String> get pgcFilters => _pgcFilters;
  String? _selectedDay;

  Future<void> filterPgc(Map<String, String> filters) async {
    if (!query.isPgcIndex ||
        mapEquals(_pgcFilters, filters) ||
        ref.read(homeRepositoryProvider) is! HomePgcRepository) {
      return;
    }
    _pgcFilters = Map.unmodifiable(filters);
    await refresh();
  }

  void selectTimelineDay(String day) {
    if (query.section != '时间表' ||
        state.timelineDay == day ||
        day.isNotEmpty && !state.timelineDays.any((item) => item.date == day)) {
      return;
    }
    _selectedDay = day;
    state = HomeState(
      items: state.items,
      timelineDays: state.timelineDays,
      timelineDay: day,
    );
  }

  HomeState _timeline(HomePage page, List<HomeEntry> items) {
    final days = page.timelineDays.isNotEmpty
        ? page.timelineDays
        : List<PgcTimelineDay>.unmodifiable([
            for (final date in {for (final item in items) ?item.timelineDay})
              (date: date, isToday: false, dayOfWeek: null),
          ]);
    if (_selectedDay != '' && !days.any((day) => day.date == _selectedDay)) {
      _selectedDay = null;
    }
    return HomeState(
      items: AsyncData(items),
      timelineDays: days,
      timelineDay:
          _selectedDay ??
          days.where((day) => day.isToday).firstOrNull?.date ??
          '',
    );
  }

  Future<void> filterFavorites(FavoriteContentFilter filter) async {
    if (filter == _favoriteFilter ||
        query.channel != HomeChannel.favorites ||
        query.folderId?.startsWith('ugc:') == true ||
        (query.folderId == null && query.section != '默认收藏夹') ||
        ref.read(homeRepositoryProvider) is! HomeFavoriteContentRepository) {
      return;
    }
    _favoriteFilter = filter;
    await refresh();
  }

  Future<HomePage> _load(
    HomeRepository repository, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) {
    final author = authorId;
    if (followStatus case final status?) {
      if (repository is! HomePgcRepository) {
        throw const AppFailure(AppFailureKind.protocol, '当前无法筛选追看状态');
      }
      return (repository as HomePgcRepository).loadPgcFollows(
        query,
        status,
        page: page,
        cancellation: cancellation,
      );
    }
    if (query.isPgcIndex && repository is HomePgcRepository) {
      return (repository as HomePgcRepository).loadPgcIndex(
        query,
        _pgcFilters,
        page: page,
        cancellation: cancellation,
      );
    }
    if (author != null) {
      if (repository is! HomeDynamicRepository) {
        throw const AppFailure(AppFailureKind.protocol, '当前无法按 UP 主筛选动态');
      }
      return (repository as HomeDynamicRepository).loadAuthorFeed(
        query,
        author,
        page: page,
        cursor: cursor,
        cancellation: cancellation,
      );
    }
    return repository.loadWithFavoriteFilter(
      query,
      filter: _favoriteFilter,
      page: page,
      cursor: cursor,
      cancellation: cancellation,
    );
  }

  final Map<VideoId, ({int page, String? cursor, bool reconcile})> _queuePages =
      {};
  ({int page, String? cursor, bool reconcile})? queuePageFor(VideoId id) =>
      _queuePages[id];
  void _trackQueuePage(List<HomeEntry> items, int page, String? cursor) {
    if (query.channel != HomeChannel.favorites) return;
    for (final item in items) {
      final id = VideoId(item.bvid ?? '');
      if (!id.isValid || _removedEntries.contains((item.kind, item.id))) {
        continue;
      }
      final previous = _queuePages[id];
      if (previous?.reconcile == true ||
          previous == null && _queuePages.length < maxFavoriteEntries) {
        _queuePages[id] = (page: page, cursor: cursor, reconcile: false);
      }
    }
  }

  bool get _isDynamic =>
      query.channel == HomeChannel.dynamic ||
      query.channel == HomeChannel.videoDynamic;
  final _dynamicPages = FilteredPageLimit<HomeEntry>(
    (item, filter) => item.blockedDynamicBy(filter),
  );
  bool get autoPagingPaused =>
      _isDynamic &&
      _dynamicPages.pausedFor(
        ref.read(savedDynamicFilterProvider),
        state.items.asData?.value ?? const [],
      );

  bool _reachedFavoriteLimit(int count) =>
      query.channel == HomeChannel.favorites && count >= maxFavoriteEntries;

  RequestCancellation? _cancellation;
  int _generation = 0;
  int _epoch = 0;
  int _page = 0;
  String? _cursor;
  String? _defaultFolderId;
  final Set<String> _seenCursors = {};
  int _pagesWithoutNewItems = 0;
  int _reconcileUntilPage = 0;
  final Map<(HomeEntryKind, String), RequestCancellation> _removals = {};
  final Set<(HomeEntryKind, String)> _removedEntries = {};
  Set<(HomeEntryKind, String)> get _pending => Set.unmodifiable(_removals.keys);

  @override
  HomeState build() {
    if (query.channel == HomeChannel.live &&
        query.folderId == null &&
        (query.section == '推荐' || query.section == '推荐直播')) {
      _liveAsGuest = ref.watch(
        recommendationSettingsProvider.select((s) => s.liveAsGuest),
      );
    }
    if (query.channel == HomeChannel.watchLater) {
      ref.listen(watchLaterRemovalProvider(query.scope), (previous, next) {
        if (previous != null && next.clearRevision > previous.clearRevision) {
          // The server decides which entries have been watched. Supersede any
          // pre-cleanup read in each retained tab, including other workspaces.
          ref.invalidateSelf();
          return;
        }
        if (previous?.removed.length == next.removed.length) return;
        final items = state.items.asData?.value;
        state = HomeState(
          items: items == null
              ? state.items
              : AsyncData(
                  List.unmodifiable(
                    items.where((entry) => !next.removed.contains(entry.id)),
                  ),
                ),
          hasMore: state.hasMore,
          loadingMore: state.loadingMore,
          refreshing: state.refreshing,
          limitReached: state.limitReached,
          pageError: state.pageError,
          unsubscribing: state.unsubscribing,
        );
      });
    }
    ref.onDispose(() {
      _generation++;
      _cancellation?.cancel();
      for (final cancellation in _removals.values) {
        cancellation.cancel();
      }
    });
    Future<void>.microtask(refresh);
    return const HomeState();
  }

  void _resetPaging() {
    _page = 0;
    _queuePages.clear();
    _cursor = null;
    _defaultFolderId = null;
    _seenCursors.clear();
    _pagesWithoutNewItems = 0;
    _reconcileUntilPage = 0;
    _removedEntries.clear();
  }

  Future<void> refresh() => _reload();

  Future<void> refreshOnReturn() async {
    if (!ref.mounted ||
        state.items.isLoading ||
        state.refreshing ||
        _removals.isNotEmpty ||
        query.channel == HomeChannel.watchLater &&
            ref.read(watchLaterRemovalProvider(query.scope)).busy) {
      return;
    }
    await _reload(retainItems: state.items.hasValue);
  }

  Future<void> _reload({bool retainItems = false}) async {
    if (!ref.mounted) return;
    final generation = ++_generation;
    _cancellation?.cancel();
    final cancellation = RequestCancellation();
    _cancellation = cancellation;
    final epoch = ref.read(sessionEpochProvider)();
    final retain = retainItems && _epoch == epoch;
    _epoch = epoch;
    if (retain) {
      state = state.withActivity(refreshing: true);
    } else {
      _resetPaging();
      state = HomeState(unsubscribing: _pending);
    }
    final repository = _listRepository;
    try {
      if (!_isCurrent(generation, cancellation, repository)) return;
      final result = await _load(
        repository,
        page: 1,
        cancellation: cancellation,
      );
      if (!_isCurrent(generation, cancellation, repository)) return;
      // Keep the old list, playback origins and cursor together until success.
      if (retain) _resetPaging();
      final items = _mergeItems(const [], result.items);
      if (query.section == '时间表' && !result.hasMore) {
        state = _timeline(result, items);
        return;
      }
      _trackQueuePage(result.items, 1, result.nextCursor);
      final limitReached = _reachedFavoriteLimit(items.length);
      if (_isDynamic && result.hasMore && !_cursorAdvances(result.nextCursor)) {
        throw const AppFailure(AppFailureKind.protocol, '动态分页游标没有前进，请重试');
      }
      _page = 1;
      _cursor = result.nextCursor;
      if (query.section == '默认收藏夹') {
        _defaultFolderId = result.favoriteFolderId ?? result.nextCursor;
      }
      if (_cursor case final cursor?) _seenCursors.add(cursor);
      _pagesWithoutNewItems = items.isEmpty ? 1 : 0;
      if (_isDynamic) {
        _dynamicPages.record(
          ref.read(savedDynamicFilterProvider),
          items,
          reset: true,
        );
      }
      state = HomeState(
        items: AsyncData(items),
        hasMore: result.hasMore && !limitReached,
        limitReached: limitReached,
        unsubscribing: _pending,
      );
    } catch (error, stack) {
      if (!_isCurrent(generation, cancellation, repository)) return;
      if (retain) {
        state = state.withActivity(refreshing: false);
        return;
      }
      if (error is AppFailure && error.kind == AppFailureKind.cancelled) return;
      state = HomeState(
        items: AsyncError(error, stack),
        unsubscribing: _pending,
      );
    }
  }

  Future<void> loadMore() async {
    final current = state.items.asData?.value;
    final cancellation = _cancellation;
    if (current == null ||
        cancellation == null ||
        cancellation.isCancelled ||
        !state.hasMore ||
        state.refreshing ||
        state.loadingMore) {
      return;
    }
    final generation = _generation;
    final repository = _listRepository;
    if (!_isCurrent(generation, cancellation, repository)) return;
    if (state.pageError != null) _pagesWithoutNewItems = 0;
    state = HomeState(
      items: AsyncData(current),
      hasMore: true,
      loadingMore: true,
      unsubscribing: _pending,
    );
    try {
      final result = await _load(
        repository,
        page: _page + 1,
        cursor: _cursor,
        cancellation: cancellation,
      );
      if (!_isCurrent(generation, cancellation, repository)) return;
      final items = _mergeItems(current, result.items);
      _trackQueuePage(result.items, _page + 1, result.nextCursor ?? _cursor);
      final limitReached = _reachedFavoriteLimit(items.length);
      final cursorStalled =
          _isDynamic && result.hasMore && !_cursorAdvances(result.nextCursor);
      if (!cursorStalled) {
        _page++;
        _cursor = result.nextCursor;
        if (_cursor case final cursor?) _seenCursors.add(cursor);
      }
      if (_isDynamic) {
        _dynamicPages.record(
          ref.read(savedDynamicFilterProvider),
          items.skip(current.length),
        );
      }
      _pagesWithoutNewItems = _page <= _reconcileUntilPage
          ? 0
          : items.length == current.length
          ? _pagesWithoutNewItems + 1
          : 0;
      state = HomeState(
        items: AsyncData(items),
        hasMore: result.hasMore && !limitReached,
        limitReached: limitReached,
        unsubscribing: _pending,
        pageError: limitReached || !result.hasMore
            ? null
            : cursorStalled
            ? const AppFailure(AppFailureKind.protocol, '动态分页游标没有前进，请重试')
            : _pagesWithoutNewItems >= _maxPagesWithoutNewItems
            ? const AppFailure(AppFailureKind.protocol, '连续多页没有新内容，可重试继续加载')
            : null,
      );
    } catch (error) {
      if (!_isCurrent(generation, cancellation, repository) ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return;
      }
      state = HomeState(
        items: AsyncData(current),
        hasMore: true,
        pageError: error,
        unsubscribing: _pending,
      );
    }
  }

  Future<bool> unsubscribeFavorite(HomeEntry entry) async {
    if (!ref.mounted ||
        query.channel != HomeChannel.favorites ||
        query.section != '我的收藏与订阅' ||
        query.folderId != null ||
        (entry.kind != HomeEntryKind.folder &&
            entry.kind != HomeEntryKind.collection)) {
      return false;
    }
    return _removeEntry(entry, (repository, cancellation) {
      if (repository is! HomeSubscriptionRepository) {
        throw const AppFailure(AppFailureKind.protocol, '当前无法取消订阅');
      }
      return (repository as HomeSubscriptionRepository).unsubscribeFavorite(
        entry,
        scope: query.scope,
        cancellation: cancellation,
      );
    });
  }

  bool canRemoveFavorite(HomeEntry entry) =>
      query.channel == HomeChannel.favorites &&
      !_favoriteFilter.searchesAllFolders &&
      (query.section == '默认收藏夹' || query.section == '我创建的收藏夹') &&
      (query.folderId != null || query.section == '默认收藏夹') &&
      query.folderId?.startsWith('ugc:') != true &&
      entry.kind == HomeEntryKind.video &&
      entry.aid != null;

  Future<bool> removeFavorite(HomeEntry entry) async {
    if (!canRemoveFavorite(entry)) return false;
    final folderId = query.folderId ?? _defaultFolderId;
    if (folderId == null) return false;
    return _removeEntry(entry, (repository, cancellation) {
      if (repository is! HomeFavoriteRepository) {
        throw const AppFailure(AppFailureKind.protocol, '当前无法取消收藏');
      }
      return (repository as HomeFavoriteRepository).removeFavorite(
        entry,
        folderId: folderId,
        scope: query.scope,
        cancellation: cancellation,
      );
    });
  }

  Future<bool> deleteFavoriteFolder(HomeEntry entry) async {
    if (query.channel != HomeChannel.favorites ||
        query.section != '我创建的收藏夹' ||
        query.folderId != null ||
        entry.kind != HomeEntryKind.folder ||
        entry.id == _cursor) {
      return false;
    }
    return _removeEntry(entry, (repository, cancellation) {
      if (repository is! HomeFavoriteRepository) {
        throw const AppFailure(AppFailureKind.protocol, '当前无法删除收藏夹');
      }
      return (repository as HomeFavoriteRepository).deleteFavoriteFolder(
        entry,
        scope: query.scope,
        cancellation: cancellation,
      );
    });
  }

  Future<bool> _removeEntry(
    HomeEntry entry,
    Future<void> Function(HomeRepository, RequestCancellation) write,
  ) async {
    if (!ref.mounted) return false;
    final key = (entry.kind, entry.id);
    final items = state.items.asData?.value;
    if (items == null ||
        !items.any((item) => (item.kind, item.id) == key) ||
        _removals.containsKey(key)) {
      return false;
    }
    final repository = ref.read(homeRepositoryProvider);
    final epoch = ref.read(sessionEpochProvider)();
    final filter = _favoriteFilter;
    final cancellation = RequestCancellation();
    _removals[key] = cancellation;
    state = state.withActivity(unsubscribing: _pending);
    bool current() =>
        ref.mounted &&
        !cancellation.isCancelled &&
        repository.accountScope == query.scope &&
        ref.read(sessionEpochProvider)() == epoch;
    try {
      if (!current()) return false;
      await write(repository, cancellation);
      if (!current()) return false;
      if (filter != _favoriteFilter) {
        await refresh();
        return current();
      }
      _removedEntries.add(key);
      if (_removedEntries.length > maxFavoriteEntries) {
        _removedEntries.remove(_removedEntries.first);
      }
      // A removal shifts server page offsets. Discard any outstanding read and
      // resume paging from page 1, deduplicating against the retained cards.
      final hasMore =
          state.hasMore ||
          state.loadingMore ||
          state.limitReached ||
          state.items.isLoading ||
          _page > 1;
      _generation++;
      _cancellation?.cancel();
      _cancellation = RequestCancellation();
      if (_page > _reconcileUntilPage) _reconcileUntilPage = _page;
      _page = 0;
      // Retained cards still need a playback origin. Their previous page is an
      // upper bound after a removal, but its cursor/snapshot may be invalid.
      // Keep the browser list intact and resolve the current page when clicked.
      if (entry.bvid case final bvid?) _queuePages.remove(VideoId(bvid));
      _queuePages.updateAll(
        (_, origin) => (page: origin.page, cursor: null, reconcile: true),
      );
      _cursor = null;
      _seenCursors.clear();
      _pagesWithoutNewItems = 0;
      state = HomeState(
        items: AsyncData(
          _mergeItems(const [], state.items.asData?.value ?? items),
        ),
        hasMore: hasMore,
        unsubscribing: _pending,
      );
      return true;
    } catch (error) {
      if (!current() ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return false;
      }
      rethrow;
    } finally {
      _removals.remove(key);
      if (ref.mounted) state = state.withActivity(unsubscribing: _pending);
    }
  }

  bool _isCurrent(
    int generation,
    RequestCancellation cancellation,
    HomeRepository repository,
  ) {
    if (!ref.mounted || generation != _generation || cancellation.isCancelled) {
      return false;
    }
    if (query.scope != repository.accountScope ||
        _epoch != ref.read(sessionEpochProvider)()) {
      cancellation.cancel();
      return false;
    }
    return true;
  }

  bool _cursorAdvances(String? cursor) =>
      cursor != null && cursor.isNotEmpty && !_seenCursors.contains(cursor);

  (HomeEntryKind, String) _mergeKey(HomeEntry entry) {
    if (query.section == '时间表') {
      // Upcoming releases can lack an episode ID and share a season.
      return (entry.kind, '${entry.id}:${entry.timelineDay}:${entry.subtitle}');
    }
    final videoOnly =
        query.channel == HomeChannel.videoDynamic ||
        query.channel == HomeChannel.dynamic && query.section == '视频';
    final bvid = entry.bvid;
    if (videoOnly &&
        entry.kind == HomeEntryKind.video &&
        bvid != null &&
        VideoId(bvid).isValid &&
        entry.dynamicPost?.original == null) {
      // Each coauthor has a different dynamic ID for the same archive.
      return (entry.kind, bvid);
    }
    return (entry.kind, entry.id);
  }

  List<HomeEntry> _mergeItems(
    List<HomeEntry> current,
    List<HomeEntry> incoming,
  ) {
    final removedWatchLater = query.channel == HomeChannel.watchLater
        ? ref.read(watchLaterRemovalProvider(query.scope)).removed
        : const <String>{};
    final unique = {
      for (final entry in current)
        if (!removedWatchLater.contains(entry.id)) _mergeKey(entry): entry,
    };
    for (final entry in incoming) {
      if (_removedEntries.contains((entry.kind, entry.id))) continue;
      if (removedWatchLater.contains(entry.id)) continue;
      final key = _mergeKey(entry);
      final previous = unique[key];
      if (previous != null && previous.id != entry.id && key.$2 == entry.bvid) {
        // Only the explicit upload action identifies the primary submission.
        // Otherwise keep the first coauthor in server order, including across
        // pages. Replacing the value preserves its slot and full interaction ID.
        if (previous.dynamicPost?.actionText == '投稿了视频' ||
            entry.dynamicPost?.actionText != '投稿了视频') {
          continue;
        }
      }
      if (previous == null && _reachedFavoriteLimit(unique.length)) continue;
      unique[key] = entry;
    }
    return List.unmodifiable(unique.values);
  }
}
