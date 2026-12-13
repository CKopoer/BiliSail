part of 'dynamic_author_filter.dart';

class TelevisionDynamicToolbar extends ConsumerStatefulWidget {
  const TelevisionDynamicToolbar({
    super.key,
    required this.scope,
    required this.sections,
  });

  final String scope;
  final Widget? sections;

  @override
  ConsumerState<TelevisionDynamicToolbar> createState() =>
      _TelevisionDynamicToolbarState();
}

class _TelevisionDynamicToolbarState
    extends ConsumerState<TelevisionDynamicToolbar> {
  ModalRoute<void>? _dialog;

  void _dismiss() {
    final route = _dialog;
    _dialog = null;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  @override
  void didUpdateWidget(TelevisionDynamicToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scope != oldWidget.scope) _dismiss();
  }

  @override
  void dispose() {
    _dismiss();
    super.dispose();
  }

  Future<void> _choose() async {
    final scope = widget.scope;
    final provider = dynamicAuthorsProvider(scope);
    // The workspace can override this family below the root Navigator.
    final container = ProviderScope.containerOf(context, listen: false);
    await showAppDialog<void>(
      context: context,
      requestFocus: true,
      builder: (context) {
        _dialog = ModalRoute.of<void>(context);
        return Dialog(
          clipBehavior: Clip.antiAlias,
          insetPadding: const EdgeInsets.all(20),
          child: SizedBox(
            width: 400,
            height: 520,
            child: UncontrolledProviderScope(
              container: container,
              child: Consumer(
                builder: (context, ref, _) {
                  if (!mounted || scope != widget.scope) {
                    return const SizedBox.shrink();
                  }
                  final state = ref.watch(provider);
                  final controller = ref.read(provider.notifier);
                  return DynamicAuthorFilter(
                    wide: true,
                    television: true,
                    state: state,
                    onSourceChanged: controller.setSource,
                    onSelected: (id) {
                      if (mounted && scope == widget.scope) {
                        controller.select(id);
                      }
                      Navigator.of(context).pop();
                    },
                    onRefresh: controller.refresh,
                    onLoadMore: controller.loadMore,
                  );
                },
              ),
            ),
          ),
        );
      },
    );
    _dialog = null;
  }

  @override
  Widget build(BuildContext context) {
    final provider = dynamicAuthorsProvider(widget.scope);
    final state = ref.watch(provider);
    return SizedBox(
      height: 56,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final textWidth = MediaQuery.textScalerOf(context).scale(14);
          final compact = width < 416 && widget.sections != null;
          final selectorWidth = compact
              ? 72.0
              : (80 + textWidth * 5).clamp(150.0, 200.0);
          final count = ((width - selectorWidth - 24) / (60 + textWidth * 5))
              .floor()
              .clamp(0, state.items.length);
          return Row(
            children: [
              SizedBox(width: compact ? 4 : 12),
              SizedBox(
                width: selectorWidth,
                child: _AuthorChoice(
                  key: const ValueKey('tv-dynamic-author'),
                  author: state.selected,
                  television: true,
                  dropdown: true,
                  compact: compact,
                  wide: false,
                  selected: false,
                  onTap: _choose,
                ),
              ),
              if (widget.sections case final sections?)
                Expanded(child: sections)
              else if (count > 0)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        for (final author in state.items.take(count))
                          Expanded(
                            child: _AuthorChoice(
                              key: ValueKey(
                                'tv-dynamic-recent-${author.id.value}',
                              ),
                              author: author,
                              television: true,
                              wide: false,
                              selected: author.id == state.selected?.id,
                              onTap: () =>
                                  ref.read(provider.notifier).select(author.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
