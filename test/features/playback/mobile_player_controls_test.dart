import 'dart:async';

import 'package:bilisail/core/platform/image_export_service.dart';
import 'package:bilisail/core/platform/player_battery.dart';
import 'package:bilisail/features/playback/application/player_device_status.dart';
import 'package:bilisail/features/playback/application/player_screenshot.dart';
import 'package:bilisail/features/playback/presentation/mobile_player_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_video_output.dart';

void main() {
  test('measured bottom height and safe width gate each mobile affordance', () {
    MobilePlayerLayout layout(
      double width,
      double remaining, {
      bool full = true,
      bool small = false,
      bool social = false,
    }) => MobilePlayerLayout(
      size: Size(width, 400),
      availableHeight: 52 + remaining,
      fullScreen: full,
      smallWindow: small,
      social: social,
    );
    expect(layout(239, 220).showInfo, isFalse);
    expect(layout(240, 71).showInfo, isFalse);
    expect(layout(240, 72).showInfo, isTrue);
    expect(layout(279, 112).showLock, isFalse);
    expect(layout(280, 111).showCapture, isFalse);
    final short = layout(280, 112);
    expect(short.showLock && short.showCapture, isTrue);
    expect(short.sideCenter(0), 132);
    expect(short.canAddRow(30), isFalse);
    expect(layout(280, 142).canAddRow(30), isTrue);
    expect(layout(700, 143, full: false).showInfo, isFalse);
    expect(layout(700, 144, full: false).showInfo, isTrue);
    expect(layout(390, 191, full: false, small: true).showInfo, isFalse);
    expect(layout(319, 192, full: false).showCapture, isFalse);
    final inline = layout(320, 192, full: false, small: true);
    expect(inline.showInfo && inline.showCapture && !inline.showLock, isTrue);
    final feed = layout(700, 300, full: false, social: true);
    expect(feed.showInfo || feed.showCapture || feed.showLock, isFalse);
    final fullFeed = layout(700, 300, social: true);
    expect(fullFeed.showInfo || fullFeed.showCapture, isFalse);
    expect(fullFeed.showLock, isTrue);
  });

  testWidgets(
    'mobile layout keeps the safe center clear across widths and type scales',
    (tester) async {
      const camera = ValueKey('camera');
      final long = '很长的标题' * 12;
      for (final (w, h) in [
        (240.0, 180.0),
        (280.0, 300.0),
        (360.0, 550.0),
        (390.0, 560.0),
        (740.0, 344.0),
      ]) {
        for (final scale in [1.0, 1.5, 2.0]) {
          const insets = EdgeInsets.fromLTRB(24, 20, 24, 12);
          final layout = MobilePlayerLayout(
            size: Size(w, h),
            availableHeight: h - 90,
            fullScreen: true,
            smallWindow: false,
            social: false,
          );
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                home: Material(
                  child: MediaQuery(
                    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: w + insets.horizontal,
                        height: h + insets.vertical,
                        child: MobilePlayerControls(
                          layout: layout,
                          insets: insets,
                          title: long,
                          viewers: '123',
                          leading: List.filled(3, const SizedBox(width: 40)),
                          buttons: List.filled(6, const SizedBox(width: 40)),
                          tools: (buttons) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(children: buttons),
                          ),
                          trailing: List.filled(2, const SizedBox(width: 40)),
                          onLock: () {},
                          onCapture: () {},
                          captureKey: camera,
                          sidebar: false,
                          active: true,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          expect(tester.takeException(), isNull, reason: '$w × $h at $scale');
          if (layout.showCapture) {
            final rect = tester.getRect(find.byKey(camera));
            expect(rect.right, w + insets.left - 12);
            expect(rect.bottom, lessThanOrEqualTo(insets.top + h - 90 - 8));
            expect(rect.top, greaterThanOrEqualTo(insets.top + 52 + 8));
          } else {
            expect(find.byKey(camera), findsNothing);
          }
        }
      }
      await tester.pumpWidget(const SizedBox());
    },
  );

  test('mobile layout reserves actual subtitle and skip button positions', () {
    const geometry = MobilePlayerLayout(
      size: Size(560, 320),
      availableHeight: 240,
      fullScreen: true,
      smallWindow: false,
      social: false,
      subtitleTop: 155,
      sponsorTop: 112,
    );
    expect(geometry.showLock, isTrue);
    expect(geometry.showCapture, isFalse);
    expect(geometry.sideCenter(0), 123);
    expect(geometry.canAddRow(40), isFalse);
  });

  testWidgets(
    'mobile title scrolls only on overflow and device status pauses when hidden',
    (tester) async {
      var now = DateTime(2025, 1, 1, 9, 59, 59);
      var reads = 0;
      const titleKey = ValueKey('player-mobile-title');
      final title = find.byKey(titleKey);
      final long = '很长的标题' * 20;
      Future<void> show({
        bool active = true,
        bool reduced = false,
        String? text,
      }) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playerClockProvider.overrideWithValue(() => now),
              playerBatteryReaderProvider.overrideWithValue(() async {
                reads++;
                return (percent: 0, charging: true);
              }),
            ],
            child: MaterialApp(
              home: Material(
                child: MediaQuery(
                  data: MediaQueryData(disableAnimations: reduced),
                  child: MobilePlayerControls(
                    layout: const MobilePlayerLayout(
                      size: Size(800, 600),
                      availableHeight: 510,
                      fullScreen: true,
                      smallWindow: false,
                      social: false,
                    ),
                    title: text ?? long,
                    viewers: null,
                    insets: EdgeInsets.zero,
                    leading: const [],
                    buttons: const [],
                    tools: (_) => const SizedBox(),
                    trailing: const [],
                    onLock: () {},
                    onCapture: () {},
                    captureKey: const ValueKey('camera'),
                    sidebar: false,
                    active: active,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
      }

      await show();
      expect(find.text('09:59'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      final x = tester.getTopLeft(title).dx;
      await tester.pump(const Duration(milliseconds: 999));
      expect(tester.getTopLeft(title).dx, x);
      now = DateTime(2025, 1, 1, 10);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('10:00'), findsOneWidget);
      expect(tester.getTopLeft(title).dx, closeTo(x - 15, 1));
      final paused = tester.getTopLeft(title).dx;
      now = DateTime(2025, 1, 1, 10, 1);
      await show(active: false);
      expect(tester.getTopLeft(title).dx, paused);
      expect(find.text('10:00'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      final count = reads;
      await tester.pump(const Duration(seconds: 65));
      expect(reads, count);
      expect(tester.getTopLeft(title).dx, paused);
      await show(reduced: true);
      expect(find.text('10:01'), findsOneWidget);
      expect(tester.widget<Text>(title).overflow, TextOverflow.ellipsis);
      await show(text: '短标题');
      expect(tester.getTopLeft(title).dx, x);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'frame timeout and source change discard late bytes without a second readback',
    (tester) async {
      var pending = Completer<Uint8List?>();
      final output = FakeVideoOutput(
        () => const SizedBox(),
        export: () => pending.future,
      );
      var current = true;
      var saves = 0;
      final service = PlayerScreenshot((bytes) async {
        saves++;
      });
      Future<ScreenshotResult> capture() =>
          service.capture(output, isCurrent: () => current);
      final slow = capture();
      expect(await capture(), ScreenshotResult.busy);
      await tester.pump(const Duration(seconds: 3));
      expect(await slow, ScreenshotResult.unavailable);
      expect(await capture(), ScreenshotResult.busy);
      pending.complete(Uint8List(4));
      await tester.pump();
      pending = Completer();
      final stale = capture();
      current = false;
      pending.complete(Uint8List(4));
      expect(await stale, ScreenshotResult.cancelled);
      expect(saves, 0);
      current = true;
      expect(await capture(), ScreenshotResult.saved);
      expect(saves, 1);
    },
  );

  testWidgets(
    'battery bridge preserves 0 percent and drops missing or invalid readings',
    (tester) async {
      const channel = MethodChannel('bilisail/player_battery');
      final messenger = tester.binding.defaultBinaryMessenger;
      var percent = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'read');
        return {'percent': percent, 'charging': false};
      });
      expect(await readPlayerBattery(), (percent: 0, charging: false));
      percent = 101;
      expect(await readPlayerBattery(), isNull);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw MissingPluginException(),
      );
      expect(await readPlayerBattery(), isNull);
    },
  );

  testWidgets(
    'save only JPEG or PNG frames to the platform album and surface denials',
    (tester) async {
      const native = NativeImageExportService();
      final calls = <MethodCall>[];
      var denied = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        NativeImageExportService.channel,
        (call) async {
          calls.add(call);
          if (denied) throw PlatformException(code: 'permission_denied');
          return defaultTargetPlatform == TargetPlatform.iOS
              ? 'Photos'
              : 'Pictures/BiliSail/frame.jpg';
        },
      );
      final jpeg = Uint8List.fromList([255, 216, 255, 224]);
      final png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
      await native.savePlayerFrame(jpeg);
      await native.savePlayerFrame(png);
      expect(calls.map((call) => call.method), ['save', 'save']);
      expect(calls.first.arguments, {
        'bytes': jpeg,
        'extension': 'jpg',
        'mime': 'image/jpeg',
      });
      expect(calls.last.arguments, {
        'bytes': png,
        'extension': 'png',
        'mime': 'image/png',
      });
      for (final invalid in [
        Uint8List(0),
        Uint8List.fromList([71, 73, 70, 56]),
      ]) {
        await expectLater(
          native.savePlayerFrame(invalid),
          throwsFormatException,
        );
      }
      expect(calls, hasLength(2));
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        expect(native.supported, isFalse);
      }
      denied = true;
      final output = FakeVideoOutput(
        () => const SizedBox(),
        export: () async => jpeg,
      );
      expect(
        await PlayerScreenshot(native.savePlayerFrame)
            .capture(output, isCurrent: () => true),
        ScreenshotResult.denied,
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
