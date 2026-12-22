import 'package:flutter/widgets.dart';

/// Workspace actions shared by the player and the detail view. Changing
/// visibility must keep the same media owner and mounted playback surface.
class TelevisionPlaybackScope extends InheritedWidget {
  const TelevisionPlaybackScope({
    super.key,
    required this.openPanel,
    required this.toggleDetails,
    required this.showingDetails,
    this.enabled = true,
    this.miniPlayer,
    required super.child,
  });

  final VoidCallback openPanel, toggleDetails;
  final bool showingDetails;
  final bool enabled;
  final TelevisionMiniPlayerController? miniPlayer;

  static TelevisionPlaybackScope? maybeOf(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<TelevisionPlaybackScope>();
    return scope?.enabled == true ? scope : null;
  }

  @override
  bool updateShouldNotify(TelevisionPlaybackScope oldWidget) =>
      enabled != oldWidget.enabled ||
      openPanel != oldWidget.openPanel ||
      miniPlayer != oldWidget.miniPlayer ||
      toggleDetails != oldWidget.toggleDetails ||
      showingDetails != oldWidget.showingDetails;
}

/// The workspace can address a floating player without owning its media.
/// Releasing an older overlay never disconnects a newer one.
class TelevisionMiniPlayerController extends ChangeNotifier {
  Object? _owner;
  VoidCallback? _focus, _restore, _close;
  bool _disposed = false;

  bool get active => _owner != null;
  void focus() => _focus?.call();
  void restore() => _restore?.call();
  void close() => _close?.call();

  VoidCallback attach({
    required VoidCallback focus,
    required VoidCallback restore,
    required VoidCallback close,
  }) {
    if (_disposed) return () {};
    final owner = Object();
    _owner = owner;
    _focus = focus;
    _restore = restore;
    _close = close;
    _changed();
    return () {
      if (!identical(_owner, owner)) return;
      _clear();
      _changed();
    };
  }

  void _changed() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }

  void _clear() {
    _owner = null;
    _focus = null;
    _restore = null;
    _close = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _clear();
    super.dispose();
  }
}

/// Page-specific commands. When a page panel is open, it owns focus and Back.
class TelevisionPlaybackActions extends InheritedWidget {
  const TelevisionPlaybackActions({
    super.key,
    this.blocked = false,
    this.previousFeatured,
    this.nextFeatured,
    this.openChat,
    this.openAuthor,
    this.openComments,
    this.openDetails,
    this.feedback,
    required super.child,
  });

  final bool blocked;
  final VoidCallback? previousFeatured,
      nextFeatured,
      openChat,
      openAuthor,
      openComments,
      openDetails;
  final ({String label, VoidCallback? onTap})? feedback;

  static TelevisionPlaybackActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TelevisionPlaybackActions>();

  @override
  bool updateShouldNotify(TelevisionPlaybackActions oldWidget) =>
      blocked != oldWidget.blocked ||
      previousFeatured != oldWidget.previousFeatured ||
      nextFeatured != oldWidget.nextFeatured ||
      openChat != oldWidget.openChat ||
      openAuthor != oldWidget.openAuthor ||
      openComments != oldWidget.openComments ||
      feedback != oldWidget.feedback ||
      openDetails != oldWidget.openDetails;
}
