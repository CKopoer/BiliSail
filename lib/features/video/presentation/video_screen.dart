import '../../../core/presentation/motion_preferences.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:bili_player/bili_player.dart';

import '../../../domain/user.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../core/network/api_requests.dart';

import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/playback_layout_builder.dart';
import '../../../shared/ui/playback_split_layout.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../../../shared/ui/width_layout_builder.dart';
import '../../../domain/video.dart';
import '../../../domain/playback_mode.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/playback_page_layout.dart';
import '../../../shared/ui/scroll_collapsing_header.dart';
import '../../../shared/ui/playback_info_tabs.dart';
import '../../../shared/ui/comment_detail_builder.dart';
import '../../../domain/comment_target.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/video_card.dart';
import '../../../shared/ui/horizontal_video_card.dart';
import '../../../shared/ui/video_card_interaction_scope.dart';
import '../../feed/application/home_repository_provider.dart';
import '../../feed/application/watch_later_removal_controller.dart';
import '../../feed/domain/home_repository.dart';
import '../application/playback_queue_controller.dart';
import '../domain/video_actions_repository.dart';
import '../domain/video_card_interactions.dart';
import 'video_author_header.dart';
import 'video_collection_panel.dart';
import '../application/video_controller.dart';
import '../application/interactive_video_controller.dart';
import '../domain/interactive_video_repository.dart';
import 'video_branch_choices.dart';
import '../application/video_extras_controller.dart';
import 'video_comments_panel.dart';
import 'video_actions_bar.dart';
import '../../../domain/content_link.dart';
import '../../../shared/ui/content_link_scope.dart';
import 'video_tags_panel.dart';
import 'video_access_notice.dart';
import 'watch_later_queue_panel.dart';
import '../domain/watch_later_queue.dart';
import '../domain/video_playback_sequence.dart';
import '../application/watch_later_queue_registry.dart';
import '../application/watch_later_queue_playback.dart';
import '../../playback/application/playback_session.dart';
import '../../../shared/ui/bili_icons.dart';

typedef VideoPlayerBuilder = Widget Function(
  BuildContext context,
  VideoDetail detail,
  VideoPart part,
);

const _descriptionTransitionDuration = Duration(milliseconds: 220);
const _descriptionLineHeight = 1.6;
const _descriptionTopGap = 4.0;

double _minimumDescriptionSpace(BuildContext context) {
  final fontSize = Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14;
  final lineHeight =
      MediaQuery.textScalerOf(context).scale(fontSize) * _descriptionLineHeight;
  return _descriptionTopGap + 2 * lineHeight;
}

final class VideoScreen extends ConsumerStatefulWidget {
  const VideoScreen({
    super.key,
    required this.id,
    this.initialCid,
    this.defaultShowComments = false,
    this.autoCollapseSidebar = false,
    this.onPartChanged,
    this.onOpenVideo,
    required this.playerBuilder,
    this.actionsBuilder,
    this.menuBuilder,
    this.onLogin,
    this.onOpenUser,
    this.onOpenVideoPart,
    this.onSearchTag,
    this.queue,
    this.onOpenQueueVideo,
    this.onCloseQueue,
    this.onAdvanceVideo,
  });
  final VideoId id;
  final String? initialCid;
  final bool? defaultShowComments;
  final bool autoCollapseSidebar;
  final ValueChanged<VideoPart>? onPartChanged;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final VideoPlayerBuilder playerBuilder;
  final VideoPlayerBuilder? actionsBuilder;
  final VideoPlayerBuilder? menuBuilder;
  final VoidCallback? onLogin;
  final ValueChanged<UserId>? onOpenUser;
  final void Function(VideoId, String?)? onOpenVideoPart;
  final ValueChanged<String>? onSearchTag;
  final WatchLaterQueue? queue;
  final ValueChanged<VideoId>? onOpenQueueVideo;
  final ValueChanged<VideoPart>? onCloseQueue;
  final void Function(VideoId, String?)? onAdvanceVideo;
  @override
  ConsumerState<VideoScreen> createState() => _VideoScreenState();
}

