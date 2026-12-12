import 'dart:ui' as ui;

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'disabling drops live pixels before the next frame and keeps layouts',
    (_) async {
      final controller = LiveDanmakuController(
        monotonicNow: () => Duration.zero,
      );
      addTearDown(controller.dispose);
      controller.setViewport(width: 600, height: 400);
      void paint() {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        for (final scrolling in [true, false]) {
          controller.paintLayers.paint(
            canvas,
            scrolling: scrolling,
            pixelRatio: 2,
          );
        }
        recorder.endRecording().dispose();
      }

      void receive(String id) {
        controller.add([
          LiveDanmakuEvent(id: id, text: 'moving'),
          LiveDanmakuEvent(
            id: 'fixed-$id',
            text: 'fixed',
            mode: DanmakuMode.top,
          ),
        ]);
        controller.preparePaintLayers();
        paint();
      }

      receive('first');
      expect(controller.textRasterBytes, greaterThan(0));
      final layouts = controller.textLayoutBuildCount;
      controller.setEnabled(false);
      expect(controller.textRasterBytes, 0);
      paint();
      expect(controller.textRasterBytes, 0);
      expect(controller.needsFrame, isFalse);
      controller.setEnabled(true);
      expect(controller.frame(), isEmpty);
      receive('second');
      expect(controller.textLayoutBuildCount, layouts);
      expect(controller.textRasterBytes, greaterThan(0));
    },
  );

  for (final mode in DanmakuMode.values) {
    testWidgets(
      'live ${mode.name} viewport changes preserve time and rasters',
      (tester) async {
        var now = Duration.zero;
        final controller = LiveDanmakuController(monotonicNow: () => now);
        addTearDown(controller.dispose);
        controller.configure(area: 1, speed: 1, maxPerSecond: 0);
        controller.setViewport(width: 600, height: 400);
        final event = LiveDanmakuEvent(
          id: 'active',
          text: 'cached text',
          mode: mode,
        );
        controller.add([event]);
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        for (final placement in controller.frame()) {
          controller.paintText(
            placement.event,
            canvas,
            ui.Offset(placement.x, placement.y),
          );
        }
        recorder.endRecording().dispose();
        final rasterBytes = controller.textRasterBytes;
        expect(rasterBytes, greaterThan(0));
        now = const Duration(seconds: 1);
        final before = controller.frame().single;
        controller.setViewport(width: 500, height: 300, bottomInset: 50);
        final after = controller.frame().single;
        expect(after.event, same(event));
        expect(controller.textLayoutBuildCount, 1);
        expect(controller.textRasterBytes, rasterBytes);
        if (mode == DanmakuMode.scroll) {
          expect(after.x - before.x, closeTo(-100 * (1 - 1 / 8), .001));
        } else {
          expect(after.x - before.x, closeTo(-50, .001));
        }
        expect(after.y - before.y, mode == DanmakuMode.bottom ? -150 : 0);
        now = Duration(seconds: mode == DanmakuMode.scroll ? 8 : 4);
        expect(controller.frame(), isEmpty);
      },
    );
  }

  test('shrinking live viewport prunes unavailable lanes without replay', () {
    final controller = LiveDanmakuController(monotonicNow: () => Duration.zero);
    addTearDown(controller.dispose);
    controller.configure(area: 1, speed: 1, maxPerSecond: 0);
    controller.setViewport(width: 600, height: 240);
    final events = [
      for (var i = 0; i < 6; i++)
        LiveDanmakuEvent(id: '$i', text: 'line $i', mode: DanmakuMode.top),
    ];
    controller.add(events);
    expect(controller.frame(), hasLength(6));
    controller.setViewport(width: 600, height: 32);
    expect(controller.frame().map((placement) => placement.event.id), ['0']);
    controller.setViewport(width: 600, height: 240);
    expect(controller.frame().map((placement) => placement.event.id), ['0']);
    controller.add(events);
    expect(controller.pendingCount, 0);
    expect(controller.textLayoutBuildCount, 6);
  });

  test('zero live viewport retains active identity and does not consume queued text', () {
    final controller = LiveDanmakuController(monotonicNow: () => Duration.zero);
    addTearDown(controller.dispose);
    controller.configure(area: 1, speed: 1, maxPerSecond: 0);
    controller.setViewport(width: 600, height: 240);
    controller.add(const [LiveDanmakuEvent(id: 'first', text: 'first')]);
    expect(controller.frame().single.event.id, 'first');
    controller.setViewport(width: 0, height: 0);
    controller.add(const [LiveDanmakuEvent(id: 'pending', text: 'pending')]);
    expect(controller.frame(), isEmpty);
    expect(controller.visibleCount, 1);
    expect(controller.pendingCount, 1);
    expect(controller.textLayoutBuildCount, 1);
    controller.setViewport(width: 600, height: 240);
    expect(controller.frame().map((placement) => placement.event.id), [
      'first',
      'pending',
    ]);
    expect(controller.textLayoutBuildCount, 2);
  });

  for (final mode in DanmakuMode.values) {
    for (final fontSize in [2.4, 4.8, 12.0, 24.0, 54.0]) {
      test(
        'live ${mode.name} row gaps follow measured text at size $fontSize',
        () {
          final controller = LiveDanmakuController(
            monotonicNow: () => Duration.zero,
          );
          addTearDown(controller.dispose);
          final text = TextPainter(
            text: TextSpan(
              text: 'line',
              style: TextStyle(fontSize: fontSize),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          addTearDown(text.dispose);
          controller.setViewport(width: 600, height: 400, bottomInset: 40);
          final events = [
            for (var i = 0; i < 24; i++)
              LiveDanmakuEvent(
                id: '$i',
                text: 'line',
                mode: mode,
                fontSize: fontSize,
              ),
          ];
          controller.configure(
            area: .5,
            speed: 1,
            maxPerSecond: 0,
            topInset: 40,
          );
          controller.add(events);
          final defaultHeight = text.height + 5;
          expect(
            controller.frame(),
            hasLength((160 / defaultHeight).floor().clamp(0, 24)),
          );
          for (final spacing in [0.0, 8.0, 40.0, 0.0]) {
            controller.configure(
              area: .5,
              speed: 1,
              maxPerSecond: 0,
              topInset: 40,
              lineSpacing: spacing,
            );
            controller.add(events);
            final frame = controller.frame();
            final laneHeight = text.height + spacing;
            expect(frame, hasLength((160 / laneHeight).floor().clamp(0, 24)));
            if (frame.length > 1) {
              expect(
                (frame[1].y - frame[0].y).abs() - text.height,
                closeTo(spacing, 1e-8),
              );
            }
            for (var lane = 0; lane < frame.length; lane++) {
              expect(
                frame[lane].y,
                mode == DanmakuMode.bottom
                    ? 200 - (lane + 1) * laneHeight
                    : 40 + lane * laneHeight,
              );
            }
          }
          controller.configure(
            area: .5,
            speed: 1,
            maxPerSecond: 0,
            topInset: 40,
          );
          controller.add(events);
          expect(
            controller.frame(),
            hasLength((160 / defaultHeight).floor().clamp(0, 24)),
          );
        },
      );
    }
  }
  test('live spacing normalizes nonfinite and out-of-range values', () {
    final controller = LiveDanmakuController(monotonicNow: () => Duration.zero);
    addTearDown(controller.dispose);
    controller.setViewport(width: 600, height: 400);
    for (final (value, expected) in [
      (-1.0, 12.0),
      (0.0, 12.0),
      (200.0, 112.0),
      (double.nan, 17.0),
      (double.infinity, 17.0),
    ]) {
      controller.configure(
        area: 1,
        speed: 1,
        maxPerSecond: 0,
        lineSpacing: value,
      );
      controller.clear();
      controller.add(const [
        LiveDanmakuEvent(id: 'one', text: 'line', fontSize: 12),
        LiveDanmakuEvent(id: 'two', text: 'line', fontSize: 12),
      ]);
      final frame = controller.frame();
      expect(frame, hasLength(2));
      expect(frame[1].y - frame[0].y, expected);
    }
  });
  test('top inset offsets live modes and shrinks their available lanes', () {
    final controller = LiveDanmakuController(monotonicNow: () => Duration.zero);
    addTearDown(controller.dispose);
    controller.setViewport(width: 600, height: 384, bottomInset: 64);
    controller.configure(area: .5, speed: 1, maxPerSecond: 20, topInset: 40);
    const events = [
      LiveDanmakuEvent(id: 'scroll', text: 'scroll'),
      LiveDanmakuEvent(id: 'top', text: 'top', mode: DanmakuMode.top),
      LiveDanmakuEvent(id: 'bottom', text: 'bottom', mode: DanmakuMode.bottom),
    ];
    controller.add(events);
    expect(controller.frame().map((item) => item.y), [40, 40, 151]);
    controller.configure(area: .5, speed: 1, maxPerSecond: 20);
    controller.add(events);
    expect(controller.frame().map((item) => item.y), [0, 0, 131]);
  });
  test(
    'live top inset clamps to short viewports and rejects nonfinite values',
    () {
      final controller = LiveDanmakuController(
        monotonicNow: () => Duration.zero,
      );
      addTearDown(controller.dispose);
      controller.configure(area: 1, speed: 1, maxPerSecond: 20, topInset: 200);
      controller.setViewport(width: 320, height: 160, bottomInset: 40);
      controller.add(const [LiveDanmakuEvent(id: 'small', text: 'small')]);
      expect(controller.frame(), isEmpty);
      controller.setViewport(width: 600, height: 384, bottomInset: 40);
      controller.add(const [LiveDanmakuEvent(id: 'large', text: 'large')]);
      expect(controller.frame().single.y, 200);
      controller.configure(
        area: 1,
        speed: 1,
        maxPerSecond: 20,
        topInset: double.nan,
      );
      controller.add(const [LiveDanmakuEvent(id: 'zero', text: 'zero')]);
      expect(controller.frame().single.y, 0);
    },
  );
  test('receipt clock moves without any video position samples', () {
    var now = Duration.zero;
    final controller = LiveDanmakuController(monotonicNow: () => now);
    controller.setViewport(width: 600, height: 300);
    controller.add(const [LiveDanmakuEvent(id: 'one', text: '实时弹幕')]);
    final first = controller.frame().single;
    now = const Duration(seconds: 1);
    expect(controller.frame().single.x, lessThan(first.x));
    now = const Duration(seconds: 9);
    expect(controller.frame(), isEmpty);
    controller.dispose();
  });
  test('disabled and stale pending messages never replay after return', () {
    var now = Duration.zero;
    final controller = LiveDanmakuController(monotonicNow: () => now);
    controller.setViewport(width: 600, height: 300);
    controller.add(const [LiveDanmakuEvent(id: 'old', text: '旧弹幕')]);
    now = const Duration(seconds: 3);
    expect(controller.frame(), isEmpty);
    controller.setEnabled(false);
    controller.add(const [LiveDanmakuEvent(id: 'hidden', text: '隐藏时收到')]);
    controller.setEnabled(true);
    expect(controller.frame(), isEmpty);
    controller.dispose();
  });
  test('density, pending and visible capacity are independent bounds', () {
    final controller = LiveDanmakuController(
      monotonicNow: () => Duration.zero,
      maxPending: 10,
      maxVisible: 2,
    );
    controller.configure(area: 1, speed: 1, maxPerSecond: 100);
    controller.setViewport(width: 600, height: 300);
    controller.add(
      List.generate(30, (i) => LiveDanmakuEvent(id: '$i', text: '$i')),
    );
    expect(controller.pendingCount, 10);
    expect(controller.frame(), hasLength(2));
    expect(controller.visibleCount, 2);
    expect(controller.pendingCount, 0);
    controller.dispose();
  });
  test(
    'large fonts use measured line height and cannot overlap adjacent lanes',
    () {
      final controller = LiveDanmakuController(
        monotonicNow: () => Duration.zero,
      );
      controller.configure(area: 1, speed: 1, maxPerSecond: 20, lineSpacing: 0);
      controller.setViewport(width: 600, height: 400);
      controller.add(const [
        LiveDanmakuEvent(id: 'one', text: '弹幕', fontSize: 54),
        LiveDanmakuEvent(id: 'two', text: '弹幕', fontSize: 54),
      ]);
      final placements = controller.frame();
      expect(placements, hasLength(2));
      final text = TextPainter(
        text: const TextSpan(text: '弹幕', style: TextStyle(fontSize: 54)),
        textDirection: TextDirection.ltr,
      )..layout();
      expect(placements[1].y - placements[0].y, text.height);
      text.dispose();
      controller.dispose();
    },
  );
  test(
    'duplicate IDs and invalid text are discarded with bounded layout cache',
    () {
      var now = Duration.zero;
      final controller = LiveDanmakuController(
        monotonicNow: () => now,
        maxTextLayouts: 2,
      );
      controller.setViewport(width: 600, height: 400);
      controller.add(const [
        LiveDanmakuEvent(id: 'one', text: '1'),
        LiveDanmakuEvent(id: 'one', text: '1'),
        LiveDanmakuEvent(id: 'empty', text: ''),
      ]);
      expect(controller.frame(), hasLength(1));
      now = const Duration(seconds: 1);
      controller.add(const [
        LiveDanmakuEvent(id: 'two', text: '2'),
        LiveDanmakuEvent(id: 'three', text: '3'),
      ]);
      controller.frame();
      expect(controller.textLayoutCount, lessThanOrEqualTo(2));
      controller.dispose();
    },
  );
}
