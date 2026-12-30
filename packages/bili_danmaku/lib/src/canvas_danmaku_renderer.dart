import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:canvas_danmaku/base_danmaku_painter.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart' as upstream;
import 'package:flutter/painting.dart';

/// Adapts the upstream batching/compositing pipeline to externally timed items.
///
/// The scheduler owns positions and the bounded text cache owns images. Using
/// DanmakuScreen here would introduce a second animation clock and lose paused
/// seek reconstruction. No upstream controller, ticker or image owner is added.
final class CanvasDanmakuRenderer {
  final _items = <_PositionedImage>[];
  final _pool = <_PositionedImage>[];
  static final _content = upstream.DanmakuContentItem<void>('');
  late final _painter = _PositionedDanmakuPainter(_items);
  Canvas? _canvas;
  double _pixelRatio = 1;
  int _used = 0;

  bool _batch = false;
  bool _canPack = false;
  final _pages = Map<ui.Image, _Page>.identity();
  int _budget = 0;
  int _atlasBytes = 0;
  int get atlasBytes => _atlasBytes;

  // Original text rasters have priority. Atlas pages only use spare capacity.
  void limitAtlasBytes(int available) {
    _budget = available;
    while (atlasBytes > available) {
      forget(_pages.keys.first);
    }
  }

  void forget(ui.Image image) {
    final page = _pages[image];
    if (page == null) return;
    for (final source in page.rows.keys) {
      _pages.remove(source);
    }
    _atlasBytes -= page.bytes;
    page.image.dispose();
  }

  void beginFrame(Canvas canvas, double pixelRatio, {bool batch = false}) {
    assert(_canvas == null);
    _batch = batch;
    // Bound extra image creation after a seek or a large burst of arrivals.
    _canPack = batch;
    _canvas = canvas;
    _pixelRatio = pixelRatio;
    _used = 0;
  }

  void paintImage({
    required Canvas canvas,
    required upstream.DanmakuItem<void> image,
    required Offset offset,
    required double pixelRatio,
  }) {
    // A standalone text paint (e.g. diagnostics) uses the same compositor.
    if (_canvas == null) {
      BaseDanmakuPainter.paintImg(canvas, image, offset.dx, offset.dy);
      return;
    }
    assert(identical(_canvas, canvas) && _pixelRatio == pixelRatio);
    if (_used == _pool.length) {
      _pool.add(
        _PositionedImage(
          upstream.DanmakuItem<void>(content: _content, width: 0, height: 0),
        ),
      );
    }
    final positioned = _pool[_used++]
      ..x = offset.dx
      ..y = offset.dy;
    positioned.item
      ..image = image.image
      ..width = image.width
      ..height = image.height;
    _items.add(positioned);
  }

  /// Flush before direct-text fallbacks to preserve mixed-mode arrival order.
  void flush() {
    final canvas = _canvas;
    if (canvas == null || _items.isEmpty) return;
    if (_batch) {
      _drawPages(canvas);
    } else {
      _painter.paint(canvas, Size.zero);
    }
    for (final item in _items) {
      // Images are borrowed; only DanmakuTextLayouts disposes them.
      item.item.image = null;
    }
    _items.clear();
  }

  // Pack consecutive arrivals once. As the oldest comments leave the screen,
  // the remaining sprites keep their page and their original draw order.
  void _drawPages(Canvas canvas) {
    for (var i = 0; i < _items.length;) {
      final first = _items[i];
      var page = _pages[first.item.image];
      if (page == null &&
          _canPack &&
          _budget > atlasBytes &&
          _items.length - i >= _Page.count) {
        page = _Page.pack(_items, i, _pages, _budget - atlasBytes);
        if (page != null) {
          _canPack = false;
          _atlasBytes += page.bytes;
          for (final source in page.rows.keys) {
            _pages[source] = page;
          }
        }
      }
      if (page == null) {
        BaseDanmakuPainter.paintImg(canvas, first.item, first.x, first.y);
        i++;
      } else {
        i += page.draw(canvas, _items, i, _pixelRatio);
      }
    }
  }