final class _VideoScreenState extends ConsumerState<VideoScreen> {
  String? _selectedCid;
  ({int epoch, VideoPart part})? _interactivePart;
  int? _tab;
  final _infoVisibilityOverride = ValueNotifier<bool?>(null);
  bool? _descriptionExpandedOverride;
  ProviderSubscription<AsyncValue<List<String>>>? _tagSubscription;
  bool _queueExpanded = true;
  String? _reversedCollectionId;
  String? _reversedDisplayCollectionId;
  VideoDetail? _lastVideo;
  String? _lastCid;
  ({VideoId id, String scope, int epoch})? _pendingAdvance;
  String? _retainedQueueId;
  WatchLaterQueueRegistry? _retainedRegistry;
  PlaybackSession? _queueSession;
  final WatchLaterQueuePlayback _queuePlayback = WatchLaterQueuePlayback();
  ({
    VideoId id,
    int generation,
    PlaybackMode mode,
    int modeRevision,
    bool loop,
  })?
  _completionWaiting;
  bool _loadingNextQueue = false;
  final _introScroll = HeaderScrollController();
  final GlobalKey _infoKey = GlobalKey();
  final GlobalKey _playerKey = GlobalKey();
  (VideoDetail, VideoPart, VideoPlayerBuilder)? _playerConfiguration;
  Widget? _playerContent;
  ContentLink? _contentLink;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final link = ContentLinkScope.of(context);
    if (link != _contentLink) {
      if (link.page != _contentLink?.page && link.page != null) {
        _selectedCid = null;
        _interactivePart = null;
      }
      _contentLink = link;
      if (link.comment != null) {
        _tab = 1;
        _queueExpanded = false;
        _infoVisibilityOverride.value = true;
      }
    }
    _syncQueue();
  }

  void _syncQueue() {
    final queue = widget.queue;
    final registry = queue == null
        ? null
        : ref.read(watchLaterQueueRegistryProvider);
    if (_retainedQueueId != queue?.id ||
        !identical(_retainedRegistry, registry)) {
      if (_retainedQueueId case final String id) {
        _retainedRegistry?.release(id);
      }
      _retainedQueueId = queue?.id;
      _retainedRegistry = registry;
      if (queue != null) {
        registry?.retain(queue.id);
      }
    }
    if (queue == null && _queueSession != null) {
      _queueSession = null;
    } else if (queue != null && _queueSession == null) {
      _queueSession = ref.read(playbackSessionProvider);
    }
  }

  @override
  void dispose() {
    if (_retainedQueueId case final String id) {
      _retainedRegistry?.release(id);
    }
    _introScroll.dispose();
    _infoVisibilityOverride.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant VideoScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queue?.id != widget.queue?.id) {
      _completionWaiting = null;
      _queueExpanded = true;
      _queuePlayback.reset();
      _lastVideo = null;
      _lastCid = null;
      _pendingAdvance = null;
      if (widget.queue == null) _queueSession?.discardNextVideo();
    }
    _syncQueue();
    if (oldWidget.id != widget.id) {
      _completionWaiting = null;
      _selectedCid = widget.initialCid;
      _interactivePart = null;
      _tab = null;
      _descriptionExpandedOverride = null;
      _tagSubscription?.close();
      _tagSubscription = null;
    }
    if (oldWidget.initialCid != widget.initialCid) {
      _selectedCid = widget.initialCid;
      _interactivePart = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Null waits for async settings; an explicit selection always takes priority.
    final defaultShowComments = widget.defaultShowComments;
    if (_tab == null && defaultShowComments != null) {
      _tab = defaultShowComments ? 1 : 0;
    }
    final tab = _tab ?? 0;
    final profileQueue = switch (widget.queue) {
      final original? when original.isPaged => ref.watch(
        playbackQueueProvider(original.id),
      ),
      _ => null,
    };
    final originalQueue = _validQueue;
    final removals = originalQueue == null || !originalQueue.isWatchLater
        ? null
        : ref.watch(watchLaterRemovalProvider(originalQueue.scope));
    final queue = originalQueue?.withoutRemoved(
      removals?.removed ?? const {},
      current: widget.id,
    );
    // Start the related read alongside detail without rebuilding the player
    // and intro header when only that read changes.
    ref.listen(relatedVideosProvider(widget.id), (_, _) {});
    final detail = ref.watch(videoDetailProvider(widget.id));
    final loaded = detail.asData?.value;
    final pending = _pendingAdvance;
    final session = ref.exists(playbackSessionProvider)
        ? ref.read(playbackSessionProvider)
        : null;
    final transitioning =
        loaded == null &&
        detail.isLoading &&
        _lastVideo != null &&
        pending?.id == widget.id &&
        pending?.scope == session?.accountScope() &&
        pending?.epoch == session?.sessionEpoch();
    if (transitioning) {
      // The route can reach this page before the next video's details arrive.
      // Let their result reach the retained player even while vsync is paused.
      ref.listen(videoDetailProvider(widget.id), (_, next) {
        if (!next.isLoading) requestBackgroundPlaybackFrame();
      });
    }
    final video = loaded ?? (transitioning ? _lastVideo : null);
    if (video == null) {
      return detail.when(
        loading: () => const StateView.loading(message: '正在加载视频详情…'),
        error: (error, _) => StateView.error(
          message: _failure(error, '视频详情加载失败'),
          onAction: () => ref.invalidate(videoDetailProvider(widget.id)),
        ),
        data: (_) => const StateView.empty(message: '视频详情不可用'),
      );
    }
    if (video.parts.isEmpty) {
      return const StateView.empty(
        message: '这个视频没有可播放的分 P',
        icon: Icons.videocam_off_outlined,
      );
    }
    final selected =
        video.parts
            .where(
              (part) =>
                  part.cid ==
                  (transitioning
                      ? _lastCid
                      : _selectedCid ?? widget.initialCid),
            )
            .firstOrNull ??
        video.parts
            .where((part) => part.page == _contentLink?.page)
            .firstOrNull ??
        video.parts.first;
    final epoch = ref.read(sessionEpochProvider)();
    final branch = _interactivePart;
    final activePart = video.isInteractive && branch?.epoch == epoch
        ? branch?.part ?? selected
        : selected;
    final interactiveNode =
        video.isInteractive &&
            !transitioning &&
            WorkspaceMediaPermission.isAllowed(context)
        ? (
            graph: (id: video.summary.id, cid: selected.cid, epoch: epoch),
            edgeId: activePart.interactiveEdgeId,
          )
        : null;
    final choices = interactiveNode == null
        ? null
        : ref.watch(interactiveVideoChoicesProvider(interactiveNode));
    if (!transitioning) {
      _lastVideo = video;
      _lastCid = selected.cid;
      _pendingAdvance = null;
    }
    final page = Stack(
      children: [
        WidthLayoutBuilder(
          builder: (context, width) {
            final layout = ResponsiveLayoutScope.of(context);
            final wide = width >= layout.playbackSideBySideWidth;
            final defaultShowInfo = !widget.autoCollapseSidebar;
            bool showInfo() => _infoVisibilityOverride.value ?? defaultShowInfo;
            void toggleInfo() => _infoVisibilityOverride.value = !showInfo();
            return PlaybackPageCommands(
              previousPart: () => _changePart(video, selected, -1),
              nextPart: () => _changePart(video, selected, 1),
              hasNext:
                  !transitioning &&
                  (_adjacentSource(video, selected, 1) != null ||
                      _canPageQueue(1)),
              onCompleted: () =>
                  _changePart(video, selected, 1, completed: true),
              onLoopCompleted: () =>
                  _changePart(video, selected, 1, completed: true, loop: true),
              onRelatedCompleted: widget.queue == null
                  ? () => _playRelated(video, selected)
                  : null,
              completedOverlay: interactiveNode == null || choices == null
                  ? null
                  : Builder(
                      builder: (_) {
                        if (_interactiveSession(interactiveNode, activePart) ==
                            null) {
                          return const SizedBox.shrink();
                        }
                        return VideoBranchChoices(
                          key: ValueKey(interactiveNode),
                          choices: choices,
                          onChoose: (choice) => _chooseBranch(
                            interactiveNode,
                            activePart,
                            choice,
                          ),
                          onRetry: () =>
                              _retryChoices(interactiveNode, activePart),
                          onRestart: interactiveNode.edgeId == null
                              ? null
                              : () => _chooseBranch(
                                  interactiveNode,
                                  activePart,
                                  null,
                                ),
                        );
                      },
                    ),
              toggleInfo: toggleInfo,
              toggleDescription: transitioning
                  ? null
                  : () => _toggleVideoDetails(0, showInfo()),
              toggleComments: transitioning
                  ? null
                  : () => _toggleVideoDetails(1, showInfo()),
              child: Focus(
                child: Builder(
                  builder: (context) {
                    final playerContent = _player(video, activePart);
                    final actions = widget.actionsBuilder?.call(
                      context,
                      video,
                      selected,
                    );
                    final classicSummary = _summary(
                      context,
                      video,
                      actions,
                      below: false,
                      sidebar: wide,
                    );
                    final hasCollection =
                        video.parts.length > 1 || video.collection != null;
                    final collection = hasCollection
                        ? Column(
                            children: [
                              VideoCollectionPanel(
                                key: ValueKey(video.summary.id),
                                video: video,
                                selected: selected,
                                playbackReversed: _collectionReversed(video),
                                displayReversed:
                                    _reversedDisplayCollectionId != null &&
                                    _reversedDisplayCollectionId ==
                                        video.collection?.id,
                                onToggleDisplayOrder: () => setState(() {
                                  _reversedDisplayCollectionId =
                                      _reversedDisplayCollectionId ==
                                          video.collection?.id
                                      ? null
                                      : video.collection?.id;
                                  if (_canReverseCollection(video)) {
                                    _reversedCollectionId =
                                        _reversedDisplayCollectionId;
                                  }
                                }),
                                onTogglePlaybackOrder:
                                    _canReverseCollection(video)
                                    ? () => setState(() {
                                        _reversedCollectionId =
                                            _collectionReversed(video)
                                            ? null
                                            : video.collection?.id;
                                      })
                                    : null,
                                onLogin: widget.onLogin,
                                onSelectPart: (part) {
                                  _selectPart(part);
                                },
                                onOpenVideoPart: widget.onOpenVideoPart,
                              ),
                              _separator('collection'),
                            ],
                          )
                        : null;
                    final detailsVisible = queue == null || !_queueExpanded;
                    final tabs = CommentDetailBuilder(
                      target: switch (video.aid) {
                        final String aid => CommentTarget(
                          aid,
                          CommentTargetType.video,
                        ),
                        null => null,
                      },
                      enabled: tab == 1,
                      builder: (context, detailOpen) => PlaybackInfoTabs(
                        key: ValueKey(video.summary.id),
                        showNavigation: !detailOpen,
                        value: tab,
                        onChanged: (tab) => setState(() => _tab = tab),
                        viewKey: const ValueKey('video-info-swipe'),
                        labels: [
                          Text(
                            PlaybackSplitLayout.infoBelowOf(context)
                                ? (hasCollection ? '选集与推荐' : '相关推荐')
                                : '简介',
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('评论'),
                              const SizedBox(width: 4),
                              Text(
                                compactCount(video.replyCount),
                                style: Theme.of(context).textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ],
                        trailing: widget.menuBuilder?.call(
                          context,
                          video,
                          activePart,
                        ),
                        pageBuilder: (context, tab, active) {
                          if (tab == 0) {
                            _introScroll.configure(
                              context,
                              active:
                                  detailsVisible &&
                                  active &&
                                  WorkspaceActivity.isActive(context),
                            );
                          }
                          return TickerMode(
                            enabled: detailsVisible && active,
                            child: tab == 0
                                ? CustomScrollView(
                                    key: const ValueKey('video-intro-scroll'),
                                    controller: _introScroll,
                                    slivers: [
                                      if (!PlaybackSplitLayout.infoBelowOf(
                                        context,
                                      ))
                                        SliverToBoxAdapter(
                                          child: Column(
                                            children: [
                                              classicSummary,
                                              Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                child: _separator(
                                                  'intro',
                                                  height: 16,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      if (collection != null)
                                        SliverPadding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                          ),
                                          sliver: SliverToBoxAdapter(
                                            child: collection,
                                          ),
                                        ),
                                      SliverPadding(
                                        padding: const EdgeInsets.fromLTRB(
                                          12,
                                          0,
                                          12,
                                          12,
                                        ),
                                        sliver: _RelatedVideosSliver(
                                          id: widget.id,
                                          onOpenVideo: widget.onOpenVideo,
                                          onOpenUser: widget.onOpenUser,
                                        ),
                                      ),
                                    ],
                                  )
                                : VideoCommentsPanel(
                                    detail: video,
                                    onLogin: widget.onLogin,
                                    onOpenUser: widget.onOpenUser,
                                  ),
                          );
                        },
                      ),
                    );
                    // Resolve the enclosing layout's visibility here, below
                    // PlaybackPageLayout, while reusing the tab content.
                    final infoTabs = Builder(
                      builder: (context) => WorkspaceActivity(
                        active:
                            detailsVisible &&
                            WorkspaceActivity.isActive(context),
                        previewing:
                            detailsVisible &&
                            WorkspaceActivity.isVisible(context) &&
                            !WorkspaceActivity.isActive(context),
                        child: tabs,
                      ),
                    );
                    final info = Material(
                      key: _infoKey,
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(6),
                      clipBehavior: Clip.antiAlias,
                      child: queue == null
                          ? infoTabs
                          : WatchLaterQueuePanel(
                              queue: queue,
                              current: widget.id,
                              expanded: _queueExpanded,
                              onToggle: () => setState(
                                () => _queueExpanded = !_queueExpanded,
                              ),
                              onSelect: _openQueueVideo,
                              onClose: widget.onCloseQueue == null
                                  ? null
                                  : () => _closeQueue(selected),
                              onOpenUser: widget.onOpenUser,
                              onRemove: queue.isWatchLater
                                  ? _removeQueueItem
                                  : null,
                              pendingRemovals: removals?.pending ?? const {},
                              onLoadMore:
                                  queue.hasMore ||
                                      profileQueue?.restartPending == true
                                  ? _loadMoreQueue
                                  : null,
                              onLoadPrevious: queue.hasPrevious
                                  ? () => _loadMoreQueue(previous: true)
                                  : null,
                              loadingMore:
                                  profileQueue != null &&
                                  profileQueue.loading &&
                                  profileQueue.direction > 0,
                              loadingPrevious:
                                  profileQueue != null &&
                                  profileQueue.loading &&
                                  profileQueue.direction < 0,
                              loadMoreMessage: profileQueue?.nextMessage,
                              loadPreviousMessage:
                                  profileQueue?.previousMessage,
                              collapsedChild: infoTabs,
                            ),
                    );
                    return PlaybackLayoutBuilder(
                      builder: (context, constraints, listening) =>
                          PlaybackLayoutSnapshot(
                            allowCollapse: !wide && !listening,
                            builder: (context, dimensions, collapsedAction) =>
                                ValueListenableBuilder<bool?>(
                                  valueListenable: _infoVisibilityOverride,
                                  builder: (context, override, _) {
                                    final visible = override ?? defaultShowInfo;
                                    return PlaybackPageLayout(
                                      collapsedAction: collapsedAction,
                                      splitPage: PlaybackSplitPage.video,
                                      minimumInfoHeight: 480,
                                      minimumDescriptionSpace:
                                          _minimumDescriptionSpace(context),
                                      summaryIdentity: (
                                        video,
                                        selected,
                                        widget.actionsBuilder != null,
                                      ),
                                      summaryBuilder:
                                          (context, {required measuring}) =>
                                              _summary(
                                                context,
                                                video,
                                                actions,
                                                below: true,
                                                measuring: measuring,
                                              ),
                                      wide: wide,
                                      sidebarWidth: layout.playbackSidebarWidth,
                                      showInfo: visible,
                                      listening: listening,
                                      dimensions: dimensions,
                                      collapsedHeight:
                                          listening &&
                                              constraints.maxHeight.isFinite
                                          ? PlaybackLayoutBuilder.listeningHeight(
                                              constraints.maxHeight,
                                            )
                                          : constraints.maxWidth * 9 / 16,
                                      contentKey: video.summary.id,
                                      player: KeyedSubtree(
                                        key: _playerKey,
                                        child: playerContent,
                                      ),
                                      info: info,
                                      toggleInfo: toggleInfo,
                                      toggleTooltip: visible
                                          ? '收起视频信息'
                                          : '展开视频信息',
                                    );
                                  },
                                ),
                          ),
                    );
                  },
                ),
              ),
            );
          },
        ),
        if (transitioning)
          const Positioned.fill(
            child: ColoredBox(
              color: Color(0xB8000000),
              child: StateView.loading(message: '正在加载下一个视频…'),
            ),
          ),
      ],
    );
    final onLogin = widget.onLogin;
    return onLogin != null && widget.actionsBuilder != null
        ? VideoActionsScope(
            detail: video,
            onLogin: onLogin,
            active: !transitioning,
            child: page,
          )
        : page;
  }

  Widget _summary(
    BuildContext context,
    VideoDetail video,
    Widget? actions, {
    required bool below,
    bool sidebar = false,
    bool measuring = false,
  }) {
    final expanded = !measuring && _descriptionExpanded(context, below: below);
    if (expanded && _tagSubscription == null) {
      // The visible panel starts the read. Retain it across layout changes.
      final id = widget.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.id == id) {
          _tagSubscription ??= ref.listenManual(
            videoTagsProvider(id),
            (_, _) {},
          );
        }
      });
    }
    final compactAuthor = below && video.staff.isEmpty;
    final author = VideoAuthorHeader(
      video: video,
      compact: compactAuthor,
      sidebar: sidebar,
      onLogin: widget.onLogin,
      onOpenUser: widget.onOpenUser,
    );
    final actionBar = below && actions != null
        ? Align(
            alignment: AlignmentDirectional.centerEnd,
            child: measuring
                ? SizedBox(height: VideoActionsBar.heightFor(context))
                : actions,
          )
        : actions;
    return Padding(
      padding: below
          ? const EdgeInsets.fromLTRB(20, 16, 20, 16)
          : const EdgeInsets.fromLTRB(12, 16, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!below) ...[author, const SizedBox(height: 18)],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectionArea(
                  child: Text(
                    video.summary.title,
                    maxLines: below && !expanded ? 2 : null,
                    overflow: below && !expanded ? TextOverflow.ellipsis : null,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(height: 22 / 16),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () =>
                    setState(() => _descriptionExpandedOverride = !expanded),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(expanded ? '收起' : '展开'),
                    AnimatedRotation(
                      turns: expanded ? .5 : 0,
                      duration: shouldReduceMotion(context)
                          ? Duration.zero
                          : _descriptionTransitionDuration,
                      curve: Curves.easeInOutCubic,
                      child: const Icon(Icons.expand_more, size: 16),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              if (video.isInteractive)
                _Meta(
                  icon: Icons.alt_route_rounded,
                  label: '互动视频',
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              _Meta(
                icon: BiliIcons.playCount,
                label: compactCount(video.summary.playCount),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              _Meta(
                icon: BiliIcons.comment,
                label: compactCount(video.summary.danmakuCount),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              if (video.summary.publishedAt case final DateTime date)
                _Meta(
                  icon: Icons.schedule_outlined,
                  label: _publicationTime(date),
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (below) ...[
            const SizedBox(height: 8),
            if (compactAuthor)
              _VideoAuthorRow(author: author, actions: actionBar)
            else
              author,
            const SizedBox(height: 8),
          ],
          if (video.summary.access.kind != VideoAccessKind.normal) ...[
            VideoAccessNotice(video: video.summary),
            const SizedBox(height: 4),
          ],
          if (!compactAuthor && actionBar != null) ...[
            if (below) const Divider(height: 12),
            actionBar,
          ],
          if (!measuring)
            _VideoDescriptionTransition(
              key: ValueKey(('description', widget.id)),
              expanded: expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: _descriptionTopGap),
                  SelectionArea(
                    child: Text(
                      video.summary.id.value,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  SelectionArea(
                    child: Text(
                      video.description.isEmpty
                          ? 'UP 主还没有填写简介'
                          : video.description,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(height: _descriptionLineHeight),
                    ),
                  ),
                  VideoTagsPanel(id: widget.id, onSearch: widget.onSearchTag),
                ],
              ),
            ),
        ],
      ),
    );
  }

  bool _descriptionExpanded(BuildContext? context, {required bool below}) =>
      _descriptionExpandedOverride ??
      (below && PlaybackSplitLayout.hasRoomForDescription(context));

  void _toggleVideoDetails(int tab, bool showInfo) {
    final context = _infoKey.currentContext;
    final below = PlaybackSplitLayout.readInfoBelow(context);
    final expanded = _descriptionExpanded(context, below: below);
    if (tab == 0 && showInfo && below) {
      setState(() => _descriptionExpandedOverride = !expanded);
      return;
    }
    final alreadyVisible =
        showInfo && (widget.queue == null || !_queueExpanded);
    final currentTab = _tab ?? 0;
    _infoVisibilityOverride.value = true;
    setState(() {
      // Keep the introductory pane and its description disclosure separate.
      final sameTab = currentTab == tab && alreadyVisible;
      _queueExpanded = false;
      if (tab == 0) _descriptionExpandedOverride = !sameTab || !expanded;
      _tab = tab == 1 && sameTab ? 0 : tab;
    });
  }

  Widget _player(VideoDetail video, VideoPart part) {
    final builder = widget.playerBuilder;
    final configuration = (video, part, builder);
    final cached = _playerContent;
    if (_playerConfiguration == configuration && cached != null) return cached;
    _playerConfiguration = configuration;
    // Inherited settings/theme dependencies belong to the player's own
    // element, so cached content still receives those updates.
    return _playerContent = ColoredBox(
      color: Colors.black,
      child: Builder(builder: (context) => builder(context, video, part)),
    );
  }

  PlaybackSession? _interactiveSession(
    InteractiveVideoNode node,
    VideoPart expectedPart,
  ) {
    if (!mounted ||
        widget.id != node.graph.id ||
        _lastCid != node.graph.cid ||
        node.graph.epoch != ref.read(sessionEpochProvider)() ||
        (_interactivePart?.epoch == node.graph.epoch
                ? _interactivePart?.part.playbackKey
                : null) !=
            (node.edgeId == null ? null : expectedPart.playbackKey) ||
        !WorkspaceActivity.isActive(context)) {
      return null;
    }
    final session = ref.read(playbackSessionProvider);
    return session.sourceMatchesAccount &&
            session.detail?.summary.id == node.graph.id &&
            session.part?.playbackKey == expectedPart.playbackKey &&
            session.snapshots.value.phase == PlaybackPhase.ended &&
            !session.isResolving &&
            session.error == null
        ? session
        : null;
  }

  void _chooseBranch(
    InteractiveVideoNode node,
    VideoPart current,
    InteractiveVideoChoice? choice,
  ) {
    final session = _interactiveSession(node, current);
    if (session == null) return;
    if (choice?.edgeId == node.edgeId && choice?.cid == current.cid) {
      unawaited(session.play());
      return;
    }
    setState(() {
      _interactivePart = choice == null
          ? null
          : (
              epoch: node.graph.epoch,
              part: VideoPart(
                cid: choice.cid,
                page: current.page,
                title: choice.label,
                duration: Duration.zero,
                interactiveEdgeId: choice.edgeId,
              ),
            );
    });
  }

  void _retryChoices(InteractiveVideoNode node, VideoPart part) {
    if (_interactiveSession(node, part) == null) return;
    ref.invalidate(interactiveVideoGraphProvider(node.graph));
  }

  void _selectPart(VideoPart part) {
    setState(() {
      _interactivePart = null;
      _selectedCid = part.cid;
    });
    widget.onPartChanged?.call(part);
  }

  Future<void> _playRelated(VideoDetail video, VideoPart selected) async {
    if (widget.id != video.summary.id || widget.onAdvanceVideo == null) return;
    final session = ref.read(playbackSessionProvider);
    final generation = session.sourceGeneration;
    List<VideoSummary> related;
    // The page retains this provider until navigation/disposal; its transport
    // owns cancellation. A completion can arrive before recommendations load.
    final subscription = ref.listenManual(
      filteredRelatedVideosProvider(video.summary.id),
      (_, _) {},
    );
    try {
      related = await ref
          .read(filteredRelatedVideosProvider(video.summary.id).future)
          .timeout(const Duration(seconds: 25));
    } catch (error) {
      if (mounted &&
          session.sourceGeneration == generation &&
          session.sourceMatchesAccount) {
        showAppNotice(context, _failure(error, '相关视频加载失败，已停止连续播放'));
      }
      return;
    } finally {
      subscription.close();
    }
    if (!mounted ||
        !session.continuousRelatedPlaybackEnabled ||
        !session.sourceMatchesAccount ||
        session.sourceGeneration != generation ||
        session.snapshots.value.phase != PlaybackPhase.ended ||
        widget.id != video.summary.id ||
        widget.queue != null) {
      return;
    }
    final next = related
        .where((item) => item.id != video.summary.id)
        .firstOrNull;
    if (next == null ||
        !session.prepareNextVideo(
          video.summary.id,
          selected.cid,
          nextId: next.id,
          completed: true,
        )) {
      return;
    }
    _pendingAdvance = (
      id: next.id,
      scope: session.accountScope(),
      epoch: session.sessionEpoch(),
    );
    widget.onAdvanceVideo?.call(next.id, null);
  }

  bool _canReverseCollection(VideoDetail video) =>
      widget.queue == null &&
      (video.collection?.entries.any((entry) => entry.id == video.summary.id) ??
          false);

  bool _collectionReversed(VideoDetail video) =>
      _reversedCollectionId != null &&
      _reversedCollectionId == video.collection?.id;

  VideoSequenceTarget? _adjacentSource(
    VideoDetail video,
    VideoPart selected,
    int direction,
  ) {
    final queue = _effectiveQueue;
    if (widget.queue != null && queue == null) {
      return null;
    }
    final next = adjacentVideoSource(
      video,
      selected.cid,
      direction,
      queue: queue,
      reverseCollection: _collectionReversed(video),
    );
    if (next != null &&
        next.id != video.summary.id &&
        (queue != null
            ? widget.onOpenQueueVideo == null
            : widget.onAdvanceVideo == null)) {
      return null;
    }
    return next;
  }

  Future<void> _changePart(
    VideoDetail video,
    VideoPart selected,
    int direction, {
    bool completed = false,
    bool loop = false,
  }) async {
    if (widget.id != video.summary.id) return;
    // The fullscreen route retains these callbacks across page rebuilds.
    final current =
        video.parts
            .where((part) => part.cid == (_selectedCid ?? widget.initialCid))
            .firstOrNull ??
        selected;
    var next = _adjacentSource(video, current, direction);
    if (next == null && _canPageQueue(direction)) {
      if (_loadingNextQueue) return;
      final queue = _effectiveQueue;
      if (queue == null) return;
      final session = _queueSession;
      final generation = session?.sourceGeneration;
      final mode = session?.playbackMode;
      final modeRevision = session?.playbackModeRevision;
      if (completed && generation != null) {
        _completionWaiting = (
          id: widget.id,
          generation: generation,
          mode: mode ?? PlaybackMode.continuous,
          modeRevision: modeRevision ?? 0,
          loop: loop,
        );
      }
      _loadingNextQueue = true;
      try {
        await ref
            .read(playbackQueueProvider(queue.id).notifier)
            .prepareAdjacent(widget.id, direction);
      } finally {
        _loadingNextQueue = false;
      }
      if (!mounted ||
          widget.id != video.summary.id ||
          _validQueue?.id != queue.id ||
          session?.sourceGeneration != generation ||
          (completed && session?.playbackModeRevision != modeRevision)) {
        return;
      }
      next = _adjacentSource(video, current, direction);
    }
    if (next == null && loop) {
      var queue = _effectiveQueue;
      if (widget.queue != null) {
        if (queue == null || queue.hasMore) return;
        if (queue.hasPrevious) {
          final session = _queueSession;
          final generation = session?.sourceGeneration;
          final modeRevision = session?.playbackModeRevision;
          if (generation != null) {
            _completionWaiting = (
              id: widget.id,
              generation: generation,
              mode: PlaybackMode.listLoop,
              modeRevision: modeRevision ?? 0,
              loop: true,
            );
          }
          if (_loadingNextQueue) return;
          _loadingNextQueue = true;
          try {
            await ref
                .read(playbackQueueProvider(queue.id).notifier)
                .prepareFirst(widget.id);
          } finally {
            _loadingNextQueue = false;
          }
          if (!mounted ||
              session?.sourceGeneration != generation ||
              session?.playbackMode != PlaybackMode.listLoop ||
              session?.playbackModeRevision != modeRevision ||
              _validQueue?.id != queue.id) {
            return;
          }
          queue = _effectiveQueue;
          if (queue == null || queue.hasPrevious) return;
        }
      }
      next = firstVideoSource(
        video,
        queue: queue,
        reverseCollection: _collectionReversed(video),
      );
    }
    if (next == null) return;
    _completionWaiting = null;
    final target = next;
    final session = ref.exists(playbackSessionProvider)
        ? ref.read(playbackSessionProvider)
        : null;
    if (loop && session?.playbackMode != PlaybackMode.listLoop) return;
    if (next.id == video.summary.id &&
        (next.cid ?? video.parts.firstOrNull?.cid) == current.cid) {
      if (completed && session != null) {
        unawaited(session.repeatCompleted(session.sourceGeneration));
      }
      return;
    }
    if (session != null &&
        !session.prepareNextVideo(
          video.summary.id,
          video.isInteractive && session.detail?.summary.id == video.summary.id
              ? session.part?.cid ?? current.cid
              : current.cid,
          nextId: next.id,
          nextCid: next.cid,
          completed:
              completed || session.snapshots.value.phase == PlaybackPhase.ended,
        )) {
      return;
    }
    if (next.id != video.summary.id) {
      if (session != null) {
        _pendingAdvance = (
          id: next.id,
          scope: session.accountScope(),
          epoch: session.sessionEpoch(),
        );
      }
      if (widget.queue != null) {
        widget.onOpenQueueVideo?.call(next.id);
      } else {
        widget.onAdvanceVideo?.call(next.id, next.cid);
      }
      return;
    }
    final part = video.parts.firstWhere(
      (part) => part.cid == (target.cid ?? video.parts.first.cid),
    );
    _selectPart(part);
  }

  Future<void> _closeQueue(VideoPart selected) async {
    final queue = _validQueue;
    final id = widget.id;
    if (queue == null || !WorkspaceActivity.isActive(context)) return;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('关闭播放列表？'),
        content: const Text('关闭后，当前视频将按普通视频播放。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (confirmed == true &&
        mounted &&
        WorkspaceActivity.isActive(context) &&
        widget.id == id &&
        _validQueue?.id == queue.id) {
      final current = _lastVideo?.parts
          .where((part) => part.cid == _lastCid)
          .firstOrNull;
      widget.onCloseQueue?.call(current ?? selected);
    }
  }

  void _openQueueVideo(VideoId id) {
    final queue = _effectiveQueue;
    final session = _queueSession;
    if (id == widget.id ||
        queue == null ||
        session == null ||
        !_queuePlayback.select(queue, session, id)) {
      return;
    }
    _pendingAdvance = (
      id: id,
      scope: session.accountScope(),
      epoch: session.sessionEpoch(),
    );
    if (queue.isPaged) {
      ref.read(playbackQueueProvider(queue.id).notifier).rememberCurrent(id);
    }
    widget.onOpenQueueVideo?.call(id);
  }

  bool _canPageQueue(int direction) {
    final queue = _effectiveQueue;
    if (queue == null || !queue.isPaged) return false;
    if (queue.indexOf(widget.id) < 0) return queue.pageOf(widget.id) != null;
    return direction > 0 ? queue.hasMore : queue.hasPrevious;
  }

  WatchLaterQueue? get _validQueue {
    final queue = switch (widget.queue) {
      final original? when original.isPaged =>
        ref.read(playbackQueueProvider(original.id)).queue,
      final original => original,
    };
    return queue != null &&
            queue.sessionEpoch == ref.read(sessionEpochProvider)() &&
            queue.sessionEpoch == _queueSession?.sessionEpoch() &&
            queue.scope == _queueSession?.accountScope()
        ? queue
        : null;
  }

  WatchLaterQueue? get _effectiveQueue {
    final queue = _validQueue;
    if (queue == null || !queue.isWatchLater) return queue;
    return queue.withoutRemoved(
      ref.read(watchLaterRemovalProvider(queue.scope)).removed,
      current: widget.id,
    );
  }

  Future<void> _loadMoreQueue({bool previous = false}) async {
    final queue = _validQueue;
    if (queue == null || !queue.isPaged) return;
    final controller = ref.read(playbackQueueProvider(queue.id).notifier);
    if (!previous && ref.read(playbackQueueProvider(queue.id)).restartPending) {
      final video = _lastVideo;
      final selected = video?.parts
          .where((part) => part.cid == _lastCid)
          .firstOrNull;
      if (_completionWaiting?.id == widget.id &&
          _completionWaiting?.generation == _queueSession?.sourceGeneration &&
          _completionWaiting?.modeRevision ==
              _queueSession?.playbackModeRevision &&
          _queueSession?.playbackMode == PlaybackMode.listLoop &&
          _queueSession?.snapshots.value.phase == PlaybackPhase.ended &&
          video != null &&
          selected != null) {
        await _changePart(video, selected, 1, completed: true, loop: true);
      } else {
        _completionWaiting = null;
        await controller.prepareFirst(widget.id);
      }
      return;
    }
    await (previous
        ? controller.loadPrevious(widget.id)
        : controller.loadMore(widget.id));
    if (!mounted || _validQueue?.id != queue.id) return;
    final video = _lastVideo;
    final selected = video?.parts
        .where((part) => part.cid == _lastCid)
        .firstOrNull;
    if (!_loadingNextQueue &&
        ref.read(playbackQueueProvider(queue.id)).nextMessage == null &&
        _completionWaiting?.id == widget.id &&
        _completionWaiting?.generation == _queueSession?.sourceGeneration &&
        _completionWaiting?.mode == _queueSession?.playbackMode &&
        _completionWaiting?.modeRevision ==
            _queueSession?.playbackModeRevision &&
        video != null &&
        selected != null &&
        _queueSession?.snapshots.value.phase == PlaybackPhase.ended) {
      _changePart(
        video,
        selected,
        1,
        completed: true,
        loop: _completionWaiting?.loop ?? false,
      );
    }
  }

  Future<void> _removeQueueItem(WatchLaterQueueItem item) async {
    final queue = _effectiveQueue;
    if (!mounted ||
        !WorkspaceActivity.isActive(context) ||
        queue == null ||
        !queue.isWatchLater ||
        item.video.id == widget.id ||
        queue.indexOf(item.video.id) < 0 ||
        ref.read(homeRepositoryProvider).accountScope != queue.scope) {
      return;
    }
    final operations = VideoCardInteractionScope.maybeOf(context)?.interactions;
    final synchronization = operations is VideoCardWatchLaterRemovalSync
        ? operations as VideoCardWatchLaterRemovalSync
        : null;
    final id = item.video.id;
    if (synchronization?.beginWatchLaterRemoval(id) == false) return;
    bool current() =>
        mounted &&
        WorkspaceActivity.isActive(context) &&
        _validQueue?.id == queue.id &&
        _validQueue?.scope == queue.scope &&
        _validQueue?.sessionEpoch == queue.sessionEpoch;
    var removed = false, uncertain = false;
    try {
      removed = await ref
          .read(watchLaterRemovalProvider(queue.scope).notifier)
          .remove(
            HomeEntry(
              id: item.removalId,
              aid: item.aid,
              bvid: id.value,
              title: item.video.title,
              kind: HomeEntryKind.video,
            ),
          );
      if (removed && mounted && current()) {
        showAppNotice(context, '已从稍后再看删除');
      }
    } on UnknownWriteOutcome {
      uncertain = true;
      if (mounted && current()) {
        showAppNotice(context, '删除结果暂时无法确认，请刷新稍后再看列表核对');
      }
    } on AppFailure catch (failure) {
      if (mounted && current() && failure.kind != AppFailureKind.cancelled) {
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

  Widget _separator(String section, {double height = 36}) => Divider(
    key: ValueKey('video-info-separator-$section'),
    height: height,
    thickness: 0.7,
    color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.55),
  );
}

final class _VideoAuthorRow extends StatelessWidget {
  const _VideoAuthorRow({required this.author, required this.actions});

  final Widget author;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    const maxAuthorWidth = 320.0;
    final cappedAuthor = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxAuthorWidth),
      child: author,
    );
    final bar = actions;
    if (bar == null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: cappedAuthor,
      );
    }
    return WidthLayoutBuilder(
      builder: (context, width) {
        const gap = 12.0;
        // Four counts and two short labels, each with a 48px touch target.
        final captionSize = MediaQuery.textScalerOf(context).scale(12);
        final actionsWidth =
            4 * math.max(48.0, 3 * captionSize + 12) +
            2 * math.max(48.0, 2 * captionSize + 12);
        final authorWidth = math.min(
          maxAuthorWidth,
          width - actionsWidth - gap,
        );
        if (authorWidth < VideoAuthorHeader.compactInlineWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [cappedAuthor, const SizedBox(height: 8), bar],
          );
        }
        return Row(
          children: [
            SizedBox(width: authorWidth, child: author),
            const SizedBox(width: gap),
            Expanded(child: bar),
          ],
        );
      },
    );
  }
}

final class _VideoDescriptionTransition extends StatefulWidget {
  const _VideoDescriptionTransition({
    super.key,
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  State<_VideoDescriptionTransition> createState() =>
      _VideoDescriptionTransitionState();
}

final class _VideoDescriptionTransitionState
    extends State<_VideoDescriptionTransition>
    with SingleTickerProviderStateMixin {
  late final _controller =
      AnimationController(vsync: this, value: widget.expanded ? 1 : 0)
        ..addStatusListener((status) {
          if (status == AnimationStatus.dismissed) setState(() {});
        });
  late final _animation = _controller.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = shouldReduceMotion(context)
        ? Duration.zero
        : _descriptionTransitionDuration;
    if (_controller.duration == Duration.zero) {
      _controller.value = widget.expanded ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant _VideoDescriptionTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      widget.expanded ? _controller.forward() : _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Unmount hidden content after exit; the page retains its tag subscription.
    if (!widget.expanded && _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    return ExcludeFocus(
      excluding: !widget.expanded,
      child: ExcludeSemantics(
        excluding: !widget.expanded,
        child: IgnorePointer(
          ignoring: !widget.expanded,
          child: SizeTransition(
            sizeFactor: _animation,
            alignment: Alignment.topCenter,
            child: FadeTransition(opacity: _animation, child: widget.child),
          ),
        ),
      ),
    );
  }
}

final class _RelatedVideosSliver extends ConsumerStatefulWidget {
  const _RelatedVideosSliver({
    required this.id,
    this.onOpenVideo,
    this.onOpenUser,
  });
  final VideoId id;
  final ValueChanged<VideoSummary>? onOpenVideo;
  final ValueChanged<UserId>? onOpenUser;

  @override
  ConsumerState<_RelatedVideosSliver> createState() =>
      _RelatedVideosSliverState();
}

final class _RelatedVideosSliverState
    extends ConsumerState<_RelatedVideosSliver> {
  ({
    List<VideoSummary> videos,
    ValueChanged<VideoSummary>? onOpen,
    ValueChanged<UserId>? onOpenUser,
    SliverList sliver,
  })?
  _cached;

  Widget _state(Widget child) {
    _cached = null;
    return SliverToBoxAdapter(child: child);
  }

  @override
  Widget build(BuildContext context) => ref
      .watch(filteredRelatedVideosProvider(widget.id))
      .when(
        loading: () => _state(const StateView.loading(message: '正在加载相关推荐…')),
        error: (error, _) => _state(
          StateView.error(
            message: _failure(error, '相关推荐加载失败'),
            onAction: () => ref.invalidate(relatedVideosProvider(widget.id)),
          ),
        ),
        data: (videos) {
          if (videos.isEmpty) {
            return _state(const StateView.empty(message: '暂无相关推荐'));
          }
          final cached = _cached;
          final onOpen = widget.onOpenVideo;
          final onOpenUser = widget.onOpenUser;
          if (cached != null &&
              identical(cached.videos, videos) &&
              cached.onOpen == onOpen &&
              cached.onOpenUser == onOpenUser) {
            return cached.sliver;
          }
          final indexes = {
            for (final (index, video) in videos.indexed) video.id: index,
          };
          final sliver = SliverList.builder(
            itemCount: videos.length,
            findChildIndexCallback: (key) =>
                key is ValueKey<VideoId> ? indexes[key.value] : null,
            itemBuilder: (_, index) {
              final video = videos[index];
              return Padding(
                key: ValueKey(video.id),
                padding: const EdgeInsets.only(bottom: 10),
                child: HorizontalVideoCard(
                  video: video,
                  onTap: onOpen == null ? null : () => onOpen(video),
                  opensWorkspaceLink: true,
                  onOpenUser: onOpenUser,
                ),
              );
            },
          );
          // Keep the delegate and per-row repaint boundaries through intro
          // toggles. Scrolling only creates rows in the viewport/cache extent.
          _cached = (
            videos: videos,
            onOpen: onOpen,
            onOpenUser: onOpenUser,
            sliver: sliver,
          );
          return sliver;
        },
      );
}

final class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ),
    ],
  );
}

String _failure(Object error, String fallback) =>
    error is AppFailure ? error.message : fallback;
String _publicationTime(DateTime date) =>
    date.toLocal().toString().split('.').first;
