import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:media_kit/media_kit.dart' as mk;

import '../playback_cache_limits.dart';
import 'player_contract.dart';
import 'android_media_leases.dart';
import 'player_diagnostics.dart';
import 'player_playback_information.dart';
import 'native_playback_information.dart';
import 'native_readiness.dart';
import 'playback_backend.dart';
import 'validated_source.dart';
import 'native_media_options.dart';
import '../android_audio_output.dart';
import 'native_playback_policy.dart';
import 'native_player_properties.dart';
import 'native_buffering_diagnostics.dart';
import 'native_load_observer.dart';
import 'native_audio_gain.dart';
import 'dolby_audio_output.dart';
import 'android_dolby_backend.dart';
import 'native_video_frame_queue.dart';
import 'native_video_color.dart';
import 'native_hdr_output.dart';
import 'video_dimensions.dart';
import 'media_kit_video_output.dart';
import 'video_output.dart';

/// mpv commands and observations for one source; owns no playback state.
final class MediaKitBackend
    implements
        PlaybackBackend,
        NativeCacheReader,
        ReusablePlaybackBackend,
        PlaybackCacheControl,
        AndroidAudioOutputControl {
  MediaKitBackend({
    required this.snapshot,
    this.onDiagnostic,
    bool? experimentalVideoFrameQueue,
    bool? experimentalAndroidViewport,
    VideoDimensions? androidBenchmarkSize,
    this.experimentalAudioAutosync,
    Future<mk.Player> Function()? createPlayer,
  }) : _createPlayer =
           createPlayer ??
           (() => createNativePlayer(
             experimentalAudioAutosync: experimentalAudioAutosync,
           )),
       _videoOutput = MediaKitVideoOutput(
         limitAndroidOutputToViewport: experimentalAndroidViewport,
         androidBenchmarkSize: androidBenchmarkSize,
       ),
       experimentalVideoFrameQueue = resolveVideoFrameQueueEnabled(
         isAndroid: Platform.isAndroid,
         enabledOverride: experimentalVideoFrameQueue,
       );
  final PlaybackSnapshot Function() snapshot;
  final Future<mk.Player> Function() _createPlayer;
  PlaybackSnapshot get _snapshot => snapshot();
  final void Function(PlayerDiagnosticEvent)? onDiagnostic;
  final bool experimentalVideoFrameQueue;
  final int? experimentalAudioAutosync;
  bool _videoFrameQueueActive = false;
  bool get videoFrameQueueActive => _videoFrameQueueActive;
  var _mediaLeases = AndroidMediaLeases();
  final _events = StreamController<BackendEvent>.broadcast(sync: true);
  final _generationChanges = StreamController<int>.broadcast(sync: true);
  final _seekChanges = StreamController<int>.broadcast(sync: true);
  final MediaKitVideoOutput _videoOutput;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  mk.Player? _player;
  NativeLoadObserver? _nativeLoad;
  Future<NativeLoadObserver>? _attachingLoad;
  NativeAudioGain? _audioGain;
  DesktopDolbyOutput? _dolbyOutput;
  AppleJocOutput? _appleJocOutput;
  Future<mk.Player>? _creating;
  Future<void>? _disposal;
  PlaybackOperation? _preparation;
  PlaybackOperation? _seek;
  bool _disposed = false;
  bool _requiresVideoColorMapping = false;
  bool _embeddedGpuNext = false;
  bool _hdrHint = false;
  String? _videoCodecHint;
  OpenOptions? _lastOptions;
  final _audioRoute = MobileAudioRoute();
  AndroidAudioOutput _androidOutput = defaultAndroidAudioOutput;
  bool _deferOutput = false;
  bool _muted = false;
  bool? _liveCache;
  NativeStandbyCache? _standbyCache;
  NativeVodCache? _vodCache;
  int _generation = 0;
  int _seekRevision = 0;
  NativeReadinessStage? _readinessStage;
  Timer? _startupCacheCheck;
  Future<void> Function()? _sourceOptionsHook;
  bool _networkOpenError = false;
  NativeErrorSummary? _fatalLiveRead;
  NativeBufferingDiagnostics? _bufferDiagnostics;
  NativePlaybackSampler? _cacheSampler;
  @override
  Future<NativePlaybackState?> sampleCache() async {
    final cache = _vodCache;
    final state = await _cacheSampler?.sample();
    if (cache != null &&
        identical(cache, _vodCache) &&
        state != null &&
        !_disposed &&
        _standbyCache == null &&
        _snapshot.desiredPlaying &&
        _snapshot.phase == PlaybackPhase.buffering &&
        !_snapshot.isSeeking) {
      cache.observeWait(state);
    }
    return state;
  }

  DiagnosticSourceKind? diagnosticSourceKind;
  NativeReadinessStage? get readinessStage => _readinessStage;
  double get appliedAudioGainDb => _audioGain?.gainDb ?? 0;
  @override
  Duration get seekTimeout => const Duration(seconds: 12);
  @override
  VideoOutput get videoOutput => _videoOutput;
  @override
  Stream<BackendEvent> get events => _events.stream;
  ({int? width, int? height})? get debugRequestedVideoViewport =>
      _videoOutput.debugRequestedViewport;
  void _emit(BackendEvent event) {
    if (!_disposed && !_events.isClosed) _events.add(event);
  }

  void _enterStage(NativeReadinessStage stage) {
    _readinessStage = stage;
    if (_snapshot.phase == PlaybackPhase.opening &&
        (diagnosticSourceKind == DiagnosticSourceKind.liveManifest ||
            diagnosticSourceKind == DiagnosticSourceKind.liveProgressive)) {
      _diagnose(PlayerDiagnosticKind.openStageChanged);
    }
  }

  void _diagnose(
    PlayerDiagnosticKind kind, {
    NativeErrorSummary? nativeError,
    NativeLogSeverity? severity,
    int? nativeErrorCode,
  }) => onDiagnostic?.call(
    PlayerDiagnosticEvent(
      kind: kind,
      snapshot: _snapshot,
      nativeError: nativeError,
      severity: severity,
      nativeErrorCode: nativeErrorCode,
      readinessStage: _readinessStage,
      // openStarted precedes releasing the previous native player.
      diagnostics: kind == PlayerDiagnosticKind.openStarted
          ? null
          : inspectDiagnostics(),
    ),
  );

  /// Track IDs can be signed URLs; this reads only safe decoder parameters.
  PlayerDiagnostics inspectDiagnostics() {
    final state = _player?.state;
    final output = _videoOutput;
    final outputRect = output.dimensions;
    final width = state?.videoParams.w ?? state?.width;
    final height = state?.videoParams.h ?? state?.height;
    final channels = state?.audioParams.channelCount;
    final sampleRate = state?.audioParams.sampleRate;
    String? safeCodec(String? value) =>
        value != null && RegExp(r'^[A-Za-z0-9._-]{1,32}$').hasMatch(value)
        ? value
        : null;
    String? videoCodec;
    String? audioCodec;
    if (state != null) {
      videoCodec = safeCodec(state.track.video.codec);
      for (final track in state.tracks.video) {
        if (track.id == state.track.video.id) {
          videoCodec ??= safeCodec(track.codec);
          break;
        }
      }
      for (final track in state.tracks.audio) {
        if (track.id == state.track.audio.id) {
          audioCodec = safeCodec(track.codec);
          break;
        }
      }
    }
    return PlayerDiagnostics(
      generation: _generation,
      position: state?.position ?? _snapshot.position,
      hasDecodedVideo:
          width != null && width > 0 && height != null && height > 0,
      hasDecodedAudio:
          channels != null &&
          channels > 0 &&
          sampleRate != null &&
          sampleRate > 0,
      hasVideoOutput: output.hasVideoOutput,
      outputWidth: outputRect?.width.toInt(),
      outputHeight: outputRect?.height.toInt(),
      videoWidth: width,
      videoHeight: height,
      audioChannels: channels,
      audioSampleRate: sampleRate,
      videoCodec: videoCodec,
      audioCodec: audioCodec,
    );
  }

  @override
  Future<PlayerPlaybackInformation?> inspectPlaybackInformation(
    int sourceGeneration,
  ) async {
    final player = _player;
    final generation = _generation;
    if (player == null || _disposed) return null;
    final information = await sampleNativePlaybackInformation(
      read: player.getPropertyAsync,
      superResolution: _videoOutput.appliedSuperResolution,
      android: Platform.isAndroid,
      appleJoc: Platform.isMacOS || Platform.isIOS,
      diagnostics: inspectDiagnostics(),
      audioGainDb: appliedAudioGainDb,
    );
    if (_disposed || generation != _generation || !identical(player, _player)) {
      return null;
    }
    return information;
  }

  /// Actual native hardware decoder, e.g. d3d11va or "no" for software.
  /// Null means unavailable or superseded; no raw native strings are exposed.
  Future<String?> inspectHardwareDecoder() async {
    final player = _player;
    final platform = player;
    final generation = _generation;
    if (platform == null || _disposed) return null;
    try {
      final value = await platform
          .getPropertyAsync('hwdec-current')
          .timeout(const Duration(seconds: 2));
      if (_disposed ||
          generation != _generation ||
          !identical(_player, player)) {
        return null;
      }
      return RegExp(r'^[A-Za-z0-9_-]{1,32}$').hasMatch(value) ? value : null;
    } on Object {
      return null;
    }
  }

  /// Native clock and drop counters for bounded playback validation probes.
  /// Values are absent when mpv has not established both streams yet.
  Future<
    ({
      double? avsyncSeconds,
      int? frameDrops,
      int? decoderDrops,
      double? nativeRate,
      double? audioPositionSeconds,
      double? videoPositionSeconds,
    })
  >
  inspectNativePlaybackTiming({bool includeRateClocks = false}) async {
    final player = _player;
    final platform = player;
    final generation = _generation;
    if (platform == null || _disposed) {
      return (
        avsyncSeconds: null,
        frameDrops: null,
        decoderDrops: null,
        nativeRate: null,
        audioPositionSeconds: null,
        videoPositionSeconds: null,
      );
    }
    Future<String?> read(String property) async {
      try {
        return await platform
            .getPropertyAsync(property)
            .timeout(const Duration(seconds: 2));
      } on Object {
        return null;
      }
    }

    final avsync = double.tryParse(await read('avsync') ?? '');
    final frameDrops = int.tryParse(await read('frame-drop-count') ?? '');
    final decoderDrops = int.tryParse(
      await read('decoder-frame-drop-count') ?? '',
    );
    Future<double?> clock(String name) async {
      final value = double.tryParse(await read(name) ?? '');
      return value?.isFinite == true ? value : null;
    }

    final nativeRate = includeRateClocks ? await clock('speed') : null;
    final audioPosition = includeRateClocks ? await clock('audio-pts') : null;
    final videoPosition = includeRateClocks ? await clock('video-pts') : null;
    if (_disposed || generation != _generation || !identical(_player, player)) {
      return (
        avsyncSeconds: null,
        frameDrops: null,
        decoderDrops: null,
        nativeRate: null,
        audioPositionSeconds: null,
        videoPositionSeconds: null,
      );
    }
    return (
      avsyncSeconds: avsync?.isFinite == true ? avsync : null,
      frameDrops: frameDrops,
      decoderDrops: decoderDrops,
      nativeRate: nativeRate,
      audioPositionSeconds: audioPosition,
      videoPositionSeconds: videoPosition,
    );
  }

  /// Safe output/configuration metadata, sampled once rather than every frame.
  /// audio-buffer is a requested minimum, not the audio device's measured delay.
  Future<Map<String, Object?>> inspectNativeOutputConfiguration() async {
    final player = _player;
    final generation = _generation;
    if (player == null || _disposed) return const {};
    Future<String?> read(String name) async {
      try {
        return await player
            .getPropertyAsync(name)
            .timeout(const Duration(seconds: 1));
      } on Object {
        return null;
      }
    }

    String? identifier(String? text) =>
        text != null && RegExp(r'^[A-Za-z0-9_.-]{1,32}$').hasMatch(text)
        ? text
        : null;
    final ao = identifier(await read('current-ao'));
    final vo = identifier(await read('current-vo'));
    final targetTransfer = identifier(await read('video-target-params/gamma'));
    final outputMatrix = identifier(await read('video-out-params/colormatrix'));
    final dolbyFrame = usesAppleMetalOutput || Platform.isLinux
        ? await read('bilisail-dovi-frame')
        : null;
    final dolbyGuard = usesAppleMetalOutput
        ? await read('bilisail-vt-dovi')
        : null;
    final buffer = double.tryParse(await read('audio-buffer') ?? '');
    final autosync = int.tryParse(await read('autosync') ?? '');
    final version = await read('mpv-version');
    final interpolation = await read('interpolation') == 'yes';
    final displaySyncActive = await read('display-sync-active') == 'yes';
    final videoSync = identifier(await read('video-sync'));
    final androidSize = Platform.isAndroid
        ? await read('android-surface-size')
        : null;
    final directVideo = await _videoOutput.directVideo;
    if (_disposed || generation != _generation || !identical(_player, player)) {
      return const {};
    }
    return {
      'audioOutput': ao,
      'videoOutput': vo,
      if (Platform.isWindows) 'textureCreated': _videoOutput.hasTexture,
      'layeredSurface': _videoOutput.hasLayeredSurface,
      'directVideo': directVideo,
      'superResolution': _videoOutput.appliedSuperResolution.name,
      'interpolation': interpolation,
      'displaySyncActive': displaySyncActive,
      'videoSync': videoSync,
      'nativeHdrSurface': _videoOutput.hasHdrOutput,
      'targetTransfer': targetTransfer,
      'videoOutputMatrix': outputMatrix,
      if (usesAppleMetalOutput) 'videoToolboxDolbyGuard': dolbyGuard == 'yes',
      if (dolbyFrame != null &&
          RegExp(r'^-?[0-9]+\.[0-9]{6}/[0-9a-f]{64}$').hasMatch(dolbyFrame))
        'dolbyFrame': dolbyFrame,
      'requestedAudioBufferSeconds': buffer?.isFinite == true ? buffer : null,
      'autosync': autosync,
      'androidSurfaceSize':
          androidSize != null &&
              RegExp(r'^[0-9]{1,5}x[0-9]{1,5}$').hasMatch(androidSize)
          ? androidSize
          : null,
      'mpvVersion':
          version != null &&
              RegExp(r'^[A-Za-z0-9 ._+-]{1,80}$').hasMatch(version)
          ? version
          : null,
    };
  }

  Duration _remaining(Stopwatch watch, Duration budget) {
    final remaining = budget - watch.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Native source readiness deadline');
    }
    return remaining;
  }

  bool _hasRealTrack(List<mk.VideoTrack> tracks) =>
      tracks.any((track) => track.id != 'auto' && track.id != 'no');

  Future<void> _waitReady(
    mk.Player player,
    int generation,
    bool Function() ready,
    List<Stream<Object?>> changes,
    Duration timeout,
    String safeMessage, {
    bool Function()? superseded,
    PlayerFailureKind timeoutKind = PlayerFailureKind.nativePlayback,
  }) async {
    try {
      await waitForNativeState(
        ready: ready,
        superseded: () =>
            generation != _generation ||
            _disposed ||
            (_preparation?.isCancelled ?? false) ||
            !identical(_player, player) ||
            (superseded?.call() ?? false),
        changes: [
          ...changes,
          _generationChanges.stream,
          if (_nativeLoad case final load?) load.state.changes,
        ],
        timeout: timeout,
        failure: () => _loadFailure(generation),
      );
    } on TimeoutException {
      throw PlayerFailure(timeoutKind, safeMessage, generation);
    }
  }

  PlayerFailure? _loadFailure(int generation) => _nativeLoad?.state.loadFailure(
    generation,
    networkOpenError:
        _networkOpenError && _snapshot.phase == PlaybackPhase.opening,
    mappingVideoColor: _requiresVideoColorMapping,
  );

  PreparedTracks? _probedTracks;
  bool _probeDirectHdr = false;
  bool _rejectedBeforeBinding = false;

  // Prepare a paused decoder without publishing it. A rejected probe must
  // leave the parent's cancellation identity and remaining budget intact.
  Future<PlaybackBackend?> tryDirectHdr(
    ValidatedSource plan,
    PlaybackOperation parent,
  ) async {
    final probe = PlaybackOperation(parent.generation, parent.remaining ~/ 3);
    final cancellation = parent.changes.listen((_) => probe.cancel());
    void checkFallback() {
      parent.check();
      if (probe.isCancelled) probe.check();
      if (_rejectedBeforeBinding || _networkOpenError) {
        throw PlayerFailure(
          _rejectedBeforeBinding
              ? PlayerFailureKind.networkRejected
              : PlayerFailureKind.networkOpen,
          '当前线路未能完成媒体读取',
          parent.generation,
        );
      }
    }

    var accepted = false;
    try {
      if (!plan.canDirectAndroidHdr) return null;
      _probeDirectHdr = true;
      final tracks = await prepare(plan, probe);
      if (!_videoOutput.hasDirectLayer || !tracks.externalAudioSelected) {
        return null;
      }
      await confirmVideo(probe);
      probe.check();
      parent.check();
      _probedTracks = tracks;
      accepted = true;
      return this;
    } on SourceSuperseded {
      // A startup cache timeout can cancel the child with a typed failure.
      if (probe.isCancelled) probe.check();
      rethrow;
    } on PlatformException {
      checkFallback();
      return null;
    } on TimeoutException {
      checkFallback();
      return null;
    } on PlayerFailure catch (failure) {
      checkFallback();
      // Renderer selection must not consume a second CDN attempt.
      if (failure.kind != PlayerFailureKind.nativePlayback &&
          failure.kind != PlayerFailureKind.unsupportedVideoColor &&
          failure.kind != PlayerFailureKind.videoInterrupted) {
        rethrow;
      }
      return null;
    } on StateError {
      checkFallback();
      return null;
    } finally {
      await cancellation.cancel();
      if (!accepted) await dispose();
    }
  }

  @override
  Future<PreparedTracks> prepare(
    ValidatedSource plan,
    PlaybackOperation operation, {
    Future<void> Function()? onLiveLoaded,
  }) async {
    _preparation = operation;
    if (_probedTracks case final tracks?) {
      operation.check();
      _probedTracks = null;
      // A later ranged read can already have been rejected while the paused
      // first frame was valid. Replay that observation to the normal monitor.
      if (_rejectedBeforeBinding) {
        _rejectedBeforeBinding = false;
        _emit(
          const BackendEvent(
            BackendEventKind.networkError,
            failureKind: PlayerFailureKind.networkRejected,
          ),
        );
      }
      // Track discovery can precede the duration event. The shared engine
      // subscribes only after this paused candidate has been accepted.
      final state = _player!.state;
      return PreparedTracks(
        hasVideo: tracks.hasVideo,
        hasAudio: tracks.hasAudio,
        externalAudioSelected: tracks.externalAudioSelected,
        duration: state.duration > Duration.zero
            ? state.duration
            : tracks.duration,
        position: state.position,
        dimensions:
            videoDisplayDimensions(state.videoParams) ?? tracks.dimensions,
      );
    }
    _bufferDiagnostics?.dispose();
    _bufferDiagnostics = null;
    _generation = operation.generation;
    final generation = _generation;
    final source = plan.source;
    diagnosticSourceKind = switch (source) {
      DashPairSource() => DiagnosticSourceKind.dash,
      DashVideoSource() => DiagnosticSourceKind.preview,
      ManifestSource(isLive: true) => DiagnosticSourceKind.liveManifest,
      ProgressiveSource(isLive: true) => DiagnosticSourceKind.liveProgressive,
      _ => DiagnosticSourceKind.other,
    };
    final options = plan.options;
    final video = plan.media;
    _liveCache = switch (video.uri.scheme) {
      'file' || 'content' => null,
      _ => plan.live,
    };
    _hdrHint = video.isHdr;
    _videoCodecHint = video.codec;
    final audio = plan.audio;
    _lastOptions = options;
    final watch = Stopwatch()..start();
    final openBudget = operation.remaining;
    _videoOutput.resetSource(
      preview: source is DashVideoSource,
      live: plan.live,
      preferAndroidUnderlay: plan.preferAndroidUnderlay,
      nativeVideoOutput: options.nativeVideoOutput,
    );
    _videoOutput.advanceGeneration(generation);
    final mediaTrack = await _mediaLeases.open(video);
    final audioTrack = audio == null ? null : await _mediaLeases.open(audio);
    if (generation != _generation || _disposed) {
      await _mediaLeases.close();
      throw const SourceSuperseded();
    }
    if (_player == null) {
      final creating = _creating = _createPlayer().then((player) {
        _player = player;
        return player;
      });
      await operation.wait(creating);
      _creating = null;
    }
    final player = _player!;
    _networkOpenError = false;
    _fatalLiveRead = null;
    final audioOnly = source is ProgressiveSource && source.isAudioOnly;
    if (_nativeLoad == null) {
      final windowsStart =
          !audioOnly && _videoOutput.planWindowsStart(_configureTextureColor);
      final attaching = _attachingLoad =
          NativeLoadObserver.attach(
            player.native,
            windowsLayerHdrHint: windowsStart ? video.isHdr : null,
            onFailure: (code) {
              _diagnose(
                PlayerDiagnosticKind.openTerminated,
                nativeErrorCode: code,
                nativeError: _fatalLiveRead,
              );
              if (_snapshot.phase != PlaybackPhase.opening &&
                  !_snapshot.isSeeking) {
                _emit(_nativeFailureEvent());
              }
            },
          ).then((observer) {
            _nativeLoad = observer;
            return observer;
          });
      await operation.wait(attaching);
      _attachingLoad = null;
    }
    // A paused iOS open must not activate AVAudioSession before the session
    // owner is allowed to play. Suppress the output before loading the file.
    _deferOutput = Platform.isIOS && !options.play;
    _muted = options.volume == 0;
    _androidOutput = options.androidAudioOutput;
    await operation.wait(_syncAudioOutput());
    await operation.wait(player.setVolume(options.volume));

    _audioGain = NativeAudioGain(
      write: player.setPropertyAsync,
      read: player.getPropertyAsync,
      isCurrent: () =>
          generation == _generation && !_disposed && identical(_player, player),
    );

    await operation.wait(_audioGain!.apply(options.audioGainDb, smooth: false));
    _subscribe(
      player,
      generation,
      pairedAudio: audio != null,
      networkSource:
          source is! DashVideoSource &&
          [video, ?audio].every(
            (track) => const {'http', 'https'}.contains(track.uri.scheme),
          ),
    );
    if (!audioOnly) {
      await waitForNativeSignal(
        signal: _videoOutput.bindPlayer(
          player,
          generation: generation,
          decoding: options.videoDecoding,
          androidOutput: options.androidVideoOutput,
          directHdr: _probeDirectHdr,
          androidDecoderMime:
              _probeDirectHdr ||
                  options.androidVideoOutput ==
                      AndroidVideoOutputMode.layeredSurface
              ? androidDecoderMime(video.codec)
              : null,
        ),
        superseded: () => generation != _generation || _disposed,
        changes: [_generationChanges.stream],
        timeout: _remaining(watch, openBudget),
      );
    }
    if (experimentalVideoFrameQueue && source is DashPairSource) {
      await configureNativeVideoFrameQueue(
        write: player.setPropertyAsync,
        read: player.getPropertyAsync,
        isCurrent: () =>
            generation == _generation &&
            !_disposed &&
            identical(_player, player),
        timeout: _remaining(watch, openBudget),
      );
      _videoFrameQueueActive = true;
    }
    if (generation != _generation || _disposed) throw const SourceSuperseded();
    final mediaUri = nativeMediaUri(mediaTrack.uri, audioTrack?.uri);
    final liveHeaders = plan.live
        ? nativeMediaHeaders(mediaTrack.requestPolicy.headers)
        : null;
    final appleJoc = _appleJocOutput =
        (Platform.isIOS || Platform.isMacOS) && !plan.live && !plan.silent
        ? AppleJocOutput(
            rate: options.rate,
            gain: options.audioGainDb,
            write: (value) {
              // A local container can expose video before selecting its audio
              // track. Check the active decoder when a control changes.
              if (player.getProperty('current-ao') == 'apple-joc' ||
                  isDolbyDigitalPlus(
                    player.getProperty('current-tracks/audio/codec'),
                  )) {
                _setAudioTransport(
                  player,
                  'audio-spdif',
                  value,
                  reopenTrack: true,
                );
              }
            },
          )
        : null;
    final window = plan.live
        ? options.requestedBufferAhead
        : options.maxBufferAhead;
    final windowRate = options.requestedBufferAhead == null
        ? options.rate
        : 1.0;
    final limitStandby =
        options.preload &&
        !plan.audioOnly &&
        !options.play &&
        _liveCache == false &&
        window != null &&
        window > NativeStandbyCache.window;
    _standbyCache = limitStandby ? NativeStandbyCache(options) : null;
    _vodCache =
        _liveCache == false &&
            options.requestedBufferAhead == null &&
            source is! DashVideoSource
        ? NativeVodCache(
            bitsPerSecond:
                (video.bandwidth ?? 0) > 0 &&
                    (plan.audio == null || (plan.audio?.bandwidth ?? 0) > 0)
                ? (video.bandwidth ?? 0) + (plan.audio?.bandwidth ?? 0)
                : 0,
            limits: options.cacheLimits ?? defaultVodCacheLimits,
            rate: options.rate,
          )
        : null;
    final fileOptions = {
      if (appleJoc != null) 'audio-spdif': appleJoc.option,
      // The native guard reads the selected track's profile before its first
      // frame enters the VO. This also covers paused and preloaded sources.
      if (Platform.isLinux &&
          !audioOnly &&
          player.getProperty('user-data/bilisail-renderer') == '"gpu-next"')
        'bilisail-linux-dovi': 'yes',
      'force-media-title': 'BiliSail',
      ...nativeHttpOptions(plan),
      'user-agent': ?liveHeaders?.userAgent,
      'referrer': ?liveHeaders?.referer,
      if (_liveCache == null)
        'cache': 'no'
      else
        ...nativeCacheOptions(
          live: plan.live,
          window: limitStandby ? NativeStandbyCache.window : window,
          rate: windowRate,
          preview: source is DashVideoSource,
          limits: options.cacheLimits,
        ),
    };
    final previousHook = _sourceOptionsHook;
    if (previousHook != null) player.native.onLoadHooks.remove(previousHook);
    _sourceOptionsHook = player.registerFileOptions(
      fileOptions,
      isCurrent: () => generation == _generation && !_disposed,
      onFailure: (error) => _nativeLoad?.state.failPreparation(error: error),
    );
    // Restore selection on a reused player after a silent preview/audio-only
    // source. DASH streams are demuxed as one EDL timeline by mpv.
    await operation.wait(
      player.setAudioTrack(
        plan.silent ? mk.AudioTrack.no() : mk.AudioTrack.auto(),
      ),
    );
    if (generation != _generation || _disposed) throw const SourceSuperseded();
    final bitrate = video.bandwidth ?? 0;
    if (options.hasNetworkAlternative &&
        source is DashPairSource &&
        _liveCache == false &&
        bitrate > 0) {
      final load = _nativeLoad!.state;
      bool waitingForInput() =>
          generation == _generation &&
          !operation.isCancelled &&
          _snapshot.phase == PlaybackPhase.opening &&
          !load.tracksReady &&
          _readinessStage != NativeReadinessStage.videoOutput;
      _startupCacheCheck = Timer(const Duration(seconds: 5), () async {
        if (!waitingForInput()) return;
        final state = await sampleNativeBufferingState(player.getPropertyAsync);
        final speed = state.cacheSpeed;
        if (waitingForInput() &&
            state.cacheReading == true &&
            state.cacheEof == false &&
            state.cacheDurationMs == 0 &&
            speed != null &&
            speed * 8 < bitrate) {
          operation.cancel(
            PlayerFailure(
              PlayerFailureKind.networkOpen,
              '当前线路读取过慢，无法准备首帧',
              generation,
            ),
          );
        }
      });
    }
    await player
        .open(
          mk.Media(
            mediaUri,
            httpHeaders:
                liveHeaders?.fields ?? mediaTrack.requestPolicy.headers,
            // Resume as part of loading, before decoding the first frame.
            // Opening at zero and seeking afterward buffers twice when
            // returning from audio-only playback.
            start: options.startPosition > Duration.zero
                ? options.startPosition
                : null,
          ),
          play: false,
        )
        .timeout(_remaining(watch, openBudget));
    if (generation != _generation || _disposed) throw const SourceSuperseded();
    // Live autoplay can advance as soon as mpv accepts the load. Track and
    // presentation checks below still own the opening deadline.
    if (onLiveLoaded != null) await onLiveLoaded();
    _enterStage(NativeReadinessStage.tracks);
    if (source is DashPairSource || source is DashVideoSource) {
      // Player.open acknowledges playlist setup. Wait for the actual
      // demuxed tracks after headers have been applied.
      await _waitReady(
        player,
        generation,
        () =>
            _hasRealTrack(player.state.tracks.video) ||
            ((player.state.videoParams.w ?? 0) > 0 &&
                (player.state.videoParams.h ?? 0) > 0),
        [player.stream.tracks, player.stream.videoParams],
        _remaining(watch, openBudget),
        'Video track did not become ready.',
      );
    }
    if (source is! DashPairSource && source is! DashVideoSource) {
      // Discover whether a progressive/manifest source has video before
      // requiring video decode/output on any platform. Audio-only media
      // must not wait for an output it will never create.
      await _waitReady(
        player,
        generation,
        () =>
            _hasRealTrack(player.state.tracks.video) ||
            player.state.tracks.audio.any(
              (track) => track.id != 'auto' && track.id != 'no',
            ),
        [player.stream.tracks],
        _remaining(watch, openBudget),
        'Media tracks did not become ready.',
      );
    }
    final requireVideoOutput =
        source is DashPairSource ||
        source is DashVideoSource ||
        _hasRealTrack(player.state.tracks.video);
    if (audioOnly && requireVideoOutput) {
      throw PlayerFailure(
        PlayerFailureKind.invalidSource,
        'An audio-only source must not contain a video track.',
        generation,
      );
    }
    if (generation != _generation || _disposed) throw const SourceSuperseded();
    if (audioTrack != null) {
      _readinessStage = NativeReadinessStage.externalAudio;
      await _waitReady(
        player,
        generation,
        () => player.state.tracks.audio.any(
          (t) => t.id != 'auto' && t.id != 'no',
        ),
        [player.stream.tracks],
        _remaining(watch, openBudget),
        'DASH audio track did not become ready.',
      );
    }
    if ((Platform.isWindows || Platform.isLinux) &&
        !plan.silent &&
        !plan.live &&
        isDolbyDigitalPlus(player.getProperty('current-tracks/audio/codec'))) {
      final output = _dolbyOutput = DesktopDolbyOutput(
        probe: Platform.isLinux
            ? () async {
                if (await player.getPropertyAsync('current-ao') != 'pulse') {
                  return false;
                }
                final value = await player.getPropertyAsync(
                  'bilisail-hdmi-eac3',
                );
                return switch (value) {
                  'yes' => true,
                  'no' => false,
                  _ => null,
                };
              }
            : null,
        write: (name, value) => _setAudioTransport(player, name, value),
        isCurrent: () =>
            !_disposed && _generation == generation && !operation.isCancelled,
        rate: options.rate,
        volume: options.volume,
        gain: options.audioGainDb,
      );
      await operation.wait(output.start());
    }
    if (requireVideoOutput && !_videoOutput.windowsStart) {
      _configureTextureColor();
      await operation.wait(
        _videoOutput.prepareAndroidSurface(player.getProperty),
      );
    }

    if (options.startPosition > Duration.zero) {
      if (requireVideoOutput) {
        // At/beyond EOF mpv confirms the clamped time only after its paused
        // final frame is rendered. Preserve that native ordering on resume.
        await confirmVideo(operation);
        if (!options.play && !options.preload && !_requiresVideoColorMapping) {
          await _videoOutput.waitForPresentation(operation);
        }
      }
      final duration = player.state.duration;
      final target =
          duration > Duration.zero && options.startPosition > duration
          ? duration
          : options.startPosition;
      await _waitReady(
        player,
        generation,
        () =>
            (player.state.position - target).abs() <=
            const Duration(milliseconds: 250),
        [player.stream.position],
        operation.remaining,
        'Initial position did not become ready.',
      );
    }
    return PreparedTracks(
      hasVideo: requireVideoOutput,
      hasAudio:
          audioTrack != null ||
          player.state.tracks.audio.any((t) => t.id != 'auto' && t.id != 'no'),
      externalAudioSelected: audioTrack != null,
      duration: plan.live ? Duration.zero : player.state.duration,
      position: player.state.position,
      dimensions: videoDisplayDimensions(player.state.videoParams),
    );
  }

  // The embedded renderer is known only after the controller exists.
  // A Windows layer may need this for the first time during playback.
  bool _configureTextureColor() {
    final player = _player!;
    try {
      // mpv exposes a user-data node as JSON, including string quotes.
      _embeddedGpuNext =
          (Platform.isWindows || Platform.isLinux) &&
          player.getProperty('user-data/bilisail-renderer') == '"gpu-next"';
      return _requiresVideoColorMapping =
          !usesAppleMetalOutput &&
          configureNativeVideoColor(
            embeddedGpuNext: _embeddedGpuNext,
            read: player.getProperty,
            write: player.setProperty,
            isAndroid: Platform.isAndroid,
            onAndroidDolbyVision: _videoOutput.enableAndroidGpuNext,
            codecHint: _videoCodecHint,
          );
    } on Object {
      throw PlayerFailure(
        PlayerFailureKind.unsupportedVideoColor,
        '当前播放后端无法正确显示此视频色彩',
        _generation,
      );
    }
  }

  @override
  Future<VideoDimensions?> confirmVideo(PlaybackOperation operation) async {
    final player = _player!;
    if (_probeDirectHdr && _videoOutput.hasVideoOutput) {
      operation.check();
      return videoDisplayDimensions(player.state.videoParams);
    }
    final generation = _generation;
    final watch = Stopwatch()..start();
    final openBudget = operation.remaining;
    final load = _nativeLoad!;
    // A listed track can fail decoding while mpv keeps playing the
    // external audio. Confirm video inside the shared opening deadline.
    _enterStage(NativeReadinessStage.videoDecode);
    await _waitReady(
      player,
      generation,
      () =>
          (player.state.videoParams.w ?? 0) > 0 &&
          (player.state.videoParams.h ?? 0) > 0,
      [player.stream.videoParams],
      _remaining(watch, openBudget),
      'Video did not decode.',
    );
    await _waitReady(
      player,
      generation,
      () => load.state.tracksReady,
      [load.state.changes],
      _remaining(watch, openBudget),
      'Video frame did not restart for the current source.',
    );
    _startupCacheCheck?.cancel();
    _enterStage(NativeReadinessStage.videoOutput);
    // Decoder metadata alone does not establish a native video output.
    // mpv renders a video frame while paused; no audio probe is needed.
    if (_videoOutput.windowsStart) {
      _videoOutput.identifyHdrSource(hinted: _hdrHint);
      await operation.wait(_videoOutput.prepareWindowsOutput());
    }
    if (usesAppleMetalOutput && !_videoOutput.hasNativeSurface) {
      _videoOutput.identifyHdrSource(hinted: _hdrHint);
      await operation.wait(_videoOutput.presentHdrIfSupported());
      if (!_videoOutput.hasNativeSurface) {
        try {
          _requiresVideoColorMapping = _videoOutput.configureAppleTextureColor(
            player,
            codecHint: _videoCodecHint,
          );
        } on Object {
          throw PlayerFailure(
            PlayerFailureKind.unsupportedVideoColor,
            '当前显示面无法正确呈现此杜比视界视频',
            generation,
          );
        }
      }
    }
    await operation.wait(_videoOutput.waitForDecodedOutput());
    bool colorReady(String? driver, String? matrix) {
      if (Platform.isAndroid) return driver == 'gpu-next';
      // The embedded GPU renderer applies the RPU after mpv's VO input.
      if (_embeddedGpuNext) {
        return driver == 'libmpv' && matrix == 'dolbyvision';
      }
      return matrix == 'bt.709';
    }

    if (_requiresVideoColorMapping) {
      // Decode and track restart use the shared deadline. Only time spent
      // waiting for a decoded frame's color conversion counts against this cap.
      const colorBudget = Duration(seconds: 6);
      final remaining = _remaining(watch, openBudget);
      await _waitReady(
        player,
        generation,
        () => colorReady(
          load.state.videoOutputDriver,
          load.state.videoOutputMatrix,
        ),
        const [],
        remaining < colorBudget ? remaining : colorBudget,
        'Video color conversion did not become ready.',
        timeoutKind: PlayerFailureKind.unsupportedVideoColor,
      );
    }
    final profile = player.getProperty(
      'current-tracks/video/dolby-vision-profile',
    );
    final outputMatrix = player.getProperty('video-out-params/colormatrix');
    final unmappedDolby =
        !_videoOutput.hasNativeSurface &&
        !_requiresVideoColorMapping &&
        outputMatrix == 'dolbyvision' &&
        (profile.isEmpty || profile == '5');
    final mappingFailed =
        _requiresVideoColorMapping &&
        !colorReady(player.getProperty('current-vo'), outputMatrix);
    if (unmappedDolby || mappingFailed) {
      throw PlayerFailure(
        PlayerFailureKind.unsupportedVideoColor,
        '当前播放后端无法正确显示此杜比视界视频',
        generation,
      );
    }

    _videoOutput.identifyHdrSource(hinted: _hdrHint);
    _videoOutput.confirmSourceFrame(
      textureColorMapped: _requiresVideoColorMapping,
      androidDriver: Platform.isAndroid
          ? player.getProperty('current-vo')
          : null,
    );
    _readinessStage = null;
    return videoDisplayDimensions(player.state.videoParams);
  }

  @override
  Future<void> confirmAudio(PlaybackOperation operation) =>
      _waitForDecodedAudio(_player!, _generation, operation);
  @override
  Future<void> confirmPresentation(PlaybackOperation operation) async {
    await _videoOutput.waitForPresentation(operation);
    operation.check();
    await operation.wait(_videoOutput.presentHdrIfSupported(foreground: true));
    operation.check();
    // The first visible preview or foreground handoff can now use the full
    // readahead window on the same demuxer, including its buffered packets.
    if (_standbyCache case final cache?) {
      _applyCacheWindow(cache.foreground);
      _standbyCache = null;
    }
  }

  void _applyCacheWindow(Map<String, String> options) {
    for (final entry in options.entries) {
      _player!.setProperty('file-local-options/${entry.key}', entry.value);
    }
  }

  Future<void> _waitForDecodedAudio(
    mk.Player player,
    int generation,
    PlaybackOperation operation,
  ) => _waitReady(
    player,
    generation,
    () =>
        (player.state.audioParams.channelCount ?? 0) > 0 &&
        (player.state.audioParams.sampleRate ?? 0) > 0 &&
        _nativeLoad?.state.tracksReady == true,
    [
      player.stream.audioParams,
      operation.changes,
      if (_nativeLoad case final load?) load.state.changes,
    ],
    operation.remaining,
    'External audio did not decode.',
    superseded: () => operation.isCancelled,
  );

  @override
  Future<Duration> seekTo(Duration target, PlaybackOperation operation) async {
    operation.check();
    _seek = operation;
    final player = _player!;
    final generation = _generation;
    final revision = ++_seekRevision;
    _videoOutput.invalidateFrameExport();
    final watch = Stopwatch()..start();
    final budget = operation.remaining;
    // Keep the confirmed source's video barrier while native events settle.
    final video =
        _snapshot.videoDimensions != null ||
        _hasRealTrack(player.state.tracks.video);
    final load = _nativeLoad;
    final previousSeek = load?.state.seekCount ?? 0;
    // mpv owns seeking and cache-pause for the whole pair. Preserve native
    // playback intent and packet cache instead of stopping/reloading the source.
    if (revision != _seekRevision || generation != _generation) {
      throw const SourceSuperseded();
    }
    await player.seek(target);
    // time-pos may jump before any target video data has arrived. Require
    // SEEK -> PLAYBACK_RESTART as well as the confirmed target position.
    final duration = player.state.duration;
    final expected = duration > Duration.zero && target > duration
        ? duration
        : target;
    await _waitReady(
      player,
      generation,
      () =>
          (!video ||
              load != null &&
                  load.state.seekCount > previousSeek &&
                  load.state.restartedSeekCount == load.state.seekCount) &&
          (player.state.position - expected).abs() <=
              const Duration(milliseconds: 250),
      [player.stream.position, _seekChanges.stream],
      _remaining(watch, budget),
      'Audio and video did not become ready after seeking.',
      superseded: () => revision != _seekRevision,
    );

    operation.check();
    _seek = null;
    return player.state.position;
  }

  @override
  Future<void> cancelSeek() async {
    if (_seek == null) return;
    _seek?.cancel();
    _seekChanges.add(++_seekRevision);
    // The next native seek replaces this target. Retiring only the Dart wait
    // keeps mpv's source, demuxer cache and selected external audio intact.
  }

  BackendEvent _nativeFailureEvent() => BackendEvent(
    BackendEventKind.failure,
    failureKind: _nativeLoad?.state.audioOutputFailed == true
        ? PlayerFailureKind.audioOutput
        : _fatalLiveRead != null
        ? PlayerFailureKind.liveReadTerminated
        : PlayerFailureKind.nativePlayback,
  );

  void _subscribe(
    mk.Player player,
    int generation, {
    required bool pairedAudio,
    required bool networkSource,
  }) {
    bool active() =>
        !_disposed &&
        generation == _generation &&
        snapshot().generation == generation &&
        identical(player, _player);
    void event(BackendEvent value) {
      if (active()) {
        _emit(value);
      }
    }

    final sampler = _cacheSampler = NativePlaybackSampler(
      player.getPropertyAsync,
    );
    if (onDiagnostic != null) {
      _bufferDiagnostics = NativeBufferingDiagnostics(
        sampler: sampler,
        read: player.getPropertyAsync,
        snapshot: snapshot,
        isCurrent: active,
        emit: (event) => onDiagnostic?.call(event),
      );
    }

    _subscriptions.addAll([
      player.stream.videoParams.listen((value) {
        if (!active()) return;
        final dimensions = videoDisplayDimensions(value);
        _videoOutput.updateVideoDimensions(dimensions);
        event(BackendEvent(BackendEventKind.sample, dimensions: dimensions));
      }),
      player.stream.position.listen((value) {
        event(BackendEvent(BackendEventKind.sample, position: value));
        if (active() && _standbyCache == null && _vodCache != null) {
          final changes = _vodCache?.advance(snapshot());
          if (changes != null) _applyCacheWindow(changes);
        }
      }),
      player.stream.duration.listen(
        (value) =>
            event(BackendEvent(BackendEventKind.sample, duration: value)),
      ),
      player.stream.buffer.listen(
        (value) =>
            event(BackendEvent(BackendEventKind.sample, buffered: value)),
      ),
      player.stream.buffering.listen((value) {
        if (!active()) return;
        if (value) _vodCache?.interrupt();
        event(BackendEvent(BackendEventKind.buffering, value: value));
        _bufferDiagnostics?.bufferingChanged(value);
      }),
      player.stream.playing.listen(
        (value) => event(BackendEvent(BackendEventKind.playing, value: value)),
      ),
      player.stream.completed.listen((value) {
        if (!value || _seek != null) return;
        final revision = _seekRevision;
        unawaited(() async {
          try {
            // A stop/reload can leave a completed event for the retired load.
            final eof = await player
                .getPropertyAsync('eof-reached')
                .timeout(const Duration(seconds: 1));
            if (!active() ||
                revision != _seekRevision ||
                eof != 'yes' ||
                _seek != null) {
              return;
            }
            // EOF confirms the reader ended. A live demuxer can first report a
            // fatal read, then deliver the last packets it already buffered.
            _diagnose(
              PlayerDiagnosticKind.endOfFile,
              nativeError: _fatalLiveRead,
            );
            if (_fatalLiveRead != null && _snapshot.desiredPlaying) {
              event(_nativeFailureEvent());
              return;
            }
            event(
              BackendEvent(
                BackendEventKind.ended,
                position: player.state.position,
              ),
            );
          } on Object {
            // The active load continues to receive SDK state and error events.
          }
        }());
      }),
      player.stream.log.listen((log) {
        if (!active()) return;
        final severity = switch (log.level) {
          'warn' => NativeLogSeverity.warning,
          'error' => NativeLogSeverity.error,
          'fatal' => NativeLogSeverity.fatal,
          _ => null,
        };
        if (severity != null) {
          final summary = NativeErrorSummary.classify(
            log.text,
            prefix: log.prefix,
          );
          if (networkSource &&
              (diagnosticSourceKind == DiagnosticSourceKind.liveManifest ||
                  diagnosticSourceKind ==
                      DiagnosticSourceKind.liveProgressive) &&
              severity != NativeLogSeverity.warning &&
              summary.detail == NativeErrorDetail.fatalPacketRead) {
            _fatalLiveRead = summary;
          }
          _diagnose(
            PlayerDiagnosticKind.nativeLog,
            severity: severity,
            nativeError: summary,
          );
          if (networkSource && pairedAudio && summary.isAudioReadWarning) {
            event(const BackendEvent(BackendEventKind.audioReadWarning));
          }
          // FFmpeg reports TLS and I/O read failures on the log stream even
          // when mpv keeps the file open and emits no SDK error.
          if (networkSource && summary.isMediaAccessRejected) {
            if (_probeDirectHdr && !_events.hasListener) {
              _rejectedBeforeBinding = true;
            }
            if (_snapshot.phase == PlaybackPhase.opening) {
              _networkOpenError = true;
            }
            event(
              const BackendEvent(
                BackendEventKind.networkError,
                failureKind: PlayerFailureKind.networkRejected,
              ),
            );
          } else if (networkSource &&
              _liveCache == false &&
              ((severity != NativeLogSeverity.warning &&
                      summary.isTransportReadError) ||
                  summary.detail == NativeErrorDetail.httpReconnectBackoff)) {
            if (_snapshot.phase == PlaybackPhase.opening) {
              _networkOpenError = true;
            } else if (_snapshot.isBuffering) {
              event(const BackendEvent(BackendEventKind.networkError));
            }
          }
          // Individual drivers can fail before mpv succeeds with a fallback.
          // Only cplayer's final no-sound error ends playback.
          if (severity != NativeLogSeverity.warning &&
              summary.component == 'cplayer' &&
              summary.detail == NativeErrorDetail.audioDeviceUnavailable) {
            _nativeLoad?.state.audioDeviceUnavailable();
            event(_nativeFailureEvent());
          }
          if (summary.isVideoDecodeError ||
              severity != NativeLogSeverity.warning ||
              summary.detail == NativeErrorDetail.avDesync) {
            _bufferDiagnostics?.capture();
          }
        }
      }),
      player.stream.error.listen((message) {
        if (!active()) return;
        final summary = NativeErrorSummary.classify(message);
        _diagnose(PlayerDiagnosticKind.nativeError, nativeError: summary);
        if (networkSource && isNativeNetworkError(message)) {
          _networkOpenError = _snapshot.phase == PlaybackPhase.opening;
          event(const BackendEvent(BackendEventKind.networkError));
        }
      }),
    ]);
  }

  @override
  Future<void> play() async {
    if (_deferOutput) {
      _deferOutput = false;
      await _syncAudioOutput();
    }
    await _player!.play();
  }

  void captureReadyDiagnostics() => _bufferDiagnostics?.sourceReady();

  @override
  Future<bool> pauseAndWait() async {
    await _player?.pause();
    return true;
  }

  void _setAudioTransport(
    mk.Player player,
    String name,
    String value, {
    bool reopenTrack = false,
  }) {
    final position = player.getProperty('time-pos');
    final restore =
        player.getProperty('seekable') == 'yes' &&
        player.getProperty('seeking') != 'yes' &&
        double.tryParse(position)?.isFinite == true;
    // Reinitializing a decoder drops its prefetched audio. Refill at the
    // presentation clock without overriding a pending user seek.
    final selected = reopenTrack
        ? int.tryParse(player.getProperty('current-tracks/audio/id'))
        : null;
    if (selected == null) {
      player.setProperty('file-local-options/$name', value);
    } else {
      // Release the compressed AO before mpv configures tempo or PCM gain.
      // Keep the same selected track in a multi-audio container.
      player.setProperty('aid', 'no');
      try {
        player.setProperty('file-local-options/$name', value);
      } finally {
        player.setProperty('aid', selected.toString());
      }
    }
    if (restore) player.setProperty('time-pos', position);
  }

  @override
  Future<void> setAndroidAudioOutput(AndroidAudioOutput output) async {
    _androidOutput = output;
    await _syncAudioOutput();
  }

  Future<void> _syncAudioOutput() async {
    final player = _player;
    if (player == null || (!Platform.isAndroid && !Platform.isIOS)) return;
    _audioRoute.update(
      muted: _muted || _deferOutput,
      read: player.getProperty,
      write: player.setProperty,
    );
    if (!Platform.isAndroid || _audioRoute.silent) return;
    await applyAndroidAudioOutput(
      _androidOutput,
      read: player.getProperty,
      write: player.setProperty,
      reload: () => player.native.command(['ao-reload']),
    );
  }

  @override
  Future<void> setCacheLimits(PlaybackCacheLimits limits) async {
    final live = _liveCache;
    final player = _player;
    if (live == null || player == null) return;
    _vodCache?.limits = limits;
    for (final entry in nativeCacheByteOptions(limits, live: live).entries) {
      player.setProperty('file-local-options/${entry.key}', entry.value);
    }
  }

  @override
  Future<void> setRate(double rate) async {
    if (_standbyCache case final cache?) {
      _applyCacheWindow(cache.retune(rate));
    }
    final apple = _appleJocOutput;
    if (apple != null) {
      apple.rate = rate;
      if (rate != 1) apple.apply();
    }
    if (_dolbyOutput case final output?) {
      output.rate = rate;
      if (rate != 1) output.apply();
    }
    await _player!.setRate(rate);
    if (identical(apple, _appleJocOutput)) apple?.apply();
    _dolbyOutput?.apply();
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_dolbyOutput case final output?) {
      output.volume = volume;
      if (volume != 100) output.apply();
    }
    await _player!.setVolume(volume);
    if (_muted != (volume == 0)) {
      _muted = volume == 0;
      await _syncAudioOutput();
    }
    _dolbyOutput?.apply();
  }

  @override
  Future<void> setGainDb(double gainDb) async {
    final apple = _appleJocOutput;
    if (apple != null) {
      apple.gain = gainDb;
      if (gainDb != 0) apple.apply();
    }
    if (_dolbyOutput case final output?) {
      output.gain = gainDb;
      if (gainDb != 0) output.apply();
    }
    await _audioGain!.apply(gainDb, smooth: false);
    if (identical(apple, _appleJocOutput)) apple?.apply();
    _dolbyOutput?.apply();
  }

  @override
  Duration? get buffered => _player?.state.buffer;
  @override
  bool? get pausedForCache =>
      switch (_player?.getProperty('paused-for-cache')) {
        'yes' => true,
        'no' => false,
        _ => null,
      };
  @override
  void interrupt() {
    ++_generation;
    _startupCacheCheck?.cancel();
    _dolbyOutput?.stop();
    _dolbyOutput = null;
    _appleJocOutput = null;
    _preparation?.cancel();
    unawaited(cancelSeek().catchError((Object _) {}));
    _generationChanges.add(_generation);
    _audioGain?.cancel();
    _videoOutput.cancelPendingViewport();
    final player = _player;
    if (player != null) {
      // stop is dispatched outside media_kit's synchronous property path so
      // a blocked network load can be cancelled before release is queued.
      unawaited(
        () async {
          // Keep mpv and its published DXGI swapchain alive until the native
          // compositor has taken its own reference.
          if (_videoOutput.usesNativePresentation) {
            await _videoOutput.retireHdr();
          }
          if (!player.native.disposed) await player.native.command(['stop']);
        }().catchError((Object _) {}),
      );
    }
  }

  @override
  bool canReuse(ValidatedSource plan) =>
      !_disposed &&
      !_videoOutput.isSurfaceBenchmark &&
      !_videoOutput.hasDirectLayer &&
      !(Platform.isAndroid &&
          (plan.canDirectAndroidHdr || AndroidDolbyBackend.candidate(plan))) &&
      !_videoOutput.usesNativePresentation &&
      _player != null &&
      !_requiresVideoColorMapping &&
      _lastOptions?.videoDecoding == plan.options.videoDecoding &&
      _lastOptions?.nativeVideoOutput == plan.options.nativeVideoOutput &&
      _lastOptions?.androidVideoOutput == plan.options.androidVideoOutput;

  @override
  Future<void> resetForNextSource(PlaybackOperation operation) async {
    _startupCacheCheck?.cancel();
    _dolbyOutput?.stop();
    _dolbyOutput = null;
    _appleJocOutput = null;
    _bufferDiagnostics?.dispose();
    _bufferDiagnostics = null;
    ++_generation;
    _preparation?.cancel();
    _generationChanges.add(_generation);
    _audioGain?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    await operation.wait(_player!.stop());
    await operation.wait(_nativeLoad!.waitUntilIdle());
    await _mediaLeases.close();
    operation.check();
    _mediaLeases = AndroidMediaLeases();
    await _nativeLoad!.reset();
    _seek = null;
    _readinessStage = null;
  }

  @override
  Future<void> dispose() => _disposal ??= _dispose();
  Future<void> _dispose() async {
    _bufferDiagnostics?.dispose();
    _bufferDiagnostics = null;
    interrupt();
    _disposed = true;
    await _videoOutput.retireHdr();
    _videoOutput.clearPlayer();
    final creating = _creating;
    if (creating != null) {
      try {
        await creating;
      } on Object {
        /* The factory did not allocate. */
      }
    }
    try {
      await _attachingLoad;
    } on Object {
      // attach cleans up its partial SDK registrations before failing.
    }
    await _nativeLoad?.dispose();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _subscriptions.clear();
    final player = _player;
    // Keep the player and leases when native release is uncertain.
    if (player != null) await player.dispose();
    await _videoOutput.releaseDirectLayer();
    if (_videoOutput.isSurfaceBenchmark) {
      await _videoOutput.releaseBenchmarkSurface();
    }
    await _videoOutput.releaseHdrOutput();
    _player = null;
    await _mediaLeases.close();
    _videoOutput.dispose();
    await _events.close();
    await _generationChanges.close();
    await _seekChanges.close();
  }
}
