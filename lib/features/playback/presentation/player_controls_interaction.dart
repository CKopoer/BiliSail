import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../../../core/presentation/motion_preferences.dart';
import '../../../shared/ui/featured_paging_scope.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';

/// Each presentation owns its pointers and timers. Only the visibility intent
/// survives switching between the inline, fullscreen and desktop mini views.
final class PlayerControlsInteraction {
  PlayerControlsInteraction({
    required this.visible,
    required this.settings,
    required this.session,
    this._active = true,
    this.locked,
    this.keepOpen,
    this.preventAutoHide,
    this.onActivity,
  }) : _mode = settings.value.playerControlsMode,
       _sourceGeneration = session.sourceGeneration,
       _hasError = session.error != null {
    settings.addListener(_syncMode);
  }

  final ValueNotifier<bool> visible;
  final ValueListenable<AppSettings> settings;
  final PlaybackSession session;
  final ValueListenable<bool>? locked;
  final bool Function()? keepOpen;
  final bool Function()? preventAutoHide;
  final VoidCallback? onActivity;
  bool _active;
  PlayerControlsMode _mode;
  int _sourceGeneration;
  bool _hasError;
  Timer? _hideTimer;
  final Set<int> _pressedPointers = {};
  final Set<Object> _hoveredRegions = {};
  bool _mouseInside = false;

  bool get dynamicMode => _mode == PlayerControlsMode.dynamic;
  bool get appActive => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };
  // An inactive desktop window is still visible and receives mouse hover.
  bool get appVisible =>
      appActive ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.inactive;
  bool get _canAutoHide => dynamicMode ? appVisible : appActive;
  bool get interacting =>
      _pressedPointers.isNotEmpty ||
      _hoveredRegions.isNotEmpty ||
      keepOpen?.call() == true;

  void dispose() {
    // A captured pointer can still deliver moves and its release after teardown.
    _active = false;
    _mouseInside = false;
    _pressedPointers.clear();
    _hoveredRegions.clear();
    settings.removeListener(_syncMode);
    _hideTimer?.cancel();
  }

  void _syncMode() {
    final mode = settings.value.playerControlsMode;
    if (_mode == mode) return;
    _mode = mode;
    _pressedPointers.clear();
    if (dynamicMode && _mouseInside) {
      _showDynamicControls();
    } else {
      scheduleHide();
    }
  }

  bool syncSource() {
    final generation = session.sourceGeneration;
    final hasError = session.error != null;
    if (_sourceGeneration == generation && _hasError == hasError) return false;
    _sourceGeneration = generation;
    _hasError = hasError;
    if (!dynamicMode) scheduleHide();
    return true;
  }

  void setActive(bool value) {
    _active = value;
    _mouseInside = false;
    _hoveredRegions.clear();
    resetPointers();
  }

  void resetPointers() {
    _pressedPointers.clear();
    scheduleHide();
  }

  void scheduleHide() {
    onActivity?.call();
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!_active ||
        !_canAutoHide ||
        !visible.value ||
        interacting ||
        preventAutoHide?.call() == true ||
        (!dynamicMode && _hasError)) {
      return;
    }
    _hideTimer = Timer(Duration(milliseconds: dynamicMode ? 2500 : 5000), () {
      _hideTimer = null;
      if (_active && _canAutoHide) visible.value = false;
    });
  }

  void _showDynamicControls() {
    if (locked?.value == true || !_active || !appVisible) return;
    visible.value = true;
    scheduleHide();
  }

  void onMouseActivity() {
    if (dynamicMode) {
      _showDynamicControls();
    } else {
      scheduleHide();
    }
  }

  void onMouseEnter(PointerEnterEvent event) {
    _mouseInside = true;
    onMouseActivity();
  }

  void onMouseExit(PointerExitEvent event) {
    _mouseInside = false;
    // A menu or IME candidate window can take the pointer outside the player.
    if (!dynamicMode || !_active || keepOpen?.call() == true) return;
    _hideTimer?.cancel();
    _hideTimer = null;
    visible.value = false;
  }

  void onPointerMove(PointerMoveEvent event) {
    if (event.kind == PointerDeviceKind.mouse && _mouseInside) {
      onMouseActivity();
    }
  }

  void onPointerDown(PointerDownEvent event) {
    if (locked?.value != true &&
        !session.isLive &&
        event.kind == PointerDeviceKind.touch) {
      _onControlPointerDown(event);
    }
  }

  void _onControlPointerDown(PointerDownEvent event) {
    _pressedPointers.add(event.pointer);
    scheduleHide();
  }

  void onPointerEnd(PointerEvent event) {
    if (_pressedPointers.remove(event.pointer)) scheduleHide();
  }

  void onSurfaceTap({bool controlsOnly = false}) {
    if (!_active || locked?.value == true) return;
    if (dynamicMode && !controlsOnly) {
      if (!session.isLive) {
        _showDynamicControls();
        unawaited(session.togglePlaying());
      }
    } else {
      visible.value = !visible.value;
      scheduleHide();
    }
  }

  void _onControlHoverChanged(Object region, bool hovered) {
    if (hovered) {
      _hoveredRegions.add(region);
    } else {
      _hoveredRegions.remove(region);
    }
    scheduleHide();
  }
}

