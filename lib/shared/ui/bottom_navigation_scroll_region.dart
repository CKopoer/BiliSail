import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/presentation/input_scope.dart';
import '../../core/presentation/motion_preferences.dart';
import '../../core/presentation/workspace_activity.dart';
import 'featured_navigation_scope.dart';
import 'smooth_scroll_behavior.dart';

class BottomNavigationScrollRegion extends StatefulWidget {
  const BottomNavigationScrollRegion({
    super.key,
    required this.destination,
    required this.navigation,
    required this.navigationHeight,
    required this.keyboardOpen,
    required this.frameBuilder,
    required this.child,
    this.manualToggle = false,
    this.featuredSidebarNavigation,
  });

  final Object destination;
  final Widget? navigation;
  final double navigationHeight;
  final bool keyboardOpen;
  final Widget Function(
    BuildContext context,
    Widget body,
    bool featuredBottomNavigationCollapsed,
  )
  frameBuilder;
  final Widget child;
  final bool manualToggle;
  final FeaturedNavigation? featuredSidebarNavigation;

  @override
  State<BottomNavigationScrollRegion> createState() =>
      _BottomNavigationScrollRegionState();
}

class _BottomNavigationScrollRegionState
    extends State<BottomNavigationScrollRegion> {
  static const _minimumTravel = 24.0;
  static const _wheelPause = Duration(milliseconds: 180);

  bool _active = true;
  bool _visible = true;
  bool? _pendingVisibility;
  bool _updateScheduled = false;
  double _dragTravel = 0;
  double _wheelTravel = 0;
  Duration? _lastWheelInput;
  double? _pendingWheel;
  WeakReference<BuildContext>? _collapsedBy;

  bool get _usesFeaturedNavigation =>
      widget.navigation != null && widget.manualToggle;
  bool get _reactsToScrolling =>
      _active &&
      widget.navigation != null &&
      !widget.keyboardOpen &&
      !widget.manualToggle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _active = WorkspaceActivity.isActive(context);
    if (!_active) _reset();
  }

  @override
  void didUpdateWidget(BottomNavigationScrollRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.destination != oldWidget.destination ||
        widget.navigation == null ||
        (widget.keyboardOpen && !widget.manualToggle)) {
      _reset();
    }
  }

  void _reset() {
    _visible = true;
    _pendingVisibility = null;
    _dragTravel = 0;
    _wheelTravel = 0;
    _lastWheelInput = null;
    _pendingWheel = null;
    _collapsedBy = null;
  }

  bool _onNotification(Notification notification, double reservedHeight) {
    if (!_reactsToScrolling) return false;
    switch (notification) {
      case ScrollMetricsNotification(:final metrics, :final context):
        // Resizing or deleting items can also remove the last reverse drag.
        // Ignore unrelated scrollables, including retained tabs.
        if (identical(_collapsedBy?.target, context) &&
            metrics.maxScrollExtent <= metrics.minScrollExtent) {
          _requestVisibility(true);
        }
      case ScrollStartNotification(:final metrics, :final dragDetails):
        if (metrics.axis == Axis.vertical && dragDetails != null) {
          _dragTravel = 0;
        }
      case ScrollUpdateNotification(
        :final metrics,
        :final context,
        :final dragDetails,
      ):
      case OverscrollNotification(
        :final metrics,
        :final context,
        :final dragDetails,
      ):
        if (metrics.axis != Axis.vertical) return false;
        if (dragDetails != null) {
          final delta = -dragDetails.delta.dy;
          if (delta.isFinite && delta != 0) {
            _dragTravel = _accumulate(
              _dragTravel,
              delta,
              source: context,
              canHide: _canHide(metrics, reservedHeight),
            );
          }
        } else if (_pendingWheel != null) {
          _resolveWheel(metrics, context, reservedHeight);
        }
      case SmoothWheelNotification(:final position):
        _resolveWheel(
          position,
          position.context.notificationContext,
          reservedHeight,
        );
    }
    return false;
  }

  // Compare the whole range, even if the gesture has already reached the end.
  bool _canHide(ScrollMetrics metrics, double reservedHeight) =>
      metrics.axis == Axis.vertical &&
      metrics.maxScrollExtent - metrics.minScrollExtent > reservedHeight;

  void _onPointerSignal(PointerSignalEvent event) {
    _pendingWheel = null;
    if (!_reactsToScrolling ||
        event is! PointerScrollEvent ||
        (event.kind != PointerDeviceKind.mouse &&
            event.kind != PointerDeviceKind.trackpad) ||
        InputModifierScope.anyPressedOf(context, const [
          LogicalKeyboardKey.altLeft,
          LogicalKeyboardKey.altRight,
          LogicalKeyboardKey.controlLeft,
          LogicalKeyboardKey.controlRight,
          LogicalKeyboardKey.metaLeft,
          LogicalKeyboardKey.metaRight,
          LogicalKeyboardKey.shiftLeft,
          LogicalKeyboardKey.shiftRight,
        ])) {
      return;
    }
    final delta = event.scrollDelta;
    if (!delta.isFinite || delta.dy.abs() <= delta.dx.abs()) return;
    if (_lastWheelInput case final last?
        when event.timeStamp - last > _wheelPause) {
      _wheelTravel = 0;
    }
    _lastWheelInput = event.timeStamp;
    if (delta.dy < 0) {
      // At the top edge no scrollable needs to accept the reveal gesture.
      _wheelTravel = _accumulate(_wheelTravel, delta.dy);
      return;
    }
    // The pointer signal resolver runs synchronously after hit testing.
    // Native scrolling emits an update, smooth scrolling names its target.
    // An unclaimed signal must not hide the bar on a later unrelated scroll.
    _pendingWheel = delta.dy;
    scheduleMicrotask(() => _pendingWheel = null);
  }

  void _resolveWheel(
    ScrollMetrics metrics,
    BuildContext? source,
    double reservedHeight,
  ) {
    final wheel = _pendingWheel;
    if (wheel == null) return;
    _pendingWheel = null;
    _wheelTravel = _accumulate(
      _wheelTravel,
      wheel,
      source: source,
      canHide: _canHide(metrics, reservedHeight),
    );
  }

  double _accumulate(
    double previous,
    double delta, {
    BuildContext? source,
    bool canHide = false,
  }) {
    if (delta > 0 && !canHide) return 0;
    final travel = previous.sign == delta.sign ? previous + delta : delta;
    if (travel.abs() < _minimumTravel) return travel;
    _requestVisibility(travel < 0, source: source);
    return 0;
  }

  void _requestVisibility(bool visible, {BuildContext? source}) {
    if ((_pendingVisibility ?? _visible) == visible) return;
    _collapsedBy = visible || source == null ? null : WeakReference(source);
    _pendingVisibility = visible;
    if (_updateScheduled) return;
    _updateScheduled = true;
    // Apply scroll notifications after layout and let pointer signals resolve.
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _updateScheduled = false;
      if (!mounted) return;
      final pending = _pendingVisibility;
      _pendingVisibility = null;
      if (pending != null && pending != _visible) {
        setState(() => _visible = pending);
      }
    });
    binding.ensureVisualUpdate();
  }

  void _showFeaturedNavigation() => _setFeaturedNavigationVisible(true);
  void _hideFeaturedNavigation() => _setFeaturedNavigationVisible(false);

  void _setFeaturedNavigationVisible(bool visible) {
    if (_active && _usesFeaturedNavigation && _visible != visible) {
      setState(() => _visible = visible);
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.frameBuilder(
      context,
      Builder(builder: _body),
      _usesFeaturedNavigation && !_visible,
    );
  }

  Widget _body(BuildContext context) {
    final navigation = widget.navigation;
    final showBar = navigation != null && _visible && !widget.keyboardOpen;
    final reservedHeight =
        widget.navigationHeight + MediaQuery.paddingOf(context).bottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Resize the viewport once per toggle. Only the bar moves on animation ticks.
        Padding(
          padding: EdgeInsets.only(
            bottom: showBar ? widget.navigationHeight : 0,
          ),
          child: SafeArea(
            left: false,
            top: false,
            right: false,
            bottom: showBar,
            child: FeaturedNavigationScope(
              navigation: _usesFeaturedNavigation
                  ? (
                      placement: FeaturedNavigationPlacement.bottom,
                      visible: _visible,
                      onToggle: _visible
                          ? _hideFeaturedNavigation
                          : _showFeaturedNavigation,
                    )
                  : widget.featuredSidebarNavigation,
              child: NotificationListener<Notification>(
                onNotification: (notification) =>
                    _onNotification(notification, reservedHeight),
                child: Listener(
                  onPointerSignal: _onPointerSignal,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
        if (navigation != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // Both navigation variants include their own bottom SafeArea.
            // Slide the entire painted bar, including that inset.
            child: ClipRect(
              child: _animatedNavigation(context, navigation, visible: showBar),
            ),
          ),
      ],
    );
  }

  Widget _animatedNavigation(
    BuildContext context,
    Widget navigation, {
    required bool visible,
  }) {
    final animate =
        _active && !widget.keyboardOpen && !shouldReduceMotion(context);
    final target = visible ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: target, end: target),
      duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
      curve: Curves.easeOutCubic,
      child: TickerMode(
        enabled: _active && visible,
        child: RepaintBoundary(child: navigation),
      ),
      builder: (context, value, child) {
        final progress = animate ? value : target;
        final interactive = _active && visible && progress == 1;
        return Offstage(
          offstage: progress == 0,
          child: ExcludeFocus(
            excluding: !interactive,
            child: ExcludeSemantics(
              excluding: !interactive,
              child: IgnorePointer(
                ignoring: !interactive,
                child: FractionalTranslation(
                  translation: Offset(0, 1 - progress),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
