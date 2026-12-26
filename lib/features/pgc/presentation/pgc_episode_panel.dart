import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';

import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/scroll_boundary_handoff.dart';
import '../../../shared/ui/video_card.dart' show durationLabel;
import '../domain/pgc_repository.dart';

/// A bounded episode viewport keeps long seasons cheap to lay out.
final class PgcEpisodePanel extends StatefulWidget {
  const PgcEpisodePanel({
    super.key,
    required this.season,
    required this.selected,
    required this.onSelect,
  });

  final PgcSeason season;
  final PgcEpisode? selected;
  final ValueChanged<PgcEpisode> onSelect;

  @override
  State<PgcEpisodePanel> createState() => _PgcEpisodePanelState();
}

final class _PgcEpisodePanelState extends State<PgcEpisodePanel> {
  static const _listRowHeight = 44.0;
  static const _gridRowHeight = 62.0;

  final ScrollController _scroll = ScrollController();
  final ScrollController _groupScroll = ScrollController();
  final _episodeScope = FocusScopeNode(
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
    directionalTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
  late String _group;
  bool _descending = false;
  bool _grid = false;
  bool _focusSelected = true;
  bool _scrollToStart = false;
  final _groupHovered = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _group = pgcEpisodeSection(widget.selected);
  }

  @override
  void didUpdateWidget(covariant PgcEpisodePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.season, widget.season) ||
        oldWidget.selected?.id != widget.selected?.id) {
      _group = pgcEpisodeSection(widget.selected);
      _focusSelected = true;
    }
  }

  @override
  void dispose() {
    _episodeScope.dispose();
    _scroll.dispose();
    _groupScroll.dispose();
    _groupHovered.dispose();
    super.dispose();
  }

  void _queueScroll(
    int selectedIndex,
    double listRowHeight,
    double gridRowHeight,
  ) {
    if (!_focusSelected && !_scrollToStart) return;
    final focusSelected = _focusSelected;
    _focusSelected = false;
    _scrollToStart = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final row = _grid ? selectedIndex ~/ 3 : selectedIndex;
      final rowHeight = _grid ? gridRowHeight + 5 : listRowHeight;
      final target = focusSelected && selectedIndex >= 0
          ? row * rowHeight - (position.viewportDimension - rowHeight) / 2
          : 0.0;
      _scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final scaler = MediaQuery.textScalerOf(context);
    final television = TelevisionScope.active(context);
    final listRowHeight = math.max(
      television ? 48.0 : _listRowHeight,
      scaler.scale(_listRowHeight),
    );
    final gridRowHeight = math.max(
      _gridRowHeight,
      scaler.scale(_gridRowHeight),
    );
    final groupHeight = math.max(television ? 54.0 : 42.0, scaler.scale(42));
    final groups = widget.season.episodeGroups;
    if (groups.isNotEmpty && !groups.containsKey(_group)) {
      _group = groups.keys.first;
    }
    final episodes = groups[_group] ?? const <PgcEpisode>[];
    final originalIndex = pgcEpisodeSection(widget.selected) == _group
        ? widget.season.episodeGroupPosition(
            widget.selected?.id,
            section: _group,
          )
        : -1;
    final selectedIndex = originalIndex < 0 || !_descending
        ? originalIndex
        : episodes.length - 1 - originalIndex;
    PgcEpisode displayedEpisode(int index) =>
        episodes[_descending ? episodes.length - 1 - index : index];
    _queueScroll(selectedIndex, listRowHeight, gridRowHeight);
    final currentIndex = widget.season.episodePosition(widget.selected?.id);
    final panel = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${widget.season.course ? '课程目录' : '选集'} (${currentIndex < 0 ? 0 : currentIndex + 1}/${widget.season.episodes.length})',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  key: const ValueKey('pgc-episode-view'),
                  tooltip: _grid ? '切换为列表' : '切换为网格',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _grid = !_grid;
                    _focusSelected = true;
                  }),
                  icon: Icon(
                    _grid ? Icons.view_list : Icons.grid_view,
                    size: 19,
                  ),
                ),
                IconButton(
                  key: const ValueKey('pgc-episode-order'),
                  tooltip: _descending ? '切换为正序' : '切换为倒序',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() {
                    _descending = !_descending;
                    _focusSelected = true;
                  }),
                  icon: Icon(
                    _descending ? Icons.arrow_upward : Icons.arrow_downward,
                    size: 19,
                  ),
                ),
              ],
            ),
            if (groups.isNotEmpty) ...[
              SizedBox(
                height: groupHeight,
                child: MouseRegion(
                  key: const ValueKey('pgc-section-tabs'),
                  onEnter: (_) => _groupHovered.value = true,
                  onExit: (_) => _groupHovered.value = false,
                  child: ScrollConfiguration(
                    behavior: const SmoothScrollBehavior(
                      horizontalMouseWheel: true,
                    ).copyWith(scrollbars: false),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _groupHovered,
                      builder: (context, hovered, child) => Scrollbar(
                        key: const ValueKey('pgc-section-scrollbar'),
                        controller: _groupScroll,
                        thumbVisibility: hovered,
                        interactive: true,
                        thickness: 3,
                        radius: const Radius.circular(2),
                        scrollbarOrientation: ScrollbarOrientation.bottom,
                        child: child!,
                      ),
                      child: ListView(
                        key: const ValueKey('pgc-section-list'),
                        controller: _groupScroll,
                        primary: false,
                        padding: const EdgeInsets.only(bottom: 6),
                        scrollDirection: Axis.horizontal,
                        children: [
                          for (final entry in groups.entries)
                            TextButton(
                              key: ValueKey('pgc-section-${entry.key}'),
                              onPressed: () => setState(() {
                                _group = entry.key;
                                _scrollToStart = true;
                                _focusSelected = false;
                              }),
                              style: TextButton.styleFrom(
                                foregroundColor: _group == entry.key
                                    ? colors.primary
                                    : colors.onSurface,
                              ),
                              child: Text(entry.key),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 232,
                child: ScrollBoundaryHandoff(
                  child: _grid
                      ? GridView.builder(
                          key: const ValueKey('pgc-episode-grid'),
                          padding: EdgeInsets.zero,
                          controller: _scroll,
                          itemCount: episodes.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                mainAxisExtent: gridRowHeight,
                                crossAxisSpacing: 5,
                                mainAxisSpacing: 5,
                              ),
                          itemBuilder: (context, index) => _tile(
                            context,
                            displayedEpisode(index),
                            grid: true,
                          ),
                        )
                      : ListView.builder(
                          key: const ValueKey('pgc-episode-list'),
                          padding: EdgeInsets.zero,
                          controller: _scroll,
                          itemExtent: listRowHeight,
                          itemCount: episodes.length,
                          itemBuilder: (context, index) => _tile(
                            context,
                            displayedEpisode(index),
                            grid: false,
                          ),
                        ),
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text(widget.season.course ? '暂无课时' : '暂无剧集'),
              ),
          ],
        ),
      ),
    );
    // Directional traversal prefers the current scrollable. Let the section
    // buttons reach the inner list before looking for related seasons below.
    return television
        ? FocusScope(node: _episodeScope, skipTraversal: true, child: panel)
        : panel;
  }

  Widget _tile(BuildContext context, PgcEpisode episode, {required bool grid}) {
    final colors = Theme.of(context).colorScheme;
    final selected = episode.id == widget.selected?.id;
    final duration = episode.duration;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? colors.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          key: ValueKey('pgc-episode-${episode.episodeId}'),
          borderRadius: BorderRadius.circular(4),
          onTap: () => widget.onSelect(episode),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: grid ? 5 : 7),
            child: Row(
              children: [
                if (!episode.playable) ...[
                  const Icon(Icons.lock_outline, size: 14),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    episode.displayTitle,
                    maxLines: grid ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: selected ? colors.primary : colors.onSurface,
                      fontWeight: selected
                          ? FontWeight.w700
                          : FontWeight.normal,
                    ),
                  ),
                ),
                if (!grid && widget.season.course && duration != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    durationLabel(duration),
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
                if (!grid && episode.badge?.isNotEmpty == true) ...[
                  const SizedBox(width: 5),
                  Text(
                    episode.badge ?? '',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
