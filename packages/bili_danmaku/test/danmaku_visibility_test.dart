import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dense window replacement preserves visible progress until expiry', () {
    var now = Duration.zero;
    final controller = DanmakuController(monotonicNow: () => now);
    addTearDown(controller.dispose);
    controller.setViewport(width: 800, height: 400);
    const visible = DanmakuEvent(
      id: 'visible',
      at: Duration.zero,
      text: 'still scrolling',
    );
    controller.replaceEvents(const [visible]);
    void sync() => controller.sync(
      confirmedPosition: now,
      playing: true,
      buffering: false,
      seeking: false,
      rate: 1,
    );
    sync();
    controller.frame();
    for (var tick = 1; tick <= 8; tick++) {
      now = Duration(milliseconds: tick * 500);
      sync();
    }
    final halfway = controller.frame().single;
    expect(halfway.x, inExclusiveRange(0, 800));
    final dense = [
      visible,
      for (var i = 0; i < 600; i++)
        DanmakuEvent(
          id: 'burst-$i',
          at: const Duration(seconds: 3),
          text: 'burst $i',
        ),
    ];
    for (var refresh = 0; refresh < 3; refresh++) {
      controller.replaceEvents(dense);
      if (refresh == 0) expect(controller.pendingCount, 600);
      final frame = controller.frame();
      final retained = frame.where((p) => p.event.id == visible.id).toList();
      expect(retained, hasLength(1));
      expect(retained.single.x, halfway.x);
      expect(retained.single.y, halfway.y);
      expect(controller.visibleCount, lessThanOrEqualTo(120));
    }
    // Re-entering the pending window keeps the same active instance, not a
    // newly admitted copy with a reconstructed age.
    controller.replaceEvents(const [visible]);
    expect(controller.frame().single.x, halfway.x);
    for (var tick = 9; tick <= 16; tick++) {
      now = Duration(milliseconds: tick * 500);
      sync();
      controller.replaceEvents(dense);
      expect(
        controller.frame().where((p) => p.event.id == visible.id),
        tick < 16 ? hasLength(1) : isEmpty,
      );
    }
  });

  test(
    'time slices retain all future events and retire old IDs without replay',
    () {
      var now = Duration.zero;
      final vod = DanmakuController(monotonicNow: () => now)
        ..setViewport(width: 800, height: 450);
      addTearDown(vod.dispose);
      void sync() => vod.sync(
        confirmedPosition: now,
        playing: true,
        buffering: false,
        seeking: false,
        rate: 1,
      );
      DanmakuEvent event(int i) => DanmakuEvent(
        id: '$i',
        at: Duration(milliseconds: i * 5),
        text: 'test',
      );
      sync();
      vod.replaceEvents(List.generate(800, event), sorted: true);
      expect(vod.pendingCount, 800);
      expect(vod.dropped, 0);
      expect(vod.textLayoutBuildCount, 0);
      final first = vod.frame().single;
      vod.appendEvents([
        event(0),
        for (var i = 800; i <= 1000; i++) event(i),
      ], retainFrom: Duration.zero);
      expect(vod.pendingCount, 1000);
      expect(vod.frame().single.x, first.x);
      for (var i = 1; i <= 500; i++) {
        now = Duration(milliseconds: i * 10);
        sync();
        vod.frame();
      }
      expect(vod.pendingCount, 0);
      expect(
        vod.frame().last.event.at,
        greaterThan(const Duration(seconds: 4)),
      );
      final before = vod.frame().map((p) => p.event.id).toList();
      vod.appendEvents(const [], retainFrom: Duration.zero);
      expect(vod.frame().map((p) => p.event.id), before);
      vod.replaceEvents(List.generate(1001, event), sorted: true);
      expect(vod.pendingCount, 0);
      expect(vod.frame().map((p) => p.event.id), before);
      vod.seekConfirmed(const Duration(seconds: 15));
      vod.appendEvents(const [], retainFrom: const Duration(seconds: 7));
      expect(vod.retainedEventCount, 0);
      expect(vod.frame(), isEmpty);
    },
  );

  test(
    'expired items do not pin history while the surface is not painting',
    () {
      var now = Duration.zero;
      final vod = DanmakuController(monotonicNow: () => now)
        ..setViewport(width: 800, height: 450);
      addTearDown(vod.dispose);
      void sync() => vod.sync(
        confirmedPosition: now,
        playing: true,
        buffering: false,
        seeking: false,
        rate: 1,
      );
      sync();
      vod.replaceEvents(const [
        DanmakuEvent(id: 'first', at: Duration.zero, text: 'first'),
      ]);
      expect(vod.frame(), hasLength(1));
      vod.setViewport(width: 0, height: 0);
      for (var tick = 1; tick <= 40; tick++) {
        now = Duration(milliseconds: tick * 500);
        sync();
        vod.appendEvents([
          DanmakuEvent(id: '$tick', at: now, text: 'item'),
        ], retainFrom: now - vod.requiredHistory);
      }
      expect(vod.requiredHistory, vod.scrollDuration);
      expect(vod.retainedEventCount, 17);
      vod.setViewport(width: 800, height: 450);
      expect(
        vod.frame().map((item) => item.event.id),
        isNot(contains('first')),
      );
    },
  );

  test('a simultaneous burst cannot delay or consume later timestamps', () {
    var now = Duration.zero;
    final vod = DanmakuController(monotonicNow: () => now)
      ..setViewport(width: 800, height: 450);
    addTearDown(vod.dispose);
    final events = [
      for (var i = 0; i < 5900; i++)
        DanmakuEvent(id: '$i', at: Duration.zero, text: 'line $i'),
      const DanmakuEvent(
        id: 'later',
        at: Duration(milliseconds: 100),
        text: 'later',
        mode: DanmakuMode.top,
      ),
    ];
    vod.replaceEvents(events, sorted: true);
    expect(vod.pendingCount, 5901);
    for (var frame = 0; frame < 4; frame++) {
      final builds = vod.textLayoutBuildCount;
      vod.frame();
      expect(vod.textLayoutBuildCount - builds, lessThanOrEqualTo(32));
    }
    expect(vod.pendingCount, 1);
    expect(vod.dropped + vod.visibleCount, 5900);
    vod.replaceEvents(events, sorted: true);
    expect(vod.pendingCount, 1);
    now = const Duration(milliseconds: 100);
    vod.sync(
      confirmedPosition: now,
      playing: true,
      buffering: false,
      seeking: false,
      rate: 1,
    );
    expect(vod.frame().last.event.id, 'later');
    expect(vod.pendingCount, 0);
    vod.seekConfirmed(Duration.zero);
    expect(vod.pendingCount, 5901);
  });

  test(
    'authoritative removal and content changes still replace active items',
    () {
      final controller = DanmakuController(monotonicNow: () => Duration.zero);
      addTearDown(controller.dispose);
      controller.setViewport(width: 800, height: 400);
      const original = DanmakuEvent(id: 'same', at: Duration.zero, text: 'old');
      controller.replaceEvents(const [original]);
      expect(controller.frame().single.event.text, 'old');
      controller.replaceEvents(const [
        DanmakuEvent(id: 'same', at: Duration.zero, text: 'changed'),
      ]);
      expect(controller.frame().single.event.text, 'changed');
      controller.replaceEvents(const []);
      expect(controller.frame(), isEmpty);
    },
  );

  for (final mode in DanmakuMode.values) {
    test('larger ${mode.name} arrivals cannot evict occupied rows', () {
      var now = Duration.zero;
      final vod = DanmakuController(monotonicNow: () => now);
      final live = LiveDanmakuController(monotonicNow: () => now);
      addTearDown(vod.dispose);
      addTearDown(live.dispose);
      vod.setViewport(width: 800, height: 240);
      live.setViewport(width: 800, height: 240);
      live.configure(area: 1, speed: 1, maxPerSecond: 0);
      final events = [
        for (var i = 0; i < 8; i++)
          DanmakuEvent(
            id: 'small-$i',
            at: Duration.zero,
            text: 'small',
            mode: mode,
            fontSize: 12,
          ),
        DanmakuEvent(
          id: 'large',
          at: const Duration(seconds: 2),
          text: 'large',
          mode: mode,
          fontSize: 54,
        ),
        DanmakuEvent(
          id: 'later-large',
          at: const Duration(seconds: 9),
          text: 'large',
          mode: mode,
          fontSize: 54,
        ),
      ];
      vod.replaceEvents(events);
      live.add([
        for (final event in events.take(8))
          LiveDanmakuEvent(
            id: event.id,
            text: event.text,
            mode: mode,
            fontSize: event.fontSize,
          ),
      ]);
      void sync() => vod.sync(
        confirmedPosition: now,
        playing: true,
        buffering: false,
        seeking: false,
        rate: 1,
      );
      sync();
      expect(vod.frame(), hasLength(8));
      expect(live.frame(), hasLength(8));
      for (var tick = 1; tick <= 3; tick++) {
        now = Duration(milliseconds: tick * 500);
        sync();
      }
      now = const Duration(seconds: 2);
      final before = live.frame();
      live.add([
        LiveDanmakuEvent(id: 'large', text: 'large', mode: mode, fontSize: 54),
      ]);
      sync();
      final vf = vod.frame();
      final lf = live.frame();
      final originalIds = events.take(8).map((e) => e.id).toList();
      expect(vf.map((p) => p.event.id), originalIds);
      expect(lf.map((p) => p.event.id), originalIds);
      for (var i = 0; i < before.length; i++) {
        expect(vf[i].x, before[i].x);
        expect(lf[i].x, before[i].x);
        expect(vf[i].y, before[i].y);
        expect(lf[i].y, before[i].y);
      }
      expect(vod.dropped, 1);
      expect(live.dropped, 1);
      // Once the original rows expire, subsequent large text can use the area.
      for (var tick = 5; tick <= 18; tick++) {
        now = Duration(milliseconds: tick * 500);
        sync();
        vod.frame();
        live.frame();
      }
      live.add([
        LiveDanmakuEvent(
          id: 'later-large',
          text: 'large',
          mode: mode,
          fontSize: 54,
        ),
      ]);
      expect(vod.frame().single.event.id, 'later-large');
      expect(live.frame().single.event.id, 'later-large');
    });
  }
}
