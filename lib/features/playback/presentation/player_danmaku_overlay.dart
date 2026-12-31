import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/widgets.dart';

import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';

/// All player surfaces wait for the current source's first frame. Live rooms
/// supply their own overlay so switching surfaces keeps the same arrivals.
class PlayerDanmakuOverlay extends StatelessWidget {
  const PlayerDanmakuOverlay({
    super.key,
    required this.session,
    required this.settings,
    required this.phase,
    this.overlayBuilder,
    this.surfaceKey,
  });

  final PlaybackSession session;
  final AppSettings settings;
  final PlaybackPhase phase;
  final WidgetBuilder? overlayBuilder;
  final GlobalKey? surfaceKey;

  /// Only the mounted, frame-ready surface can supply a hit. In particular a
  /// live room keeps its own arrival clock across inline/fullscreen changes.
  static DanmakuHit? hitTest(GlobalKey key, Offset position) {
    final surface = key.currentWidget;
    if (surface is! KeyedSubtree) return null;
    return switch (surface.child) {
      DanmakuOverlay(:final controller) => controller.hitTest(position),
      LiveDanmakuOverlay(:final controller) => controller.hitTest(position),
      _ => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!settings.danmakuEnabled ||
        session.audioOnly ||
        session.isResolving ||
        session.media == null ||
        session.error != null ||
        phase == PlaybackPhase.idle ||
        phase == PlaybackPhase.opening ||
        phase == PlaybackPhase.failed ||
        phase == PlaybackPhase.disposed) {
      return const SizedBox.shrink();
    }
    Widget surface(Widget child) => surfaceKey == null
        ? child
        : KeyedSubtree(key: surfaceKey, child: child);
    final overlay = Opacity(
      opacity: settings.danmakuOpacity,
      child: switch (overlayBuilder) {
        final builder? => Builder(
          builder: (context) => surface(builder(context)),
        ),
        null when session.isLive => const SizedBox.shrink(),
        null => surface(
          DanmakuOverlay(
            controller: session.danmaku,
            // Control fades must not move bottom comments or remove active lanes.
            bottomInset: 48,
          ),
        ),
      },
    );
    if (session.engine case VideoOutputSource(
      videoOutput: VideoFrameReadiness readiness,
    )) {
      return ValueListenableBuilder<bool>(
        valueListenable: readiness.frameReady,
        child: overlay,
        builder: (context, ready, child) =>
            ready ? child ?? const SizedBox.shrink() : const SizedBox.shrink(),
      );
    }
    return overlay;
  }
}
