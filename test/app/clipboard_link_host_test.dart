import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:bilisail/app/clipboard_link_host.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/application/bilibili_link_resolver.dart';
import 'package:bilisail/shared/application/clipboard_link_controller.dart';
import 'package:bilisail/shared/ui/app_dialog.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_lifecycle.dart';

class _Fixture implements BilibiliLinkRepository {
  _Fixture(this.tester, {this.mode}) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      switch (call.method) {
        case 'Clipboard.getData':
          reads++;
          if (deny) throw PlatformException(code: 'denied');
          return {'text': await (reading?.future ?? Future.value(text))};
        case 'Clipboard.setData':
          text = (call.arguments as Map)['text'] as String;
        case 'Clipboard.hasStrings':
          return {'value': true};
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
      router.dispose();
      container.dispose();
    });
  }

  final WidgetTester tester;
  final WorkspaceNavigationMode? mode;
  final routes = InputRouteObserver();
  Widget? page;
  String text = 'https://live.bilibili.com/123';
  bool enabled = true, desktop = false, deny = false;
  int reads = 0, epoch = 0;
  Completer<String>? reading;
  final calls = <Uri>[];
  final requests = <RequestCancellation>[];
  Future<String?> Function() lookup = () async => '/live/555';

  @override
  Future<String?> resolve(
    Uri uri, {
    required RequestCancellation cancellation,
  }) {
    calls.add(uri);
    requests.add(cancellation);
    return lookup();
  }

  late final container = ProviderContainer(
    overrides: [
      bilibiliLinkRepositoryProvider.overrideWithValue(this),
      sessionEpochProvider.overrideWithValue(() => epoch),
    ],
  );
  late final router = GoRouter(
    observers: [routes],
    routes: [
      ShellRoute(
        observers: [routes.child()],
        builder: (_, state, child) => mode == null
            ? child
            : BiliAppShell(
                location: state.uri.toString(),
                navigationMode: mode,
                pageBuilder: (_, tab) => Text('${tab.id} ${tab.location.path}'),
                child: child,
              ),
        routes: [
          for (final path in [
            '/',
            '/live/:room',
            '/video/:id',
            '/pgc/episode/:id',
          ])
            GoRoute(
              path: path,
              builder: (_, state) =>
                  Scaffold(body: page ?? Text(state.uri.toString())),
            ),
        ],
      ),
    ],
  );
  Uri get current => router.routeInformationProvider.value.uri;

  Future<void> mount() async {
    await sendAppLifecycleState(tester, AppLifecycleState.resumed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          builder: (_, child) => ClipboardLinkHost(
            enabled: enabled,
            desktop: desktop,
            router: router,
            routes: routes,
            sessionEpoch: epoch,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> settle() async {
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
  }

  Future<void> resume() async {
    await sendAppLifecycleState(tester, AppLifecycleState.paused);
    await sendAppLifecycleState(tester, AppLifecycleState.resumed);
    await settle();
  }

  Future<void> tap(String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets('confirmed playback follows the $mode tab policy', (
      tester,
    ) async {
      final app = _Fixture(tester, mode: mode);
      await app.mount();
      await app.settle();
      await app.tap('进入直播间');
      expect(find.text('tab-1 /live/123'), findsOneWidget);
      app.text = 'BV17x411w7KC';
      await app.resume();
      await app.tap('打开视频');
      final id = mode == WorkspaceNavigationMode.multipleTabs
          ? 'tab-2'
          : 'tab-1';
      expect(find.text('$id /video/BV17x411w7KC'), findsOneWidget);
      expect(app.reads, 2);
    });
  }

  testWidgets(
    'cold start checks once, confirms a part and seek without looking up the title',
    (tester) async {
      final app = _Fixture(tester)
        ..text =
            '【分享】www.bilibili.com/video/BV17x411w7KC?p=2&t=83&secret=private';
      await app.mount();
      expect(app.reads, 0);
      await app.settle();
      expect(app.reads, 1);
      expect(find.text('第 2 P · 从 01:23 开始'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(app.current.path, '/');
      await app.tap('打开视频');
      expect(app.current.path, '/video/BV17x411w7KC');
      expect(app.current.queryParameters['p'], '2');
      expect(app.current.queryParameters['start_progress'], '83000');
      expect(app.current.queryParameters['message_request'], isNotEmpty);
      expect(app.calls, isEmpty);
      await app.resume();
      expect(find.byType(AlertDialog), findsNothing);
      app.text = 'live.bilibili.com/456';
      await app.resume();
      await app.tap('进入直播间');
      expect(app.current.path, '/live/456');
    },
  );

  testWidgets(
    'ignore, app copies and an already open room do not bounce back',
    (tester) async {
      final app = _Fixture(tester);
      await app.mount();
      await app.settle();
      await app.tap('忽略');
      app.text = 'bilibili://live/123';
      await app.resume();
      expect(find.byType(AlertDialog), findsNothing);
      await app.container
          .read(clipboardLinkControllerProvider)
          .copy('标题 https://b23.tv/A7k2MpQ');
      await app.resume();
      expect(find.byType(AlertDialog), findsNothing);
      app.router.go('/live/111');
      await tester.pumpAndSettle();
      app.text = 'live.bilibili.com/111';
      await app.resume();
      expect(find.byType(AlertDialog), findsNothing);
      app.text = 'live.bilibili.com/123';
      await app.resume();
      expect(find.text('直播间 123'), findsOneWidget);
      expect(app.calls, isEmpty);
    },
  );

  testWidgets(
    'short link waits for confirmation and supports retry without browser fallback',
    (tester) async {
      final app = _Fixture(tester)
        ..text = '【来自哔哩哔哩】https://b23.tv/sample?token=sensitive';
      await app.mount();
      await app.settle();
      expect(app.calls, isEmpty);
      expect(find.text('b23.tv/sample'), findsOneWidget);
      app.lookup = () async => '/user/123';
      await app.tap('解析并打开');
      expect(app.calls.single.toString(), 'https://b23.tv/sample');
      expect(find.text('没有找到支持的站内播放内容'), findsOneWidget);
      expect(app.current.path, '/');
      app.lookup = () async =>
          throw const AppFailure(AppFailureKind.timeout, '链接解析超时');
      await app.tap('重试');
      expect(find.text('链接解析超时'), findsOneWidget);
      app.lookup = () async => '/pgc/episode/888';
      await app.tap('重试');
      expect(app.current.path, '/pgc/episode/888');
    },
  );

  for (final reason in [
    'cancel',
    'switch account',
    'disable',
    'navigate',
    'background',
  ]) {
    testWidgets('late AV response cannot navigate after $reason', (
      tester,
    ) async {
      final delayed = Completer<String?>();
      final app = _Fixture(tester)
        ..text = 'av170001'
        ..lookup = () => delayed.future;
      await app.mount();
      await app.settle();
      expect(app.calls, isEmpty);
      await app.tap('打开视频');
      expect(app.calls.single.path, '/video/av170001');
      expect(find.text('正在解析站内播放地址…'), findsOneWidget);
      switch (reason) {
        case 'cancel':
          await app.tap('取消');
        case 'switch account':
          app.epoch++;
          await app.mount();
        case 'disable':
          app.enabled = false;
          await app.mount();
        case 'navigate':
          app.router.go('/live/2');
        case 'background':
          await sendAppLifecycleState(tester, AppLifecycleState.paused);
          await sendAppLifecycleState(tester, AppLifecycleState.resumed);
      }
      await app.settle();
      expect(app.requests.single.isCancelled, isTrue);
      delayed.complete('/video/BV17x411w7KC');
      await tester.pumpAndSettle();
      expect(app.current.path, reason == 'navigate' ? '/live/2' : '/');
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('disabled, denied and stale reads never present a dialog', (
    tester,
  ) async {
    final app = _Fixture(tester)..enabled = false;
    await app.mount();
    await app.resume();
    expect(app.reads, 0);
    app.enabled = true;
    app.deny = true;
    await app.mount();
    await app.settle();
    expect(app.reads, 1);
    expect(find.byType(AlertDialog), findsNothing);
    app.deny = false;
    final delayed = app.reading = Completer<String>();
    await app.resume();
    app.enabled = false;
    await app.mount();
    delayed.complete(app.text);
    await app.settle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets(
    'a transient mobile paste permission alert cannot cause another read',
    (tester) async {
      final app = _Fixture(tester);
      final delayed = app.reading = Completer<String>();
      await app.mount();
      await app.settle();
      await sendAppLifecycleState(tester, AppLifecycleState.inactive);
      delayed.complete(app.text);
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      await sendAppLifecycleState(tester, AppLifecycleState.resumed);
      await app.settle();
      expect(app.reads, 1);
      expect(find.text('直播间 123'), findsOneWidget);
    },
  );

  testWidgets('waits for a competing dialog before reading', (tester) async {
    final app = _Fixture(tester);
    await app.mount();
    final overlay =
        app.router.routerDelegate.navigatorKey.currentState!.overlay!.context;
    unawaited(
      showAppDialog<void>(
        context: overlay,
        builder: (_) => const AlertDialog(content: TextField(autofocus: true)),
      ),
    );
    await app.settle();
    expect(app.reads, 0);
    Navigator.of(overlay).pop();
    await tester.pumpAndSettle();
    await app.settle();
    expect(app.reads, 1);
    expect(find.text('直播间 123'), findsOneWidget);
  });

  testWidgets('an active page editor defers the check until it loses focus', (
    tester,
  ) async {
    final app = _Fixture(tester)..page = const TextField(autofocus: true);
    await app.mount();
    await app.settle();
    expect(app.reads, 0);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await app.settle();
    expect(app.reads, 1);
    expect(find.text('直播间 123'), findsOneWidget);
  });

  testWidgets('checks only after leaving the fullscreen presentation route', (
    tester,
  ) async {
    final app = _Fixture(tester);
    await app.mount();
    final navigator = app.router.routerDelegate.navigatorKey.currentState!;
    final route = MaterialPageRoute<void>(
      builder: (_) => const Text('fullscreen'),
    );
    app.routes.presentation(route);
    unawaited(navigator.push(route));
    await app.settle();
    expect(app.reads, 0);
    navigator.pop();
    await tester.pumpAndSettle();
    await app.settle();
    expect(app.reads, 1);
    expect(find.text('直播间 123'), findsOneWidget);
  });

  testWidgets('confirmation fits a narrow view with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final app = _Fixture(tester)..text = 'https://b23.tv/randomCode';
    await app.mount();
    await app.settle();
    expect(tester.takeException(), isNull);
    await app.tap('解析并打开');
    expect(app.current.path, '/live/555');
  });

  testWidgets(
    'desktop refocus checks once and internal window changes do not',
    (tester) async {
      final app = _Fixture(tester)
        ..desktop = true
        ..text = 'ordinary text';
      await app.mount();
      await app.settle();
      expect(app.reads, 1);
      void focus(int viewId, [ViewFocusState state = ViewFocusState.focused]) =>
          tester.binding.handleViewFocusChanged(
            ViewFocusEvent(
              viewId: viewId,
              state: state,
              direction: ViewFocusDirection.undefined,
            ),
          );
      focus(tester.view.viewId);
      focus(tester.view.viewId, ViewFocusState.unfocused);
      focus(tester.view.viewId + 1);
      focus(tester.view.viewId + 1, ViewFocusState.unfocused);
      focus(tester.view.viewId);
      await app.settle();
      expect(app.reads, 1);
      focus(tester.view.viewId, ViewFocusState.unfocused);
      focus(tester.view.viewId);
      await app.settle();
      expect(app.reads, 2);
      app.text = 'live.bilibili.com/123';
      for (var i = 0; i < 3; i++) {
        await sendAppLifecycleState(tester, AppLifecycleState.inactive);
        await sendAppLifecycleState(tester, AppLifecycleState.resumed);
      }
      await app.settle();
      expect(app.reads, 3);
      expect(find.text('直播间 123'), findsOneWidget);
    },
  );
}
