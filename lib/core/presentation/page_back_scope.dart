import 'package:flutter/widgets.dart';

import 'workspace_activity.dart';

/// Page-local back steps run before the workspace changes or closes a page.
final class PageBackController extends ChangeNotifier {
  final _handlers = <_PageBackHandlerState>[];
  bool _notificationPending = false;
  bool _disposed = false;

  bool get canGoBack => _handlers.any((handler) => handler.enabled);
  bool get hidesBottomNavigation =>
      _handlers.any((handler) => handler.hidesBottomNavigation);
  bool get pinsBottomNavigation =>
      _handlers.any((handler) => handler.pinsBottomNavigation);

  bool goBack() {
    for (final handler in _handlers.reversed.toList()) {
      if (handler.enabled && handler.widget.onBack()) return true;
    }
    return false;
  }

  void _changed() {
    if (_disposed || _notificationPending) return;
    _notificationPending = true;
    // Descendants register during build; update shell chrome after that frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _notificationPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _handlers.clear();
    super.dispose();
  }
}

final class PageBackScope extends InheritedWidget {
  const PageBackScope({
    super.key,
    required this.controller,
    this.route,
    required super.child,
  });

  final PageBackController controller;

  /// A scope inside a popup owns only the handlers on that route.
  final ModalRoute<Object?>? route;

  static PageBackController? maybeOf(
    BuildContext context,
    ModalRoute<Object?>? currentRoute,
  ) {
    final scope = context.dependOnInheritedWidgetOfExactType<PageBackScope>();
    if (currentRoute is PopupRoute && scope?.route != currentRoute) return null;
    return scope?.controller;
  }

  @override
  bool updateShouldNotify(PageBackScope oldWidget) =>
      controller != oldWidget.controller || route != oldWidget.route;
}

final class PageBackHandler extends StatefulWidget {
  const PageBackHandler({
    super.key,
    required this.enabled,
    required this.onBack,
    this.hideBottomNavigation = false,
    this.pinBottomNavigation = false,
    required this.child,
  }) : assert(!hideBottomNavigation || !pinBottomNavigation);

  final bool enabled;
  final bool Function() onBack;

  /// Lets an enabled detail view take the space normally used by the bottom bar.
  final bool hideBottomNavigation;

  /// Keep a visible page's viewport stable even when it has no local Back step.
  final bool pinBottomNavigation;
  final Widget child;

  @override
  State<PageBackHandler> createState() => _PageBackHandlerState();
}

final class _PageBackHandlerState extends State<PageBackHandler> {
  PageBackController? _controller;
  bool _active = true;
  bool _visible = true;
  ModalRoute<Object?>? _route;

  bool get enabled => mounted && _active && widget.enabled;
  bool get hidesBottomNavigation =>
      mounted && _visible && widget.enabled && widget.hideBottomNavigation;
  bool get pinsBottomNavigation =>
      mounted && _visible && widget.pinBottomNavigation;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = WorkspaceActivity.isActive(context);
    _visible = WorkspaceActivity.isVisible(context);
    _route = ModalRoute.of(context);
    final controller = PageBackScope.maybeOf(context, _route);
    if (_controller != controller) {
      _controller?._handlers.remove(this);
      _controller?._changed();
      _controller = controller;
      _controller?._handlers.add(this);
    }
    _controller?._changed();
  }

  @override
  void didUpdateWidget(PageBackHandler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled ||
        oldWidget.hideBottomNavigation != widget.hideBottomNavigation ||
        oldWidget.pinBottomNavigation != widget.pinBottomNavigation) {
      _controller?._changed();
    }
  }

  @override
  void dispose() {
    _controller?._handlers.remove(this);
    _controller?._changed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _controller != null
      ? widget.child
      : PopScope<Object?>(
          canPop: !enabled,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && enabled && (_route?.isCurrent ?? true)) {
              widget.onBack();
            }
          },
          child: widget.child,
        );
}
