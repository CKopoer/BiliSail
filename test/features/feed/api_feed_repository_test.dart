import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/data/api_feed_repository.dart';
import 'package:bilisail/features/feed/domain/popular_feed.dart';
import 'package:bilisail/shared/application/recommendation_filter_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only comprehensive popular omits account cookies on the first and next page', () async {
    final transport = _Transport();
    final requests = ApiRequests();
    final api = BiliApiClient(transport: transport, sessionProvider: requests);
    addTearDown(api.close);
    api.cookieJar.receive(Uri.https('api.bilibili.com'), [
      'SESSDATA=fixture; Domain=.bilibili.com; Path=/; Secure',
      'DedeUserID=7; Domain=.bilibili.com; Path=/; Secure',
    ]);
    final guest = ApiFeedRepository.guest(
      api,
      requests,
      appIdentity: null,
      transport: transport,
    );
    addTearDown(guest.api.close);
    final container = ProviderContainer(
      overrides: [
        feedRepositoryProvider.overrideWithValue(
          ApiFeedRepository(api, requests),
        ),
        guestFeedRepositoryProvider.overrideWithValue(guest),
        recommendationSettingsProvider.overrideWithValue(
          RecommendationSettings(popularAsGuest: true),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(feedControllerProvider.notifier);
    await controller.selectPopular();
    await controller.loadMore();
    await controller.selectPopularSection(PopularSection.weekly);
    await controller.selectPopularSection(PopularSection.precious);
    await container.read(rankingCategoriesProvider.future);
    await controller.selectPopularSection(PopularSection.ranking);
    expect(transport.requests.map((uri) => uri.path), [
      '/x/web-interface/popular',
      '/x/web-interface/popular',
      '/x/web-interface/nav',
      '/x/web-interface/popular/series/list',
      '/x/web-interface/popular/series/one',
      '/x/web-interface/popular/precious',
      '/x/kv-frontend/namespace/data',
      '/x/web-interface/ranking/v2',
    ]);
    for (final cookie in transport.cookies.take(2)) {
      expect(cookie, isNot(contains('SESSDATA')));
      expect(cookie, isNot(contains('DedeUserID')));
    }
    for (final cookie in transport.cookies.skip(2)) {
      expect(cookie, contains('SESSDATA=fixture'));
      expect(cookie, contains('DedeUserID=7'));
    }
  });

  test(
    'ranking and video feeds use their own official directory orders',
    () async {
      final transport = _Transport();
      final requests = ApiRequests();
      final api = BiliApiClient(
        transport: transport,
        sessionProvider: requests,
      );
      addTearDown(api.close);
      final repository = ApiFeedRepository(api, requests);
      final rankingRegions = await repository.loadRankingCategories(
        cancellation: RequestCancellation(),
      );
      expect(transport.requests.single.path, '/x/kv-frontend/namespace/data');
      expect(rankingRegions.map((region) => (region.name, region.id)), const [
        ('游戏', '1008'),
        ('新动画名称', '1005'),
        ('新增分区', '9999'),
      ]);
      for (final id in ['0', ...rankingRegions.map((region) => region.id)]) {
        final page = await repository.loadRanking(
          categoryId: id,
          cancellation: RequestCancellation(),
        );
        final uri = transport.requests.last;
        expect(uri.host, 'api.bilibili.com');
        expect(uri.path, '/x/web-interface/ranking/v2');
        expect(uri.queryParameters['rid'], id);
        expect(uri.queryParameters['type'], 'all');
        expect(uri.queryParameters['w_rid'], isNotEmpty);
        expect(uri.queryParameters['wts'], isNotEmpty);
        expect(uri.queryParameters.containsKey('pn'), isFalse);
        expect(page.hasMore, isFalse);
        expect(page.items.single.title, '榜单$id');
        expect(page.items.single.playCount, 42);
        expect(
          page.items.single.cover43Url,
          Uri.parse('https://i0.hdslb.com/cover43.jpg'),
        );
      }
      final categories = await repository.loadCategories(
        cancellation: RequestCancellation(),
      );
      expect(categories.map((region) => (region.name, region.id)), [
        ('动物', '1024'),
        ('舞蹈', '1004'),
        ('新动画名称', '1005'),
      ]);
      for (final category in categories) {
        final id = category.id;
        await repository.loadFeed(
          page: 2,
          categoryId: id,
          cancellation: RequestCancellation(),
        );
        final uri = transport.requests.last;
        expect(uri.path, '/x/web-interface/region/feed/rcmd');
        expect(uri.queryParameters['from_region'], id);
        expect(uri.queryParameters['display_id'], '2');
      }
      expect(
        transport.requests
            .where((uri) => uri.path.endsWith('/ranking/v2'))
            .length,
        4,
      );
      expect(
        transport.requests.any((uri) => uri.path.endsWith('/popular')),
        isFalse,
      );
    },
  );
}

final class _Transport implements ApiTransport {
  final List<Uri> requests = [];
  final List<String> cookies = [];

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    requests.add(uri);
    cookies.add(headers['Cookie'] ?? '');
    final Object data;
    if (uri.path.endsWith('/nav')) {
      data = {
        'wbi_img': {
          'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
          'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
        },
      };
    } else if (uri.path == '/x/kv-frontend/namespace/data') {
      expect(uri.queryParameters, {'appKey': '333.1339', 'nscode': '10'});
      data = {
        'data': {
          'channel_list.popular_page_sort': jsonEncode([
            'game',
            'douga',
            'future',
            'anime',
            'all',
          ]),
          'channel_list.sort': jsonEncode([
            'anime',
            'animal',
            'missing',
            'dance',
            'douga',
            'duplicate',
            'all',
          ]),
          'channel_list.game': jsonEncode({'tid': 1008, 'name': '游戏'}),
          'channel_list.douga': jsonEncode({'tid': 1005, 'name': '新动画名称'}),
          'channel_list.future': jsonEncode({'tid': 9999, 'name': '新增分区'}),
          'channel_list.anime': jsonEncode({'seasonType': 1, 'name': '番剧'}),
          'channel_list.all': jsonEncode({'tid': 0, 'name': '全部'}),
          'channel_list.animal': jsonEncode({
            'tid': 1024,
            'channelId': 22,
            'name': '动物',
            'sub': [
              {'tid': 2167, 'name': '猫'},
            ],
          }),
          'channel_list.dance': jsonEncode({'tid': 1004, 'name': '舞蹈'}),
          'channel_list.duplicate': jsonEncode({'tid': '1004', 'name': '重复'}),
        },
      };
    } else {
      final entry = {
        'bvid': 'BV1234567890',
        'title': '榜单${uri.queryParameters['rid']}',
        'duration': 60,
        'cover43': '//i0.hdslb.com/cover43.jpg',
        'owner': {'name': 'UP'},
        'stat': {'view': 42, 'danmaku': 2},
      };
      data = switch (uri.path) {
        '/x/web-interface/popular/series/list' => {
          'list': [
            {'number': 10, 'name': '第10期'},
          ],
        },
        '/x/web-interface/popular' ||
        '/x/web-interface/popular/series/one' ||
        '/x/web-interface/popular/precious' ||
        '/x/web-interface/ranking/v2' => {
          'list': [entry],
        },
        '/x/web-interface/region/feed/rcmd' => {
          'archives': [entry],
        },
        _ => throw StateError('Unexpected endpoint: ${uri.path}'),
      };
    }
    return ApiHttpResponse(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode({'code': 0, 'data': data}))),
      const {},
    );
  }
}
