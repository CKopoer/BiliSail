import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;

import 'player_contract.dart';
import 'android_benchmark_surface.dart';
import 'android_layered_video.dart';
import 'android_video_viewport.dart';
import 'background_playback_frame.dart';
import 'video_screen_wake_lock.dart';
import 'native_video_surface.dart';
import 'native_hdr_output.dart';
import 'native_layer_plan.dart';
import 'native_video_color.dart';
import 'native_video_enhancements.dart';
import 'native_player_properties.dart';
import 'pixel_aligned_video.dart';
import 'playback_backend.dart';
import '../video_enhancements.dart';
import 'video_composition.dart';
import 'video_decoder_configuration.dart';
import 'video_output.dart';
import 'windows_layer_start.dart';

/// A supported transfer is a request. Only a verified surface confirms it.
/// Retry once on the existing display poll, never during repeated startup calls.
final class HdrDisplaySelection {
  ({int view, String? transfer})? _requested;
  bool get initialized => _requested != null;
  bool _retried = false;
  bool _reattached = false;
  int _checks = 0;

  void reattach() => _reattached = true;

  bool shouldSelect({
    required int view,
    required String? transfer,
    required String? activeTransfer,
    required bool visiblePoll,
  }) {
    final display = (view: view, transfer: transfer);
    if (_requested != display) {
      _requested = display;
      _retried = _reattached = false;
      _checks = 0;
      return true;
    }
    if (!visiblePoll ||
        _retried ||
        (transfer != 'pq' && transfer != 'hlg') ||
        activeTransfer == transfer) {
      return false;
    }
    // Do not tear down a working Apple SDR layer during uninterrupted playback.
    // A texture fallback gets two stable observations before another VO switch.
    if (activeTransfer == 'srgb' ? !_reattached : ++_checks < 2) return false;
    _retried = true;
    return true;
  }
}

