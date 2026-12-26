import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/user.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/full_text_tooltip.dart';
import '../../../shared/ui/network_avatar.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../application/dynamic_authors_controller.dart';
import '../application/home_controller.dart';
import '../domain/dynamic_author.dart';

part 'television_dynamic_toolbar.dart';

/// Lives outside the channel pager so its selection and scroll positions do not
/// belong to either the rich dynamic feed or the video-only feed.
final class DynamicFeedLayout extends ConsumerStatefulWidget {
  const DynamicFeedLayout({
    super.key,
    required this.visible,
    required this.isSignedIn,
    required this.child,
  });

  final bool visible;
  final bool isSignedIn;
  final Widget child;

  @override
  ConsumerState<DynamicFeedLayout> createState() => _DynamicFeedLayoutState();
}

final class _DynamicFeedLayoutState extends ConsumerState<DynamicFeedLayout> {
  bool _visited = false;

  @override
  Widget build(BuildContext context) {
    final repository = widget.isSignedIn && (widget.visible || _visited)
        ? ref.watch(homeRepositoryProvider)
        : null;
    final supported = widget.isSignedIn && repository is HomeDynamicRepository;
    if (!supported) _visited = false;
    if (supported && widget.visible) _visited = true;
    final scope = repository?.accountScope ?? 'guest';
    final state = _visited ? ref.watch(dynamicAuthorsProvider(scope)) : null;
    // TV places the selector in each channel's toolbar. Keep the shared
    // provider alive across channel changes without reserving another row.
    if (TelevisionScope.active(context)) return widget.child;
    final controller = state == null
        ? null
        : ref.read(dynamicAuthorsProvider(scope).notifier);
    final visible = supported && widget.visible;
    final active = visible && WorkspaceActivity.isActive(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Leave at least 600 logical pixels for the existing feed/grid. Large
        // system text needs more room before introducing a second column.
        final wide =
            constraints.maxWidth >=
            880 + (MediaQuery.textScalerOf(context).scale(14) - 14) * 8;
        final height = 72 + MediaQuery.textScalerOf(context).scale(12) * 1.4;
        return Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: wide ? (visible ? 224 : 0) : null,
              height: wide ? null : (visible ? height : 0),
              child: TickerMode(
                enabled: active,
                child: ExcludeFocus(
                  excluding: !active,
                  child: Offstage(
                    offstage: !visible,
                    child: state == null || controller == null
                        ? const SizedBox.shrink()
                        : DynamicAuthorFilter(
                            key: ValueKey(scope),
                            wide: wide,
                            state: state,
                            onSourceChanged: controller.setSource,
                            onSelected: controller.select,
                            onRefresh: controller.refresh,
                            onLoadMore: controller.loadMore,
                          ),
                  ),
                ),
              ),
            ),
            Expanded(child: widget.child),
          ],
        );
      },
    );
  }
}

final class DynamicAuthorFilter extends StatefulWidget {
  const DynamicAuthorFilter({
    super.key,
    required this.wide,
    required this.state,
    required this.onSourceChanged,
    required this.onSelected,
    required this.onRefresh,
    required this.onLoadMore,
    this.television = false,
  });

  final bool wide;
  final DynamicAuthorsState state;
  final ValueChanged<DynamicAuthorSource> onSourceChanged;
  final ValueChanged<UserId?> onSelected;
  final VoidCallback onRefresh;
  final VoidCallback onLoadMore;
  final bool television;

  @override
  State<DynamicAuthorFilter> createState() => _DynamicAuthorFilterState();
}

final class _DynamicAuthorFilterState extends State<DynamicAuthorFilter> {
  final _horizontal = ScrollController();
  late final _vertical = ScrollController(
    initialScrollOffset: widget.television && widget.state.selected != null
        ? (widget.state.items.indexWhere(
                    (a) => a.id == widget.state.selected?.id,
                  ) +
                  1) *
              56.0
        : 0,
  );
  final _storage = PageStorageBucket();

  // Fit whole choices between the edge and the fixed source switch at rest.
  double _choiceWidth(BuildContext context, double width) {
    final available = width - 16;
    final target = 50 + MediaQuery.textScalerOf(context).scale(12) * 2;
    final count = (available / target).round();
    return count < 2 ? target : (available / count).clamp(60.0, target * 1.2);
  }

