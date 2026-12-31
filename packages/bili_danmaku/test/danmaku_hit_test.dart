import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('pointer queries never admit, shape, reindex or move a dense frame', () {
    var now = Duration.zero;
    final c =
        DanmakuController(monotonicNow: () => now, maxAdmissionsPerFrame: 2)
          ..setViewport(width: 640, height: 360)
          ..replaceEvents([
            for (var i = 0; i < 100; i++)
              DanmakuEvent(
                id: '$i',
                text: 'hello',
                at: Duration.zero,
                mode: DanmakuMode.top,
              ),
          ], sorted: true)
          ..preparePaintLayers();
    addTearDown(c.dispose);
    final pending = c.pendingCount;
    final layouts = c.textLayoutBuildCount;
    final indexes = c.laneIndexBuildCount;
    now = const Duration(seconds: 2);
    for (var i = 0; i < 1000; i++) {
      expect(c.hitTest(const Offset(320, 6))?.id, '0');
    }
    expect(pending, greaterThan(0));
    expect(c.pendingCount, pending);
    expect(c.textLayoutBuildCount, layouts);
    expect(c.laneIndexBuildCount, indexes);
    expect(c.hitTest(const Offset(30, 6)), isNull);
    c.seekConfirmed(Duration.zero);
    expect(c.hitTest(const Offset(320, 6)), isNull);
  });

  test(
    'identical pixels update identity and stale geometry is not selectable',
    () {
      final c = DanmakuController(monotonicNow: () => Duration.zero)
        ..setViewport(width: 640, height: 360, bottomInset: 48)
        ..configure(area: 1, speed: 1, topInset: 12);
      addTearDown(c.dispose);
      void show(String id) => c
        ..replaceEvents([
          DanmakuEvent(
            id: id,
            at: Duration.zero,
            text: 'fixed',
            mode: DanmakuMode.top,
          ),
        ])
        ..preparePaintLayers();
      show('1');
      const point = Offset(320, 14);
      final first = c.hitTest(point);
      expect(first?.id, '1');
      expect(c.hitTest(const Offset(320, 10)), isNull);
      final revision = c.paintLayers.fixedRevision;
      show('2');
      expect(c.paintLayers.fixedRevision, revision);
      expect(c.hitTest(point)?.id, '2');
      expect(first?.id, '1');
      c.setViewport(width: 300, height: 220);
      expect(c.hitTest(point), isNull);
      c.replaceEvents(const []);
      expect(c.hitTest(const Offset(150, 14)), isNull);
    },
  );

  test(
    'fixed text wins overlaps, moving hit uses the last frame and live clears',
    () {
      var now = Duration.zero;
      final c =
          LiveDanmakuController(
              monotonicNow: () => now,
              fixedDuration: const Duration(seconds: 10),
              scrollDuration: const Duration(seconds: 8),
            )
            ..setViewport(width: 640, height: 360)
            ..add(const [
              LiveDanmakuEvent(id: 'a', text: 'scrolling words'),
              LiveDanmakuEvent(id: 'b', text: 'top', mode: DanmakuMode.top),
            ])
            ..preparePaintLayers();
      addTearDown(c.dispose);
      now = const Duration(seconds: 4);
      c.preparePaintLayers();
      expect(c.hitTest(const Offset(320, 6))?.id, 'b');
      expect(c.hitTest(const Offset(220, 6))?.id, 'a');
      now = const Duration(seconds: 7);
      expect(c.hitTest(const Offset(220, 6))?.id, 'a');
      c.clear();
      expect(c.hitTest(const Offset(320, 6)), isNull);
    },
  );
}
