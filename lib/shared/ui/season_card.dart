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
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String label;
  final Uri? coverUrl;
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
            AspectRatio(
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
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xB3000000),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 3,
                        ),
                        child: Text(
                          label,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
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
      label: '$title，$subtitle',
      onOpen: open,
      child: card,
    );
  }
}