  Widget _buildList(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final state = widget.state;
    final selected = state.selected;
    final items =
        selected != null && !state.items.any((item) => item.id == selected.id)
        ? [selected, ...state.items]
        : state.items;
    final controller = widget.wide ? _vertical : _horizontal;
    return ScrollConfiguration(
      behavior: SmoothScrollBehavior(horizontalMouseWheel: !widget.wide)
          .copyWith(scrollbars: false),
      child: ListView.builder(
        key: PageStorageKey((widget.wide, state.source)),
        controller: controller,
        primary: false,
        scrollDirection: widget.wide ? Axis.vertical : Axis.horizontal,
        padding: widget.wide
            ? EdgeInsets.fromLTRB(
                12,
                0,
                12,
                12 + MediaQuery.paddingOf(context).bottom,
              )
            : const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemExtent: widget.wide
            ? 56
            : _choiceWidth(context, constraints.maxWidth),
        itemCount: items.length + 2,
        itemBuilder: (context, index) {
          if (index == items.length + 1) {
            const spinner = SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            );
            if (state.loading && !widget.television) {
              return const Center(child: spinner);
            }
            if (state.items.isEmpty && !state.loading && state.error == null) {
              return Center(
                child: TextButton(
                  onPressed: widget.onRefresh,
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  child: Text(
                    state.source == DynamicAuthorSource.recent
                        ? '暂无更新'
                        : '暂无关注',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              );
            }
            // Keep the TV focus target mounted while its page is loading.
            return Center(
              child: IconButton(
                tooltip: state.loading
                    ? '正在加载 UP 主'
                    : state.error != null
                    ? 'UP 主列表加载失败，点击重试'
                    : state.hasMore
                    ? '加载更多 UP 主'
                    : '刷新 UP 主列表',
                onPressed: state.loading
                    ? () {}
                    : state.error != null && state.items.isEmpty ||
                          !state.hasMore
                    ? widget.onRefresh
                    : widget.onLoadMore,
                icon: state.loading
                    ? spinner
                    : Icon(
                        state.error != null
                            ? Icons.refresh
                            : state.hasMore
                            ? Icons.more_horiz
                            : Icons.refresh,
                        color: state.error != null
                            ? colors.error
                            : colors.onSurfaceVariant,
                      ),
              ),
            );
          }
          final author = index == 0 ? null : items[index - 1];
          return _AuthorChoice(
            key: ValueKey('dynamic-author-${author?.id.value ?? 'all'}'),
            author: author,
            television: widget.television,
            wide: widget.wide,
            selected: state.selected?.id == author?.id,
            onTap: () => widget.onSelected(author?.id),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final state = widget.state;
    final controller = widget.wide ? _vertical : _horizontal;
    final switcher = _AuthorSourceSwitch(
      wide: widget.wide,
      selected: state.source,
      onChanged: widget.onSourceChanged,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          right: widget.wide
              ? BorderSide(color: colors.outlineVariant.withValues(alpha: .45))
              : BorderSide.none,
          bottom: widget.wide
              ? BorderSide.none
              : BorderSide(color: colors.outlineVariant.withValues(alpha: .45)),
        ),
      ),
      child: Flex(
        direction: widget.wide ? Axis.vertical : Axis.horizontal,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.wide) switcher,
          Expanded(
            child: PageStorage(
              bucket: _storage,
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (event) {
                  if (state.source == DynamicAuthorSource.following &&
                      state.hasMore &&
                      !state.loading &&
                      state.error == null &&
                      (event.scrollDelta ?? 0) > 0 &&
                      event.metrics.extentAfter < 240 &&
                      TickerMode.valuesOf(context).enabled) {
                    widget.onLoadMore();
                  }
                  return false;
                },
                child: Scrollbar(
                  controller: controller,
                  child: LayoutBuilder(builder: _buildList),
                ),
              ),
            ),
          ),
          if (!widget.wide) switcher,
        ],
      ),
    );
  }

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }
}

final class _AuthorSourceSwitch extends StatelessWidget {
  const _AuthorSourceSwitch({
    required this.wide,
    required this.selected,
    required this.onChanged,
  });

  final bool wide;
  final DynamicAuthorSource selected;
  final ValueChanged<DynamicAuthorSource> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final fontSize = wide ? 13.0 : 12.0;
    final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
    final compact = scaled > (wide ? 21 : 16);

