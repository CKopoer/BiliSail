import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/app_transitions.dart';
import '../../../shared/ui/full_screen_direction_setting.dart';
import '../../../shared/ui/mobile_mini_player_settings.dart';
import '../../../shared/ui/player_controls_mode_setting.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../shared/ui/television_step_slider.dart';
import '../../../shared/ui/video_continuation_setting.dart';
import '../domain/app_settings.dart';
import 'home_tab_settings.dart';
import 'quick_setup_draft.dart';
import 'responsive_layout_settings_controls.dart';
import 'settings_theme_picker.dart';
import 'video_output_setting.dart';

const setupSources = {
  RecommendationSource.web: 'Web 推荐',
  RecommendationSource.app: 'App 推荐',
  RecommendationSource.desktop: '桌面端 / PC',
};

const setupTabs = {
  WorkspaceNavigationMode.singlePage: '单标签页',
  WorkspaceNavigationMode.dualTabs: '双标签页',
  WorkspaceNavigationMode.multipleTabs: '多标签页',
};

const setupSkips = {
  SponsorBlockMode.disabled: '关闭',
  SponsorBlockMode.manual: '手动提示',
  SponsorBlockMode.automatic: '自动跳过',
};

const setupSuperResolution = {
  SuperResolution.off: '关闭',
  SuperResolution.efficiency: '效率',
  SuperResolution.quality: '画质',
};

const _categories = {
  'sponsor': '赞助广告',
  'intro': '片头',
  'outro': '片尾',
  'selfpromo': '自我推广',
  'interaction': '互动提醒',
  'preview': '预告',
};

class QuickSetupFields extends StatelessWidget {
  const QuickSetupFields({
    super.key,
    required this.draft,
    required this.layoutPage,
    required this.onLayoutPageChanged,
    required this.spacious,
    required this.step,
    required this.changed,
    required this.expanded,
    required this.toggleMore,
    required this.networkQuality,
    required this.upgrade,
  });

  final QuickSetupDraft draft;
  final PlaybackSplitPage layoutPage;
  final ValueChanged<PlaybackSplitPage> onLayoutPageChanged;
  final QuickSetupStep step;
  final VoidCallback changed, toggleMore;
  final bool expanded, networkQuality, upgrade, spacious;
  AppSettings get s => draft.value;

  void _set<T>(
    String name,
    T Function(AppSettings) get,
    T value,
    AppSettings Function(AppSettings, T) update,
    String Function(T) label,
  ) {
    draft.set(step, name, get, value, update, label);
    changed();
  }

  Widget _choice<T extends Object>(
    String name,
    T Function(AppSettings) get,
    Map<T, String> choices,
    AppSettings Function(AppSettings, T) set, {
    bool menu = false,
  }) => SettingChoice<T>(
    title: name,
    value: get(s),
    choices: choices,
    menu: menu,
    onChanged: (v) =>
        _set(name, get, v, set, (x) => choices[x] ?? x.toString()),
  );

