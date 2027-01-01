import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// Clears exactly the pixels occupied by a video plane behind Flutter.
/// An ancestor can move or scale a retained picture without repainting it.
/// Resolve both rectangles together when the final transform is available.
final class NativeVideoAperture extends PictureLayer {
  NativeVideoAperture(
    this.video,
    Offset offset,
    this.onBounds, {
    this.pixelStep = 1,
  }) : super(offset & video.size);

  final RenderBox video;
  final ValueChanged<Rect?> onBounds;
  final double pixelStep;
  Rect? _recorded;

  Rect? _pixelBounds(Matrix4 transform) {
    final box = MatrixUtils.transformRect(transform, Offset.zero & video.size);
    if (!box.isFinite || box.isEmpty) return null;
    double snap(double edge) => (edge / pixelStep).roundToDouble() * pixelStep;
    final pixels = Rect.fromLTRB(
      snap(box.left),
      snap(box.top),
      snap(box.right),
      snap(box.bottom),
    );
    return pixels.isEmpty ? null : pixels;
  }

  Rect _localBounds(Matrix4 transform, Rect pixels) {
    // Strip the scale from this temporary matrix to recognize ordinary
    // translation and zoom. Never clear the bounding box of a rotated picture.
    final sx = transform[0];
    final sy = transform[5];
    final origin = MatrixUtils.getAsTranslation(
      transform
        ..[0] = 1
        ..[5] = 1,
    );
    if (origin == null || sx <= 0 || sy <= 0) return canvasBounds;
    return Rect.fromLTRB(
      (pixels.left - origin.dx) / sx,
      (pixels.top - origin.dy) / sy,
      (pixels.right - origin.dx) / sx,
      (pixels.bottom - origin.dy) / sy,
    ).shift(canvasBounds.topLeft);
  }

  @override
  void updateSubtreeNeedsAddToScene() {
    Rect? pixels;
    var aperture = Rect.zero;
    if (video.attached && video.hasSize) {
      // A null target would omit the RenderView's device pixel ratio.
      final transform = video.getTransformTo(video.owner?.rootNode);
      pixels = _pixelBounds(transform);
      if (pixels != null) aperture = _localBounds(transform, pixels);
    }
    if (aperture != _recorded) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      if (!aperture.isEmpty) {
        canvas.drawRect(
          aperture,
          Paint()
            ..isAntiAlias = false
            ..blendMode = BlendMode.clear,
        );
      }
      picture = recorder.endRecording();
      _recorded = aperture;
    }
    onBounds(pixels);
    super.updateSubtreeNeedsAddToScene();
  }
}
