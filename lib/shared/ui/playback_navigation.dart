import 'package:material_ui/material_ui.dart';

import 'mobile_mini_player.dart';
export 'mobile_mini_player.dart';

/// Only applies to a detached playback window, never the browsing window.
bool playbackWindowUsesPlayerNavigation(TargetPlatform platform) =>
    platform == TargetPlatform.macOS;

class PlaybackBackButton extends StatelessWidget {
  const PlaybackBackButton({
    super.key,
    required this.onPressed,
    this.color,
    this.iconSize,
  });

  final VoidCallback? onPressed;
  final Color? color;
  final double? iconSize;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('player-back'),
    tooltip: '返回',
    color: color,
    onPressed: onPressed,
    icon: Icon(Icons.arrow_back_rounded, size: iconSize),
  );
}

/// Workspace actions travel with the player into its fullscreen route.
class PlaybackNavigation extends InheritedWidget {
  const PlaybackNavigation({
    super.key,
    required this.onBack,
    required this.onHome,
    this.onClose,
    this.onHistory,
    this.mobile,
    bool showInPlayer = false,
    bool showOnPlaceholder = false,
    this.replacesWindowButtons = false,
    required super.child,
  }) : showInPlayer = showInPlayer || replacesWindowButtons,
       showOnPlaceholder = showOnPlaceholder || replacesWindowButtons;

  final MobilePlaybackLocation? mobile;
  final VoidCallback onBack, onHome;
  final VoidCallback? onClose;
  final bool Function({required bool backwards})? onHistory;
  final bool showInPlayer;
  final bool showOnPlaceholder;
  final bool replacesWindowButtons;

  static PlaybackNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlaybackNavigation>();

  /// Keep navigation available when a page has no player to host its controls.
  static Widget placeholder(BuildContext context, Widget child) {
    final buttons = placeholderButtons(context);
    if (buttons == null) return child;
    return Stack(fit: StackFit.expand, children: [child, buttons]);
  }

  static Widget? placeholderButtons(BuildContext context) {
    final actions = maybeOf(context);
    if (actions == null || !actions.showOnPlaceholder) return null;
    return PositionedDirectional(
      top: 0,
      start: 0,
      child: Material(
        color: Colors.black54,
        child: PlaybackNavigationButtons(
          onBack: actions.onBack,
          onHome: actions.onHome,
          onClose: actions.onClose,
          color: Colors.white,
        ),
      ),
    );
  }

  @override
  bool updateShouldNotify(PlaybackNavigation oldWidget) =>
      mobile != oldWidget.mobile ||
      onBack != oldWidget.onBack ||
      onHome != oldWidget.onHome ||
      onClose != oldWidget.onClose ||
      onHistory != oldWidget.onHistory ||
      showOnPlaceholder != oldWidget.showOnPlaceholder ||
      replacesWindowButtons != oldWidget.replacesWindowButtons ||
      showInPlayer != oldWidget.showInPlayer;
}

class PlaybackNavigationButtons extends StatelessWidget {
  const PlaybackNavigationButtons({
    super.key,
    required this.onBack,
    required this.onHome,
    this.onClose,
    this.color,
  });

  final VoidCallback onBack, onHome;
  final VoidCallback? onClose;
  final Color? color;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      PlaybackBackButton(onPressed: onBack, color: color, iconSize: 20),
      IconButton(
        key: const ValueKey('player-home'),
        tooltip: '回到主页',
        color: color,
        onPressed: onHome,
        icon: const Icon(Icons.home_outlined, size: 20),
      ),
      if (onClose != null)
        IconButton(
          tooltip: '关闭播放',
          color: color,
          onPressed: onClose,
          icon: const Icon(Icons.close, size: 20),
        ),
    ],
  );
}
