import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Keep a single selection across the lazily built article blocks.
///
/// With SelectionArea outside Scrollable, Flutter 3.50 adds the scroll offset
/// before converting to global coordinates, then subtracts it unscaled.
/// Put selection inside Scrollable so pointer events stay in global space.
class ArticleScrollView extends CustomScrollView {
  const ArticleScrollView({
    super.key,
    required super.controller,
    required super.slivers,
  }) : super(primary: false);

  @override
  Widget buildViewport(
    BuildContext context,
    ViewportOffset offset,
    AxisDirection axisDirection,
    List<Widget> slivers,
  ) => _SelectableViewport(
    child: super.buildViewport(context, offset, axisDirection, slivers),
  );
}

class _SelectableViewport extends StatefulWidget {
  const _SelectableViewport({required this.child});

  final Widget child;

  @override
  State<_SelectableViewport> createState() => _SelectableViewportState();
}

class _SelectableViewportState extends State<_SelectableViewport> {
  late final _selection = _ArticleSelection(Scrollable.of(context));
  ScrollPosition? _position;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.of(context).position;
    if (position == _position) return;
    _position?.removeListener(_selection.onScroll);
    _position = position;
    position.addListener(_selection.onScroll);
  }

  @override
  void dispose() {
    _position?.removeListener(_selection.onScroll);
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    child: SelectionContainer(delegate: _selection, child: widget.child),
  );
}

class _ArticleSelection extends MultiSelectableSelectionContainerDelegate {
  _ArticleSelection(this.scrollable)
    : _autoScroll = EdgeDraggingAutoScroller(scrollable, velocityScalar: 30);

  final ScrollableState scrollable;
  final EdgeDraggingAutoScroller _autoScroll;
  Offset? _start, _end;
  bool _pendingLayout = false;

  void onScroll() {
    if (!value.hasSelection || _pendingLayout) return;
    _pendingLayout = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_pendingLayout) return;
      _pendingLayout = false;
      layoutDidChange();
    });
  }

  // Word and keyboard selections provide a caret instead of a pointer.
  Offset? _anchor(SelectionPoint? point) => point == null
      ? null
      : point.localPosition -
            Offset(0, point.lineHeight / 2) +
            scrollable.deltaToScrollOrigin;

  @override
  SelectionResult dispatchSelectionEvent(SelectionEvent event) {
    final result = super.dispatchSelectionEvent(event);
    if (event is ClearSelectionEvent) {
      _start = _end = null;
      _autoScroll.stopAutoScroll();
      return result;
    }
    if (event is SelectionEdgeUpdateEvent) {
      final box = scrollable.context.findRenderObject() as RenderBox;
      final anchor =
          box.globalToLocal(event.globalPosition) +
          scrollable.deltaToScrollOrigin;
      if (event.type == SelectionEventType.endEdgeUpdate) {
        _end = anchor;
      } else {
        _start = anchor;
      }
      _autoScroll.startAutoScrollIfNecessary(event.globalPosition & Size.zero);
      return _autoScroll.scrolling ? SelectionResult.pending : result;
    }
    _start = _anchor(value.startSelectionPoint) ?? _start;
    _end = _anchor(value.endSelectionPoint) ?? _end;
    if (event
        case GranularlyExtendSelectionEvent(:final isEnd) ||
            DirectionallyExtendSelectionEvent(:final isEnd)) {
      _revealCaret(isEnd ? value.endSelectionPoint : value.startSelectionPoint);
    }
    return result;
  }

  void _revealCaret(SelectionPoint? edge) {
    final position = scrollable.position;
    if (edge == null || edge.lineHeight > position.viewportDimension) return;
    final bottom = edge.localPosition.dy;
    final delta =
        bottom - bottom.clamp(edge.lineHeight, position.viewportDimension);
    if (delta != 0) position.jumpTo(position.pixels + delta);
  }

  // Keep both edges in document coordinates. When dragging into a new block
  // it also needs the opposite edge, which may now be outside the viewport.
  @override
  SelectionResult dispatchSelectionEventToChild(
    Selectable selectable,
    SelectionEvent event,
  ) {
    if (event is SelectionEdgeUpdateEvent && !selectable.value.hasSelection) {
      final isEnd = event.type == SelectionEventType.endEdgeUpdate;
      final other = isEnd ? _start : _end;
      if (other != null) {
        final global = MatrixUtils.transformPoint(
          getTransformTo(null),
          other - scrollable.deltaToScrollOrigin,
        );
        selectable.dispatchSelectionEvent(
          isEnd
              ? SelectionEdgeUpdateEvent.forStart(globalPosition: global)
              : SelectionEdgeUpdateEvent.forEnd(globalPosition: global),
        );
      }
    }
    return super.dispatchSelectionEventToChild(selectable, event);
  }

  @override
  void ensureChildUpdated(Selectable selectable) {
    // A lazily inserted block between the two edges is fully selected.
    selectable.dispatchSelectionEvent(const SelectAllSelectionEvent());
  }

  @override
  void dispose() {
    _pendingLayout = false;
    _autoScroll.stopAutoScroll();
    super.dispose();
  }
}
