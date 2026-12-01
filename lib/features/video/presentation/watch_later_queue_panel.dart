import '../../../core/presentation/motion_preferences.dart';

import 'package:material_ui/material_ui.dart';

import '../../../domain/video.dart';
import '../../../domain/user.dart';
import '../../../shared/ui/horizontal_video_card.dart';
import '../../../shared/ui/video_card.dart';
import '../domain/watch_later_queue.dart';

/// The expanded queue occupies the sidebar; its heading remains when folded.
final class WatchLaterQueuePanel extends StatefulWidget {
  const WatchLaterQueuePanel({
    super.key,
    required this.queue,
    required this.current,
    required this.expanded,
    required this.onToggle,
    required this.onSelect,
    this.reversed = false,
    this.onToggleOrder,
    this.onClose,
    this.onOpenUser,
    this.onRemove,
    this.pendingRemovals = const {},
    this.collapsedChild,
    this.onLoadMore,
    this.onLoadPrevious,
    this.loadingMore = false,
    this.loadingPrevious = false,
    this.loadMoreMessage,
    this.loadPreviousMessage,
  });

  final WatchLaterQueue queue;
  final VideoId current;
  final bool expanded;
  final VoidCallback onToggle;
  final ValueChanged<VideoId> onSelect;
  final bool reversed;
  final VoidCallback? onToggleOrder;
  final VoidCallback? onClose;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<WatchLaterQueueItem>? onRemove;
  final Set<String> pendingRemovals;
  final VoidCallback? onLoadMore;
  final bool loadingMore;
  final String? loadMoreMessage;
  final VoidCallback? onLoadPrevious;
  final bool loadingPrevious;
  final String? loadPreviousMessage;

  /// Lazily mount the details on first collapse, then retain their state.
  final Widget? collapsedChild;

  @override
  State<WatchLaterQueuePanel> createState() => _WatchLaterQueuePanelState();
}

final class _WatchLaterQueuePanelState extends State<WatchLaterQueuePanel> {
  final ScrollController _scroll = ScrollController();
  VideoId? _positionedCurrent;
  double? _rowHeight;
  bool _adjustingScroll = false;
  bool get _hasLeading =>
      widget.onLoadPrevious != null ||
      widget.loadingPrevious ||
      widget.loadPreviousMessage != null;

  int _orderedIndex(WatchLaterQueuePanel panel, int index) =>
      panel.reversed && index >= 0
      ? panel.queue.items.length - 1 - index
      : index;

  void _jumpTo(double pixels) {
    _adjustingScroll = true;
    try {
      _scroll.jumpTo(pixels.clamp(0.0, _scroll.position.maxScrollExtent));
    } finally {
      _adjustingScroll = false;
    }
  }

