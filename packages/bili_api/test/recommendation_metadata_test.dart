import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

void main() {
  test(
    'HD Story uses tablet parameters and signs with the same identity',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      await api.getStoryFeatured(
        batch: 1,
        buvid: 'local-test-device-123',
        profile: ApiAppProfile.hd,
        accessToken: 'app-fixture',
        appAccountMid: '42',
      );
      final query = transport.requests.single.queryParameters;
      expect(query['appkey'], 'dfca71928277209b');
      expect(query['mobi_app'], 'android_hd');
      expect(query['build'], '2001100');
      expect(query['access_key'], 'app-fixture');
      expect(jsonDecode(query['statistics']!)['appId'], 5);
    },
  );

  test(
    'featured desktop batches use the Electron profile and WBI signature',
    () async {
      final transport = _Transport()..includeAds = true;
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      for (final (batch, refresh, type) in [
        (1, false, '0'),
        (2, false, '4'),
        (1, true, '3'),
      ]) {
        final page = await api.getDesktopFeatured(
          batch: batch,
          refresh: refresh,
        );
        final uri = transport.requests.last;
        expect(uri.host, 'api.bilibili.com');
        expect(uri.path, '/x/web-interface/wbi/index/top/feed/rcmd');
        final query = Map.of(uri.queryParameters);
        expect(query.remove('w_rid'), matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(int.tryParse(query.remove('wts') ?? ''), isNotNull);
        expect(query, {
          'plat': '1',
          'feed_version': 'CLIENT_SELECTED',
          'ps': '10',
          'fresh_idx': '$batch',
          'fresh_type': type,
          'web_location': 'bilibili-electron',
        });
        expect(page.items.single.previewCid, '77');
        expect(page.items.single.featuredTrackId, 'sample-track');
        expect(page.items.single.recommendationFeedback?.aid, '4');
        expect(page.items.single.recommendationFeedback?.ownerMid, '92');
      }
    },
  );

  test(
    'signed Story batches keep their seed and map nested playback identifiers',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      for (final batch in [1, 2]) {
        final page = await api.getStoryFeatured(
          batch: batch,
          buvid: 'local-test-device-123',
          aid: '4',
          cid: '77',
          bvid: 'BV1234567890',
          trackId: 'sample',
          from: 7,
          fromSpmid: 'tm.recommend.0.0',
          goto: 'vertical_av',
          storyParam: 'entry%2Fa +&=',
          requestFrom: 3,
        );
        final uri = transport.requests.last;
        expect(uri.host, 'app.bilibili.com');
        expect(uri.path, '/x/v2/feed/index/story');
        expect(uri.queryParameters, containsPair('display_id', '$batch'));
        expect(uri.queryParameters, containsPair('aid', '4'));
        expect(uri.queryParameters, containsPair('trackid', 'sample'));
        final query = uri.queryParameters;
        expect(query['pull'], batch == 1 ? '1' : '0');
        expect(query['request_from'], '3');
        expect(query['contain'], 'false');
        expect(query['story_param'], 'entry%2Fa +&=');
        expect(query['goto'], batch == 1 ? 'vertical_av' : '');
        expect(query['from'], batch == 1 ? '7' : isNull);
        expect(query['from_spmid'], batch == 1 ? 'tm.recommend.0.0' : isNull);
        expect(
          query['spmid'],
          batch == 1 ? 'main.ugc-video-detail-vertical.0.0' : isNull,
        );
        expect(uri.queryParameters['sign'], hasLength(32));
        expect(uri.queryParameters.containsKey('access_key'), isFalse);
        expect(page.items.single.previewCid, '77');
        expect(page.items.single.coverUrl?.path, '/story.jpg');
        expect(page.items.single.aid, '4');
        expect(page.items.single.storyFeedback?.goto, 'vertical_av');
        expect(
          page.items.single.storyFeedback?.reasons.single.name,
          '我不想看 该视频',
        );
      }
    },
  );

  test(
    'desktop uses signed PC parameters for initial, refresh and pagination',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      for (final (index, loadMore, freshType) in [
        (0, false, '0'),
        (1, false, '3'),
        (2, true, '4'),
      ]) {
        final page = await api.getDesktopRecommended(
          freshIndex: index,
          loadMore: loadMore,
        );
        final request = transport.requests.last;
        expect(request.host, 'api.bilibili.com');
        expect(request.path, '/x/web-interface/wbi/index/top/feed/rcmd');
        final query = Map.of(request.queryParameters);
        expect(query.remove('w_rid'), matches(RegExp(r'^[0-9a-f]{32}$')));
        expect(int.tryParse(query.remove('wts') ?? ''), isNotNull);
        expect(query, {
          'plat': '1',
          'feed_version': 'V1',
          'ps': '30',
          'fresh_idx': '$index',
          'fresh_type': freshType,
          'x_num': '3',
          'y_num': '4',
        });
        expect(page.items.single.bvid, 'BV1234567890');
        expect(page.hasMore, isTrue);
        expect(page.nextCursor, '${index + 1}');
      }
      final before = transport.requests.length;
      await expectLater(
        api.getDesktopRecommended(freshIndex: -1),
        throwsArgumentError,
      );
      expect(transport.requests.length, before);
    },
  );

  test('desktop preserves video metadata and excludes non-video ads', () async {
    final transport = _Transport()..includeAds = true;
    final api = BiliApiClient(transport: transport);
    addTearDown(api.close);
    final item = (await api.getDesktopRecommended(freshIndex: 0)).items.single;
    expect(item.title, '视频');
    expect(item.duration, const Duration(seconds: 60));
    expect(item.recommendationReason, '已关注');
    expect(item.isFollowed, isNull);
    transport.onlyAds = true;
    final empty = await api.getDesktopRecommended(freshIndex: 1);
    expect(empty.items, isEmpty);
    expect(empty.hasMore, isFalse);
    expect(empty.nextCursor, isNull);
  });

  test('Web and desktop accept the 4:3 cover supplied by the list', () async {
    final transport = _Transport();
    final api = BiliApiClient(transport: transport);
    addTearDown(api.close);
    for (final load in [
      api.getRecommended,
      () => api.getDesktopRecommended(freshIndex: 0),
    ]) {
      for (final (pic43, cover43, expected) in [
        ('//i0.hdslb.com/43.jpg', null, '/43.jpg'),
        ('//i0.hdslb.com/wide.jpg', null, '/wide.jpg'),
        (null, null, null),
        ('https:/invalid.jpg', null, null),
        ('', null, null),
        ('//i0.hdslb.com/43.jpg', '//i0.hdslb.com/known.jpg', '/known.jpg'),
      ]) {
        transport.pic43 = pic43;
        transport.cover43 = cover43;
        final item = (await load()).items.single;
        expect(item.coverUrl?.path, '/wide.jpg');
        expect(item.cover43Url?.path, expected);
      }
    }
  });

  test(
    'Web recommendation text stays independent of explicit follow status',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      for (final (value, expected) in <(Object?, String?)>[
        ({'content': ' 3万点赞 ', 'reason_type': 1}, '3万点赞'),
        ({'content': '关注的人也在看'}, '关注的人也在看'),
        (' 新关注 ', '新关注'),
        (null, null),
        ({}, null),
        ({'content': ' '}, null),
        ({'content': 12}, null),
        ([], null),
      ]) {
        transport.reason = value;
        for (final followed in [null, 0, 1]) {
          transport.followed = followed;
          final item = (await api.getRecommended()).items.single;
          expect(item.recommendationReason, expected);
          expect(item.isFollowed, followed == null ? null : followed == 1);
          expect(item.likeCount, isNull);
        }
      }
    },
  );

  test(
    'optional metadata keeps unknown counts and explicit follow status',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      for (final (value, expected) in <(Object?, bool?)>[
        (null, null),
        (1, true),
        (0, false),
        (true, true),
        (false, false),
        ('1', null),
        ('已关注', null),
      ]) {
        transport.followed = value;
        final item = (await api.getRelatedVideos('BV1234567890')).single;
        expect(item.isFollowed, expected);
        expect(item.likeCount, isNull);
        expect(item.playCount, isNull);
        expect(item.categoryName, isNull);
      }
    },
  );
}

