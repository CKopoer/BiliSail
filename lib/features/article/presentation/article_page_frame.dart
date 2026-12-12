import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/page_toolbar.dart';
import '../../../shared/ui/playback_navigation.dart';

class ArticlePageFrame extends StatelessWidget {
  const ArticlePageFrame({
    super.key,
    required this.title,
    required this.body,
    this.actions = const [],
    this.onBack,
  });
  final String title;
  final VoidCallback? onBack;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Column(
      children: [
        if (PageToolbarLeading.integratedOf(context))
          PageToolbarContent(title: title, actions: actions)
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: '返回',
                  icon: const Icon(Icons.arrow_back),
                  onPressed:
                      onBack ??
                      PlaybackNavigation.maybeOf(context)?.onBack ??
                      () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ...actions,
              ],
            ),
          ),
          const Divider(height: 1),
        ],
        Expanded(child: body),
      ],
    ),
  );
}
