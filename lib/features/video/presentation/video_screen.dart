import 'dart:async';

import 'package:bili_player/bili_player.dart';

import '../../../domain/user.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../core/network/api_requests.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/television_playback_layout.dart';

import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/playback_layout_builder.dart';
import '../../../shared/ui/playback_split_layout.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../../../shared/ui/width_layout_builder.dart';
import '../../../domain/video.dart';
import '../../../domain/playback_mode.dart';
import '../../../shared/ui/sliver_bottom_inset.dart';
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
import '../application/continuous_video_playback.dart';
import '../application/playback_queue_controller.dart';
import '../domain/video_actions_repository.dart';
import '../domain/video_card_interactions.dart';
import 'video_collection_panel.dart';
import 'video_casting_episodes.dart';
import 'video_episode_list.dart';
import 'video_introduction.dart';
import '../application/video_controller.dart';
import '../application/interactive_video_controller.dart';
import '../domain/interactive_video_repository.dart';
import 'video_branch_choices.dart';
import '../application/video_extras_controller.dart';
import 'video_comments_panel.dart';
import 'video_actions_bar.dart';
import '../../../domain/content_link.dart';
import '../../../shared/ui/content_link_scope.dart';
import 'watch_later_queue_panel.dart';
import '../domain/watch_later_queue.dart';
import '../domain/video_playback_sequence.dart';
import '../domain/video_queue_order.dart';
import '../application/watch_later_queue_registry.dart';
import '../application/watch_later_queue_playback.dart';
import '../../playback/application/playback_session.dart';

