import 'dart:math' as math;

import 'package:bili_player/bili_player.dart' show VideoDimensions;
import 'package:material_ui/material_ui.dart';

import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/playback_split_layout.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import 'quick_setup_art.dart';

/// Draw the sample at a consistent scale, even in the narrow setup panel.
/// Only the simulated page width determines the split and sidebar proportion.
class QuickSetupPlaybackLayout extends StatelessWidget {
  const QuickSetupPlaybackLayout({
    super.key,
    required this.page,
    required this.pageWidth,
    required this.showInfo,
  });

  final PlaybackSplitPage page;
  final double pageWidth;
  final bool showInfo;

  @override
  Widget build(BuildContext context) {
    final layout = ResponsiveLayoutScope.of(context);
    final stacked = showInfo && pageWidth < layout.playbackSideBySideWidth;
    final sample = !showInfo
        ? _player()
        : stacked
        ? Column(
            children: [
              AspectRatio(aspectRatio: 16 / 9, child: _player()),
              Expanded(child: _info(context, stacked: true)),
            ],
          )
        : _split(layout.playbackSidebarWidth);
    return ExcludeSemantics(
      child: LayoutBuilder(
        builder: (context, bounds) => SizedBox(
          width: stacked
              ? math.max(360, bounds.maxWidth * 9 / 16)
              : bounds.maxWidth,
          child: FittedBox(
            child: SizedBox(
              width: stacked ? 360 : 640,
              height: 360,
              child: sample,
            ),
          ),
        ),
      ),
    );
  }

  Widget _split(double preferredWidth) {
    final sidebar =
        PlaybackSplitLayout.sidebarWidthFor(pageWidth, preferredWidth) *
        640 /
        pageWidth;
    return PlaybackSplitLayout(
      page: page,
      enabled: true,
      showInfo: true,
      dimensions: const VideoDimensions(16, 9),
      contentKey: page,
      summaryIdentity: page,
      infoWidth: sidebar,
      summaryBuilder: (context, {required measuring}) => _summary(context),
      builder: (context, maxHeight, summary) => Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _player()),
                if (summary != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: summary,
                  ),
              ],
            ),
          ),
          SizedBox(
            width: sidebar,
            child: _info(
              context,
              below: summary != null,
              compact: sidebar < 100,
            ),
          ),
        ],
      ),
    );
  }

  Widget _player() => ColoredBox(
    key: const ValueKey('quick-layout-player'),
    color: Colors.black,
    child: Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: CustomPaint(painter: QuickSetupArt(page.index)),
          ),
        ),
        const Positioned(
          left: 12,
          right: 12,
          bottom: 8,
          child: Row(
            children: [
              Icon(Icons.pause, size: 20, color: Colors.white),
              SizedBox(width: 8),
              Expanded(
                child: LinearProgressIndicator(
                  value: .42,
                  color: Color(0xffff6987),
                  backgroundColor: Colors.white38,
                ),
              ),
              SizedBox(width: 8),
              Icon(Icons.fullscreen, size: 22, color: Colors.white),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _summary(BuildContext context, {bool compact = false}) {
    final colors = Theme.of(context).colorScheme;
    final (title, description) = switch (page) {
      PlaybackSplitPage.video => ('在海边等一场日落', 'UP 主 · 简介'),
      PlaybackSplitPage.pgc => ('雪山脚下的湖', '第 2 集 · 简介'),
      PlaybackSplitPage.course => ('城市夜景摄影', '第 2 课 · 简介'),
      PlaybackSplitPage.live => ('开往秋天的列车', '主播 · 房间资料'),
    };
    return Container(
      key: const ValueKey('quick-layout-summary'),
      color: colors.primaryContainer,
      height: 88,
      width: double.infinity,
      alignment: compact ? Alignment.center : Alignment.centerLeft,
      padding: compact
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 14),
      child: compact
          ? Icon(Icons.info_outline, color: colors.onPrimaryContainer)
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w600,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 17,
                      color: colors.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _info(
    BuildContext context, {
    bool below = false,
    bool stacked = false,
    bool compact = false,
  }) {
    final label = switch (page) {
      PlaybackSplitPage.video => '推荐 · 评论',
      PlaybackSplitPage.pgc => '选集 · 评论',
      PlaybackSplitPage.course => '课时 · 评论',
      PlaybackSplitPage.live => '直播聊天',
    };
    return Column(
      key: const ValueKey('quick-layout-info'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!below) _summary(context, compact: compact),
        if (compact)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Icon(Icons.chat_bubble_outline),
          )
        else
          Padding(
            padding: const EdgeInsets.all(12),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        if (!stacked)
          for (var i = 0; i < (below ? 4 : 3); i++)
            Expanded(child: _item(context, i, compact: compact)),
      ],
    );
  }

  Widget _item(BuildContext context, int index, {required bool compact}) {
    final colors = Theme.of(context).colorScheme;
    final live = page == PlaybackSplitPage.live;
    final cover = ClipRRect(
      borderRadius: BorderRadius.circular(live ? 40 : 6),
      child: AspectRatio(
        aspectRatio: live ? 1 : 16 / 9,
        child: CustomPaint(painter: QuickSetupArt((index + 1) % 4)),
      ),
    );
    if (compact) return Center(child: cover);
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Row(
        spacing: 10,
        children: [
          Flexible(flex: live ? 1 : 2, child: cover),
          Expanded(
            flex: 2,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(height: 9, color: colors.outlineVariant),
                const SizedBox(height: 9),
                FractionallySizedBox(
                  widthFactor: .65,
                  child: Container(
                    height: 7,
                    color: colors.surfaceContainerHighest,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