  void endFrame() {
    try {
      flush();
    } finally {
      _canvas = null;
      for (final item in _items) {
        item.item.image = null;
      }
      _items.clear();
    }
  }
}

final class _Page {
  _Page(this.image, this.rows, this.bytes);

  static const count = 16;
  static final _copy = Paint()..filterQuality = FilterQuality.none;
  static final _paint = Paint();
  final ui.Image image;
  final Map<ui.Image, Rect> rows;
  final int bytes;
  final _transforms = Float32List(count * 4);
  final _rects = Float32List(count * 4);

  static _Page? pack(
    List<_PositionedImage> items,
    int start,
    Map<ui.Image, _Page> pages,
    int available,
  ) {
    var width = 0, height = 0;
    for (var i = start; i < start + count; i++) {
      final source = items[i].item.image!;
      if (pages.containsKey(source)) return null;
      if (source.width + 2 > width) width = source.width + 2;
      height += source.height + 2;
      if (height > 4096 || width > 4096 || width * height * 4 > available) {
        return null;
      }
    }
    final rows = Map<ui.Image, Rect>.identity();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // Integer copies and transparent one-pixel gutters isolate neighbors when
    // the compositor samples a moving sprite at fractional coordinates.
    var y = 1.0;
    for (var i = start; i < start + count; i++) {
      final source = items[i].item.image!;
      canvas.drawImage(source, Offset(1, y), _copy);
      rows[source] = Rect.fromLTWH(
        1,
        y,
        source.width.toDouble(),
        source.height.toDouble(),
      );
      y += source.height + 2;
    }
    final picture = recorder.endRecording();
    try {
      return _Page(
        picture.toImageSync(width, height),
        rows,
        width * height * 4,
      );
    } finally {
      picture.dispose();
    }
  }

  int draw(
    Canvas canvas,
    List<_PositionedImage> items,
    int start,
    double ratio,
  ) {
    var n = 0;
    while (n < count && start + n < items.length) {
      final slot = items[start + n];
      final rect = rows[slot.item.image];
      if (rect == null) break;
      final index = n * 4;
      // Match BaseDanmakuPainter.paintImg's unscaled width check.
      _transforms[index] = rect.width == slot.item.width.ceil() ? 1 : 1 / ratio;
      _transforms[index + 2] = slot.x;
      _transforms[index + 3] = slot.y;
      _rects[index] = rect.left;
      _rects[index + 1] = rect.top;
      _rects[index + 2] = rect.right;
      _rects[index + 3] = rect.bottom;
      n++;
    }
    canvas.drawRawAtlas(
      image,
      n == count ? _transforms : Float32List.sublistView(_transforms, 0, n * 4),
      n == count ? _rects : Float32List.sublistView(_rects, 0, n * 4),
      null,
      null,
      null,
      _paint,
    );
    return n;
  }
}

final class _PositionedImage {
  _PositionedImage(this.item);
  final upstream.DanmakuItem<void> item;
  double x = 0, y = 0;
}

/// Uses PiliPlus's upstream image sampling with externally prepared positions.
/// Its painter base exposes sampling, but batching lives in its final scrolling
/// painter, so this adapter groups the same draws without advancing that clock.
final class _PositionedDanmakuPainter extends BaseDanmakuPainter {
  _PositionedDanmakuPainter(this.items)
    : super(
        length: 0,
        fontSize: 24,
        fontWeight: 3,
        strokeWidth: 0,
        running: false,
        tick: 0,
      );

  final List<_PositionedImage> items;

  @override
  void paint(Canvas canvas, Size size) {
    final recorder = items.length > batchThreshold
        ? ui.PictureRecorder()
        : null;
    final target = recorder == null ? canvas : Canvas(recorder);
    for (final positioned in items) {
      BaseDanmakuPainter.paintImg(
        target,
        positioned.item,
        positioned.x,
        positioned.y,
      );
    }
    if (recorder != null) {
      final picture = recorder.endRecording();
      canvas.drawPicture(picture);
      picture.dispose();
    }
  }
}
