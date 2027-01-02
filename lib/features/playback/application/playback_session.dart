import 'media_command_pump.dart';
import 'listening_sleep_timer.dart';

import 'dart:async';
import 'dart:math' as math;

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../core/logging/playback_diagnostic_log.dart'
    show LiveRecoveryOutcome, OpenedPlaybackRoute;
import '../../../core/platform/playback_audio_focus.dart';
import '../../../domain/keyword_index.dart';
import '../../../domain/media_cdn.dart'
    show mediaCdnDeadline, mediaAddressNeedsRefresh;
import '../../../domain/playback_network.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/recommendation_playback_context.dart';
import '../domain/playback_repository.dart';
import '../domain/high_energy_trend.dart';
import '../domain/subtitle_cue_index.dart';
import '../domain/content_playback.dart';
import '../domain/comment_window.dart';
import '../domain/danmaku_interaction.dart';
import '../domain/featured_playback_limits.dart';
import '../domain/sponsor_repository.dart';
import '../domain/playback_history_repository.dart';
import 'card_preview_playback.dart';
import 'featured_prepared_engine.dart';
import 'playback_history_reporter.dart';
import 'mobile_playback_timing.dart';
import 'playback_rate_memory.dart';
import 'playback_volume_memory.dart';
import 'playback_listening_mode.dart';
import 'playback_startup_diagnostics.dart';
import 'playback_source_selection.dart';
import 'vod_route_health.dart';
import '../../settings/domain/app_settings.dart';

part 'featured_session_preparation.dart';
part 'playback_session_audio.dart';

enum SponsorLoadState { idle, disabled, loading, loaded, failed }

Duration? _cloudStart(Duration? position, Duration duration) {
  if (position == null || position.isNegative) return null;
  if (duration > Duration.zero) {
    if (position > duration + const Duration(seconds: 1)) return null;
    if (position >= duration - const Duration(seconds: 5)) return Duration.zero;
  }
  return position;
}

final playbackSessionProvider = Provider<PlaybackSession>(
  (ref) => throw UnimplementedError('PlaybackSession'),
  dependencies: const [],
);

/// One page-owned native engine. Metadata and frequent position notifications
/// are separate so a position sample never rebuilds a whole route.
class PlaybackSession extends ChangeNotifier {
  PlaybackSession({
    required PlayerEngine engine,
    this.featuredStandby,
    this.resolveFeatured,
    required this.repository,
    required this.progress,
    required this.accountScope,
    this.audioFocus,
    this.readSystemVolume,
    this.cardPreviews,
    this.sponsorRepository,
    this.contentRepository,
    this.isRoomLive,
    this.onLiveRecovery,
    this.vodRouteHealth,
    this.onRouteOpened,
    this.defaultLiveQuality,
    this.playbackNetwork,
    this.metadataRepository,
    this.historyRepository,
    int Function()? sessionEpoch,
    Duration Function()? historyNow,
    Duration Function()? danmakuNow,
    DateTime Function()? sleepTimerNow,
    ListeningSleepTimer? sleepTimer,
    this.startupNow,
    PlaybackRateMemory? rateMemory,
    PlaybackVolumeMemory? volumeMemory,
    PlaybackListeningMode? listeningMode,
    PlaybackStartupDiagnostics? startupDiagnostics,
  }) : _engine = engine,
       sessionEpoch = sessionEpoch ?? _zeroEpoch,
       startupDiagnostics = startupDiagnostics ?? PlaybackStartupDiagnostics(),
       _rateMemory = rateMemory ?? PlaybackRateMemory(),
       _volumeMemory = volumeMemory ?? PlaybackVolumeMemory(),
       _listeningMode = listeningMode ?? PlaybackListeningMode(),
       _ownsSleepTimer = sleepTimer == null {
    _listeningMode.addListener(_applyListeningMode);
    playbackNetwork?.addListener(_networkChanged);
    _clock.start();
    this.sleepTimer =
        sleepTimer ??
        ListeningSleepTimer(now: sleepTimerNow, onElapsed: pauseForSleepTimer);
    _historyNow = historyNow ?? () => _clock.elapsed;
    final history = historyRepository;
    _historyReporter = history == null
        ? null
        : PlaybackHistoryReporter(
            repository: history,
            accountScope: accountScope,
            sessionEpoch: this.sessionEpoch,
            now: _historyNow,
            onResult: (generation, failure) {
              if (_disposed ||
                  generation != _generation ||
                  media == null ||
                  _scope != accountScope() ||
                  _epoch != this.sessionEpoch()) {
                return;
              }
              if (failure != null) {
                auxiliaryMessage = '云端进度上报失败，本地进度仍会保存';
                _notify();
              } else if (auxiliaryMessage == '云端进度上报失败，本地进度仍会保存') {
                auxiliaryMessage = null;
                _notify();
              }
            },
          );
    danmaku = DanmakuController(
      monotonicNow: danmakuNow ?? () => _clock.elapsed,
    );
    _listenToEngine(engine);
  }

  void _listenToEngine(PlayerEngine source) {
    _subscriptions.add(
      source.snapshots.listen((snapshot) {
        if (identical(engine, source)) _onSnapshot(snapshot);
      }),
    );
    _subscriptions.add(
      source.failures.listen((failure) {
        if (!identical(engine, source) ||
            failure.generation != engine.currentSnapshot.generation ||
            _resolving ||
            _closing) {
          return;
        }
        if (canResumeLive &&
            !_desiredPlaying &&
            (failure.kind == PlayerFailureKind.liveReadTerminated ||
                failure.kind == PlayerFailureKind.networkRead ||
                failure.kind == PlayerFailureKind.networkRejected)) {
          // mpv may report a failed reader instead of EOF during a call.
          _liveDisconnected = true;
          _notify();
          return;
        }
        if (_scheduleNetworkRetry(
          failure.kind,
          failure.generation,
          media,
          starvedTrack: failure.starvedTrack,
        )) {
          return;
        }
        unawaited(_releaseAudioFocus());
        _setPlayerError(failure, offlineMessage: '本地视频播放失败，文件可能无法解码或已不可访问');
        _notify();
      }),
    );
  }

  final SponsorRepository? sponsorRepository;
  final PlaybackAudioFocus? audioFocus;
  final Future<double> Function()? readSystemVolume;
  late final PlaybackAudioListener _focusListener = _onAudioFocus;
  int? _interruptedGeneration;
  int _audioIntentRevision = 0;
  bool _ducked = false;

  int? _manualAudioRevision;
  double? _suppressedVolume;
  bool _audioUnavailable = false;
  Duration? _livePausedAt;
  bool _roomOffline = false;
  bool _liveDisconnected = false;
  static const _liveResumeLimit = Duration(seconds: 30);
  bool get temporarilyMuted => _suppressedVolume != null;
  String? get audioNotice => temporarilyMuted
      ? (_desiredPlaying ? '音频被占用，正在静音播放' : '已临时静音')
      : _audioUnavailable
      ? '音频被占用，请稍后再试'
      : null;
  bool get canResumeLive => isLive && !_roomOffline && _livePausedAt != null;
  bool get roomOffline => _roomOffline;

  final PlaybackRateMemory _rateMemory;
  final PlaybackVolumeMemory _volumeMemory;
  final PlaybackListeningMode _listeningMode;
  AppSettings _settings = const AppSettings.defaults();
  KeywordIndex? _blockedWords;
  List<double> get playbackRates => _settings.playbackRates;
  SuperResolution? _superResolutionOverride;

  bool get supportsVideoEnhancements =>
      !isLive && !_audioOnly && _featuredOwner == null;

  VideoEnhancements get videoEnhancements {
    if (!supportsVideoEnhancements) return noVideoEnhancements;
    final target = contentTarget;
    final automatic =
        !_settings.animeOnlySuperResolution ||
        target is PgcPlaybackTarget && target.isAnimation;
    return (
      superResolution:
          _superResolutionOverride ??
          (automatic ? _settings.superResolution : SuperResolution.off),
      interpolation: _settings.frameInterpolation,
    );
  }

  void setCurrentSuperResolution(SuperResolution mode) {
    if (!supportsVideoEnhancements || _disposed) return;
    _superResolutionOverride = mode;
    _notify();
  }

  bool autoSwitchSystemHdr({required bool fullScreen}) =>
      _settings.windowsHdrSwitch.allows(fullScreen: fullScreen);
  RequestCancellation? _sponsorCancellation;
  List<SponsorSegment> sponsorSegments = const [];
  final Set<String> _skippedSponsors = {};
  SponsorLoadState _sponsorState = SponsorLoadState.idle;
  SponsorLoadState get sponsorState => _sponsorState;
  bool get sponsorLoading => _sponsorState == SponsorLoadState.loading;
  bool get supportsSkipSegments =>
      contentTarget == null || contentTarget is PgcPlaybackTarget;

  /// Keep valid official ranges visible in playback information even when
  /// neither skip setting enables them.
  Iterable<SponsorSegment> get officialSkipSegments {
    final source = media;
    if (contentTarget is! PgcPlaybackTarget || source == null) return const [];
    return source.pgcSkipSegments
        .where((s) => s.isOfficial && s.matches(source.duration))
        .take(64);
  }

  String? sponsorMessage;
  bool _sponsorSeeking = false;
  SponsorSegment? get currentSponsor => sponsorSegments
      .where(
        (segment) =>
            segment.matches(snapshots.value.duration) &&
            snapshots.value.position >= segment.start &&
            snapshots.value.position < segment.end,
      )
      .firstOrNull;
  PlayerEngine _engine;
  PlayerEngine get engine => _engine;
  final FeaturedPreparedEngine? featuredStandby;
  final FeaturedMediaResolver? resolveFeatured;
  Object? _featuredOwner;
  Object? _featuredHistoryOwner;
  (VideoId, String?)? _featuredCurrent;
  (VideoId, String)? _featuredNeighbor;
  (VideoId, String)? _featuredSwipePreview;
  final _featuredVisits = <(VideoId, String), _FeaturedVisit>{};
  ((VideoId, String), Object)? _featuredPlaying;
  ({
    Object owner,
    (VideoId, String) clip,
    String scope,
    int epoch,
    PlayerEngine engine,
  })?
  _featuredPresentation;
  _FeaturedPausedEngine? _featuredPaused;
  ({(VideoId, String) clip, PlayerEngine engine})? _featuredClaimed;
  bool _featuredWaitingForPanel = false;
  bool _featuredWaitingForBuffer = false;
  ({Duration time, PlaybackSnapshot snapshot})? _featuredBufferSample;
  Future<void>? _retiringEngine;
  final CardPreviewPlayback? cardPreviews;
  Timer? _recoveryTimer;
  RequestCancellation? _liveRecoveryRequest;
  final _liveReadRetries = <({Duration time, Uri url, bool refresh})>[];
  bool _liveCacheRecoveryUsed = false;
  bool _reopening = false;
  Duration? _vodRecoveryPosition;
  bool get _vodRecoveryUsed => _vodRecoveryPosition != null;
  VodRoute? _vodRoute;
  final VodRouteHealth? vodRouteHealth;
  VodRouteObservation? _routeObservation;
  int _networkRevision = 0;
  void Function()? _confirmRoute;
  ({Duration start, Duration elapsed})? _routeProgress;
  bool _liveLinePinned = false;
  final void Function(int generation, OpenedPlaybackRoute route)? onRouteOpened;
  final PlaybackRepository repository;
  final PlaybackMetadataRepository? metadataRepository;
  final ContentPlaybackRepository? contentRepository;
  final Future<bool> Function(LivePlaybackTarget, RequestCancellation)?
  isRoomLive;
  final void Function(int generation, LiveRecoveryOutcome outcome)?
  onLiveRecovery;
  final Future<int> Function()? defaultLiveQuality;
  final ValueListenable<PlaybackNetwork>? playbackNetwork;
  final PlaybackProgressStore progress;
  final PlaybackStartupDiagnostics startupDiagnostics;
  final PlaybackHistoryRepository? historyRepository;
  late final PlaybackHistoryReporter? _historyReporter;
  late final Duration Function() _historyNow;
  MobilePlaybackTiming? _mobileTiming;
  int? _historyStartedAtSeconds;
  final int Function() sessionEpoch;
  static int _zeroEpoch() => 0;
  int _epoch = 0;
  RecommendationPlaybackContext? _recommendation;
  final String Function() accountScope;
  final _clock = Stopwatch();
  final Duration Function()? startupNow;
  AudioQualityPreference? _audioQuality;

  bool _scheduleNetworkRetry(
    PlayerFailureKind kind,
    int engineGeneration,
    PlaybackMedia? source, {
    StarvedTrack? starvedTrack,
  }) {
    final target = contentTarget;
    final terminalLiveRead =
        target is LivePlaybackTarget &&
        kind == PlayerFailureKind.liveReadTerminated;
    final rejected = kind == PlayerFailureKind.networkRejected;
    final failedRoute = _vodRoute;
    final expiredInterruption =
        kind == PlayerFailureKind.videoInterrupted &&
        failedRoute != null &&
        vodRouteNeedsRefresh(failedRoute, DateTime.now());
    if (source == null ||
        (!terminalLiveRead &&
            !rejected &&
            !expiredInterruption &&
            kind != PlayerFailureKind.cacheUnderrun &&
            kind != PlayerFailureKind.networkRead &&
            kind != PlayerFailureKind.networkOpen) ||
        (_reopening && target is! LivePlaybackTarget) ||
        (target is! LivePlaybackTarget && _vodRecoveryUsed) ||
        _disposed ||
        _closing ||
        !_desiredPlaying ||
        !_playbackAllowed ||
        contentTarget is OfflinePlaybackTarget ||
        !sourceMatchesAccount) {
      return false;
    }
    if (_recoveryTimer != null || _liveRecoveryRequest != null) return true;
    int? nextLine;
    var refreshLive = false;
    var invalidAddress = false;
    if (target is LivePlaybackTarget) {
      final now = startupNow?.call() ?? _clock.elapsed;
      _liveReadRetries.removeWhere(
        (attempt) => now - attempt.time >= const Duration(seconds: 30),
      );
      if (_liveReadRetries.length >= 3) {
        onLiveRecovery?.call(engineGeneration, LiveRecoveryOutcome.retryLimit);
        error = '直播连接反复中断，请重新加载或切换线路。';
        return false;
      }
      final urls = source.video.urls;
      final url = urls.elementAtOrNull(_liveLine);
      if (url == null) return false;
      if (kind == PlayerFailureKind.cacheUnderrun) {
        _liveCacheRecoveryUsed = true;
      }
      invalidAddress =
          rejected || mediaAddressNeedsRefresh(url, DateTime.now());
      if (_liveReadRetries.isNotEmpty ||
          invalidAddress ||
          kind == PlayerFailureKind.cacheUnderrun) {
        nextLine = _untriedLiveLine(source);
      }
      refreshLive =
          !_liveReadRetries.any((attempt) => attempt.refresh) &&
          (invalidAddress ||
              (nextLine == null && _liveReadRetries.length == 2));
      if (invalidAddress && !refreshLive && nextLine == null) return false;
      _liveReadRetries.add((time: now, url: url, refresh: refreshLive));
    }
    final generation = _generation;
    error = null;
    // Preserve the SDK grace period. Back off only for an offline path or
    // a repeated resolution, without stacking waits on the terminal timer.
    final immediate =
        kind == PlayerFailureKind.networkRead ||
        rejected ||
        expiredInterruption ||
        kind == PlayerFailureKind.cacheUnderrun;
    final offline = playbackNetwork?.value == PlaybackNetwork.offline;
    final delay = !immediate
        ? const Duration(seconds: 3)
        : offline || (refreshLive && _liveReadRetries.length > 1)
        ? Duration(
            milliseconds: (offline ? 1500 : 500) + math.Random().nextInt(250),
          )
        : Duration.zero;
    _recoveryTimer = Timer(delay, () async {
      _recoveryTimer = null;
      bool current() =>
          !_disposed &&
          !_closing &&
          generation == _generation &&
          engineGeneration == engine.currentSnapshot.generation &&
          _desiredPlaying &&
          _playbackAllowed &&
          sourceMatchesAccount;
      if (!current()) return;
      if (target is LivePlaybackTarget) {
        if ((terminalLiveRead || refreshLive) &&
            !await _checkLiveRoom(target, engineGeneration, current)) {
          return;
        }
        if (!current()) return;
        if (refreshLive) {
          await _refreshLive(target, source, current, invalidAddress);
        } else {
          await _retry(source, liveLine: _liveLinePinned ? null : nextLine);
        }
        return;
      }
      await _retry(
        source,
        starvedTrack: starvedTrack,
        refreshUrls:
            (rejected && !hasDirectedBackup(source, failedRoute)) ||
            expiredInterruption ||
            (failedRoute != null &&
                vodRouteNeedsRefresh(failedRoute, DateTime.now())),
      );
    });
    _notify();
    return true;
  }

  int? _untriedLiveLine(PlaybackMedia source) {
    if (_liveLinePinned) return null;
    final urls = source.video.urls;
    final now = DateTime.now();
    for (var offset = 1; offset < urls.length; offset++) {
      final index = (_liveLine + offset) % urls.length;
      final url = urls[index];
      if (url != urls[_liveLine] &&
          !mediaAddressNeedsRefresh(url, now) &&
          !_liveReadRetries.any((attempt) => attempt.url == url)) {
        return index;
      }
    }
    return null;
  }

  Future<void> _refreshLive(
    LivePlaybackTarget target,
    PlaybackMedia source,
    bool Function() current,
    bool invalidAddress,
  ) async {
    final resolver = contentRepository;
    final token = _liveRecoveryRequest = RequestCancellation();
    _notify();
    try {
      PlaybackMedia? fresh;
      try {
        if (resolver == null) {
          throw const AppFailure(AppFailureKind.playback, '内容播放服务未配置');
        }
        final request = resolver is LiveStreamPlaybackRepository
            ? (resolver as LiveStreamPlaybackRepository).resolveLive(
                target,
                quality: source.quality,
                preference: source.liveStream ?? _liveStreamPreference,
                cancellation: token,
              )
            : resolver.resolve(
                target,
                quality: source.quality,
                cancellation: token,
              );
        fresh = await request.timeout(const Duration(seconds: 8));
      } on Exception catch (failure) {
        if (token.isCancelled || !current()) return;
        final transient = switch (failure) {
          TimeoutException() ||
          AppFailure(
            kind: AppFailureKind.network || AppFailureKind.timeout,
          ) => true,
          _ => false,
        };
        if (!transient) {
          error = '无法刷新直播地址，请重新加载。';
          return;
        }
      }
      if (token.isCancelled || !current()) return;
      if (fresh != null) {
        final line = refreshedLiveLine(
          source,
          fresh,
          pinned: _liveLinePinned ? source.video.urls[_liveLine] : null,
          tried: {for (final attempt in _liveReadRetries) attempt.url},
          requireNewAddress: invalidAddress,
        );
        if (line != null) {
          await _retry(fresh, liveLine: line);
          return;
        }
      }
      // Recheck pins and expiry after the request. A fallback belongs to
      // this same attempt and requires a confirmed on-air room.
      if (isRoomLive != null &&
          (fresh == null || fresh.liveRoomId == source.liveRoomId)) {
        final backup = _untriedLiveLine(source);
        if (backup != null) {
          await _retry(source, liveLine: backup);
          return;
        }
      }
      error = fresh == null
          ? '无法刷新直播地址，请重新加载。'
          : _liveLinePinned
          ? '所选直播线路已不可用，请切换线路。'
          : '当前直播流已不可用，请重新加载。';
    } finally {
      token.cancel();
      if (identical(_liveRecoveryRequest, token)) {
        _liveRecoveryRequest = null;
        if (current()) {
          _desiredPlaying = false;
          unawaited(_releaseAudioFocus());
        }
        _notify();
      }
    }
  }

