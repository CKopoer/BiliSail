import '../../../core/presentation/television_scope.dart';
import '../../../domain/user.dart';
import '../../../domain/content_filter.dart';
import '../../settings/application/settings_controller.dart';
import '../../../domain/dynamic_post.dart';
import '../../../shared/ui/responsive_card_grid.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/season_card.dart';
import '../../../shared/ui/sliver_dynamic_post_list.dart';
import '../../../shared/ui/network_avatar.dart';
import '../../../shared/ui/app_cover_image.dart';
import '../../../shared/ui/app_refresh_indicator.dart';
import '../../../shared/ui/paged_scroll_viewport.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/content_section_tabs.dart';
import '../../../shared/ui/favorite_content_toolbar.dart';
import '../../../shared/ui/favorite_folder_edit_dialog.dart';
import '../../../core/platform/external_links.dart';
import '../../../core/platform/window_size_policy.dart';
import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/favorite_content_filter.dart';
import '../../../domain/video.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../core/input/input_stroke.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/presentation/input_scope.dart';
import '../../settings/domain/shortcut_settings.dart';
import '../../../shared/ui/video_card.dart';
import '../../../shared/ui/video_card_interaction_scope.dart';
import '../../video/domain/video_card_interactions.dart';
import '../../video/domain/video_actions_repository.dart';
import 'watch_later_toolbar.dart';
import '../../../shared/ui/sliver_bottom_inset.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/workspace_link.dart';
import 'home_feed_cards.dart';
import 'pgc_home_header.dart';
import '../application/home_controller.dart';
import '../application/dynamic_authors_controller.dart';
import '../domain/dynamic_author.dart';
import '../application/favorite_playback_queue.dart';
import '../application/watch_later_removal_controller.dart';
import '../domain/home_channel.dart';
import '../domain/home_repository.dart';
import '../domain/pgc_filter.dart';

final class HomeContent extends ConsumerStatefulWidget {
  const HomeContent({
    super.key,
    required this.channel,
    required this.section,
    required this.isSignedIn,
    this.active = true,
    this.onLogin,
    this.onSectionSelected,
  });
  final HomeChannel channel;
  final String section;
  final bool isSignedIn;
  final bool active;
  final VoidCallback? onLogin;
  final ValueChanged<String>? onSectionSelected;
  @override
  ConsumerState<HomeContent> createState() => _HomeContentState();
}

final class _HomeContentState extends ConsumerState<HomeContent> {
  HomeEntry? _folder;
  HomeEntry? _liveParent;
  bool _expandedAreas = false;
  double _pgcFilterOffset = 0;
  final Set<HomeQuery> _visitedQueries = {};
  List<HomeEntry>? _bodyItems;
  ContentFilter? _videoDynamicFilter;
  HomeQuery? _bodyQuery;
  Set<(HomeEntryKind, String)>? _bodyUnsubscribing;
  Set<String>? _bodyWatchLaterPending;
  bool _bodyClearing = false;
  bool? _bodyHasLogin;
  bool? _bodyCanUnsubscribe;
  bool? _bodyCanFavorite;
  bool? _bodyCanCreateFolder;
  Widget? _bodySliver;
  FavoriteQueueRequest? _favoriteRequest;
  UserId? _dynamicAuthor;
  String? _accountScope;
  String _bodyDay = '';

  void _clearBodyCache() {
    _bodyItems = null;
    _videoDynamicFilter = null;
    _bodyQuery = null;
    _bodyUnsubscribing = null;
    _bodyWatchLaterPending = null;
    _bodyHasLogin = null;
    _bodyCanUnsubscribe = null;
    _bodyCanFavorite = null;
    _bodyCanCreateFolder = null;
    _bodySliver = null;
  }