/// Owns the current media-kit output without issuing playback commands.
final class MediaKitVideoOutput
    implements
        FlutterVideoOutput,
        PictureInPictureOutput,
        SystemHdrOutput,
        EnhancedVideoOutput,
        VideoFrameReadiness,
        VideoFrameExporter,
        NativeVideoFrameCapture {
  @override
  Future<void> preparePictureInPicture() => _useTextureForSource();

  @override
  int? get pictureInPictureHandle =>
      _disposed || _hdr.value != null || _hdrSource
      ? null
      : _player?.nativeHandle;

  MediaKitVideoOutput({
    bool? limitAndroidOutputToViewport,
    VideoDimensions? androidBenchmarkSize,
  }) : _benchmark = androidBenchmarkSize == null
           ? null
           : AndroidBenchmarkSurface(androidBenchmarkSize),
       limitAndroidOutputToViewport =
           limitAndroidOutputToViewport ??
           const bool.fromEnvironment('BILISAIL_ANDROID_VIEWPORT') {
    _controller.addListener(_observeFrameReadiness);
    _frameReady.addListener(_updateExport);
  }

  /// Keep this candidate opt-in until device resize/color acceptance completes.
  final bool limitAndroidOutputToViewport;
  final AndroidBenchmarkSurface? _benchmark;
  bool get isSurfaceBenchmark => _benchmark != null;
  final _layered = ValueNotifier<AndroidLayeredVideo?>(null);
  AndroidLayeredVideo? _bindingLayer;
  bool get hasDirectLayer => _layered.value != null;
  bool _directHdr = false;
  bool get hasLayeredSurface =>
      hasDirectLayer ||
      _hdr.value?.androidUnderlay == true ||
      (hasNativeSurface && _hdr.value?.layered == true);
  Future<bool> get directVideo =>
      _hdr.value?.directVideo ?? Future.value(hasDirectLayer);
  Future<void> releaseDirectLayer() async {
    final layer = _bindingLayer;
    _bindingLayer = null;
    _layered.value = null;
    await layer?.release();
  }

  Future<void> releaseBenchmarkSurface() async => _benchmark?.release();

  final ValueNotifier<mkv.VideoController?> _controller = ValueNotifier(null);
  final ValueNotifier<bool> _frameReady = ValueNotifier(false);
  final List<VoidCallback> _readinessCleanup = [];
  int _readinessRevision = 0;
  Future<void>? _presentation;
  Completer<void>? _sourceFrame;
  VoidCallback? _refreshReadiness;
  bool _selectingHdr = false;
  bool _textureColorMapped = false;

  Future<void> get _videoFramePresented =>
      (usesPresentationFeedback || windowsStart) &&
          hasNativeSurface &&
          _sourceFrame != null
      ? _sourceFrame!.future
      : _presentation ?? Future.error(StateError('No video output is bound.'));

  Future<void> waitForPresentation(PlaybackOperation operation) async {
    if (isSurfaceBenchmark || hasDirectLayer) {
      operation.check();
      if (!_frameReady.value) throw StateError('No direct output frame');
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      return operation.wait(_videoFramePresented);
    }
    bool isBackground(AppLifecycleState? state) =>
        state == AppLifecycleState.hidden || state == AppLifecycleState.paused;

    // A SurfaceTexture can receive decoded frames in the background, but only
    // Flutter's rasterizer can acknowledge consuming one. Keep the presentation
    // mask waiting for that acknowledgement independently of playback startup.
    if (isBackground(WidgetsBinding.instance.lifecycleState)) {
      operation.check();
      return;
    }
    final backgrounded = Completer<void>();
    final lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (isBackground(state) && !backgrounded.isCompleted) {
          backgrounded.complete();
        }
      },
    );
    try {
      await operation.wait(
        Future.any([_videoFramePresented, backgrounded.future]),
      );
    } finally {
      lifecycle.dispose();
    }
  }

  @override
  ValueListenable<bool> get frameReady => _frameReady;

  void _observeFrameReadiness() {
    final revision = ++_readinessRevision;
    for (final cleanup in _readinessCleanup) {
      cleanup();
    }
    _readinessCleanup.clear();
    _presentation = null;
    _refreshReadiness = null;
    _frameReady.value = false;
    final controller = _controller.value;
    if (controller == null || _disposed) return;
    var rendered = false;
    var scheduled = false;
    bool isCurrent() => !_disposed && revision == _readinessRevision;
    bool canPresent() {
      final rect = controller.rect.value;
      final state = controller.player.state;
      // Match Video's visibility gate and its mask over the initial 1px texture.
      if (usesPresentationFeedback || windowsStart) {
        if (_hdr.value != null) {
          return hasNativeSurface &&
              !_selectingHdr &&
              _sourceFrame?.isCompleted == true;
        }
        if (usesAppleMetalOutput && _hdrDolby && !_textureColorMapped) {
          return false;
        }
      }
      return rendered &&
          !_selectingHdr &&
          controller.id.value != null &&
          rect != null &&
          rect.width > 0 &&
          rect.height > 0 &&
          (rect.width > 1 || rect.height > 1) &&
          (state.width ?? 0) > 0 &&
          (state.height ?? 0) > 0;
    }

    void update() {
      if (!isCurrent()) return;
      if (controller.rect.value case final rect?
          when rect.width > 1 && rect.height > 1) {
        _updateAndroidViewport();
      }
      if (!canPresent()) {
        _frameReady.value = false;
        return;
      }
      if (_frameReady.value || scheduled) return;
      scheduled = true;
      // Video consumes asynchronous size notifications in its own state.
      // Let that surface paint before admitting foreground content.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scheduled = false;
        if (isCurrent() && canPresent()) _frameReady.value = true;
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }

    _refreshReadiness = update;
    controller.id.addListener(update);
    controller.rect.addListener(update);
    final width = controller.player.stream.width.listen((_) => update());
    final height = controller.player.stream.height.listen((_) => update());
    _readinessCleanup.addAll([
      () => controller.id.removeListener(update),
      () => controller.rect.removeListener(update),
      () => unawaited(width.cancel()),
      () => unawaited(height.cancel()),
    ]);
    // The SDK reports a sized texture. The current source's playback restart
    // and decoded frame are also required before removing the presentation mask.
    final presentation = Platform.isAndroid
        ? _viewportChannel.invokeMethod<void>('BiliSail.WaitForFrame', {
            'handle': controller.player.nativeHandle.toString(),
            'generation': _sourceGeneration.toString(),
          })
        : controller.waitUntilFirstFrameRendered;
    final sourceFrame = _sourceFrame;
    final currentPresentation = presentation.then((_) => sourceFrame?.future);
    _presentation = currentPresentation;
    unawaited(
      currentPresentation.then(
        (_) {
          rendered = true;
          update();
        },
        onError: (Object error, StackTrace stack) {
          // The engine handles output failure within its bounded open wait.
          if (isCurrent()) _frameReady.value = false;
        },
      ),
    );
  }

  static const _viewportChannel = MethodChannel(
    'com.alexmercerind/media_kit_video',
  );
  Object? _viewportOwner;
  ({double width, double height, double dpr})? _viewportLayout;
  ({int? width, int? height})? _requestedViewport;
  ({int? width, int? height})? get debugRequestedViewport => _requestedViewport;
  Timer? _viewportShrinkTimer;
  int _viewportRevision = 0;
  bool _viewportFailureLogged = false;
  mk.Player? _player;
  int _sourceGeneration = 0;
  bool _disposed = false;
  VideoDimensions? _videoDimensions;
  bool _androidGpuNext = false;
  final _hdr = ValueNotifier<NativeHdrOutput?>(null);
  final _appleLayerVisible = ValueNotifier(false);
  Future<void>? _hdrAttempt;
  bool _refreshAfterAttempt = false;
  Timer? _hdrDisplayTimer;
  bool _hdrRetired = false;
  bool _hdrDolby = false;
  VideoDecodingMode _decoding = VideoDecodingMode.automatic;
  String _hdrProfile = '';
  bool _hdrSource = false;
  bool _sourceIdentified = false;
  var _hdrDisplay = HdrDisplaySelection();
  WindowsHdrSession? _windowsHdr;
  bool _autoSwitchSystemHdr = false;
  bool _presenting = false;
  bool _preview = false;
  bool _live = false;
  bool _preferAndroidUnderlay = false;
  NativeVideoOutputMode _nativeMode = NativeVideoOutputMode.compatible;
  bool _directFailed = false;
  bool Function()? _configureWindowsTexture;
  bool get windowsStart => _configureWindowsTexture != null;
  bool get hasTexture => _controller.value != null;
  Map<String, String> _textureDefaults = const {};
  Future<void>? _textureBinding;

  bool planWindowsStart(bool Function() configureTexture) {
    if (!Platform.isWindows || !_preferLayer || hasTexture) return false;
    if (_requestedEnhancements != noVideoEnhancements) {
      _nativeMode = NativeVideoOutputMode.compatible;
      return false;
    }
    _configureWindowsTexture = configureTexture;
    return true;
  }

  Future<void> prepareWindowsOutput() async {
    if (hasNativeSurface) return;
    if (_textureBinding case final binding?) return binding;
    final player = _player;
    if (player == null || _disposed || _hdrRetired) return;
    final native =
        _canSelectSurface && player.getProperty('current-vo') == 'gpu-next';
    if (native && _viewportOwner != null) {
      await presentHdrIfSupported(foreground: true);
    }
    if (!hasNativeSurface) {
      // No swapchain was created for this file. Avoid retrying the same
      // unsupported configuration when confirmPresentation runs.
      if (!native && !_hdrSource) {
        _nativeMode = NativeVideoOutputMode.compatible;
      }
      await _ensureWindowsTexture();
    }
  }

  Future<void> _ensureWindowsTexture() {
    if (!windowsStart || _disposed || _hdrRetired || hasNativeSurface) {
      return Future.value();
    }
    return _textureBinding ??= _createWindowsTexture();
  }

  Future<void> _createWindowsTexture() async {
    final player = _player!;
    final revision = _bindingRevision;
    _frameReady.value = false;
    if (player.getProperty('vo') != 'null') player.setProperty('vo', 'null');
    for (final entry in _textureDefaults.entries) {
      if (player.getProperty(entry.key) != entry.value) {
        player.setProperty(entry.key, entry.value);
      }
    }
    await _bindTexture(
      player,
      revision,
      _decoding,
      AndroidVideoOutputMode.renderedTexture,
      _sourceGeneration,
    );
    if (_disposed || _hdrRetired || revision != _bindingRevision) return;
    // The controller has now installed its render context. Attaching libmpv
    // before this point can disable the selected video track on a paused file.
    // A monitor change can be the first use of the texture, long after
    // confirmSourceFrame. Keep the screenshot gate in sync with its mapping.
    _textureColorMapped = _configureWindowsTexture?.call() ?? false;
    player.setProperty('vo', 'libmpv');
    if (player.getProperty('vid') == 'no') player.setProperty('vid', 'auto');
  }

  Future<void>? _restoringTexture;
  bool get _preferLayer => _nativeMode != NativeVideoOutputMode.compatible;
  // A view can attach before the first decoded frame supplies its metadata.
  // Never promote an unknown HDR or Dolby source as SDR during a slow open.
  bool get _canSelectSurface =>
      _sourceIdentified && (_hdrSource || _preferLayer);
  bool get usesNativePresentation =>
      windowsStart ||
      _hdrSource ||
      _preferLayer ||
      _hdr.value != null ||
      _hdrAttempt != null ||
      _restoringTexture != null;
  VideoEnhancements _requestedEnhancements = noVideoEnhancements;
  NativeVideoEnhancements? _enhancements;
  bool get _upscaling => appliedSuperResolution != SuperResolution.off;
  SuperResolution get appliedSuperResolution =>
      _enhancements?.mode ?? SuperResolution.off;

  @override
  void setEnhancements(Object owner, VideoEnhancements value) {
    if (_disposed || !identical(owner, _viewportOwner)) return;
    _requestedEnhancements = value;
    if (value != noVideoEnhancements &&
        !_hdrSource &&
        (_preferLayer || _restoringTexture != null)) {
      unawaited(
        _useTextureForSource().then((_) => _syncEnhancements()).catchError((
          Object error,
        ) {
          debugPrint('Could not restore enhanced video: ${error.runtimeType}');
        }),
      );
      return;
    }
    _syncEnhancements();
  }

  // System PiP on iOS reads the texture, and SDR enhancement filters require
  // the embedded renderer. Keep the demuxer, audio and current position.
  Future<void> _useTextureForSource() async {
    if (_restoringTexture case final restoring?) return restoring;
    if (!_preferLayer || _hdrSource || _disposed || _hdrRetired) return;
    _nativeMode = NativeVideoOutputMode.compatible;
    _hdrDisplayTimer?.cancel();
    _hdrDisplayTimer = null;
    final generation = _sourceGeneration;
    _restoringTexture = () async {
      await _hdrAttempt;
      final player = _player;
      final output = _hdr.value;
      if (_disposed ||
          _hdrRetired ||
          player == null ||
          _sourceGeneration != generation ||
          _hdrSource) {
        return;
      }
      if (output == null) {
        if (_sourceIdentified) await _ensureWindowsTexture();
        return;
      }
      invalidateFrameExport();
      _exportable.value = false;
      try {
        await output.restore(player);
      } finally {
        _hdr.value = null;
        _appleLayerVisible.value = false;
        _refreshReadiness?.call();
        _updateExport();
      }
      await _ensureWindowsTexture();
    }();
    try {
      await _restoringTexture;
    } finally {
      _restoringTexture = null;
    }
  }

  Future<double?> _windowsRefreshRate() async {
    final view = _viewId;
    if (view == null) return null;
    return const MethodChannel('bilisail/hdr_video')
        .invokeMethod<double>('refreshRate', {'view': view});
  }

  void _syncEnhancements() {
    if (_requestedEnhancements == noVideoEnhancements &&
        _enhancements == null) {
      return;
    }
    final player = _player;
    if (player == null ||
        _viewportOwner == null ||
        player.native.disposed ||
        _disposed ||
        _sourceFrame?.isCompleted != true ||
        _live ||
        _preview ||
        _restoringTexture != null ||
        _hdr.value != null ||
        _hdrSource ||
        _androidGpuNext ||
        (Platform.isAndroid && _androidDriver != 'gpu')) {
      return;
    }
    if (_enhancements == null) {
      // Only confirmed hardware renderers may exceed the normal texture cap.
      if ((Platform.isWindows || Platform.isLinux) &&
          player.getProperty('user-data/bilisail-renderer') != '"gpu-next"') {
        return;
      }
      _enhancements = NativeVideoEnhancements(
        read: player.getProperty,
        write: player.setProperty,
        windowsRefreshRate: Platform.isWindows ? _windowsRefreshRate : null,
      );
    }
    final previous = _upscaling;
    _enhancements?.apply(_requestedEnhancements);
    if (previous == _upscaling) return;
    if (Platform.isAndroid) {
      _androidViewportSizer ??= _createAndroidSizer(player, _bindingRevision);
    }
    _updateViewportCap();
  }

  void _resetEnhancements() {
    _enhancements?.reset();
    _enhancements = null;
  }

  int? _viewId;

  bool get hasNativeSurface => _hdr.value?.verified == true;
  bool get hasHdrOutput =>
      (_directHdr && _hdrSource && hasDirectLayer) ||
      (hasNativeSurface && _hdr.value?.transfer != 'srgb');

  final _exportable = ValueNotifier(false);
  String? _androidDriver;
  int _exportRevision = 0;

  void invalidateFrameExport() => _exportRevision++;

  @override
  ValueListenable<bool> get canExportFrame => _exportable;

  void _updateExport() {
    if (_disposed || isSurfaceBenchmark) return;
    final size = _videoDimensions;
    final colorReady = _hdr.value != null
        ? hasNativeSurface
        : !_hdrSource ||
              (_directHdr && hasDirectLayer) ||
              _textureColorMapped ||
              _androidDriver == 'gpu' ||
              _androidDriver == 'gpu-next';
    _exportable.value =
        _player != null &&
        _frameReady.value &&
        !_preview &&
        !_selectingHdr &&
        _hdrAttempt == null &&
        !_hdrRetired &&
        colorReady &&
        size != null &&
        size.width > 0 &&
        size.height > 0 &&
        size.width * size.height <= 4096 * 2304;
  }

  @override
  Future<Uint8List?> exportFrame() async {
    final player = _player;
    final size = _videoDimensions;
    if (player == null || size == null || !_exportable.value) return null;
    final generation = _sourceGeneration;
    final binding = _bindingRevision;
    final revision = _exportRevision;
    final Uint8List? bytes;
    if (_layered.value case final layer?) {
      bytes = await layer.capture(size.width, size.height);
    } else if (_hdr.value case final target?
        when target.androidUnderlay && !_hdrDolby) {
      final rendered = await AndroidLayeredVideo.captureRenderedHdr(
        target.id,
        size,
      );
      if (!identical(target, _hdr.value) ||
          revision != _exportRevision ||
          _disposed) {
        return null;
      }
      bytes = rendered ?? await player.captureSdrFrame(hdrSource: true);
    } else if (!_hdrSource && _androidDriver == 'mediacodec_embed') {
      bytes = await _viewportChannel.invokeMethod<Uint8List>(
        'BiliSail.CaptureFrame',
        {
          'handle': (await player.handle).toString(),
          'generation': generation.toString(),
          'width': size.width,
          'height': size.height,
        },
      );
    } else {
      bytes = await player.captureSdrFrame(hdrSource: _hdrSource);
    }
    if (_disposed ||
        generation != _sourceGeneration ||
        binding != _bindingRevision ||
        revision != _exportRevision ||
        size != _videoDimensions ||
        !_exportable.value) {
      return null;
    }
    return bytes;
  }

  @override
  Future<ui.Image?>? captureNativeFrame() {
    if (_layered.value case final layer?) {
      final size = _videoDimensions;
      if (size == null) return null;
      final scale = math.min(
        1.0,
        math.min(1920 / size.width, 1080 / size.height),
      );
      return _retainedImage(
        layer.capture(
          math.max(1, (size.width * scale).round()),
          math.max(1, (size.height * scale).round()),
        ),
        size,
      );
    }
    final hdr = _hdr.value;
    final player = _player;
    if (hdr == null || player == null) return null;
    return _captureHdrFrame(player, hdr.dimensions);
  }

  Future<ui.Image?> _captureHdrFrame(
    mk.Player player,
    VideoDimensions size,
  ) async {
    // The SDK captures the decoded image before resizing. Bound that transient
    // allocation as well as the 1080p frame retained across the source change.
    if (size.width * size.height > 4096 * 2304) return null;
    return _retainedImage(player.screenshot(), size);
  }

  Future<ui.Image?> _retainedImage(
    Future<Uint8List?> capture,
    VideoDimensions size,
  ) async {
    final bytes = await capture;
    if (bytes == null || _disposed) return null;
    final scale = math.min(
      1.0,
      math.min(1920 / size.width, 1080 / size.height),
    );
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: math.max(1, (size.width * scale).round()),
      targetHeight: math.max(1, (size.height * scale).round()),
      allowUpscaling: false,
    );
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  void identifyHdrSource({required bool hinted}) {
    final player = _player;
    if ((!Platform.isAndroid &&
            !Platform.isWindows &&
            !Platform.isLinux &&
            !usesAppleMetalOutput) ||
        player == null ||
        _hdrRetired ||
        _disposed) {
      return;
    }
    final profile = player.getProperty(
      'current-tracks/video/dolby-vision-profile',
    );
    final matrix = player.getProperty('video-params/colormatrix');
    _hdrProfile = profile;
    _sourceIdentified = true;
    _hdrSource = isNativeHdrSource(
      profile: profile,
      matrix: matrix,
      transfer: player.getProperty('video-params/gamma'),
      hdrHint: hinted,
    );
    if (_directHdr && hasDirectLayer) {
      if (!_hdrSource ||
          profile.isNotEmpty ||
          matrix == 'dolbyvision' ||
          player.getProperty('video-params/primaries') != 'bt.2020' ||
          player.getProperty('hwdec-current') != 'mediacodec' ||
          !{'pq', 'hlg'}.contains(player.getProperty('video-params/gamma'))) {
        throw StateError('Unconfirmed MediaCodec HDR input');
      }
      return;
    }
    _selectingHdr = _hdrSource && !_hdrDisplay.initialized;
    _updateExport();
    _hdrDolby = profile == '5' || profile == '8' || matrix == 'dolbyvision';
    if (Platform.isAndroid &&
        _hdrSource &&
        player.getProperty('vo') == 'mediacodec_embed') {
      // Offline sources can lack the HDR hint which normally selects a
      // color-managed texture before opening. Establish the SDR fallback now.
      enableAndroidGpuNext();
      player.setProperty('target-prim', 'bt.709');
      player.setProperty('target-trc', 'srgb');
      player.setProperty('vo', 'gpu-next');
    }
  }

  Future<void> presentHdrIfSupported({bool foreground = false}) async {
    if (!_canSelectSurface || _hdrRetired || _directHdr) return;
    // Paused preloads do not request a mode change until presentation.
    if (foreground) _presenting = true;
    // A background open cannot attach a visual without a viewport. Its
    // texture remains usable until the destination surface is attached.
    if (windowsStart && _viewportOwner == null) {
      _selectingHdr = false;
      _refreshReadiness?.call();
      return;
    }
    if (Platform.isWindows &&
        _hdrSource &&
        _autoSwitchSystemHdr &&
        _presenting &&
        !_preview) {
      _windowsHdr ??= WindowsHdrSession();
    }
    _watchHdrDisplay();
    try {
      await _refreshHdrDisplay();
    } finally {
      _selectingHdr = false;
      _updateExport();
      if (!_hdrRetired) _refreshReadiness?.call();
    }
  }

  void _watchHdrDisplay() {
    if (!_canSelectSurface ||
        _viewportOwner == null ||
        _hdrRetired ||
        _directHdr) {
      return;
    }
    // Moving a window to a display with the same scale, or changing Windows
    // HDR while paused, need not generate a Flutter layout/metrics change.
    _hdrDisplayTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(
        _refreshHdrDisplay(poll: true).catchError((Object e) {
          debugPrint('Could not refresh HDR display: ${e.runtimeType}');
        }),
      );
    });
  }

  Future<void> _refreshHdrDisplay({bool poll = false}) {
    final running = _hdrAttempt;
    if (running != null) {
      // A view change invalidates the previous attempt. Bind the new host
      // immediately after cleanup, even if a paused video emits no more frames.
      if (!poll) _refreshAfterAttempt = true;
      return running;
    }
    return _hdrAttempt = _refreshPendingDisplay(poll).whenComplete(() {
      _hdrAttempt = null;
      _updateExport();
    });
  }

  Future<void> _refreshPendingDisplay(bool poll) async {
    do {
      _refreshAfterAttempt = false;
      await _selectHdrDisplay(poll: poll);
      poll = false;
    } while (_refreshAfterAttempt &&
        _canSelectSurface &&
        !_disposed &&
        !_hdrRetired);
    if (!windowsStart || _disposed || _hdrRetired) return;
    if (hasNativeSurface) {
      if (_sourceFrame?.isCompleted == true) _frameReady.value = true;
    } else {
      await _ensureWindowsTexture();
      if (!_disposed && !_hdrRetired) _refreshReadiness?.call();
    }
  }

  Future<void> _selectHdrDisplay({required bool poll}) async {
    final player = _player;
    final owner = _viewportOwner;
    final generation = _sourceGeneration;
    final windowsHdr = _windowsHdr;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final view = _viewId ?? (views.length == 1 ? views.first.viewId : null);
    bool current() =>
        !_hdrRetired &&
        !_disposed &&
        _canSelectSurface &&
        _sourceGeneration == generation &&
        identical(player, _player) &&
        identical(windowsHdr, _windowsHdr) &&
        (windowsHdr == null || identical(owner, _viewportOwner)) &&
        (_viewId == null || _viewId == view) &&
        (!poll ||
            (owner != null &&
                identical(owner, _viewportOwner) &&
                switch (WidgetsBinding.instance.lifecycleState) {
                  AppLifecycleState.resumed ||
                  AppLifecycleState.inactive => true,
                  _ => false,
                }));
    if (player == null || view == null || !current()) return;
    final transfer = !_hdrSource
        ? await NativeHdrOutput.supportedTransfer(
            view,
            sourceTransfer: 'srgb',
            layered: true,
          )
        : windowsHdr != null
        ? await windowsHdr.request(view, current)
        : await NativeHdrOutput.supportedTransfer(
            view,
            sourceTransfer:
                (Platform.isLinux ||
                        (Platform.isAndroid && _preferAndroidUnderlay)) &&
                    !_hdrDolby
                ? player.getProperty('video-params/gamma')
                : null,
          );
    if (!current()) return;
    final old = _hdr.value;
    if (!_hdrDisplay.shouldSelect(
      view: view,
      transfer: transfer,
      // Apple's EDR surface can present an HLG sample buffer directly on
      // a PQ-capable display. Do not replace that successful negotiation.
      activeTransfer:
          usesAppleMetalOutput &&
              old?.direct == true &&
              old?.transfer == 'hlg' &&
              transfer == 'pq'
          ? transfer
          : old?.transfer,
      visiblePoll: poll,
    )) {
      if (old == null ||
          (!Platform.isLinux && !old.layered) ||
          await old.stillPresented()) {
        return;
      }
      if (!current()) return;
      _directFailed = old.direct || _directFailed;
    }
    final size = nativeVideoSurfaceDimensions(player.getProperty) ?? dimensions;
    if (size == null || size.width < 2 || size.height < 2) {
      _hdrDisplay = HdrDisplaySelection();
      windowsHdr?.release();
      return;
    }
    if (old != null || transfer != null) {
      invalidateFrameExport();
      _exportable.value = false;
      if (usesPresentationFeedback || windowsStart) _frameReady.value = false;
    }
    // A pure SDR composition swapchain belongs to mpv, not the Flutter
    // view. Move just the visual when the transfer is unchanged. A registered
    // video processor must always get a fresh device on the next attachment.
    final moveGpuLayer =
        windowsStart &&
        !hasTexture &&
        !_hdrSource &&
        old != null &&
        old.viewId != view &&
        old.verified &&
        !old.direct &&
        old.transfer == transfer &&
        old.dimensions == size;
    if (old != null) {
      try {
        if (moveGpuLayer) {
          await old.release();
        } else {
          await old.restore(player);
        }
      } finally {
        _hdr.value = null;
      }
    }
    if (transfer != null && current()) {
      Future<NativeHdrOutput?> open(String targetTransfer) async {
        final candidates = nativeLayerCandidates(
          mode: _nativeMode,
          apple: usesAppleMetalOutput,
          hdr: _hdrSource,
          dolby: _hdrDolby,
          display: targetTransfer,
          source: player.getProperty('video-params/gamma'),
          primaries: player.getProperty('video-params/primaries'),
          matrix: player.getProperty('video-params/colormatrix'),
          allowDirect:
              !_directFailed &&
              _decoding == VideoDecodingMode.automatic &&
              _hdrProfile.isEmpty &&
              !player.getProperty('vf').contains('@bilisail_dovi:'),
        );
        for (final candidate in candidates) {
          if (!current()) return null;
          final output = await NativeHdrOutput.tryOpen(
            player,
            size,
            view,
            candidate.transfer,
            windowsStart: windowsStart && !hasTexture,
            layered: candidate.layered,
            direct: candidate.direct,
            sdrSource: !_hdrSource,
            dolby: _hdrDolby,
            preferAndroidUnderlay: _preferAndroidUnderlay,
            decoding: _decoding,
            profile: _hdrProfile,
            isCurrent: current,
            mountNativeLayer: (target) {
              _appleLayerVisible.value = false;
              _hdr.value = target;
            },
            showNegotiatedLayer: () => _appleLayerVisible.value = true,
          );
          if (output != null) return output;
          _hdr.value = null;
          _appleLayerVisible.value = false;
        }
        return null;
      }

      _hdr.value = await open(transfer);
      if (moveGpuLayer &&
          _hdr.value == null &&
          current() &&
          player.getProperty('current-vo') != 'gpu-next') {
        // An invalidated device was detached by tryOpen. Give the destination
        // its normal fresh-VO attempt before falling back to the texture.
        _hdr.value = await open(transfer);
      }
      if (Platform.isAndroid &&
          _preferAndroidUnderlay &&
          transfer == 'hlg' &&
          _hdr.value == null &&
          current() &&
          await NativeHdrOutput.supportedTransfer(view) == 'pq' &&
          current()) {
        // The panel may support HLG even when the Vulkan swapchain cannot.
        _hdr.value = await open('pq');
      }
      if (windowsHdr != null && _hdr.value == null && current()) {
        windowsHdr.fail();
      }
      if (usesAppleMetalOutput &&
          transfer == 'pq' &&
          _hdr.value == null &&
          current()) {
        _hdr.value = await open('srgb');
      }
    }
    if (usesPresentationFeedback && !_hdrRetired) {
      if (_hdr.value == null) {
        _appleLayerVisible.value = false;
        if (usesAppleMetalOutput && _hdrDolby) {
          configureAppleTextureColor(player);
        }
      } else {
        _textureColorMapped = false;
      }
      _refreshReadiness?.call();
    }
  }

  bool configureAppleTextureColor(mk.Player player, {String? codecHint}) {
    if (_textureColorMapped) return true;
    return _textureColorMapped = configureNativeVideoColor(
      read: player.getProperty,
      write: player.setProperty,
      appleTexture: true,
      codecHint: codecHint,
    );
  }

  Future<void> retireHdr() async {
    _hdrRetired = true;
    _updateExport();
    _windowsHdr?.release();
    _hdrDisplayTimer?.cancel();
    try {
      await _hdrAttempt;
      await _restoringTexture;
      await _textureBinding;
    } on Object {
      // A failed promotion must not prevent releasing the native player.
    }
  }

  Future<void> releaseHdrOutput() async {
    final output = _hdr.value;
    _hdr.value = null;
    if (output != null) await output.release();
  }

  Future<void> _androidSurfaceSize = Future.value();
  bool _androidSurfaceSizeFailed = false;
  int _androidSurfaceRevision = 0;
  AndroidVideoSurfaceSizer? _androidViewportSizer;

  bool get _usesAndroidViewport =>
      Platform.isAndroid &&
      (limitAndroidOutputToViewport || _androidViewportSizer != null) &&
      _hdr.value == null &&
      !_androidGpuNext;

  VideoDimensions _androidTarget(VideoDimensions source) {
    if (!_usesAndroidViewport) return source;
    final layout = _viewportLayout;
    if (layout == null) return source;
    if (_upscaling) {
      return enhancedVideoSize(
        source,
        layout.width * layout.dpr,
        layout.height * layout.dpr,
      );
    }
    if (!limitAndroidOutputToViewport) return source;
    return androidVideoViewport(
      source,
      physicalWidth: layout.width * layout.dpr,
      physicalHeight: layout.height * layout.dpr,
    );
  }

  AndroidVideoSurfaceSizer _createAndroidSizer(
    mk.Player player,
    int revision,
  ) => AndroidVideoSurfaceSizer(
    isCurrent: () =>
        !_disposed &&
        revision == _bindingRevision &&
        identical(_player, player),
    apply: (size) =>
        _sizeAndroidSurface(player, size, revision, viewport: true),
  );

  void _updateAndroidViewport() {
    if (!_usesAndroidViewport || _viewportOwner == null) return;
    final source = _videoDimensions;
    final player = _player;
    final sizer = _androidViewportSizer;
    if (source == null || player == null || sizer == null) return;
    final target = _androidTarget(source);
    // The pinned controller restores decoded-size buffers on videoParams.
    // Its final rect notification follows that write. Repair both sizes here;
    // our own VO resize can notify again, so first check the native value.
    final matches =
        player.getProperty('android-surface-size') ==
        '${target.width}x${target.height}';
    if (matches && sizer.applied == target) return;
    _androidSurfaceSizeFailed = false;
    _androidSurfaceSize = sizer
        .request(target, force: !matches)
        .then<void>(
          (_) {
            // Release the temporary sizer once the decoded size is restored.
            if (identical(_androidViewportSizer, sizer) &&
                !limitAndroidOutputToViewport &&
                !_upscaling &&
                sizer.applied == _videoDimensions) {
              _androidViewportSizer = null;
            }
          },
          onError: (Object error) {
            if (!identical(_androidViewportSizer, sizer)) return;
            // An optional post-startup resize must not poison the next open.
            _androidSurfaceSizeFailed =
                limitAndroidOutputToViewport && !_upscaling;
            debugPrint('Android video viewport failed: ${error.runtimeType}');
          },
        );
  }

  void enableAndroidGpuNext() {
    _androidGpuNext = true;
    _androidViewportSizer?.invalidate();
    _androidViewportSizer = null;
  }

  Future<void> prepareAndroidSurface(String Function(String) read) async {
    if (!Platform.isAndroid || isSurfaceBenchmark || hasDirectLayer) return;
    final player = _player;
    final revision = _bindingRevision;
    final dimensions = nativeVideoSurfaceDimensions(read);
    if (_disposed || player == null || dimensions == null) return;
    await _sizeAndroidSurface(player, _androidTarget(dimensions), revision);
  }

  Future<void> _sizeAndroidSurface(
    mk.Player player,
    VideoDimensions dimensions,
    int revision, {
    bool viewport = false,
  }) async {
    final owner = _viewportOwner;
    bool viewportCurrent() {
      final source = _videoDimensions;
      return _usesAndroidViewport &&
          identical(owner, _viewportOwner) &&
          source != null &&
          _androidTarget(source) == dimensions;
    }

    if (viewport && !viewportCurrent()) return;
    // Android attaches the Surface before MediaCodec is created. Its default
    // 1x1 buffer would turn the paused first frame into a stretched solid color.
    // Initial binding sizes the surface before loading; track discovery refines
    // it while presentation is still gated by the current source's readiness.
    await _viewportChannel
        .invokeMethod<void>('VideoOutputManager.SetSurfaceSize', {
          'handle': player.nativeHandle.toString(),
          'width': dimensions.width.toString(),
          'height': dimensions.height.toString(),
        })
        .timeout(const Duration(seconds: 2));
    if (_disposed ||
        revision != _bindingRevision ||
        (viewport && !viewportCurrent()) ||
        !identical(_player, player)) {
      return;
    }
    player.setProperty(
      'android-surface-size',
      '${dimensions.width}x${dimensions.height}',
    );
    if (viewport &&
        player.getProperty('android-surface-size') !=
            '${dimensions.width}x${dimensions.height}') {
      throw StateError(
        'The native backend rejected the Android viewport size.',
      );
    }
  }

  VideoDimensions? get dimensions {
    if (hasDirectLayer) return _videoDimensions;
    if (_benchmark case final benchmark?) return benchmark.size;
    if (_androidViewportSizer?.applied case final size?
        when _usesAndroidViewport) {
      return size;
    }
    if (_hdr.value case final target?) return target.dimensions;
    final rect = _controller.value?.rect.value;
    return rect == null
        ? null
        : VideoDimensions(rect.width.toInt(), rect.height.toInt());
  }

  bool get hasVideoOutput {
    if (windowsStart && hasNativeSurface) return _frameReady.value;
    if (isSurfaceBenchmark || hasDirectLayer) return _frameReady.value;
    final size = dimensions;
    // A new controller publishes its placeholder texture before this source
    // decodes. A retained texture can also still contain the previous source.
    return _sourceFrame?.isCompleted == true &&
        _controller.value?.id.value != null &&
        size != null &&
        size.width > 0 &&
        size.height > 0;
  }

  Future<void> waitForDecodedOutput() async {
    if (windowsStart && hasNativeSurface) return;
    if (_layered.value case final layer?) return layer.waitForBuffer();
    if (_benchmark case final benchmark?) {
      await benchmark.waitForBuffer();
      return;
    }
    final controller = _controller.value;
    if (controller == null) {
      throw StateError('No video output is bound.');
    }
    // Predidit completes its Android "first frame" on a dimensions change.
    // A SurfaceTexture pre-sized to the decoded dimensions skips that event.
    // Presentation waits separately for this generation's consumed buffer.
    if (!Platform.isAndroid && !(usesAppleMetalOutput && hasNativeSurface)) {
      await controller.waitUntilFirstFrameRendered;
    }
    Future<void> pending;
    do {
      pending = _androidSurfaceSize;
      await pending;
    } while (!identical(pending, _androidSurfaceSize));
    if (_androidSurfaceSizeFailed) {
      throw StateError('Android Dolby Vision surface sizing failed.');
    }
  }

  // Windows layers can be attached without an SDK Video widget. Keep one
  // playback owner across texture fallback, including concurrent windows.
  StreamSubscription<bool>? _windowsPlaying;

  void _syncWindowsWakeLock([bool? playing]) {
    if (!Platform.isWindows) return;
    VideoScreenWakeLock.instance.update(
      this,
      playing:
          !_disposed &&
          _viewportOwner != null &&
          (playing ?? _player?.state.playing ?? false),
    );
  }

  int _bindingRevision = 0;

  Future<void> bindPlayer(
    mk.Player player, {
    required int generation,
    required VideoDecodingMode decoding,
    String? androidDecoderMime,
    bool directHdr = false,
    AndroidVideoOutputMode androidOutput =
        AndroidVideoOutputMode.renderedTexture,
  }) async {
    if (_disposed) throw StateError('Video output is disposed.');
    _exportable.value = false;
    _androidDriver = null;
    _player = player;
    if (Platform.isWindows) {
      _windowsPlaying ??= player.stream.playing.listen(_syncWindowsWakeLock);
      _syncWindowsWakeLock();
    }
    _decoding = decoding;
    _sourceGeneration = generation;
    final revision = ++_bindingRevision;
    if (windowsStart) {
      _textureDefaults = {
        for (final key in windowsLayerOptions(hdr: false).keys)
          key: player.getProperty(key),
      };
      player.setProperty('vo', 'null');
      // Mirror media_kit_video/windows/video_output.cc even when the texture
      // controller is never constructed. Keep WASAPI as the master clock.
      player.setProperty('video-sync', 'audio');
      player.setProperty('video-timing-offset', '0');
      player.setProperty(
        'hwdec',
        decoding == VideoDecodingMode.software ? 'no' : 'auto',
      );
      player.setProperty('vid', 'auto');
      return;
    }
    if (Platform.isAndroid &&
        !isSurfaceBenchmark &&
        (directHdr || androidOutput == AndroidVideoOutputMode.layeredSurface) &&
        androidDecoderMime != null &&
        decoding == VideoDecodingMode.automatic &&
        !_preview &&
        !_live) {
      final layer = _bindingLayer = AndroidLayeredVideo();
      final bound = await layer.bind(
        player.setPropertyAsync,
        androidDecoderMime,
        hdr: directHdr,
      );
      if (_disposed || revision != _bindingRevision || _bindingLayer != layer) {
        return;
      }
      if (bound) {
        _directHdr = directHdr;
        _layered.value = layer;
        return;
      }
      await releaseDirectLayer();
      if (directHdr) throw StateError('Direct HDR surface unavailable');
    }
    if (_benchmark case final benchmark?) {
      if (!Platform.isAndroid ||
          decoding != VideoDecodingMode.automatic ||
          androidOutput != AndroidVideoOutputMode.directTexture ||
          _preview ||
          _live) {
        throw StateError('The benchmark requires Android direct SDR playback');
      }
      await benchmark.bind(player.setPropertyAsync);
      return;
    }
    _androidViewportSizer?.invalidate();
    _androidViewportSizer =
        Platform.isAndroid && limitAndroidOutputToViewport && !_androidGpuNext
        ? _createAndroidSizer(player, revision)
        : null;
    await _bindTexture(player, revision, decoding, androidOutput, generation);
  }

  Future<void> _bindTexture(
    mk.Player player,
    int revision,
    VideoDecodingMode decoding,
    AndroidVideoOutputMode androidOutput,
    int generation,
  ) async {
    final existing = _controller.value;
    final configuration = videoDecoderConfiguration(
      isAndroid: Platform.isAndroid,
      decoding: decoding,
      androidOutput: androidOutput,
      usesDolbyVisionRenderer: () => _androidGpuNext,
    );
    final controller =
        existing ??
        mkv.VideoController(
          player,
          configuration: windowsStart
              ? configuration.copyWith(vo: 'null')
              : configuration,
        );
    WidgetsBinding.instance.ensureVisualUpdate();
    if (existing == null) {
      // media_kit creates its platform controller from a post-frame callback.
      requestBackgroundPlaybackFrame();
    }
    await controller.platform.future;
    if (_disposed ||
        revision != _bindingRevision ||
        !identical(_player, player)) {
      return;
    }
    if (Platform.isAndroid) {
      await _viewportChannel.invokeMethod<void>('BiliSail.BeginFrames', {
        'handle': player.nativeHandle.toString(),
        'generation': generation.toString(),
      });
      // Idle VO dimensions must not size a newly loaded source.
      await player.setPropertyAsync('force-window', 'no');
      if (await player.getPropertyAsync('force-window') != 'no') {
        throw StateError(
          'The native backend rejected idle video output policy.',
        );
      }
      if (_disposed ||
          revision != _bindingRevision ||
          !identical(_player, player)) {
        return;
      }
      // Size SurfaceTexture before the SDK attaches it to the decoder. Track
      // discovery is too late for the GPU's initial buffer while paused.
      final layout = _viewportLayout;
      final viewSize =
          WidgetsBinding.instance.platformDispatcher.implicitView?.physicalSize;
      int pixels(double? value, int fallback) =>
          value != null && value.isFinite && value > 1
          ? value.ceil().clamp(2, 8192)
          : fallback;
      final width = pixels(
        layout == null ? viewSize?.width : layout.width * layout.dpr,
        640,
      );
      final height = pixels(
        layout == null ? viewSize?.height : layout.height * layout.dpr,
        360,
      );
      await _sizeAndroidSurface(
        player,
        VideoDimensions(width, height),
        revision,
      );
      if (_disposed ||
          revision != _bindingRevision ||
          !identical(_player, player)) {
        return;
      }
    }
    final reused = identical(_controller.value, controller);
    _controller.value = controller;
    if (reused) _observeFrameReadiness();
    _updateDecodedSize();
    final cap = _requestedViewport;
    if (Platform.isWindows && cap != null) _commitViewport(cap);
    // A preview can initialize before mounting a surface. Ensure an otherwise
    // idle window presents the newly bound texture and readiness callbacks.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void updateVideoDimensions(VideoDimensions? dimensions) {
    if (_videoDimensions == dimensions) return;
    _videoDimensions = dimensions;
    if (dimensions != null) _layered.value?.dimensions.value = dimensions;
    _updateExport();
    _updateDecodedSize();
    _syncAndroidLiveSurface();
    _updateViewportCap();
  }

  void _syncAndroidLiveSurface() {
    final player = _player;
    if (!Platform.isAndroid ||
        !_live ||
        player == null ||
        limitAndroidOutputToViewport ||
        _androidGpuNext ||
        _hdrSource ||
        _disposed) {
      return;
    }
    try {
      syncAndroidLiveSurfaceSize(
        _videoDimensions,
        driver: _androidDriver,
        read: player.getProperty,
        write: player.setProperty,
      );
    } on StateError {
      // A rejected resize must not interrupt playback or trigger a reconnect.
      debugPrint('Android live video surface resize failed.');
    }
  }

  void _updateDecodedSize() {
    _updateAndroidViewport();
    final controller = _controller.value;
    final dimensions = _videoDimensions;
    if (Platform.isAndroid && _androidGpuNext && dimensions != null) {
      final player = _player;
      if (player == null) return;
      final revision = _bindingRevision;
      final sizeRevision = ++_androidSurfaceRevision;
      bool current() =>
          !_disposed &&
          revision == _bindingRevision &&
          sizeRevision == _androidSurfaceRevision &&
          identical(_player, player);
      _androidSurfaceSizeFailed = false;
      _androidSurfaceSize = () async {
        try {
          await _viewportChannel
              .invokeMethod<void>('VideoOutputManager.SetSurfaceSize', {
                'handle': player.nativeHandle.toString(),
                'width': dimensions.width.toString(),
                'height': dimensions.height.toString(),
              })
              .timeout(const Duration(seconds: 2));
          if (!current()) return;
          player.setProperty(
            'android-surface-size',
            '${dimensions.width}x${dimensions.height}',
          );
        } on Object catch (error) {
          if (current()) {
            _androidSurfaceSizeFailed = true;
            debugPrint('Android video size failed: ${error.runtimeType}');
          }
        }
      }();
      return;
    }
    // The Predidit desktop controller applies decoded dimensions itself.
    // Reapply a fitted viewport when that source size changes.
    if (Platform.isWindows && controller != null) _updateViewportCap();
  }

  void advanceGeneration(int generation) {
    _sourceGeneration = generation;
    _viewportRevision++;
  }

  void confirmSourceFrame({
    bool textureColorMapped = false,
    String? androidDriver,
  }) {
    _textureColorMapped = textureColorMapped;
    _androidDriver = androidDriver;
    if (isSurfaceBenchmark || hasDirectLayer) {
      if (androidDriver != 'mediacodec_embed' || _hdrSource != _directHdr) {
        throw StateError('Unexpected direct decoder output');
      }
      _frameReady.value = true;
    }
    // The decoded size may already have changed during startup.
    _syncAndroidLiveSurface();
    _updateExport();
    final frame = _sourceFrame;
    if (frame != null && !frame.isCompleted) frame.complete();
    if (windowsStart && hasNativeSurface) _frameReady.value = true;
    _syncEnhancements();
    if (usesPresentationFeedback && hasNativeSurface) _refreshReadiness?.call();
  }

  void resetSource({
    bool preview = false,
    bool live = false,
    bool preferAndroidUnderlay = false,
    NativeVideoOutputMode nativeVideoOutput = NativeVideoOutputMode.compatible,
  }) {
    _resetEnhancements();
    _windowsHdr?.release();
    _windowsHdr = null;
    _presenting = false;
    _preview = preview;
    _live = live;
    _preferAndroidUnderlay = preferAndroidUnderlay;
    _nativeMode = !Platform.isAndroid && !preview && !live
        ? nativeVideoOutput
        : NativeVideoOutputMode.compatible;
    _directFailed = false;
    _androidDriver = null;
    _textureColorMapped = false;
    _hdrDolby = false;
    _hdrSource = false;
    _sourceIdentified = false;
    _selectingHdr = false;
    _hdrDisplay = HdrDisplaySelection();
    _sourceFrame = Completer<void>();
    _videoDimensions = null;
    _frameReady.value = false;
    _presentation = null;
    _viewportRevision++;
    cancelPendingViewport();
    _observeFrameReadiness();
  }

  void clearPlayer() {
    _resetEnhancements();
    _androidViewportSizer?.invalidate();
    _androidViewportSizer = null;
    _bindingRevision++;
    _sourceGeneration++;
    _viewportRevision++;
    _controller.value = null;
    _sourceFrame = null;
    _exportable.value = false;
    _player = null;
    unawaited(_windowsPlaying?.cancel());
    _windowsPlaying = null;
    _syncWindowsWakeLock();
    _videoDimensions = null;
    _androidGpuNext = false;
    _androidSurfaceSize = Future.value();
    _androidSurfaceSizeFailed = false;
    _androidSurfaceRevision++;
  }

  void cancelPendingViewport() => _viewportShrinkTimer?.cancel();

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _windowsHdr?.release();
    _hdrDisplayTimer?.cancel();
    cancelPendingViewport();
    clearPlayer();
    _frameReady.dispose();
    _exportable.dispose();
    _appleLayerVisible.dispose();
    _hdr.dispose();
    _layered.dispose();
    _controller.dispose();
  }

  @override
  Widget buildVideoSurface() {
    if (_benchmark case final benchmark?) return benchmark.build();
    if (!Platform.isAndroid) return _buildPlayerSurface();
    return ValueListenableBuilder<AndroidLayeredVideo?>(
      valueListenable: _layered,
      builder: (_, layer, _) => layer?.build() ?? _buildPlayerSurface(),
    );
  }

  Widget _buildPlayerSurface() => ValueListenableBuilder<mkv.VideoController?>(
    valueListenable: _controller,
    builder: (context, controller, _) {
      final view = View.of(context).viewId;
      if (view != _viewId) {
        _viewId = view;
        if (_canSelectSurface && !_selectingHdr && !_hdrRetired) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_viewId == view && !_hdrRetired && !_disposed) {
              unawaited(presentHdrIfSupported());
            }
          });
        }
      }
      return controller == null && !Platform.isWindows
          ? const ColoredBox(color: Color(0xFF000000))
          // The backend is a visual layer. Its built-in InteractiveViewer must
          // not consume wheel signals or gestures owned by the host controls.
          : ValueListenableBuilder<bool>(
              valueListenable: _frameReady,
              child: ValueListenableBuilder<NativeHdrOutput?>(
                valueListenable: _hdr,
                builder: (_, hdr, texture) {
                  if (_preferLayer &&
                      !Platform.isWindows &&
                      !_hdrSource &&
                      !VideoScreenWakeLock.managedBySurface) {
                    // Retain the SDK's desktop wake-lock owner, but never
                    // composite its texture underneath an active video plane.
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        Offstage(offstage: hdr != null, child: texture),
                        if (hdr != null && hdr.viewId == view) hdr.build(),
                      ],
                    );
                  }
                  if (hdr == null) return texture!;
                  // A new window may be built before its native plane is bound.
                  if (hdr.viewId != view) {
                    return const ColoredBox(color: Color(0xff000000));
                  }
                  return hdr.build();
                },
                child: controller == null
                    ? const ColoredBox(color: Color(0xff000000))
                    : _buildTexture(controller),
              ),
              builder: (_, ready, child) => usesPresentationFeedback
                  ? ValueListenableBuilder<bool>(
                      valueListenable: _appleLayerVisible,
                      child: child,
                      builder: (_, visible, surface) => Platform.isLinux
                          ? _VideoFrameMask(
                              key: const ValueKey('video-first-frame-mask'),
                              ready: ready || (visible && _hdr.value != null),
                              child: surface,
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                ?surface,
                                if (!ready && !visible)
                                  const ColoredBox(color: Color(0xff000000)),
                              ],
                            ),
                    )
                  : _VideoFrameMask(
                      key: const ValueKey('video-first-frame-mask'),
                      ready: ready,
                      child: child,
                    ),
            );
    },
  );

  Widget _buildTexture(mkv.VideoController controller) => IgnorePointer(
    // Keep the black viewport and its clip fixed when shifting the picture.
    child: ColoredBox(
      color: const Color(0xff000000),
      child: ClipRect(
        child: PixelAlignedVideo(
          // A custom Android buffer can differ from the SDK's rect.
          textureSize: () =>
              _usesAndroidViewport ? null : controller.rect.value?.size,
          child: mkv.Video(
            // VideoState subscribes to the initial player's dimensions.
            key: ObjectKey(controller),
            controller: controller,
            controls: mkv.NoVideoControls,
            fill: const Color(0x00000000),
            wakelock:
                !Platform.isWindows && !VideoScreenWakeLock.managedBySurface,
            // PlaybackSession owns lifecycle and the user's pause intent.
            pauseUponEnteringBackgroundMode: false,
            resumeUponEnteringForegroundMode: false,
          ),
        ),
      ),
    ),
  );

  @override
  void attach(Object owner) {
    if ((!Platform.isWindows &&
            !Platform.isAndroid &&
            !Platform.isLinux &&
            !usesAppleMetalOutput) ||
        _disposed) {
      return;
    }
    if (!identical(_viewportOwner, owner)) _hdrDisplay.reattach();
    _viewportOwner = owner;
    _syncWindowsWakeLock();
    _watchHdrDisplay();
    _viewportLayout = null;
    _viewportShrinkTimer?.cancel();
    _androidViewportSizer?.invalidate();
    // An inline surface may have left a small cap. Remove it immediately when
    // a new surface claims the same player, before its first layout callback.
    if (Platform.isWindows) {
      _requestViewport((width: null, height: null), force: true);
    }
  }

  @override
  void setAutoSwitchSystemHdr(Object owner, bool enabled) {
    if (!Platform.isWindows ||
        !identical(_viewportOwner, owner) ||
        _disposed ||
        _hdrRetired ||
        _autoSwitchSystemHdr == enabled) {
      return;
    }
    _autoSwitchSystemHdr = enabled;
    if (!enabled) {
      _windowsHdr?.release();
      _windowsHdr = null;
      return;
    }
    if (!_presenting || _preview) return;
    // Wait for the destination view ID and any superseded plane negotiation.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _hdrAttempt;
      if (identical(_viewportOwner, owner) &&
          !_disposed &&
          !_hdrRetired &&
          _autoSwitchSystemHdr) {
        await presentHdrIfSupported();
      }
    });
  }

  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {
    if ((!Platform.isWindows &&
            !Platform.isAndroid &&
            !Platform.isLinux &&
            !usesAppleMetalOutput) ||
        _disposed ||
        !identical(_viewportOwner, owner) ||
        !logicalWidth.isFinite ||
        !logicalHeight.isFinite ||
        !devicePixelRatio.isFinite ||
        logicalWidth <= 0 ||
        logicalHeight <= 0 ||
        devicePixelRatio <= 0) {
      return;
    }
    _viewportLayout = (
      width: logicalWidth,
      height: logicalHeight,
      dpr: devicePixelRatio,
    );
    _updateViewportCap();
  }

  @override
  void detach(Object owner) {
    if (!identical(_viewportOwner, owner)) return;
    _requestedEnhancements = noVideoEnhancements;
    _resetEnhancements();
    _viewportOwner = null;
    _syncWindowsWakeLock();
    _autoSwitchSystemHdr = false;
    _windowsHdr?.release();
    _windowsHdr = null;
    _hdrDisplayTimer?.cancel();
    _hdrDisplayTimer = null;
    _viewportLayout = null;
    _viewportShrinkTimer?.cancel();
    _androidViewportSizer?.invalidate();
    _viewportRevision++;
  }

  void _updateViewportCap() {
    if (_usesAndroidViewport) {
      _updateAndroidViewport();
      return;
    }
    final layout = _viewportLayout;
    if (layout == null || _viewportOwner == null) return;
    final source = _videoDimensions;
    if (_upscaling && source != null) {
      final size = enhancedVideoSize(
        source,
        layout.width * layout.dpr,
        layout.height * layout.dpr,
      );
      _requestViewport((width: size.width, height: size.height));
      return;
    }
    if (!Platform.isWindows) {
      if (_requestedViewport != null) {
        _requestViewport((width: null, height: null));
      }
      return;
    }
    final physicalWidth = (layout.width * layout.dpr).ceil().clamp(1, 16384);
    final physicalHeight = (layout.height * layout.dpr).ceil().clamp(1, 16384);
    var neededWidth = physicalWidth;
    var neededHeight = physicalHeight;
    if (source != null && source.width > 0 && source.height > 0) {
      final scale = math.min(
        1.0,
        math.min(physicalWidth / source.width, physicalHeight / source.height),
      );
      neededWidth = (source.width * scale).ceil();
      neededHeight = (source.height * scale).ceil();
    }
    int roundUp(int value) => ((value + 63) ~/ 64) * 64;
    final cap = (
      width: source == null
          ? roundUp(neededWidth)
          : math.min(source.width, roundUp(neededWidth)),
      height: source == null
          ? roundUp(neededHeight)
          : math.min(source.height, roundUp(neededHeight)),
    );
    _requestViewport(cap);
  }

  void _requestViewport(({int? width, int? height}) cap, {bool force = false}) {
    _viewportShrinkTimer?.cancel();
    final previous = _requestedViewport;
    if (!force && previous == cap) return;
    if (!force &&
        previous?.width != null &&
        previous?.height != null &&
        cap.width != null &&
        cap.height != null &&
        cap.width! <= previous!.width! &&
        cap.height! <= previous.height!) {
      final owner = _viewportOwner;
      _viewportShrinkTimer = Timer(const Duration(milliseconds: 300), () {
        if (identical(_viewportOwner, owner)) _commitViewport(cap);
      });
      return;
    }
    _commitViewport(cap);
  }

  void _commitViewport(({int? width, int? height}) cap) {
    if (_disposed) return;
    _requestedViewport = cap;
    final controller = _controller.value;
    final player = _player;
    if (controller == null || player == null) return;
    final revision = ++_viewportRevision;
    final generation = _sourceGeneration;
    unawaited(_applyViewport(controller, player, generation, cap, revision));
  }

  Future<void> _applyViewport(
    mkv.VideoController controller,
    mk.Player player,
    int generation,
    ({int? width, int? height}) cap,
    int revision,
  ) async {
    try {
      const deadline = Duration(seconds: 5);
      if (_disposed ||
          generation != _sourceGeneration ||
          revision != _viewportRevision ||
          !identical(_player, player) ||
          !identical(_controller.value, controller)) {
        return;
      }
      // Native setSize takes an exact output size. Fit the decoded picture
      // inside our rounded cap so rounding cannot change its aspect ratio.
      final source = _videoDimensions;
      final width = cap.width;
      final height = cap.height;
      if (source == null || width == null || height == null) {
        await controller.setSize().timeout(deadline);
      } else if (_upscaling) {
        await controller
            .setSize(width: width, height: height)
            .timeout(deadline);
      } else {
        final scale = math.min(
          1.0,
          math.min(width / source.width, height / source.height),
        );
        await controller
            .setSize(
              width: math.max(1, (source.width * scale).round()),
              height: math.max(1, (source.height * scale).round()),
            )
            .timeout(deadline);
      }
    } on Object catch (error) {
      if (!_viewportFailureLogged) {
        _viewportFailureLogged = true;
        debugPrint('Video viewport update failed: ${error.runtimeType}');
      }
    }
  }
}

/// Consume native buffers while hiding their uninitialized RGB contents. An
/// opaque layer above Texture can prevent buffer consumption and stall paused
/// startup. The filter is removed from painting as soon as the frame is ready.
final class _VideoFrameMask extends SingleChildRenderObjectWidget {
  const _VideoFrameMask({super.key, required this.ready, super.child});

  final bool ready;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderVideoFrameMask(ready);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderVideoFrameMask renderObject,
  ) => renderObject.ready = ready;
}

final class _RenderVideoFrameMask extends RenderProxyBox {
  _RenderVideoFrameMask(this._ready);

  bool _ready;
  bool get ready => _ready;
  set ready(bool value) {
    if (_ready == value) return;
    _ready = value;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => !_ready && child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_ready) {
      layer = null;
      super.paint(context, offset);
      return;
    }
    layer = context.pushColorFilter(
      offset,
      const ColorFilter.matrix([
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        1,
        0,
      ]),
      super.paint,
      oldLayer: layer as ColorFilterLayer?,
    );
  }
}
