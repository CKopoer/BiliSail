import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide SearchController;

import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/content_section_tabs.dart';
import '../../../shared/ui/paging_tab_strip.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../application/search_controller.dart';
import '../domain/search_result.dart';

/// The workspace header and result page share the enclosing tab's controller.
final class SearchCategoryBar extends ConsumerWidget {
  const SearchCategoryBar({super.key, this.integrated = false});
  final bool integrated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (selected, counts) = ref.watch(
      searchControllerProvider.select(
        (state) => (state.category, state.counts),
      ),
    );
    if (TelevisionScope.active(context)) {
      String label(SearchCategory category) {
        final count = counts[category];
        if (count == null) return category.label;
        return '${category.label}  ${count > 99 ? '99+' : count}';
      }

      return ContentSectionTabs<SearchCategory>(
        entries: [
          for (final category in SearchCategory.values)
            (category, label(category)),
        ],
        value: selected,
        itemKey: (category) => ValueKey('search-category-${category.name}'),
        scrollKey: const ValueKey('search-category-strip'),
        onSelected: ref.read(searchControllerProvider.notifier).selectCategory,
      );
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SizedBox(
      height: 58,
      child: ScrollConfiguration(
        behavior: const SmoothScrollBehavior(horizontalMouseWheel: true)
            .copyWith(
              dragDevices: {
                ...const SmoothScrollBehavior().dragDevices,
                PointerDeviceKind.mouse,
              },
            ),
        child: SingleChildScrollView(
          key: const ValueKey('search-category-strip'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: PagingTabStrip(
            tabs: SearchCategory.values,
            value: selected,
            itemKey: (category) => ValueKey('search-category-${category.name}'),
            onSelected: ref
                .read(searchControllerProvider.notifier)
                .selectCategory,
            buttonStyle: TextButton.styleFrom(
              minimumSize: Size(48, integrated ? 36 : 48),
              shape: integrated
                  ? RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(9),
                    )
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              textStyle: theme.textTheme.labelLarge,
            ),
            filledSelection: integrated,
            unselectedColor: colors.onSurfaceVariant,
            labelBuilder: (context, category) => Row(
              spacing: 5,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(category.label),
                if (counts[category] case final total?)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: category == selected
                          ? colors.primaryContainer
                          : colors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      child: Text(
                        total > 99 ? '99+' : '$total',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: category == selected
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
