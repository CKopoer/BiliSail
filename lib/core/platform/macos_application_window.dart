import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../presentation/window_input_focus.dart';
import 'detached_playback_window.dart';
import 'window_service.dart';

// macOS starts its engine without an implicit native controller. Its first window
// enables native multiview before any view controller is attached; later
// playback windows can then use that same engine, isolate and dependencies.
class MacOSApplicationWindow {
  MacOSApplicationWindow(this.window);

  static const _channel = MethodChannel('bilisail/application_window');
  final DetachedPlaybackWindow window;
  final _caption = ValueNotifier((buttons: Size.zero, topInset: 0.0));

  // Native code replays activation without a window only in explicit smoke.
  // Confirm the real engine disabled frames before testing main-window recovery.
  static Future<void> prepareHeadlessStartupProbe() async {
    final binding = WidgetsBinding.instance;
    final hidden = Completer<void>();
    final listener = AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.hidden && !hidden.isCompleted) {
          hidden.complete();
        }
      },
    );
    try {
      await _channel
          .invokeMethod<void>('prepareHeadlessStartup')
          .timeout(const Duration(seconds: 5));
      if (binding.lifecycleState != AppLifecycleState.hidden) {
        await hidden.future.timeout(const Duration(seconds: 5));
      }
      if (binding.lifecycleState != AppLifecycleState.hidden ||
          binding.framesEnabled) {
        throw StateError('Headless startup probe did not disable frames');
      }
    } finally {
      listener.dispose();
    }
  }

  static Future<MacOSApplicationWindow?> create() async {
    if (!Platform.isMacOS) return null;
    await DetachedPlaybackWindow.prepareMacOSWindowing();
    var requestingExit = false;
    return MacOSApplicationWindow(
      DetachedPlaybackWindow.create(
        title: 'BiliSail',
        size: const Size(1120, 800),
        constraints: const BoxConstraints(minWidth: 420, minHeight: 560),
        onCloseRequested: () {
          if (requestingExit) return;
          requestingExit = true;
          // Cocoa calls this through the SDK's isolate-local FFI callback.
          // Leave windowShouldClose (including native tab closing) before an
          // exit request can reenter Cocoa and shut down the shared engine.
          Timer.run(() {
            unawaited(
              ServicesBinding.instance
                  .exitApplication(AppExitType.cancelable)
                  .whenComplete(() => requestingExit = false),
            );
          });
        },
      ),
    );
  }

  WindowService get service => window.windowService;

  void _updateCaption(Object? message) {
    if (message
        case {
          'viewId': final int id,
          'width': final num width,
          'height': final num height,
        }
        when id == window.viewId &&
            window.isOpen &&
            width.isFinite &&
            height.isFinite &&
            width >= 0 &&
            height >= 0) {
      final inset = message['topInset'] ?? 0;
      if (inset is! num || !inset.isFinite || inset < 0) return;
      // When a native tab strip covers the top, the traffic lights are
      // already above our header. Do not reserve their width a second time.
      _caption.value = (
        buttons: inset > 0
            ? Size.zero
            : Size(width.toDouble(), height.toDouble()),
        topInset: inset.toDouble(),
      );
    }
  }

  Future<void> prepare() async {
    // This channel belongs to the application window for the engine lifetime.
    // The green button changes system fullscreen independently of video.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'mainCaptionChanged') _updateCaption(call.arguments);
    });
    final metrics = await _channel
        .invokeMethod<Object?>('attachMainWindow', {
          'viewId': window.viewId,
          'windowHandle': service.nativeWindowHandle,
        })
        .timeout(const Duration(seconds: 5));
    _updateCaption(metrics);
    await WindowInputFocus.instance.synchronizeNativeFocusIfSupported();
  }

  Widget wrap(Widget app, {Widget? additionalView}) => window.buildView(
    WindowServiceScope(
      service: service,
      child: ViewAnchor(
        view: additionalView,
        child: MacOSMainCaption(notifier: _caption, child: app),
      ),
    ),
  );

  void present(Widget app, {Widget? additionalView}) {
    runWidget(wrap(app, additionalView: additionalView));
    WidgetsBinding.instance.platformDispatcher.scheduleFrame();
  }
}

/// The controls beside the Flutter header and native chrome above it.
typedef MacOSCaptionMetrics = ({Size buttons, double topInset});

class MacOSMainCaption
    extends InheritedNotifier<ValueNotifier<MacOSCaptionMetrics>> {
  const MacOSMainCaption({
    super.key,
    required super.notifier,
    required super.child,
  });

  static MacOSCaptionMetrics? of(BuildContext context) {
    final metrics = context
        .dependOnInheritedWidgetOfExactType<MacOSMainCaption>()
        ?.notifier
        ?.value;
    if (metrics == null) return null;
    // InterfaceScale can change Flutter layout units independently of AppKit.
    final scale =
        View.of(context).devicePixelRatio /
        MediaQuery.devicePixelRatioOf(context);
    return (
      buttons: metrics.buttons * scale,
      topInset: metrics.topInset * scale,
    );
  }
}
