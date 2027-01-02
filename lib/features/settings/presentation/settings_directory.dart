import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/bili_theme.dart';
import '../domain/settings_category.dart';

const _groups = {
  '界面与浏览': [
    (SettingsCategory.appearance, Icons.palette_outlined, '主题、字体、缩放、应用方向'),
    (SettingsCategory.layout, Icons.web_outlined, '首页标签、导航栏、卡片布局'),
    (
      SettingsCategory.recommendation,
      Icons.grid_view_rounded,
      '推荐来源、游客身份、关键词与带货过滤',
    ),
  ],
  '视频与直播': [
    (SettingsCategory.playback, Icons.play_circle_outline, '自动播放、连播、倍速、续播'),
    (SettingsCategory.quality, Icons.high_quality_outlined, '清晰度、编解码、音质、音量'),
    (SettingsCategory.controls, Icons.fullscreen_rounded, '控件、手势、播放页布局'),
    (SettingsCategory.danmaku, Icons.subtitles_outlined, '显示样式、密度、屏蔽、字幕'),
    (SettingsCategory.sponsorBlock, Icons.skip_next_outlined, '跳过方式、服务器、片段类别'),
  ],
  '系统与工具': [
    (SettingsCategory.shortcuts, Icons.keyboard_outlined, '键位绑定、长按、滚动动画'),
    (SettingsCategory.cache, Icons.storage_outlined, 'CDN 线路、播放缓存、图片缓存'),
    (SettingsCategory.about, Icons.info_outline_rounded, '版本信息、检查更新、项目主页'),
  ],
};

Iterable<SettingsCategory> get settingsDirectoryOrder sync* {
  for (final group in _groups.values) {
    for (final (category, _, _) in group) {
      yield category;
      if (category == SettingsCategory.danmaku) {
        yield SettingsCategory.subtitles;
      }
    }
  }
}

extension SettingsDirectoryEntry on SettingsCategory {
  SettingsCategory get directoryEntry =>
      this == SettingsCategory.subtitles ? SettingsCategory.danmaku : this;
  String get directoryLabel =>
      directoryEntry == SettingsCategory.danmaku ? '弹幕与字幕' : label;
}

class SettingsDirectory extends StatefulWidget {
  const SettingsDirectory({
    super.key,
    required this.wide,
    required this.selected,
    required this.onSelected,
  });
  final bool wide;
  final SettingsCategory selected;
  final ValueChanged<SettingsCategory> onSelected;
  @override
  State<SettingsDirectory> createState() => _SettingsDirectoryState();
}

class _SettingsDirectoryState extends State<SettingsDirectory> {
  final _nodes = {
    for (final group in _groups.values)
      for (final entry in group) entry.$1: FocusNode(debugLabel: entry.$1.name),
  };
  @override
  void initState() {
    super.initState();
    _showSelected();
  }

  @override
  void didUpdateWidget(SettingsDirectory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.wide != oldWidget.wide ||
        widget.selected != oldWidget.selected) {
      _showSelected();
    }
  }

  void _showSelected() {
    for (final entry in _nodes.entries) {
      entry.value.skipTraversal =
          widget.wide && entry.key != widget.selected.directoryEntry;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final item = _nodes[widget.selected.directoryEntry]?.context;
      if (item != null) {
        final position = Scrollable.of(item).position;
        final box = item.findRenderObject();
        if (box == null) return;
        position.ensureVisible(
          box,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        position.ensureVisible(
          box,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  @override
  void dispose() {
    for (final node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final delta = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (delta == 0) return KeyEventResult.ignored;
    final items = _nodes.values.toList();
    final i = items.indexWhere((n) => n.hasFocus);
    if (i >= 0 && i + delta >= 0 && i + delta < items.length) {
      final target = items[i + delta];
      target.requestFocus();
      if (target.context case final item?) {
        Scrollable.ensureVisible(item, alignment: .5);
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final groupColor = BiliSurfaces.of(context).settingsGroup;
    final wide = widget.wide;
    final selected = widget.selected.directoryEntry;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: theme.dividerColor),
    );
    Widget entry(SettingsCategory category, IconData icon, String hint) {
      final active = wide && selected == category;
      final key = ValueKey('settings-category-${category.name}');
      void select() => widget.onSelected(category);
      if (!wide) {
        return ListTile(
          key: key,
          focusNode: _nodes[category],
          onTap: select,
          leading: Icon(icon, color: colors.primary, size: 21),
          minLeadingWidth: 21,
          title: Text(
            category.directoryLabel,
            style: theme.textTheme.titleSmall?.copyWith(fontSize: 15),
          ),
          subtitle: Text(
            hint,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14),
          minTileHeight: 64,
          visualDensity: VisualDensity.standard,
          minVerticalPadding: 10,
          horizontalTitleGap: 12,
          trailing: Icon(Icons.chevron_right, size: 18, color: colors.outline),
        );
      }
      return Semantics(
        selected: active,
        child: TextButton(
          key: key,
          focusNode: _nodes[category],
          onPressed: select,
          style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(vertical: 8),
            alignment: Alignment.centerLeft,
            foregroundColor: active ? colors.primary : colors.onSurface,
            backgroundColor: active ? colors.primaryContainer : null,
            textStyle: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
          child: Row(
            children: [
              Container(
                height: 18,
                width: 3,
                decoration: BoxDecoration(
                  color: active ? colors.primary : null,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 9),
              Icon(
                icon,
                size: 18,
                color: active ? colors.primary : colors.outline,
              ),
              const SizedBox(width: 11),
              Expanded(child: Text(category.directoryLabel)),
            ],
          ),
        ),
      );
    }

    final list = SingleChildScrollView(
      key: PageStorageKey('settings-index-$wide'),
      primary: false,
      padding: wide
          ? const EdgeInsets.fromLTRB(9, 0, 9, 10)
          : EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final group in _groups.entries) ...[
            if (wide && group.key != _groups.keys.first)
              const Divider(height: 18),
            Padding(
              padding: EdgeInsets.fromLTRB(wide ? 12 : 4, wide ? 9 : 14, 4, 7),
              child: Text(
                group.key,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.outline,
                  fontSize: wide ? 12 : 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Material(
              color: groupColor,
              shape: wide ? null : shape,
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final item in group.value) ...[
                    if (!wide && item != group.value.first)
                      const Divider(height: 1, indent: 14, endIndent: 14),
                    entry(item.$1, item.$2, item.$3),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return Focus(
      canRequestFocus: false,
      onKeyEvent: _key,
      child: FocusTraversalGroup(
        policy: WidgetOrderTraversalPolicy(),
        child: wide
            ? Align(
                alignment: Alignment.topCenter,
                child: Material(
                  color: groupColor,
                  shape: shape,
                  clipBehavior: Clip.antiAlias,
                  child: list,
                ),
              )
            : list,
      ),
    );
  }
}
