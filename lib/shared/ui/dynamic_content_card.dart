import 'package:material_ui/material_ui.dart';

import '../../core/presentation/public_image_variant.dart';
import '../../domain/dynamic_post.dart';
import 'app_network_image.dart';
import 'workspace_link.dart';

/// Video posts and linked media use the same cover geometry, including when
/// the list measures offscreen rows without a surrounding TelevisionScope.
class DynamicMediaLayout extends StatelessWidget {
  const DynamicMediaLayout({
    super.key,
    required this.inline,
    required this.cover,
    required this.child,
  });

  final bool inline;
  final Widget? cover;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (cover == null) return child;
    final preview = AspectRatio(aspectRatio: 16 / 9, child: cover);
    if (!inline) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [preview, child],
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          SizedBox(
            width: (constraints.maxWidth * .4).clamp(0.0, 208.0),
            child: preview,
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// One renderer for major and additional cards, including forwarded content.
class DynamicContentCardView extends StatelessWidget {
  const DynamicContentCardView({
    super.key,
    required this.card,
    this.onOpenLink,
    this.layoutOnly = false,
    this.inlineCover = false,
    this.reservation,
    this.handleAction = false,
    this.onAction,
    this.actionLabel,
  });
  final DynamicContentCard card;
  final ValueChanged<Uri>? onOpenLink;
  final bool layoutOnly;
  final bool inlineCover;
  final DynamicReservation? reservation;
  final bool handleAction;
  final VoidCallback? onAction;
  final String? actionLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final reserve = reservation ?? card.reservation;
    final description = [
      card.description,
      if (reserve != null) reserve.description,
    ].where((s) => s.isNotEmpty).join(' · ');
    final detail = [
      card.detail,
      if (reserve != null) '${reserve.total}人预约',
    ].where((s) => s.isNotEmpty).join(' · ');
    final (icon, label) = switch (card.kind) {
      DynamicCardKind.article => (Icons.article_outlined, '专栏'),
      DynamicCardKind.pgc => (Icons.movie_outlined, '影视'),
      DynamicCardKind.course => (Icons.school_outlined, '课程'),
      DynamicCardKind.season => (Icons.video_library_outlined, '合集'),
      DynamicCardKind.music => (Icons.music_note_outlined, '音乐'),
      DynamicCardKind.medialist => (Icons.playlist_play, '收藏列表'),
      DynamicCardKind.live => (Icons.live_tv, '直播'),
      DynamicCardKind.ugc => (Icons.play_circle_outline, '相关视频'),
      DynamicCardKind.goods => (Icons.shopping_bag_outlined, '商品'),
      DynamicCardKind.reservation => (Icons.event_outlined, '预约'),
      DynamicCardKind.vote => (Icons.poll_outlined, '投票'),
      DynamicCardKind.lottery => (Icons.redeem_outlined, '抽奖'),
      DynamicCardKind.match => (Icons.sports_esports_outlined, '赛事'),
      DynamicCardKind.common => (Icons.link, '相关内容'),
      DynamicCardKind.unknown => (Icons.open_in_new, '更多内容'),
    };
    final panoramic = {
      DynamicCardKind.pgc,
      DynamicCardKind.course,
      DynamicCardKind.season,
      DynamicCardKind.live,
      DynamicCardKind.ugc,
    }.contains(card.kind);
    final imageWidth = !panoramic
        ? 256
        : inlineCover
        ? 520
        : 960;
    Widget image({double? size}) => SizedBox(
      width: size,
      height: size,
      child: layoutOnly
          ? const SizedBox.expand()
          : AppNetworkImage(
              url: publicImageThumbnail(
                card.coverUrl!,
                width: imageWidth,
              ).toString(),
              cacheWidth: imageWidth,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  Center(child: Icon(icon, color: scheme.outline)),
            ),
    );
    final target = card.url;
    final openLink =
        card.kind == DynamicCardKind.reservation ||
            target == null ||
            onOpenLink == null
        ? null
        : () => onOpenLink!(target);
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: .55),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // An inactive attachment must not open the enclosing dynamic.
        onTap:
            openLink ??
            (card.kind == DynamicCardKind.reservation ||
                    card.kind == DynamicCardKind.lottery
                ? () {}
                : null),
        onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, openLink),
        child: DynamicMediaLayout(
          inline: inlineCover,
          cover: panoramic && card.coverUrl != null ? image() : null,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final stacked =
                    constraints.maxWidth < 280 ||
                    MediaQuery.textScalerOf(context).scale(14) > 22;
                final text = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(icon, size: 16, color: scheme.primary),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            card.badge.isEmpty ? label : card.badge,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      card.title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        description,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: card.kind == DynamicCardKind.goods
                            ? theme.textTheme.titleSmall?.copyWith(
                                color: scheme.primary,
                              )
                            : theme.textTheme.bodySmall,
                      ),
                    ],
                    if (card.lotteryPrize case final prize?) ...[
                      const SizedBox(height: 4),
                      _LotteryPrize(
                        text: prize.text,
                        url: prize.url,
                        onOpenLink: layoutOnly ? null : onOpenLink,
                      ),
                    ],
                    if (detail.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        detail,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ],
                );
                final content = Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!panoramic && card.coverUrl != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: image(size: stacked ? 48 : 64),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(child: text),
                  ],
                );
                final buttonLabel = actionLabel ?? card.actionLabel;
                final button = buttonLabel.isEmpty
                    ? null
                    : OutlinedButton(
                        onPressed: handleAction
                            ? onAction
                            : card.actionUrl == null || onOpenLink == null
                            ? null
                            : () => onOpenLink!(card.actionUrl!),
                        child: Text(
                          buttonLabel,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                if (button == null) return content;
                final action =
                    card.kind == DynamicCardKind.lottery &&
                        card.actionUrl == null
                    ? GestureDetector(
                        excludeFromSemantics: true,
                        onTap: () {},
                        child: button,
                      )
                    : button;
                if (stacked) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      content,
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: action),
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: content),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: action,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LotteryPrize extends StatelessWidget {
  const _LotteryPrize({
    required this.text,
    required this.url,
    required this.onOpenLink,
  });

  final String text;
  final Uri? url;
  final ValueChanged<Uri>? onOpenLink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = url == null
        ? theme.colorScheme.onSurfaceVariant
        : theme.colorScheme.primary;
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.card_giftcard_outlined, color: color, size: 17),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          if (url != null) Icon(Icons.chevron_right, size: 16, color: color),
        ],
      ),
    );
    final target = url;
    final open = onOpenLink;
    if (target == null || open == null) {
      // A read-only prize must not activate the UP's charging link.
      return GestureDetector(
        excludeFromSemantics: true,
        onTap: () {},
        child: row,
      );
    }
    void visit() => open(target);
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: visit,
      onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, visit),
      child: row,
    );
  }
}
