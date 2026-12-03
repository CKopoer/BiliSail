import 'dart:math' as math;
import 'dart:typed_data';

/// The seek span for one full player width, following Bilibili Android 9.22.0.
Duration pictureSwipeSeekSpan(Duration duration) {
  if (duration <= Duration.zero) return Duration.zero;

  // Match Android's float arithmetic and whole-second truncation, including
  // values that round up to a whole second before the final conversion.
  final float32 = Float32List(1);
  double asFloat(double value) {
    float32[0] = value;
    return float32[0];
  }

  final seconds = asFloat(asFloat(duration.inMilliseconds.toDouble()) / 1000);
  if (seconds < 60) return Duration(seconds: seconds.toInt());

  final double span;
  if (seconds < 2700) {
    final offset = asFloat(seconds - 1380);
    final ratio = asFloat(offset / (offset < 0 ? 209 : 295));
    final squared = asFloat(ratio * ratio);
    span = offset < 0 ? 100 - squared : 100 + squared;
  } else {
    final ratio = asFloat(asFloat(seconds - 2700) / 1000);
    span = 120 + asFloat(177 * asFloat(math.atan(ratio)));
  }
  return Duration(seconds: asFloat(span).toInt());
}
