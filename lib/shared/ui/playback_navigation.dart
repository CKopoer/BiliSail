import 'package:material_ui/material_ui.dart';

import 'mobile_mini_player.dart';
export 'mobile_mini_player.dart';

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
    this.onHistory,
    this.mobile,
    this.showInPlayer = false,
    required super.child,
  });

  final MobilePlaybackLocation? mobile;
  final VoidCallback onBack, onHome;
  final bool Function({required bool backwards})? onHistory;
  final bool showInPlayer;

  static PlaybackNavigation? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlaybackNavigation>();

  @override
  bool updateShouldNotify(PlaybackNavigation oldWidget) =>
      mobile != oldWidget.mobile ||
      onBack != oldWidget.onBack ||
      onHome != oldWidget.onHome ||
      onHistory != oldWidget.onHistory ||
      showInPlayer != oldWidget.showInPlayer;
}
