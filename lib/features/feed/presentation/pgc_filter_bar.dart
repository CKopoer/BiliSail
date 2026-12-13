import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/content_section_tabs.dart';
import '../domain/pgc_filter.dart';

final class PgcFilterBar extends StatefulWidget {
  const PgcFilterBar({
    super.key,
    required this.groups,
    required this.selection,
    required this.onChanged,
  });

  final List<PgcFilterGroup> groups;
  final Map<String, String> selection;
  final ValueChanged<Map<String, String>> onChanged;

  @override
  State<PgcFilterBar> createState() => _PgcFilterBarState();
}

final class _PgcFilterBarState extends State<PgcFilterBar> {
  bool _expanded = false;

  Widget _toggle(BuildContext context, int count, {required bool compact}) {
    final colors = Theme.of(context).colorScheme;
    final foreground = count > 0 || _expanded
        ? colors.primary
        : colors.onSurfaceVariant;
    void toggle() => setState(() => _expanded = !_expanded);

    return Semantics(
      key: const ValueKey('pgc-filter-toggle'),
      expanded: _expanded,
      child: compact
          ? IconButton(
              tooltip: _expanded ? '收起筛选' : '展开筛选',
              onPressed: toggle,
              color: foreground,
              icon: Badge(
                isLabelVisible: count > 0,
                label: Text('$count'),
                backgroundColor: colors.primaryContainer,
                textColor: colors.onPrimaryContainer,
                child: const Icon(Icons.tune_rounded),
              ),
            )
          : TextButton.icon(
              onPressed: toggle,
              style: TextButton.styleFrom(
                foregroundColor: foreground,
                backgroundColor: colors.surfaceContainerLow,
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              iconAlignment: IconAlignment.end,
              icon: Icon(
                _expanded ? Icons.expand_less : Icons.expand_more,
                size: 18,
              ),
              label: Text(count == 0 ? '筛选' : '筛选 $count'),
            ),
    );
  }

  Widget _tabs(PgcFilterGroup group) {
    final selection = widget.selection;
    final current = group.selectedValue(selection);
    final arrow = selection['sort'] == '1' ? '↑' : '↓';
    return ContentSectionTabs<String>(
      key: ValueKey(group.field),
      itemKey: (value) => ValueKey('pgc-filter-${group.field}-$value'),
      entries: [
        for (final option in group.options)
          (
            option.value,
            option.value == current && group.reversibleOrders.contains(current)
                ? '${option.name} $arrow'
                : option.name,
          ),
      ],
      value: current,
      onSelected: (value) {
        final next = group.select(selection, value);
        if (next != null) widget.onChanged(next);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final groups = widget.groups.where((group) => group.options.isNotEmpty);
    final order = groups.where((group) => group.isOrder).firstOrNull;
    final filters = groups.where((group) => !group.isOrder).toList();
    if (order == null && filters.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = filters
        .where((group) => widget.selection.containsKey(group.field))
        .length;
    final labelSize = MediaQuery.textScalerOf(context).scale(13);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              Expanded(
                child: order == null ? const SizedBox.shrink() : _tabs(order),
              ),
              if (filters.isNotEmpty)
                _toggle(
                  context,
                  count,
                  compact: constraints.maxWidth < 140 + 10 * labelSize,
                ),
              if (widget.selection.isNotEmpty)
                IconButton(
                  tooltip: '重置筛选',
                  onPressed: () => widget.onChanged(const {}),
                  icon: const Icon(Icons.restart_alt_rounded, size: 20),
                ),
              const SizedBox(width: 12),
            ],
          ),
        ),
        if (_expanded)
          for (final group in filters)
            Row(
              key: ValueKey(group.field),
              children: [
                const SizedBox(width: 24),
                SizedBox(
                  width: labelSize * 2.5,
                  child: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                ),
                Expanded(child: _tabs(group)),
              ],
            ),
      ],
    );
  }
}
