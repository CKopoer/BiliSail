import 'dart:async';

import 'package:flutter/widgets.dart';

import '../video_enhancements.dart';
import 'video_screen_wake_lock.dart';
import 'player_contract.dart';
import 'video_composition.dart';
import 'video_output.dart';

/// Keeps presentation independent of the native player and its controller.
final class VideoSurface extends StatefulWidget {
  const VideoSurface({
    super.key,
    required this.engine,
    this.paintScale = 1,
    this.keepScreenOn = false,
    this.autoSwitchSystemHdr = false,
    this.enhancements = noVideoEnhancements,
  }) : output = null,
       assert(paintScale > 0 && paintScale < double.infinity);

  const VideoSurface.output({
    super.key,
    required VideoOutput this.output,
    this.autoSwitchSystemHdr = false,
    this.enhancements = noVideoEnhancements,
    this.paintScale = 1,
  }) : engine = null,
       keepScreenOn = false,
       assert(paintScale > 0 && paintScale < double.infinity);

  final PlayerEngine? engine;
  final VideoOutput? output;

  /// Maximum ancestor paint scale, which layout constraints do not include.
  /// Reserve these pixels so a scaled surface does not magnify a small texture.
  final double paintScale;

  /// Keeps Android and iOS awake while this foreground video is playing.
  final bool keepScreenOn;
  final bool autoSwitchSystemHdr;
  final VideoEnhancements enhancements;

  @override
  State<VideoSurface> createState() => _VideoSurfaceState();
}

final class _VideoSurfaceState extends State<VideoSurface> {
  final Object _owner = Object();
  int _layoutRevision = 0;
  ({double width, double height, double dpr})? _lastLayout;
  VideoOutput? _output;
  StreamSubscription<PlaybackSnapshot>? _wakeLockSubscription;

  static VideoOutput? _resolve(VideoSurface widget) {
    if (widget.output case final output?) return output;
    if (widget.engine case VideoOutputSource source) return source.videoOutput;
    return null;
  }

  @override
  void initState() {
    super.initState();
    _output = _resolve(widget);
    _output?.attach(_owner);
    _syncHdr();
    _syncEnhancements();
    _watchWakeLock();
  }

  @override
  void didUpdateWidget(VideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final output = _resolve(widget);
    final outputChanged = !identical(_output, output);
    if (outputChanged) {
      _output?.detach(_owner);
      _output = output;
      _layoutRevision++;
      _lastLayout = null;
      _output?.attach(_owner);
    }
    if (outputChanged || oldWidget.enhancements != widget.enhancements) {
      _syncEnhancements();
    }
    if (outputChanged ||
        oldWidget.autoSwitchSystemHdr != widget.autoSwitchSystemHdr) {
      _syncHdr();
    }
    if (oldWidget.keepScreenOn != widget.keepScreenOn ||
        !identical(oldWidget.engine, widget.engine) ||
        outputChanged) {
      _watchWakeLock();
    }
  }

  void _syncEnhancements() {
    if (_output case EnhancedVideoOutput output) {
      output.setEnhancements(_owner, widget.enhancements);
    }
  }

  void _syncHdr() {
    if (_output case SystemHdrOutput output) {
      output.setAutoSwitchSystemHdr(_owner, widget.autoSwitchSystemHdr);
    }
  }

  void _watchWakeLock() {
    _stopWatchingWakeLock();
    final engine = widget.engine;
    if (!widget.keepScreenOn ||
        !VideoScreenWakeLock.managedBySurface ||
        engine == null ||
        _output == null) {
      return;
    }
    _wakeLockSubscription = engine.snapshots.listen(_updateWakeLock);
    _updateWakeLock(engine.currentSnapshot);
  }

  void _updateWakeLock(PlaybackSnapshot snapshot) {
    final playing = switch (snapshot.phase) {
      PlaybackPhase.opening ||
      PlaybackPhase.playing ||
      PlaybackPhase.buffering => snapshot.desiredPlaying,
      _ => false,
    };
    VideoScreenWakeLock.instance.update(_owner, playing: playing);
  }

  void _stopWatchingWakeLock() {
    final subscription = _wakeLockSubscription;
    if (subscription == null) return;
    _wakeLockSubscription = null;
    unawaited(subscription.cancel());
    VideoScreenWakeLock.instance.update(_owner, playing: false);
  }

  @override
  void dispose() {
    _layoutRevision++;
    _stopWatchingWakeLock();
    _output?.detach(_owner);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final output = _output;
      final width = constraints.maxWidth * widget.paintScale;
      final height = constraints.maxHeight * widget.paintScale;
      if (output != null &&
          width.isFinite &&
          height.isFinite &&
          width > 0 &&
          height > 0) {
        // The host may scale its whole interface, including the player.
        // Size the render target for the pixels the video will actually use.
        final dpr =
            MediaQuery.maybeDevicePixelRatioOf(context) ??
            View.of(context).devicePixelRatio;
        final layout = (width: width, height: height, dpr: dpr);
        if (layout != _lastLayout) {
          _lastLayout = layout;
          final revision = ++_layoutRevision;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || revision != _layoutRevision) return;
            output.updateViewport(
              _owner,
              logicalWidth: width,
              logicalHeight: height,
              devicePixelRatio: dpr,
            );
          });
        }
      }
      return output == null
          ? const ColoredBox(color: Color(0xFF000000))
          : VideoCompositionScope.of(context)
                .buildVideoSurface(context, output);
    },
  );
}
