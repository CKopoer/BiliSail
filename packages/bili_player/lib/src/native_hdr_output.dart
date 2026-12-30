import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;

import 'android_layered_video.dart';
import 'native_player_properties.dart';
import 'player_contract.dart';

const _channel = MethodChannel('bilisail/hdr_video');

/// The display can switch before a swapchain exists, or outlive a failed one.
/// Keep its ownership separate from the native plane and the Flutter view ID.
final class WindowsHdrSession {
  static int _nextOwner = 0;
  int? _owner;
  bool _failed = false;

  Future<String?> request(int view, bool Function() current) async {
    if (_failed) return NativeHdrOutput.supportedTransfer(view);
    final owner = _owner ??= ++_nextOwner;
    final watch = Stopwatch()..start();
    try {
      while (current() && _owner == owner) {
        final answer = await _channel
            .invokeMethod<String>('requestWindowsHdr', {
              'view': view,
              'owner': owner,
            })
            .timeout(const Duration(seconds: 2));
        if (!current() || _owner != owner) return null;
        if (answer != 'pending') return answer;
        if (watch.elapsed >= const Duration(seconds: 4)) break;
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
    } on MissingPluginException {
      // A runner without display switching can still expose a PQ surface.
    } on PlatformException {
      // Fall back to read-only detection.
    } on TimeoutException {
      // Release the token even if the driver completes the switch late.
    }
    if (!current() || _owner != owner) return null;
    fail();
    return NativeHdrOutput.supportedTransfer(view);
  }

  void fail() {
    _failed = true;
    release();
  }

  void release() {
    final owner = _owner;
    _owner = null;
    if (owner != null) unawaited(_release(owner));
  }

  Future<void> _release(int owner) async {
    try {
      await _channel.invokeMethod<void>('releaseWindowsHdr', owner);
    } on MissingPluginException {
      // The runner also restores outstanding displays on engine teardown.
    } on PlatformException catch (error) {
      debugPrint('Could not release Windows HDR: ${error.code}');
    }
  }
}

bool get usesAppleMetalOutput => Platform.isIOS || Platform.isMacOS;
bool get usesPresentationFeedback => usesAppleMetalOutput || Platform.isLinux;

bool hasCompatibleHdrBase({
  required String profile,
  required String matrix,
  required String primaries,
  required String transfer,
}) =>
    profile == '8' &&
    (matrix == 'bt.2020-ncl' || matrix == 'bt.2020-cl') &&
    primaries == 'bt.2020' &&
    (transfer == 'pq' || transfer == 'hlg');

bool isNativeHdrSource({
  required String profile,
  required String transfer,
  required String matrix,
  required bool hdrHint,
}) =>
    profile == '5' ||
    profile == '8' ||
    matrix == 'dolbyvision' ||
    transfer == 'pq' ||
    transfer == 'hlg' ||
    (hdrHint &&
        (transfer.isEmpty || transfer == 'auto' || transfer == 'unknown'));

/// The target owns the display surface. The same mpv clock and audio track
/// continue running when the surface moves between inline and fullscreen.
final class NativeHdrOutput {
  NativeHdrOutput._(
    this.id,
    this.viewId,
    this.dimensions,
    this.transfer,
    this._original,
    this.androidUnderlay,
    this.layered,
    this.direct,
  );

  final int id;
  final int viewId;
  final VideoDimensions dimensions;
  final String transfer;
  bool verified = false;
  final Map<String, String> _original;
  final bool androidUnderlay;
  final bool layered;
  final bool direct;

  Future<bool> stillPresented() =>
      _confirmed('matches', {'id': id, 'transfer': transfer});

  // Windows and Linux can keep gpu-next running and fall back on a per-frame
  // basis. Only the renderer can tell which producer actually presented.
  Future<bool> get directVideo async {
    if (!direct || !verified) return false;
    if (usesAppleMetalOutput) return stillPresented();
    return _confirmed('direct', id);
  }

