import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'workspace_activity.dart';

/// Owned by one retained workspace page. Never retain the individual cards.
final class TelevisionGridController {
  final _regions = <_RegionState>[];
  _RegionState? _last;
  final _viewports = <ScrollController, Future<void> Function()>{};
  bool _refreshing = false;
  VoidCallback? onReady;
  VoidCallback? onAvailabilityChanged;
  bool _scheduled = false;
  bool _disposed = false;
  var _previous = (false, false);

  bool get hasCards => _regions.any((r) => r._available);
  bool get canRefresh => _viewports.isNotEmpty;

  void _scheduleAvailability() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed) return;
      final current = (hasCards, canRefresh);
      if (_previous == current) return;
      final ready = current.$1 && !_previous.$1;
      _previous = current;
      onAvailabilityChanged?.call();
      if (ready && !_disposed) onReady?.call();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Only active paged views register, including an empty or failed first page.
  void attachViewport(
    ScrollController scroll,
    Future<void> Function() refresh,
  ) {
    _viewports[scroll] = refresh;
    _scheduleAvailability();
  }

  void detachViewport(ScrollController scroll) {
    _viewports.remove(scroll);
    _scheduleAvailability();
  }

  ScrollController? get _viewport {
    final position = _last?._available == true ? _last?._position : null;
    final candidates = _viewports.keys.where((v) => v.hasClients);
    return candidates
            .where((v) => v.positions.contains(position))
            .firstOrNull ??
        candidates.firstOrNull;
  }

  bool refresh() {
    final scroll = _viewport;
    if (scroll == null) return false;
    if (_refreshing) return true;
    final load = _viewports[scroll]!;
    final focus = FocusManager.instance.primaryFocus;
    _refreshing = true;
    unawaited(
      load()
          .then((_) {
            _restoreAfterLayout(scroll, focus, first: false);
          })
          .whenComplete(() => _refreshing = false),
    );
    return true;
  }

  bool scrollToTop() {
    final scroll = _viewport;
    if (scroll == null) return false;
    final focus = FocusManager.instance.primaryFocus;
    scroll.jumpTo(scroll.position.minScrollExtent);
    _restoreAfterLayout(scroll, focus, first: true);
    return true;
  }

  void _restoreAfterLayout(
    ScrollController scroll,
    FocusNode? focus, {
    required bool first,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = FocusManager.instance.primaryFocus;
      if (_viewports.containsKey(scroll) &&
          (current == focus ||
              current == null ||
              current is FocusScopeNode ||
              (first && _last?._containsFocus == true))) {
        restore(first: first);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  final _choosing = ValueNotifier(false);
  ValueListenable<bool> get choosingCard => _choosing;

  bool restore({bool first = false}) {
    final region = !first && _last?._available == true
        ? _last
        : _regions.where((r) => r._available).firstOrNull;
    if (region == null) return false;
    region._move(first ? 0 : region._restoredIndex());
    return true;
  }

  bool beginCardActions() {
    if (!restore()) return false;
    _choosing.value = true;
    return true;
  }

  bool cancelCardActions() {
    if (!_choosing.value) return false;
    _choosing.value = false;
    return true;
  }

  void dispose() {
    _disposed = true;
    onAvailabilityChanged = onReady = null;
    _viewports.clear();
    _regions.clear();
    _last = null;
    _choosing.dispose();
  }
}

class TelevisionGridScope extends InheritedWidget {
  const TelevisionGridScope({
    super.key,
    required this.controller,
    required this.onBoundary,
    required super.child,
  });

  final TelevisionGridController controller;
  final bool Function(TraversalDirection direction) onBoundary;

  static TelevisionGridScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TelevisionGridScope>();

  @override
  bool updateShouldNotify(TelevisionGridScope oldWidget) =>
      controller != oldWidget.controller || onBoundary != oldWidget.onBoundary;
}

typedef _Anchor = ({int index, Object? id, int occurrence});

/// A grid can be a Wrap or one lazy sliver amongst several in the same viewport.
class TelevisionGridRegion extends StatefulWidget {
  const TelevisionGridRegion({
    super.key,
    required this.columns,
    required this.itemCount,
    required this.child,
    this.identityAt,
    this.loadMore,
  });

  final int columns;
  final int itemCount;
  final Object Function(int index)? identityAt;
  final Future<void>? Function()? loadMore;
  final Widget child;

  @override
  State<TelevisionGridRegion> createState() => _RegionState();
}

class _RegionState extends State<TelevisionGridRegion> {
  final _cells = <int, _CellState>{};
  TelevisionGridScope? _scope;
  _Anchor? _anchor;
  int _request = 0;
  int? _preferredColumn;
  bool _active = false;
  bool _movedThisFrame = false;
  bool _waiting = false;

  bool get _available => mounted && _active && widget.itemCount > 0;
  bool get _containsFocus => _cells.values.any((cell) => cell._root.hasFocus);
  ScrollPosition? get _position =>
      Scrollable.maybeOf(context, axis: Axis.vertical)?.position;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = TelevisionGridScope.maybeOf(context);
    if (next?.controller != _scope?.controller) {
      _detach();
      _anchor = null;
      next?.controller._regions.add(this);
    }
    _scope = next;
    _active =
        WorkspaceActivity.isActive(context) &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    if (!_active) _cancel();
    next?.controller._scheduleAvailability();
  }

  void _detach() {
    final owner = _scope?.controller;
    owner?._regions.remove(this);
    owner?._scheduleAvailability();
    if (owner?._last == this) owner?._last = null;
    _cancel();
  }

  void _cancel() {
    _request++;
    _waiting = false;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  void didUpdateWidget(TelevisionGridRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.itemCount != oldWidget.itemCount) {
      _scope?.controller._scheduleAvailability();
    }
    if (!_active || !_containsFocus || _anchor == null) return;
    if (_waiting &&
        oldWidget.columns == widget.columns &&
        widget.itemCount >= oldWidget.itemCount) {
      return;
    }
    _waiting = false;
    final focus = FocusManager.instance.primaryFocus;
    final token = ++_request;
    _afterLayout(() {
      if (!_valid(token, focus)) return;
      if (!_available) {
        _scope?.onBoundary(TraversalDirection.up);
        return;
      }
      final index = _restoredIndex();
      if (widget.columns != oldWidget.columns ||
          _cells[index]?._root.hasFocus != true) {
        _move(index);
      }
    });
  }

  int _restoredIndex() {
    final anchor = _anchor;
    if (anchor == null || widget.itemCount == 0) return 0;
    final identity = widget.identityAt;
    if (anchor.id != null) {
      if (identity != null) {
        var occurrence = 0;
        for (var i = 0; i < widget.itemCount; i++) {
          if (identity(i) == anchor.id && occurrence++ == anchor.occurrence) {
            return i;
          }
        }
      } else {
        // Generic grids do not instantiate offscreen widgets to look up an ID.
        final matches = _cells.values.where((c) => c._identity == anchor.id);
        if (matches.isNotEmpty) {
          return matches
              .map((c) => c.widget.index)
              .reduce(
                (a, b) => (a - anchor.index).abs() <= (b - anchor.index).abs()
                    ? a
                    : b,
              );
        }
      }
    }
    if (anchor.index < widget.itemCount) return anchor.index;
    final last = widget.itemCount - 1;
    final column = anchor.index % widget.columns;
    final row = (last - column) ~/ widget.columns;
    return column > last ? 0 : row * widget.columns + column;
  }

  void _remember(_CellState cell) {
    if (!_available) return;
    final index = cell.widget.index;
    if (index >= widget.itemCount) return;
    final identity = widget.identityAt;
    final id = identity?.call(index) ?? cell._identity;
    var occurrence = 0;
    if (identity != null) {
      for (var i = 0; i < index; i++) {
        if (identity(i) == id) occurrence++;
      }
    }
    _anchor = (index: index, id: id, occurrence: occurrence);
    _scope?.controller._last = this;
    _show(cell);
  }

  void _show(_CellState cell) {
    if (!cell.mounted) return;
    // Only scroll this axis. Animating both a retained tab and the grid can
    // reveal the wrong channel while focus is travelling between rows.
    final box = cell.context.findRenderObject();
    final position = _position;
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        position == null) {
      return;
    }
    final viewport = RenderAbstractViewport.maybeOf(box);
    if (viewport == null || !position.hasContentDimensions) return;
    // A nested list's viewport starts behind its pinned tabs. The injector
    // reserves their height in the list but does not clip the focused cell.
    final overlap = switch (viewport) {
      RenderViewport(firstChild: RenderSliverOverlapInjector(:final handle)) =>
        handle.layoutExtent ?? 0.0,
      _ => 0.0,
    };
    final top = viewport.getOffsetToReveal(box, 0).offset - overlap;
    final bottom = viewport.getOffsetToReveal(box, 1).offset;
    if (top < position.pixels || bottom > position.pixels) {
      _jump(position, top < position.pixels ? top : bottom);
    }
  }

  void _jump(ScrollPosition position, double offset) {
    if (!offset.isFinite) return;
    final target = offset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() > 0.5) position.jumpTo(target);
  }

  void _afterLayout(VoidCallback callback) {
    WidgetsBinding.instance.addPostFrameCallback((_) => callback());
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool _valid(int token, FocusNode? previous) {
    if (!mounted || !_active || token != _request) return false;
    final current = FocusManager.instance.primaryFocus;
    return previous == current || current == null || current is FocusScopeNode;
  }

  void _move(int index, {int? column}) {
    if (!_available) return;
    _cancel();
    _preferredColumn = column;
    final token = _request;
    final previous = FocusManager.instance.primaryFocus;
    void seek(int attempt) {
      if (!_valid(token, previous) || index >= widget.itemCount) return;
      final cell = _cells[index];
      if (cell != null && cell._requestFocus()) {
        if (cell._root.hasFocus) _remember(cell);
        return;
      }
      final position = _position;
      final render = context.findRenderObject();
      if (attempt == 2 ||
          position == null ||
          !position.hasContentDimensions ||
          render is! RenderSliver ||
          render.geometry == null) {
        final fallback = _cells.values
            .where((c) => c._root.traversalDescendants.isNotEmpty)
            .firstOrNull;
        if (fallback != null) {
          fallback._requestFocus();
        } else {
          _scope?.onBoundary(TraversalDirection.up);
        }
        return;
      }
      final viewport = RenderAbstractViewport.of(render);
      final rows = (widget.itemCount + widget.columns - 1) ~/ widget.columns;
      final extent = render.geometry!.scrollExtent / rows;
      final row = index ~/ widget.columns;
      var offset = viewport.getOffsetToReveal(render, 0).offset + row * extent;
      // A natural-height sliver can keep its previous leading scroll offset
      // after a column change. Anchor the correction to an actual mounted row.
      for (final entry in _cells.entries) {
        final box = entry.value.context.findRenderObject();
        if (box is! RenderBox || !box.hasSize || !box.attached) continue;
        final delta = row - entry.key ~/ widget.columns;
        offset = viewport.getOffsetToReveal(box, 0).offset + delta * extent;
        break;
      }
      _jump(position, offset);
      _afterLayout(() => seek(attempt + 1));
    }

    seek(0);
  }

  bool _cross(TraversalDirection direction, int column) {
    final forward = direction == TraversalDirection.down;
    final regions = _scope?.controller._regions;
    if (regions == null) return false;
    final own = context.findRenderObject();
    if (own is! RenderSliver) return false;
    final viewport = RenderAbstractViewport.of(own);
    final offset = viewport.getOffsetToReveal(own, 0).offset;
    var distance = double.infinity;
    _RegionState? nearest;
    for (final other in regions) {
      if (other == this || !other._available || other._position != _position) {
        continue;
      }
      final render = other.context.findRenderObject();
      if (render is! RenderSliver ||
          !render.attached ||
          render.geometry == null) {
        continue;
      }
      final delta = viewport.getOffsetToReveal(render, 0).offset - offset;
      if ((forward ? delta > 0 : delta < 0) && delta.abs() < distance) {
        nearest = other;
        distance = delta.abs();
      }
    }
    if (nearest == null) return false;
    final last = nearest.widget.itemCount - 1;
    final columns = nearest.widget.columns;
    final row = forward ? 0 : last ~/ columns;
    nearest._move(
      (row * columns + column.clamp(0, columns - 1)).clamp(0, last),
    );
    return true;
  }

  KeyEventResult _key(int index, KeyEvent event) {
    if (!_available ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final direction = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
      LogicalKeyboardKey.arrowRight => TraversalDirection.right,
      LogicalKeyboardKey.arrowUp => TraversalDirection.up,
      LogicalKeyboardKey.arrowDown => TraversalDirection.down,
      _ => null,
    };
    if (direction == null) return KeyEventResult.ignored;
    if (event is KeyUpEvent || event.synthesized || _movedThisFrame) {
      return KeyEventResult.handled;
    }
    _movedThisFrame = true;
    _afterLayout(() => _movedThisFrame = false);
    final columns = widget.columns;
    final row = index ~/ columns;
    final column = index % columns;
    final last = widget.itemCount - 1;
    final vertical =
        direction == TraversalDirection.up ||
        direction == TraversalDirection.down;
    final wanted = vertical ? _preferredColumn ?? column : column;
    final target = switch (direction) {
      TraversalDirection.left => column > 0 ? index - 1 : null,
      TraversalDirection.right =>
        column + 1 < columns && index < last ? index + 1 : null,
      TraversalDirection.up => row > 0 ? (row - 1) * columns + wanted : null,
      TraversalDirection.down =>
        (row + 1) * columns <= last
            ? ((row + 1) * columns + wanted).clamp(0, last)
            : null,
    };
    if (target != null) {
      _move(target, column: vertical ? wanted : null);
      return KeyEventResult.handled;
    }
    if (direction == TraversalDirection.down && _waiting) {
      return KeyEventResult.handled;
    }
    _cancel();
    if (vertical && _cross(direction, wanted)) return KeyEventResult.handled;
    if (direction == TraversalDirection.down) {
      final future = widget.loadMore?.call();
      if (future != null) {
        _waiting = true;
        final token = _request;
        final focus = FocusManager.instance.primaryFocus;
        unawaited(
          future.whenComplete(
            () => _afterLayout(() {
              if (token != _request) return;
              _waiting = false;
              if (!_valid(token, focus) || !_containsFocus) return;
              final nextRow = (row + 1) * columns;
              if (nextRow < widget.itemCount) {
                _move(
                  (nextRow + wanted).clamp(0, widget.itemCount - 1),
                  column: wanted,
                );
              }
            }),
          ),
        );
        return KeyEventResult.handled;
      }
    }
    if (_scope?.onBoundary(direction) == true) return KeyEventResult.handled;
    return _scope == null ? KeyEventResult.ignored : KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => FocusTraversalGroup(
    child: _RegionScope(region: this, child: widget.child),
  );
}

class _RegionScope extends InheritedWidget {
  const _RegionScope({required this.region, required super.child});
  final _RegionState region;
  @override
  bool updateShouldNotify(_RegionScope oldWidget) => region != oldWidget.region;
}

class TelevisionGridCell extends StatefulWidget {
  const TelevisionGridCell({
    super.key,
    required this.index,
    required this.child,
  });
  final int index;
  final Widget child;

  static String? describe(BuildContext context, Object identity) {
    final cell = context.findAncestorStateOfType<_CellState>();
    if (cell == null) return null;
    cell._identity = identity;
    return '第 ${cell.widget.index + 1} 项，共 ${cell._region.widget.itemCount} 项';
  }

  @override
  State<TelevisionGridCell> createState() => _CellState();
}

class _CellState extends State<TelevisionGridCell> {
  late _RegionState _region;
  final _root = FocusNode(skipTraversal: true, canRequestFocus: false);
  Object? _identity;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _region = context
        .dependOnInheritedWidgetOfExactType<_RegionScope>()!
        .region;
    _region._cells[widget.index] = this;
  }

  bool _requestFocus() {
    final node = _root.traversalDescendants.firstOrNull;
    if (node == null) return false;
    node.requestFocus();
    return true;
  }

  @override
  void dispose() {
    if (_region._cells[widget.index] == this) {
      _region._cells.remove(widget.index);
    }
    _root.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _root,
    skipTraversal: true,
    canRequestFocus: false,
    onFocusChange: (value) {
      if (value) _region._remember(this);
    },
    onKeyEvent: (_, event) => _region._key(widget.index, event),
    child: widget.child,
  );
}
