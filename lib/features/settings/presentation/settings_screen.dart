import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/android_playback_links.dart';
import '../../../core/platform/system_media_volume.dart';
import '../../../core/platform/windows_media_controls.dart';
import '../../../core/presentation/page_back_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/content_filter.dart';
import '../../../domain/shortcut_command.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/android_audio_output_settings.dart';
import '../../../shared/ui/mobile_mini_player_settings.dart';
import '../../../shared/ui/network_quality_settings.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/danmaku_settings_controls.dart';
import '../../../shared/ui/full_screen_direction_setting.dart';
import '../../../shared/ui/page_tab_style.dart';
import '../../../shared/ui/page_toolbar.dart';
import '../../../shared/ui/paging_tab_strip.dart';
import '../../../shared/ui/playback_rate_options_setting.dart';
import '../../../shared/ui/player_controls_mode_setting.dart';
import '../../../shared/ui/retained_tab_view.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../shared/ui/sponsor_block_server_setting.dart';
import '../../../shared/ui/state_view.dart';
import '../../../shared/ui/system_font_picker.dart';
import '../../../shared/ui/television_step_slider.dart';
import '../../../shared/ui/video_continuation_setting.dart';
import '../application/app_update_controller.dart';
import '../application/settings_controller.dart';
import '../domain/app_settings.dart';
import '../domain/app_update.dart';
import '../domain/settings_category.dart';
import 'android_link_settings.dart';
import 'app_icon_settings.dart';
import 'app_update_host.dart';
import 'update_download_panel.dart';
import 'video_output_setting.dart';
import 'cdn_settings_tile.dart';
import 'home_tab_settings.dart';
import 'keyword_filter_tile.dart';
import 'log_export_button.dart';
import 'playback_cache_settings_tile.dart';
import 'quick_setup_screen.dart';
import 'recommendation_settings_section.dart';
import 'responsive_layout_settings_controls.dart';
import 'settings_directory.dart';
import 'settings_search.dart';
import 'settings_theme_picker.dart';
import 'shortcut_settings_section.dart';

part 'settings_search_index.dart';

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
    this.category,
    this.onDirectory,
    this.onExit,
    this.onCategoryChanged,
  });
  final SettingsCategory? category;
  final VoidCallback? onDirectory, onExit;
  final ValueChanged<SettingsCategory>? onCategoryChanged;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