  @override
  void didUpdateWidget(HomeContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel != widget.channel ||
        oldWidget.section != widget.section ||
        oldWidget.isSignedIn != widget.isSignedIn) {
      _clearBodyCache();
      _pgcFilterOffset = 0;
      _folder = null;
      _liveParent = null;
      _visitedQueries.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final follows = widget.section == '我的追番' || widget.section == '我的追剧';
    final needsLogin =
        widget.channel.requiresAccount ||
        follows ||
        widget.section == '我的关注' ||
        widget.section == '观看记录';
    if (needsLogin && !widget.isSignedIn) {
      return SingleChildScrollView(
        child: StateView.empty(
          message: '登录后可查看${follows ? widget.section : widget.channel.label}',
          icon: Icons.person_outline,
          actionLabel: '登录账号',
          onAction: widget.onLogin,
        ),
      );
    }
    final repository = ref.watch(homeRepositoryProvider);
    final scope = repository.accountScope;
    if (_accountScope != scope) {
      _accountScope = scope;
      _pgcFilterOffset = 0;
      _dynamicAuthor = null;
      _folder = null;
      _visitedQueries.clear();
      _clearBodyCache();
    }
    final isDynamic =
        repository is HomeDynamicRepository &&
        (widget.channel == HomeChannel.dynamic ||
            widget.channel == HomeChannel.videoDynamic);
    final pageActive = widget.active && WorkspaceActivity.isActive(context);
    if (isDynamic) {
      final selected = ref.watch(
        dynamicAuthorsProvider(scope).select((state) => state.selected?.id),
      );
      // A hidden tab keeps its current list and request ownership. Apply the
      // shared selection on activation rather than loading every retained tab.
      if (pageActive && selected != _dynamicAuthor) {
        _dynamicAuthor = selected;
        _clearBodyCache();
      }
    }
    final liveBrowse =
        widget.channel == HomeChannel.live &&
        (widget.section == '推荐直播' || widget.section == '全部分区');
    final areasQuery = (
      channel: HomeChannel.live,
      section: '全部分区',
      scope: scope,
      folderId: null,
    );
    final areas = liveBrowse
        ? ref.watch(homeControllerProvider(areasQuery))
        : null;
    final query = (
      channel: widget.channel,
      section: liveBrowse ? '推荐' : widget.section,
      scope: scope,
      folderId: _folder?.kind == HomeEntryKind.collection
          ? 'ugc:${_folder?.id}'
          : _folder?.id,
    );
    if (_dynamicAuthor == null) _visitedQueries.add(query);
    if (_visitedQueries.length > 20) {
      // Retain the parent plus at most 19 recently visited folders per subtab.
      final evicted = _visitedQueries.firstWhere(
        (entry) => entry.folderId != null && entry != query,
      );
      _visitedQueries.remove(evicted);
    }
    for (final visited in _visitedQueries) {
      if (_dynamicAuthor == null) ref.watch(homeControllerProvider(visited));
    }
    final author = _dynamicAuthor;
    final canFilterFollows =
        follows && widget.channel.isPgc && repository is HomePgcRepository;
    final followStatus = canFilterFollows
        ? ref.watch(pgcFollowStatusProvider(query))
        : PgcFollowStatus.all;
    final provider = author != null
        ? dynamicAuthorFeedProvider((query: query, authorId: author))
        : followStatus != PgcFollowStatus.all
        ? filteredFollowsProvider((query: query, status: followStatus))
        : homeControllerProvider(query);
    final feed = ref.watch(provider);
    final canCreateFolder =
        query.channel == HomeChannel.favorites &&
        query.section == '我创建的收藏夹' &&
        query.folderId == null &&
        !feed.hasMore;
    final dynamicFilter =
        widget.channel == HomeChannel.dynamic ||
            widget.channel == HomeChannel.videoDynamic
        ? ref.watch(savedDynamicFilterProvider)
        : null;
    final controller = ref.read(provider.notifier);
    final pgcIndex = repository is HomePgcRepository && query.isPgcIndex;
    final shelves = pgcIndex
        ? query.pgcShelves(signedIn: widget.isSignedIn)
        : const <HomeQuery>[];
    final favoriteFilter = controller.favoriteFilter;
    final folderTitle = favoriteFilter.searchesAllFolders
        ? '我的全部收藏'
        : _folder?.title ?? widget.section;
    final favoriteRequest = _favoriteRequest =
        widget.channel == HomeChannel.favorites &&
            (_folder != null || widget.section == '默认收藏夹')
        ? (query: query, title: folderTitle)
        : null;
    final favoriteQueue = favoriteRequest == null
        ? null
        : ref.watch(favoritePlaybackQueueProvider(favoriteRequest));
    if (_bodyQuery != query || feed.items.asData?.value.isNotEmpty != true) {
      // A full load, empty/error state or query replacement has no retained
      // body. Release its models and callbacks; paging errors still carry data.
      _clearBodyCache();
    }
    final supportsFavoriteFilters =
        repository is HomeFavoriteContentRepository &&
        favoriteRequest != null &&
        _folder?.kind != HomeEntryKind.collection;
    Future<void> refresh() async {
      _pgcFilterOffset = 0;
      await Future.wait([
        controller.refresh(),
        for (final shelf in shelves)
          ref.read(homeControllerProvider(shelf).notifier).refresh(),
        if (isDynamic)
          ref.read(dynamicAuthorsProvider(scope).notifier).refresh(),
      ]);
    }

    final watchLaterActions = widget.channel == HomeChannel.watchLater
        ? ref.watch(watchLaterRemovalProvider(scope))
        : null;
    return CommandTargetScope<Object>(
      scope: CommandScope.page,
      active: pageActive,
      merge: const {ShortcutAction.refresh},
      commands: {
        if (pageActive)
          ShortcutAction.refresh: (stroke) async {
            if (stroke.phase != InputPhase.down) return CommandOutcome.noOp;
            await refresh();
            return CommandOutcome.completed;
          },
      },
      child: PagedScrollViewport(
        key: ValueKey((query, _dynamicAuthor, favoriteFilter)),
        keepScrollOffset: _dynamicAuthor == null,
        active: widget.active,
        canLoadMore:
            !(widget.channel == HomeChannel.live && widget.section == '我的关注') &&
            feed.hasMore &&
            !controller.autoPagingPaused &&
            !feed.loadingMore &&
            !feed.refreshing &&
            feed.items.asData != null &&
            feed.pageError == null,
        contentVersion: (feed, dynamicFilter),
        onLoadMore: controller.loadMore,
        onReactivate: switch (widget.channel) {
          HomeChannel.watchLater ||
          HomeChannel.favorites => controller.refreshOnReturn,
          _ => null,
        },
        onRefresh: refresh,
        builder: (scrollController) => AppRefreshIndicator(
          onRefresh: refresh,
          child: CustomScrollView(
            key: _dynamicAuthor != null
                ? ValueKey((query, _dynamicAuthor))
                : PageStorageKey(
                    'home-${widget.channel.name}-${widget.section}-$scope-${query.folderId}',
                  ),
            controller: scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              if (liveBrowse && areas != null)
                areas.items.when(
                  loading: () => const SliverToBoxAdapter(
                    child: LinearProgressIndicator(),
                  ),
                  error: (error, _) => SliverToBoxAdapter(
                    child: StateView.error(
                      message: _message(error),
                      onAction: ref
                          .read(homeControllerProvider(areasQuery).notifier)
                          .refresh,
                    ),
                  ),
                  data: _liveAreaFilters,
                ),
              SliverCardGridPadding(
                sliver: SliverMainAxisGroup(
                  slivers: [
                    for (final shelf in shelves)
                      SliverToBoxAdapter(
                        key: ValueKey(shelf),
                        child: PgcHomeShelf(
                          query: shelf,
                          onOpen: _open,
                          onViewAll: widget.onSectionSelected,
                        ),
                      ),
                    if (pgcIndex)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PgcHomeFilters(
                            query: query,
                            selection: controller.pgcFilters,
                            onChanged: (filters) {
                              _pgcFilterOffset = scrollController.offset;
                              controller.filterPgc(filters);
                            },
                          ),
                        ),
                      ),
                    if (feed.timelineDays.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PgcDayTabs(
                            days: feed.timelineDays,
                            selected: feed.timelineDay,
                            onSelected: controller.selectTimelineDay,
                          ),
                        ),
                      ),
                    if (canFilterFollows)
                      SliverToBoxAdapter(
                        child: ContentSectionTabs<PgcFollowStatus>(
                          entries: [
                            for (final status in PgcFollowStatus.values)
                              (status, status.label),
                          ],
                          value: followStatus,
                          onSelected: ref
                              .read(pgcFollowStatusProvider(query).notifier)
                              .select,
                        ),
                      ),
                    if ((_folder != null || favoriteRequest != null) &&
                        !liveBrowse)
                      SliverToBoxAdapter(
                        child: FavoriteContentToolbar(
                          title: folderTitle,
                          onBack: _folder == null
                              ? null
                              : () => setState(() => _folder = null),
                          playAll: favoriteRequest == null
                              ? null
                              : TextButton.icon(
                                  key: const ValueKey('favorite-play-all'),
                                  onPressed:
                                      favoriteQueue!.isLoading ||
                                          feed.items.asData?.value.isNotEmpty !=
                                              true
                                      ? null
                                      : () => _playFavorites(favoriteRequest),
                                  icon: favoriteQueue.isLoading
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.playlist_play),
                                  label: Text(
                                    favoriteQueue.isLoading ? '加载中' : '播放全部',
                                  ),
                                ),
                          filter: favoriteFilter,
                          allowAllFolders: query.section == '默认收藏夹',
                          onChanged: !supportsFavoriteFilters
                              ? null
                              : (filter) {
                                  if (filter == favoriteFilter) return;
                                  if (scrollController.hasClients) {
                                    scrollController.jumpTo(
                                      scrollController.position.minScrollExtent,
                                    );
                                  }
                                  ref.invalidate(
                                    favoritePlaybackQueueProvider(
                                      favoriteRequest,
                                    ),
                                  );
                                  controller.filterFavorites(filter);
                                },
                        ),
                      ),
                    feed.items.when(
                      loading: () => const SliverToBoxAdapter(
                        child: SizedBox(
                          height: 300,
                          child: StateView.loading(),
                        ),
                      ),
                      error: (error, _) => SliverToBoxAdapter(
                        child: StateView.error(
                          message: _message(error),
                          onAction: controller.refresh,
                        ),
                      ),
                      data: (items) =>
                          items.isEmpty &&
                              feed.timelineDays.isEmpty &&
                              !canCreateFolder
                          ? SliverToBoxAdapter(
                              child: StateView.empty(
                                message: controller.pgcFilters.isNotEmpty
                                    ? '没有符合筛选条件的内容'
                                    : favoriteFilter.keyword.isEmpty
                                    ? '这里暂时没有内容'
                                    : '没有找到匹配的收藏视频',
                              ),
                            )
                          : _itemsSliver(
                              items,
                              query: query,
                              controller: controller,
                              feed: feed,
                              canCreateFolder: canCreateFolder,
                              watchLaterActions: watchLaterActions,
                              gridFilter:
                                  widget.channel == HomeChannel.videoDynamic
                                  ? dynamicFilter
                                  : null,
                            ),
                    ),
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          const SizedBox(height: 16),
                          if (feed.limitReached)
                            const Center(
                              child: Text(
                                '已显示 ${HomeController.maxFavoriteEntries} 条内容，可刷新重新加载',
                              ),
                            ),
                          if (feed.loadingMore)
                            const Center(child: CircularProgressIndicator())
                          else if (feed.pageError != null)
                            StateView.error(
                              message: _message(feed.pageError),
                              onAction: controller.loadMore,
                            )
                          else if (feed.hasMore)
                            Center(
                              child: OutlinedButton(
                                onPressed: controller.loadMore,
                                child: const Text('加载更多'),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Replacing the grid with a loader or a short result can clamp
              // the scroll position before the next page arrives. Reserve
              // only the missing space below the filters, without jumping.
              if (pgcIndex && _pgcFilterOffset > 0)
                SliverLayoutBuilder(
                  builder: (context, constraints) {
                    final gap =
                        _pgcFilterOffset +
                        constraints.viewportMainAxisExtent -
                        constraints.precedingScrollExtent;
                    if (gap <= 0) return const SliverToBoxAdapter();
                    return SliverToBoxAdapter(child: SizedBox(height: gap));
                  },
                ),
              const SliverBottomInset(),
            ],
          ),
        ),
      ),
    );
  }

