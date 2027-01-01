import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps an already visible field's caret reveal requests inside the field.
/// The text can still scroll without moving an enclosing viewport.
final class TextFieldScrollBoundary extends SingleChildRenderObjectWidget {
  const TextFieldScrollBoundary({super.key, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderTextFieldScrollBoundary();
}

final class _RenderTextFieldScrollBoundary extends RenderProxyBox {
  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {}
}
