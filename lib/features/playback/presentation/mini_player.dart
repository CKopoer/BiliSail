import 'dart:async';
import 'dart:math' as math;

import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_service.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';
import 'featured_player_viewport.dart';
import 'player_controls_interaction.dart';
import 'player_danmaku_overlay.dart';
import 'playback_snapshot_builder.dart';
import 'playback_audio_notice.dart';

/// The surrounding overlay is non-modal, so leaving the controls can return
/// focus to the browser. Its output replaces the inline surface after a frame.
class TelevisionMiniPlayer extends StatefulWidget {
  const TelevisionMiniPlayer({
    super.key,
    required this.session,
    required this.controller,
    required this.openPanel,
    required this.onRestore,
    required this.onClose,
  });

  final PlaybackSession session;
  final TelevisionMiniPlayerController? controller;
  final VoidCallback? openPanel;
  final VoidCallback onRestore, onClose;

  @override
  State<TelevisionMiniPlayer> createState() => _TelevisionMiniPlayerState();
}

class _TelevisionMiniPlayerState extends State<TelevisionMiniPlayer> {
  static const _corners = [
    Alignment.topRight,
    Alignment.bottomRight,
    Alignment.bottomLeft,
    Alignment.topLeft,
  ];
  final _play = FocusNode(debugLabel: 'TV mini playback');
  VoidCallback? _detach;
  int _corner = 0;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _attach();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus());
  }

  void _focus() {
    if (mounted && _play.context != null) _play.requestFocus();
  }

  void _attach() {
    _detach = widget.controller?.attach(
      focus: _focus,
      restore: () => widget.onRestore(),
      close: () => widget.onClose(),
    );
  }

  @override
  void didUpdateWidget(TelevisionMiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _detach?.call();
      _attach();
    }
  }

  @override
  void dispose() {
    _detach?.call();
    _play.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: TelevisionScope.safeInsets(context),
    child: Align(
      alignment: _corners[_corner],
      child: SizedBox(
        width: 320,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Material(
            key: const ValueKey('tv-mini-player'),
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                VideoSurface(engine: widget.session.engine, keepScreenOn: true),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Focus(
                    canRequestFocus: false,
                    onFocusChange: (value) => setState(() => _focused = value),
                    child: Opacity(
                      opacity: _focused ? 1 : 0,
                      child: ColoredBox(
                        color: Colors.black87,
                        child: IconTheme(
                          data: const IconThemeData(color: Colors.white),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                PlaybackSnapshotBuilder(
                                  snapshots: widget.session.snapshots,
                                  select: (s) => s.desiredPlaying,
                                  builder: (context, snapshot) => IconButton(
                                    focusNode: _play,
                                    tooltip: snapshot.desiredPlaying
                                        ? '暂停小窗'
                                        : '播放小窗',
                                    icon: Icon(
                                      snapshot.desiredPlaying
                                          ? Icons.pause
                                          : Icons.play_arrow,
                                    ),
                                    onPressed: () => unawaited(
                                      widget.session.togglePlaying(),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '移动小窗',
                                  icon: const Icon(Icons.open_with),
                                  onPressed: () => setState(
                                    () => _corner =
                                        (_corner + 1) % _corners.length,
                                  ),
                                ),
                                if (widget.openPanel case final open?)
                                  IconButton(
                                    tooltip: '工作区',
                                    icon: const Icon(Icons.dashboard_outlined),
                                    onPressed: open,
                                  ),
                                IconButton(
                                  tooltip: '恢复小窗',
                                  icon: const Icon(Icons.fullscreen),
                                  onPressed: widget.onRestore,
                                ),
                                IconButton(
                                  tooltip: '关闭小窗',
                                  icon: const Icon(Icons.close),
                                  onPressed: widget.onClose,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class MiniPlayerActions extends InheritedWidget {
  const MiniPlayerActions({
    super.key,
    required this.onEnter,
    this.label = '迷你小窗',
    this.enabled = true,
    required this.window,
    required super.child,
  });
  final VoidCallback onEnter;
  final String label;
  final bool enabled;
  final WindowService window;
  static MiniPlayerActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MiniPlayerActions>();
  @override
  bool updateShouldNotify(MiniPlayerActions oldWidget) =>
      enabled != oldWidget.enabled ||
      label != oldWidget.label ||
      onEnter != oldWidget.onEnter ||
      window != oldWidget.window;
}

/// The page retains the playback session. Desktop mini windows also reuse
/// its danmaku settings and the live room's overlay.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({
    super.key,
    required this.session,
    required this.window,
    required this.settings,
    required this.controlsVisible,
    required this.onToggleComments,
    required this.onRestore,
    required this.onClose,
    this.danmakuOverlayBuilder,
    this.systemPip = false,
  });
  final PlaybackSession session;
  final WindowService window;
  final ValueListenable<AppSettings> settings;
  final ValueNotifier<bool> controlsVisible;
  final VoidCallback onToggleComments;
  final WidgetBuilder? danmakuOverlayBuilder;
  final VoidCallback onRestore;
  final VoidCallback onClose;
  final bool systemPip;
  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> with WidgetsBindingObserver {
  PlayerControlsInteraction? _desktop;
  double? _seekPosition;
  int? _seekGeneration;
  bool _floatingVisible = true;
  Timer? _floatingHide;

  void _showFloatingControls() {
    if (!mounted) return;
    setState(() => _floatingVisible = true);
    _floatingHide?.cancel();
    _floatingHide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _floatingVisible = false);
    });
  }

  @override
  void initState() {
    super.initState();
    if (widget.window.hasDesktopWindow) {
      _desktop = PlayerControlsInteraction(
        visible: widget.controlsVisible,
        settings: widget.settings,
        session: widget.session,
      )..scheduleHide();
      WidgetsBinding.instance.addObserver(this);
    } else if (!widget.systemPip) {
      _showFloatingControls();
    }
  }

  @override
  void didUpdateWidget(MiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _desktop?.syncSource();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _desktop?.resetPointers();
  }

  @override
  void dispose() {
    if (_desktop != null) WidgetsBinding.instance.removeObserver(this);
    _desktop?.dispose();
    _floatingHide?.cancel();
    super.dispose();
  }

  Widget _button(
    String label,
    IconData icon,
    VoidCallback action, {
    bool selected = false,
  }) => IconButton(
    tooltip: label,
    onPressed: action,
    isSelected: selected,
    style: IconButton.styleFrom(
      foregroundColor: selected ? const Color(0xffff9ab8) : Colors.white,
      backgroundColor: Colors.black38,
      minimumSize: const Size(40, 40),
      padding: const EdgeInsets.all(8),
    ),
    icon: Icon(icon, size: 20),
  );

  Widget _controlRegion(Widget child) {
    final desktop = _desktop;
    if (desktop == null) return child;
    return PlayerControlRegion(interaction: desktop, child: child);
  }

  Widget _danmakuLayer() {
    final overlay = ValueListenableBuilder<AppSettings>(
      valueListenable: widget.settings,
      builder: (context, settings, _) => PlaybackSnapshotBuilder(
        snapshots: widget.session.snapshots,
        select: (snapshot) => snapshot.phase,
        builder: (context, snapshot) => PlayerDanmakuOverlay(
          session: widget.session,
          settings: settings,
          phase: snapshot.phase,
          overlayBuilder: widget.danmakuOverlayBuilder,
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final scale = math
            .min(size.width / 640, size.height / 360)
            .clamp(.5, 1.0);
        // Lay out the full canvas in logical coordinates. Resizing then keeps
        // active comments and cached glyphs without changing the user's style.
        return FittedBox(
          child: SizedBox.fromSize(size: size / scale, child: overlay),
        );
      },
    );
  }

  Widget _controlsLayer(ValueListenable<PlaybackSnapshot> progress) {
    final controls = Stack(
      children: [
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black54, Colors.transparent, Colors.black54],
                  stops: [0, .45, 1],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 4,
          left: 4,
          right: 4,
          child: _controlRegion(_titleBar()),
        ),
        Positioned(
          left: 4,
          right: widget.window.hasMiniPlayerResizeHandle ? 28 : 4,
          bottom: 0,
          child: _controlRegion(_transportBar(progress)),
        ),
        if (widget.window.hasMiniPlayerResizeHandle)
          Positioned(
            right: 0,
            bottom: 0,
            child: _controlRegion(_resizeHandle()),
          ),
      ],
    );
    if (_desktop == null) {
      return IgnorePointer(
        ignoring: !_floatingVisible,
        child: AnimatedOpacity(
          opacity: _floatingVisible ? 1 : 0,
          duration: const Duration(milliseconds: 160),
          child: controls,
        ),
      );
    }
    return ValueListenableBuilder<bool>(
      valueListenable: widget.controlsVisible,
      builder: (context, visible, _) => FadingPlayerControls(
        visible: visible || widget.session.error != null,
        child: controls,
      ),
    );
  }

  Widget _titleBar() => Row(
    children: [
      if (widget.window.hasDesktopWindow)
        ValueListenableBuilder<bool>(
          valueListenable: widget.window.alwaysOnTop,
          builder: (context, pinned, _) => _button(
            pinned ? '取消置顶' : '置顶',
            pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
            () => unawaited(widget.window.setAlwaysOnTop(!pinned)),
            selected: pinned,
          ),
        ),
      Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: widget.onRestore,
          onPanStart: widget.window.hasDesktopWindow
              ? (_) => widget.window.startDraggingPlaybackWindow()
              : null,
          child: SizedBox(
            height: 40,
            child: Center(
              child: Text(
                widget.session.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ),
          ),
        ),
      ),
      _button('还原播放页', Icons.open_in_full_rounded, widget.onRestore),
      const SizedBox(width: 4),
      _button('关闭小窗', Icons.close_rounded, widget.onClose),
    ],
  );

  Widget _transportBar(
    ValueListenable<PlaybackSnapshot> progress,
  ) => PlaybackSnapshotBuilder(
    snapshots: progress,
    select: (s) =>
        (s.phase, s.desiredPlaying, s.position.inSeconds, s.duration.inSeconds),
    builder: (context, snapshot) => Row(
      children: [
        _button(
          snapshot.desiredPlaying ? '暂停' : '播放',
          snapshot.desiredPlaying
              ? Icons.pause_rounded
              : Icons.play_arrow_rounded,
          () => unawaited(
            snapshot.desiredPlaying
                ? widget.session.pause()
                : widget.session.play(),
          ),
        ),
        Expanded(
          child: widget.session.isLive
              ? const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    '直播中',
                    style: TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                )
              : SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 5,
                    ),
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 12,
                    ),
                  ),
                  child: Slider(
                    semanticFormatterCallback: (v) => '${(v / 1000).round()} 秒',
                    min: 0,
                    max: snapshot.duration.inMilliseconds.toDouble().clamp(
                      1,
                      double.infinity,
                    ),
                    value:
                        (_seekGeneration == widget.session.sourceGeneration
                                ? _seekPosition ??
                                      snapshot.position.inMilliseconds
                                          .toDouble()
                                : snapshot.position.inMilliseconds.toDouble())
                            .clamp(
                              0,
                              snapshot.duration.inMilliseconds.toDouble().clamp(
                                1,
                                double.infinity,
                              ),
                            ),
                    onChanged:
                        snapshot.duration > Duration.zero &&
                            identical(progress, widget.session.snapshots)
                        ? (v) {
                            if (_desktop == null) _showFloatingControls();
                            setState(() => _seekPosition = v);
                          }
                        : null,
                    onChangeStart: (_) =>
                        _seekGeneration = widget.session.sourceGeneration,
                    onChangeEnd: (value) {
                      final current =
                          _seekGeneration == widget.session.sourceGeneration;
                      setState(() {
                        _seekPosition = null;
                        _seekGeneration = null;
                      });
                      if (current) {
                        unawaited(
                          widget.session.seek(
                            Duration(milliseconds: value.round()),
                          ),
                        );
                      }
                    },
                  ),
                ),
        ),
        if (_desktop != null)
          ValueListenableBuilder<AppSettings>(
            valueListenable: widget.settings,
            builder: (context, settings, _) => _button(
              settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
              BiliIcons.danmaku,
              widget.onToggleComments,
              selected: settings.danmakuEnabled,
            ),
          ),
      ],
    ),
  );

  Widget _resizeHandle() => Semantics(
    label: '调整小窗大小',
    child: MouseRegion(
      cursor: SystemMouseCursors.resizeDownRight,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) => widget.window.startResizingMiniPlayer(),
        child: const SizedBox(
          width: 28,
          height: 28,
          child: Icon(
            Icons.south_east_rounded,
            size: 16,
            color: Colors.white70,
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final desktop = _desktop;
    final featured = FeaturedPictureScope.maybeOf(context);
    final progress = featured == null
        ? widget.session.snapshots
        : featuredDisplaySnapshots(widget.session);
    final content = Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: VideoSurface(
            key: featured?.surfaceKey(widget.session.engine),
            engine: widget.session.engine,
            enhancements: widget.session.videoEnhancements,
            autoSwitchSystemHdr: widget.session.autoSwitchSystemHdr(
              fullScreen: false,
            ),
            keepScreenOn: !widget.session.audioOnly,
          ),
        ),
        ?featured?.preview,
        if (desktop != null && featured?.preview == null) _danmakuLayer(),
        PlaybackSnapshotBuilder(
          snapshots: progress,
          select: (s) => (s.phase, s.isBuffering, s.isSeeking),
          builder: (context, snapshot) =>
              snapshot.isBuffering ||
                  snapshot.isSeeking ||
                  snapshot.phase == PlaybackPhase.buffering
              ? const Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white70,
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        // Keep gestures on the title, buttons and slider out of the video tap.
        if (desktop != null)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: desktop.onSurfaceTap,
            onPanStart: (_) => widget.window.startDraggingPlaybackWindow(),
          ),
        if (!widget.systemPip) Positioned.fill(child: _controlsLayer(progress)),
        Positioned(
          left: 4,
          right: 4,
          top: 4,
          child: Center(
            child: ListenableBuilder(
              listenable: widget.session,
              builder: (_, _) => PlaybackAudioNotice(
                session: widget.session,
                compact: true,
                interactive: !widget.systemPip,
              ),
            ),
          ),
        ),
      ],
    );
    return Material(
      key: const ValueKey('mini-player'),
      color: Colors.black,
      child: desktop != null
          ? MouseRegion(
              onEnter: desktop.onMouseEnter,
              onHover: (_) => desktop.onMouseActivity(),
              onExit: desktop.onMouseExit,
              child: Listener(
                onPointerDown: desktop.onPointerDown,
                onPointerMove: desktop.onPointerMove,
                onPointerUp: desktop.onPointerEnd,
                onPointerCancel: desktop.onPointerEnd,
                child: content,
              ),
            )
          : MouseRegion(
              onEnter: (_) => _showFloatingControls(),
              onHover: (_) => _showFloatingControls(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _showFloatingControls,
                child: content,
              ),
            ),
    );
  }
}

