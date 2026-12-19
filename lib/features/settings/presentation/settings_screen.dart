import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/system_media_volume.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/page_tab_style.dart';
import '../../../shared/ui/page_toolbar.dart';
import '../../../shared/ui/television_step_slider.dart';
import '../../../shared/ui/paging_tab_strip.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/retained_tab_view.dart';
import '../../../shared/ui/system_font_picker.dart';
import '../../../shared/ui/danmaku_settings_controls.dart';
import '../../../shared/ui/android_audio_output_settings.dart';
import '../../../shared/ui/player_controls_mode_setting.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/playback_rate_options_setting.dart';
import '../../../shared/ui/sponsor_block_server_setting.dart';
import '../application/settings_controller.dart';
import '../application/app_update_controller.dart';
import '../domain/app_update.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../domain/app_settings.dart';
import '../domain/settings_category.dart';
import 'shortcut_settings_section.dart';
import 'app_icon_settings.dart';
import 'app_update_host.dart';
import 'recommendation_settings_section.dart';
import 'responsive_layout_settings_controls.dart';
import 'cdn_settings_tile.dart';
import 'playback_cache_settings_tile.dart';
import 'log_export_button.dart';

const _usageNotice = <Widget>[
  Text('本应用是哔哩哔哩第三方客户端，视频、影视、直播、课程及相关内容均来自哔哩哔哩，与官方无隶属关系。'),
  SizedBox(height: 8),
  Text('本程序仅供学习交流与编程技术研究使用。'),
  SizedBox(height: 8),
  Text('如果侵犯了您的合法权益，请及时联系开发者，我们会第一时间处理并删除相关内容。'),
];

final class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({
    super.key,
    this.category = SettingsCategory.appearance,
    this.onCategoryChanged,
  });
  final SettingsCategory category;
  final ValueChanged<SettingsCategory>? onCategoryChanged;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

final class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late SettingsCategory _category = widget.category;
  final _categoryPages = <SettingsCategory, Widget>{};
  bool _resetting = false;
  // The retained settings page must not own the home channel strip's progress.
  late final _progress = TabPagingProgress(widget.category.index.toDouble());

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) _category = widget.category;
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _selectCategory(SettingsCategory category) {
    final onChanged = widget.onCategoryChanged;
    if (onChanged == null) {
      setState(() => _category = category);
    } else {
      onChanged(category);
    }
  }

  Future<void> _resetSettings() async {
    setState(() => _resetting = true);
    try {
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('恢复默认设置'),
          scrollable: true,
          content: const Text(
            '将所有应用设置（包括快捷键）恢复为当前平台的默认值，并立即保存。账号、观看记录和下载内容不受影响。',
          ),
          actions: [
            TextButton(
              autofocus: TelevisionScope.active(context),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('确认恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await ref.read(settingsControllerProvider.notifier).resetToDefaults();
      if (mounted) showAppNotice(context, '已恢复当前平台的默认设置');
    } catch (_) {
      if (mounted) showAppNotice(context, '恢复默认设置失败，请重试');
    } finally {
      if (mounted) setState(() => _resetting = false);
    }
  }

  Widget _categoryStrip(BuildContext context, {required bool integrated}) =>
      SizedBox(
        height: integrated
            ? PageTabStyle.integratedBarHeight
            : PageTabStyle.barHeight,
        child: ScrollConfiguration(
          behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
          child: SingleChildScrollView(
            key: const ValueKey('settings-category-strip'),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: PagingTabStrip<SettingsCategory>(
              tabs: SettingsCategory.values,
              value: _category,
              progress: _progress,
              itemKey: (category) =>
                  ValueKey('settings-category-${category.name}'),
              filledSelection: integrated,
              spacing: integrated ? 1 : 3,
              unselectedColor: integrated
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : null,
              buttonStyle: integrated
                  ? PageTabStyle.integratedButtonStyle(context)
                  : PageTabStyle.buttonStyle(context, fontSize: 14),
              labelBuilder: (context, category) =>
                  PageTabStyle.label(category.label),
              onSelected: _selectCategory,
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final integrated = !tv && PageToolbarLeading.integratedOf(context);
    final content = RetainedTabView<SettingsCategory>(
      tabs: SettingsCategory.values,
      value: _category,
      swipeEnabled: !tv,
      animateSelection: tv ? (_, _) => false : null,
      viewKey: const ValueKey('settings-category-swipe'),
      progress: _progress,
      onChanged: _selectCategory,
      // Keep forms mounted when moving between categories.
      pageConfiguration: SettingsCategory.values,
      pageBuilder: (context, category, active) => _categoryPages.putIfAbsent(
        category,
        () => _SettingsCategoryPage(category: category),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            // Leave room for the category strip when it shares this row.
            final compact =
                constraints.maxWidth < (integrated ? 900 : 600) * textScale;
            final resetEnabled =
                !_resetting && ref.watch(settingsControllerProvider).hasValue;
            return Padding(
              padding: tv
                  ? const EdgeInsets.symmetric(horizontal: 12)
                  : integrated
                  ? const EdgeInsets.only(right: 12)
                  : const EdgeInsets.fromLTRB(20, 16, 20, 4),
              // Keep the button elements mounted when resizing during export.
              child: Row(
                children: [
                  Expanded(
                    child: integrated
                        ? SizedBox(
                            height: PageTabStyle.integratedBarHeight,
                            child: CustomSingleChildLayout(
                              delegate: ToolbarLayout.tabs(
                                context,
                                constraints.maxWidth,
                              ),
                              child: _categoryStrip(context, integrated: true),
                            ),
                          )
                        : Text(
                            '设置',
                            key: const ValueKey('settings-page-title'),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(height: 20 / 16),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                  ),
                  SizedBox(width: integrated ? 8 : 24),
                  if (compact)
                    IconButton(
                      key: const ValueKey('reset-settings'),
                      tooltip: '恢复默认设置',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: resetEnabled ? _resetSettings : null,
                      icon: const Icon(Icons.restore),
                    )
                  else
                    TextButton.icon(
                      key: const ValueKey('reset-settings'),
                      onPressed: resetEnabled ? _resetSettings : null,
                      icon: const Icon(Icons.restore),
                      label: const Text('恢复默认设置'),
                    ),
                  const SizedBox(width: 8),
                  LogExportButton(compact: compact),
                ],
              ),
            );
          },
        ),
        if (!tv && !integrated) _categoryStrip(context, integrated: false),
        const Divider(height: 1),
        Expanded(
          child: tv
              ? _TelevisionCategories(
                  category: _category,
                  onSelected: _selectCategory,
                  child: content,
                )
              : content,
        ),
      ],
    );
  }
}

final class _TelevisionCategories extends StatefulWidget {
  const _TelevisionCategories({
    required this.category,
    required this.onSelected,
    required this.child,
  });
  final SettingsCategory category;
  final ValueChanged<SettingsCategory> onSelected;
  final Widget child;

  @override
  State<_TelevisionCategories> createState() => _TelevisionCategoriesState();
}

final class _TelevisionCategoriesState extends State<_TelevisionCategories> {
  final _buttons = {
    for (final category in SettingsCategory.values)
      category: FocusNode(debugLabel: category.label),
  };
  final _content = FocusNode(debugLabel: 'Settings content');
  final _last = <SettingsCategory, FocusNode>{};

  @override
  void dispose() {
    _content.dispose();
    for (final node in _buttons.values) {
      node.dispose();
    }
    super.dispose();
  }

  void _move(FocusNode node) {
    node.requestFocus();
    final context = node.context;
    if (context != null) Scrollable.ensureVisible(context, alignment: .4);
  }

  KeyEventResult _categoryKey(SettingsCategory category, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (category != widget.category) widget.onSelected(category);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            category != widget.category ||
            _buttons[category]?.hasFocus != true) {
          return;
        }
        final nodes = _content.traversalDescendants;
        final previous = _last[category];
        final target = previous != null && nodes.contains(previous)
            ? previous
            : nodes.firstOrNull;
        if (target != null) _move(target);
      });
      WidgetsBinding.instance.scheduleFrame();
      return KeyEventResult.handled;
    }
    final delta = key == LogicalKeyboardKey.arrowDown
        ? 1
        : key == LogicalKeyboardKey.arrowUp
        ? -1
        : 0;
    final index = category.index + delta;
    if (delta == 0 || index < 0) return KeyEventResult.ignored;
    if (index < SettingsCategory.values.length) {
      final next = _buttons[SettingsCategory.values[index]];
      if (next != null) _move(next);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _contentKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowLeft) {
      return KeyEventResult.ignored;
    }
    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;
    // Horizontal groups such as theme chips must be traversed before leaving.
    final bounds = current.rect;
    for (final candidate in node.traversalDescendants) {
      final rect = candidate.rect;
      if (rect.right <= bounds.left + 1 &&
          rect.top < bounds.center.dy &&
          rect.bottom > bounds.center.dy) {
        return KeyEventResult.ignored;
      }
    }
    _last[widget.category] = current;
    final button = _buttons[widget.category];
    if (button != null) _move(button);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: (MediaQuery.sizeOf(context).width * .2)
            .clamp(100, 164)
            .toDouble(),
        child: SingleChildScrollView(
          key: const ValueKey('settings-category-strip'),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final category in SettingsCategory.values)
                Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) => _categoryKey(category, event),
                  child: TextButton(
                    key: ValueKey('settings-category-${category.name}'),
                    focusNode: _buttons[category],
                    autofocus: widget.category == category,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      backgroundColor: widget.category == category
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : null,
                    ),
                    onPressed: () => widget.onSelected(category),
                    child: Text(category.label),
                  ),
                ),
            ],
          ),
        ),
      ),
      const VerticalDivider(width: 1),
      Expanded(
        child: Focus(
          focusNode: _content,
          canRequestFocus: false,
          onKeyEvent: _contentKey,
          child: widget.child,
        ),
      ),
    ],
  );
}

