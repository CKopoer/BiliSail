part of 'playback_panel.dart';

/// An alternate control surface on the existing playback owner. Never create
/// another media session or derive the playback clock from a seek preview.
class _TelevisionPlayer extends StatefulWidget {
  const _TelevisionPlayer({required this.owner});
  final _PlayerViewState owner;
  @override
  State<_TelevisionPlayer> createState() => _TelevisionPlayerState();
}

class _TelevisionPlayerState extends State<_TelevisionPlayer>
    with WidgetsBindingObserver {
  final _screen = FocusNode(debugLabel: 'TV picture');
  final _timeline = FocusNode(debugLabel: 'TV timeline');
  final _play = FocusNode(debugLabel: 'TV playback');
  final _back = FocusNode(debugLabel: 'TV title');
  final _brightness = WindowBrightnessService();
  final _brightnessPump = MediaCommandPump();
  double? _brightnessValue;
  int _brightnessRevision = 0;
  int? _temporaryRate;
  int? _offeredControls;
  Timer? _hide, _release;
  LogicalKeyboardKey? _held;
  Duration? _preview;
  bool _visible = false, _editing = false, _blocked = false;
  int _step = 0, _repeats = 0;
  late int _source, _epoch;
  TelevisionPlaybackActions? _actions;
  TelevisionPlaybackScope? _scope;

  _PlayerViewState get owner => widget.owner;
  _PlayerView get view => owner.widget;
  PlaybackSession get session => view.session;
  PlaybackSnapshot get snapshot => session.snapshots.value;
  AppSettings get settings => view.settings.value;
  bool get _featured =>
      _actions?.previousFeatured != null || _actions?.nextFeatured != null;
  bool get _current =>
      mounted &&
      !_blocked &&
      view.active &&
      session.sourceMatchesAccount &&
      session.sourceGeneration == _source &&
      session.sessionEpoch() == _epoch;
  bool get _seekable =>
      !session.isLive &&
      session.media != null &&
      session.error == null &&
      !session.isResolving &&
      snapshot.duration > Duration.zero;
  bool get _branch =>
      snapshot.phase == PlaybackPhase.ended &&
      !session.isResolving &&
      session.media != null &&
      session.error == null &&
      view.pageCommands.value?.completedOverlay != null;

  void _update(VoidCallback update) => setState(update);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _source = session.sourceGeneration;
    _epoch = session.sessionEpoch();
    session.addListener(_sync);
    session.snapshots.addListener(_sync);
    view.pageCommands.addListener(_sync);
    _screen.addListener(_screenChanged);
    _timeline.addListener(_timelineChanged);
    _focusAfterFrame(_screen);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = TelevisionPlaybackScope.maybeOf(context);
    _actions = TelevisionPlaybackActions.maybeOf(context);
    _sync();
  }

  void _sync() {
    final blocked =
        _actions?.blocked == true || _scope?.showingDetails == true || _branch;
    if (!blocked &&
        _featured &&
        !settings.featuredAutoPlay &&
        _offeredControls != session.sourceGeneration &&
        !snapshot.desiredPlaying &&
        (snapshot.phase == PlaybackPhase.ready ||
            snapshot.phase == PlaybackPhase.paused)) {
      final generation = session.sourceGeneration;
      _offeredControls = generation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _current &&
            _source == generation &&
            !snapshot.desiredPlaying &&
            ModalRoute.isCurrentOf(context) != false) {
          _show(_play);
        }
      });
    }
    if (_source == session.sourceGeneration &&
        _epoch == session.sessionEpoch() &&
        blocked == _blocked) {
      return;
    }
    _blocked = blocked;
    _source = session.sourceGeneration;
    _epoch = session.sessionEpoch();
    _cancel();
    if (!_blocked) _focusAfterFrame(_screen);
    // A page can change while the parent is rebuilding its interaction layer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  void _focusAfterFrame(FocusNode target) {
    final source = _source;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _blocked ||
          source != _source ||
          ModalRoute.isCurrentOf(context) == false ||
          target.context == null ||
          !target.canRequestFocus) {
        return;
      }
      target.requestFocus();
      unawaited(Scrollable.ensureVisible(target.context!, alignment: .5));
    });
  }

  void _cancelPreview() {
    _release?.cancel();
    _preview = null;
    _held = null;
    _editing = false;
    _repeats = 0;
  }

  void _cancel() {
    _hide?.cancel();
    _cancelPreview();
    _visible = false;
    _stopTemporary();
    _resetBrightness();
    session.setHighEnergySurfaceVisible(this, false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    _cancel();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    session.removeListener(_sync);
    session.snapshots.removeListener(_sync);
    view.pageCommands.removeListener(_sync);
    _screen.removeListener(_screenChanged);
    _timeline.removeListener(_timelineChanged);
    _cancel();
    for (final node in [_screen, _timeline, _play, _back]) {
      node.dispose();
    }
    super.dispose();
  }

  void _screenChanged() {
    if (_screen.hasPrimaryFocus || _held == null) return;
    setState(_cancelPreview);
  }

  void _timelineChanged() {
    if (!_timeline.hasPrimaryFocus && _editing) setState(_cancelPreview);
  }

  void _closeControls() {
    _hide?.cancel();
    _cancelPreview();
    session.setHighEnergySurfaceVisible(this, false);
    setState(() => _visible = false);
    _screen.requestFocus();
  }

  bool _onBack() {
    if (_editing) {
      setState(_cancelPreview);
    } else if (_visible) {
      _closeControls();
    } else {
      return false;
    }
    return true;
  }

  void _show([FocusNode? target]) {
    _hide?.cancel();
    if (!_visible) {
      setState(() => _visible = true);
      session.setHighEnergySurfaceVisible(this, true);
    }
    if (target != null) {
      _focusAfterFrame(target);
    } else {
      _hide = Timer(const Duration(seconds: 3), () {
        if (mounted &&
            _screen.hasPrimaryFocus &&
            _held == null &&
            ModalRoute.isCurrentOf(context) != false) {
          _closeControls();
        }
      });
    }
  }

  static bool _confirm(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;

  void _toggle() {
    if (!_current) return;
    unawaited(
      session.error != null ? session.retry() : session.togglePlaying(),
    );
  }

  void _advance(int direction, {required bool repeat}) {
    if (!repeat) _repeats = 0;
    if (repeat) _repeats++;
    final seconds = _editing
        ? [1, settings.shortcuts.seekSeconds, 60][_step]
        : settings.shortcuts.seekSeconds;
    final factor = _repeats >= 20
        ? 5
        : _repeats >= 8
        ? 2
        : 1;
    final target =
        (_preview ?? session.commandPosition) +
        Duration(seconds: direction * seconds * factor);
    if (_preview == null) unawaited(session.ensureStoryboard());
    setState(
      () => _preview = target < Duration.zero
          ? Duration.zero
          : target > snapshot.duration
          ? snapshot.duration
          : target,
    );
  }

  void _commit() {
    final target = _preview;
    setState(_cancelPreview);
    if (_current &&
        _seekable &&
        target != null &&
        target != session.commandPosition) {
      unawaited(session.seek(target));
    }
  }

  KeyEventResult _pictureKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus || _blocked) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final horizontal =
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final vertical =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    if (!_confirm(key) && !horizontal && !vertical) {
      return KeyEventResult.ignored;
    }
    if (event.synthesized || !_current) {
      if (_held != null) setState(_cancelPreview);
      return KeyEventResult.handled;
    }
    if (horizontal && !session.isLive) {
      if (_seekable) {
        if (event is KeyUpEvent) {
          if (_held == key) {
            _commit();
            _show();
          }
        } else if (event is KeyDownEvent || key == _held) {
          // A direction reversal keeps the uncommitted target. Never let the
          // old direction's release submit the new direction's preview.
          if (event is KeyDownEvent && key == _held) _cancelPreview();
          _held = key;
          _show();
          _advance(
            key == LogicalKeyboardKey.arrowLeft ? -1 : 1,
            repeat: event is KeyRepeatEvent,
          );
          _release?.cancel();
          _release = Timer(const Duration(seconds: 2), () {
            if (mounted && _held == key) setState(_cancelPreview);
          });
        }
      }
    } else if (event is KeyDownEvent) {
      if (_held != null) setState(_cancelPreview);
      if (_confirm(key)) {
        final pausing = snapshot.desiredPlaying;
        _toggle();
        _show(_featured && pausing ? _play : null);
      } else if (horizontal) {
        if (key == LogicalKeyboardKey.arrowRight &&
            _actions?.openChat != null) {
          _actions?.openChat?.call();
        } else {
          _openLines();
        }
      } else if (_featured) {
        (key == LogicalKeyboardKey.arrowUp
                ? _actions?.previousFeatured
                : _actions?.nextFeatured)
            ?.call();
      } else {
        _show(key == LogicalKeyboardKey.arrowUp ? _back : _play);
      }
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _timelineKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final horizontal =
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    final vertical =
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown;
    if (!_confirm(key) && !horizontal && !vertical) {
      return KeyEventResult.ignored;
    }
    if (!_current || !_seekable || event.synthesized || event is KeyUpEvent) {
      return KeyEventResult.handled;
    }
    if (vertical) {
      if (_editing) {
        setState(
          () => _step = (_step + (key == LogicalKeyboardKey.arrowUp ? 1 : -1))
              .clamp(0, 2),
        );
      } else {
        (key == LogicalKeyboardKey.arrowUp ? _back : _play).requestFocus();
      }
    } else if (_confirm(key)) {
      if (event is KeyDownEvent) {
        if (_editing) {
          _commit();
        } else {
          setState(() {
            _editing = true;
            _step = 0;
            _preview = session.commandPosition;
          });
          unawaited(session.ensureStoryboard());
        }
      }
    } else if (_editing) {
      _advance(
        key == LogicalKeyboardKey.arrowLeft ? -1 : 1,
        repeat: event is KeyRepeatEvent,
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      session,
      view.settings,
      view.navigation,
      view.pageCommands,
    ]),
    builder: (context, _) => PlaybackSnapshotBuilder(
      snapshots: session.snapshots,
      select: (s) =>
          (s.phase, s.duration, s.desiredPlaying, s.isBuffering, s.rate),
      builder: _buildView,
    ),
  );

  Widget _buildView(BuildContext context, PlaybackSnapshot state) {
    final inline =
        !view.fullScreen &&
        FeaturedPagingScope.maybeOf(context)?.inlinePicture != null;
    final visible = !_blocked && (_visible || session.error != null);
    final inset = TelevisionScope.safeInsets(context);
    final audio = session.audioOnly;
    final actions = view.pageCommands.value;
    final source = session.sourceGeneration;
    final bottom = visible
        ? (session.isLive ? 72.0 : 140.0) + inset.bottom
        : 0.0;
    final status = session.error;
    return PageBackHandler(
      enabled: !_blocked && _visible,
      onBack: _onBack,
      child: ColoredBox(
        key: owner._playerBoundsKey,
        color: inline && !audio ? Colors.transparent : Colors.black,
        child: VideoCompositionScope.of(context).compose(
          context,
          layers: [
            if (!audio && !inline)
              PlayerPicture(
                controller: view.picture,
                child: VideoSurface(engine: session.engine, keepScreenOn: true),
              ),
            if (audio)
              Positioned.fill(
                child: ExcludeFocus(
                  child: session.subtitleCues.isEmpty
                      ? Center(
                          child: Text(
                            '听视频 · ${session.title}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                            ),
                          ),
                        )
                      : AudioSubtitleLyrics(
                          key: ObjectKey(session.subtitleCues),
                          session: session,
                        ),
                ),
              ),
            if (!audio &&
                settings.danmakuEnabled &&
                !session.isResolving &&
                session.media != null &&
                status == null &&
                state.phase != PlaybackPhase.idle &&
                state.phase != PlaybackPhase.opening &&
                state.phase != PlaybackPhase.failed &&
                state.phase != PlaybackPhase.disposed)
              Padding(
                padding: EdgeInsets.only(bottom: bottom),
                child: owner._buildDanmakuOverlay(settings),
              ),
            if (status == null)
              PlayerLoadingIndicator(
                key: ValueKey((source, state.generation)),
                preparing:
                    session.isResolving || state.phase == PlaybackPhase.opening,
                recovering: session.isRecovering,
                buffering:
                    state.desiredPlaying &&
                    state.phase != PlaybackPhase.ended &&
                    state.isBuffering,
              ),
            if (!audio && session.selectedSubtitle >= 0)
              Positioned(
                left: 20,
                right: 20,
                bottom: math.max(settings.subtitleBottomPadding, bottom),
                child: _subtitle(),
              ),
            if (!_blocked)
              Positioned.fill(
                child: InputProtection(
                  playerSurface: true,
                  activationFocus: _screen,
                  child: Focus(
                    focusNode: _screen,
                    autofocus: true,
                    onKeyEvent: _pictureKey,
                    onFocusChange: (focus) {
                      if (!focus) {
                        _stopTemporary();
                        if (_held != null || _editing) setState(_cancelPreview);
                      }
                    },
                    child: Theme(
                      data: _playerControlsTheme(context),
                      child: Material(
                        type: MaterialType.transparency,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  _visible ? _closeControls() : _show(_play),
                              child: Semantics(label: '播放画面'),
                            ),
                            if (visible) ...[
                              Align(
                                alignment: Alignment.topCenter,
                                child: _top(inset),
                              ),
                              Align(
                                alignment: Alignment.bottomCenter,
                                child: _bottom(inset, actions),
                              ),
                            ],
                            if (status != null)
                              Center(
                                child: ColoredBox(
                                  color: Colors.black87,
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Text(
                                      status,
                                      textAlign: TextAlign.center,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ),
                            _skipButton(bottom),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_branch) ?actions?.completedOverlay,
          ],
        ),
      ),
    );
  }

  Widget _subtitle() => IgnorePointer(
    child: PlaybackSnapshotBuilder(
      snapshots: session.snapshots,
      select: (s) => session.subtitleAt(s.position),
      builder: (context, s) {
        final text =
            session.subtitleAt(s.position)?.text ?? session.subtitleMessage;
        if (text == null) return const SizedBox.shrink();
        return Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            color: Colors.black.withValues(
              alpha: settings.subtitleBackgroundOpacity,
            ),
            child: Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                inherit:
                    settings.subtitleFont == SubtitleFontPreference.interface,
                fontFamily: settings.subtitleFontFamily,
                fontSize: 22 * settings.subtitleFontScale,
                color: Colors.white,
                shadows: const [Shadow(color: Colors.black, blurRadius: 4)],
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _skipButton(double bottom) => PlaybackSnapshotBuilder(
    snapshots: session.snapshots,
    select: (_) => session.currentSponsor,
    builder: (context, _) {
      final segment = session.currentSponsor;
      if (segment == null) return const SizedBox.shrink();
      return Positioned(
        right: 24,
        bottom: bottom + 12,
        child: FilledButton.icon(
          onPressed: () {
            if (_current && session.currentSponsor == segment) {
              unawaited(session.skipSponsor(segment));
            }
          },
          icon: const Icon(Icons.fast_forward),
          label: Text('跳过${sponsorCategoryLabel(segment.category)}'),
        ),
      );
    },
  );
}
