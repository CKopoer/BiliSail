import 'package:material_ui/material_ui.dart';

import '../../core/presentation/motion_preferences.dart';

const playbackDisclosureDuration = Duration(milliseconds: 220);
const playbackDisclosureCurve = Curves.easeInOutCubic;

final class PlaybackDisclosure extends StatefulWidget {
  const PlaybackDisclosure({
    super.key,
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  State<PlaybackDisclosure> createState() => _PlaybackDisclosureState();
}

final class _PlaybackDisclosureState extends State<PlaybackDisclosure>
    with SingleTickerProviderStateMixin {
  late final _controller =
      AnimationController(vsync: this, value: widget.expanded ? 1 : 0)
        ..addStatusListener((status) {
          if (status == AnimationStatus.dismissed) setState(() {});
        });
  late final _animation = _controller.drive(
    CurveTween(curve: playbackDisclosureCurve),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = shouldReduceMotion(context)
        ? Duration.zero
        : playbackDisclosureDuration;
    if (_controller.duration == Duration.zero) {
      _controller.value = widget.expanded ? 1 : 0;
    }
  }

  @override
  void didUpdateWidget(covariant PlaybackDisclosure oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      widget.expanded ? _controller.forward() : _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.expanded && _controller.isDismissed) {
      return const SizedBox.shrink();
    }
    return ExcludeFocus(
      excluding: !widget.expanded,
      child: ExcludeSemantics(
        excluding: !widget.expanded,
        child: IgnorePointer(
          ignoring: !widget.expanded,
          child: SizeTransition(
            sizeFactor: _animation,
            alignment: Alignment.topCenter,
            child: FadeTransition(opacity: _animation, child: widget.child),
          ),
        ),
      ),
    );
  }
}