final class _SettingsCategoryPage extends ConsumerStatefulWidget {
  const _SettingsCategoryPage({required this.category});
  final SettingsCategory category;
  @override
  ConsumerState<_SettingsCategoryPage> createState() =>
      _SettingsCategoryPageState();
}

final class _SettingsCategoryPageState
    extends ConsumerState<_SettingsCategoryPage> {
  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        showAppNotice(context, '设置保存失败，请重试');
      }
    }
  }

  Widget _toggle(
    String title,
    bool value,
    Future<void> Function(bool)? save, [
    String? description,
  ]) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: description == null ? null : Text(description),
    value: value,
    onChanged: save == null ? null : (v) => _save(() => save(v)),
  );
  Widget _choices<T>(
    String title,
    T value,
    Map<T, String> choices,
    Future<void> Function(T) save, {
    bool enabled = true,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in choices.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: value == entry.key,
                onSelected: enabled
                    ? (_) => _save(() => save(entry.key))
                    : null,
              ),
          ],
        ),
      ],
    ),
  );
  Widget _slider(
    String title,
    double value,
    double min,
    double max,
    Future<void> Function(double) save, [
    String suffix = '',
    bool continuous = false,
    bool enabled = true,
    int? divisions,
  ]) => _SettingSlider(
    title: title,
    value: value,
    min: min,
    max: max,
    suffix: suffix,
    continuous: continuous,
    enabled: enabled,
    divisions: divisions,
    save: (v) => _save(() => save(v)),
  );
  Widget _section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: Theme.of(context).dividerColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final controller = ref.read(settingsControllerProvider.notifier);
    return ListView(
      key: PageStorageKey('settings-${widget.category.name}'),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
      children: [
        ref
            .watch(settingsControllerProvider)
            .when(
              loading: () => const StateView.loading(),
              error: (_, _) => StateView.error(
                message: '设置加载失败',
                onAction: () => ref.invalidate(settingsControllerProvider),
              ),
              data: (s) => Align(
                alignment: Alignment.topLeft,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (widget.category == SettingsCategory.appearance)
                        _section('外观', [
                          AppIconSettings(value: s.appIcon),
                          if (TelevisionScope.maybeOf(context)
                              case final scope?) ...[
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('界面模式'),
                              subtitle: Text(switch (s.androidInterfaceMode) {
                                AndroidInterfaceMode.automatic =>
                                  scope.enabled ? '自动识别 · 电视模式' : '自动识别 · 普通模式',
                                AndroidInterfaceMode.standard => '普通模式',
                                AndroidInterfaceMode.television => '电视模式',
                              }),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: scope.chooseMode,
                            ),
                            _slider(
                              '电视安全区',
                              s.tvSafeInsetPercent.toDouble(),
                              0,
                              10,
                              (v) =>
                                  controller.setTvSafeInsetPercent(v.round()),
                              '%',
                              false,
                              true,
                              10,
                            ),
                            _choices('电视资源模式', s.tvResourceMode, const {
                              TvResourceMode.automatic: '自动',
                              TvResourceMode.standard: '标准',
                              TvResourceMode.economy: '节省',
                            }, controller.setTvResourceMode),
                            Text(
                              scope.enabled
                                  ? '当前生效：${scope.economy ? '节省' : '标准'}。自动模式根据设备低内存标记和运行时内存压力选择。'
                                  : '切换到电视模式后，安全区和资源模式生效。',
                            ),
                            if (scope.enabled && scope.economy)
                              const Text(
                                '节省模式下弹幕同屏最多 30 条，新启动的下载并发上限为 1 项，正在下载的任务不会中断。',
                              ),
                            if (scope.enabled)
                              const Text(
                                '电视使用左侧导航和沉浸式播放。触摸手势、鼠标与滚轮选项仅在使用对应设备时生效。',
                              ),
                          ],
                          _choices('应用方向', s.orientation, const {
                            AppOrientationPreference.automatic: '自动',
                            AppOrientationPreference.portrait: '竖屏',
                            AppOrientationPreference.landscape: '横屏',
                          }, controller.setOrientation),
                          const Text(
                            '建议大多数设备保持「自动」，仅部分特殊设备需要固定为横屏或竖屏布局。',
                            style: TextStyle(fontSize: 12),
                          ),
                          Text(
                            TelevisionScope.maybeOf(context)
                                            ?.televisionDisplay ==
                                        true ||
                                    TelevisionScope.active(context)
                                ? '电视设备默认横屏。选择自动时跟随系统方向，播放全屏按视频方向自动选择。'
                                : '自动：窄屏移动设备浏览时保持竖屏，其他设备按系统方向或窗口尺寸自适应；竖屏或横屏：固定普通页面方向。播放全屏始终按视频方向自动选择。',
                            style: const TextStyle(fontSize: 12),
                          ),
                          _choices('页面导航模式', s.navigationMode, const {
                            WorkspaceNavigationMode.singlePage: '单标签页',
                            WorkspaceNavigationMode.dualTabs: '双标签页',
                            WorkspaceNavigationMode.multipleTabs: '多标签页',
                          }, controller.setNavigationMode),
                          if (defaultTargetPlatform == TargetPlatform.android)
                            _toggle(
                              '预测式返回动画',
                              s.predictiveBackEnabled,
                              controller.setPredictiveBackEnabled,
                              '返回手势时预览上一页，仅底栏布局生效；关闭后仍可正常返回。',
                            ),
                          if (s.navigationMode ==
                              WorkspaceNavigationMode.multipleTabs)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('关闭标签页（可多选）'),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      for (final (label, selected, save) in [
                                        (
                                          '鼠标中键',
                                          s.closeTabOnMiddleClick,
                                          controller.setCloseTabOnMiddleClick,
                                        ),
                                        (
                                          '鼠标右键',
                                          s.closeTabOnRightClick,
                                          controller.setCloseTabOnRightClick,
                                        ),
                                        (
                                          '鼠标双击',
                                          s.closeTabOnDoubleClick,
                                          controller.setCloseTabOnDoubleClick,
                                        ),
                                      ])
                                        FilterChip(
                                          label: Text(label),
                                          selected: selected,
                                          onSelected: (value) =>
                                              _save(() => save(value)),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  const Text(
                                    '使用所选方式点击顶部标签页即可关闭该页；固定标签页无法关闭。',
                                    style: TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          const Text(
                            '各平台默认使用单标签页。单标签页按访问顺序返回，回到播放页时保留状态。双标签页在 Windows 和 macOS 使用独立播放窗口，在 Android 和 iOS 应用内切换浏览与播放。多标签页可保留多个页面。切换模式保留未关闭页面。macOS 切换到双标签页后需重启应用。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('导航栏模式', s.navigationBarMode, const {
                            NavigationBarMode.automatic: '自动',
                            NavigationBarMode.bottom: '底栏',
                            NavigationBarMode.sidebar: '侧边栏',
                          }, controller.setNavigationBarMode),
                          const Text(
                            '自动模式根据窗口宽度切换底栏和侧边栏；也可固定使用底栏或侧边栏。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _toggle(
                            '显示精选入口',
                            s.showFeaturedNavigation,
                            controller.setShowFeaturedNavigation,
                            '在底栏和侧边栏显示精选入口。',
                          ),
                          _choices('侧栏样式', s.sidebarStyle, const {
                            SidebarStyle.automatic: '随窗口宽度',
                            SidebarStyle.expanded: '完整侧栏',
                            SidebarStyle.compact: '图标文字上下',
                          }, controller.setSidebarStyle),
                          const Text(
                            '随窗口宽度模式按下方阈值展开。左上角可收放侧栏，移动端横屏时仅在侧栏已收起时显示展开按钮。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('宽屏顶部标签栏布局', s.wideTabAlignment, const {
                            WideTabAlignment.left: '靠左',
                            WideTabAlignment.center: '居中',
                          }, controller.setWideTabAlignment),
                          _toggle(
                            '显示全文提示',
                            s.fullTextTooltips,
                            controller.setFullTextTooltips,
                            '悬停或长按视频标题、搜索词等文字时，显示完整内容。',
                          ),
                          for (final (group, label, description) in const [
                            (
                              CardCoverGroup.home,
                              '首页卡片封面比例',
                              '用于首页各子标签、直播和搜索结果中的视频卡与直播卡。',
                            ),
                            (
                              CardCoverGroup.videoDynamic,
                              '动态卡片封面比例',
                              '用于「视频动态」的视频卡网格。',
                            ),
                            (
                              CardCoverGroup.mine,
                              '我的卡片封面比例',
                              '用于稍后再看、我的收藏、历史记录，以及个人空间和 UP 主空间收藏夹里的视频。',
                            ),
                          ]) ...[
                            _choices(
                              label,
                              s.responsiveLayout.cardCoverRatioFor(group),
                              const {
                                CardCoverRatio.widescreen: '16:9',
                                CardCoverRatio.standard: '4:3',
                              },
                              (ratio) =>
                                  controller.setCardCoverRatio(group, ratio),
                            ),
                            Text(
                              description,
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                          ResponsiveLayoutSettingsControls(
                            settings: s.responsiveLayout,
                            onVideoGridChanged:
                                controller.setVideoGridMinWidths,
                            onNavigationChanged:
                                controller.setNavigationBreakpoints,
                            onPlaybackChanged:
                                controller.setPlaybackSideBySideWidth,
                          ),
                          _slider(
                            '播放页右侧栏宽度',
                            s.responsiveLayout.playbackSidebarWidth,
                            ResponsiveLayoutSettings.minPlaybackSidebarWidth,
                            ResponsiveLayoutSettings.maxPlaybackSidebarWidth,
                            controller.setPlaybackSidebarWidth,
                            ' 逻辑像素',
                            false,
                            true,
                            (ResponsiveLayoutSettings.maxPlaybackSidebarWidth -
                                    ResponsiveLayoutSettings
                                        .minPlaybackSidebarWidth) ~/
                                10,
                          ),
                          const Text(
                            '视频、影视、直播和课程的左右布局共用，默认 380。窗口较窄时会为播放器保留空间。',
                            style: TextStyle(fontSize: 12),
                          ),
                          for (final (page, label) in const [
                            (PlaybackSplitPage.video, '视频页左右布局样式'),
                            (PlaybackSplitPage.pgc, '番剧页左右布局样式'),
                            (PlaybackSplitPage.course, '课程页左右布局样式'),
                            (PlaybackSplitPage.live, '直播页左右布局样式'),
                          ])
                            _choices(
                              label,
                              s.responsiveLayout.playbackSplitStyleFor(page),
                              const {
                                PlaybackSplitStyle.automatic: '自动',
                                PlaybackSplitStyle.right: '信息在右侧',
                                PlaybackSplitStyle.below: '信息在下方',
                              },
                              (style) =>
                                  controller.setPlaybackSplitStyle(page, style),
                            ),
                          const Text(
                            '进入左右布局后，自动模式会在画面上下留白足够时将信息放到画面下方。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('动态页默认标签', s.defaultDynamicTab, const {
                            DynamicPageTab.dynamic: '动态',
                            DynamicPageTab.videoDynamic: '视频动态',
                          }, controller.setDefaultDynamicTab),
                          const Text(
                            '首次进入动态页时打开所选标签，本次运行内保留手动切换；修改此设置后，下次进入动态页生效。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('应用主题', s.theme, const {
                            AppThemePreference.system: '跟随系统',
                            AppThemePreference.light: '浅色',
                            AppThemePreference.dark: '深色',
                          }, controller.setTheme),
                          _choices('界面缩放', s.interfaceScale, {
                            for (final scale in InterfaceScalePreference.values)
                              scale: scale.percent == null
                                  ? '自动'
                                  : '${scale.percent}%',
                          }, controller.setInterfaceScale),
                          const Text(
                            '自动跟随桌面或系统缩放。手动倍率基于平台原有的界面大小。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('界面字体', s.font, const {
                            AppFontPreference.douyinSans: '抖音美好体',
                            AppFontPreference.harmonyOsSans: 'HarmonyOS Sans',
                            AppFontPreference.system: '系统默认',
                          }, controller.setFont),
                          SystemFontPicker(
                            family: s.font == AppFontPreference.installed
                                ? s.systemFontFamily
                                : null,
                            onSelected: (family) =>
                                _save(() => controller.setSystemFont(family)),
                          ),
                          Text(
                            '字体预览：哔哩哔哩 BiliSail（哔帆） · Aa 0123456789',
                            style: TextStyle(fontFamily: s.fontFamily),
                          ),
                          const SizedBox(height: 20),
                          _choices('滚动动画', s.wheelScrollAnimation, const {
                            WheelScrollAnimation.spring: '原有弹簧',
                            WheelScrollAnimation.chromium: 'Chromium 平滑',
                            WheelScrollAnimation.multiplatform: '多平台平滑',
                          }, controller.setWheelScrollAnimation),
                          const Text(
                            '用于桌面鼠标滚轮，切换时保留当前滚动位置。',
                            style: TextStyle(fontSize: 12),
                          ),
                          if (s.wheelScrollAnimation ==
                              WheelScrollAnimation.chromium)
                            _choices(
                              'Chromium 动画类型',
                              s.chromiumScrollCurve,
                              const {
                                ChromiumScrollCurve.easeInOut: 'EaseInOut',
                                ChromiumScrollCurve.impulse: 'Impulse',
                              },
                              controller.setChromiumScrollCurve,
                            ),
                          if (s.wheelScrollAnimation ==
                              WheelScrollAnimation.multiplatform)
                            const Text(
                              'smooth_scroll_multiplatform：基础时长 380 毫秒、距离 2 倍；下方倍率在此基础上调整。',
                              style: TextStyle(fontSize: 12),
                            ),
                          _slider(
                            '滚动距离倍率',
                            s.wheelScrollDistanceMultiplier,
                            .25,
                            4,
                            controller.setWheelScrollDistanceMultiplier,
                            '×',
                            false,
                            true,
                            75,
                          ),
                          if (s.wheelScrollAnimation !=
                              WheelScrollAnimation.spring) ...[
                            _slider(
                              '动画时长倍率',
                              s.wheelScrollDurationMultiplier,
                              .25,
                              3,
                              controller.setWheelScrollDurationMultiplier,
                              '×',
                            ),
                            const Text(
                              '默认倍率 1.30；1.00 为原始动画时长。数值越大，过渡越舒缓。只影响鼠标滚轮。',
                              style: TextStyle(fontSize: 12),
                            ),
                          ],
                          TextButton(
                            key: const ValueKey(
                              'reset-wheel-scroll-parameters',
                            ),
                            onPressed:
                                s.chromiumScrollCurve ==
                                        ChromiumScrollCurve.easeInOut &&
                                    s.wheelScrollDistanceMultiplier == 1 &&
                                    s.wheelScrollDurationMultiplier ==
                                        defaultWheelScrollDurationMultiplier
                                ? null
                                : () => _save(
                                    controller.resetWheelScrollParameters,
                                  ),
                            child: const Text('恢复默认滚动参数'),
                          ),
                          if (s.wheelScrollAnimation ==
                              WheelScrollAnimation.spring) ...[
                            _slider(
                              '滚轮阻尼比',
                              s.wheelDampingRatio,
                              .5,
                              2,
                              controller.setWheelDampingRatio,
                            ),
                            const Text(
                              '用于原有弹簧动画，释放滑块后生效，默认 1.30。小于 1 更有弹性，大于 1 收尾更缓和。',
                              style: TextStyle(fontSize: 12),
                            ),
                            TextButton(
                              key: const ValueKey('reset-wheel-damping-ratio'),
                              onPressed: s.wheelDampingRatio == 1.3
                                  ? null
                                  : () => _save(
                                      () =>
                                          controller.setWheelDampingRatio(1.3),
                                    ),
                              child: const Text('恢复默认阻尼比'),
                            ),
                          ],
                        ]),
                      if (widget.category == SettingsCategory.shortcuts)
                        _section('快捷键', [
                          ShortcutSettingsSection(
                            settings: s.shortcuts,
                            save: (value) => controller.setShortcuts(value),
                          ),
                        ]),
                      if (widget.category == SettingsCategory.recommendation)
                        _section('推荐流设置', [
                          RecommendationSettingsSection(
                            settings: s.recommendations,
                            defaultSettings: ref
                                .watch(settingsDefaultsProvider)
                                .recommendations,
                            save: (change) => controller.update(
                              (current) => current.copyWith(
                                recommendations: change(
                                  current.recommendations,
                                ),
                              ),
                            ),
                          ),
                        ]),
                      if (widget.category == SettingsCategory.cache)
                        _section('缓存', [
                          _toggle(
                            '缓存图片',
                            s.cacheImages,
                            controller.setCacheImages,
                            '当前${s.cacheImages ? "已开启" : "已关闭"}。共享封面和头像缓存，减少切换页面时的重复加载。关闭后停止读取和写入图片缓存，当前已显示的图片保留。',
                          ),
                        ]),
                      if (widget.category == SettingsCategory.playback)
                        _section('播放', [
                          _toggle(
                            '双指缩小视频',
                            s.playerShrinkVideo,
                            (v) => controller.update(
                              (c) => c.copyWith(playerShrinkVideo: v),
                            ),
                            '双指缩放和移动画面，允许缩小至 0.75 倍，最大放大至 2 倍',
                          ),
                          _toggle(
                            '中部滑动切换全屏',
                            s.playerFullscreenGesture,
                            (v) => controller.update(
                              (c) => c.copyWith(playerFullscreenGesture: v),
                            ),
                            '触摸视频中间三分之一区域，上滑进入全屏，下滑退出',
                          ),
                          _toggle(
                            '全屏手势反向',
                            s.playerFullscreenGestureReverse,
                            (v) => controller.update(
                              (c) =>
                                  c.copyWith(playerFullscreenGestureReverse: v),
                            ),
                            '开启后中部下滑进入全屏，上滑退出',
                          ),
                          _toggle(
                            '滑动调节亮度和音量',
                            s.fullscreenSwipeControls,
                            controller.setFullscreenSwipeControls,
                            '普通和全屏画面均可用，触摸左侧三分之一调亮度，右侧三分之一调音量',
                          ),
                          if (SystemMediaVolume.isSupported)
                            _choices('右侧滑动调节', s.swipeVolumeTarget, const {
                              SwipeVolumeTarget.system: '系统音量',
                              SwipeVolumeTarget.player: '应用内播放音量',
                            }, controller.setSwipeVolumeTarget),
                          PlayerControlsModeSetting(
                            value: s.playerControlsMode,
                            onChanged: (mode) => unawaited(
                              _save(
                                () => controller.setPlayerControlsMode(mode),
                              ),
                            ),
                          ),
                          _SettingSlider(
                            title: '精选／上下滑背景不透明度',
                            value: s.featuredOverlayBackgroundOpacity,
                            min: 0,
                            max: 100,
                            suffix: '%',
                            fractionDigits: 0,
                            save: (value) => _save(
                              () => controller
                                  .setFeaturedOverlayBackgroundOpacity(value),
                            ),
                          ),
                          _toggle(
                            '隐藏控件时显示底部进度条',
                            s.showCollapsedProgress,
                            controller.setShowCollapsedProgress,
                            '视频和影视播放时，在画面底部显示细进度条',
                          ),
                          _toggle(
                            '进入播放页默认显示评论区',
                            s.defaultShowComments,
                            controller.setDefaultShowComments,
                            '打开视频、影视或课程时优先显示评论区，关闭时默认显示简介',
                          ),
                          _toggle(
                            '自动收起播放页侧边栏',
                            s.autoCollapsePlaybackSidebar,
                            controller.setAutoCollapsePlaybackSidebar,
                            '进入播放页时默认收起右侧或画面下方的信息，可手动展开',
                          ),
                          _toggle(
                            '自动播放',
                            s.autoPlay,
                            controller.setAutoPlay,
                            '打开普通点播内容后开始播放。进入新直播间时会自动起播',
                          ),
                          _toggle(
                            '精选／上下滑自动播放',
                            s.featuredAutoPlay,
                            controller.setFeaturedAutoPlay,
                            '在精选和上下滑观看中，打开或切换到新视频时自动播放',
                          ),
                          _toggle(
                            '自动跳过官方片头／片尾',
                            s.autoSkipPgcIntroOutro,
                            controller.setAutoSkipPgcIntroOutro,
                            '适用于番剧、国创和剧集，使用 B站提供的区间。空降助手自动跳过片头／片尾时也优先使用官方区间，缺失时使用空降数据。',
                          ),
                          _toggle(
                            '后台播放',
                            s.backgroundPlayback,
                            controller.setBackgroundPlayback,
                            '允许移动端在后台继续播放；关闭后切到后台自动暂停，回到前台后需手动继续',
                          ),
                          _toggle(
                            '卡片悬停播放',
                            s.videoCardHoverPlayback,
                            controller.setVideoCardHoverPlayback,
                            '鼠标停留在视频卡或直播卡上时静音播放预览，关闭可减少资源和流量占用',
                          ),
                          if (defaultTargetPlatform ==
                              TargetPlatform.android) ...[
                            _choices(
                              '音频输出',
                              s.androidAudioOutput.driver,
                              {
                                for (final driver in AndroidAudioDriver.values)
                                  driver: driver.label,
                              },
                              (driver) => controller.update(
                                (c) => c.copyWith(
                                  androidAudioOutput: c.androidAudioOutput
                                      .copyWith(driver: driver),
                                ),
                              ),
                            ),
                            Text(
                              s.androidAudioOutput.driverHint,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            _choices(
                              '音频性能模式',
                              s.androidAudioOutput.mode,
                              {
                                for (final mode
                                    in AndroidAudioPerformanceMode.values)
                                  mode: mode.label,
                              },
                              (mode) => controller.update(
                                (c) => c.copyWith(
                                  androidAudioOutput: c.androidAudioOutput
                                      .copyWith(mode: mode),
                                ),
                              ),
                            ),
                            Text(
                              s.androidAudioOutput.modeHint,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                          PlaybackCacheSettingsTile(
                            value: s.playbackCache,
                            save: (value) => _save(
                              () => controller.update(
                                (current) =>
                                    current.copyWith(playbackCache: value),
                              ),
                            ),
                          ),
                          _toggle(
                            '高能进度条',
                            s.highEnergyProgressEnabled,
                            controller.setHighEnergyProgressEnabled,
                            '显示视频热度曲线；有章节时优先显示章节',
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('播放模式'),
                            subtitle: const Text(
                              '列表循环遵循当前播放顺序，随机播放时每轮重新打乱视频，分 P 顺序不变。精选页始终单集循环。',
                            ),
                            trailing: DropdownButton<PlaybackMode>(
                              value: s.playbackMode,
                              items: [
                                for (final mode in PlaybackMode.values)
                                  DropdownMenuItem(
                                    value: mode,
                                    child: Text(mode.label),
                                  ),
                              ],
                              onChanged: (mode) {
                                if (mode != null) {
                                  unawaited(
                                    _save(
                                      () => controller.setPlaybackMode(mode),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                          _toggle(
                            '连续播放相关视频',
                            s.continuousRelatedPlayback,
                            controller.setContinuousRelatedPlayback,
                            '连续播放模式下，分 P／合集播完后继续播放相关视频；播放队列和影视仍在末尾停止',
                          ),
                          _toggle(
                            '允许多个标签页同时播放',
                            s.allowConcurrentPlayback,
                            s.navigationMode ==
                                    WorkspaceNavigationMode.multipleTabs
                                ? controller.setAllowConcurrentPlayback
                                : null,
                            '仅在多标签页模式下生效；关闭后切换播放标签会暂停其他标签',
                          ),
                          _SettingSlider(
                            title: '多标签页播放容量',
                            value: s.playbackTabLimit.toDouble(),
                            min: 0,
                            max: AppSettings.maxPlaybackTabLimit.toDouble(),
                            suffix: ' 个',
                            zeroLabel: '无限制',
                            fractionDigits: 0,
                            enabled:
                                s.navigationMode ==
                                WorkspaceNavigationMode.multipleTabs,
                            save: (value) => _save(
                              () =>
                                  controller.setPlaybackTabLimit(value.round()),
                            ),
                          ),
                          const Text(
                            '设为 0 时不限制播放标签页数量。后台打开的播放标签也计入容量，调低上限不会关闭已有标签。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _toggle(
                            '记住播放进度',
                            s.resumePlayback,
                            controller.setResumePlayback,
                            '优先从本地记录继续观看，没有本地记录时使用云端进度',
                          ),
                          _choices(
                            '进度上报接口',
                            s.playbackProgressReporting,
                            const {
                              PlaybackProgressReporting.automatic: '自动',
                              PlaybackProgressReporting.app: '客户端',
                              PlaybackProgressReporting.web: '网页端',
                            },
                            controller.setPlaybackProgressReporting,
                          ),
                          const Text(
                            '自动模式下，App 推荐优先使用客户端接口，其他来源使用网页端。客户端接口需要 App 登录凭据。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices(
                            '视频默认清晰度',
                            s.preferredQuality,
                            videoQualityOptions,
                            controller.setPreferredQuality,
                          ),
                          const Text(
                            '按接口返回的可用清晰度选择；权限和片源限制仍适用',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices(
                            '直播默认清晰度',
                            s.preferredLiveQuality,
                            AppSettings.liveQualityOptions,
                            controller.setPreferredLiveQuality,
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('直播流偏好'),
                            subtitle: Text(
                              '${s.liveStreamPreference.label}；可在直播播放页选择并记住组合',
                            ),
                            trailing: s.liveStreamPreference.isAutomatic
                                ? null
                                : TextButton(
                                    onPressed: () => _save(
                                      () => controller.setLiveStreamPreference(
                                        LiveStreamPreference.automatic,
                                      ),
                                    ),
                                    child: const Text('恢复自动'),
                                  ),
                          ),
                          const Text(
                            '用于新打开的直播间；自动由服务端选择清晰度，权限和直播源限制仍适用。当前直播间的手动选择保持不变。',
                            style: TextStyle(fontSize: 12),
                          ),
                          PlaybackRateOptionsSetting(
                            rates: s.playbackRates,
                            onChanged: controller.setPlaybackRates,
                          ),
                          _choices('默认播放倍速', s.defaultPlaybackRate, {
                            for (final rate in s.playbackRates)
                              rate: '${rate}x',
                          }, controller.setDefaultPlaybackRate),
                          const Text(
                            '启动时使用默认倍速；关闭倍速记忆后，每个新视频、分 P 和剧集都使用此倍速',
                            style: TextStyle(fontSize: 12),
                          ),
                          _toggle(
                            '记忆播放倍速',
                            s.rememberPlaybackRate,
                            controller.setRememberPlaybackRate,
                            '开启后，本次运行中的后续视频继承最近手动选择的倍速；重启应用使用默认倍速',
                          ),
                          _toggle(
                            '全局音量记忆',
                            s.rememberVolumeGlobally,
                            controller.setRememberVolumeGlobally,
                            '开启后忽略默认音量，记住最近使用的音量，重启应用后继续使用',
                          ),
                          _slider(
                            '默认音量',
                            s.defaultVolume,
                            0,
                            100,
                            controller.setDefaultVolume,
                            '%',
                            true,
                            !s.rememberVolumeGlobally,
                          ),
                          Text(
                            s.rememberVolumeGlobally
                                ? '全局音量记忆已开启，默认音量暂不生效；关闭后，应用下次启动使用默认音量'
                                : '启动时使用默认音量；播放页修改后，本次运行中的后续播放继承修改后的音量',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ]),
                      if (widget.category == SettingsCategory.playback)
                        _section('CDN 线路', [
                          CdnSettingsTile(preference: s.mediaCdn),
                          const Text(
                            '自动沿用接口调度；运营商偏好优先使用返回线路，也可选择具体 CDN 节点。连接失败时尝试原始备用地址。',
                            style: TextStyle(fontSize: 12),
                          ),
                          const SizedBox(height: 8),
                          const Text('适用于视频、影视、课程和悬停预览，下次加载播放源时生效。'),
                        ]),
                      if (widget.category == SettingsCategory.playback)
                        _section('视频编解码', [
                          _choices('视频解码方式', s.videoDecoding, const {
                            VideoDecodingPreference.software: '软件解码',
                            VideoDecodingPreference.automatic: '硬件解码（优先）',
                          }, controller.setVideoDecoding),
                          Text(
                            s.videoDecoding == VideoDecodingPreference.automatic
                                ? '优先使用硬件解码，不支持当前编码时回退软件解码。'
                                : '使用 media_kit 进行软件解码，可能增加 CPU 占用和耗电。',
                            style: const TextStyle(fontSize: 12),
                          ),
                          if (defaultTargetPlatform ==
                              TargetPlatform.android) ...[
                            _choices(
                              'Android 视频输出',
                              s.androidVideoOutput,
                              const {
                                AndroidVideoOutputPreference.renderedTexture:
                                    '兼容渲染（默认）',
                                AndroidVideoOutputPreference.directTexture:
                                    '解码直出纹理（实验）',
                              },
                              controller.setAndroidVideoOutput,
                              enabled:
                                  s.videoDecoding ==
                                  VideoDecodingPreference.automatic,
                            ),
                            Text(
                              s.videoDecoding ==
                                      VideoDecodingPreference.software
                                  ? '软件解码使用兼容渲染；切回硬件解码后恢复已保存的输出偏好。'
                                  : '保留弹幕、字幕和控件。解码直出需要设备硬解支持；HDR／杜比视界自动使用兼容渲染，其他画面异常时也可切回。',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                          const Text(
                            '解码设置适用于视频、影视、直播、课程、离线播放和悬停预览，下次打开或重新加载播放源时生效。',
                            style: TextStyle(fontSize: 12),
                          ),
                          if (defaultTargetPlatform ==
                              TargetPlatform.windows) ...[
                            _choices('自动切换系统 HDR', s.windowsHdrSwitch, const {
                              WindowsHdrSwitch.off: '关闭',
                              WindowsHdrSwitch.fullscreenOnly: '仅全屏',
                              WindowsHdrSwitch.always: '始终自动',
                            }, controller.setWindowsHdrSwitch),
                            const Text(
                              '播放 HDR 或杜比视界视频时，自动开启当前显示器的 HDR，退出对应播放模式后恢复。切换时整个屏幕可能短暂黑屏。关闭此项仍可使用已手动开启的 HDR。',
                              style: TextStyle(fontSize: 12),
                            ),
                          ],
                          _choices('优先视频编码', s.preferredVideoCodec, const {
                            VideoCodecPreference.h264: 'H.264 / AVC（默认）',
                            VideoCodecPreference.hevc: 'H.265 / HEVC',
                            VideoCodecPreference.av1: 'AV1',
                            VideoCodecPreference.dolbyVision: '杜比视界 / dvh1',
                          }, controller.setPreferredVideoCodec),
                          const Text(
                            '用于视频和影视：先选择可用清晰度，再选择编码。直播在播放页独立选择协议、格式与编码；杜比实际显示效果取决于设备和输出。',
                            style: TextStyle(fontSize: 12),
                          ),
                          _choices('优先音质', s.preferredAudioQuality, {
                            for (final quality in AudioQualityPreference.values)
                              quality: quality.label,
                          }, controller.setPreferredAudioQuality),
                          const Text(
                            '适用于视频和影视；优先所选音质，缺少时回退到普通 AAC。下次加载播放源时生效。',
                          ),
                        ]),
                      if (widget.category == SettingsCategory.danmaku)
                        _section('弹幕', [
                          DanmakuSettingsControls(
                            settings: s,
                            save: (change) async {
                              await controller.update(change);
                            },
                          ),
                        ]),
                      if (widget.category == SettingsCategory.subtitles)
                        _section('字幕', [
                          _toggle(
                            '默认显示字幕',
                            s.subtitlesEnabled,
                            controller.setSubtitlesEnabled,
                            '存在可用字幕时自动选择',
                          ),
                          _slider(
                            '字幕字号',
                            s.subtitleFontScale,
                            .5,
                            2,
                            controller.setSubtitleFontScale,
                            '×',
                          ),
                          _slider(
                            '字幕背景不透明度',
                            s.subtitleBackgroundOpacity,
                            0,
                            1,
                            controller.setSubtitleBackgroundOpacity,
                          ),
                          _slider(
                            '字幕底部距离',
                            s.subtitleBottomPadding,
                            0,
                            240,
                            controller.setSubtitleBottomPadding,
                            ' px',
                          ),
                        ]),
                      if (widget.category == SettingsCategory.sponsorBlock)
                        _section('空降助手', [
                          const Text(
                            '开启后向所选服务器查询当前视频片段，不传账号。默认手动提示并选中全部类别，也可关闭或改为自动跳过。',
                          ),
                          _choices('工作模式', s.sponsorBlockMode, const {
                            SponsorBlockMode.disabled: '关闭',
                            SponsorBlockMode.manual: '手动提示',
                            SponsorBlockMode.automatic: '自动跳过',
                          }, controller.setSponsorBlockMode),
                          SponsorBlockServerSetting(
                            serverUrl: s.sponsorBlockServerUrl,
                            contentPadding: EdgeInsets.zero,
                            onChanged: (value) => _save(
                              () => controller.setSponsorBlockServerUrl(value),
                            ),
                          ),
                          _slider(
                            '跳过按钮底部距离',
                            s.sponsorBlockBottomPadding,
                            0,
                            240,
                            controller.setSponsorBlockBottomPadding,
                            ' px',
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final entry in const {
                                'sponsor': '赞助广告',
                                'intro': '片头',
                                'outro': '片尾',
                                'selfpromo': '自我推广',
                                'interaction': '互动提醒',
                                'preview': '预告',
                              }.entries)
                                FilterChip(
                                  label: Text(entry.value),
                                  selected: s.sponsorBlockCategories.contains(
                                    entry.key,
                                  ),
                                  onSelected: (selected) => _save(
                                    () => controller.setSponsorBlockCategories(
                                      selected
                                          ? [
                                              ...s.sponsorBlockCategories,
                                              entry.key,
                                            ]
                                          : s.sponsorBlockCategories
                                                .where((v) => v != entry.key)
                                                .toList(),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ]),
                      if (widget.category == SettingsCategory.about)
                        _section('关于', [
                          _toggle(
                            '检查预发布更新',
                            s.checkPrereleaseUpdates,
                            controller.setCheckPrereleaseUpdates,
                            '开启后，手动和自动检查更新都会包含预发布版本（pre-release）。',
                          ),
                          const _AboutSettingsContent(),
                          const SizedBox(height: 12),
                          ..._usageNotice,
                        ]),
                    ],
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

final class _AboutSettingsContent extends ConsumerWidget {
  const _AboutSettingsContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final version = ref.watch(installedAppVersionProvider);
    final update = ref.watch(appUpdateControllerProvider);
    final controller = ref.read(appUpdateControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('一个专注观看体验的跨平台 Bilibili 第三方客户端'),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('BiliSail（哔帆）'),
          subtitle: Text(
            version.value?.label ?? (version.hasError ? '版本信息暂不可用' : '正在读取版本…'),
          ),
          onTap: () => showAboutDialog(
            context: context,
            applicationName: 'BiliSail（哔帆）',
            applicationVersion: version.value?.label ?? '',
            children: const [
              Text('一个专注观看体验的跨平台 Bilibili 第三方客户端'),
              SizedBox(height: 12),
              ..._usageNotice,
            ],
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Row(
            children: [
              Icon(
                Icons.star_border_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 6),
              const Flexible(child: Text('在 GitHub 上点亮 Star')),
            ],
          ),
          subtitle: Text(AppUpdateLinks.repository.toString()),
          trailing: const Icon(Icons.open_in_new),
          onTap: () async {
            final opened = await controller.openRepository();
            if (!opened && context.mounted) {
              showAppNotice(context, '无法打开浏览器，请复制 GitHub 地址访问');
            }
          },
        ),
        if (TelevisionScope.maybeOf(context) case final scope?) ...[
          TextButton.icon(
            onPressed: () =>
                copyUpdateUrl(context, AppUpdateLinks.repository, 'GitHub 地址'),
            icon: const Icon(Icons.copy),
            label: const Text('复制 GitHub 地址'),
          ),
          Text(_apkArchitectures(scope.abis)),
        ],
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: update.checking
              ? null
              : () => unawaited(controller.checkManually()),
          icon: update.checking
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_alt),
          label: Text(update.checking ? '正在检查更新…' : '检查更新'),
        ),
        const SizedBox(height: 8),
        const Text('每天首次打开应用时会自动检查更新，每个新版本（含构建号）仅自动提醒一次。'),
        if (update.message case final message?) ...[
          const SizedBox(height: 8),
          Text(message),
        ],
      ],
    );
  }
}

String _apkArchitectures(List<String> abis) {
  if (abis.isEmpty) return '设备 APK 架构暂不可用';
  final available = [
    if (abis.contains('arm64-v8a')) 'arm64（arm64-v8a）',
    if (abis.contains('armeabi-v7a')) 'armv7（armeabi-v7a）',
  ];
  final official = available.isEmpty
      ? '无匹配的正式 APK'
      : '可用 APK 架构：${available.join('、')}';
  return abis.contains('x86_64') ? '$official。x86_64 仅支持本地开发测试' : official;
}

final class _SettingSlider extends StatefulWidget {
  const _SettingSlider({
    required this.title,
    required this.value,
    required this.min,
    required this.max,
    required this.suffix,
    required this.save,
    this.continuous = false,
    this.enabled = true,
    this.divisions,
    this.fractionDigits,
    this.zeroLabel,
  });
  final String title, suffix;
  final String? zeroLabel;
  final double value, min, max;
  final Future<void> Function(double) save;
  final bool continuous;
  final bool enabled;
  final int? divisions;
  final int? fractionDigits;
  @override
  State<_SettingSlider> createState() => _SettingSliderState();
}

final class _SettingSliderState extends State<_SettingSlider> {
  double? _draft;
  @override
  Widget build(BuildContext context) {
    final value = (_draft ?? widget.value).clamp(widget.min, widget.max);
    String formatValue(double value) {
      final zeroLabel = widget.zeroLabel;
      if (value == 0 && zeroLabel != null) return zeroLabel;
      final digits = widget.fractionDigits ?? (value < 4 ? 2 : 0);
      return '${value.toStringAsFixed(digits)}${widget.suffix}';
    }

    if (TelevisionScope.active(context)) {
      if (!widget.enabled) {
        return Text('${widget.title} · ${formatValue(value)}（当前不可调）');
      }
      final range = widget.max - widget.min;
      final divisions =
          widget.divisions ?? (range * (widget.max <= 3 ? 20 : 1)).round();
      return TelevisionStepSlider(
        label: widget.title,
        suffix: widget.suffix,
        zeroLabel: widget.zeroLabel,
        value: value,
        min: widget.min,
        max: widget.max,
        divisions: divisions,
        fractionDigits:
            widget.fractionDigits ?? (range / divisions < 1 ? 2 : 0),
        save: widget.save,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${widget.title} · ${formatValue(value)}'),
        Slider(
          value: value,
          semanticFormatterCallback: widget.zeroLabel == null
              ? null
              : formatValue,
          min: widget.min,
          max: widget.max,
          divisions: widget.continuous
              ? null
              : widget.divisions ??
                    ((widget.max - widget.min) * (widget.max <= 3 ? 20 : 1))
                        .round(),
          onChanged: widget.enabled ? (v) => setState(() => _draft = v) : null,
          onChangeEnd: widget.enabled
              ? (v) async {
                  await widget.save(v);
                  if (mounted) setState(() => _draft = null);
                }
              : null,
        ),
      ],
    );
  }
}
