import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/season_card.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/television_browse_card.dart';
import '../../../shared/ui/workspace_link.dart';
import '../domain/home_repository.dart';

/// Compact, horizontally scrollable seasons above a channel's recommendation grid.
final class PgcShelf extends StatelessWidget {
  const PgcShelf({
    super.key,
    required this.title,
    required this.items,
    required this.onOpen,
    this.onViewAll,
    this.header,
    this.emptyText,
  });

  final String title;
  final List<HomeEntry> items;
  final ValueChanged<HomeEntry> onOpen;
  final VoidCallback? onViewAll;
  final Widget? header;
  final String? emptyText;

  static final _scrollBehavior =
      const SmoothScrollBehavior(horizontalMouseWheel: true).copyWith(
        scrollbars: false,
        dragDevices: {
          ...const SmoothScrollBehavior().dragDevices,
          PointerDeviceKind.mouse,
        },
      );

  @override
  Widget build(BuildContext context) {
    final empty = emptyText?.trim() ?? '';
    if (items.isEmpty && empty.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Semantics(
                header: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ),
              if (onViewAll != null)
                TextButton.icon(
                  onPressed: onViewAll,
                  icon: const Icon(Icons.chevron_right, size: 18),
                  iconAlignment: IconAlignment.end,
                  label: const Text('查看全部'),
                ),
            ],
          ),
          if (header case final selector?)
            Padding(padding: const EdgeInsets.only(bottom: 8), child: selector),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                empty,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            LayoutBuilder(builder: _buildPosters),
        ],
      ),
    );
  }

  Widget _buildPosters(BuildContext context, BoxConstraints constraints) {
    final tv = TelevisionScope.active(context);
    final scale = MediaQuery.textScalerOf(context);
    final width =
        (constraints.maxWidth / 3.4).clamp(100.0, 128.0) +
        (scale.scale(14) - 14).clamp(0.0, 14.0) * 2;
    final insets = tv ? TelevisionBrowseCard.contentInsets : EdgeInsets.zero;
    final captionHeight = (scale.scale(14) + scale.scale(12)) * 1.4 + 14;
    return SizedBox(
      height: width * 4 / 3 + captionHeight + insets.vertical,
      child: ScrollConfiguration(
        behavior: _scrollBehavior,
        child: ListView.separated(
          key: PageStorageKey((title, items.first.timelineDay)),
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          itemCount: items.length,
          separatorBuilder: (_, _) =>
              SizedBox(width: constraints.maxWidth < 600 ? 8 : 12),
          itemBuilder: (context, index) {
            final item = items[index];
            return SizedBox(
              key: ValueKey(item.shelfIdentity),
              width: width + insets.horizontal,
              child: _ShelfCard(item: item, onTap: () => onOpen(item)),
            );
          },
        ),
      ),
    );
  }
}

extension on HomeEntry {
  // Several upcoming slots for the same season can lack an episode ID.
  Object get shelfIdentity =>
      timelineDay == null ? id : (id, timelineDay, subtitle);

  String get shelfDetail {
    final watched = progress.trim();
    if (watched.isNotEmpty) return watched;
    final day = timelineDay;
    if (day == null || !subtitle.startsWith('$day ')) return subtitle;
    // The day selector already shows the date. When the time is unknown,
    // the episode number follows the separator immediately.
    final slot = subtitle.substring(day.length + 1);
    return slot.startsWith('· ') ? slot.substring(2) : slot;
  }
}

final class _ShelfCard extends StatelessWidget {
  const _ShelfCard({required this.item, required this.onTap});

  final HomeEntry item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = item.shelfDetail;
    final card = Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, onTap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SeasonPoster(coverUrl: item.coverUrl, badges: item.badges),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
              child: Text(
                item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (!TelevisionScope.active(context)) return card;
    return TelevisionBrowseCard(
      identity: item.shelfIdentity,
      label: [
        item.title,
        detail,
        ...item.badges,
      ].where((s) => s.isNotEmpty).join('，'),
      onOpen: onTap,
      child: card,
    );
  }
}
