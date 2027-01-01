import 'dart:async';

import 'package:bili_player/bili_player.dart'
    show
        VideoCompositionScope,
        VideoFrameReadiness,
        VideoOutputSource,
        VideoSurface;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/input/input_stroke.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/input_scope.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../core/presentation/page_back_scope.dart';
import '../../../core/presentation/motion_preferences.dart';
import '../../../domain/content_link.dart';
import '../../../domain/recommendation_playback_context.dart';
import '../../../domain/shortcut_command.dart';
import '../../../shared/ui/recommendation_playback_scope.dart';
import '../../../domain/user.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/content_link_scope.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/comments_panel.dart';
import '../../../shared/ui/featured_navigation_scope.dart';
import '../../../shared/ui/featured_paging_scope.dart';
import '../../../shared/ui/featured_selection_scope.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/playback_split_layout.dart';
import '../../../shared/ui/player_picture.dart';
import '../../../shared/ui/scrollable_wheel_listener.dart';
import '../../../shared/ui/state_view.dart';
import '../../comments/application/comments_controller.dart';
import '../../feed/application/featured_feed_controller.dart';
import '../../playback/application/playback_manager.dart';
import '../../playback/application/playback_session.dart';
import '../../settings/application/settings_controller.dart';
import '../../settings/domain/app_settings.dart';
import '../application/video_controller.dart';
import '../application/video_extras_controller.dart';
import '../application/featured_video_preparation.dart';
import 'featured_video_overlay.dart';
import 'video_actions_bar.dart';
import 'video_casting_episodes.dart';
import 'video_comments_panel.dart';
import 'video_introduction.dart';
import 'video_screen.dart' show VideoPlayerBuilder;
import 'video_episode_list.dart';

enum _Info { description, comments }

const _pageScrollThreshold = 24.0;

class FeaturedVideoScreen extends ConsumerWidget {
  const FeaturedVideoScreen({
    super.key,
    required this.createController,
    required this.playerBuilder,
    required this.onLogin,
    required this.onOpenUser,
    required this.splitWidth,
    this.onSearchTag,
    this.onTitleChanged,
    this.onOpenDetails,
    this.onReturnToVideo,
    this.seedAttribution,
    this.seedLink = const ContentLink(),
  });
  final FeaturedFeedController Function() createController;
  final VideoPlayerBuilder playerBuilder;
  final VoidCallback onLogin;
  final ValueChanged<UserId> onOpenUser;
  final ValueChanged<String>? onSearchTag;
  final ValueChanged<String>? onTitleChanged;
  final int splitWidth;
  final void Function(VideoId id, String? cid, Duration? position)?
  onOpenDetails;
  final VoidCallback? onReturnToVideo;
  final ContentLink seedLink;
  final RecommendationPlaybackContext? seedAttribution;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(
      settingsControllerProvider.select(
        (s) => s.value?.featuredOverlayMode ?? FeaturedOverlayMode.shown,
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) =>
          _FeaturedVideoViewer(screen: this, bounds: bounds, overlayMode: mode),
    );
  }
}

class _FeaturedVideoViewer extends ConsumerStatefulWidget {
  const _FeaturedVideoViewer({
    required this.screen,
    required this.bounds,
    required this.overlayMode,
  });

  final FeaturedVideoScreen screen;
  final BoxConstraints bounds;
  final FeaturedOverlayMode overlayMode;

  bool get wide => bounds.maxWidth >= screen.splitWidth;

  @override
  ConsumerState<_FeaturedVideoViewer> createState() =>
      _FeaturedVideoViewerState();
}

