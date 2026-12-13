import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';
import 'television_browse_card.dart';
import 'app_cover_image.dart';
import 'workspace_link.dart';

final class SeasonCard extends StatelessWidget {
  const SeasonCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.label,
    this.coverUrl,
    this.badges = const [],
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String label;
  final Uri? coverUrl;
  final List<String> badges;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final card = Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onTertiaryTapUp: WorkspaceLinkScope.middleClick(context, onTap),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SeasonPoster(coverUrl: coverUrl, badges: badges, label: label),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    final open = onTap;
    if (!TelevisionScope.active(context) || open == null) return card;
    return TelevisionBrowseCard(
      identity: key ?? (title, subtitle, coverUrl),
      label: [title, ...badges, subtitle].join('，'),
      onOpen: open,
      child: card,
    );
  }
}

/// Shared by full season cards and compact follow and calendar rows.
final class SeasonPoster extends StatelessWidget {
  const SeasonPoster({
    super.key,
    required this.coverUrl,
    required this.badges,
    this.label,
  });

  final Uri? coverUrl;
  final List<String> badges;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: scheme.surfaceContainerHighest,
            child: coverUrl == null
                ? const Icon(Icons.movie_outlined, size: 36)
                : AppCoverImage(
                    url: coverUrl.toString(),
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image_outlined),
                  ),
          ),
          if (badges.isNotEmpty)
            Positioned(
              top: 6,
              right: 6,
              left: 6,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final text in badges.take(2))
                    _PosterLabel(
                      text,
                      colors: text.contains('独播') || text.contains('独家')
                          ? (const Color(0xFF126DAD), Colors.white)
                          : text.contains('限免') || text.contains('限时免费')
                          ? (const Color(0xFF087E68), Colors.white)
                          : (scheme.primary, scheme.onPrimary),
                    ),
                ],
              ),
            ),
          if (label case final text?)
            Positioned(
              left: 8,
              bottom: 8,
              right: 8,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: _PosterLabel(
                  text,
                  colors: const (Color(0xB3000000), Colors.white),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final class _PosterLabel extends StatelessWidget {
  const _PosterLabel(this.text, {required this.colors});

  final String text;
  final (Color, Color) colors;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: colors.$1,
      borderRadius: BorderRadius.circular(6),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: colors.$2, fontSize: 12),
      ),
    ),
  );
}
