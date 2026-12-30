import 'dart:ui' as ui;

import 'package:bili_danmaku/src/danmaku_layers.dart';
import 'package:bili_danmaku/src/danmaku_text_style.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

Future<List<int>> render(
  DanmakuTextLayouts layouts,
  double ratio, {
  required bool batch,
  int start = 0,
  bool mixed = false,
}) async {
  const bounds = Rect.fromLTWH(0, 0, 400, 250);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..scale(ratio)
    ..clipRect(bounds)
    ..saveLayer(bounds, Paint()..color = const Color(0xccffffff));
  layouts.beginFrame(canvas, ratio, batch: batch);
  try {
    for (var i = start; i < start + 40; i++) {
      layouts.paint(
        'msg ${i % 37}',
        const Color(0xffe49237),
        14.0 + i % 3,
        canvas,
        Offset((i % 5) * 78.0 - start - 3.25, (i % 8) * 30.0 + .5),
        pixelRatio: ratio,
        cacheRaster: !mixed || i != 21,
        isColorful: i % 4 == 0,
      );
    }
  } finally {
    layouts.endFrame();
  }
  canvas.restore();
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (bounds.width * ratio).ceil(),
    (bounds.height * ratio).ceil(),
  );
  final data = await image.toByteData();
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  test('only dense Windows scrolling layers allocate an atlas', () {
    final previous = debugDefaultTargetPlatformOverride;
    addTearDown(() => debugDefaultTargetPlatformOverride = previous);
    int bytes(TargetPlatform platform, int count, {bool scrolling = true}) {
      debugDefaultTargetPlatformOverride = platform;
      final layouts = DanmakuTextLayouts(40);
      final layers = DanmakuPaintLayers(layouts)..beginFrame();
      for (var i = 0; i < count; i++) {
        layers.add(
          scrolling: scrolling,
          text: 'line $i',
          color: const Color(0xffffffff),
          fontSize: 20,
          x: 0,
          y: 20.0 * i,
        );
      }
      layers.endFrame();
      final recorder = ui.PictureRecorder();
      layers.paint(Canvas(recorder), scrolling: scrolling, pixelRatio: 1);
      recorder.endRecording().dispose();
      final result = layouts.rasterBytes;
      layouts.clear();
      expect(layouts.rasterBytes, 0);
      return result;
    }

    const windows = TargetPlatform.windows;
    expect(bytes(windows, 31), bytes(TargetPlatform.android, 31));
    final reference = bytes(TargetPlatform.android, 32);
    expect(bytes(windows, 32, scrolling: false), reference);
    expect(bytes(windows, 32), greaterThan(reference));
  });

  test(
    'atlas preserves sampling, mixed paint order and group opacity',
    () async {
      final reference = DanmakuTextLayouts(70);
      final packed = DanmakuTextLayouts(70);
      addTearDown(reference.clear);
      addTearDown(packed.clear);
      for (final ratio in [1.0, 1.25, 2.0]) {
        for (final start in [0, 3, 14]) {
          final expected = await render(
            reference,
            ratio,
            batch: false,
            start: start,
            mixed: start == 3,
          );
          final actual = await render(
            packed,
            ratio,
            batch: true,
            start: start,
            mixed: start == 3,
          );
          // DPR replacement can flush each old raster individually.
          if (start != 0) {
            expect(
              packed.rasterBytes,
              greaterThan(reference.rasterBytes),
              reason: 'DPR $ratio, start $start',
            );
          }
          expect(actual.any((byte) => byte != 0), isTrue);
          expect(actual, expected, reason: 'DPR $ratio, start $start');
        }
      }
      packed.releaseRasters();
      expect(packed.rasterBytes, 0);
    },
  );

  test(
    'atlas yields space to visible rasters and handles cache eviction',
    () async {
      for (final budget in [200000, 640000, 2000000]) {
        final reference = DanmakuTextLayouts(25, maxRasterBytes: budget);
        final packed = DanmakuTextLayouts(25, maxRasterBytes: budget);
        addTearDown(reference.clear);
        addTearDown(packed.clear);
        for (final start in [0, 12, 21]) {
          final expected = await render(
            reference,
            1,
            batch: false,
            start: start,
          );
          final actual = await render(packed, 1, batch: true, start: start);
          expect(actual, expected);
          expect(
            packed.rasterStatistics.peakRasterBytes,
            lessThanOrEqualTo(budget),
          );
          expect(packed.rasterBuildCount, reference.rasterBuildCount);
        }
        packed.clear();
        expect(packed.rasterBytes, 0);
      }
    },
  );
}
