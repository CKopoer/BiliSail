import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/platform/detached_playback_window.dart';
import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/motion_preferences.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/responsive_layout_settings.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/bili_theme.dart';
import '../../../shared/ui/full_screen_direction_setting.dart';
import '../../../shared/ui/full_text_tooltip.dart';
import '../../../shared/ui/responsive_card_grid.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../domain/app_settings.dart';
import 'quick_setup_art.dart';
import 'quick_setup_draft.dart';
import 'quick_setup_fields.dart';
import 'quick_setup_playback_layout.dart';
import 'responsive_layout_settings_controls.dart';
import 'video_output_setting.dart';

VideoSummary _sample(
  String title,
  String author,
  int seconds, {
  int? plays,
  int? likes,
  bool followed = false,
}) => VideoSummary(
  id: VideoId(title),
  title: title,
  author: author,
  coverUrl: '',
  duration: Duration(seconds: seconds),
  playCount: plays,
  likeCount: likes,
  isFollowed: followed,
);

final _samples = [
  _sample('在海边等一场日落', '海岛来信', 522, plays: 1200, likes: 12),
  _sample('雪山脚下的湖', '山间慢行', 18, plays: 40, likes: 2),
  _sample('开往秋天的列车', '沿线日记', 72, plays: 200, likes: 4, followed: true),
  _sample('蓝调时刻的城市', '天台放映室', 726, plays: 800, likes: 32),
];

final _moreCovers = [
  _sample('午后小站', '漫游计划', 395),
  _sample('山里的早晨', '林间小路', 604),
  _sample('灯火慢慢亮起', '街头夜色', 279),
  _sample('海风和帆船', '远方的岛', 189),
];

class QuickSetupPreview extends StatelessWidget {
  const QuickSetupPreview({
    super.key,
    required this.settings,
    required this.layoutPage,
    required this.originalScale,
    required this.step,
    required this.availableHeight,
    required this.compact,
    required this.networkQuality,
  });
  final AppSettings settings;
  final PlaybackSplitPage layoutPage;
  final int? originalScale;
  final QuickSetupStep step;
  final double availableHeight;
  final bool compact, networkQuality;

  @override
  Widget build(BuildContext context) {
    // The wide preview scrolls independently, so its own incoming height is
    // unbounded. Fit the image and its caption to the visible pane instead.
    final inset = compact
        ? 12.0
        : availableHeight >= 680
        ? 32.0
        : 22.0;
    final height = availableHeight - inset * 2;
    // Let the grid use the whole pane. Reserve room for two rows of
    // filter samples or a 16:9 player with its details and caption.
    final width = switch (step) {
      QuickSetupStep.appearance => double.infinity,
      QuickSetupStep.home =>
        (height - 180) *
            settings.responsiveLayout
                .cardCoverRatioFor(CardCoverGroup.home)
                .aspectRatio,
      QuickSetupStep.playback
          when settings.playbackMode == PlaybackMode.continuous =>
        (height - 145) * 16 / 9,
      _ => (height - 120) * 16 / 9,
    };
    return Padding(
      padding: EdgeInsets.all(inset),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: compact ? 360 : math.max(420, width),
        ),
        child: ResponsiveLayoutScope(
          settings: settings.responsiveLayout,
          child: switch (step) {
            QuickSetupStep.appearance || QuickSetupStep.home => _FeedPreview(
              s: settings,
              originalScale: originalScale,
              availableHeight: height,
              compact: compact,
              filter: step == QuickSetupStep.home,
            ),
            QuickSetupStep.playbackLayout => _PlaybackLayoutPreview(
              page: layoutPage,
              collapsed: settings.autoCollapsePlaybackSidebar,
            ),
            _ => _PlayerPreview(
              key: ValueKey((
                step,
                settings.sponsorBlockMode,
                settings.sponsorBlockCategories.contains('sponsor'),
              )),
              s: settings,
              step: step,
              networkQuality: networkQuality,
            ),
          },
        ),
      ),
    );
  }
}

