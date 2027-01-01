import 'dart:async';
import 'dart:math' as math;

import '../../../shared/ui/recommendation_playback_scope.dart';
import '../../../domain/recommendation_playback_context.dart';
import '../../../domain/playback_network.dart';

import 'package:bili_player/bili_player.dart';
import 'package:bili_danmaku/bili_danmaku.dart' show DanmakuHit;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/window_service.dart';
import '../../../core/platform/window_brightness_service.dart';
import '../../../core/presentation/page_back_scope.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/television_playback_scope.dart';
import '../../../core/platform/picture_in_picture_service.dart';
import '../../../core/platform/window_size_policy.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../core/presentation/history_back_region.dart';
import '../../../core/presentation/android_system_ui.dart';
import '../../../core/presentation/mobile_playback_status_bar.dart';
import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/featured_paging_scope.dart';
import '../../../shared/ui/playback_sidebar_toggle.dart';
import '../../../shared/ui/featured_navigation_scope.dart';
import '../../../shared/ui/playback_navigation.dart';
import '../../../shared/ui/mobile_mini_player_settings.dart';
import '../../../shared/ui/collapsed_playback_header.dart';
import '../../../shared/ui/content_link_scope.dart';
import '../../../domain/content_link.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/shortcut_command.dart' show FeaturedPagingShortcut;
import '../../../shared/ui/width_layout_builder.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/danmaku_composer_draft.dart';
import '../../../shared/ui/player_controls_menu_scope.dart';
import '../../../shared/ui/smooth_scroll_behavior.dart';
import '../../../shared/ui/text_field_scroll_boundary.dart';
import '../../../domain/video.dart';
import '../../settings/application/settings_controller.dart';
import '../../settings/domain/app_settings.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/input/input_stroke.dart';
import '../../../core/presentation/input_scope.dart';
import '../application/playback_shortcut_controller.dart';
import '../application/media_command_pump.dart';
import '../application/playback_session.dart';
import '../application/danmaku_interaction_controller.dart';
import '../application/playback_viewers_controller.dart';
import '../domain/playback_repository.dart';
import '../domain/content_playback.dart';
import 'player_settings_dialog.dart';
import 'player_danmaku_dialog.dart';
import 'player_danmaku_overlay.dart';
import 'player_more_dialog.dart';
import 'mobile_player_controls.dart';
import '../application/player_screenshot.dart';
import 'player_bounds_builder.dart';
import 'player_control_labels.dart';
import 'player_controls_interaction.dart';
import 'player_loading_indicator.dart';
import 'casting_dialog.dart';
import 'casting_player_view.dart';
import 'featured_player_viewport.dart';
import '../domain/casting.dart';
import '../application/casting_controller.dart';
import 'player_swipe_controls.dart';
import 'player_seek_controls.dart';
import 'player_picture_controls.dart';
import 'audio_playback_view.dart';
import 'audio_subtitle_lyrics.dart';
import 'listening_sleep_timer_button.dart';
import 'playback_timeline_bar.dart';
import 'playback_snapshot_builder.dart';
import 'live_stream_menu.dart';
import 'live_stream_picker.dart';
import 'mini_player.dart';
import 'playback_audio_notice.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/bili_icons.dart';
import '../../../shared/ui/shortcut_hint.dart';
import '../../settings/domain/shortcut_settings.dart';

part 'television_player.dart';
part 'television_player_menu.dart';
part 'player_danmaku_interaction.dart';

class PlaybackPanel extends ConsumerStatefulWidget {
  const PlaybackPanel({
    super.key,
    this.detail,
    this.part,
    this.target,
    this.title,
    required this.settings,
    required this.onToggleComments,
    required this.window,
    this.danmakuComposerBuilder,
    this.danmakuOverlayBuilder,
  });
  final VideoDetail? detail;
  final VideoPart? part;
  final ContentPlaybackTarget? target;
  final String? title;
  final AppSettings settings;
  final VoidCallback onToggleComments;
  final WindowService window;
  final WidgetBuilder? danmakuComposerBuilder;
  final WidgetBuilder? danmakuOverlayBuilder;

  @override
  ConsumerState<PlaybackPanel> createState() => _PlaybackPanelState();
}