  Future<bool> _confirmed(String method, Object arguments) async {
    try {
      return await _channel
              .invokeMethod<bool>(method, arguments)
              .timeout(const Duration(seconds: 1), onTimeout: () => false) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Future<String?> supportedTransfer(
    int viewId, {
    String? sourceTransfer,
    bool layered = false,
  }) async {
    try {
      return await _channel
          .invokeMethod<String>('supported', {
            'view': viewId,
            'transfer': ?sourceTransfer,
            if (layered) 'layered': true,
          })
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static Future<NativeHdrOutput?> tryOpen(
    mk.Player player,
    VideoDimensions size,
    int viewId,
    String transfer, {
    required bool dolby,
    bool preferAndroidUnderlay = false,
    bool layered = false,
    bool direct = false,
    bool sdrSource = false,
    bool windowsStart = false,
    required VideoDecodingMode decoding,
    required String profile,
    required bool Function() isCurrent,
    void Function(NativeHdrOutput)? mountNativeLayer,
    VoidCallback? showNegotiatedLayer,
  }) async {
    final sampleBuffer = usesAppleMetalOutput && direct;
    if (direct &&
        (!layered || dolby || decoding != VideoDecodingMode.automatic)) {
      return null;
    }
    if (sampleBuffer && player.getProperty('bilisail-vt-surface') != 'yes') {
      return null;
    }
    int? id;
    try {
      final creating = _channel.invokeMethod<int>('create', {
        'width': size.width,
        'height': size.height,
        'view': viewId,
        'transfer': transfer,
        if (layered) 'layered': true,
        if (direct) 'direct': true,
      });
      id = await creating.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          unawaited(
            creating
                .then<void>((lateId) async {
                  if (lateId != null) {
                    await _channel.invokeMethod<void>('release', lateId);
                  }
                })
                .catchError((Object _) {}),
          );
          return null;
        },
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    if (id == null || id == 0) return null;
    final original = <String, String>{};
    final androidUnderlay =
        Platform.isAndroid &&
        preferAndroidUnderlay &&
        isCurrent() &&
        await AndroidLayeredVideo.requestUnderlay(id);
    final target = NativeHdrOutput._(
      id,
      viewId,
      size,
      transfer,
      original,
      androidUnderlay,
      layered,
      direct,
    );
    if (!isCurrent()) {
      await target.release();
      return null;
    }
    late final bool fromTexture;
    late final bool adopted;
    void set(String key, String value) {
      final previous = original[key] ?? player.getProperty(key);
      if ((fromTexture || windowsStart) &&
          !original.containsKey(key) &&
          previous == value) {
        return;
      }
      player.setProperty(key, value);
      original[key] = previous;
    }

    final appleDolby = usesAppleMetalOutput && dolby;
    var guardedVideoToolbox = false;
    try {
      fromTexture =
          Platform.isWindows &&
          layered &&
          sdrSource &&
          !dolby &&
          player.getProperty('current-vo') == 'libmpv';
      adopted =
          windowsStart &&
          player.getProperty('current-vo') == 'gpu-next' &&
          player.getProperty('d3d11-composition-size') ==
              '${size.width}x${size.height}' &&
          player.getProperty('target-trc') == transfer;
      if (windowsStart) {
        // No render context exists. Restore to the inert driver until a
        // replacement layer or a fully initialized texture can take over.
        original['vo'] = 'null';
        if (!adopted && player.getProperty('current-vo') != 'null') {
          player.setProperty('vo', 'null');
        }
      } else if (fromTexture) {
        // Switching via vo=null rebuilds the video chain even for a paused
        // first frame. Save the rollback target before changing any option.
        original['vo'] = player.getProperty('vo');
      } else {
        set('vo', 'null');
      }
      if (dolby && player.getProperty('vf').contains('@bilisail_dovi:')) {
        // A legacy SDR render context may have installed our labeled filter.
        // Remove only that filter so the HDR renderer receives the original frames.
        original['vf'] = player.getProperty('vf');
        await player.native.command(['vf', 'remove', '@bilisail_dovi']);
      }
      if (Platform.isLinux) {
        set('wid', id.toString());
        if (dolby) set('bilisail-linux-dovi', 'yes');
        if (decoding == VideoDecodingMode.automatic) set('hwdec', 'auto');
      } else if (Platform.isAndroid || usesAppleMetalOutput) {
        set('wid', id.toString());
        if (appleDolby &&
            decoding == VideoDecodingMode.automatic &&
            player.getProperty('bilisail-vt-dovi').isNotEmpty) {
          // The native guard rejects incomplete frames before the VO queue.
          set('bilisail-vt-dovi', 'yes');
          guardedVideoToolbox = player.getProperty('bilisail-vt-dovi') == 'yes';
        }
        if (dolby) set('hwdec', guardedVideoToolbox ? 'videotoolbox' : 'no');
        if (Platform.isAndroid) {
          set('android-surface-size', '${size.width}x${size.height}');
        }
      } else {
        set('d3d11-output-mode', 'composition');
        set('d3d11-output-format', sdrSource ? 'bgra8' : 'rgb10_a2');
        if (sdrSource) set('d3d11-output-csp', 'srgb');
        if (windowsStart && !sdrSource) set('d3d11-output-csp', 'auto');
        set('d3d11-composition-size', '${size.width}x${size.height}');
      }
      set(
        'gpu-api',
        Platform.isLinux
            ? 'opengl'
            : Platform.isWindows
            ? 'd3d11'
            : 'vulkan',
      );
      set(
        'gpu-context',
        Platform.isLinux
            ? 'bilisail-wayland'
            : usesAppleMetalOutput
            ? 'moltenvk'
            : Platform.isAndroid
            ? 'androidvk'
            : 'd3d11',
      );
      set('target-prim', transfer == 'srgb' ? 'bt.709' : 'bt.2020');
      set('target-trc', transfer);
      if (transfer == 'srgb') {
        // Match the piecewise transfer tagged on the SDR display surface.
        set('treat-srgb-as-power22', 'no');
      }
      set('target-colorspace-hint', 'yes');
      if (usesAppleMetalOutput) {
        if (Platform.isIOS && layered && sdrSource) {
          // Request the original SDR frame through the patched screenshot
          // path. This avoids a second MoltenVK render target on iOS.
          set('screenshot-sw', 'yes');
        }
        mountNativeLayer?.call(target);
        // A paused frame submitted to an unattached layer may never appear.
        var attached = false;
        for (var i = 0; i < 50 && !attached; i++) {
          if (!isCurrent()) break;
          attached = await _channel.invokeMethod<bool>('attached', id) == true;
          if (!attached) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        }
        if (!attached) throw StateError('The Metal layer has no window');
      }
      final driver = sampleBuffer ? 'apple-samplebuffer' : 'gpu-next';
      if (!adopted) set('vo', windowsStart ? 'gpu-next,null' : driver);
      // The VO publishes the VideoToolbox device. Switching the decoder while
      // vo=null can strand it on a software frame before the device exists.
      if (sampleBuffer) set('hwdec', 'videotoolbox');
      // A requested PQ target alone does not prove that the presentation
      // surface negotiated PQ. Inspect the actual output before revealing it.
      final feedback =
          usesPresentationFeedback || (Platform.isWindows && layered);
      var exposed = false;
      var bound = false;
      var softwareSamples = 0;
      for (var i = 0; i < (usesAppleMetalOutput ? 160 : 80); i++) {
        if (!isCurrent()) break;
        if (sampleBuffer &&
            i % 4 == 0 &&
            await _channel
                    .invokeMethod<bool>('rejected', id)
                    .timeout(
                      const Duration(seconds: 1),
                      onTimeout: () => true,
                    ) ==
                true) {
          break;
        }
        final matrix = player.getProperty('video-out-params/colormatrix');
        final inputTransfer = player.getProperty('video-out-params/gamma');
        final renderedTransfer = player.getProperty(
          'video-target-params/gamma',
        );
        // Prefer the full RPU even for Profile 8. After giving software decode
        // time to supply it, accept an explicitly signaled PQ or HLG base.
        final decoder = appleDolby || sampleBuffer
            ? player.getProperty('hwdec-current')
            : '';
        if (sampleBuffer) {
          // A paused software frame may be the only one sent to the new VO.
          // Allow the decoder to switch, but don't spend the full display
          // timeout waiting for a second frame that can never be submitted.
          final softwareFrame =
              decoder == 'no' &&
              matrix.isNotEmpty &&
              player.getProperty('current-vo') == driver;
          softwareSamples = softwareFrame ? softwareSamples + 1 : 0;
          if (softwareSamples >= 25) break; // 24 consecutive 25 ms intervals.
        }
        final software = !appleDolby || decoder == 'no';
        final decoderReady = sampleBuffer
            ? decoder == 'videotoolbox'
            : software || (guardedVideoToolbox && decoder == 'videotoolbox');
        final usableColor =
            (sdrSource &&
                matrix.isNotEmpty &&
                matrix != 'dolbyvision' &&
                inputTransfer != 'pq' &&
                inputTransfer != 'hlg') ||
            (!sdrSource &&
                !dolby &&
                (inputTransfer == 'pq' || inputTransfer == 'hlg')) ||
            (!sdrSource && !direct && matrix == 'dolbyvision') ||
            (i >= 60 &&
                software &&
                (!Platform.isLinux ||
                    player.getProperty('hwdec-current') == 'no') &&
                hasCompatibleHdrBase(
                  profile: profile,
                  matrix: matrix,
                  primaries: player.getProperty('video-out-params/primaries'),
                  transfer: inputTransfer,
                ));
        if (guardedVideoToolbox &&
            i == 50 &&
            (!decoderReady ||
                !usableColor ||
                player.getProperty('current-vo') != 'gpu-next' ||
                player.getProperty('video-target-params/gamma') != transfer)) {
          set('hwdec', 'no');
          guardedVideoToolbox = false;
          continue;
        }
        if (decoderReady &&
            player.getProperty('current-vo') == driver &&
            (sampleBuffer ||
                renderedTransfer == transfer ||
                (direct &&
                    Platform.isLinux &&
                    sdrSource &&
                    renderedTransfer == 'bt.1886')) &&
            usableColor) {
          if (Platform.isWindows && !bound) {
            if (await _channel.invokeMethod<bool>('bind', {
                  'id': id,
                  'player': player.nativeHandle,
                }) !=
                true) {
              break;
            }
            bound = true;
          }
          // A compositor can discard an occluded drawable. Reveal the
          // negotiated layer before waiting for presentation feedback.
          final revealing = feedback && !exposed;
          if (revealing) {
            exposed = true;
            if (!usesAppleMetalOutput) mountNativeLayer?.call(target);
            showNegotiatedLayer?.call();
            await WidgetsBinding.instance.endOfFrame.timeout(
              const Duration(milliseconds: 300),
              onTimeout: () {},
            );
          }
          // DComposition retains the GPU swapchain's paused frame. Only
          // redraw if it has not reached the view, or to activate a newly
          // attached processor that did not receive the original frame.
          final presented =
              windowsStart &&
              !direct &&
              revealing &&
              await target.stillPresented();
          if (!presented &&
              !sampleBuffer &&
              (revealing || (Platform.isLinux && i % 8 == 0)) &&
              player.getProperty('pause') == 'yes') {
            // A newly placed Wayland buffer can be discarded. Repaint the
            // paused frame without moving the clock or changing subtitles.
            final overlay = id.toString();
            await player.native.command([
              'osd-overlay',
              overlay,
              'ass-events',
              '',
            ]);
            await player.native.command(['osd-overlay', overlay, 'none', '']);
          }
          if (feedback && !presented && !await target.stillPresented()) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
            continue;
          }
          if (!isCurrent()) break;
          target.verified = true;
          return target;
        }
        // Some Android MediaCodec/Vulkan combinations cannot import HDR frames.
        // Retain hardware decode whenever it supplies usable HDR color.
        if (!sdrSource &&
            !direct &&
            !Platform.isLinux &&
            !appleDolby &&
            i == 30 &&
            !usableColor &&
            player.getProperty('hwdec') != 'no') {
          set('hwdec', 'no');
        }
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      if (!isCurrent()) throw const _HdrCancelled();
      final surface = usesAppleMetalOutput
          ? await _channel.invokeMethod<String>('describe', id)
          : null;
      throw StateError(
        'HDR swapchain unavailable '
        '(vo=${player.getProperty('current-vo')}, '
        'matrix=${player.getProperty('video-out-params/colormatrix')}, '
        'source=${player.getProperty('video-out-params/gamma')}, '
        'target=${player.getProperty('video-target-params/gamma')}, layer=$surface)',
      );
    } on Object catch (error) {
      if (isCurrent()) debugPrint('HDR output unavailable: $error');
      await target.restore(player);
      return null;
    }
  }

  Future<void> restore(mk.Player player) async {
    try {
      if (!_original.containsKey('vo')) return;
      player.setProperty('vo', 'null');
      try {
        for (final entry in _original.entries.toList().reversed) {
          if (entry.key == 'vo') continue;
          try {
            player.setProperty(entry.key, entry.value);
          } on StateError {
            // A removed device can invalidate one backend-specific option.
            // Restore the remaining settings and the original VO independently.
            debugPrint('Could not restore mpv option ${entry.key}');
          }
        }
      } finally {
        if (_original['vo'] case final vo? when vo != 'null') {
          player.setProperty('vo', vo);
        }
      }
    } finally {
      await release();
    }
  }

  Future<void> release() => _channel.invokeMethod<void>('release', id);

  Widget build() {
    final surface = Center(
      child: AspectRatio(
        aspectRatio: dimensions.width / dimensions.height,
        child: layered
            ? buildDesktopHdrSurface(id)
            : switch (defaultTargetPlatform) {
                TargetPlatform.android => buildAndroidDecoderSurface(
                  id,
                  layered: androidUnderlay,
                ),
                TargetPlatform.iOS => UiKitView(
                  key: ValueKey(id),
                  viewType: 'bilisail/hdr_video',
                  creationParams: id,
                  creationParamsCodec: const StandardMessageCodec(),
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                ),
                TargetPlatform.macOS => AppKitView(
                  key: ValueKey(id),
                  viewType: 'bilisail/hdr_video',
                  creationParams: id,
                  creationParamsCodec: const StandardMessageCodec(),
                  hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                ),
                _ => buildDesktopHdrSurface(id),
              },
      ),
    );
    // Match the texture viewport. Only the fitted picture clears the canvas
    // for the native layer. The letterbox must not expose the page behind it.
    return layered
        ? ColoredBox(color: const Color(0xff000000), child: surface)
        : surface;
  }
}

final class _HdrCancelled implements Exception {
  const _HdrCancelled();
}

Widget buildAndroidDecoderSurface(int id, {bool layered = false}) => layered
    ? AndroidLayeredVideo.viewport(id)
    : PlatformViewLink(
        key: ValueKey(id),
        viewType: 'bilisail/hdr_video',
        surfaceFactory: (_, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
        ),
        onCreatePlatformView: (params) {
          final controller = PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: 'bilisail/hdr_video',
            layoutDirection: TextDirection.ltr,
            creationParams: id,
            creationParamsCodec: const StandardMessageCodec(),
          )..addOnPlatformViewCreatedListener(params.onPlatformViewCreated);
          unawaited(controller.create());
          return controller;
        },
      );

Widget buildDesktopHdrSurface(int id) =>
    _DesktopHdrSurface(key: ValueKey(id), target: id);

final class _DesktopHdrSurface extends LeafRenderObjectWidget {
  const _DesktopHdrSurface({super.key, required this.target});
  final int target;
  @override
  RenderBox createRenderObject(BuildContext context) => _DesktopHdrBox(
    target,
    View.of(context).devicePixelRatio,
    View.of(context).viewId,
  );
  @override
  void updateRenderObject(BuildContext context, _DesktopHdrBox renderObject) {
    renderObject.dpr = View.of(context).devicePixelRatio;
    renderObject.viewId = View.of(context).viewId;
    renderObject.markNeedsPaint();
  }
}

final class _DesktopHdrBox extends RenderBox {
  _DesktopHdrBox(this.target, this.dpr, this.viewId);
  static int _nextOwner = 0;
  final int placementId = ++_nextOwner;
  final int target;
  double dpr;
  int viewId;
  Rect? _placed, _pending;
  Timer? _retry;
  int _attempt = 0;
  int revision = 0;
  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    final current = ++revision;
    void afterFrame(Duration _) {
      if (!attached || revision != current) return;
      if (hasSize) _place();
      // A retained layer can move during scroll or zoom without repainting
      // this box. Observe rendered frames without requesting additional ones.
      WidgetsBinding.instance.addPostFrameCallback(afterFrame);
    }

    WidgetsBinding.instance.addPostFrameCallback(afterFrame);
  }

  @override
  void performLayout() => size = constraints.biggest;
  @override
  void paint(PaintingContext context, Offset offset) {
    _place();
    context.canvas.drawRect(
      offset & size,
      Paint()..blendMode = BlendMode.clear,
    );
  }

  void _place() {
    final box = MatrixUtils.transformRect(
      getTransformTo(null),
      Offset.zero & size,
    );
    if (!box.isFinite || box.isEmpty) return;
    final rect = Rect.fromLTRB(
      (box.left * dpr).roundToDouble(),
      (box.top * dpr).roundToDouble(),
      (box.right * dpr).roundToDouble(),
      (box.bottom * dpr).roundToDouble(),
    );
    if (_placed == rect || _pending == rect) return;
    _retry?.cancel();
    _placed = null;
    _pending = rect;
    unawaited(_submit(rect, ++_attempt));
  }

  Future<void> _submit(Rect rect, int attempt, {int retries = 0}) async {
    bool accepted;
    try {
      final result = await _channel
          .invokeMethod<bool>('place', {
            'id': target,
            'owner': placementId,
            'view': viewId,
            'x': rect.left.toInt(),
            'y': rect.top.toInt(),
            'width': rect.width.toInt(),
            'height': rect.height.toInt(),
          })
          .timeout(const Duration(seconds: 2));
      // Wayland acknowledges placement with an empty reply and reports
      // presentation separately. DirectComposition returns Commit's result.
      accepted = result ?? !Platform.isWindows;
    } on PlatformException {
      accepted = false;
    } on TimeoutException {
      accepted = false;
    } on MissingPluginException {
      return;
    }
    if (!attached || attempt != _attempt) return;
    if (accepted) {
      _placed = rect;
      _pending = null;
    } else if (retries < 2) {
      // A paused video need not produce another frame. A move or detach
      // invalidates both the pending timer and any late channel response.
      _retry = Timer(Duration(milliseconds: 100 << retries), () {
        unawaited(_submit(rect, attempt, retries: retries + 1));
      });
    }
  }

  @override
  void detach() {
    _retry?.cancel();
    _attempt++;
    _placed = _pending = null;
    revision++;
    unawaited(
      _channel.invokeMethod<void>('hide', {'id': target, 'owner': placementId}),
    );
    super.detach();
  }
}
