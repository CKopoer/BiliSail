import 'dart:async';

import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/workspace_tabs.dart';
import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/core/presentation/predictive_back_region.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/app_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/input_test_app.dart';
import '../support/system_back_gesture.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final view = binding.platformDispatcher.views.single;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 844);
    addTearDown(view.resetDevicePixelRatio);
    addTearDown(view.resetPhysicalSize);
  });

  for (final mode in WorkspaceNavigationMode.values) {
    for (final edge in SwipeEdge.values) {
      testWidgets(
        'predictive Back setting disables preview but preserves Back in $mode from $edge',
        (tester) async {
          final enabled = ValueNotifier(false);
          addTearDown(enabled.dispose);
          final router = _router(
            mode: mode,
            predictiveBackEnabled: enabled,
            builder: (_, tab) => _PageProbe(tab: tab, disposed: []),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          router.go('/video/A');
          await tester.pumpAndSettle();
          final video = find.byKey(const ValueKey('page-surface-/video/A'));
          final element = tester.element(video);
          final bounds = tester.getRect(video);
          expect(
            await systemBackGesture(tester, 'startBackGesture', edge: edge),
            isFalse,
          );
          await systemBackGesture(
            tester,
            'updateBackGestureProgress',
            progress: .5,
            edge: edge,
          );
          await tester.pump();
          expect(tester.getRect(video), bounds);
          expect(find.byKey(const ValueKey('page-surface-/')), findsNothing);
          await systemBackGesture(tester, 'cancelBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/video/A');
          enabled.value = true;
          await tester.pumpAndSettle();
          expect(tester.element(video), same(element));
          expect(
            await systemBackGesture(tester, 'startBackGesture', edge: edge),
            isTrue,
          );
          await systemBackGesture(
            tester,
            'updateBackGestureProgress',
            progress: .5,
            edge: edge,
          );
          await tester.pump();
          expect(tester.getRect(video), isNot(bounds));
          // Disable during a preview: discard it and any late confirmation.
          enabled.value = false;
          await tester.pumpAndSettle();
          expect(tester.getRect(video), bounds);
          await systemBackGesture(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/video/A');
          expect(tester.element(video), same(element));
          // A fresh system gesture still returns through the ordinary path.
          expect(
            await systemBackGesture(tester, 'startBackGesture', edge: edge),
            isFalse,
          );
          await systemBackGesture(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final target in ['/video/A', '/user/42']) {
      testWidgets(
        'My keeps its own chrome through Back from $target in $mode',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final router = _router(
            mode: mode,
            accountBuilder: (_) =>
                const SizedBox(key: ValueKey('test-account-avatar')),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          router.go('/me');
          await tester.pumpAndSettle();
          final mine = tester.element(find.text('page /me'));
          final mineBounds = tester.getRect(find.text('page /me'));
          expect(
            find.byKey(const ValueKey('workspace-common-tools')),
            findsNothing,
          );
          router.go(target);
          await tester.pumpAndSettle();
          expect(await systemBackGesture(tester, 'startBackGesture'), isTrue);
          await systemBackGesture(
            tester,
            'updateBackGestureProgress',
            progress: 0.5,
          );
          await tester.pumpAndSettle();
          expect(tester.element(find.text('page /me')), same(mine));
          expect(
            find.byKey(const ValueKey('workspace-common-tools')),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('test-account-avatar')),
            findsNothing,
          );
          expect(find.byKey(const ValueKey('workspace-search')), findsNothing);
          await systemBackGesture(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/me');
          expect(tester.element(find.text('page /me')), same(mine));
          expect(tester.getRect(find.text('page /me')), mineBounds);
          expect(
            find.byKey(const ValueKey('workspace-common-tools')),
            findsNothing,
          );
          expect(find.byKey(const ValueKey('workspace-search')), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  testWidgets('media history UI stays within the shared 16 page limit', (
    tester,
  ) async {
    final disposed = <String>[];
    final router = _router(
      builder: (_, tab) => _PageProbe(tab: tab, disposed: disposed),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final home = tester.element(find.text('page /'));
    for (var visit = 0; visit < 22; visit++) {
      router.go('/video/video-$visit');
      await tester.pumpAndSettle();
      expect(
        find.byType(_PageProbe, skipOffstage: false).evaluate().length,
        lessThanOrEqualTo(WorkspaceTabs.maximumTabs),
      );
      expect(home.mounted, isTrue);
    }
    await systemBackGesture(tester, 'startBackGesture');
    await tester.pump();
    expect(find.text('page /video/video-20'), findsOneWidget);
    await systemBackGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/video/video-21');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final mode in WorkspaceNavigationMode.values) {
    for (final (size, ratio, inset, enabled) in const [
      (Size(390, 844), 1.0, 0.0, true),
      (Size(599, 844), 2.0, 0.0, true),
      (Size(600, 844), 1.0, 0.0, false),
      (Size(844, 390), 1.0, 0.0, false),
      (Size(1280, 800), 2.0, 0.0, false),
      (Size(1600, 1000), 1.0, 0.0, false),
      (Size(630, 844), 2.0, 16.0, true),
      (Size(632, 844), 2.0, 16.0, false),
    ]) {
      for (final edge in SwipeEdge.values) {
        testWidgets(
          'predictive Back matches bottom navigation at $size DPR=$ratio '
          'inset=$inset in $mode from $edge',
          (tester) async {
            tester.view.devicePixelRatio = ratio;
            tester.view.physicalSize = size * ratio;
            tester.view.padding = FakeViewPadding(
              left: inset * ratio,
              right: inset * ratio,
            );
            addTearDown(tester.view.resetPadding);
            final router = _router(
              mode: mode,
              builder: (_, tab) => _PageProbe(tab: tab, disposed: []),
            );
            addTearDown(router.dispose);
            await tester.pumpWidget(InputTestApp.router(routerConfig: router));
            await tester.pumpAndSettle();
            expect(
              find.byType(NavigationBar),
              enabled ? findsOneWidget : findsNothing,
            );
            router.go('/video/A');
            await tester.pumpAndSettle();
            final video = find.byKey(const ValueKey('page-surface-/video/A'));
            final original = tester.getRect(video);
            expect(
              await systemBackGesture(tester, 'startBackGesture', edge: edge),
              enabled,
            );
            await systemBackGesture(
              tester,
              'updateBackGestureProgress',
              progress: 0.5,
              edge: edge,
            );
            await tester.pump();
            expect(
              find.byKey(const ValueKey('page-surface-/')),
              enabled ? findsOneWidget : findsNothing,
            );
            expect(tester.getRect(video), enabled ? isNot(original) : original);
            await systemBackGesture(tester, 'cancelBackGesture');
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri.path, '/video/A');
            expect(tester.getRect(video), original);
            await systemBackGesture(tester, 'startBackGesture', edge: edge);
            await systemBackGesture(tester, 'commitBackGesture');
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri.path, '/');
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
          variant: TargetPlatformVariant.only(TargetPlatform.android),
        );
      }
    }
  }

  testWidgets('resizing disables a pending preview without replacing pages', (
    tester,
  ) async {
    final router = _router(
      builder: (_, tab) => _PageProbe(tab: tab, disposed: []),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.go('/video/A');
    await tester.pumpAndSettle();
    final video = find.byKey(const ValueKey('page-surface-/video/A'));
    final element = tester.element(video);
    expect(await systemBackGesture(tester, 'startBackGesture'), isTrue);
    await systemBackGesture(tester, 'updateBackGestureProgress', progress: 0.5);
    await tester.pump();
    tester.view.physicalSize = const Size(1280, 800);
    await tester.pumpAndSettle();
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/video/A');
    expect(tester.element(video), same(element));
    expect(find.byKey(const ValueKey('page-surface-/')), findsNothing);
    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'cancelBackGesture');
    tester.view.physicalSize = const Size(599, 844);
    await tester.pumpAndSettle();
    expect(tester.element(video), same(element));
    expect(await systemBackGesture(tester, 'startBackGesture'), isTrue);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final size in const [Size(390, 844), Size(599, 844), Size(599, 390)]) {
    for (final edge in SwipeEdge.values) {
      testWidgets(
        'video Back keeps two full-size pages adjacent at $size from $edge',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final disposed = <String>[];
          final router = _router(
            builder: (_, tab) => _PageProbe(tab: tab, disposed: disposed),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          router.go('/video/A');
          await tester.pumpAndSettle();
          final video = find.byKey(const ValueKey('page-surface-/video/A'));
          final previous = find.byKey(const ValueKey('page-surface-/'));
          final original = tester.getRect(video);
          Finder frame(Finder content) =>
              find.ancestor(of: content, matching: find.byType(Scaffold)).first;
          final frameBounds = tester.getRect(frame(video));
          expect(
            frameBounds,
            tester.getRect(find.byType(PredictiveBackRegion)),
          );
          final videoElement = tester.element(video);
          final direction = edge == SwipeEdge.left ? 1.0 : -1.0;
          await systemBackGesture(tester, 'startBackGesture', edge: edge);
          await tester.pump();
          for (final progress in [0.2, 0.5, 0.8, 0.3]) {
            await systemBackGesture(
              tester,
              'updateBackGestureProgress',
              progress: progress,
              edge: edge,
            );
            await tester.pump();
            final outgoing = tester.getRect(frame(video));
            final incoming = tester.getRect(frame(previous));
            for (final rect in [outgoing, incoming]) {
              expect(rect.width, closeTo(frameBounds.width, 0.001));
              expect(rect.height, closeTo(frameBounds.height, 0.001));
            }
            expect(outgoing.top, frameBounds.top);
            expect(incoming.top, frameBounds.top);
            expect(
              outgoing.left,
              closeTo(
                frameBounds.left + direction * frameBounds.width * progress,
                0.001,
              ),
            );
            if (edge == SwipeEdge.left) {
              expect(incoming.right, closeTo(outgoing.left, 0.001));
            } else {
              expect(incoming.left, closeTo(outgoing.right, 0.001));
            }
            expect(disposed, isEmpty);
            expect(router.routeInformationProvider.value.uri.path, '/video/A');
          }
          final clipping = find.ancestor(
            of: video,
            matching: find.byType(ClipRect),
          );
          expect(clipping, findsWidgets);
          expect(tester.getRect(clipping.last), frameBounds);
          await systemBackGesture(tester, 'cancelBackGesture');
          await tester.pumpAndSettle();
          expect(tester.element(video), same(videoElement));
          expect(tester.getRect(video), original);
          expect(previous, findsNothing);
          expect(disposed, isEmpty);
          await systemBackGesture(tester, 'startBackGesture', edge: edge);
          await systemBackGesture(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          expect(disposed, ['tab-1']);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets('Android confirmed exit waits for cleanup in $mode', (
      tester,
    ) async {
      final cleanup = Completer<void>();
      var cleanupCalls = 0;
      var finishedTasks = 0;
      const exitChannel = MethodChannel('bilisail/application_exit');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        exitChannel,
        (call) async {
          if (call.method == 'finishTask') finishedTasks++;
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
        mode: mode,
        onExitRequested: () {
          cleanupCalls++;
          return cleanup.future;
        },
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(cleanupCalls, 0);
      expect(finishedTasks, 0);

      if (mode == WorkspaceNavigationMode.dualTabs) {
        router.go('/video/A');
        await tester.pumpAndSettle();
        router.go('/');
        await tester.pumpAndSettle();
        expect(find.text('page /video/A'), findsNothing);
        expect(find.text('page /video/A', skipOffstage: false), findsOneWidget);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('退出'));
      await tester.pumpAndSettle();
      expect(cleanupCalls, 1);
      expect(finishedTasks, 0);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('退出哔帆？'), findsNothing);
      expect(cleanupCalls, 1);
      cleanup.complete();
      await tester.pumpAndSettle();
      expect(finishedTasks, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final edge in SwipeEdge.values) {
      testWidgets(
        'predictive back cancels then commits once in $mode from $edge',
        (tester) async {
          final disposed = <String>[];
          final builds = <String, int>{};
          final router = _router(
            mode: mode,
            builder: (_, tab) => _PageProbe(
              key: ValueKey(tab.id),
              tab: tab,
              disposed: disposed,
              builds: builds,
            ),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          router.go('/history');
          await tester.pumpAndSettle();
          final current = tester.element(find.text('page /history'));
          final origin = tester.getTopLeft(find.text('page /history'));

          expect(
            await systemBackGesture(tester, 'startBackGesture', edge: edge),
            isTrue,
          );
          await tester.pump();
          expect(find.text('page /'), findsOneWidget);
          expect(
            WorkspaceActivity.isActive(tester.element(find.text('page /'))),
            isFalse,
          );
          final beforeTicks = Map.of(builds);
          for (final progress in [0.2, 0.4, 0.6]) {
            await systemBackGesture(
              tester,
              'updateBackGestureProgress',
              progress: progress,
              edge: edge,
            );
            await tester.pump();
          }
          expect(builds, beforeTicks);
          final moved = tester.getTopLeft(find.text('page /history'));
          expect(moved, isNot(origin));
          expect(router.routeInformationProvider.value.uri.path, '/history');
          expect(disposed, isEmpty);
          await systemBackGesture(tester, 'cancelBackGesture');
          await tester.pumpAndSettle();
          expect(tester.element(find.text('page /history')), same(current));
          expect(tester.getTopLeft(find.text('page /history')), origin);
          expect(find.text('page /'), findsNothing);
          expect(disposed, isEmpty);

          await systemBackGesture(tester, 'startBackGesture', edge: edge);
          await tester.pump();
          await systemBackGesture(
            tester,
            'updateBackGestureProgress',
            progress: 0.7,
            edge: edge,
          );
          await systemBackGesture(tester, 'commitBackGesture');
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          expect(find.text('page /'), findsOneWidget);
          expect(disposed, ['tab-1']);
          expect(find.text('退出哔帆？'), findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  testWidgets(
    'media history preview does not replace the retained player before commit',
    (tester) async {
      final disposed = <String>[];
      final router = _router(
        builder: (_, tab) => _PageProbe(tab: tab, disposed: disposed),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/video/A');
      await tester.pumpAndSettle();
      final pageA = tester.element(find.text('page /video/A'));
      router.go('/video/B');
      await tester.pumpAndSettle();
      final player = tester.element(find.text('page /video/B'));
      await systemBackGesture(tester, 'startBackGesture');
      await tester.pump();
      expect(find.text('返回 A'), findsNothing);
      expect(tester.element(find.text('page /video/A')), same(pageA));
      expect(tester.element(find.text('page /video/B')), same(player));
      expect(disposed, isEmpty);
      await systemBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/video/A');
      expect(tester.element(find.text('page /video/A')), same(pageA));
      expect(disposed, ['tab-1']);
      await systemBackGesture(tester, 'startBackGesture');
      await tester.pump();
      await systemBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/video/A');
      expect(disposed, ['tab-1']);
      await systemBackGesture(tester, 'startBackGesture');
      await systemBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(disposed, ['tab-1', 'tab-1']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('multi-tab Back previews the adjacent tab after a revisit', (
    tester,
  ) async {
    final router = _router(mode: WorkspaceNavigationMode.multipleTabs);
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    for (final path in ['/history', '/video/A', '/user/42', '/video/A']) {
      router.go(path);
      await tester.pumpAndSettle();
    }
    final video = tester.element(find.text('page /video/A'));
    final profile = tester.element(
      find.text('page /user/42', skipOffstage: false),
    );
    expect(await systemBackGesture(tester, 'startBackGesture'), isTrue);
    await tester.pump();
    final history = tester.element(find.text('page /history'));
    expect(WorkspaceActivity.isActive(history), isFalse);
    expect(find.text('page /user/42'), findsNothing);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(video.mounted, isFalse);
    expect(tester.element(find.text('page /history')), same(history));
    expect(profile.mounted, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('bottom root Back does not preview an earlier detail tab', (
    tester,
  ) async {
    final router = _router(mode: WorkspaceNavigationMode.multipleTabs);
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.go('/user/42');
    await tester.pumpAndSettle();
    router.go('/history');
    await tester.pumpAndSettle();
    final history = find.text('page /history', skipOffstage: false);
    final retained = tester.element(history);
    await tester.tap(find.byKey(const ValueKey('workspace-bottom-mine')));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/me');

    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    expect(find.text('退出哔帆？'), findsNothing);
    expect(tester.element(history), same(retained));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('退出哔帆？'), findsOneWidget);
    expect(tester.element(history), same(retained));
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('root exit, page-local Back and modals retain their priority', (
    tester,
  ) async {
    final localBack = ValueNotifier(true);
    addTearDown(localBack.dispose);
    final router = _router(
      builder: (_, tab) => ValueListenableBuilder(
        valueListenable: localBack,
        builder: (_, enabled, _) => PageBackHandler(
          enabled: !tab.isRoot && enabled,
          onBack: () {
            localBack.value = false;
            return true;
          },
          child: Text('page ${tab.location.path}'),
        ),
      ),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('退出哔帆？'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    router.go('/history');
    await tester.pumpAndSettle();
    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(localBack.value, isFalse);
    expect(router.routeInformationProvider.value.uri.path, '/history');
    final dialog = showAppDialog<void>(
      context: tester.element(find.text('page /history')),
      builder: (_) => const AlertDialog(content: Text('modal')),
    );
    await tester.pumpAndSettle();
    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    await dialog;
    expect(find.text('modal'), findsNothing);
    expect(router.routeInformationProvider.value.uri.path, '/history');
    final fullscreen = Navigator.of(tester.element(find.text('page /history')))
        .push<void>(
          RawDialogRoute<void>(
            barrierDismissible: false,
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) =>
                const Dialog.fullscreen(child: Text('fullscreen')),
          ),
        );
    await tester.pumpAndSettle();
    expect(await systemBackGesture(tester, 'startBackGesture'), isFalse);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    await fullscreen;
    expect(find.text('fullscreen'), findsNothing);
    expect(router.routeInformationProvider.value.uri.path, '/history');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final interrupt in ['route', 'modal', 'keyboard']) {
    testWidgets('$interrupt change invalidates a pending gesture', (
      tester,
    ) async {
      final router = _router();
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/history');
      await tester.pumpAndSettle();
      await systemBackGesture(tester, 'startBackGesture');
      await tester.pump();
      await systemBackGesture(
        tester,
        'updateBackGestureProgress',
        progress: 0.5,
      );
      await tester.pump();
      if (interrupt == 'route') {
        router.go('/user/42');
      } else if (interrupt == 'modal') {
        showAppDialog<void>(
          context: tester.element(find.text('page /history')),
          builder: (_) => const AlertDialog(content: Text('new modal')),
        );
      } else {
        tester.view.viewInsets = const FakeViewPadding(bottom: 300);
        addTearDown(tester.view.resetViewInsets);
      }
      await tester.pumpAndSettle();
      await systemBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        interrupt == 'route' ? '/user/42' : '/history',
      );
      if (interrupt == 'modal') expect(find.text('new modal'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final path in ['/video/A', '/pgc/1', '/live/1', '/offline/1']) {
      for (final duringCompletion in [false, true]) {
        testWidgets('unchanged window metrics preserve $path Back in $mode '
            'duringCompletion=$duringCompletion', (tester) async {
          tester.view.padding = const FakeViewPadding(top: 24);
          tester.view.viewPadding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          final router = _router(mode: mode);
          addTearDown(router.dispose);
          await tester.pumpWidget(InputTestApp.router(routerConfig: router));
          await tester.pumpAndSettle();
          final home = tester.element(find.text('page /'));
          router.go(path);
          await tester.pumpAndSettle();
          final page = find.text('page $path');
          final element = tester.element(page);
          expect(tester.getTopLeft(page).dy, greaterThanOrEqualTo(24));
          final edge = duringCompletion ? SwipeEdge.right : SwipeEdge.left;
          expect(
            await systemBackGesture(tester, 'startBackGesture', edge: edge),
            isTrue,
          );
          await systemBackGesture(
            tester,
            'updateBackGestureProgress',
            progress: 0.5,
            edge: edge,
          );
          await tester.pump();
          final previewBounds = tester.getRect(page);
          if (duringCompletion) {
            await systemBackGesture(tester, 'commitBackGesture');
            await tester.pump(const Duration(milliseconds: 40));
          }
          // Android can re-publish identical metrics after applying the
          // different system bar styles of the player and the previewed home.
          tester.binding.handleMetricsChanged();
          await tester.pump();
          if (!duringCompletion) {
            expect(tester.getRect(page), previewBounds);
            await systemBackGesture(tester, 'cancelBackGesture');
            await tester.pumpAndSettle();
            expect(router.routeInformationProvider.value.uri.path, path);
            expect(tester.element(page), same(element));
            await systemBackGesture(tester, 'startBackGesture', edge: edge);
            await tester.pump();
            tester.binding.handleMetricsChanged();
            await systemBackGesture(tester, 'commitBackGesture');
          }
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          expect(tester.element(find.text('page /')), same(home));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }, variant: TargetPlatformVariant.only(TargetPlatform.android));
      }
    }
  }

  for (final metric in ['viewport', 'density', 'padding', 'viewPadding']) {
    testWidgets('changed $metric invalidates a playback Back gesture', (
      tester,
    ) async {
      final router = _router(mode: WorkspaceNavigationMode.singlePage);
      addTearDown(router.dispose);
      await tester.pumpWidget(InputTestApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      router.go('/video/A');
      await tester.pumpAndSettle();
      expect(await systemBackGesture(tester, 'startBackGesture'), isTrue);
      await tester.pump();
      switch (metric) {
        case 'viewport':
          tester.view.physicalSize = const Size(390, 800);
        case 'density':
          tester.view.devicePixelRatio = 1.25;
        case 'padding':
          tester.view.padding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.resetPadding);
        case 'viewPadding':
          tester.view.viewPadding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.resetViewPadding);
      }
      await tester.pumpAndSettle();
      await systemBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/video/A');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
  testWidgets('reduced animation keeps geometry and commits Back', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.go('/history');
    await tester.pumpAndSettle();
    final rect = tester.getRect(find.text('page /history'));
    await systemBackGesture(tester, 'startBackGesture');
    await systemBackGesture(tester, 'updateBackGestureProgress', progress: 0.7);
    await tester.pump();
    expect(tester.getRect(find.text('page /history')), rect);
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/');
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('navigation during completion discards the old commit', (
    tester,
  ) async {
    final router = _router();
    addTearDown(router.dispose);
    await tester.pumpWidget(InputTestApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    router.go('/history');
    await tester.pumpAndSettle();
    await systemBackGesture(tester, 'startBackGesture');
    await tester.pump();
    await systemBackGesture(tester, 'commitBackGesture');
    await tester.pump(const Duration(milliseconds: 40));
    router.go('/user/42');
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/user/42');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}

GoRouter _router({
  WorkspaceNavigationMode mode = WorkspaceNavigationMode.dualTabs,
  ValueNotifier<bool>? predictiveBackEnabled,
  WorkspacePageBuilder? builder,
  Future<void> Function()? onExitRequested,
  WidgetBuilder? accountBuilder,
}) => GoRouter(
  observers: [],
  routes: [
    ShellRoute(
      observers: [],
      builder: (context, state, child) => AnimatedBuilder(
        animation: predictiveBackEnabled ?? const AlwaysStoppedAnimation(true),
        builder: (context, _) => BiliAppShell(
          location: state.uri.toString(),
          navigationMode: mode,
          predictiveBackEnabled: predictiveBackEnabled?.value ?? true,
          onExitRequested: onExitRequested,
          accountBuilder: accountBuilder,
          pageBuilder: builder ?? (_, tab) => Text('page ${tab.location.path}'),
          child: child,
        ),
      ),
      routes: [
        for (final path in [
          '/',
          '/me',
          '/history',
          '/user/:mid',
          '/video/:bvid',
          '/pgc/:id',
          '/live/:id',
          '/offline/:id',
        ])
          GoRoute(path: path, builder: (_, _) => const SizedBox.shrink()),
      ],
    ),
  ],
);

class _PageProbe extends StatefulWidget {
  const _PageProbe({
    super.key,
    required this.tab,
    required this.disposed,
    this.builds,
  });
  final WorkspaceTab tab;
  final List<String> disposed;
  final Map<String, int>? builds;

  @override
  State<_PageProbe> createState() => _PageProbeState();
}

class _PageProbeState extends State<_PageProbe> {
  @override
  Widget build(BuildContext context) {
    final builds = widget.builds;
    if (builds != null) {
      builds.update(widget.tab.id, (n) => n + 1, ifAbsent: () => 1);
    }
    return ColoredBox(
      key: ValueKey('page-surface-${widget.tab.location.path}'),
      color: Colors.white,
      child: Center(child: Text('page ${widget.tab.location.path}')),
    );
  }

  @override
  void dispose() {
    widget.disposed.add(widget.tab.id);
    super.dispose();
  }
}
