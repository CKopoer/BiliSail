import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/data/api_feed_repository.dart';
import 'package:bilisail/features/feed/data/api_home_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/feed/presentation/pgc_home_header.dart';
import 'package:bilisail/shared/ui/season_card.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';

const _index = '/pgc/season/index/result';
const _conditions = '/pgc/season/index/condition';
const _schedule = '/pgc/web/timeline';
const _following = '/x/space/bangumi/follow/list';

void main() {
  late _Transport http;
  late ApiRequests requests;
  late BiliApiClient api;
  late ApiHomeRepository repository;
  late String scope;
  late List<Uri> links;
  late List<String> sections;

  setUp(() {
    scope = 'user:7';
    links = [];
    sections = [];
    http = _Transport();
    requests = ApiRequests();
    api = BiliApiClient(transport: http, sessionProvider: requests);
    addTearDown(api.close);
    repository = ApiHomeRepository(
      HomeClient(api),
      requests,
      accountScope: () => scope,
    );
  });

  Future<void> mount(
    WidgetTester tester,
    HomeChannel channel, {
    String? section,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          homeRepositoryProvider.overrideWithValue(repository),
          feedRepositoryProvider.overrideWithValue(
            ApiFeedRepository(api, requests),
          ),
          homeControllerProvider.overrideWith2(HomeController.new),
        ],
        child: MaterialApp(
          theme: BiliTheme.light(),
          home: Scaffold(
            body: WorkspaceLinkScope(
              openBackground: links.add,
              child: FeedScreen(
                channel: channel,
                initialSection: section,
                onSectionChanged: sections.add,
                isSignedIn: scope != 'guest',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('a narrow calendar reveals dates before and after today', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            child: PgcDayTabs(
              days: [
                for (var i = 7; i <= 19; i++)
                  (date: '12-$i', dayOfWeek: i % 7 + 1, isToday: i == 13),
              ],
              selected: '12-13',
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final center = tester.getCenter(find.byType(PgcDayTabs)).dx;
    expect(tester.getCenter(find.text('今天 12-13')).dx, closeTo(center, 3));
    for (final i in [12, 14]) {
      expect(
        find.byKey(ValueKey('pgc-day-12-$i')).hitTestable(),
        findsOneWidget,
      );
    }
  });

  for (final (channel, type) in [
    (HomeChannel.bangumi, '1'),
    (HomeChannel.guochuang, '4'),
  ]) {
    testWidgets('${channel.name} shares calendar and follows with full tabs', (
      tester,
    ) async {
      await mount(tester, channel);
      expect(http.query(_schedule).single['types'], type);
      expect(http.query(_following).single['type'], '1');
      expect(http.query(_following).single['vmid'], '7');
      expect(http.query(_index).single['season_type'], type);
      expect(find.text('最近追番'), findsOneWidget);
      expect(find.text('看到第9集'), findsOneWidget);
      expect(find.text('追番时间表'), findsOneWidget);
      expect(find.text('今天 12-13'), findsOneWidget);
      expect(find.text('今日连载'), findsOneWidget);
      expect(find.text('周一新番'), findsNothing);
      expect(find.text('大会员'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(SeasonCard), matching: find.text('独播')),
        findsOneWidget,
      );
      await tap(tester, find.text('周二 12-15'));
      expect(find.text('当天暂无更新'), findsOneWidget);
      await tap(tester, find.text('周一 12-14'));
      expect(find.text('19:00 · 第5话'), findsOneWidget);
      await tester.tap(
        find.text('周一新番'),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      expect(links.single.toString(), '/pgc/season/23?ep=45');
      await tap(tester, find.text('查看全部').last);
      expect(sections.last, '时间表');
      expect(find.text('周一新番'), findsOneWidget);
      expect(find.text('今日连载'), findsNothing);
      await tap(tester, find.text('全部'));
      expect(find.text('今日连载'), findsOneWidget);
      expect(find.text('周一新番'), findsOneWidget);
      await tap(tester, find.text('周二 12-15'));
      expect(find.text('当天暂无更新'), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('home-section-推荐')));
      await tap(tester, find.text('查看全部').first);
      expect(sections.last, '我的追番');
      expect(find.text('看到第9集'), findsOneWidget);
      expect(http.query(_schedule), hasLength(1));
      expect(http.query(_following), hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'cinema mixes recommendations, separates drama follows and category filters',
    (tester) async {
      await mount(tester, HomeChannel.cinema);
      expect(find.text('最近追剧'), findsOneWidget);
      expect(find.text('追番时间表'), findsNothing);
      expect(http.query(_following).single['type'], '2');
      expect(http.query(_schedule), isEmpty);
      expect(http.query(_index).single['index_type'], '102');
      await tap(tester, find.text('查看全部'));
      expect(sections.last, '我的追剧');
      expect(http.query(_following), hasLength(1));
      await tap(tester, find.byKey(const ValueKey('home-section-电影')));
      expect(http.query(_conditions).last['season_type'], '2');
      await tap(tester, find.byKey(const ValueKey('pgc-filter-toggle')));
      await tap(tester, find.text('限时免费'));
      expect(http.query(_index).last, containsPair('season_status', '1,6'));
      expect(find.text('筛选后作品'), findsOneWidget);
      await tap(tester, find.text('播放数量 ↓'));
      expect(http.query(_index).last['sort'], '1');
      expect(http.query(_index).last['season_status'], '1,6');
      await tap(tester, find.byKey(const ValueKey('home-section-纪录片')));
      expect(http.query(_index).last['season_type'], '3');
      expect(http.query(_index).last.containsKey('season_status'), isFalse);
      await tap(tester, find.byKey(const ValueKey('home-section-电影')));
      expect(find.text('筛选后作品'), findsOneWidget);
      expect(find.text('播放数量 ↑'), findsOneWidget);
      await tap(tester, findMaterialTooltip('重置筛选'));
      expect(http.query(_index).last.containsKey('season_status'), isFalse);
      expect(http.query(_index).last['sort'], '0');
      expect(http.query(_conditions), hasLength(3));
    },
  );

  Future<ScrollPosition> scrollToSort(
    WidgetTester tester,
    HomeChannel channel,
  ) async {
    http.resultCount = 20;
    await mount(tester, channel);
    final position = Scrollable.of(
      tester.element(find.byType(PgcHomeFilters)),
      axis: Axis.vertical,
    ).position;
    position.jumpTo(160);
    await tester.pumpAndSettle();
    expect(position.pixels, 160);
    return position;
  }

  final order = find.byKey(const ValueKey('pgc-filter-order-5'));
  for (final channel in [
    HomeChannel.bangumi,
    HomeChannel.guochuang,
    HomeChannel.cinema,
  ]) {
    testWidgets('${channel.name} keeps the sort bar in place during reload', (
      tester,
    ) async {
      final position = await scrollToSort(tester, channel);
      final top = tester.getTopLeft(order).dy;
      final extent = position.maxScrollExtent;
      final held = http.holdNext(_index);
      await tester.tap(order);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(held.started.isCompleted, isTrue);
      expect(http.query(_index).last['order'], '5');
      expect(position.pixels, 160);
      expect(tester.getTopLeft(order).dy, top);
      held.release.complete();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(order).dy, top);
      expect(position.maxScrollExtent, extent);
      await tap(tester, order);
      expect(http.query(_index).last['sort'], '1');
      expect(tester.getTopLeft(order).dy, top);
    });
  }

  testWidgets('short, empty and failed results keep the sort bar visible', (
    tester,
  ) async {
    final position = await scrollToSort(tester, HomeChannel.cinema);
    final top = tester.getTopLeft(order).dy;
    http.resultCount = 1;
    await tap(tester, order);
    expect(find.text('推荐作品'), findsOneWidget);
    expect(tester.getTopLeft(order).dy, top);
    expect(position.maxScrollExtent, 160);
    http.resultCount = 0;
    await tap(tester, order);
    expect(find.text('没有符合筛选条件的内容'), findsOneWidget);
    expect(tester.getTopLeft(order).dy, top);
    http.failOnce.add(_index);
    await tap(tester, order);
    expect(find.text('重试'), findsOneWidget);
    expect(tester.getTopLeft(order).dy, top);
    http.resultCount = 20;
    await tap(tester, find.text('重试'));
    expect(tester.getTopLeft(order).dy, top);
    expect(position.maxScrollExtent, greaterThan(160));

    // A full refresh at the top should not retain the filter's extra space.
    position.jumpTo(0);
    http.resultCount = 1;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(position.maxScrollExtent, 0);
  });

  testWidgets('sorting respects scrolling while the request is pending', (
    tester,
  ) async {
    final position = await scrollToSort(tester, HomeChannel.bangumi);
    final held = http.holdNext(_index);
    await tester.tap(order);
    await tester.pump();
    position.jumpTo(80);
    await tester.pump();
    held.release.complete();
    await tester.pumpAndSettle();
    expect(position.pixels, 80);
  });

  testWidgets('guest browses calendar without reading personal lists', (
    tester,
  ) async {
    scope = 'guest';
    await mount(tester, HomeChannel.bangumi);
    expect(find.text('追番时间表'), findsOneWidget);
    expect(find.text('最近追番'), findsNothing);
    await tap(tester, find.text('我的追番'));
    expect(find.text('登录后可查看我的追番'), findsOneWidget);
    expect(http.query(_following), isEmpty);
  });

  testWidgets('status filters never replace the recent follows preview', (
    tester,
  ) async {
    await mount(tester, HomeChannel.cinema);
    await tap(tester, find.text('查看全部'));
    for (final (label, code) in [('想看', '1'), ('在看', '2'), ('看过', '3')]) {
      await tap(tester, find.text(label));
      expect(http.query(_following).last['follow_status'], code);
      expect(http.query(_following).last['pn'], '1');
      expect(find.text('状态$code'), findsOneWidget);
    }
    await tap(tester, find.byKey(const ValueKey('home-section-推荐')));
    expect(find.text('我的收藏剧集'), findsOneWidget);
    expect(find.text('状态3'), findsNothing);
    await tap(tester, find.text('查看全部'));
    expect(find.text('我的收藏剧集'), findsOneWidget);
    expect(http.query(_following), hasLength(4));
  });

  testWidgets('guest drama tab offers login without a follow request', (
    tester,
  ) async {
    scope = 'guest';
    await mount(tester, HomeChannel.cinema, section: '我的追剧');
    expect(find.text('登录后可查看我的追剧'), findsOneWidget);
    expect(http.calls, isEmpty);
  });

  testWidgets('header failures retry independently and leave the grid usable', (
    tester,
  ) async {
    http.failOnce.addAll([_schedule, _following, _conditions]);
    await mount(tester, HomeChannel.bangumi);
    expect(find.text('推荐作品'), findsOneWidget);
    for (final title in ['最近追番', '追番时间表', '筛选条件']) {
      await tap(tester, find.text('$title加载失败，重试'));
    }
    expect(find.text('今日连载'), findsOneWidget);
    expect(find.text('看到第9集'), findsOneWidget);
    expect(find.text('筛选'), findsOneWidget);
    expect(http.query(_index), hasLength(1));
    await tap(tester, findMaterialTooltip('刷新列表'));
    expect(http.query(_conditions), hasLength(2));
    expect(http.query(_index), hasLength(2));
    expect(http.query(_following), hasLength(3));
    expect(http.query(_schedule), hasLength(3));
  });

  const query = (
    channel: HomeChannel.bangumi,
    section: '番剧索引',
    scope: 'user:7',
    folderId: null,
  );
  test(
    'a new filter cancels stale pagination and keeps its own page cursor',
    () async {
      final container = ProviderContainer(
        overrides: [homeRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      final provider = homeControllerProvider(query);
      container.listen(provider, (_, _) {});
      final controller = container.read(provider.notifier);
      http.more = true;
      await Future<void>.delayed(Duration.zero);
      final held = http.holdNext(_index);
      final previous = controller.loadMore();
      await held.started.future;
      final next = {'season_status': '1,6'};
      await controller.filterPgc(next);
      next.clear();
      expect(held.signal?.isCancelled, isTrue);
      held.release.complete();
      await previous;
      expect(container.read(provider).items.requireValue.single.title, '筛选后作品');
      await controller.loadMore();
      await controller.refresh();
      expect(http.query(_index).map((q) => (q['page'], q['season_status'])), [
        ('1', null),
        ('2', null),
        ('1', '1,6'),
        ('2', '1,6'),
        ('1', '1,6'),
      ]);
    },
  );

  for (final sameAccount in [true, false]) {
    test(
      'rejects late filter results when session changes (same account $sameAccount)',
      () async {
        final held = http.holdNext(_conditions);
        final response = repository.loadPgcFilters(
          query,
          cancellation: RequestCancellation(),
        );
        await held.started.future;
        if (sameAccount) {
          requests.advanceSession();
        } else {
          scope = 'user:8';
        }
        held.release.complete();
        await expectLater(
          response,
          throwsA(
            isA<AppFailure>().having(
              (e) => e.kind,
              'kind',
              AppFailureKind.cancelled,
            ),
          ),
        );
      },
    );
  }
}

final class _Held {
  final started = Completer<void>();
  final release = Completer<void>();
  ApiCancellation? signal;
}

final class _Transport implements ApiTransport {
  final calls = <Uri>[];
  final failOnce = <String>{};
  final _pending = <String, _Held>{};
  bool more = false;
  int resultCount = 1;
  _Held holdNext(String path) => _pending[path] = _Held();

  Iterable<Map<String, String>> query(String path) =>
      calls.where((uri) => uri.path == path).map((uri) => uri.queryParameters);

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    calls.add(uri);
    if (_pending.remove(uri.path) case final held?) {
      held.signal = cancellation;
      held.started.complete();
      await held.release.future;
    }
    final params = uri.queryParameters;
    final filtered = params.containsKey('season_status');
    final body = failOnce.remove(uri.path)
        ? {'code': -400}
        : switch (uri.path) {
            _conditions => {
              'code': 0,
              'data': {
                'order': [
                  {'field': '2', 'name': '播放数量', 'sort': '0,1'},
                  {'field': '5', 'name': '开播时间', 'sort': '0,1'},
                ],
                'filter': [
                  {
                    'field': 'season_status',
                    'name': '付费',
                    'values': [
                      {'keyword': '-1', 'name': '全部付费'},
                      {'keyword': '1,6', 'name': '限时免费'},
                    ],
                  },
                ],
              },
            },
            _schedule => {
              'code': 0,
              'result': [
                {
                  'date': '12-13',
                  'day_of_week': 7,
                  'is_today': 1,
                  'episodes': [
                    {
                      'season_id': 22,
                      'episode_id': 44,
                      'title': '今日连载',
                      'pub_time': '12:00',
                    },
                  ],
                },
                {
                  'date': '12-14',
                  'day_of_week': 1,
                  'is_today': 0,
                  'episodes': [
                    {
                      'season_id': 23,
                      'episode_id': 45,
                      'title': '周一新番',
                      'pub_time': '19:00',
                      'pub_index': '第5话',
                    },
                  ],
                },
                {
                  'date': '12-15',
                  'day_of_week': 2,
                  'is_today': 0,
                  'episodes': [],
                },
              ],
            },
            _following => {
              'code': 0,
              'data': {
                'total': 1,
                'list': [
                  {
                    'season_id': 19,
                    'title': params['follow_status'] == null
                        ? '我的收藏剧集'
                        : '状态${params['follow_status']}',
                    'progress': '看到第9集',
                    'badge': '大会员',
                  },
                ],
              },
            },
            _index => {
              'code': 0,
              'data': {
                'has_next': more ? 1 : 0,
                'list': [
                  for (var i = 0; i < resultCount; i++)
                    {
                      'season_id': '${params['page']}${100 + i}',
                      'title': filtered ? '筛选后作品' : '推荐作品',
                      'badge_info': {'text': '独播'},
                    },
                ],
              },
            },
            _ => throw StateError('Unexpected request ${uri.path}'),
          };
    return ApiHttpResponse(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode(body))),
      const {},
    );
  }
}
