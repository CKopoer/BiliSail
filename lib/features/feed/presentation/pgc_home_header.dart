import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/content_section_tabs.dart';
import '../application/home_controller.dart';
import '../domain/home_repository.dart';
import 'pgc_filter_bar.dart';
import 'pgc_shelf.dart';

/// The preview and the full subtab use the same account-scoped home query.
final class PgcHomeShelf extends ConsumerWidget {
  const PgcHomeShelf({
    super.key,
    required this.query,
    required this.onOpen,
    this.onViewAll,
  });

  final HomeQuery query;
  final ValueChanged<HomeEntry> onOpen;
  final ValueChanged<String>? onViewAll;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = homeControllerProvider(query);
    final feed = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final timeline = query.section == '时间表';
    final title = switch (query.section) {
      '时间表' => '追番时间表',
      '我的追剧' => '最近追剧',
      _ => '最近追番',
    };
    return feed.items.when(
      loading: () => const LinearProgressIndicator(),
      error: (_, _) => _Retry(label: title, onRetry: controller.refresh),
      data: (items) {
        final days = feed.timelineDays;
        final date = feed.timelineDay.isNotEmpty
            ? feed.timelineDay
            : days.where((day) => day.isToday).firstOrNull?.date ??
                  days.firstOrNull?.date;
        return PgcShelf(
          title: title,
          onOpen: onOpen,
          onViewAll: onViewAll == null
              ? null
              : () {
                  if (date != null) controller.selectTimelineDay(date);
                  if (!timeline) ref.invalidate(pgcFollowStatusProvider(query));
                  onViewAll?.call(query.section);
                },
          items: timeline && date != null
              ? items
                    .where((item) => item.timelineDay == date)
                    .toList(growable: false)
              : items,
          header: timeline && date != null
              ? PgcDayTabs(
                  days: days,
                  selected: date,
                  onSelected: controller.selectTimelineDay,
                  showAll: false,
                )
              : null,
          emptyText: timeline ? (days.isEmpty ? '暂无排期' : '当天暂无更新') : null,
        );
      },
    );
  }
}

final class PgcDayTabs extends StatelessWidget {
  const PgcDayTabs({
    super.key,
    required this.days,
    required this.selected,
    required this.onSelected,
    this.showAll = true,
  });

  final List<PgcTimelineDay> days;
  final String selected;
  final ValueChanged<String> onSelected;
  final bool showAll;

  String _label(PgcTimelineDay day) {
    if (day.isToday) return '今天 ${day.date}';
    final weekday = day.dayOfWeek;
    if (weekday == null || weekday < 1 || weekday > 7) return day.date;
    return '周${'一二三四五六日'[weekday - 1]} ${day.date}';
  }

  @override
  Widget build(BuildContext context) => ContentSectionTabs<String>(
    centerSelection: true,
    entries: [
      if (showAll) ('', '全部'),
      for (final day in days) (day.date, _label(day)),
    ],
    itemKey: (day) => ValueKey('pgc-day-$day'),
    value: selected,
    onSelected: onSelected,
  );
}

final class PgcHomeFilters extends ConsumerWidget {
  const PgcHomeFilters({
    super.key,
    required this.query,
    required this.selection,
    required this.onChanged,
  });

  final HomeQuery query;
  final Map<String, String> selection;
  final ValueChanged<Map<String, String>> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = pgcFiltersProvider(query);
    return ref
        .watch(provider)
        .when(
          loading: () => const SizedBox(height: 44),
          error: (_, _) =>
              _Retry(label: '筛选条件', onRetry: () => ref.invalidate(provider)),
          data: (groups) => PgcFilterBar(
            groups: groups,
            selection: selection,
            onChanged: onChanged,
          ),
        );
  }
}

final class _Retry extends StatelessWidget {
  const _Retry({required this.label, required this.onRetry});
  final String label;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton.icon(
      onPressed: onRetry,
      icon: const Icon(Icons.refresh, size: 18),
      label: Text('$label加载失败，重试'),
    ),
  );
}
