import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/wheel_scroll_animation.dart';
import 'package:bilisail/shared/ui/app_refresh_indicator.dart';
import 'package:bilisail/shared/ui/paged_scroll_viewport.dart';
import 'package:bilisail/shared/ui/scroll_collapsing_header.dart';
import 'package:bilisail/shared/ui/smooth_scroll_behavior.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

const _header = ValueKey('header');
const _list = ValueKey('vertical-list');
const _tabs = ValueKey('tabs');

void main() {
  late ScrollController controller;
  var headerBuilds = 0;
  var bodyBuilds = 0;

  Future<void> mount(
    WidgetTester tester, {
    bool enabled = true,
    bool active = true,
    bool reduceMotion = false,
    TargetPlatform platform = TargetPlatform.windows,
    int count = 100,
    Future<void> Function()? onRefresh,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform),
        scrollBehavior: const SmoothScrollBehavior(),
        builder: (_, child) => SmoothScrollScope(
          animation: WheelScrollAnimation.chromium,
          dampingRatio: 1.3,
          child: child!,
        ),
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: WorkspaceActivity(
              active: active,
              child: ScrollHeaderLayout(
                enabled: enabled,
                header: Builder(
                  builder: (_) {
                    headerBuilds++;
                    return const SizedBox(
                      key: _header,
                      height: 80,
                      child: TextField(),
                    );
                  },
                ),
                child: Column(
                  children: [
                    SizedBox(
                      key: _tabs,
                      height: 60,
                      child: ListView.builder(
                        key: const ValueKey('horizontal-list'),
                        primary: false,
                        scrollDirection: Axis.horizontal,
                        itemExtent: 100,
                        itemCount: 20,
                        itemBuilder: (_, index) => Text('tab $index'),
                      ),
                    ),
                    Expanded(
                      child: PagedScrollViewport(
                        active: active,
                        canLoadMore: false,
                        contentVersion: count,
                        onLoadMore: () async {},
                        onRefresh: onRefresh,
                        builder: (scrollController) {
                          bodyBuilds++;
                          controller = scrollController;
                          final list = ListView.builder(
                            key: _list,
                            controller: controller,
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemExtent: 60,
                            itemCount: count,
                            itemBuilder: (_, index) => Text('item $index'),
                          );
                          return onRefresh == null
                              ? list
                              : AppRefreshIndicator(
                                  onRefresh: onRefresh,
                                  child: list,
                                );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'header and first item move by the drag distance without snapping',
    (tester) async {
      await mount(tester);
      final element = tester.element(find.byKey(_list));
      final builds = (headerBuilds, bodyBuilds);
      final tabTop = tester.getTopLeft(find.byKey(_tabs)).dy;
      final itemTop = tester.getTopLeft(find.text('item 0')).dy;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(_list)),
      );
      // Establish a drag, then measure additional displacement without touch slop.
      await gesture.moveBy(const Offset(0, -24));
      await tester.pump();
      final previousTabTop = tester.getTopLeft(find.byKey(_tabs)).dy;
      final previousItemTop = tester.getTopLeft(find.text('item 0')).dy;
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump();
      expect(
        tester.getTopLeft(find.byKey(_tabs)).dy,
        closeTo(previousTabTop - 20, .1),
      );
      expect(
        tester.getTopLeft(find.text('item 0')).dy,
        closeTo(previousItemTop - 20, .1),
      );
      expect(
        controller.offset,
        0,
        reason: 'The header consumes the first part of the drag',
      );
      expect(
        tester.getTopLeft(find.byKey(_tabs)).dy,
        inExclusiveRange(0, tabTop),
      );
      final layers = tester.layers.whereType<OpacityLayer>();
      expect(
        layers.any((layer) => layer.alpha! > 0 && layer.alpha! < 255),
        isTrue,
      );
      expect(
        (headerBuilds, bodyBuilds),
        builds,
        reason: 'Scrolling only lays out and paints existing content',
      );
      expect(itemTop, greaterThan(previousItemTop));
      await gesture.moveBy(const Offset(0, -200));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 0);
      expect(controller.offset, greaterThan(0));
      expect(find.byType(TextField).hitTestable(), findsNothing);
      expect(tester.element(find.byKey(_list)), same(element));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  for (final enabled in [true, false]) {
    for (final distance in [-160.0, 160.0]) {
      testWidgets(
        'Android touch flings keep tabs still enabled=$enabled distance=$distance',
        (tester) async {
          await mount(
            tester,
            enabled: enabled,
            platform: TargetPlatform.android,
          );
          controller.jumpTo(2400);
          await tester.pumpAndSettle();
          final tabBounds = tester.getRect(find.byKey(_tabs));

          for (var swipe = 0; swipe < 3; swipe++) {
            final previousOffset = controller.offset;
            await tester.fling(find.byKey(_list), Offset(0, distance), 1200);
            for (var frame = 0; frame < 40; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              expect(
                tester.getRect(find.byKey(_tabs)),
                tabBounds,
                reason:
                    'Pinned tabs must not stretch during swipe $swipe frame $frame',
              );
            }
            expect(
              controller.offset,
              distance < 0
                  ? greaterThan(previousOffset)
                  : lessThan(previousOffset),
            );
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('Android list edge feedback leaves the tabs still', (
    tester,
  ) async {
    await mount(tester, platform: TargetPlatform.android);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final tabBounds = tester.getRect(find.byKey(_tabs));
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(_list)),
    );
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -100));
    await tester.pump();
    expect(tester.getRect(find.byKey(_tabs)), tabBounds);
    expect(
      tester
          .widgetList<StretchEffect>(
            find.descendant(
              of: find.byKey(_list),
              matching: find.byType(StretchEffect),
            ),
          )
          .any((effect) => effect.stretchStrength != 0),
      isTrue,
      reason: 'The body retains its normal Android edge feedback',
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(_tabs)), tabBounds);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'reverse scroll reaches list top before bringing back the header',
    (tester) async {
      await mount(tester);
      controller.jumpTo(400);
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(_list)),
      );
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump();
      expect(controller.offset, greaterThan(0));
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 0);
      await gesture.moveBy(Offset(0, controller.offset + 30));
      await tester.pump();
      expect(controller.offset, 0);
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, closeTo(30, .1));
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'horizontal scrolling keeps vertical layout and to-top restores it',
    (tester) async {
      await mount(tester);
      await tester.drag(
        find.byKey(const ValueKey('horizontal-list')),
        const Offset(-220, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
      controller.jumpTo(300);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 0);
      controller.jumpTo(0);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
    },
  );

  for (final (enabled, active) in [(false, true), (true, false)]) {
    testWidgets('keeps fixed header enabled=$enabled active=$active', (
      tester,
    ) async {
      await mount(tester, enabled: enabled, active: active);
      await tester.drag(
        find.byKey(_list),
        const Offset(0, -180),
        warnIfMissed: active,
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
    });
  }

  testWidgets('short lists can reveal the header again', (tester) async {
    await mount(tester, count: 1);
    await tester.drag(find.byKey(_list), const Offset(0, -180));
    await tester.pumpAndSettle();
    await tester.drag(find.byKey(_list), const Offset(0, 180));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets(
      '$platform pull-to-refresh uses half the drag distance at the full header',
      (tester) async {
        var refreshes = 0;
        await mount(
          tester,
          platform: platform,
          onRefresh: () async => refreshes++,
        );
        controller.jumpTo(300);
        await tester.pumpAndSettle();
        controller.jumpTo(0);
        await tester.pumpAndSettle();
        final viewport = controller.position.viewportDimension;
        for (final (fraction, expectedRefreshes) in [(0.12, 0), (0.13, 1)]) {
          await tester.drag(find.byKey(_list), Offset(0, viewport * fraction));
          await tester.pumpAndSettle();
          expect(refreshes, expectedRefreshes);
        }
        expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
      },
    );
  }

  testWidgets('iOS bounce refreshes sooner and reports the real scroll delta', (
    tester,
  ) async {
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);
    var refreshes = 0;
    var reportedDelta = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: NotificationListener<ScrollUpdateNotification>(
            onNotification: (notification) {
              reportedDelta += notification.scrollDelta ?? 0;
              return false;
            },
            child: AppRefreshIndicator(
              onRefresh: () async => refreshes++,
              child: ListView(
                key: _list,
                controller: scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [Text('item 0')],
              ),
            ),
          ),
        ),
      ),
    );
    final viewport = scrollController.position.viewportDimension;
    // On a bouncing list, the indicator refreshes as soon as an armed drag
    // starts to bounce back. Flutter arms at 1/6 of the viewport by default.
    for (final (fraction, expectedRefreshes) in [(0.08, 0), (0.09, 1)]) {
      reportedDelta = 0;
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(_list)),
      );
      await gesture.moveBy(const Offset(0, 24));
      await gesture.moveBy(Offset(0, viewport * fraction));
      expect(scrollController.offset, closeTo(-viewport * fraction, .1));
      expect(reportedDelta, closeTo(scrollController.offset, .1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(refreshes, expectedRefreshes);
    }
  });

  testWidgets('changing width policy preserves the list position', (
    tester,
  ) async {
    await mount(tester, reduceMotion: true);
    controller.jumpTo(300);
    await tester.pumpAndSettle();
    final position = controller.position;
    await mount(tester, enabled: false, reduceMotion: true);
    expect(controller.position, same(position));
    expect(controller.offset, closeTo(300, .1));
    expect(tester.getTopLeft(find.byKey(_tabs)).dy, 80);
    expect(tester.takeException(), isNull);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'wheel coordinates both views and stops when hidden reduced=$reduced',
      (tester) async {
        await mount(tester, reduceMotion: reduced);
        Future<void> wheel(double delta) => tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(find.byKey(_list)),
            scrollDelta: Offset(0, delta),
          ),
        );
        await wheel(240);
        await tester.pump();
        if (!reduced) {
          await tester.pump(const Duration(milliseconds: 30));
          expect(
            tester.getTopLeft(find.byKey(_tabs)).dy,
            inExclusiveRange(0, 80),
          );
          expect(controller.position.isScrollingNotifier.value, isTrue);
        }
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.byKey(_tabs)).dy, 0);
        expect(controller.offset, closeTo(160, 1));
        await wheel(-60);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.byKey(_tabs)).dy, 0);
        await wheel(-180);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.byKey(_tabs)).dy, closeTo(80, .000001));
        await wheel(600);
        await tester.pump();
        await mount(tester, active: false, reduceMotion: reduced);
        final saved = controller.offset;
        await tester.pump(const Duration(seconds: 1));
        expect(controller.offset, saved);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.binding.transientCallbackCount, 0);
      },
    );
  }

  testWidgets('wheel over the visible header keeps smooth motion', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(find.byKey(_header)),
        scrollDelta: const Offset(0, 40),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(
      tester.getTopLeft(find.byKey(_tabs)).dy,
      inExclusiveRange(40, 80),
      reason: 'Wheel input over the header follows the shared animation',
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(_tabs)).dy, closeTo(40, 1));
    expect(tester.takeException(), isNull);
  });
}