/// Store the anchor relative to the available area. Temporary keyboard, inset
/// and rotation changes must not overwrite the user's preferred position.
class FloatingMiniPlayer extends StatefulWidget {
  const FloatingMiniPlayer({
    super.key,
    required this.child,
    required this.aspectRatio,
  });
  final Widget child;
  final double aspectRatio;
  @override
  State<FloatingMiniPlayer> createState() => _FloatingMiniPlayerState();
}

class _FloatingMiniPlayerState extends State<FloatingMiniPlayer> {
  double _x = 1, _y = 1, _scale = 1, _startScale = 1;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final p = media.viewPadding;
    final inset = media.viewInsets;
    final edge = defaultTargetPlatform == TargetPlatform.iOS ? 22.0 : 12.0;
    final short = math.min(
      media.size.width - p.horizontal,
      media.size.height - p.vertical,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        math.max(p.left, inset.left) + edge,
        math.max(p.top, inset.top) + 12,
        math.max(p.right, inset.right) + edge,
        math.max(p.bottom, inset.bottom) + 12,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final area = constraints.biggest;
          if (area.isEmpty || short <= 0) return const SizedBox.shrink();
          final ratio = widget.aspectRatio.isFinite && widget.aspectRatio > 0
              ? widget.aspectRatio.clamp(0.48, 2.39)
              : 16 / 9;
          final portrait = ratio < 1;
          final base = portrait
              ? (.68 * short).clamp(240.0, 384.0)
              : (.56 * short).clamp(200.0, 320.0);
          final limit = math.min(440.0, .82 * short);
          final maxWidth = math.min(
            math.min(area.width, area.height * ratio),
            portrait ? limit * ratio : limit,
          );
          final minWidth = math.min(maxWidth, portrait ? 126.0 : 176.0);
          final natural = portrait ? base * ratio : base;
          final width = (natural * _scale).clamp(minWidth, maxWidth);
          final height = width / ratio;
          final dx = area.width - width;
          final dy = area.height - height;
          void resize(double value) {
            setState(() => _scale = value.clamp(minWidth, maxWidth) / natural);
          }

          return AnimatedAlign(
            duration: _dragging || media.disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment(_x * 2 - 1, _y * 2 - 1),
            child: SizedBox(
              width: width,
              height: height,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (_) => setState(() {
                  _startScale = width;
                  _dragging = true;
                }),
                onScaleUpdate: (details) {
                  if (details.pointerCount > 1) {
                    resize(_startScale * details.scale);
                  } else {
                    setState(() {
                      if (dx > 0) {
                        _x = (_x + details.focalPointDelta.dx / dx).clamp(0, 1);
                      }
                      if (dy > 0) {
                        _y = (_y + details.focalPointDelta.dy / dy).clamp(0, 1);
                      }
                    });
                  }
                },
                onScaleEnd: (_) => setState(() {
                  _x = _x < .5 ? 0 : 1;
                  _dragging = false;
                }),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black38,
                        blurRadius: 16,
                        offset: Offset(0, 4),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        widget.child,
                        Positioned(
                          right: 0,
                          bottom: 0,
                          child: Semantics(
                            label: '调整小窗大小',
                            onIncrease: () => resize(width + 24),
                            onDecrease: () => resize(width - 24),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onPanUpdate: (event) => resize(
                                width + (_x == 1 ? -1 : 1) * event.delta.dx,
                              ),
                              child: const SizedBox(width: 22, height: 22),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class MobileMiniPlayer extends StatefulWidget {
  const MobileMiniPlayer({
    super.key,
    required this.session,
    required this.onRestore,
    required this.onClose,
  });
  final PlaybackSession session;
  final VoidCallback onRestore, onClose;

  @override
  State<MobileMiniPlayer> createState() => _MobileMiniPlayerState();
}

class _MobileMiniPlayerState extends State<MobileMiniPlayer> {
  Timer? _timer;
  bool _visible = true;
  double? _seek;
  int? _generation;

  @override
  void initState() {
    super.initState();
    _scheduleHide();
  }

  void _scheduleHide() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted && _seek == null) setState(() => _visible = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _button(String label, IconData icon, VoidCallback action) =>
      IconButton(
        tooltip: label,
        color: Colors.white,
        iconSize: 23,
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        onPressed: action,
        icon: Icon(icon, shadows: const [Shadow(blurRadius: 5)]),
      );

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => PlaybackSnapshotBuilder(
        snapshots: session.snapshots,
        select: (s) => (s.videoDimensions, s.generation),
        builder: (context, snapshot) {
          final size = snapshot.videoDimensions;
          return FloatingMiniPlayer(
            aspectRatio: size == null ? 16 / 9 : size.width / size.height,
            child: Material(
              key: const ValueKey('mobile-mini-player'),
              color: Colors.black,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  setState(() => _visible = !_visible);
                  _scheduleHide();
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    VideoSurface(engine: session.engine, keepScreenOn: true),
                    ValueListenableBuilder<PlaybackSnapshot>(
                      valueListenable: session.snapshots,
                      builder: (context, state, _) => _controls(context, state),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _controls(BuildContext context, PlaybackSnapshot s) {
    final session = widget.session;
    final failed = s.phase == PlaybackPhase.failed || session.error != null;
    final ended = s.phase == PlaybackPhase.ended;
    final visible =
        _visible ||
        !s.desiredPlaying ||
        failed ||
        ended ||
        MediaQuery.accessibleNavigationOf(context);
    final current = session.sourceGeneration;
    final max = math.max(1.0, s.duration.inMilliseconds.toDouble());
    final value =
        (_generation == current ? _seek : null) ??
        s.position.inMilliseconds.toDouble();
    final restore = _button(
      '还原播放页',
      Icons.open_in_full_rounded,
      widget.onRestore,
    );
    final close = _button('关闭小窗', Icons.close_rounded, widget.onClose);
    final toggle = failed
        ? _button('返回查看', Icons.error_outline, widget.onRestore)
        : _button(
            ended
                ? '重播'
                : s.desiredPlaying
                ? '暂停'
                : '播放',
            ended
                ? Icons.replay
                : s.desiredPlaying
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded,
            () {
              _scheduleHide();
              unawaited(
                s.desiredPlaying && !ended ? session.pause() : session.play(),
              );
            },
          );
    return LayoutBuilder(
      builder: (context, bounds) {
        final strip = bounds.maxHeight < 100 || bounds.maxWidth < 120;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (s.isBuffering || s.isSeeking)
              const Center(
                child: SizedBox.square(
                  dimension: 27,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white70,
                  ),
                ),
              ),
            if (visible) ...[
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black54,
                      Colors.transparent,
                      Colors.black54,
                    ],
                  ),
                ),
              ),
              if (strip)
                Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [restore, toggle, close],
                    ),
                  ),
                )
              else ...[
                Align(alignment: Alignment.topLeft, child: restore),
                Align(alignment: Alignment.topRight, child: close),
                Center(
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      color: Colors.black38,
                      shape: BoxShape.circle,
                    ),
                    child: toggle,
                  ),
                ),
                if (session.isLive)
                  const Positioned(
                    left: 12,
                    bottom: 8,
                    child: Text(
                      '● 直播中',
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  )
                else if (s.duration > Duration.zero)
                  Positioned(
                    left: 0,
                    right: 8,
                    bottom: 0,
                    height: 28,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 5,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 12,
                        ),
                      ),
                      child: Slider(
                        max: max,
                        value: value.clamp(0, max),
                        semanticFormatterCallback: (v) =>
                            '${(v / 1000).round()} 秒',
                        onChangeStart: (_) => _generation = current,
                        onChanged: (v) => setState(() => _seek = v),
                        onChangeEnd: (v) {
                          if (_generation == session.sourceGeneration) {
                            unawaited(
                              session.seek(Duration(milliseconds: v.round())),
                            );
                          }
                          setState(() => _seek = null);
                          _scheduleHide();
                        },
                      ),
                    ),
                  ),
              ],
            ],
          ],
        );
      },
    );
  }
}
