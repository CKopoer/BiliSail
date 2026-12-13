import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/bili_badges.dart';
import 'package:bilisail/features/feed/presentation/home_feed_cards.dart';

void main() {
  testWidgets(
    'touch channel round-trip keeps cached lists and scroll position',
    (tester) async {
      tester.view.physicalSize = const Size(375, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _FeedRepository(itemCount: 30);
      final channel = ValueNotifier(HomeChannel.recommended);
      addTearDown(channel.dispose);
      await tester.pumpWidget(
        _app(
          repository,
          channel: channel,
          onChannelChanged: (value) => channel.value = value,
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byType(CustomScrollView);
      await tester.drag(list, const Offset(0, -400));
      await tester.pumpAndSettle();
      final offset = tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position
          .pixels;
      expect(offset, greaterThan(100));
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(-120, 0));
      await tester.pump();
      expect(repository.calls, ['recommended:1']);
      expect(channel.value, HomeChannel.recommended);
      expect(tester.getRect(list).left, closeTo(-120, 1));
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(repository.calls, ['recommended:1']);
      await tester.drag(list, const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(channel.value, HomeChannel.popular);
      await tester.drag(find.byType(CustomScrollView), const Offset(-220, 0));
      await tester.pumpAndSettle();
      expect(find.text('登录后可查看动态'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('home-channel-swipe')),
        const Offset(220, 0),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(channel.value, HomeChannel.recommended);
      expect(repository.calls, ['recommended:1', 'popular:1']);
      expect(
        tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(CustomScrollView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position
            .pixels,
        closeTo(offset, 1),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'mouse wheel exposes and selects the final home subtab in a narrow viewport',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 850);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final repository = _HomeRepository(folders: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(repository),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
            home: const Scaffold(
              body: FeedScreen(
                channel: HomeChannel.favorites,
                isSignedIn: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final strip = find.byKey(const ValueKey('home-section-strip-favorites'));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: strip, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(strip),
          scrollDelta: const Offset(0, 1200),
        ),
      );
      await tester.pumpAndSettle();
      final lastTab = find.byKey(const ValueKey('home-section-我的追剧'));
      expect(lastTab.hitTestable(), findsOneWidget);
      await tester.tap(lastTab);
      await tester.pumpAndSettle();
      expect(find.text('追剧内容'), findsOneWidget);
      expect(repository.calls.last, 'favorites:我的追剧');
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(strip),
          scrollDelta: const Offset(-1200, 0),
        ),
      );
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'entering and returning to a favorite folder retains both lists',
    (tester) async {
      final repository = _HomeRepository(folders: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(repository),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: FeedScreen(
                channel: HomeChannel.favorites,
                isSignedIn: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home-section-我创建的收藏夹')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏夹A'));
      await tester.pumpAndSettle();
      expect(find.text('夹内视频'), findsOneWidget);
      expect(find.byType(VideoCard), findsOneWidget);
      await tester.tap(findMaterialTooltip('返回列表'));
      await tester.pumpAndSettle();
      expect(find.text('收藏夹A'), findsOneWidget);
      await tester.tap(find.text('收藏夹A'));
      await tester.pumpAndSettle();
      expect(find.text('夹内视频'), findsOneWidget);
      expect(repository.calls, [
        'favorites:默认收藏夹',
        'favorites:我创建的收藏夹',
        'favorites:我创建的收藏夹:A',
      ]);
    },
  );
  testWidgets('favorite tabs refresh only the visible collection on return', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1920, 1080));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repository = _HomeRepository(folders: true);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: FeedScreen(channel: HomeChannel.favorites, isSignedIn: true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final tab in ['默认收藏夹', '我创建的收藏夹', '我的收藏与订阅', '我的追番', '我的追剧']) {
      expect(find.byKey(ValueKey('home-section-$tab')), findsOneWidget);
    }
    expect(find.byType(VideoCard), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-section-我的收藏与订阅')));
    await tester.pumpAndSettle();
    expect(find.byType(FavoriteFolderCard), findsOneWidget);
    expect(find.text('38个内容'), findsOneWidget);
    expect(find.text('合集'), findsOneWidget);
    await tester.tap(find.text('订阅合集'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'favorites:我的收藏与订阅:ugc:42');
    expect(find.byType(VideoCard), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-section-我的追剧')));
    await tester.pumpAndSettle();
    expect(find.text('追剧内容'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-section-我的追番')));
    await tester.pumpAndSettle();
    expect(find.text('追番内容'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('home-section-我的收藏与订阅')));
    await tester.pumpAndSettle();
    expect(find.text('夹内视频'), findsOneWidget);
    await tester.tap(findMaterialTooltip('返回列表'));
    await tester.pumpAndSettle();
    expect(find.text('订阅合集'), findsOneWidget);
    expect(repository.calls, [
      'favorites:默认收藏夹',
      'favorites:我的收藏与订阅',
      'favorites:我的收藏与订阅:ugc:42',
      'favorites:我的追剧',
      'favorites:我的追番',
      'favorites:我的收藏与订阅:ugc:42',
    ]);
    expect(tester.takeException(), isNull);
  });
  testWidgets('subchannels preserve loaded lists on round-trip', (
    tester,
  ) async {
    final repository = _HomeRepository();
    final channel = ValueNotifier(HomeChannel.bangumi);
    addTearDown(channel.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(repository),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: channel,
              builder: (context, value, child) => FeedScreen(
                channel: value,
                onChannelChanged: (value) => channel.value = value,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('时间表'));
    await tester.pumpAndSettle();
    expect(find.text('番剧时间表'), findsOneWidget);
    channel.value = HomeChannel.cinema;
    await tester.pumpAndSettle();
    channel.value = HomeChannel.bangumi;
    await tester.pumpAndSettle();
    expect(find.text('番剧时间表'), findsOneWidget);
    expect(repository.calls.where((call) => call == 'bangumi:时间表').length, 1);
  });
  testWidgets('feed error retries and retains compact content', (tester) async {
    final repository = _FeedRepository(failFirst: true);
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.text('网络暂时不可用'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('推荐视频'), findsOneWidget);
    expect(find.byType(VideoCard), findsOneWidget);
    expect(find.text('已关注'), findsOneWidget);
    expect(find.byType(BiliUpBadge), findsNothing);
    expect(find.text('热门精选'), findsNothing);
    expect(repository.calls, ['recommended:1', 'recommended:1']);
    await tester.tap(findMaterialTooltip('刷新视频'));
    await tester.pumpAndSettle();
    expect(repository.calls.length, 3);
  });

  testWidgets('channels have distinct content and restore loaded lists', (
    tester,
  ) async {
    final repository = _FeedRepository();
    final channel = ValueNotifier(HomeChannel.recommended);
    addTearDown(channel.dispose);
    await tester.pumpWidget(_app(repository, channel: channel));
    await tester.pumpAndSettle();
    channel.value = HomeChannel.popular;
    await tester.pumpAndSettle();
    expect(find.text('热门视频'), findsOneWidget);
    expect(find.text('已关注'), findsNothing);
    expect(find.text('推荐视频'), findsNothing);
    channel.value = HomeChannel.recommended;
    await tester.pumpAndSettle();
    expect(find.text('推荐视频'), findsOneWidget);
    expect(repository.calls, ['recommended:1', 'popular:1']);
    channel.value = HomeChannel.categories;
    await tester.pumpAndSettle();
    expect(find.text('分区1024视频'), findsOneWidget);
    await tester.tap(find.text('音乐'));
    await tester.pumpAndSettle();
    expect(find.text('分区1003视频'), findsOneWidget);
    channel.value = HomeChannel.ranking;
    await tester.pumpAndSettle();
    expect(find.text('排行0视频'), findsOneWidget);
    expect(find.text('推荐视频'), findsNothing);
    expect(repository.calls.last, 'ranking:0');
  });

  testWidgets('ranking uses its own regions and restores the selected region', (
    tester,
  ) async {
    final repository = _FeedRepository();
    final channel = ValueNotifier(HomeChannel.ranking);
    addTearDown(channel.dispose);
    await tester.pumpWidget(_app(repository, channel: channel));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-section-1')), findsNothing);
    await tester.tap(find.text('动画'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'ranking:1005');
    expect(find.text('排行1005视频'), findsOneWidget);
    await tester.tap(find.text('音乐'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'ranking:1003');
    channel.value = HomeChannel.categories;
    await tester.pumpAndSettle();
    await tester.tap(find.text('音乐'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, '1003:1');
    final calls = repository.calls.length;
    channel.value = HomeChannel.ranking;
    await tester.pumpAndSettle();
    expect(find.text('排行1003视频'), findsOneWidget);
    expect(repository.calls.length, calls);
    await tester.tap(findMaterialTooltip('刷新视频'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'ranking:1003');
    repository.rankingCategories = const [
      VideoCategory(id: '7777', name: '新增分区'),
    ];
    await tester.tap(findMaterialTooltip('刷新视频'));
    await tester.pumpAndSettle();
    expect(find.text('音乐'), findsNothing);
    expect(repository.calls.last, 'ranking:0');
    await tester.tap(find.text('新增分区'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'ranking:7777');
    await tester.tap(find.text('全站'));
    await tester.pumpAndSettle();
    expect(repository.calls.last, 'ranking:0');
  });

  testWidgets(
    'video region refresh uses the last directory and replaces a removed tab',
    (tester) async {
      final repository = _FeedRepository()..failRegionDirectory = true;
      final channel = ValueNotifier(HomeChannel.categories);
      addTearDown(channel.dispose);
      await tester.pumpWidget(_app(repository, channel: channel));
      await tester.pumpAndSettle();
      expect(find.text('分区列表加载失败'), findsOneWidget);
      expect(repository.calls, isEmpty);

      repository.failRegionDirectory = false;
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('动物'), findsOneWidget);
      expect(find.text('分区1024视频'), findsOneWidget);
      await tester.tap(find.text('音乐'));
      await tester.pumpAndSettle();
      expect(repository.calls, ['1024:1', '1003:1']);

      repository.failRegionDirectory = true;
      await tester.tap(findMaterialTooltip('刷新视频'));
      await tester.pumpAndSettle();
      expect(find.text('分区列表加载失败'), findsOneWidget);
      expect(find.text('音乐'), findsOneWidget);
      expect(find.text('分区1003视频'), findsOneWidget);

      repository.failRegionDirectory = false;
      repository.videoCategories = const [
        VideoCategory(id: '1004', name: '舞蹈'),
      ];
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('音乐'), findsNothing);
      expect(find.text('舞蹈'), findsOneWidget);
      expect(find.text('分区1004视频'), findsOneWidget);
      expect(repository.calls, ['1024:1', '1003:1', '1003:1', '1004:1']);
    },
  );

  testWidgets('native content subnavigation and login work at narrow width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _FeedRepository();
    final channel = ValueNotifier(HomeChannel.bangumi);
    addTearDown(channel.dispose);
    var loginCalls = 0;
    await tester.pumpWidget(
      _app(repository, channel: channel, onLogin: () => loginCalls++),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('时间表'));
    await tester.pumpAndSettle();
    expect(find.text('番剧时间表'), findsOneWidget);
    channel.value = HomeChannel.dynamic;
    await tester.pumpAndSettle();
    expect(find.text('登录后可查看动态'), findsOneWidget);
    await tester.tap(find.text('登录账号'));
    expect(loginCalls, 1);
    expect(repository.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pagination error preserves list and retries failed page', (
    tester,
  ) async {
    final repository = _FeedRepository(paginated: true);
    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();
    expect(find.text('推荐视频'), findsOneWidget);
    expect(find.text('下一页加载失败'), findsOneWidget);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('第二页视频'), findsOneWidget);
    expect(repository.calls, [
      'recommended:1',
      'recommended:2',
      'recommended:2',
    ]);
  });

  testWidgets(
    'favorites login empty state fits narrow viewport at double text size',
    (tester) async {
      tester.view.physicalSize = const Size(400, 460);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _FeedRepository();
      var loginCalls = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [feedRepositoryProvider.overrideWithValue(repository)],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child ?? const SizedBox(),
            ),
            home: Scaffold(
              body: FeedScreen(
                channel: HomeChannel.favorites,
                onLogin: () => loginCalls++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('登录账号'));
      await tester.tap(find.text('登录账号'));
      expect(loginCalls, 1);
      expect(repository.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching channels restores their scroll position', (
    tester,
  ) async {
    final repository = _FeedRepository(itemCount: 40);
    final channel = ValueNotifier(HomeChannel.recommended);
    addTearDown(channel.dispose);
    await tester.pumpWidget(_app(repository, channel: channel));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    );
    final previousOffset = tester
        .state<ScrollableState>(scrollable)
        .position
        .pixels;
    expect(previousOffset, greaterThan(200));
    channel.value = HomeChannel.popular;
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
    channel.value = HomeChannel.recommended;
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      closeTo(previousOffset, 1),
    );
    expect(repository.calls, ['recommended:1', 'popular:1']);
  });
}

Widget _app(
  _FeedRepository repository, {
  ValueNotifier<HomeChannel>? channel,
  VoidCallback? onLogin,
  ValueChanged<HomeChannel>? onChannelChanged,
}) => ProviderScope(
  overrides: [
    feedRepositoryProvider.overrideWithValue(repository),
    homeRepositoryProvider.overrideWithValue(_HomeRepository()),
  ],
  child: MaterialApp(
    home: Scaffold(
      body: channel == null
          ? const FeedScreen()
          : ValueListenableBuilder(
              valueListenable: channel,
              builder: (context, value, child) => FeedScreen(
                channel: value,
                onLogin: onLogin,
                onChannelChanged: onChannelChanged,
              ),
            ),
    ),
  ),
);

final class _HomeRepository implements HomeRepository {
  _HomeRepository({this.folders = false});
  final bool folders;
  final List<String> calls = [];
  @override
  String get accountScope => folders ? 'user:1' : 'guest';
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    calls.add(
      '${query.channel.name}:${query.section}${query.folderId == null ? '' : ':${query.folderId}'}',
    );
    if (folders) {
      if (query.section == '我的追番' || query.section == '我的追剧') {
        return HomePage([
          HomeEntry(
            id: '12',
            title: query.section == '我的追番' ? '追番内容' : '追剧内容',
            kind: HomeEntryKind.season,
          ),
        ], hasMore: false);
      }
      return HomePage([
        query.folderId == null && query.section != '默认收藏夹'
            ? query.section == '我的收藏与订阅'
                  ? const HomeEntry(
                      id: '42',
                      title: '订阅合集',
                      kind: HomeEntryKind.collection,
                      contentCount: 38,
                      viewCount: 1635000,
                    )
                  : const HomeEntry(
                      id: 'A',
                      title: '收藏夹A',
                      kind: HomeEntryKind.folder,
                    )
            : const HomeEntry(
                id: 'BV1234567890',
                title: '夹内视频',
                kind: HomeEntryKind.video,
                bvid: 'BV1234567890',
              ),
      ], hasMore: false);
    }
    return HomePage([
      HomeEntry(
        id: query.section,
        title: '${query.channel.label}${query.section}',
        kind: HomeEntryKind.season,
      ),
    ], hasMore: false);
  }
}

final class _FeedRepository implements FeedRepository, RankingFeedRepository {
  _FeedRepository({
    this.failFirst = false,
    this.paginated = false,
    this.itemCount = 1,
  });
  final bool failFirst;
  final bool paginated;
  final int itemCount;
  final List<String> calls = [];
  List<VideoCategory> videoCategories = const [
    VideoCategory(id: '1024', name: '动物'),
    VideoCategory(id: '1003', name: '音乐'),
  ];
  List<VideoCategory> rankingCategories = const [
    VideoCategory(id: '1005', name: '动画'),
    VideoCategory(id: '1003', name: '音乐'),
  ];
  bool failRegionDirectory = false;
  bool _pageFailed = false;
  @override
  Future<List<VideoCategory>> loadCategories({
    required RequestCancellation cancellation,
  }) async {
    if (failRegionDirectory) {
      throw const AppFailure(AppFailureKind.network, '网络暂时不可用');
    }
    return videoCategories;
  }

  @override
  Future<List<VideoCategory>> loadRankingCategories({
    required RequestCancellation cancellation,
  }) async => rankingCategories;
  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) async {
    calls.add('${categoryId ?? 'recommended'}:$page');
    if (failFirst && calls.length == 1) {
      throw const AppFailure(AppFailureKind.network, '网络暂时不可用');
    }
    if (paginated && page == 2 && !_pageFailed) {
      _pageFailed = true;
      throw const AppFailure(AppFailureKind.network, '下一页加载失败');
    }
    return _page(
      categoryId == null
          ? page == 1
                ? '推荐视频'
                : '第二页视频'
          : '分区$categoryId视频',
      hasMore: paginated && page == 1,
      page: page,
    );
  }

  @override
  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  }) async {
    calls.add('popular:$page');
    return _page('热门视频', page: page);
  }

  @override
  Future<PageResult<VideoSummary>> loadRanking({
    required String categoryId,
    required RequestCancellation cancellation,
  }) async {
    calls.add('ranking:$categoryId');
    return _page('排行$categoryId视频');
  }

  PageResult<VideoSummary> _page(
    String title, {
    bool hasMore = false,
    int page = 1,
  }) => PageResult(
    items: [
      for (var index = 0; index < itemCount; index++)
        VideoSummary(
          id: VideoId(
            'BV${(title.codeUnits.fold<int>(0, (sum, unit) => sum + unit) * 10000 + page * 1000 + index).toString().padLeft(10, '0')}',
          ),
          title: title,
          coverUrl: '',
          author: '测试 UP',
          duration: const Duration(minutes: 3),
          recommendationReason: '已关注',
        ),
    ],
    hasMore: hasMore,
  );
}
