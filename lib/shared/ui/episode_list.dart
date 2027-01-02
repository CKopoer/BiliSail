import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';
import 'highlighted_text.dart';

/// Title rows use the same height in the player and under a playlist card.
double episodeTitleHeight(BuildContext context) =>
    (TelevisionScope.active(context) ? 48 : 40) *
    (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
      1.0,
      double.infinity,
    );

class EpisodeTitle extends StatelessWidget {
  const EpisodeTitle(
    this.title, {
    super.key,
    this.selected = false,
    this.nested = false,
    this.onTap,
    this.trailing,
  });

  final String title;
  final bool selected, nested;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        autofocus:
            context.dependOnInheritedWidgetOfExactType<_InitialEpisode>() !=
            null,
        child: Semantics(
          selected: selected,
          child: Padding(
            padding: EdgeInsets.only(left: nested ? 32 : 12, right: 8),
            child: Row(
              children: [
                Expanded(
                  child: HighlightedText(
                    title,
                    query: '',
                    showOverflowTooltip: true,
                    tooltipTriggerMode: TooltipTriggerMode.manual,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected ? theme.colorScheme.primary : null,
                      fontWeight: selected || onTap == null
                          ? FontWeight.w600
                          : null,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef EpisodeRow = ({Object id, double height, WidgetBuilder build});

/// In an expanded multipart row both the video and part can be selected.
/// Only the list's current anchor should claim initial focus in the picker.
class _InitialEpisode extends InheritedWidget {
  const _InitialEpisode({required super.child});
  @override
  bool updateShouldNotify(_InitialEpisode oldWidget) => false;
}

/// Keeps the current part visible on entry and preserves the reading position
/// when a paged queue inserts or drops cards with expanded parts.
class EpisodeList extends StatefulWidget {
  const EpisodeList({
    super.key,
    required this.rows,
    required this.current,
    this.listKey,
    this.selection,
    this.onScroll,
  });

  final List<EpisodeRow> rows;
  final Object? current, selection;
  final Key? listKey;
  final ValueChanged<ScrollNotification>? onScroll;

  @override
  State<EpisodeList> createState() => _EpisodeListState();
}

class _EpisodeListState extends State<EpisodeList> {
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _adjusting = false;

  @override
  void initState() {
    super.initState();
    _position();
  }

  @override
  void didUpdateWidget(EpisodeList oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameSelection =
        (widget.selection ?? widget.current) ==
        (oldWidget.selection ?? oldWidget.current);
    _position(sameSelection ? oldWidget.rows : null);
  }

  void _position([List<EpisodeRow>? previous]) {
    final rows = widget.rows;
    var id = widget.current;
    var offset = 0.0;
    final anchor = previous != null && _scroll.hasClients;
    if (anchor) {
      offset = _scroll.offset;
      final visibleIds = rows.map((row) => row.id).toSet();
      for (final row in previous) {
        // If the paging button disappeared, anchor the first surviving card
        // below it at its previous distance from the viewport's top.
        if (offset < row.height && visibleIds.contains(row.id)) {
          id = row.id;
          break;
        }
        offset -= row.height;
      }
    }
    for (final row in rows) {
      if (row.id != id) {
        offset += row.height;
        continue;
      }
      if (anchor && (_scroll.offset - offset).abs() < .01) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(rows, widget.rows) || !_scroll.hasClients) {
          return;
        }
        final position = _scroll.position;
        if (!anchor &&
            offset >= position.pixels &&
            offset + row.height <=
                position.pixels + position.viewportDimension) {
          return;
        }
        _adjusting = true;
        try {
          _scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
        } finally {
          _adjusting = false;
        }
      });
      return;
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (event) {
          if (!_adjusting && event.depth == 0) widget.onScroll?.call(event);
          return false;
        },
        child: ListView.builder(
          key: widget.listKey,
          controller: _scroll,
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(context).bottom,
          ),
          itemCount: widget.rows.length,
          itemExtentBuilder: (index, _) =>
              widget.rows.elementAtOrNull(index)?.height,
          itemBuilder: (context, index) {
            final row = widget.rows[index];
            final child = row.build(context);
            if (row.id == widget.current &&
                TelevisionScope.active(context) &&
                ModalRoute.of(context) is PopupRoute) {
              return _InitialEpisode(child: child);
            }
            return child;
          },
        ),
      );
}
