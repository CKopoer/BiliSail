import '../support/material_tooltip_finder.dart';

import '../support/input_test_app.dart';
import '../support/system_back_gesture.dart';

import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/platform_defaults.dart';
import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/home_channel_swipe.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/playback_navigation.dart';
import 'package:bilisail/shared/ui/state_view.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:bilisail/app/workspace_tabs.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/search/application/search_controller.dart'
    hide SearchController;
import 'package:bilisail/features/search/domain/search_repository.dart';
import 'package:bilisail/features/search/domain/search_result.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  Finder tabKey(int id) => find.byKey(ValueKey('workspace-tab-tab-$id'));

  _workspaceTestWidgets(
    'dragging a tab at the edge scrolls across offscreen tabs and keyboard selection follows',
    (tester) async {
      final router = _router((_, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      for (var i = 1; i <= 12; i++) {
        router.go('/user/$i');
        await tester.pumpAndSettle();
      }
      expect(tabKey(12).hitTestable(), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(find.text('page home'), findsOneWidget);
      expect(tabKey(1).hitTestable(), findsOneWidget);
      final strip = tester.getRect(
        find.byKey(const ValueKey('workspace-tab-strip')),
      );
      final start = tester.getCenter(tabKey(1));
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 1; i <= 8; i++) {
        await gesture.moveTo(
          Offset.lerp(start, Offset(strip.right - 5, start.dy), i / 8)!,
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
      await tester.pumpAndSettle(const Duration(milliseconds: 20));
      final position = Scrollable.of(tester.element(tabKey(12))).position;
      expect(position.pixels, position.maxScrollExtent);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tabKey(1).hitTestable(), findsOneWidget);
      expect(
        tester.getCenter(tabKey(1)).dx,
        greaterThan(tester.getCenter(tabKey(12)).dx),
      );
      expect(find.text('page home'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(find.text('page tab-2'), findsOneWidget);
      expect(tabKey(2).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'dragging a background tab preserves deferred loading and follows the new order',
    (tester) async {
      final mounted = <String>{};
      final router = _router((_, tab) {
        mounted.add(tab.id);
        return Text('page ${tab.id}');
      }, closeTabOnDoubleClick: true);
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final scope = tester
          .element(find.text('page home'))
          .getInheritedWidgetOfExactType<WorkspaceLinkScope>()!;
      scope.openBackground!(Uri.parse('/video/A'));
      router.go('/user/2');
      await tester.pumpAndSettle();
      router.go('/user/3');
      await tester.pumpAndSettle();
      final page = tester.element(find.text('page tab-3'));
      final location = router.routeInformationProvider.value.uri;
      final home = find.byKey(const ValueKey('workspace-tab-home'));
      final start = tester.getTopLeft(home);
      await tester.drag(
        home,
        const Offset(190, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(home), start);
      final gesture = await tester.startGesture(
        tester.getTopLeft(tabKey(1)) + const Offset(50, 5),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(56, 0));
        await tester.pump(const Duration(milliseconds: 40));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(tabKey(1)).dx,
        greaterThan(tester.getCenter(tabKey(3)).dx),
      );
      expect(
        tester.getCenter(tabKey(2)).dx,
        lessThan(tester.getCenter(tabKey(3)).dx),
      );
      expect(tester.element(find.text('page tab-3')), same(page));
      expect(router.routeInformationProvider.value.uri, location);
      expect(mounted, isNot(contains('tab-1')));
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.tab, shift: true);
      expect(find.text('page tab-3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-3')));
      await tester.pumpAndSettle();
      expect(find.text('page tab-2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'dragging a tab can be cancelled and never starts at its close button',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        closeTabOnDoubleClick: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      for (final id in [1, 2]) {
        router.go('/user/$id');
        await tester.pumpAndSettle();
      }
      final start = tester.getCenter(tabKey(1));
      await tester.drag(
        find.byKey(const ValueKey('close-workspace-tab-tab-1')),
        const Offset(150, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(tabKey(1)), start);
      await tester.tapAt(start, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 50));
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(130, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await gesture.cancel();
      await tester.pump();
      await tester.tapAt(start, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(tester.getCenter(tabKey(1)), start);
      expect(find.text('page tab-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'closing the dragged tab cancels the pending drop without moving its neighbor',
    (tester) async {
      final router = _router((_, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      for (final id in [1, 2, 3]) {
        router.go('/user/$id');
        await tester.pumpAndSettle();
      }
      final gesture = await tester.startGesture(
        tester.getCenter(tabKey(3)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(-145, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tabKey(3), findsNothing);
      expect(find.text('page tab-2'), findsOneWidget);
      expect(
        tester.getCenter(tabKey(1)).dx,
        lessThan(tester.getCenter(tabKey(2)).dx),
      );
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'touch scrolling stays separate from long press tab reordering',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(460, 800);
      addTearDown(tester.view.reset);
      final router = _router((_, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      for (final id in [1, 2]) {
        router.go('/user/$id');
        await tester.pumpAndSettle();
      }
      final start = tester.getCenter(tabKey(2));
      await tester.drag(tabKey(2), const Offset(125, 0));
      await tester.pumpAndSettle();
      expect(tester.getCenter(tabKey(2)).dx, greaterThan(start.dx));
      expect(
        tester.getCenter(tabKey(1)).dx,
        lessThan(tester.getCenter(tabKey(2)).dx),
      );
      final gesture = await tester.startGesture(
        tester.getTopLeft(tabKey(2)) + const Offset(40, 16),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(-155, 0));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(tabKey(2)).dx,
        lessThan(tester.getCenter(tabKey(1)).dx),
      );
      expect(find.text('page tab-2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('page home'), findsOneWidget);
      expect(tabKey(1), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('hidden detail keeps its width throughout sidebar motion', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final route = ValueNotifier('/user/1');
    addTearDown(route.dispose);
    final widths = <String, Set<double>>{};
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: route,
            builder: (_, path, _) => BiliAppShell(
              location: path,
              navigationMode: WorkspaceNavigationMode.multipleTabs,
              pageBuilder: (_, tab) => LayoutBuilder(
                builder: (_, size) {
                  widths
                      .putIfAbsent(tab.location.path, () => {})
                      .add(size.maxWidth);
                  return const SizedBox.expand();
                },
              ),
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    route.value = '/user/2';
    await tester.pumpAndSettle();
    final original = widths['/user/1']!.last;
    widths.clear();
    await tester.tap(find.byKey(const ValueKey('workspace-sidebar-toggle')));
    await tester.pumpAndSettle(const Duration(milliseconds: 16));
    expect(widths['/user/1'] ?? <double>{}, everyElement(original));
    expect(widths['/user/2']!.length, greaterThan(1));
    final latest = widths['/user/2']!.last;
    expect(latest, greaterThan(original));
    route.value = '/user/1';
    await tester.pumpAndSettle();
    expect(widths['/user/1']!.last, latest);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final path in ['/video/BV123456789', '/user/']) {
    _workspaceTestWidgets(
      'mouse selects $path tabs immediately with double-click close enabled',
      (tester) async {
        final router = _router(
          (_, tab) => Text('page ${tab.id}'),
          closeTabOnDoubleClick: true,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        for (final id in [1, 2]) {
          router.go('$path$id');
          await tester.pumpAndSettle();
        }
        for (final id in [1, 2, 1]) {
          final tab = find.byKey(ValueKey('workspace-tab-tab-$id'));
          await tester.tap(tab, kind: PointerDeviceKind.mouse);
          await tester.pump();
          expect(find.text('page tab-$id'), findsOneWidget);
          expect(router.routeInformationProvider.value.uri.path, '$path$id');
          await tester.pump(const Duration(milliseconds: 60));
        }
        await tester.pump(kDoubleTapTimeout);
        final first = find.byKey(const ValueKey('workspace-tab-tab-1'));
        await tester.tap(first, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(first, findsOneWidget);
        expect(find.text('page tab-1'), findsOneWidget);
      },
    );
  }

  _workspaceTestWidgets(
    'double-click keeps an overflowing tab under the mouse and returns to the previous page',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        closeTabOnDoubleClick: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      for (var id = 1; id <= 6; id++) {
        router.go('/user/$id');
        await tester.pumpAndSettle();
      }
      final previous = router.routeInformationProvider.value.uri;
      final target = find.byKey(const ValueKey('workspace-tab-tab-4'));
      final position = tester.getCenter(target);
      await tester.tapAt(position, kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(find.text('page tab-4'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.getCenter(target), position);
      await tester.tapAt(position, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(target, findsNothing);
      expect(find.text('page tab-6'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri, previous);
    },
  );

  for (final method in ['middle', 'right', 'double']) {
    for (final enabled in [false, true]) {
      _workspaceTestWidgets('tab mouse close $method enabled=$enabled', (
        tester,
      ) async {
        final disposed = <String>[];
        final router = _router(
          (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
          closeTabOnMiddleClick: enabled && method == 'middle',
          closeTabOnRightClick: enabled && method == 'right',
          closeTabOnDoubleClick: enabled && method == 'double',
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        router.go('/video/BV1234567890');
        await tester.pumpAndSettle();
        router.go('/video/BV1234567891');
        await tester.pumpAndSettle();
        final active = router.routeInformationProvider.value.uri;
        final inactive = find.byKey(const ValueKey('workspace-tab-tab-1'));
        await _clickTab(tester, inactive, method);
        expect(inactive, enabled ? findsNothing : findsOneWidget);
        expect(disposed.contains('tab-1'), enabled);
        expect(disposed.contains('tab-2'), isFalse);
        if (enabled || method != 'double') {
          expect(router.routeInformationProvider.value.uri, active);
        }
        final current = find.byKey(const ValueKey('workspace-tab-tab-2'));
        await _clickTab(tester, current, method);
        expect(current, enabled ? findsNothing : findsOneWidget);
        expect(disposed.contains('tab-2'), enabled);
        await _clickTab(
          tester,
          find.byKey(const ValueKey('workspace-tab-home')),
          method,
        );
        expect(
          find.byKey(const ValueKey('workspace-tab-home')),
          findsOneWidget,
        );
        expect(disposed.contains('home'), isFalse);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final mode in [
    WorkspaceNavigationMode.singlePage,
    WorkspaceNavigationMode.dualTabs,
  ]) {
    _workspaceTestWidgets('tab mouse close options are inactive in $mode', (
      tester,
    ) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        navigationMode: mode,
        closeTabOnMiddleClick: true,
        closeTabOnRightClick: true,
        closeTabOnDoubleClick: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      final location = router.routeInformationProvider.value.uri;
      final tabs = find.byWidgetPredicate(
        (widget) =>
            widget is InkWell &&
            widget.key.toString().contains('workspace-tab-'),
      );
      if (tabs.evaluate().isNotEmpty) {
        for (final method in ['middle', 'right', 'double']) {
          await _clickTab(tester, tabs.last, method);
          expect(router.routeInformationProvider.value.uri, location);
        }
      }
      expect(find.text('page tab-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  _workspaceTestWidgets(
    'mouse close options preserve touch double tap and close button',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        closeTabOnMiddleClick: true,
        closeTabOnRightClick: true,
        closeTabOnDoubleClick: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      final tab = find.byKey(const ValueKey('workspace-tab-tab-1'));
      await tester.tap(tab);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(tab, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(tab, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets('all tab close mouse options work together', (
    tester,
  ) async {
    final router = _router(
      (_, tab) => Text('page ${tab.id}'),
      closeTabOnMiddleClick: true,
      closeTabOnRightClick: true,
      closeTabOnDoubleClick: true,
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    var index = 0;
    for (final method in ['middle', 'right', 'double']) {
      router.go('/video/BV123456789${index++}');
      await tester.pumpAndSettle();
      final tab = find.byKey(ValueKey('workspace-tab-tab-$index'));
      expect(tab, findsOneWidget);
      await _clickTab(tester, tab, method);
      expect(tab, findsNothing);
      expect(router.routeInformationProvider.value.uri.path, '/');
    }
    expect(tester.takeException(), isNull);
  });

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'mobile failure actions follow playback history and Home in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(428, 926);
        tester.view.padding = const FakeViewPadding(top: 47);
        addTearDown(tester.view.reset);
        var retries = 0;
        final router = _router(
          (_, tab) => tab.isPlayback
              ? Builder(
                  builder: (context) => PlaybackNavigation.placeholder(
                    context,
                    tab.location.path == '/video/1'
                        ? const StateView.empty(
                            message: '视频详情不可用',
                            actionBuilder:
                                PlaybackNavigation.placeholderActions,
                          )
                        : StateView.error(
                            onAction: () => retries++,
                            actionBuilder:
                                PlaybackNavigation.placeholderActions,
                          ),
                  ),
                )
              : const SizedBox(),
          initialLocation: '/downloads',
          navigationMode: mode,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        for (final path in ['/video/1', '/video/2']) {
          router.go(path);
          await tester.pumpAndSettle();
        }
        final back = find.text('返回').hitTestable();
        final home = find.text('回到主页').hitTestable();
        final retry = find.text('重试').hitTestable();
        for (final width in [428.0, 1024.0, 320.0]) {
          tester.view.physicalSize = Size(width, 926);
          await tester.pumpAndSettle();
          expect(find.byType(PlaybackNavigationButtons), findsNothing);
          expect(
            find.byKey(const ValueKey('workspace-playback-home')),
            findsNothing,
          );
          expect(findMaterialTooltip('关闭播放'), findsNothing);
          expect(tester.getCenter(back).dy, tester.getCenter(retry).dy);
          expect(tester.getCenter(home).dy, tester.getCenter(retry).dy);
          expect(
            tester.getCenter(retry).dx,
            tester.getCenter(find.byType(StateView)).dx,
          );
        }
        await tester.tap(retry);
        expect(retries, 1);
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/video/1');
        expect(find.text('视频详情不可用'), findsOneWidget);
        expect(retry, findsNothing);
        expect(back, findsOneWidget);
        await tester.tap(home);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          mode == WorkspaceNavigationMode.multipleTabs ? '/' : '/downloads',
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );
    for (final path in ['/video', '/pgc', '/live', '/offline']) {
      _workspaceTestWidgets(
        'iOS $path Back keeps detail and media history priority in $mode',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final details = ValueNotifier(false);
          addTearDown(details.dispose);
          var detailBacks = 0;
          final disposed = <String>[];
          final router = _router(
            (_, tab) => ValueListenableBuilder<bool>(
              valueListenable: details,
              builder: (context, open, _) => PageBackHandler(
                enabled: open && tab.isPlayback,
                onBack: () {
                  detailBacks++;
                  details.value = false;
                  return true;
                },
                child: Column(
                  children: [
                    _CounterPage(tab: tab, onDispose: disposed.add),
                    if (PlaybackNavigation.maybeOf(context)
                        case PlaybackNavigation(
                          showInPlayer: true,
                          :final onBack,
                          :final onHome,
                        )
                        when tab.isPlayback)
                      PlaybackNavigationButtons(onBack: onBack, onHome: onHome),
                  ],
                ),
              ),
            ),
            navigationMode: mode,
            initialLocation: '/downloads',
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          router.go('$path/1');
          await tester.pumpAndSettle();
          router.go('$path/2');
          await tester.pumpAndSettle();
          final back = find.byKey(const ValueKey('player-back'));
          details.value = true;
          await tester.pumpAndSettle();
          expect(back.hitTestable(), findsOneWidget);
          await tester.tap(back);
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '$path/2');
          expect(detailBacks, 1);
          await tester.tap(back);
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '$path/1');
          final disposalsAfterBack = List.of(disposed);
          final restored = tester.element(find.byType(_CounterPage));
          final home = find.byKey(const ValueKey('player-home'));
          await tester.tap(home);
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            mode == WorkspaceNavigationMode.multipleTabs ? '/' : '/downloads',
          );
          if (mode != WorkspaceNavigationMode.singlePage) {
            expect(restored.mounted, isTrue);
            expect(disposed, disposalsAfterBack);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pumpAndSettle();
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }
  }
  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'search query remains editable across navigation in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final router = _router(
          (_, tab) => Text('page ${tab.location.path}'),
          navigationMode: mode,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        router.go('/search?q=existing');
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('workspace-search'));
        expect(tester.widget<TextField>(search).controller!.text, 'existing');
        await tester.enterText(search, ' 新关键词 ');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['q'],
          '新关键词',
        );
        expect(tester.widget<TextField>(search).controller!.text, '新关键词');
        router.go('/?channel=dynamic');
        await tester.pumpAndSettle();
        router.go('/search?q=新关键词');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).controller!.text, '新关键词');
        await tester.enterText(search, '新关键词 教程');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['q'],
          '新关键词 教程',
        );
        expect(tester.widget<TextField>(search).controller!.text, '新关键词 教程');
        router.go('/search?q=新关键词');
        await tester.pumpAndSettle();
        // An explicitly cleared draft must not be filled from the route again.
        await tester.enterText(search, '');
        router.go('/?channel=dynamic');
        await tester.pumpAndSettle();
        router.go('/search?q=新关键词');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(search).controller!.text, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  final returnToPlayback = find.byKey(
    const ValueKey('workspace-return-to-playback'),
  );
  for (final mode in WorkspaceNavigationMode.values) {
    for (final caption in [false, true]) {
      _workspaceTestWidgets(
        'wide return to playback retains the page in $mode, caption=$caption',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1280, 800);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final disposed = <String>[];
          final router = _router(
            (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
            navigationMode: mode,
            customCaption: caption,
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          expect(returnToPlayback, findsOneWidget);
          expect(tester.widget<IconButton>(returnToPlayback).onPressed, isNull);
          await tester.tap(returnToPlayback);
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          router.go('/video/BV1234567890');
          await tester.pumpAndSettle();
          final playback = tester.element(find.byType(_CounterPage));
          await tester.tap(find.text('count 0'));
          await tester.pump();
          expect(returnToPlayback, findsNothing);
          Future<void> openSection(String section) async {
            if (mode == WorkspaceNavigationMode.multipleTabs) {
              await tester.tap(
                find.byKey(const ValueKey('workspace-tab-home')),
              );
              await tester.pumpAndSettle();
            }
            await tester.tap(find.byKey(ValueKey('workspace-nav-$section')));
            await tester.pumpAndSettle();
          }

          for (final section in ['home', 'dynamic', 'live']) {
            await openSection(section);
            expect(returnToPlayback, findsOneWidget);
            expect(
              tester.widget<IconButton>(returnToPlayback).onPressed,
              isNotNull,
            );
            expect(findMaterialTooltip('回到播放页'), findsOneWidget);
            expect(
              tester.getCenter(returnToPlayback).dy,
              tester
                  .getCenter(
                    find.byKey(const ValueKey('workspace-integrated-header')),
                  )
                  .dy,
            );
            expect(find.byType(FloatingActionButton), findsNothing);
            await tester.tap(returnToPlayback);
            await tester.pumpAndSettle();
            expect(
              router.routeInformationProvider.value.uri.path,
              '/video/BV1234567890',
            );
            expect(tester.element(find.byType(_CounterPage)), same(playback));
            expect(find.text('count 1'), findsOneWidget);
          }
          await openSection('home');
          await tester.tap(
            find.byKey(const ValueKey('workspace-sidebar-toggle')),
          );
          await tester.pumpAndSettle();
          expect(returnToPlayback.hitTestable(), findsOneWidget);
          tester.view.physicalSize = const Size(599, 800);
          await tester.pumpAndSettle();
          expect(returnToPlayback, findsNothing);
          tester.view.physicalSize = const Size(600, 800);
          await tester.pumpAndSettle();
          expect(returnToPlayback.hitTestable(), findsOneWidget);
          await tester.tap(returnToPlayback);
          await tester.pumpAndSettle();
          expect(tester.element(find.byType(_CounterPage)), same(playback));
          expect(disposed, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  _workspaceTestWidgets(
    'dual return keeps the floating entry when safe area makes the layout narrow',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(620, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = _router(
        (_, tab) => Text('page ${tab.location.path}'),
        navigationMode: WorkspaceNavigationMode.dualTabs,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: const EdgeInsets.symmetric(horizontal: 20)),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/video/A');
      await tester.pumpAndSettle();
      router.go('/');
      await tester.pumpAndSettle();
      expect(returnToPlayback, findsNothing);
      expect(findMaterialTooltip('返回播放'), findsOneWidget);
      await tester.tap(findMaterialTooltip('返回播放'));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/video/A');
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'wide return uses the latest surviving playback visit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = _router((_, tab) => Text('page ${tab.location.path}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      for (final path in ['/video/A', '/pgc/42', '/live/12', '/offline/task']) {
        router.go(path);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      for (final entry in [
        ('tab-1', '/video/A'),
        ('tab-4', '/offline/task'),
        ('tab-3', '/live/12'),
        ('tab-2', '/pgc/42'),
      ]) {
        await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
        await tester.pumpAndSettle();
        await tester.tap(returnToPlayback);
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, entry.$2);
        await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('close-workspace-tab-${entry.$1}')),
        );
        await tester.pumpAndSettle();
      }
      expect(returnToPlayback, findsOneWidget);
      expect(tester.widget<IconButton>(returnToPlayback).onPressed, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'player Home follows $mode and releases only single-page media',
      (tester) async {
        final disposed = <String>[];
        final router = _router(
          (context, tab) => Column(
            children: [
              _CounterPage(tab: tab, onDispose: disposed.add),
              if (tab.isPlayback)
                TextButton(
                  onPressed: () => PlaybackNavigation.maybeOf(
                    tester.element(find.text('player Home')),
                  )?.onHome(),
                  child: const Text('player Home'),
                ),
            ],
          ),
          navigationMode: mode,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        router.go('/search?q=cat');
        await tester.pumpAndSettle();
        await tester.tap(find.text('count 0'));
        await tester.pump();
        router.go('/video/BV1234567890');
        await tester.pumpAndSettle();
        router.go('/video/BV0987654321');
        await tester.pumpAndSettle();
        await tester.tap(find.text('player Home'));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          mode == WorkspaceNavigationMode.multipleTabs ? '/' : '/search',
        );
        if (mode == WorkspaceNavigationMode.singlePage) {
          expect(disposed, ['tab-2']);
          expect(find.text('player Home', skipOffstage: false), findsNothing);
          expect(find.text('count 1'), findsOneWidget);
        } else {
          expect(disposed, isEmpty);
          expect(find.text('player Home', skipOffstage: false), findsWidgets);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  _workspaceTestWidgets(
    'single page shortcuts keep navigation and pop visits',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.location.path}'),
        navigationMode: WorkspaceNavigationMode.singlePage,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      router.go('/user/42');
      await tester.pumpAndSettle();
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(router.routeInformationProvider.value.uri.path, '/user/42');
      expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(
        router.routeInformationProvider.value.uri.path,
        '/video/BV1234567890',
      );
      expect(find.text('page /user/42', skipOffstage: false), findsNothing);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(
        find.text('page /video/BV1234567890', skipOffstage: false),
        findsNothing,
      );
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'bottom destinations return to the retained Home channel in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final router = _router(
          (_, tab) => _CounterPage(tab: tab, onDispose: (_) {}),
          navigationMode: mode,
          initialLocation: '/?channel=popular&section=每周必看',
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        final root = tester.element(find.byType(_CounterPage));
        final bar = find.byType(NavigationBar);
        for (final (section, index) in [
          ('featured', 1),
          ('dynamic', 2),
          ('mine', 3),
        ]) {
          await tester.tap(find.byKey(ValueKey('workspace-bottom-$section')));
          await tester.pumpAndSettle();
          expect(tester.widget<NavigationBar>(bar).selectedIndex, index);

          if (defaultTargetPlatform == TargetPlatform.iOS) {
            await tester.dragFrom(const Offset(5, 310), const Offset(220, 0));
          } else if (section == 'dynamic') {
            expect(
              await systemBackGesture(tester, 'startBackGesture'),
              isFalse,
            );
            await systemBackGesture(tester, 'cancelBackGesture');
            await tester.pumpAndSettle();
            expect(tester.widget<NavigationBar>(bar).selectedIndex, index);
            await systemBackGesture(tester, 'startBackGesture');
            await systemBackGesture(tester, 'commitBackGesture');
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();

          final location = router.routeInformationProvider.value.uri;
          expect(location.path, '/');
          expect(location.queryParameters['channel'], 'popular');
          expect(location.queryParameters['section'], '每周必看');
          expect(tester.widget<NavigationBar>(bar).selectedIndex, 0);
          expect(tester.element(find.byType(_CounterPage)), same(root));
          expect(find.byType(AlertDialog), findsNothing);
        }
        if (defaultTargetPlatform == TargetPlatform.android) {
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('退出哔帆？'), findsOneWidget);
        }
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );

    _workspaceTestWidgets(
      'Android root Back requires explicit exit and modal dismissal wins in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 844);
        tester.view.display.size = const Size(1280, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.display.resetSize);
        const exitChannel = MethodChannel('bilisail/application_exit');
        var exits = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          exitChannel,
          (call) async {
            if (call.method == 'finishTask') exits++;
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            exitChannel,
            null,
          ),
        );
        final router = _router(
          (_, tab) => Text('page ${tab.location.path}'),
          navigationMode: mode,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        for (final root in ['/', '/me', '/settings', '/downloads']) {
          router.go(root);
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('退出哔帆？'), findsOneWidget);
          expect(exits, 0);
          expect(router.routeInformationProvider.value.uri.path, root);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(exits, 0);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsNothing);
          expect(exits, 0);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.tap(find.text('退出'));
        await tester.pumpAndSettle();
        expect(exits, 1);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  _workspaceTestWidgets(
    'home strip follows paging before the channel route commits',
    (tester) async {
      tester.view.physicalSize = const Size(375, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = _router(
        (context, tab) => HomeChannelSwipe(
          channel:
              HomeChannel.values
                  .where(
                    (channel) =>
                        channel.name == tab.location.queryParameters['channel'],
                  )
                  .firstOrNull ??
              HomeChannel.recommended,
          onChanged: (channel) =>
              context.go('/?channel=${channel.name}&tab=${tab.id}'),
          pageBuilder: (_, channel, active) =>
              SizedBox.expand(key: ValueKey('home-page-${channel.name}')),
        ),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final outgoing = find.byKey(const ValueKey('channel-recommended'));
      final incoming = find.byKey(const ValueKey('channel-popular'));
      Color? color(Finder tab) =>
          tester.widget<TextButton>(tab).style?.foregroundColor?.resolve({});
      final selectedColor = color(outgoing);
      final inactiveColor = color(incoming);
      final sourceElement = tester.element(outgoing);
      final headerRect = tester.getRect(
        find.byKey(const ValueKey('home-channel-strip')),
      );
      final drag = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('home-channel-swipe'))),
      );
      await drag.moveBy(const Offset(-100, 0));
      await tester.pump();
      await tester.pump();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['channel'],
        isNull,
      );
      expect(color(outgoing), isNot(selectedColor));
      expect(color(incoming), isNot(inactiveColor));
      expect(tester.element(outgoing), same(sourceElement));
      expect(
        tester.getRect(find.byKey(const ValueKey('home-channel-strip'))),
        headerRect,
      );
      await drag.moveBy(const Offset(-140, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['channel'],
        'popular',
      );
      expect(color(incoming), selectedColor);
      expect(tester.element(outgoing), same(sourceElement));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  _workspaceTestWidgets(
    'wide playback fills the tab and restores the browsing layout on return',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 820);
      tester.view.display.size = const Size(1280, 820);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.resetSize);
      final router = _router(
        (_, tab) => SizedBox.expand(key: ValueKey('body-${tab.id}')),
        navigationMode: WorkspaceNavigationMode.multipleTabs,
        customCaption: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      Finder key(String value) => find.byKey(ValueKey(value));
      final toggle = key('workspace-sidebar-toggle');
      final header = key('workspace-integrated-header');
      final tabs = key('workspace-tab-strip');
      final toolbar = key('workspace-tabs-toolbar');
      final home = key('body-home');
      Future<void> expectHomeRestored(Rect expected) async {
        await tester.tap(key('workspace-tab-home'));
        await tester.pump();
        expect(tester.getRect(home), expected);
        await tester.pump(const Duration(milliseconds: 120));
        expect(tester.getRect(home), expected);
        await tester.pumpAndSettle();
        expect(tester.getRect(home), expected);
      }

      void expectLeftAlignedTabs() {
        expect(tester.getRect(tabs).left, tester.getRect(toolbar).left);
        expect(
          tester.getRect(key('new-workspace-tab')).left,
          tester.getRect(tabs).right,
        );
      }

      final toggleRect = tester.getRect(toggle);
      final headerRect = tester.getRect(header);
      final homeRect = tester.getRect(home);
      final sidebar = key('workspace-sidebar-region');
      expectLeftAlignedTabs();
      expect(tester.getSize(sidebar).width, 76);
      expect(
        tester.getRect(key('home-channel-strip')).left,
        closeTo(tester.getRect(key('workspace-search')).right + 10, .1),
      );
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      final video = key('body-tab-1');
      final page = tester.element(video);
      WorkspacePageNavigation.maybeOf(page)?.updateTitle?.call('视频标题');
      tester.binding.scheduleFrame();
      await tester.pumpAndSettle();
      expectLeftAlignedTabs();
      expect(
        find.descendant(of: tabs, matching: find.text('视频标题')),
        findsOneWidget,
      );
      expect(header, findsNothing);
      expect(toggle, findsNothing);
      expect(tester.getSize(sidebar).width, 0);
      expect(key('workspace-media-title'), findsNothing);
      expect(key('workspace-back'), findsNothing);
      expect(key('workspace-playback-home'), findsNothing);
      expect(key('workspace-sidebar-toolbar'), findsNothing);
      final playbackRect = Rect.fromPoints(
        tester.getBottomLeft(toolbar),
        const Offset(1280, 820),
      );
      expect(tester.getRect(video), playbackRect);
      expect(
        tester.widget<ClipRRect>(key('workspace-content-clip')).borderRadius,
        BorderRadius.zero,
      );
      await expectHomeRestored(homeRect);
      expect(tester.getRect(header), headerRect);
      expect(tester.getRect(toggle), toggleRect);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      final collapsedHomeRect = tester.getRect(home);
      await tester.tap(key('workspace-tab-tab-1'));
      await tester.pumpAndSettle();
      expect(tester.element(video), same(page));
      expect(tester.getRect(video), playbackRect);
      await expectHomeRestored(collapsedHomeRect);
      expect(tester.getSize(sidebar).width, 0);
      expect(tester.getRect(toggle), toggleRect);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  _workspaceTestWidgets(
    'wide single-page roots and video share one rounded frame and draggable title',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 820);
      addTearDown(tester.view.reset);
      var drags = 0;
      final router = _router(
        (_, tab) =>
            SizedBox.expand(key: ValueKey('content-${tab.location.path}')),
        customCaption: true,
        onWindowDrag: () => drags++,
        navigationMode: WorkspaceNavigationMode.singlePage,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final mobile =
          defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS;
      final header = find.byKey(const ValueKey('workspace-integrated-header'));
      final title = find.byKey(const ValueKey('workspace-media-title'));
      final top = mobile ? 52.0 : 44.0;
      for (final location in ['/', '/me', '/featured', '/video/BV1234567890']) {
        router.go(location);
        await tester.pumpAndSettle();
        expect(header, findsOneWidget);
        expect(tester.getBottomLeft(header).dy, top);
        expect(
          tester.getTopLeft(find.byKey(ValueKey('content-$location'))).dy,
          top,
        );
        expect(find.byKey(const ValueKey('dual-window-caption')), findsNothing);
        expect(
          find.byKey(const ValueKey('workspace-playback-header')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('workspace-sidebar-toolbar')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey('caption-controls')),
          mobile ? findsNothing : findsOneWidget,
        );
        expect(
          tester
              .widget<ClipRRect>(
                find.byKey(const ValueKey('workspace-content-clip')),
              )
              .borderRadius,
          BorderRadius.circular(18),
        );
        if (location == '/featured') {
          expect(tester.widget<Text>(title).data, '精选');
          expect(
            find.byKey(const ValueKey('workspace-search')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('home-channel-strip')),
            findsNothing,
          );
        }
      }
      final video = tester.element(
        find.byKey(const ValueKey('content-/video/BV1234567890')),
      );
      final longTitle = '很长的视频标题' * 20;
      WorkspacePageNavigation.maybeOf(video)?.updateTitle?.call(longTitle);
      // Metadata normally arrives during the route's build.
      tester.binding.scheduleFrame();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(title).data, longTitle);
      expect(tester.widget<Text>(title).overflow, TextOverflow.ellipsis);
      expect(
        tester
            .getCenter(find.byKey(const ValueKey('workspace-page-heading')))
            .dx,
        closeTo(tester.getCenter(header).dx, .1),
      );
      expect(
        find.byKey(const ValueKey('workspace-return-to-playback')),
        findsNothing,
      );
      if (!mobile) {
        await tester.dragFrom(tester.getCenter(title), const Offset(80, 10));
        expect(drags, 1);
      }
      if (mobile) {
        expect(find.byKey(const ValueKey('workspace-back')), findsNothing);
        expect(
          find.byKey(const ValueKey('workspace-playback-home')),
          findsNothing,
        );
        PlaybackNavigation.maybeOf(video)?.onHome();
      } else {
        await tester.tap(find.byKey(const ValueKey('workspace-playback-home')));
      }
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/featured');
      expect(tester.widget<Text>(title).data, '精选');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
    TargetPlatform.fuchsia,
  ]) {
    for (final mode in WorkspaceNavigationMode.values) {
      _workspaceTestWidgets('$platform workspace chrome in $mode', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final mobile =
            platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS;
        final dual = mode == WorkspaceNavigationMode.dualTabs;
        final single = mode == WorkspaceNavigationMode.singlePage;
        final router = _router(
          (_, tab) =>
              SizedBox.expand(key: ValueKey('body-${tab.location.path}')),
          navigationMode: mode,
          customCaption: true,
          accountBuilder: (_) => const SizedBox(width: 34, height: 34),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        var playbackCreated = false;
        for (final width in [420.0, 1280.0]) {
          tester.view.physicalSize = Size(width, 850);
          for (final location in [
            '/',
            '/video/BV1234567890',
            '/user/123',
            '/search?q=test',
            '/settings',
            '/history',
          ]) {
            router.go(location);
            await tester.pumpAndSettle();
            final playback = location.startsWith('/video/');
            final profile = location.startsWith('/user/');
            final body = tester.element(
              find.byKey(ValueKey('body-${Uri.parse(location).path}')),
            );
            expect(
              PlaybackNavigation.maybeOf(body)?.showInPlayer,
              (platform == TargetPlatform.android && (single || dual)) ||
                  (platform == TargetPlatform.iOS &&
                      ((!single && !dual) || playback)),
            );
            playbackCreated |= playback;
            expect(
              find.byKey(const ValueKey('workspace-tab-strip')),
              mode == WorkspaceNavigationMode.multipleTabs
                  ? findsOneWidget
                  : findsNothing,
            );
            final playbackTab =
                playback && mode == WorkspaceNavigationMode.multipleTabs;
            final integrated = width >= 600 && !playbackTab;
            expect(
              find.byKey(const ValueKey('workspace-integrated-header')),
              integrated ? findsOneWidget : findsNothing,
            );
            final separateCaption = (dual || single) && !mobile && !integrated;
            expect(
              find.byKey(const ValueKey('dual-window-caption')),
              separateCaption ? findsOneWidget : findsNothing,
            );
            if (separateCaption) {
              expect(
                tester
                    .getSize(find.byKey(const ValueKey('dual-window-caption')))
                    .height,
                44,
              );
            }
            final hasBack =
                (profile && integrated) ||
                (dual || single) &&
                    !const ['/', '/settings'].contains(location) &&
                    (!mobile || (!profile && !playback));
            expect(
              find.byKey(const ValueKey('workspace-back')),
              hasBack ? findsOneWidget : findsNothing,
              reason: '$location width=$width',
            );
            // The profile never needs a separate row above its image header.
            expect(
              find.byKey(const ValueKey('workspace-profile-back-header')),
              findsNothing,
            );
            if (hasBack && platform == TargetPlatform.iOS) {
              expect(findMaterialTooltip('返回上一页'), findsOneWidget);
            }
            expect(findMaterialTooltip('关闭播放'), findsNothing);
            expect(
              find.byKey(const ValueKey('workspace-playback-home')),
              (single || dual) && !mobile && playback
                  ? findsOneWidget
                  : findsNothing,
            );
            if (mobile && playback) {
              expect(
                find.byKey(const ValueKey('workspace-playback-header')),
                findsNothing,
              );
            }
            expect(
              findMaterialTooltip('返回播放'),
              dual && playbackCreated && !playback && width < 600
                  ? findsOneWidget
                  : findsNothing,
            );
            expect(
              returnToPlayback,
              !playback && width >= 600 ? findsOneWidget : findsNothing,
            );
            if (!playback && width >= 600) {
              final button = tester.widget<IconButton>(returnToPlayback);
              expect(tester.getSize(returnToPlayback), const Size(46, 44));
              expect(button.onPressed, isNotNull);
              if (integrated) {
                final toggle = find.byKey(
                  const ValueKey('workspace-sidebar-toggle'),
                );
                expect(tester.getSize(toggle), const Size(46, 44));
                expect(tester.widget<IconButton>(toggle).style, button.style);
                expect(
                  tester.getRect(returnToPlayback).right,
                  lessThan(
                    tester
                        .getRect(find.byKey(const ValueKey('workspace-search')))
                        .left,
                  ),
                );
              }
            }
            expect(
              find.byKey(const ValueKey('caption-controls')),
              mobile ? findsNothing : findsOneWidget,
            );
            if (location.startsWith('/video/') ||
                location.startsWith('/user/')) {
              final sidebarToolbar = find.byKey(
                const ValueKey('workspace-sidebar-toolbar'),
              );
              final sidebarToolbarHeight = sidebarToolbar.evaluate().isEmpty
                  ? 0
                  : tester.getSize(sidebarToolbar).height;
              final captionHeight = switch (mode) {
                WorkspaceNavigationMode.multipleTabs => mobile ? 42 : 44,
                _ => mobile ? 0 : 44,
              };
              expect(
                tester.getTopLeft(find.byKey(ValueKey('body-$location'))).dy,
                integrated
                    ? (mobile ? 52 : 44) +
                          (mode == WorkspaceNavigationMode.multipleTabs
                              ? captionHeight
                              : 0)
                    : captionHeight +
                          sidebarToolbarHeight +
                          (width >= 600 && !playbackTab ? 12 : 0),
              );
            }
            expect(tester.takeException(), isNull);
          }
        }
        router.go('/video/BV1234567890');
        await tester.pumpAndSettle();
        router.go('/user/123');
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          dual && platform != TargetPlatform.iOS
              ? '/history'
              : '/video/BV1234567890',
        );
      }, variant: TargetPlatformVariant.only(platform));
    }
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final (initial, entryWidth, defaultTab) in [
      for (final tab in DynamicPageTab.values) ...[
        ('/', 390.0, tab),
        ('/', 1280.0, tab),
        ('/?channel=dynamic', 390.0, tab),
        ('/?channel=dynamic', 1280.0, tab),
        ('/?channel=videoDynamic', 390.0, tab),
        ('/?channel=videoDynamic', 1280.0, tab),
      ],
    ]) {
      _workspaceTestWidgets(
        'dynamic entry preserves explicit and chosen channels from $initial at $entryWidth in $mode with default $defaultTab',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(entryWidth, 844);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final disposed = <String>[];
          final navigationPrefix = entryWidth < 600
              ? 'workspace-bottom'
              : 'workspace-nav';
          final initialChannel =
              Uri.parse(initial).queryParameters['channel'] ?? defaultTab.name;
          final chosenChannel = initialChannel == 'dynamic'
              ? 'videoDynamic'
              : 'dynamic';
          final router = _router(
            (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
            navigationMode: mode,
            initialLocation: initial,
            defaultDynamicTab: defaultTab,
            customCaption: true,
            accountBuilder: (_) => const Icon(Icons.account_circle),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          final root = tester.element(find.byType(_CounterPage));
          await tester.tap(find.text('count 0'));
          await tester.pump();
          if (initial != '/') {
            expect(
              router
                  .routeInformationProvider
                  .value
                  .uri
                  .queryParameters['channel'],
              initialChannel,
            );
            await tester.tap(find.byKey(ValueKey('$navigationPrefix-home')));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.byKey(ValueKey('$navigationPrefix-dynamic')));
          await tester.pumpAndSettle();
          expect(
            router
                .routeInformationProvider
                .value
                .uri
                .queryParameters['channel'],
            initialChannel,
          );
          await tester.tap(find.byKey(ValueKey('channel-$chosenChannel')));
          await tester.pumpAndSettle();
          expect(
            router
                .routeInformationProvider
                .value
                .uri
                .queryParameters['channel'],
            chosenChannel,
          );
          await tester.tap(find.byKey(ValueKey('$navigationPrefix-home')));
          await tester.pumpAndSettle();
          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey('workspace-bottom-dynamic')),
          );
          await tester.pumpAndSettle();
          expect(
            router
                .routeInformationProvider
                .value
                .uri
                .queryParameters['channel'],
            chosenChannel,
          );
          expect(find.byIcon(Icons.account_circle), findsNothing);
          expect(find.byKey(const ValueKey('workspace-search')), findsNothing);
          expect(tester.element(find.byType(_CounterPage)), same(root));
          expect(find.text('count 1'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('workspace-tab-tab-1')),
            findsNothing,
          );
          expect(disposed, isEmpty);
          expect(tester.takeException(), isNull);
        },
      );
    }
    _workspaceTestWidgets(
      '$mode retains caption controls and drag navigation after resizing',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        var windowDrags = 0;
        final router = _router(
          (_, tab) => SizedBox.expand(key: ValueKey('page-${tab.id}')),
          navigationMode: mode,
          customCaption: true,
          onWindowDrag: () => windowDrags++,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        final home = tester.element(find.byKey(const ValueKey('page-home')));
        for (final width in [420.0, 1280.0]) {
          tester.view.physicalSize = Size(width, 850);
          router.go('/history');
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('caption-controls')),
            findsOneWidget,
          );
          expect(
            tester
                .getTopRight(find.byKey(const ValueKey('caption-controls')))
                .dx,
            width,
          );
          // Keep a drag target beside the window controls even when tabs overflow.
          await tester.dragFrom(
            tester
                    .getRect(find.byKey(const ValueKey('caption-controls')))
                    .centerLeft -
                const Offset(12, 0),
            const Offset(40, 0),
          );
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('workspace-common-tools')),
            width >= 600 ? findsOneWidget : findsNothing,
          );
          await _back(tester);
          await tester.pumpAndSettle();
          expect(
            tester.element(find.byKey(const ValueKey('page-home'))),
            same(home),
          );
          expect(tester.takeException(), isNull);
        }
        expect(windowDrags, 2);
      },
    );
  }

  for (final (width, platform, prefix) in [
    (390.0, TargetPlatform.android, 'workspace-bottom'),
    (1280.0, TargetPlatform.windows, 'workspace-nav'),
  ]) {
    _workspaceTestWidgets(
      'dual $prefix closes the browsing stack and retains playback',
      (tester) async {
        final size = Size(width, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.display.size = size;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.display.resetSize);
        addTearDown(tester.view.resetPhysicalSize);
        final disposed = <String>[];
        final router = _router(
          (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
          navigationMode: WorkspaceNavigationMode.dualTabs,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        final root = tester.element(find.byType(_CounterPage));

        router.go('/video/BV1234567890');
        await tester.pumpAndSettle();
        final playback = tester.element(find.byType(_CounterPage));
        router.go('/user/42');
        await tester.pumpAndSettle();
        final profile = tester.element(find.byType(_CounterPage));
        router.go('/article/123');
        await tester.pumpAndSettle();
        final article = tester.element(find.byType(_CounterPage));
        expect(profile.mounted, isTrue);

        if (platform == TargetPlatform.android) {
          // History exposes the compact navigation while nested details are
          // still retained in the browsing stack.
          router.go('/history');
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(ValueKey('$prefix-dynamic')));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['channel'],
          'dynamic',
        );
        expect(tester.element(find.byType(_CounterPage)), same(root));
        expect(profile.mounted, isFalse);
        expect(article.mounted, isFalse);
        expect(playback.mounted, isTrue);
        expect(
          disposed,
          unorderedEquals([
            'tab-2',
            'tab-3',
            if (platform == TargetPlatform.android) 'tab-4',
          ]),
        );
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  _workspaceTestWidgets(
    'Android dual playback hides its header and closes through system back',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final disposed = <String>[];
      final router = _router(
        (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
        navigationMode: WorkspaceNavigationMode.dualTabs,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.text('count 0'));
      await tester.pump();
      final browse = tester.element(find.byType(_CounterPage));
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
      expect(findMaterialTooltip('返回上一视频'), findsNothing);
      expect(findMaterialTooltip('关闭播放'), findsNothing);
      await tester.tap(find.text('count 0'));
      await tester.pump();
      final playback = tester.element(find.byType(_CounterPage));
      for (final size in const [
        Size(390, 844),
        Size(844, 390),
        Size(1080, 844),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.byType(_CounterPage), findsOneWidget);
        expect(
          find.byType(_CounterPage, skipOffstage: false),
          findsNWidgets(2),
        );
        expect(tester.element(find.byType(_CounterPage)), same(playback));
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        expect(findMaterialTooltip('返回上一视频'), findsNothing);
        expect(findMaterialTooltip('关闭播放'), findsNothing);
        expect(tester.takeException(), isNull);
      }
      tester.view.physicalSize = const Size(390, 844);
      router.go('/');
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(_CounterPage)), same(browse));
      expect(find.text('count 1'), findsOneWidget);
      expect(findMaterialTooltip('返回上一视频'), findsNothing);
      await tester.tap(findMaterialTooltip('返回播放'));
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(_CounterPage)), same(playback));
      expect(find.text('count 1'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(find.byType(_CounterPage)), same(browse));
      expect(disposed, ['tab-1']);
      expect(findMaterialTooltip('返回播放'), findsNothing);
      expect(findMaterialTooltip('关闭播放'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  _workspaceTestWidgets(
    'window deactivation cancels repeats and requires fresh modifiers',
    (tester) async {
      final router = _router((_, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.text('page home'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.text('page home'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      // The Windows workaround clears modifiers on blur; a fresh press resumes
      // the shortcut instead of trusting the potentially stale framework cache.
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
    },
  );
  _workspaceTestWidgets(
    'configured tab cycling repeats across page activation',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        shortcuts: const ShortcutSettings.defaults(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.text('page home'), findsOneWidget);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.text('page tab-2'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    },
  );

  _workspaceTestWidgets(
    'Apple default tab commands dispatch in the workspace',
    (tester) async {
      final shortcuts = defaultShortcuts;
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        shortcuts: shortcuts,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(routerConfig: router, shortcuts: shortcuts),
      );
      await tester.pumpAndSettle();
      if (workspaceHeaderVisible) {
        expect(findMaterialTooltip('新建标签页（⌘ Command+T）'), findsOneWidget);
      }
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
      }
      expect(find.text('page tab-2'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('page tab-2'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      expect(find.text('page tab-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS, TargetPlatform.iOS}),
  );
  for (final mode in [
    'custom',
    'master disabled',
    'action disabled',
    'unbound',
  ]) {
    _workspaceTestWidgets('tab cycling respects $mode configuration', (
      tester,
    ) async {
      var shortcuts = const ShortcutSettings.defaults().withKeys(
        ShortcutAction.nextTab,
        ['Alt+K'],
      );
      shortcuts = switch (mode) {
        'master disabled' => shortcuts.withEnabled(false),
        'action disabled' => shortcuts.withActionEnabled(
          ShortcutAction.nextTab,
          false,
        ),
        'unbound' => shortcuts.withKeys(ShortcutAction.nextTab, []),
        _ => shortcuts,
      };
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        shortcuts: shortcuts,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(routerConfig: router, shortcuts: shortcuts),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      expect(
        find.text(mode == 'custom' ? 'page home' : 'page tab-1'),
        findsOneWidget,
      );
    });
  }

  _workspaceTestWidgets(
    'background page navigation updates its tab without selecting it',
    (tester) async {
      final navigation = <String, ValueChanged<Uri>>{};
      final router = _router(
        (_, tab) => Builder(
          builder: (context) {
            navigation[tab.id] = WorkspacePageNavigation.maybeOf(context)!
                .navigate;
            return Text('page ${tab.id} ${tab.location.path}');
          },
        ),
        initialLocation: '/video/BV1234567890?queue=fixture',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/search?q=still-reading');
      await tester.pumpAndSettle();
      navigation['tab-1']!(Uri.parse('/video/BV0987654321?queue=fixture'));
      await tester.pumpAndSettle();
      expect(find.text('page tab-2 /search'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, '/search');
      expect(
        router.routeInformationProvider.value.uri.queryParameters['q'],
        'still-reading',
      );
      expect(find.byKey(const ValueKey('workspace-tab-tab-3')), findsNothing);
      await _back(tester);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1 /video/BV0987654321'), findsOneWidget);
      expect(
        router.routeInformationProvider.value.uri.queryParameters['queue'],
        'fixture',
      );
      navigation['tab-1']!(Uri.parse('/video/BV1234567890?queue=fixture'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/video/BV1234567890',
      );
      expect(find.byKey(const ValueKey('workspace-tab-tab-3')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'mobile Back closes separate tabs through the page button and system route',
    (tester) async {
      final router = _router(
        (_, tab) => Builder(
          builder: (context) => TextButton(
            onPressed: PlaybackNavigation.maybeOf(context)?.onBack,
            child: Text('back from ${tab.location.path}'),
          ),
        ),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      for (final path in ['/video/A', '/user/42', '/history', '/user/42']) {
        router.go(path);
        await tester.pumpAndSettle();
      }
      final profile = tester.element(find.text('back from /user/42'));
      await tester.tap(find.text('back from /user/42'));
      await tester.pumpAndSettle();
      expect(profile.mounted, isFalse);
      final video = tester.element(find.text('back from /video/A'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(video.mounted, isFalse);
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(
        find.text('back from /history', skipOffstage: false),
        findsOneWidget,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  _workspaceTestWidgets(
    'workspace back restores state without closing pages and handles system back',
    (tester) async {
      final disposed = <String>[];
      final router = _router(
        (context, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-tab-strip')), findsOneWidget);
      expect(
        tester.getCenter(find.byKey(const ValueKey('workspace-search'))).dy,
        tester
                .getBottomLeft(
                  find.byKey(const ValueKey('workspace-tabs-toolbar')),
                )
                .dy +
            22,
      );
      expect(find.byKey(const ValueKey('new-workspace-tab')), findsOneWidget);
      await tester.tap(find.text('count 0'));
      router.go('/search?q=test');
      await tester.pumpAndSettle();
      await tester.tap(find.text('count 0'));
      await tester.pump();
      await tester.tap(find.text('count 1'));
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      await _back(tester);
      await tester.pumpAndSettle();
      expect(find.text('count 2'), findsOneWidget);
      expect(disposed, isEmpty);
      expect(router.routeInformationProvider.value.uri.path, '/search');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('count 1'), findsOneWidget);
      expect(disposed, isEmpty);
      expect(find.byKey(const ValueKey('workspace-back')), findsNothing);
      expect(await router.routerDelegate.popRoute(), isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'a dual deep link can close playback and modal back stays in the page',
    (tester) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        navigationMode: WorkspaceNavigationMode.dualTabs,
        initialLocation: '/video/BV1234567890',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final context = tester.element(find.text('page tab-1'));
      final dialog = showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('modal')),
      );
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await dialog;
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
  ]) {
    _workspaceTestWidgets(
      '$platform default mode is stable across window resizing',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 850);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final disposed = <String>[];
        final router = _router(
          (context, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
          navigationMode: null,
          customCaption: true,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        await tester.tap(find.text('count 0'));
        router.go('/search?q=test');
        await tester.pumpAndSettle();
        await tester.tap(find.text('count 0'));
        await tester.pump();
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        tester.view.physicalSize = const Size(1280, 850);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        expect(find.text('count 1'), findsOneWidget);
        tester.view.physicalSize = const Size(420, 850);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        expect(find.text('count 1'), findsOneWidget);
        expect(disposed, isEmpty);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('count 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'live section header preserves the root and last section in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final disposed = <String>[];
        final router = _router(
          (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
          navigationMode: mode,
          initialLocation: '/?channel=live&section=我的关注',
          customCaption: true,
          accountBuilder: (_) => const Icon(Icons.account_circle),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        final root = tester.element(find.byType(_CounterPage));
        await tester.tap(find.text('count 0'));
        await tester.pump();
        await tester.tap(
          find.byKey(const ValueKey('workspace-live-section-观看记录')),
        );
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['section'],
          '观看记录',
        );
        expect(
          router.routeInformationProvider.value.uri.queryParameters['tab'],
          'home',
        );
        expect(tester.element(find.byType(_CounterPage)), same(root));
        expect(find.byKey(const ValueKey('workspace-back')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('workspace-nav-home')));
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workspace-bottom-live')),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('channel-live')));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['section'],
          '观看记录',
        );
        tester.view.physicalSize = const Size(1280, 844);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workspace-live-section-观看记录')),
          findsOneWidget,
        );
        expect(tester.element(find.byType(_CounterPage)), same(root));
        expect(find.text('count 1'), findsOneWidget);
        expect(disposed, isEmpty);
        router.go('/?channel=live');
        await tester.pumpAndSettle();
        final recommended = find.byKey(
          const ValueKey('workspace-live-section-推荐直播'),
        );
        expect(
          tester
              .widget<TextButton>(recommended)
              .style
              ?.foregroundColor
              ?.resolve({}),
          Theme.of(tester.element(recommended)).colorScheme.primary,
        );
        await tester.tap(find.byKey(const ValueKey('workspace-nav-home')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('workspace-nav-live')));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['section'],
          '推荐直播',
        );
        expect(tester.element(find.byType(_CounterPage)), same(root));
        expect(tester.takeException(), isNull);
      },
    );
  }

  _workspaceTestWidgets(
    'multiple tabs can go back through visits without closing pages',
    (tester) async {
      final router = _router((_, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/search?q=test');
      await tester.pumpAndSettle();
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
      await tester.pumpAndSettle();
      await _back(tester);
      await tester.pumpAndSettle();
      expect(find.text('page tab-2'), findsOneWidget);
      await _back(tester);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [420.0, 700.0]) {
    _workspaceTestWidgets(
      'home channel strip scrolls to its final tab using a mouse wheel at width $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 850);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final router = _router(
          (_, tab) =>
              Text('channel ${tab.location.queryParameters['channel']}'),
          navigationMode: WorkspaceNavigationMode.multipleTabs,
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          InputTestApp.router(
            theme: ThemeData(platform: TargetPlatform.windows),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child ?? const SizedBox.shrink(),
            ),
            routerConfig: router,
          ),
        );
        await tester.pumpAndSettle();
        final strip = find.byKey(const ValueKey('home-channel-strip'));
        final scrollable = tester.state<ScrollableState>(
          find.descendant(of: strip, matching: find.byType(Scrollable)),
        );
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(strip),
            scrollDelta: const Offset(0, 2000),
          ),
        );
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, scrollable.position.maxScrollExtent);
        final favorites = find.byKey(const ValueKey('channel-categories'));
        expect(favorites.hitTestable(), findsOneWidget);
        await tester.tap(favorites);
        await tester.pumpAndSettle();
        expect(find.text('channel categories'), findsOneWidget);
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: tester.getCenter(strip),
            scrollDelta: const Offset(0, -2000),
          ),
        );
        await tester.pumpAndSettle();
        expect(scrollable.position.pixels, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  _workspaceTestWidgets(
    'keyboard closes tabs after a mouse click unfocuses search',
    (tester) async {
      final router = _router((context, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      for (var index = 0; index < 2; index++) {
        await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      final editor = tester.widget<EditableText>(find.byType(EditableText));
      expect(editor.focusNode.hasFocus, isTrue);
      await tester.tap(find.text('page tab-2'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(editor.focusNode.hasFocus, isFalse);

      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page tab-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page home'), findsOneWidget);
    },
  );

  for (final (name, settings) in [
    (
      'custom binding',
      const ShortcutSettings.defaults().withKeys(ShortcutAction.closeTab, [
        'Ctrl+Q',
      ]),
    ),
    (
      'disabled action',
      const ShortcutSettings.defaults().withActionEnabled(
        ShortcutAction.closeTab,
        false,
      ),
    ),
    (
      'disabled shortcuts',
      const ShortcutSettings.defaults().withEnabled(false),
    ),
    (
      'unbound action',
      const ShortcutSettings.defaults().withKeys(ShortcutAction.closeTab, []),
    ),
  ]) {
    _workspaceTestWidgets('unfocused workspace respects $name', (tester) async {
      final router = _router(
        (context, tab) => Text('page ${tab.id}'),
        shortcuts: settings,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyQ);
      expect(
        find.text(
          settings.actionFor('Ctrl+Q') == ShortcutAction.closeTab
              ? 'page home'
              : 'page tab-1',
        ),
        findsOneWidget,
      );
    });
  }

  _workspaceTestWidgets(
    'new tabs respect editors and workspace commands respect modal routes',
    (tester) async {
      final router = _router(
        (context, tab) => Text('page ${tab.id}'),
        shortcuts: const ShortcutSettings.defaults(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      expect(find.text('page tab-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      await tester.tap(find.text('page tab-1'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();

      for (final requestFocus in [false, true]) {
        final context = tester.element(find.text('page tab-1'));
        final dialog = showDialog<void>(
          context: context,
          requestFocus: requestFocus,
          builder: (_) => const AlertDialog(content: Text('modal')),
        );
        await tester.pumpAndSettle();
        await _shortcut(tester, LogicalKeyboardKey.keyW);
        await _shortcut(tester, LogicalKeyboardKey.keyT);
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kBackMouseButton,
        );
        await pointer.down(tester.getCenter(find.text('modal')));
        await pointer.up();
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('workspace-tab-tab-1')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
        Navigator.of(context, rootNavigator: true).pop();
        await dialog;
        await tester.pumpAndSettle();
      }
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      expect(find.text('page tab-2'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page home'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('workspace-search')));
      await tester.pumpAndSettle();
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page home'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-3')), findsNothing);

      await tester.pumpWidget(const InputTestApp(home: Text('replacement')));
      await tester.pumpAndSettle();
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('replacement'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in WorkspaceNavigationMode.values) {
    for (final (key, button) in [
      ('MouseBack', kBackMouseButton),
      ('MouseForward', kForwardMouseButton),
    ]) {
      _workspaceTestWidgets('$key closes pages with editor focus in $mode', (
        tester,
      ) async {
        final router = _router(
          (_, tab) => Column(
            children: [
              Text('page ${tab.id}'),
              TextField(key: ValueKey('composer-${tab.id}')),
            ],
          ),
          navigationMode: mode,
          shortcuts: const ShortcutSettings.defaults().withKeys(
            ShortcutAction.closeTab,
            ['Ctrl+W', key],
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        router.go('/search?q=retained');
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('composer-tab-1')),
          'retained draft',
        );
        router.go('/history');
        await tester.pumpAndSettle();
        final composer = find.byKey(const ValueKey('composer-tab-2'));
        await tester.enterText(composer, 'current draft');
        await tester.pump();
        final editor = tester.widget<EditableText>(
          find.descendant(of: composer, matching: find.byType(EditableText)),
        );
        expect(editor.focusNode.hasFocus, isTrue);

        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: button,
        );
        await pointer.down(tester.getCenter(composer));
        await tester.pumpAndSettle();
        if (mode == WorkspaceNavigationMode.dualTabs) {
          // Closing the browsing slot is a no-op; explicit playback remains
          // closable using the same custom side-button binding.
          expect(find.text('page tab-2'), findsOneWidget);
          await pointer.up();
          router.go('/video/BV1234567890');
          await tester.pumpAndSettle();
          final playbackComposer = find.byKey(const ValueKey('composer-tab-3'));
          await tester.enterText(playbackComposer, 'video draft');
          await pointer.down(tester.getCenter(playbackComposer));
          await pointer.up();
          await tester.pumpAndSettle();
          expect(find.text('page tab-2'), findsOneWidget);
          expect(find.text('current draft'), findsOneWidget);
          expect(find.byKey(const ValueKey('composer-tab-3')), findsNothing);
          return;
        }
        expect(find.text('page tab-1'), findsOneWidget);
        expect(find.text('page tab-2'), findsNothing);
        expect(find.text('retained draft'), findsOneWidget);
        // Holding the side button across the rebuild must not close again.
        await pointer.moveTo(tester.getCenter(find.text('page tab-1')));
        await tester.pumpAndSettle();
        expect(find.text('page tab-1'), findsOneWidget);
        await pointer.up();

        final search = find.byKey(const ValueKey('workspace-search'));
        await tester.tap(search);
        await tester.pumpAndSettle();
        final searchEditor = tester.widget<EditableText>(
          find.descendant(of: search, matching: find.byType(EditableText)),
        );
        expect(searchEditor.focusNode.hasFocus, isTrue);
        await pointer.down(tester.getCenter(search));
        await pointer.up();
        await tester.pumpAndSettle();
        expect(find.text('page home'), findsOneWidget);

        await pointer.down(tester.getCenter(find.text('page home')));
        await pointer.up();
        await tester.pumpAndSettle();
        expect(find.text('page home'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (action, key) in [
    (ShortcutAction.closeTab, 'W'),
    (ShortcutAction.closeTab, 'F8'),
    (ShortcutAction.newTab, 'MouseBack'),
  ]) {
    _workspaceTestWidgets('$action with $key still reserves editor input', (
      tester,
    ) async {
      final router = _router(
        (_, tab) => Text('page ${tab.id}'),
        shortcuts: const ShortcutSettings.defaults()
            .withKeys(ShortcutAction.closeTab, ['Ctrl+W'])
            .withKeys(action, [key]),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('workspace-search'));
      await tester.enterText(search, 'draft');
      await tester.pump();
      if (key == 'MouseBack') {
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kBackMouseButton,
        );
        await pointer.down(tester.getCenter(search));
        await pointer.up();
      } else {
        await tester.sendKeyEvent(
          key == 'W' ? LogicalKeyboardKey.keyW : LogicalKeyboardKey.f8,
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('page tab-1'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      expect(find.text('draft'), findsOneWidget);
    });
  }

  for (final enabled in [true, false]) {
    _workspaceTestWidgets(
      'mouse side key closes the active tab when enabled=$enabled',
      (tester) async {
        final router = _router(
          (context, tab) => Text('page ${tab.id}'),
          shortcuts: const ShortcutSettings.defaults().withActionEnabled(
            ShortcutAction.closeTab,
            enabled,
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('workspace-search'));
        await tester.tap(search);
        await tester.pumpAndSettle();
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kBackMouseButton,
        );
        await pointer.down(tester.getCenter(search));
        await pointer.up();
        await tester.pumpAndSettle();
        expect(find.text(enabled ? 'page home' : 'page tab-1'), findsOneWidget);
        if (enabled) {
          await pointer.down(tester.getCenter(find.text('page home')));
          await pointer.up();
          await tester.pumpAndSettle();
          expect(find.text('page home'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'settings keep their category under the wide toolbar without an extra tab in $mode',
      (tester) async {
        final router = _router(
          (context, tab) => Text(
            'page ${tab.id} ${tab.location.queryParameters['section'] ?? 'none'}',
          ),
          navigationMode: mode,
          accountBuilder: (_) => const Icon(Icons.account_circle),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        router.go('/settings');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('channel-recommended')), findsNothing);
        expect(
          find.byKey(const ValueKey('workspace-common-tools')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.account_circle), findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings-category-strip')),
          findsNothing,
        );
        router.go('/settings?section=shortcuts');
        await tester.pumpAndSettle();
        expect(find.text('page home shortcuts'), findsOneWidget);
        expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('workspace-nav-home')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('channel-recommended')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('workspace-nav-settings')));
        await tester.pumpAndSettle();
        expect(find.text('page home shortcuts'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('workspace-common-tools')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
        router.go('/search?q=category-memory');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('workspace-nav-settings')));
        await tester.pumpAndSettle();
        expect(find.text('page home shortcuts'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('workspace-common-tools')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
    _workspaceTestWidgets(
      'root destinations select only their own entry and keep four narrow links in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final disposed = <String>[];
        final router = _router(
          (_, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
          navigationMode: mode,
          customCaption: true,
          accountBuilder: (_) => const Icon(Icons.account_circle),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(InputTestApp.router(routerConfig: router));
        await tester.pumpAndSettle();
        final root = tester.element(find.byType(_CounterPage));
        await tester.tap(find.text('count 0'));
        await tester.pump();
        for (final (path, selected) in [
          ('/messages', 'messages'),
          ('/downloads', 'downloads'),
          ('/settings', 'settings'),
          ('/me', 'mine'),
        ]) {
          tester.view.physicalSize = const Size(1280, 844);
          router.go(path);
          await tester.pumpAndSettle();
          for (final entry in [
            'home',
            'dynamic',
            'live',
            'mine',
            'messages',
            'downloads',
            'settings',
          ]) {
            final semantics = find.descendant(
              of: find.byKey(ValueKey('workspace-nav-$entry')),
              matching: find.byType(Semantics),
            );
            expect(
              tester
                  .widgetList<Semantics>(semantics)
                  .map((widget) => widget.properties.selected)
                  .whereType<bool>(),
              [entry == selected],
            );
          }
          final tools = selected == 'mine' ? findsNothing : findsOneWidget;
          expect(find.byKey(const ValueKey('workspace-common-tools')), tools);
          expect(find.byIcon(Icons.account_circle), tools);
          expect(
            find.byKey(const ValueKey('workspace-page-title')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('workspace-tab-tab-1')),
            findsNothing,
          );
          expect(tester.element(find.byType(_CounterPage)), same(root));
          tester.view.physicalSize = const Size(390, 844);
          await tester.pumpAndSettle();
          final bottom = find.byKey(
            const ValueKey('workspace-bottom-navigation'),
          );
          expect(tester.getSize(bottom).height, 52);
          if (const {'messages', 'downloads', 'settings'}.contains(selected)) {
            expect(find.byType(NavigationBar), findsNothing);
            final flags = tester
                .widgetList<Semantics>(
                  find.descendant(of: bottom, matching: find.byType(Semantics)),
                )
                .map((widget) => widget.properties.selected)
                .whereType<bool>();
            expect(flags, [false, false, false, false]);
          } else {
            expect(find.byType(NavigationBar), findsOneWidget);
          }
          expect(
            find.byKey(const ValueKey('workspace-bottom-live')),
            findsNothing,
          );
          for (final entry in ['home', 'featured', 'dynamic', 'mine']) {
            expect(
              find.byKey(ValueKey('workspace-bottom-$entry')).hitTestable(),
              findsOneWidget,
            );
          }
          expect(find.text('count 1'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: path);
        }
        expect(disposed, isEmpty);
      },
    );
  }
  _workspaceTestWidgets(
    'browse tabs preserve page state and dispose closed pages',
    (tester) async {
      final disposed = <String>[];
      final router = _router(
        (context, tab) => _CounterPage(tab: tab, onDispose: disposed.add),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('count 0'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      expect(find.text('count 0'), findsOneWidget);
      await tester.tap(find.text('count 0'));
      await tester.pump();
      await tester.tap(find.text('count 1'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
      await tester.pumpAndSettle();
      expect(find.text('count 1'), findsOneWidget);
      expect(disposed, isEmpty);
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('count 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('count 1'), findsOneWidget);
      expect(disposed, ['tab-1']);
      expect(
        find.byKey(const ValueKey('close-workspace-tab-home')),
        findsNothing,
      );
    },
  );

  _workspaceTestWidgets(
    'keyboard creates, cycles and closes tabs without closing home',
    (tester) async {
      final router = _router((context, tab) => Text('page ${tab.id}'));
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyT);
      expect(find.text('page tab-2'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.tab);
      expect(find.text('page home'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.tab, shift: true);
      expect(find.text('page tab-2'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page tab-1'), findsOneWidget);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      await _shortcut(tester, LogicalKeyboardKey.keyW);
      expect(find.text('page home'), findsOneWidget);
    },
  );

  _workspaceTestWidgets(
    'hidden video pages stay mounted until explicitly closed',
    (tester) async {
      final mounted = <String>{};
      final router = _router(
        (context, tab) => tab.isVideo
            ? _VideoOwner(id: tab.id, mountedOwners: mounted)
            : Text('page ${tab.id}'),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      router.go('/video/BV1234567890');
      await tester.pumpAndSettle();
      expect(mounted, {'tab-1'});
      router.go('/video/BV0987654321');
      await tester.pumpAndSettle();
      expect(mounted, {'tab-1', 'tab-2'});
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(mounted, {'tab-1', 'tab-2'});
      await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
      await tester.pumpAndSettle();
      expect(mounted, {'tab-1', 'tab-2'});
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(mounted, {'tab-2'});
    },
  );

  _workspaceTestWidgets(
    'narrow caption controls and many tabs fit and selected tab is visible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final router = _router(
        (context, tab) => Text('page ${tab.id}'),
        customCaption: true,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();
      for (var index = 0; index < 18; index++) {
        await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
        await tester.pumpAndSettle();
      }
      expect(find.text('page tab-15'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('workspace-tab-tab-15')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(
        tester.getTopRight(find.byKey(const ValueKey('caption-controls'))).dx,
        420,
      );
    },
  );
}

void _workspaceTestWidgets(
  String description,
  WidgetTesterCallback callback, {
  TargetPlatformVariant? variant,
}) => testWidgets(
  description,
  callback,
  variant: variant ?? TargetPlatformVariant.only(TargetPlatform.windows),
);

Future<void> _clickTab(WidgetTester tester, Finder tab, String method) async {
  final buttons = switch (method) {
    'middle' => kMiddleMouseButton,
    'right' => kSecondaryMouseButton,
    _ => kPrimaryMouseButton,
  };
  await tester.tap(tab, kind: PointerDeviceKind.mouse, buttons: buttons);
  if (method == 'double') {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(tab, kind: PointerDeviceKind.mouse, buttons: buttons);
  }
  await tester.pumpAndSettle();
}

GoRouter _router(
  WorkspacePageBuilder builder, {
  bool customCaption = false,
  WidgetBuilder? accountBuilder,
  VoidCallback? onWindowDrag,
  ShortcutSettings shortcuts = const ShortcutSettings.defaults(),
  WorkspaceNavigationMode? navigationMode =
      WorkspaceNavigationMode.multipleTabs,
  String initialLocation = '/',
  DynamicPageTab defaultDynamicTab = DynamicPageTab.dynamic,
  bool closeTabOnMiddleClick = false,
  bool closeTabOnRightClick = false,
  bool closeTabOnDoubleClick = false,
}) => GoRouter(
  observers: [],
  initialLocation: initialLocation,
  routes: [
    ShellRoute(
      observers: [],
      builder: (context, state, child) => ProviderScope(
        child: BiliAppShell(
          shortcuts: shortcuts,
          navigationMode: navigationMode,
          closeTabOnMiddleClick: closeTabOnMiddleClick,
          closeTabOnRightClick: closeTabOnRightClick,
          closeTabOnDoubleClick: closeTabOnDoubleClick,
          location: state.uri.toString(),
          accountBuilder: accountBuilder,
          pageBuilder: (context, tab) => tab.location.path == '/search'
              ? ProviderScope(
                  overrides: [
                    searchRepositoryProvider.overrideWithValue(
                      _ShellSearchRepository(),
                    ),
                  ],
                  child: Builder(
                    builder: (context) => WorkspacePageHeader.wrap(
                      context,
                      builder(context, tab),
                    ),
                  ),
                )
              : builder(context, tab),
          windowControlsBuilder: customCaption && workspaceHeaderVisible
              ? (_) => const SizedBox(
                  key: ValueKey('caption-controls'),
                  width: 138,
                  height: 42,
                )
              : null,
          dragRegionBuilder: customCaption && workspaceHeaderVisible
              ? (_, child) => GestureDetector(
                  key: const ValueKey('caption-drag-region'),
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) => onWindowDrag?.call(),
                  child: child,
                )
              : null,
          defaultDynamicTab: defaultDynamicTab,
          child: child,
        ),
      ),
      routes: [
        for (final path in [
          '/',
          '/video/:bvid',
          '/pgc/:id',
          '/live/:id',
          '/offline/:id',
          '/user/:mid',
          '/article/:id',
          '/search',
          '/settings',
          '/history',
          '/messages',
          '/downloads',
          '/me',
          '/featured',
        ])
          GoRoute(path: path, builder: (_, state) => const SizedBox.shrink()),
      ],
    ),
  ],
);

final class _ShellSearchRepository implements SearchRepository {
  @override
  Future<SearchPage> search({
    required String query,
    required int page,
    required SearchCategory category,
    required SearchOrder order,
    required SearchDuration duration,
    required SearchUserType userType,
    SearchVideoZone videoZone = SearchVideoZone.any,
    SearchArticleZone articleZone = SearchArticleZone.any,
    SearchPublicationRange? publicationRange,
    required RequestCancellation cancellation,
  }) async => SearchPage(items: [], hasMore: false);
}

Future<void> _back(WidgetTester tester) async {
  final button = find.byKey(const ValueKey('workspace-back'));
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await tester.binding.handlePopRoute();
  }
}

Future<void> _shortcut(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(key);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

class _CounterPage extends StatefulWidget {
  const _CounterPage({required this.tab, required this.onDispose});
  final WorkspaceTab tab;
  final ValueChanged<String> onDispose;
  @override
  State<_CounterPage> createState() => _CounterPageState();
}

class _CounterPageState extends State<_CounterPage> {
  int count = 0;
  @override
  void dispose() {
    widget.onDispose(widget.tab.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => count++),
      child: Text('count $count'),
    ),
  );
}

class _VideoOwner extends StatefulWidget {
  const _VideoOwner({required this.id, required this.mountedOwners});
  final String id;
  final Set<String> mountedOwners;
  @override
  State<_VideoOwner> createState() => _VideoOwnerState();
}

class _VideoOwnerState extends State<_VideoOwner> {
  @override
  void initState() {
    super.initState();
    widget.mountedOwners.add(widget.id);
  }

  @override
  void dispose() {
    widget.mountedOwners.remove(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
