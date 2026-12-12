import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Aligns a title or a scrollable strip to the whole toolbar, within the slot
/// left by its siblings. A following action (e.g. new tab) stays beside it.
class ToolbarCenter extends SingleChildLayoutDelegate {
  const ToolbarCenter(
    this.centerX, {
    this.followingWidth = 0,
    this.ellipsize = false,
  });

  final double centerX, followingWidth;
  final bool ellipsize;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = constraints.loosen();
    if (!ellipsize) return room;
    // Long media titles can truncate symmetrically. Scrollable tabs use the
    // whole slot instead, keeping as many destinations visible as possible.
    final width = 2.0 * math.min(centerX, room.maxWidth - centerX);
    return width >= 120 ? room.copyWith(maxWidth: width) : room;
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (centerX - (childSize.width - followingWidth) / 2).clamp(
      0.0,
      size.width - childSize.width,
    ),
    (size.height - childSize.height) / 2,
  );

  @override
  bool shouldRelayout(ToolbarCenter oldDelegate) =>
      centerX != oldDelegate.centerX ||
      ellipsize != oldDelegate.ellipsize ||
      followingWidth != oldDelegate.followingWidth;
}

/// Coordinates page titles and back actions with the workspace header.
class PageToolbarLeading extends InheritedWidget {
  const PageToolbarLeading({
    super.key,
    required this.leading,
    this.integrated = false,
    this.hasHeaderBack = false,
    required super.child,
  });

  final Widget? leading;

  /// Shared by retained primary pages, even when another tab is on top.
  final bool integrated;

  /// The current page can use the workspace's back action.
  final bool hasHeaderBack;

  static Widget? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageToolbarLeading>()?.leading;

  static bool integratedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageToolbarLeading>()
          ?.integrated ??
      false;

  static bool hasHeaderBackOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageToolbarLeading>()
          ?.hasHeaderBack ??
      false;

  @override
  bool updateShouldNotify(PageToolbarLeading oldWidget) =>
      leading != oldWidget.leading ||
      integrated != oldWidget.integrated ||
      hasHeaderBack != oldWidget.hasHeaderBack;
}

/// A page title and actions that keep their touch targets at narrow widths.
class PageToolbar extends StatelessWidget {
  const PageToolbar({super.key, required this.title, this.actions = const []});

  final String title;
  final List<Widget> actions;

  static final actionTheme = IconButtonThemeData(
    style: IconButton.styleFrom(
      minimumSize: const Size.square(48),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.padded,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final leading = PageToolbarLeading.maybeOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(leading == null ? 20 : 8, 12, 8, 4),
      child: IconButtonTheme(
        data: actionTheme,
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Below the width of the controls themselves, allow scrolling
            // instead of shrinking or overlapping their touch targets.
            final controlsWidth =
                (actions.length + (leading == null ? 0 : 1)) * 48.0;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: math.max(constraints.maxWidth, controlsWidth),
                child: Row(
                  children: [
                    ?leading,
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(height: 20 / 16),
                      ),
                    ),
                    ...actions,
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
