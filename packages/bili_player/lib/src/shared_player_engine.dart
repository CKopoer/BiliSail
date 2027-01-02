import 'dart:async';
import 'dart:math' as math;

import '../android_audio_output.dart';
import '../playback_cache_limits.dart';
import 'cache_underrun_monitor.dart';
import 'native_readiness.dart';
import 'playback_backend.dart';
import 'playback_startup.dart';
import 'player_contract.dart';
import 'player_diagnostics.dart';
import 'player_playback_information.dart';
import 'switching_video_output.dart';
import 'validated_source.dart';
import 'video_output.dart';

/// The only writer of playback state, independent of native SDK and platform.
class SharedPlayerEngine
    implements
        PlayerEngine,
        VideoOutputSource,
        AudioGainControl,
        PlaybackCacheControl,
        PlaybackRouteControl,
        AndroidAudioOutputControl,
        PlaybackPresentationControl,
        PlayerInformationSource {
  SharedPlayerEngine({
    required this.createBackend,
    this.createSourceBackend,
    this.schemes = const {'http', 'https', 'file'},
    this.onDiagnostic,
    this.seekCoalescingDelay = Duration.zero,
    VideoOutput? initialVideoOutput,
  }) {
    _output.bind(initialVideoOutput);
  }

  final FutureOr<PlaybackBackend> Function() createBackend;
  final Future<PlaybackBackend?> Function(ValidatedSource, PlaybackOperation)?
  createSourceBackend;
  final Set<String> schemes;
  final void Function(PlayerDiagnosticEvent)? onDiagnostic;
  final Duration seekCoalescingDelay;
  final _output = SwitchingVideoOutput();
  final _snapshots = StreamController<PlaybackSnapshot>.broadcast(sync: true);
  final _failures = StreamController<PlayerFailure>.broadcast(sync: true);
  Timer? _networkRetry;
  Timer? _audioCheck;
  bool _audioReadWarning = false;
  CacheUnderrunMonitor? _underruns;
  bool _canMonitorUnderruns = false;
  ({Duration end, bool rejected})? _pendingRead;
  final _networkClock = Stopwatch()..start();
  Duration? _lastNetworkError;
  PlaybackBackend? _backend;
  PlaybackBackend? get activeBackend => _backend;
  Future<PlaybackBackend>? _allocation;
  StreamSubscription<BackendEvent>? _subscription;
  Future<void> _lifecycle = Future.value();
  Future<void> _controls = Future.value();
  _SeekRequest? _pendingSeek;
  bool _drainingSeeks = false;
  Future<void> _seekRetirement = Future.value();
  Future<void>? _disposal;
  Future<void>? _releaseBarrier;
  Future<PlayerFailure>? _failing;
  PlaybackOperation? _openOperation, _playOperation, _seekOperation;
  PlaybackOperation? _presentationOperation;
  PlaybackOperation? _nativeSeekOperation;
  int _generation = 0,
      _seekRevision = 0,
      _intentRevision = 0,
      _gainRevision = 0;
  bool _disposed = false, _opening = false;
  bool _waitingForPair = false, _backendBuffering = false;
  bool _requiresAudio = false, _requiresVideo = false, _audioConfirmed = false;
  bool _presentationConfirmed = false;
  bool _live = false, _preview = false;
  bool _liveLoadAccepted = false;
  double _gainDb = 0;
  bool _publishing = false;
  final _pendingSnapshots = <PlaybackSnapshot>[];
  PlaybackSnapshot _snapshot = const PlaybackSnapshot(
    phase: PlaybackPhase.idle,
    generation: 0,
  );

  @override
  VideoOutput get videoOutput => _output;
  @override
  Stream<PlaybackSnapshot> get snapshots => _snapshots.stream;
  @override
  Stream<PlayerFailure> get failures => _failures.stream;
  @override
  PlaybackSnapshot get currentSnapshot => _snapshot;
  @override
  PlayerCapabilities get capabilities => PlayerCapabilities(
    externalAudio: true,
    externalAudioHeaders: true,
    canReuseBackend: _canReuseBackend,
  );

  bool get _canReuseBackend =>
      !_disposed &&
      !_opening &&
      !_seeking &&
      _failing == null &&
      _releaseBarrier == null &&
      _backend is ReusablePlaybackBackend &&
      const {
        PlaybackPhase.ready,
        PlaybackPhase.playing,
        PlaybackPhase.paused,
        PlaybackPhase.buffering,
        PlaybackPhase.ended,
      }.contains(_snapshot.phase);

  bool _current(int generation, [PlaybackBackend? backend]) =>
      !_disposed &&
      generation == _generation &&
      (backend == null || identical(backend, _backend));
  bool get _terminal => const {
    PlaybackPhase.idle,
    PlaybackPhase.failed,
    PlaybackPhase.ended,
    PlaybackPhase.disposed,
  }.contains(_snapshot.phase);
  bool get _confirmingAudio =>
      _waitingForPair ||
      _requiresAudio &&
          !_audioConfirmed &&
          _playOperation?.isCancelled == false;
  bool get _seeking =>
      _pendingSeek != null || _seekOperation?.isCancelled == false;

  // Native demuxers own buffering. All event and polling samples use the same
  // media-time endpoint; never infer cache from bytes, bitrate or old seeks.
  PlaybackSnapshot _timeline({
    Duration? position,
    Duration? duration,
    Duration? buffered,
    VideoDimensions? dimensions,
  }) {
    final length = _live ? Duration.zero : duration ?? _snapshot.duration;
    Duration clamp(Duration value) {
      if (value < Duration.zero) return Duration.zero;
      return length > Duration.zero && value > length ? length : value;
    }

    final current = clamp(position ?? _snapshot.position);
    final end = clamp(buffered ?? _snapshot.buffered);
    return _snapshot.copyWith(
      position: current,
      duration: length < Duration.zero ? Duration.zero : length,
      buffered: end < current ? current : end,
      videoDimensions: dimensions,
    );
  }

  void _publish(PlaybackSnapshot value) {
    if (_disposed || value.generation != _generation || value == _snapshot) {
      return;
    }
    _snapshot = value;
    _pendingSnapshots.add(value);
    if (_publishing) return;
    _publishing = true;
    try {
      while (_pendingSnapshots.isNotEmpty) {
        final next = _pendingSnapshots.removeAt(0);
        if (!_disposed && next.generation == _generation) _snapshots.add(next);
      }
    } finally {
      _publishing = false;
    }
  }

  void _diagnose(
    PlayerDiagnosticKind kind, {
    NativeErrorSummary? nativeError,
    PlayerFailureKind? failureKind,
    PlaybackStallReason? stallReason,
    Duration? stalledFor,
    int? nativeErrorCode,
  }) => onDiagnostic?.call(
    PlayerDiagnosticEvent(
      kind: kind,
      snapshot: _snapshot,
      nativeError: nativeError,
      nativeErrorCode: nativeErrorCode,
      failureKind: failureKind,
      stallReason: stallReason,
      stalledFor: stalledFor,
    ),
  );

  Future<void> _serial(Future<void> Function() work) {
    final next = _lifecycle.then((_) => work());
    _lifecycle = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  /// Only short native command dispatch is serialized, never readiness waits.
  Future<void> _control(
    int generation,
    Future<void> Function(PlaybackBackend) work, {
    bool Function()? allowed,
    String? nonFatalErrorMessage,
  }) {
    final source = _openOperation;
    final next = _controls.then((_) async {
      final backend = _backend;
      if (!_current(generation) ||
          backend == null ||
          (allowed != null && !allowed())) {
        return;
      }
      try {
        final command = work(backend);
        if (source == null) {
          await command.timeout(const Duration(seconds: 2));
        } else {
          await source.wait(command, timeout: const Duration(seconds: 2));
        }
      } on SourceSuperseded {
        return;
      } on Object catch (error) {
        if (!_current(generation, backend)) return;
        if (nonFatalErrorMessage != null) {
          throw PlayerFailure(
            PlayerFailureKind.nativePlayback,
            nonFatalErrorMessage,
            generation,
          );
        }
        if (_opening) rethrow;
        throw await _fail(
          error is PlayerFailure
              ? error.kind
              : PlayerFailureKind.nativePlayback,
          interruptNative: true,
        );
      }
    });
    _controls = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  void _interrupt(PlaybackBackend? backend) {
    try {
      backend?.interrupt();
    } on Object {
      // Disposal remains the final barrier even if stop/interrupt is rejected.
    }
  }

  void _invalidate({
    bool retainPresentation = false,
    bool keepBackend = false,
  }) {
    ++_generation;
    ++_intentRevision;
    ++_seekRevision;
    ++_gainRevision;
    _liveLoadAccepted = false;
    _openOperation?.cancel();
    _playOperation?.cancel();
    _seekOperation?.cancel();
    _presentationOperation?.cancel();
    _seekRetirement = Future.value();
    _pendingSeek?.complete();
    _pendingSeek = null;
    _cancelNetworkRetry();
    _underruns = null;
    _canMonitorUnderruns = false;
    _pendingRead = null;
    if (!retainPresentation) {
      _output.clearRetainedFrame();
      if (!keepBackend) _interrupt(_backend);
      _output.bind(null);
    }
  }

  Future<void> _release() {
    if (_releaseBarrier case final barrier?) return barrier;
    final releasing = _releaseResources();
    _releaseBarrier = releasing;
    unawaited(
      releasing.then<void>(
        (_) {
          if (identical(releasing, _releaseBarrier)) _releaseBarrier = null;
        },
        onError: (Object _, StackTrace _) {
          // An uncertain release remains a barrier for all later allocations.
        },
      ),
    );
    return releasing;
  }

  Future<void> _releaseResources() async {
    _output.bind(null);
    await _subscription?.cancel();
    _subscription = null;
    // A late factory remains owned. No replacement allocates over an unknown
    // release, including a factory which returned after its open timed out.
    final allocation = _allocation;
    if (allocation != null) {
      try {
        await allocation;
      } on Object {
        /* No resource was allocated. */
      }
      _allocation = null;
    }
    final old = _backend;
    if (old != null) {
      await old.dispose();
      if (identical(old, _backend)) _backend = null;
    }
  }

  @override
  Future<void> open(ResolvedMediaSource source, OpenOptions options) {
    if (_disposed) {
      return Future.error(
        PlayerFailure(PlayerFailureKind.disposed, '播放器已关闭', _generation),
      );
    }
    final previous = _snapshot;
    final reuseCandidate = _canReuseBackend;
    _invalidate(
      retainPresentation: options.retainPresentation,
      keepBackend: reuseCandidate,
    );
    final generation = _generation;
    final operation = _openOperation = PlaybackOperation(
      generation,
      options.openTimeout,
    );
    if (!options.retainPresentation) {
      _lastNetworkError = null;
    } else {
      // The configurable engine can allocate a fresh child for a failed
      // source. Preserve the throttle after its three-second network check.
      _lastNetworkError ??= _networkClock.elapsed - const Duration(seconds: 3);
    }
    _opening = true;
    _waitingForPair = false;
    _backendBuffering = false;
    _live = switch (source) {
      ProgressiveSource(:final isLive) ||
      ManifestSource(:final isLive) => isLive,
      _ => false,
    };
    _failing = null;
    _gainDb = options.audioGainDb;
    _publish(
      PlaybackSnapshot(
        phase: PlaybackPhase.opening,
        generation: generation,
        position: options.startPosition,
        duration: options.retainPresentation
            ? previous.duration
            : Duration.zero,
        buffered: options.retainPresentation
            ? previous.buffered
            : Duration.zero,
        videoDimensions: options.retainPresentation
            ? previous.videoDimensions
            : null,
        rate: options.rate,
        volume: options.volume,
        desiredPlaying: options.play,
      ),
    );
    return _serial(() async {
      // An opening snapshot can synchronously replace this request before it
      // reaches the lifecycle queue. Never release that replacement's backend.
      if (!_current(generation)) return;
      if (options.retainPresentation) {
        // A session deadline can request replacement before the failure stream
        // arrives. Capture before interrupting that still-visible output too.
        await _output.retainFrame();
        if (!_current(generation)) return;
        if (!reuseCandidate) _interrupt(_backend);
      }
      _diagnose(PlayerDiagnosticKind.openStarted);
      try {
        final plan = ValidatedSource.validate(
          source,
          options,
          generation,
          schemes: schemes,
        );
        operation.check();
        _live = plan.live;
        _preview = source is DashVideoSource;
        _audioConfirmed = false;
        _presentationConfirmed = false;
        await _subscription?.cancel();
        _subscription = null;
        final existing = _backend;
        final reusable = existing is ReusablePlaybackBackend
            ? existing as ReusablePlaybackBackend
            : null;
        if (reuseCandidate && reusable != null && reusable.canReuse(plan)) {
          await operation.wait(_controls);
          await operation.wait(reusable.resetForNextSource(operation));
        } else {
          await _release();
          operation.check();
          final creating = _allocation =
              Future<PlaybackBackend>.sync(() async {
                final preferred = await createSourceBackend?.call(
                  plan,
                  operation,
                );
                if (preferred != null) return preferred;
                operation.check();
                return createBackend();
              }).then((value) {
                _backend = value;
                return value;
              });
          await operation.wait(creating);
          _allocation = null;
        }
        final backend = _backend!;
        _canMonitorUnderruns =
            !_preview &&
            !options.preload &&
            const {'http', 'https'}.contains(plan.media.uri.scheme);
        if (options.hasNetworkAlternative) _monitorUnderruns();
        _output.bind(backend.videoOutput);
        _subscription = backend.events.listen(
          (event) => _event(event, generation, backend),
        );
        final tracks = await operation.wait(
          backend.prepare(
            plan,
            operation,
            onLiveLoaded: plan.live
                ? () async {
                    operation.check();
                    await _control(generation, (b) => b.setRate(1));
                    await _applyVolume(generation);
                    operation.check();
                    _liveLoadAccepted = true;
                    await _playOpeningLive(generation);
                  }
                : null,
          ),
        );
        if ((plan.requiresVideo && !tracks.hasVideo) ||
            (!tracks.hasVideo && !tracks.hasAudio) ||
            (plan.audioOnly && (!tracks.hasAudio || tracks.hasVideo)) ||
            (plan.audio != null &&
                (!tracks.hasAudio || !tracks.externalAudioSelected))) {
          throw PlayerFailure(
            PlayerFailureKind.invalidSource,
            '媒体轨道与请求不符',
            generation,
          );
        }
        _requiresVideo = tracks.hasVideo;
        _requiresAudio = !plan.silent && tracks.hasAudio;
        _audioConfirmed = !_requiresAudio;
        final dimensions = _requiresVideo
            ? await operation.wait(backend.confirmVideo(operation))
            : null;
        operation.check();
        if (!plan.live) {
          await _control(generation, (b) => b.setRate(_snapshot.rate));
        }
        Future<void> confirmReady() async {
          final preload = !plan.live && options.preload && !options.play;
          if ((_snapshot.desiredPlaying || preload) &&
              _pendingSeek == null &&
              _requiresAudio &&
              !_audioConfirmed) {
            final intent = _intentRevision;
            final playOperation = _playOperation = PlaybackOperation(
              generation,
              operation.remaining,
            );
            try {
              await playOperation.wait(backend.confirmAudio(playOperation));
              if (intent == _intentRevision) _audioConfirmed = true;
            } on SourceSuperseded {
              operation.check();
            }
          }
          if (_requiresVideo && (!preload || _snapshot.desiredPlaying)) {
            await _confirmPresentation(backend, operation);
          }
        }

        var startupIntent = _intentRevision;
        do {
          startupIntent = _intentRevision;
          if (plan.live) {
            // Native play/pause already follows the current intent during load.
            await confirmReady();
            continue;
          }
          await finishSynchronizedStartup(
            shouldPlay: () =>
                startupIntent == _intentRevision &&
                _snapshot.desiredPlaying &&
                _pendingSeek == null,
            play: () => operation.wait(
              _control(
                generation,
                (b) => b.play(),
                allowed: () =>
                    startupIntent == _intentRevision &&
                    _snapshot.desiredPlaying &&
                    _pendingSeek == null,
              ),
            ),
            pause: () =>
                operation.wait(_control(generation, (b) => b.pauseAndWait())),
            confirmReady: confirmReady,
            applyVolume: () => operation.wait(_applyVolume(generation)),
            checkActive: operation.check,
          );
        } while (startupIntent != _intentRevision);
        operation.check();
        _opening = false;
        if (!_requiresAudio || _audioConfirmed) _output.clearRetainedFrame();
        _publish(
          _timeline(
            position: tracks.position,
            buffered: backend.buffered ?? tracks.position,
            duration: _live
                ? Duration.zero
                : _snapshot.duration > Duration.zero
                ? _snapshot.duration
                : tracks.duration,
            dimensions: dimensions ?? tracks.dimensions,
          ).copyWith(
            phase: PlaybackPhase.ready,
            rate: _live ? 1 : _snapshot.rate,
          ),
        );
        if (!_current(generation, backend)) return;
        _publish(_snapshot.copyWith(phase: _phase()));
        if (!_current(generation, backend)) return;
        _checkPendingRead(generation, backend);
        _diagnose(PlayerDiagnosticKind.openReady);
      } on SourceSuperseded {
        // The queued lifecycle operation owns release; don't dispose a newer source.
      } on Object catch (error) {
        if (!_current(generation)) return;
        operation.cancel();
        final failure = await _fail(
          error is PlayerFailure
              ? error.kind
              : PlayerFailureKind.nativePlayback,
          interruptNative: true,
        );
        final releasing = _release();
        // Disposal is still required after a failed prepare. Retain a rejected
        // release barrier instead of silently allocating a replacement.
        final remaining = operation.budget - operation.elapsed;
        if (remaining > Duration.zero) {
          try {
            await releasing.timeout(remaining);
          } on TimeoutException {
            // The release stays owned after the open deadline expires.
          }
        }
        throw failure;
      } finally {
        if (_current(generation)) _opening = false;
      }
    });
  }

  PlaybackPhase _phase() => !_snapshot.desiredPlaying
      ? PlaybackPhase.paused
      : (_backendBuffering ||
            _waitingForPair ||
            _snapshot.isSeeking ||
            _pendingSeek != null)
      ? PlaybackPhase.buffering
      : PlaybackPhase.playing;

  Future<void> _applyVolume(int generation) async {
    await _control(generation, (backend) async {
      // Read current settings when the serialized native command runs.
      await backend.setGainDb(_gainDb);
      if (!_current(generation, backend)) return;
      await backend.setVolume(_preview ? 0 : _snapshot.volume);
    });
  }

  void _event(BackendEvent event, int generation, PlaybackBackend backend) {
    if (!_current(generation, backend)) return;
    // A live read error or a rejected range can precede the last cached
    // frame. Keep the evidence until new data arrives or the source changes.
    final pending = _pendingRead;
    if (event.kind == BackendEventKind.networkError) {
      final rejected = event.failureKind == PlayerFailureKind.networkRejected;
      if (rejected || _live) {
        _pendingRead = (
          end: backend.buffered ?? _snapshot.buffered,
          rejected: rejected || pending?.rejected == true,
        );
      }
    } else if (event.kind == BackendEventKind.sample &&
        pending != null &&
        event.buffered != null &&
        event.buffered! > pending.end) {
      _pendingRead = null;
      if (pending.rejected) {
        _networkRetry?.cancel();
        _networkRetry = null;
      }
    }
    if (_opening &&
        _liveLoadAccepted &&
        (event.kind == BackendEventKind.ended ||
            event.kind == BackendEventKind.failure)) {
      // Live can reach EOF while the output is still waiting for its first
      // frame. Release it through the same bounded open-failure path.
      final kind = event.kind == BackendEventKind.ended
          ? PlayerFailureKind.liveReadTerminated
          : event.failureKind;
      _openOperation?.cancel(PlayerFailure(kind, '直播在准备过程中中断', generation));
      return;
    }
    if (event.kind == BackendEventKind.buffering) {
      _backendBuffering = event.value ?? false;
    }
    if (event.kind == BackendEventKind.ended &&
        (_pendingSeek != null || _snapshot.isSeeking)) {
      return;
    }
    if ((_opening || _confirmingAudio) &&
        event.kind == BackendEventKind.sample) {
      _publish(
        _snapshot.copyWith(
          duration: _live
              ? Duration.zero
              : (event.duration ?? Duration.zero) > Duration.zero
              ? event.duration
              : null,
          videoDimensions: event.dimensions,
        ),
      );
      return;
    }
    if ((_opening || _confirmingAudio) &&
        event.kind == BackendEventKind.buffering) {
      _backendBuffering = event.value ?? false;
      _publish(_snapshot.copyWith(isBuffering: _backendBuffering));
      return;
    }
    if (_terminal ||
        _opening ||
        _pendingSeek != null ||
        _snapshot.isSeeking ||
        _failing != null) {
      return;
    }
    switch (event.kind) {
      case BackendEventKind.sample:
        if (_snapshot.phase == PlaybackPhase.playing &&
            event.position != null &&
            event.position! > _snapshot.position) {
          _underruns?.advanced();
        }
        _publish(
          _timeline(
            position: event.position,
            duration: _live ? Duration.zero : event.duration,
            buffered: event.buffered,
            dimensions: event.dimensions,
          ),
        );
      case BackendEventKind.buffering:
        _backendBuffering = event.value ?? false;
        if (_backendBuffering) _stopAudioCheck();
        _underruns?.bufferingChanged(
          _backendBuffering && _snapshot.desiredPlaying,
        );
        _publish(
          _snapshot.copyWith(
            isBuffering: event.value ?? false,
            phase: !_snapshot.desiredPlaying
                ? PlaybackPhase.paused
                : (event.value ?? false)
                ? PlaybackPhase.buffering
                : PlaybackPhase.playing,
          ),
        );
        _checkPendingRead(generation, backend);
        if (!_backendBuffering) _checkAudio(generation, backend);
      case BackendEventKind.playing:
        // Native state is evidence, never a new user intent. A delayed play
        // callback cannot revoke pause or resurrect a terminal source.
        if (!_snapshot.desiredPlaying && event.value == true) {
          unawaited(_control(generation, (b) => b.pauseAndWait()));
        }
      case BackendEventKind.ended:
        _stopAudioCheck();
        _audioReadWarning = false;
        _underruns?.reset();
        if (_live &&
            _snapshot.desiredPlaying &&
            (_networkRetry != null || _pendingRead != null)) {
          // A completed callback can beat the pending SDK network-error timer.
          unawaited(_fail(PlayerFailureKind.liveReadTerminated));
          return;
        }
        final position = event.position ?? _snapshot.position;
        final duration = _snapshot.duration;
        if (_requiresVideo &&
            !_live &&
            _snapshot.desiredPlaying &&
            duration > Duration.zero &&
            duration - position > const Duration(milliseconds: 500)) {
          final revision = _seekRevision;
          _diagnose(
            PlayerDiagnosticKind.playbackStalled,
            failureKind: PlayerFailureKind.videoInterrupted,
            stallReason: PlaybackStallReason.videoBuffer,
          );
          if (!_current(generation, backend) || revision != _seekRevision) {
            return;
          }
          unawaited(_fail(PlayerFailureKind.videoInterrupted));
          return;
        }
        // At audio-only EOF the sampled audio clock can lag behind the
        // container duration, especially at higher playback rates.
        final completed = !_requiresVideo && duration > Duration.zero
            ? _timeline(position: duration)
            : _snapshot.copyWith(position: position);
        _publish(
          completed.copyWith(
            phase: PlaybackPhase.ended,
            desiredPlaying: false,
            isBuffering: false,
            isSeeking: false,
          ),
        );
      case BackendEventKind.networkError:
        if (_pendingRead?.rejected != true || _backendBuffering) {
          _checkNetwork(generation, backend);
        }
      case BackendEventKind.audioReadWarning:
        if (_requiresAudio && _requiresVideo && !_live && !_confirmingAudio) {
          _audioReadWarning = true;
          _checkAudio(generation, backend);
        }
      case BackendEventKind.failure:
        // A matching network error can be followed immediately by END_FILE.
        // An active live reader can terminate with either EOF or a native
        // error. Both must reach the same bounded live recovery decision.
        var kind = event.failureKind;
        if (kind == PlayerFailureKind.nativePlayback && _networkRetry != null) {
          if (_live) {
            kind = PlayerFailureKind.liveReadTerminated;
          } else if (_starvedForNetwork(backend)) {
            kind = PlayerFailureKind.networkOpen;
          }
        }
        unawaited(_fail(kind));
    }
  }

  void _checkPendingRead(int generation, PlaybackBackend backend) {
    if (_pendingRead != null &&
        _backendBuffering &&
        _current(generation, backend)) {
      _checkNetwork(generation, backend);
    }
  }

  void _stopAudioCheck() {
    _audioCheck?.cancel();
    _audioCheck = null;
  }

  // A full EDL video queue can release mpv's cache pause with the audio
  // reader already at EOF. Only probe after an instance-local warning.
  void _checkAudio(int generation, PlaybackBackend backend) {
    if (!_audioReadWarning ||
        _audioCheck != null ||
        backend is! NativeCacheReader ||
        !_current(generation, backend) ||
        _seeking ||
        _failing != null ||
        _snapshot.phase != PlaybackPhase.playing ||
        !_snapshot.desiredPlaying) {
      return;
    }
    final resume = _snapshot.position;
    final reader = backend as NativeCacheReader;
    int? lastPosition, lastAudio;
    var sampling = false;
    _audioCheck = Timer.periodic(const Duration(milliseconds: 250), (
      timer,
    ) async {
      if (sampling) return;
      sampling = true;
      final state = await reader.sampleCache();
      sampling = false;
      if (!identical(timer, _audioCheck)) return;
      final previous = lastPosition;
      final position = state?.nativePositionMs;
      final audio = state?.audioPositionMs;
      final emptyAudio =
          state != null &&
          state.coreIdle == false &&
          state.pausedForCache == false &&
          state.cacheReading == false &&
          state.audioCacheDurationMs == 0 &&
          (state.videoCacheDurationMs ?? 0) > 0 &&
          position != null &&
          // DASH tracks can legitimately end at slightly different times.
          _snapshot.duration.inMilliseconds - position > 2000;
      // Neither a missing property nor an isolated corrupt packet is enough.
      // Require the timeline to advance without any new audio on two reads.
      final lost =
          emptyAudio &&
          previous != null &&
          position > previous &&
          audio == lastAudio;
      // The first sample may coincide with a refill or an unfinished read.
      // Break the streak on inconclusive data and never extend the window.
      final refilled = (state?.audioCacheDurationMs ?? 0) > 0;
      final advancing = previous != null && audio != null && audio != lastAudio;
      if (!lost && !refilled && !advancing && timer.tick < 4) {
        lastPosition = emptyAudio ? position : null;
        lastAudio = audio;
        return;
      }
      _stopAudioCheck();
      _audioReadWarning = false;
      if (!lost) return;
      onDiagnostic?.call(
        PlayerDiagnosticEvent(
          kind: PlayerDiagnosticKind.playbackStalled,
          snapshot: _snapshot,
          nativeState: state,
          failureKind: PlayerFailureKind.networkRead,
          stallReason: PlaybackStallReason.audioClock,
        ),
      );
      if (_current(generation, backend) &&
          !_seeking &&
          _snapshot.desiredPlaying) {
        // Replay the brief observation interval so no dialogue is skipped.
        unawaited(
          _fail(
            PlayerFailureKind.networkRead,
            resumePosition: resume,
            starvedTrack: StarvedTrack.audio,
          ),
        );
      }
    });
  }

  void _checkNetwork(int generation, PlaybackBackend backend) {
    if (!_snapshot.desiredPlaying || _networkRetry != null) return;
    final now = _networkClock.elapsed;
    final last = _lastNetworkError;
    final rejected = _pendingRead?.rejected == true;
    if (!rejected &&
        !_live &&
        last != null &&
        now - last < const Duration(seconds: 10)) {
      return;
    }
    _lastNetworkError = now;
    final errorPosition = _snapshot.position;
    _networkRetry = Timer(const Duration(seconds: 3), () async {
      // core-idle and paused-for-cache can arrive in either order. Judge
      // recovery by the current reader and its progress during the grace time.
      final playing =
          _live &&
          !_backendBuffering &&
          _snapshot.position > errorPosition &&
          backend.pausedForCache != true;
      var ended = false;
      if (playing && backend is NativeCacheReader) {
        // A terminated FLV reader may still release its final cached packets.
        // Check once on error, without polling healthy streams.
        final timer = _networkRetry;
        final state = await (backend as NativeCacheReader).sampleCache();
        if (!identical(timer, _networkRetry)) return;
        ended = state?.cacheEof == true && state?.cacheReading == false;
      }
      _networkRetry = null;
      if (!_current(generation, backend) ||
          _terminal ||
          _seeking ||
          !_snapshot.desiredPlaying ||
          (playing && !ended)) {
        return;
      }
      if (_live || _starvedForNetwork(backend)) {
        unawaited(_fail(PlayerFailureKind.networkRead));
      }
    });
  }

  void _cancelNetworkRetry({bool keepAudioWarning = false}) {
    _stopAudioCheck();
    if (!keepAudioWarning) _audioReadWarning = false;
    _underruns?.reset();
    _networkRetry?.cancel();
    _networkRetry = null;
  }

  @override
  void confirmNetworkRecovery({required bool hasNetworkAlternative}) {
    if (_live || _terminal || _disposed) return;
    _lastNetworkError = null;
    if (hasNetworkAlternative) _monitorUnderruns();
  }

  void _monitorUnderruns() {
    final backend = _backend;
    if (!_canMonitorUnderruns ||
        backend is! NativeCacheReader ||
        _underruns != null) {
      return;
    }
    final generation = _generation;
    _underruns = CacheUnderrunMonitor(
      live: _live,
      sample: (backend as NativeCacheReader).sampleCache,
      snapshot: () => _snapshot,
      now: () => _networkClock.elapsed,
      onUnderrun: (state, track) {
        if (!_current(generation, backend) || _seeking || _terminal) {
          return;
        }
        onDiagnostic?.call(
          PlayerDiagnosticEvent(
            kind: PlayerDiagnosticKind.playbackStalled,
            snapshot: _snapshot,
            nativeState: state,
            failureKind: PlayerFailureKind.cacheUnderrun,
            stallReason: PlaybackStallReason.repeatedCacheUnderrun,
          ),
        );
        if (_current(generation, backend) &&
            !_seeking &&
            _snapshot.desiredPlaying) {
          unawaited(
            _fail(PlayerFailureKind.cacheUnderrun, starvedTrack: track),
          );
        }
      },
    );
  }

  @override
  void disableCacheUnderrunRecovery() {
    _underruns?.reset();
    _underruns = null;
  }

  bool _starvedForNetwork(PlaybackBackend backend) {
    if (!_backendBuffering) return false;
    if (backend.pausedForCache case final paused?) return paused;
    // The SDK reports an absolute endpoint, including at a resumed position.
    final end = backend.buffered;
    return end != null && end - _snapshot.position < const Duration(seconds: 1);
  }

  Future<PlayerFailure> _fail(
    PlayerFailureKind kind, {
    bool interruptNative = false,
    Duration? resumePosition,
    StarvedTrack? starvedTrack,
  }) {
    if (_failing case final failing?) return failing;
    if (_pendingRead?.rejected == true &&
        const {
          PlayerFailureKind.networkOpen,
          PlayerFailureKind.networkRead,
          PlayerFailureKind.liveReadTerminated,
          PlayerFailureKind.cacheUnderrun,
          PlayerFailureKind.videoInterrupted,
          PlayerFailureKind.nativePlayback,
        }.contains(kind)) {
      kind = PlayerFailureKind.networkRejected;
    }
    final generation = _generation;
    final backend = _backend;
    final failure = PlayerFailure(
      kind,
      switch (kind) {
        PlayerFailureKind.unsupportedVideoColor => '当前播放后端无法正确显示此视频色彩',
        PlayerFailureKind.audioOutput => '无法初始化音频输出，请检查系统声音输出设备后重试',
        PlayerFailureKind.videoInterrupted => '视频加载中断，已暂停播放',
        PlayerFailureKind.invalidSource => '无效的媒体源或播放参数',
        PlayerFailureKind.unsupportedHeaders => '不支持的媒体请求头',
        _ => '音视频播放失败，请重新加载或切换线路',
      },
      generation,
      starvedTrack: kind == PlayerFailureKind.networkRejected
          ? null
          : starvedTrack,
    );
    final result = Completer<PlayerFailure>();
    _failing = result.future;
    if (kind == PlayerFailureKind.videoInterrupted) {
      _diagnose(PlayerDiagnosticKind.videoInterrupted, failureKind: kind);
    }
    _playOperation?.cancel();
    _seekOperation?.cancel();
    _presentationOperation?.cancel();
    _cancelNetworkRetry();
    unawaited(() async {
      var released = false;
      try {
        if (backend != null) {
          var paused = false;
          try {
            paused = await backend.pauseAndWait().timeout(
              const Duration(seconds: 2),
            );
          } on Object {
            // No complete native pause was acknowledged.
          }
          if (_current(generation, backend)) await _output.retainFrame();
          if (!_current(generation, backend)) return;
          // Failed commands must still retire pending native I/O. Capture the
          // visible frame first so interrupting that slot cannot blank it.
          if (paused && interruptNative) _interrupt(backend);
          if (!paused) {
            _interrupt(backend);
            try {
              await _release();
            } on Object {
              // Retain the rejected release barrier; never allocate over it.
            }
            released = _backend == null;
          }
        }
        if (_current(generation, released ? null : backend)) {
          _publish(
            _snapshot.copyWith(
              phase: PlaybackPhase.failed,
              position: resumePosition,
              desiredPlaying: false,
              isBuffering: false,
              isSeeking: false,
            ),
          );
          if (_current(generation, released ? null : backend)) {
            _failures.add(failure);
            _diagnose(PlayerDiagnosticKind.failed, failureKind: kind);
          }
        }
      } finally {
        result.complete(failure);
      }
    }());
    return result.future;
  }

  Future<void> _playOpeningLive(int generation) => _control(
    generation,
    (backend) => backend.play(),
    allowed: () => _liveLoadAccepted && _snapshot.desiredPlaying,
  );

  Future<void> _confirmPresentation(
    PlaybackBackend backend,
    PlaybackOperation operation,
  ) async {
    await operation.wait(backend.confirmPresentation(operation));
    if (_current(operation.generation, backend)) _presentationConfirmed = true;
  }

  @override
  Future<void> confirmPreparedPresentation(Duration timeout) async {
    final backend = _backend;
    if (_presentationConfirmed || !_requiresVideo || backend == null) return;
    _presentationOperation?.cancel();
    final operation = _presentationOperation = PlaybackOperation(
      _generation,
      timeout,
    );
    try {
      await _confirmPresentation(backend, operation);
    } finally {
      if (identical(_presentationOperation, operation)) {
        _presentationOperation = null;
      }
    }
  }

  @override
  Future<void> play() {
    if (_disposed ||
        _failing != null ||
        _snapshot.phase == PlaybackPhase.idle) {
      return Future.value();
    }
    ++_intentRevision;
    _publish(_snapshot.copyWith(desiredPlaying: true));
    if (_opening && _liveLoadAccepted) return _playOpeningLive(_generation);
    if (_opening || _seeking) return Future.value();
    return _runPlay(_generation);
  }

  Future<void> _runPlay(int generation) async {
    final backend = _backend;
    if (!_current(generation) || backend == null || !_snapshot.desiredPlaying) {
      return;
    }
    _playOperation?.cancel();
    final operation = _playOperation = PlaybackOperation(
      generation,
      _seekOperation?.remaining ?? const Duration(seconds: 15),
    );
    final intent = _intentRevision;
    bool allowed() =>
        !operation.isCancelled &&
        _snapshot.desiredPlaying &&
        intent == _intentRevision &&
        !_snapshot.isSeeking;
    try {
      if (_live) {
        await operation.wait(
          _control(generation, (b) => b.play(), allowed: allowed),
        );
      }
      final confirmAudio = !_audioConfirmed;
      if (confirmAudio || (_requiresVideo && !_presentationConfirmed)) {
        _waitingForPair = true;
        _publish(_snapshot.copyWith(phase: _phase()));
        // A paused open already applied the user settings.
        // A first play only needs the evidence deferred by a paused open.
        if (_requiresAudio && confirmAudio) {
          await operation.wait(backend.confirmAudio(operation));
        }
        if (_requiresVideo) {
          await _confirmPresentation(backend, operation);
        }
      }
      if (!_live) {
        await operation.wait(
          _control(generation, (b) => b.play(), allowed: allowed),
        );
      }
      if (!_current(generation, backend) || !allowed()) return;
      _audioConfirmed = true;
      _waitingForPair = false;
      _output.clearRetainedFrame();
      _publish(
        _timeline(buffered: backend.buffered)
            .copyWith(phase: _phase(), isBuffering: _backendBuffering),
      );
      _checkPendingRead(generation, backend);
      _checkAudio(generation, backend);
    } on SourceSuperseded {
      final failing = _failing;
      if (_current(generation, backend) && failing != null) throw await failing;
    } on Object catch (error) {
      if (_current(generation, backend) && !operation.isCancelled) {
        throw await _fail(
          error is PlayerFailure
              ? error.kind
              : PlayerFailureKind.nativePlayback,
          interruptNative: true,
        );
      }
    } finally {
      if (_current(generation, backend) &&
          identical(operation, _playOperation)) {
        _waitingForPair = false;
      }
    }
  }

  @override
  Future<void> pause() {
    _cancelNetworkRetry(keepAudioWarning: true);
    if (_disposed || _snapshot.phase == PlaybackPhase.idle) {
      return Future.value();
    }
    ++_intentRevision;
    _playOperation?.cancel();
    _waitingForPair = false;
    final generation = _generation;
    _publish(
      _snapshot.copyWith(
        desiredPlaying: false,
        isBuffering: _backendBuffering,
        phase: _terminal || _opening ? _snapshot.phase : PlaybackPhase.paused,
      ),
    );
    return _control(generation, (b) => b.pauseAndWait());
  }

  @override
  Future<void> seek(Duration target) {
    _cancelNetworkRetry();
    if (target < Duration.zero) throw ArgumentError.value(target, 'target');
    if (_disposed ||
        _live ||
        _failing != null ||
        _snapshot.phase == PlaybackPhase.idle) {
      return Future.value();
    }
    final generation = _generation;
    final request = _SeekRequest(generation, ++_seekRevision, target);
    _pendingSeek?.complete();
    _pendingSeek = request;
    final pending = _seekOperation;
    if (pending != null && !pending.isCancelled) {
      pending.cancel();
      if (identical(pending, _nativeSeekOperation)) {
        _seekRetirement = () async {
          await _backend?.cancelSeek();
        }();
        unawaited(_seekRetirement.then<void>((_) {}, onError: (Object _) {}));
      }
    }
    _playOperation?.cancel();
    if (!_drainingSeeks) unawaited(_drainSeeks());
    return request.done.future;
  }

  Future<void> _drainSeeks() async {
    _drainingSeeks = true;
    try {
      while (_pendingSeek != null) {
        // Opening and gesture bursts retain one target, without allocating a
        // Future chain (or a native callback slot) for every pointer/key event.
        final lifecycle = _lifecycle;
        await lifecycle;
        if (!identical(lifecycle, _lifecycle)) continue;
        if (seekCoalescingDelay > Duration.zero) {
          await Future<void>.delayed(seekCoalescingDelay);
        }
        if (!identical(lifecycle, _lifecycle)) continue;
        final request = _pendingSeek;
        if (request == null) continue;
        _pendingSeek = null;
        try {
          await _seekTo(request);
          request.complete();
        } on Object catch (error, stack) {
          request.done.completeError(error, stack);
        }
      }
    } finally {
      _drainingSeeks = false;
    }
  }

  Future<void> _seekTo(_SeekRequest request) async {
    final generation = request.generation;
    final revision = request.revision;
    final backend = _backend;
    if (!_current(generation) ||
        revision != _seekRevision ||
        backend == null ||
        _failing != null) {
      return;
    }
    final duration = _snapshot.duration;
    final target = duration > Duration.zero && request.target > duration
        ? duration
        : request.target;
    final operation = _seekOperation = PlaybackOperation(
      generation,
      backend.seekTimeout,
      revision: revision,
    );
    _publish(
      _snapshot.copyWith(
        isSeeking: true,
        phase: _snapshot.phase == PlaybackPhase.ended
            ? PlaybackPhase.paused
            : null,
      ),
    );
    try {
      if (!_current(generation, backend) || revision != _seekRevision) return;
      await operation.wait(_seekRetirement);
      _nativeSeekOperation = operation;
      final position = await operation.wait(backend.seekTo(target, operation));
      if (identical(operation, _nativeSeekOperation)) {
        _nativeSeekOperation = null;
      }
      if (!_current(generation, backend) || revision != _seekRevision) return;
      if (!_snapshot.desiredPlaying) _output.clearRetainedFrame();
      // seekTo owns the native target barrier. Do not pause and prepare the
      // already-confirmed pair a second time when restoring playback intent.
      _audioConfirmed = true;
      _publish(
        _timeline(
          position: position,
          buffered: backend.buffered ?? position,
        ).copyWith(
          isSeeking: false,
          isBuffering: _backendBuffering,
          phase: !_snapshot.desiredPlaying
              ? PlaybackPhase.paused
              : _backendBuffering
              ? PlaybackPhase.buffering
              : PlaybackPhase.playing,
        ),
      );
      if (!_current(generation, backend) || revision != _seekRevision) return;
      if (_snapshot.desiredPlaying) {
        await _runPlay(generation);
      }
    } on SourceSuperseded {
      final failing = _failing;
      if (_current(generation, backend) && failing != null) {
        throw await failing;
      }
      return;
    } on Object catch (error) {
      if (_current(generation, backend) &&
          revision == _seekRevision &&
          !operation.isCancelled) {
        throw await _fail(
          error is PlayerFailure
              ? error.kind
              : PlayerFailureKind.nativePlayback,
          interruptNative: true,
        );
      }
    } finally {
      if (identical(operation, _nativeSeekOperation)) {
        _nativeSeekOperation = null;
      }
      if (identical(operation, _seekOperation)) _seekOperation = null;
    }
  }

  @override
  Future<void> setAndroidAudioOutput(AndroidAudioOutput output) => _control(
    _generation,
    (backend) async {
      if (backend case final AndroidAudioOutputControl control) {
        await control.setAndroidAudioOutput(output);
      }
    },
    allowed: () => !_opening && !_terminal,
    nonFatalErrorMessage: '当前播放的音频输出更新失败',
  );

  @override
  Future<void> setCacheLimits(PlaybackCacheLimits limits) {
    if (!isValidPlaybackCacheLimits(limits)) {
      throw ArgumentError.value(limits, 'limits');
    }
    return _control(
      _generation,
      (backend) async {
        if (backend case final PlaybackCacheControl control) {
          await control.setCacheLimits(limits);
        }
      },
      allowed: () => !_opening && !_terminal,
      nonFatalErrorMessage: '当前播放的缓存大小更新失败',
    );
  }

  @override
  Future<void> setRate(double rate) {
    if (!rate.isFinite || rate <= 0) throw ArgumentError.value(rate, 'rate');
    if (_disposed || _live) return Future.value();
    if (rate != _snapshot.rate) _underruns?.reset();
    _publish(_snapshot.copyWith(rate: rate));
    if (_opening) return Future.value();
    return _control(_generation, (b) => b.setRate(_snapshot.rate));
  }

  @override
  Future<void> setVolume(double volume) {
    if (!volume.isFinite || volume < 0 || volume > 100) {
      throw ArgumentError.value(volume, 'volume');
    }
    if (_disposed) return Future.value();
    _publish(_snapshot.copyWith(volume: volume));
    if (_opening && !_liveLoadAccepted) return Future.value();
    return _control(
      _generation,
      (b) => b.setVolume(_preview ? 0 : _snapshot.volume),
    );
  }

  @override
  Future<void> setAudioGain(double gainDb) async {
    if (!ValidatedSource.validGain(gainDb)) {
      throw ArgumentError.value(gainDb, 'gainDb');
    }
    final generation = _generation;
    final revision = ++_gainRevision;
    if (_opening && !_liveLoadAccepted) {
      _gainDb = gainDb;
      return;
    }
    final start = _gainDb;
    final from = math.pow(10, start / 20).toDouble();
    final to = math.pow(10, gainDb / 20).toDouble();
    for (var step = 1; step <= 9; step++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (!_current(generation) || revision != _gainRevision) return;
      final amplitude = to + (from - to) * math.exp(-step * 10 / 15);
      _gainDb = step == 9 ? gainDb : 20 * math.log(amplitude) / math.ln10;
      await _control(
        generation,
        (b) => b.setGainDb(_gainDb),
        allowed: () => revision == _gainRevision,
      );
    }
  }

  @override
  Future<PlayerPlaybackInformation?> inspectPlaybackInformation() async {
    final generation = _generation;
    final backend = _backend;
    if (_disposed || _opening || backend == null) return null;
    try {
      final info = await backend
          .inspectPlaybackInformation(generation)
          .timeout(const Duration(seconds: 1));
      return _current(generation, backend)
          ? info?.withGeneration(generation)
          : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<void> stop() {
    if (_disposed) return _disposal ?? Future.value();
    _invalidate();
    final generation = _generation;
    _opening = false;
    return _serial(() async {
      if (!_current(generation)) return;
      await _release();
      if (_current(generation)) {
        _publish(
          PlaybackSnapshot(phase: PlaybackPhase.idle, generation: generation),
        );
      }
    });
  }

  @override
  Future<void> dispose() {
    if (_disposal case final disposal?) return disposal;
    final completed = Completer<void>();
    _disposal = completed.future;
    _disposed = true;
    _invalidate();
    final releasing = _serial(() async {
      await _release();
      _output.dispose();
      await _snapshots.close();
      await _failures.close();
    });
    unawaited(
      releasing.then<void>(
        (_) => completed.complete(),
        onError: (Object error, StackTrace stack) =>
            completed.completeError(error, stack),
      ),
    );
    return completed.future;
  }
}

final class _SeekRequest {
  _SeekRequest(this.generation, this.revision, this.target);
  final int generation, revision;
  final Duration target;
  final done = Completer<void>();
  void complete() => done.complete();
}
