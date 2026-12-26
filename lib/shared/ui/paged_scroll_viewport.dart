import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/presentation/workspace_activity.dart';
import '../../core/presentation/television_grid_focus.dart';
import '../../core/presentation/television_scope.dart';
import 'scroll_floating_actions.dart';
import 'scroll_collapsing_header.dart';

/// Checks pagination after layout as well as when scrolling toward the end.
/// Keep a distinct key and PageStorageKey for each independently retained list.
final class PagedScrollViewport extends StatefulWidget {
  const PagedScrollViewport({
    super.key,
    required this.active,
    required this.canLoadMore,
    required this.contentVersion,
    required this.onLoadMore,
    required this.builder,
    this.onRefresh,
    this.onReactivate,
    this.refreshTooltip = '刷新列表',
    this.keepScrollOffset = true,
  });

  /// Join a scroll-triggered request instead of issuing a second page read.
  static Future<void>? requestMore(BuildContext context) {
    final state = context.findAncestorStateOfType<_PagedScrollViewportState>();
    if (state == null ||
        !state._active ||
        !WorkspaceActivity.isActive(context)) {
      return null;
    }
    state._checkForMore(force: true);
    return state._loading;
  }

  final bool active;
  final bool canLoadMore;
  final Object contentVersion;
  final Future<void> Function() onLoadMore;
  final Widget Function(ScrollController controller) builder;
  final Future<void> Function()? onRefresh;

  /// Recheck a retained list when selected again, without scrolling to the top.
  /// Initial loading belongs to the provider. Back previews aren't selections.
  final Future<void> Function()? onReactivate;
  final String refreshTooltip;

  /// Query replacement can opt out of restoring offsets from a previous list.
  final bool keepScrollOffset;

  @override
  State<PagedScrollViewport> createState() => _PagedScrollViewportState();
}

final class _PagedScrollViewportState extends State<PagedScrollViewport> {
  late final _scrollController = HeaderScrollController(
    keepScrollOffset: widget.keepScrollOffset,
  );
  TelevisionGridController? _television;
  bool _active = false;
  bool? _selected;
  bool _reactivatePending = false;
  bool _checkScheduled = false;
  bool _forceCheck = false;
  Future<void>? _loading;
  bool get _requestPending => _loading != null;
  final _showTop = ValueNotifier(false);
  (Object, double, double)? _lastRequestLayout;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateTopVisibility);
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(PagedScrollViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.contentVersion != widget.contentVersion ||
        oldWidget.canLoadMore != widget.canLoadMore ||
        oldWidget.active != widget.active) {
      _scheduleCheck(
        force:
            oldWidget.canLoadMore != widget.canLoadMore ||
            oldWidget.active != widget.active,
      );
    }
  }

  void _syncActivity(TelevisionGridController? toolbar) {
    final active = widget.active && WorkspaceActivity.isVisible(context);
    final selected = widget.active && WorkspaceActivity.isActive(context);
    if (_selected != selected) {
      _reactivatePending =
          _selected == false && selected && widget.onReactivate != null;
      _selected = selected;
      if (_reactivatePending) _scheduleCheck();
    }
    final tv =
        toolbar != null &&
            selected &&
            TickerMode.valuesOf(context).enabled &&
            ModalRoute.isCurrentOf(context) != false
        ? toolbar
        : null;
    if (_television != tv) {
      _television?.detachViewport(_scrollController);
      _television = tv;
      tv?.attachViewport(_scrollController, _refresh);
    }
    _scrollController.configure(context, active: selected);
    if (active != _active) {
      _active = active;
      if (active) _scheduleCheck(force: true);
    }
  }

  void _scheduleCheck({bool force = false}) {
    _forceCheck = _forceCheck || force;
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      final force = _forceCheck;
      _forceCheck = false;
      if (!mounted) return;
      _updateTopVisibility();
      // Start the first-page read before auto-paging can use an old cursor.
      if (_reactivatePending) {
        _reactivatePending = false;
        if (widget.onReactivate case final refresh?) {
          unawaited(refresh());
          return;
        }
      }
      _checkForMore(force: force);
    }, debugLabel: 'PagedScrollViewport.pagination');
    // Metrics notifications can arrive after the frame has finished; request
    // one frame for this coalesced check rather than polling every frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _updateTopVisibility() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final show = position.pixels > position.minScrollExtent + 0.5;
    if (mounted) _showTop.value = show;
  }

  void _checkForMore({required bool force}) {
    if (!_active ||
        !widget.canLoadMore ||
        _requestPending ||
        !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (!position.hasContentDimensions || position.extentAfter > 600) return;
    final layout = (
      widget.contentVersion,
      position.viewportDimension,
      position.maxScrollExtent,
    );
    // Initial layout and its deferred metrics notification may describe the
    // same content. Only a new layout/state, downward scroll, or activation
    // should attempt another page once that request has completed.
    if (!force && layout == _lastRequestLayout) return;
    _lastRequestLayout = layout;
    _loading = _loadMore();
  }

  Future<void> _loadMore() async {
    try {
      await widget.onLoadMore();
    } finally {
      _loading = null;
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final movingDown = switch (notification) {
      ScrollUpdateNotification(:final scrollDelta) => (scrollDelta ?? 0) > 0,
      OverscrollNotification(:final overscroll) => overscroll > 0,
      _ => false,
    };
    // Most scroll frames cannot request a page. In particular, exhausted and
    // retained lists must not enqueue an extra post-layout check every frame.
    if (movingDown &&
        _active &&
        widget.canLoadMore &&
        !_requestPending &&
        notification.metrics.extentAfter <= 600) {
      _scheduleCheck(force: true);
    }
    return false;
  }

  bool _onMetrics(ScrollMetricsNotification notification) {
    if (notification.depth == 0 &&
        notification.metrics.axis == Axis.vertical &&
        _active &&
        widget.canLoadMore &&
        !_requestPending &&
        notification.metrics.extentAfter <= 600) {
      _scheduleCheck();
    }
    return false;
  }

  Future<void> _refresh() async {
    final refresh = widget.onRefresh;
    if (refresh == null) return;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.position.minScrollExtent);
    }
    await refresh();
  }

  void _toTop() {
    if (!_scrollController.hasClients) return;
    unawaited(
      _scrollController.animateTo(
        _scrollController.position.minScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // A retained list detaches from the TV toolbar while hidden. It must
    // not create a second set of focusable actions when that happens.
    final toolbar = widget.onRefresh != null && TelevisionScope.active(context)
        ? TelevisionGridScope.maybeOf(context)?.controller
        : null;
    _syncActivity(toolbar);
    return Stack(
      children: [
        TickerMode(
          enabled: _active,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onMetrics,
            child: NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: widget.builder(_scrollController),
            ),
          ),
        ),
        if (widget.onRefresh != null && toolbar == null)
          Positioned(
            right: 20,
            bottom: 20,
            child: SafeArea(
              top: false,
              child: ValueListenableBuilder(
                valueListenable: _showTop,
                builder: (context, showTop, _) => ScrollFloatingActions(
                  refreshTooltip: widget.refreshTooltip,
                  onRefresh: _refresh,
                  onToTop: showTop ? _toTop : null,
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _television?.detachViewport(_scrollController);
    _scrollController
      ..removeListener(_updateTopVisibility)
      ..dispose();
    _showTop.dispose();
    super.dispose();
  }
}
