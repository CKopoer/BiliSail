import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // In the test font each glyph is 24 pixels wide. A five-glyph comment
  // travels (600 + 120) / 8 = 90 logical pixels per second.
  const first = DanmakuEvent(id: 'a', at: Duration(seconds: 10), text: 'first');
  const close = DanmakuEvent(
    id: 'b',
    at: Duration(milliseconds: 10100),
    text: 'other',
  );
  const spaced = DanmakuEvent(
    id: 'c',
    at: Duration(seconds: 12),
    text: 'third',
  );

  DanmakuController controller({double height = 200, int batch = 32}) {
    final result = DanmakuController(
      monotonicNow: () => Duration.zero,
      maxAdmissionsPerFrame: batch,
    );
    addTearDown(result.dispose);
    return result..setViewport(width: 600, height: height);
  }

  for (final batch in [32, 1]) {
    test('paused seek separates overlapping history with batch $batch', () {
      final vod = controller(batch: batch)
        ..replaceEvents(const [first, close])
        ..seekConfirmed(const Duration(seconds: 14));
      if (batch == 1) expect(vod.frame().single.event.id, 'a');
      final frame = vod.frame();
      expect(frame, hasLength(2));
      expect(frame.first.x, closeTo(240, .001));
      expect(frame.last.x, closeTo(249, .001));
      expect(frame.last.y, isNot(frame.first.y));
    });
  }

  test('one lane keeps safe history and rejects gaps under eight pixels', () {
    final vod = controller(height: 40)
      ..replaceEvents(const [
        first,
        close,
        // 1.4 seconds of separation leaves just 6 pixels between the texts.
        DanmakuEvent(
          id: 'gap',
          at: Duration(milliseconds: 11400),
          text: 'small',
        ),
        spaced,
      ])
      ..seekConfirmed(const Duration(seconds: 14));
    expect(vod.frame().map((p) => p.event.id), ['a', 'c']);
    expect(vod.dropped, 2);
  });

  test('seek separates a faster follower before it catches up', () {
    final vod = controller()
      ..replaceEvents(const [
        DanmakuEvent(id: 'short', at: Duration(seconds: 10), text: 'AB'),
        DanmakuEvent(
          id: 'long',
          at: Duration(milliseconds: 11800),
          text: 'abcdefghij',
        ),
      ])
      ..seekConfirmed(const Duration(seconds: 13));
    final frame = vod.frame();
    expect(frame, hasLength(2));
    // The 69-pixel gap will close at 24 pixels/s before the leader exits.
    expect(frame.last.x - (frame.first.x + 48), closeTo(69, .001));
    expect(frame.last.y, isNot(frame.first.y));
  });

  test('seek uses animation time for lane spacing at double speed', () {
    final vod = controller()
      ..sync(
        confirmedPosition: Duration.zero,
        playing: false,
        buffering: false,
        seeking: false,
        rate: 2,
      )
      ..replaceEvents(const [first, spaced])
      ..seekConfirmed(const Duration(seconds: 18));
    final frame = vod.frame();
    expect(frame, hasLength(2));
    expect(frame.last.x - frame.first.x, closeTo(90, .001));
    expect(frame.last.y, isNot(frame.first.y));
  });

  test('late history can safely lead an already active comment', () {
    final vod = controller(height: 40)
      ..replaceEvents(const [spaced])
      ..seekConfirmed(const Duration(milliseconds: 12500));
    final active = vod.frame().single;
    vod.replaceEvents(const [first, spaced]);
    final frame = vod.frame();
    expect(frame, hasLength(2));
    expect(frame.first.x, active.x);
    expect(frame.last.event.id, 'a');
    expect(frame.last.y, active.y);
    expect(frame.first.x - frame.last.x, closeTo(180, .001));
  });
}