  void _login() => widget.onLogin?.call();

  Widget _itemsSliver(
    List<HomeEntry> items, {
    required HomeQuery query,
    required HomeController controller,
    required HomeState feed,
    required bool canCreateFolder,
    required WatchLaterRemovalState? watchLaterActions,
    required ContentFilter? gridFilter,
  }) {
    final canUnsubscribe =
        ref.read(homeRepositoryProvider) is HomeSubscriptionRepository;
    final canFavorite =
        ref.read(homeRepositoryProvider) is HomeFavoriteRepository;
    final cached = _bodySliver;
    if (cached != null &&
        gridFilter == _videoDynamicFilter &&
        _bodyDay == feed.timelineDay &&
        identical(items, _bodyItems) &&
        query == _bodyQuery &&
        setEquals(feed.unsubscribing, _bodyUnsubscribing) &&
        setEquals(watchLaterActions?.pending, _bodyWatchLaterPending) &&
        _bodyClearing == (watchLaterActions?.clearing != null) &&
        (widget.onLogin != null) == _bodyHasLogin &&
        canUnsubscribe == _bodyCanUnsubscribe &&
        canCreateFolder == _bodyCanCreateFolder &&
        canFavorite == _bodyCanFavorite) {
      return cached;
    }
    // Pagination status only changes the footer. Preserve the child delegate
    // until entries or card actions change, so retained rows are not rebuilt.
    _bodyDay = feed.timelineDay;
    _bodyItems = items;
    _videoDynamicFilter = gridFilter;
    if (gridFilter != null && gridFilter.enabled) {
      items = items
          .where((item) => !item.blockedDynamicBy(gridFilter))
          .toList(growable: false);
    }
    if (feed.timelineDay.isNotEmpty) {
      items = items
          .where((item) => item.timelineDay == feed.timelineDay)
          .toList(growable: false);
    }
    _bodyQuery = query;
    _bodyUnsubscribing = feed.unsubscribing;
    _bodyCanFavorite = canFavorite;
    _bodyCanCreateFolder = canCreateFolder;
    _bodyWatchLaterPending = watchLaterActions?.pending;
    _bodyClearing = watchLaterActions?.clearing != null;
    _bodyHasLogin = widget.onLogin != null;
    _bodyCanUnsubscribe = canUnsubscribe;
    if (items.isEmpty && !canCreateFolder) {
      return _bodySliver = SliverToBoxAdapter(
        child: StateView.empty(
          message: gridFilter != null
              ? '已过滤当前列表中的全部动态'
              : feed.timelineDay.isEmpty
              ? '暂无排期'
              : '当天暂无更新',
        ),
      );
    }
    if (widget.channel == HomeChannel.dynamic) {
      return _bodySliver = SliverDynamicPostList(
        posts: [
          for (final item in items)
            item.dynamicPost ??
                DynamicPost(
                  id: item.id,
                  authorName: item.authorName,
                  authorId: UserId.tryParse(item.authorMid),
                  authorAvatarUrl: item.authorAvatarUrl,
                  publishText: item.publishText,
                  publishedAt: item.publishedAt,
                  text: item.description.isEmpty
                      ? item.title
                      : item.description,
                ),
        ],
        onOpenUser: (id) => context.openWorkspaceLink('/user/${id.value}'),
        onOpenVideo: (video) =>
            context.openWorkspaceLink('/video/${video.id.value}'),
        onOpenLink: _openDynamicLink,
        // Routes recreate callbacks on each navigation. Forward through this
        // State so cached cards use the latest action without a new delegate.
        onLogin: widget.onLogin == null ? null : _login,
      );
    }
    final grid = SliverResponsiveCardGrid(
      itemCount: items.length + (canCreateFolder ? 1 : 0),
      identityAt: (i) => i == items.length
          ? CreateFavoriteFolderCard.identity
          : items[i].timelineDay == null
          ? (items[i].kind, items[i].id, items[i].previewCid)
          : (items[i].id, items[i].timelineDay, items[i].subtitle),
      itemBuilder: (context, index) {
        if (index == items.length) {
          return CreateFavoriteFolderCard(
            key: const ValueKey(CreateFavoriteFolderCard.identity),
            onTap: () => _editFolder(query.scope),
          );
        }
        final item = items[index];
        final key = item.timelineDay == null
            ? ValueKey((item.kind, item.id))
            : ValueKey((item.id, item.timelineDay, item.subtitle));
        if (widget.channel == HomeChannel.favorites ||
            widget.channel == HomeChannel.watchLater) {
          if (item.kind == HomeEntryKind.video &&
              (item.bvid != null ||
                  item.aid != null ||
                  widget.channel == HomeChannel.watchLater)) {
            return HomeVideoCard(
              key: key,
              entry: item,
              showWatchLaterButton: widget.channel != HomeChannel.watchLater,
              menu: widget.channel == HomeChannel.watchLater
                  ? VideoCardMenu(
                      actions: const [VideoCardMenuAction.removeWatchLater],
                      busy:
                          watchLaterActions?.clearing != null ||
                          watchLaterActions?.pending.contains(item.id) == true,
                      onSelected: (_) => _removeWatchLater(item, query.scope),
                    )
                  : canFavorite && controller.canRemoveFavorite(item)
                  ? VideoCardMenu(
                      actions: const [VideoCardMenuAction.removeFavorite],
                      busy: feed.unsubscribing.contains((item.kind, item.id)),
                      onSelected: (_) => _removeFavoriteEntry(
                        controller,
                        item,
                        query,
                        deleteFolder: false,
                      ),
                    )
                  : null,
              onOpenUser: (id) =>
                  context.openWorkspaceLink('/user/${id.value}'),
              onTap: () => _open(item, visibleItems: items),
            );
          }
          if (item.kind == HomeEntryKind.folder ||
              item.kind == HomeEntryKind.collection) {
            return FavoriteFolderCard(
              key: key,
              entry: item,
              onTap: () => _open(item),
              showCreatedMetadata:
                  widget.section == '我创建的收藏夹' &&
                  item.kind == HomeEntryKind.folder,
              onEdit:
                  widget.section == '我创建的收藏夹' &&
                      item.kind == HomeEntryKind.folder
                  ? () => _editFolder(query.scope, folderId: item.id)
                  : null,
              onDelete:
                  widget.section == '我创建的收藏夹' &&
                      query.folderId == null &&
                      item.kind == HomeEntryKind.folder &&
                      canFavorite
                  ? () => _removeFavoriteEntry(
                      controller,
                      item,
                      query,
                      deleteFolder: true,
                    )
                  : null,
              unsubscribing: feed.unsubscribing.contains((item.kind, item.id)),
              onUnsubscribe:
                  widget.section == '我的收藏与订阅' &&
                      query.folderId == null &&
                      canUnsubscribe
                  ? () => _unsubscribe(controller, item)
                  : null,
            );
          }
        }
        if (widget.channel == HomeChannel.videoDynamic &&
            item.kind == HomeEntryKind.video) {
          return VideoDynamicCard(
            key: key,
            entry: item,
            onOpenUser: (id) => context.openWorkspaceLink('/user/${id.value}'),
            onTap: () => _open(item),
          );
        }
        if (widget.channel == HomeChannel.live &&
            item.kind == HomeEntryKind.live) {
          return LiveRoomCard(key: key, entry: item, onTap: () => _open(item));
        }
        if (item.kind == HomeEntryKind.season) {
          return SeasonCard(
            key: key,
            title: item.title,
            subtitle: item.progress.isEmpty ? item.subtitle : item.progress,
            badges: item.badges,
            coverUrl: item.coverUrl,
            label: widget.channel == HomeChannel.favorites
                ? widget.section == '我的追剧'
                      ? '追剧'
                      : '追番'
                : widget.channel.label,
            onTap: () => _open(item),
          );
        }
        return _EntryCard(key: key, entry: item, onTap: () => _open(item));
      },
    );
    return _bodySliver = switch (widget.channel) {
      HomeChannel.videoDynamic => CardCoverScope(
        group: CardCoverGroup.videoDynamic,
        child: grid,
      ),
      HomeChannel.watchLater || HomeChannel.favorites => CardCoverScope(
        group: CardCoverGroup.mine,
        child: grid,
      ),
      _ => grid,
    };
  }