class PlayerControlRegion extends StatefulWidget {
  const PlayerControlRegion({
    super.key,
    required this.interaction,
    this.trackPress = true,
    this.hitTestBehavior = HitTestBehavior.opaque,
    required this.child,
  });

  final PlayerControlsInteraction interaction;
  final bool trackPress;
  final HitTestBehavior hitTestBehavior;
  final Widget child;

  @override
  State<PlayerControlRegion> createState() => _PlayerControlRegionState();
}

class _PlayerControlRegionState extends State<PlayerControlRegion> {
  bool _hovered = false;

  void _setHovered(bool hovered) {
    if (_hovered == hovered) return;
    _hovered = hovered;
    widget.interaction._onControlHoverChanged(this, hovered);
  }

  @override
  void dispose() {
    // MouseRegion does not send an exit when a hovered control is removed.
    _setHovered(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    hitTestBehavior: widget.hitTestBehavior,
    onEnter: (_) => _setHovered(true),
    onExit: (_) => _setHovered(false),
    child: Listener(
      onPointerDown: widget.trackPress
          ? widget.interaction._onControlPointerDown
          : null,
      child: widget.child,
    ),
  );
}

// Release input immediately. The selected featured card also retains its
// measured toolbar between fades, with tickers and time updates suspended.
class FadingPlayerControls extends StatefulWidget {
  const FadingPlayerControls({
    super.key,
    required this.visible,
    this.featuredOpacity,
    required this.child,
  });

  final bool visible;
  final ValueNotifier<double>? featuredOpacity;
  final Widget child;

  // Overlays can share the toolbar's animation and release input at the
  // start of the fade, without unmounting their action and author providers.
  static Widget transition({
    required bool visible,
    required Animation<double> opacity,
    required Widget child,
  }) => IgnorePointer(
    ignoring: !visible,
    child: ExcludeFocus(
      excluding: !visible,
      child: ExcludeSemantics(
        excluding: !visible,
        child: FadeTransition(opacity: opacity, child: child),
      ),
    ),
  );

  @override
  State<FadingPlayerControls> createState() => _FadingPlayerControlsState();
}

class _FadingPlayerControlsState extends State<FadingPlayerControls>
    with SingleTickerProviderStateMixin {
  late bool _renderChild = widget.visible;
  late final _opacity = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_onOpacityStatus);
  late final _curve = CurvedAnimation(
    parent: _opacity,
    curve: Curves.easeInOut,
  );
  bool _reduceMotion = false;

  void _reportOpacity() => widget.featuredOpacity?.value = _curve.value;

  @override
  void initState() {
    super.initState();
    if (widget.featuredOpacity != null) {
      _curve.addListener(_reportOpacity);
      _reportOpacity();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        FeaturedPagingScope.maybeOf(context) != null &&
        shouldReduceMotion(context);
    if (_reduceMotion) _opacity.value = widget.visible ? 1 : 0;
  }

  void _onOpacityStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        mounted &&
        !widget.visible &&
        _renderChild) {
      setState(() => _renderChild = false);
    }
  }

  @override
  void didUpdateWidget(covariant FadingPlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.featuredOpacity != oldWidget.featuredOpacity) {
      if (oldWidget.featuredOpacity != null) {
        _curve.removeListener(_reportOpacity);
      }
      if (widget.featuredOpacity != null) {
        _curve.addListener(_reportOpacity);
        _reportOpacity();
      }
    }
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _renderChild = true;
      if (_reduceMotion) {
        _opacity.value = 1;
      } else {
        _opacity.forward();
      }
    } else {
      if (_reduceMotion) {
        _opacity.value = 0;
      } else {
        _opacity.reverse();
      }
      // A reveal can be cancelled before its first animation frame.
      if (_opacity.isDismissed) _renderChild = false;
    }
  }

  @override
  void dispose() {
    if (widget.featuredOpacity != null) _curve.removeListener(_reportOpacity);
    _curve.dispose();
    _opacity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadingPlayerControls.transition(
    visible: widget.visible,
    opacity: _curve,
    child: _renderChild || widget.featuredOpacity != null
        ? TickerMode(enabled: _renderChild, child: widget.child)
        : const SizedBox.shrink(),
  );
}
