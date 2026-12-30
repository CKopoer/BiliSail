import 'package:material_ui/material_ui.dart';

import '../domain/app_settings.dart';

class HomeTabSettings extends StatelessWidget {
  const HomeTabSettings({
    super.key,
    required this.hidden,
    required this.onChanged,
  });

  final Set<HomeTab> hidden;
  final void Function(HomeTab tab, bool visible) onChanged;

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