typedef VideoPlayerBuilder = Widget Function(
  BuildContext context,
  VideoDetail detail,
  VideoPart part,
);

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
  final void Function(VideoId, String?)? onOpenQueueVideo;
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
  VideoQueueSequence _queueSequence = VideoQueueSequence.sequential;
  int _queueOrderRevision = 0;
  int get _queueDirection => _queueSequence.pageDirection;
  String? _reversedCollectionId;
  String? _reversedDisplayCollectionId;
  VideoDetail? _lastVideo;
  String? _lastCid;
  ({VideoId id, String scope, int epoch})? _pendingAdvance;
  String? _retainedQueueId;
  WatchLaterQueueRegistry? _retainedRegistry;
  PlaybackSession? _queueSession;
  final WatchLaterQueuePlayback _queuePlayback = WatchLaterQueuePlayback();
  final _castingEpisodes = VideoCastingEpisodes();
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
      _queueSequence = VideoQueueSequence.sequential;
      _queueOrderRevision++;
      _queuePlayback.reset();
      // Leaving the queue via autoplay still owns the prepared zero-start
      // intent and the old surface while the next video's detail is loading.
      if (widget.queue != null ||
          oldWidget.id == widget.id ||
          _pendingAdvance?.id != widget.id) {
        _lastVideo = null;
        _lastCid = null;
        _pendingAdvance = null;
        if (widget.queue == null) _queueSession?.discardNextVideo();
      }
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
    final queueState = switch (widget.queue) {
      final original? when original.isPaged || original.isWatchLater =>
        ref.watch(playbackQueueProvider(original.id)),
      _ => null,
    };
    final originalQueue = _validQueue;
    final watchLaterQueue = originalQueue != null && originalQueue.isWatchLater
        ? ref.read(playbackQueueProvider(originalQueue.id).notifier)
        : null;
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
      return PlaybackNavigation.placeholder(
        context,
        detail.when(
          loading: () => const StateView.loading(message: '正在加载视频详情…'),
          error: (error, _) => StateView.error(
            message: _failure(error, '视频详情加载失败'),
            onAction: () => ref.invalidate(videoDetailProvider(widget.id)),
            actionBuilder: PlaybackNavigation.placeholderActions,
          ),
          data: (_) => const StateView.empty(
            message: '视频详情不可用',
            actionBuilder: PlaybackNavigation.placeholderActions,
          ),
        ),
      );
    }
    if (video.parts.isEmpty) {
      return PlaybackNavigation.placeholder(
        context,
        const StateView.empty(
          message: '这个视频没有可播放的分 P',
          icon: Icons.videocam_off_outlined,
          actionBuilder: PlaybackNavigation.placeholderActions,
        ),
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
    Widget queuePanel(
      WatchLaterQueue queue, {
      Widget? details,
      VoidCallback? close,
    }) => WatchLaterQueuePanel(
      queue: queue,
      current: widget.id,
      currentParts: transitioning ? const [] : video.parts,
      currentCid: selected.cid,
      titlesOnly: close != null,
      onSelectPart: (id, part) {
        close?.call();
        _openQueueVideo(id, part);
      },
      expanded: _queueExpanded,
      sequence: _queueSequence,
      onToggleOrder: _toggleQueueOrder,
      onToggle: () => setState(() => _queueExpanded = !_queueExpanded),
      onSelect: (id) {
        close?.call();
        _openQueueVideo(id);
      },
      onClose: widget.onCloseQueue == null ? null : () => _closeQueue(selected),
      onOpenUser: widget.onOpenUser,
      onRemove: queue.isWatchLater ? _removeQueueItem : null,
      pendingRemovals: removals?.pending ?? const {},
      onLoadMore:
          queue.hasPageInDirection(_queueDirection) ||
              queueState?.restartPending == true
          ? _loadMoreQueue
          : null,
      onLoadPrevious: queue.hasPageInDirection(-_queueDirection)
          ? () => _loadMoreQueue(previous: true)
          : null,
      loadingMore:
          queueState?.loading == true &&
          queueState?.direction == _queueDirection,
      loadingPrevious:
          queueState?.loading == true &&
          queueState?.direction == -_queueDirection,
      loadMoreMessage: queueState?.messageFor(_queueDirection),
      loadPreviousMessage: queueState?.messageFor(-_queueDirection),
      collapsedChild: details,
    );
    final hasEpisodes = queue != null
        ? queue.items.isNotEmpty
        : VideoCollectionPicker.available(video);
    final queueId = widget.queue?.id;
    final queueOrderRevision = _queueOrderRevision;
    final reversedPlaybackCollectionId = _reversedCollectionId;
    final castingEpisodes = transitioning
        ? null
        : _castingEpisodes.bind(
            ref: ref,
            seed: video,
            queue: widget.queue,
            queueSequence: _queueSequence,
            reversedPlaybackCollectionId: reversedPlaybackCollectionId,
            reversedDisplayCollectionId: _reversedDisplayCollectionId,
            isOwnerCurrent: () =>
                mounted &&
                widget.id == video.summary.id &&
                widget.queue?.id == queueId &&
                _queueOrderRevision == queueOrderRevision &&
                _reversedCollectionId == reversedPlaybackCollectionId &&
                (queueId == null || _validQueue?.id == queueId),
          );
    final page = Stack(
      children: [
        WidthLayoutBuilder(
          builder: (context, width) {
            final layout = ResponsiveLayoutScope.of(context);
            final tv = TelevisionPlaybackScope.maybeOf(context);
            final wide = tv != null || width >= layout.playbackSideBySideWidth;
            final defaultShowInfo = !widget.autoCollapseSidebar;
            bool showInfo() =>
                tv?.showingDetails ??
                _infoVisibilityOverride.value ??
                defaultShowInfo;
            void toggleInfo() {
              if (tv != null) return tv.toggleDetails();
              _infoVisibilityOverride.value = !showInfo();
            }

            void selectTab(int index) {
              if (tv == null) return _toggleVideoDetails(index, showInfo());
              if (!tv.showingDetails) tv.toggleDetails();
              setState(() {
                _queueExpanded = false;
                _tab = index;
              });
            }

            return PlaybackPageCommands(
              castingEpisodes: castingEpisodes,
              episodePicker: transitioning || !hasEpisodes
                  ? null
                  : (close) => queue == null
                        ? _collectionPicker(video, selected, close)
                        : queuePanel(queue, close: close),
              previousPart: () => _changePart(video, selected, -1),
              nextPart: () => _changePart(video, selected, 1),
              hasPrevious:
                  !transitioning &&
                  (_adjacentSource(video, selected, -1) != null ||
                      _canPageQueue(-1)),
              hasNext:
                  !transitioning &&
                  (_adjacentSource(video, selected, 1) != null ||
                      _canPageQueue(1)),
              onCompleted: () =>
                  _changePart(video, selected, 1, completed: true),
              onLoopCompleted: () =>
                  _changePart(video, selected, 1, completed: true, loop: true),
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
                          onReplay: () {
                            final session = _interactiveSession(
                              interactiveNode,
                              activePart,
                            );
                            if (session != null) unawaited(session.play());
                          },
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
              toggleDescription: transitioning ? null : () => selectTab(0),
              toggleComments: transitioning ? null : () => selectTab(1),
              child: Focus(
                // The full page overlaps every control in the TV sidebar.
                canRequestFocus: tv == null,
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
                                          watchLaterQueue: watchLaterQueue,
                                          onOpenVideo: widget.onOpenVideo,
                                          onOpenUser: widget.onOpenUser,
                                        ),
                                      ),
                                      const SliverBottomInset(),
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
                          : queuePanel(queue, details: infoTabs),
                    );
                    if (tv != null) {
                      return TelevisionPlaybackLayout(
                        scope: tv,
                        player: KeyedSubtree(
                          key: _playerKey,
                          child: playerContent,
                        ),
                        info: info,
                      );
                    }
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
                                          VideoIntroduction.minimumDescriptionSpace(
                                            context,
                                          ),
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
          Positioned.fill(
            child: PlaybackNavigation.placeholder(
              context,
              const ColoredBox(
                color: Color(0xB8000000),
                child: StateView.loading(message: '正在加载下一个视频…'),
              ),
            ),
          ),
      ],
    );
    final onLogin = widget.onLogin;
    return onLogin != null && widget.actionsBuilder != null
        ? VideoActionsScope(
            detail: video,
            part: selected,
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
      final id = video.summary.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.id == id) {
          _tagSubscription ??= ref.listenManual(
            videoTagsProvider(id),
            (_, _) {},
          );
        }
      });
    }
    return VideoIntroduction(
      video: video,
      actions: actions,
      below: below,
      sidebar: sidebar,
      measuring: measuring,
      expanded: expanded,
      onToggle: () => setState(() => _descriptionExpandedOverride = !expanded),
      onLogin: widget.onLogin,
      onOpenUser: widget.onOpenUser,
      onSearchTag: widget.onSearchTag,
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

  Widget _collectionPicker(
    VideoDetail video,
    VideoPart selected,
    VoidCallback close,
  ) {
    final current = video.summary.id;
    void select(VideoId id, VideoPart? part) {
      close();
      if (!mounted || widget.id != current) return;
      if (id == current) {
        if (part != null && part.cid != selected.cid) _selectPart(part);
        return;
      }
      final session = ref.exists(playbackSessionProvider)
          ? ref.read(playbackSessionProvider)
          : null;
      if (session != null &&
          session.prepareNextVideo(
            current,
            selected.cid,
            nextId: id,
            nextCid: part?.cid,
            useAutoPlay: true,
          )) {
        _pendingAdvance = (
          id: id,
          scope: session.accountScope(),
          epoch: session.sessionEpoch(),
        );
      }
      (widget.onAdvanceVideo ?? widget.onOpenVideoPart)?.call(id, part?.cid);
    }

    return VideoCollectionPicker(
      video: video,
      selected: selected,
      reversed: _reversedDisplayCollectionId == video.collection?.id,
      onSelect: select,
    );
  }

  void _selectPart(VideoPart part) {
    setState(() {
      _interactivePart = null;
      _selectedCid = part.cid;
    });
    widget.onPartChanged?.call(part);
  }

  Future<void> _continueVideo(VideoDetail video, VideoPart current) async {
    if (_loadingNextQueue) return;
    final session = ref.read(playbackSessionProvider);
    final generation = session.sourceGeneration;
    final revision = session.playbackModeRevision;
    final orderRevision = _queueOrderRevision;
    final reversed = _reversedCollectionId;
    final queueId = widget.queue?.id;
    bool active() =>
        mounted &&
        widget.id == video.summary.id &&
        _queueOrderRevision == orderRevision &&
        _reversedCollectionId == reversed &&
        (queueId == null || _validQueue?.id == queueId) &&
        session.canContinueVideo &&
        session.sourceGeneration == generation &&
        session.playbackModeRevision == revision &&
        session.snapshots.value.phase == PlaybackPhase.ended;
    var paging = false;
    final ContinuousVideoTarget? result;
    try {
      result = await nextContinuousVideo(
        ref,
        video,
        current.cid,
        preferences: session.videoContinuation,
        isCurrent: active,
        readQueue: queueId == null ? null : () => _effectiveQueue,
        queueSequence: _queueSequence,
        reverseCollection: _collectionReversed(video),
        onPaging: () {
          paging = true;
          _loadingNextQueue = true;
          _completionWaiting = (
            id: widget.id,
            generation: generation,
            mode: PlaybackMode.continuous,
            modeRevision: revision,
            loop: false,
          );
        },
      );
    } catch (error) {
      if (mounted && active()) {
        showAppNotice(context, _failure(error, '加载下一项失败，已停止连续播放'));
      }
      return;
    } finally {
      if (paging) _loadingNextQueue = false;
    }
    if (result == null || !active()) return;
    _openTarget(
      video,
      current,
      result.target,
      completed: true,
      leaveQueue: result.leaveQueue,
    );
  }

  bool _canReverseCollection(VideoDetail video) =>
      widget.queue == null &&
      (video.collection?.entries.any((entry) => entry.id == video.summary.id) ??
          false);

  bool _collectionReversed(VideoDetail video) =>
      _reversedCollectionId != null &&
      _reversedCollectionId == video.collection?.id;

  void _toggleQueueOrder() {
    final queue = _effectiveQueue;
    if (queue == null) return;
    setState(() {
      _queueSequence = _queueSequence.next(queue, widget.id);
      _queueOrderRevision++;
      _completionWaiting = null;
    });
    if (queue.isPaged) {
      ref.read(playbackQueueProvider(queue.id).notifier).cancelRestart();
    }
  }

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
      queueSequence: _queueSequence,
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
    final queueOrderRevision = _queueOrderRevision;
    final queueDirection = _queueDirection;
    // The fullscreen route retains these callbacks across page rebuilds.
    final current =
        video.parts
            .where((part) => part.cid == (_selectedCid ?? widget.initialCid))
            .firstOrNull ??
        selected;
    if (completed && !loop) return _continueVideo(video, current);
    var next = _adjacentSource(video, current, direction);
    if (next == null && _canPageQueue(direction)) {
      if (_loadingNextQueue) return;
      final queue = _effectiveQueue;
      if (queue == null) return;
      final session = _queueSession;
      final generation = session?.sourceGeneration;
      final modeRevision = session?.playbackModeRevision;
      if (completed && generation != null) {
        _completionWaiting = (
          id: widget.id,
          generation: generation,
          mode: PlaybackMode.listLoop,
          modeRevision: modeRevision ?? 0,
          loop: loop,
        );
      }
      _loadingNextQueue = true;
      try {
        await ref
            .read(playbackQueueProvider(queue.id).notifier)
            .prepareAdjacent(widget.id, direction, sequence: _queueSequence);
      } finally {
        _loadingNextQueue = false;
      }
      if (!mounted ||
          widget.id != video.summary.id ||
          _validQueue?.id != queue.id ||
          _queueOrderRevision != queueOrderRevision ||
          session?.sourceGeneration != generation ||
          (completed && session?.playbackModeRevision != modeRevision)) {
        return;
      }
      next = _adjacentSource(video, current, direction);
    }
    if (next == null && loop) {
      var queue = _effectiveQueue;
      if (widget.queue != null) {
        if (queue == null || queue.hasPageInDirection(queueDirection)) return;
        if (queue.hasPageInDirection(-queueDirection)) {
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
                .prepareFirst(widget.id, reversed: queueDirection < 0);
          } finally {
            _loadingNextQueue = false;
          }
          if (!mounted ||
              widget.id != video.summary.id ||
              session?.sourceGeneration != generation ||
              session?.playbackMode != PlaybackMode.listLoop ||
              session?.playbackModeRevision != modeRevision ||
              _validQueue?.id != queue.id ||
              _queueOrderRevision != queueOrderRevision) {
            return;
          }
          queue = _effectiveQueue;
          if (queue == null || queue.hasPageInDirection(-queueDirection)) {
            return;
          }
        }
      }
      next = firstVideoSource(
        video,
        queue: queue,
        queueSequence: _queueSequence,
        reverseCollection: _collectionReversed(video),
      );
    }
    if (next == null) return;
    _openTarget(video, current, next, completed: completed, loop: loop);
  }

  void _openTarget(
    VideoDetail video,
    VideoPart current,
    VideoSequenceTarget next, {
    required bool completed,
    bool loop = false,
    bool leaveQueue = false,
  }) {
    _completionWaiting = null;
    final open = widget.queue != null && !leaveQueue
        ? widget.onOpenQueueVideo
        : widget.onAdvanceVideo;
    if (next.id != video.summary.id && open == null) return;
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
      open?.call(next.id, next.cid);
      return;
    }
    final part = video.parts.firstWhere(
      (part) => part.cid == (next.cid ?? video.parts.first.cid),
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
            autofocus: TelevisionScope.active(context),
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

  void _openQueueVideo(VideoId id, [VideoPart? part]) {
    final queue = _effectiveQueue;
    final session = _queueSession;
    if (queue == null || session == null || queue.indexOf(id) < 0) {
      return;
    }
    if (id == widget.id) {
      if (part != null && part.cid != _lastCid) _selectPart(part);
      return;
    }
    if (!_queuePlayback.select(queue, session, id, cid: part?.cid)) return;
    _pendingAdvance = (
      id: id,
      scope: session.accountScope(),
      epoch: session.sessionEpoch(),
    );
    if (queue.isPaged) {
      ref.read(playbackQueueProvider(queue.id).notifier)
        ..cancelRestart()
        ..rememberCurrent(id);
    }
    widget.onOpenQueueVideo?.call(id, part?.cid);
  }

  bool _canPageQueue(int direction) {
    final queue = _effectiveQueue;
    if (queue == null || !queue.isPaged) return false;
    if (queue.indexOf(widget.id) < 0) return queue.pageOf(widget.id) != null;
    return queue.hasPageInDirection(direction * _queueDirection);
  }

  WatchLaterQueue? get _validQueue {
    final queue = switch (widget.queue) {
      final original? when original.isPaged =>
        ref.read(playbackQueueProvider(original.id)).queue,
      final original? when original.isWatchLater =>
        ref.read(playbackQueueProvider(original.id)).queue ?? original,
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
    final queueDirection = _queueDirection;
    final queueOrderRevision = _queueOrderRevision;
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
        await controller.prepareFirst(widget.id, reversed: queueDirection < 0);
      }
      return;
    }
    final pageDirection = previous ? -queueDirection : queueDirection;
    await (pageDirection < 0
        ? controller.loadPrevious(widget.id)
        : controller.loadMore(widget.id));
    if (!mounted ||
        _validQueue?.id != queue.id ||
        _queueOrderRevision != queueOrderRevision) {
      return;
    }
    final video = _lastVideo;
    final selected = video?.parts
        .where((part) => part.cid == _lastCid)
        .firstOrNull;
    if (!_loadingNextQueue &&
        ref.read(playbackQueueProvider(queue.id)).messageFor(queueDirection) ==
            null &&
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
    if (TelevisionScope.active(context)) {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('从稍后再看删除？'),
          content: Text('将从当前账号的稍后再看中移除“${item.video.title}”。'),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认删除'),
            ),
          ],
        ),
      );
      if (!mounted ||
          confirmed != true ||
          !WorkspaceActivity.isActive(context) ||
          item.video.id == widget.id ||
          _effectiveQueue?.id != queue.id ||
          _effectiveQueue?.items.contains(item) != true ||
          ref.read(homeRepositoryProvider).accountScope != queue.scope) {
        return;
      }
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

final class _RelatedVideosSliver extends ConsumerStatefulWidget {
  const _RelatedVideosSliver({
    required this.id,
    this.watchLaterQueue,
    this.onOpenVideo,
    this.onOpenUser,
  });
  final VideoId id;
  final PlaybackQueueController? watchLaterQueue;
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
    VideoId current,
    PlaybackQueueController? watchLaterQueue,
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
          final queue = widget.watchLaterQueue;
          final current = widget.id;
          final onOpen = widget.onOpenVideo;
          final onOpenUser = widget.onOpenUser;
          if (cached != null &&
              identical(cached.videos, videos) &&
              cached.current == current &&
              cached.watchLaterQueue == queue &&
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
                  onWatchLaterAdded: queue == null
                      ? null
                      : () => queue.onWatchLaterAdded(current, video),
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
            current: current,
            watchLaterQueue: queue,
            onOpen: onOpen,
            onOpenUser: onOpenUser,
            sliver: sliver,
          );
          return sliver;
        },
      );
}

String _failure(Object error, String fallback) =>
    error is AppFailure ? error.message : fallback;
