import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_dialog.dart';
import '../domain/app_settings.dart';

class HomeTabSettings extends StatelessWidget {
  const HomeTabSettings({
    super.key,
    required this.hidden,
    required this.onChanged,
    required this.order,
    required this.onReorder,
  });

  final Set<HomeTab> hidden;
  final void Function(HomeTab tab, bool visible) onChanged;
  final HomeTabOrder order;
  final ValueChanged<HomeTabOrders> onReorder;

  Future<void> _editOrder(BuildContext context) async {
    final compact =
        !TelevisionScope.active(context) &&
        WindowSizePolicy.compactLayout(
          mobile: WindowSizePolicy.isMobile(Theme.of(context).platform),
          displaySize: WindowSizePolicy.displaySize(View.of(context)),
          availableWidth:
              MediaQuery.sizeOf(context).width -
              MediaQuery.paddingOf(context).horizontal,
        );
    final result = await showAppDialog<HomeTabOrders>(
      context: context,
      builder: (_) => _OrderDialog(order, hidden, compact),
    );
    if (context.mounted && result != null && result.isNotEmpty) {
      onReorder(result);
    }
  }

  Widget _options(List<HomeTab> tabs) => Wrap(
    spacing: 8,
    children: [
      for (final tab in tabs)
        FilterChip(
          key: ValueKey('home-tab-${tab.name}'),
          label: Text(tab.label),
          selected: !hidden.contains(tab),
          onSelected: (visible) => onChanged(tab, visible),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('勾选要显示的标签。「推荐」「动态」「我的」始终显示。', style: hint),
        OutlinedButton.icon(
          key: const ValueKey('home-tab-order'),
          icon: const Icon(Icons.reorder),
          label: const Text('调整标签顺序'),
          onPressed: () => _editOrder(context),
        ),
        const SizedBox(height: 12),
        const Text('首页频道'),
        _options(HomeTab.channels),
        Text('窄屏时「直播」在首页顶部，宽屏时在侧边栏或底栏。', style: hint),
        const SizedBox(height: 12),
        const Text('其他导航入口'),
        _options(HomeTab.navigation),
        Text('「视频动态」在动态页顶部。隐藏「设置」入口后，仍可从「我的」打开设置。', style: hint),
      ],
    );
  }
}

class _OrderDialog extends StatefulWidget {
  const _OrderDialog(this.order, this.hidden, this.compact);

  final HomeTabOrder order;
  final Set<HomeTab> hidden;
  final bool compact;

  @override
  State<_OrderDialog> createState() => _OrderDialogState();
}

class _OrderDialogState extends State<_OrderDialog> {
  final HomeTabOrders _changes = {};
  late bool _compact = widget.compact;
  HomeTabBar _bar = HomeTabBar.home;

  HomeTabGroup get _group => (compact: _compact, bar: _bar);

  void _change(List<HomeTab> tabs) => setState(() {
    if (listEquals(tabs, widget.order[_group])) {
      _changes.remove(_group);
    } else {
      _changes[_group] = tabs;
    }
  });

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final tabs = _changes[group] ?? widget.order[group];
    void move(int from, int to) {
      if (group != _group || from == to) return;
      final next = tabs.toList();
      next.insert(to, next.removeAt(from));
      _change(next);
    }

    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      child: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: ReorderableListView.builder(
                key: ValueKey(group),
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                buildDefaultDragHandles: false,
                header: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 18),
                    Text('调整标签顺序', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(
                      '窄屏和宽屏分别保存。拖动左侧手柄，或用箭头调整顺序。',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final compact in [true, false])
                          ChoiceChip(
                            label: Text(compact ? '窄屏' : '宽屏'),
                            selected: _compact == compact,
                            onSelected: (_) =>
                                setState(() => _compact = compact),
                          ),
                      ],
                    ),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final bar in HomeTabBar.values)
                          ChoiceChip(
                            label: Text(bar.label),
                            selected: _bar == bar,
                            onSelected: (_) => setState(() => _bar = bar),
                          ),
                      ],
                    ),
                    const Divider(),
                  ],
                ),
                itemCount: tabs.length,
                onReorderItem: move,
                itemBuilder: (context, index) {
                  final tab = tabs[index];
                  final hidden = widget.hidden.contains(tab);
                  return Row(
                    key: ValueKey(tab),
                    children: [
                      ReorderableDragStartListener(
                        key: ValueKey('home-tab-drag-${tab.name}'),
                        index: index,
                        child: const MouseRegion(
                          cursor: SystemMouseCursors.grab,
                          child: SizedBox.square(
                            dimension: 48,
                            child: Icon(Icons.drag_handle),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          hidden ? '${tab.label}（已隐藏）' : tab.label,
                          style: hidden ? theme.textTheme.bodySmall : null,
                        ),
                      ),
                      IconButton(
                        tooltip: '上移${tab.label}',
                        icon: const Icon(Icons.keyboard_arrow_up),
                        onPressed: index == 0
                            ? null
                            : () => move(index, index - 1),
                      ),
                      IconButton(
                        tooltip: '下移${tab.label}',
                        icon: const Icon(Icons.keyboard_arrow_down),
                        onPressed: index == tabs.length - 1
                            ? null
                            : () => move(index, index + 1),
                      ),
                    ],
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: OverflowBar(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => _change(_bar.defaults(_compact)),
                    child: const Text('重置本组'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, _changes),
                    child: const Text('确定'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
