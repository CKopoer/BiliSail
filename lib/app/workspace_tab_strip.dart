import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../shared/ui/smooth_scroll_behavior.dart';
import 'workspace_tabs.dart';

// Extents include the 3px gap before each tab.
const _rootExtent = 119.0;
const _itemExtent = 179.0;

/// A retained mobile view owns its own scroll position. Desktop shares one
/// strip between pages. In both cases only the active strip follows selection.
class WorkspaceTabStrip extends StatefulWidget {
  const WorkspaceTabStrip({
    super.key,
    required this.tabs,
    required this.activeId,
    required this.keepClickPosition,
    required this.tabBuilder,
    required this.onDragStart,
    required this.onMove,
  });

  final List<WorkspaceTab> tabs;
  final String? activeId;
  final bool keepClickPosition;
  final Widget Function(BuildContext, WorkspaceTab, int) tabBuilder;
  final VoidCallback onDragStart;
  final void Function(String id, int targetIndex) onMove;

  @override
  State<WorkspaceTabStrip> createState() => _WorkspaceTabStripState();
}

class _WorkspaceTabStripState extends State<WorkspaceTabStrip> {
  final _scroll = ScrollController(keepScrollOffset: false);

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context);
    _revealSelection();
  }

  @override
  void didUpdateWidget(WorkspaceTabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.activeId != oldWidget.activeId) _revealSelection();
  }

  void _revealSelection() {
    if (widget.activeId == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Moving a clicked tab can put a different tab under the second click.
      if (!mounted || !_scroll.hasClients || widget.keepClickPosition) return;
      final index = widget.tabs.indexWhere((tab) => tab.id == widget.activeId);
      if (index < 0) return;
      // Distant tabs may not have an element yet in the lazy list.
      final center = index == 0
          ? _rootExtent / 2
          : _rootExtent + (index - 0.5) * _itemExtent;
      final position = _scroll.position;
      final offset = (center - position.viewportDimension / 2)
          .clamp(position.minScrollExtent, position.maxScrollExtent)
          .toDouble();
      if (offset != position.pixels) _scroll.jumpTo(offset);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tabs = widget.tabs;
    final count = tabs.length - 1;
    return SizedBox(
      key: const ValueKey('workspace-tab-strip'),
      width: _rootExtent + count * _itemExtent,
      height: 42,
      child: ScrollConfiguration(
        behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
        child: ReorderableListView.builder(
          scrollController: _scroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          buildDefaultDragHandles: false,
          header: SizedBox(
            width: _rootExtent,
            child: widget.tabBuilder(context, tabs.first, 0),
          ),
          itemExtent: _itemExtent,
          itemCount: count,
          itemBuilder: (context, index) {
            final tab = tabs[index + 1];
            return KeyedSubtree(
              key: ValueKey(tab.id),
              child: widget.tabBuilder(context, tab, index + 1),
            );
          },
          onReorderStart: (_) => widget.onDragStart(),
          // onReorderItem already accounts for removing the old item. Only
          // the non-reorderable header needs to be added to both indices.
          onReorderItem: (from, to) => widget.onMove(tabs[from + 1].id, to + 1),
        ),
      ),
    );
  }
}

/// Only the icon and title initiate a drag. Touch retains horizontal scrolling
/// until a long press, even on a desktop with a touchscreen.
class WorkspaceTabDragHandle extends StatelessWidget {
  const WorkspaceTabDragHandle({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (index == 0) return child;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (event.buttons != kPrimaryButton) return;
        // The drag proxy also contains this handle, outside the list.
        final list = SliverReorderableList.maybeOf(context);
        if (list == null || list.widget.itemCount < 2) return;
        // Flutter's edge scroller requires the viewport to fit the drag proxy.
        if (Scrollable.of(context).position.viewportDimension < _itemExtent) {
          return;
        }
        final recognizer = event.kind == PointerDeviceKind.mouse
            ? HorizontalMultiDragGestureRecognizer()
            : DelayedMultiDragGestureRecognizer();
        list.startItemDragReorder(
          index: index - 1,
          event: event,
          recognizer: recognizer
            ..gestureSettings = MediaQuery.gestureSettingsOf(context),
        );
      },
      child: SizedBox(height: double.infinity, child: child),
    );
  }
}
