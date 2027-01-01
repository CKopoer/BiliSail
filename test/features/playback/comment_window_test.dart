import 'package:bilisail/features/playback/domain/comment_window.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:flutter_test/flutter_test.dart';

TimedComment _comment(String id, int milliseconds) => TimedComment(
  id: id,
  position: Duration(milliseconds: milliseconds),
  text: id,
  mode: 1,
  color: 0xffffff,
  fontSize: 24,
);

void main() {
  test('dense stable order preserves microseconds and caller ownership', () {
    for (final span in [511, 65537, 359999999, 3600000001]) {
      final wire = [
        for (var i = 0; i < 4096; i++)
          TimedComment(
            id: '$i',
            position: Duration(
              microseconds: -123456789 + (i ~/ 2 * 79192193) % span,
            ),
            text: 'same',
            mode: 1,
            color: 0xffffff,
            fontSize: 24,
          ),
      ];
      final original = wire.toList();
      final expected = wire.toList()
        ..sort((a, b) {
          final order = a.position.compareTo(b.position);
          return order != 0
              ? order
              : int.parse(a.id).compareTo(int.parse(b.id));
        });
      final segments = [CommentSegment(wire), CommentSegment.fromEvents(wire)];
      expect(wire, orderedEquals(original));
      wire.clear();
      for (final segment in segments) {
        expect(
          segment.between(expected.first.position, expected.last.position),
          orderedEquals(expected),
        );
      }
    }
  });

  for (final sorted in [true, false]) {
    test(
      'worker index owns its input and keeps stable ties, sorted=$sorted',
      () {
        final early = _comment('early', 50);
        final first = _comment('first', 100);
        final second = _comment('second', 100);
        final end = _comment('end', 150);
        final wire = sorted
            ? [early, first, second, end]
            : [first, end, second, early];
        final segment = CommentSegment.fromEvents(wire);
        wire.clear();
        expect(
          segment.between(Duration.zero, const Duration(milliseconds: 150)),
          [early, first, second, end],
        );
        expect(
          segment.between(
            const Duration(milliseconds: 100),
            const Duration(milliseconds: 150),
            includeEnd: false,
          ),
          [first, second],
        );
      },
    );
  }

  test(
    'binary slices merge inclusive boundaries and preserve equal-time order',
    () {
      final segments = [
        CommentSegment([
          _comment('after', 301),
          _comment('a', 100),
          _comment('b', 100),
        ]),
        CommentSegment([
          _comment('c', 100),
          _comment('end', 300),
          _comment('before', 99),
        ]),
        CommentSegment([_comment('middle', 200)]),
      ];
      expect(
        mergeCommentWindow(
          segments,
          const Duration(milliseconds: 100),
          const Duration(milliseconds: 300),
        ).map((comment) => comment.id),
        ['a', 'b', 'c', 'middle', 'end'],
      );
      expect(
        mergeCommentWindow(
          segments,
          const Duration(seconds: 1),
          const Duration(seconds: 2),
        ),
        isEmpty,
      );
    },
  );

  test('consecutive half-open slices cover a dense segment exactly once', () {
    final segment = CommentSegment([
      for (var i = 0; i <= 12000; i++) _comment('$i', i),
    ]);
    final ids = [
      for (var second = 0; second <= 12; second += 2)
        ...mergeCommentWindow(
          [segment],
          Duration(seconds: second),
          Duration(seconds: second + 2),
          includeEnd: false,
        ).map((comment) => comment.id),
    ];
    expect(ids, [for (var i = 0; i <= 12000; i++) '$i']);
  });

  test('three dense segments retain the complete authoritative window', () {
    final segments = [
      for (var segment = 0; segment < 3; segment++)
        CommentSegment([
          for (var i = 5999; i >= 0; i--) _comment('$segment:$i', i * 10),
        ]),
    ];
    final window = mergeCommentWindow(
      segments,
      const Duration(seconds: 10),
      const Duration(seconds: 20),
    ).toList();
    expect(window, hasLength(3003));
    expect(window.first.position, const Duration(seconds: 10));
    expect(window.last.position, const Duration(seconds: 20));
    for (var i = 1; i < window.length; i++) {
      expect(window[i].position, greaterThanOrEqualTo(window[i - 1].position));
    }
  });
}
