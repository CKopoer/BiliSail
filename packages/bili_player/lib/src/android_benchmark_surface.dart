import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'native_hdr_output.dart';
import 'player_contract.dart';

/// One fixed-size SDR fixture, one producer. Only the Android test package
/// registers this channel. No public setting or production fallback uses it.
final class AndroidBenchmarkSurface {
  AndroidBenchmarkSurface(this.size);

  static const channel = MethodChannel('dev.bilisail/surface_benchmark');
  final VideoDimensions size;
  final _reference = ValueNotifier<int?>(null);
  Future<int?>? _creation;
  bool _released = false;
  bool _layered = false;

  Future<void> bind(Future<void> Function(String, String) write) async {
    if (_released || _creation != null) throw StateError('Surface reused');
    final creating = channel
        .invokeMapMethod<String, Object?>('create', {
          'width': size.width,
          'height': size.height,
        })
        .then((result) {
          _layered = result?['layered'] == true;
          return result?['id'] as int?;
        });
    // Binding reports allocation errors. Cleanup only owns a successful
    // reference, including one that arrives after cancellation.
    _creation = creating.onError<Object>((_, _) => null);
    final id = await creating;
    if (_released || id == null || id == 0 || id == -1) {
      throw StateError('Invalid decoder surface');
    }
    _reference.value = id;
    // Disable the VO until wid is valid. media_kit starts with vid=no
    // when no Flutter VideoController is attached.
    for (final entry in {
      'vo': 'null',
      'force-window': 'no',
      'hwdec': 'mediacodec',
      'android-surface-size': '${size.width}x${size.height}',
      'wid': '$id',
    }.entries) {
      if (_released) return;
      await write(entry.key, entry.value);
    }
    if (!_released) await write('vo', 'mediacodec_embed');
    if (!_released) await write('vid', 'auto');
  }

  Future<void> waitForBuffer() async {
    final id = _reference.value;
    if (id == null) throw StateError('Decoder surface not bound');
    for (var attempt = 0; attempt < 100 && !_released; attempt++) {
      if (await channel.invokeMethod<bool>('frame', id) == true && !_released) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    throw StateError('No buffer on the attached benchmark surface');
  }

  Widget build() => ValueListenableBuilder<int?>(
    valueListenable: _reference,
    builder: (_, id, _) => id == null
        ? const SizedBox.shrink()
        : Center(
            child: AspectRatio(
              aspectRatio: size.width / size.height,
              child: _layered
                  ? _UnderlayViewport(reference: id)
                  : buildAndroidDecoderSurface(id),
            ),
          ),
  );

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      final id = await _creation;
      if (id != null) await channel.invokeMethod<void>('release', id);
    } finally {
      _reference.dispose();
    }
  }
}

/// The real player paints black behind its picture. Clear just the picture
/// before Flutter paints the danmaku, subtitles and controls on top.
final class _UnderlayViewport extends StatelessWidget {
  const _UnderlayViewport({required this.reference});

  final int reference;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = View.of(context).devicePixelRatio;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!context.mounted) return;
        final box = context.findRenderObject();
        if (box is! RenderBox ||
            !box.attached ||
            !box.hasSize ||
            box.size.isEmpty) {
          return;
        }
        final origin = box.localToGlobal(Offset.zero) * scale;
        final end =
            box.localToGlobal(box.size.bottomRight(Offset.zero)) * scale;
        await AndroidBenchmarkSurface.channel.invokeMethod<void>('place', {
          'id': reference,
          'left': origin.dx.round(),
          'top': origin.dy.round(),
          'width': end.dx.round() - origin.dx.round(),
          'height': end.dy.round() - origin.dy.round(),
        });
      });
      return const CustomPaint(painter: _ClearVideoRect());
    },
  );
}

final class _ClearVideoRect extends CustomPainter {
  const _ClearVideoRect();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..blendMode = BlendMode.clear);
  }

  @override
  bool shouldRepaint(_ClearVideoRect oldDelegate) => false;
}