class _PreviewFrame extends StatelessWidget {
  const _PreviewFrame({required this.child, required this.caption});
  final Widget child;
  final String caption;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          key: const ValueKey('quick-preview-frame'),
          color: theme.colorScheme.surface,
          elevation: 2,
          shadowColor: Colors.black26,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(12),
          child: MediaQuery.withNoTextScaling(child: child),
        ),
        const SizedBox(height: 10),
        Text(
          caption,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 13,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _FeedPreview extends StatelessWidget {
  const _FeedPreview({
    required this.s,
    required this.originalScale,
    required this.availableHeight,
    required this.filter,
    required this.compact,
  });
  final AppSettings s;
  final int? originalScale;
  final double availableHeight;
  final bool compact, filter;

  Widget _cover(BuildContext context, int index, double width) {
    final alternate = index >= _samples.length;
    final scene = alternate ? const [2, 1, 3, 0][index % 4] : index;
    final sample = alternate ? _moreCovers[index % 4] : _samples[index];
    final seconds = sample.duration.inSeconds;
    String digits(int n) => n.toString().padLeft(2, '0');
    final ratio = s.responsiveLayout.cardCoverRatioFor(CardCoverGroup.home);
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: AspectRatio(
              aspectRatio: ratio.aspectRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform.flip(
                    flipX: alternate,
                    child: CustomPaint(painter: QuickSetupArt(scene)),
                  ),
                  if (width > 80)
                    Positioned(
                      right: 4,
                      bottom: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            '${digits(seconds ~/ 60)}:${digits(seconds % 60)}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (width >= 80) ...[
            FullTextTooltip(
              message: sample.title,
              child: Text(
                sample.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize:
                      12 *
                      ((s.interfaceScale.percent ?? 100) / 100).clamp(.8, 1.5),
                ),
              ),
            ),
            Text(
              filter && sample.isFollowed == true
                  ? '已关注 · ${sample.author}'
                  : sample.author,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if ((sample.playCount, sample.likeCount) case (int plays, int likes)
                when filter)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$plays 播放 · ${(likes * 100 / plays).round()}% 点赞率',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
          ] else
            Container(
              height: 4,
              width: width * .74,
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // InterfaceScale has already applied the saved preference to MediaQuery.
    // Preview the new viewport without resizing the controls under the cursor.
    final width =
        (MediaQuery.sizeOf(context).width -
            MediaQuery.paddingOf(context).horizontal) *
        (originalScale ?? 100) /
        (s.interfaceScale.percent ?? 100);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tv = TelevisionScope.active(context);
    final mobile = WindowSizePolicy.isMobile(theme.platform);
    final layout = s.responsiveLayout;
    final compactChannels =
        !tv &&
        WindowSizePolicy.compactLayout(
          mobile: mobile,
          displaySize: WindowSizePolicy.displaySize(View.of(context)),
          availableWidth: width,
        );
    final protect = mobile && compactChannels;
    final side =
        tv ||
        (!protect &&
            switch (s.navigationBarMode) {
              NavigationBarMode.automatic =>
                width >= layout.navigationBarBreakpoint,
              NavigationBarMode.bottom => false,
              NavigationBarMode.sidebar => true,
            });
    final expanded = tv
        ? width >= 900
        : s.sidebarStyle == SidebarStyle.expanded ||
              (s.sidebarStyle == SidebarStyle.automatic &&
                  width >= layout.sidebarExpandedWidth);
    final rail = side && (tv || !s.sidebarCollapsed);
    final contentWidth = width - (rail ? (expanded ? 164 : 76) : 0);
    final gridWidth = math.max(
      1.0,
      contentWidth - 2 * cardGridHorizontalInset(contentWidth),
    );
    final columns = filter ? 2 : cardGridColumns(context, gridWidth);
    final rec = s.recommendations;
    final filtered = <int>[];
    if (filter) {
      final rules = RecommendationFilter(rec);
      for (final (i, sample) in _samples.indexed) {
        if (rules.allows(sample, RecommendationSurface.recommended)) {
          filtered.add(i);
        }
      }
    }
    final tabs = filter ? WorkspaceNavigationMode.singlePage : s.navigationMode;
    final floating =
        tabs == WorkspaceNavigationMode.dualTabs &&
        DetachedPlaybackWindow.isSupported;
    final explanation = switch (tabs) {
      WorkspaceNavigationMode.singlePage => '当前页打开，按访问顺序返回',
      WorkspaceNavigationMode.dualTabs =>
        floating ? '浏览保留在主窗口，视频共用独立播放窗' : '浏览和播放分开，下一条复用播放页',
      WorkspaceNavigationMode.multipleTabs => '视频各开一页，可以切换回看',
    };
    final caption = filter
        ? '${setupSources[rec.source]} · ${rec.homeAsGuest ? '游客身份' : '当前身份'} · 反馈${rec.reportInteractions ? '开启' : '关闭'}\n${_samples.length} 条示例中保留 ${filtered.length} 条，实际内容由所选来源提供。'
        : '示例网格宽度 ${gridWidth.floor()} · $columns 列\n${protect && s.navigationBarMode == NavigationBarMode.sidebar ? '手机小屏优先使用底栏' : explanation}';
    Iterable<HomeTab> visible(HomeTabBar bar) => s.homeTabOrder.visible(
      bar,
      compact: compactChannels,
      hidden: s.hiddenHomeTabs,
    );
    const icons = {
      HomeTab.home: Icons.home_outlined,
      HomeTab.featured: Icons.star_outline,
      HomeTab.dynamic: Icons.dynamic_feed,
      HomeTab.live: Icons.live_tv,
      HomeTab.mine: Icons.person_outline,
      HomeTab.messages: Icons.chat_outlined,
      HomeTab.downloads: Icons.download_outlined,
      HomeTab.settings: Icons.settings_outlined,
    };
    final channels = visible(HomeTabBar.home);
    final destinations = visible(side ? HomeTabBar.sidebar : HomeTabBar.bottom);
    final navigation = [
      for (final tab in destinations)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Flex(
            mainAxisSize: MainAxisSize.min,
            direction: !side || !expanded ? Axis.vertical : Axis.horizontal,
            children: [
              Icon(
                icons[tab],
                size: 16,
                color: tab == HomeTab.home
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
              Text(
                tab.label,
                style: TextStyle(
                  fontSize: 11,
                  color: tab == HomeTab.home
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
    ];
    return _PreviewFrame(
      caption: caption,
      child: ExcludeSemantics(
        child: Stack(
          children: [
            Column(
              children: [
                if (tabs != WorkspaceNavigationMode.singlePage && !floating)
                  Container(
                    width: double.infinity,
                    color: BiliSurfaces.of(context).tabStrip,
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      tabs == WorkspaceNavigationMode.dualTabs
                          ? '首页　　 播放 · 雪山'
                          : '首页　　 日落 ×　　 雪山 ×',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (rail)
                      ColoredBox(
                        color:
                            theme.navigationRailTheme.backgroundColor ??
                            colors.surface,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(7, 8, 3, 4),
                          child: Column(children: navigation),
                        ),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        for (final tab in channels)
                                          TextSpan(
                                            text: '${tab.label}　',
                                            style: tab == HomeTab.recommended
                                                ? TextStyle(
                                                    color: colors.primary,
                                                    fontSize: 13,
                                                  )
                                                : null,
                                          ),
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                Icon(
                                  Icons.search,
                                  size: 17,
                                  color: colors.onSurfaceVariant,
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (filter && filtered.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(18),
                                child: Text('没有符合条件的示例视频'),
                              )
                            else
                              LayoutBuilder(
                                builder: (context, box) {
                                  final gap = math.min(
                                    9.0,
                                    box.maxWidth / (columns * 4),
                                  );
                                  final cardWidth =
                                      (box.maxWidth - gap * (columns - 1)) /
                                      columns;
                                  final ratio = layout.cardCoverRatioFor(
                                    CardCoverGroup.home,
                                  );
                                  final rowExtent =
                                      cardWidth / ratio.aspectRatio +
                                      (cardWidth >= 80 ? 48 : 18);
                                  final rows = compact || columns == 1
                                      ? 1
                                      : ((availableHeight - 120) / rowExtent)
                                            .floor()
                                            .clamp(1, 4);
                                  return Wrap(
                                    spacing: gap,
                                    runSpacing: 10,
                                    children: [
                                      if (filter)
                                        for (final i in filtered)
                                          _cover(context, i, cardWidth - .01)
                                      else
                                        for (var row = 0; row < rows; row++)
                                          for (
                                            var col = 0;
                                            col < columns;
                                            col++
                                          )
                                            _cover(
                                              context,
                                              (row * 3 + col) % 8,
                                              cardWidth - .01,
                                            ),
                                    ],
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (!side) ...[
                  const Divider(),
                  ColoredBox(
                    color:
                        theme.navigationBarTheme.backgroundColor ??
                        colors.surface,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: navigation,
                    ),
                  ),
                ],
              ],
            ),
            if (floating)
              Positioned.fill(
                child: Align(
                  alignment: const Alignment(.84, .6),
                  child: FractionallySizedBox(
                    widthFactor: compact ? .6 : .44,
                    child: Material(
                      color:
                          theme.appBarTheme.backgroundColor ?? colors.surface,
                      borderRadius: BorderRadius.circular(8),
                      clipBehavior: Clip.antiAlias,
                      elevation: 8,
                      child: const Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('独立播放窗口', style: TextStyle(fontSize: 11)),
                          Flexible(
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: CustomPaint(painter: QuickSetupArt(1)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackLayoutPreview extends StatefulWidget {
  const _PlaybackLayoutPreview({required this.page, required this.collapsed});

  final PlaybackSplitPage page;
  final bool collapsed;

  @override
  State<_PlaybackLayoutPreview> createState() => _PlaybackLayoutPreviewState();
}

class _PlaybackLayoutPreviewState extends State<_PlaybackLayoutPreview> {
  late int _width = math.max(
    1280,
    ResponsiveLayoutScope.of(context).playbackSideBySideWidth,
  );
  bool _expanded = false;

  @override
  void didUpdateWidget(_PlaybackLayoutPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.collapsed != widget.collapsed) _expanded = false;
  }

  @override
  Widget build(BuildContext context) {
    final layout = ResponsiveLayoutScope.of(context);
    final threshold = layout.playbackSideBySideWidth;
    final maxWidth = math.max(1920, threshold);
    final width = math.min(_width, maxWidth);
    final wide = width >= threshold;
    final visible = !widget.collapsed || _expanded;
    final style = layout.playbackSplitStyleFor(widget.page);
    final caption = !visible
        ? '进入播放页时仅显示画面'
        : wide
        ? '左右布局 · ${playbackSplitStyleLabels[style]}'
        : '上下布局 · 页宽达到 $threshold 时切换为左右布局';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('示例页宽 $width 逻辑像素'),
        Slider(
          key: const ValueKey('quick-layout-preview-width'),
          min: 360,
          max: maxWidth.toDouble(),
          value: width.toDouble(),
          semanticFormatterCallback: (v) => '示例页宽 ${v.round()} 逻辑像素',
          onChanged: (v) => setState(() => _width = v.round()),
        ),
        _PreviewFrame(
          caption: '${playbackPageLabels[widget.page]}页 · $caption',
          child: QuickSetupPlaybackLayout(
            page: widget.page,
            pageWidth: width.toDouble(),
            showInfo: visible,
          ),
        ),
        if (widget.collapsed)
          TextButton(
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(_expanded ? '收起示例信息' : '展开示例信息'),
          ),
      ],
    );
  }
}

class _PlayerPreview extends StatefulWidget {
  const _PlayerPreview({
    super.key,
    required this.s,
    required this.step,
    required this.networkQuality,
  });
  final AppSettings s;
  final QuickSetupStep step;
  final bool networkQuality;
  @override
  State<_PlayerPreview> createState() => _PlayerPreviewState();
}

class _PlayerPreviewState extends State<_PlayerPreview> {
  bool _jumped = false;
  AppSettings get s => widget.s;

  // The same two-part video, either opened directly or from a non-final
  // playlist entry. Only show P2 if P1 would actually advance to it.
  String _continuationPath({required bool inQueue}) {
    VideoContinuationSource? next(bool hasNextPart) =>
        s.videoContinuation.preview(
          inQueue: inQueue,
          available: {
            if (hasNextPart) VideoContinuationSource.part,
            if (inQueue) VideoContinuationSource.queue,
            VideoContinuationSource.collection,
            VideoContinuationSource.related,
          },
        );
    final first = next(true);
    return [
      'P1',
      _destination(first),
      if (first == VideoContinuationSource.part) _destination(next(false)),
    ].join(' → ');
  }

  String _destination(VideoContinuationSource? source) => switch (source) {
    VideoContinuationSource.part => 'P2',
    VideoContinuationSource.queue => '列表下一条',
    VideoContinuationSource.collection => '合集第 3 集',
    VideoContinuationSource.related => '相关推荐',
    null => '停止',
  };

  Widget _overlay() {
    final lines = [
      '终于等到日落了',
      if (!s.danmakuBlockColored) '把这一刻收藏起来',
      s.danmakuMergeDuplicates ? '好美！ ×2' : '好美！',
      '风好温柔',
      if (!s.danmakuMergeDuplicates) '好美！',
    ];
    final still = shouldReduceMotion(context);
    return LayoutBuilder(
      builder: (context, box) {
        final font = (box.maxWidth * .046 * s.danmakuFontScale).clamp(
          6.0,
          32.0,
        );
        final h = box.maxHeight * s.danmakuArea;
        final count = (h / (font * 1.5)).floor().clamp(1, lines.length);
        return Stack(
          children: [
            if (s.danmakuEnabled)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: h,
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: Colors.white54)),
                  ),
                  child: ClipRect(
                    child: TweenAnimationBuilder<double>(
                      key: ValueKey(s.danmakuSpeed),
                      duration: still
                          ? Duration.zero
                          : Duration(
                              milliseconds: (5000 / s.danmakuSpeed).round(),
                            ),
                      tween: Tween(begin: still ? .4 : 0, end: still ? .4 : 1),
                      builder: (context, t, _) => Stack(
                        children: [
                          for (var i = 0; i < count; i++)
                            Positioned(
                              top: 4 + i * h / count,
                              left:
                                  box.maxWidth *
                                  ((i.isEven ? .38 : .71) - t * .31),
                              child: Text(
                                lines[i],
                                style: TextStyle(
                                  color:
                                      (lines[i] == '把这一刻收藏起来'
                                              ? Colors.amber.shade100
                                              : Colors.white)
                                          .withValues(alpha: s.danmakuOpacity),
                                  fontWeight: s.danmakuBold
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  fontSize: font,
                                  height: 1.15,
                                  shadows: const [
                                    Shadow(blurRadius: 3, color: Colors.black),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            if (s.subtitlesEnabled)
              Align(
                alignment: const Alignment(0, .51),
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: s.subtitleBackgroundOpacity,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    child: Text(
                      '天边还剩最后一抹晚霞',
                      style: TextStyle(
                        fontSize: box.maxWidth * .037 * s.subtitleFontScale,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final skip = widget.step == QuickSetupStep.skip;
    final playback = widget.step == QuickSetupStep.playback;
    final dan = widget.step == QuickSetupStep.danmaku;
    final active =
        skip &&
        s.sponsorBlockMode != SponsorBlockMode.disabled &&
        s.sponsorBlockCategories.contains('sponsor');
    final manual = active && s.sponsorBlockMode == SponsorBlockMode.manual;
    final jumped = active && (!manual || _jumped);
    final paused = playback && !s.autoPlay;
    final position = skip
        ? (jumped ? .48 : .32)
        : playback && !s.resumePlayback
        ? 0.0
        : .5;
    final time = skip
        ? (jumped ? '01:00 / 02:05' : '00:40 / 02:05')
        : (position == 0 ? '00:00' : '04:21');
    String quality(int video, int live) =>
        '视频 ${videoQualityLabel(video)} · 直播 ${AppSettings.liveQualityOptions[live]}';
    final caption = switch (widget.step) {
      QuickSetupStep.playback when s.playbackMode == PlaybackMode.continuous =>
        '合集示例 · 当前视频共 2 P · 上次看到 04:21',
      QuickSetupStep.playback => '视频合集示例 · 上次看到 04:21',
      QuickSetupStep.quality => '示例不播放声音，也不对画面应用超分辨率。',
      QuickSetupStep.danmaku =>
        s.danmakuEnabled ? '横线标出弹幕最远能到的位置。' : '弹幕和字幕可以分别开启。',
      _ =>
        manual && !jumped
            ? '点画面中的「跳过赞助」，看看进度变化。'
            : jumped
            ? '已跳到 01:00，继续播放后面的内容。'
            : '这个示例中的赞助片段将正常播放。',
    };
    final details = switch (widget.step) {
      QuickSetupStep.playback => [
        '第 2 集 / 共 3 集　·　${s.defaultPlaybackRate}×　·　${s.defaultShowComments ? '评论' : '简介'}',
        '打开时　$time ${paused ? '等待点击' : '自动播放'}',
        if (FullScreenDirectionSetting.isSupported(context))
          '全屏方向　${FullScreenDirectionSetting.labels[s.fullScreenDirection]}',
        ...switch (s.playbackMode) {
          PlaybackMode.pause => ['播完后　停在本集末尾'],
          PlaybackMode.continuous => [
            '从列表打开　${_continuationPath(inQueue: true)}',
            '直接打开　${_continuationPath(inQueue: false)}',
          ],
          PlaybackMode.listLoop => ['播完后　第 3 集后回到第 1 集'],
          PlaybackMode.singleLoop => ['播完后　从头重播第 2 集'],
        },
        '精选／上下滑　${s.featuredAutoAdvance ? '播完进入下一条' : '循环当前视频'}',
        if (!TelevisionScope.active(context))
          '视频信息和互动按钮　${s.featuredOverlayMode.label}',
      ],
      QuickSetupStep.quality => [
        if (widget.networkQuality) ...[
          'Wi-Fi　${quality(s.preferredQuality, s.wifiLiveQuality)}',
          '移动数据　${quality(s.preferredMobileQuality, s.preferredMobileLiveQuality)}',
        ] else
          quality(s.preferredQuality, s.preferredLiveQuality),
        '${s.preferredAudioQuality.displayLabel}　·　${s.preferredVideoCodec == VideoCodecPreference.dolbyVision ? '杜比视界' : s.preferredVideoCodec.name.toUpperCase()}',
        if (VideoOutputSetting.preview(s) case final output?) '输出偏好　$output',
        s.rememberVolumeGlobally
            ? '启动时沿用上次音量'
            : '默认音量 ${s.defaultVolume.round()}%',
        if (s.superResolution != SuperResolution.off)
          '超分辨率　${setupSuperResolution[s.superResolution]}档 · ${s.animeOnlySuperResolution ? '仅番剧和国创' : '兼容的点播视频'}',
        if (s.preferredQuality > 80 ||
            (widget.networkQuality && s.preferredMobileQuality > 80))
          '例如，片源最高只有 1080P 时，仍会使用可用的档位。',
      ],
      QuickSetupStep.danmaku => [
        '${s.danmakuEnabled ? '顶部 ${(100 * s.danmakuArea).round()}% · 不透明度 ${(100 * s.danmakuOpacity).round()}% · ${s.danmakuSpeed}×' : '弹幕已关闭'}　·　${s.subtitlePreference.label}',
      ],
      _ => [
        '00:40 – 01:00　赞助广告 · ${jumped
            ? '已跳过 20 秒'
            : manual
            ? '等待点击'
            : '照常播放'}',
        '官方片头／片尾　${s.autoSkipPgcIntroOutro ? '有官方区间时自动跳过' : '未单独开启'}',
      ],
    };
    return _PreviewFrame(
      caption: caption,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: QuickSetupArt(
                      skip
                          ? 2
                          : widget.step == QuickSetupStep.quality
                          ? 1
                          : 0,
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.center,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black45],
                    ),
                  ),
                ),
                if (dan) _overlay(),
                if (paused)
                  const Center(
                    child: Icon(
                      Icons.play_circle_fill,
                      color: Colors.white,
                      size: 48,
                    ),
                  ),
                if (manual)
                  Align(
                    alignment: const Alignment(.86, .3),
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.black54,
                        foregroundColor: Colors.white,
                      ),
                      onPressed: () => setState(() => _jumped = !_jumped),
                      icon: Icon(
                        _jumped ? Icons.replay : Icons.skip_next,
                        size: 18,
                      ),
                      label: Text(_jumped ? '再试一次' : '跳过赞助'),
                    ),
                  ),
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: Row(
                    children: [
                      Icon(
                        paused ? Icons.play_arrow : Icons.pause,
                        color: Colors.white,
                        size: 15,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        time,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Stack(
                          children: [
                            LinearProgressIndicator(
                              value: position,
                              backgroundColor: Colors.white38,
                              color: const Color(0xffff6987),
                            ),
                            if (active)
                              const FractionallySizedBox(
                                widthFactor: 1,
                                child: Row(
                                  children: [
                                    Spacer(flex: 32),
                                    Expanded(
                                      flex: 16,
                                      child: ColoredBox(
                                        color: Colors.amber,
                                        child: SizedBox(height: 4),
                                      ),
                                    ),
                                    Spacer(flex: 52),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.fullscreen,
                        color: Colors.white,
                        size: 17,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              details.join('\n'),
              style: const TextStyle(fontSize: 13, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}
