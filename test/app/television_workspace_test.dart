import 'package:bilisail/app/android_interface_host.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/shortcut_coordinator.dart';
import 'package:bilisail/core/platform/android_device.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/core/presentation/television_playback_scope.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/search/presentation/search_entry_header.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/scroll_floating_actions.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_grid.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../support/primary_switch_app.dart';
import '../support/television_test_host.dart';

const _left = LogicalKeyboardKey.arrowLeft;
const _right = LogicalKeyboardKey.arrowRight;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _ok = LogicalKeyboardKey.select;
const _enter = LogicalKeyboardKey.enter;

String? get _title => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<VideoCard>()
    ?.video
    .title;

Future<void> _keys(WidgetTester tester, List<LogicalKeyboardKey> keys) async {
  for (final key in keys) {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

Future<GoRouter> _open(
  WidgetTester tester,
  WorkspaceNavigationMode mode, {
  VoidCallback? play,
  VoidCallback? exit,
  ValueNotifier<bool>? loaded,
  bool showAccount = false,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(1920, 1080);
  addTearDown(tester.view.reset);
  final messenger = tester.binding.defaultBinaryMessenger;
  const ime = MethodChannel('dev.bilisail.bilisail/text_input');
  messenger.setMockMethodCallHandler(ime, (call) async => false);
  addTearDown(() => messenger.setMockMethodCallHandler(ime, null));
  final device = ValueNotifier<AndroidCapabilities?>((
    leanback: true,
    television: true,
    touchscreen: true,
    lowRam: false,
    api: 36,
    abis: const ['x86_64'],
  ));
  final input = ShortcutCoordinator();
  final navigator = GlobalKey<NavigatorState>();
  final router = GoRouter(
    navigatorKey: navigator,
    observers: [input.routes],
    routes: [
      ShellRoute(
        observers: [input.routes.child()],
        builder: (context, state, child) => BiliAppShell(
          navigationMode: mode,
          accountBuilder: showAccount
              ? (_) => IconButton(
                  tooltip: '账号',
                  icon: const Icon(Icons.person),
                  onPressed: () {},
                )
              : null,
          location: state.uri.toString(),
          onExitRequested: () async {
            exit?.call();
          },
          pageBuilder: (context, tab) {
            if (tab.isDownloads) {
              return Column(
                children: [
                  Row(
                    children: [
                      TextButton(onPressed: () {}, child: const Text('刷新下载')),
                      TextButton(onPressed: () {}, child: const Text('下载设置')),
                    ],
                  ),
                  const Expanded(child: Center(child: Text('还没有下载任务'))),
                ],
              );
            }
            if (tab.isPlayback) {
              return Center(
                child: FilledButton(onPressed: play, child: const Text('播放控件')),
              );
            }
            final query = tab.location.queryParameters['q'] ?? '推荐';
            final grid = CustomScrollView(
              slivers: [
                SliverVideoGrid(
                  items: [
                    for (var index = 0; index < 40; index++)
                      VideoSummary(
                        id: VideoId('BV${index.toString().padLeft(10, '0')}'),
                        title: '$query-$index',
                        coverUrl: '',
                        author: '作者',
                        duration: const Duration(minutes: 1),
                      ),
                  ],
                  onOpen: (id) =>
                      context.openWorkspaceLink('/video/${id.value}'),
                  onOpenUser: (_) {},
                  menuFor: (_) => VideoCardMenu(
                    actions: const [VideoCardMenuAction.removeHistory],
                    onSelected: (_) {},
                  ),
                ),
              ],
            );
            if (loaded == null) return grid;
            return ValueListenableBuilder(
              valueListenable: loaded,
              builder: (_, ready, _) =>
                  ready ? grid : const Center(child: Text('加载中')),
            );
          },
          child: child,
        ),
        routes: [
          for (final route in [
            '/',
            '/search',
            '/video/:id',
            '/settings',
            '/downloads',
            '/me',
            '/featured',
          ])
            GoRoute(path: route, builder: (_, _) => const SizedBox.shrink()),
        ],
      ),
    ],
  );
  addTearDown(() {
    router.dispose();
    input.dispose();
    device.dispose();
  });
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => AndroidInterfaceHost(
          navigatorKey: navigator,
          device: device,
          isRoot: () => true,
          settings: AppSettings.defaults(navigationMode: mode),
          save: (_) async {},
          child: AppInputHost<Object>(
            dispatcher: input,
            routes: input.routes,
            child: child!,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets(
    'TV Down from home tabs skips the retained dynamic filters and refresh',
    (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.reset);
      final fixture = PrimarySwitchFixture(
        Uint8List(0),
        feed: SwitchFeedRepository(covers: false),
        home: SwitchHomeRepository(covers: false),
      );
      try {
        await tester.pumpWidget(
          withTelevisionScope(fixture.app, enabled: true),
        );
        await tester.pumpAndSettle();
        expect(_title, startsWith('推荐视频 0：'));
        await _keys(tester, [_left, _down, _down, _ok]);
        final filter = Focus.of(tester.element(find.text('图文')));
        expect(filter.canRequestFocus, isTrue);
        await _keys(tester, [_up, _up, _ok, _right]);
        expect(_title, startsWith('推荐视频 1：'));
        await _keys(tester, [_up]);
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<SearchEntryHeader>(),
          isNotNull,
        );
        await _keys(tester, [_down]);
        expect(_title, startsWith('推荐视频 1：'));
        expect(filter.canRequestFocus, isFalse);
        expect(
          find.byType(ScrollFloatingActions, skipOffstage: false),
          findsNothing,
        );
        await _keys(tester, [_down]);
        expect(_title, startsWith('推荐视频 4：'));
        await _keys(tester, [_left, _left, _down, _down, _ok]);
        expect(filter.canRequestFocus, isTrue);
        expect(fixture.feed.reads, 1);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        await fixture.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'TV browse tabs, account and search share one row at 1080p and in a narrow view',
    (tester) async {
      final router = await _open(
        tester,
        WorkspaceNavigationMode.singlePage,
        showAccount: true,
      );
      final search = find.byKey(const ValueKey('workspace-search'));
      final tools = find.byKey(const ValueKey('workspace-common-tools'));
      for (final (channel, key) in [
        ('recommended', 'channel-recommended'),
        ('live', 'workspace-live-section-推荐直播'),
        ('dynamic', 'channel-dynamic'),
        ('videoDynamic', 'channel-videoDynamic'),
      ]) {
        router.go('/?channel=$channel');
        await tester.pumpAndSettle();
        final controller = tester
            .widget<SearchEntryHeader>(find.byType(SearchEntryHeader))
            .controller;
        controller.text = 'a very long draft which should stay in the editor';
        await tester.pumpAndSettle();
        final y = tester.getCenter(search).dy;
        expect(tester.getCenter(find.byKey(ValueKey(key))).dy, closeTo(y, 4));
        expect(tester.getCenter(find.byTooltip('账号')).dy, closeTo(y, 4));
        expect(tester.getSize(tools).height, lessThanOrEqualTo(56));
        expect(tester.getSize(search).width, inInclusiveRange(48, 100));
        expect(find.text('搜索'), findsOneWidget);
        expect(find.text(controller.text), findsNothing);
      }
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(search).width, lessThanOrEqualTo(52));
      expect(find.byTooltip('搜索'), findsOneWidget);
      expect(
        tester.getCenter(find.byKey(const ValueKey('channel-videoDynamic'))).dy,
        closeTo(tester.getCenter(search).dy, 4),
      );
      router.go('/');
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('推荐'))).requestFocus();
      await tester.pumpAndSettle();
      await _keys(tester, List.filled(5, _right));
      expect(find.text('分区').hitTestable(), findsOneWidget);
      expect(Focus.of(tester.element(find.text('分区'))).hasFocus, isTrue);
      expect(
        tester.getTopRight(find.text('分区')).dx,
        lessThan(tester.getTopLeft(search).dx),
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'TV enters the empty downloads page and keeps focus on its actions',
    (tester) async {
      await _open(tester, WorkspaceNavigationMode.singlePage);
      for (var visit = 0; visit < 2; visit++) {
        await _keys(tester, [_left, ...List.filled(6, _down), _ok]);
        expect(find.text('还没有下载任务'), findsOneWidget);
        expect(
          Focus.of(tester.element(find.text('刷新下载'))).hasFocus,
          isTrue,
          reason: FocusManager.instance.primaryFocus.toString(),
        );
        await _keys(tester, [_right]);
        expect(Focus.of(tester.element(find.text('下载设置'))).hasFocus, isTrue);
        await _back(tester);
        expect(_title, '推荐-0');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        expect(_title, '推荐-0');
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
  testWidgets(
    'root Back goes to sidebar and finishes once without a phone prompt',
    (tester) async {
      const channel = MethodChannel('bilisail/application_exit');
      final messenger = tester.binding.defaultBinaryMessenger;
      final events = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        events.add(call.method);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _open(
        tester,
        WorkspaceNavigationMode.singlePage,
        exit: () => events.add('release'),
      );
      await _back(tester);
      expect(events, isEmpty);
      expect(_title, isNull);
      await _back(tester);
      expect(find.text('退出哔帆？'), findsNothing);
      expect(events, ['release', 'finishTask']);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('background tab stays unmounted until selected in workspace', (
    tester,
  ) async {
    var plays = 0;
    await _open(
      tester,
      WorkspaceNavigationMode.multipleTabs,
      play: () => plays++,
    );
    await _keys(tester, [_right, _right, _right, _down, _ok, _ok]);
    expect(find.text('后台打开'), findsOneWidget);
    await _keys(tester, [_down, _ok]);
    expect(find.text('播放控件', skipOffstage: false), findsNothing);
    expect(_title, '推荐-2');
    await _keys(tester, [_right, _ok]);
    expect(find.text('BV0000000002'), findsOneWidget);
    await _keys(tester, [_down, _ok]);
    expect(find.text('播放控件'), findsOneWidget);
    expect(plays, 0);
    await _back(tester);
    expect(_title, '推荐-2');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'TV grid, navigation, workspace, playback and return in $mode',
      (tester) async {
        var plays = 0;
        final router = await _open(tester, mode, play: () => plays++);
        expect(_title, '推荐-0');
        await _keys(tester, [_left, _down]);
        expect(router.routeInformationProvider.value.uri.path, '/');
        expect(_title, isNull);
        await _keys(tester, [_right]);
        expect(_title, '推荐-0');
        await _keys(tester, [_right, _right, _right]);
        expect(_title, isNull);
        await _keys(tester, [_ok]);
        expect(find.text('工作区'), findsWidgets);
        expect(find.byTooltip('关闭 首页'), findsNothing);
        await _back(tester);
        await _keys(tester, [_down, _ok]);
        expect(find.textContaining('选择卡片后'), findsOneWidget);
        await _back(tester);
        expect(find.textContaining('选择卡片后'), findsNothing);
        await _keys(tester, [_left, _enter]);
        expect(find.text('播放控件'), findsOneWidget);
        await _keys(tester, [_ok]);
        expect(plays, 1);
        await _back(tester);
        expect(_title, '推荐-1');
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
  testWidgets(
    'immersive player keeps its owner and can control a floating player',
    (tester) async {
      await _open(tester, WorkspaceNavigationMode.values.first, play: () {});
      await _keys(tester, [_ok]);
      final player = tester.element(find.text('播放控件'));
      TelevisionPlaybackScope state() =>
          player.getInheritedWidgetOfExactType<TelevisionPlaybackScope>()!;
      expect(state().enabled, isTrue);
      expect(state().showingDetails, isFalse);
      state().toggleDetails();
      await tester.pumpAndSettle();
      expect(state().showingDetails, isTrue);
      expect(tester.element(find.text('播放控件')), same(player));
      state().toggleDetails();
      await tester.pumpAndSettle();
      var focused = 0;
      final detach = state().miniPlayer!.attach(
        focus: () => focused++,
        restore: () {},
        close: () {},
      );
      state().openPanel();
      await tester.pumpAndSettle();
      expect(find.text('控制小窗'), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        if (FocusManager.instance.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<TextButton>() !=
            null) {
          break;
        }
        await _keys(tester, [_up]);
      }
      await _keys(tester, [_left, _left, _ok]);
      expect(focused, 1);
      detach();
      expect(state().miniPlayer!.active, isFalse);
      await _back(tester);
      expect(_title, '推荐-0');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('TV first data does not steal focus from navigation', (
    tester,
  ) async {
    final loaded = ValueNotifier(false);
    addTearDown(loaded.dispose);
    await _open(tester, WorkspaceNavigationMode.singlePage, loaded: loaded);
    await _keys(tester, [_down]);
    final userFocus = FocusManager.instance.primaryFocus;
    loaded.value = true;
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(userFocus));
    await _keys(tester, [_right]);
    expect(_title, '推荐-0');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('remote search, fallback editor and back from result playback', (
    tester,
  ) async {
    var plays = 0;
    final router = await _open(
      tester,
      WorkspaceNavigationMode.singlePage,
      play: () => plays++,
    );
    await _keys(tester, [_up, _up, _ok]);
    expect(find.text('搜索历史'), findsOneWidget);
    await _back(tester);
    expect(find.text('搜索历史'), findsNothing);
    await _keys(tester, [_ok]);
    expect(find.text('搜索历史'), findsOneWidget);
    await _keys(tester, [
      _enter,
      _ok,
      _right,
      _enter,
      _up,
      _ok,
      _right,
      _enter,
    ]);
    expect(
      router.routeInformationProvider.value.uri.queryParameters['q'],
      'ab',
    );
    expect(_title, 'ab-0');
    await _keys(tester, [_right, _ok, _enter]);
    expect(plays, 1);
    await _back(tester);
    expect(_title, 'ab-1');
    await _back(tester);
    expect(router.routeInformationProvider.value.uri.path, '/');
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