  Future<bool> _checkLiveRoom(
    LivePlaybackTarget target,
    int engineGeneration,
    bool Function() current,
  ) async {
    final readStatus = isRoomLive;
    if (readStatus == null) return current();
    final token = _liveRecoveryRequest = RequestCancellation();
    _notify();
    try {
      final onAir = await readStatus(
        target,
        token,
      ).timeout(const Duration(seconds: 8));
      if (token.isCancelled || !current()) return false;
      onLiveRecovery?.call(
        engineGeneration,
        onAir ? LiveRecoveryOutcome.roomLive : LiveRecoveryOutcome.roomOffline,
      );
      if (onAir) return true;
      _roomOffline = true;
      _desiredPlaying = false;
      unawaited(_releaseAudioFocus());
      return false;
    } on Exception {
      if (!token.isCancelled && current()) {
        onLiveRecovery?.call(
          engineGeneration,
          LiveRecoveryOutcome.statusUnavailable,
        );
        _desiredPlaying = false;
        error = '无法确认直播状态，请重新加载。';
        unawaited(_releaseAudioFocus());
      }
      return false;
    } finally {
      token.cancel();
      if (identical(_liveRecoveryRequest, token)) {
        _liveRecoveryRequest = null;
        _notify();
      }
    }
  }

  void _cancelRecovery() {
    _liveRecoveryRequest?.cancel();
    _liveRecoveryRequest = null;
    if (_recoveryTimer != null) {
      error = '音视频加载中断，请重新加载或切换线路。';
      _recoveryTimer!.cancel();
      _recoveryTimer = null;
    }
    _reopening = false;
  }

  final _subscriptions = <StreamSubscription<Object?>>[];
  final _owners = <Object>{};
  final _checkpoints = <Object, _PlaybackCheckpoint>{};
  // Keep lightweight checkpoints across mode changes for the slot's full
  // history. They contain no resolved URLs, engines or widget owners.
  // Multi-tab playback ignores them. Closing or changing accounts clears them.
  final _navigationCheckpoints =
      <
        (VideoId?, (String, String?)?, ContentPlaybackTarget?),
        _PlaybackCheckpoint
      >{};
  Object? _activeOwner;
  bool _ownerVisible = true;
  Duration? _openingPosition;
  double _openingRate = 1;
  double _openingVolume = 100;
  int _quality = 80;
  bool _manualQuality = false;

  int _defaultQuality(ContentPlaybackTarget? target, AppSettings settings) {
    final path = playbackNetwork?.value;
    if (target is LivePlaybackTarget) {
      if (path == null) return settings.preferredLiveQuality;
      return path.useMobileQuality
          ? settings.preferredMobileLiveQuality
          : settings.wifiLiveQuality;
    }
    return path?.useMobileQuality == true && target is! OfflinePlaybackTarget
        ? settings.preferredMobileQuality
        : settings.preferredQuality;
  }

  void _networkChanged() {
    if (_closing || _disposed) return;
    _networkRevision++;
    _routeObservation = null;
    if (_featuredOwner != null) {
      _featuredBufferSample = null;
      unawaited(featuredStandby?.clear(owner: this));
      _discardFeaturedPaused();
      _discardFeaturedClaimed();
      _syncFeaturedSwipePreview();
      _prepareFeaturedNeighbor();
    }
    _notify();
  }

  ({PlaybackNetwork path, String? video, String? audio})? get networkInfo {
    final current = media;
    final path = playbackNetwork?.value;
    if (current == null ||
        path == null ||
        contentTarget is OfflinePlaybackTarget ||
        isCastingRemotely ||
        !sourceMatchesAccount) {
      return null;
    }
    final video = isLive
        ? current.video.urls.elementAtOrNull(_liveLine)
        : _vodRoute?.video;
    return (
      path: path,
      video: current.video.routeLabel(video),
      audio: current.audio?.routeLabel(_vodRoute?.audio),
    );
  }

  int? get mobileDowngrade {
    final current = media;
    if (current == null ||
        audioOnly ||
        contentTarget is OfflinePlaybackTarget ||
        playbackNetwork?.value.isMobileData != true) {
      return null;
    }
    final target = _defaultQuality(contentTarget, _settings);
    return target > 0 &&
            target < current.quality &&
            current.qualities.contains(target)
        ? target
        : null;
  }

  int _liveLine = 0;
  LiveStreamPreference _liveStreamPreference = LiveStreamPreference.automatic;
  LiveStreamPreference get liveStreamPreference => _liveStreamPreference;
  int get requestedQuality => _quality;

  /// Index in the selected live stream's server-ordered url_info list.
  int get liveLine => _liveLine;
  // Only explicit choices survive a reopen. Automatic selection depends on
  // the current tracks, voice and mute state.
  String? _manualSubtitleKey;
  PlaybackVoice _voice = const PlaybackVoice.original();
  List<PlaybackVoice> _voices = const [];
  final snapshots = ValueNotifier(
    const PlaybackSnapshot(phase: PlaybackPhase.idle, generation: 0),
  );
  late final DanmakuController danmaku;
  final danmakuSendStyle =
      ValueNotifier<({int mode, int color, bool colorful})>((
        mode: 1,
        color: 0xffffff,
        colorful: false,
      ));
  final _sentComments = <TimedComment>[];
  int _sentCommentSequence = 0;
  final _segments = <int, CommentSegment>{};
  _FeaturedCommentPreparation? _featuredComments;
  bool _commentsConfigured = false;
  Object? _commentRefreshRequest;
  final _segmentRequests = <int, RequestCancellation>{};
  final _failedSegments = <int>{};
  final _prefetchFailedSegments = <int>{};
  RequestCancellation? _sourceCancellation;
  RequestCancellation? _cloudResumeCancellation;
  Duration? _unverifiedStart;
  int _resumeRevision = 0;
  RequestCancellation? _subtitleCancellation;
  int _generation = 0;
  int _mediaGeneration = 0;
  int _subtitleGeneration = 0;
  bool _disposed = false;
  bool _closing = false;
  bool _resolving = false;
  int? _awaitingOpen;
  bool _localResumeFailed = false;
  int? _openingLiveGeneration;
  bool _desiredPlaying = true;
  ({
    VideoId id,
    String? cid,
    bool playing,
    Duration? position,
    String scope,
    int epoch,
  })?
  _nextSourceIntent;
  bool _playbackAllowed = true;
  Future<void>? _playbackCommands;
  int? _startingPlayback;
  Duration _lastSaved = const Duration(seconds: -10);
  Duration? _commentWindowEnd;
  String _scope = 'guest';
  VideoDetail? detail;
  VideoPart? part;
  ContentPlaybackTarget? contentTarget;
  String? contentTitle;
  bool get isLive => contentTarget is LivePlaybackTarget;
  bool _audioOnly = false;
  bool _allowColorFallback = true;
  bool get audioOnly => _audioOnly;
  late final ListeningSleepTimer sleepTimer;
  final bool _ownsSleepTimer;
  bool get canAutoAdvance => !sleepTimer.elapsed;
  PlaybackMode get playbackMode => _settings.playbackMode;
  VideoContinuation get videoContinuation => _settings.videoContinuation;
  int _playbackModeRevision = 0;
  int get playbackModeRevision => _playbackModeRevision;
  Object? _automaticRepeat;

  void startSleepTimer(Duration duration) {
    if (_disposed || _closing || isLive || !sourceMatchesAccount) return;
    sleepTimer.start(duration);
  }

  void pauseForSleepTimer() {
    if (_disposed || _closing || !sleepTimer.elapsed) return;
    _syncFeaturedSwipePreview();
    final next = _nextSourceIntent;
    if (next != null) {
      // Revoke an accepted autoplay intent before its new route can mount.
      _nextSourceIntent = (
        id: next.id,
        cid: next.cid,
        playing: false,
        position: next.position,
        scope: next.scope,
        epoch: next.epoch,
      );
    }
    unawaited(pause());
  }

  bool get canContinueVideo =>
      _settings.playbackMode == PlaybackMode.continuous &&
      !_disposed &&
      !_closing &&
      _playbackAllowed &&
      !isCastingRemotely &&
      sourceMatchesAccount &&
      canAutoAdvance;

  /// Automatic repeats cannot acknowledge an expired timer as a manual play can.
  Future<void> repeatCompleted(int generation) async {
    sleepTimer.checkDeadline();
    final mode = playbackMode;
    final modeRevision = playbackModeRevision;
    if (_disposed ||
        _closing ||
        generation != _generation ||
        !canAutoAdvance ||
        !sourceMatchesAccount ||
        !_playbackAllowed ||
        isLive ||
        _resolving ||
        (mode != PlaybackMode.singleLoop && mode != PlaybackMode.listLoop) ||
        snapshots.value.phase != PlaybackPhase.ended) {
      return;
    }
    final operation = _automaticRepeat = Object();
    _cancelCloudResume();
    _desiredPlaying = true;
    try {
      await engine.seek(Duration.zero);
      sleepTimer.checkDeadline();
      if (_disposed ||
          generation != _generation ||
          !identical(_automaticRepeat, operation) ||
          !sourceMatchesAccount) {
        return;
      }
      if (!canAutoAdvance ||
          !_playbackAllowed ||
          playbackModeRevision != modeRevision) {
        _desiredPlaying = false;
        return;
      }
      danmaku.seekConfirmed(engine.currentSnapshot.position);
      _commentWindowEnd = null;
      _ensureComments(engine.currentSnapshot.position);
      await _syncPlayback(forcePlay: true);
      if (!_disposed && generation == _generation) await _saveProgress();
    } on PlayerFailure catch (failure) {
      if (!_disposed &&
          generation == _generation &&
          identical(_automaticRepeat, operation) &&
          sourceMatchesAccount &&
          playbackModeRevision == modeRevision) {
        _desiredPlaying = false;
        _setCommandError(failure);
        _notify();
      }
    } finally {
      if (identical(_automaticRepeat, operation)) _automaticRepeat = null;
    }
  }

  bool get canListen =>
      !isLive &&
      media?.kind == PlaybackMediaKind.dash &&
      (media?.audio?.urls.isNotEmpty ?? false);
  String get title => contentTitle ?? detail?.summary.title ?? '播放器';
  PlaybackMedia? media;
  ({String message, bool video})? _error;
  String? get error => _error?.message;
  set error(String? message) =>
      _error = message == null ? null : (message: message, video: false);

  bool get hasVideoPlaybackError =>
      _error?.video == true && !isLive && !audioOnly;

  // A terminal failure can arrive on both the engine stream and the command
  // future. An isolated command error doesn't imply the video stopped.
  void _setCommandError(PlayerFailure failure) {
    _error = (
      message: failure.message,
      video:
          engine.currentSnapshot.phase == PlaybackPhase.failed &&
          failure.kind != PlayerFailureKind.audioOutput,
    );
  }

  void _setPlayerError(
    PlayerFailure failure, {
    required String offlineMessage,
  }) {
    if (failure.kind == PlayerFailureKind.audioOutput) {
      error = failure.message;
      return;
    }
    _error = (
      message: contentTarget is OfflinePlaybackTarget
          ? offlineMessage
          : _vodRecoveryUsed &&
                (failure.kind == PlayerFailureKind.cacheUnderrun ||
                    failure.kind == PlayerFailureKind.networkRead ||
                    failure.kind == PlayerFailureKind.networkOpen)
          ? '线路持续缓冲，请尝试降低画质或切换网络。'
          : failure.message,
      video: true,
    );
  }

  String? auxiliaryMessage;
  List<SubtitleTrack> subtitleTracks = const [];
  List<SubtitleCue> _subtitleCues = const [];
  List<SubtitleCue> get subtitleCues => _subtitleCues;
  SubtitleCueIndex _subtitleIndex = SubtitleCueIndex(const []);
  set subtitleCues(List<SubtitleCue> cues) {
    _subtitleCues = List.unmodifiable(cues);
    _subtitleIndex = SubtitleCueIndex(_subtitleCues);
  }

  SubtitleCue? subtitleAt(Duration position) => _subtitleIndex.at(position);

  @visibleForTesting
  int get subtitleLookupCount => _subtitleIndex.lookupCount;
  bool subtitleLoading = false;
  String? subtitleMessage;
  PlaybackVoice get selectedVoice => _voice;
  List<PlaybackVoice> get voiceTracks =>
      contentTarget == null && repository is VoicePlaybackRepository
      ? _voices
      : const [];
  List<VideoChapter> chapters = const [];
  VideoStoryboard? storyboard;
  bool storyboardLoading = false;
  bool _storyboardRequested = false;
  String? storyboardMessage;
  String? chaptersMessage;
  RequestCancellation? _storyboardCancellation;
  final highEnergy = ValueNotifier<HighEnergyTrend?>(null);
  final _highEnergySurfaces = <Object>{};
  RequestCancellation? _highEnergyCancellation;
  bool _chaptersConfirmedEmpty = false;
  bool _highEnergyRequested = false;

  Duration get _highEnergyDuration {
    final resolved = media?.duration ?? Duration.zero;
    if (resolved > Duration.zero) return resolved;
    final selected = part?.duration ?? Duration.zero;
    return selected > Duration.zero ? selected : snapshots.value.duration;
  }

  void setHighEnergySurfaceVisible(Object owner, bool visible) {
    if (_disposed || _closing) return;
    if (visible) {
      _highEnergySurfaces.add(owner);
      unawaited(ensureHighEnergy());
    } else {
      _highEnergySurfaces.remove(owner);
      if (_highEnergySurfaces.isEmpty) _cancelHighEnergy();
    }
  }

  void _cancelHighEnergy() {
    if (_highEnergyCancellation != null) {
      _highEnergyCancellation?.cancel();
      _highEnergyCancellation = null;
      _highEnergyRequested = false;
    }
  }

  Future<void> ensureHighEnergy() async {
    final candidate = metadataRepository is HighEnergyRepository
        ? metadataRepository
        : repository;
    final video = detail;
    final selected = part;
    if (_disposed ||
        _closing ||
        _audioOnly ||
        !_ownerVisible ||
        _highEnergySurfaces.isEmpty ||
        !_settings.highEnergyProgressEnabled ||
        !_chaptersConfirmedEmpty ||
        chapters.isNotEmpty ||
        media == null ||
        isLive ||
        contentTarget is OfflinePlaybackTarget ||
        candidate is! HighEnergyRepository ||
        video == null ||
        selected == null ||
        selected.cid != danmakuCid ||
        _scope != accountScope() ||
        _epoch != sessionEpoch() ||
        _highEnergyDuration <= Duration.zero ||
        _highEnergyRequested) {
      return;
    }
    final generation = _generation;
    final token = RequestCancellation();
    _highEnergyCancellation = token;
    _highEnergyRequested = true;
    try {
      final result = await candidate.highEnergy(
        video,
        selected,
        cancellation: token,
      );
      if (!_acceptMetadata(generation, token) ||
          !_settings.highEnergyProgressEnabled ||
          !_chaptersConfirmedEmpty ||
          chapters.isNotEmpty ||
          _highEnergySurfaces.isEmpty ||
          !_ownerVisible) {
        return;
      }
      final duration = _highEnergyDuration;
      highEnergy.value = result != null && result.matchesDuration(duration)
          ? result
          : null;
    } on AppFailure catch (failure) {
      if (_acceptMetadata(generation, token) &&
          failure.kind != AppFailureKind.cancelled) {
        highEnergy.value = null;
      }
    } finally {
      if (identical(_highEnergyCancellation, token)) {
        _highEnergyCancellation = null;
      }
    }
  }

  int selectedSubtitle = -1;
  bool commentsEnabled = true;
  double commentFontScale = 1;
  bool get isResolving => _resolving;
  bool get isRecovering =>
      _recoveryTimer != null || _liveRecoveryRequest != null || _reopening;
  int get sourceGeneration => _generation;
  int? _remoteGeneration;
  bool get isCastingRemotely => _remoteGeneration == _generation;

  /// Keep system and local play commands from starting audio behind the remote.
  void setRemotePlayback(Object owner, bool enabled) {
    if (!ownsPlayback(owner) || enabled == isCastingRemotely) return;
    _remoteGeneration = enabled ? _generation : null;
    scheduleMicrotask(_notify);
  }

  String get sourceAccountScope => _scope;
  bool get sourceMatchesAccount =>
      _scope == accountScope() && _epoch == sessionEpoch();

  bool get hasPlaybackIntent =>
      _desiredPlaying &&
      sourceMatchesAccount &&
      error == null &&
      (_resolving || media != null);

  /// Set the next source's playback intent before its route loads.
  /// Direct list selection uses autoplay. Completion advances from zero.
  bool prepareNextVideo(
    VideoId id,
    String cid, {
    required VideoId nextId,
    String? nextCid,
    bool completed = false,
    bool useAutoPlay = false,
  }) {
    if (_disposed ||
        detail?.summary.id != id ||
        part?.cid != cid ||
        _scope != accountScope() ||
        _epoch != sessionEpoch() ||
        (completed &&
            (!canAutoAdvance ||
                snapshots.value.phase != PlaybackPhase.ended))) {
      return false;
    }
    _nextSourceIntent = (
      id: nextId,
      cid: nextCid,
      playing:
          completed || (useAutoPlay ? _settings.autoPlay : _desiredPlaying),
      position: completed ? Duration.zero : null,
      scope: _scope,
      epoch: _epoch,
    );
    return true;
  }

  void discardNextVideo() => _nextSourceIntent = null;

  bool get danmakuEnabled => _settings.danmakuEnabled;

  /// Resolve just the selected millisecond in the existing segment indexes.
  /// A paint ID by itself is not evidence of a writable remote comment.
  DanmakuTarget? danmakuTarget(DanmakuHit hit) {
    final at = hit.at;
    final cid = danmakuCid;
    final positiveId = RegExp(r'^[1-9]\d*$');
    if (at == null ||
        cid == null ||
        !sourceMatchesAccount ||
        (contentTarget != null && contentTarget is! PgcPlaybackTarget) ||
        !positiveId.hasMatch(cid) ||
        !positiveId.hasMatch(hit.id)) {
      return null;
    }
    bool matches(TimedComment event) =>
        event.id == hit.id && event.text == hit.text && event.position == at;
    if (_sentComments.any((event) => event.id == hit.id)) {
      return (cid: cid, dmid: hit.id, own: true);
    }
    for (final segment in _segments.values) {
      for (final event in segment.between(at, at)) {
        if (matches(event) && event.interactionCid?.toString() == cid) {
          return (cid: cid, dmid: hit.id, own: false);
        }
      }
    }
    return null;
  }

  String? get danmakuCid => switch (contentTarget) {
    LivePlaybackTarget() => null,
    PgcPlaybackTarget(:final cid) => cid ?? part?.cid,
    CoursePlaybackTarget(:final cid) => cid,
    _ => part?.cid,
  };

  void updateContentTitle(
    Object owner,
    ContentPlaybackTarget? target,
    String? value,
  ) {
    if (!ownsPlayback(owner) ||
        contentTarget != target ||
        contentTitle == value) {
      return;
    }
    contentTitle = value;
    _notify();
  }

  /// The current media owner remains the same when its workspace tab is hidden.
  bool ownsPlayback(Object owner) =>
      !_disposed && _owners.contains(owner) && identical(_activeOwner, owner);

  void attach(Object owner) => _owners.add(owner);
  void _captureOwner() {
    final owner = _activeOwner;
    final selected = part;
    final video = detail;
    if (owner == null ||
        (contentTarget == null && (selected == null || video == null))) {
      return;
    }
    final saved = _checkpoints[owner];
    final previous =
        saved?.videoId == video?.summary.id &&
            saved?.partKey == selected?.playbackKey &&
            saved?.target == contentTarget
        ? saved
        : null;
    final snapshot = snapshots.value;
    // A failed preparation has no confirmed source: native idle snapshots
    // must not replace the position/preferences we were trying to restore.
    final preparing = media == null;
    // Returning to a completed card should replay from the start. A manual
    // pause still retains its exact position and intent.
    final finishedClip =
        _featuredPlaying != null &&
        !preparing &&
        snapshot.phase == PlaybackPhase.ended;
    final checkpoint = _PlaybackCheckpoint(
      videoId: video?.summary.id,
      partKey: selected?.playbackKey,
      target: contentTarget,
      scope: _scope,
      epoch: _epoch,
      position: _cloudResumeCancellation != null || _unverifiedStart != null
          ? null
          : finishedClip
          ? Duration.zero
          : preparing
          ? _openingPosition ?? previous?.position
          : snapshot.position,
      rate:
          _temporaryRateOriginal ?? (preparing ? _openingRate : snapshot.rate),
      volume: _tabMuted
          ? _volumeBeforeMute
          : (preparing ? _openingVolume : snapshot.volume),
      quality: playbackNetwork == null || _manualQuality ? _quality : null,
      liveLine: _liveLine,
      liveLinePinned: _liveLinePinned,
      liveStream: _liveStreamPreference,
      desiredPlaying: finishedClip
          ? _settings.featuredAutoPlay
          : _desiredPlaying,
      subtitleLabel: _manualSubtitleKey,
      voice: _voice,
      audioQuality: _audioQuality,
    );
    _checkpoints[owner] = checkpoint;
    _rememberFeaturedVisit(checkpoint);
    if (_settings.navigationMode != WorkspaceNavigationMode.multipleTabs &&
        _featuredPlaying == null &&
        !_isFeaturedClip(video, selected)) {
      final key = (video?.summary.id, selected?.playbackKey, contentTarget);
      _navigationCheckpoints[key] = checkpoint;
    }
  }

