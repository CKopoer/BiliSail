import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'player_contract.dart';

/// The player owns the producer. Inline, fullscreen and mini-player widgets
/// only lease its placement, never the codec or the native Surface itself.
final class AndroidLayeredVideo {
  static const channel = MethodChannel('bilisail/hdr_video');
  final dimensions = ValueNotifier<VideoDimensions?>(null);
  int? _id;
  bool _closed = false;

  // Borrow an existing HDR/Media3 output. Its producer remains responsible
  // for decoder setup, capture policy and disposal.
  static Future<bool> requestUnderlay(int id) async {
    try {
      return await channel
              .invokeMethod<bool>('enableUnderlay', id)
              .timeout(
                const Duration(milliseconds: 500),
                onTimeout: () => false,
              ) ==
          true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static Widget viewport(int id) => _Viewport(key: ValueKey(id), id: id);

  // Read the same presented buffer as the direct decoder. Some older
  // Android hosts can display a Vulkan layer but cannot read it in sRGB.
  static Future<Uint8List?> captureRenderedHdr(
    int id,
    VideoDimensions size,
  ) async {
    try {
      return await channel.invokeMethod<Uint8List>('captureRenderedHdr', {
        'id': id,
        'width': size.width,
        'height': size.height,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> bind(
    Future<void> Function(String, String) write,
    String mime, {
    bool hdr = false,
  }) async {
    final int? id;
    try {
      id = await channel.invokeMethod<int>(
        hdr ? 'createDirectHdr' : 'createDirect',
        mime,
      );
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
    if (id == null || id == 0 || id == -1) return false;
    if (_closed) {
      await channel.invokeMethod<void>('release', id);
      return false;
    }
    _id = id;
    for (final (key, value) in [
      ('vo', 'null'),
      ('force-window', 'no'),
      ('hwdec', 'mediacodec'),
      ('wid', '$id'),
      ('vo', 'mediacodec_embed'),
      ('vid', 'auto'),
    ]) {
      if (_closed) return false;
      await write(key, value);
    }
    return !_closed;
  }

  Future<Uint8List?> capture(int width, int height) async {
    final id = _id;
    if (id == null) return null;
    final bytes = await channel.invokeMethod<Uint8List>('captureDirect', {
      'id': id,
      'width': width,
      'height': height,
    });
    return _closed ? null : bytes;
  }

  Future<void> waitForBuffer() async {
    // Only at startup. A background session may have no mounted viewport.
    for (var i = 0; i < 50 && !_closed; i++) {
      if (await capture(2, 2) != null) return;
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    throw StateError('MediaCodec did not produce a video buffer');
  }

  Widget build() => ValueListenableBuilder<VideoDimensions?>(
    valueListenable: dimensions,
    builder: (_, size, _) {
      final id = _id;
      if (id == null || size == null) return const SizedBox.shrink();
      return ColoredBox(
        color: const Color(0xff000000),
        child: Center(
          child: AspectRatio(
            aspectRatio: size.width / size.height,
            child: viewport(id),
          ),
        ),
      );
    },
  );

  Future<void> release() async {
    if (_closed) return;
    _closed = true;
    dimensions.dispose();
    final id = _id;
    _id = null;
    if (id != null) await channel.invokeMethod<void>('release', id);
  }
}

final class _Viewport extends LeafRenderObjectWidget {
  const _Viewport({super.key, required this.id});
  final int id;
  @override
  RenderBox createRenderObject(BuildContext context) => _VideoBox(id);
}

final class _VideoBox extends RenderBox {
  _VideoBox(this.id);
  final int id;
  static int _nextOwner = 0;
  final int _token = ++_nextOwner;
  Rect? _last;
  bool _scheduled = false;
  VoidCallback? _unregister;

  @override
  bool get isRepaintBoundary => true;
  @override
  bool get sizedByParent => true;
  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void paint(PaintingContext context, Offset offset) {
    // Ancestor clips constrain the aperture. Flutter paints controls above it.
    context.canvas.drawRect(
      offset & size,
      Paint()..blendMode = BlendMode.clear,
    );
    _unregister ??= layer?.addCompositionCallback(_composited);
  }

  void _composited(Layer current) {
    // A retained layer can move without paint, or detach and reattach in the
    // same frame. Only forward the final bounds when a physical edge changes.
    if (_scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (!attached || !current.attached || !hasSize || size.isEmpty) {
        _place(null);
        return;
      }
      // Target the RenderView explicitly. A null target omits its DPR.
      final rect = MatrixUtils.transformRect(
        getTransformTo(owner?.rootNode),
        Offset.zero & size,
      );
      if (!rect.isFinite || rect.isEmpty) {
        _place(null);
        return;
      }
      final pixels = Rect.fromLTRB(
        rect.left.roundToDouble(),
        rect.top.roundToDouble(),
        rect.right.roundToDouble(),
        rect.bottom.roundToDouble(),
      );
      _place(pixels.isEmpty ? null : pixels);
    });
  }

  void _place(Rect? rect) {
    if (rect == _last) return;
    _last = rect;
    unawaited(
      AndroidLayeredVideo.channel.invokeMethod<void>('placeDirect', {
        'id': id,
        'owner': _token,
        if (rect != null)
          'bounds': [
            rect.left.toInt(),
            rect.top.toInt(),
            rect.right.toInt(),
            rect.bottom.toInt(),
          ],
      }),
    );
  }

  @override
  void dispose() {
    _unregister?.call();
    _place(null);
    super.dispose();
  }
}
