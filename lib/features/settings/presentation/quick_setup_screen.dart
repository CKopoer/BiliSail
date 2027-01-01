import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/bili_theme.dart';
import '../../../shared/ui/full_text_tooltip.dart';
import '../application/settings_controller.dart';
import '../domain/app_settings.dart';
import '../domain/settings_repository.dart';
import 'quick_setup_draft.dart';
import 'quick_setup_fields.dart';
import 'quick_setup_preview.dart';
import 'settings_theme_picker.dart';

Future<void> showQuickSetup(BuildContext context) => showAppDialog<void>(
  context: context,
  barrierDismissible: false,
  useSafeArea: false,
  builder: (context) => Padding(
    padding: EdgeInsets.only(
      top: MediaQuery.sizeOf(context).width >= 760 ? 44 : 0,
    ),
    child: const QuickSetupScreen(),
  ),
);

/// Startup owns the shell until setup finishes. Reopening from Settings uses
/// the same body in a modal route and never changes the startup marker.
class QuickSetupScreen extends ConsumerStatefulWidget {
  const QuickSetupScreen({
    super.key,
    this.entry,
    this.windowControls,
    this.dragRegion,
    this.captionInset = 0,
  });
  final QuickSetupEntry? entry;
  final Widget? windowControls, dragRegion;
  final double captionInset;

  @override
  ConsumerState<QuickSetupScreen> createState() => _QuickSetupScreenState();
}