  Future<void> activate(
    Object owner,
    VideoDetail? video,
    VideoPart? selected, {
    ContentPlaybackTarget? target,
    String? title,
    bool visible = true,
    bool featured = false,
    Duration? position,
    RecommendationPlaybackContext? recommendation,
  }) async {
    if (_disposed || !_owners.contains(owner)) return;
    _featuredWaitingForPanel = false;
    if (identical(_activeOwner, owner) &&
        detail?.summary.id == video?.summary.id &&
        part?.playbackKey == selected?.playbackKey &&
        contentTarget == target &&
        _scope == accountScope() &&
        _epoch == sessionEpoch() &&
        (media != null || _resolving) &&
        (position == null || media != null)) {
      final attribution =
          recommendation?.matches(
                video?.summary.id.value ?? '',
                _epoch,
                episode: target is PgcPlaybackTarget ? target.episodeId : null,
              ) ==
              true
          ? recommendation
          : null;
      if (!identical(_recommendation, attribution)) {
        _reportProgress(force: true);
        _mobileTiming = null;
        _historyStartedAtSeconds = null;
        _recommendation = attribution;
      }
      final wasVisible = _ownerVisible;
      _ownerVisible = visible;
      if (!wasVisible && visible) _resumeCommentPresentation();
      if (wasVisible && !visible) _suspendCommentPresentation();
      if (!visible) _cancelHighEnergy();
      if (visible) unawaited(ensureHighEnergy());
      _restoreFeaturedPresentation(video, selected, target);
      if (position != null) await seek(position);
      return;
    }
    final sameOwner = identical(_activeOwner, owner);
    final switchingInteractiveNode =
        sameOwner &&
        sourceMatchesAccount &&
        video?.isInteractive == true &&
        detail?.summary.id == video?.summary.id &&
        part?.playbackKey != selected?.playbackKey &&
        (part?.interactiveEdgeId != null ||
            selected?.interactiveEdgeId != null);
    if (switchingInteractiveNode) {
      sleepTimer.checkDeadline();
      sleepTimer.acknowledgeElapsed();
    }
    final sameKind = contentTarget.runtimeType == target.runtimeType;
    final sameWork = switch ((contentTarget, target)) {
      (null, null) => detail?.summary.id == video?.summary.id,
      (PgcPlaybackTarget a, PgcPlaybackTarget b) =>
        a == b || a.seasonId != null && a.seasonId == b.seasonId,
      (CoursePlaybackTarget a, CoursePlaybackTarget b) =>
        a.seasonId == b.seasonId,
      _ => contentTarget == target,
    };
    final inheritQuality =
        sameOwner &&
        sameKind &&
        (playbackNetwork == null
            ? target is! LivePlaybackTarget || contentTarget == target
            : _manualQuality && sameWork && sourceMatchesAccount);
    _captureOwner();
    final owned = _checkpoints[owner];
    final openingFeatured = target == null && _isFeaturedClip(video, selected);
    final saved =
        owned?.videoId == video?.summary.id &&
            owned?.partKey == selected?.playbackKey &&
            owned?.target == target
        ? owned
        : openingFeatured ||
              _settings.navigationMode == WorkspaceNavigationMode.multipleTabs
        ? null
        : _navigationCheckpoints[(
            video?.summary.id,
            selected?.playbackKey,
            target,
          )];
    final featuredVisit = openingFeatured
        ? _featuredVisits[(video!.summary.id, selected!.cid)]
        : null;
    final remembered = featuredVisit?.checkpoint ?? saved;
    final restored =
        !switchingInteractiveNode &&
            remembered != null &&
            remembered.scope == accountScope() &&
            remembered.epoch == sessionEpoch() &&
            remembered.videoId == video?.summary.id &&
            remembered.partKey == selected?.playbackKey &&
            remembered.target == target
        ? remembered
        : null;
    _activeOwner = owner;
    // Retained pages can advance to another part/episode while hidden. Updating
    // their source must not imply that a surface is being presented again.
    _ownerVisible = visible;
    if (!visible) _suspendCommentPresentation();
    _manualSubtitleKey = restored?.subtitleLabel;
    final nextIntent = _nextSourceIntent;
    final validIntent =
        nextIntent != null &&
        nextIntent.scope == accountScope() &&
        nextIntent.epoch == sessionEpoch();
    if (nextIntent != null && !validIntent) _nextSourceIntent = null;
    final nextPlaying =
        nextIntent != null &&
            validIntent &&
            nextIntent.id == video?.summary.id &&
            (nextIntent.cid == null || nextIntent.cid == selected?.cid)
        ? nextIntent.playing
        : null;
    if (nextPlaying != null) _nextSourceIntent = null;
    final defaultPlaying = switch (target) {
      LivePlaybackTarget() => true,
      _ when featured => _settings.featuredAutoPlay,
      _ when sameOwner => _desiredPlaying,
      _ => _settings.autoPlay,
    };
    final chosenQuality = restored != null
        ? restored.quality
        : inheritQuality
        ? _quality
        : null;
    await _open(
      video,
      selected,
      recommendation: recommendation,
      useRouteAttribution: true,
      force: true,
      quality: chosenQuality ?? _defaultQuality(target, _settings),
      manualQuality: chosenQuality != null,
      liveLine: restored?.liveLine,
      liveLinePinned: restored?.liveLinePinned,
      liveStream: restored?.liveStream,
      position:
          (switchingInteractiveNode ? Duration.zero : position) ??
          (nextPlaying != null ? nextIntent?.position : restored?.position),
      desiredPlaying:
          (switchingInteractiveNode ? true : nextPlaying) ??
          restored?.desiredPlaying ??
          defaultPlaying,
      rate:
          restored?.rate ?? _rateMemory.rateFor(_settings.defaultPlaybackRate),
      volume:
          restored?.volume ?? _volumeMemory.volumeFor(_settings.defaultVolume),
      target: target,
      title: title,
      voice: restored?.voice ?? const PlaybackVoice.original(),
      audioQuality: restored?.audioQuality,
      featuredVisit: identical(restored, featuredVisit?.checkpoint)
          ? featuredVisit
          : null,
    );
  }

  Future<void> deactivate(Object owner) async {
    if (!identical(_activeOwner, owner) || _disposed) return;
    // Visibility owns the surface and input, not playback intent. Keep the
    // active source running while browsing an ordinary workspace tab.
    _captureOwner();
    _ownerVisible = false;
    _cancelHighEnergy();
    _suspendCommentPresentation();
    final generation = _generation;
    await endTemporaryRate();
    if (!identical(_activeOwner, owner) ||
        generation != _generation ||
        _disposed) {
      return;
    }
    await _saveProgress();
  }