class _PlaybackPanelState extends ConsumerState<PlaybackPanel>
    with WidgetsBindingObserver {
  late final PlaybackSession _session;
  RecommendationPlaybackContext? _recommendation;
  late FlutterView _view;
  late final PlaybackShortcutController _shortcuts;
  late final ValueNotifier<AppSettings> _settings;
  CastingController? _casting;
  bool _devicePickerOpen = false;
  final _remote = ValueNotifier<CastingController?>(null);
  final _pageCommands = ValueNotifier<PlaybackPageCommands?>(null);
  final _featured = ValueNotifier<FeaturedPagingScope?>(null);
  final _navigation = ValueNotifier<PlaybackNavigation?>(null);
  final _danmakuDraft = TextEditingController();
  int? _handledCompletionGeneration;
  final _locked = ValueNotifier(false);
  // Inline, fullscreen and desktop mini views share the page's visibility intent.
  late final _controlsVisible = ValueNotifier(
    widget.settings.playerControlsMode != PlayerControlsMode.click,
  );
  bool _isFeatured = false;
  bool _television = false;
  bool _televisionDisplay = false;
  bool _economy = false;
  final _fullScreenExitCover = ValueNotifier(false);
  final _panelPicture = PlayerPictureController();
  FeaturedPaging? _paging;
  PlayerPictureController? _featuredInline;
  PlayerPictureController get _picture =>
      _fullScreen ? _panelPicture : _featuredInline ?? _panelPicture;
  late int _pictureGeneration;
  bool _fullScreen = false;
  bool _miniPlayer = false;
  MobilePlaybackLocation? _mobileLocation;
  bool _miniAfterFullScreen = false;
  bool get _workspaceMini {
    final request = _miniRequest;
    return request != null &&
        _mobileLocation?.coordinator.owns(request) == true;
  }

  MobileMiniPlayerMode get _miniMode =>
      PictureInPictureService.instance.supported == false
      ? MobileMiniPlayerMode.inApp
      : widget.settings.mobileMiniPlayerMode;

  String get _miniLabel =>
      _mobileLocation == null ? '迷你小窗' : '打开${_miniMode.label}';

  bool _systemPip = false;
  OverlayEntry? _miniOverlay;
  Object? _miniRequest;
  WindowService? _miniWindow;
  bool _fullScreenPresented = false;
  bool _active = false;
  bool _wasOnWifi = false;
  ContentLink? _contentLink;
  Duration? _linkPosition;
  Duration? _takeLinkPosition() {
    final position = _linkPosition;
    _linkPosition = null;
    return position;
  }

  bool _surfaceReady = false;
  Object? _activityRequest;
  _PlayerFullScreenRoute<void>? _fullScreenRoute;
  NavigatorState? _fullScreenNavigator;
  Object? _fullScreenRequest;
  Completer<void>? _browseLayoutReady;
  FullScreenOrientation? _fullScreenOrientation;
  ValueNotifier<FullScreenDirection>? _directionOverride;
  StreamSubscription<FullScreenOrientation?>? _deviceOrientationSubscription;
  bool? _viewLandscape;
  bool _landscapeRotationPending = false;
  bool _rotationCallbackPending = false;
  bool _physicalLandscapeSeen = false;
  Object? _portraitExitRequest;
  Object? _deviceOrientationOwner;
  FullScreenOrientation? _deviceOrientation;
  bool? _rotationEnabled;
  bool _deviceOrientationBaselinePending = false;
  bool _deviceRotationBlocked = false;
  bool _metricsBaselinePending = false;
  static final _windowStates = Expando<_WindowFullScreenState>();
  _WindowFullScreenState get _windowState =>
      _windowStates[widget.window] ??= _WindowFullScreenState();

  @override
  void initState() {
    super.initState();
    _settings = ValueNotifier(widget.settings);
    _session = ref.read(playbackSessionProvider)..attach(this);
    _pictureGeneration = _session.sourceGeneration;
    _session.addListener(_syncPicture);
    _networkChanged();
    _session.playbackNetwork?.addListener(_networkChanged);
    _session.snapshots.addListener(_updateFullScreenOrientation);
    widget.window.multiWindowMode.addListener(_rotationPolicyChanged);
    _session.snapshots.addListener(_onPlaybackCompleted);
    _shortcuts = PlaybackShortcutController(
      session: _session,
      settings: () => widget.settings.shortcuts,
      active: () => mounted && _active && _remote.value == null,
      fullscreen: () => _fullScreen || _miniPlayer,
      toggleFullscreen: () {
        if (_miniPlayer) {
          unawaited(_exitMiniPlayer());
        } else if (_fullScreen) {
          unawaited(_exitFullScreen());
        } else {
          unawaited(_enterFullScreen());
        }
      },
      toggleDanmaku: () => widget.onToggleComments(),
      volumeFeedback: (volume) {
        if (mounted && _active) showAppNotice(context, '音量 ${volume.round()}%');
      },
    );
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final previousEconomy = _economy;
    final scope = TelevisionScope.maybeOf(context);
    _television = scope?.enabled == true;
    final televisionDisplay = _television || scope?.televisionDisplay == true;
    if (televisionDisplay != _televisionDisplay) {
      _televisionDisplay = televisionDisplay;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rotationPolicyChanged();
      });
    }
    _economy = _television && scope?.economy == true;
    final featured = FeaturedPagingScope.maybeOf(context);
    final isFeatured = featured != null;
    final featuredChanged = isFeatured != _isFeatured;
    _isFeatured = isFeatured;
    final previousPaging = _paging;
    _paging = featured?.paging;
    _featuredInline = featured?.inlinePicture;
    if (previousPaging != _paging) {
      _releaseFeaturedSurface(previousPaging);
      _syncFeaturedSurface();
    }
    final recommendation = RecommendationPlaybackScope.of(context);
    final recommendationChanged = recommendation != _recommendation;
    _recommendation = recommendation;
    _view = View.of(context);
    _viewLandscape ??= _isViewLandscape;
    _rotationEnabled ??= _allowsRotationActions;
    final commands = PlaybackPageCommands.maybeOf(context);
    final navigation = PlaybackNavigation.maybeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _pageCommands.value = commands;
        _featured.value = featured;
        _navigation.value = navigation;
      }
    });
    final active = WorkspaceActivity.isActive(context);
    final previous = _mobileLocation?.coordinator;
    if (previous?.onBack == _autoMiniPlayer) previous?.onBack = null;
    final location = _isFeatured ? null : navigation?.mobile;
    if (location != _mobileLocation && _miniRequest != null) {
      // Release through the original workspace even if the UI mode changes.
      _dismissMiniPlayer();
    }
    _mobileLocation = location;
    if (active && _mobileLocation != null) {
      _mobileLocation!.coordinator.onBack = _autoMiniPlayer;
      if (widget.settings.mobileMiniPlayerMode == MobileMiniPlayerMode.system &&
          PictureInPictureService.instance.supported == null) {
        unawaited(PictureInPictureService.instance.isSupported());
      }
    }
    final link = ContentLinkScope.of(context);
    final linkChanged = link != _contentLink;
    if (linkChanged) {
      _contentLink = link;
      _linkPosition = link.position;
    }
    if (active) widget.window.onMiniPlayerRequested = _requestMiniPlayer;
    if (_active == active) {
      if (active && (featuredChanged || previousEconomy != _economy)) {
        _configure();
      }
      if (active &&
          ((linkChanged && _linkPosition != null) || recommendationChanged)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _active && _contentLink == link) {
            unawaited(
              _session.activate(
                this,
                widget.detail,
                widget.part,
                recommendation: _recommendation,
                target: widget.target,
                title: widget.title,
                featured: _isFeatured,
                position: _takeLinkPosition(),
              ),
            );
          }
        });
      }
      return;
    }
    _active = active;
    _surfaceReady = false;
    final activityRequest = Object();
    _activityRequest = activityRequest;
    if (!active) {
      if (!_workspaceMini) _dismissMiniPlayer();
      _landscapeRotationPending = false;
      _shortcuts.cancel();
      _dismissFullScreen();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(_activityRequest, activityRequest)) return;
      if (active) {
        _configure();
        unawaited(
          _session.activate(
            this,
            widget.detail,
            widget.part,
            recommendation: _recommendation,
            target: widget.target,
            title: widget.title,
            visible: _active,
            featured: _isFeatured,
            position: _takeLinkPosition(),
          ),
        );
        _pauseInBackground(WidgetsBinding.instance.lifecycleState);
        // Give an outgoing inline or fullscreen surface a frame to unmount.
        WidgetsBinding.instance.scheduleFrame();
        await WidgetsBinding.instance.endOfFrame;
        if (mounted &&
            _active &&
            identical(_activityRequest, activityRequest)) {
          setState(() => _surfaceReady = true);
        }
      } else {
        unawaited(_session.deactivate(this));
      }
    });
  }

  void _configure() {
    final settings = widget.settings;
    final limit = _economy
        ? TelevisionScope.economyDanmakuLimit(settings.danmakuMaxOnScreen)
        : settings.danmakuMaxOnScreen;
    _session.configureSettings(
      _isFeatured || limit != settings.danmakuMaxOnScreen
          ? settings.copyWith(
              playbackMode: _isFeatured
                  ? settings.featuredAutoAdvance
                        ? PlaybackMode.continuous
                        : PlaybackMode.singleLoop
                  : null,
              danmakuMaxOnScreen: limit,
            )
          : settings,
    );
  }

  bool _mustPauseInBackground(AppLifecycleState? state) =>
      !(_systemPip && PictureInPictureService.instance.active.value) &&
      ((_television && !_session.audioOnly) ||
          !widget.settings.backgroundPlayback ||
          !widget.window.supportsBackgroundAudio) &&
      !widget.window.hasDesktopWindow &&
      (state == AppLifecycleState.paused || state == AppLifecycleState.hidden);

  void _pauseInBackground(AppLifecycleState? state) {
    // Hidden workspace pages can still own playback and must observe the same
    // system background policy as the visible player.
    if (_mustPauseInBackground(state) && _session.ownsPlayback(this)) {
      unawaited(_session.pause());
    }
  }

  void _onPlaybackCompleted() {
    if (_session.snapshots.value.phase == PlaybackPhase.ended) _unlock();
    if (_remote.value != null) return;
    if (!_isFeatured &&
        widget.target == null &&
        widget.detail?.isInteractive == true) {
      return;
    }
    final snapshot = _session.snapshots.value;
    if (snapshot.phase == PlaybackPhase.playing) {
      _handledCompletionGeneration = null;
    }
    final generation = _session.sourceGeneration;
    if (snapshot.phase != PlaybackPhase.ended ||
        _handledCompletionGeneration == generation ||
        _session.isResolving ||
        _session.media == null) {
      return;
    }
    _handledCompletionGeneration = generation;
    scheduleMicrotask(() async {
      final commands = _pageCommands.value;
      if (!mounted ||
          _mustPauseInBackground(WidgetsBinding.instance.lifecycleState) ||
          !_session.canAutoAdvance ||
          !_session.ownsPlayback(this) ||
          _session.isLive ||
          _session.sourceGeneration != generation ||
          _session.snapshots.value.phase != PlaybackPhase.ended ||
          _session.detail?.summary.id != widget.detail?.summary.id ||
          _session.part?.playbackKey != widget.part?.playbackKey ||
          _session.contentTarget != widget.target) {
        return;
      }
      final mode = _session.playbackMode;
      if (_isFeatured && mode == PlaybackMode.continuous) {
        final revision = _session.playbackModeRevision;
        await _paging?.onCompleted((id, cid) {
          if (!mounted ||
              !_active ||
              _remote.value != null ||
              !widget.settings.featuredAutoAdvance ||
              !_session.ownsPlayback(this) ||
              _session.sourceGeneration != generation ||
              _session.playbackModeRevision != revision) {
            return false;
          }
          _session.sleepTimer.checkDeadline();
          final video = widget.detail?.summary.id;
          final part = widget.part;
          return video != null &&
              part != null &&
              _session.prepareNextVideo(
                video,
                part.cid,
                nextId: id,
                nextCid: cid,
                completed: true,
              );
        });
        return;
      }
      final action = switch (mode) {
        PlaybackMode.pause => null,
        // Manual navigation excludes recommendations and may include sources
        // disabled for automatic playback. Let the video page decide at EOF.
        PlaybackMode.continuous
            when widget.detail != null && widget.target == null =>
          commands?.onCompleted,
        PlaybackMode.continuous =>
          widget.settings.continuousPlayback && commands?.hasNext == true
              ? commands?.onCompleted
              : null,
        PlaybackMode.listLoop => commands?.onLoopCompleted,
        PlaybackMode.singleLoop => null,
      };
      if (action != null) {
        await action();
        if (mounted && _session.ownsPlayback(this)) {
          requestBackgroundPlaybackFrame();
        }
      } else if (mode == PlaybackMode.listLoop ||
          mode == PlaybackMode.singleLoop) {
        unawaited(_session.repeatCompleted(generation));
      }
    });
  }

  @override
  void didUpdateWidget(covariant PlaybackPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.window != oldWidget.window) {
      oldWidget.window.multiWindowMode.removeListener(_rotationPolicyChanged);
      widget.window.multiWindowMode.addListener(_rotationPolicyChanged);
    }
    final sourceChanged =
        widget.detail?.summary.id != oldWidget.detail?.summary.id ||
        widget.part?.playbackKey != oldWidget.part?.playbackKey ||
        widget.target != oldWidget.target;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The dialog's editor lives on another route and may still be mounted.
      if (sourceChanged) {
        _unlock();
        _danmakuDraft.clear();
      }
      if (!_active && !_session.ownsPlayback(this)) return;
      if (sourceChanged) {
        unawaited(
          _session.activate(
            this,
            widget.detail,
            widget.part,
            recommendation: _recommendation,
            target: widget.target,
            title: widget.title,
            visible: _active,
            featured: _isFeatured,
            position: _takeLinkPosition(),
          ),
        );
      } else if (widget.target is LivePlaybackTarget &&
          widget.title != oldWidget.title) {
        _session.updateContentTitle(this, widget.target, widget.title);
      }
      if (!identical(widget.settings, oldWidget.settings)) _configure();
      _pauseInBackground(WidgetsBinding.instance.lifecycleState);
    });
    if (sourceChanged ||
        widget.settings.shortcuts != oldWidget.settings.shortcuts) {
      _shortcuts.cancel();
    }
    if (!identical(widget.settings, oldWidget.settings)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _settings.value = widget.settings;
        if (widget.settings.fullScreenDirection !=
                oldWidget.settings.fullScreenDirection ||
            widget.settings.orientation != oldWidget.settings.orientation) {
          _rotationPolicyChanged();
        }
      });
    }
  }

  @override
  void didHaveMemoryPressure() => _session.trimInactiveComments();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _shortcuts.cancel();
      _landscapeRotationPending = false;
      _portraitExitRequest = null;
      _stopDeviceOrientation();
    } else {
      _syncDeviceOrientation();
    }
    _pauseInBackground(state);
  }

  @override
  void dispose() {
    final coordinator = _mobileLocation?.coordinator;
    if (coordinator?.onBack == _autoMiniPlayer) coordinator?.onBack = null;
    _dismissMiniPlayer();
    if (widget.window.onMiniPlayerRequested == _requestMiniPlayer) {
      widget.window.onMiniPlayerRequested = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    widget.window.multiWindowMode.removeListener(_rotationPolicyChanged);
    _session.snapshots.removeListener(_updateFullScreenOrientation);
    _session.snapshots.removeListener(_onPlaybackCompleted);
    _dismissFullScreen();
    _session.playbackNetwork?.removeListener(_networkChanged);
    _session.removeListener(_syncPicture);
    _releaseFeaturedSurface(_paging);
    _panelPicture.dispose();
    _casting?.removeListener(_syncCasting);
    _casting?.dispose();
    _session.setRemotePlayback(this, false);
    _remote.dispose();
    _shortcuts.dispose();
    _session.detach(this);
    _settings.dispose();
    _locked.dispose();
    _controlsVisible.dispose();
    _fullScreenExitCover.dispose();
    _pageCommands.dispose();
    _featured.dispose();
    _navigation.dispose();
    _danmakuDraft.dispose();
    super.dispose();
  }

  void _unlock() {
    if (!_locked.value) return;
    _controlsVisible.value = true;
    _locked.value = false;
    if (!_exitingFullScreen && _fullScreenPresented) {
      _updateFullScreenOrientation();
    }
  }

  void _backFromFullScreen() {
    if (_locked.value) {
      _unlock();
    } else if (_paging?.closePanel() != true) {
      unawaited(_exitFullScreen());
    }
  }

  void _dismissFullScreen() {
    _completeBrowseLayoutWait();
    _shortcuts.cancel();
    _portraitExitRequest = null;
    _stopDeviceOrientation();
    final request = _fullScreenRequest;
    _fullScreenRequest = null;
    // A disposed Navigator may never complete push(). Release platform state
    // independently, still ordered behind any pending entry for this owner.
    if (request != null) unawaited(_setWindowFullScreen(request, false));
    final route = _fullScreenRoute;
    final navigator = _fullScreenNavigator;
    if (route != null && navigator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive && navigator.mounted) navigator.removeRoute(route);
      });
    }
  }

  bool _exitingFullScreen = false;
  Widget _fullScreenPage(
    BuildContext routeContext,
    Object request,
    Widget player,
  ) {
    if (_isFeatured) {
      final fullScreenPlayer = switch (_paging) {
        final paging? => FeaturedPlayerViewport(
          paging: paging,
          session: _session,
          child: player,
        ),
        null => player,
      };
      player = ValueListenableBuilder(
        valueListenable: _featured,
        builder: (_, featured, _) =>
            featured?.inFullScreen(fullScreenPlayer) ?? fullScreenPlayer,
      );
    }
    if (_paging case final paging?) {
      CommandOutcome step(InputStroke stroke, int direction) {
        if (stroke.phase != InputPhase.down || !_presentationActive()) {
          return CommandOutcome.noOp;
        }
        paging.onStep(direction);
        return CommandOutcome.completed;
      }

      player = CommandTargetScope<Object>(
        scope: CommandScope.page,
        commands: {
          FeaturedPagingShortcut.previous: (stroke) => step(stroke, -1),
          FeaturedPagingShortcut.next: (stroke) => step(stroke, 1),
        },
        child: player,
      );
    }
    if (_mobileLocation != null) {
      player = MiniPlayerActions(
        window: widget.window,
        label: _miniLabel,
        onEnter: _requestMiniPlayer,
        child: player,
      );
    }
    final info = PlaybackInfoScope.read(context);
    if (info != null) {
      player = PlaybackInfoScope(
        showInfo: false,
        tooltip: '返回播放页并展开信息',
        onToggle: () {
          if (!mounted || !_active || !identical(request, _fullScreenRequest)) {
            return;
          }
          final current = PlaybackInfoScope.read(context);
          if (current != null && !current.showInfo) current.onToggle();
          unawaited(_exitFullScreen());
        },
        child: player,
      );
    }
    if (Theme.of(routeContext).platform != TargetPlatform.iOS) return player;
    return ColoredBox(
      color: Colors.black,
      child: HistoryBackRegion(
        enabled: true,
        identity: request,
        iosEdgeOnly: true,
        onBack: _backFromFullScreen,
        child: player,
      ),
    );
  }

  Future<void> _exitFullScreen() async {
    if (_exitingFullScreen) return;
    _exitingFullScreen = true;
    _fullScreenExitCover.value =
        !widget.window.hasDesktopWindow && _isPhoneDisplay;
    _fullScreenPresented = false;
    _stopDeviceOrientation();
    try {
      _shortcuts.cancel();
      final route = _fullScreenRoute;
      final navigator = _fullScreenNavigator;
      final request = _fullScreenRequest;
      FocusManager.instance.primaryFocus?.unfocus(
        disposition: UnfocusDisposition.scope,
      );
      // Flush focus/semantics before removing the fullscreen subtree.
      await WidgetsBinding.instance.endOfFrame;
      if (mounted &&
          navigator != null &&
          navigator.mounted &&
          route != null &&
          route.isCurrent) {
        if (!widget.window.hasDesktopWindow && request != null) {
          // Keep the black route over the workspace while native rotation and
          // system-bar insets are restored. The platform reply is not a frame.
          await _setWindowFullScreen(request, false);
          if (!mounted ||
              !_active ||
              !identical(request, _fullScreenRequest) ||
              !route.isCurrent) {
            return;
          }
          await _waitForBrowseFrame();
        }
        if (mounted && navigator.mounted && route.isCurrent) {
          route.allowPop = true;
          navigator.pop();
        }
      } else if (route == null) {
        _dismissFullScreen();
      }
    } finally {
      _exitingFullScreen = false;
      if (mounted && (_fullScreenRoute?.isCurrent ?? false)) {
        _fullScreenExitCover.value = false;
      }
    }
  }

  bool get _browseLayoutRestored =>
      !widget.window.keepsBrowsePortrait ||
      !_isPhoneDisplay ||
      (!_isViewLandscape && _view.padding.top > 0);

  void _completeBrowseLayoutWait() {
    final ready = _browseLayoutReady;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  Future<void> _waitForBrowseFrame() async {
    if (!_browseLayoutRestored) {
      final ready = Completer<void>();
      _browseLayoutReady = ready;
      // An OS that refuses rotation must not trap the user in fullscreen.
      final timeout = Timer(const Duration(seconds: 2), () {
        if (!ready.isCompleted) ready.complete();
      });
      try {
        await ready.future;
      } finally {
        timeout.cancel();
        if (identical(_browseLayoutReady, ready)) _browseLayoutReady = null;
      }
    }
    await WidgetsBinding.instance.endOfFrame;
  }

  Future<void> _setWindowFullScreen(Object request, bool enabled) {
    final operation = _windowState.commands.then((_) async {
      if (enabled) {
        if (!identical(_fullScreenRequest, request) || !mounted || !_active) {
          return;
        }
        _windowState.owner = request;
        await widget.window.setFullScreen(
          true,
          orientation: _fullScreenOrientation,
        );
      } else if (identical(_windowState.owner, request)) {
        await widget.window.setFullScreen(false);
        if (identical(_windowState.owner, request)) _windowState.owner = null;
      }
    });
    _windowState.commands = operation.then(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  FullScreenOrientation? get _videoOrientation {
    final dimensions = _session.snapshots.value.videoDimensions;
    if (dimensions == null ||
        dimensions.width <= 0 ||
        dimensions.height <= 0 ||
        dimensions.width == dimensions.height) {
      return null;
    }
    return dimensions.width > dimensions.height
        ? FullScreenOrientation.landscape
        : FullScreenOrientation.portrait;
  }

  FullScreenDirection get _direction {
    final choice = _directionOverride?.value ?? FullScreenDirection.automatic;
    return choice == FullScreenDirection.automatic
        ? widget.settings.fullScreenDirection
        : choice;
  }

  FullScreenOrientation? get _preferredFullScreenOrientation {
    if (widget.window.hasDesktopWindow || _televisionDisplay) return null;
    switch (_direction) {
      case FullScreenDirection.followApp:
        return null;
      case FullScreenDirection.landscape:
        return FullScreenOrientation.landscape;
      case FullScreenDirection.portrait:
        return FullScreenOrientation.portrait;
      case FullScreenDirection.automatic:
        if (!_isPhoneDisplay) return null;
      case FullScreenDirection.video:
        break;
    }
    // Keep the current orientation for square pictures and while waiting for
    // usable dimensions, including a source switch within the same route.
    return _videoOrientation ??
        _fullScreenOrientation ??
        (_isViewLandscape
            ? FullScreenOrientation.landscape
            : FullScreenOrientation.portrait);
  }

  bool get _isPhoneDisplay {
    if (widget.window.hasDesktopWindow || _televisionDisplay) return false;
    // Orientation locks can letterbox tablets. Use the physical display rather
    // than the app viewport, which can already be narrowed by compatibility mode
    // or multi-window. The shortest side keeps phone rotation below the cutoff.
    return WindowSizePolicy.compactDisplay(WindowSizePolicy.displaySize(_view));
  }

  bool get _allowsRotationActions =>
      _direction == FullScreenDirection.automatic &&
      widget.window.allowsAutomaticRotation &&
      widget.window.supportsPhoneRotationActions &&
      !widget.window.multiWindowMode.value &&
      _isPhoneDisplay;

  bool get _isViewLandscape {
    final size = _view.physicalSize;
    return size.width > size.height;
  }

  void _networkChanged() {
    final path = _session.playbackNetwork?.value;
    if (path == null ||
        path == PlaybackNetwork.offline ||
        path == PlaybackNetwork.unknown) {
      return;
    }
    final switched = _wasOnWifi && path.isMobileData;
    _wasOnWifi = !path.useMobileQuality;
    final current = _session.media;
    if (!switched ||
        current == null ||
        _session.networkInfo == null ||
        !_active ||
        !_appResumed ||
        !_session.ownsPlayback(this)) {
      return;
    }
    final generation = _session.sourceGeneration;
    String label(int quality) =>
        current.qualityLabels[quality] ??
        (_session.isLive ? AppSettings.liveQualityOptions[quality] : null) ??
        playbackQualityLabel(quality);
    final target = _session.mobileDowngrade;
    final quality = _session.audioOnly ? '' : '，当前为${label(current.quality)}';
    showAppNotice(
      context,
      '已切换到移动数据$quality，可能消耗通用流量',
      action: target == null
          ? null
          : (
              label: '切到${label(target)}',
              onPressed: () {
                if (mounted &&
                    _active &&
                    _appResumed &&
                    _session.ownsPlayback(this) &&
                    generation == _session.sourceGeneration &&
                    _session.networkInfo != null &&
                    target == _session.mobileDowngrade) {
                  unawaited(_session.changeQuality(target));
                }
              },
            ),
    );
  }

  bool get _appResumed =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void didChangeMetrics() {
    if (_browseLayoutRestored) _completeBrowseLayoutWait();
    if (_rotationEnabled != _allowsRotationActions) {
      _rotationPolicyChanged();
      return;
    }
    final landscape = _isViewLandscape;
    if (landscape != _viewLandscape) {
      _viewLandscape = landscape;
      _landscapeRotationPending =
          !_fullScreen &&
          _active &&
          _appResumed &&
          _allowsRotationActions &&
          !_deviceRotationBlocked &&
          !_metricsBaselinePending &&
          !widget.window.keepsBrowsePortrait &&
          landscape;
      if (landscape) _portraitExitRequest = null;
      if (!landscape &&
          _fullScreen &&
          _allowsRotationActions &&
          !_deviceRotationBlocked &&
          !_metricsBaselinePending &&
          !widget.window.keepsBrowsePortrait &&
          _videoOrientation == FullScreenOrientation.landscape) {
        _schedulePortraitExit(_fullScreenRequest);
      }
    }
    _updateFullScreenOrientation();
  }

  void _rotationPolicyChanged() {
    // An override, fold or split-window transition is not a physical turn.
    _rotationEnabled = _allowsRotationActions;
    _viewLandscape = _isViewLandscape;
    _landscapeRotationPending = false;
    _portraitExitRequest = null;
    _physicalLandscapeSeen = false;
    _deviceOrientation = null;
    _deviceOrientationBaselinePending = true;
    _metricsBaselinePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Display metadata and the view rectangle may arrive separately.
      _metricsBaselinePending = false;
      _viewLandscape = _isViewLandscape;
    });
    _updateFullScreenOrientation();
  }

  void _scheduleAutoFullScreen() {
    if (_rotationCallbackPending ||
        !_landscapeRotationPending ||
        !_active ||
        !_appResumed ||
        !_allowsRotationActions ||
        _fullScreen ||
        !_session.ownsPlayback(this) ||
        !_session.snapshots.value.desiredPlaying ||
        _videoOrientation != FullScreenOrientation.landscape) {
      return;
    }
    _rotationCallbackPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rotationCallbackPending = false;
      if (!mounted ||
          !_active ||
          !_appResumed ||
          !_allowsRotationActions ||
          !_landscapeRotationPending ||
          (!_isViewLandscape &&
              _deviceOrientation != FullScreenOrientation.landscape) ||
          !_session.ownsPlayback(this) ||
          !_session.snapshots.value.desiredPlaying ||
          _videoOrientation != FullScreenOrientation.landscape ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      unawaited(_enterFullScreen());
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _schedulePortraitExit(Object? request) {
    if (_locked.value || request == null) return;
    final exitRequest = Object();
    _portraitExitRequest = exitRequest;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _active &&
          _appResumed &&
          _allowsRotationActions &&
          !_locked.value &&
          identical(exitRequest, _portraitExitRequest) &&
          identical(request, _fullScreenRequest)) {
        unawaited(_exitFullScreen());
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _syncDeviceOrientation() {
    final watch =
        mounted &&
        !_exitingFullScreen &&
        _active &&
        _appResumed &&
        _allowsRotationActions &&
        (_fullScreen
            ? _fullScreenRequest != null
            : _session.ownsPlayback(this) &&
                  _session.snapshots.value.desiredPlaying &&
                  _videoOrientation == FullScreenOrientation.landscape);
    if (!watch) {
      _stopDeviceOrientation();
      return;
    }
    if (_deviceOrientationSubscription != null) return;
    if (_fullScreen) {
      // A browse direction lock says nothing about the physical posture. A
      // fresh fullscreen subscription must establish its own first baseline.
      _deviceOrientationBaselinePending = true;
      _physicalLandscapeSeen = false;
    }
    final owner = Object();
    _deviceOrientationOwner = owner;
    _deviceOrientationSubscription = widget.window.deviceOrientations.listen((
      orientation,
    ) {
      if (!mounted ||
          !_active ||
          !_appResumed ||
          !_allowsRotationActions ||
          !identical(owner, _deviceOrientationOwner)) {
        return;
      }
      if (orientation == null) {
        _deviceRotationBlocked = true;
        _deviceOrientation = null;
        _deviceOrientationBaselinePending = true;
        _physicalLandscapeSeen = false;
        _landscapeRotationPending = false;
        _portraitExitRequest = null;
        return;
      }
      _deviceRotationBlocked = false;
      if (_deviceOrientationBaselinePending) {
        _deviceOrientationBaselinePending = false;
        _deviceOrientation = orientation;
        _physicalLandscapeSeen = orientation == FullScreenOrientation.landscape;
        return;
      }
      if (_deviceOrientation == orientation) return;
      _deviceOrientation = orientation;
      if (orientation == FullScreenOrientation.landscape) {
        _physicalLandscapeSeen = true;
        _portraitExitRequest = null;
        if (!_fullScreen) {
          _landscapeRotationPending = true;
          _scheduleAutoFullScreen();
        }
      } else {
        _landscapeRotationPending = false;
        if (_physicalLandscapeSeen &&
            _videoOrientation == FullScreenOrientation.landscape) {
          _schedulePortraitExit(_fullScreenRequest);
        }
      }
    });
  }

  void _stopDeviceOrientation() {
    _deviceOrientationOwner = null;
    unawaited(_deviceOrientationSubscription?.cancel());
    _deviceOrientationSubscription = null;
  }

  Future<void> _openCasting(BuildContext origin) async {
    if (!mounted || !_active || _devicePickerOpen) return;
    final request = castRequestFor(_session);
    if (request == null) return;
    _shortcuts.cancel();
    var controller = _casting;
    if (controller == null || !controller.isCasting || controller.invalidated) {
      controller?.removeListener(_syncCasting);
      controller?.dispose();
      final generation = _session.sourceGeneration;
      final epoch = _session.sessionEpoch();
      controller = CastingController(
        request: request,
        initialRequest: () => castRequestFor(_session),
        title: _session.title,
        mediaRepository: ref.read(castMediaRepositoryProvider),
        deviceRepository: ref.read(castDeviceRepositoryFactoryProvider)(),
        source: _session,
        isCurrent: () =>
            mounted &&
            _session.ownsPlayback(this) &&
            _session.sourceGeneration == generation &&
            _session.sessionEpoch() == epoch,
        pauseLocal: _session.pause,
        trackLifetime: ref.read(castLifetimeTrackerProvider),
        onAdvanceRequested: _advanceCasting,
      );
      _casting = controller;
      controller.addListener(_syncCasting);
    }
    _devicePickerOpen = true;
    try {
      unawaited(controller.search());
      await showCastingDialog(origin, controller);
    } finally {
      if (mounted && identical(_casting, controller)) controller.closePicker();
      _devicePickerOpen = false;
    }
  }

  void _syncCasting() {
    final controller = _casting;
    final active =
        controller != null && controller.isCasting && !controller.invalidated
        ? controller
        : null;
    if (_remote.value == active) return;
    final lostControl =
        active == null &&
        controller != null &&
        !controller.invalidated &&
        !_devicePickerOpen;
    final message = lostControl ? controller.message : null;
    if (_active && message != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active && _remote.value == null) {
          showAppNotice(context, message);
        }
      });
    }
    if (active != null) _unlock();
    _remote.value = active;
    _session.setRemotePlayback(this, active != null);
    _syncFeaturedSurface();
  }

  Future<void> _advanceCasting(
    CastMediaRequest current,
    RequestCancellation advance,
  ) async {
    final controller = _remote.value;
    if (controller == null || current.isLive) return;
    final episodes = _pageCommands.value?.castingEpisodes;
    if (!_isFeatured &&
        (episodes?.isInteractive?.call(current) == true ||
            (_session.detail?.isInteractive == true &&
                _session.detail?.summary.id.value == current.bvid))) {
      return;
    }
    final generation = controller.generation;
    final settings = widget.settings;
    // Featured auto advance is local to the feed, not a cast episode order.
    final mode = _isFeatured ? PlaybackMode.singleLoop : _session.playbackMode;
    final modeRevision = _session.playbackModeRevision;
    bool mayCommit() =>
        mounted &&
        !advance.isCancelled &&
        identical(_remote.value, controller) &&
        _session.canAutoAdvance &&
        _session.playbackModeRevision == modeRevision &&
        (_isFeatured || widget.settings.playbackMode == mode) &&
        settings.continuousPlayback == widget.settings.continuousPlayback &&
        (mode != PlaybackMode.continuous ||
            current.episodeId != null ||
            settings.videoContinuation == widget.settings.videoContinuation);
    bool valid() =>
        mayCommit() && controller.generation == generation && !controller.busy;
    if (!valid() || mode == PlaybackMode.pause) return;
    final target =
        mode == PlaybackMode.singleLoop ||
            (mode == PlaybackMode.listLoop && episodes == null)
        ? (request: current, title: controller.title)
        : await episodes?.next(
            current,
            mode: mode,
            continuousPlayback: settings.continuousPlayback,
            videoContinuation: settings.videoContinuation,
            isCurrent: valid,
          );
    if (target == null || !valid()) return;
    // Replaying the same item can wait for EOF so the loop includes its tail.
    if (target.request.cid == current.cid &&
        controller.transport != CastingTransport.ended) {
      return;
    }
    await controller.replaceMedia(
      target.request.copyWith(position: Duration.zero),
      target.title,
      expectedGeneration: generation,
      mayCommit: mayCommit,
      advance: advance,
    );
  }

  Future<CommandOutcome> _playerShortcut(
    ShortcutAction action,
    InputStroke stroke,
  ) async {
    if (_locked.value) {
      if (stroke.phase == InputPhase.down &&
          (action == ShortcutAction.exitFullscreen ||
              action == ShortcutAction.fullscreen)) {
        _unlock();
        return CommandOutcome.completed;
      }
      return CommandOutcome.noOp;
    }
    if (_fullScreen &&
        action == ShortcutAction.exitFullscreen &&
        stroke.phase == InputPhase.down &&
        _paging?.closePanel() == true) {
      return CommandOutcome.completed;
    }
    final remote = _remote.value;
    if (remote == null) return _shortcuts.execute(action, stroke);
    if (!_active || stroke.phase != InputPhase.down) return CommandOutcome.noOp;
    switch (action) {
      case ShortcutAction.fullscreen:
        await (_fullScreen ? _exitFullScreen() : _enterFullScreen());
      case ShortcutAction.exitFullscreen when _fullScreen:
        await _exitFullScreen();
      case ShortcutAction.playPause when !remote.busy:
        await remote.control(
          remote.showsPauseControl ? CastCommand.pause : CastCommand.play,
        );
      case ShortcutAction.seekBack ||
              ShortcutAction.seekForward ||
              ShortcutAction.seekLarge
          when !remote.busy && remote.canSeek:
        final position = remote.position;
        if (position == null) return CommandOutcome.noOp;
        final seconds = widget.settings.shortcuts.seekSeconds;
        final step = switch (action) {
          ShortcutAction.seekBack => -seconds,
          ShortcutAction.seekForward => seconds,
          _ => 90,
        };
        await remote.seek(
          Duration(seconds: math.max(0, position.inSeconds + step)),
        );
      default:
        return CommandOutcome.noOp;
    }
    return CommandOutcome.completed;
  }

  Widget _castOrLocal({required bool fullScreen, required Widget child}) =>
      ValueListenableBuilder<CastingController?>(
        valueListenable: _remote,
        child: child,
        builder: (context, controller, local) => controller == null || !_active
            ? local!
            : ValueListenableBuilder(
                valueListenable: _navigation,
                builder: (context, navigation, _) => CastingPlayerView(
                  controller: controller,
                  seekSeconds: widget.settings.shortcuts.seekSeconds,
                  pageCommands: _pageCommands,
                  fullScreen: fullScreen,
                  onDevices: () => unawaited(_openCasting(context)),
                  onFullScreen: fullScreen ? _exitFullScreen : _enterFullScreen,
                  windowNavigation:
                      navigation != null && navigation.replacesWindowButtons
                      ? PlaybackNavigationButtons(
                          onBack: fullScreen
                              ? _exitFullScreen
                              : () => _navigateFromPlayer(navigation.onBack),
                          onHome: () => _navigateFromPlayer(navigation.onHome),
                        )
                      : null,
                ),
              ),
      );

  void _syncPicture() {
    if (_session.audioOnly || _session.error != null) _unlock();
    if (_systemPip &&
        PictureInPictureService.instance.apple &&
        _pictureGeneration != _session.sourceGeneration) {
      unawaited(_exitMiniPlayer());
    }
    if (_pictureGeneration != _session.sourceGeneration || _session.audioOnly) {
      _pictureGeneration = _session.sourceGeneration;
      _picture.reset();
    }
  }

  void _updateFullScreenOrientation() {
    if (_locked.value) return;
    _syncDeviceOrientation();
    if (widget.window.hasDesktopWindow) return;
    _scheduleAutoFullScreen();
    final request = _fullScreenRequest;
    if (request == null || !_fullScreen || !_active) {
      return;
    }
    final orientation = _preferredFullScreenOrientation;
    if (orientation == _fullScreenOrientation) return;
    _fullScreenOrientation = orientation;
    // The same owner/command queue also orders delayed dimensions against exit.
    if (_fullScreenPresented) {
      unawaited(_setWindowFullScreen(request, true));
    }
  }

  Future<void> _enterFullScreen() async {
    if (_fullScreen || _miniPlayer || !_active) return;
    _shortcuts.cancel();
    final request = Object();
    final providerContainer = ProviderScope.containerOf(context);
    final directionOverride =
        widget.window.hasDesktopWindow || _televisionDisplay
        ? null
        : (ValueNotifier(FullScreenDirection.automatic)
            ..addListener(_rotationPolicyChanged));
    _directionOverride = directionOverride;
    _fullScreenOrientation = _preferredFullScreenOrientation;
    _fullScreenRequest = request;
    _landscapeRotationPending = false;
    // While portrait browsing is locked, only physical posture can confirm a
    // landscape hold; the interface may be rotating because of the button.
    _physicalLandscapeSeen =
        _deviceOrientation == FullScreenOrientation.landscape ||
        (!widget.window.keepsBrowsePortrait && _isViewLandscape);
    // A featured slot can leave the tree while this route is still visible.
    _panelPicture.value = _picture.value;
    setState(() => _fullScreen = true);
    final paging = _paging;
    paging?.onFullScreenChanged(request, true);
    _syncFeaturedSurface();
    _syncDeviceOrientation();
    try {
      // Unmount the inline surface before the route surface is created.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_fullScreenRequest, request)) {
        return;
      }
      if (widget.window.hasDesktopWindow) {
        await _setWindowFullScreen(request, true);
        if (!mounted || !_active || !identical(_fullScreenRequest, request)) {
          return;
        }
      }
      // The detached view remains below the browser's Navigator in the widget
      // tree. Use this window's Navigator so its route fills the playback view.
      final navigator = Navigator.of(context);
      final route = _PlayerFullScreenRoute<void>(
        onPopRequested: widget.window.hasDesktopWindow && paging == null
            ? null
            : _backFromFullScreen,
        requestFocus: false,
        barrierDismissible: false,
        barrierLabel: '全屏播放器',
        transitionDuration: Duration.zero,
        pageBuilder: (dialogContext, _, _) => UncontrolledProviderScope(
          container: providerContainer,
          child: ValueListenableBuilder<bool>(
            valueListenable: _fullScreenExitCover,
            // The OS can show bars before Flutter receives their new insets.
            // Cover bright video frames too, while retaining the same surface.
            builder: (_, covered, child) => Stack(
              fit: StackFit.expand,
              children: [
                child!,
                if (covered)
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(color: Colors.black),
                    ),
                  ),
              ],
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                _session,
                widget.window.multiWindowMode,
                ?widget.window.visibleStatusBarPixels,
              ]),
              builder: (_, child) => MobilePlaybackStatusBar(
                enabled: true,
                visibleStatusBarPixels:
                    widget.window.visibleStatusBarPixels?.value,
                androidMultiWindow: widget.window.multiWindowMode.value,
                fullScreenVideo:
                    !_session.audioOnly && !_session.isCastingRemotely,
                builder: (_) => child!,
              ),
              child: _fullScreenPage(
                dialogContext,
                request,
                AndroidSystemUi(
                  backgroundColor: Colors.black,
                  brightness: Brightness.dark,
                  child: Dialog.fullscreen(
                    backgroundColor: Colors.black,
                    child: _castOrLocal(
                      fullScreen: true,
                      child: _PlayerView(
                        directionOverride: directionOverride,
                        visibleStatusBarPixels:
                            widget.window.visibleStatusBarPixels,
                        onCast: _openCasting,
                        session: _session,
                        settings: _settings,
                        controlsVisible: _controlsVisible,
                        mobile: !widget.window.hasDesktopWindow,
                        locked: _locked,
                        onUnlock: _unlock,
                        picture: _picture,
                        shortcuts: _shortcuts,
                        onToggleComments: () => widget.onToggleComments(),
                        danmakuComposerBuilder:
                            widget.danmakuComposerBuilder == null
                            ? null
                            : (context) => _buildDanmakuComposer(context),
                        danmakuOverlayBuilder: _externalDanmakuBuilder,
                        pageCommands: _pageCommands,
                        navigation: _navigation,
                        onNavigate: _navigateFromPlayer,
                        fullScreen: true,
                        onFullScreen: () {
                          if (identical(
                            _fullScreenRoute,
                            ModalRoute.of(dialogContext),
                          )) {
                            unawaited(_exitFullScreen());
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      InputScope.of<Object>(context)?.routes.presentation(route);
      _fullScreenRoute = route;
      _fullScreenNavigator = navigator;
      final closed = navigator.push(route);
      try {
        if (!widget.window.hasDesktopWindow) {
          // Paint the black route before the OS rotates or hides the bars.
          // Otherwise the light browsing page is exposed during the transition.
          await WidgetsBinding.instance.endOfFrame;
          if (mounted &&
              _active &&
              identical(_fullScreenRequest, request) &&
              route.isActive) {
            _fullScreenPresented = true;
            await _setWindowFullScreen(request, true);
          }
        }
        await closed;
      } finally {
        if (navigator.mounted && route.isActive) navigator.removeRoute(route);
      }
    } finally {
      _fullScreenPresented = false;
      if (mounted) _unlock();
      _directionOverride = null;
      directionOverride?.dispose();
      _stopDeviceOrientation();
      if (identical(_fullScreenRequest, request)) _fullScreenRequest = null;
      _fullScreenRoute = null;
      _fullScreenNavigator = null;
      await WidgetsBinding.instance.endOfFrame;
      await _setWindowFullScreen(request, false);
      _fullScreenOrientation = null;
      paging?.onFullScreenChanged(request, false);
      if (mounted) {
        _fullScreenExitCover.value = false;
        _featuredInline?.value = _panelPicture.value;
        setState(() => _fullScreen = false);
        _syncFeaturedSurface();
        _rotationPolicyChanged();
        if (_miniAfterFullScreen) {
          _miniAfterFullScreen = false;
          await WidgetsBinding.instance.endOfFrame;
          if (mounted && _active) _requestMiniPlayer();
        }
      }
    }
  }

  void _requestMiniPlayer() {
    if (_fullScreen && _mobileLocation != null && !_locked.value) {
      _miniAfterFullScreen = true;
      unawaited(_exitFullScreen());
    } else {
      unawaited(_enterMiniPlayer());
    }
  }

  bool _autoMiniPlayer() {
    final state = _session.snapshots.value;
    if (!widget.settings.autoMiniPlayerOnBack ||
        _miniMode != MobileMiniPlayerMode.inApp ||
        !state.desiredPlaying ||
        state.phase != PlaybackPhase.playing ||
        !_active ||
        !_surfaceReady ||
        _miniPlayer ||
        _miniRequest != null ||
        _fullScreen ||
        _locked.value ||
        _devicePickerOpen ||
        _remote.value != null ||
        _session.audioOnly ||
        _session.media == null ||
        _session.error != null ||
        _session.isResolving ||
        !_session.ownsPlayback(this) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    unawaited(_enterMiniPlayer(inApp: true));
    return true;
  }

  Future<void> _restoreMobile(Object request) async {
    final location = _mobileLocation;
    if (!mounted || request != _miniRequest || location == null) return;
    final exit = _exitMiniPlayer();
    location.coordinator.restore(location.tab);
    await exit;
  }

  void _closeMobile(Object request) {
    if (!mounted || request != _miniRequest) return;
    if (_session.ownsPlayback(this)) unawaited(_session.pause());
    unawaited(_exitMiniPlayer());
  }

  PictureInPicturePlayback _systemPlayback(Object request, Rect? rect) {
    final generation = _session.sourceGeneration;
    final epoch = _session.sessionEpoch();
    final engine = _session.engine;
    final output = engine is VideoOutputSource
        ? (engine as VideoOutputSource).videoOutput
        : null;
    final handle = output is PictureInPictureOutput
        ? (output as PictureInPictureOutput).pictureInPictureHandle
        : null;
    bool current() =>
        mounted &&
        request == _miniRequest &&
        _session.ownsPlayback(this) &&
        (!PictureInPictureService.instance.apple ||
            _session.sourceGeneration == generation) &&
        _session.sessionEpoch() == epoch;
    return PictureInPicturePlayback(
      snapshots: _session.snapshots,
      handle: handle,
      live: _session.isLive,
      sourceRect: rect,
      isCurrent: current,
      setPlaying: (playing) => playing ? _session.play() : _session.pause(),
      seek: _session.seek,
      restore: () async {
        if (!current()) return false;
        if (PictureInPictureService.instance.apple) {
          await _restoreMobile(request);
        } else {
          await _exitMiniPlayer();
        }
        await WidgetsBinding.instance.endOfFrame;
        return mounted && _active;
      },
      close: () => _closeMobile(request),
    );
  }

  Future<void> _offerInApp() async {
    final generation = _session.sourceGeneration;
    final accepted = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('暂时无法打开系统画中画'),
        content: const Text('请检查系统画中画权限或当前视频格式。本次选择不会更改小窗设置。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('本次改用应用内小窗'),
          ),
        ],
      ),
    );
    if (accepted == true &&
        mounted &&
        _active &&
        generation == _session.sourceGeneration) {
      await _enterMiniPlayer(inApp: true);
    }
  }

  Future<CommandOutcome> _toggleMiniPlayer(InputStroke stroke) async {
    if (stroke.phase != InputPhase.down || _fullScreen) {
      return CommandOutcome.noOp;
    }
    if (_miniPlayer) {
      await _exitMiniPlayer();
    } else {
      await _enterMiniPlayer();
    }
    return CommandOutcome.completed;
  }

  Future<void> _enterMiniPlayer({bool inApp = false}) async {
    if (widget.window.isClosing) return;
    if (!_active || _miniPlayer || _fullScreen || _session.media == null) {
      return;
    }
    if (_miniRequest != null || _remote.value != null) return;
    if (_session.audioOnly) {
      showAppNotice(context, '请先退出听视频，再打开小窗');
      return;
    }
    final location = _mobileLocation;
    final service = PictureInPictureService.instance;
    final request = Object();
    _miniRequest = request;
    if (widget.window.hasDesktopWindow) {
      _miniWindow = widget.window;
      widget.window.onMiniPlayerShutdown = _shutdownMiniPlayer;
    }
    final tvScope = context
        .getInheritedWidgetOfExactType<TelevisionPlaybackScope>();
    _shortcuts.cancel();
    _stopDeviceOrientation();
    try {
      final systemPip = location != null
          ? !inApp &&
                _miniMode == MobileMiniPlayerMode.system &&
                await service.isSupported()
          : !_television &&
                !widget.window.hasDesktopWindow &&
                !service.apple &&
                await service.isSupported();
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      if (systemPip && service.apple) {
        final generation = _session.sourceGeneration;
        final engine = _session.engine;
        if (engine case VideoOutputSource(:final videoOutput)) {
          if (videoOutput case PictureInPictureOutput pip) {
            await pip.preparePictureInPicture();
          }
        }
        if (!mounted || !_active || !identical(_miniRequest, request)) return;
        if (generation != _session.sourceGeneration ||
            !identical(engine, _session.engine)) {
          await _exitMiniPlayer();
          return;
        }
      }
      final box = context.findRenderObject();
      final rect = box is RenderBox && box.hasSize
          ? Rect.fromPoints(
              box.localToGlobal(Offset.zero),
              box.localToGlobal(box.size.bottomRight(Offset.zero)),
            )
          : null;
      _systemPip = systemPip;
      setState(() => _miniPlayer = true);
      _syncFeaturedSurface();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      if (location != null && (!systemPip || service.apple)) {
        final claimed = location.coordinator.claim(
          request: request,
          tab: location.tab,
          dismiss: () {
            if (mounted && _miniRequest == request) {
              unawaited(_exitMiniPlayer());
            }
          },
          builder: systemPip
              ? null
              : (_) => DisplayFeatureSubScreen(
                  anchorPoint: rect?.center,
                  child: MobileMiniPlayer(
                    session: _session,
                    onRestore: () => unawaited(_restoreMobile(request)),
                    onClose: () => _closeMobile(request),
                  ),
                ),
        );
        if (!claimed) {
          await _exitMiniPlayer();
          return;
        }
        if (!systemPip) {
          if (!location.coordinator.minimize(location.tab)) {
            await _exitMiniPlayer();
          }
        } else if (!await service.enter(
          _miniAspectRatio,
          playback: _systemPlayback(request, rect),
        )) {
          throw StateError('系统未允许进入画中画');
        }
        return;
      }
      // A non-opaque overlay keeps the playback page subscribed to the next
      // item's details while the mini player covers the window.
      final overlay = OverlayEntry(
        maintainState: true,
        builder: (context) {
          if (_television) {
            return Positioned.fill(
              child: TelevisionMiniPlayer(
                session: _session,
                controller: tvScope?.miniPlayer,
                openPanel: tvScope?.openPanel,
                onRestore: () => unawaited(_exitMiniPlayer()),
                onClose: () {
                  if (!mounted || !identical(_miniRequest, request)) return;
                  unawaited(_session.pause());
                  unawaited(_exitMiniPlayer());
                },
              ),
            );
          }
          final player = ListenableBuilder(
            listenable: _session,
            builder: (context, _) => MiniPlayer(
              session: _session,
              window: widget.window,
              controlsVisible: _controlsVisible,
              settings: _settings,
              onToggleComments: () => widget.onToggleComments(),
              danmakuOverlayBuilder: _externalDanmakuBuilder,
              systemPip: _systemPip,
              onRestore: () => unawaited(_exitMiniPlayer()),
              onClose: () {
                if (widget.window.onMiniPlayerClose case final close?) {
                  close();
                } else {
                  unawaited(_session.pause());
                  unawaited(_exitMiniPlayer());
                }
              },
            ),
          );
          return widget.window.hasDesktopWindow || _systemPip
              ? Positioned.fill(
                  child: BlockSemantics(
                    child: switch (_paging) {
                      final paging? when widget.window.hasDesktopWindow =>
                        FeaturedPlayerViewport(
                          paging: paging,
                          session: _session,
                          child: player,
                        ),
                      _ => player,
                    },
                  ),
                )
              : Positioned.fill(
                  child: FloatingMiniPlayer(
                    aspectRatio: _miniAspectRatio,
                    child: player,
                  ),
                );
        },
      );
      _miniOverlay = overlay;
      Overlay.of(context).insert(overlay);
      // Publish the clean video before Android captures its source rectangle.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_active || !identical(_miniRequest, request)) return;
      if (widget.window.hasDesktopWindow) {
        await widget.window.setMiniPlayer(true);
      } else if (_systemPip) {
        if (!await service.enter(
          _miniAspectRatio,
          playback: _systemPlayback(request, rect),
        )) {
          throw StateError('系统未允许进入画中画，请检查应用的小窗权限');
        }
      }
    } catch (error) {
      if (!identical(_miniRequest, request)) return;
      final fallback = location != null && _systemPip;
      if (fallback) _pauseInBackground(WidgetsBinding.instance.lifecycleState);
      await _exitMiniPlayer();
      if (!mounted || !_active) return;
      if (fallback) {
        await _offerInApp();
      } else {
        showAppNotice(context, '无法打开小窗：$error');
      }
    }
  }

  double get _miniAspectRatio {
    final snapshot = _session.snapshots.value;
    final dimensions = snapshot.videoDimensions;
    return dimensions == null ? 16 / 9 : dimensions.width / dimensions.height;
  }

  void _shutdownMiniPlayer() {
    // Invalidate pending entry and keep the inline player covered. Restoring
    // the page here would attach a new surface to the retiring engine.
    _miniRequest = null;
    _removeMiniOverlay();
    _unbindMiniWindow();
  }

  void _unbindMiniWindow() {
    final window = _miniWindow;
    _miniWindow = null;
    if (window != null && window.onMiniPlayerShutdown == _shutdownMiniPlayer) {
      window.onMiniPlayerShutdown = null;
    }
  }

  void _removeMiniOverlay() {
    _miniOverlay?.remove();
    _miniOverlay?.dispose();
    _miniOverlay = null;
  }

  Future<void> _exitMiniPlayer() async {
    final request = _miniRequest;
    if (request == null) return;
    _miniRequest = null;
    _mobileLocation?.coordinator.release(request);
    if (_systemPip) PictureInPictureService.instance.stop();
    final overlay = _miniOverlay;
    try {
      if (widget.window.hasDesktopWindow) {
        await widget.window.setMiniPlayer(false);
      }
    } catch (error) {
      if (mounted) showAppNotice(context, '还原窗口失败：$error');
    } finally {
      if (identical(_miniOverlay, overlay)) _removeMiniOverlay();
      if (_miniRequest == null) _systemPip = false;
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _miniRequest == null) {
        _unbindMiniWindow();
        if (!widget.window.isClosing) {
          setState(() => _miniPlayer = false);
          _syncFeaturedSurface();
          _syncDeviceOrientation();
        }
      }
    }
  }

  void _dismissMiniPlayer() {
    final restore = _miniPlayer || _miniRequest != null;
    final request = _miniRequest;
    if (request != null) _mobileLocation?.coordinator.release(request);
    if (_systemPip) PictureInPictureService.instance.stop();
    _shutdownMiniPlayer();
    _miniPlayer = false;
    _systemPip = false;
    if (restore) _syncFeaturedSurface();
    if (restore && widget.window.hasDesktopWindow) {
      final window = widget.window;
      // Navigation callbacks run before the owner decides whether to close the
      // detached view. Let that frame mark it closing before queuing a restore.
      unawaited(
        WidgetsBinding.instance.endOfFrame
            .then((_) => window.setMiniPlayer(false))
            .catchError((Object error, StackTrace stack) {
              FlutterError.reportError(
                FlutterErrorDetails(
                  exception: error,
                  stack: stack,
                  library: 'BiliSail mini player cleanup',
                ),
              );
            }),
      );
    }
  }

  bool _presentationActive() =>
      mounted &&
      _active &&
      !_locked.value &&
      _remote.value == null &&
      (_fullScreen
          ? _fullScreenRoute?.isCurrent == true && !_exitingFullScreen
          : _miniPlayer &&
                _miniOverlay != null &&
                (ModalRoute.isCurrentOf(context) ?? true));

  void _releaseFeaturedSurface(FeaturedPaging? paging) {
    if (paging == null) return;
    if (paging.presentationActive == _presentationActive) {
      paging.presentationActive = null;
    }
    scheduleMicrotask(() => paging.setSuspended(this, false));
  }

  void _syncFeaturedSurface() {
    final paging = _paging;
    if (paging == null) return;
    paging.presentationActive = _fullScreen || _miniPlayer
        ? _presentationActive
        : null;
    // Visibility can change while Flutter updates the workspace tree. Apply
    // the new owner before the next painted frame, outside the build stack.
    scheduleMicrotask(() {
      if (mounted && identical(paging, _paging)) {
        paging.setSuspended(
          this,
          _fullScreen || _miniPlayer || _remote.value != null,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => MiniPlayerActions(
    window: widget.window,
    onEnter: _requestMiniPlayer,
    label: _miniLabel,
    enabled: !_isFeatured || _television || widget.window.hasDesktopWindow,
    child: CommandTargetScope<Object>(
      scope: CommandScope.playback,
      active: _active,
      onCancel: _shortcuts.cancel,
      revision: () => _session.sourceGeneration,
      onNavigate: () {
        if (!_workspaceMini) _dismissMiniPlayer();
        _dismissFullScreen();
      },
      commands: {
        for (final action in _shortcuts.capabilities)
          action: (stroke) => _playerShortcut(action, stroke),
        ShortcutAction.toggleMiniPlayer: _toggleMiniPlayer,
        ShortcutAction.returnToBrowser: (stroke) {
          final navigation = _navigation.value;
          if (_locked.value ||
              stroke.phase != InputPhase.down ||
              navigation == null) {
            return CommandOutcome.noOp;
          }
          _navigateFromPlayer(navigation.onHome);
          return CommandOutcome.completed;
        },
        for (final action in [
          ShortcutAction.previousPlayback,
          ShortcutAction.nextPlayback,
        ])
          action: (stroke) {
            if (_locked.value ||
                stroke.phase != InputPhase.down ||
                _navigation.value?.onHistory?.call(
                      backwards: action == ShortcutAction.previousPlayback,
                    ) !=
                    true) {
              return CommandOutcome.noOp;
            }
            _dismissMiniPlayer();
            _dismissFullScreen();
            return CommandOutcome.completed;
          },
      },
      child: _miniPlayer && _systemPip && PictureInPictureService.instance.apple
          ? ColoredBox(
              color: Colors.black,
              child: Center(
                child: TextButton.icon(
                  icon: const Icon(Icons.open_in_full),
                  label: const Text('正在画中画播放 · 还原'),
                  onPressed: () {
                    if (_miniRequest case final request?) {
                      unawaited(_restoreMobile(request));
                    }
                  },
                ),
              ),
            )
          : _fullScreen || _miniPlayer
          ? const ColoredBox(color: Colors.black)
          : _castOrLocal(
              fullScreen: false,
              child: _PlayerView(
                onCast: _openCasting,
                session: _session,
                settings: _settings,
                controlsVisible: _controlsVisible,
                mobile: !widget.window.hasDesktopWindow,
                locked: _locked,
                onUnlock: _unlock,
                picture: _picture,
                shortcuts: _shortcuts,
                onToggleComments: widget.onToggleComments,
                danmakuComposerBuilder: widget.danmakuComposerBuilder == null
                    ? null
                    : _buildDanmakuComposer,
                danmakuOverlayBuilder: widget.danmakuOverlayBuilder,
                onFullScreen: _enterFullScreen,
                pageCommands: _pageCommands,
                navigation: _navigation,
                onNavigate: _navigateFromPlayer,
                fullScreen: false,
                active: _active && _surfaceReady,
              ),
            ),
    ),
  );

  // Overlay entries can outlive the widget configuration that opened them.
  WidgetBuilder? get _externalDanmakuBuilder =>
      widget.danmakuOverlayBuilder == null
      ? null
      : (context) =>
            widget.danmakuOverlayBuilder?.call(context) ??
            const SizedBox.shrink();

  Widget _buildDanmakuComposer(BuildContext context) {
    final generation = _session.sourceGeneration;
    final epoch = _session.sessionEpoch();
    return DanmakuComposerDraft(
      controller: _danmakuDraft,
      autofocus:
          context
              .findAncestorWidgetOfExactType<PlayerDanmakuDialog>()
              ?.autofocus ??
          false,
      clearSent: (text) {
        if (mounted &&
            _session.sourceGeneration == generation &&
            _session.sessionEpoch() == epoch &&
            _danmakuDraft.text.trim() == text) {
          _danmakuDraft.clear();
        }
      },
      child: Builder(
        builder: (context) =>
            widget.danmakuComposerBuilder?.call(context) ??
            const SizedBox.shrink(),
      ),
    );
  }

  void _navigateFromPlayer(VoidCallback action) {
    _shortcuts.cancel();
    _dismissMiniPlayer();
    final navigation = _navigation.value;
    if (_fullScreen &&
        navigation != null &&
        navigation.replacesWindowButtons &&
        action == navigation.onHome) {
      // Activating another AppKit tab during the native fullscreen transition
      // can change which window receives the exit. Wait for its owner first.
      if (_fullScreenRequest == null) return;
      final window = widget.window;
      final generation = _session.sourceGeneration;
      _dismissFullScreen();
      unawaited(
        _windowState.commands.then((_) {
          if (mounted &&
              _active &&
              widget.window == window &&
              _fullScreenRequest == null &&
              _session.sourceGeneration == generation &&
              _navigation.value?.replacesWindowButtons == true) {
            action();
          }
        }),
      );
      return;
    }
    _dismissFullScreen();
    action();
  }
}

class _PlayerView extends ConsumerStatefulWidget {
  const _PlayerView({
    this.directionOverride,
    this.visibleStatusBarPixels,
    required this.session,
    required this.onCast,
    required this.settings,
    required this.controlsVisible,
    required this.mobile,
    required this.locked,
    required this.onUnlock,
    required this.picture,
    required this.shortcuts,
    required this.onToggleComments,
    required this.onFullScreen,
    required this.fullScreen,
    required this.pageCommands,
    required this.navigation,
    required this.onNavigate,
    this.active = true,
    this.danmakuComposerBuilder,
    this.danmakuOverlayBuilder,
  });
  final PlaybackSession session;
  final ValueNotifier<FullScreenDirection>? directionOverride;
  final ValueListenable<double>? visibleStatusBarPixels;
  final Future<void> Function(BuildContext) onCast;
  final ValueListenable<AppSettings> settings;
  final bool mobile;
  final ValueNotifier<bool> controlsVisible, locked;
  final VoidCallback onUnlock;
  final PlayerPictureController picture;
  final PlaybackShortcutController shortcuts;
  final VoidCallback onToggleComments;
  final VoidCallback onFullScreen;
  final bool fullScreen;
  final ValueListenable<PlaybackPageCommands?> pageCommands;
  final ValueListenable<PlaybackNavigation?> navigation;
  final ValueChanged<VoidCallback> onNavigate;
  final bool active;
  final WidgetBuilder? danmakuComposerBuilder;
  final WidgetBuilder? danmakuOverlayBuilder;
  @override
  ConsumerState<_PlayerView> createState() => _PlayerViewState();
}

class _PlayerViewState extends ConsumerState<_PlayerView>
    with WidgetsBindingObserver {
  final _captureKey = GlobalKey();

  bool _unlockFocused = false;

  void _lock() {
    if (!widget.active || !widget.fullScreen || widget.locked.value) return;
    widget.shortcuts.cancel();
    _swipeSeekPreview.value = null;
    widget.locked.value = true;
  }

  void _onLockChanged() {
    _unlockFocused = false;
    _syncHighEnergyVisibility();
    _interaction.scheduleHide();
  }

  void _onLockedTap() {
    if (!widget.active || !widget.locked.value) return;
    widget.controlsVisible.value =
        _interaction.dynamicMode || !widget.controlsVisible.value;
    _interaction.scheduleHide();
  }

  void _onUnlockFocusChanged(bool focused) {
    if (!widget.locked.value) return;
    _unlockFocused = focused;
    if (focused) widget.controlsVisible.value = true;
    _interaction.scheduleHide();
  }

  VideoFrameExporter? get _exporter => switch (widget.session.engine) {
    VideoOutputSource(videoOutput: VideoFrameExporter output) => output,
    _ => null,
  };

  VoidCallback? _captureAction() {
    final saver = ref.read(playerScreenshotProvider);
    final output = _exporter;
    if (saver == null || output == null || !output.canExportFrame.value) {
      return null;
    }
    final session = widget.session;
    final generation = session.sourceGeneration;
    final epoch = session.sessionEpoch();
    bool valid() =>
        mounted &&
        widget.active &&
        !widget.locked.value &&
        session.sourceGeneration == generation &&
        session.sessionEpoch() == epoch &&
        identical(_exporter, output) &&
        !session.audioOnly &&
        !session.isResolving &&
        !session.isRecovering &&
        _swipeSeekPreview.value == null &&
        !session.snapshots.value.isSeeking &&
        session.error == null &&
        session.media != null;
    if (!valid()) return null;
    return () async {
      final result = await saver.capture(output, isCurrent: valid);
      if (!valid()) return;
      final message = switch (result) {
        ScreenshotResult.saved => '截图已保存到相册',
        ScreenshotResult.busy => '正在保存截图',
        ScreenshotResult.denied => '无法保存截图，请在系统设置中允许保存照片',
        ScreenshotResult.unavailable => '当前画面暂时无法截图',
        ScreenshotResult.failed => '截图保存失败，请稍后重试',
        ScreenshotResult.cancelled => null,
      };
      if (mounted && message != null) showAppNotice(context, message);
    };
  }

  VoidCallback? _menuCapture() =>
      widget.mobile && _captureKey.currentContext == null
      ? _captureAction()
      : null;

  Widget _rateFeedback(double rate) => IgnorePointer(
    key: const ValueKey('player-rate-hud'),
    child: Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('player-rate-feedback'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .7),
          borderRadius: BorderRadius.circular(6),
        ),
        child: DefaultTextStyle(
          style: const TextStyle(color: Colors.white, fontSize: 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.shortcuts.isHoldingRate
                    ? '长按倍速 ${rate}x'
                    : widget.shortcuts.isRateFixed
                    ? '固定倍速 ${rate}x'
                    : '播放速度 ${rate}x',
              ),
              if (widget.shortcuts.touchHoldHint case final hint?) Text(hint),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _mobileHeader(
    _HeaderConstraints space,
    List<Widget> leading,
    List<Widget> buttons,
    Widget? close,
    Widget more, {
    required bool smallWindow,
    required bool compact,
    required String? viewers,
    required bool completed,
    required bool social,
    required bool controls,
    required Widget Function(Widget) wrapInformation,
    required EdgeInsets padding,
    required Widget? rateFeedback,
  }) {
    final geometry = MobilePlayerLayout(
      size: Size(
        math.max(0, space.maxWidth - padding.horizontal),
        math.max(0, space.maxHeight - padding.vertical),
      ),
      availableHeight: math.max(
        0,
        space.maxHeight -
            padding.top -
            math.max(padding.bottom, space.barHeight),
      ),
      fullScreen: widget.fullScreen,
      subtitleTop: space.subtitleTop - padding.top,
      sponsorTop: space.sponsorTop - padding.top,
      smallWindow: smallWindow,
      social: social,
    );
    final editing =
        _composeExpanded ||
        _controlEditorFocused ||
        ModalRoute.isCurrentOf(context) == false;
    final capture = _captureAction();
    return SizedBox.expand(
      child: MobilePlayerControls(
        layout: geometry,
        insets: padding,
        systemStatusVisible: (widget.visibleStatusBarPixels?.value ?? 0) > 0,
        rateFeedback: rateFeedback,
        title: _mobileTitle(),
        editing: editing,
        viewers: smallWindow ? null : viewers,
        wrapInformation: wrapInformation,
        leading: leading,
        buttons: buttons,
        tools: (items) => _ScrollablePlayerTools(
          // Balance the scrollbar clearance so icons share the status row's center.
          padding: const EdgeInsets.symmetric(vertical: 4),
          children: items,
        ),
        trailing: [
          ?close,
          if (smallWindow ||
              (!compact && capture != null && !geometry.showCapture))
            more,
        ],
        onLock:
            editing ||
                completed ||
                widget.session.snapshots.value.phase == PlaybackPhase.ended
            ? null
            : _lock,
        onCapture: editing ? null : capture,
        captureKey: _captureKey,
        sidebar:
            !widget.fullScreen &&
            PlaybackInfoScope.maybeOf(context)?.hasEdgeToggle == true,
        active: controls && _appActive && !editing,
      ),
    );
  }

  String _mobileTitle() {
    final session = widget.session;
    final content = session.contentTitle?.trim() ?? '';
    final title = content.isNotEmpty
        ? content
        : session.detail?.summary.title.trim() ?? '';
    final part = session.part;
    if (content.isEmpty &&
        title.isNotEmpty &&
        part != null &&
        (session.detail?.parts.length ?? 0) > 1 &&
        part.title.trim().isNotEmpty &&
        part.title.trim() != title) {
      return '$title · P${part.page} ${part.title.trim()}';
    }
    return title;
  }

  bool _television = false;
  _ControlsLayout? _cachedControlsLayout;
  final _swipeSeekPreview = ValueNotifier<Duration?>(null);
  final FocusNode _focusNode = FocusNode(debugLabel: 'video player');
  final _featuredControlsOpacity = ValueNotifier(0.0);
  late final _featuredFade = Animation<double>.fromValueListenable(
    _featuredControlsOpacity,
  );
  final GlobalKey _playerBoundsKey = GlobalKey();
  late final _danmakuSurface = GlobalKey();
  int? _headerPointer;
  bool _composeExpanded = false;
  final GlobalKey _composerKey = GlobalKey();
  late final _interaction = PlayerControlsInteraction(
    visible: widget.controlsVisible,
    settings: widget.settings,
    session: widget.session,
    active: widget.active,
    locked: widget.locked,
    // Popup menus must stay mounted until their route returns a selection.
    keepOpen: () => _openControlsMenus > 0 || _controlEditorFocused,
    preventAutoHide: () => _television || _unlockFocused,
    onActivity: _scheduleCursorHide,
  );
  Timer? _cursorHideTimer;
  final _cursorHidden = ValueNotifier(false);
  ValueListenable<PointerEvent?>? _featuredMouseEvents;
  bool _multiplePictureTouches = false;
  bool _controlEditorFocused = false;
  int _openControlsMenus = 0;
  ModalRoute<void>? _composerDialogRoute;
  bool _composerDialogOpen = false;
  ModalRoute<void>? _toolsDialogRoute;
  bool _toolsDialogOpen = false;

  bool get _appActive => _interaction.appActive;
  bool get _appVisible => _interaction.appVisible;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettingsChanged);
    widget.session.addListener(_onSessionChanged);
    widget.controlsVisible.addListener(_syncHighEnergyVisibility);
    widget.locked.addListener(_onLockChanged);
    FocusManager.instance.addListener(_onControlsFocusChanged);
    WidgetsBinding.instance.addObserver(this);
    _interaction.scheduleHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncHighEnergyVisibility();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final television = TelevisionScope.active(context);
    if (_television != television) {
      _television = television;
      _interaction.scheduleHide();
    }
    final events = widget.fullScreen
        ? null
        : FeaturedPlayerMouseRegion.eventsOf(context);
    if (identical(events, _featuredMouseEvents)) return;
    _featuredMouseEvents?.removeListener(_onFeaturedMouseEvent);
    _featuredMouseEvents = events;
    events?.addListener(_onFeaturedMouseEvent);
  }

  void _onFeaturedMouseEvent() {
    if (!widget.active) return;
    switch (_featuredMouseEvents?.value) {
      case final PointerEnterEvent event:
        _interaction.onMouseEnter(event);
      case final PointerExitEvent event:
        _interaction.onMouseExit(event);
      case PointerHoverEvent():
        _interaction.onMouseActivity();
    }
  }

  void _syncHighEnergyVisibility() =>
      widget.session.setHighEnergySurfaceVisible(
        this,
        mounted &&
            widget.active &&
            !_television &&
            _appVisible &&
            !widget.locked.value &&
            widget.controlsVisible.value,
      );

  void _onSessionChanged() {
    _syncHighEnergyVisibility();
    if (!_interaction.syncSource()) return;
    _dismissComposerDialog();
    _dismissToolsDialog();
  }

  void _onControlsFocusChanged() {
    final context = FocusManager.instance.primaryFocus?.context;
    final editing =
        context?.findAncestorWidgetOfExactType<EditableText>() != null &&
        context?.findAncestorStateOfType<_PlayerViewState>() == this;
    if (_controlEditorFocused == editing) return;
    _controlEditorFocused = editing;
    if (widget.mobile && mounted) setState(() {});
    _interaction.scheduleHide();
  }

  void _onControlsMenuChanged(bool open, {bool reveal = true}) {
    if (!mounted) return;
    if (open) {
      _openControlsMenus++;
    } else if (_openControlsMenus > 0) {
      _openControlsMenus--;
    }
    if (open && reveal) widget.controlsVisible.value = true;
    _interaction.scheduleHide();
  }

  void _onSettingsChanged() {
    if (!widget.settings.value.playerShrinkVideo &&
        widget.picture.value.scale < 1) {
      widget.picture.reset();
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _PlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      if (!widget.active) {
        _dismissComposerDialog();
        _dismissToolsDialog();
      }
      _swipeSeekPreview.value = null;
      _syncHighEnergyVisibility();
      _interaction.setActive(widget.active);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.locked.value) {
      widget.controlsVisible.value = true;
    }
    if (mounted) setState(() {});
    _syncHighEnergyVisibility();
    _interaction.resetPointers();
  }

  @override
  void dispose() {
    _dismissComposerDialog();
    _dismissToolsDialog();
    _featuredMouseEvents?.removeListener(_onFeaturedMouseEvent);
    _interaction.dispose();
    _cursorHideTimer?.cancel();
    _cursorHidden.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    widget.session.removeListener(_onSessionChanged);
    widget.controlsVisible.removeListener(_syncHighEnergyVisibility);
    widget.locked.removeListener(_onLockChanged);
    widget.session.setHighEnergySurfaceVisible(this, false);
    FocusManager.instance.removeListener(_onControlsFocusChanged);
    widget.shortcuts.endTouchHold();
    _swipeSeekPreview.dispose();
    _featuredControlsOpacity.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _scheduleCursorHide() {
    if (!mounted) return;
    _cursorHideTimer?.cancel();
    _cursorHideTimer = null;
    _cursorHidden.value = false;
    if (!mounted ||
        !widget.fullScreen ||
        !widget.active ||
        !_appActive ||
        _interaction.interacting) {
      return;
    }
    // Click mode can keep controls hidden while the pointer is moving. Track
    // cursor idleness separately so movement restores it without opening UI.
    _cursorHideTimer = Timer(const Duration(milliseconds: 2500), () {
      _cursorHideTimer = null;
      if (mounted) _cursorHidden.value = true;
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    // The header and surface have both handled this down by now.
    _headerPointer = null;
    if (widget.locked.value) return;
    _scheduleCursorHide();
    _interaction.onPointerDown(event);
  }

  // Keep backend surface gestures out of this arena so a scale recognizer
  // cannot claim a swipe before our drags.
  Widget _tapTarget(
    VoidCallback tap, {
    VoidCallback? secondaryTap,
    VoidCallback? doubleTap,
  }) => GestureDetector(
    key: const ValueKey('player-surface-tap-target'),
    behavior: HitTestBehavior.opaque,
    onTap: tap,
    onSecondaryTap: secondaryTap,
    onDoubleTap: doubleTap ?? _onSurfaceDoubleTap,
  );

  bool get _danmakuInteractionActive =>
      widget.settings.value.danmakuInteractionEnabled &&
      widget.settings.value.danmakuEnabled &&
      widget.active &&
      _appActive &&
      !widget.locked.value &&
      !widget.session.audioOnly &&
      !widget.session.isCastingRemotely &&
      !widget.session.isResolving &&
      widget.session.error == null &&
      widget.session.media != null;

  bool get _canSelectDanmaku {
    final input = InputScope.of<Object>(context);
    return !_multiplePictureTouches &&
        _swipeSeekPreview.value == null &&
        input?.routes.modal != true &&
        (input?.dispatcher.barriers ?? 0) == 0;
  }

  void _onSurfaceTap() {
    if (widget.locked.value || !widget.active || _multiplePictureTouches) {
      return;
    }
    _focusNode.requestFocus();
    _interaction.onSurfaceTap(
      controlsOnly:
          widget.settings.value.playerDoubleTapAction ==
          PlayerDoubleTapAction.playPause,
    );
  }

  void _onSurfaceDoubleTap() {
    if (widget.locked.value ||
        !widget.active ||
        !_appActive ||
        _multiplePictureTouches) {
      return;
    }
    final input = InputScope.of<Object>(context);
    if (input?.routes.modal == true || (input?.dispatcher.barriers ?? 0) != 0) {
      return;
    }
    _focusNode.requestFocus();
    switch (widget.settings.value.playerDoubleTapAction) {
      case PlayerDoubleTapAction.playPause:
        unawaited(widget.session.togglePlaying());
      case PlayerDoubleTapAction.toggleFullscreen:
        _toggleFullScreen();
    }
  }

  void _onSurfacePointerSignal(PointerSignalEvent event) {
    if (widget.locked.value) return;
    if (!widget.active ||
        !_appActive ||
        event is! PointerScrollEvent ||
        event.kind != PointerDeviceKind.mouse ||
        !event.scrollDelta.dy.isFinite ||
        event.scrollDelta.dy == 0) {
      return;
    }
    final input = InputScope.of<Object>(context);
    if (input?.routes.modal == true || (input?.dispatcher.barriers ?? 0) != 0) {
      return;
    }
    if (context.getInheritedWidgetOfExactType<FeaturedPagingScope>() != null) {
      return;
    }
    // Claim only the picture's wheel event so enclosing pages do not scroll.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || !widget.active || !_appActive) return;
      final dy = event.scrollDelta.dy;
      // macOS can split one wheel movement into many precise pixel deltas.
      // Flutter maps a non-precise scroll line to 40 logical pixels there.
      // Keep fractional volume so splitting the distance cannot amplify it.
      final steps = defaultTargetPlatform == TargetPlatform.macOS
          ? dy / 40
          : dy.sign;
      unawaited(widget.shortcuts.adjustVolume(-5 * steps));
    });
  }

  Future<void> _openSettings(int tab) async {
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    try {
      await showPlayerSettings(
        context,
        tab: tab,
        session: widget.session,
        directionOverride: widget.directionOverride,
      );
    } finally {
      widget.shortcuts.cancel();
      _onControlsMenuChanged(false);
    }
  }

  void _dismissComposerDialog() {
    final route = _composerDialogRoute;
    _composerDialogRoute = null;
    if (route == null) return;
    // Deactivation/disposal can run during a build. Remove only our route once
    // the current tree update has finished, without popping a newer modal.
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _openComposerDialog(
    BuildContext context, {
    bool autofocus = false,
  }) async {
    final builder = widget.danmakuComposerBuilder;
    if (_composerDialogOpen || builder == null || !widget.active) return;
    _composerDialogOpen = true;
    final container = ProviderScope.containerOf(context);
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    try {
      await showAppDialog<void>(
        context: context,
        builder: (context) {
          _composerDialogRoute = ModalRoute.of<void>(context);
          return UncontrolledProviderScope(
            container: container,
            // Shortcuts open outside the dark controls used by the white-text composer.
            child: Theme(
              data: _playerControlsTheme(context),
              child: PlayerDanmakuDialog(
                autofocus: autofocus,
                composer: Builder(builder: builder),
              ),
            ),
          );
        },
      );
    } finally {
      _composerDialogRoute = null;
      _composerDialogOpen = false;
      widget.shortcuts.cancel();
      _onControlsMenuChanged(false);
    }
  }

  void _dismissToolsDialog() {
    final route = _toolsDialogRoute;
    _toolsDialogRoute = null;
    if (route == null) return;
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  Future<void> _openMoreDialog() {
    final capture = _menuCapture();
    final showInfo = PlaybackInfoScope.read(context)?.showInfo ?? true;
    return _openToolsDialog(
      (_, bounds) => PlayerMoreDialog(
        miniPlayerSettings: widget.navigation.value?.mobile == null
            ? null
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ValueListenableBuilder<AppSettings>(
                  valueListenable: widget.settings,
                  builder: (_, settings, _) => MobileMiniPlayerSettings(
                    settings: settings,
                    onUpdate: (change) async {
                      try {
                        await ref
                            .read(settingsControllerProvider.notifier)
                            .update(change);
                      } catch (_) {
                        if (mounted) showAppNotice(context, '设置保存失败，请重试');
                      }
                    },
                  ),
                ),
              ),
        onCapture: capture,
        session: widget.session,
        showInfo: showInfo,
        playerBounds: bounds,
        onSettings: _openSettings,
      ),
    );
  }

  Future<void> _openEpisodePicker() => _openToolsDialog(
    (context, bounds) => PlayerBoundsBuilder(
      playerBounds: bounds,
      builder: (context, rect) {
        if (!widget.fullScreen && _cachedControlsLayout?.compact == true) {
          _dismissToolsDialog();
          return const SizedBox.shrink();
        }
        if (rect == null || rect.isEmpty) return const SizedBox.shrink();
        return Stack(
          children: [
            Positioned.fromRect(
              rect: rect,
              child: Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: math.min(320.0, rect.width * .80),
                  height: rect.height,
                  child: Material(
                    key: const ValueKey('player-episode-picker'),
                    color: Theme.of(context).colorScheme.surface
                        .withValues(alpha: .96),
                    child: ValueListenableBuilder(
                      valueListenable: widget.pageCommands,
                      builder: (context, commands, _) {
                        final picker = commands?.episodePicker;
                        if (picker == null) {
                          _dismissToolsDialog();
                          return const SizedBox.shrink();
                        }
                        void close() => Navigator.of(context).pop();
                        return Column(
                          children: [
                            Row(
                              children: [
                                const Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    child: Text('选集'),
                                  ),
                                ),
                                IconButton(
                                  tooltip: '关闭选集',
                                  onPressed: close,
                                  icon: const Icon(Icons.close, size: 18),
                                ),
                              ],
                            ),
                            Expanded(child: picker(close)),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _openToolsDialog(
    Widget Function(BuildContext, ValueGetter<Rect?>) build,
  ) async {
    if (_toolsDialogOpen || !widget.active) return;
    _toolsDialogOpen = true;
    final container = ProviderScope.containerOf(context);
    widget.shortcuts.cancel();
    _onControlsMenuChanged(true);
    try {
      await showAppDialog<void>(
        context: context,
        barrierColor: Colors.transparent,
        useSafeArea: false,
        builder: (context) {
          _toolsDialogRoute = ModalRoute.of<void>(context);
          return UncontrolledProviderScope(
            container: container,
            child: Theme(
              data: _playerControlsTheme(context),
              child: Builder(
                builder: (themedContext) => build(themedContext, () {
                  final box = _playerBoundsKey.currentContext
                      ?.findRenderObject();
                  final overlay = Navigator.of(context).overlay?.context
                      .findRenderObject();
                  return box is RenderBox && box.hasSize && overlay != null
                      ? MatrixUtils.transformRect(
                          box.getTransformTo(overlay),
                          Offset.zero & box.size,
                        )
                      : null;
                }),
              ),
            ),
          );
        },
      );
    } finally {
      _toolsDialogRoute = null;
      _toolsDialogOpen = false;
      if (mounted) {
        widget.shortcuts.cancel();
        _onControlsMenuChanged(false);
      }
    }
  }

  Widget _controlsVisibility({
    required bool visible,
    required Widget child,
    bool retainDynamicPress = false,
    HitTestBehavior hitTestBehavior = HitTestBehavior.opaque,
    ValueNotifier<double>? featuredOpacity,
  }) => FadingPlayerControls(
    visible: visible,
    featuredOpacity: featuredOpacity,
    child: PlayerControlRegion(
      interaction: _interaction,
      trackPress: !_interaction.dynamicMode || retainDynamicPress,
      hitTestBehavior: hitTestBehavior,
      child: child,
    ),
  );

  void _toggleFullScreen() {
    if (widget.fullScreen) {
      _focusNode.unfocus(disposition: UnfocusDisposition.scope);
      FocusScope.of(context).unfocus(disposition: UnfocusDisposition.scope);
    }
    widget.onFullScreen();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      final inline =
          !widget.fullScreen &&
          FeaturedPagingScope.maybeOf(context)?.inlinePicture != null;
      return inline
          ? const SizedBox.expand()
          : const ColoredBox(color: Colors.black);
    }
    final view = _television
        ? _TelevisionPlayer(owner: this)
        : ListenableBuilder(
            listenable: Listenable.merge([
              widget.controlsVisible,
              _cursorHidden,
              widget.session,
            ]),
            builder: (context, child) => MouseRegion(
              cursor:
                  widget.fullScreen &&
                      _appActive &&
                      !widget.session.audioOnly &&
                      !widget.controlsVisible.value &&
                      _cursorHidden.value
                  ? SystemMouseCursors.none
                  : MouseCursor.defer,
              onEnter: _featuredMouseEvents == null
                  ? _interaction.onMouseEnter
                  : null,
              onHover: _featuredMouseEvents == null
                  ? (_) => _interaction.onMouseActivity()
                  : null,
              onExit: _featuredMouseEvents == null
                  ? _interaction.onMouseExit
                  : null,
              child: child,
            ),
            child: Listener(
              onPointerSignal: _onSurfacePointerSignal,
              onPointerDown: _onPointerDown,
              onPointerMove: _interaction.onPointerMove,
              onPointerUp: _interaction.onPointerEnd,
              onPointerCancel: _interaction.onPointerEnd,
              child: _buildPlayer(context),
            ),
          );
    final inlineView =
        widget.fullScreen ||
            context.getInheritedWidgetOfExactType<CollapsedPlaybackHeader>() ==
                null
        ? view
        : CollapsedPlaybackOverlay(
            onPlay: () => unawaited(widget.session.play()),
            onMore: _openMoreDialog,
            onNavigate: widget.onNavigate,
            child: view,
          );
    if (widget.danmakuComposerBuilder == null) return inlineView;
    return CommandTargetScope<Object>(
      scope: CommandScope.playback,
      commands: {
        ShortcutAction.composeDanmaku: (stroke) async {
          if (widget.locked.value || stroke.phase != InputPhase.down) {
            return CommandOutcome.noOp;
          }
          await _openComposerDialog(context, autofocus: true);
          return CommandOutcome.completed;
        },
      },
      child: inlineView,
    );
  }

  _ControlsLayout _controlsLayout(
    BuildContext context,
    PlaybackSnapshot snapshot,
    double width, {
    required bool hasInfoToggle,
    required bool hasOverlayToggle,
  }) {
    final session = widget.session;
    final media = session.media;
    final inputs = (
      width: width,
      durationLabel: formatPlaybackTime(snapshot.duration),
      qualityLabel:
          media != null && (session.isLive || media.qualities.length > 1)
          ? session.isLive
                ? liveQualityLabel(session, media)
                : media.qualityLabels[media.quality] ??
                      playbackQualityLabel(media.quality)
          : null,
      hasComposer: widget.danmakuComposerBuilder != null,
      hasInfoToggle: hasInfoToggle,
      hasOverlayToggle: hasOverlayToggle,
      hasSubtitles: session.subtitleTracks.isNotEmpty,
      hasVoices: session.voiceTracks.isNotEmpty,
      hasEpisodePicker: widget.pageCommands.value?.episodePicker != null,
      hasNextButton:
          !session.isLive && session.contentTarget is! OfflinePlaybackTarget,
      isLive: session.isLive,
      textStyle: DefaultTextStyle.of(context).style,
      boldText: MediaQuery.boldTextOf(context),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    // Position ticks and keyboard height changes do not change label widths.
    // Retain only the most recent measurement, including its typography.
    final cached = _cachedControlsLayout;
    if (cached != null && cached.inputs == inputs) return cached;
    return _cachedControlsLayout = _ControlsLayout(inputs);
  }

  Widget _buildPlayer(BuildContext context) {
    final session = widget.session;
    final featured = FeaturedPagingScope.maybeOf(context);
    final featuredPicture = FeaturedPictureScope.maybeOf(context);
    final overlay = featured?.videoOverlay?.call(_featuredControlsOpacity);
    // The independent overlay can open its menu with playback controls hidden.
    final videoOverlay = overlay == null
        ? null
        : PlayerControlRegion(
            interaction: _interaction,
            trackPress: false,
            // Only the painted cards consume input.
            hitTestBehavior: HitTestBehavior.deferToChild,
            child: PlayerControlsMenuScope(
              onChanged: (open) => _onControlsMenuChanged(open, reveal: false),
              child: overlay,
            ),
          );
    final usesSlotPicture = featured?.inlinePicture != null;
    final featuredNavigation = featured == null
        ? null
        : FeaturedNavigationScope.maybeOf(context);
    final restoreFeaturedBottomNavigation =
        featuredNavigation != null &&
            featuredNavigation.placement ==
                FeaturedNavigationPlacement.bottom &&
            !featuredNavigation.visible
        ? featuredNavigation.onToggle
        : null;
    final workspaceNavigationOverride = featured?.showWorkspaceNavigation;
    final onOpenDetails = featured?.onOpenDetails;
    final info = PlaybackInfoScope.maybeOf(context);
    final infoToggle = featuredNavigation != null
        ? const FeaturedNavigationToggle()
        : info != null
        ? const PlaybackSidebarToggle()
        : null;
    final overlayToggle = switch (featured) {
      FeaturedPagingScope(
        :final showVideoOverlays,
        onToggleVideoOverlays: final toggle?,
      ) =>
        MergeSemantics(
          child: Semantics(
            toggled: showVideoOverlays,
            child: IconButton(
              tooltip: showVideoOverlays ? '隐藏视频信息和互动按钮' : '显示视频信息和互动按钮',
              onPressed: toggle,
              icon: Icon(
                showVideoOverlays
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 20,
              ),
            ),
          ),
        ),
      _ => null,
    };
    return InputProtection(
      playerSurface: true,
      activationFocus: _focusNode,
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        includeSemantics: false,
        child: ListenableBuilder(
          listenable: _focusNode,
          builder: (context, _) => Semantics(
            container: true,
            explicitChildNodes: true,
            label: '视频播放器',
            focusable: _focusNode.canRequestFocus,
            onTap: _onSurfaceTap,
            focused: _focusNode.hasPrimaryFocus,
            onFocus: _focusNode.requestFocus,
            child: ListenableBuilder(
              listenable: Listenable.merge([
                session,
                widget.controlsVisible,
                widget.locked,
                ?widget.visibleStatusBarPixels,
                if (widget.mobile) ?_exporter?.canExportFrame,
                widget.shortcuts,
                widget.pageCommands,
              ]),
              builder: (context, _) => PlaybackSnapshotBuilder(
                snapshots: session.snapshots,
                select: (snapshot) => (
                  session.isLive,
                  snapshot.phase,
                  snapshot.duration,
                  snapshot.desiredPlaying,
                  snapshot.isBuffering,
                  snapshot.isSeeking,
                  snapshot.rate,
                  snapshot.volume,
                ),
                builder: (context, snapshot) {
                  final sourceGeneration = session.sourceGeneration;
                  final progress = featured == null
                      ? session.snapshots
                      : featuredDisplaySnapshots(session);
                  final settings = widget.settings.value;
                  final interactiveDanmaku =
                      _danmakuInteractionActive &&
                      !_television &&
                      !snapshot.isSeeking;
                  final reserveHighEnergy =
                      featured != null && settings.highEnergyProgressEnabled;
                  final completedOverlay =
                      widget.active &&
                          snapshot.phase == PlaybackPhase.ended &&
                          !session.isResolving &&
                          session.media != null &&
                          session.error == null
                      ? widget.pageCommands.value?.completedOverlay
                      : null;
                  if (session.audioOnly) {
                    return AudioPlaybackView(
                      key: _playerBoundsKey,
                      session: session,
                      snapshot: snapshot,
                      fullScreen: widget.fullScreen,
                      onFullScreen: _toggleFullScreen,
                      commands: widget.pageCommands.value,
                      completedOverlay: completedOverlay,
                      infoToggle: infoToggle,
                      overlayToggle: overlayToggle,
                      featuredOverlay: featured?.videoOverlay?.call(
                        const AlwaysStoppedAnimation(1.0),
                      ),
                      navigation: ValueListenableBuilder<PlaybackNavigation?>(
                        valueListenable: widget.navigation,
                        builder: (context, actions, _) {
                          final showNavigation =
                              actions != null &&
                              (workspaceNavigationOverride ??
                                  actions.showInPlayer);
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (restoreFeaturedBottomNavigation != null ||
                                  showNavigation ||
                                  (widget.fullScreen &&
                                      Theme.of(context).platform ==
                                          TargetPlatform.iOS))
                                PlaybackBackButton(
                                  onPressed:
                                      restoreFeaturedBottomNavigation ??
                                      (widget.fullScreen
                                          ? _toggleFullScreen
                                          : actions == null
                                          ? null
                                          : () => widget.onNavigate(
                                              actions.onBack,
                                            )),
                                ),
                              if (showNavigation)
                                IconButton(
                                  key: const ValueKey('player-home'),
                                  tooltip: '回到主页',
                                  onPressed: () =>
                                      widget.onNavigate(actions.onHome),
                                  icon: const Icon(Icons.home_outlined),
                                ),
                              if (actions?.onClose case final close?
                                  when !widget.fullScreen)
                                IconButton(
                                  tooltip: '关闭播放',
                                  onPressed: () => widget.onNavigate(close),
                                  icon: const Icon(Icons.close),
                                ),
                              if (onOpenDetails != null)
                                IconButton(
                                  tooltip: '进入视频详情',
                                  onPressed: () =>
                                      widget.onNavigate(onOpenDetails),
                                  icon: const Icon(Icons.article_outlined),
                                ),
                            ],
                          );
                        },
                      ),
                    );
                  }
                  final locked = widget.locked.value && widget.fullScreen;
                  final controls =
                      !locked &&
                      (widget.controlsVisible.value || session.error != null);
                  final followControls =
                      settings.featuredOverlayMode ==
                      FeaturedOverlayMode.followControls;
                  final mobile =
                      widget.mobile &&
                      WindowSizePolicy.isMobile(Theme.of(context).platform) &&
                      session.error == null &&
                      (widget.fullScreen ||
                          (CollapsedPlaybackHeader.maybeOf(context)
                                      ?.hiddenHeight ??
                                  0) ==
                              0);
                  final mobileFullScreen = mobile && widget.fullScreen;
                  final insets = mobileFullScreen
                      ? MediaQuery.paddingOf(context)
                      : EdgeInsets.zero;
                  // Keep the picture edge-to-edge. Inline players above
                  // details receive zero bottom padding from the page.
                  final bottomInset = widget.fullScreen
                      ? 0.0
                      : MediaQuery.paddingOf(context).bottom;
                  final rateFeedback =
                      !locked &&
                          (widget.shortcuts.rateFeedback ||
                              widget.shortcuts.isHoldingRate)
                      ? _rateFeedback(snapshot.rate)
                      : null;
                  // Only the mobile header knows whether the title needs its own row.
                  final rateInHeader = mobileFullScreen && controls;
                  return WidthLayoutBuilder(
                    builder: (context, width) {
                      final layout = _controlsLayout(
                        context,
                        progress.value,
                        width - 20,
                        hasInfoToggle: infoToggle != null,
                        hasOverlayToggle: overlayToggle != null,
                      );
                      final smallWindow = layout.compact && !widget.fullScreen;
                      // Make room for guidance in place of the disabled timeline.
                      final compactError =
                          smallWindow && session.hasVideoPlaybackError;
                      Widget restorePicture() => ValueListenableBuilder(
                        valueListenable: widget.picture,
                        builder: (context, value, _) =>
                            value == PlayerPictureController.identity
                            ? const SizedBox.shrink()
                            : FilledButton.tonal(
                                key: const ValueKey('player-restore-picture'),
                                onPressed: widget.picture.reset,
                                child: const Text('还原画面'),
                              ),
                      );

                      // A translucent decoration sees the down before the
                      // surface. A miss here must not become a playback tap.
                      Widget headerInfo(Widget child) => interactiveDanmaku
                          ? Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerDown: (event) =>
                                  _headerPointer = event.pointer,
                              child: IgnorePointer(child: child),
                            )
                          : child;

                      Widget header([
                        _HeaderConstraints? space,
                      ]) => _PlaybackViewers(
                        request: _appVisible ? _viewerRequest(session) : null,
                        builder: (viewers) => _controlsVisibility(
                          visible: controls,
                          hitTestBehavior: space != null
                              ? HitTestBehavior.deferToChild
                              : interactiveDanmaku
                              ? HitTestBehavior.translucent
                              : HitTestBehavior.opaque,
                          retainDynamicPress: true,
                          child: _PlayerTopBar(
                            wrapInformation: headerInfo,
                            mobileBuilder: space == null
                                ? null
                                : (leading, buttons, close, more) {
                                    return _mobileHeader(
                                      space,
                                      leading,
                                      buttons,
                                      close,
                                      more,
                                      smallWindow: smallWindow,
                                      compact: layout.compact,
                                      viewers: viewers,
                                      wrapInformation: headerInfo,
                                      completed: completedOverlay != null,
                                      social:
                                          videoOverlay != null &&
                                          (featured?.showVideoOverlays ?? true),
                                      controls: controls,
                                      padding: insets,
                                      rateFeedback: rateInHeader
                                          ? rateFeedback
                                          : null,
                                    );
                                  },
                            onCast: () => unawaited(widget.onCast(context)),
                            navigation: widget.navigation,
                            workspaceNavigationOverride:
                                workspaceNavigationOverride,
                            onRestoreFeaturedBottomNavigation:
                                restoreFeaturedBottomNavigation,
                            onOpenDetails: onOpenDetails,
                            smallWindow: smallWindow,
                            showSleepTimer: !layout.compact,
                            onMenuChanged: _onControlsMenuChanged,
                            onMore: _openMoreDialog,
                            fullScreen: widget.fullScreen,
                            onExitFullScreen: _toggleFullScreen,
                            onNavigate: widget.onNavigate,
                            viewers: smallWindow ? null : viewers,
                            session: session,
                            onSettings: _openSettings,
                          ),
                        ),
                      );

                      return ColoredBox(
                        key: _playerBoundsKey,
                        color: usesSlotPicture
                            ? Colors.transparent
                            : Colors.black,
                        child: VideoCompositionScope.of(context).compose(
                          context,
                          layers: [
                            if (widget.active && !usesSlotPicture)
                              PlayerPicture(
                                controller: widget.picture,
                                child: VideoSurface(
                                  key: featuredPicture?.surfaceKey(
                                    session.engine,
                                  ),
                                  engine: session.engine,
                                  enhancements: session.videoEnhancements,
                                  autoSwitchSystemHdr: session
                                      .autoSwitchSystemHdr(
                                        fullScreen: widget.fullScreen,
                                      ),
                                  keepScreenOn: true,
                                ),
                              ),
                            ?featuredPicture?.preview,
                            if (widget.active)
                              PlayerDanmakuOverlay(
                                surfaceKey: settings.danmakuInteractionEnabled
                                    ? _danmakuSurface
                                    : null,
                                session: session,
                                settings: settings,
                                phase: snapshot.phase,
                                overlayBuilder: widget.danmakuOverlayBuilder,
                              ),
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: PlayerPictureControls(
                                  controller: widget.picture,
                                  enabled:
                                      !locked &&
                                      widget.active &&
                                      !session.isResolving &&
                                      session.media != null &&
                                      session.error == null,
                                  sourceGeneration: sourceGeneration,
                                  isCurrent: () =>
                                      !widget.locked.value &&
                                      widget.active &&
                                      session.sourceGeneration ==
                                          sourceGeneration &&
                                      !session.isResolving &&
                                      !session.audioOnly &&
                                      session.error == null,
                                  allowShrink: settings.playerShrinkVideo,
                                  onTouchSequence: () =>
                                      _multiplePictureTouches = false,
                                  onMultipleTouches: () {
                                    _multiplePictureTouches = true;
                                    widget.shortcuts.endTouchHold();
                                  },
                                  child: PlayerSeekControls(
                                    enabled:
                                        !locked &&
                                        widget.active &&
                                        !session.isLive &&
                                        !session.isResolving &&
                                        session.media != null &&
                                        session.error == null &&
                                        snapshot.phase !=
                                            PlaybackPhase.opening &&
                                        snapshot.phase != PlaybackPhase.idle,
                                    sourceGeneration: sourceGeneration,
                                    position: () => session.commandPosition,
                                    duration: snapshot.duration,
                                    preview: _swipeSeekPreview,
                                    storyboard: session.storyboard,
                                    onPreviewRequest: () {
                                      if (session.sourceGeneration ==
                                          sourceGeneration) {
                                        unawaited(session.ensureStoryboard());
                                      }
                                    },
                                    onSeek: (position) async {
                                      // A source may change before the next UI frame.
                                      if (!widget.locked.value &&
                                          widget.active &&
                                          _appActive &&
                                          session.sourceGeneration ==
                                              sourceGeneration &&
                                          !session.isResolving &&
                                          !session.isLive &&
                                          session.media != null &&
                                          session.error == null) {
                                        await session.seek(position);
                                      }
                                    },
                                    child: PlayerSwipeControls(
                                      locked: locked,
                                      enabled:
                                          settings.fullscreenSwipeControls &&
                                          widget.active,
                                      yieldVerticalDrag:
                                          !widget.fullScreen &&
                                          featured != null,
                                      sourceGeneration: sourceGeneration,
                                      volumeTarget: settings.swipeVolumeTarget,
                                      volume: snapshot.volume,
                                      setVolume: session.setVolume,
                                      fullScreen: widget.fullScreen,
                                      reverseFullScreenGesture: settings
                                          .playerFullscreenGestureReverse,
                                      onFullScreen:
                                          widget.active &&
                                              settings.playerFullscreenGesture
                                          ? () {
                                              if (_appActive &&
                                                  session.sourceGeneration ==
                                                      sourceGeneration &&
                                                  !_multiplePictureTouches) {
                                                _toggleFullScreen();
                                              }
                                            }
                                          : null,
                                      child: RawGestureDetector(
                                        // The recognizer's deadline is fixed at creation.
                                        key: ValueKey(
                                          settings.shortcuts.holdDelayMs,
                                        ),
                                        behavior: HitTestBehavior.translucent,
                                        excludeFromSemantics: true,
                                        gestures: {
                                          if (!locked && !session.isLive)
                                            LongPressGestureRecognizer:
                                                GestureRecognizerFactoryWithHandlers<
                                                  LongPressGestureRecognizer
                                                >(
                                                  () =>
                                                      LongPressGestureRecognizer(
                                                        duration: Duration(
                                                          milliseconds: settings
                                                              .shortcuts
                                                              .holdDelayMs,
                                                        ),
                                                        supportedDevices: {
                                                          PointerDeviceKind
                                                              .touch,
                                                        },
                                                      ),
                                                  (recognizer) {
                                                    recognizer
                                                        .onLongPressDown = (_) {
                                                      if (!_multiplePictureTouches) {
                                                        widget.shortcuts
                                                            .prepareTouchHold();
                                                      }
                                                    };
                                                    recognizer
                                                        .onLongPressStart = (_) {
                                                      if (!_multiplePictureTouches) {
                                                        widget.shortcuts
                                                            .beginTouchHold();
                                                      }
                                                    };
                                                    recognizer
                                                            .onLongPressMoveUpdate =
                                                        (details) => widget
                                                            .shortcuts
                                                            .moveTouchHold(
                                                              dx: details
                                                                  .offsetFromOrigin
                                                                  .dx,
                                                              dy: details
                                                                  .offsetFromOrigin
                                                                  .dy,
                                                            );
                                                    recognizer.onLongPressEnd =
                                                        (_) => widget.shortcuts
                                                            .endTouchHold();
                                                    recognizer
                                                            .onLongPressCancel =
                                                        widget
                                                            .shortcuts
                                                            .endTouchHold;
                                                  },
                                                ),
                                        },
                                        child: interactiveDanmaku
                                            ? _DanmakuGestureSurface(
                                                key: ValueKey((
                                                  session,
                                                  sourceGeneration,
                                                  session.sessionEpoch(),
                                                )),
                                                owner: this,
                                                session: session,
                                              )
                                            : _tapTarget(_onSurfaceTap),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (controls && featured == null)
                              Positioned(
                                bottom: smallWindow ? 56 : 96,
                                left: 0,
                                right: 0,
                                child: Center(child: restorePicture()),
                              ),
                            if (rateFeedback != null && !rateInHeader)
                              Positioned(
                                left: insets.left + 16,
                                top: insets.top + (controls ? 52 : 16),
                                child: rateFeedback,
                              ),
                            if (!smallWindow &&
                                layout.compact &&
                                session.isLive &&
                                !_composeExpanded &&
                                session.error == null &&
                                !session.isResolving &&
                                snapshot.phase != PlaybackPhase.opening)
                              Center(
                                key: const ValueKey(
                                  'player-control-actions-layer',
                                ),
                                child: _controlsVisibility(
                                  visible: controls,
                                  child: Row(
                                    key: const ValueKey(
                                      'compact-playback-actions',
                                    ),
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _PlayButton(
                                        session: session,
                                        snapshot: snapshot,
                                        onFocus: _focusNode.requestFocus,
                                        prominent: true,
                                        shortcuts:
                                            widget.settings.value.shortcuts,
                                      ),
                                      _LiveReloadButton(
                                        session: session,
                                        onFocus: _focusNode.requestFocus,
                                        prominent: true,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            if (!mobile)
                              Positioned(
                                key: const ValueKey(
                                  'player-control-title-layer',
                                ),
                                left: 0,
                                right: 0,
                                top: 0,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    header(),
                                    if (session.error case final String error)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        color: Colors.black87,
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.error_outline,
                                              color: Colors.white70,
                                              size: 20,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: _PlaybackErrorMessage(
                                                error,
                                                session,
                                                compact: compactError,
                                              ),
                                            ),
                                            PopupMenuButton<String>(
                                              tooltip: '播放错误选项',
                                              icon: const Icon(
                                                Icons.more_vert,
                                                color: Colors.white,
                                              ),
                                              onSelected: (action) {
                                                if (action == 'reload') {
                                                  unawaited(session.retry());
                                                } else {
                                                  widget.onFullScreen();
                                                }
                                              },
                                              itemBuilder: (_) => [
                                                const PopupMenuItem(
                                                  value: 'reload',
                                                  child: Text('重新加载'),
                                                ),
                                                if (widget.fullScreen)
                                                  const PopupMenuItem(
                                                    value: 'exitFullScreen',
                                                    child: Text('退出全屏'),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (session.error == null &&
                                !identical(progress, session.snapshots))
                              PlaybackSnapshotBuilder(
                                snapshots: progress,
                                select: (s) =>
                                    (s.phase, s.desiredPlaying, s.isBuffering),
                                builder: (_, incoming) =>
                                    PlayerLoadingIndicator(
                                      key: ValueKey(sourceGeneration),
                                      deferPreparation: true,
                                      preparing:
                                          incoming.phase ==
                                          PlaybackPhase.opening,
                                      recovering: session.isRecovering,
                                      buffering:
                                          incoming.desiredPlaying &&
                                          (incoming.isBuffering ||
                                              incoming.phase ==
                                                  PlaybackPhase.buffering),
                                    ),
                              )
                            else if (session.error == null)
                              PlayerLoadingIndicator(
                                deferPreparation: featured != null,
                                key: ValueKey((
                                  session.sourceGeneration,
                                  snapshot.generation,
                                )),
                                preparing:
                                    snapshot.phase == PlaybackPhase.opening ||
                                    (session.isResolving &&
                                        (featured == null ||
                                            snapshot.phase !=
                                                PlaybackPhase.playing)),
                                recovering: session.isRecovering,
                                buffering:
                                    snapshot.desiredPlaying &&
                                    snapshot.phase != PlaybackPhase.ended &&
                                    snapshot.isBuffering,
                              ),
                            if (!locked &&
                                (session.audioNotice != null ||
                                    session.roomOffline))
                              Positioned(
                                left: 8,
                                right: 8,
                                top: controls ? 44 : 8,
                                child: Center(
                                  child: PlaybackAudioNotice(session: session),
                                ),
                              ),
                            if (!locked &&
                                !controls &&
                                settings.showCollapsedProgress &&
                                !session.isLive)
                              PlaybackSnapshotBuilder(
                                snapshots: progress,
                                select: (snapshot) => (
                                  snapshot._displayedProgressPosition,
                                  snapshot.duration,
                                  snapshot.buffered,
                                ),
                                builder: (context, snapshot) {
                                  if (snapshot.duration.inMilliseconds <= 0) {
                                    return const SizedBox.shrink();
                                  }
                                  return Positioned(
                                    left: 0,
                                    right: 0,
                                    bottom: bottomInset,
                                    child: RepaintBoundary(
                                      child: IgnorePointer(
                                        child: CustomPaint(
                                          foregroundPainter:
                                              ChapterBoundaryPainter(
                                                chapters: session.chapters,
                                                duration: snapshot.duration,
                                                textDirection:
                                                    Directionality.of(context),
                                              ),
                                          child: SizedBox(
                                            height: 2,
                                            child: Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                LinearProgressIndicator(
                                                  key: const ValueKey(
                                                    'player-collapsed-buffer',
                                                  ),
                                                  minHeight: 2,
                                                  borderRadius:
                                                      BorderRadius.zero,
                                                  value:
                                                      (snapshot
                                                                  .buffered
                                                                  .inMilliseconds /
                                                              snapshot
                                                                  .duration
                                                                  .inMilliseconds)
                                                          .clamp(0, 1),
                                                  color: Colors.white38,
                                                  backgroundColor:
                                                      Colors.white24,
                                                ),
                                                ValueListenableBuilder<
                                                  Duration?
                                                >(
                                                  valueListenable:
                                                      _swipeSeekPreview,
                                                  builder: (context, preview, _) =>
                                                      LinearProgressIndicator(
                                                        key: const ValueKey(
                                                          'player-collapsed-progress',
                                                        ),
                                                        minHeight: 2,
                                                        borderRadius:
                                                            BorderRadius.zero,
                                                        value:
                                                            ((preview ??
                                                                            snapshot._displayedProgressPosition)
                                                                        .inMilliseconds /
                                                                    snapshot
                                                                        .duration
                                                                        .inMilliseconds)
                                                                .clamp(0, 1),
                                                        color: const Color(
                                                          0xffdf6589,
                                                        ),
                                                        backgroundColor:
                                                            Colors.transparent,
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
                            Positioned.fill(
                              bottom: bottomInset,
                              child: _BottomPlayerLayers(
                                controlsVisible: controls && widget.active,
                                subtitleBottomPadding:
                                    settings.subtitleBottomPadding,
                                sponsorBlockBottomPadding:
                                    settings.sponsorBlockBottomPadding,
                                children: [
                                  if (mobile && !locked)
                                    LayoutId(
                                      key: const ValueKey(
                                        'player-control-title-layer',
                                      ),
                                      id: _BottomPlayerSlot.header,
                                      child: LayoutBuilder(
                                        builder: (_, space) =>
                                            header(space as _HeaderConstraints),
                                      ),
                                    ),
                                  if (!locked)
                                    LayoutId(
                                      id: _BottomPlayerSlot.sponsor,
                                      child: PlaybackSnapshotBuilder(
                                        snapshots: session.snapshots,
                                        select: (_) => session.currentSponsor,
                                        builder: (context, _) {
                                          final segment =
                                              session.currentSponsor;
                                          if (segment == null) {
                                            return const SizedBox.shrink();
                                          }
                                          final label =
                                              '跳过${sponsorCategoryLabel(segment.category)}';
                                          return Tooltip(
                                            message: shortcutHint(
                                              settings.shortcuts,
                                              ShortcutAction.skipSegment,
                                              label,
                                            ),
                                            child: FilledButton.icon(
                                              key: const ValueKey(
                                                'player-sponsor-skip',
                                              ),
                                              style: FilledButton.styleFrom(
                                                visualDensity:
                                                    VisualDensity.compact,
                                                minimumSize: const Size(0, 32),
                                              ),
                                              onPressed: () => unawaited(
                                                session.skipSponsor(segment),
                                              ),
                                              icon: const Icon(
                                                Icons.fast_forward,
                                                size: 18,
                                              ),
                                              label: Text(label),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  PlaybackSnapshotBuilder(
                                    snapshots: session.snapshots,
                                    select: (snapshot) =>
                                        session.subtitleAt(snapshot.position),
                                    builder: (context, snapshot) {
                                      final cue = session.subtitleAt(
                                        snapshot.position,
                                      );
                                      if (cue == null) {
                                        return LayoutId(
                                          id: _BottomPlayerSlot.subtitle,
                                          child: const SizedBox.shrink(),
                                        );
                                      }
                                      return LayoutId(
                                        id: _BottomPlayerSlot.subtitle,
                                        child: IgnorePointer(
                                          child: Center(
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 4,
                                                  ),
                                              color: Colors.black.withValues(
                                                alpha: settings
                                                    .subtitleBackgroundOpacity,
                                              ),
                                              child: Text(
                                                cue.text,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  inherit:
                                                      settings.subtitleFont ==
                                                      SubtitleFontPreference
                                                          .interface,
                                                  fontFamily: settings
                                                      .subtitleFontFamily,
                                                  color: Colors.white,
                                                  fontSize:
                                                      22 *
                                                      settings
                                                          .subtitleFontScale,
                                                  shadows: [
                                                    const Shadow(
                                                      color: Colors.black,
                                                      blurRadius: 4,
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
                                  if (session.subtitleLoading ||
                                      session.subtitleMessage != null)
                                    LayoutId(
                                      id: _BottomPlayerSlot.subtitleMessage,
                                      child: IgnorePointer(
                                        child: Center(
                                          child: Text(
                                            session.subtitleLoading
                                                ? '字幕加载中…'
                                                : session.subtitleMessage!,
                                            textAlign: TextAlign.center,
                                            maxLines: 2,
                                            style: const TextStyle(
                                              color: Colors.white70,
                                              fontSize: 12,
                                              shadows: [
                                                Shadow(
                                                  color: Colors.black,
                                                  blurRadius: 4,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (widget.active && !locked)
                                    LayoutId(
                                      key: const ValueKey(
                                        'player-control-bar-layer',
                                      ),
                                      id: _BottomPlayerSlot.controls,
                                      child: _controlsVisibility(
                                        visible: controls,
                                        featuredOpacity: featured == null
                                            ? null
                                            : _featuredControlsOpacity,
                                        retainDynamicPress: true,
                                        child: Theme(
                                          data: _playerControlsTheme(context),
                                          child: Container(
                                            key: const ValueKey(
                                              'player-controls',
                                            ),
                                            padding: const EdgeInsets.only(
                                              top: 12,
                                              bottom: 6,
                                            ),
                                            decoration: const BoxDecoration(
                                              gradient: LinearGradient(
                                                begin: Alignment.topCenter,
                                                end: Alignment.bottomCenter,
                                                colors: [
                                                  Colors.transparent,
                                                  Color(0xe6000000),
                                                ],
                                              ),
                                            ),
                                            child: Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (!smallWindow &&
                                                    session.auxiliaryMessage !=
                                                        null)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 10,
                                                        ),
                                                    child: Text(
                                                      session.auxiliaryMessage!,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white70,
                                                        fontSize: 11,
                                                      ),
                                                    ),
                                                  ),
                                                if (!session.isLive &&
                                                    !compactError)
                                                  ValueListenableBuilder(
                                                    valueListenable:
                                                        session.highEnergy,
                                                    builder: (context, trend, _) => SizedBox(
                                                      width: double.infinity,
                                                      height:
                                                          PlaybackTimelineBar.heightFor(
                                                            width: width,
                                                            duration: progress
                                                                .value
                                                                .duration,
                                                            chapters: session
                                                                .chapters,
                                                            trend: trend,
                                                            reserveHighEnergy:
                                                                reserveHighEnergy,
                                                          ),
                                                      child: PlaybackSnapshotBuilder(
                                                        enabled:
                                                            controls ||
                                                            featured == null,
                                                        snapshots: progress,
                                                        select: (snapshot) => (
                                                          snapshot
                                                              ._displayedProgressPosition,
                                                          snapshot.duration,
                                                          snapshot.buffered,
                                                        ),
                                                        builder: (context, snapshot) => ValueListenableBuilder<Duration?>(
                                                          valueListenable:
                                                              _swipeSeekPreview,
                                                          builder: (context, preview, _) => PlaybackTimelineBar(
                                                            key: ValueKey(
                                                              session
                                                                  .sourceGeneration,
                                                            ),
                                                            playerBoundsKey:
                                                                _playerBoundsKey,
                                                            position:
                                                                preview ??
                                                                snapshot
                                                                    ._displayedProgressPosition,
                                                            duration: snapshot
                                                                .duration,
                                                            buffered: snapshot
                                                                .buffered,
                                                            chapters: session
                                                                .chapters,
                                                            highEnergy: session
                                                                .highEnergy,
                                                            storyboard: session
                                                                .storyboard,
                                                            storyboardLoading:
                                                                session
                                                                    .storyboardLoading,
                                                            storyboardMessage:
                                                                session
                                                                    .storyboardMessage,
                                                            sourceGeneration:
                                                                session
                                                                    .sourceGeneration,
                                                            onPreviewRequest:
                                                                () => unawaited(
                                                                  session
                                                                      .ensureStoryboard(),
                                                                ),
                                                            onSeek: (position) async {
                                                              if (!widget
                                                                      .locked
                                                                      .value &&
                                                                  widget
                                                                      .active &&
                                                                  _appActive &&
                                                                  session.sourceGeneration ==
                                                                      sourceGeneration &&
                                                                  !session
                                                                      .isResolving &&
                                                                  session.media !=
                                                                      null &&
                                                                  session.error ==
                                                                      null) {
                                                                await session
                                                                    .seek(
                                                                      position,
                                                                    );
                                                              }
                                                            },
                                                            onMenuChanged:
                                                                _onControlsMenuChanged,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                      ),
                                                  child: _ControlBar(
                                                    progress: progress,
                                                    menuCapture: mobile
                                                        ? _menuCapture
                                                        : null,
                                                    trackTime:
                                                        controls ||
                                                        featured == null,
                                                    layout: layout,
                                                    infoToggle: infoToggle,
                                                    overlayToggle:
                                                        overlayToggle,
                                                    composerKey: _composerKey,
                                                    composeExpanded:
                                                        _composeExpanded,
                                                    onToggleComposer: () =>
                                                        setState(
                                                          () => _composeExpanded =
                                                              !_composeExpanded,
                                                        ),
                                                    onOpenComposer:
                                                        _openComposerDialog,
                                                    session: session,
                                                    settings: settings,
                                                    snapshot: snapshot,
                                                    onOpenEpisodes:
                                                        _openEpisodePicker,
                                                    pageCommands: widget
                                                        .pageCommands
                                                        .value,
                                                    onToggleComments:
                                                        widget.onToggleComments,
                                                    danmakuComposerBuilder: widget
                                                        .danmakuComposerBuilder,
                                                    onFullScreen:
                                                        _toggleFullScreen,
                                                    fullScreen:
                                                        widget.fullScreen,
                                                    onFocus:
                                                        _focusNode.requestFocus,
                                                    onSettings: _openSettings,
                                                    onMenuChanged:
                                                        _onControlsMenuChanged,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (videoOverlay != null && !locked)
                                    LayoutId(
                                      id: _BottomPlayerSlot.featuredOverlay,
                                      child: followControls
                                          ? FadingPlayerControls.transition(
                                              visible: controls,
                                              opacity: _featuredFade,
                                              child: videoOverlay,
                                            )
                                          : videoOverlay,
                                    ),
                                  // Paint and hit-test above the featured cards.
                                  if (controls && featured != null)
                                    LayoutId(
                                      id: _BottomPlayerSlot.restorePicture,
                                      child: restorePicture(),
                                    ),
                                ],
                              ),
                            ),
                            ?completedOverlay,
                            ?info?.buildEdgeToggle(
                              wrap: (button) => _controlsVisibility(
                                visible: controls,
                                retainDynamicPress: true,
                                child: button,
                              ),
                            ),
                            if (locked)
                              Positioned.fill(
                                child: BlockSemantics(
                                  child: PlayerUnlockLayer(
                                    onUnlock: widget.onUnlock,
                                    onSurfaceTap: _onLockedTap,
                                    onAccessibilityFocusChanged:
                                        _onUnlockFocusChanged,
                                    buttonVisibility: (button) =>
                                        _controlsVisibility(
                                          visible: widget.controlsVisible.value,
                                          retainDynamicPress: true,
                                          child: button,
                                        ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaybackErrorMessage extends StatelessWidget {
  const _PlaybackErrorMessage(
    this.message,
    this.session, {
    this.tv = false,
    this.compact = false,
  });

  final String message;
  final PlaybackSession session;
  final bool tv;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final alignment = tv ? TextAlign.center : TextAlign.start;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: tv
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          message,
          textAlign: alignment,
          maxLines: tv ? 3 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: compact ? 13 : null,
            height: compact ? 1.2 : null,
          ),
        ),
        if (session.hasVideoPlaybackError)
          Text(
            session.contentTarget is OfflinePlaybackTarget
                ? '可在「设置 → 画质与声音」切换视频输出方式'
                : '可在「设置 → 画质与声音」切换视频编码或视频输出方式',
            textAlign: alignment,
            style: TextStyle(
              color: Colors.white70,
              fontSize: tv ? 16 : 12,
              height: 1.2,
            ),
          ),
      ],
    );
    return compact
        ? MediaQuery.withClampedTextScaling(maxScaleFactor: 1.1, child: content)
        : content;
  }
}

enum _BottomPlayerSlot {
  header,
  controls,
  subtitle,
  subtitleMessage,
  sponsor,
  featuredOverlay,
  restorePicture,
}

// Progress, subtitle layout and control fades change independently of video.
// Keep their paint invalidations inside this layer even when a cue changes size.
class _BottomPlayerLayers extends StatelessWidget {
  const _BottomPlayerLayers({
    required this.controlsVisible,
    required this.subtitleBottomPadding,
    required this.sponsorBlockBottomPadding,
    required this.children,
  });

  final bool controlsVisible;
  final double subtitleBottomPadding;
  final double sponsorBlockBottomPadding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomMultiChildLayout(
      delegate: _BottomPlayerLayout(
        controlsVisible: controlsVisible,
        subtitleBottomPadding: subtitleBottomPadding,
        sponsorBlockBottomPadding: sponsorBlockBottomPadding,
      ),
      children: children,
    ),
  );
}

// The toolbar, subtitles and skip button can all change size independently.
// Pass their measured edges to the mobile header during this layout pass.
final class _HeaderConstraints extends BoxConstraints {
  _HeaderConstraints(
    super.size,
    this.barHeight,
    this.subtitleTop,
    this.sponsorTop,
  ) : super.tight();
  final double barHeight, subtitleTop, sponsorTop;
  @override
  bool operator ==(Object other) =>
      other is _HeaderConstraints &&
      super == other &&
      barHeight == other.barHeight &&
      subtitleTop == other.subtitleTop &&
      sponsorTop == other.sponsorTop;
  @override
  int get hashCode =>
      Object.hash(super.hashCode, barHeight, subtitleTop, sponsorTop);
}

class _BottomPlayerLayout extends MultiChildLayoutDelegate {
  _BottomPlayerLayout({
    required this.controlsVisible,
    required this.subtitleBottomPadding,
    required this.sponsorBlockBottomPadding,
  });

  final bool controlsVisible;
  final double subtitleBottomPadding;
  final double sponsorBlockBottomPadding;

  @override
  void performLayout(Size size) {
    var controlsHeight = 0.0;
    if (hasChild(_BottomPlayerSlot.controls)) {
      controlsHeight = layoutChild(
        _BottomPlayerSlot.controls,
        BoxConstraints.tightFor(width: size.width),
      ).height;
      positionChild(
        _BottomPlayerSlot.controls,
        Offset(0, size.height - controlsHeight),
      );
    }
    var subtitleTop = size.height;
    var sponsorTop = size.height;
    if (hasChild(_BottomPlayerSlot.featuredOverlay)) {
      layoutChild(
        _BottomPlayerSlot.featuredOverlay,
        featuredOverlayConstraints(size, controlsHeight),
      );
      positionChild(_BottomPlayerSlot.featuredOverlay, Offset.zero);
    }
    if (hasChild(_BottomPlayerSlot.restorePicture)) {
      final button = layoutChild(
        _BottomPlayerSlot.restorePicture,
        BoxConstraints.loose(size),
      );
      positionChild(
        _BottomPlayerSlot.restorePicture,
        Offset(
          (size.width - button.width) / 2,
          math.max(0, size.height - controlsHeight - 8 - button.height),
        ),
      );
    }
    // The setting measures from the player edge. Lift only when needed to
    // clear the actual bar, including wrapped time and the expanded editor.
    final bottom = controlsVisible && controlsHeight + 8 > subtitleBottomPadding
        ? controlsHeight + 8
        : subtitleBottomPadding;
    for (final slot in [
      _BottomPlayerSlot.subtitle,
      _BottomPlayerSlot.subtitleMessage,
    ]) {
      if (!hasChild(slot)) continue;
      final childSize = layoutChild(
        slot,
        BoxConstraints.tightFor(width: (size.width - 40).clamp(0, size.width)),
      );
      final top = (size.height - bottom - childSize.height).clamp(
        0.0,
        size.height,
      );
      if (childSize.height > 0) subtitleTop = math.min(subtitleTop, top);
      positionChild(slot, Offset(20, top));
    }
    if (hasChild(_BottomPlayerSlot.sponsor)) {
      final childSize = layoutChild(
        _BottomPlayerSlot.sponsor,
        BoxConstraints.loose(
          Size((size.width - 32).clamp(0, size.width), size.height),
        ),
      );
      final bottom =
          controlsVisible && controlsHeight + 8 > sponsorBlockBottomPadding
          ? controlsHeight + 8
          : sponsorBlockBottomPadding;
      final top = (size.height - bottom - childSize.height).clamp(
        0.0,
        size.height,
      );
      if (!childSize.isEmpty) sponsorTop = top;
      positionChild(
        _BottomPlayerSlot.sponsor,
        Offset((size.width - 16 - childSize.width).clamp(0, size.width), top),
      );
    }
    if (hasChild(_BottomPlayerSlot.header)) {
      layoutChild(
        _BottomPlayerSlot.header,
        _HeaderConstraints(size, controlsHeight, subtitleTop, sponsorTop),
      );
      positionChild(_BottomPlayerSlot.header, Offset.zero);
    }
  }

  @override
  bool shouldRelayout(_BottomPlayerLayout oldDelegate) =>
      controlsVisible != oldDelegate.controlsVisible ||
      subtitleBottomPadding != oldDelegate.subtitleBottomPadding ||
      sponsorBlockBottomPadding != oldDelegate.sponsorBlockBottomPadding;
}

const _playerTimeStyle = TextStyle(color: Colors.white70, fontSize: 11);

class _ControlBar extends StatelessWidget {
  final VoidCallback? Function()? menuCapture;
  const _ControlBar({
    this.menuCapture,
    required this.progress,
    required this.trackTime,
    required this.layout,
    required this.composerKey,
    required this.composeExpanded,
    required this.onToggleComposer,
    required this.onOpenComposer,
    required this.session,
    required this.settings,
    required this.snapshot,
    required this.onToggleComments,
    required this.onFullScreen,
    required this.fullScreen,
    required this.onFocus,
    required this.onSettings,
    required this.onMenuChanged,
    this.danmakuComposerBuilder,
    this.pageCommands,
    required this.onOpenEpisodes,
    this.infoToggle,
    this.overlayToggle,
  });

  final PlaybackSession session;
  final ValueListenable<PlaybackSnapshot> progress;
  final bool trackTime;
  final AppSettings settings;
  final PlaybackSnapshot snapshot;
  final PlaybackPageCommands? pageCommands;
  final VoidCallback onOpenEpisodes;
  final Widget? infoToggle;
  final Widget? overlayToggle;
  final VoidCallback onToggleComments;
  final VoidCallback onFullScreen;
  final bool fullScreen;
  final VoidCallback onFocus;
  final Future<void> Function(int) onSettings;
  final ValueChanged<bool> onMenuChanged;
  final WidgetBuilder? danmakuComposerBuilder;
  final _ControlsLayout layout;
  final GlobalKey composerKey;
  final bool composeExpanded;
  final VoidCallback onToggleComposer;
  final Future<void> Function(BuildContext) onOpenComposer;

  @override
  Widget build(BuildContext context) {
    final play = _PlayButton(
      session: session,
      snapshot: snapshot,
      onFocus: onFocus,
      shortcuts: settings.shortcuts,
    );
    final time = RepaintBoundary(
      key: const ValueKey('player-time-label'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: PlaybackSnapshotBuilder(
          enabled: trackTime,
          snapshots: progress,
          select: (snapshot) => (
            snapshot._displayedProgressPosition.inSeconds,
            snapshot.duration.inSeconds,
          ),
          builder: (context, snapshot) => Text(
            session.isLive
                ? '直播中'
                : '${formatPlaybackTime(snapshot._displayedProgressPosition)} / ${formatPlaybackTime(snapshot.duration)}',
            maxLines: 1,
            softWrap: false,
            style: _playerTimeStyle,
          ),
        ),
      ),
    );
    final fullscreenButton = IconButton(
      tooltip: shortcutHint(
        settings.shortcuts,
        fullScreen ? ShortcutAction.exitFullscreen : ShortcutAction.fullscreen,
        fullScreen ? '退出全屏' : '全屏',
      ),
      onPressed: onFullScreen,
      icon: Icon(
        fullScreen ? Icons.fullscreen_exit : BiliIcons.fullscreen,
        size: 18,
      ),
    );
    final media = session.media;
    final danmakuButton = IconButton(
      tooltip: settings.danmakuEnabled ? '关闭弹幕' : '开启弹幕',
      onPressed: onToggleComments,
      icon: Icon(
        BiliIcons.danmaku,
        size: 20,
        color: settings.danmakuEnabled
            ? const Color(0xffff9ab8)
            : Colors.white54,
      ),
    );
    final subtitleButton = PopupMenuButton<int>(
      tooltip: '字幕',
      initialValue: session.selectedSubtitle,
      onOpened: () => onMenuChanged(true),
      onCanceled: () => onMenuChanged(false),
      onSelected: (track) {
        onMenuChanged(false);
        unawaited(session.selectSubtitle(track));
      },
      icon: const Icon(Icons.closed_caption_outlined, size: 20),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: -1,
          checked: session.selectedSubtitle == -1,
          child: const Text('关闭字幕'),
        ),
        for (var i = 0; i < session.subtitleTracks.length; i++)
          CheckedPopupMenuItem(
            value: i,
            checked: session.selectedSubtitle == i,
            child: Text(playbackSubtitleLabel(session.subtitleTracks[i])),
          ),
      ],
    );
    final volumeButton = PopupMenuButton<AudioQualityPreference>(
      tooltip: '音量',
      icon: Icon(
        snapshot.volume <= 0
            ? Icons.volume_off_outlined
            : Icons.volume_up_outlined,
        size: 20,
      ),
      itemBuilder: (_) => [
        _VolumeSliderEntry<AudioQualityPreference>(session: session),
        if (!session.isLive &&
            media != null &&
            media.audioTracks.isNotEmpty) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(enabled: false, child: Text('音质')),
          for (final option in media.audioTracks)
            CheckedPopupMenuItem(
              value: option.quality,
              checked: option.quality == media.audioQuality,
              child: Text(playbackAudioQualityLabel(option.quality)),
            ),
        ],
      ],
      onOpened: () => onMenuChanged(true),
      onCanceled: () => onMenuChanged(false),
      onSelected: (quality) {
        onMenuChanged(false);
        unawaited(session.changeAudioQuality(quality));
      },
    );
    Widget slot(Widget child, [double width = _ControlsLayout.buttonWidth]) =>
        SizedBox(width: width, height: 40, child: child);
    final transport = [
      slot(play),
      if (session.isLive && session.error == null)
        slot(_LiveReloadButton(session: session, onFocus: onFocus)),
    ];
    Widget? composer;
    if (danmakuComposerBuilder case final builder?) {
      final editor = Builder(builder: builder);
      composer = KeyedSubtree(
        key: composerKey,
        child: PlayerControlsMenuScope(
          onChanged: onMenuChanged,
          // The featured PageView caches neighbors via implicit scrolling.
          // Keep caret padding from scrolling the video toward the next page.
          child: !fullScreen && FeaturedPagingScope.maybeOf(context) != null
              ? TextFieldScrollBoundary(child: editor)
              : editor,
        ),
      );
    }
    final sendDanmakuButton = slot(
      IconButton(
        tooltip: '发送弹幕',
        onPressed: () => unawaited(onOpenComposer(context)),
        icon: const Icon(Icons.edit_outlined, size: 20),
      ),
    );
    final qualityAndRate = <Widget>[
      if (media != null && session.isLive)
        slot(
          LiveStreamMenuButton(
            session: session,
            media: media,
            onMenuChanged: onMenuChanged,
          ),
          layout.qualityWidth,
        ),
      if (media != null && !session.isLive && media.qualities.length > 1)
        slot(
          PopupMenuButton<int>(
            tooltip: '清晰度',
            initialValue: media.quality,
            onOpened: () => onMenuChanged(true),
            onCanceled: () => onMenuChanged(false),
            onSelected: (quality) {
              onMenuChanged(false);
              unawaited(session.changeQuality(quality));
            },
            itemBuilder: (_) => [
              for (final quality in media.qualities)
                PopupMenuItem(
                  value: quality,
                  child: Text(
                    media.qualityLabels[quality] ??
                        playbackQualityLabel(quality),
                  ),
                ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: Text(
                  media.qualityLabels[media.quality] ??
                      playbackQualityLabel(media.quality),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ),
            ),
          ),
          layout.qualityWidth,
        ),
      if (!session.isLive)
        slot(
          _PlayerRateButton(session: session, onMenuChanged: onMenuChanged),
          layout.rateWidth,
        ),
    ];
    final episodeButton = slot(
      Tooltip(
        message: '选集',
        child: TextButton(
          onPressed: onOpenEpisodes,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            foregroundColor: Colors.white,
          ),
          child: const FittedBox(
            fit: BoxFit.scaleDown,
            child: Text('选集', maxLines: 1),
          ),
        ),
      ),
    );
    final secondary = <Widget>[
      if (layout.inputs.hasEpisodePicker) episodeButton,
      if (composer != null && !layout.showInlineComposer) sendDanmakuButton,
      slot(danmakuButton),
      ...qualityAndRate,
      if (session.subtitleTracks.isNotEmpty) slot(subtitleButton),
      if (session.voiceTracks.isNotEmpty)
        slot(
          PopupMenuButton<String>(
            tooltip: '语音翻译',
            initialValue: session.selectedVoice.key,
            onOpened: () => onMenuChanged(true),
            onCanceled: () => onMenuChanged(false),
            onSelected: (key) {
              onMenuChanged(false);
              final voice = _voices
                  .where((voice) => voice.key == key)
                  .firstOrNull;
              if (voice != null) unawaited(session.changeVoice(voice));
            },
            icon: const Icon(Icons.record_voice_over_outlined, size: 20),
            itemBuilder: (_) => [
              for (final voice in _voices)
                CheckedPopupMenuItem(
                  value: voice.key,
                  checked: voice.key == session.selectedVoice.key,
                  child: Text(playbackVoiceLabel(voice)),
                ),
            ],
          ),
        ),
      slot(volumeButton),
    ];
    final trailing = [
      if (overlayToggle case final toggle?) slot(toggle),
      if (infoToggle case final toggle?) slot(toggle),
      slot(fullscreenButton),
    ];
    if (layout.compact && !fullScreen) {
      final showNext = layout.inputs.hasNextButton;
      // Keep sending and toggling danmaku visible beside the complete time
      // label, even with long durations or enlarged text.
      final visibleToolCount = composer != null ? 2 : 1;
      final timeWidth = layout.timeWidth.clamp(
        0.0,
        (layout.inputs.width -
                _ControlsLayout.buttonWidth *
                    (transport.length +
                        trailing.length +
                        (showNext ? 1 : 0) +
                        visibleToolCount))
            .clamp(0.0, double.infinity),
      );
      return Column(
        key: const ValueKey('small-window-control-row'),
        mainAxisSize: MainAxisSize.min,
        children: [
          // The inline instance retains local widget state while the dialog
          // shares the player's draft and existing feature send controller.
          if (composer != null) ExcludeFocus(child: Offstage(child: composer)),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              SizedBox(width: timeWidth, height: 40, child: time),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (composer != null) sendDanmakuButton,
                        slot(danmakuButton),
                      ],
                    ),
                  ),
                ),
              ),
              ...trailing,
            ],
          ),
        ],
      );
    }
    final showPlayInBar = !session.isLive || session.error != null;
    final showNext = layout.inputs.hasNextButton;
    // Keep transport controls at the bottom left even when the editor is open.
    // On the narrowest layouts, give the time its own line instead of clipping
    // it or shrinking the buttons' hit targets.
    final compactButtonCount =
        2 +
        trailing.length +
        (composer != null ? 1 : 0) +
        (showPlayInBar ? 1 : 0) +
        (showNext ? 1 : 0) +
        (session.isLive ? 0 : 2);
    final timeAboveRow =
        layout.compact &&
        layout.inputs.width <
            compactButtonCount * _ControlsLayout.buttonWidth + layout.timeWidth;
    final timeSlot = SizedBox(
      width: layout.timeWidth,
      height: layout.timeHeight,
      child: time,
    );
    final row = Row(
      key: ValueKey(
        layout.compact ? 'compact-control-row' : 'standard-control-row',
      ),
      children: layout.compact
          ? [
              if (showPlayInBar) ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              if (!timeAboveRow) timeSlot,
              Expanded(
                child: _ScrollablePlayerTools(
                  children: [
                    if (layout.inputs.hasEpisodePicker) episodeButton,
                    ...qualityAndRate,
                  ],
                ),
              ),
              slot(danmakuButton),
              if (composer != null)
                slot(
                  IconButton(
                    tooltip: composeExpanded ? '收起弹幕输入' : '发送弹幕',
                    onPressed: onToggleComposer,
                    icon: Icon(
                      composeExpanded
                          ? Icons.keyboard_hide
                          : Icons.edit_outlined,
                      size: 20,
                    ),
                  ),
                ),
              slot(_moreOptions(context)),
              ...trailing,
            ]
          : [
              ...transport,
              if (showNext)
                slot(_NextButton(session: session, commands: pageCommands)),
              timeSlot,
              const SizedBox(width: 12),
              if (composer != null && layout.showInlineComposer)
                Expanded(
                  child: Align(
                    alignment: Alignment.center,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: layout.composerMinWidth,
                        maxWidth: math.max(420.0, layout.composerMinWidth),
                      ),
                      child: composer,
                    ),
                  ),
                )
              else
                const Spacer(),
              ...secondary,
              ...trailing,
            ],
    );
    final showExpandedComposer = layout.compact && composeExpanded;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (composer != null && !layout.showInlineComposer)
          ExcludeFocus(
            excluding: !showExpandedComposer,
            child: Offstage(
              offstage: !showExpandedComposer,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: composer,
              ),
            ),
          ),
        if (timeAboveRow)
          Align(alignment: Alignment.centerLeft, child: timeSlot),
        row,
      ],
    );
  }

  Widget _moreOptions(BuildContext context) => PopupMenuButton<VoidCallback>(
    tooltip: '更多播放选项',
    icon: const Icon(Icons.more_horiz, size: 20),
    onOpened: () => onMenuChanged(true),
    onCanceled: () => onMenuChanged(false),
    onSelected: (action) {
      onMenuChanged(false);
      action();
    },
    itemBuilder: (_) => [
      if (menuCapture?.call() case final capture?)
        PopupMenuItem(value: capture, child: const Text('截取当前画面')),
      _VolumeSliderEntry<VoidCallback>(session: session),
      const PopupMenuDivider(),
      if (!session.isLive)
        PopupMenuItem(
          value: () => unawaited(
            showPlaybackSleepTimerDialog(
              context,
              session,
              onMenuChanged: onMenuChanged,
            ),
          ),
          child: const Row(
            children: [
              Icon(Icons.timer_outlined, size: 20),
              SizedBox(width: 12),
              Text('定时关闭'),
            ],
          ),
        ),
      if (session.canListen)
        PopupMenuItem(
          value: () => unawaited(session.setAudioOnly(true)),
          child: const Row(
            children: [
              Icon(Icons.headphones_rounded, size: 20),
              SizedBox(width: 12),
              Text('听视频'),
            ],
          ),
        ),
      if ((session.detail?.parts.length ?? 0) > 1)
        if (pageCommands case final commands?)
          PopupMenuItem(
            value: commands.previousPart,
            child: const Text('上一分 P'),
          ),
      for (final (tab, title) in const [
        (0, '播放配置'),
        (1, '弹幕配置'),
        (2, '字幕样式'),
        (3, '空降助手'),
      ])
        if (!(session.isLive && (tab == 1 || tab == 2 || tab == 3)) &&
            !(session.contentTarget is OfflinePlaybackTarget && tab == 3))
          PopupMenuItem(
            value: () => unawaited(onSettings(tab)),
            child: Text(title),
          ),
      if (session.media case final media?) ...[
        if (session.isLive)
          PopupMenuItem(
            value: () => unawaited(
              showLiveStreamPicker(
                context,
                session: session,
                media: media,
                onMenuChanged: onMenuChanged,
              ),
            ),
            child: const Text('直播流与线路'),
          ),
        if (session.isLive || media.qualities.length > 1)
          const PopupMenuDivider(),
        if (session.isLive || media.qualities.length > 1)
          for (final quality in media.qualities)
            CheckedPopupMenuItem(
              checked:
                  quality == media.quality &&
                  (!session.isLive || session.requestedQuality != 0),
              value: () {
                if (session.media == media) {
                  unawaited(session.changeQuality(quality));
                }
              },
              child: Text(
                '清晰度 ${media.qualityLabels[quality] ?? playbackQualityLabel(quality)}',
              ),
            ),
        if (!session.isLive && media.audioTracks.isNotEmpty) ...[
          const PopupMenuDivider(),
          for (final option in media.audioTracks)
            CheckedPopupMenuItem(
              checked: option.quality == media.audioQuality,
              value: () {
                if (session.media == media) {
                  unawaited(session.changeAudioQuality(option.quality));
                }
              },
              child: Text('音质 ${playbackAudioQualityLabel(option.quality)}'),
            ),
        ],
        if (session.isLive) ...[
          CheckedPopupMenuItem(
            checked: session.requestedQuality == 0,
            value: () {
              if (session.media == media) unawaited(session.changeQuality(0));
            },
            child: const Text('清晰度 自动'),
          ),
          const PopupMenuDivider(),
          for (var line = 0; line < media.video.urls.length; line++)
            CheckedPopupMenuItem(
              checked: line == session.liveLine,
              value: () {
                if (session.media == media) {
                  unawaited(session.changeLiveLine(line));
                }
              },
              child: Text('直播线路 ${liveLineLabel(line)}'),
            ),
        ],
      ],
      if (session.subtitleTracks.isNotEmpty) ...[
        const PopupMenuDivider(),
        CheckedPopupMenuItem(
          value: () => unawaited(session.selectSubtitle(-1)),
          checked: session.selectedSubtitle == -1,
          child: const Text('关闭字幕'),
        ),
        for (var i = 0; i < session.subtitleTracks.length; i++)
          CheckedPopupMenuItem(
            value: () => unawaited(session.selectSubtitle(i)),
            checked: session.selectedSubtitle == i,
            child: Text(playbackSubtitleLabel(session.subtitleTracks[i])),
          ),
      ],
      if (session.voiceTracks.isNotEmpty) ...[
        const PopupMenuDivider(),
        for (final voice in _voices)
          CheckedPopupMenuItem(
            value: () => unawaited(session.changeVoice(voice)),
            checked: voice.key == session.selectedVoice.key,
            child: Text('语音 ${playbackVoiceLabel(voice)}'),
          ),
      ],
    ],
  );

  List<PlaybackVoice> get _voices => [
    const PlaybackVoice.original(),
    ...session.voiceTracks,
  ];
}

class _ScrollablePlayerTools extends StatefulWidget {
  const _ScrollablePlayerTools({
    required this.children,
    this.padding = const EdgeInsets.only(bottom: 4),
  });
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  State<_ScrollablePlayerTools> createState() => _ScrollablePlayerToolsState();
}

class _ScrollablePlayerToolsState extends State<_ScrollablePlayerTools> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      child: ScrollConfiguration(
        behavior: const SmoothScrollBehavior(horizontalMouseWheel: true),
        child: SingleChildScrollView(
          key: const ValueKey('small-window-tools'),
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: widget.padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: widget.children,
            ),
          ),
        ),
      ),
    ),
  );
}

class _VolumeSliderEntry<T> extends PopupMenuEntry<T> {
  const _VolumeSliderEntry({required this.session});

  final PlaybackSession session;

  @override
  double get height => 88;

  @override
  bool represents(T? value) => false;

  @override
  State<_VolumeSliderEntry<T>> createState() => _VolumeSliderEntryState<T>();
}

class _VolumeSliderEntryState<T> extends State<_VolumeSliderEntry<T>> {
  double? _draft;
  int _dragRevision = 0;

  @override
  Widget build(BuildContext context) => PlaybackSnapshotBuilder(
    snapshots: widget.session.snapshots,
    select: (snapshot) => snapshot.volume,
    builder: (context, snapshot) {
      final volume = (_draft ?? snapshot.volume).clamp(0.0, 100.0);
      return SizedBox(
        width: 216,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('音量 ${volume.round()}%'),
            ),
            Semantics(
              label: '音量',
              child: Slider(
                key: const ValueKey('player-volume-slider'),
                value: volume,
                max: 100,
                semanticFormatterCallback: (value) => '${value.round()}%',
                onChangeStart: (_) => _dragRevision++,
                onChanged: (value) {
                  setState(() => _draft = value);
                  unawaited(widget.session.setVolume(value));
                },
                onChangeEnd: (value) async {
                  final revision = _dragRevision;
                  await widget.session.setVolume(value);
                  if (mounted && revision == _dragRevision) {
                    setState(() => _draft = null);
                  }
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

typedef _ControlsLayoutInputs = ({
  double width,
  String durationLabel,
  String? qualityLabel,
  bool hasComposer,
  bool hasInfoToggle,
  bool hasOverlayToggle,
  bool hasSubtitles,
  bool hasVoices,
  bool hasNextButton,
  bool hasEpisodePicker,
  bool isLive,
  TextStyle textStyle,
  bool boldText,
  TextDirection textDirection,
  TextScaler textScaler,
});

// Match the actual labels and text scale so the editor shrinks before switching
// layouts, including long videos and optional quality/subtitle controls.
class _ControlsLayout {
  _ControlsLayout(this.inputs) {
    Size textSize(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: inputs.textStyle.merge(style)),
        textDirection: inputs.textDirection,
        textScaler: inputs.textScaler,
      )..layout();
      final result = painter.size;
      painter.dispose();
      return result;
    }

    double textWidth(String text, double size) =>
        textSize(text, TextStyle(fontSize: size)).width.ceilToDouble() + 2;
    final duration = inputs.durationLabel;
    final timeStyle = inputs.boldText
        ? _playerTimeStyle.copyWith(fontWeight: FontWeight.bold)
        : _playerTimeStyle;
    var timeSize = textSize(
      inputs.isLive ? '直播中' : '$duration / $duration',
      timeStyle,
    );
    if (!inputs.isLive) {
      // Digits can have different advances. Reserve room for wide elapsed
      // digits while keeping the duration and time format fixed.
      final digitPattern = RegExp('[0-9]');
      for (final digit in '0123456789'.split('')) {
        final elapsed = duration.replaceAll(digitPattern, digit);
        final size = textSize('$elapsed / $duration', timeStyle);
        timeSize = Size(
          math.max(timeSize.width, size.width),
          math.max(timeSize.height, size.height),
        );
      }
    }
    timeWidth = timeSize.width.ceilToDouble() + 2;
    timeHeight = timeSize.height.ceilToDouble();
    qualityWidth = switch (inputs.qualityLabel) {
      final label? => textWidth(label, 12) + 16,
      null => 0,
    };
    composerMinWidth = 200 * inputs.textScaler.scale(12) / 12;
    rateWidth = inputs.isLive ? 0 : textWidth('3.0x', 12) + 16;
    final controlsWidth =
        buttonWidth *
            (4 +
                (inputs.hasInfoToggle ? 1 : 0) +
                (inputs.hasOverlayToggle ? 1 : 0) +
                (inputs.isLive ? 1 : 0) +
                (inputs.hasNextButton ? 1 : 0) +
                (inputs.hasEpisodePicker ? 1 : 0) +
                (inputs.hasSubtitles ? 1 : 0) +
                (inputs.hasVoices ? 1 : 0)) +
        timeWidth +
        qualityWidth +
        rateWidth +
        12;
    showInlineComposer =
        inputs.hasComposer && inputs.width >= controlsWidth + composerMinWidth;
    compact =
        inputs.width <
        controlsWidth +
            (inputs.hasComposer && !showInlineComposer ? buttonWidth : 0);
  }
  final _ControlsLayoutInputs inputs;
  static const buttonWidth = 40.0;
  late final double timeWidth,
      timeHeight,
      qualityWidth,
      rateWidth,
      composerMinWidth;
  late final bool compact, showInlineComposer;
}

class _NextButton extends StatelessWidget {
  const _NextButton({required this.session, required this.commands});
  final PlaybackSession session;
  final PlaybackPageCommands? commands;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('player-next-episode'),
    tooltip: '下一集',
    style: IconButton.styleFrom(
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white38,
    ),
    onPressed: commands?.hasNext == true && !session.isResolving
        ? commands?.nextPart
        : null,
    icon: const Icon(Icons.skip_next, size: 20),
  );
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({
    required this.session,
    required this.snapshot,
    required this.onFocus,
    required this.shortcuts,
    this.prominent = false,
  });
  final PlaybackSession session;
  final PlaybackSnapshot snapshot;
  final VoidCallback onFocus;
  final bool prominent;
  final ShortcutSettings shortcuts;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: session.error != null
        ? '重新加载'
        : snapshot.desiredPlaying
        ? shortcutHint(shortcuts, ShortcutAction.playPause, '暂停')
        : shortcutHint(shortcuts, ShortcutAction.playPause, '播放'),
    style: prominent ? _prominentTransportButtonStyle : null,
    onPressed: () {
      onFocus();
      unawaited(
        session.error != null ? session.retry() : session.togglePlaying(),
      );
    },
    icon: Icon(
      session.error != null
          ? Icons.refresh
          : snapshot.desiredPlaying
          ? BiliIcons.pause
          : BiliIcons.play,
      color: Colors.white,
      size: prominent ? 32 : 20,
    ),
  );
}

const _prominentTransportButtonStyle = ButtonStyle(
  backgroundColor: WidgetStatePropertyAll(Colors.black38),
  minimumSize: WidgetStatePropertyAll(Size(56, 56)),
);

class _LiveReloadButton extends StatelessWidget {
  const _LiveReloadButton({
    required this.session,
    required this.onFocus,
    this.prominent = false,
  });

  final PlaybackSession session;
  final VoidCallback onFocus;
  final bool prominent;

  @override
  Widget build(BuildContext context) {
    final enabled = !session.isResolving && session.media != null;
    return IconButton(
      tooltip: '重新加载直播',
      style: prominent ? _prominentTransportButtonStyle : null,
      onPressed: enabled
          ? () {
              if (session.isResolving) return;
              onFocus();
              unawaited(session.retry());
            }
          : null,
      icon: Icon(
        Icons.refresh,
        color: enabled ? Colors.white : Colors.white38,
        size: prominent ? 32 : 20,
      ),
    );
  }
}

extension on PlaybackSnapshot {
  // The last decoded video timestamp can precede the end of the audio track.
  Duration get _displayedProgressPosition =>
      phase == PlaybackPhase.ended && duration > Duration.zero
      ? duration
      : position;
}

class _PlayerFullScreenRoute<T> extends RawDialogRoute<T> {
  _PlayerFullScreenRoute({
    required super.pageBuilder,
    required super.requestFocus,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.transitionDuration,
    required this.onPopRequested,
  });

  final VoidCallback? onPopRequested;
  bool allowPop = false;

  @override
  bool didPop(T? result) {
    if (!allowPop && !willHandlePopInternally && onPopRequested != null) {
      // Imperative pop and system Back both restore mobile presentation first.
      onPopRequested?.call();
      return false;
    }
    return super.didPop(result);
  }
}

class _WindowFullScreenState {
  Object? owner;
  Future<void> commands = Future.value();
}

class _PlaybackViewers extends ConsumerWidget {
  const _PlaybackViewers({required this.request, required this.builder});
  final PlaybackViewerRequest? request;
  final Widget Function(String?) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final identity = request;
    return builder(
      identity == null
          ? null
          : ref.watch(playbackViewersProvider(identity)).asData?.value,
    );
  }
}

PlaybackViewerRequest? _viewerRequest(PlaybackSession session) {
  final detail = session.detail;
  final part = session.part;
  if (session.contentTarget != null || detail == null || part == null) {
    return null;
  }
  return (
    video: detail.summary.id,
    cid: part.cid,
    epoch: session.sessionEpoch(),
  );
}

ThemeData _playerControlsTheme(BuildContext context) {
  final text = Theme.of(context).textTheme.bodyMedium;
  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    fontFamily: text?.fontFamily,
    fontFamilyFallback: text?.fontFamilyFallback,
  ).copyWith(
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xffdf6589),
      brightness: Brightness.dark,
    ),
  );
}

class _PlayerRateButton extends StatelessWidget {
  const _PlayerRateButton({required this.session, required this.onMenuChanged});
  final PlaybackSession session;
  final ValueChanged<bool> onMenuChanged;

  @override
  Widget build(BuildContext context) => Theme(
    data: _playerControlsTheme(context),
    child: PlaybackSnapshotBuilder(
      snapshots: session.snapshots,
      select: (snapshot) => snapshot.rate,
      builder: (context, snapshot) => PopupMenuButton<double>(
        tooltip: '播放速度',
        initialValue: snapshot.rate,
        onOpened: () => onMenuChanged(true),
        onCanceled: () => onMenuChanged(false),
        onSelected: (rate) {
          onMenuChanged(false);
          unawaited(session.setRate(rate));
        },
        itemBuilder: (_) => [
          for (final rate in session.playbackRates)
            PopupMenuItem(value: rate, child: Text('${rate}x')),
        ],
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${snapshot.rate}x',
                style: const TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _PlayerTopBar extends StatelessWidget {
  final Widget Function(Widget) wrapInformation;
  final Widget Function(List<Widget>, List<Widget>, Widget?, Widget)?
  mobileBuilder;
  const _PlayerTopBar({
    required this.wrapInformation,
    this.mobileBuilder,
    required this.navigation,
    required this.onCast,
    required this.workspaceNavigationOverride,
    required this.onRestoreFeaturedBottomNavigation,
    required this.onOpenDetails,
    required this.smallWindow,
    required this.showSleepTimer,
    required this.onMenuChanged,
    required this.onMore,
    required this.fullScreen,
    required this.onExitFullScreen,
    required this.onNavigate,
    required this.viewers,
    required this.session,
    required this.onSettings,
  });
  final ValueListenable<PlaybackNavigation?> navigation;
  final bool? workspaceNavigationOverride;
  final VoidCallback? onRestoreFeaturedBottomNavigation;
  final VoidCallback? onOpenDetails;
  final bool smallWindow;
  final bool showSleepTimer;
  final ValueChanged<bool> onMenuChanged;
  final VoidCallback onMore, onCast;
  final bool fullScreen;
  final VoidCallback onExitFullScreen;
  final ValueChanged<VoidCallback> onNavigate;
  final String? viewers;
  final PlaybackSession session;
  final Future<void> Function(int) onSettings;

  Widget _action(
    String tooltip,
    IconData icon,
    VoidCallback onPressed, {
    Key? key,
  }) => SizedBox(
    width: _ControlsLayout.buttonWidth,
    height: 40,
    child: IconButton(
      key: key,
      tooltip: tooltip,
      color: Colors.white,
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
    ),
  );

  Widget _backButton(VoidCallback onPressed) => SizedBox(
    width: _ControlsLayout.buttonWidth,
    height: 40,
    child: PlaybackBackButton(
      color: Colors.white,
      iconSize: 20,
      onPressed: onPressed,
    ),
  );

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<PlaybackNavigation?>(
    valueListenable: navigation,
    builder: (context, actions, _) {
      final showNavigation =
          actions != null &&
          (workspaceNavigationOverride ?? actions.showInPlayer);
      final showFullScreenBack =
          fullScreen &&
          (showNavigation || Theme.of(context).platform == TargetPlatform.iOS);
      final onBack = showFullScreenBack
          ? onExitFullScreen
          : onRestoreFeaturedBottomNavigation ??
                (showNavigation ? () => onNavigate(actions.onBack) : null);
      final leading = <Widget>[
        if (onBack != null) _backButton(onBack),
        if (showNavigation)
          _action(
            '回到主页',
            Icons.home_outlined,
            () => onNavigate(actions.onHome),
            key: const ValueKey('player-home'),
          ),
        if (onOpenDetails case final openDetails?)
          _action(
            '进入视频详情',
            Icons.article_outlined,
            () => onNavigate(openDetails),
          ),
      ];
      // Keep Close outside the scrolling tools even when Cast is available.
      final close = switch (actions?.onClose) {
        final callback? when !fullScreen => _action(
          '关闭播放',
          Icons.close,
          () => onNavigate(callback),
        ),
        _ => null,
      };
      final buttons = <Widget>[
        if (MiniPlayerActions.maybeOf(context) case final mini?
            when mini.enabled)
          _action(
            mini.label,
            Icons.picture_in_picture_alt_rounded,
            mini.onEnter,
          ),
        if (MiniPlayerActions.maybeOf(context) case final mini?
            when mini.window.hasDesktopWindow)
          ValueListenableBuilder<bool>(
            valueListenable: mini.window.alwaysOnTop,
            builder: (context, pinned, _) => _action(
              pinned ? '取消置顶' : '置顶',
              pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              () => unawaited(mini.window.setAlwaysOnTop(!pinned)),
            ),
          ),
        if (showSleepTimer && !session.isLive)
          SizedBox(
            width: _ControlsLayout.buttonWidth,
            height: 40,
            child: ListeningSleepTimerButton(
              session: session,
              compact: true,
              videoOverlay: true,
              onMenuChanged: onMenuChanged,
            ),
          ),
        if (castRequestFor(session) != null)
          _action('投屏', Icons.cast_rounded, onCast),
        if (session.canListen)
          _action(
            '听视频',
            Icons.headphones_rounded,
            () => unawaited(session.setAudioOnly(true)),
          ),
        if (!smallWindow)
          _action('弹幕配置', Icons.tune, () => unawaited(onSettings(1))),
        if (!smallWindow && !session.isLive)
          _action('字幕样式', Icons.text_fields, () => unawaited(onSettings(2))),
        _action('播放配置', BiliIcons.settings, () => unawaited(onSettings(0))),
        if (smallWindow && mobileBuilder == null)
          _action('更多播放选项', Icons.more_horiz, onMore),
      ];
      if (mobileBuilder case final buildMobile?) {
        return buildMobile(
          leading,
          buttons,
          close,
          _action('更多播放选项', Icons.more_horiz, onMore),
        );
      }
      final content = Container(
        padding: const EdgeInsetsDirectional.only(top: 2, end: 6, bottom: 2),
        constraints: const BoxConstraints(minHeight: 52),
        child: SafeArea(
          top: fullScreen,
          left: fullScreen,
          right: fullScreen,
          bottom: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final navigationWidth =
                  (leading.length + (close == null ? 0 : 1)) *
                  _ControlsLayout.buttonWidth;
              final toolsWidth = (constraints.maxWidth - navigationWidth).clamp(
                0.0,
                buttons.length * _ControlsLayout.buttonWidth,
              );
              return Row(
                children: [
                  ...leading,
                  if (viewers != null)
                    Expanded(
                      child: IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '$viewers 人正在看',
                            key: const ValueKey('player-online-viewers'),
                            textAlign: TextAlign.end,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  SizedBox(
                    width: toolsWidth,
                    child: _ScrollablePlayerTools(children: buttons),
                  ),
                  ?close,
                ],
              );
            },
          ),
        ),
      );
      return Stack(
        children: [
          Positioned.fill(
            child: wrapInformation(
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black54, Colors.transparent],
                  ),
                ),
              ),
            ),
          ),
          content,
        ],
      );
    },
  );
}