final class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late SettingsCategory _category =
      widget.category ?? SettingsCategory.appearance;
  bool? _detail;
  final _searchTarget = ValueNotifier<_SearchTarget?>(null);
  final _officialSkip = GlobalKey();
  final _imageCache = GlobalKey();
  late GlobalKey? _pendingAnchor = widget.category == SettingsCategory.cache
      ? _imageCache
      : null;
  SettingsCategory? _requested;

  void _revealAfterLayout() {
    final key = _pendingAnchor;
    if (key == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingAnchor != key) return;
      final target = key.currentContext;
      if (target == null || !WorkspaceActivity.isActive(target)) return;
      _pendingAnchor = null;
      Scrollable.ensureVisible(target, alignment: .35);
    });
  }

  void _directory() {
    setState(() => _detail = false);
    if (widget.category != null) widget.onDirectory?.call();
  }

  final _categoryPages = <SettingsCategory, _SettingsCategoryPage>{};
  bool _resetting = false;
  bool _transferring = false;
  // The retained settings page must not own the home channel strip's progress.
  late final _progress = TabPagingProgress(_category.index.toDouble());

  @override
  void didUpdateWidget(SettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.category != widget.category) {
      // Explicit legacy links to cache target the original image preference.
      if (_requested != widget.category) {
        _pendingAnchor = widget.category == SettingsCategory.cache
            ? _imageCache
            : null;
      }
      _requested = null;
      _detail = widget.category != null;
      _category = widget.category ?? _category;
    }
  }

  @override
  void dispose() {
    _searchTarget.dispose();
    _progress.dispose();
    super.dispose();
  }

  void _selectCategory(SettingsCategory category, {GlobalKey? anchor}) {
    _pendingAnchor = anchor;
    _requested = category;
    final onChanged = widget.onCategoryChanged;
    if (onChanged == null ||
        (category == _category && anchor != null && _detail == true)) {
      setState(() {
        _category = category;
        _detail = true;
      });
    } else {
      onChanged(category);
    }
  }

  Future<void> _searchSettings() async {
    final settings = ref.read(settingsControllerProvider).value;
    if (settings == null) return;
    final controller = ref.read(settingsControllerProvider.notifier);
    final index = [
      for (final category in settingsDirectoryOrder)
        ..._sectionResults(
          context,
          category,
          _SettingsSections(
            context,
            ref,
            _page(category),
            indexing: true,
          ).rows(settings, controller),
        ),
    ];
    final result = await showSettingsSearch(context, index);
    if (!mounted || result == null || !WorkspaceActivity.isActive(context)) {
      return;
    }
    final target = _SearchTarget(result);
    _searchTarget.value = target;
    _selectCategory(result.category, anchor: target.key);
  }

  Future<void> _settingsFile(String action) async {
    if (_transferring || _resetting) return;
    setState(() => _transferring = true);
    final exporting = action == 'export-settings';
    final viewId = View.of(context).viewId;
    final controller = ref.read(settingsControllerProvider.notifier);
    try {
      if (exporting) {
        final saved = await controller.exportSettings(viewId);
        if (mounted && saved) {
          showAppNotice(context, '设置已导出为 JSON 文件，包含过滤关键词，请妥善保管');
        }
        return;
      }
      final draft = await ref.read(settingsFileRepositoryProvider).open(viewId);
      if (!mounted || draft == null || !WorkspaceActivity.isActive(context)) {
        return;
      }
      final confirmed = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('导入设置'),
          content: const Text(
            '将覆盖当前的外观、播放、快捷键和过滤规则等偏好，包括剪贴板识别和上报开关。请只导入可信的设置文件。\n\n'
            '保留本机的应用图标、普通或电视模式、空降助手服务器和更新镜像。账号、历史记录和下载内容不受影响。',
          ),
          actions: [
            TextButton(
              autofocus: TelevisionScope.active(context),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('确认导入'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      await controller.importSettings(draft);
      if (mounted) showAppNotice(context, '设置已导入');
    } on AppFailure catch (error) {
      if (mounted) showAppNotice(context, error.message);
    } catch (_) {
      if (mounted) {
        showAppNotice(
          context,
          exporting ? '导出设置失败，请检查保存位置后重试' : '导入设置失败，当前设置未更改',
        );
      }
    } finally {
      if (mounted) setState(() => _transferring = false);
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

  Widget _toolbar({
    required bool loaded,
    required bool wide,
    required bool compact,
    required bool showSetupLabel,
    required bool detail,
    required bool tv,
  }) {
    final integrated = PageToolbarLeading.integratedOf(context);
    final showCategory = detail || (integrated && !tv && wide);
    final theme = Theme.of(context);
    final back = detail ? _directory : widget.onExit;
    final canReset = !_resetting && !_transferring && loaded;
    final showLabels = wide && !tv;
    final searchAction = showLabels
        ? TextButton.icon(
            key: const ValueKey('settings-search'),
            onPressed: canReset ? _searchSettings : null,
            icon: const Icon(BiliIcons.search),
            label: const Text('搜索设置'),
          )
        : IconButton(
            key: const ValueKey('settings-search'),
            tooltip: '搜索设置',
            onPressed: canReset ? _searchSettings : null,
            icon: const Icon(BiliIcons.search),
          );
    final fileAction = PopupMenuButton<String>(
      key: const ValueKey('settings-files'),
      tooltip: '导入与导出设置',
      enabled: canReset,
      onSelected: _settingsFile,
      itemBuilder: (_) => LogExportButton.fileItems(canReset),
      icon: showLabels ? null : const Icon(Icons.import_export),
      borderRadius: BorderRadius.circular(20),
      child: !showLabels
          ? null
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.import_export,
                    size: 18,
                    color: canReset
                        ? theme.colorScheme.primary
                        : theme.disabledColor,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '导入导出',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: canReset
                          ? theme.colorScheme.primary
                          : theme.disabledColor,
                    ),
                  ),
                ],
              ),
            ),
    );
    final setupAction = showSetupLabel
        ? TextButton.icon(
            key: const ValueKey('quick-setup'),
            onPressed: canReset ? () => showQuickSetup(context) : null,
            icon: const Icon(Icons.tune),
            label: const Text('快速设置'),
          )
        : IconButton(
            key: const ValueKey('quick-setup'),
            tooltip: '快速设置',
            onPressed: canReset ? () => showQuickSetup(context) : null,
            icon: const Icon(Icons.tune),
          );
    final logAction = LogExportButton(
      key: const ValueKey('settings-log-action'),
      compact: compact,
      overflow: compact && !tv,
      onReset: canReset ? _resetSettings : null,
      onSettingsFile: canReset ? _settingsFile : null,
    );
    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: EdgeInsets.only(
          left: back != null && !integrated
              ? 4
              : compact
              ? 16
              : 20,
          right: compact ? 6 : 16,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: PageTabStyle.integratedBarHeight,
          ),
          child: Row(
            children: [
              if (back != null && !integrated) BackButton(onPressed: back),
              Expanded(
                child: ContentTransition.arrival(
                  part: ArrivalPart.header,
                  child: ContentTransition(
                    identity: showCategory ? _category.directoryEntry : null,
                    motion: ContentMotion.label,
                    child: Text(
                      showCategory
                          ? _category.directoryLabel
                          : integrated
                          ? '全部分类'
                          : '设置',
                      key: const ValueKey('settings-page-title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              if (!tv) searchAction,
              if (!detail && !tv) setupAction,
              if (!compact && !tv) fileAction,
              if (!tv) logAction,
              if (!compact || tv)
                if (compact)
                  IconButton(
                    key: const ValueKey('reset-settings'),
                    tooltip: '恢复默认设置',
                    onPressed: canReset ? _resetSettings : null,
                    icon: const Icon(Icons.restore),
                  )
                else
                  TextButton.icon(
                    key: const ValueKey('reset-settings'),
                    onPressed: canReset ? _resetSettings : null,
                    icon: const Icon(Icons.restore),
                    label: const Text('恢复默认设置'),
                  ),
              // On TV, Up from the first category must reach reset first.
              if (tv) searchAction,
              if (tv) setupAction,
              if (tv) fileAction,
              if (tv) logAction,
            ],
          ),
        ),
      ),
    );
  }

  Widget _content() => RetainedTabView<SettingsCategory>(
    tabs: SettingsCategory.values,
    value: _category,
    swipeEnabled: false,
    animateSelection: (_, _) => false,
    viewKey: const ValueKey('settings-detail-pages'),
    progress: _progress,
    onChanged: _selectCategory,
    pageConfiguration: SettingsCategory.values,
    pageBuilder: (context, category, active) => _page(category),
  );

  _SettingsCategoryPage _page(SettingsCategory category) =>
      _categoryPages.putIfAbsent(
        category,
        () => _SettingsCategoryPage(
          search: _searchTarget,
          category: category,
          officialSkip: _officialSkip,
          imageCache: _imageCache,
          showOfficialSkip: () {
            _selectCategory(SettingsCategory.playback, anchor: _officialSkip);
          },
        ),
      );

  Widget _overlayTabs(BuildContext context) {
    return SizedBox(
      height: PageTabStyle.integratedBarHeight,
      child: LayoutBuilder(
        builder: (context, bounds) => CustomSingleChildLayout(
          delegate: ToolbarLayout.tabs(context, bounds.maxWidth),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: PagingTabStrip<SettingsCategory>(
              tabs: const [
                SettingsCategory.danmaku,
                SettingsCategory.subtitles,
              ],
              value: _category,
              progress: _progress,
              progressTabs: SettingsCategory.values,
              itemKey: (c) => ValueKey('settings-overlay-${c.name}'),
              buttonStyle: PageTabStyle.buttonStyle(context, fontSize: 14),
              labelBuilder: (context, c) => PageTabStyle.label(c.label),
              onSelected: _selectCategory,
            ),
          ),
        ),
      ),
    );
  }

  Widget _standardLayout({
    required bool wide,
    required bool index,
    required bool active,
  }) {
    final integrated = PageToolbarLeading.integratedOf(context);
    final pages = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide && integrated) const SizedBox(height: 8),
        if (wide && !integrated)
          Padding(
            padding: const EdgeInsets.only(top: 18, bottom: 12),
            child: ContentTransition(
              identity: _category.directoryEntry,
              motion: ContentMotion.label,
              child: Text(
                _category.directoryLabel,
                style: Theme.of(context).textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        if (_category.directoryEntry == SettingsCategory.danmaku)
          _overlayTabs(context),
        Expanded(key: const ValueKey('settings-pages'), child: _content()),
      ],
    );
    final layout = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1112),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: wide ? 20 : 12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (wide || index)
                Positioned(
                  left: 0,
                  right: wide ? null : 0,
                  width: wide ? 198 : null,
                  top: wide ? 18 : 0,
                  bottom: wide ? 18 : 0,
                  child: SettingsDirectory(
                    wide: wide,
                    selected: _category,
                    onSelected: _selectCategory,
                  ),
                ),
              Positioned.fill(
                key: const ValueKey('settings-content'),
                left: wide ? 218 : 0,
                child: Visibility(
                  visible: !index,
                  maintainState: true,
                  child: WorkspaceActivity(
                    active: active && !index,
                    child: ContentTransition(
                      identity: wide ? _category.directoryEntry : null,
                      motion: ContentMotion.replace,
                      child: pages,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return ContentTransition(
      identity: index,
      motion: index ? ContentMotion.back : ContentMotion.forward,
      child: layout,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      2.0,
    );
    final active = WorkspaceActivity.isActive(context);
    final loaded = ref.watch(
      settingsControllerProvider.select((s) => s.hasValue),
    );
    if (active && loaded) {
      _revealAfterLayout();
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760 * scale;
        _detail ??= widget.category != null || wide || tv;
        final index = !tv && !wide && _detail != true;
        final detail = !tv && !wide && !index;
        final back = detail ? _directory : widget.onExit;
        return PageBackHandler(
          enabled: back != null,
          onBack: () {
            back?.call();
            return back != null;
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(
                loaded: loaded,
                wide: wide,
                compact: bounds.maxWidth < 600 * scale,
                showSetupLabel: bounds.maxWidth >= 360 * scale,
                detail: detail,
                tv: tv,
              ),
              const Divider(height: 1),
              Expanded(
                child: tv
                    ? _TelevisionCategories(
                        category: _category,
                        onSelected: _selectCategory,
                        child: _content(),
                      )
                    : _standardLayout(wide: wide, index: index, active: active),
              ),
            ],
          ),
        );
      },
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

final class _SettingsCategoryPage extends ConsumerWidget {
  const _SettingsCategoryPage({
    required this.category,
    required this.officialSkip,
    required this.imageCache,
    required this.showOfficialSkip,
    required this.search,
  });
  final GlobalKey officialSkip, imageCache;
  final VoidCallback showOfficialSkip;
  final SettingsCategory category;
  final ValueListenable<_SearchTarget?> search;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(settingsControllerProvider.notifier);
    final tv = TelevisionScope.active(context);
    return ListView(
      key: PageStorageKey('settings-${category.name}'),
      primary: false,
      padding: tv
          ? const EdgeInsets.all(16)
          : EdgeInsets.only(
              top: 10,
              bottom: 24 + MediaQuery.paddingOf(context).bottom,
            ),
      children: [
        ref
            .watch(settingsControllerProvider)
            .when(
              loading: () => const StateView.loading(),
              error: (_, _) => StateView.error(
                message: '设置加载失败',
                onAction: () => ref.invalidate(settingsControllerProvider),
              ),
              data: (s) => ValueListenableBuilder(
                valueListenable: search,
                builder: (context, target, child) => SettingsRowDecoration(
                  target: target?.result.category == category
                      ? target?.result
                      : null,
                  decorate: (row) =>
                      target?.highlight(context, category, row) ?? row,
                  child: child ?? const SizedBox.shrink(),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _SettingsSections(
                    context,
                    ref,
                    this,
                  ).rows(s, controller),
                ),
              ),
            ),
      ],
    );
  }
}

/// Build the same row descriptions for the active page and for search. Indexing
/// does not mount offscreen controls, register listeners or start requests.
final class _SettingsSections {
  _SettingsSections(
    this.context,
    this.ref,
    this.widget, {
    this.indexing = false,
  });
  final BuildContext context;
  final WidgetRef ref;
  final _SettingsCategoryPage widget;
  final bool indexing;

  T _option<T>(Provider<T> provider) =>
      indexing ? ref.read(provider) : ref.watch(provider);

  List<Widget> rows(AppSettings s, SettingsController controller) =>
      switch (widget.category) {
        SettingsCategory.appearance => _appearance(s, controller),
        SettingsCategory.layout => _layout(s, controller),
        SettingsCategory.recommendation => _recommendation(s, controller),
        SettingsCategory.playback => _playback(s, controller),
        SettingsCategory.quality => _quality(s, controller),
        SettingsCategory.controls => _controls(s, controller),
        SettingsCategory.danmaku => _danmaku(s, controller),
        SettingsCategory.subtitles => _subtitles(s, controller),
        SettingsCategory.sponsorBlock => _sponsor(s, controller),
        SettingsCategory.shortcuts => _shortcuts(s, controller),
        SettingsCategory.cache => _cache(s, controller),
        SettingsCategory.about => _about(s, controller),
      };
  Future<void> _save(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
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
  Widget _choices<T extends Object>(
    String title,
    T value,
    Map<T, String> choices,
    Future<void> Function(T) save, {
    bool enabled = true,
    bool menu = false,
  }) => SettingChoice<T>(
    title: title,
    value: value,
    choices: choices,
    menu: menu,
    onChanged: enabled ? (v) => _save(() => save(v)) : null,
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

  List<Widget> _shortcuts(AppSettings s, SettingsController controller) => [
    ShortcutSettingsSection(
      grouped: true,
      settings: s.shortcuts,
      save: (value) => controller.setShortcuts(value),
    ),

    SettingsGroup('鼠标滚轮', [
      _choices('滚动动画', s.wheelScrollAnimation, const {
        WheelScrollAnimation.spring: '原有弹簧',
        WheelScrollAnimation.chromium: 'Chromium 平滑',
        WheelScrollAnimation.multiplatform: '多平台平滑',
      }, controller.setWheelScrollAnimation),
      const Text('用于桌面鼠标滚轮，切换时保留当前滚动位置。', style: TextStyle(fontSize: 12)),
      if (s.wheelScrollAnimation == WheelScrollAnimation.chromium)
        _choices('Chromium 动画类型', s.chromiumScrollCurve, const {
          ChromiumScrollCurve.easeInOut: 'EaseInOut',
          ChromiumScrollCurve.impulse: 'Impulse',
        }, controller.setChromiumScrollCurve),
      if (s.wheelScrollAnimation == WheelScrollAnimation.multiplatform)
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
      if (s.wheelScrollAnimation != WheelScrollAnimation.spring) ...[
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
        key: const ValueKey('reset-wheel-scroll-parameters'),
        onPressed:
            s.chromiumScrollCurve == ChromiumScrollCurve.easeInOut &&
                s.wheelScrollDistanceMultiplier == 1 &&
                s.wheelScrollDurationMultiplier ==
                    defaultWheelScrollDurationMultiplier
            ? null
            : () => _save(controller.resetWheelScrollParameters),
        child: const Text('恢复默认滚动参数'),
      ),
      if (s.wheelScrollAnimation == WheelScrollAnimation.spring) ...[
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
              : () => _save(() => controller.setWheelDampingRatio(1.3)),
          child: const Text('恢复默认阻尼比'),
        ),
      ],
    ]),
  ];

  List<Widget> _subtitles(AppSettings s, SettingsController controller) => [
    SettingsGroup('字幕显示', [
      _choices(
        '自动开启字幕',
        s.subtitlePreference,
        SubtitlePreference.choices,
        controller.setSubtitlePreference,
        menu: true,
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
  ];

  List<Widget> _about(AppSettings s, SettingsController controller) => [
    SettingsGroup('版本与更新', [
      _toggle(
        '检查预发布更新',
        s.checkPrereleaseUpdates,
        controller.setCheckPrereleaseUpdates,
        '开启后，手动和自动检查更新都会包含预发布版本（pre-release）。',
      ),
      const _AboutSettingsContent(),
    ]),
    const SettingsGroup('使用声明', _usageNotice),
  ];

  List<Widget> _recommendation(
    AppSettings s,
    SettingsController controller,
  ) => [
    RecommendationSettingsSection(
      settings: s.recommendations,
      defaultSettings: _option(settingsDefaultsProvider).recommendations,
      save: (change) => controller.update(
        (current) =>
            current.copyWith(recommendations: change(current.recommendations)),
      ),
    ),
    SettingsGroup('评论与动态过滤', [
      KeywordFilterTile(
        label: '评论关键词',
        words: s.commentFilter.keywords,
        emptyText: '未设置。匹配评论正文和楼中楼回复。',
        onChanged: (words) => _save(
          () => controller.update(
            (current) => current.copyWith(
              commentFilter: current.commentFilter.copyWith(keywords: words),
            ),
          ),
        ),
      ),
      _toggle(
        '屏蔽带货评论',
        s.commentFilter.blockGoods,
        (value) => controller.update(
          (current) => current.copyWith(
            commentFilter: current.commentFilter.copyWith(blockGoods: value),
          ),
        ),
        '隐藏带有商品链接的评论和回复。',
      ),
      KeywordFilterTile(
        label: '动态关键词',
        words: s.dynamicFilter.keywords,
        emptyText: '未设置。匹配动态正文、标题和转发的原动态。',
        onChanged: (words) => _save(
          () => controller.update(
            (current) => current.copyWith(
              dynamicFilter: current.dynamicFilter.copyWith(keywords: words),
            ),
          ),
        ),
      ),
      _toggle(
        '屏蔽带货动态',
        s.dynamicFilter.blockGoods,
        (value) => controller.update(
          (current) => current.copyWith(
            dynamicFilter: current.dynamicFilter.copyWith(blockGoods: value),
          ),
        ),
        '隐藏含商品卡片或商品链接的动态，包括转发。',
      ),
      const Text(
        '关键词按普通文本匹配，忽略大小写。保存后立即筛选已加载的内容。',
        style: TextStyle(fontSize: 12),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => _save(
            () => controller.update(
              (current) => current.copyWith(
                commentFilter: const ContentFilter.disabled(),
                dynamicFilter: const ContentFilter.disabled(),
              ),
            ),
          ),
          child: const Text('恢复评论与动态过滤默认设置'),
        ),
      ),
    ]),
  ];

  List<Widget> _danmaku(AppSettings s, SettingsController controller) => [
    DanmakuSettingsControls(
      grouped: true,
      settings: s,
      save: (change) async {
        await controller.update(change);
      },
    ),
    SettingsGroup('直播间', [
      _toggle(
        '长期保留 SC（醒目留言）',
        s.keepLiveSuperChats,
        controller.setKeepLiveSuperChats,
        '本次观看期间，SC 到期后从聊天顶部消失，仍可在 SC 页查看最近 100 条。已撤回的留言会移除。',
      ),
    ]),
  ];

  List<Widget> _appearance(AppSettings s, SettingsController controller) {
    final tv = TelevisionScope.active(context);
    final device = TelevisionScope.maybeOf(context);
    final television = SettingsGroup('电视与设备', [
      if (device case final scope?) ...[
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
          (v) => controller.setTvSafeInsetPercent(v.round()),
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
          const Text('节省模式下弹幕同屏最多 30 条，新启动的下载并发上限为 1 项，正在下载的任务不会中断。'),
        if (scope.enabled)
          const Text('电视使用左侧导航和沉浸式播放。触摸手势、鼠标与滚轮选项仅在使用对应设备时生效。'),
      ],
    ]);
    return [
      if (tv) television,
      SettingsGroup('应用主题', [
        if (tv)
          _choices(
            '应用主题',
            s.theme,
            SettingsThemePicker.labels,
            controller.setTheme,
          ),

        if (!tv)
          SettingsThemePicker(
            value: s.theme,
            onChanged: (v) => _save(() => controller.setTheme(v)),
          ),
        if (_option(appIconServiceProvider).surface !=
            AppIconSurface.unsupported)
          AppIconSettings(value: s.appIcon),
      ]),
      SettingsGroup('字体与缩放', [
        _choices(
          '界面字体',
          s.font,
          {
            AppFontPreference.douyinSans: '抖音美好体',
            AppFontPreference.system: '系统默认',
            if (s.font == AppFontPreference.installed)
              AppFontPreference.installed: s.systemFontFamily,
          },
          controller.setFont,
          menu: true,
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: SystemFontPicker(
            family: s.font == AppFontPreference.installed
                ? s.systemFontFamily
                : null,
            onSelected: (family) =>
                _save(() => controller.setSystemFont(family)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '字体预览：哔哩哔哩 BiliSail（哔帆） · Aa 0123456789',
              style: TextStyle(fontFamily: s.fontFamily, fontSize: 17),
            ),
          ),
        ),
        _choices(
          '界面缩放',
          s.interfaceScale,
          {
            for (final scale in InterfaceScalePreference.values)
              scale: scale.percent == null ? '自动' : '${scale.percent}%',
          },
          controller.setInterfaceScale,
          menu: true,
        ),
        const Text(
          '自动跟随桌面或系统缩放。手动倍率基于平台原有的界面大小。',
          style: TextStyle(fontSize: 12),
        ),
        _toggle(
          '全局过渡动画',
          s.transitionAnimations,
          controller.setTransitionAnimations,
          '为页头、标签、筛选、评论、私信、信息面板和操作提示等添加过渡。关闭后保留原有翻页、滚动和播放控件动效。',
        ),
        _toggle(
          '显示全文提示',
          s.fullTextTooltips,
          controller.setFullTextTooltips,
          '悬停或长按视频标题、搜索词等文字时，显示完整内容。',
        ),
      ]),
      SettingsGroup('屏幕与方向', [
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
          TelevisionScope.maybeOf(context)?.televisionDisplay == true ||
                  TelevisionScope.active(context)
              ? '电视设备默认横屏。选择自动时跟随系统方向，全屏播放沿用应用方向。'
              : '自动模式下，手机浏览时保持竖屏，其他设备跟随系统方向或窗口尺寸。固定方向适用于普通页面。',
          style: const TextStyle(fontSize: 12),
        ),
      ]),
      if (!tv && device != null) television,
    ];
  }

  Widget _breakpoint(
    AppSettings s,
    SettingsController controller,
    LayoutBreakpoint field,
  ) => ResponsiveLayoutSettingsControls(
    field: field,
    settings: s.responsiveLayout,
    onVideoGridChanged: controller.setVideoGridMinWidths,
    onNavigationChanged: controller.setNavigationBreakpoints,
    onPlaybackChanged: controller.setPlaybackSideBySideWidth,
  );

  List<Widget> _layout(AppSettings s, SettingsController controller) => [
    SettingsGroup('工作区', [
      _choices('页面导航模式', s.navigationMode, const {
        WorkspaceNavigationMode.singlePage: '单标签页',
        WorkspaceNavigationMode.dualTabs: '双标签页',
        WorkspaceNavigationMode.multipleTabs: '多标签页',
      }, controller.setNavigationMode),
      const Text(
        '各平台默认使用单标签页。单标签页按访问顺序返回，回到播放页时保留状态。双标签页在 Windows 和 macOS 使用独立播放窗口，在 Android 和 iOS 应用内切换浏览与播放。多标签页可保留多个页面。切换模式保留未关闭页面。macOS 切换到双标签页后需重启应用。',
        style: TextStyle(fontSize: 12),
      ),
      if (!TelevisionScope.active(context) &&
          TelevisionScope.maybeOf(context)?.televisionDisplay != true) ...[
        if (_option(androidPlaybackLinksProvider) case final links?)
          androidLinkSettings(context, links),
        _toggle(
          '自动识别剪贴板播放链接',
          s.recognizeClipboardLinks,
          controller.setRecognizeClipboardLinks,
          '启动或切回应用时读取剪贴板，在本地识别哔哩哔哩播放链接，确认后再联网打开。系统可能会提示剪贴板访问。',
        ),
      ],
      if (s.navigationMode == WorkspaceNavigationMode.multipleTabs)
        Padding(
          key: const SettingTitleKey('关闭标签页（可多选）'),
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
                      onSelected: (value) => _save(() => save(value)),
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
      _toggle(
        '允许多个标签页同时播放',
        s.allowConcurrentPlayback,
        s.navigationMode == WorkspaceNavigationMode.multipleTabs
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
        enabled: s.navigationMode == WorkspaceNavigationMode.multipleTabs,
        save: (value) =>
            _save(() => controller.setPlaybackTabLimit(value.round())),
      ),
      const Text(
        '设为 0 时不限制播放标签页数量。后台打开的播放标签也计入容量，调低上限不会关闭已有标签。',
        style: TextStyle(fontSize: 12),
      ),
      _toggle(
        '在播放标签页显示侧边栏',
        s.showSidebarInPlaybackTabs,
        s.navigationMode == WorkspaceNavigationMode.multipleTabs
            ? controller.setShowSidebarInPlaybackTabs
            : null,
        '仅在多标签页模式的侧边栏布局下生效，沿用浏览页的侧栏样式和收起状态。',
      ),
      if (defaultTargetPlatform == TargetPlatform.android)
        _toggle(
          '预测式返回动画',
          s.predictiveBackEnabled,
          controller.setPredictiveBackEnabled,
          '返回手势时预览上一页，仅底栏布局生效；关闭后仍可正常返回。',
        ),
    ]),
    SettingsGroup('导航栏', [
      _choices('导航栏模式', s.navigationBarMode, const {
        NavigationBarMode.automatic: '自动',
        NavigationBarMode.bottom: '底栏',
        NavigationBarMode.sidebar: '侧边栏',
      }, controller.setNavigationBarMode),
      const Text(
        '自动模式根据窗口宽度切换底栏和侧边栏；也可固定使用底栏或侧边栏。',
        style: TextStyle(fontSize: 12),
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

      _breakpoint(s, controller, LayoutBreakpoint.navigation),
    ]),
    SettingsGroup('首页标签管理', [
      HomeTabSettings(
        hidden: s.hiddenHomeTabs,
        order: s.homeTabOrder,
        onChanged: (changes) => _save(() => controller.setHomeTabs(changes)),
      ),
      if (!s.hiddenHomeTabs.contains(HomeTab.videoDynamic)) ...[
        _choices('动态页默认标签', s.defaultDynamicTab, const {
          DynamicPageTab.dynamic: '动态',
          DynamicPageTab.videoDynamic: '视频动态',
        }, controller.setDefaultDynamicTab),
        const Text(
          '首次进入动态页时打开所选标签，本次运行内保留手动切换。修改此设置后，下次进入动态页生效。',
          style: TextStyle(fontSize: 12),
        ),
      ],
    ]),
    SettingsGroup('卡片布局', [
      for (final (group, label, description) in const [
        (CardCoverGroup.home, '首页卡片封面比例', '用于首页各子标签、直播和搜索结果中的视频卡与直播卡。'),
        (CardCoverGroup.videoDynamic, '动态卡片封面比例', '用于「视频动态」的视频卡网格。'),
        (
          CardCoverGroup.mine,
          '我的卡片封面比例',
          '用于稍后再看、我的收藏、历史记录，以及个人空间和 UP 主空间收藏夹里的视频。',
        ),
      ]) ...[
        _choices(label, s.responsiveLayout.cardCoverRatioFor(group), const {
          CardCoverRatio.widescreen: '16:9',
          CardCoverRatio.standard: '4:3',
        }, (ratio) => controller.setCardCoverRatio(group, ratio)),
        Text(description, style: const TextStyle(fontSize: 12)),
      ],

      _breakpoint(s, controller, LayoutBreakpoint.grid),
    ]),
  ];

  List<Widget> _playback(AppSettings s, SettingsController controller) => [
    SettingsGroup('开始播放', [
      if (FullScreenDirectionSetting.isSupported(context))
        FullScreenDirectionSetting(
          value: s.fullScreenDirection,
          onChanged: (value) =>
              _save(() => controller.setFullScreenDirection(value)),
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
        '后台播放',
        s.backgroundPlayback,
        controller.setBackgroundPlayback,
        '允许移动端在后台继续播放；关闭后切到后台自动暂停，回到前台后需手动继续',
      ),
      if (WindowsMediaControls.isSupported)
        _toggle(
          '系统媒体控制（SMTC）',
          s.windowsMediaControls,
          controller.setWindowsMediaControls,
          '在 Windows 系统媒体面板显示播放信息，允许使用键盘和耳机的媒体键控制播放',
        ),
      MobileMiniPlayerSettings(
        settings: s,
        onUpdate: (change) => _save(() => controller.update(change)),
      ),
      if (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS)
        _toggle(
          '允许与其他应用同时播放',
          s.allowAudioMixing,
          controller.setAllowAudioMixing,
          '视频和直播可与其他应用一起播放，通话仍会暂停。能否同时出声取决于系统和其他应用',
        ),
      _toggle(
        '卡片悬停播放',
        s.videoCardHoverPlayback,
        controller.setVideoCardHoverPlayback,
        '鼠标停留在视频卡或直播卡上时静音播放预览，关闭可减少资源和流量占用',
      ),
    ]),
    SettingsGroup('连播与跳过', [
      SettingChoice<PlaybackMode>(
        title: '播放模式',
        value: s.playbackMode,
        choices: {for (final mode in PlaybackMode.values) mode: mode.label},
        menu: true,
        subtitle: '列表循环遵循当前播放顺序，随机播放时每轮重新打乱视频，分 P 顺序不变。精选和上下滑单独设置。',
        onChanged: (mode) => _save(() => controller.setPlaybackMode(mode)),
      ),
      VideoContinuationSetting(
        value: s.videoContinuation,
        onChanged: (v) => _save(() => controller.setVideoContinuation(v)),
      ),
      _toggle(
        '精选／上下滑自动连播',
        s.featuredAutoAdvance,
        controller.setFeaturedAutoAdvance,
        '播完自动播放下一条，关闭时循环当前视频',
      ),

      KeyedSubtree(
        key: widget.officialSkip,
        child: _toggle(
          '自动跳过官方片头／片尾',
          s.autoSkipPgcIntroOutro,
          controller.setAutoSkipPgcIntroOutro,
          '适用于番剧、国创和剧集，使用 B站提供的区间。空降助手自动跳过片头／片尾时也优先使用官方区间，缺失时使用空降数据。',
        ),
      ),
    ]),
    SettingsGroup('进度与续播', [
      _toggle(
        '记住播放进度',
        s.resumePlayback,
        controller.setResumePlayback,
        '登录后优先使用云端进度，无法获取时使用本地记录',
      ),
      _choices('进度上报接口', s.playbackProgressReporting, const {
        PlaybackProgressReporting.automatic: '自动',
        PlaybackProgressReporting.app: '客户端',
        PlaybackProgressReporting.web: '网页端',
      }, controller.setPlaybackProgressReporting),
      const Text(
        '自动模式下，App 推荐优先使用客户端接口，其他来源使用网页端。客户端接口需要 App 登录凭据。',
        style: TextStyle(fontSize: 12),
      ),
    ]),
    SettingsGroup('倍速', [
      PlaybackRateOptionsSetting(
        rates: s.playbackRates,
        onChanged: controller.setPlaybackRates,
      ),
      _choices(
        '默认播放倍速',
        s.defaultPlaybackRate,
        {for (final rate in s.playbackRates) rate: '${rate}x'},
        controller.setDefaultPlaybackRate,
        menu: true,
      ),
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
    ]),
  ];

  List<Widget> _quality(AppSettings s, SettingsController controller) => [
    SettingsGroup('清晰度', [
      if (_option(networkQualitySupportedProvider) &&
          !TelevisionScope.active(context))
        NetworkQualitySettings(
          settings: s,
          onUpdate: (change) => _save(() => controller.update(change)),
        )
      else ...[
        _choices(
          '视频默认清晰度',
          s.preferredQuality,
          videoQualityOptions,
          controller.setPreferredQuality,
          menu: true,
        ),
        const Text('按接口返回的可用清晰度选择；权限和片源限制仍适用', style: TextStyle(fontSize: 12)),
        _choices(
          '直播默认清晰度',
          s.preferredLiveQuality,
          AppSettings.liveQualityOptions,
          controller.setPreferredLiveQuality,
          menu: true,
        ),
      ],
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('直播流偏好'),
        subtitle: Text('${s.liveStreamPreference.label}；可在直播播放页选择并记住组合'),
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
    ]),
    SettingsGroup('视频编码与输出', [
      _choices(
        '优先视频编码',
        s.preferredVideoCodec,
        const {
          VideoCodecPreference.h264: 'H.264 / AVC（默认）',
          VideoCodecPreference.hevc: 'H.265 / HEVC',
          VideoCodecPreference.av1: 'AV1',
          VideoCodecPreference.dolbyVision: '杜比视界 / dvh1',
        },
        controller.setPreferredVideoCodec,
        menu: true,
      ),
      const Text(
        '用于视频和影视：先选择可用清晰度，再选择编码。直播在播放页独立选择协议、格式与编码；杜比实际显示效果取决于设备和输出。',
        style: TextStyle(fontSize: 12),
      ),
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
      if (VideoOutputSetting.supported) ...[
        VideoOutputSetting(
          settings: s,
          onAndroidChanged: (value) =>
              _save(() => controller.setAndroidVideoOutput(value)),
          onNativeLayerChanged: (value) =>
              _save(() => controller.setNativeVideoLayer(value)),
        ),
        Text(
          s.videoDecoding == VideoDecodingPreference.software
              ? '软件解码使用兼容渲染。切回硬件解码后恢复已保存的输出偏好。'
              : defaultTargetPlatform != TargetPlatform.android
              ? '下次打开点播视频时生效。将画面与弹幕、字幕和控件分层显示。开启超分、插帧或设备不支持时使用兼容渲染。'
              : s.androidVideoOutput ==
                    AndroidVideoOutputPreference.layeredSurface
              ? '下次打开视频时生效。Android 11 及以上支持点播视频与弹幕分层显示。Android 14 及以上支持 HEVC HDR 直出，设备不支持时使用兼容渲染。杜比、超分和插帧沿用原有处理。'
              : '保留弹幕、字幕和控件。解码直出需要设备硬解支持；HDR／杜比视界自动使用兼容渲染，其他画面异常时也可切回。',
          style: const TextStyle(fontSize: 12),
        ),
      ],
      const Text(
        '解码设置适用于视频、影视、直播、课程、离线播放和悬停预览，下次打开或重新加载播放源时生效。',
        style: TextStyle(fontSize: 12),
      ),
      if (defaultTargetPlatform == TargetPlatform.windows) ...[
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
    ]),
    SettingsGroup('画面增强', [
      _choices('超分辨率', s.superResolution, const {
        SuperResolution.off: '关闭',
        SuperResolution.efficiency: '效率',
        SuperResolution.quality: '画质',
      }, controller.setSuperResolution),
      const Text('Anime4K 修复动画线条并在放大时增强细节。画质档需要更多 GPU 资源，卡顿或发热时建议改用效率档。'),
      _toggle(
        '仅对番剧和国创自动开启',
        s.animeOnlySuperResolution,
        controller.setAnimeOnlySuperResolution,
        '关闭此限制后，所选档位也用于其他点播视频。播放器内可临时调整当前视频。',
      ),
      _toggle(
        '插帧（实验性）',
        s.frameInterpolation,
        controller.setFrameInterpolation,
        '在支持显示同步的输出上混合相邻帧，减轻运动抖动，可能出现重影。',
      ),
      const Text(
        '仅适用于兼容的 SDR 点播画面。直播、预览、HDR、解码直出和系统杜比播放器保留原有输出。',
        style: TextStyle(fontSize: 12),
      ),
    ]),
    SettingsGroup('音质与音量', [
      _choices(
        '优先音质',
        s.preferredAudioQuality,
        {
          for (final quality in AudioQualityPreference.values)
            quality: quality.label,
        },
        controller.setPreferredAudioQuality,
        menu: true,
      ),
      const Text('适用于视频和影视；优先所选音质，缺少时回退到普通 AAC。下次加载播放源时生效。'),
      if (defaultTargetPlatform == TargetPlatform.android) ...[
        _choices(
          '音频输出',
          s.androidAudioOutput.driver,
          {
            for (final driver in AndroidAudioDriver.values)
              driver: driver.label,
          },
          (driver) => controller.update(
            (c) => c.copyWith(
              androidAudioOutput: c.androidAudioOutput.copyWith(driver: driver),
            ),
          ),
          menu: true,
        ),
        Text(
          s.androidAudioOutput.driverHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        _choices(
          '音频性能模式',
          s.androidAudioOutput.mode,
          {
            for (final mode in AndroidAudioPerformanceMode.values)
              mode: mode.label,
          },
          (mode) => controller.update(
            (c) => c.copyWith(
              androidAudioOutput: c.androidAudioOutput.copyWith(mode: mode),
            ),
          ),
        ),
        Text(
          s.androidAudioOutput.modeHint,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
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
  ];

  List<Widget> _controls(AppSettings s, SettingsController controller) => [
    SettingsGroup('画面控件', [
      PlayerControlsModeSetting(
        value: s.playerControlsMode,
        doubleTapAction: s.playerDoubleTapAction,
        onChanged: (mode) =>
            unawaited(_save(() => controller.setPlayerControlsMode(mode))),
        onDoubleTapChanged: (action) =>
            unawaited(_save(() => controller.setPlayerDoubleTapAction(action))),
      ),
      _toggle(
        '隐藏控件时显示底部进度条',
        s.showCollapsedProgress,
        controller.setShowCollapsedProgress,
        '视频和影视播放时，在画面底部显示细进度条',
      ),
      _toggle(
        '高能进度条',
        s.highEnergyProgressEnabled,
        controller.setHighEnergyProgressEnabled,
        '显示视频热度曲线；有章节时优先显示章节',
      ),
      if (!TelevisionScope.active(context))
        FeaturedOverlayModeSetting(
          value: s.featuredOverlayMode,
          onChanged: (mode) =>
              unawaited(_save(() => controller.setFeaturedOverlayMode(mode))),
        ),
      _SettingSlider(
        title: '精选／上下滑背景不透明度',
        value: s.featuredOverlayBackgroundOpacity,
        min: 0,
        max: 100,
        suffix: '%',
        fractionDigits: 0,
        save: (value) =>
            _save(() => controller.setFeaturedOverlayBackgroundOpacity(value)),
      ),
    ]),
    SettingsGroup('触摸手势', [
      _toggle(
        '双指缩小视频',
        s.playerShrinkVideo,
        (v) => controller.update((c) => c.copyWith(playerShrinkVideo: v)),
        '双指缩放和移动画面，允许缩小至 0.75 倍，最大放大至 2 倍',
      ),
      _toggle(
        '中部滑动切换全屏',
        s.playerFullscreenGesture,
        (v) => controller.update((c) => c.copyWith(playerFullscreenGesture: v)),
        '触摸视频中间三分之一区域，上滑进入全屏，下滑退出',
      ),
      _toggle(
        '全屏手势反向',
        s.playerFullscreenGestureReverse,
        (v) => controller.update(
          (c) => c.copyWith(playerFullscreenGestureReverse: v),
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
    ]),
    SettingsGroup('视频互动', [
      _toggle(
        '快速收藏',
        s.quickFavorite,
        controller.setQuickFavorite,
        '开启后，点按「收藏」会保存到默认收藏夹，长按「收藏」或点按「已收藏」可选择收藏夹。关闭后，每次点按都打开选择框。',
      ),
    ]),
    SettingsGroup('播放页信息', [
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
    ]),
    SettingsGroup('左右布局', [
      _breakpoint(s, controller, LayoutBreakpoint.playback),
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
                ResponsiveLayoutSettings.minPlaybackSidebarWidth) ~/
            10,
      ),
      const Text(
        '视频、影视、直播和课程的左右布局共用，默认 380。窗口较窄时会为播放器保留空间。',
        style: TextStyle(fontSize: 12),
      ),
      for (final entry in playbackPageLabels.entries)
        _choices(
          '${entry.value}页左右布局样式',
          s.responsiveLayout.playbackSplitStyleFor(entry.key),
          playbackSplitStyleLabels,
          (style) => controller.setPlaybackSplitStyle(entry.key, style),
        ),
      const Text(
        '进入左右布局后，自动模式会在画面上下留白足够时将信息放到画面下方。',
        style: TextStyle(fontSize: 12),
      ),
    ]),
  ];

  List<Widget> _sponsor(AppSettings s, SettingsController controller) => [
    SettingsGroup('跳过方式', [
      const Text('开启后向所选服务器查询当前视频片段，不传账号。默认手动提示并选中全部类别，也可关闭或改为自动跳过。'),
      _choices('工作模式', s.sponsorBlockMode, const {
        SponsorBlockMode.disabled: '关闭',
        SponsorBlockMode.manual: '手动提示',
        SponsorBlockMode.automatic: '自动跳过',
      }, controller.setSponsorBlockMode),
      SponsorBlockServerSetting(
        serverUrl: s.sponsorBlockServerUrl,
        contentPadding: EdgeInsets.zero,
        onChanged: (value) =>
            _save(() => controller.setSponsorBlockServerUrl(value)),
      ),
      _slider(
        '跳过按钮底部距离',
        s.sponsorBlockBottomPadding,
        0,
        240,
        controller.setSponsorBlockBottomPadding,
        ' px',
      ),
    ]),
    SettingsGroup('片段类别（可多选）', [
      Wrap(
        key: const SettingTitleKey('片段类别（可多选）'),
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
              selected: s.sponsorBlockCategories.contains(entry.key),
              onSelected: (selected) => _save(
                () => controller.setSponsorBlockCategories(
                  selected
                      ? [...s.sponsorBlockCategories, entry.key]
                      : s.sponsorBlockCategories
                            .where((v) => v != entry.key)
                            .toList(),
                ),
              ),
            ),
        ],
      ),
    ]),
    SettingsGroup('官方区间', [
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('自动跳过官方片头／片尾'),
        subtitle: Text(
          '${s.autoSkipPgcIntroOutro ? "已开启" : "已关闭"} · 前往「播放与进度」设置',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: widget.showOfficialSkip,
      ),
    ]),
  ];

  List<Widget> _cache(AppSettings s, SettingsController controller) {
    final images = SettingsGroup('图片缓存', [
      KeyedSubtree(
        key: widget.imageCache,
        child: _toggle(
          '缓存图片',
          s.cacheImages,
          controller.setCacheImages,
          '当前${s.cacheImages ? "已开启" : "已关闭"}。共享封面和头像缓存，减少切换页面时的重复加载。关闭后停止读取和写入图片缓存，当前已显示的图片保留。',
        ),
      ),
    ]);
    final tv = TelevisionScope.active(context);
    return [
      if (tv) images,
      SettingsGroup('播放线路', [
        CdnSettingsTile(preference: s.mediaCdn),
        const Text(
          '自动沿用接口调度；运营商偏好优先使用返回线路，也可选择具体 CDN 节点。连接失败时尝试原始备用地址。',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        const Text('适用于视频、影视、课程和悬停预览，下次加载播放源时生效。'),

        const Text('打开线路列表后自动测速，每个地址最多读取 1 MiB。'),
      ]),
      SettingsGroup('播放缓存', [
        PlaybackCacheSettingsTile(
          value: s.playbackCache,
          save: (value) => _save(
            () => controller.update(
              (current) => current.copyWith(playbackCache: value),
            ),
          ),
        ),
      ]),
      if (!tv) images,
    ];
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
        const Text(
          '每天首次启动时自动检查更新，失败后下次启动会重试。选择「稍后再说」后次日启动仍会提醒，「跳过此版本」仅关闭该版本（含构建号）的自动提醒。',
        ),
        const UpdateDownloadPanel(),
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
    return SettingControlRow(
      title: '${widget.title} · ${formatValue(value)}',
      child: Slider(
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
    );
  }
}
