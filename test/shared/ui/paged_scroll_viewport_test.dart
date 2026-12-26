import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/shared/ui/paged_scroll_viewport.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only a committed return refreshes before paging', (
    tester,
  ) async {
    final calls = <String>[];
    Future<void> show({bool active = true, bool previewing = false}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: WorkspaceActivity(
            active: active,
            previewing: previewing,
            child: Scaffold(
              body: PagedScrollViewport(
                active: true,
                canLoadMore: active,
                contentVersion: 1,
                onLoadMore: () async => calls.add('page'),
                onReactivate: () async => calls.add('refresh'),
                builder: (controller) => ListView(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show();
    await show();
    expect(calls, ['page']);
    await show(active: false);
    await show(active: false, previewing: true);
    await show(active: false);
    expect(calls, ['page']);
    await show(active: false, previewing: true);
    await show();
    await show();
    expect(calls, ['page', 'refresh']);
  });

  testWidgets(
    'checks once after layout and only downward scrolls check again',
    (tester) async {
      var pageCalls = 0;
      await tester.pumpWidget(
        _app(
          canLoadMore: true,
          contentHeight: 1200,
          onLoadMore: () async => pageCalls++,
        ),
      );
      await tester.pumpAndSettle();
      expect(pageCalls, 1);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(pageCalls, 1);
      await _wheel(tester, 100);
      await tester.pumpAndSettle();
      expect(pageCalls, 2);
      await _wheel(tester, -50);
      await tester.pumpAndSettle();
      expect(pageCalls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('square actions support keyboard activation in a narrow view', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
      bottom: 34,
    );
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var refreshCalls = 0;
    await tester.pumpWidget(
      _app(contentHeight: 1400, onRefresh: () async => refreshCalls++),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(ListView)).bottom, 600);
    expect(tester.getRect(find.byType(IconButton)).bottom, 600 - 34 - 20);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(refreshCalls, 1);
    await _wheel(tester, 200);
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('回到顶部'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('回到顶部'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Widget _app({
  bool canLoadMore = false,
  required double contentHeight,
  Future<void> Function()? onLoadMore,
  Future<void> Function()? onRefresh,
}) => MaterialApp(
  home: Scaffold(
    body: PagedScrollViewport(
      active: true,
      canLoadMore: canLoadMore,
      contentVersion: 1,
      onLoadMore: onLoadMore ?? () async {},
      onRefresh: onRefresh,
      builder: (controller) => ListView(
        controller: controller,
        children: [SizedBox(height: contentHeight)],
      ),
    ),
  ),
);

Future<void> _wheel(WidgetTester tester, double delta) async {
  await tester.sendEventToBinding(
    PointerScrollEvent(
      position: tester.getCenter(find.byType(ListView)),
      scrollDelta: Offset(0, delta),
    ),
  );
  await tester.pump();
}