  void detach(Object owner) {
    if (identical(_activeOwner, owner)) _captureOwner();
    _owners.remove(owner);
    _checkpoints.remove(owner);
    if (_activeOwner == null) {
      scheduleMicrotask(() {
        if (!_disposed &&
            !_closing &&
            _activeOwner == null &&
            _owners.isEmpty) {
          _stopDetachedOwner();
        }
      });
      return;
    }
    if (!identical(_activeOwner, owner) && _activeOwner != null) return;
    _activeOwner = null;
    _ownerVisible = false;
    scheduleMicrotask(() {
      if (!_disposed && !_closing && _activeOwner == null) {
        _stopDetachedOwner();
      }
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Keep the entire presentation window, including a neighboring segment
  /// when a comment can still be on screen across a segment boundary.
  void trimInactiveComments() {
    if (_disposed || _ownerVisible || _resolving) return;
    final position = snapshots.value.position;
    final first = _commentSegmentAt(position - danmaku.requiredHistory);
    final last = _commentSegmentAt(position + _commentLookAhead);
    _segments.removeWhere((index, _) => index < first || index > last);
  }

  void _suspendCommentPresentation() {
    for (final token in _segmentRequests.values) {
      token.cancel();
    }
    _segmentRequests.clear();
    _commentRefreshRequest = null;
    _commentWindowEnd = null;
    final snapshot = snapshots.value;
    danmaku.sync(
      confirmedPosition: snapshot.position,
      playing: false,
      buffering: snapshot.isBuffering,
      seeking: snapshot.isSeeking,
      rate: snapshot.rate,
    );
    danmaku.releaseRasterCache();
  }

  void _resumeCommentPresentation() {
    if (!_ownerVisible || !commentsEnabled || _audioOnly) return;
    final snapshot = snapshots.value;
    // Hidden time is not a paused animation. Rebuild only the current media
    // window so comments seen before hiding cannot resume with a stale age.
    danmaku.seekConfirmed(snapshot.position);
    _syncDanmaku(snapshot);
    _commentWindowEnd = null;
    _ensureComments(snapshot.position);
  }

  void _syncDanmaku(PlaybackSnapshot snapshot) {
    final discontinuity = danmaku.sync(
      confirmedPosition: snapshot.position,
      playing: !_audioOnly && snapshot.phase == PlaybackPhase.playing,
      buffering: snapshot.isBuffering,
      seeking: snapshot.isSeeking,
      rate: snapshot.rate,
    );
    if (discontinuity) _commentWindowEnd = null;
  }

  Future<void> open(
    VideoDetail? video,
    VideoPart? selected, {
    int? quality,
    bool force = false,
    Duration? position,
    bool? desiredPlaying,
    double? rate,
    double? volume,
    ContentPlaybackTarget? target,
    String? title,
    PlaybackVoice? voice,
    AudioQualityPreference? audioQuality,
    int? liveLine,
    LiveStreamPreference? liveStream,
    RecommendationPlaybackContext? recommendation,
  }) => _open(
    video,
    selected,
    quality: quality ?? _defaultQuality(target, _settings),
    manualQuality: quality != null,
    force: force,
    position: position,
    desiredPlaying: desiredPlaying,
    rate: rate,
    volume: volume,
    target: target,
    title: title,
    voice: voice,
    audioQuality: audioQuality,
    liveLine: liveLine,
    liveLinePinned: liveLine != null ? true : null,
    liveStream: liveStream,
    recommendation: recommendation,
  );

  Future<void> _open(
    VideoDetail? video,
    VideoPart? selected, {
    required int quality,
    bool? manualQuality,
    bool force = false,
    Duration? position,
    bool? desiredPlaying,
    double? rate,
    double? volume,
    ContentPlaybackTarget? target,
    String? title,
    PlaybackVoice? voice,
    AudioQualityPreference? audioQuality,
    int? liveLine,
    bool? liveLinePinned,
    LiveStreamPreference? liveStream,
    bool allowColorFallback = true,
    bool reuseForQualitySwitch = false,
    PlaybackMedia? incompatibleMedia,
    Duration? startupBudget,
    PlaybackMedia? retryMedia,
    StarvedTrack? starvedTrack,
    bool manualPlay = false,
    bool refreshUrls = false,
    PlaybackMedia? selectedLiveMedia,
    RecommendationPlaybackContext? recommendation,
    bool useRouteAttribution = false,
    _FeaturedVisit? featuredVisit,
  }) async {
    if (_disposed || _closing) return;
    if (target == null && (video == null || selected == null)) return;
    _featuredWaitingForPanel = false;
    if (!force &&
        _audioOnly ==
            (_listeningMode.enabled && target is! LivePlaybackTarget) &&
        detail?.summary.id == video?.summary.id &&
        part?.playbackKey == selected?.playbackKey &&
        contentTarget == target &&
        (_resolving || (error == null && media != null))) {
      _restoreFeaturedPresentation(video, selected, target);
      return;
    }
    final openingFeatured = target == null && _isFeaturedClip(video, selected);
    final nextFeaturedClip = openingFeatured
        ? (video!.summary.id, selected!.cid)
        : null;
    if (_featuredComments?.clip != nextFeaturedClip) _cancelFeaturedComments();
    if (nextFeaturedClip == null) {
      _featuredPresentation = null;
      _featuredSwipePreview = null;
      unawaited(featuredStandby?.clear(owner: this));
      _discardFeaturedPaused();
    }
    final outgoingClip = _featuredPlaying?.$1;
    final canPark =
        nextFeaturedClip != null &&
        outgoingClip != null &&
        nextFeaturedClip != outgoingClip &&
        !_audioOnly &&
        _playbackAllowed &&
        _canParkFeaturedEngine(engine, media);
    final openingSettings = _settings;
    var featuredProfile = _featuredProfile;
    var resumeFeaturedMedia = _usableFeaturedVisit(
      featuredVisit,
      featuredProfile,
    );
    _featuredPlaying = null;
    _featuredWaitingForBuffer = false;
    _featuredBufferSample = null;
    final generation = ++_generation;
    _manualAudioRevision = manualPlay ? _audioIntentRevision : null;
    _audioUnavailable = false;
    _liveDisconnected = false;
    _roomOffline = false;
    _livePausedAt = null;
    final failedRoute = retryMedia == null || refreshUrls ? null : _vodRoute;
    _vodRoute = null;
    _routeObservation = null;
    _confirmRoute = null;
    _routeProgress = null;
    _cancelRecovery();
    if (_interruptedGeneration != null) unawaited(_releaseAudioFocus());
    _reopening = retryMedia != null;
    _vodRecoveryPosition = retryMedia != null && target is! LivePlaybackTarget
        ? position ?? Duration.zero
        : null;
    if (retryMedia == null) {
      _liveReadRetries.clear();
      _liveCacheRecoveryUsed = false;
    }
    final openBudget = startupBudget ?? const Duration(seconds: 35);
    _allowColorFallback = allowColorFallback;
    final requestedAudioOnly =
        _listeningMode.enabled && target is! LivePlaybackTarget;
    _audioOnly = requestedAudioOnly;
    if (_ownsSleepTimer && target is LivePlaybackTarget) sleepTimer.cancel();
    sleepTimer.checkDeadline();
    // Capture source settings together; a preference change during resolution
    // applies to the next open rather than half of this source generation.
    final retryCodec = refreshUrls && retryMedia != null
        ? VideoCodecPreference.fromCodec(retryMedia.video.codec)
        : null;
    final preferredCodec = allowColorFallback
        ? retryCodec ?? _settings.preferredVideoCodec
        : VideoCodecPreference.h264;
    final videoDecoding = switch (_settings.videoDecoding) {
      VideoDecodingPreference.automatic => VideoDecodingMode.automatic,
      VideoDecodingPreference.software => VideoDecodingMode.software,
    };
    _sponsorCancellation?.cancel();
    sponsorSegments = const [];
    _sponsorState = SponsorLoadState.idle;
    sponsorMessage = null;
    _skippedSponsors.clear();
    _sponsorSeeking = false;
    _sourceCancellation?.cancel();
    _subtitleCancellation?.cancel();
    for (final token in _segmentRequests.values) {
      token.cancel();
    }
    _segmentRequests.clear();
    _segments.clear();
    _sentComments.clear();
    _commentRefreshRequest = null;
    _failedSegments.clear();
    _prefetchFailedSegments.clear();
    _commentWindowEnd = null;
    final savedProgress = startupDiagnostics.measure(
      generation,
      PlaybackStartupStage.saveProgress,
      _saveProgress,
    );
    _localResumeFailed = false;
    final samePart =
        detail?.summary.id == video?.summary.id &&
        part?.playbackKey == selected?.playbackKey &&
        contentTarget == target;
    // A quality/voice switch or retry can keep the provisional position, but
    // cancelling its read does not make that position safe to upload.
    _cancelCloudResume(
      keepUnverified:
          samePart &&
          !useRouteAttribution &&
          position != null &&
          sourceMatchesAccount,
    );
    final resumeRevision = _resumeRevision;
    final mediaReady = Completer<bool>();
    final cancellation = RequestCancellation();
    _sourceCancellation = cancellation;
    if (!samePart) _superResolutionOverride = null;
    if (!samePart || requestedAudioOnly) _suppressedVolume = null;
    _audioQuality = audioQuality ?? (samePart ? _audioQuality : null);
    final requestedAudioQuality = _audioQuality;
    _liveLinePinned = liveLinePinned ?? (samePart && _liveLinePinned);
    final requestedLiveLine = target is LivePlaybackTarget
        ? liveLine ?? (samePart ? _liveLine : 0)
        : 0;
    final requestedLiveStream = target is LivePlaybackTarget
        ? liveStream ??
              (samePart
                  ? _liveStreamPreference
                  : _settings.liveStreamPreference)
        : LiveStreamPreference.automatic;
    _voice = target == null
        ? voice ?? (samePart ? _voice : const PlaybackVoice.original())
        : const PlaybackVoice.original();
    if (!samePart) _voices = const [];
    if (desiredPlaying != null) {
      _desiredPlaying = desiredPlaying;
    } else if (!samePart) {
      _desiredPlaying = true;
      _manualSubtitleKey = null;
    }
    if (sleepTimer.elapsed) _desiredPlaying = false;
    final oldRate =
        rate ??
        (samePart && media != null
            ? _temporaryRateOriginal ?? snapshots.value.rate
            : _rateMemory.rateFor(_settings.defaultPlaybackRate));
    _temporaryRateOriginal = null;
    _temporaryRateGeneration = null;
    _temporaryRateRevision++;
    final oldVolume =
        volume ??
        (samePart && media != null
            ? snapshots.value.volume
            : _volumeMemory.volumeFor(_settings.defaultVolume));
    _openingPosition = position;
    _openingRate = oldRate;
    _openingVolume = oldVolume;
    _quality = quality;
    _manualQuality = manualQuality ?? _manualQuality;
    _liveLine = requestedLiveLine;
    _liveStreamPreference = requestedLiveStream;
    final nextRecommendation =
        recommendation ??
        (!useRouteAttribution && detail?.summary.id == video?.summary.id
            ? _recommendation
            : null);
    final attribution =
        nextRecommendation?.matches(
              video?.summary.id.value ?? '',
              sessionEpoch(),
              episode: target is PgcPlaybackTarget ? target.episodeId : null,
            ) ==
            true
        ? nextRecommendation
        : null;
    _mobileTiming?.suspend(_historyNow());
    if (!samePart || !identical(_recommendation, attribution)) {
      _mobileTiming = null;
      _historyStartedAtSeconds = null;
    }
    _recommendation = attribution;
    detail = video;
    part = selected;
    contentTarget = target;
    contentTitle = title;
    media = null;
    error = null;
    auxiliaryMessage = null;
    subtitleTracks = const [];
    subtitleCues = const [];
    subtitleLoading = false;
    subtitleMessage = null;
    _clearTimeline();
    selectedSubtitle = -1;
    _scope = accountScope();
    _epoch = sessionEpoch();
    final sourceScope = _scope;
    final sourceEpoch = _epoch;
    final networkRevision = _networkRevision;
    final health =
        target is! LivePlaybackTarget &&
            target is! OfflinePlaybackTarget &&
            playbackNetwork?.value != PlaybackNetwork.offline &&
            _settings.mediaCdn == MediaCdnPreference.automatic
        ? vodRouteHealth
        : null;
    int? network;
    void readNetwork() {
      if (health == null) return;
      unawaited(health.readNetwork().then((value) => network = value));
    }

    if (failedRoute != null || health?.hasObservations == true) readNetwork();
    bool isCurrent() =>
        generation == _generation &&
        !_disposed &&
        !_closing &&
        !cancellation.isCancelled &&
        sourceScope == accountScope() &&
        sourceEpoch == sessionEpoch();
    _resolving = true;
    _awaitingOpen = generation;
    danmaku.replaceEvents(const []);
    _notify();
    Duration? nativeOpenStarted;
    PlaybackMedia? compatibilityMedia;
    var heldForSwitch = false;
    try {
      await savedProgress;
      if (!isCurrent()) return;
      // Saving the previous source must finish before reading its local resume
      // record. Release, resolution and that read otherwise share no state.
      final scope = _scope;
      Future<Duration?> readLocalResume(VideoId id, String cid) async {
        try {
          return await startupDiagnostics.measure(
            generation,
            PlaybackStartupStage.localResumeRead,
            () => progress.read(scope, id, cid),
          );
        } catch (_) {
          if (isCurrent()) {
            _localResumeFailed = true;
            auxiliaryMessage = '本地进度读取失败，本次仍可继续播放';
          }
          return null;
        }
      }

      final requestedVoice = _voice;
      final readResume =
          !isLive &&
          position == null &&
          _settings.resumePlayback &&
          video != null &&
          selected != null;
      final previousEngine = engine;
      var parked = false;
      final stopped = startupDiagnostics.measure(
        generation,
        PlaybackStartupStage.stopPrevious,
        () async {
          if (retryMedia != null) {
            await previousEngine.pause();
          } else if (reuseForQualitySwitch && samePart && !openingFeatured) {
            // Keep one silent backend during resolution. The engine still
            // checks its native configuration before resetting the source.
            heldForSwitch = true;
            await previousEngine.pause();
          } else if (canPark) {
            parked = await _parkFeaturedEngine(previousEngine, isCurrent);
          } else {
            await previousEngine.stop();
          }
        },
      );
      final contentResolver = contentRepository;
      Future<PlaybackMedia> resolveMedia() => startupDiagnostics.measure(
        generation,
        PlaybackStartupStage.resolve,
        () async {
          if (retryMedia != null && !refreshUrls) return retryMedia;
          if (selectedLiveMedia != null) return selectedLiveMedia;
          if (resumeFeaturedMedia) {
            return featuredVisit!.media;
          }
          if (target is LivePlaybackTarget &&
              quality == AppSettings.networkLiveQuality) {
            quality = await defaultLiveQuality?.call() ?? 10000;
            if (!isCurrent()) {
              throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
            }
            _quality = quality;
          }
          if (target != null) {
            if (contentResolver == null) {
              throw const AppFailure(AppFailureKind.playback, '内容播放服务未配置');
            }
            if (target is LivePlaybackTarget &&
                contentResolver is LiveStreamPlaybackRepository) {
              return (contentResolver as LiveStreamPlaybackRepository)
                  .resolveLive(
                    target,
                    quality: quality,
                    preference: requestedLiveStream,
                    cancellation: cancellation,
                  );
            }
            return contentResolver.resolve(
              target,
              quality: quality,
              preferredCodec: preferredCodec,
              cancellation: cancellation,
            );
          } else if (video != null && selected != null) {
            final resolver = repository;
            // Explicit voice selection bypasses speculative playurl responses,
            // including when refreshing the original audio.
            if ((refreshUrls || !requestedVoice.isOriginal) &&
                resolver is VoicePlaybackRepository) {
              return (resolver as VoicePlaybackRepository).resolveVoice(
                video.summary.id,
                selected.cid,
                voice: requestedVoice,
                quality: quality,
                preferredCodec: preferredCodec,
                cancellation: cancellation,
              );
            } else {
              return repository.resolve(
                video.summary.id,
                selected.cid,
                quality: quality,
                preferredCodec: preferredCodec,
                cancellation: cancellation,
              );
            }
          } else {
            throw const AppFailure(AppFailureKind.playback, '缺少播放内容');
          }
        },
      );
      final resolution = resolveMedia();
      // Start the existing subtitle/chapter request behind playurl. Never
      // include it in the operations required to open the native source.
      final metadata = metadataRepository;
      Future<PlaybackMetadata>? openingMetadata;
      PlaybackMetadata? readyMetadata;
      if (readResume &&
          target == null &&
          scope.startsWith('user:') &&
          metadata != null) {
        openingMetadata = Future.sync(
          () => metadata.metadata(video, selected, cancellation: cancellation),
        );
        // Observe errors immediately, even if resolution fails or the source
        // changes. Both consumers still see the original result or failure.
        openingMetadata.then<void>((value) {
          readyMetadata = value;
        }).ignore();
      }
      // Resolution initializes the repository's source context synchronously.
      // Fetch the preview index alongside it, without delaying playback.
      unawaited(ensureStoryboard());
      Duration? localResume;
      late PlaybackMedia resolved;
      // Attach handlers to every operation immediately, and settle all of them
      // even on error. No new native source can open before release finishes.
      await Future.wait<void>([
        stopped,
        resolution.then<void>((value) {
          resolved = requestedAudioQuality == null
              ? value
              : value.selectAudioQuality(requestedAudioQuality);
          compatibilityMedia = resolved;
        }),
        if (readResume)
          readLocalResume(video.summary.id, selected.cid).then<void>((value) {
            localResume = value;
          }),
      ]);
      if (!isCurrent()) return;
      // A network handover can race playurl. Re-evaluate an implicit default
      // once before opening any media. Recovery and manual choices stay pinned.
      if (manualQuality == false &&
          playbackNetwork != null &&
          target is! OfflinePlaybackTarget) {
        final latest = _defaultQuality(target, openingSettings);
        if (latest != quality) {
          _quality = quality = latest;
          featuredProfile = _featuredProfile;
          resumeFeaturedMedia = false;
          final replacement = await resolveMedia();
          if (!isCurrent()) return;
          resolved = requestedAudioQuality == null
              ? replacement
              : replacement.selectAudioQuality(requestedAudioQuality);
          compatibilityMedia = resolved;
        }
      }
      if (heldForSwitch && !_ordinaryDash(resolved)) {
        heldForSwitch = false;
        await previousEngine.stop();
        if (!isCurrent()) return;
      }
      // A compatibility request may resolve back to the only available
      // representation. Changing the CDN cannot fix its color format.
      if (incompatibleMedia != null &&
          (resolved.isDolbyVision && incompatibleMedia.isDolbyVision ||
              resolved.quality == incompatibleMedia.quality &&
                  resolved.video.codec == incompatibleMedia.video.codec)) {
        throw const AppFailure(
          AppFailureKind.playback,
          '当前设备无法正确显示此视频格式，未取得兼容视频流',
        );
      }
      // A user may enable resume while resolution is pending. Preserve that
      // intent without treating an unread local record as a cache miss.
      if (!readResume &&
          !isLive &&
          position == null &&
          _seekTargetGeneration != generation &&
          _settings.resumePlayback &&
          video != null &&
          selected != null) {
        localResume = await readLocalResume(video.summary.id, selected.cid);
        if (!isCurrent()) return;
      }
      Duration? pendingSeek() {
        final target = _seekTargetGeneration == generation ? _seekTarget : null;
        if (target != null &&
            resolved.duration > Duration.zero &&
            target > resolved.duration) {
          return resolved.duration;
        }
        return target;
      }

      var resume = isLive
          ? Duration.zero
          : pendingSeek() ??
                position ??
                (_settings.resumePlayback && video != null && selected != null
                    ? _resumePosition(
                        localResume,
                        resolved,
                        generation,
                        cancellation,
                        mediaReady.future,
                        resumeRevision,
                        metadataPosition: readyMetadata?.positionFor(scope),
                        readMetadata: target == null && metadata != null
                            ? () => openingMetadata ??= metadata.metadata(
                                video,
                                selected,
                                cancellation: cancellation,
                              )
                            : null,
                      )
                    : Duration.zero);
      if (!isCurrent()) return;
      _openingPosition = resume;
      if (nextFeaturedClip != null &&
          !requestedAudioOnly &&
          _ownerVisible &&
          commentsEnabled) {
        _loadFeaturedOpeningComments(nextFeaturedClip, resume);
      }
      final candidates = isLive || target is OfflinePlaybackTarget
          ? const <VodRoute>[]
          : vodRoutes(resolved, audioOnly: requestedAudioOnly);
      VodRoute? choose(VodRoute? exclude) => selectVodRoute(
        candidates,
        media: resolved,
        health: health,
        scope: sourceScope,
        epoch: sourceEpoch,
        network: networkRevision == _networkRevision ? network : null,
        exclude: exclude,
        starvedTrack: starvedTrack,
      );
      var route = choose(failedRoute) ?? candidates.firstOrNull;
      var replaced = failedRoute;
      selectSource() => selectPlaybackSource(
        resolved,
        requestedAudioOnly: requestedAudioOnly,
        isLive: isLive,
        requestedLiveLine: requestedLiveLine,
        vodRoute: route,
      );
      final initial = selectSource();
      final liveLineIndex = initial.liveLineIndex;
      var source = initial.source;
      final canSwitchRoute = candidates.length > 1;
      // A matching standby failure and a foreground failure share the same
      // recovery allowance, route diagnostics and sustained playback check.
      ResolvedMediaSource? switchRoute() {
        if (!isCurrent() || _vodRecoveryUsed || !canSwitchRoute) return null;
        final attempted = route;
        if (attempted == null ||
            vodRouteNeedsRefresh(attempted, DateTime.now())) {
          return null;
        }
        _vodRecoveryPosition = resume;
        replaced = attempted;
        route = choose(attempted);
        if (network == null) readNetwork();
        source = selectSource().source;
        return source;
      }

      final canSwitchLive =
          isLive &&
          !_liveLinePinned &&
          !_liveCacheRecoveryUsed &&
          _liveReadRetries.length < 3 &&
          resolved.video.urls.toSet().length > 1;
      late final AndroidAudioOutput openedAudioOutput;
      late final PlaybackCacheLimits openedCacheLimits;
      Future<void> openSource() async {
        if (!isCurrent()) return;
        if (audioFocus != null) {
          await audioFocus!.configure(_settings.allowAudioMixing);
          if (!isCurrent()) return;
        }
        var playLive =
            isLive &&
            _playbackAllowed &&
            _desiredPlaying &&
            !sleepTimer.elapsed;
        if (playLive && audioFocus != null) {
          playLive = await _requestAudioFocus(generation, opening: true);
          if (!isCurrent()) return;
        }
        if (isLive) _openingLiveGeneration = generation;
        openedAudioOutput = _settings.androidAudioOutput;
        openedCacheLimits = _settings.playbackCacheLimits(live: isLive);
        OpenOptions optionsFor(Duration budget) => OpenOptions(
          startPosition: resume,
          play:
              playLive &&
              _playbackAllowed &&
              _desiredPlaying &&
              !sleepTimer.elapsed,
          rate: isLive ? 1 : oldRate,
          volume: temporarilyMuted
              ? 0
              : openingFeatured
              ? _featuredOpeningVolume
              : _tabMuted
              ? 0
              : oldVolume,
          audioGainDb: _audioGainFor(resolved),
          videoDecoding: videoDecoding,
          nativeVideoOutput:
              _settings.nativeVideoLayer &&
                  videoDecoding == VideoDecodingMode.automatic &&
                  videoEnhancements == noVideoEnhancements &&
                  !openingFeatured &&
                  !isLive &&
                  !_audioOnly
              ? NativeVideoOutputMode.layered
              : NativeVideoOutputMode.compatible,
          androidVideoOutput: switch (_settings.androidVideoOutput) {
            AndroidVideoOutputPreference.renderedTexture =>
              AndroidVideoOutputMode.renderedTexture,
            AndroidVideoOutputPreference.directTexture =>
              AndroidVideoOutputMode.directTexture,
            AndroidVideoOutputPreference.layeredSurface =>
              videoEnhancements == noVideoEnhancements && !openingFeatured
                  ? AndroidVideoOutputMode.layeredSurface
                  : AndroidVideoOutputMode.renderedTexture,
          },
          openTimeout: budget,
          hasNetworkAlternative:
              canSwitchLive || canSwitchRoute && !_vodRecoveryUsed,
          androidAudioOutput: openedAudioOutput,
          cacheLimits: openedCacheLimits,
          retainPresentation: retryMedia != null,
        );
        Duration remainingBudget() {
          final remaining =
              openBudget -
              ((startupNow?.call() ?? _clock.elapsed) - nativeOpenStarted!);
          if (remaining > Duration.zero) return remaining;
          throw const AppFailure(AppFailureKind.playback, '打开媒体超时');
        }

        if (openingFeatured && resolved.hasDolbyAudio) {
          _discardFeaturedPaused();
          await featuredStandby?.clear(owner: this).timeout(remainingBudget());
          if (parked && isCurrent()) await previousEngine.stop();
          parked = false;
          if (!isCurrent()) return;
        }
        final pausedEngine = _featuredPaused?.engine;
        if (_featuredOwner != null &&
            video != null &&
            selected != null &&
            target == null &&
            !requestedAudioOnly &&
            (requestedVoice.isOriginal || resumeFeaturedMedia) &&
            retryMedia == null &&
            await _useFeaturedEngine(
              video.summary.id,
              selected.cid,
              source,
              optionsFor(remainingBudget()),
              cancellation,
              isCurrent,
              remainingBudget: remainingBudget,
              onPrimaryFailure: switchRoute,
              park: parked ? outgoingClip : null,
              useVisited: resumeFeaturedMedia,
            )) {
          if (!isCurrent()) return;
          // A parked engine still owns its original pair, even if the CDN
          // health order has changed since it opened.
          if (resumeFeaturedMedia && identical(engine, pausedEngine)) {
            route = featuredVisit?.route ?? route;
          }
          _awaitingOpen = null;
          final target = pendingSeek();
          _seekTarget = null;
          if (target != null && target != resume) {
            await engine.seek(target).timeout(remainingBudget());
          }
          return;
        }
        if (openingFeatured) {
          // A speculative decoder whose source failed validation can still
          // be releasing its texture and audio output.
          await featuredStandby?.clear(owner: this).timeout(remainingBudget());
          await _retiringEngine?.timeout(remainingBudget());
        }
        if (parked && isCurrent() && identical(engine, previousEngine)) {
          await _openWithFeaturedEngine(
            previousEngine,
            outgoingClip!,
            isCurrent,
            remainingBudget,
          );
        }
        if (!isCurrent()) return;
        if (nextFeaturedClip != null) {
          _markFeaturedPresentation(nextFeaturedClip, engine);
          _notify();
        }
        if (!isCurrent()) return;
        // Preview release and featured handoff can outlive a manual seek.
        // From the first native open onwards the engine coalesces seeks.
        resume = pendingSeek() ?? resume;
        _openingPosition = resume;
        _seekTarget = null;
        _awaitingOpen = null;
        try {
          final options = optionsFor(remainingBudget());
          heldForSwitch = false;
          await engine.open(source, options);
        } on PlayerFailure catch (failure) {
          if (isCurrent() &&
              !_vodRecoveryUsed &&
              (failure.kind == PlayerFailureKind.networkOpen ||
                  (failure.kind == PlayerFailureKind.networkRejected &&
                      hasDirectedBackup(resolved, route)))) {
            final attempted = route;
            if (attempted != null &&
                vodRouteNeedsRefresh(attempted, DateTime.now())) {
              // Same-batch backups usually carry the same signatures.
              _vodRoute = attempted;
              rethrow;
            }
            if (switchRoute() == null) rethrow;
            await engine.open(source, optionsFor(remainingBudget()));
            return;
          }
          if (!isCurrent() ||
              _featuredPaused == null ||
              (failure.kind != PlayerFailureKind.nativePlayback &&
                  failure.kind != PlayerFailureKind.audioOutput)) {
            rethrow;
          }
          // A device can have fewer decoder/audio-output slots than expected.
          _discardFeaturedPaused();
          await _retiringEngine?.timeout(remainingBudget());
          await featuredStandby?.clear(owner: this).timeout(remainingBudget());
          if (!isCurrent()) rethrow;
          await engine.open(source, optionsFor(remainingBudget()));
        }
      }

      nativeOpenStarted = startupNow?.call() ?? _clock.elapsed;
      final previews = cardPreviews;
      await startupDiagnostics.measure(
        generation,
        PlaybackStartupStage.nativeOpen,
        previews == null || requestedAudioOnly
            ? openSource
            : () => previews.openForeground(
                openSource,
                releaseTimeout: openBudget,
              ),
      );
      if (!isCurrent()) return;
      media = resolved;
      _vodRoute = route;
      if (health != null &&
          canSwitchRoute &&
          networkRevision == _networkRevision) {
        _routeObservation = VodRouteObservation();
      }
      if (_vodRecoveryUsed) {
        _confirmRoute = () {
          _vodRecoveryPosition = null;
          if (engine case final PlaybackRouteControl control) {
            control.confirmNetworkRecovery(
              hasNetworkAlternative: canSwitchRoute,
            );
          }
          if ((replaced, route, network)
              case (final from?, final to?, final id?)
              when health != null &&
                  from != to &&
                  networkRevision == _networkRevision) {
            health.recovered(sourceScope, sourceEpoch, id, from, to);
          }
        };
      }
      if (onRouteOpened != null && (isLive || route != null)) {
        final videoUri = isLive
            ? resolved.video.urls[liveLineIndex]
            : route?.video;
        final audioUri = route?.audio;
        onRouteOpened?.call(engine.currentSnapshot.generation, (
          videoIndex: videoUri == null
              ? null
              : resolved.video.urls.indexOf(videoUri),
          audioIndex: audioUri == null
              ? null
              : resolved.audio?.urls.indexOf(audioUri),
          videoHost: videoUri == null
              ? null
              : Object.hash('cdn', videoUri.host),
          audioHost: audioUri == null
              ? null
              : Object.hash('cdn', audioUri.host),
          videoAction: resolved.video.directedRoutes[videoUri]?.action,
          audioAction: resolved.audio?.directedRoutes[audioUri]?.action,
          recovery: retryMedia != null || replaced != null,
        ));
      }
      if (requestedAudioQuality != null &&
          resolved.audioTracks.isNotEmpty &&
          resolved.audioQuality != requestedAudioQuality) {
        auxiliaryMessage = '所选音质当前不可用，已使用可用音轨';
      }
      if (isLive) {
        _liveLine = liveLineIndex;
        if (!requestedLiveStream.isAutomatic &&
            resolved.liveStream != null &&
            resolved.liveStream != requestedLiveStream) {
          auxiliaryMessage = '当前房间未提供偏好的直播流，已使用可用组合';
        }
        if (samePart && quality != 0 && resolved.quality != quality) {
          auxiliaryMessage =
              '该清晰度当前不可用，已切换到${resolved.qualityLabels[resolved.quality] ?? resolved.quality}';
        } else if (requestedLiveLine != liveLineIndex) {
          auxiliaryMessage = '所选直播线路不可用，已切换到${liveLineLabel(liveLineIndex)}';
        }
      }
      if (playbackNetwork?.value.isMobileData == true &&
          manualQuality == false &&
          !requestedAudioOnly &&
          quality > 0 &&
          target is! OfflinePlaybackTarget &&
          resolved.quality > quality) {
        auxiliaryMessage = '片源未提供所选清晰度，当前画质高于移动数据设置';
      }
      final openedRoute = route;
      if (playbackNetwork?.value == PlaybackNetwork.mobile &&
          openedRoute != null &&
          usesOrdinaryFallback(resolved, openedRoute)) {
        auxiliaryMessage = '已切回普通线路，可能消耗通用流量';
      }
      if (target == null) {
        _voice = resolved.voice;
        _voices = resolved.voices;
      }
      _mediaGeneration = generation;
      _resolving = false;
      if (openingFeatured) {
        final snapshot = engine.currentSnapshot;
        danmaku.seekConfirmed(snapshot.position);
        _syncDanmaku(snapshot);
        _ensureComments(snapshot.position);
      }
      _finishFeaturedSwipePreview(nextFeaturedClip);
      final cacheLimits = _settings.playbackCacheLimits(live: isLive);
      if (openedAudioOutput != _settings.androidAudioOutput) {
        await _applyAndroidAudioOutput(_settings.androidAudioOutput);
        if (!isCurrent()) return;
      }
      if (cacheLimits != openedCacheLimits) {
        await _applyCacheLimits(cacheLimits);
        if (!isCurrent()) return;
      }
      // Settings may have changed while the native source was opening.
      // Apply the latest mode before restoring the user's play intent.
      await _applyAudioGain();
      if (!isCurrent()) return;
      if (!openingFeatured) {
        danmaku.seekConfirmed(engine.currentSnapshot.position);
      }
      await startupDiagnostics.measure(
        generation,
        PlaybackStartupStage.playAndAudioReady,
        _syncPlayback,
      );
      if (!isCurrent()) return;
      _reportProgress();
      if (nextFeaturedClip != null && _featuredOwner != null) {
        _featuredPlaying = (nextFeaturedClip, featuredProfile);
        _captureOwner();
        _prepareFeaturedNeighbor();
      }
      _notify();
      mediaReady.complete(true);
      _ensureComments(engine.currentSnapshot.position);
      if (!isLive && video != null && selected != null) {
        unawaited(
          _loadSubtitleTracks(
            generation,
            video,
            selected,
            cancellation,
            openingMetadata,
          ),
        );
      }
      unawaited(_loadSponsorSegments());
    } on AppFailure catch (failure) {
      if (isCurrent() && failure.kind != AppFailureKind.cancelled) {
        _error = (
          message: failure.message,
          video: failure.kind == AppFailureKind.playback,
        );
        _resolving = false;
        _notify();
      }
    } on PlayerFailure catch (failure) {
      if (isCurrent()) {
        if (resumeFeaturedMedia && nextFeaturedClip != null) {
          _featuredVisits.remove(nextFeaturedClip);
          if (_featuredPaused?.clip == nextFeaturedClip) {
            _discardFeaturedPaused();
          }
          final remaining =
              openBudget -
              ((startupNow?.call() ?? _clock.elapsed) -
                  (nativeOpenStarted ?? Duration.zero));
          if (remaining > Duration.zero) {
            await _open(
              video,
              selected,
              quality: quality,
              force: true,
              position: _openingPosition,
              desiredPlaying: _desiredPlaying,
              rate: _openingRate,
              volume: _openingVolume,
              target: target,
              title: title,
              voice: _voice,
              audioQuality: requestedAudioQuality,
              startupBudget: remaining,
              allowColorFallback: allowColorFallback,
              recommendation: recommendation,
            );
            return;
          }
        }
        if (failure.kind == PlayerFailureKind.unsupportedVideoColor &&
            allowColorFallback &&
            !isLive &&
            target is! OfflinePlaybackTarget) {
          final original = compatibilityMedia;
          final candidates =
              original?.qualities
                  .where(
                    (candidate) =>
                        candidate != 126 &&
                        candidate > 0 &&
                        candidate <= original.quality,
                  )
                  .toList()
                ?..sort((a, b) => b.compareTo(a));
          final fallbackQuality =
              candidates?.firstOrNull ?? (quality < 80 ? quality : 80);
          final remaining =
              openBudget -
              ((startupNow?.call() ?? _clock.elapsed) -
                  (nativeOpenStarted ?? Duration.zero));
          if (remaining <= Duration.zero) {
            _error = (message: failure.message, video: true);
            _resolving = false;
            _notify();
            return;
          }
          final fallbackGeneration = _generation + 1;
          await _open(
            video,
            selected,
            quality: fallbackQuality,
            force: true,
            position: _openingPosition ?? position,
            desiredPlaying: _desiredPlaying,
            rate: _openingRate,
            volume: _openingVolume,
            target: target,
            title: title,
            voice: _voice,
            audioQuality: requestedAudioQuality,
            allowColorFallback: false,
            incompatibleMedia: original,
            startupBudget: remaining,
          );
          if (!_disposed &&
              _generation == fallbackGeneration &&
              error == null) {
            auxiliaryMessage = '当前设备无法正确显示所选视频格式，已使用兼容视频流';
            _notify();
          }
          return;
        }
        if (failure.kind == PlayerFailureKind.unsupportedVideoColor) {
          _error = (
            message: target is OfflinePlaybackTarget
                ? '当前设备无法正确显示此离线视频的杜比视界格式'
                : '当前设备无法正确显示此视频格式，未取得兼容视频流',
            video: true,
          );
        } else {
          _setPlayerError(failure, offlineMessage: '无法播放本地视频，文件可能无法解码或已不可访问');
        }
        _resolving = false;
        // A reconnect can itself reach EOF before the first frame. Each such
        // open goes through the same rolling live-read budget.
        if (retryMedia == null || isLive) {
          _scheduleNetworkRetry(
            failure.kind,
            failure.generation,
            compatibilityMedia,
          );
        }
        _notify();
      }
    } catch (_) {
      if (isCurrent()) {
        _error = (
          message: contentTarget is OfflinePlaybackTarget
              ? '无法打开本地视频，请确认文件存在且格式受支持'
              : '播放准备失败，请检查网络后重试',
          video: nativeOpenStarted != null,
        );
        _resolving = false;
        _notify();
      }
    } finally {
      if (_awaitingOpen == generation) {
        _awaitingOpen = null;
        _seekTarget = null;
      }
      if (_openingLiveGeneration == generation) _openingLiveGeneration = null;
      if (isCurrent()) _finishFeaturedSwipePreview(nextFeaturedClip);
      if (isCurrent() &&
          (error != null || !_desiredPlaying) &&
          _interruptedGeneration == null) {
        unawaited(_releaseAudioFocus());
      }
      if (isCurrent() && _reopening) {
        _reopening = false;
        _notify();
      }
      if (!mediaReady.isCompleted) mediaReady.complete(false);
      if (heldForSwitch && isCurrent()) await _command(engine.stop);
    }
  }

  void _observeRoute(PlaybackSnapshot value) {
    final score = _routeObservation?.observe(value);
    if (score == null) return;
    _routeObservation = null;
    final route = _vodRoute;
    final health = vodRouteHealth;
    if (score <= 0 || route == null || health == null) return;
    final generation = _generation;
    final revision = _networkRevision;
    unawaited(
      health.recordStable(
        _scope,
        _epoch,
        route,
        score,
        () =>
            !_disposed &&
            !_closing &&
            generation == _generation &&
            revision == _networkRevision &&
            sourceMatchesAccount &&
            _settings.mediaCdn == MediaCdnPreference.automatic,
      ),
    );
  }

  void _onSnapshot(PlaybackSnapshot value) {
    if (_disposed || value.generation != engine.currentSnapshot.generation) {
      return;
    }
    sleepTimer.checkDeadline();
    if (_suppressedVolume case final volume?) {
      value = value.copyWith(volume: volume);
    }
    final previous = snapshots.value;
    if ((_confirmRoute, _vodRecoveryPosition) case (
      final confirm?,
      final stalledAt?,
    )) {
      if (!_desiredPlaying ||
          !_playbackAllowed ||
          !sourceMatchesAccount ||
          value.isSeeking ||
          value.isBuffering ||
          value.phase != PlaybackPhase.playing ||
          !value.desiredPlaying ||
          value.position < stalledAt ||
          value.position < previous.position) {
        _routeProgress = null;
      } else {
        // Count each position delta at the speed that was in effect.
        final progress = _routeProgress;
        final start = progress?.start ?? value.position;
        final elapsed = progress == null
            ? Duration.zero
            : progress.elapsed +
                  (value.position - previous.position) * (1 / previous.rate);
        _routeProgress = (start: start, elapsed: elapsed);
        final replenished =
            value.buffered - value.position >=
            const Duration(seconds: 3) * value.rate;
        if (value.position - start >= const Duration(seconds: 4) &&
            (replenished || elapsed >= const Duration(seconds: 4))) {
          _confirmRoute = null;
          confirm();
        }
      }
    }
    final previousPhase = previous.phase;
    final enteredEnded =
        value.phase == PlaybackPhase.ended &&
        snapshots.value.phase != PlaybackPhase.ended;
    snapshots.value = value;
    if (!_resolving && media != null) {
      _observeMobilePlayback(value);
      if (_routeObservation != null) _observeRoute(value);
      // Give the foreground reader priority over a competing hover preview.
      // Let mpv keep its current connection and resume in place.
      if (value.isBuffering &&
          !previous.isBuffering &&
          previous.phase == PlaybackPhase.playing &&
          value.desiredPlaying &&
          !value.isSeeking &&
          _playbackAllowed &&
          _desiredPlaying &&
          contentTarget is! OfflinePlaybackTarget &&
          !_audioOnly &&
          value.buffered - value.position <
              const Duration(seconds: 1) * value.rate) {
        unawaited(cardPreviews?.stop());
      }
    }
    if (_featuredWaitingForBuffer && _canStartFeaturedPreparation(value)) {
      _prepareFeaturedNeighbor(bufferReady: true);
    } else if (_featuredPlaying case (final clip, _)
        when value.isBuffering &&
            !previous.isBuffering &&
            !value.isSeeking &&
            _featuredSwipePreview == null &&
            _isFeaturedCurrent(clip) &&
            featuredStandby?.cancelPending(owner: this) == true) {
      _featuredBufferSample = null;
      _featuredWaitingForBuffer = true;
    }
    if (previous.duration != value.duration && value.duration > Duration.zero) {
      unawaited(ensureHighEnergy());
    }
    if (enteredEnded && !_resolving && canResumeLive) _liveDisconnected = true;
    if (enteredEnded && !_resolving && !canResumeLive) {
      // Both a disconnected live reader and a finished broadcast can deliver
      // a plain EOF. The room status distinguishes them for every live format.
      final recovering =
          isLive &&
          isRoomLive != null &&
          _scheduleNetworkRetry(
            PlayerFailureKind.liveReadTerminated,
            value.generation,
            media,
          );
      if (!recovering) {
        _desiredPlaying = false;
        unawaited(_releaseAudioFocus());
      }
    }
    if (_ownerVisible &&
        commentsEnabled &&
        (previous.position != value.position ||
            previous.phase != value.phase ||
            previous.isBuffering != value.isBuffering ||
            previous.isSeeking != value.isSeeking ||
            previous.rate != value.rate ||
            previous.generation != value.generation)) {
      _syncDanmaku(value);
    }
    if (!_resolving && media != null) {
      // Remember real playback even while the resume read is pending. History
      // is sent in whole seconds, so do not echo the original local second.
      final start = _unverifiedStart;
      if (start != null &&
          (enteredEnded || _advancedFromLocal(start, previous, value))) {
        _unverifiedStart = null;
      }
      if (value.phase == PlaybackPhase.playing ||
          enteredEnded ||
          value.phase == PlaybackPhase.paused &&
              previousPhase == PlaybackPhase.playing) {
        _reportProgress(
          force: enteredEnded || value.phase == PlaybackPhase.paused,
        );
      }
      _ensureComments(value.position);
      _maybeSkipSponsor();
      if (_clock.elapsed - _lastSaved >= const Duration(seconds: 5)) {
        _lastSaved = _clock.elapsed;
        unawaited(_saveProgress(report: false));
      }
      if (enteredEnded) unawaited(_saveProgress(report: false));
    }
  }

  bool _advancedFromLocal(
    Duration start,
    PlaybackSnapshot previous,
    PlaybackSnapshot current,
  ) =>
      current.position.inSeconds > start.inSeconds &&
      current.position.inSeconds > previous.position.inSeconds &&
      current.generation == previous.generation &&
      previous.phase == PlaybackPhase.playing &&
      previous.desiredPlaying &&
      (current.phase == PlaybackPhase.playing ||
          current.phase == PlaybackPhase.paused) &&
      !previous.isBuffering &&
      !current.isBuffering &&
      !previous.isSeeking &&
      !current.isSeeking &&
      !_sponsorSeeking &&
      _seekTarget == null;

  Future<void> _saveProgress({bool report = true}) async {
    // Neither the provisional local position nor zero is a confirmed resume.
    if (_cloudResumeCancellation != null) return;
    if (_localResumeFailed && snapshots.value.position == Duration.zero) return;
    if (report) _reportProgress(force: true);
    final generation = _generation;
    final video = detail;
    final selected = part;
    final snapshot = snapshots.value;
    final scope = _scope;
    if (isLive ||
        video == null ||
        selected == null ||
        media == null ||
        snapshot.duration <= Duration.zero) {
      return;
    }
    try {
      await progress.write(
        scope,
        video.summary,
        selected,
        snapshot.position,
        snapshot.duration,
        episodeId: switch (contentTarget) {
          PgcPlaybackTarget(:final episodeId) => episodeId,
          OfflinePlaybackTarget(:final episodeId) => episodeId,
          _ => null,
        },
      );
    } catch (_) {
      if (generation == _generation && !_closing) {
        auxiliaryMessage = '本地进度保存失败，本次仍可继续播放';
        _notify();
      }
    }
  }

  PlaybackHistoryTarget? get _historyTarget {
    final video = detail;
    final selected = part;
    if (isLive ||
        contentTarget is OfflinePlaybackTarget ||
        (contentTarget is CoursePlaybackTarget && video?.aid == null) ||
        video == null ||
        selected == null ||
        !video.summary.id.isValid ||
        !RegExp(r'^[1-9][0-9]*$').hasMatch(selected.cid)) {
      return null;
    }
    return PlaybackHistoryTarget(
      video.summary.id,
      selected.cid,
      aid: video.aid,
      courseAid: contentTarget is CoursePlaybackTarget ? video.aid : null,
      episodeId: switch (contentTarget) {
        PgcPlaybackTarget(:final episodeId) ||
        CoursePlaybackTarget(:final episodeId) => episodeId,
        _ => null,
      },
      seasonId: switch (contentTarget) {
        PgcPlaybackTarget(:final seasonId) => seasonId,
        CoursePlaybackTarget(:final seasonId) => seasonId,
        _ => null,
      },
    );
  }

  Duration _resumePosition(
    Duration? local,
    PlaybackMedia resolved,
    int generation,
    RequestCancellation cancellation,
    Future<bool> mediaReady,
    int resumeRevision, {
    Duration? metadataPosition,
    Future<PlaybackMetadata> Function()? readMetadata,
  }) {
    final scope = _scope;
    final epoch = _epoch;
    if (generation != _generation ||
        cancellation.isCancelled ||
        scope != accountScope() ||
        epoch != sessionEpoch()) {
      return Duration.zero;
    }
    final history = historyRepository;
    final target = _historyTarget;
    if (target == null ||
        !scope.startsWith('user:') ||
        !_settings.resumePlayback ||
        resumeRevision != _resumeRevision) {
      return local ?? Duration.zero;
    }
    final cloud =
        _cloudStart(resolved.cloudPosition, resolved.duration) ??
        _cloudStart(metadataPosition, resolved.duration);
    if (cloud != null) return cloud;
    final Future<Duration?> Function() read;
    final cloudCancellation = RequestCancellation();
    if (readMetadata != null) {
      read = () async => (await readMetadata()).positionFor(scope);
    } else if (history != null) {
      read = () =>
          history.read(target, scope: scope, cancellation: cloudCancellation);
    } else {
      return local ?? Duration.zero;
    }
    cancellation.onCancel(cloudCancellation.cancel);
    _cloudResumeCancellation = cloudCancellation;
    _unverifiedStart = local ?? Duration.zero;
    unawaited(
      _resumeFromCloud(
        read,
        local ?? Duration.zero,
        resolved.duration,
        generation,
        scope,
        epoch,
        cloudCancellation,
        mediaReady,
        resumeRevision,
      ),
    );
    return local ?? Duration.zero;
  }

  void _cancelCloudResume({bool keepUnverified = false}) {
    _resumeRevision++;
    _cloudResumeCancellation?.cancel();
    _cloudResumeCancellation = null;
    if (!keepUnverified) _unverifiedStart = null;
  }

  Future<void> _resumeFromCloud(
    Future<Duration?> Function() read,
    Duration provisional,
    Duration duration,
    int generation,
    String scope,
    int epoch,
    RequestCancellation cancellation,
    Future<bool> mediaReady,
    int resumeRevision,
  ) async {
    bool current() =>
        !_disposed &&
        !_closing &&
        generation == _generation &&
        scope == accountScope() &&
        epoch == sessionEpoch() &&
        _settings.resumePlayback &&
        resumeRevision == _resumeRevision &&
        !cancellation.isCancelled &&
        identical(_cloudResumeCancellation, cancellation);
    void readFailed() {
      if (!current()) return;
      auxiliaryMessage = provisional == Duration.zero
          ? '云端进度读取失败，本次从头播放'
          : '云端进度读取失败，本次使用本地进度';
    }

    var timedOut = false;
    try {
      final remote = await read().timeout(const Duration(seconds: 3));
      if (!current() || remote == null) return;
      if (!await mediaReady ||
          !current() ||
          _mediaGeneration != generation ||
          media == null ||
          error != null ||
          snapshots.value.phase == PlaybackPhase.ended) {
        return;
      }
      final snapshot = snapshots.value;
      final start = _cloudStart(
        remote,
        snapshot.duration > Duration.zero ? snapshot.duration : duration,
      );
      if (start == null) return;
      // A rewind on another device beats a stale local start. Do not rewind
      // time already played here when we started at or before that position.
      if (start >= provisional && start <= snapshot.position) {
        _unverifiedStart = null;
        return;
      }
      // Seeking preserves the latest play/pause intent. Manual seeks cancel
      // this request before entering the engine's serial command queue.
      await engine.seek(start);
      if (!current()) return;
      _unverifiedStart = null;
      danmaku.seekConfirmed(engine.currentSnapshot.position);
      _commentWindowEnd = null;
      _ensureComments(engine.currentSnapshot.position);
    } on TimeoutException {
      timedOut = true;
      readFailed();
    } on AppFailure catch (failure) {
      if (failure.kind != AppFailureKind.cancelled) readFailed();
    } on PlayerFailure {
      if (current()) auxiliaryMessage = '云端续播定位失败，继续当前播放';
    } catch (_) {
      readFailed();
    } finally {
      if (identical(_cloudResumeCancellation, cancellation)) {
        final stillCurrent = current();
        _cloudResumeCancellation = null;
        if (timedOut) cancellation.cancel();
        if (stillCurrent) {
          _reportProgress();
          if (media != null) unawaited(_saveProgress(report: false));
          _notify();
        }
      }
    }
  }

  void _observeMobilePlayback(PlaybackSnapshot snapshot) {
    if (_recommendation?.appIdentityRevision == null ||
        _historyReporter == null ||
        snapshot.duration <= Duration.zero ||
        _epoch != sessionEpoch() ||
        _scope != accountScope()) {
      return;
    }
    final now = _historyNow();
    (_mobileTiming ??= MobilePlaybackTiming(now)).observe(snapshot, now);
  }

  void _reportProgress({bool force = false}) {
    final reporter = _historyReporter;
    if (reporter == null) return;
    final target = _historyTarget;
    final snapshot = snapshots.value;
    final currentMedia = media;
    if (target == null ||
        currentMedia == null ||
        snapshot.duration <= Duration.zero ||
        _resolving ||
        _cloudResumeCancellation != null ||
        _unverifiedStart != null ||
        snapshot.isSeeking ||
        _epoch != sessionEpoch() ||
        _scope != accountScope()) {
      if (_epoch != sessionEpoch() || _scope != accountScope()) {
        reporter.clear();
      }
      return;
    }
    if (!_scope.startsWith('user:')) return;
    _observeMobilePlayback(snapshot);
    reporter.submit(
      PlaybackHistoryRecord(
        target: target,
        position: snapshot.position,
        duration: snapshot.duration,
        completed: snapshot.phase == PlaybackPhase.ended,
        reporting: _settings.playbackProgressReporting,
        startedAtSeconds: _historyStartedAtSeconds ??=
            _mobileTiming?.startedAtSeconds ??
            DateTime.now().millisecondsSinceEpoch ~/ 1000,
        mobile: _mobileTiming?.snapshot(
          quality: currentMedia.quality,
          vertical: _isFeaturedClip(detail, part),
        ),
        recommendation:
            _recommendation?.matches(
                  target.video.value,
                  _epoch,
                  episode: target.episodeId,
                ) ==
                true
            ? _recommendation
            : null,
      ),
      scope: _scope,
      epoch: _epoch,
      generation: _mediaGeneration,
      force: force,
    );
  }

  /// Applies this page's settings without changing another page's engine.
  void configureSettings(AppSettings settings) {
    if (settings.playbackMode != _settings.playbackMode ||
        (contentTarget == null &&
            _featuredOwner == null &&
            settings.playbackMode == PlaybackMode.continuous &&
            settings.videoContinuation != _settings.videoContinuation)) {
      _playbackModeRevision++;
      if (_automaticRepeat != null) {
        _automaticRepeat = null;
        _desiredPlaying = false;
      }
    }
    final previous = _settings;
    final previousFeaturedProfile = _featuredProfile;
    _settings = settings.normalized();
    if (audioFocus != null &&
        previous.allowAudioMixing != _settings.allowAudioMixing) {
      unawaited(_changeMixing(_settings.allowAudioMixing));
    }
    if (previous.playbackProgressReporting !=
        _settings.playbackProgressReporting) {
      _historyReporter?.clear();
    }
    final preparationChanged =
        previousFeaturedProfile != _featuredProfile ||
        previous.resumePlayback != _settings.resumePlayback ||
        previous.audioNormalization != _settings.audioNormalization ||
        previous.defaultPlaybackRate != _settings.defaultPlaybackRate ||
        previous.rememberPlaybackRate != _settings.rememberPlaybackRate;
    if (preparationChanged) {
      unawaited(featuredStandby?.clear(owner: this));
      _discardFeaturedPaused();
      _discardFeaturedClaimed();
    }
    _rateMemory.configure(enabled: _settings.rememberPlaybackRate);
    if (preparationChanged) _prepareFeaturedNeighbor();
    _syncFeaturedSwipePreview();
    if (previous.danmakuSendStyle != _settings.danmakuSendStyle) {
      setDanmakuSendStyle(_settings.danmakuSendStyle);
    }
    _volumeMemory.configure(
      enabled: _settings.rememberVolumeGlobally,
      defaultVolume: _settings.defaultVolume,
    );
    if (!_settings.highEnergyProgressEnabled) {
      _cancelHighEnergy();
      highEnergy.value = null;
      _highEnergyRequested = false;
    } else if (!previous.highEnergyProgressEnabled) {
      unawaited(ensureHighEnergy());
    }
    if (!_settings.resumePlayback && previous.resumePlayback) {
      _cancelCloudResume(keepUnverified: true);
    }
    final presentationChanged =
        !_commentsConfigured ||
        _commentPresentationSettings(previous) !=
            _commentPresentationSettings(_settings);
    final wordsChanged = !listEquals(
      previous.danmakuBlockedWords,
      _settings.danmakuBlockedWords,
    );
    if (wordsChanged) {
      _blockedWords = KeywordIndex.compile(
        _settings.danmakuBlockedWords,
        caseSensitive: true,
      );
    }
    final windowChanged =
        !_commentsConfigured ||
        previous.danmakuOffset != _settings.danmakuOffset ||
        previous.danmakuSpeed != _settings.danmakuSpeed ||
        previous.danmakuFontScale != _settings.danmakuFontScale ||
        previous.danmakuScrollEnabled != _settings.danmakuScrollEnabled ||
        previous.danmakuTopEnabled != _settings.danmakuTopEnabled ||
        previous.danmakuBottomEnabled != _settings.danmakuBottomEnabled ||
        previous.danmakuBlockColored != _settings.danmakuBlockColored ||
        previous.danmakuShowVip != _settings.danmakuShowVip ||
        previous.danmakuMinimumWeight != _settings.danmakuMinimumWeight ||
        previous.danmakuMaxPerSecond != _settings.danmakuMaxPerSecond ||
        wordsChanged;
    _commentsConfigured = true;
    if (presentationChanged) {
      danmaku.configure(
        area: _settings.danmakuArea,
        speed: _settings.danmakuSpeed,
        topInset: _settings.danmakuTopMargin,
        lineSpacing: _settings.danmakuLineSpacing,
        offset: _settings.danmakuOffset,
        mergeDuplicates: _settings.danmakuMergeDuplicates,
        maxOnScreen: _settings.danmakuMaxOnScreen,
        textStyle: DanmakuTextStyle(
          fontFamily: _settings.danmakuFontFamily,
          bold: _settings.danmakuBold,
          effect: switch (_settings.danmakuStyle) {
            DanmakuStylePreference.shadow => DanmakuTextEffect.shadow,
            DanmakuStylePreference.stroke => DanmakuTextEffect.stroke,
            DanmakuStylePreference.plain => DanmakuTextEffect.plain,
          },
        ),
      );
    }
    if (windowChanged) _commentWindowEnd = null;
    configureComments(
      enabled: _settings.danmakuEnabled,
      fontScale: _settings.danmakuFontScale,
    );
    if (windowChanged) {
      _ensureComments(snapshots.value.position);
    }
    if (media != null) {
      final cacheLimits = _settings.playbackCacheLimits(live: isLive);
      if (!_resolving &&
          cacheLimits != previous.playbackCacheLimits(live: isLive)) {
        unawaited(_applyCacheLimits(cacheLimits));
      }
      if (!_resolving &&
          previous.androidAudioOutput != _settings.androidAudioOutput) {
        unawaited(_applyAndroidAudioOutput(_settings.androidAudioOutput));
      }
      if (previous.audioNormalization != _settings.audioNormalization) {
        unawaited(_applyAudioGain());
      }
      if (previous.defaultPlaybackRate != _settings.defaultPlaybackRate) {
        unawaited(
          _applyRate(_rateMemory.rateFor(_settings.defaultPlaybackRate)),
        );
      }
      if (!_tabMuted &&
          !_settings.rememberVolumeGlobally &&
          previous.defaultVolume != _settings.defaultVolume) {
        unawaited(
          _applyVolume(_volumeMemory.volumeFor(_settings.defaultVolume)),
        );
      }
      if (previous.subtitlePreference != _settings.subtitlePreference) {
        _manualSubtitleKey = null;
        unawaited(_applySubtitlePreference());
      }
      if (previous.autoSkipPgcIntroOutro != _settings.autoSkipPgcIntroOutro ||
          previous.sponsorBlockMode != _settings.sponsorBlockMode ||
          previous.sponsorBlockServerUrl != _settings.sponsorBlockServerUrl ||
          previous.sponsorBlockCategories.join(',') !=
              _settings.sponsorBlockCategories.join(',')) {
        unawaited(_loadSponsorSegments());
      }
    }
    final resolutionChanged =
        previous.superResolution != _settings.superResolution ||
        previous.animeOnlySuperResolution != _settings.animeOnlySuperResolution;
    if (resolutionChanged) _superResolutionOverride = null;
    if (resolutionChanged ||
        previous.frameInterpolation != _settings.frameInterpolation ||
        previous.windowsHdrSwitch != _settings.windowsHdrSwitch ||
        !listEquals(previous.playbackRates, _settings.playbackRates)) {
      notifyListeners();
    }
  }

  Object _commentPresentationSettings(AppSettings settings) => (
    settings.danmakuArea,
    settings.danmakuSpeed,
    settings.danmakuTopMargin,
    settings.danmakuLineSpacing,
    settings.danmakuOffset,
    settings.danmakuMergeDuplicates,
    settings.danmakuMaxOnScreen,
    settings.danmakuFontFamily,
    settings.danmakuBold,
    settings.danmakuStyle,
  );

  Future<void> _loadSponsorSegments() async {
    _sponsorCancellation?.cancel();
    _setSponsorSegments(const []);
    sponsorMessage = null;
    _sponsorState = _settings.sponsorBlockMode == SponsorBlockMode.disabled
        ? SponsorLoadState.disabled
        : SponsorLoadState.idle;
    _maybeSkipSponsor();
    final repository = sponsorRepository;
    final video = detail;
    final selected = part;
    if (!supportsSkipSegments ||
        _sponsorState == SponsorLoadState.disabled ||
        repository == null ||
        video == null ||
        selected == null ||
        media == null) {
      _notify();
      return;
    }
    final generation = _generation;
    final token = RequestCancellation();
    _sponsorCancellation = token;
    _sponsorState = SponsorLoadState.loading;
    _notify();
    try {
      final result = await repository.segments(
        video.summary.id,
        selected.cid,
        categories: _settings.sponsorBlockCategories,
        serverUrl: _settings.sponsorBlockServerUrl.isEmpty
            ? null
            : Uri.parse(_settings.sponsorBlockServerUrl),
        cancellation: token,
      );
      if (_disposed || token.isCancelled || generation != _generation) return;
      _setSponsorSegments(result);
      _sponsorState = SponsorLoadState.loaded;
      _maybeSkipSponsor();
      sponsorMessage = sponsorSegments.isEmpty ? '当前视频没有可跳过片段' : null;
    } catch (_) {
      if (_disposed || token.isCancelled || generation != _generation) return;
      _sponsorState = SponsorLoadState.failed;
      sponsorMessage = '空降助手暂时不可用，视频播放不受影响';
    } finally {
      if (!_disposed &&
          identical(_sponsorCancellation, token) &&
          generation == _generation) {
        _notify();
      }
    }
  }

  void _setSponsorSegments(List<SponsorSegment> community) {
    final duration = media?.duration ?? Duration.zero;
    final official = officialSkipSegments
        .where(
          (segment) =>
              _settings.autoSkipPgcIntroOutro ||
              _settings.sponsorBlockMode != SponsorBlockMode.disabled &&
                  _settings.sponsorBlockCategories.contains(segment.category),
        )
        .toList();
    final officialCategories = official
        .map((segment) => segment.category)
        .toSet();
    sponsorSegments = List.unmodifiable([
      ...official,
      if (_settings.sponsorBlockMode != SponsorBlockMode.disabled)
        ...community
            .where(
              (segment) =>
                  !segment.isOfficial &&
                  segment.matches(duration) &&
                  _settings.sponsorBlockCategories.contains(segment.category) &&
                  !officialCategories.contains(segment.category),
            )
            .take(512),
    ]);
  }

  bool _isAutomaticSponsor(SponsorSegment segment) =>
      segment.isOfficial && _settings.autoSkipPgcIntroOutro ||
      _settings.sponsorBlockMode == SponsorBlockMode.automatic &&
          _settings.sponsorBlockCategories.contains(segment.category);

  void _maybeSkipSponsor() {
    final sponsor = currentSponsor;
    if (sponsor == null ||
        !_isAutomaticSponsor(sponsor) ||
        _cloudResumeCancellation != null ||
        _resolving ||
        media == null ||
        _skippedSponsors.contains(sponsor.id) ||
        _sponsorSeeking) {
      return;
    }
    final sourceGeneration = _generation;
    // Native adapters may emit synchronously inside seek. Recheck the source,
    // account and user intent after the current position event finishes.
    scheduleMicrotask(() {
      final snapshot = snapshots.value;
      if (!_disposed &&
          !_closing &&
          !_resolving &&
          _playbackAllowed &&
          _desiredPlaying &&
          _scope == accountScope() &&
          _epoch == sessionEpoch() &&
          sourceGeneration == _generation &&
          identical(currentSponsor, sponsor) &&
          _isAutomaticSponsor(sponsor) &&
          !_skippedSponsors.contains(sponsor.id) &&
          !_sponsorSeeking &&
          snapshot.phase == PlaybackPhase.playing &&
          !snapshot.isSeeking &&
          !snapshot.isBuffering) {
        unawaited(skipSponsor(sponsor));
      }
    });
  }

  Future<void> skipSponsor(SponsorSegment segment) async {
    final generation = _generation;
    if (_disposed ||
        _resolving ||
        (!_ownerVisible && !_isAutomaticSponsor(segment)) ||
        _scope != accountScope() ||
        _epoch != sessionEpoch() ||
        _sponsorSeeking ||
        !sponsorSegments.contains(segment) ||
        !segment.matches(snapshots.value.duration)) {
      return;
    }
    _skippedSponsors.add(segment.id);
    _cancelCloudResume(keepUnverified: true);
    _sponsorSeeking = true;
    try {
      await engine.seek(segment.end);
      if (_disposed || generation != _generation) return;
      if (!_isAutomaticSponsor(segment)) _unverifiedStart = null;
      danmaku.seekConfirmed(engine.currentSnapshot.position);
      _commentWindowEnd = null;
      _ensureComments(engine.currentSnapshot.position);
      sponsorMessage = '已跳过${sponsorCategoryLabel(segment.category)}';
      _notify();
    } on PlayerFailure {
      if (generation == _generation && !_disposed) {
        sponsorMessage = '跳过失败，可手动调整进度';
        _notify();
      }
    } finally {
      if (generation == _generation) _sponsorSeeking = false;
    }
  }

  void configureComments({required bool enabled, required double fontScale}) {
    final wasEnabled = commentsEnabled;
    final changed = commentsEnabled != enabled || commentFontScale != fontScale;
    commentsEnabled = enabled;
    commentFontScale = fontScale;
    if (changed) {
      _commentWindowEnd = null;
      if (!enabled) {
        _cancelFeaturedComments();
        _suspendCommentPresentation();
      } else if (!wasEnabled) {
        _resumeCommentPresentation();
      } else {
        _ensureComments(snapshots.value.position);
      }
    }
  }

  void _ensureComments(Duration position) {
    final cid = danmakuCid;
    if (_audioOnly ||
        !_ownerVisible ||
        !commentsEnabled ||
        cid == null ||
        _resolving ||
        media == null) {
      return;
    }
    final displayPosition = position - _settings.danmakuOffset;
    final current = _commentSegmentAt(position);
    final resolvedDuration = media?.duration ?? Duration.zero;
    final partDuration = part?.duration ?? Duration.zero;
    final snapshotDuration = snapshots.value.duration;
    final duration = resolvedDuration > Duration.zero
        ? resolvedDuration
        : partDuration > Duration.zero
        ? partDuration
        : snapshotDuration;
    for (final entry in _segmentRequests.entries.toList()) {
      if ((entry.key - current).abs() > 1) {
        entry.value.cancel();
        _segmentRequests.remove(entry.key);
      }
    }
    _segments.removeWhere((segment, _) => (segment - current).abs() > 1);
    _failedSegments.removeWhere((segment) => (segment - current).abs() > 1);
    _prefetchFailedSegments.removeWhere(
      (segment) => (segment - current).abs() > 1,
    );
    for (final segment in [
      if (current > 1) current - 1,
      current,
      current + 1,
    ]) {
      if (duration > Duration.zero &&
          Duration(seconds: (segment - 1) * 360) >= duration) {
        continue;
      }
      if (segment == current) _prefetchFailedSegments.remove(segment);
      if (!_segments.containsKey(segment) &&
          !_segmentRequests.containsKey(segment) &&
          !_failedSegments.contains(segment) &&
          !_prefetchFailedSegments.contains(segment)) {
        unawaited(_loadComments(_generation, cid, segment));
      }
    }
    final end = _commentWindowEnd;
    if (end == null || displayPosition >= end) {
      _refreshCommentWindow(position);
    } else if (end - displayPosition <=
        const Duration(seconds: 2) * danmaku.playbackRate) {
      _refreshCommentWindow(position, appendFrom: end);
    }
  }

  Future<void> _loadComments(
    int generation,
    String cid,
    int segment, {
    _FeaturedCommentPreparation? prepared,
  }) async {
    final token = prepared?.cancellation ?? RequestCancellation();
    _segmentRequests[segment] = token;
    bool isCurrent() =>
        generation == _generation && !token.isCancelled && sourceMatchesAccount;
    try {
      var comments = prepared == null ? null : await prepared.result;
      if (!isCurrent()) return;
      comments ??= await CommentSegment.load(
        repository,
        cid,
        segment,
        cancellation: token,
      );
      if (!isCurrent()) return;
      _segments[segment] = comments;
      _prefetchFailedSegments.remove(segment);
      if (!_resolving && media != null) _scheduleCommentRefresh();
    } catch (failure) {
      if (isCurrent() && (_resolving || media != null)) {
        final position = _resolving
            ? _openingPosition
            : snapshots.value.position;
        final current = _commentSegmentAt(position ?? Duration.zero);
        if (segment == current) {
          _failedSegments.add(segment);
          auxiliaryMessage = '弹幕暂时不可用，视频播放不受影响';
          _notify();
        } else {
          _prefetchFailedSegments.add(segment);
        }
      }
    } finally {
      if (identical(_segmentRequests[segment], token)) {
        _segmentRequests.remove(segment);
      }
    }
  }

  void _scheduleCommentRefresh() {
    if (_commentRefreshRequest != null) return;
    final request = Object();
    _commentRefreshRequest = request;
    final generation = _generation;
    scheduleMicrotask(() {
      if (!identical(_commentRefreshRequest, request)) return;
      _commentRefreshRequest = null;
      if (generation == _generation) {
        _refreshCommentWindow(snapshots.value.position);
      }
    });
  }

  void setDanmakuSendStyle(({int mode, int color, bool colorful}) style) {
    if (_disposed ||
        !const [1, 4, 5].contains(style.mode) ||
        style.color < 0 ||
        style.color > 0xffffff) {
      return;
    }
    danmakuSendStyle.value = style;
  }

  void showSentDanmaku({
    required String cid,
    required int generation,
    required String text,
    required Duration position,
    required int mode,
    required int color,
    bool colorful = false,
    String? id,
  }) {
    if (_disposed ||
        _closing ||
        generation != sourceGeneration ||
        cid != danmakuCid ||
        media == null ||
        _scope != accountScope() ||
        _epoch != sessionEpoch()) {
      return;
    }
    _sentComments.add(
      TimedComment(
        id: id ?? 'sent:$generation:${_sentCommentSequence++}',
        position: position,
        text: text,
        mode: mode,
        color: color,
        colorful: colorful,
        fontSize: 25,
      ),
    );
    if (_sentComments.length > danmaku.maxVisible) _sentComments.removeAt(0);
    _refreshCommentWindow(snapshots.value.position);
  }

  Duration get _commentLookAhead =>
      const Duration(seconds: 4) * danmaku.playbackRate;

  void _refreshCommentWindow(Duration position, {Duration? appendFrom}) {
    if (_disposed || !_ownerVisible || !commentsEnabled) return;
    final displayPosition = position - _settings.danmakuOffset;
    // Track scanned time, not the last accepted event. Even an empty or fully
    // filtered interval is covered until a segment or filter changes.
    final ahead = displayPosition + _commentLookAhead;
    final end = Duration(
      seconds: (ahead.inMicroseconds / Duration.microsecondsPerSecond).ceil(),
    );
    final retainFrom = Duration(
      seconds: (displayPosition - danmaku.requiredHistory).inSeconds,
    );
    final events = mergeCommentWindow(
      [
        if (_sentComments.isNotEmpty) CommentSegment(_sentComments),
        ..._segments.values,
      ],
      appendFrom ?? retainFrom,
      end,
      includeEnd: false,
    );
    _commentWindowEnd = end;
    final filtered = _filterComments(events);
    if (appendFrom == null) {
      danmaku.replaceEvents(filtered, sorted: true);
    } else {
      danmaku.appendEvents(filtered, retainFrom: retainFrom);
    }
  }

  Iterable<DanmakuEvent> _filterComments(Iterable<TimedComment> events) {
    final limit = _settings.danmakuMaxPerSecond;
    int? currentSecond;
    var count = 0;
    final ids = <String>{};
    final sentIds = {for (final event in _sentComments) event.id};
    return events
        .where((event) {
          if (!ids.add(event.id)) return false;
          final modeEnabled = switch (event.mode) {
            4 => _settings.danmakuBottomEnabled,
            5 => _settings.danmakuTopEnabled,
            _ => _settings.danmakuScrollEnabled,
          };
          if (!modeEnabled ||
              (_settings.danmakuBlockColored &&
                  (event.colorful || (event.color & 0xffffff) != 0xffffff)) ||
              (!sentIds.contains(event.id) &&
                  _settings.danmakuMinimumWeight > 0 &&
                  event.weight < _settings.danmakuMinimumWeight) ||
              _blockedWords?.matches(event.text) == true) {
            return false;
          }
          // Locally acknowledged sends have already passed the explicit
          // write path; a dense remote second must not hide their feedback.
          if (limit == 0 || sentIds.contains(event.id)) return true;
          final second = event.position.inSeconds;
          if (second != currentSecond) {
            currentSecond = second;
            count = 0;
          }
          return ++count <= limit;
        })
        .map(
          (event) => DanmakuEvent(
            id: event.id,
            at: event.position,
            text: event.text,
            mode: switch (event.mode) {
              4 => DanmakuMode.bottom,
              5 => DanmakuMode.top,
              _ => DanmakuMode.scroll,
            },
            color: Color(0xff000000 | event.color),
            isColorful: event.colorful && _settings.danmakuShowVip,
            fontSize: event.fontSize.clamp(12, 36) * commentFontScale,
          ),
        );
  }

  int _commentSegmentAt(Duration playerPosition) {
    final seconds = (playerPosition - _settings.danmakuOffset).inSeconds;
    return (seconds < 0 ? 0 : seconds) ~/ 360 + 1;
  }

  Future<void> _loadSubtitleTracks(
    int generation,
    VideoDetail video,
    VideoPart selected,
    RequestCancellation token,
    Future<PlaybackMetadata>? openingMetadata,
  ) async {
    try {
      final List<SubtitleTrack> tracks;
      if (metadataRepository case final repository?) {
        final metadata =
            await (openingMetadata ??
                repository.metadata(video, selected, cancellation: token));
        if (!_acceptMetadata(generation, token)) return;
        chapters = normalizeChapters(
          metadata.chapters,
          media?.duration ?? selected.duration,
        );
        chaptersMessage = metadata.chapterFailure?.message;
        _chaptersConfirmedEmpty =
            metadata.chapterFailure == null && metadata.chapters.isEmpty;
        if (!_chaptersConfirmedEmpty) {
          _cancelHighEnergy();
          highEnergy.value = null;
        }
        unawaited(ensureHighEnergy());
        tracks = metadata.subtitles;
        subtitleMessage = metadata.subtitleFailure?.message;
      } else {
        tracks = await repository.subtitles(
          video.summary.id,
          selected.cid,
          cancellation: token,
        );
      }
      if (!_acceptMetadata(generation, token)) return;
      subtitleTracks = tracks;
      _notify();
      final manualKey = _manualSubtitleKey;
      if (manualKey == null) {
        await _applySubtitlePreference();
      } else {
        final index = tracks.indexWhere(
          (track) => track.preferenceKey == manualKey,
        );
        if (index >= 0) await selectSubtitle(index);
      }
    } on AppFailure catch (failure) {
      if (!_acceptMetadata(generation, token) ||
          failure.kind == AppFailureKind.cancelled) {
        return;
      }
      chaptersMessage = failure.message;
      _notify();
    }
  }

  bool _acceptMetadata(int generation, RequestCancellation token) =>
      !_disposed &&
      !_closing &&
      generation == _generation &&
      !token.isCancelled &&
      _scope == accountScope() &&
      _epoch == sessionEpoch();

  void _clearTimeline() {
    _cancelHighEnergy();
    _highEnergyRequested = false;
    _chaptersConfirmedEmpty = false;
    highEnergy.value = null;
    _storyboardCancellation?.cancel();
    _storyboardCancellation = null;
    chapters = const [];
    chaptersMessage = null;
    storyboard = null;
    storyboardLoading = false;
    storyboardMessage = null;
    _storyboardRequested = false;
  }

  /// Preloads the preview index; later preview interactions can retry failures.
  /// The active engine never seeks for preview.
  Future<void> ensureStoryboard() async {
    final repository = metadataRepository;
    final video = detail?.summary.id;
    final cid = danmakuCid;
    if (_disposed ||
        _closing ||
        isLive ||
        contentTarget is OfflinePlaybackTarget ||
        (media == null && !_resolving) ||
        repository == null ||
        video == null ||
        cid == null ||
        _scope != accountScope() ||
        _epoch != sessionEpoch() ||
        _storyboardRequested) {
      return;
    }
    _storyboardRequested = true;
    storyboardLoading = true;
    storyboardMessage = null;
    final generation = _generation;
    final token = RequestCancellation();
    _storyboardCancellation = token;
    _notify();
    try {
      final result = await repository.storyboard(
        video,
        cid,
        cancellation: token,
      );
      if (!_acceptMetadata(generation, token)) return;
      storyboard = result;
      if (result == null) {
        _storyboardRequested = false;
      }
    } on AppFailure catch (failure) {
      if (!_acceptMetadata(generation, token) ||
          failure.kind == AppFailureKind.cancelled) {
        return;
      }
      storyboardMessage = '缩略图暂时不可用';
      // Like the official progress bar, a new preview interaction can retry.
      // The widget invokes this once on entry/drag start, never on every move.
      _storyboardRequested = false;
    } finally {
      if (_acceptMetadata(generation, token)) {
        _storyboardCancellation = null;
        storyboardLoading = false;
        _notify();
      }
    }
  }

  Future<void> _applySubtitlePreference() async {
    final tracks = subtitleTracks;
    if (tracks.isEmpty) return;
    final preference = _settings.subtitlePreference;
    // Listening lyrics can be enabled independently of video subtitles.
    if (preference == SubtitlePreference.off) {
      if (_audioOnly || selectedSubtitle >= 0) {
        await _selectSubtitle(_audioOnly ? 0 : -1, remember: false);
      }
      return;
    }

    // Keep server order, preferring the active voice within each group.
    final language = _voice.subtitleLanguage;
    final linked = language.isEmpty
        ? -1
        : tracks.indexWhere((track) => track.languageCode == language);
    var index = linked >= 0 && !tracks[linked].isAi
        ? linked
        : tracks.indexWhere((track) => !track.isAi);
    if (index < 0 && preference == SubtitlePreference.preferNonAi) {
      index = linked >= 0 ? linked : 0;
    } else if (index < 0 && preference == SubtitlePreference.allowAiWhenMuted) {
      final source = _generation;
      final token = _sourceCancellation;
      // Two reads can finish out of order even if the policy is the same
      // again and neither has selected a track yet.
      final selection = ++_subtitleGeneration;
      final muted = await _isMutedForSubtitles();
      if (token == null ||
          !_acceptMetadata(source, token) ||
          selection != _subtitleGeneration ||
          preference != _settings.subtitlePreference) {
        return;
      }
      if (muted) index = linked >= 0 ? linked : 0;
    }
    if (index != selectedSubtitle || subtitleLoading) {
      await _selectSubtitle(index, remember: false);
    }
  }

  Future<bool> _isMutedForSubtitles() async {
    if (temporarilyMuted || _tabMuted || commandVolume == 0) return true;
    try {
      return await readSystemVolume?.call() == 0;
    } on Exception {
      // Unknown system volume is not evidence of mute.
      return false;
    }
  }

  Future<void> selectSubtitle(int index) => _selectSubtitle(index);

  Future<void> _selectSubtitle(int index, {bool remember = true}) async {
    if (_disposed || _closing || index < -1 || index >= subtitleTracks.length) {
      return;
    }
    final sourceGeneration = _generation;
    final generation = ++_subtitleGeneration;
    _subtitleCancellation?.cancel();
    selectedSubtitle = index;
    if (remember) {
      _manualSubtitleKey = index >= 0 && index < subtitleTracks.length
          ? subtitleTracks[index].preferenceKey
          : '__off__';
    }
    subtitleCues = const [];
    subtitleLoading = index >= 0;
    subtitleMessage = null;
    _notify();
    if (index < 0 || index >= subtitleTracks.length) return;
    final token = RequestCancellation();
    _subtitleCancellation = token;
    try {
      final cues = await repository.subtitleCues(
        subtitleTracks[index],
        cancellation: token,
      );
      if (generation != _subtitleGeneration ||
          !_acceptMetadata(sourceGeneration, token)) {
        return;
      }
      subtitleCues = cues;
      subtitleMessage = cues.isEmpty ? '这条字幕没有可显示的内容' : null;
    } on AppFailure catch (failure) {
      if (generation != _subtitleGeneration ||
          !_acceptMetadata(sourceGeneration, token) ||
          failure.kind == AppFailureKind.cancelled) {
        return;
      }
      subtitleMessage = '字幕加载失败，请重新选择重试';
    } catch (_) {
      if (generation != _subtitleGeneration ||
          !_acceptMetadata(sourceGeneration, token)) {
        return;
      }
      subtitleMessage = '字幕加载失败，请重新选择重试';
    } finally {
      if (generation == _subtitleGeneration &&
          _acceptMetadata(sourceGeneration, token)) {
        subtitleLoading = false;
        _notify();
      }
    }
  }

  Future<void> togglePlaying() async {
    if (isCastingRemotely || _featuredWaitingForPanel) return;
    if (!_desiredPlaying ||
        (snapshots.value.phase == PlaybackPhase.ended &&
            _liveRecoveryRequest == null)) {
      await play();
    } else {
      await pause();
    }
  }

  /// Idempotent system play commands must never toggle a playing source off.
  Future<void> play() => _play(manual: true);

  Future<void> _play({required bool manual}) async {
    if (isCastingRemotely ||
        _featuredWaitingForPanel ||
        _disposed ||
        _closing ||
        !sourceMatchesAccount ||
        (_liveRecoveryRequest != null && _desiredPlaying)) {
      return;
    }
    sleepTimer.checkDeadline();
    if (manual) sleepTimer.acknowledgeElapsed();
    if (sleepTimer.elapsed) return;
    final intentChanged = !_desiredPlaying;
    final reclaimFocus = audioFocus != null && intentChanged;
    if (intentChanged) {
      ++_audioIntentRevision;
      _manualAudioRevision = manual && _playbackAllowed
          ? _audioIntentRevision
          : null;
    }
    _interruptedGeneration = null;
    _automaticRepeat = null;
    final ended = snapshots.value.phase == PlaybackPhase.ended;
    final pausedAt = _livePausedAt;
    if (!_resolving &&
        isLive &&
        (ended ||
            _liveDisconnected ||
            error != null ||
            snapshots.value.phase == PlaybackPhase.failed ||
            (pausedAt != null &&
                (startupNow?.call() ?? _clock.elapsed) - pausedAt >=
                    _liveResumeLimit))) {
      final generation = _generation;
      final revision = _audioIntentRevision;
      _desiredPlaying = true;
      bool current() => _canStartAudio(generation, revision);
      if (current() &&
          await _checkLiveRoom(
            contentTarget! as LivePlaybackTarget,
            engine.currentSnapshot.generation,
            current,
          ) &&
          current()) {
        await _retry(null, manualPlay: manual);
      }
      return;
    }
    _livePausedAt = null;
    if (error != null && !_resolving) {
      _desiredPlaying = true;
      await _retry(null, manualPlay: manual);
      return;
    }
    if (ended && !_resolving) {
      final generation = _generation;
      _cancelCloudResume();
      _desiredPlaying = true;
      _notify();
      try {
        await engine.seek(Duration.zero);
        if (_disposed || generation != _generation) return;
        danmaku.seekConfirmed(engine.currentSnapshot.position);
        _commentWindowEnd = null;
        _ensureComments(engine.currentSnapshot.position);
        await _syncPlayback(forcePlay: true);
        if (_disposed || generation != _generation) return;
        await _saveProgress();
      } on PlayerFailure catch (failure) {
        if (generation == _generation && !_disposed) {
          _setCommandError(failure);
          _notify();
        }
      }
      return;
    }
    _desiredPlaying = true;
    if (intentChanged) _notify();
    if (_resolving) {
      if (_openingLiveGeneration == _generation) await _command(_syncPlayback);
      return;
    }
    await _command(() => _syncPlayback(forcePlay: reclaimFocus));
    await _saveProgress();
  }

  Future<void> pause() async {
    ++_audioIntentRevision;
    _interruptedGeneration = null;
    await _pause();
  }

  void _markLivePaused() {
    if (isLive && audioFocus != null) {
      _livePausedAt ??= startupNow?.call() ?? _clock.elapsed;
    }
  }

  Future<void> _pause() async {
    _markLivePaused();
    _automaticRepeat = null;
    _desiredPlaying = false;
    _cancelRecovery();
    _notify();
    await _command(() => _syncPlayback(forcePause: true));
    await _saveProgress();
  }

  /// Navigation suspension keeps the source, position and play/pause intent.
  /// The permission changes synchronously so a late resolve cannot autoplay.
  Future<void> setPlaybackAllowed(bool allowed) {
    if (_disposed || _closing || _playbackAllowed == allowed) {
      return _playbackCommands ?? Future.value();
    }
    _playbackAllowed = allowed;
    if (allowed) {
      _prepareFeaturedNeighbor();
    } else {
      _featuredWaitingForBuffer = false;
      _featuredBufferSample = null;
      _cancelFeaturedComments();
      unawaited(featuredStandby?.clear(owner: this));
      _featuredSwipePreview = null;
      _discardFeaturedPaused();
      _discardFeaturedClaimed();
    }
    if (!allowed) {
      ++_audioIntentRevision;
      _interruptedGeneration = null;
      if (canResumeLive && _liveRecoveryRequest != null) {
        _desiredPlaying = false;
      }
      _cancelRecovery();
      _notify();
    }
    return _syncPlayback();
  }

  Future<void> _syncPlayback({
    bool forcePause = false,
    bool forcePlay = false,
  }) {
    final generation = _generation;
    if (_resolving && _openingLiveGeneration == generation) {
      // Permission or intent can change while the native live load is pending,
      // even before the engine publishes its first snapshot for this source.
      sleepTimer.checkDeadline();
      if (sleepTimer.elapsed) _desiredPlaying = false;
      return _syncOpeningLivePlayback(generation);
    }
    // pause() cancels the engine's pending audio and first-frame checks.
    // Keep the actual pause in the queue barrier for the next playback owner.
    final previous = _playbackCommands ?? Future<void>.value();
    final interrupt =
        _startingPlayback == generation &&
        (!_desiredPlaying ||
            !_playbackAllowed ||
            isCastingRemotely ||
            _featuredWaitingForPanel);
    if (interrupt) _startingPlayback = null;
    final barrier = interrupt
        ? Future.wait<void>([previous, engine.pause()])
        : previous;
    final operation = barrier.then<void>((_) async {
      if (_disposed || generation != _generation) return;
      sleepTimer.checkDeadline();
      if (sleepTimer.elapsed) _desiredPlaying = false;
      if (isCastingRemotely || !_playbackAllowed || _featuredWaitingForPanel) {
        if (engine.currentSnapshot.desiredPlaying ||
            engine.currentSnapshot.phase == PlaybackPhase.playing) {
          await engine.pause();
        }
      } else if (!_resolving && media != null) {
        // Phase and play intent are independent. Explicit replay must issue
        // play even when seeking out of EOF retains the previous play intent.
        if (_desiredPlaying &&
            (forcePlay || !engine.currentSnapshot.desiredPlaying)) {
          if (audioFocus == null || await _requestAudioFocus(generation)) {
            _startingPlayback = generation;
            try {
              await engine.play();
            } finally {
              if (_startingPlayback == generation) _startingPlayback = null;
            }
          } else if (generation == _generation &&
              !_desiredPlaying &&
              engine.currentSnapshot.desiredPlaying) {
            await engine.pause();
          }
        } else if (!_desiredPlaying &&
            (forcePause && !interrupt ||
                engine.currentSnapshot.desiredPlaying)) {
          await engine.pause();
        }
      }
      if (generation == _generation &&
          (!_playbackAllowed || !_desiredPlaying) &&
          _interruptedGeneration == null) {
        await _releaseAudioFocus();
      }
    });
    final completed = operation.then(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _playbackCommands = completed;
    unawaited(
      completed.then((_) {
        if (identical(_playbackCommands, completed)) _playbackCommands = null;
      }),
    );
    return operation;
  }

  Future<void> _syncOpeningLivePlayback(int generation) async {
    if (_playbackAllowed && _desiredPlaying && sourceMatchesAccount) {
      if (audioFocus == null || await _requestAudioFocus(generation)) {
        await engine.play();
      }
    } else {
      await engine.pause();
      if (generation == _generation &&
          (!_desiredPlaying || !_playbackAllowed) &&
          _interruptedGeneration == null) {
        await _releaseAudioFocus();
      }
    }
  }

  int _seekRevision = 0;
  Duration? _seekTarget;
  int? _seekTargetGeneration;

  // Command anchors may use an unconfirmed target; playback clocks must not.
  Duration get commandPosition {
    if (_seekTargetGeneration == _generation && _seekTarget != null) {
      return _seekTarget!;
    }
    return _awaitingOpen == _generation
        ? _openingPosition ?? Duration.zero
        : snapshots.value.position;
  }

  Future<void> seekBy(Duration offset) {
    // Native position remains at the old frame until seek finishes. Repeated
    // relative commands must advance the pending target instead of restarting it.
    final position = commandPosition;
    var target = position + offset;
    final duration = _awaitingOpen == _generation
        ? Duration.zero
        : snapshots.value.duration;
    if (target < Duration.zero) target = Duration.zero;
    if (duration > Duration.zero && target > duration) target = duration;
    if (target == position) return Future.value();
    return seek(target);
  }

  Future<void> seek(Duration target) async {
    if (isLive || _disposed || _closing) return;
    _routeProgress = null;
    if (_recoveryTimer != null) _cancelRecovery();
    if (target < Duration.zero) target = Duration.zero;
    final revision = ++_seekRevision;
    final generation = _generation;
    _seekTarget = target;
    _seekTargetGeneration = generation;
    if (_automaticRepeat != null) {
      _automaticRepeat = null;
      _desiredPlaying = false;
    }
    _cancelCloudResume(keepUnverified: _awaitingOpen != generation);
    if (_awaitingOpen == generation) {
      _openingPosition = target;
      return;
    }
    var confirmed = false;
    try {
      await _command(() async {
        await engine.seek(target);
        confirmed = true;
      });
    } finally {
      if (generation == _generation && revision == _seekRevision) {
        _seekTarget = null;
      }
    }
    if (!confirmed ||
        _disposed ||
        _closing ||
        generation != _generation ||
        revision != _seekRevision ||
        engine.currentSnapshot.isSeeking ||
        engine.currentSnapshot.phase == PlaybackPhase.failed) {
      return;
    }
    _unverifiedStart = null;
    danmaku.seekConfirmed(engine.currentSnapshot.position);
    _commentWindowEnd = null;
    _ensureComments(engine.currentSnapshot.position);
    await _saveProgress();
  }

  double? _temporaryRateOriginal;
  int? _temporaryRateGeneration;
  int _temporaryRateRevision = 0;
  double? _rateTarget, _volumeTarget;
  int? _rateTargetGeneration, _volumeTargetGeneration;
  int _rateTargetRevision = 0, _volumeTargetRevision = 0;
  int? _pendingRateMemoryRevision;
  final _rateCommands = MediaCommandPump();
  final _volumeCommands = MediaCommandPump();
  final _audioGainCommands = MediaCommandPump();

  double _audioGainFor(PlaybackMedia source) =>
      isLive || contentTarget is OfflinePlaybackTarget
      ? 0
      : source.loudness?.gainDb(_settings.audioNormalization) ?? 0;

  Future<void> _applyAudioGain() {
    final control = engine;
    if (control is! AudioGainControl) return Future.value();
    final generation = _generation;
    return _audioGainCommands.submit(
      () => _command(() async {
        final source = media;
        if (_disposed ||
            _closing ||
            generation != _generation ||
            _scope != accountScope() ||
            _epoch != sessionEpoch() ||
            source == null) {
          return;
        }
        final gain = _audioGainFor(source);
        await (control as AudioGainControl).setAudioGain(
          _ducked ? (gain - 6.02).clamp(-60, 30).toDouble() : gain,
        );
      }),
    );
  }

  Future<void> _applyAndroidAudioOutput(AndroidAudioOutput output) async {
    if (engine case final AndroidAudioOutputControl control
        when !_closing && !_disposed) {
      final generation = _generation;
      try {
        await control.setAndroidAudioOutput(output);
      } on PlayerFailure catch (failure) {
        if (generation == _generation &&
            !_disposed &&
            !_closing &&
            output == _settings.androidAudioOutput) {
          auxiliaryMessage = failure.message;
          _notify();
        }
      }
    }
  }

  Future<void> _applyCacheLimits(PlaybackCacheLimits limits) async {
    if (engine case final PlaybackCacheControl control
        when !_closing && !_disposed) {
      final generation = _generation;
      try {
        await control.setCacheLimits(limits);
      } on PlayerFailure catch (failure) {
        if (generation == _generation &&
            !_disposed &&
            !_closing &&
            limits == _settings.playbackCacheLimits(live: isLive)) {
          auxiliaryMessage = failure.message;
          _notify();
        }
      }
    }
  }

  double get commandRate => _rateTargetGeneration == _generation
      ? _rateTarget ?? _temporaryRateOriginal ?? snapshots.value.rate
      : _temporaryRateOriginal ?? snapshots.value.rate;
  double get commandVolume => _resolving && _isFeaturedClip(detail, part)
      ? _featuredOpeningVolume
      : _volumeTargetGeneration == _generation
      ? _volumeTarget ?? snapshots.value.volume
      : snapshots.value.volume;

  Future<void> _serializeRate(Future<void> Function() action) {
    final generation = _generation;
    return _rateCommands.submit(() async {
      if (_disposed || _closing || generation != _generation) return;
      await action();
      // Restoration can replace a queued permanent native call. Confirm and
      // remember its latest target here as well as in setRate's direct path.
      final target = _rateTarget;
      final memoryRevision = _pendingRateMemoryRevision;
      if (generation == _generation &&
          target != null &&
          memoryRevision != null &&
          engine.currentSnapshot.rate == target) {
        _rateMemory.remember(target, revision: memoryRevision);
        _syncFeaturedRate();
        _rateTarget = null;
      }
    });
  }

  Future<void> beginTemporaryRate(double rate) {
    if (isLive) return Future.value();
    _temporaryRateOriginal ??= commandRate;
    _temporaryRateGeneration = snapshots.value.generation;
    final revision = ++_temporaryRateRevision;
    return _serializeRate(() async {
      if (revision != _temporaryRateRevision) return;
      await _command(() => _setEngineRate(rate));
    });
  }

  Future<void> endTemporaryRate({int? expectedGeneration}) async {
    if (expectedGeneration != null &&
        expectedGeneration != _temporaryRateGeneration) {
      return;
    }
    final rate = _temporaryRateOriginal;
    final sameSource = _temporaryRateGeneration == snapshots.value.generation;
    final revision = ++_temporaryRateRevision;
    if (rate != null && sameSource) await _applyRate(rate);
    if (_temporaryRateRevision == revision) {
      _temporaryRateOriginal = null;
      _temporaryRateGeneration = null;
    }
  }

  Future<void> _applyRate(double rate) => isLive
      ? Future.value()
      : _serializeRate(() => _command(() => _setEngineRate(rate)));

  Future<void> _setEngineRate(double rate) async {
    // Compare inside the command pump: an in-flight hold may still need to
    // finish before its restoration target becomes the current native rate.
    if (engine.currentSnapshot.rate != rate) await engine.setRate(rate);
  }

  Future<void> setRate(double rate) {
    if (isLive || _disposed || _closing) return Future.value();
    final generation = _generation;
    final revision = ++_rateTargetRevision;
    _rateTarget = rate;
    _rateTargetGeneration = generation;
    if (_temporaryRateOriginal != null) _temporaryRateOriginal = rate;
    final memoryRevision = _rateMemory.beginChange();
    _pendingRateMemoryRevision = memoryRevision;
    return _serializeRate(
      () => _command(() async {
        try {
          await _setEngineRate(rate);
          if (_disposed || _closing || generation != _generation) return;
          _rateMemory.remember(rate, revision: memoryRevision);
          _syncFeaturedRate();
        } on PlayerFailure {
          if (generation == _generation) {
            _rateCommands.discardPending();
            _rateTarget = null;
            ++_rateTargetRevision;
          }
          rethrow;
        } finally {
          if (revision == _rateTargetRevision) _rateTarget = null;
        }
      }),
    );
  }

  double _volumeBeforeMute = 100;
  bool _tabMuted = false;

  /// Only an explicit action may restore sound after an interrupted play.
  Future<void> restoreAudio() {
    final generation = _generation;
    final intent = _audioIntentRevision;
    return _volumeCommands.submit(
      () => _command(() async {
        if (!temporarilyMuted || !_canStartAudio(generation, intent)) return;
        final access = await audioFocus!.acquire(_focusListener);
        if (!_canStartAudio(generation, intent) || !temporarilyMuted) return;
        if (access != PlaybackAudioAccess.granted) {
          await _releaseAudioFocus();
          return;
        }
        await engine.setVolume(_suppressedVolume!);
        if (generation != _generation) return;
        if (!_canStartAudio(generation, intent)) {
          await engine.setVolume(0);
          return;
        }
        _suppressedVolume = null;
        _audioUnavailable = false;
        _notify();
      }),
    );
  }

  Future<void> setVolume(double volume) {
    if (volume == 0 && commandVolume > 0) _volumeBeforeMute = commandVolume;
    return _applyVolume(volume, remember: true);
  }

  Future<void> toggleMute({bool tabOnly = false}) {
    final volume = commandVolume;
    if (volume > 0) _volumeBeforeMute = volume;
    return _applyVolume(
      volume > 0 ? 0 : _volumeBeforeMute,
      remember: !tabOnly,
      tabMuted: tabOnly && volume > 0,
    );
  }

  Future<void> _applyVolume(
    double volume, {
    bool remember = false,
    bool tabMuted = false,
  }) {
    if (_disposed || _closing) return Future.value();
    final generation = _generation;
    final revision = ++_volumeTargetRevision;
    _volumeTargetGeneration = generation;
    _volumeTarget = volume;
    final memoryRevision = remember ? _volumeMemory.beginChange() : null;
    return _volumeCommands.submit(
      () => _command(() async {
        if (_disposed || _closing || generation != _generation) return;
        final wasTabMuted = _tabMuted;
        final wasSuppressed = temporarilyMuted;
        _tabMuted = tabMuted;
        try {
          if (volume > 0 &&
              !temporarilyMuted &&
              audioFocus != null &&
              (wasTabMuted || snapshots.value.volume == 0) &&
              _desiredPlaying &&
              _playbackAllowed) {
            final intent = _audioIntentRevision;
            final result = await audioFocus!.acquire(_focusListener);
            if (!_canStartAudio(generation, intent)) {
              if (generation == _generation) _tabMuted = wasTabMuted;
              return;
            }
            _audioUnavailable = result != PlaybackAudioAccess.granted;
            if (_audioUnavailable && _audioOnly) {
              // Keep the requested level for the next play, which must still
              // acquire focus. Do not run a silent listening session.
              await pause();
            } else if (_audioUnavailable) {
              _suppressedVolume = volume;
              await _releaseAudioFocus();
            }
          }
          if (generation != _generation || _disposed || _closing) return;
          if (temporarilyMuted) _suppressedVolume = volume > 0 ? volume : null;
          if (volume == 0) _audioUnavailable = false;
          await engine.setVolume(temporarilyMuted ? 0 : volume);
          if (volume == 0 && generation == _generation && audioFocus != null) {
            await _releaseAudioFocus();
          }
          if (_disposed || _closing || generation != _generation) return;
          if (wasSuppressed || temporarilyMuted) {
            // A second native zero may not produce a new volume snapshot.
            snapshots.value = snapshots.value.copyWith(volume: volume);
            _notify();
          }
          if (_resolving && _isFeaturedClip(detail, part) && !tabMuted) {
            _openingVolume = volume;
          }
          if (memoryRevision != null) {
            _volumeMemory.remember(volume, revision: memoryRevision);
          }
        } on PlayerFailure {
          if (generation == _generation) {
            _tabMuted = wasTabMuted;
            _volumeCommands.discardPending();
            _volumeTarget = null;
            ++_volumeTargetRevision;
          }
          rethrow;
        } finally {
          if (revision == _volumeTargetRevision) _volumeTarget = null;
        }
      }),
    );
  }

  Future<void> _command(Future<void> Function() action) async {
    final generation = _generation;
    try {
      await action();
    } on PlayerFailure catch (failure) {
      if (generation == _generation && !_disposed) {
        _setCommandError(failure);
        _notify();
      }
    }
  }

  static bool _ordinaryDash(PlaybackMedia? source) =>
      source != null &&
      source.kind == PlaybackMediaKind.dash &&
      source.audio != null &&
      !source.isHdr &&
      !source.hasDolbyAudio;

  bool get _canSwitchQualityInPlace =>
      contentTarget == null &&
      _featuredOwner == null &&
      !_audioOnly &&
      !_listeningMode.enabled &&
      !_resolving &&
      !_reopening &&
      !isCastingRemotely &&
      error == null &&
      sourceMatchesAccount &&
      _playbackCommands == null &&
      !snapshots.value.isSeeking &&
      (snapshots.value.phase == PlaybackPhase.paused ||
          snapshots.value.phase == PlaybackPhase.playing) &&
      engine.capabilities.canReuseBackend &&
      _ordinaryDash(media);

  Future<void> changeQuality(int quality) async {
    final video = detail;
    final selected = part;
    if (contentTarget == null && (video == null || selected == null)) return;
    await _open(
      video,
      selected,
      quality: quality,
      manualQuality: true,
      reuseForQualitySwitch: _canSwitchQualityInPlace,
      force: true,
      position: media == null ? _openingPosition : snapshots.value.position,
      rate:
          _temporaryRateOriginal ??
          (media == null ? _openingRate : snapshots.value.rate),
      volume: media == null ? _openingVolume : snapshots.value.volume,
      target: contentTarget,
      title: contentTitle,
    );
  }

  Future<void> changeAudioQuality(AudioQualityPreference quality) async {
    final current = media;
    if (_disposed ||
        _closing ||
        _resolving ||
        isLive ||
        current == null ||
        current.kind != PlaybackMediaKind.dash ||
        !current.audioTracks.any((option) => option.quality == quality) ||
        current.audioQuality == quality) {
      return;
    }
    await _open(
      detail,
      part,
      target: contentTarget,
      title: contentTitle,
      quality: _quality,
      audioQuality: quality,
      reuseForQualitySwitch: _canSwitchQualityInPlace,
      force: true,
      position: snapshots.value.position,
      rate: _temporaryRateOriginal ?? snapshots.value.rate,
      volume: snapshots.value.volume,
      desiredPlaying: _desiredPlaying,
    );
  }

  Future<void> setAudioOnly(bool enabled) async {
    if (_disposed ||
        _closing ||
        enabled == _listeningMode.enabled ||
        (enabled && (!canListen || _resolving))) {
      return;
    }
    await _listeningMode.select(enabled);
  }

  Future<void> _applyListeningMode() async {
    if (_disposed ||
        _closing ||
        _sourceCancellation?.isCancelled != false ||
        !sourceMatchesAccount ||
        isLive ||
        _audioOnly == _listeningMode.enabled ||
        (contentTarget == null && (detail == null || part == null))) {
      return;
    }
    if (_listeningMode.enabled) {
      _featuredSwipePreview = null;
      unawaited(featuredStandby?.clear(owner: this));
      _discardFeaturedPaused();
      _discardFeaturedClaimed();
    }
    await _open(
      detail,
      part,
      target: contentTarget,
      title: contentTitle,
      quality: _quality,
      force: true,
      position: media == null ? _openingPosition : snapshots.value.position,
      rate:
          _temporaryRateOriginal ??
          (media == null ? _openingRate : snapshots.value.rate),
      volume: media == null ? _openingVolume : snapshots.value.volume,
      desiredPlaying: _desiredPlaying,
    );
  }

  Future<void> changeLiveLine(int line) async {
    final current = media;
    if (!isLive ||
        current == null ||
        line < 0 ||
        line >= current.video.urls.length) {
      return;
    }
    if (line == _liveLine && error == null) {
      _liveLinePinned = true;
      if (engine case final PlaybackRouteControl control) {
        control.disableCacheUnderrunRecovery();
      }
      return;
    }
    await changeLiveStream(
      _liveStreamPreference,
      quality: _quality,
      line: line,
    );
  }

  Future<void> changeLiveStream(
    LiveStreamPreference preference, {
    required int quality,
    required int line,
  }) async {
    final current = media;
    if (!isLive || current == null || !sourceMatchesAccount) return;
    final stream = LivePlaybackStream.select(current.liveStreams, preference);
    // A play-info response already contains every stream and CDN for this
    // quality. A new quality or an explicit reload needs a fresh response.
    final selected =
        quality != _quality && quality != (stream?.quality ?? current.quality)
        ? null
        : stream != null
        ? PlaybackMedia.live(
            roomId: current.liveRoomId,
            stream: stream,
            streams: current.liveStreams,
            qualityLabels: current.qualityLabels,
            headers: current.headers,
          )
        : preference == _liveStreamPreference
        ? current
        : null;
    await _open(
      null,
      null,
      quality: quality,
      manualQuality: quality != _quality ? true : null,
      selectedLiveMedia: selected,
      liveLine: line,
      liveLinePinned: true,
      liveStream: preference,
      force: true,
      desiredPlaying: _desiredPlaying,
      volume: snapshots.value.volume,
      target: contentTarget,
      title: contentTitle,
    );
  }

  Future<void> changeVoice(PlaybackVoice voice) async {
    final video = detail;
    final selected = part;
    if (_disposed ||
        _closing ||
        contentTarget != null ||
        video == null ||
        selected == null ||
        repository is! VoicePlaybackRepository) {
      return;
    }
    final option = voice.isOriginal
        ? const PlaybackVoice.original()
        : voiceTracks.where((track) => track.key == voice.key).firstOrNull;
    if (option == null || (option.key == _voice.key && media != null)) return;
    if (_manualSubtitleKey != null &&
        _manualSubtitleKey != '__off__' &&
        option.subtitleLanguage.isNotEmpty) {
      _manualSubtitleKey = _settings.subtitlesEnabled
          ? null
          : option.subtitleLanguage;
    }
    await _open(
      video,
      selected,
      voice: option,
      quality: _quality,
      force: true,
      position: media == null ? _openingPosition : snapshots.value.position,
      rate:
          _temporaryRateOriginal ??
          (media == null ? _openingRate : snapshots.value.rate),
      volume: media == null ? _openingVolume : snapshots.value.volume,
      desiredPlaying: _desiredPlaying,
    );
  }

  Future<void> retry() => _retry(null);

  Future<void> _retry(
    PlaybackMedia? retryMedia, {
    int? liveLine,
    StarvedTrack? starvedTrack,
    bool manualPlay = false,
    bool refreshUrls = false,
  }) async {
    final video = detail;
    final selected = part;
    if (contentTarget != null || (video != null && selected != null)) {
      await _open(
        video,
        selected,
        force: true,
        quality: refreshUrls ? retryMedia?.quality ?? _quality : _quality,
        audioQuality: refreshUrls ? retryMedia?.audioQuality : null,
        position: media == null ? _openingPosition : snapshots.value.position,
        rate:
            _temporaryRateOriginal ??
            (media == null ? _openingRate : snapshots.value.rate),
        volume: media == null ? _openingVolume : snapshots.value.volume,
        desiredPlaying: _desiredPlaying,
        target: contentTarget,
        title: contentTitle,
        allowColorFallback: _allowColorFallback,
        retryMedia: retryMedia,
        starvedTrack: starvedTrack,
        manualPlay: manualPlay,
        refreshUrls: refreshUrls,
        liveLine: liveLine,
      );
    }
  }

  Future<void> stop({bool clearCheckpoints = true}) async {
    _confirmRoute = null;
    _vodRecoveryPosition = null;
    _vodRoute = null;
    _routeObservation = null;
    _liveReadRetries.clear();
    _featuredWaitingForBuffer = false;
    _featuredPresentation = null;
    // Swiping can unmount the previous panel before the selected card's
    // delayed details arrive. Retain its prepared engine through that gap.
    if (clearCheckpoints || _featuredOwner == null) {
      _featuredSwipePreview = null;
      _cancelFeaturedComments();
      unawaited(featuredStandby?.clear(owner: this));
      _discardFeaturedPaused();
    }
    _featuredPlaying = null;
    _featuredWaitingForPanel = false;
    if (_ownsSleepTimer) sleepTimer.cancel();
    _cancelRecovery();
    _suppressedVolume = null;
    _audioUnavailable = false;
    _livePausedAt = null;
    _liveDisconnected = false;
    _roomOffline = false;
    _audioOnly = false;
    _audioQuality = null;
    _nextSourceIntent = null;
    if (clearCheckpoints) {
      _checkpoints.clear();
      _navigationCheckpoints.clear();
      _featuredVisits.clear();
      _featuredHistoryOwner = null;
    }
    _activeOwner = null;
    _openingPosition = null;
    _temporaryRateOriginal = null;
    _temporaryRateGeneration = null;
    _temporaryRateRevision++;
    _manualSubtitleKey = null;
    _voice = const PlaybackVoice.original();
    _voices = const [];
    subtitleLoading = false;
    subtitleMessage = null;
    final generation = ++_generation;
    subtitleTracks = const [];
    subtitleCues = const [];
    selectedSubtitle = -1;
    _clearTimeline();
    _sponsorCancellation?.cancel();
    sponsorSegments = const [];
    _sponsorState = SponsorLoadState.idle;
    sponsorMessage = null;
    _skippedSponsors.clear();
    _sponsorSeeking = false;
    _sourceCancellation?.cancel();
    _subtitleCancellation?.cancel();
    for (final token in _segmentRequests.values) {
      token.cancel();
    }
    _segmentRequests.clear();
    _commentRefreshRequest = null;
    _sentComments.clear();
    // Capture the old progress before invalidating the source. A same-source
    // reopen during the write must advance generation instead of reusing it.
    final savedProgress = _saveProgress();
    _recommendation = null;
    _mobileTiming = null;
    _historyStartedAtSeconds = null;
    _cancelCloudResume();
    media = null;
    _resolving = false;
    await savedProgress;
    if (generation != _generation || _disposed) return;
    contentTarget = null;
    contentTitle = null;
    error = null;
    await engine.stop();
    if (generation != _generation || _disposed) return;
    await _releaseAudioFocus();
    if (generation != _generation || _disposed) return;
    danmaku.replaceEvents(const []);
    _notify();
  }

  Future<void> close({VoidCallback? onPlaybackStopped}) async {
    if (_disposed || _closing) return;
    _closing = true;
    playbackNetwork?.removeListener(_networkChanged);
    _listeningMode.removeListener(_applyListeningMode);
    Object? firstError;
    StackTrace? firstStack;
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error, stackTrace) {
        firstError ??= error;
        firstStack ??= stackTrace;
      }
    }

    await attempt(() async {
      await stop();
      onPlaybackStopped?.call();
    });
    await attempt(_releaseAudioFocus);
    await attempt(() async => _historyReporter?.close());
    _disposed = true;
    for (final subscription in _subscriptions) {
      await attempt(subscription.cancel);
    }
    final playbackCommands = _playbackCommands;
    if (playbackCommands != null) await attempt(() => playbackCommands);
    await attempt(engine.dispose);
    if (featuredStandby case final standby?) {
      await attempt(() => standby.clear(owner: this));
    }
    if (_retiringEngine case final retiring?) await attempt(() => retiring);
    await attempt(() async => snapshots.dispose());
    await attempt(() async => highEnergy.dispose());
    if (_ownsSleepTimer) await attempt(() async => sleepTimer.dispose());
    await attempt(() async => danmakuSendStyle.dispose());
    await attempt(() async => danmaku.dispose());
    _clock.stop();
    super.dispose();
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack!);
    }
  }
}