final class _Transport implements ApiTransport {
  final requests = <Uri>[];
  bool includeAds = false;
  bool onlyAds = false;
  Object? followed;
  Object? reason = const {'content': '已关注'};
  String? pic43, cover43;
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    requests.add(uri);
    return ApiHttpResponse(
      200,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'code': 0,
            'data': uri.path.endsWith('/nav')
                ? {
                    'wbi_img': {
                      'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                      'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
                    },
                  }
                : uri.path.endsWith('/story')
                ? {
                    'items': [
                      {
                        'card_goto': 'vertical_av',
                        'bvid': 'BV1234567890',
                        'player_args': {'aid': 4, 'cid': 77},
                        'dislike_reasons_v3': {
                          'dislike': {
                            'items': [
                              {
                                'id': 1,
                                'title': '我不想看',
                                'sub_title': '该视频',
                                'action_type': 1,
                              },
                              {'id': 3, 'title': '无效频道'},
                              {'id': 4, 'title': '无效作者'},
                              {'id': 6, 'title': '跳转', 'action_type': 2},
                            ],
                          },
                        },
                        'cover': 'https://i0.hdslb.com/story.jpg',
                        'title': 'Story',
                      },
                      {'card_goto': 'live', 'title': '直播'},
                      {'card_goto': 'vertical_av', 'is_ad': 1, 'title': '广告'},
                    ],
                  }
                : uri.path.endsWith('/rcmd')
                ? {'item': _items}
                : _items,
          }),
        ),
      ),
      const {},
    );
  }

  List<Map<String, Object?>> get _items => [
    if (includeAds) {'goto': 'ad_av'},
    if (includeAds) {'goto': 'live'},
    if (!onlyAds)
      {
        'bvid': 'BV1234567890',
        'goto': 'av',
        'id': 4,
        'owner': {'mid': 92},
        'cid': 77,
        'track_id': 'sample-track',
        'title': '视频',
        'duration': 60,
        'pic': 'http://i0.hdslb.com/wide.jpg',
        'pic_4_3': pic43,
        'cover43': cover43,
        'is_followed': followed,
        'rcmd_reason': reason,
      },
  ];
}