  @override
  void didUpdateWidget(covariant WatchLaterQueuePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.queue.id != widget.queue.id ||
        oldWidget.expanded != widget.expanded ||
        oldWidget.reversed != widget.reversed) {
      _positionedCurrent = null;
    } else if (!identical(oldWidget.queue.items, widget.queue.items) &&
        _scroll.hasClients &&
        _rowHeight != null &&
        oldWidget.queue.items.isNotEmpty) {
      final oldLeading =
          oldWidget.onLoadPrevious != null ||
              oldWidget.loadingPrevious ||
              oldWidget.loadPreviousMessage != null
          ? 1
          : 0;
      final oldIndex = (_scroll.offset / _rowHeight!).floor() - oldLeading;
      final anchorIndex = oldIndex.clamp(0, oldWidget.queue.items.length - 1);
      final anchor =
          oldWidget.queue.items[_orderedIndex(oldWidget, anchorIndex)];
      final newIndex = _orderedIndex(
        widget,
        widget.queue.indexOf(anchor.video.id),
      );
      if (newIndex >= 0) {
        final target =
            _scroll.offset +
            (newIndex - anchorIndex + (_hasLeading ? 1 : 0) - oldLeading) *
                _rowHeight!;
        final items = widget.queue.items;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scroll.hasClients &&
              identical(widget.queue.items, items)) {
            _jumpTo(target);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Size _measureText(
    BuildContext context,
    TextStyle style,
    String text,
    int lines,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: lines,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final index = _orderedIndex(widget, widget.queue.indexOf(widget.current));
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: scheme.surfaceContainerLow,
          child: InkWell(
            onTap: widget.onToggle,
            child: SizedBox(
              height: 48 * textScale.clamp(1, 1.5),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          AnimatedRotation(
                            turns: widget.expanded ? .5 : 0,
                            duration: shouldReduceMotion(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            child: const Icon(
                              Icons.keyboard_arrow_down,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              widget.queue.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.equalizer,
                            size: 15,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            index < 0
                                ? '${widget.queue.items.length} 项'
                                : '${widget.queue.offset + index + 1}/${widget.queue.offset + widget.queue.items.length}${widget.queue.hasPrevious || widget.queue.hasMore || widget.queue.truncated ? '+' : ''}',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onToggleOrder != null)
                      IconButton(
                        tooltip: widget.reversed ? '顺序播放' : '倒序播放',
                        isSelected: widget.reversed,
                        onPressed: widget.onToggleOrder,
                        icon: const Icon(Icons.swap_vert, size: 20),
                      ),
                    if (widget.onClose != null) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: '关闭播放列表',
                        onPressed: widget.onClose,
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.collapsedChild case final Widget details)
          Expanded(
            child: _QueueBodyTransition(
              expanded: widget.expanded,
              queue: _buildList(context, index),
              details: details,
            ),
          )
        else if (widget.expanded)
          Expanded(child: _buildList(context, index)),
      ],
    );
  }

  Widget _buildList(BuildContext context, int index) => LayoutBuilder(
    builder: (context, constraints) {
      final typography = Theme.of(context).textTheme;
      final titleHeight = _measureText(
        context,
        HorizontalVideoCard.titleStyleOf(context) ?? const TextStyle(),
        '汉字Ag\n汉字Ag',
        2,
      ).height;
      final authorHeight = _measureText(
        context,
        typography.bodySmall ?? const TextStyle(),
        '汉字Ag',
        1,
      ).height;
      final countStyle = typography.bodySmall ?? const TextStyle();
      final countHeight = _measureText(
        context,
        countStyle,
        '9999.9万',
        1,
      ).height.clamp(16.0, double.infinity);
      final hasRemoval = widget.queue.isWatchLater && widget.onRemove != null;
      final removeLabel = _measureText(
        context,
        countStyle.copyWith(fontSize: 12),
        '删除',
        1,
      );
      final statsWidth =
          constraints.maxWidth -
          40 -
          HorizontalVideoCard.coverSize.width -
          HorizontalVideoCard.coverSpacing -
          (hasRemoval ? removeLabel.width + 34 : 0);
      final countWidths = <String, double>{};
      double countWidth(int? value, String text) {
        final label = compactCountLabel(value, text);
        return countWidths.putIfAbsent(
          label,
          () => _measureText(context, countStyle, label, 1).width + 21,
        );
      }

      // Keep one fixed extent for paging anchors, including rows whose counts
      // wrap beside the removal action. Reuse measurements for repeated labels.
      final wraps = widget.queue.items.any(
        (item) =>
            countWidth(item.video.playCount, item.playCountText) +
                countWidth(item.video.danmakuCount, item.danmakuCountText) +
                8 >
            statsWidth,
      );
      final statsHeight = wraps ? countHeight * 2 + 3 : countHeight;
      final footerHeight = hasRemoval
          ? statsHeight.clamp(
              removeLabel.height.clamp(28.0, double.infinity),
              double.infinity,
            )
          : statsHeight;
      final rowHeight =
          HorizontalVideoCard.coverSize.height.clamp(
            titleHeight + 6 + authorHeight + footerHeight,
            double.infinity,
          ) +
          20;
      _rowHeight = rowHeight;
      if (_positionedCurrent != widget.current) {
        _positionedCurrent = widget.current;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scroll.hasClients || index < 0) return;
          final start = (index + (_hasLeading ? 1 : 0)) * rowHeight;
          final end = start + rowHeight;
          final visibleStart = _scroll.offset;
          final visibleEnd = visibleStart + _scroll.position.viewportDimension;
          if (start < visibleStart || end > visibleEnd) {
            _jumpTo(start);
          }
        });
      }
      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 && !_adjustingScroll) {
            final delta = switch (notification) {
              ScrollUpdateNotification(:final scrollDelta) => scrollDelta ?? 0,
              OverscrollNotification(:final overscroll) => overscroll,
              _ => 0.0,
            };
            if (delta > 0 &&
                notification.metrics.extentAfter < 300 &&
                !widget.loadingMore &&
                !widget.loadingPrevious &&
                widget.loadMoreMessage == null) {
              widget.onLoadMore?.call();
            }
            if (delta < 0 &&
                notification.metrics.extentBefore < 300 &&
                !widget.loadingMore &&
                !widget.loadingPrevious &&
                widget.loadPreviousMessage == null) {
              widget.onLoadPrevious?.call();
            }
          }
          return false;
        },
        child: ListView.builder(
          key: const ValueKey('watch-later-queue-list'),
          controller: _scroll,
          itemExtent: rowHeight,
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount:
              (_hasLeading ? 1 : 0) +
              widget.queue.items.length +
              (widget.onLoadMore == null &&
                      !widget.loadingMore &&
                      widget.loadMoreMessage == null
                  ? 0
                  : 1),
          itemBuilder: (context, itemIndex) {
            final contentIndex = itemIndex - (_hasLeading ? 1 : 0);
            if (contentIndex < 0) return _edge(previous: true);
            if (contentIndex == widget.queue.items.length) {
              return _edge(previous: false);
            }
            final item =
                widget.queue.items[_orderedIndex(widget, contentIndex)];
            return _QueueRow(
              key: ValueKey(item.removalId),
              item: item,
              selected: contentIndex == index,
              onOpenUser: widget.onOpenUser,
              showWatchLaterActions: !widget.queue.isWatchLater,
              onTap: () => widget.onSelect(item.video.id),
              onRemove: contentIndex == index || widget.onRemove == null
                  ? null
                  : () => widget.onRemove?.call(item),
              removing: widget.pendingRemovals.contains(item.removalId),
            );
          },
        ),
      );
    },
  );

  Widget _edge({required bool previous}) {
    final loading = previous ? widget.loadingPrevious : widget.loadingMore;
    final message = previous
        ? widget.loadPreviousMessage
        : widget.loadMoreMessage;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: loading
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (message != null)
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  TextButton(
                    onPressed: previous
                        ? widget.onLoadPrevious
                        : widget.onLoadMore,
                    child: Text(
                      message != null
                          ? '重试'
                          : previous
                          ? '加载之前的视频'
                          : widget.queue.favoriteTitle == null
                          ? '加载更多投稿'
                          : '加载更多视频',
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

final class _QueueBodyTransition extends StatefulWidget {
  const _QueueBodyTransition({
    required this.expanded,
    required this.queue,
    required this.details,
  });

  final bool expanded;
  final Widget queue, details;

  @override
  State<_QueueBodyTransition> createState() => _QueueBodyTransitionState();
}

final class _QueueBodyTransitionState extends State<_QueueBodyTransition>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    value: widget.expanded ? 1 : 0,
  )..addStatusListener(_settled);
  late final _opacity = _controller.drive(
    CurveTween(curve: Curves.easeOutCubic),
  );
  late final _offset = _opacity.drive(
    Tween(begin: const Offset(0, -.04), end: Offset.zero),
  );
  late bool _detailsVisited = !widget.expanded;

  void _settled(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      setState(() {});
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = shouldReduceMotion(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
  }

  @override
  void didUpdateWidget(covariant _QueueBodyTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.expanded) _detailsVisited = true;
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
  Widget build(BuildContext context) => ClipRect(
    child: Stack(
      fit: StackFit.expand,
      children: [
        // Offstage retains the providers and scroll state after first viewing.
        // Fade/slide only update painting; the fixed viewport never resizes.
        Offstage(
          offstage: widget.expanded && !_controller.isAnimating,
          child: IgnorePointer(
            ignoring: widget.expanded,
            child: ExcludeFocus(
              excluding: widget.expanded,
              child: ExcludeSemantics(
                excluding: widget.expanded,
                child: TickerMode(
                  enabled: !widget.expanded,
                  child: FadeTransition(
                    opacity: ReverseAnimation(_opacity),
                    child: RepaintBoundary(
                      child: _detailsVisited
                          ? widget.details
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // Release list rows and image leases once the exit animation completes.
        if (widget.expanded || _controller.isAnimating)
          IgnorePointer(
            ignoring: !widget.expanded,
            child: ExcludeFocus(
              excluding: !widget.expanded,
              child: ExcludeSemantics(
                excluding: !widget.expanded,
                child: FadeTransition(
                  opacity: _opacity,
                  child: SlideTransition(
                    position: _offset,
                    child: RepaintBoundary(child: widget.queue),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

final class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
    required this.onRemove,
    required this.removing,
    required this.showWatchLaterActions,
    this.onOpenUser,
  });

  final WatchLaterQueueItem item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final bool removing, showWatchLaterActions;
  final ValueChanged<UserId>? onOpenUser;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: .10)
          : Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: HorizontalVideoCard(
          key: ValueKey('watch-later-queue-${item.video.id.value}'),
          video: item.video,
          selected: selected,
          onTap: onTap,
          onOpenUser: onOpenUser,
          showWatchLaterActions: showWatchLaterActions,
          playCountText: item.playCountText,
          danmakuCountText: item.danmakuCountText,
          trailing: onRemove == null
              ? null
              : TextButton.icon(
                  key: ValueKey(
                    'watch-later-queue-remove-${item.video.id.value}',
                  ),
                  onPressed: removing ? null : onRemove,
                  style: TextButton.styleFrom(
                    foregroundColor: scheme.onSurfaceVariant,
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(fontSize: 12),
                  ),
                  icon: removing
                      ? const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_outline, size: 14),
                  label: const Text('删除'),
                ),
        ),
      ),
    );
  }
}
