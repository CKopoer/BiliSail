import 'package:flutter/widgets.dart';

import 'television_grid_focus.dart';

/// Draw outside clips, including those around scrolling rows and dialogs.
/// Route transitions and asynchronous layout changes also move controls.
class TelevisionFocusOutline extends StatefulWidget {
  const TelevisionFocusOutline({
    super.key,
    required this.enabled,
    required this.child,
  });
  final bool enabled;
  final Widget child;

  @override
  State<TelevisionFocusOutline> createState() => _OutlineState();
}

class _OutlineState extends State<TelevisionFocusOutline> {
  final _repaint = ValueNotifier(0);
  final _canvas = GlobalKey();
  RenderBox? _target;
  Rect? _painted;
  bool _tracking = false;

  void _track(Duration _) {
    _tracking = false;
    final box = _target;
    if (!mounted || !widget.enabled || box == null || !box.attached) return;
    // Observe frames requested by the page. Do not start an animation or
    // schedule another frame when the control has not moved.
    if (_rect() != _painted) _repaint.value++;
    _tracking = true;
    WidgetsBinding.instance.addPostFrameCallback(_track);
  }

  Rect? _rect() {
    final box = _target;
    final root = _canvas.currentContext?.findRenderObject();
    if (box == null ||
        !box.attached ||
        !box.hasSize ||
        root is! RenderBox ||
        !root.attached ||
        box.owner != root.owner) {
      return null;
    }
    final local = root.globalToLocal(box.localToGlobal(Offset.zero));
    final end = root.globalToLocal(
      box.localToGlobal(box.size.bottomRight(Offset.zero)),
    );
    final rect = Rect.fromPoints(local, end);
    return rect.isFinite && !rect.isEmpty ? rect : null;
  }

  @override
  void initState() {
    super.initState();
    if (widget.enabled) FocusManager.instance.addListener(_changed);
  }

  @override
  void didUpdateWidget(TelevisionFocusOutline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled == widget.enabled) return;
    if (widget.enabled) {
      FocusManager.instance.addListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.enabled) _changed();
      });
    } else {
      _target = null;
      FocusManager.instance.removeListener(_changed);
    }
  }

  void _changed() {
    _target = null;
    _repaint.value++;
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || focus is FocusScopeNode || !focus.canRequestFocus) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = focus.context;
      if (!mounted ||
          !widget.enabled ||
          !focus.hasPrimaryFocus ||
          target == null ||
          !target.mounted ||
          ModalRoute.isCurrentOf(target) == false) {
        return;
      }
      final object = target.findRenderObject();
      if (object is RenderBox && object.attached && object.hasSize) {
        _target = object;
        if (!_tracking) _track(Duration.zero);
        if (target.findAncestorWidgetOfExactType<TelevisionGridCell>() !=
            null) {
          return;
        }
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
      _repaint.value++;
    });
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (widget.enabled) _repaint.value++;
          return false;
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            if (widget.enabled)
              IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    key: _canvas,
                    painter: _FocusPainter(this),
                  ),
                ),
              ),
          ],
        ),
      );

  @override
  void dispose() {
    FocusManager.instance.removeListener(_changed);
    _repaint.dispose();
    super.dispose();
  }
}

class _FocusPainter extends CustomPainter {
  _FocusPainter(this.owner) : super(repaint: owner._repaint);
  final _OutlineState owner;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = owner._painted = owner._rect();
    if (rect == null ||
        rect.size == size ||
        !(Offset.zero & size).overlaps(rect)) {
      return;
    }
    final frame = RRect.fromRectAndRadius(
      rect.inflate(1),
      const Radius.circular(10),
    );
    final pen = Paint()..style = PaintingStyle.stroke;
    canvas.drawRRect(
      frame,
      pen
        ..color = const Color(0xDF101922)
        ..strokeWidth = 6,
    );
    canvas.drawRRect(
      frame,
      pen
        ..color = const Color(0xFFFFDF68)
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(_FocusPainter oldDelegate) => oldDelegate.owner != owner;
}
