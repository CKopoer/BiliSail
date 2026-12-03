import 'package:bilisail/features/playback/domain/picture_swipe_seek_span.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cases = [
    (Duration(seconds: -1), 0),
    (Duration.zero, 0),
    (Duration(milliseconds: 999), 0),
    (Duration(seconds: 1), 1),
    (Duration(seconds: 30, milliseconds: 650), 30),
    (Duration(seconds: 59, milliseconds: 999), 59),
    (Duration(minutes: 1), 60),
    (Duration(minutes: 1, milliseconds: 1), 60),
    (Duration(minutes: 2), 63),
    (Duration(minutes: 3), 67),
    (Duration(minutes: 10), 86),
    (Duration(minutes: 22, seconds: 59), 99),
    (Duration(minutes: 22, seconds: 59, milliseconds: 999), 100),
    (Duration(minutes: 23), 100),
    (Duration(minutes: 23, milliseconds: 1), 100),
    (Duration(minutes: 30), 102),
    (Duration(minutes: 44, seconds: 59, milliseconds: 999), 120),
    (Duration(minutes: 45), 120),
    (Duration(minutes: 45, milliseconds: 1), 120),
    (Duration(hours: 1), 249),
    (Duration(hours: 2), 359),
    (Duration(hours: 10), 392),
  ];

  for (final (duration, seconds) in cases) {
    test('a full-width swipe on a $duration video seeks $seconds seconds', () {
      expect(pictureSwipeSeekSpan(duration), Duration(seconds: seconds));
    });
  }
}
