import '../../../core/presentation/motion_preferences.dart';

import 'package:material_ui/material_ui.dart';

import '../../../domain/video.dart';
import '../../../domain/user.dart';
import '../../../shared/ui/horizontal_video_card.dart';
import '../../../shared/ui/video_card.dart';
import '../domain/video_queue_order.dart';
import '../domain/watch_later_queue.dart';
import 'video_episode_list.dart';

/// The expanded queue occupies the sidebar; its heading remains when folded.
final class WatchLaterQueuePanel extends StatefulWidget {
  const WatchLaterQueuePanel({
    super.key,
    required this.queue,
    required this.current,
    required this.expanded,
    required this.onToggle,
    required this.onSelect,
    this.sequence = VideoQueueSequence.sequential,
    this.currentParts = const [],
    this.currentCid,
    this.onSelectPart,
    this.titlesOnly = false,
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
  final VideoQueueSequence sequence;
  final bool titlesOnly;
  final List<VideoPart> currentParts;
  final String? currentCid;
  final void Function(VideoId, VideoPart)? onSelectPart;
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
  bool get _hasLeading =>
      widget.onLoadPrevious != null ||
      widget.loadingPrevious ||
      widget.loadPreviousMessage != null;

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
    final items = widget.sequence.items(widget.queue);
    final index = items.indexWhere((item) => item.video.id == widget.current);
    if (widget.titlesOnly) return _list(items, index);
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
                        tooltip: switch (widget.sequence.order) {
                          VideoQueueOrder.sequential => '倒序播放',
                          VideoQueueOrder.reversed => '随机播放',
                          VideoQueueOrder.shuffled => '顺序播放',
                        },
                        isSelected:
                            widget.sequence.order != VideoQueueOrder.sequential,
                        onPressed: widget.onToggleOrder,
                        icon: Icon(switch (widget.sequence.order) {
                          VideoQueueOrder.sequential => Icons.arrow_downward,
                          VideoQueueOrder.reversed => Icons.arrow_upward,
                          VideoQueueOrder.shuffled => Icons.shuffle,
                        }, size: 20),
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
              queue: _buildList(context, items, index),
              details: details,
            ),
          )
        else if (widget.expanded)
          Expanded(child: _buildList(context, items, index)),
      ],
    );
  }

  Widget _buildList(
    BuildContext context,
    List<WatchLaterQueueItem> items,
    int index,
  ) => LayoutBuilder(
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
            titleHeight.clamp(32.0, double.infinity) +
                6 +
                authorHeight +
                footerHeight,
            double.infinity,
          ) +
          20;
      return _list(items, index, rowHeight: rowHeight);
    },
  );

  Widget _list(
    List<WatchLaterQueueItem> items,
    int index, {
    double? rowHeight,
  }) {
    final profileSource = widget.queue.profileSource;
    return VideoEpisodeList(
      key: ValueKey((widget.queue.id, widget.sequence.order)),
      listKey: ValueKey(
        widget.titlesOnly ? 'player-queue-list' : 'watch-later-queue-list',
      ),
      current: widget.current,
      cid: widget.currentCid,
      // The space submissions list can omit the part count for every video.
      allowUnknownPartExpansion:
          profileSource == null || profileSource.folderId != null,
      items: [
        for (final item in items)
          (
            id: item.video.id,
            title: item.video.title,
            parts: item.video.id == widget.current
                ? widget.currentParts
                : const <VideoPart>[],
            partCount: widget.onSelectPart == null ? 1 : item.video.partCount,
          ),
      ],
      onSelect: (id, part) {
        if (part != null) {
          widget.onSelectPart?.call(id, part);
        } else {
          widget.onSelect(id);
        }
      },
      leading: _hasLeading ? _edge(previous: true) : null,
      trailing:
          widget.onLoadMore != null ||
              widget.loadingMore ||
              widget.loadMoreMessage != null
          ? _edge(previous: false)
          : null,
      onScroll: (event) {
        if (widget.loadingMore || widget.loadingPrevious) return;
        final delta = switch (event) {
          ScrollUpdateNotification(:final scrollDelta) => scrollDelta ?? 0,
          OverscrollNotification(:final overscroll) => overscroll,
          _ => 0.0,
        };
        if (delta > 0 &&
            event.metrics.extentAfter < 300 &&
            widget.loadMoreMessage == null) {
          widget.onLoadMore?.call();
        }
        if (delta < 0 &&
            event.metrics.extentBefore < 300 &&
            widget.loadPreviousMessage == null) {
          widget.onLoadPrevious?.call();
        }
      },
      headerHeight: rowHeight,
      headerBuilder: widget.titlesOnly
          ? null
          : (contentIndex, expandButton, partCount) {
              final item = items[contentIndex];
              return _QueueRow(
                key: ValueKey(item.removalId),
                item: item,
                expandButton: expandButton,
                partCount: partCount,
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
    );
  }

  Widget _edge({required bool previous}) {
    final loading = previous ? widget.loadingPrevious : widget.loadingMore;
    final message = previous
        ? widget.loadPreviousMessage
        : widget.loadMoreMessage;
    if (widget.titlesOnly) {
      return TextButton(
        onPressed: loading
            ? null
            : previous
            ? widget.onLoadPrevious
            : widget.onLoadMore,
        child: Text(
          loading
              ? '加载中…'
              : message != null
              ? '加载失败，点击重试'
              : previous
              ? '加载之前的视频'
              : '加载更多视频',
        ),
      );
    }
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
    this.expandButton,
    this.partCount,
    this.onOpenUser,
  });

  final WatchLaterQueueItem item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final bool removing, showWatchLaterActions;
  final Widget? expandButton;
  final int? partCount;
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
          titleTrailing: expandButton,
          partCount: partCount,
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
