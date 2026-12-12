import 'package:flutter/services.dart';

import '../../support/television_test_host.dart';

import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/library/application/library_controller.dart';
import 'package:bilisail/features/library/domain/library_repository.dart';
import 'package:bilisail/features/library/presentation/history_screen.dart';
import 'package:bilisail/features/video/application/watch_later_queue_registry.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';

void main() {
  late _Library repository;
  late ProviderContainer container;
  late GoRouter router;
  var epoch = 4;

  Future<void> showList(
    WidgetTester tester, {
    double width = 900,
    bool television = false,
    double scale = 1,
    bool onlyWatched = false,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    repository = _Library(onlyWatched: onlyWatched);
    epoch = 4;
    container = ProviderContainer(
      overrides: [
        homeRepositoryProvider.overrideWithValue(repository),
        libraryRepositoryProvider.overrideWithValue(repository),
        sessionEpochProvider.overrideWithValue(() => epoch),
      ],
    );
    addTearDown(container.dispose);
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(
            body: FeedScreen(channel: HomeChannel.watchLater, isSignedIn: true),
          ),
        ),
        GoRoute(
          path: '/history',
          builder: (_, _) =>
              const Scaffold(body: HistoryScreen(showHeading: false)),
        ),
        GoRoute(
          path: '/video/:bvid',
          builder: (_, _) => const SizedBox.shrink(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: withTelevisionScope(
          enabled: television,
          MaterialApp.router(
            routerConfig: router,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: AppNoticeHost(child: child!),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('TV defaults to cancel and cleans only the selected scope', (
    tester,
  ) async {
    await showList(tester, television: true);
    Focus.of(tester.element(find.text('一键清空'))).requestFocus();
    await tester.pumpAndSettle();
    await pressRemote(tester);
    expect(find.text('清空稍后再看？'), findsOneWidget);
    await pressRemote(tester);
    expect(repository.clears, isEmpty);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(find.text('清理已观看？'), findsOneWidget);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(repository.clears, [WatchLaterClear.watched]);
    expect(find.text('未完成一'), findsOneWidget);
    expect(find.text('看完了'), findsNothing);
  });

  for (final width in [320.0, 600.0, 1280.0]) {
    testWidgets('watch later and history align tabs at $width', (tester) async {
      await showList(tester, width: width);
      final all = tester.getRect(find.text('全部'));
      var previous = tester.getRect(find.text('未看完'));
      for (final label in ['一键清空', '清理已观看', '观看全部']) {
        final action = width < 600
            ? findMaterialTooltip(label)
            : find.text(label);
        expect(action.hitTestable(), findsOneWidget);
        final bounds = tester.getRect(action);
        expect(bounds.left, greaterThanOrEqualTo(previous.right));
        expect(bounds.center.dy, closeTo(all.center.dy, 1));
        previous = bounds;
      }
      router.go('/history');
      await tester.pumpAndSettle();
      expect(tester.getRect(find.text('全部')), all);
      expect(tester.takeException(), isNull);
    });
  }

  for (final unfinished in [false, true]) {
    testWidgets(
      'play all uses first valid video in active tab (unfinished=$unfinished)',
      (tester) async {
        await showList(tester);
        if (unfinished) await tap(tester, '未看完');
        await tap(tester, '观看全部');
        final uri = router.routeInformationProvider.value.uri;
        final expected = [
          if (!unfinished) 'BV1234567890',
          'BV1234567891',
          'BV1234567892',
        ];
        expect(uri.path, '/video/${expected.first}');
        final queue = container
            .read(watchLaterQueueRegistryProvider)
            .resolve(
              uri.queryParameters['queue'],
              scope: repository.accountScope,
              sessionEpoch: epoch,
            );
        expect(queue?.items.map((item) => item.video.id.value), expected);
        expect(repository.clears, isEmpty);
      },
    );
  }

  testWidgets(
    'confirmed cleanup refreshes retained tabs and cancellation never writes',
    (tester) async {
      await showList(tester);
      await tap(tester, '一键清空');
      expect(repository.clears, isEmpty);
      await tap(tester, '取消');
      await tap(tester, '未看完');
      await tap(tester, '清理已观看');
      expect(repository.clears, isEmpty);
      await tap(tester, '确认清理');
      expect(repository.clears, [WatchLaterClear.watched]);
      expect(find.text('未完成一'), findsOneWidget);
      await tap(tester, '全部');
      expect(find.text('看完了'), findsNothing);
      expect(find.text('未完成二'), findsOneWidget);
      await tap(tester, '一键清空');
      await tap(tester, '确认清空');
      expect(repository.clears, [WatchLaterClear.watched, WatchLaterClear.all]);
      expect(find.text('这里暂时没有内容'), findsOneWidget);
      await tap(tester, '未看完');
      expect(find.text('这里暂时没有内容'), findsOneWidget);
      await tap(tester, '观看全部');
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('empty unfinished tab still allows cleanup at large text size', (
    tester,
  ) async {
    await showList(tester, width: 320, scale: 2, onlyWatched: true);
    await tester.ensureVisible(find.text('未看完'));
    await tap(tester, '未看完');
    expect(find.text('这里暂时没有内容'), findsOneWidget);
    await tester.tap(findMaterialTooltip('清理已观看'));
    await tester.pumpAndSettle();
    await tap(tester, '确认清理');
    expect(repository.clears, [WatchLaterClear.watched]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new session cannot accept the old confirmation', (
    tester,
  ) async {
    await showList(tester, width: 320);
    await tester.tap(findMaterialTooltip('一键清空'));
    await tester.pumpAndSettle();
    epoch++;
    await tap(tester, '确认清空');
    expect(repository.clears, isEmpty);
    expect(find.text('看完了'), findsOneWidget);
  });
}

final class _Library
    implements
        HomeRepository,
        HomeWatchLaterCleanupRepository,
        LibraryRepository {
  _Library({required this.onlyWatched});
  final bool onlyWatched;
  @override
  String get accountScope => 'user:7';
  final clears = <WatchLaterClear>[];

  @override
  Future<void> clearWatchLater(
    WatchLaterClear mode, {
    required String scope,
    required RequestCancellation cancellation,
  }) async {
    expect(scope, accountScope);
    clears.add(mode);
  }

  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async => HomePage([
    if (!clears.contains(WatchLaterClear.all)) ...[
      if (!onlyWatched) ...[
        const HomeEntry(id: 'invalid', title: '失效', kind: HomeEntryKind.video),
        const HomeEntry(
          id: 'pgc',
          bvid: 'BV1234567893',
          title: '番剧',
          isPgc: true,
          kind: HomeEntryKind.video,
        ),
      ],
      if (query.section == '全部' && clears.isEmpty)
        const HomeEntry(
          id: 'a',
          bvid: 'BV1234567890',
          title: '看完了',
          kind: HomeEntryKind.video,
        ),
      if (!onlyWatched) ...[
        const HomeEntry(
          id: 'b',
          bvid: 'BV1234567891',
          title: '未完成一',
          kind: HomeEntryKind.video,
        ),
        const HomeEntry(
          id: 'c',
          bvid: 'BV1234567892',
          title: '未完成二',
          kind: HomeEntryKind.video,
        ),
      ],
    ],
  ], hasMore: false);

  @override
  Future<WatchHistoryPage> loadHistory({
    HistoryCategory category = HistoryCategory.all,
    String keyword = '',
    String? cursor,
    required RequestCancellation cancellation,
  }) async => const WatchHistoryPage([], hasMore: false);
}
