import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../../domain/video.dart';
import '../../../shared/ui/app_network_image.dart';
import '../../../shared/ui/featured_paging_scope.dart';
import '../application/playback_session.dart';

/// Use the selected picture's clock only for display. Commands, reporting and
/// danmaku stay on the foreground session until it takes ownership.
ValueListenable<PlaybackSnapshot> featuredDisplaySnapshots(
  PlaybackSession session,
) {
  final handoff = session.featuredHandoff;
  if (handoff == null) return session.snapshots;
  return _IncomingSnapshots(session, handoff.preview);
}

class _IncomingSnapshots extends ChangeNotifier
    implements ValueListenable<PlaybackSnapshot> {
  _IncomingSnapshots(this.session, this._preview);

  final PlaybackSession session;
  PlayerEngine? _preview;
  StreamSubscription<PlaybackSnapshot>? _subscription;
  ValueListenable<bool>? get _frameReady => switch (_preview) {
    VideoOutputSource(videoOutput: VideoFrameReadiness output) =>
      output.frameReady,
    _ => null,
  };

  @override
  PlaybackSnapshot get value {
    final snapshot = _preview?.currentSnapshot;
    if (snapshot == null ||
        snapshot.phase == PlaybackPhase.idle ||
        snapshot.phase == PlaybackPhase.disposed ||
        snapshot.phase == PlaybackPhase.failed) {
      return const PlaybackSnapshot(
        phase: PlaybackPhase.opening,
        generation: 0,
      );
    }
    return _frameReady?.value == false
        ? snapshot.copyWith(phase: PlaybackPhase.opening)
        : snapshot;
  }

  void _listen() {
    final preview = _preview;
    if (preview == null) return;
    _frameReady?.addListener(notifyListeners);
    _subscription = preview.snapshots.listen((_) => notifyListeners());
  }

  void _detach() {
    _frameReady?.removeListener(notifyListeners);
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void _refresh() {
    final next = session.featuredHandoff?.preview;
    if (identical(_preview, next)) return;
    _detach();
    _preview = next;
    _listen();
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      session.featuredStandby?.previewChanges.addListener(_refresh);
      _listen();
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      session.featuredStandby?.previewChanges.removeListener(_refresh);
      _detach();
    }
  }
}

/// Move the prepared texture to the player without detaching its native output.
final class _FeaturedSurfaceKey extends GlobalObjectKey {
  const _FeaturedSurfaceKey(PlayerEngine super.value);
}

/// Once the slide lands, keep the incoming picture below the normal controls
/// while the foreground source is still opening.
class FeaturedPictureScope extends InheritedWidget {
  const FeaturedPictureScope({
    super.key,
    required this.preview,
    required super.child,
  });

  final Widget? preview;

  Key surfaceKey(PlayerEngine engine) => _FeaturedSurfaceKey(engine);

  static FeaturedPictureScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FeaturedPictureScope>();

  @override
  bool updateShouldNotify(FeaturedPictureScope oldWidget) =>
      preview != oldWidget.preview;
}

/// Slides the existing player and one muted neighbor inside the visible
/// window. The route, sidebar, input owner and playback session stay put.
class FeaturedPlayerViewport extends StatefulWidget {
  const FeaturedPlayerViewport({
    super.key,
    required this.paging,
    required this.session,
    required this.child,
  });

  final FeaturedPaging paging;
  final PlaybackSession session;
  final Widget child;

  @override
  State<FeaturedPlayerViewport> createState() => _FeaturedPlayerViewportState();
}

class _FeaturedPlayerViewportState extends State<FeaturedPlayerViewport>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: featuredStepDuration,
  );
  Widget? _preview;
  bool _landed = false;
  PlayerEngine? _outgoing;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    widget.paging.slide = _slide;
  }

  @override
  void dispose() {
    if (widget.paging.slide == _slide) widget.paging.slide = null;
    widget.session.removeListener(_finishHandoff);
    _motion.dispose();
    super.dispose();
  }

  Future<bool> _slide(
    VideoSummary video,
    String cid,
    int direction,
    bool Function() commit,
  ) async {
    final session = widget.session;
    if (session.audioOnly) {
      if (!commit()) return false;
      await WidgetsBinding.instance.endOfFrame;
      return true;
    }
    final generation = session.sourceGeneration;
    session.removeListener(_finishHandoff);
    setState(() {
      _landed = false;
      _outgoing = session.engine;
      _direction = direction;
      _preview = IgnorePointer(child: _incomingPicture(video, cid));
    });
    try {
      await _motion.forward(from: 0).orCancel;
    } on TickerCanceled {
      return false;
    }
    if (!mounted) return false;
    if (generation != session.sourceGeneration || !commit()) {
      _reset();
      return false;
    }
    // Activation starts after the selected slot has rebuilt. Keep its muted
    // texture visible until the session takes it or falls back to normal open.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return true;
    if (_waitingForHandoff) {
      session.addListener(_finishHandoff);
      setState(() => _landed = true);
    } else {
      _reset();
    }
    return true;
  }

  bool get _waitingForHandoff =>
      widget.session.isResolving && identical(widget.session.engine, _outgoing);

  void _finishHandoff() {
    if (!_waitingForHandoff) _reset();
  }

  void _reset() {
    widget.session.removeListener(_finishHandoff);
    setState(() {
      _preview = null;
      _landed = false;
      _outgoing = null;
    });
  }

  Widget _incomingPicture(VideoSummary video, String cid) {
    final session = widget.session;
    return ColoredBox(
      color: Colors.black,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          session,
          session.featuredStandby?.previewChanges,
        ]),
        builder: (context, _) {
          final engine = session.featuredPreview(video.id, cid);
          if (engine != null && !identical(engine, session.engine)) {
            return VideoSurface(
              key: _FeaturedSurfaceKey(engine),
              engine: engine,
            );
          }
          return video.coverUrl.isEmpty
              ? const SizedBox.expand()
              : AppNetworkImage(
                  url: video.coverUrl,
                  fit: BoxFit.contain,
                  excludeFromSemantics: true,
                );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.opaque,
    onPointerSignal: widget.paging.onWheel,
    child: ClipRect(
      child: AnimatedBuilder(
        animation: _motion,
        child: FeaturedPictureScope(
          preview: _landed ? _preview : null,
          child: widget.child,
        ),
        builder: (context, player) {
          final preview = _landed ? null : _preview;
          final offset = preview == null
              ? 0.0
              : -_direction * featuredStepCurve.transform(_motion.value);
          return Stack(
            fit: StackFit.expand,
            children: [
              FractionalTranslation(
                translation: Offset(0, offset),
                child: player,
              ),
              if (preview != null)
                FractionalTranslation(
                  translation: Offset(0, offset + _direction),
                  child: preview,
                ),
            ],
          );
        },
      ),
    ),
  );
}
