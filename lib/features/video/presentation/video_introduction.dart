import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/presentation/motion_preferences.dart';
import '../../../domain/user.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../shared/ui/playback_disclosure.dart';
import '../../../shared/ui/playback_selection_area.dart';
import '../../../shared/ui/video_card.dart';
import '../../../shared/ui/width_layout_builder.dart';
import 'video_access_notice.dart';
import 'video_actions_bar.dart';
import 'video_author_header.dart';
import 'video_tags_panel.dart';

const _descriptionLineHeight = 1.6;
const _descriptionTopGap = 4.0;

final class VideoIntroduction extends StatelessWidget {
  const VideoIntroduction({
    super.key,
    required this.video,
    required this.expanded,
    required this.onToggle,
    this.sidebar = false,
    this.below = false,
    this.measuring = false,
    this.actions,
    this.onLogin,
    this.onOpenUser,
    this.onSearchTag,
  });

  final VideoDetail video;
  final bool expanded;
  final VoidCallback onToggle;
  final bool sidebar;
  final bool below;
  final bool measuring;
  final Widget? actions;
  final VoidCallback? onLogin;
  final ValueChanged<UserId>? onOpenUser;
  final ValueChanged<String>? onSearchTag;

  static double minimumDescriptionSpace(BuildContext context) {
    final fontSize = Theme.of(context).textTheme.bodyMedium?.fontSize ?? 14;
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(fontSize) *
        _descriptionLineHeight;
    return _descriptionTopGap + 2 * lineHeight;
  }

  @override
  Widget build(BuildContext context) {
    final compactAuthor = below && video.staff.isEmpty;
    final author = VideoAuthorHeader(
      video: video,
      compact: compactAuthor,
      sidebar: sidebar,
      onLogin: onLogin,
      onOpenUser: onOpenUser,
    );
    final actionBar = below && actions != null
        ? Align(
            alignment: AlignmentDirectional.centerEnd,
            child: measuring
                ? SizedBox(height: VideoActionsBar.heightFor(context))
                : actions,
          )
        : actions;
    return Padding(
      padding: below
          ? const EdgeInsets.fromLTRB(20, 16, 20, 16)
          : const EdgeInsets.fromLTRB(12, 16, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!below) ...[author, const SizedBox(height: 18)],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: PlaybackSelectionArea(
                  child: Text(
                    video.summary.title,
                    maxLines: below && !expanded ? 2 : null,
                    overflow: below && !expanded ? TextOverflow.ellipsis : null,
                    style: Theme.of(context).textTheme.titleMedium
                        ?.copyWith(height: 22 / 16),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: onToggle,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(expanded ? '收起' : '展开'),
                    AnimatedRotation(
                      turns: expanded ? .5 : 0,
                      duration: shouldReduceMotion(context)
                          ? Duration.zero
                          : playbackDisclosureDuration,
                      curve: playbackDisclosureCurve,
                      child: const Icon(Icons.expand_more, size: 16),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              if (video.isInteractive)
                _Meta(
                  icon: Icons.alt_route_rounded,
                  label: '互动视频',
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              _Meta(
                icon: BiliIcons.playCount,
                label: compactCount(video.summary.playCount),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              _Meta(
                icon: BiliIcons.comment,
                label: compactCount(video.summary.danmakuCount),
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              if (video.summary.publishedAt case final DateTime date)
                _Meta(
                  icon: Icons.schedule_outlined,
                  label: _publicationTime(date),
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
            ],
          ),
          const SizedBox(height: 4),
          if (below) ...[
            const SizedBox(height: 8),
            if (compactAuthor)
              _VideoAuthorRow(author: author, actions: actionBar)
            else
              author,
            const SizedBox(height: 8),
          ],
          if (video.summary.access.kind != VideoAccessKind.normal) ...[
            VideoAccessNotice(video: video.summary),
            const SizedBox(height: 4),
          ],
          if (!compactAuthor && actionBar != null) ...[
            if (below) const Divider(height: 12),
            actionBar,
          ],
          if (!measuring)
            PlaybackDisclosure(
              key: ValueKey(('description', video.summary.id)),
              expanded: expanded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: _descriptionTopGap),
                  PlaybackSelectionArea(
                    child: Text(
                      video.summary.id.value,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  PlaybackSelectionArea(
                    child: Text(
                      video.description.isEmpty
                          ? 'UP 主还没有填写简介'
                          : video.description,
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(height: _descriptionLineHeight),
                    ),
                  ),
                  VideoTagsPanel(id: video.summary.id, onSearch: onSearchTag),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

final class _VideoAuthorRow extends StatelessWidget {
  const _VideoAuthorRow({required this.author, required this.actions});

  final Widget author;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    const maxAuthorWidth = 320.0;
    final cappedAuthor = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: maxAuthorWidth),
      child: author,
    );
    final bar = actions;
    if (bar == null) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: cappedAuthor,
      );
    }
    return WidthLayoutBuilder(
      builder: (context, width) {
        const gap = 12.0;
        // Four counts and two short labels, each with a 48px touch target.
        final captionSize = MediaQuery.textScalerOf(context).scale(12);
        final actionsWidth =
            4 * math.max(48.0, 3 * captionSize + 12) +
            2 * math.max(48.0, 2 * captionSize + 12);
        final authorWidth = math.min(
          maxAuthorWidth,
          width - actionsWidth - gap,
        );
        if (authorWidth < VideoAuthorHeader.compactInlineWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [cappedAuthor, const SizedBox(height: 8), bar],
          );
        }
        return Row(
          children: [
            SizedBox(width: authorWidth, child: author),
            const SizedBox(width: gap),
            Expanded(child: bar),
          ],
        );
      },
    );
  }
}

final class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.label, this.color});
  final IconData icon;
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(
        icon,
        size: 16,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
        ),
      ),
    ],
  );
}

String _publicationTime(DateTime date) =>
    date.toLocal().toString().split('.').first;