  Widget _liveAreaFilters(List<HomeEntry> areas) {
    final selected = _liveParent;
    return SliverList.list(
      children: [
        _areaRow(areas),
        if (selected != null)
          _areaRow(selected.children, parent: selected)
        else if (_expandedAreas &&
            MediaQuery.sizeOf(context).width >= WindowSizePolicy.expandedWidth)
          for (final area in areas)
            if (area.children.isNotEmpty) _areaRow(area.children, parent: area),
      ],
    );
  }

  Widget _areaRow(List<HomeEntry> items, {HomeEntry? parent}) {
    return Row(
      key: ValueKey(parent?.id),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ContentSectionTabs<String>(
            entries: [
              (
                '',
                parent != null && _liveParent == null
                    ? '全部${parent.title}'
                    : '全部',
              ),
              for (final item in items) (item.id, item.title),
            ],
            value: parent == null
                ? _liveParent?.id ?? ''
                : _folder?.id == parent.id
                ? ''
                : _folder?.id,
            wrap: _expandedAreas,
            onSelected: (id) {
              final item = id.isEmpty
                  ? null
                  : items.firstWhere((item) => item.id == id);
              setState(() {
                _liveParent = parent ?? item;
                _folder = item ?? parent;
              });
            },
          ),
        ),
        if (parent == null)
          SizedBox.square(
            dimension: 44,
            child: IconButton(
              tooltip: _expandedAreas ? '收起分区' : '展开分区',
              onPressed: () => setState(() => _expandedAreas = !_expandedAreas),
              icon: Icon(
                _expandedAreas ? Icons.expand_less : Icons.expand_more,
              ),
            ),
          ),
      ],
    );
  }

  String _message(Object? error) =>
      error is AppFailure ? error.message : '内容加载失败，请重试';

  Future<void> _removeWatchLater(HomeEntry entry, String scope) async {
    if (!mounted ||
        !widget.active ||
        !WorkspaceActivity.isActive(context) ||
        ref.read(homeRepositoryProvider).accountScope != scope) {
      return;
    }
    final operations = VideoCardInteractionScope.maybeOf(context)?.interactions;
    final synchronization =
        operations is VideoCardWatchLaterRemovalSync &&
            VideoId(entry.bvid ?? '').isValid
        ? operations as VideoCardWatchLaterRemovalSync
        : null;
    final id = VideoId(entry.bvid ?? entry.id);
    if (synchronization?.beginWatchLaterRemoval(id) == false) return;
    var removed = false, uncertain = false;
    try {
      removed = await ref
          .read(watchLaterRemovalProvider(scope).notifier)
          .remove(entry);
      if (removed &&
          mounted &&
          widget.active &&
          WorkspaceActivity.isActive(context) &&
          ref.read(homeRepositoryProvider).accountScope == scope) {
        showAppNotice(context, '已从稍后再看删除');
      }
    } on UnknownWriteOutcome {
      uncertain = true;
      if (mounted &&
          widget.active &&
          WorkspaceActivity.isActive(context) &&
          ref.read(homeRepositoryProvider).accountScope == scope) {
        showAppNotice(context, '删除结果暂时无法确认，请刷新稍后再看列表核对');
      }
    } on AppFailure catch (failure) {
      if (mounted &&
          widget.active &&
          WorkspaceActivity.isActive(context) &&
          failure.kind != AppFailureKind.cancelled &&
          ref.read(homeRepositoryProvider).accountScope == scope) {
        showAppNotice(context, failure.message);
      }
    } finally {
      synchronization?.finishWatchLaterRemoval(
        id,
        removed: removed,
        uncertain: uncertain,
      );
    }
  }

  Future<void> _unsubscribe(HomeController controller, HomeEntry entry) async {
    final scope = ref.read(homeRepositoryProvider).accountScope;
    bool current() =>
        mounted &&
        widget.active &&
        widget.isSignedIn &&
        ref.read(homeRepositoryProvider).accountScope == scope;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('取消订阅'),
        content: Text('确定取消订阅“${entry.title}”吗？'),
        actions: [
          TextButton(
            autofocus: TelevisionScope.active(context),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认取消'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !current()) return;
    try {
      final removed = await controller.unsubscribeFavorite(entry);
      if (removed && mounted && current()) showAppNotice(context, '已取消订阅');
    } catch (error) {
      if (!mounted ||
          !current() ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return;
      }
      showAppNotice(
        context,
        error is AppFailure &&
                error.kind != AppFailureKind.network &&
                error.kind != AppFailureKind.timeout
            ? error.message
            : '取消订阅结果未确认，请刷新列表查看',
      );
    }
  }

  Future<void> _removeFavoriteEntry(
    HomeController controller,
    HomeEntry entry,
    HomeQuery query, {
    required bool deleteFolder,
  }) async {
    final epoch = ref.read(sessionEpochProvider)();
    final filter = controller.favoriteFilter;
    bool current() =>
        mounted &&
        widget.active &&
        widget.isSignedIn &&
        WorkspaceActivity.isActive(context) &&
        _bodyQuery == query &&
        controller.favoriteFilter == filter &&
        ref.read(homeRepositoryProvider).accountScope == query.scope &&
        ref.read(sessionEpochProvider)() == epoch;
    if (!current()) return;
    final label = deleteFolder ? '删除收藏夹' : '取消收藏';
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(label),
        content: Text(
          deleteFolder
              ? '确定删除收藏夹“${entry.title}”吗？夹内的收藏记录也会一并删除，此操作不可恢复。'
              : '确定将“${entry.title}”从当前收藏夹中移除吗？',
        ),
        actions: [
          TextButton(
            autofocus: TelevisionScope.active(context),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(deleteFolder ? '确认删除' : '确认取消'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !current()) return;
    try {
      final removed = deleteFolder
          ? await controller.deleteFavoriteFolder(entry)
          : await controller.removeFavorite(entry);
      if (!mounted || !current() || !removed) return;
      showAppNotice(context, deleteFolder ? '收藏夹已删除' : '已取消收藏');
      if (deleteFolder) {
        final children = _visitedQueries
            .where((q) => q.scope == query.scope && q.folderId == entry.id)
            .toList();
        for (final child in children) {
          _visitedQueries.remove(child);
          ref.invalidate(homeControllerProvider(child));
        }
      } else {
        if (_favoriteRequest case final request?) {
          ref.invalidate(favoritePlaybackQueueProvider(request));
        }
        if (query.folderId != null) {
          await ref
              .read(
                homeControllerProvider((
                  channel: HomeChannel.favorites,
                  section: '我创建的收藏夹',
                  scope: query.scope,
                  folderId: null,
                )).notifier,
              )
              .refresh();
        }
      }
    } catch (error) {
      if (!mounted ||
          !current() ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return;
      }
      showAppNotice(
        context,
        error is UnknownWriteOutcome
            ? '$label结果未确认，请刷新列表查看'
            : error is AppFailure
            ? error.message
            : '$label失败，请重试',
      );
    }
  }

  Future<void> _editFolder(String scope, {String? folderId}) async {
    final epoch = ref.read(sessionEpochProvider);
    final startedAt = epoch();
    final saved = await showFavoriteFolderEditor(
      context,
      scope: scope,
      folderId: folderId,
    );
    if (!mounted ||
        saved == null ||
        startedAt != epoch() ||
        ref.read(homeRepositoryProvider).accountScope != scope) {
      return;
    }
    showAppNotice(context, folderId == null ? '收藏夹已创建' : '收藏夹已修改');
    await ref
        .read(
          homeControllerProvider((
            channel: HomeChannel.favorites,
            section: '我创建的收藏夹',
            scope: scope,
            folderId: null,
          )).notifier,
        )
        .refresh();
  }

  Future<void> _open(HomeEntry entry, {List<HomeEntry>? visibleItems}) async {
    if (entry.kind == HomeEntryKind.folder ||
        entry.kind == HomeEntryKind.collection) {
      setState(() => _folder = entry);
      return;
    }
    if (entry.kind == HomeEntryKind.season) {
      final ids = entry.id.split(':');
      final seasonId = ids.first;
      final episodeId = ids.length == 2 ? ids.last : null;
      if (RegExp(r'^[1-9][0-9]*$').hasMatch(seasonId)) {
        context.openWorkspaceLink(
          Uri(
            path: '/pgc/season/$seasonId',
            queryParameters:
                episodeId != null &&
                    RegExp(r'^[1-9][0-9]*$').hasMatch(episodeId)
                ? {'ep': episodeId}
                : null,
          ).toString(),
        );
      } else {
        showAppNotice(context, '影视地址无效');
      }
      return;
    }
    if (entry.kind == HomeEntryKind.live) {
      if (RegExp(r'^[1-9][0-9]*$').hasMatch(entry.id)) {
        context.openWorkspaceLink('/live/${entry.id}');
      } else {
        showAppNotice(context, '直播房间地址无效');
      }
      return;
    }
    if (entry.bvid != null) {
      final request = _favoriteRequest;
      if (request != null) {
        await _playFavorites(request, initial: VideoId(entry.bvid!));
        return;
      }
      if (widget.channel == HomeChannel.watchLater &&
          visibleItems != null &&
          openWatchLaterQueue(
            context,
            ref,
            visibleItems,
            initial: VideoId(entry.bvid!),
          )) {
        return;
      }
      context.openWorkspaceLink('/video/${entry.bvid}');
      return;
    }
    final uri = entry.url;
    if (uri == null) return;
    if (!WorkspaceLinkScope.openingInBackground) await _openLink(uri);
  }

  Future<void> _openDynamicLink(Uri uri) => context.openBilibiliLink(uri);

  Future<void> _openLink(Uri uri) async {
    var opened = false;
    try {
      opened = await ref.read(externalLinkOpenerProvider)(uri);
    } on PlatformException {
      opened = false;
    }
    if (mounted && !opened) {
      showAppNotice(context, '无法打开浏览器，请稍后重试');
    }
  }

  Future<void> _playFavorites(
    FavoriteQueueRequest request, {
    VideoId? initial,
  }) async {
    final provider = favoritePlaybackQueueProvider(request);
    if (ref.read(provider).isLoading) return;
    final controller = ref.read(homeControllerProvider(request.query).notifier);
    final filter = controller.favoriteFilter;
    final origin = initial == null
        ? (page: 1, cursor: null, reconcile: false)
        : controller.queuePageFor(initial);
    if (origin == null) {
      showAppNotice(context, '该视频已不在当前列表，请刷新后重试');
      return;
    }
    final queue = await ref
        .read(provider.notifier)
        .capture(
          page: origin.page,
          cursor: origin.cursor,
          initial: initial,
          reconcile: origin.reconcile,
          filter: filter,
        );
    if (!mounted ||
        !widget.active ||
        !WorkspaceActivity.isActive(context) ||
        _favoriteRequest != request ||
        controller.favoriteFilter != filter) {
      return;
    }
    if (queue == null) {
      final error = ref.read(provider).error;
      if (error != null) showAppNotice(context, _message(error));
      return;
    }
    if (ref.read(homeRepositoryProvider).accountScope != queue.scope ||
        ref.read(sessionEpochProvider)() != queue.sessionEpoch) {
      return;
    }
    final id = initial ?? queue.items.first.video.id;
    if (queue.indexOf(id) < 0) {
      showAppNotice(context, '该视频不在当前收藏夹播放列表内，请刷新后重试');
      return;
    }
    context.openWorkspaceLink(
      Uri(
        path: '/video/${id.value}',
        queryParameters: {'queue': queue.id},
      ).toString(),
    );
  }
}

final class _EntryCard extends StatelessWidget {
  const _EntryCard({super.key, required this.entry, required this.onTap});
  final HomeEntry entry;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: entry.kind == HomeEntryKind.video && entry.bvid == null
          ? null
          : onTap,
      onTertiaryTapUp: WorkspaceLinkScope.middleClick(
        context,
        entry.bvid != null ? onTap : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.coverUrl != null)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: AppCoverImage(
                url: entry.coverUrl.toString(),
                fit: BoxFit.cover,
                frameBuilder: (_, child, frame, _) => frame != null
                    ? child
                    : const Center(child: Icon(Icons.image_outlined)),
                errorBuilder: (_, _, _) => const Center(
                  child: Icon(Icons.image_not_supported_outlined),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (entry.authorName.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: InkWell(
                      onTap: UserId.tryParse(entry.authorMid) == null
                          ? null
                          : () => context.openWorkspaceLink(
                              '/user/${entry.authorMid}',
                            ),
                      child: Row(
                        children: [
                          NetworkAvatar(
                            url: entry.authorAvatarUrl,
                            name: entry.authorName,
                            radius: 15,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              entry.authorName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (entry.subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      entry.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (entry.description.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      entry.description,
                      maxLines: 8,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (entry.kind == HomeEntryKind.dynamic)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('外部打开 ↗', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
