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
  });

  final Set<HomeTab> hidden;
  final HomeTabOrder order;
  final ValueChanged<HomeTabChanges> onChanged;

  Future<void> _edit(BuildContext context) async {
    final compact =
        !TelevisionScope.active(context) &&
        WindowSizePolicy.compactLayout(
          mobile: WindowSizePolicy.isMobile(Theme.of(context).platform),
          displaySize: WindowSizePolicy.displaySize(View.of(context)),
          availableWidth:
              MediaQuery.sizeOf(context).width -
              MediaQuery.paddingOf(context).horizontal,
        );
    final result = await showAppDialog<HomeTabChanges>(
      context: context,
      builder: (_) => _HomeTabDialog(order, hidden, compact),
    );
    if (context.mounted &&
        result != null &&
        (result.visibility.isNotEmpty || result.orders.isNotEmpty)) {
      onChanged(result);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    key: const ValueKey('home-tab-editor'),
    contentPadding: EdgeInsets.zero,
    title: const Text('标签显示与排序'),
    subtitle: Text(
      hidden.isEmpty
          ? '全部显示'
          : '已隐藏${hidden.map((tab) => tab.label).join('、')}',
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _edit(context),
  );
}

class _HomeTabDialog extends StatefulWidget {
  const _HomeTabDialog(this.order, this.hidden, this.compact);

  final HomeTabOrder order;
  final Set<HomeTab> hidden;
  final bool compact;

  @override
  State<_HomeTabDialog> createState() => _HomeTabDialogState();
}

class _HomeTabDialogState extends State<_HomeTabDialog> {
  final HomeTabChanges _changes = (visibility: {}, orders: {});
  late bool _compact = widget.compact;
  HomeTabBar _bar = HomeTabBar.home;

  HomeTabGroup get _group => (compact: _compact, bar: _bar);

  void _setVisible(HomeTab tab, bool visible) => setState(() {
    final wasVisible = !widget.hidden.contains(tab);
    if (visible == wasVisible) {
      _changes.visibility.remove(tab);
    } else {
      _changes.visibility[tab] = visible;
    }
  });

  void _setOrder(List<HomeTab> tabs) => setState(() {
    if (listEquals(tabs, widget.order[_group])) {
      _changes.orders.remove(_group);
    } else {
      _changes.orders[_group] = tabs;
    }
  });

  Widget _tabRow(
    HomeTab tab,
    int index, {
    required VoidCallback? moveUp,
    required VoidCallback? moveDown,
  }) {
    final optional = HomeTab.optional.contains(tab);
    final visible = _changes.visibility[tab] ?? !widget.hidden.contains(tab);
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
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(tab.label),
              Wrap(
                children: [
                  IconButton(
                    tooltip: '上移${tab.label}',
                    icon: const Icon(Icons.keyboard_arrow_up),
                    onPressed: moveUp,
                  ),
                  IconButton(
                    tooltip: '下移${tab.label}',
                    icon: const Icon(Icons.keyboard_arrow_down),
                    onPressed: moveDown,
                  ),
                ],
              ),
            ],
          ),
        ),
        Semantics(
          label: optional ? '显示${tab.label}' : '${tab.label}始终显示',
          child: Switch(
            key: ValueKey('home-tab-${tab.name}'),
            value: visible,
            onChanged: optional ? (value) => _setVisible(tab, value) : null,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final group = _group;
    final tabs = _changes.orders[group] ?? widget.order[group];
    void move(int from, int to) {
      if (group != _group || from == to) return;
      final next = tabs.toList();
      next.insert(to, next.removeAt(from));
      _setOrder(next);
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
                    Text('首页标签管理', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(
                      '窄屏和宽屏共用显示开关，分别保存顺序。拖动左侧手柄或用箭头移动标签。',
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
                itemBuilder: (context, index) => _tabRow(
                  tabs[index],
                  index,
                  moveUp: index == 0 ? null : () => move(index, index - 1),
                  moveDown: index == tabs.length - 1
                      ? null
                      : () => move(index, index + 1),
                ),
                footer: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(switch (_bar) {
                    HomeTabBar.home => '窄屏时「直播」在首页顶部，宽屏时在侧边栏或底栏。',
                    HomeTabBar.dynamic => '隐藏「视频动态」后，打开动态页时默认显示「动态」。',
                    HomeTabBar.bottom when _compact => '「首页」「动态」「我的」始终显示。',
                    _ => '隐藏「设置」入口后，仍可从「我的」打开设置。',
                  }, style: theme.textTheme.bodySmall),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: OverflowBar(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => _setOrder(_bar.defaults(_compact)),
                    child: const Text('重置顺序'),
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
