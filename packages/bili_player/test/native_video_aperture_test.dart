import 'dart:ui' as ui;

import 'package:bili_player/src/android_layered_video.dart';
import 'package:bili_player/src/native_hdr_output.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.android,
    TargetPlatform.linux,
  ]) {
    testWidgets('$platform clears exactly the submitted native rectangle', (
      tester,
    ) async {
      final android = platform == TargetPlatform.android;
      final wayland = platform == TargetPlatform.linux;
      final dpr = wayland ? 2.0 : 1.25;
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = const Size(160, 120);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final messenger = tester.binding.defaultBinaryMessenger;
      final channel = AndroidLayeredVideo.channel;
      final placements = <Rect>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        if (call.method == 'placeDirect' && args['bounds'] != null) {
          final b = (args['bounds'] as List).cast<int>();
          placements.add(
            Rect.fromLTRB(
              b[0].toDouble(),
              b[1].toDouble(),
              b[2].toDouble(),
              b[3].toDouble(),
            ),
          );
        } else if (call.method == 'place') {
          double value(String key) => (args[key] as int).toDouble();
          placements.add(
            Rect.fromLTWH(
              value('x'),
              value('y'),
              value('width'),
              value('height'),
            ),
          );
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final capture = GlobalKey();
      final video = RepaintBoundary(
        child: SizedBox(
          width: 47.3,
          height: 26.7,
          child: android
              ? AndroidLayeredVideo.viewport(7)
              : buildDesktopHdrSurface(7),
        ),
      );
      try {
        // Move the same painted subtree across pixel boundaries.
        for (final (offset, scale) in [
          (const Offset(8.4, 9.3), 1.0),
          (const Offset(8.39, 9.72), 1.0),
          (const Offset(11.75, 6.6), 1.25),
          (const Offset(-3.7, -4.3), 1.5),
        ]) {
          await tester.pumpWidget(
            RepaintBoundary(
              key: capture,
              child: ColoredBox(
                color: const Color(0xff000000),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Transform.translate(
                    offset: offset,
                    child: Transform.scale(
                      alignment: Alignment.topLeft,
                      scale: scale,
                      child: video,
                    ),
                  ),
                ),
              ),
            ),
          );
          final step = wayland ? dpr : 1.0;
          double edge(double logical) => (logical * dpr / step).round() * step;
          final expected = Rect.fromLTRB(
            edge(offset.dx),
            edge(offset.dy),
            edge(offset.dx + 47.3 * scale),
            edge(offset.dy + 26.7 * scale),
          );
          expect(placements.last, expected);
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(capture),
          );
          final mismatch = await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            try {
              final data = await image.toByteData(
                format: ui.ImageByteFormat.rawRgba,
              );
              if (data == null) fail('Could not read the Flutter foreground');
              for (var y = 0; y < image.height; y++) {
                for (var x = 0; x < image.width; x++) {
                  final alpha = data.getUint8((y * image.width + x) * 4 + 3);
                  final inside = expected.contains(Offset(x + .5, y + .5));
                  if (alpha != (inside ? 0 : 255)) {
                    return 'alpha=$alpha at ($x, $y), plane=$expected';
                  }
                }
              }
              return null;
            } finally {
              image.dispose();
            }
          });
          expect(mismatch, isNull);
        }
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }
}
