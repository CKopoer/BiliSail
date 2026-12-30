import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps a centered, contain-fitted texture on the physical pixel grid.
/// Only the video moves. Its viewport, controls and overlays retain their layout.
final class PixelAlignedVideo extends SingleChildRenderObjectWidget {
  const PixelAlignedVideo({
    super.key,
    required this.textureSize,
    required super.child,
  });

  final ValueGetter<Size?> textureSize;

  @override
  RenderPixelAlignedVideo createRenderObject(BuildContext context) =>
      RenderPixelAlignedVideo(
        textureSize,
        MediaQuery.maybeDevicePixelRatioOf(context),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderPixelAlignedVideo renderObject,
  ) {
    renderObject
      ..textureSize = textureSize
      ..pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context);
  }
}

final class RenderPixelAlignedVideo extends RenderProxyBox {
  RenderPixelAlignedVideo(this.textureSize, this.pixelRatio);

  ValueGetter<Size?> textureSize;
  double? pixelRatio;

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final alignment = layer ??= _VideoAlignmentLayer(this);
    context.pushLayer(alignment, super.paint, offset);
  }

  Offset _pixelCorrection() {
    final view = owner?.rootNode;
    if (view is! RenderView || !hasSize || size.isEmpty) return Offset.zero;
    final texture = textureSize();
    if (texture == null ||
        !texture.isFinite ||
        texture.width <= 1 ||
        texture.height <= 1) {
      return Offset.zero;
    }
    // A contain fit fills at least one axis. Skip the ancestor walk for
    // ordinary scaled playback, including small preview cards.
    const tolerance = 1e-6;
    final ratio = pixelRatio ?? view.configuration.devicePixelRatio;
    if ((size.width * ratio - texture.width).abs() > tolerance &&
        (size.height * ratio - texture.height).abs() > tolerance) {
      return Offset.zero;
    }
    // Targeting the actual RenderView includes its DPR and any interface scale.
    final transform = getTransformTo(view);
    final sx = transform[0];
    final sy = transform[5];
    if (!sx.isFinite || !sy.isFinite || sx <= 0 || sy <= 0) return Offset.zero;
    // Strip scale to reject everything except forward scale and translation.
    final translation = MatrixUtils.getAsTranslation(
      transform
        ..[0] = 1
        ..[5] = 1,
    );
    if (translation == null || !translation.isFinite) return Offset.zero;
    final fitted = applyBoxFit(BoxFit.contain, texture, size).destination;
    if ((fitted.width * sx - texture.width).abs() > tolerance ||
        (fitted.height * sy - texture.height).abs() > tolerance) {
      return Offset.zero;
    }
    final x = translation.dx + (size.width - fitted.width) * sx / 2;
    final y = translation.dy + (size.height - fitted.height) * sy / 2;
    return Offset((x.roundToDouble() - x) / sx, (y.roundToDouble() - y) / sy);
  }
}

// An ancestor can move or zoom a retained video without repainting its child.
// Recheck at composition time. OffsetLayer retains the subtree if nothing moved.
final class _VideoAlignmentLayer extends OffsetLayer {
  _VideoAlignmentLayer(this.video);

  final RenderPixelAlignedVideo video;

  @override
  void updateSubtreeNeedsAddToScene() {
    offset = video._pixelCorrection();
    super.updateSubtreeNeedsAddToScene();
  }
}