class _FeaturedVideoViewerState extends ConsumerState<_FeaturedVideoViewer>
    with WidgetsBindingObserver {
  FeaturedVideoScreen get screen => widget.screen;
  PlaybackSession? _preparingSession;
  int? _previewingIndex;
  int _direction = 1;
  bool _appVisible = true;
  bool _routeCurrent = true;
  bool _television = false;
  bool _economy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _appVisible = _mayPrepare(WidgetsBinding.instance.lifecycleState);
  }

  static bool _mayPrepare(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      (state == AppLifecycleState.inactive &&
          !WindowSizePolicy.isMobile(defaultTargetPlatform));

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visible = _mayPrepare(state);
    if (visible == _appVisible) return;
    setState(() => _appVisible = visible);
    if (!visible) {
      _cancelPaging();
      _preparingSession?.leaveFeatured(this);
    }
  }

  void _aim(int direction) {
    _direction = direction;
    final selected = feed.at(feed.selected);
    if (selected != null) _nominate(selected, feed.selected);
  }

  void _nominate(VideoSummary selected, int index) {
    if (_preparingSession == null || _economy) return;
    final candidate =
        feed.at(index + _direction) ?? feed.at(index - _direction);
    _preparingSession?.setFeaturedNeighbor(this, (
      selected.id,
      _previewClip(selected)?.$2,
    ), _previewClip(candidate));
  }

  (VideoId, String)? _previewClip(VideoSummary? item) {
    if (item == null) return null;
    final cid =
        item.previewCid ??
        ref.read(videoDetailProvider(item.id)).value?.parts.singleOrNull?.cid;
    return cid == null ? null : (item.id, cid);
  }

  void _clearSwipePreview({bool keepSelected = false}) {
    _previewingIndex = null;
    _preparingSession?.setFeaturedSwipePreview(
      this,
      null,
      keepSelected: keepSelected,
    );
  }

  void _syncSwipePreview({bool updateClip = false}) {
    final session = _preparingSession;
    if (_economy || !_canPage || session == null || !pages.hasClients) return;
    final page = pages.page;
    if (page == null) return;
    final offset = page - feed.selected;
    final direction = offset.sign.toInt();
    // The prepared slot intersects the viewport only within one page of it.
    final index = direction != 0 && offset.abs() < 2
        ? feed.selected + direction
        : null;
    if (index == _previewingIndex) {
      if (!updateClip || index == null) return;
    } else if (index != null) {
      _aim(direction);
    }
    _previewingIndex = index;
    session.setFeaturedSwipePreview(
      this,
      index == null ? null : _previewClip(feed.at(index)),
    );
  }

  void _cancelPaging() {
    _stepRevision++;
    _touchDrag = null;
    _clearSwipePreview();
    if (!pages.hasClients ||
        (pages.page == feed.selected &&
            !pages.position.isScrollingNotifier.value)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _canPage || !pages.hasClients) return;
      pages.jumpToPage(feed.selected);
    });
  }

  late final feed = screen.createController()..addListener(_changed);
  late final _paging = FeaturedPaging(
    onWheel: _wheel,
    onStep: _step,
    onCompleted: (prepare) => _step(1, prepareNext: prepare),
    onFullScreenChanged: (request, entering) {
      // A replaced player's native window can finish restoring after re-entry.
      if (!mounted || !entering && !identical(_fullScreenRequest, request)) {
        return;
      }
      setState(() => _fullScreenRequest = entering ? request : null);
    },
    closePanel: _closePanel,
  );
  // Transfer the player owning the route/overlay only after the slide lands.
  var _playerKey = GlobalKey();
  int _stepRevision = 0;
  InputScope<Object>? _input;
  final _castingEpisodes = VideoCastingEpisodes();
  late final PageController pages = PageController(
    keepPage: false,
    // Media permission can detach the viewport while the feed stays mounted.
    onAttach: (position) {
      if (!position.hasViewportDimension) pages.jumpToPage(feed.selected);
    },
  );
  late final _scrollBehavior = _FeaturedScrollBehavior(
    _wheel,
    _step,
  ).copyWith(scrollbars: false);
  final _visitedParts = <(VideoId, String?)>{};
  // The eye button overrides the preference for this viewer, across clips.
  late bool _showVideoOverlays =
      widget.overlayMode != FeaturedOverlayMode.hidden;
  Object? _fullScreenRequest;
  bool get _fullScreen => _fullScreenRequest != null;
  // The workspace may be narrower than the route (e.g. with a sidebar).
  Size get _viewport =>
      _fullScreen ? MediaQuery.sizeOf(context) : widget.bounds.biggest;
  bool get _wide => _viewport.width >= (_television ? 850 : screen.splitWidth);
  _FeaturedTouchDrag? _touchDrag;
  _Info? panel;
  ({String aid, String scope, int epoch})? _commentsKey;
  CommentsPanelStorage? _commentsStorage;
  Timer? wheelIdle;
  double wheelDelta = 0;
  int? _stepTarget;
  bool _animatingAdvance = false;
  bool wheelConsumed = false, active = false;
  bool presented = false;
  bool resettingPage = false;
  int? selectionRevision;
  int refreshRevision = 0;
  late bool seedPositionPending = screen.seedLink.position != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _input = InputScope.of<Object>(context);
    _television = TelevisionPlaybackScope.maybeOf(context) != null;
    final economy = TelevisionScope.maybeOf(context)?.economy == true;
    if (!_economy && economy) {
      _clearSwipePreview();
      _preparingSession?.leaveFeatured(this);
    }
    _economy = economy;
    active =
        WorkspaceActivity.isActive(context) &&
        WorkspaceMediaPermission.isAllowed(context);
    _routeCurrent = ModalRoute.isCurrentOf(context) ?? true;
    if (!_canPage) _cancelPaging();
    if (!active) _preparingSession?.leaveFeatured(this);
    final revision = feed.seed == null
        ? FeaturedSelectionScope.revisionOf(context)
        : null;
    final reload =
        active &&
        presented &&
        selectionRevision != null &&
        revision != null &&
        selectionRevision != revision;
    if (active || selectionRevision == null) selectionRevision = revision;
    if (active) presented = true;
    feed.setActive(active, reload: reload);
  }

  @override
  void didUpdateWidget(_FeaturedVideoViewer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overlayMode != widget.overlayMode) {
      _showVideoOverlays = widget.overlayMode != FeaturedOverlayMode.hidden;
    }
    if (oldWidget.wide && !widget.wide && panel != null) _cancelPaging();
  }

  void _changed() {
    if (!mounted) return;
    if (refreshRevision != feed.refreshRevision) {
      _playerKey = GlobalKey();
      _touchDrag = null;
      _clearSwipePreview();
      _preparingSession?.clearFeaturedVisits(this);
      _visitedParts.clear();
      _commentsKey = null;
      _commentsStorage = null;
      refreshRevision = feed.refreshRevision;
      seedPositionPending = false;
      _direction = 1;
      panel = null;
      resettingPage = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (pages.hasClients) pages.jumpToPage(feed.selected);
        setState(() => resettingPage = false);
      });
    }
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _preparingSession?.clearFeaturedVisits(this);
    _preparingSession?.leaveFeatured(this);
    wheelIdle?.cancel();
    _paging.dispose();
    pages.dispose();
    feed.dispose();
    super.dispose();
  }

  Future<void> _step(
    int direction, {
    PrepareFeaturedAdvance? prepareNext,
    int? skip,
  }) async {
    if (!_canStep) return;
    final request = ++_stepRevision;
    final before = feed.selected;
    final current = feed.at(before);
    final revision = feed.refreshRevision;
    final target = (skip ?? before) + direction;
    final presentation = _paging.presentationActive;
    bool valid() =>
        mounted &&
        request == _stepRevision &&
        _canLand &&
        pages.hasClients &&
        presentation == _paging.presentationActive &&
        before == feed.selected &&
        identical(current, feed.at(before)) &&
        revision == feed.refreshRevision;
    _aim(direction);
    if (target >= feed.end && feed.hasMore) await feed.load();
    if (!mounted || !valid()) return;
    final item = feed.at(target);
    if (item == null) return;
    if (presentation != null || prepareNext != null) {
      // A loading placeholder would unmount the player and close its window.
      // Keep the detail alive until the selected page starts watching it.
      final provider = videoDetailProvider(item.id);
      if (ref.exists(provider) && ref.read(provider).hasError) {
        ref.invalidate(provider);
      }
      final subscription = ref.listenManual(provider, (_, _) {});
      try {
        final result = await AsyncValue.guard(() => ref.read(provider.future));
        if (!mounted || !valid() || !identical(item, feed.at(target))) return;
        final part = _partFor(item, result.value, seed: feed.isSeed(item));
        if (part == null) {
          final canSkip =
              feed.at(target + direction) != null ||
              (direction > 0 && feed.hasMore);
          showAppNotice(
            context,
            '视频详情不可用，请重试',
            action: canSkip
                ? (
                    label: '跳过',
                    onPressed: () {
                      if (mounted && valid()) {
                        unawaited(_step(direction, skip: target));
                      }
                    },
                  )
                : null,
          );
          return;
        }
        bool commit() {
          if (!valid() || !identical(item, feed.at(target))) return false;
          // Do not install an autoplay intent until the move can still land.
          if (prepareNext != null && !prepareNext(item.id, part.cid)) {
            return false;
          }
          _settle(target, keepPlayer: true);
          if (pages.page != target) pages.jumpToPage(target);
          return true;
        }

        final animate = !shouldReduceMotion(context) && !_television;
        final slide = _paging.slide;
        if (animate && presentation != null && slide != null) {
          // The hidden PageView stays on the source until the visible viewport
          // has finished moving. Its slots must not also mount the preview.
          _stepTarget = target;
          _preparingSession?.setFeaturedSwipePreview(this, (item.id, part.cid));
          try {
            if (!await slide(item, part.cid, direction, commit) && mounted) {
              _clearSwipePreview();
            }
          } finally {
            _stepTarget = null;
          }
          return;
        }
        if (animate && presentation == null && skip == null) {
          _animatingAdvance = true;
          try {
            await _animateToPage(target);
          } finally {
            _animatingAdvance = false;
          }
          if (!mounted || !pages.hasClients) return;
          if (pages.page != target || !commit()) {
            if (!pages.position.isScrollingNotifier.value) {
              pages.jumpToPage(feed.selected);
              _clearSwipePreview();
            }
            return;
          }
        } else if (!commit()) {
          return;
        }
        await WidgetsBinding.instance.endOfFrame;
      } finally {
        subscription.close();
      }
      return;
    }
    if (shouldReduceMotion(context)) {
      _settle(target);
      pages.jumpToPage(target);
    } else {
      await _animateToPage(target);
    }
  }

  Future<void> _animateToPage(int target) async {
    _stepTarget = target;
    try {
      await pages.animateToPage(
        target,
        duration: featuredStepDuration,
        curve: featuredStepCurve,
      );
    } finally {
      _stepTarget = null;
    }
  }

  bool get _ready => active && _appVisible && !resettingPage;

  // The inline route becomes current before the player finishes restoring the
  // native window. Its gesture recognizers must already be enabled at that point.
  bool get _canPage =>
      _ready &&
      _routeCurrent &&
      ((widget.wide && !_television) || panel == null);

  bool get _canNavigate =>
      _ready &&
      (!_fullScreen || panel == null || _wide) &&
      (_paging.presentationActive?.call() ?? _canPage);

  bool get _canLand =>
      _canNavigate &&
      _input?.routes.modal != true &&
      (_input?.dispatcher.barriers ?? 0) == 0;

  bool get _canStep =>
      _canLand &&
      _stepTarget == null &&
      (!pages.hasClients || pages.page == feed.selected);

  int? _landingPage(ScrollMetrics position, double velocity) {
    if (!_canPage) return null;
    final drag = _touchDrag;
    if (drag != null) {
      return drag.targetPage ??= drag.releasePage(
        position.pixels,
        position.viewportDimension,
        velocity,
      );
    }
    // Scrollable calls goBallistic(0) on trackpad inertia cancellation. Keep
    // the destination while the step is active, but never restart an idle page.
    return position is ScrollPosition && position.isScrollingNotifier.value
        ? _stepTarget
        : null;
  }

  void _settle(
    int index, {
    bool fromTouchDrag = false,
    bool keepPlayer = false,
  }) {
    final selected = feed.at(index);
    if (!_canNavigate || index == feed.selected || selected == null) return;
    final detail = videoDetailProvider(selected.id);
    if (ref.exists(detail) && ref.read(detail).hasError) ref.invalidate(detail);
    _direction = (index - feed.selected).sign;
    _nominate(selected, index);
    _clearSwipePreview(keepSelected: true);
    if (!keepPlayer) _playerKey = GlobalKey();
    seedPositionPending = false;
    feed.select(index);
    if (fromTouchDrag && _direction > 0) {
      final navigation = FeaturedNavigationScope.maybeOf(context);
      if (navigation case (
        placement: FeaturedNavigationPlacement.bottom,
        visible: true,
        :final onToggle,
      )) {
        onToggle();
      }
    }
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dy.abs() <= event.scrollDelta.dx.abs() ||
        !_canNavigate) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      wheelIdle?.cancel();
      wheelDelta += event.scrollDelta.dy;
      if (!wheelConsumed && wheelDelta.abs() >= _pageScrollThreshold) {
        wheelConsumed = true;
        unawaited(_step(wheelDelta.sign.toInt()));
      }
      wheelIdle = Timer(const Duration(milliseconds: 180), () {
        wheelDelta = 0;
        wheelConsumed = false;
      });
    });
  }

  void _toggleDescription() => _toggle(_Info.description);
  void _toggleComments() => _toggle(_Info.comments);

  void _toggle(_Info kind) {
    setState(() => panel = panel == kind ? null : kind);
    if (panel != null && (!_wide || _television)) _cancelPaging();
  }

  bool _closePanel() {
    if (!mounted || panel == null) return false;
    setState(() => panel = null);
    return true;
  }

  CommandOutcome _pageWithKey(InputStroke stroke, int direction) {
    if (stroke.phase != InputPhase.down || !_canStep) {
      return CommandOutcome.noOp;
    }
    unawaited(_step(direction));
    return CommandOutcome.completed;
  }

  bool _onPaging(ScrollNotification notification) {
    if (notification.depth != 0 || !_canPage) return false;
    if (notification is ScrollStartNotification) {
      if (!_animatingAdvance || notification.dragDetails != null) {
        _stepRevision++;
      }
      final page = pages.page;
      _touchDrag =
          notification.dragDetails?.kind == PointerDeviceKind.touch &&
              page != null
          ? _FeaturedTouchDrag(page)
          : null;
    }
    if (notification is ScrollUpdateNotification) _syncSwipePreview();
    if (notification is ScrollEndNotification && pages.hasClients) {
      final fromTouchDrag = _touchDrag != null;
      _touchDrag = null;
      // Auto-advance validates the completed source before selecting the page.
      if (_animatingAdvance) return false;
      final position = pages.position;
      final page = pages.page;
      if (page == null) return false;
      scheduleMicrotask(() {
        if (!mounted ||
            !_canPage ||
            !pages.hasClients ||
            !identical(pages.position, position) ||
            position.isScrollingNotifier.value ||
            pages.page != page) {
          return;
        }
        final index = page.round();
        if (page != index) {
          // An interrupted scroll must not strand the viewport between clips.
          pages.jumpToPage(feed.selected);
        } else if (index == feed.selected) {
          // The mini player commits before synchronizing the hidden PageView.
          // Its jump also emits a scroll end. Only rewind a cancelled swipe.
          _clearSwipePreview(keepSelected: true);
        } else {
          _settle(index, fromTouchDrag: fromTouchDrag);
        }
      });
    }
    return false;
  }

  // Keep one controller across panel dismissal, description and fullscreen.
  // The list itself unmounts so it cannot page or handle input while hidden.
  void _retainComments(String? aid) {
    if (aid == null ||
        aid.isEmpty ||
        panel != _Info.comments && _commentsKey?.aid != aid) {
      _commentsKey = null;
      _commentsStorage = null;
      return;
    }
    final key = ref.watch(
      videoCommentsControllerProvider(aid).select(
        (state) =>
            (aid: aid, scope: state.accountScope, epoch: state.sessionEpoch),
      ),
    );
    if (_commentsKey != key) {
      _commentsKey = key;
      _commentsStorage = CommentsPanelStorage();
    }
  }

  @override
  Widget build(BuildContext context) {
    final permitted = presented && WorkspaceMediaPermission.isAllowed(context);
    final current = permitted ? feed.at(feed.selected) : null;
    final detail = current == null
        ? null
        : ref.watch(videoDetailProvider(current.id));
    _retainComments(detail?.value?.aid);
    if (active && current != null && detail?.value != null) {
      final key = (current.id, current.previewCid);
      _visitedParts
        ..remove(key)
        ..add(key);
      if (_visitedParts.length > featuredPlaybackHistoryLimit) {
        _visitedParts.remove(_visitedParts.first);
      }
    }
    // Keep completed detail providers alive with the feed, including a visit
    // to another workspace page. Adjacent, unvisited reads remain speculative.
    for (final (id, _) in _visitedParts) {
      if (id != current?.id) ref.watch(videoDetailProvider(id));
    }
    if (!permitted) return const SizedBox.expand();
    screen.onTitleChanged?.call(
      detail?.value?.summary.title ?? current?.title ?? '',
    );
    if (active && _appVisible) {
      if (current != null &&
          detail?.value != null &&
          ref.watch(featuredPlayInfoPreparationProvider) != null &&
          ref.watch(playbackManagerProvider) != null) {
        final session = ref.read(playbackSessionProvider);
        if (!identical(_preparingSession, session)) {
          _clearSwipePreview();
          _preparingSession?.clearFeaturedVisits(this);
          _preparingSession?.leaveFeatured(this);
          _preparingSession = session;
        }
      }
      watchFeaturedVideoPreparation(
        ref,
        current: current,
        previous: _economy ? null : feed.at(feed.selected - 1),
        next: _economy ? null : feed.at(feed.selected + 1),
        hasReusableMedia: _preparingSession?.hasFeaturedVisit,
      );
      if (current != null && detail?.value != null) {
        _nominate(current, feed.selected);
      }
      _syncSwipePreview(updateClip: true);
    }
    return CommandTargetScope<Object>(
      scope: CommandScope.page,
      active: _ready && _routeCurrent,
      commands: {
        FeaturedPagingShortcut.previous: (stroke) => _pageWithKey(stroke, -1),
        FeaturedPagingShortcut.next: (stroke) => _pageWithKey(stroke, 1),
      },
      child: _viewer(current, detail),
    );
  }

  bool get _windowNavigation =>
      feed.seed != null &&
      PlaybackNavigation.maybeOf(context)?.replacesWindowButtons == true;

  Widget _viewer(VideoSummary? current, AsyncValue<VideoDetail>? detail) {
    final navigation = FeaturedNavigationScope.maybeOf(context);
    final restoreBottomNavigation =
        navigation != null &&
            navigation.placement == FeaturedNavigationPlacement.bottom &&
            !navigation.visible
        ? navigation.onToggle
        : null;
    final backAction =
        screen.onReturnToVideo ??
        (WindowSizePolicy.isMobile(Theme.of(context).platform)
            ? restoreBottomNavigation
            : null);
    final wide = _wide;
    final openPanel = _fullScreen ? null : panel;
    final placeholderNavigation = _windowNavigation;
    final needsNavigationFallback =
        current == null ||
        _partFor(
              current,
              detail?.value,
              seed: placeholderNavigation && feed.isSeed(current),
            ) ==
            null;
    return PageBackHandler(
      enabled: active && !_fullScreen && (panel != null || backAction != null),
      onBack: () {
        if (_closePanel()) return true;
        if (backAction == null) return false;
        backAction();
        return true;
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          current == null
              ? feed.busy
                    ? const StateView.loading(message: '正在加载精选…')
                    : StateView.empty(
                        message: feed.error ?? '暂无精选视频',
                        actionLabel: '重新加载',
                        onAction: feed.hasMore ? feed.load : feed.refresh,
                        actionBuilder: PlaybackNavigation.placeholderActions,
                      )
              : _withPanel(
                  video: current.id,
                  wide: wide,
                  height: widget.bounds.maxHeight,
                  info: openPanel == null
                      ? null
                      : _infoPanel(openPanel, current, detail),
                  player: NotificationListener<ScrollNotification>(
                    onNotification: _onPaging,
                    child: PageView.builder(
                      controller: pages,
                      scrollBehavior: _scrollBehavior,
                      scrollDirection: Axis.vertical,
                      // Our physics keeps the chosen page for touch drags
                      // and interrupted animated steps.
                      pageSnapping: false,
                      // Keep one viewport on either side so a prepared
                      // texture is attached before the first drag frame.
                      allowImplicitScrolling: !_economy && _canPage,
                      physics: _canPage
                          ? _FeaturedScrollPhysics(
                              feed.first,
                              _landingPage,
                              reduceMotion: shouldReduceMotion(context),
                            )
                          : const NeverScrollableScrollPhysics(),
                      itemCount: feed.end,
                      itemBuilder: (context, index) => _page(index, detail),
                    ),
                  ),
                ),
          if (feed.error case final message?
              when current != null && (wide || openPanel == null))
            PositionedDirectional(
              start: 8,
              end: 8,
              top: 56,
              child: Align(
                alignment: AlignmentDirectional.topStart,
                child: TextButton(
                  onPressed: feed.load,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.black54,
                  ),
                  child: Text('$message · 重试', overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          if (placeholderNavigation && needsNavigationFallback)
            ?PlaybackNavigation.placeholderButtons(context),
          if (restoreBottomNavigation != null && needsNavigationFallback) ...[
            PositionedDirectional(
              end: 8,
              bottom: 8 + MediaQuery.paddingOf(context).bottom,
              child: const Material(
                color: Colors.black54,
                child: FeaturedNavigationToggle(color: Colors.white),
              ),
            ),
            PositionedDirectional(
              start: 0,
              top: 0,
              child: Material(
                color: Colors.black54,
                child: PlaybackBackButton(
                  color: Colors.white,
                  iconSize: 20,
                  onPressed: restoreBottomNavigation,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _withPanel({
    required VideoId video,
    required Widget player,
    required Widget? info,
    required bool wide,
    required double height,
  }) => Stack(
    children: [
      Positioned.fill(
        right: wide && info != null ? PlaybackSplitLayout.sidebarWidth : 0,
        child: player,
      ),
      // The player receives its final constraints once. Only the overlay
      // moves, and an outgoing panel cannot follow a different video or view.
      Positioned.fill(
        child: AppReveal(
          key: ValueKey((video, refreshRevision, _fullScreen)),
          duration: const Duration(milliseconds: 200),
          builder: (progress, child) => ClipRect(
            child: Stack(
              children: [
                if (!wide && info != null)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _closePanel,
                    ),
                  ),
                Positioned(
                  key: const ValueKey('featured-panel-position'),
                  right: 0,
                  left: wide ? null : 0,
                  top: wide || _television ? 0 : null,
                  bottom: 0,
                  width: wide ? PlaybackSplitLayout.sidebarWidth : null,
                  height: wide || _television ? null : height * .62,
                  child: SlideTransition(
                    position: Tween(
                      begin: wide
                          ? const Offset(
                              12 / PlaybackSplitLayout.sidebarWidth,
                              0,
                            )
                          : const Offset(0, 1),
                      end: Offset.zero,
                    ).animate(progress),
                    child: RepaintBoundary(
                      key: const ValueKey('featured-info-panel'),
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          ),
          child: info == null
              ? null
              : ContentTransition(
                  identity: panel,
                  motion: ContentMotion.replace,
                  child: info,
                ),
        ),
      ),
    ],
  );

  void _openDetails(VideoId id, String cid, {required bool seed}) {
    final session = ref.read(playbackManagerProvider) == null
        ? null
        : ref.read(playbackSessionProvider);
    final position =
        session != null &&
            session.detail?.summary.id == id &&
            session.part?.cid == cid
        ? session.snapshots.value.position
        : seed && seedPositionPending
        ? screen.seedLink.position
        : null;
    screen.onOpenDetails?.call(id, cid, position);
  }

  FeaturedVideoFeedback _feedback(VideoSummary item, VideoDetail detail) {
    return (
      item: item,
      card: feed.feedbackFor(item, detail),
      fromSpmid: feed.feedbackFromSpmid,
      onRejected: () {
        if (!mounted || !active || !identical(item, feed.at(feed.selected))) {
          return;
        }
        _touchDrag = null;
        _clearSwipePreview();
        seedPositionPending = false;
        // A prepared replacement can take over the current fullscreen route.
        if (!_fullScreen) _playerKey = GlobalKey();
        _direction = 1;
        panel = null;
        feed.removeRejected(item);
        if (pages.hasClients && pages.page != feed.selected) {
          pages.jumpToPage(feed.selected);
        }
      },
    );
  }

  Widget _page(int index, AsyncValue<VideoDetail>? result) {
    final item = feed.at(index);
    if (item == null) return const ColoredBox(color: Colors.black);
    final selected = index == feed.selected;
    final seed = feed.isSeed(item);
    final provider = videoDetailProvider(item.id);
    final detail = selected
        ? result?.value
        : item.previewCid == null && ref.exists(provider)
        ? ref.read(provider).value
        : null;
    final part = _partFor(item, detail, seed: seed);
    final pictureCid = item.previewCid ?? part?.cid;
    return Listener(
      onPointerCancel: (event) {
        if (event.kind == PointerDeviceKind.touch) {
          _touchDrag?.targetPage = feed.selected;
        }
      },
      child: _FeaturedSlot(
        key: ValueKey((index, item.id, item.previewCid)),
        picture: (inline) => _slotPicture(item.id, pictureCid, inline),
        foreground: !selected
            ? null
            : (inline) => FeaturedPlayerMouseRegion(
                key: ValueKey(part?.cid),
                child: _player(
                  item,
                  detail,
                  part,
                  inline,
                  seed: seed,
                  failed: result?.hasError == true,
                  overlay:
                      active &&
                          !_television &&
                          _showVideoOverlays &&
                          detail != null
                      ? (opacity) => FeaturedVideoOverlay(
                          detail: detail,
                          feedback: _feedback(item, detail),
                          controlsOpacity: opacity,
                          onLogin: screen.onLogin,
                          onOpenUser: screen.onOpenUser,
                          onShowDescription: _toggleDescription,
                          onShowComments: _toggleComments,
                        )
                      : null,
                ),
              ),
      ),
    );
  }

  Widget _slotPicture(
    VideoId video,
    String? cid,
    PlayerPictureController inline,
  ) {
    final session = _preparingSession;
    if (session == null || !active) {
      return const SizedBox.expand();
    }
    return AnimatedBuilder(
      animation: Listenable.merge([
        session,
        session.featuredStandby?.previewChanges,
        _paging.suspendedBy,
      ]),
      builder: (_, _) {
        final engine = _paging.suspendedBy.value != null
            ? null
            : session.featuredSlotEngine(
                this,
                video,
                cid,
                allowPreview: _appVisible,
              );
        return engine == null
            ? const SizedBox.expand()
            : IgnorePointer(
                child: PlayerPicture(
                  controller: inline,
                  child: VideoSurface(
                    engine: engine,
                    autoSwitchSystemHdr:
                        identical(engine, session.engine) &&
                        session.autoSwitchSystemHdr(fullScreen: false),
                    keepScreenOn: identical(engine, session.engine),
                  ),
                ),
              );
      },
    );
  }

  Widget _player(
    VideoSummary item,
    VideoDetail? detail,
    VideoPart? part,
    PlayerPictureController inline, {
    required FeaturedOverlayBuilder? overlay,
    required bool seed,
    required bool failed,
  }) {
    if (detail == null && !failed) {
      const loading = Center(child: CircularProgressIndicator());
      final session = _preparingSession;
      final changes = session?.featuredStandby?.previewChanges;
      if (session == null || changes == null) return loading;
      // An inline swipe can land before the detail request. The muted video
      // is already underneath this placeholder if its first frame is ready.
      return ListenableBuilder(
        listenable: changes,
        builder: (_, _) {
          final preview = session.featuredPreview(item.id, item.previewCid);
          if (preview case VideoOutputSource(
            videoOutput: VideoFrameReadiness output,
          )) {
            return ValueListenableBuilder(
              valueListenable: output.frameReady,
              builder: (_, ready, _) =>
                  ready ? const SizedBox.shrink() : loading,
            );
          }
          return loading;
        },
      );
    }
    if (detail == null || part == null) {
      final error = StateView.error(
        message: detail == null ? '视频详情加载失败' : '找不到此视频分 P',
        onAction: () => ref.invalidate(videoDetailProvider(item.id)),
        actionBuilder: PlaybackNavigation.placeholderActions,
      );
      return overlay == null
          ? error
          : Stack(
              fit: StackFit.expand,
              children: [error, overlay(const AlwaysStoppedAnimation(0.0))],
            );
    }
    final builder = Builder(
      builder: (context) => screen.playerBuilder(context, detail, part),
    );
    final author =
        UserId.tryParse(detail.authorMid) ??
        detail.summary.authorId ??
        item.authorId;
    final player = _television
        ? VideoActionsScope(
            detail: detail,
            onLogin: screen.onLogin,
            featuredFeedback: _feedback(item, detail),
            child: Builder(
              builder: (context) => TelevisionPlaybackActions(
                blocked: panel != null,
                feedback: VideoActionsScope.feedbackActionOf(context),
                previousFeatured: () => _step(-1),
                nextFeatured: () => _step(1),
                openAuthor: author != null && author.isValid
                    ? () => screen.onOpenUser(author)
                    : null,
                openComments: _toggleComments,
                openDetails: _toggleDescription,
                child: builder,
              ),
            ),
          )
        : builder;
    final openPanel = _fullScreen ? panel : null;
    final info = openPanel == null
        ? null
        : _infoPanel(openPanel, item, AsyncData(detail));
    final wide = _wide;
    final height = _viewport.height;
    return RecommendationPlaybackScope(
      key: _playerKey,
      value: seed ? screen.seedAttribution : item.recommendationPlayback,
      child: ContentLinkScope(
        link: seed && seedPositionPending
            ? screen.seedLink
            : const ContentLink(),
        child: FeaturedPagingScope(
          paging: _paging,
          fullScreenLayout: (player) => _withPanel(
            video: item.id,
            player: player,
            info: info,
            wide: wide,
            height: height,
          ),
          inlinePicture: _preparingSession == null ? null : inline,
          videoOverlay: overlay,
          showVideoOverlays: _showVideoOverlays,
          onToggleVideoOverlays: _toggleVideoOverlays,
          showWorkspaceNavigation:
              _windowNavigation ||
              (feed.seed != null &&
                  WindowSizePolicy.isMobile(Theme.of(context).platform)),
          onOpenDetails: screen.onOpenDetails == null
              ? null
              : () => _openDetails(item.id, part.cid, seed: seed),
          child: PlaybackPageCommands(
            castingEpisodes: _castingEpisodes.bind(
              ref: ref,
              seed: detail,
              isOwnerCurrent: () =>
                  mounted && feed.at(feed.selected)?.id == item.id,
            ),
            episodePicker:
                screen.onOpenDetails == null ||
                    !VideoCollectionPicker.available(detail)
                ? null
                : (close) => VideoCollectionPicker(
                    video: detail,
                    selected: part,
                    onSelect: (id, target) {
                      close();
                      if (id != item.id ||
                          target != null && target.cid != part.cid) {
                        screen.onOpenDetails?.call(id, target?.cid, null);
                      }
                    },
                  ),
            previousPart: () => _step(-1),
            nextPart: () => _step(1),
            panelsInFullScreen: _fullScreen,
            toggleInfo: _toggleDescription,
            toggleDescription: _toggleDescription,
            toggleComments: _toggleComments,
            hasNext: feed.hasMore || feed.selected + 1 < feed.end,
            child: player,
          ),
        ),
      ),
    );
  }

  VideoPart? _partFor(
    VideoSummary item,
    VideoDetail? detail, {
    required bool seed,
  }) {
    final parts = detail?.parts;
    if (parts == null) return null;
    if (item.previewCid case final cid?) {
      return parts.where((part) => part.cid == cid).firstOrNull;
    }
    return seed ? parts.firstOrNull : parts.singleOrNull;
  }

  void _toggleVideoOverlays() =>
      setState(() => _showVideoOverlays = !_showVideoOverlays);

  Widget _infoPanel(
    _Info kind,
    VideoSummary current,
    AsyncValue<VideoDetail>? result,
  ) => Material(
    color: Theme.of(context).colorScheme.surface,
    elevation: 8,
    child: Column(
      children: [
        ListTile(
          title: Text(kind == _Info.comments ? '评论' : '视频信息'),
          trailing: _television
              ? TextButton.icon(
                  autofocus: true,
                  onPressed: _closePanel,
                  icon: const Icon(Icons.arrow_back),
                  label: const Text('返回画面'),
                )
              : CloseButton(onPressed: _closePanel),
        ),
        if (_television &&
            screen.onOpenDetails != null &&
            kind == _Info.description)
          TextButton(
            onPressed: () {
              final seed = feed.isSeed(current);
              final part = _partFor(current, result?.value, seed: seed);
              if (part != null) _openDetails(current.id, part.cid, seed: seed);
            },
            child: const Text('打开完整视频'),
          ),
        if (_wide) const Divider(height: 1),
        Expanded(child: _infoContent(kind, current, result)),
      ],
    ),
  );

  Widget _infoContent(
    _Info kind,
    VideoSummary current,
    AsyncValue<VideoDetail>? result,
  ) {
    final detail = result?.value;
    if (detail == null) {
      return result?.hasError == true
          ? StateView.error(
              message: '视频详情加载失败',
              onAction: () => ref.invalidate(videoDetailProvider(current.id)),
            )
          : const StateView.loading();
    }
    return switch (kind) {
      _Info.comments => VideoCommentsPanel(
        key: ObjectKey(_commentsStorage),
        storage: _commentsStorage,
        detail: detail,
        onLogin: screen.onLogin,
        onOpenUser: screen.onOpenUser,
      ),
      _Info.description => ListView(
        key: ValueKey(detail.summary.id),
        padding: EdgeInsets.only(
          bottom: 16 + MediaQuery.paddingOf(context).bottom,
        ),
        children: [
          _FeaturedIntroduction(
            video: detail,
            sidebar: _wide,
            onLogin: screen.onLogin,
            onOpenUser: screen.onOpenUser,
            onSearchTag: screen.onSearchTag,
          ),
        ],
      ),
    };
  }
}

class _FeaturedIntroduction extends ConsumerStatefulWidget {
  const _FeaturedIntroduction({
    required this.video,
    required this.sidebar,
    required this.onLogin,
    required this.onOpenUser,
    required this.onSearchTag,
  });

  final VideoDetail video;
  final bool sidebar;
  final VoidCallback onLogin;
  final ValueChanged<UserId> onOpenUser;
  final ValueChanged<String>? onSearchTag;

  @override
  ConsumerState<_FeaturedIntroduction> createState() =>
      _FeaturedIntroductionState();
}

class _FeaturedIntroductionState extends ConsumerState<_FeaturedIntroduction> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    // Keep the same tag request when the description is collapsed and reopened.
    ref.listen(videoTagsProvider(widget.video.summary.id), (_, _) {});
    return VideoIntroduction(
      video: widget.video,
      sidebar: widget.sidebar,
      expanded: _expanded,
      onToggle: () => setState(() => _expanded = !_expanded),
      onLogin: widget.onLogin,
      onOpenUser: widget.onOpenUser,
      onSearchTag: widget.onSearchTag,
    );
  }
}

final class _FeaturedSlot extends StatefulWidget {
  const _FeaturedSlot({super.key, required this.picture, this.foreground});

  final Widget Function(PlayerPictureController) picture;
  final Widget Function(PlayerPictureController)? foreground;

  @override
  State<_FeaturedSlot> createState() => _FeaturedSlotState();
}

final class _FeaturedSlotState extends State<_FeaturedSlot> {
  final _inline = PlayerPictureController();

  @override
  void dispose() {
    _inline.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Colors.black,
    child: VideoCompositionScope.of(context).compose(
      context,
      layers: [widget.picture(_inline), ?widget.foreground?.call(_inline)],
    ),
  );
}

class _FeaturedScrollBehavior extends MaterialScrollBehavior {
  const _FeaturedScrollBehavior(this.onWheel, this.onTrackpadStep);

  final void Function(PointerSignalEvent) onWheel;
  final ValueChanged<int> onTrackpadStep;

  // A trackpad pan should never start a competing PageView drag or hold.
  @override
  Set<PointerDeviceKind> get dragDevices =>
      super.dragDevices.difference(const {PointerDeviceKind.trackpad});

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => RawGestureDetector(
    excludeFromSemantics: true,
    gestures: {
      _FeaturedTrackpadDrag:
          GestureRecognizerFactoryWithHandlers<_FeaturedTrackpadDrag>(
            _FeaturedTrackpadDrag.new,
            (drag) => drag.onStep = onTrackpadStep,
          ),
    },
    child: ScrollableWheelListener(
      // Driven page animations temporarily ignore pointer hits on the cards.
      onEvent: (event) {
        if (event is PointerSignalEvent) onWheel(event);
      },
      child: super.buildOverscrollIndicator(context, child, details),
    ),
  );
}

/// Start once per pan, even if the fingers keep moving after the page lands.
final class _FeaturedTrackpadDrag extends VerticalDragGestureRecognizer {
  _FeaturedTrackpadDrag()
    : super(supportedDevices: const {PointerDeviceKind.trackpad}) {
    onlyAcceptDragOnThreshold = true;
    onStart = (_) => onStep(-globalDistanceMoved.sign.toInt());
  }

  late ValueChanged<int> onStep;
  bool _ignored = false;

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerPanZoomStartEvent) _ignored = false;
    if (event is PointerPanZoomUpdateEvent) {
      if (_ignored) return;
      final pan = event.pan;
      if ((event.scale - 1).abs() > .02 ||
          event.rotation.abs() > .02 ||
          (pan.dx.abs() >= _pageScrollThreshold &&
              pan.dx.abs() >= pan.dy.abs())) {
        _ignored = true;
        resolve(GestureDisposition.rejected);
        return;
      }
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind kind,
    double? deviceTouchSlop,
  ) => globalDistanceMoved.abs() >= _pageScrollThreshold;
}

/// Retain the release target if Flutter restarts the simulation on resize.
final class _FeaturedTouchDrag {
  _FeaturedTouchDrag(this.startPage);
  final double startPage;
  int? targetPage;

  int releasePage(double pixels, double extent, double velocity) {
    final page = pixels / extent;
    if (velocity > 0) return page.ceil();
    if (velocity < 0) return page.floor();

    final threshold = (extent * .16).clamp(48.0, 96.0);
    final delta = pixels - startPage * extent;
    if (delta.abs() < threshold || threshold >= extent / 2) return page.round();
    // After a long drag, only the distance past the last whole page counts
    // toward advancing one more. Compare in logical pixels in both directions.
    final wholePage = delta > 0 ? page.floor() : page.ceil();
    final remainder = (pixels - wholePage * extent).abs();
    return remainder >= threshold ? wholePage + delta.sign.toInt() : wholePage;
  }
}

class _FeaturedScrollPhysics extends PageScrollPhysics {
  const _FeaturedScrollPhysics(
    this.first,
    this.landingPage, {
    required this.reduceMotion,
    super.parent,
  });
  final int first;
  final int? Function(ScrollMetrics position, double velocity) landingPage;
  final bool reduceMotion;
  static final _landingSpring = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 110),
  );

  @override
  _FeaturedScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _FeaturedScrollPhysics(
        first,
        landingPage,
        reduceMotion: reduceMotion,
        parent: buildParent(ancestor),
      );

  @override
  bool shouldUpdate(covariant _FeaturedScrollPhysics old) =>
      first != old.first ||
      reduceMotion != old.reduceMotion ||
      super.shouldUpdate(old);

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final extent = position.viewportDimension;
    final page = extent > 0 && !position.outOfRange
        ? landingPage(position, velocity)
        : null;
    if (page == null) {
      return super.createBallisticSimulation(position, velocity);
    }
    final from = position.pixels;
    final to = (page * extent).clamp(first * extent, position.maxScrollExtent);
    if (from == to) return null;
    // A fast fling released just before the target must not overshoot and
    // briefly preview the card beyond it. Limit the critically damped spring's
    // initial speed to the remaining distance times its natural frequency.
    final maxSpeed =
        (to - from).abs() * _landingSpring.damping / (2 * _landingSpring.mass);
    return ScrollSpringSimulation(
      _landingSpring,
      reduceMotion ? to : from,
      to,
      reduceMotion ? 0 : velocity.clamp(-maxSpeed, maxSpeed),
      tolerance: toleranceFor(position),
    );
  }

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // Evicted cards keep their absolute page numbers.
    final floor = first * position.viewportDimension;
    if (first > 0 && value < floor && value < position.pixels) {
      return value - (position.pixels < floor ? position.pixels : floor);
    }
    return super.applyBoundaryConditions(position, value);
  }
}
