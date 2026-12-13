import 'package:flutter/services.dart';

import '../../support/television_test_host.dart';
import '../../support/material_tooltip_finder.dart';

import 'dart:async';

import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/library/application/library_controller.dart';
import 'package:bilisail/features/library/domain/library_repository.dart';
import 'package:bilisail/features/library/presentation/history_screen.dart';
import 'package:bilisail/shared/ui/bili_icons.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/content_section_tabs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/gestures.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets('TV history searches from the tab row only after confirmation', (
    tester,
  ) async {
    const ime = MethodChannel('dev.bilisail.bilisail/text_input');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(ime, (_) async => true);
    addTearDown(() => messenger.setMockMethodCallHandler(ime, null));
    await tester.binding.setSurfaceSize(const Size(646, 440));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _HistoryRepository(_entries());
    await _pump(tester, repository, television: true, showHeading: false);
    final search = find.byKey(const ValueKey('history-search'));
    final tabs = find.byType(ContentSectionTabs<HistoryCategory>);
    expect(tester.getCenter(search).dy, closeTo(tester.getCenter(tabs).dy, 4));
    expect(tester.getSize(search).width, lessThanOrEqualTo(100));
    await tester.tap(search);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '取消草稿');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repository.keywords, ['']);
    await pressRemote(tester);
    await tester.enterText(find.byType(TextField), 'Flutter');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(repository.keywords, ['']);
    await pressRemote(tester);
    expect(repository.keywords, ['', 'Flutter']);
    expect(find.text('Flutter'), findsOneWidget);
    await tester.tap(findMaterialTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(repository.keywords, ['', 'Flutter', '']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV deletes only the selected part after scoped confirmation', (
    tester,
  ) async {
    final repository = _HistoryRepository(_entries());
    await _pump(tester, repository, television: true);
    await focusRemoteCard(tester, index: 1);
    Future<void> chooseDelete() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 510));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      await pressRemote(tester);
      expect(find.textContaining('第 2 集'), findsOneWidget);
      expect(find.textContaining('不会删除下载文件'), findsOneWidget);
    }

    await chooseDelete();
    await pressRemote(tester);
    expect(repository.deleted, isEmpty);
    await chooseDelete();
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(repository.deleted, ['pgc_102']);
    expect(repository.clears, 0);
    expect(find.byType(VideoCard), findsOneWidget);
  });

  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'mixed histories open live rooms and official articles at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final browser = <Uri>[];
        final repository = _HistoryRepository([
          for (final type in [
            HistoryContentType.live,
            HistoryContentType.article,
          ])
            WatchHistoryEntry.content(
              type: type,
              id: '12',
              title: '${type.label}历史',
              coverUrl: '',
              author: '作者',
              watchedAt: DateTime(2026, 11, 7),
              deletionKey: type == HistoryContentType.live
                  ? 'live_42'
                  : 'article_42',
              isLive: type == HistoryContentType.live,
            ),
        ]);
        final router = GoRouter(
          initialLocation: '/history',
          routes: [
            GoRoute(
              path: '/history',
              builder: (_, _) => const Scaffold(body: HistoryScreen()),
            ),
            GoRoute(
              path: '/article/:id',
              builder: (_, state) => Text('专栏 ${state.pathParameters['id']}'),
            ),
            GoRoute(
              path: '/live/:id',
              builder: (_, state) => Text('房间 ${state.pathParameters['id']}'),
            ),
          ],
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              libraryRepositoryProvider.overrideWithValue(repository),
              externalLinkOpenerProvider.overrideWithValue((uri) async {
                browser.add(uri);
                return true;
              }),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              builder: (context, child) => AppNoticeHost(
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(width == 320 ? 2 : 1),
                  ),
                  child: child!,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(VideoCard), findsNothing);
        expect(find.text('直播中'), findsOneWidget);
        final tabs = find.byType(ContentSectionTabs<HistoryCategory>);
        Future<void> select(HistoryCategory category) async {
          final button = find.descendant(
            of: tabs,
            matching: find.text(category.label),
          );
          await tester.ensureVisible(button);
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(
            tester.widget<ContentSectionTabs<HistoryCategory>>(tabs).value,
            category,
          );
          expect(button.hitTestable(), findsOneWidget);
        }

        await select(HistoryCategory.video);
        expect(find.text('还没有视频观看记录'), findsOneWidget);
        await select(HistoryCategory.live);
        expect(find.text('直播历史'), findsOneWidget);
        expect(find.text('专栏历史'), findsNothing);
        await select(HistoryCategory.article);
        expect(find.text('直播历史'), findsNothing);
        expect(find.text('专栏历史'), findsOneWidget);
        await select(HistoryCategory.all);
        expect(find.text('直播历史'), findsOneWidget);
        await tester.ensureVisible(find.text('专栏历史'));
        await tester.tap(find.text('专栏历史'));
        await tester.pumpAndSettle();
        expect(find.text('专栏 12'), findsOneWidget);
        expect(browser, isEmpty);
        router.go('/history');
        await tester.pumpAndSettle();
        await tester.tap(findMaterialTooltip('历史记录操作').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('删除记录'));
        await tester.pumpAndSettle();
        expect(repository.deleted, ['article_42']);
        expect(find.text('专栏历史'), findsNothing);
        await tester.ensureVisible(find.text('直播历史'));
        await tester.tap(find.text('直播历史'));
        await tester.pumpAndSettle();
        expect(find.text('房间 12'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final config in [
    (width: 320.0, scale: 2.0, platform: TargetPlatform.android),
    (width: 390.0, scale: 1.0, platform: TargetPlatform.iOS),
    (width: 1280.0, scale: 1.0, platform: TargetPlatform.windows),
  ]) {
    testWidgets(
      'history search submits, clears and fits ${config.platform} / ${config.width}',
      (tester) async {
        tester.view.physicalSize = Size(config.width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _HistoryRepository(_entries());
        await _pump(
          tester,
          repository,
          platform: config.platform,
          scale: config.scale,
          showHeading: false,
        );
        final field = find.byKey(const ValueKey('history-search'));
        final clear = find.byKey(const ValueKey('history-clear'));
        final available = config.width - (config.width < 600 ? 8 : 40);
        final toggle = find.byKey(const ValueKey('history-search-toggle'));
        if (config.width < 840 * config.scale) {
          expect(field, findsNothing);
          expect(toggle, findsOneWidget);
          expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).focusNode!.hasFocus, true);
          await tester.enterText(field, '未提交草稿');
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(field, findsNothing);
          expect(repository.keywords, ['']);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(tester.widget<TextField>(field).controller!.text, '未提交草稿');
        } else {
          expect(toggle, findsNothing);
        }
        expect(
          tester.getSize(field).width,
          closeTo(config.width >= 840 * config.scale ? 320 : available, 1),
        );
        if (config.width < 840 * config.scale) {
          expect(
            tester.getRect(field).top,
            greaterThanOrEqualTo(tester.getRect(clear).bottom),
          );
        } else {
          expect(
            (tester.getCenter(field).dy - tester.getCenter(clear).dy).abs(),
            lessThan(1),
          );
        }
        await tester.enterText(field, '  Flutter  ');
        await tester.pump();
        expect(repository.keywords, ['']);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(repository.keywords, ['', 'Flutter']);
        expect(find.byType(VideoCard), findsOneWidget);
        expect(tester.widget<TextField>(field).controller!.text, 'Flutter');
        expect(tester.widget<TextField>(field).focusNode!.hasFocus, false);
        final container = ProviderScope.containerOf(tester.element(field));
        await container.read(historyProvider.notifier).refresh();
        await tester.pumpAndSettle();
        expect(repository.keywords.last, 'Flutter');
        expect(tester.widget<TextField>(field).controller!.text, 'Flutter');
        await tester.tap(findMaterialTooltip('清除搜索'));
        await tester.pumpAndSettle();
        expect(repository.keywords.last, '');
        expect(find.byType(VideoCard), findsNWidgets(2));
        expect(tester.widget<TextField>(field).controller!.text, '');
        await tester.enterText(field, '不存在');
        await tester.pump();
        await tester.tap(findMaterialTooltip('搜索观看历史'));
        await tester.pumpAndSettle();
        expect(repository.keywords.last, '不存在');
        expect(find.text('未找到相关观看记录，试试其他关键词'), findsOneWidget);
        expect(find.byType(VideoCard), findsNothing);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(find.textContaining('全部云端观看历史'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(repository.clears, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    'history search draft survives resizing between compact and desktop layouts',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _HistoryRepository(_entries());
      await _pump(tester, repository);
      final field = find.byKey(const ValueKey('history-search'));
      final toggle = find.byKey(const ValueKey('history-search-toggle'));
      expect(field, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.enterText(field, '未提交草稿');
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, '未提交草稿');
      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(field, findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, '未提交草稿');
      expect(repository.keywords, ['']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final config in [
    (width: 320.0, platform: TargetPlatform.android, scale: 2.0),
    (width: 390.0, platform: TargetPlatform.iOS, scale: 1.0),
    (width: 360.0, platform: TargetPlatform.windows, scale: 2.0),
    (width: 600.0, platform: TargetPlatform.windows, scale: 1.0),
    (width: 1280.0, platform: TargetPlatform.macOS, scale: 1.0),
    (width: 960.0, platform: TargetPlatform.linux, scale: 1.0),
  ]) {
    testWidgets(
      'history actions fit ${config.platform} at ${config.width} / ${config.scale}',
      (tester) async {
        tester.view.physicalSize = Size(config.width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _HistoryRepository(_entries());
        await _pump(
          tester,
          repository,
          platform: config.platform,
          scale: config.scale,
          showHeading: config.width < 600,
        );
        final clear = find.byKey(const ValueKey('history-clear'));
        final inset = config.width < 600 ? 4 : 20;
        final showClearLabel = config.width - 2 * inset >= 420 * config.scale;
        expect(
          tester.widget(clear),
          showClearLabel ? isA<TextButton>() : isA<IconButton>(),
        );
        expect(tester.getSize(clear).height, greaterThanOrEqualTo(48));
        final menus = find.byKey(const ValueKey('video-card-title-menu'));
        if (config.platform != TargetPlatform.android &&
            config.platform != TargetPlatform.iOS) {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          addTearDown(mouse.removePointer);
          await mouse.addPointer(location: Offset.zero);
          await mouse.moveTo(tester.getCenter(find.byType(VideoCard).at(1)));
          await tester.pumpAndSettle();
        }
        await tester.tap(menus.at(1));
        await tester.pumpAndSettle();
        expect(find.text('删除记录'), findsOneWidget);
        await tester.tap(find.text('删除记录'));
        await tester.pumpAndSettle();
        expect(repository.deleted, ['pgc_102']);
        expect(find.byType(VideoCard), findsOneWidget);
        expect(
          tester.widget<VideoCard>(find.byType(VideoCard)).publishTooltip,
          '观看于 2026-10-05 00:00',
        );
        await tester.tap(clear);
        await tester.pumpAndSettle();
        expect(find.text('清空观看历史？'), findsOneWidget);
        expect(repository.clears, 0);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(repository.clears, 0);
        await tester.tap(clear);
        await tester.pumpAndSettle();
        await tester.tap(find.text('确认清空'));
        await tester.pumpAndSettle();
        expect(repository.clears, 1);
        expect(find.text('还没有云端观看记录'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final config in [
    (width: 320.0, scale: 1.0),
    (width: 402.0, scale: 1.0),
    (width: 600.0, scale: 1.0),
    (width: 960.0, scale: 1.0),
    (width: 320.0, scale: 2.0),
    (width: 402.0, scale: 2.0),
  ]) {
    testWidgets(
      'embedded history toolbar aligns at ${config.width} / ${config.scale}',
      (tester) async {
        tester.view.physicalSize = Size(config.width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await _pump(
          tester,
          _HistoryRepository(_entries()),
          platform: TargetPlatform.windows,
          scale: config.scale,
          showHeading: false,
        );
        final tabs = find.byType(ContentSectionTabs<HistoryCategory>);
        expect(find.text('云端观看记录'), findsNothing);
        expect(find.text('当前账号的云端观看记录'), findsNothing);
        final clear = find.byKey(const ValueKey('history-clear'));
        final field = find.byKey(const ValueKey('history-search'));
        expect(
          (tester.getCenter(tabs).dy - tester.getCenter(clear).dy).abs(),
          lessThan(1),
        );
        expect(
          tester.getRect(find.byType(VideoCard).first).top -
              tester.getRect(field.evaluate().isEmpty ? clear : field).bottom,
          closeTo(8, 1),
        );
        if (config.width >= 390 && config.scale == 1) {
          for (final category in HistoryCategory.values) {
            expect(
              find
                  .descendant(of: tabs, matching: find.text(category.label))
                  .hitTestable(),
              findsOneWidget,
            );
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final clear in [false, true]) {
    testWidgets(
      '${clear ? 'clear' : 'delete'} failure retains cards and reports the error',
      (tester) async {
        final repository = _HistoryRepository(_entries())
          ..failure = const AppFailure(AppFailureKind.permission, '操作被拒绝');
        await _pump(tester, repository);
        if (clear) {
          await tester.tap(find.byKey(const ValueKey('history-clear')));
          await tester.pumpAndSettle();
          await tester.tap(find.text('确认清空'));
        } else {
          await tester.tap(
            find.byKey(const ValueKey('video-card-title-menu')).first,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('删除记录'));
        }
        await tester.pumpAndSettle();
        expect(find.byType(VideoCard), findsNWidgets(2));
        expect(find.text('操作被拒绝'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('pending clear disables card menus and the clear button', (
    tester,
  ) async {
    final repository = _HistoryRepository(_entries())
      ..pending = Completer<void>();
    await _pump(tester, repository);
    final toggle = find.byKey(const ValueKey('history-search-toggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('history-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认清空'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<IconButton>(toggle).onPressed, isNull);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('history-search')))
          .enabled,
      false,
    );
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('history-clear')))
          .onPressed,
      isNull,
    );
    for (final menu in tester.widgetList<PopupMenuButton<VideoCardMenuAction>>(
      find.byType(PopupMenuButton<VideoCardMenuAction>),
    )) {
      expect(menu.enabled, false);
    }
    repository.pending?.complete();
    await tester.pumpAndSettle();
    expect(find.text('还没有云端观看记录'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final change in ['scope', 'epoch', 'hidden']) {
    testWidgets('clear confirmation cannot affect another $change', (
      tester,
    ) async {
      final repository = _HistoryRepository(_entries());
      var epoch = 0;
      var active = true;
      late StateSetter update;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryRepositoryProvider.overrideWithValue(repository),
            sessionEpochProvider.overrideWithValue(() => epoch),
          ],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return WorkspaceActivity(
                  active: active,
                  child: const Scaffold(body: HistoryScreen()),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-clear')));
      await tester.pumpAndSettle();
      if (change == 'scope') repository.accountScope = 'user:2';
      if (change == 'epoch') epoch++;
      if (change == 'hidden') update(() => active = false);
      await tester.pump();
      await tester.tap(find.text('确认清空'));
      await tester.pumpAndSettle();
      expect(repository.clears, 0);
      expect(find.byType(VideoCard), findsNWidgets(2));
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('course history shows the lesson beside the watch date', (
    tester,
  ) async {
    final course = WatchHistoryEntry.content(
      type: HistoryContentType.course,
      id: '18',
      title: '课程标题',
      coverUrl: '',
      author: '课程作者',
      authorId: const UserId('123'),
      episodeTitle: '第8课 复习',
      watchedAt: DateTime(2026, 10, 5),
    );
    await _pump(tester, _HistoryRepository([course]), scale: 2);
    expect(find.text('第8课 复习'), findsOneWidget);
    expect(find.text('课程作者'), findsNothing);
    expect(find.textContaining('10-05'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final pgc in [false, true]) {
    testWidgets('history preserves each ${pgc ? 'episode' : 'part'} identity', (
      tester,
    ) async {
      const video = VideoSummary(
        id: VideoId('BV1234567890'),
        title: '同一视频的两条历史',
        coverUrl: '',
        author: '作者',
        authorId: UserId('123'),
        duration: Duration(seconds: 100),
        playCount: 12345,
        danmakuCount: 0,
      );
      final entries = [
        for (var index = 1; index <= 2; index++)
          WatchHistoryEntry(
            video: video,
            part: VideoPart(
              cid: '$index',
              page: index,
              title: '第 $index 集',
              duration: const Duration(seconds: 100),
            ),
            episodeId: pgc ? '${100 + index}' : null,
            episodeTitle: pgc ? '第$index话 归来' : null,
            position: Duration(seconds: index * 20),
            watchedAt: DateTime(2026, 10, 5),
          ),
      ];
      final router = GoRouter(
        initialLocation: '/history',
        routes: [
          GoRoute(path: '/history', builder: (_, _) => const HistoryScreen()),
          for (final path in ['/video/:id', '/pgc/episode/:id'])
            GoRoute(path: path, builder: (_, _) => const Text('播放目的地')),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryRepositoryProvider.overrideWithValue(
              _HistoryRepository(entries),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(VideoCard);
      expect(find.text('作者'), pgc ? findsNothing : findsNWidgets(2));
      expect(find.text('第1话 归来'), pgc ? findsOneWidget : findsNothing);
      expect(find.text('第2话 归来'), pgc ? findsOneWidget : findsNothing);
      expect(
        tester.widget<VideoCard>(cards.at(1)).onOpenUser,
        pgc ? isNull : isNotNull,
      );
      expect(tester.widget<VideoCard>(cards.at(0)).progress, 0.2);
      expect(tester.widget<VideoCard>(cards.at(1)).progress, 0.4);
      expect(find.text('全部'), findsOneWidget);
      expect(
        tester.widget<VideoCard>(cards.at(0)).publishTooltip,
        '观看于 2026-10-05 00:00',
      );
      expect(
        tester.widget<VideoCard>(cards.at(0)).publishText,
        DateTime.now().year == 2026 ? '10-05' : '2026-10-05',
      );
      expect(find.byIcon(BiliIcons.playCount), findsNothing);
      expect(find.byIcon(BiliIcons.danmaku), findsNothing);
      expect(find.text('1.2万'), findsNothing);
      expect(find.text('0'), findsNothing);
      expect(find.text(durationLabel(video.duration)), findsNWidgets(2));
      expect(
        find.bySemanticsLabel(RegExp('时长 ${durationLabel(video.duration)}')),
        findsNWidgets(2),
      );
      expect(find.bySemanticsLabel(RegExp('观看 1.2万|弹幕 0')), findsNothing);
      await tester.tap(pgc ? find.text('第2话 归来') : cards.at(1));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri, entries[1].location);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}

Future<void> _pump(
  WidgetTester tester,
  _HistoryRepository repository, {
  TargetPlatform platform = TargetPlatform.android,
  double scale = 1,
  bool showHeading = true,
  bool television = false,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [libraryRepositoryProvider.overrideWithValue(repository)],
      child: withTelevisionScope(
        enabled: television,
        MaterialApp(
          theme: ThemeData(platform: platform),
          builder: (context, child) => AppNoticeHost(
            child: MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child ?? const SizedBox(),
            ),
          ),
          home: Scaffold(body: HistoryScreen(showHeading: showHeading)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<WatchHistoryEntry> _entries() => [
  for (var i = 1; i <= 2; i++)
    WatchHistoryEntry(
      video: const VideoSummary(
        id: VideoId('BV1234567890'),
        title: '历史记录菜单测试',
        coverUrl: '',
        author: '作者',
        duration: Duration(seconds: 100),
      ),
      part: VideoPart(
        cid: '$i',
        page: i,
        title: '第 $i 集',
        duration: const Duration(seconds: 100),
      ),
      episodeId: i == 2 ? '102' : null,
      deletionKey: i == 2 ? 'pgc_102' : 'archive_101',
      position: const Duration(seconds: 20),
      watchedAt: DateTime(2026, 10, 5),
    ),
];

final class _HistoryRepository
    implements LibraryRepository, WatchHistoryMutations {
  _HistoryRepository(this.entries);
  final List<WatchHistoryEntry> entries;
  @override
  String accountScope = 'user:1';
  final deleted = <String>[];
  final keywords = <String>[];
  int clears = 0;
  AppFailure? failure;
  Completer<void>? pending;
  Future<void> _result() async {
    if (failure case final error?) throw error;
    await pending?.future;
  }

  @override
  Future<void> deleteHistory(
    String deletionKey, {
    required RequestCancellation cancellation,
  }) async {
    deleted.add(deletionKey);
    await _result();
  }

  @override
  Future<void> clearHistory({required RequestCancellation cancellation}) async {
    clears++;
    await _result();
  }

  @override
  Future<WatchHistoryPage> loadHistory({
    HistoryCategory category = HistoryCategory.all,
    String keyword = '',
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    keywords.add(keyword);
    final matching = entries.where(
      (entry) => switch (category) {
        HistoryCategory.all => true,
        HistoryCategory.video => entry.video != null,
        HistoryCategory.live => entry.type == HistoryContentType.live,
        HistoryCategory.article =>
          entry.type == HistoryContentType.article ||
              entry.type == HistoryContentType.articleList,
      },
    );
    return WatchHistoryPage(
      keyword.isEmpty
          ? matching.toList()
          : keyword == 'Flutter'
          ? matching.take(1).toList()
          : const [],
      hasMore: false,
    );
  }
}
