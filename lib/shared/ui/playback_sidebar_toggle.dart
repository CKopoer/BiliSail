import 'package:material_ui/material_ui.dart';

import 'app_transitions.dart';
import 'playback_navigation.dart';

import '../../core/presentation/page_back_scope.dart';

/// The playback page owns the panel state, including manual overrides.
class PlaybackInfoScope extends InheritedWidget {
  const PlaybackInfoScope({
    super.key,
    required this.showInfo,
    required this.tooltip,
    required this.onToggle,
    this.hasEdgeToggle = false,
    required super.child,
  });

  PlaybackInfoScope.player({
    super.key,
    required this.showInfo,
    required this.tooltip,
    required this.onToggle,
    required bool wide,
    required Widget player,
  }) : hasEdgeToggle = wide,
       super(
         child: PageBackHandler(
           enabled: !showInfo,
           onBack: () {
             onToggle();
             return true;
           },
           child: player,
         ),
       );

  final bool showInfo, hasEdgeToggle;
  final String tooltip;
  final VoidCallback onToggle;

  static PlaybackInfoScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlaybackInfoScope>();

  static PlaybackInfoScope? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlaybackInfoScope>();

  Widget? buildEdgeToggle({Widget Function(Widget button)? wrap}) {
    if (!hasEdgeToggle) return null;
    final button = _SidebarEdgeToggle(showInfo: showInfo, onToggle: onToggle);
    return Align(
      alignment: Alignment.centerRight,
      child: wrap?.call(button) ?? button,
    );
  }

  /// Listening and casting have persistent controls.
  static Widget withEdgeToggle(BuildContext context, Widget child) => Stack(
    fit: StackFit.expand,
    children: [child, ?maybeOf(context)?.buildEdgeToggle()],
  );

  @override
  bool updateShouldNotify(PlaybackInfoScope oldWidget) =>
      showInfo != oldWidget.showInfo ||
      hasEdgeToggle != oldWidget.hasEdgeToggle ||
      tooltip != oldWidget.tooltip ||
      onToggle != oldWidget.onToggle;
}

class _SidebarEdgeToggle extends StatelessWidget {
  const _SidebarEdgeToggle({required this.showInfo, required this.onToggle});

  final bool showInfo;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: showInfo,
    child: Material(
      type: MaterialType.transparency,
      child: IconButton(
        tooltip: showInfo ? '收起右侧信息栏' : '展开右侧信息栏',
        onPressed: onToggle,
        style: IconButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.black45,
          fixedSize: const Size(36, 56),
          minimumSize: Size.zero,
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        icon: DisclosureIcon(
          expanded: showInfo,
          expandedIcon: Icons.chevron_right,
          collapsedIcon: Icons.chevron_left,
        ),
      ),
    ),
  );
}

class PlaybackSidebarToggle extends StatelessWidget {
  const PlaybackSidebarToggle({super.key, this.color}) : _control = null;

  const PlaybackSidebarToggle.controlled({
    super.key,
    this.color,
    required bool expanded,
    required String tooltip,
    required VoidCallback onToggle,
  }) : _control = (expanded, tooltip, onToggle);

  final Color? color;
  final (bool, String, VoidCallback)? _control;

  @override
  Widget build(BuildContext context) {
    final control =
        _control ??
        switch (PlaybackInfoScope.maybeOf(context)) {
          PlaybackInfoScope(:final showInfo, :final tooltip, :final onToggle) =>
            (showInfo, tooltip, onToggle),
          null => null,
        };
    if (control == null) return const SizedBox.shrink();
    final (expanded, tooltip, onToggle) = control;
    return Semantics(
      expanded: expanded,
      child: IconButton(
        color: color,
        tooltip: tooltip,
        onPressed: onToggle,
        icon: Icon(
          expanded ? Icons.zoom_out_map_rounded : Icons.zoom_in_map_rounded,
          size: 20,
        ),
      ),
    );
  }
}

/// Offline rooms and unavailable episodes have no playback toolbar.
class PlaybackInfoPlaceholder extends StatelessWidget {
  const PlaybackInfoPlaceholder({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ?PlaybackNavigation.placeholderButtons(context),
      const Align(
        alignment: Alignment.bottomRight,
        child: SafeArea(
          top: false,
          child: Material(
            color: Colors.black54,
            child: PlaybackSidebarToggle(color: Colors.white),
          ),
        ),
      ),
      ?PlaybackInfoScope.maybeOf(context)?.buildEdgeToggle(),
    ],
  );
}
