import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerSignalEvent;
import 'package:flutter/widgets.dart';

import '../../domain/video.dart';
import 'player_picture.dart';

typedef PrepareFeaturedAdvance = bool Function(VideoId id, String cid);

/// Fullscreen routes and mini overlays live outside the inline page tree.
/// Keep their input and completion tied to this viewer's selection.
final class FeaturedPaging {
  FeaturedPaging({
    required this.onWheel,
    required this.onStep,
    required this.onCompleted,
  });

  final void Function(PointerSignalEvent) onWheel;
  final ValueChanged<int> onStep;
  final Future<void> Function(PrepareFeaturedAdvance prepareNext) onCompleted;

  /// Non-null while a player presentation owns the viewport.
  bool Function()? presentationActive;
}

// The PageView slot owns its inline surface in both preview and selected modes.
final class FeaturedInlinePicture {
  final controller = PlayerPictureController();
  final suspended = ValueNotifier(false);
  bool _disposed = false;

  void setSuspended(bool value) {
    if (!_disposed) suspended.value = value;
  }

  void dispose() {
    _disposed = true;
    controller.dispose();
    suspended.dispose();
  }
}

typedef FeaturedOverlayBuilder = Widget Function(
  ValueListenable<double> controlsOpacity,
);

/// The height range spans the space above the expanded toolbar and the full
/// viewport. The overlay uses both endpoints to dock throughout the fade.
BoxConstraints featuredOverlayConstraints(
  Size viewport,
  double toolbarHeight,
) => BoxConstraints.tight(viewport).copyWith(
  minHeight: (viewport.height - toolbarHeight).clamp(0.0, viewport.height),
);

/// Both the picture and its interactive overlays are inside this mouse region.
class FeaturedPlayerMouseRegion extends StatefulWidget {
  const FeaturedPlayerMouseRegion({super.key, required this.child});
  final Widget child;

  static ValueListenable<PointerEvent?>? eventsOf(BuildContext context) =>
      context
          .findAncestorStateOfType<_FeaturedPlayerMouseRegionState>()
          ?.events;

  @override
  State<FeaturedPlayerMouseRegion> createState() =>
      _FeaturedPlayerMouseRegionState();
}

class _FeaturedPlayerMouseRegionState extends State<FeaturedPlayerMouseRegion> {
  final events = ValueNotifier<PointerEvent?>(null);

  void _onMouseEvent(PointerEvent event) => events.value = event;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: _onMouseEvent,
    onHover: _onMouseEvent,
    onExit: _onMouseEvent,
    child: widget.child,
  );

  @override
  void dispose() {
    events.dispose();
    super.dispose();
  }
}

/// Identifies playback owned by a featured viewer.
class FeaturedPagingScope extends InheritedWidget {
  const FeaturedPagingScope({
    super.key,
    required super.child,
    this.paging,
    this.inlinePicture,
    this.videoOverlay,
    this.showVideoOverlays = true,
    this.onToggleVideoOverlays,
    this.showWorkspaceNavigation = false,
    this.onOpenDetails,
  });

  final FeaturedOverlayBuilder? videoOverlay;
  final FeaturedPaging? paging;
  final FeaturedInlinePicture? inlinePicture;
  final bool showVideoOverlays;
  final VoidCallback? onToggleVideoOverlays;
  final bool showWorkspaceNavigation;
  final VoidCallback? onOpenDetails;

  static FeaturedPagingScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FeaturedPagingScope>();
  @override
  bool updateShouldNotify(FeaturedPagingScope oldWidget) =>
      paging != oldWidget.paging ||
      !identical(inlinePicture, oldWidget.inlinePicture) ||
      videoOverlay != oldWidget.videoOverlay ||
      showVideoOverlays != oldWidget.showVideoOverlays ||
      onToggleVideoOverlays != oldWidget.onToggleVideoOverlays ||
      showWorkspaceNavigation != oldWidget.showWorkspaceNavigation ||
      onOpenDetails != oldWidget.onOpenDetails;
}