    Widget option(DynamicAuthorSource source, String label, String shortLabel) {
      final active = selected == source;
      return Expanded(
        child: Semantics(
          selected: active,
          child: TextButton(
            key: ValueKey('dynamic-source-${source.name}'),
            onPressed: () => onChanged(source),
            style:
                TextButton.styleFrom(
                  foregroundColor: active
                      ? colors.primary
                      : colors.onSurfaceVariant,
                  backgroundColor: active ? colors.surface : Colors.transparent,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9),
                  ),
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                    fontSize: fontSize,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                  ),
                ).copyWith(
                  side: WidgetStateProperty.resolveWith(
                    (states) => states.contains(WidgetState.focused)
                        ? BorderSide(color: colors.primary, width: 2)
                        : BorderSide.none,
                  ),
                ),
            child: Text(
              compact ? shortLabel : label,
              semanticsLabel: label,
              maxLines: 1,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: wide
          ? const EdgeInsets.fromLTRB(12, 12, 12, 6)
          : const EdgeInsets.fromLTRB(4, 4, 8, 4),
      child: Container(
        width: wide ? null : 76,
        height: wide ? 48 : null,
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(3),
        child: Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            option(DynamicAuthorSource.recent, '最近更新', '最近'),
            option(DynamicAuthorSource.following, '全部关注', '关注'),
          ],
        ),
      ),
    );
  }
}

final class _AuthorChoice extends StatelessWidget {
  const _AuthorChoice({
    super.key,
    required this.author,
    required this.wide,
    required this.selected,
    required this.onTap,
    this.television = false,
    this.dropdown = false,
    this.compact = false,
  });

  final DynamicAuthor? author;
  final bool wide;
  final bool selected;
  final VoidCallback onTap;
  final bool television;
  final bool dropdown;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label =
        author?.name ??
        (television
            ? '全部 UP 主'
            : wide
            ? '全部动态'
            : '全部');
    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? colors.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: author == null
              ? CircleAvatar(
                  radius: 16,
                  backgroundColor: colors.primaryContainer,
                  foregroundColor: colors.onPrimaryContainer,
                  child: const Icon(Icons.dynamic_feed_outlined, size: 19),
                )
              : NetworkAvatar(url: author?.avatarUrl, name: label, radius: 16),
        ),
        if (author?.hasUpdate == true)
          Positioned(
            key: const ValueKey('dynamic-author-update-indicator'),
            top: 2,
            right: 2,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.primary,
                border: Border.all(color: colors.surface, width: 1.5),
              ),
            ),
          ),
      ],
    );
    final name = Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: wide || television ? TextAlign.start : TextAlign.center,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        fontSize: wide || television ? 14 : null,
        height: wide ? 1.25 : null,
        color: colors.onSurface,
        fontWeight: !wide && selected ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    if (television) {
      return Semantics(
        selected: selected,
        child: Tooltip(
          message: dropdown
              ? '筛选 UP 主 · $label'
              : FullTextTooltipScope.enabledOf(context)
              ? label
              : '',
          child: TextButton(
            autofocus: wide && selected,
            style:
                TextButton.styleFrom(
                  backgroundColor: selected || dropdown
                      ? colors.primaryContainer.withValues(alpha: .45)
                      : null,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  minimumSize: const Size(48, 48),
                ).copyWith(
                  side: WidgetStateProperty.resolveWith(
                    (states) => BorderSide(
                      width: 3,
                      color: states.contains(WidgetState.focused)
                          ? colors.primary
                          : Colors.transparent,
                    ),
                  ),
                ),
            onPressed: onTap,
            child: Row(
              children: [
                avatar,
                if (!compact) ...[
                  const SizedBox(width: 4),
                  Expanded(child: name),
                ],
                if (dropdown) const Icon(Icons.expand_more, size: 20),
              ],
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Semantics(
        selected: selected,
        button: true,
        label: label,
        child: FullTextTooltip(
          message: label,
          excludeFromSemantics: true,
          child: Material(
            color: selected
                ? colors.primaryContainer.withValues(alpha: .45)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Padding(
                padding: wide
                    ? const EdgeInsets.symmetric(horizontal: 8)
                    : const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: wide
                    ? Row(
                        children: [
                          avatar,
                          const SizedBox(width: 10),
                          Expanded(child: name),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [avatar, const SizedBox(height: 3), name],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