  Widget _toggle(
    String name,
    bool Function(AppSettings) get,
    AppSettings Function(AppSettings, bool) set, [
    String? description,
  ]) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: Text(name, style: const TextStyle(fontSize: 14)),
    subtitle: description == null
        ? null
        : Text(description, style: const TextStyle(fontSize: 12)),
    value: get(s),
    onChanged: (v) => _set(name, get, v, set, (x) => x ? '开启' : '关闭'),
  );

  Widget _slider(
    BuildContext context,
    String name,
    double Function(AppSettings) get,
    double min,
    double max,
    AppSettings Function(AppSettings, double) set, {
    bool percent = false,
    String? unit,
    int? divisions,
  }) {
    String label(double v) => switch (unit) {
      final suffix? => '${v.round()}$suffix',
      null when percent => '${(v * 100).round()}%',
      null => '${double.parse(v.toStringAsFixed(2))}×',
    };
    void save(double v) => _set(name, get, v, set, label);
    final steps = divisions ?? ((max - min) * 20).round();
    if (TelevisionScope.active(context)) {
      final factor = percent ? 100 : 1;
      return TelevisionStepSlider(
        label: name,
        value: get(s) * factor,
        min: min * factor,
        max: max * factor,
        divisions: steps,
        save: (v) => save(v / factor),
        fractionDigits: percent || unit != null ? 0 : 2,
        suffix: unit ?? (percent ? '%' : '×'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: Text(name)),
            Text(
              label(get(s)),
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
            ),
          ],
        ),
        Slider(
          key: ValueKey('quick-$name'),
          value: get(s).clamp(min, max),
          min: min,
          max: max,
          divisions: steps,
          semanticFormatterCallback: label,
          onChanged: (v) => save(double.parse(v.toStringAsFixed(2))),
        ),
      ],
    );
  }

  Widget _more(String title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Divider(),
      TextButton(
        key: const ValueKey('quick-more'),
        onPressed: toggleMore,
        child: Row(
          children: [
            Expanded(child: Text(title)),
            Icon(expanded ? Icons.expand_less : Icons.expand_more),
          ],
        ),
      ),
      AppReveal(
        child: expanded
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              )
            : null,
      ),
    ],
  );

  void _setGrid(List<int>? widths) {
    const defaults = ResponsiveLayoutSettings.defaultVideoGridMinWidths;
    final before =
        draft.original.responsiveLayout.videoGridMinWidths ?? defaults;
    final after = widths ?? defaults;
    String describe(List<int>? values) {
      if (values == null) return '默认规则';
      final changes = [
        for (final (i, width) in values.indexed)
          if (before[i] != after[i]) '${i + 2} 列 $width',
      ];
      return changes.isEmpty ? '自定义阈值' : changes.join('、');
    }

    _set<List<int>?>(
      '视频卡片列数阈值',
      (a) => a.responsiveLayout.videoGridMinWidths,
      widths,
      (a, x) => a.copyWith(
        responsiveLayout: a.responsiveLayout.copyWith(
          videoGridMinWidths: x,
          resetVideoGrid: x == null,
        ),
      ),
      describe,
    );
  }

  List<Widget> _appearance(bool tv) {
    final original = draft.original;
    return [
      const Text('界面主题'),
      const SizedBox(height: 8),
      SettingsThemePicker(
        value: s.theme,
        onChanged: (v) => _set(
          '界面主题',
          (a) => a.theme,
          v,
          (a, x) => a.copyWith(theme: x),
          (x) => SettingsThemePicker.labels[x] ?? '',
        ),
      ),
      if (!tv)
        VideoGridBreakpointTile(
          settings: s.responsiveLayout,
          draft: true,
          onChanged: (widths) async => _setGrid(widths),
        ),
      _choice(
        '页面导航模式',
        (a) => a.navigationMode,
        setupTabs,
        (a, x) => a.copyWith(navigationMode: x),
      ),
      if (!tv)
        _choice('导航栏模式', (a) => a.navigationBarMode, const {
          NavigationBarMode.automatic: '自动',
          NavigationBarMode.bottom: '底栏',
          NavigationBarMode.sidebar: '侧边栏',
        }, (a, x) => a.copyWith(navigationBarMode: x)),
      if (tv) ...[
        TelevisionStepSlider(
          label: '电视安全区',
          value: s.tvSafeInsetPercent.toDouble(),
          min: 0,
          max: AppSettings.maxTvSafeInsetPercent.toDouble(),
          divisions: AppSettings.maxTvSafeInsetPercent,
          suffix: '%',
          save: (v) => _set(
            '电视安全区',
            (a) => a.tvSafeInsetPercent,
            v.round(),
            (a, x) => a.copyWith(tvSafeInsetPercent: x),
            (x) => '$x%',
          ),
        ),
        const Text('电视网格自动排列，视频卡片列数阈值仅影响普通界面。'),
      ],
      _more(tv ? '更多选项 · 字体、缩放与首页标签' : '更多选项 · 字体、缩放、动效与首页标签', [
        _choice(
          '界面字体',
          (a) => a.font,
          {
            AppFontPreference.douyinSans: '抖音美好体',
            AppFontPreference.system: '系统默认',
            if (original.font == AppFontPreference.installed)
              AppFontPreference.installed: original.systemFontFamily,
          },
          (a, x) => a.copyWith(font: x),
          menu: true,
        ),
        _choice(
          '界面缩放',
          (a) => a.interfaceScale,
          {
            for (final scale in InterfaceScalePreference.values)
              scale: scale.percent == null ? '自动' : '${scale.percent}%',
          },
          (a, x) => a.copyWith(interfaceScale: x),
          menu: true,
        ),
        if (!tv) ...[
          _toggle(
            '全局过渡动画',
            (a) => a.transitionAnimations,
            (a, x) => a.copyWith(transitionAnimations: x),
            '切换步骤可预览过渡效果。关闭后仍保留滚动和播放器控件动效。',
          ),
          _toggle(
            '显示全文提示',
            (a) => a.fullTextTooltips,
            (a, x) => a.copyWith(fullTextTooltips: x),
            '长按或悬停在视频标题、搜索词上查看完整文字。',
          ),
        ],
        _choice(
          '首页卡片封面比例',
          (a) => a.responsiveLayout.cardCoverRatioFor(CardCoverGroup.home),
          const {
            CardCoverRatio.widescreen: '16:9',
            CardCoverRatio.standard: '4:3',
          },
          (a, x) => a.copyWith(
            responsiveLayout: a.responsiveLayout.copyWith(
              cardCoverRatios: {
                ...a.responsiveLayout.cardCoverRatios,
                CardCoverGroup.home: x,
              },
            ),
          ),
        ),
        if (!tv && s.navigationBarMode != NavigationBarMode.bottom)
          _choice(
            '侧栏样式',
            (a) => a.sidebarStyle,
            const {
              SidebarStyle.automatic: '随窗口宽度',
              SidebarStyle.expanded: '完整侧栏',
              SidebarStyle.compact: '图标文字上下',
            },
            (a, x) => a.copyWith(sidebarStyle: x),
            menu: true,
          ),
        const Text('首页标签管理'),
        HomeTabSettings(
          hidden: s.hiddenHomeTabs,
          order: s.homeTabOrder,
          onChanged: (changes) {
            for (final MapEntry(key: tab, value: visible)
                in changes.visibility.entries) {
              draft.set(
                step,
                '显示${tab.label}入口',
                (a) => !a.hiddenHomeTabs.contains(tab),
                visible,
                (a, x) => a.withHomeTabVisible(tab, x),
                (x) => x ? '显示' : '隐藏',
              );
            }
            for (final MapEntry(key: group, value: tabs)
                in changes.orders.entries) {
              draft.set(
                step,
                '${group.label}顺序',
                (a) => a.homeTabOrder[group],
                tabs,
                (a, x) => a.copyWith(
                  homeTabOrder: a.homeTabOrder.withOrder(group, x),
                ),
                (x) => x.map((tab) => tab.label).join(' → '),
              );
            }
            changed();
          },
        ),
        if (s.navigationMode == WorkspaceNavigationMode.multipleTabs)
          _toggle(
            '允许多个标签页同时播放',
            (a) => a.allowConcurrentPlayback,
            (a, x) => a.copyWith(allowConcurrentPlayback: x),
          ),
      ]),
    ];
  }

  Widget _threshold(
    String title,
    int Function(RecommendationSettings) read,
    List<int> presets,
    RecommendationSettings Function(RecommendationSettings, int) write, {
    String suffix = '',
  }) {
    // Keep a custom value from Settings available even after trying a preset.
    final values = {...presets, read(draft.original.recommendations)};
    return _choice(
      title,
      (a) => read(a.recommendations),
      {for (final v in values.toList()..sort()) v: v == 0 ? '不限' : '$v$suffix'},
      (a, x) => a.copyWith(recommendations: write(a.recommendations, x)),
      menu: true,
    );
  }

  List<Widget> _home(bool mobile, bool tv) => [
    _choice(
      '推荐来源',
      (a) => a.recommendations.source,
      setupSources,
      (a, x) =>
          a.copyWith(recommendations: a.recommendations.copyWith(source: x)),
    ),
    _threshold(
      '最短视频时长',
      (r) => r.minimumDurationSeconds,
      RecommendationSettings.durations,
      (r, x) => r.copyWith(minimumDurationSeconds: x),
      suffix: ' 秒',
    ),
    _threshold(
      '最低播放量',
      (r) => r.minimumPlayCount,
      RecommendationSettings.playCounts,
      (r, x) => r.copyWith(minimumPlayCount: x),
    ),
    _threshold(
      '最低点赞率',
      (r) => r.minimumLikeRatio,
      RecommendationSettings.likeRatios,
      (r, x) => r.copyWith(minimumLikeRatio: x),
      suffix: '%',
    ),
    const Text(
      '播放量和点赞率也用于热门、排行和分区。缺少对应数据时不按该项过滤。',
      style: TextStyle(fontSize: 12),
    ),
    _toggle(
      '已关注 UP 豁免推荐过滤',
      (a) => a.recommendations.exemptFollowed,
      (a, x) => a.copyWith(
        recommendations: a.recommendations.copyWith(exemptFollowed: x),
      ),
      '首页推荐中标有「已关注」的视频，即使不符合过滤条件也会保留。',
    ),
    _toggle(
      '首页推荐使用游客身份',
      (a) => a.recommendations.homeAsGuest,
      (a, x) => a.copyWith(
        recommendations: a.recommendations.copyWith(homeAsGuest: x),
      ),
      '只影响首页推荐及其反馈，播放仍使用当前账号。',
    ),
    _toggle(
      '上报推荐卡片曝光和点击',
      (a) => a.recommendations.reportInteractions,
      (a, x) => a.copyWith(
        recommendations: a.recommendations.copyWith(reportInteractions: x),
      ),
      '向哔哩哔哩反馈实际看到和点击的推荐卡片。',
    ),
    _more('更多选项 · 刷新、带货过滤与搜索历史', [
      _toggle(
        '刷新后保留上次推荐',
        (a) => a.recommendations.keepPrevious,
        (a, x) => a.copyWith(
          recommendations: a.recommendations.copyWith(keepPrevious: x),
        ),
      ),
      _toggle(
        '过滤详情页相关视频',
        (a) => a.recommendations.filterRelated,
        (a, x) => a.copyWith(
          recommendations: a.recommendations.copyWith(filterRelated: x),
        ),
      ),
      _toggle(
        '屏蔽带货评论',
        (a) => a.commentFilter.blockGoods,
        (a, x) =>
            a.copyWith(commentFilter: a.commentFilter.copyWith(blockGoods: x)),
        '隐藏含商品链接的评论和回复。',
      ),
      _toggle(
        '屏蔽带货动态',
        (a) => a.dynamicFilter.blockGoods,
        (a, x) =>
            a.copyWith(dynamicFilter: a.dynamicFilter.copyWith(blockGoods: x)),
        '隐藏含商品卡片或链接的动态，包括转发。',
      ),
      _toggle(
        '记录搜索历史',
        (a) => a.recordSearchHistory,
        (a, x) => a.copyWith(recordSearchHistory: x),
      ),
      if (mobile)
        _toggle(
          '首页 Story 卡进入上下滑模式',
          (a) => a.recommendations.openStoryCardsInFeed,
          (a, x) => a.copyWith(
            recommendations: a.recommendations.copyWith(
              openStoryCardsInFeed: x,
            ),
          ),
        )
      else if (!tv)
        _toggle(
          '卡片悬停播放',
          (a) => a.videoCardHoverPlayback,
          (a, x) => a.copyWith(videoCardHoverPlayback: x),
          '鼠标停留在视频或直播卡片上时静音预览。',
        ),
    ]),
  ];

  List<Widget> _playback(BuildContext context, bool mobile, bool tv) => [
    if (FullScreenDirectionSetting.isSupported(context))
      FullScreenDirectionSetting(
        value: s.fullScreenDirection,
        onChanged: (v) => _set(
          '全屏方向',
          (a) => a.fullScreenDirection,
          v,
          (a, x) => a.copyWith(fullScreenDirection: x),
          (x) => FullScreenDirectionSetting.labels[x] ?? x.name,
        ),
      ),
    _toggle(
      '自动播放',
      (a) => a.autoPlay,
      (a, x) => a.copyWith(autoPlay: x),
      '打开普通点播内容时开始播放。直播和精选有独立规则。',
    ),
    _toggle(
      '记住播放进度',
      (a) => a.resumePlayback,
      (a, x) => a.copyWith(resumePlayback: x),
      '登录后优先使用云端进度，无法获取时使用本地记录。',
    ),
    _choice(
      '播放模式',
      (a) => a.playbackMode,
      {for (final m in PlaybackMode.values) m: m.label},
      (a, x) => a.copyWith(playbackMode: x),
      menu: true,
    ),
    VideoContinuationSetting(
      value: s.videoContinuation,
      onChanged: (v) => _set(
        '连续播放顺序',
        (a) => a.videoContinuation,
        v,
        (a, x) => a.copyWith(videoContinuation: x),
        (order) => '「${videoContinuationSummary(order)}」',
      ),
    ),
    Text(
      s.playbackMode != PlaybackMode.continuous
          ? '可以先调整顺序。将播放模式切换为「连续播放」后生效。'
          : s.videoContinuation == const VideoContinuation.defaults()
          ? '只想连播分 P 和列表？在「连续播放顺序」里只保留这两项。'
          : '可以关闭不想连播的来源，拖动或用箭头调整优先级。',
      style: Theme.of(context).textTheme.bodySmall
          ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
    const SizedBox(height: 8),
    _choice(
      '默认播放倍速',
      (a) => a.defaultPlaybackRate,
      {for (final r in s.playbackRates) r: '$r×'},
      (a, x) => a.copyWith(defaultPlaybackRate: x),
      menu: true,
    ),
    _more(mobile ? '更多选项 · 精选连播、快速收藏、手势与小窗' : '更多选项 · 倍速记忆、精选连播与快速收藏', [
      _toggle(
        '记忆播放倍速',
        (a) => a.rememberPlaybackRate,
        (a, x) => a.copyWith(rememberPlaybackRate: x),
        '本次运行中沿用最近手动选择的倍速。',
      ),
      _toggle(
        '精选／上下滑自动播放',
        (a) => a.featuredAutoPlay,
        (a, x) => a.copyWith(featuredAutoPlay: x),
        '打开或滑到新视频时自动播放。',
      ),
      _toggle(
        '精选／上下滑自动连播',
        (a) => a.featuredAutoAdvance,
        (a, x) => a.copyWith(featuredAutoAdvance: x),
        '播完后自动进入下一条，关闭时循环当前视频。',
      ),
      if (!tv)
        FeaturedOverlayModeSetting(
          value: s.featuredOverlayMode,
          onChanged: (mode) => _set(
            FeaturedOverlayModeSetting.title,
            (a) => a.featuredOverlayMode,
            mode,
            (a, x) => a.copyWith(featuredOverlayMode: x),
            (x) => x.label,
          ),
        ),
      _toggle(
        '进入播放页默认显示评论区',
        (a) => a.defaultShowComments,
        (a, x) => a.copyWith(defaultShowComments: x),
      ),
      _toggle(
        '快速收藏',
        (a) => a.quickFavorite,
        (a, x) => a.copyWith(quickFavorite: x),
        '点按「收藏」直接存入默认收藏夹，长按或点按「已收藏」可选择收藏夹。',
      ),
      _toggle(
        '高能进度条',
        (a) => a.highEnergyProgressEnabled,
        (a, x) => a.copyWith(highEnergyProgressEnabled: x),
        '显示视频热度曲线，有章节时优先显示章节。',
      ),
      if (!tv)
        _choice('双击画面', (a) => a.playerDoubleTapAction, const {
          PlayerDoubleTapAction.playPause: '播放／暂停',
          PlayerDoubleTapAction.toggleFullscreen: '切换全屏',
        }, (a, x) => a.copyWith(playerDoubleTapAction: x)),
      if (mobile) ...[
        _toggle(
          '滑动调节亮度和音量',
          (a) => a.fullscreenSwipeControls,
          (a, x) => a.copyWith(fullscreenSwipeControls: x),
        ),
        _toggle(
          '后台播放',
          (a) => a.backgroundPlayback,
          (a, x) => a.copyWith(backgroundPlayback: x),
        ),
        _toggle(
          '允许与其他应用同时播放',
          (a) => a.allowAudioMixing,
          (a, x) => a.copyWith(allowAudioMixing: x),
          '能否同时出声取决于系统和其他应用，通话时仍会暂停。',
        ),
        MobileMiniPlayerSettings(
          settings: s,
          onUpdate: (update) async {
            final next = update(s);
            if (next.mobileMiniPlayerMode != s.mobileMiniPlayerMode) {
              _set(
                '小窗播放方式',
                (a) => a.mobileMiniPlayerMode,
                next.mobileMiniPlayerMode,
                (a, x) => a.copyWith(mobileMiniPlayerMode: x),
                (x) => x.label,
              );
            }
            if (next.autoMiniPlayerOnBack != s.autoMiniPlayerOnBack) {
              _set(
                '返回时自动小窗',
                (a) => a.autoMiniPlayerOnBack,
                next.autoMiniPlayerOnBack,
                (a, x) => a.copyWith(autoMiniPlayerOnBack: x),
                (x) => x ? '开启' : '关闭',
              );
            }
          },
        ),
      ],
    ]),
  ];

  List<Widget> _playbackLayout(BuildContext context) => [
    SettingChoice(
      title: '播放页类型',
      value: layoutPage,
      choices: playbackPageLabels,
      onChanged: onLayoutPageChanged,
    ),
    _choice(
      '${playbackPageLabels[layoutPage]}页左右布局样式',
      (a) => a.responsiveLayout.playbackSplitStyleFor(layoutPage),
      playbackSplitStyleLabels,
      (a, style) => a.copyWith(
        responsiveLayout: a.responsiveLayout.copyWith(
          playbackSplitStyles: {
            ...a.responsiveLayout.playbackSplitStyles,
            layoutPage: style,
          },
        ),
      ),
    ),
    Text(
      '自动模式会在画面上下留白足够时，把标题和简介放到画面下方。',
      style: Theme.of(context).textTheme.bodySmall,
    ),
    const SizedBox(height: 12),
    const Divider(),
    PlaybackBreakpointTile(
      value: s.responsiveLayout.playbackSideBySideWidth,
      draft: true,
      onChanged: (value) async => _set(
        '播放页左右布局阈值',
        (a) => a.responsiveLayout.playbackSideBySideWidth,
        value,
        (a, x) => a.copyWith(
          responsiveLayout: a.responsiveLayout.copyWith(
            playbackSideBySideWidth: x,
          ),
        ),
        (x) => '$x 逻辑像素',
      ),
    ),
    _slider(
      context,
      '播放页右侧栏宽度',
      (a) => a.responsiveLayout.playbackSidebarWidth,
      ResponsiveLayoutSettings.minPlaybackSidebarWidth,
      ResponsiveLayoutSettings.maxPlaybackSidebarWidth,
      (a, x) => a.copyWith(
        responsiveLayout: a.responsiveLayout.copyWith(playbackSidebarWidth: x),
      ),
      unit: ' 逻辑像素',
      divisions:
          (ResponsiveLayoutSettings.maxPlaybackSidebarWidth -
              ResponsiveLayoutSettings.minPlaybackSidebarWidth) ~/
          10,
    ),
    _toggle(
      '自动收起播放页侧边栏',
      (a) => a.autoCollapsePlaybackSidebar,
      (a, x) => a.copyWith(autoCollapsePlaybackSidebar: x),
      '进入播放页时先隐藏信息区，之后可以手动展开。',
    ),
  ];

  List<Widget> _quality(BuildContext context, bool network) {
    final live = {...AppSettings.liveQualityOptions}
      ..remove(AppSettings.networkLiveQuality);
    return [
      _choice(
        network ? '视频 · Wi-Fi' : '视频默认清晰度',
        (a) => a.preferredQuality,
        videoQualityOptions,
        (a, x) => a.copyWith(preferredQuality: x),
        menu: true,
      ),
      if (network)
        _choice(
          '视频 · 移动数据',
          (a) => a.preferredMobileQuality,
          videoQualityOptions,
          (a, x) => a.copyWith(preferredMobileQuality: x),
          menu: true,
        ),
      if (VideoOutputSetting.supported) ...[
        VideoOutputSetting(
          settings: s,
          onAndroidChanged: (value) => _set(
            VideoOutputSetting.title,
            (a) => a.androidVideoOutput,
            value,
            (a, x) => a.copyWith(androidVideoOutput: x),
            (x) => VideoOutputSetting.androidLabels[x] ?? x.name,
          ),
          onNativeLayerChanged: (value) => _set(
            VideoOutputSetting.title,
            (a) => a.nativeVideoLayer,
            value,
            (a, x) => a.copyWith(nativeVideoLayer: x),
            (x) => VideoOutputSetting.nativeLabels[x] ?? x.toString(),
          ),
        ),
        Text(
          s.videoDecoding == VideoDecodingPreference.software
              ? '软件解码使用兼容渲染。可在「设置 › 画质与声音」切回硬件解码，恢复已保存的输出偏好。'
              : '独立分层将视频和弹幕分开显示。下次打开点播视频时生效，画面异常时可切回兼容渲染。',
          style: const TextStyle(fontSize: 12),
        ),
      ],
      _choice(
        network ? '直播 · Wi-Fi' : '直播默认清晰度',
        (a) => network ? a.wifiLiveQuality : a.preferredLiveQuality,
        network ? live : AppSettings.liveQualityOptions,
        (a, x) => a.copyWith(preferredLiveQuality: x),
        menu: true,
      ),
      if (network)
        _choice(
          '直播 · 移动数据',
          (a) => a.preferredMobileLiveQuality,
          live,
          (a, x) => a.copyWith(preferredMobileLiveQuality: x),
          menu: true,
        ),
      _choice(
        '优先音质',
        (a) => a.preferredAudioQuality,
        {for (final q in AudioQualityPreference.values) q: q.displayLabel},
        (a, x) => a.copyWith(preferredAudioQuality: x),
        menu: true,
      ),
      const Text('实际档位取决于片源、账号权限和设备支持。'),
      _toggle(
        '全局音量记忆',
        (a) => a.rememberVolumeGlobally,
        (a, x) => a.copyWith(rememberVolumeGlobally: x),
        '开启后重启仍沿用上次音量，关闭后启动时使用默认音量。',
      ),
      if (!s.rememberVolumeGlobally)
        _slider(
          context,
          '默认音量',
          // Returning to the displayed percentage keeps a saved fractional volume.
          (a) => a.defaultVolume.round() / 100,
          0,
          1,
          (a, x) => a.copyWith(defaultVolume: (x * 100).roundToDouble()),
          percent: true,
          divisions: 100,
        ),
      _more('更多选项 · 视频编码、超分辨率与图片缓存', [
        _choice(
          '优先视频编码',
          (a) => a.preferredVideoCodec,
          const {
            VideoCodecPreference.h264: 'H.264 / AVC',
            VideoCodecPreference.hevc: 'H.265 / HEVC',
            VideoCodecPreference.av1: 'AV1',
            VideoCodecPreference.dolbyVision: '杜比视界 / dvh1',
          },
          (a, x) => a.copyWith(preferredVideoCodec: x),
          menu: true,
        ),
        _choice(
          '超分辨率',
          (a) => a.superResolution,
          setupSuperResolution,
          (a, x) => a.copyWith(superResolution: x),
        ),
        const Text('使用 Anime4K 增强放大后的画面细节，仅适用于兼容的 SDR 点播。画质档更耗性能。'),
        if (s.superResolution != SuperResolution.off)
          _toggle(
            '仅对番剧和国创自动开启',
            (a) => a.animeOnlySuperResolution,
            (a, x) => a.copyWith(animeOnlySuperResolution: x),
          ),
        _toggle(
          '缓存图片',
          (a) => a.cacheImages,
          (a, x) => a.copyWith(cacheImages: x),
        ),
      ]),
    ];
  }

  List<Widget> _danmaku(BuildContext context) => [
    _toggle(
      '显示弹幕',
      (a) => a.danmakuEnabled,
      (a, x) => a.copyWith(danmakuEnabled: x),
    ),
    if (s.danmakuEnabled) ...[
      _slider(
        context,
        '显示区域',
        (a) => a.danmakuArea,
        .25,
        1,
        (a, x) => a.copyWith(danmakuArea: x),
        percent: true,
      ),
      _slider(
        context,
        '不透明度',
        (a) => a.danmakuOpacity,
        .2,
        1,
        (a, x) => a.copyWith(danmakuOpacity: x),
        percent: true,
      ),
      _slider(
        context,
        '弹幕字号缩放',
        (a) => a.danmakuFontScale,
        .2,
        1.5,
        (a, x) => a.copyWith(danmakuFontScale: x),
      ),
      _slider(
        context,
        '滚动速度',
        (a) => a.danmakuSpeed,
        .5,
        2,
        (a, x) => a.copyWith(danmakuSpeed: x),
      ),
    ],
    _choice(
      '自动开启字幕',
      (a) => a.subtitlePreference,
      SubtitlePreference.choices,
      (a, x) => a.copyWith(subtitlePreference: x),
      menu: true,
    ),
    if (s.danmakuEnabled || s.subtitlesEnabled)
      _more(
        s.danmakuEnabled
            ? '更多选项 · 弹幕互动、合并与屏蔽${s.subtitlesEnabled ? '、字幕样式' : ''}'
            : '更多选项 · 字幕字号与背景',
        [
          if (s.danmakuEnabled) ...[
            _toggle(
              '弹幕互动',
              (a) => a.danmakuInteractionEnabled,
              (a, x) => a.copyWith(danmakuInteractionEnabled: x),
              '点按、鼠标悬停或右键选择弹幕，可点赞、复制或举报。',
            ),
            _toggle(
              '合并重复弹幕',
              (a) => a.danmakuMergeDuplicates,
              (a, x) => a.copyWith(danmakuMergeDuplicates: x),
            ),
            _toggle(
              '弹幕加粗',
              (a) => a.danmakuBold,
              (a, x) => a.copyWith(danmakuBold: x),
            ),
            _toggle(
              '屏蔽彩色弹幕',
              (a) => a.danmakuBlockColored,
              (a, x) => a.copyWith(danmakuBlockColored: x),
            ),
          ],
          if (s.subtitlesEnabled) ...[
            _slider(
              context,
              '字幕字号',
              (a) => a.subtitleFontScale,
              .5,
              2,
              (a, x) => a.copyWith(subtitleFontScale: x),
            ),
            _slider(
              context,
              '字幕背景不透明度',
              (a) => a.subtitleBackgroundOpacity,
              0,
              1,
              (a, x) => a.copyWith(subtitleBackgroundOpacity: x),
              percent: true,
            ),
          ],
        ],
      ),
  ];

  List<Widget> _skip() => [
    _choice(
      '空降助手',
      (a) => a.sponsorBlockMode,
      setupSkips,
      (a, x) => a.copyWith(sponsorBlockMode: x),
    ),
    Text(
      s.sponsorBlockMode == SponsorBlockMode.disabled
          ? '关闭后不向空降服务器查询片段。'
          : '开启后会向所选第三方服务器查询视频片段，不发送账号信息。',
    ),
    const SizedBox(height: 12),
    _toggle(
      '自动跳过官方片头／片尾',
      (a) => a.autoSkipPgcIntroOutro,
      (a, x) => a.copyWith(autoSkipPgcIntroOutro: x),
      '番剧、国创和剧集可独立使用哔哩哔哩提供的区间。两者都适用时优先使用官方区间。',
    ),
    if (s.sponsorBlockMode != SponsorBlockMode.disabled)
      _more('选择空降助手识别的片段', [
        for (final e in _categories.entries)
          _toggle(
            e.value,
            (a) => a.sponsorBlockCategories.contains(e.key),
            (a, x) => a.copyWith(
              sponsorBlockCategories: x
                  ? [
                      ...{...a.sponsorBlockCategories, e.key},
                    ]
                  : a.sponsorBlockCategories
                        .where((id) => id != e.key)
                        .toList(),
            ),
          ),
      ]),
  ];

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final mobile = !tv && WindowSizePolicy.isMobile(Theme.of(context).platform);
    final (title, description, options) = switch (step) {
      QuickSetupStep.appearance => (
        upgrade ? '按现有设置开始' : '欢迎使用哔帆',
        upgrade
            ? '只有确认后才会更改，未调整的选项都会保留。'
            : tv
            ? '挑选主题，调整电视安全区和首页标签。'
            : '挑选主题和布局，还可以调整字体、过渡动画和首页标签。',
        _appearance(tv),
      ),
      QuickSetupStep.home => (
        '让首页更合心意',
        '按时长、播放量和点赞率筛选视频。展开更多选项，还能屏蔽带货评论和动态。',
        _home(mobile, tv),
      ),
      QuickSetupStep.playback => (
        '打开视频后，怎么播？',
        s.playbackMode == PlaybackMode.continuous
            ? '调整连播顺序，看看同一个视频从列表打开和直接打开时，下一项有什么不同。'
            : '选择从哪里开始、播完后怎么办。更多选项里可以设置精选连播和快速收藏。',
        _playback(context, mobile, tv),
      ),
      QuickSetupStep.playbackLayout => (
        '播放信息放在哪里？',
        '各类播放页可以分别设置。拖动示例宽度，看看页面何时从上下布局切换到左右布局。',
        _playbackLayout(context),
      ),
      QuickSetupStep.quality => (
        '想用什么画质观看？',
        networkQuality
            ? '按 Wi-Fi 和移动数据分别选择画质，还能调整视频输出、默认音量和超分辨率。'
            : '选择视频和直播画质，还能调整视频输出、默认音量和超分辨率。',
        _quality(context, networkQuality),
      ),
      QuickSetupStep.danmaku => (
        '给画面留多少空间？',
        '试试弹幕的显示区域、字号和滚动速度，也可以单独开启字幕。',
        _danmaku(context),
      ),
      QuickSetupStep.skip => ('遇到可跳过的片段时', '可以自己决定是否跳过，也可以交给空降助手。', _skip()),
    };
    final theme = Theme.of(context);
    return Padding(
      padding: spacious
          ? const EdgeInsets.symmetric(horizontal: 32, vertical: 24)
          : const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: spacious
                  ? theme.textTheme.headlineSmall
                  : theme.textTheme.titleLarge,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: spacious ? 24 : 18),
          ...options,
          const SizedBox(height: 12),
          Text(
            '设置 › ${step.categories}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
