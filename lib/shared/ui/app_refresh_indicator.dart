import 'package:material_ui/material_ui.dart';

/// Uses half of the Material refresh indicator's default pull distance.
final class AppRefreshIndicator extends StatelessWidget {
  const AppRefreshIndicator({
    super.key,
    required this.onRefresh,
    required this.child,
  });

  final RefreshCallback onRefresh;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) => notification is _RefreshDrag,
      child: RefreshIndicator(
        onRefresh: onRefresh,
        notificationPredicate: (notification) =>
            notification.depth == 0 &&
            (!_carriesVerticalScrollDistance(notification) ||
                notification is _RefreshDrag),
        child: Builder(
          builder: (context) => NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.depth == 0 &&
                  notification.metrics.axis == Axis.vertical) {
                // Scale only the indicator's input. The original notifications
                // still report the actual distance to ancestor scroll listeners.
                final scaled = switch (notification) {
                  ScrollUpdateNotification() => _RefreshScrollUpdate(
                    context,
                    notification,
                  ),
                  OverscrollNotification() => _RefreshOverscroll(
                    context,
                    notification,
                  ),
                  _ => null,
                };
                scaled?.dispatch(context);
              }
              return false;
            },
            child: child,
          ),
        ),
      ),
    );
  }

  static bool _carriesVerticalScrollDistance(ScrollNotification notification) =>
      notification.metrics.axis == Axis.vertical &&
      (notification is ScrollUpdateNotification ||
          notification is OverscrollNotification);
}

mixin _RefreshDrag on ScrollNotification {}

final class _RefreshScrollUpdate extends ScrollUpdateNotification
    with _RefreshDrag {
  _RefreshScrollUpdate(BuildContext context, ScrollUpdateNotification original)
    : super(
        context: context,
        metrics: original.metrics,
        dragDetails: original.dragDetails,
        scrollDelta: (original.scrollDelta ?? 0) * 2,
      );
}

final class _RefreshOverscroll extends OverscrollNotification
    with _RefreshDrag {
  _RefreshOverscroll(BuildContext context, OverscrollNotification original)
    : super(
        context: context,
        metrics: original.metrics,
        dragDetails: original.dragDetails,
        overscroll: original.overscroll * 2,
        velocity: original.velocity,
      );
}
