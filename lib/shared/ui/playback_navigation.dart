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
    this.mobilePlayback = false,
    this.replacesWindowButtons = false,
    required super.child,
  }) : showInPlayer = showInPlayer || replacesWindowButtons;

  final MobilePlaybackLocation? mobile;
  final VoidCallback onBack, onHome;
  final VoidCallback? onClose;
  final bool Function({required bool backwards})? onHistory;
  final bool showInPlayer;
  // Includes Story and multi-tab pages, independent of mini-player support.
  final bool mobilePlayback;
  final bool replacesWindowButtons;

  static PlaybackNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlaybackNavigation>();

  /// Mobile failures keep navigation next to the page's own action, if any.
  static Widget? placeholderActions(BuildContext context, Widget? action) {
    final navigation = maybeOf(context);
    if (navigation == null || !navigation.mobilePlayback) return null;
    final style = TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      minimumSize: const Size(92, 40),
    );
    return OverflowBar(
      alignment: MainAxisAlignment.center,
      overflowAlignment: OverflowBarAlignment.center,
      spacing: 6,
      children: [
        TextButton(
          style: style,
          onPressed: navigation.onBack,
          child: const Text('返回'),
        ),
        if (action != null)
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 80),
            child: action,
          ),
        TextButton(
          style: style,
          onPressed: navigation.onHome,
          child: const Text('回到主页'),
        ),
      ],
    );
  }

  /// Detached windows still need their corner controls while loading.
  static Widget placeholder(BuildContext context, Widget child) {
    final buttons = placeholderButtons(context);
    if (buttons == null) return child;
    return Stack(fit: StackFit.expand, children: [child, buttons]);
  }

  static Widget? placeholderButtons(BuildContext context) {
    final actions = maybeOf(context);
    if (actions == null || !actions.replacesWindowButtons) return null;
    return PositionedDirectional(
      top: 0,
      start: 0,
      child: Material(
        color: Colors.black54,
        child: PlaybackNavigationButtons(
          onBack: actions.onBack,
          onHome: actions.onHome,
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
      mobilePlayback != oldWidget.mobilePlayback ||
      replacesWindowButtons != oldWidget.replacesWindowButtons ||
      showInPlayer != oldWidget.showInPlayer;
}

class PlaybackNavigationButtons extends StatelessWidget {
  const PlaybackNavigationButtons({
    super.key,
    required this.onBack,
    required this.onHome,
    this.color,
  });

  final VoidCallback onBack, onHome;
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
    ],
  );
}
