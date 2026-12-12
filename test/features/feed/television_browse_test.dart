import 'package:bilisail/core/presentation/television_grid_focus.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/domain/popular_feed.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/search/application/search_controller.dart';
import 'package:bilisail/features/search/domain/search_repository.dart';
import 'package:bilisail/features/search/domain/search_result.dart';
import 'package:bilisail/features/search/presentation/search_category_bar.dart';
import 'package:bilisail/features/search/presentation/search_entry_header.dart';
import 'package:bilisail/features/search/presentation/search_history_chip.dart';
import 'package:bilisail/features/search/presentation/search_screen.dart';
import 'package:bilisail/features/video/application/video_card_preview_playback.dart';
import 'package:bilisail/features/video/domain/video_card_interactions.dart';
import 'package:bilisail/shared/ui/television_browse_card.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:bilisail/shared/ui/video_card_interaction_scope.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late _Repo repo;
  late TelevisionGridController grid;
  setUp(() {
    repo = _Repo();
    grid = TelevisionGridController();
  });
  tearDown(() => grid.dispose());

  Future<void> mount(
    WidgetTester tester,
    Widget body, {
    double width = 960,
  }) async {
    tester.view.physicalSize = Size(width, 540);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedRepositoryProvider.overrideWithValue(repo),
          homeRepositoryProvider.overrideWithValue(repo),
          searchRepositoryProvider.overrideWithValue(repo),
        ],
        child: TelevisionScope(
          enabled: true,
          safeInsetPercent: 4,
          economy: false,
          chooseMode: null,
          offerMode: null,
          child: MaterialApp(
            home: Scaffold(
              body: VideoCardInteractionScope(
                interactions: repo,
                onNotice: (_, _) {},
                child: TelevisionGridScope(
                  controller: grid,
                  onBoundary: (_) => true,
                  child: body,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> focus(WidgetTester tester, String text) async {
    Focus.of(tester.element(find.text(text).first)).requestFocus();
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey code) async {
    await tester.sendKeyEvent(code);
    await tester.pumpAndSettle();
  }

  String? focusedTitle() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<VideoCard>()
      ?.video
      .title;

  testWidgets(
    'recommendation refresh restores anchor and preview is explicit',
    (tester) async {
      await mount(tester, const FeedScreen());
      expect(grid.restore(), isTrue);
      await tester.pumpAndSettle();
      expect(focusedTitle(), 'video 0');
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTitle(), 'video 1');
      expect(grid.refresh(), isTrue);
      await tester.pumpAndSettle();
      expect(repo.calls, ['feed', 'feed']);
      expect(focusedTitle(), 'video 1');
      expect(grid.scrollToTop(), isTrue);
      await tester.pumpAndSettle();
      expect(focusedTitle(), 'video 0');
      expect(repo.previews, isEmpty);
      expect(grid.beginCardActions(), isTrue);
      await tester.pumpAndSettle();
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('预览'), findsOneWidget);
      expect(repo.previews, isEmpty);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      await tester.pump(const Duration(seconds: 1));
      expect(repo.previews, [_video(0).id]);
    },
  );

  testWidgets(
    'timeline day selection keeps exact episode when opening in background',
    (tester) async {
      final links = <Uri>[];
      await mount(
        tester,
        WorkspaceLinkScope(
          openBackground: links.add,
          child: const FeedScreen(
            channel: HomeChannel.bangumi,
            initialSection: '时间表',
          ),
        ),
      );
      await focus(tester, '全部');
      await key(tester, LogicalKeyboardKey.arrowRight);
      await key(tester, LogicalKeyboardKey.arrowRight);
      expect(find.byType(TelevisionBrowseCard), findsNWidgets(2));
      await key(tester, LogicalKeyboardKey.enter);
      expect(find.text('第二天'), findsOneWidget);
      expect(find.text('第一天'), findsNothing);
      expect(grid.beginCardActions(), isTrue);
      await tester.pumpAndSettle();
      await key(tester, LogicalKeyboardKey.enter);
      await key(tester, LogicalKeyboardKey.arrowDown);
      await key(tester, LogicalKeyboardKey.enter);
      expect(links.single.toString(), '/pgc/season/12?ep=29');
      expect(repo.calls, ['时间表']);
    },
  );

  testWidgets('popular and weekly list load only after confirmation', (
    tester,
  ) async {
    await mount(tester, const FeedScreen(channel: HomeChannel.popular));
    await focus(tester, '综合热门');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(repo.calls, ['all']);
    await key(tester, LogicalKeyboardKey.enter);
    expect(repo.calls, ['all', 'weeks', 'week10']);
    expect(grid.restore(), isTrue);
    await tester.pumpAndSettle();
    expect(focusedTitle(), 'video 0');
  });
  testWidgets('cinema section has one remote target and an actions menu', (
    tester,
  ) async {
    await mount(tester, const FeedScreen(channel: HomeChannel.cinema));
    await focus(tester, '推荐');
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(repo.calls, ['推荐']);
    await key(tester, LogicalKeyboardKey.enter);
    expect(repo.calls, ['推荐', '电影']);
    expect(grid.beginCardActions(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(TelevisionBrowseCard), findsOneWidget);
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('打开'), findsOneWidget);
  });

  testWidgets('search categories reveal the final user tab before loading it', (
    tester,
  ) async {
    final draft = TextEditingController(text: '测试');
    addTearDown(draft.dispose);
    await mount(
      tester,
      Column(
        children: [
          SearchEntryHeader(
            controller: draft,
            onSearch: (_) {},
            navigation: const SearchCategoryBar(),
          ),
          const Expanded(child: SearchScreen(query: '测试')),
        ],
      ),
      width: 410,
    );
    await focus(tester, '综合');
    for (var i = 1; i < SearchCategory.values.length; i++) {
      await key(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(find.text('用户').hitTestable(), findsOneWidget);
    final search = find.byKey(const ValueKey('workspace-search'));
    expect(
      tester.getCenter(search).dy,
      closeTo(tester.getCenter(find.text('用户')).dy, 4),
    );
    expect(
      tester.getTopRight(find.text('用户')).dx,
      lessThan(tester.getTopLeft(search).dx),
    );
    expect(repo.calls, ['all']);
    await key(tester, LogicalKeyboardKey.enter);
    expect(repo.calls, ['all', 'user']);
    expect(grid.beginCardActions(), isTrue);
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.text('打开'), findsOneWidget);
  });
  testWidgets('search history deletion has its own visible target', (
    tester,
  ) async {
    await mount(
      tester,
      SearchHistoryChip(
        query: '关键词',
        onSearch: () => repo.calls.add('open'),
        onDelete: () => repo.calls.add('delete'),
      ),
    );
    await focus(tester, '关键词');
    await key(tester, LogicalKeyboardKey.arrowRight);
    await key(tester, LogicalKeyboardKey.enter);
    expect(repo.calls, ['delete']);
  });
}

VideoSummary _video(int index) => VideoSummary(
  id: VideoId('BV${index.toString().padLeft(10, '0')}'),
  title: 'video $index',
  coverUrl: '',
  author: '作者',
  duration: Duration.zero,
);

class _Repo
    implements
        FeedRepository,
        HomeRepository,
        PopularFeedRepository,
        SearchRepository,
        VideoCardOperations {
  final calls = <String>[];
  final previews = <VideoId>[];
  @override
  String get accountScope => 'test';
  PageResult<VideoSummary> _page(String label) {
    calls.add(label);
    return PageResult(items: List.generate(32, _video), hasMore: false);
  }

  @override
  Future<List<VideoCategory>> loadCategories({
    required RequestCancellation cancellation,
  }) async => const [];
  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) async => _page('feed');
  @override
  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  }) async => _page('all');
  @override
  Future<List<PopularWeek>> loadPopularWeeks({
    required RequestCancellation cancellation,
  }) async {
    calls.add('weeks');
    return const [
      PopularWeek(number: 10, name: '第10期'),
      PopularWeek(number: 9, name: '第9期'),
    ];
  }

  @override
  Future<PageResult<VideoSummary>> loadPopularWeek({
    required int number,
    required RequestCancellation cancellation,
  }) async => _page('week$number');
  @override
  Future<PageResult<VideoSummary>> loadPrecious({
    required RequestCancellation cancellation,
  }) async => _page('precious');
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    calls.add(query.section);
    if (query.section == '时间表') {
      return const HomePage([
        HomeEntry(
          id: '12:22',
          title: '第一天',
          kind: HomeEntryKind.season,
          timelineDay: '12-12',
        ),
        HomeEntry(
          id: '12:29',
          title: '第二天',
          kind: HomeEntryKind.season,
          timelineDay: '12-13',
        ),
      ], hasMore: false);
    }
    return const HomePage([
      HomeEntry(id: '12', title: '影视', kind: HomeEntryKind.season),
    ], hasMore: false);
  }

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
  }) async {
    calls.add(category.name);
    return SearchPage(
      items: [
        if (category == SearchCategory.user)
          SearchUserEntry(id: const UserId('42'), name: '用户42')
        else
          SearchVideoEntry(_video(1)),
      ],
      hasMore: false,
    );
  }

  @override
  Future<VideoCardPreviewSession?> preview(
    VideoId id,
    RequestCancellation cancellation, {
    String? cid,
  }) async {
    previews.add(id);
    return null;
  }

  @override
  bool isAdded(VideoId id) => false;
  @override
  Future<WatchLaterResult> addWatchLater(VideoId id) =>
      throw StateError('Unexpected write');
}