class _QuickSetupScreenState extends ConsumerState<QuickSetupScreen> {
  late final _draft = QuickSetupDraft(
    ref.read(settingsControllerProvider).requireValue,
  );
  final _visited = <QuickSetupStep>{};
  final _expanded = <QuickSetupStep, bool>{};
  final _narrowScroll = ScrollController(keepScrollOffset: false);
  QuickSetupStep _step = QuickSetupStep.appearance;
  PlaybackSplitPage _layoutPage = PlaybackSplitPage.video;
  static final _tvSteps = QuickSetupStep.values
      .where((step) => step != QuickSetupStep.playbackLayout)
      .toList(growable: false);
  List<QuickSetupStep> _steps = QuickSetupStep.values;
  int get _index => _steps.indexOf(_step);
  bool _backwards = false;
  bool _review = false,
      _editingReview = false,
      _saving = false,
      _confirming = false;
  bool _previewOpen = true;
  ThemeData? _theme;
  (AppThemePreference, String?)? _appearance;
  bool get _startup => widget.entry != null;
  bool get _last => _step == _steps.last;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _steps = TelevisionScope.active(context) ? _tvSteps : QuickSetupStep.values;
    if (!_steps.contains(_step)) _step = QuickSetupStep.playback;
  }

  @override
  void dispose() {
    _narrowScroll.dispose();
    super.dispose();
  }

  void _togglePreview() {
    setState(() => _previewOpen = !_previewOpen);
    if (_previewOpen && _narrowScroll.hasClients) _narrowScroll.jumpTo(0);
  }

  void _go(QuickSetupStep next, {bool editing = false}) {
    if (_saving) return;
    setState(() {
      _visited.add(_step);
      _backwards = _review || next.index < _step.index;
      _step = next;
      _review = false;
      _editingReview = editing;
      _previewOpen = true;
    });
  }

  void _showReview() => setState(() => _review = true);

  void _exit() {
    if (_startup) {
      ref.read(quickSetupStartupProvider.notifier).enterWorkspace();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _save({bool skip = false}) async {
    if (_saving || !mounted) return;
    if (!_startup && (skip || _draft.count == 0)) {
      _exit();
      return;
    }
    setState(() => _saving = true);
    try {
      await ref
          .read(settingsControllerProvider.notifier)
          .commitQuickSetup(
            apply: skip || _draft.count == 0 ? null : _draft.applyTo,
            outcome: !_startup
                ? null
                : skip
                ? QuickSetupOutcome.skipped
                : QuickSetupOutcome.completed,
          );
    } on Exception {
      if (!mounted) return;
      final retry = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('设置保存失败'),
          content: Text(
            _startup ? '已保留本次修改。也可以先使用原设置，下次启动时重试。' : '已保留本次修改，请重试。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('返回编辑'),
            ),
            if (_startup)
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('本次先进入'),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('重试'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      setState(() => _saving = false);
      if (retry == true) await _save(skip: skip);
      if (retry == false) _exit();
      return;
    }
    if (mounted) _exit();
  }

  Future<void> _skip() async {
    if (_saving || _confirming) return;
    if (_draft.count > 0) {
      _confirming = true;
      final discard = await showAppDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text('放弃这 ${_draft.count} 项更改？'),
          content: Text(
            _startup ? '跳过后将沿用原设置，下次启动不再提示。可以在设置中重新打开快速设置。' : '放弃后将保留原设置。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_startup ? '放弃并跳过' : '放弃更改'),
            ),
            FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: const Text('继续设置'),
            ),
          ],
        ),
      );
      _confirming = false;
      if (!mounted || discard != true) return;
    }
    await _save(skip: true);
  }

  void _back() {
    if (_saving || _confirming) return;
    if (_review) {
      _go(_step);
    } else if (_editingReview) {
      _showReview();
    } else if (_index > 0) {
      _go(_steps[_index - 1]);
    } else {
      unawaited(_skip());
    }
  }

  Widget _header(BuildContext context, bool compact) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 22, vertical: 4),
      child: Row(
        children: [
          Image.asset(
            'assets/branding/app_icon.png',
            height: 30,
            width: 30,
            cacheWidth: 90,
            excludeFromSemantics: true,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              compact
                  ? (_review ? '确认设置' : '快速设置　${_index + 1}/${_steps.length}')
                  : 'BiliSail 哔帆　·　快速设置',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
          ),
          TextButton(onPressed: _skip, child: Text(_startup ? '跳过引导' : '取消')),
        ],
      ),
    );
  }

  Widget _stepBar(BuildContext context, bool compact) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        for (final (index, step) in _steps.indexed)
          Expanded(
            child: Semantics(
              selected: step == _step,
              child: InkWell(
                key: ValueKey('quick-step-${step.name}'),
                autofocus: step == _step && TelevisionScope.active(context),
                onTap: () => _go(step),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        width: step == _step ? 3 : 1,
                        color: step == _step
                            ? colors.primary
                            : colors.outlineVariant,
                      ),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (!compact) ...[
                        CircleAvatar(
                          radius: 11,
                          backgroundColor: step == _step
                              ? colors.primary
                              : colors.surfaceContainerHigh,
                          foregroundColor: step == _step
                              ? colors.onPrimary
                              : colors.onSurfaceVariant,
                          child: _visited.contains(step) && step != _step
                              ? const Icon(Icons.check, size: 14)
                              : FittedBox(
                                  child: Text(
                                    '${index + 1}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                        ),
                        const SizedBox(width: 5),
                      ],
                      Flexible(
                        child: Text(
                          compact ? step.shortLabel : step.title,
                          semanticsLabel: '第 ${index + 1} 步，${step.title}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: step == _step
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: step == _step
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _summary(QuickSetupStep step) {
    final s = _draft.value;
    final grid = s.responsiveLayout.videoGridMinWidths;
    return switch (step) {
      QuickSetupStep.appearance =>
        '${SettingsThemePicker.labels[s.theme]} · ${setupTabs[s.navigationMode]} · ${grid == null ? '默认列数' : '自定义列数'}',
      QuickSetupStep.home =>
        '${setupSources[s.recommendations.source]} · ${s.recommendations.homeAsGuest ? '游客身份' : '当前身份'} · 反馈${s.recommendations.reportInteractions ? '开启' : '关闭'}',
      QuickSetupStep.playback =>
        '${s.autoPlay ? '自动播放' : '手动播放'} · ${s.playbackMode.label} · ${s.defaultPlaybackRate}×',
      QuickSetupStep.playbackLayout =>
        '${s.responsiveLayout.playbackSideBySideWidth} 起左右布局 · 右栏 ${s.responsiveLayout.playbackSidebarWidth.round()}',
      QuickSetupStep.quality =>
        '${videoQualityLabel(s.preferredQuality)} · ${s.preferredAudioQuality.displayLabel}',
      QuickSetupStep.danmaku =>
        '${s.danmakuEnabled ? '弹幕区域 ${(100 * s.danmakuArea).round()}%' : '关闭弹幕'} · ${s.subtitlePreference.label}',
      QuickSetupStep.skip =>
        '${setupSkips[s.sponsorBlockMode]} · 官方片头片尾${s.autoSkipPgcIntroOutro ? '自动跳过' : '未单独开启'}',
    };
  }

  Widget _reviewBody(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      key: const ValueKey('quick-summary'),
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _draft.count == 0 ? '沿用当前设置' : '确认这 ${_draft.count} 项更改',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              const Text('点任意一行可以返回修改。未改动的选项都会保留。'),
              const SizedBox(height: 16),
              for (final step in _steps) ...[
                const Divider(),
                ListTile(
                  key: ValueKey('quick-edit-${step.name}'),
                  contentPadding: EdgeInsets.zero,
                  autofocus: step.index == 0 && TelevisionScope.active(context),
                  title: Text(step.title),
                  subtitle: Text(
                    _draft.changes(step).isEmpty
                        ? _summary(step)
                        : _draft.changes(step).join('\n'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _go(step, editing: true),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    BoxConstraints bounds,
    bool wide,
    double scale,
  ) {
    Widget transition(Widget child) => ContentTransition(
      identity: (_step, _review),
      motion: !_review && _backwards
          ? ContentMotion.back
          : ContentMotion.forward,
      child: child,
    );
    if (_review && !wide) return transition(_reviewBody(context));
    final spacious = wide && bounds.maxHeight >= 680 * scale;
    // Only automatic disclosure follows the window. Keep explicit choices
    // when resizing, revisiting a step or returning from the review.
    final expanded = _expanded[_step] ?? spacious;
    final network =
        ref.watch(networkQualitySupportedProvider) &&
        !TelevisionScope.active(context);
    final preview = QuickSetupPreview(
      settings: _draft.value,
      layoutPage: _layoutPage,
      originalScale: _draft.original.interfaceScale.percent,
      step: _step,
      networkQuality: network,
      compact: !wide,
      availableHeight: bounds.maxHeight,
    );
    final fields = QuickSetupFields(
      draft: _draft,
      layoutPage: _layoutPage,
      onLayoutPageChanged: (page) => setState(() => _layoutPage = page),
      spacious: spacious,
      step: _step,
      upgrade: widget.entry != QuickSetupEntry.firstUse,
      changed: () {
        if (mounted) setState(() {});
      },
      networkQuality: network,
      expanded: expanded,
      toggleMore: () => setState(() => _expanded[_step] = !expanded),
    );
    final colors = Theme.of(context).colorScheme;
    if (wide) {
      // Give the preview the extra width once the controls are comfortably
      // readable. Keep it independent of the form's scroll position.
      final formWidth = math.min(bounds.maxWidth * .47, 660 * scale);
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              color: colors.surfaceContainerLow,
              child: Center(
                child: SingleChildScrollView(primary: false, child: preview),
              ),
            ),
          ),
          SizedBox(
            width: formWidth,
            child: transition(
              _review
                  ? _reviewBody(context)
                  : SingleChildScrollView(key: ValueKey(_step), child: fields),
            ),
          ),
        ],
      );
    }
    final stage = ColoredBox(
      color: colors.surfaceContainerLow,
      child: Center(child: preview),
    );
    final narrow = Column(
      children: [
        Material(
          color: colors.surfaceContainerLow,
          child: InkWell(
            onTap: _togglePreview,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _summary(_step),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                  Text(
                    _previewOpen ? '收起预览' : '展开预览',
                    style: TextStyle(color: colors.primary, fontSize: 12),
                  ),
                  Icon(
                    _previewOpen ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(_step),
            controller: _narrowScroll,
            child: Column(
              children: [
                AppReveal(child: _previewOpen ? stage : null),
                fields,
              ],
            ),
          ),
        ),
      ],
    );
    return transition(narrow);
  }

  Widget _footer(BuildContext context, bool compact) {
    final changes = _draft.count;
    final finish = _startup
        ? (changes == 0 ? '进入哔帆' : '保存并进入')
        : (changes == 0 ? '返回设置' : '保存更改');
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 22, vertical: 10),
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        spacing: 8,
        overflowSpacing: 6,
        children: [
          if (!_review && !_editingReview)
            TextButton(
              key: const ValueKey('quick-review'),
              onPressed: _showReview,
              child: Text(changes == 0 ? '查看设置' : '查看更改 ($changes)'),
            ),
          if (_review || (_index > 0 && !_editingReview))
            OutlinedButton(
              onPressed: _back,
              child: Text(_review ? '返回修改' : '上一步'),
            ),
          FilledButton(
            key: const ValueKey('quick-next'),
            onPressed: _saving
                ? null
                : () {
                    if (_review) {
                      unawaited(_save());
                    } else if (_last || _editingReview) {
                      _showReview();
                    } else {
                      _go(_steps[_index + 1]);
                    }
                  },
            child: Text(
              _saving
                  ? '保存中…'
                  : _review
                  ? finish
                  : _editingReview
                  ? '返回确认'
                  : _last
                  ? '确认设置'
                  : '下一步',
            ),
          ),
        ],
      ),
    );
  }

  Widget _panel(BuildContext context) {
    final theme = Theme.of(context);
    final scale = (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      2.0,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 760 * scale;
        // Leave room for each numbered step and its full label.
        final compact = bounds.maxWidth < _steps.length * 100 * scale;
        final short = bounds.maxHeight < 390 * scale;
        final side = wide
            ? ((bounds.maxWidth - 1040) * .06).clamp(0.0, 64.0)
            : 0.0;
        final vertical = math.min(
          side,
          ((bounds.maxHeight - 740) * .12).clamp(0.0, 40.0),
        );
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: side, vertical: vertical),
          child: Material(
            key: const ValueKey('quick-setup-panel'),
            color: theme.colorScheme.surface,
            shape: wide
                ? RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: theme.colorScheme.outlineVariant),
                  )
                : null,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _header(context, compact),
                if (!_review) _stepBar(context, compact),
                if (_review) const Divider(),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, body) =>
                        _body(context, body, wide, scale),
                  ),
                ),
                const Divider(),
                if (short)
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: _footer(context, compact),
                  )
                else
                  _footer(context, compact),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _draft.value;
    final appearance = switch (s.theme) {
      AppThemePreference.system =>
        MediaQuery.platformBrightnessOf(context) == Brightness.dark
            ? AppThemePreference.dark
            : AppThemePreference.light,
      final selected => selected,
    };
    if (_appearance != (appearance, s.fontFamily)) {
      _appearance = (appearance, s.fontFamily);
      _theme = appearance == AppThemePreference.light
          ? BiliTheme.light(font: s.font, systemFontFamily: s.systemFontFamily)
          : BiliTheme.dark(
              neutral: appearance == AppThemePreference.darkNeutral,
              font: s.font,
              systemFontFamily: s.systemFontFamily,
            );
    }
    final theme = _theme ?? Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _back},
        child: Theme(
          data: theme,
          child: Material(
            color: theme.scaffoldBackgroundColor,
            child: SafeArea(
              minimum: TelevisionScope.active(context)
                  ? TelevisionScope.safeInsets(context)
                  : EdgeInsets.only(top: widget.captionInset),
              child: Column(
                children: [
                  if (widget.windowControls case final controls?)
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(height: 36, child: widget.dragRegion),
                        ),
                        controls,
                      ],
                    ),
                  Expanded(
                    child: AbsorbPointer(
                      absorbing: _saving,
                      child: ExcludeFocus(
                        excluding: _saving,
                        child: AppTransitionScope(
                          enabled: s.transitionAnimations,
                          child: FullTextTooltipScope(
                            enabled: s.fullTextTooltips,
                            child: Builder(builder: _panel),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