final class _PlaybackCheckpoint {
  const _PlaybackCheckpoint({
    required this.videoId,
    required this.partKey,
    required this.scope,
    required this.epoch,
    required this.position,
    required this.rate,
    required this.volume,
    required this.quality,
    this.liveLine = 0,
    this.liveLinePinned = false,
    this.liveStream = LiveStreamPreference.automatic,
    required this.desiredPlaying,
    this.subtitleLabel,
    this.target,
    this.voice = const PlaybackVoice.original(),
    this.audioQuality,
  });
  final VideoId? videoId;
  final (String, String?)? partKey;
  final ContentPlaybackTarget? target;
  final String scope;
  final int epoch;
  final Duration? position;
  final double rate;
  final double volume;
  // Null means re-evaluate the default when restoring on another network.
  final int? quality;
  final int liveLine;
  final bool liveLinePinned;
  final LiveStreamPreference liveStream;
  final bool desiredPlaying;
  final String? subtitleLabel;
  final PlaybackVoice voice;
  final AudioQualityPreference? audioQuality;
}

String sponsorCategoryLabel(String category) => switch (category) {
  'sponsor' => '赞助广告',
  'intro' => '片头',
  'outro' => '片尾',
  'selfpromo' => '自我推广',
  'interaction' => '互动提醒',
  'preview' => '预告',
  _ => '标记片段',
};
