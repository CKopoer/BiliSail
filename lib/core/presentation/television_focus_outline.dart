import 'package:flutter/widgets.dart';

/// Draw outside clips, including those around scrolling rows and dialogs.
/// Scroll notifications only invalidate the foreground paint layer.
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
    final box = owner._target;
    final root = owner._canvas.currentContext?.findRenderObject();
    if (box == null ||
        !box.attached ||
        !box.hasSize ||
        root is! RenderBox ||
        !root.attached ||
        box.owner != root.owner) {
      return;
    }
    final local = root.globalToLocal(box.localToGlobal(Offset.zero));
    final end = root.globalToLocal(
      box.localToGlobal(box.size.bottomRight(Offset.zero)),
    );
    final rect = Rect.fromPoints(local, end);
    if (!rect.isFinite ||
        rect.isEmpty ||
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
