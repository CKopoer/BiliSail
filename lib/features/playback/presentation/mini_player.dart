import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/platform/window_service.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';
import 'player_controls_interaction.dart';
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
    required this.window,
    required super.child,
  });
  final VoidCallback onEnter;
  final WindowService window;
  static MiniPlayerActions? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MiniPlayerActions>();
  @override
  bool updateShouldNotify(MiniPlayerActions oldWidget) =>
      onEnter != oldWidget.onEnter || window != oldWidget.window;
}

/// Compact controls deliberately omit comments, menus and content navigation.
/// The page retains the session; only its video surface changes presentation.
class MiniPlayer extends StatefulWidget {
  const MiniPlayer({
    super.key,
    required this.session,
    required this.window,
    required this.settings,
    required this.controlsVisible,
    required this.onRestore,
    required this.onClose,
    this.systemPip = false,
  });
  final PlaybackSession session;
  final WindowService window;
  final ValueListenable<AppSettings> settings;
  final ValueNotifier<bool> controlsVisible;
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

  Widget _controlsLayer() {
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
          child: _controlRegion(_transportBar()),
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

  Widget _transportBar() => PlaybackSnapshotBuilder(
    snapshots: widget.session.snapshots,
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
                    onChanged: snapshot.duration > Duration.zero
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
    final content = Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: VideoSurface(
            engine: widget.session.engine,
            autoSwitchSystemHdr: widget.session.autoSwitchSystemHdr(
              fullScreen: false,
            ),
            keepScreenOn: !widget.session.audioOnly,
          ),
        ),
        PlaybackSnapshotBuilder(
          snapshots: widget.session.snapshots,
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
        if (!widget.systemPip) Positioned.fill(child: _controlsLayer()),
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

/// Safe-area bounded mobile fallback. Pointer events outside the card continue
/// to the playback page, so details and comments remain usable.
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
  Offset? _offset;
  double _width = 280;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
            return const SizedBox.shrink();
          }
          final ratio = widget.aspectRatio.isFinite && widget.aspectRatio > 0
              ? widget.aspectRatio.clamp(.6, 2.39)
              : 16 / 9;
          final maxWidth = constraints.maxWidth
              .clamp(0.0, constraints.maxHeight * ratio)
              .clamp(0.0, double.infinity);
          final width = _width
              .clamp(maxWidth.clamp(1.0, 200.0), maxWidth)
              .toDouble();
          final height = width / ratio;
          final offset =
              _offset ?? Offset(constraints.maxWidth - width - 12, 12);
          final position = Offset(
            offset.dx.clamp(
              0,
              (constraints.maxWidth - width).clamp(0, double.infinity),
            ),
            offset.dy.clamp(
              0,
              (constraints.maxHeight - height).clamp(0, double.infinity),
            ),
          );
          return Stack(
            children: [
              Positioned(
                left: position.dx,
                top: position.dy,
                width: width,
                height: height,
                child: GestureDetector(
                  onPanUpdate: (event) =>
                      setState(() => _offset = position + event.delta),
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
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onPanUpdate: (event) => setState(
                                  () => _width = (width + event.delta.dx).clamp(
                                    200,
                                    maxWidth.clamp(200, double.infinity),
                                  ),
                                ),
                                child: const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: Align(
                                    alignment: Alignment.bottomRight,
                                    child: Icon(
                                      Icons.south_east_rounded,
                                      size: 16,
                                      color: Colors.white70,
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
            ],
          );
        },
      ),
    ),
  );
}
