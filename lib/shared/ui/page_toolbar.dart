import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/presentation/workspace_activity.dart';

/// Positions titles and tabs within the space left by the toolbar actions.
class ToolbarLayout extends SingleChildLayoutDelegate {
  const ToolbarLayout(
    this.centerX, {
    this.centered = true,
    this.ellipsize = false,
  });

  ToolbarLayout.tabs(BuildContext context, double width)
    : this(width / 2, centered: PageToolbarLeading.centerTabsOf(context));

  final double centerX;
  final bool centered;
  final bool ellipsize;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final room = constraints.loosen();
    if (!centered || !ellipsize) return room;
    // Long media titles can truncate symmetrically. Scrollable tabs use the
    // whole slot instead, keeping as many destinations visible as possible.
    final width = 2.0 * math.min(centerX, room.maxWidth - centerX);
    return width >= 120 ? room.copyWith(maxWidth: width) : room;
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    centered
        ? (centerX - childSize.width / 2).clamp(
            0.0,
            size.width - childSize.width,
          )
        : 0,
    (size.height - childSize.height) / 2,
  );

  @override
  bool shouldRelayout(ToolbarLayout oldDelegate) =>
      centerX != oldDelegate.centerX ||
      centered != oldDelegate.centered ||
      ellipsize != oldDelegate.ellipsize;
}

/// Coordinates page titles and back actions with the workspace header.
class PageToolbarLeading extends InheritedWidget {
  const PageToolbarLeading({
    super.key,
    required this.leading,
    this.integrated = false,
    this.centerTabs = false,
    this.hasHeaderBack = false,
    this.details,
    required super.child,
  });

  final Widget? leading;

  /// Shared by retained primary pages, even when another tab is on top.
  final bool integrated;

  /// Only applies to horizontal category tabs in integrated page toolbars.
  final bool centerTabs;

  /// The current page can use the workspace's back action.
  final bool hasHeaderBack;

  final PageToolbarController? details;

  static Widget? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageToolbarLeading>()?.leading;

  static bool integratedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageToolbarLeading>()
          ?.integrated ??
      false;

  static bool centerTabsOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PageToolbarLeading>()
          ?.centerTabs ??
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
      centerTabs != oldWidget.centerTabs ||
      hasHeaderBack != oldWidget.hasHeaderBack ||
      details != oldWidget.details;
}

/// Lets a reader update its own actions without rebuilding the workspace.
final class PageToolbarController extends ChangeNotifier {
  _PageToolbarContentState? _source;
  bool _pending = false;
  bool _disposed = false;

  String? get title => _source?.widget.title;
  List<Widget> get actions => _source?.widget.actions ?? const [];

  void _update(_PageToolbarContentState? source) {
    if (_disposed) return;
    _source = source;
    if (_pending) return;
    _pending = true;
    // A page can change its toolbar during layout, e.g. when comments
    // replace the article after a resize.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _source = null;
    super.dispose();
  }
}

/// Replaces a detail page's local toolbar in the wide workspace.
class PageToolbarContent extends StatefulWidget {
  const PageToolbarContent({
    super.key,
    required this.title,
    required this.actions,
  });

  final String title;
  final List<Widget> actions;

  @override
  State<PageToolbarContent> createState() => _PageToolbarContentState();
}

class _PageToolbarContentState extends State<PageToolbarContent> {
  PageToolbarController? _controller;

  void _detach() {
    if (_controller?._source == this) _controller?._update(null);
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = WorkspaceActivity.isActive(context)
        ? context
              .dependOnInheritedWidgetOfExactType<PageToolbarLeading>()
              ?.details
        : null;
    if (_controller != controller) {
      _detach();
      _controller = controller;
      controller?._update(this);
    }
  }

  @override
  void didUpdateWidget(PageToolbarContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller?._update(this);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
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
