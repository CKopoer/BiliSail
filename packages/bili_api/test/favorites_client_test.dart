import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

const _defaultId = '9007199254740993123';
const _video = <String, Object?>{
  'id': 124,
  'type': 2,
  'bvid': 'BV1234567890',
  'title': '收藏视频',
  'cover': '//i0.hdslb.com/cover.jpg',
  'upper': {'name': '作者', 'mid': '9007199254740993124'},
  'duration': 123,
  'pubtime': 1700000000,
  'cnt_info': {'play': 12345, 'danmaku': 67},
};

final class _Transport implements ApiTransport {
  _Transport(this.handler);
  final Object Function(Uri) handler;
  final requests = <Uri>[];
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
      Uint8List.fromList(utf8.encode(jsonEncode(handler(uri)))),
      const {},
    );
  }
}

Map<String, Object?> _directory() => {
  'code': 0,
  'data': {
    'list': [
      {'id': 12, 'mid': 7, 'attr': 22, 'title': '默认收藏夹'},
      {'id': _defaultId, 'mid': 7, 'attr': 1, 'title': '改名后的默认夹'},
    ],
  },
};

void main() {
  test(
    'favorite search encodes the keyword once and preserves scope across pages',
    () async {
      const keyword = '中文 +&%';
      final transport = _Transport((uri) {
        if (uri.path.endsWith('/created/list-all')) return _directory();
        expect(uri.path, '/x/v3/fav/resource/list');
        expect(uri.queryParameters, containsPair('media_id', _defaultId));
        expect(uri.queryParameters, containsPair('keyword', keyword));
        expect(uri.queryParameters, containsPair('order', 'view'));
        expect(uri.queryParameters, containsPair('type', '1'));
        expect(uri.queryParameters, containsPair('tid', '0'));
        final first = uri.queryParameters['pn'] == '1';
        return {
          'code': 0,
          'data': {
            'info': {'media_count': 1},
            'medias': first ? [_video] : null,
            'has_more': first,
          },
        };
      });
      final client = HomeClient(BiliApiClient(transport: transport));
      Future<ApiPage<ApiHomeEntry>> load(int page, {String? cursor}) =>
          client.load(
            channel: 'favorites',
            section: '默认收藏夹',
            page: page,
            mid: '7',
            cursor: cursor,
            favoriteKeyword: keyword,
            favoriteOrder: ApiFavoriteOrder.mostPlayed,
            searchAllFavoriteFolders: true,
          );
      final first = await load(1);
      expect(first.items, hasLength(1));
      expect(first.hasMore, isTrue);
      final next = await load(2, cursor: first.nextCursor);
      expect(next.items, isEmpty);
      expect(next.hasMore, isFalse);
      expect(transport.requests, hasLength(3));
    },
  );

  test('profile folder search stops at the service result boundary', () async {
    final transport = _Transport((uri) {
      expect(uri.path, '/x/v3/fav/resource/list');
      expect(uri.queryParameters, {
        'media_id': '42',
        'pn': '2',
        'ps': '30',
        'keyword': '收藏',
        'order': 'pubtime',
        'type': '0',
        'tid': '0',
        'platform': 'web',
      });
      return {
        'code': 0,
        'data': {
          'info': {'media_count': 500},
          'medias': [_video],
          'has_more': 0,
        },
      };
    });
    final result = await ProfileClient(BiliApiClient(transport: transport))
        .loadFolderVideos(
          '42',
          page: 2,
          keyword: '收藏',
          order: ApiFavoriteOrder.recentlyPublished,
        );
    expect(result.items.single.video?.bvid, _video['bvid']);
    expect(result.hasMore, isFalse);
    expect(result.nextCursor, isNull);
  });

  test(
    'a complete collection snapshot stops despite ignoring page size',
    () async {
      final client = HomeClient(
        BiliApiClient(
          transport: _Transport(
            (_) => {
              'code': 0,
              'data': {
                'info': {'media_count': 38},
                'medias': [
                  for (var i = 0; i < 38; i++)
                    {
                      ..._video,
                      'id': i + 1,
                      'bvid': 'BV${i.toString().padLeft(10, '0')}',
                    },
                ],
              },
            },
          ),
        ),
      );
      final result = await client.load(
        channel: 'favorites',
        section: '我的收藏与订阅',
        page: 1,
        mid: '7',
        folderId: 'ugc:42',
      );
      expect(result.items, hasLength(38));
      expect(result.hasMore, isFalse);
    },
  );
  test('default folder uses server ID and carries it through paging', () async {
    final transport = _Transport((uri) {
      if (uri.path.endsWith('/created/list-all')) {
        expect(uri.queryParameters, {'up_mid': '7'});
        return _directory();
      }
      expect(uri.path, '/x/v3/fav/resource/list');
      expect(uri.queryParameters['media_id'], _defaultId);
      return {
        'code': 0,
        'data': {
          'info': {'media_count': 21},
          'medias': [_video],
          'has_more': uri.queryParameters['pn'] == '1',
        },
      };
    });
    final client = HomeClient(BiliApiClient(transport: transport));
    final first = await client.load(
      channel: 'favorites',
      section: '默认收藏夹',
      page: 1,
      mid: '7',
    );
    expect(first.hasMore, isTrue);
    expect(first.nextCursor, _defaultId);
    expect(first.totalCount, 21);
    final video = first.items.single;
    expect(video.aid, '124');
    expect(video.authorName, '作者');
    expect(video.authorMid, '9007199254740993124');
    expect(video.duration, const Duration(seconds: 123));
    expect(video.playCountText, '12345');
    expect(video.danmakuCountText, '67');
    expect(video.publishedAt?.millisecondsSinceEpoch, 1700000000000);
    expect(video.coverUrl?.scheme, 'https');
    final next = await client.load(
      channel: 'favorites',
      section: '默认收藏夹',
      page: 2,
      mid: '7',
      cursor: first.nextCursor,
    );
    expect(next.hasMore, isFalse);
    expect(transport.requests.length, 3);
    expect(transport.requests.last.queryParameters['pn'], '2');
  });

  test(
    'created folders use server flags without a separate gallery request',
    () async {
      final transport = _Transport((uri) {
        expect(uri.path, '/x/v3/fav/folder/created/list');
        final first = uri.queryParameters['pn'] == '1';
        expect(uri.queryParameters, {
          'up_mid': '7',
          'pn': first ? '1' : '2',
          'ps': '20',
        });
        return {
          'code': 0,
          'data': {
            'count': 21,
            'has_more': first,
            'list': [
              if (first) {'id': _defaultId, 'title': '改名后的默认夹', 'attr': 1},
              {
                'id': first ? 42 : 43,
                'title': '默认收藏夹',
                'media_count': 2,
                'attr': first ? 7 : 6,
                'ctime': 1617724800,
              },
            ],
          },
        };
      });
      final client = HomeClient(BiliApiClient(transport: transport));
      final first = await client.load(
        channel: 'favorites',
        section: '我创建的收藏夹',
        page: 1,
        mid: '7',
      );
      expect(first.items.single.id, '42');
      expect(first.items.single.contentCount, 2);
      expect(first.items.single.isPrivate, true);
      expect(
        first.items.single.createdAt?.millisecondsSinceEpoch,
        1617724800000,
      );
      expect(first.hasMore, isTrue);
      expect(first.nextCursor, _defaultId);
      final next = await client.load(
        channel: 'favorites',
        section: '我创建的收藏夹',
        page: 2,
        mid: '7',
        cursor: first.nextCursor,
      );
      expect(next.hasMore, isFalse);
      expect(next.items.single.id, '43');
      expect(next.items.single.isPrivate, isFalse);
      expect(transport.requests.length, 2);
    },
  );

  test(
    'missing flags resolve the default by ID only once across pages',
    () async {
      final transport = _Transport((uri) {
        if (uri.path.endsWith('/created/list-all')) return _directory();
        return {
          'code': 0,
          'data': {
            'has_more': uri.queryParameters['pn'] == '1',
            'list': [
              {'id': _defaultId, 'title': '已改名'},
              {'id': 42, 'title': '默认收藏夹'},
            ],
          },
        };
      });
      final client = HomeClient(BiliApiClient(transport: transport));
      Future<ApiPage<ApiHomeEntry>> load(int page, [String? cursor]) =>
          client.load(
            channel: 'favorites',
            section: '我创建的收藏夹',
            page: page,
            mid: '7',
            cursor: cursor,
          );
      final first = await load(1);
      expect(first.items.single.id, '42');
      expect(first.items.single.isPrivate, isNull);
      expect((await load(2, first.nextCursor)).items.single.id, '42');
      expect(transport.requests.map((uri) => uri.path), [
        '/x/v3/fav/folder/created/list',
        '/x/v3/fav/folder/created/list-all',
        '/x/v3/fav/folder/created/list',
      ]);
    },
  );

  test('only a successful directory without a marker needs space/v2', () async {
    final transport = _Transport(
      (uri) => switch (uri.path) {
        '/x/v3/fav/folder/created/list-all' => {
          'code': 0,
          'data': {
            'list': [
              {'id': 9, 'attr': 22},
            ],
          },
        },
        '/x/v3/fav/folder/space/v2' => {
          'code': 0,
          'data': {
            'default_folder': {
              'folder_detail': {'id': _defaultId},
            },
          },
        },
        '/x/v3/fav/resource/list' => {
          'code': 0,
          'data': {
            'medias': [_video],
            'has_more': false,
          },
        },
        _ => throw StateError('unexpected path'),
      },
    );
    final page = await HomeClient(
      BiliApiClient(transport: transport),
    ).load(channel: 'favorites', section: '默认收藏夹', page: 1, mid: '7');
    expect(page.nextCursor, _defaultId);
    expect(transport.requests, hasLength(3));
    expect(transport.requests.last.queryParameters['media_id'], _defaultId);
  });

  test(
    'refuses an incorrect owner or rate-limited directory without another read',
    () async {
      for (final response in [
        {'code': -352},
        {
          'code': 0,
          'data': {
            'list': [
              {'id': 123, 'mid': 8, 'attr': 0},
            ],
          },
        },
      ]) {
        final transport = _Transport((_) => response);
        await expectLater(
          HomeClient(
            BiliApiClient(transport: transport),
          ).load(channel: 'favorites', section: '默认收藏夹', page: 1, mid: '7'),
          throwsA(isA<ApiFailure>()),
        );
        expect(
          transport.requests.single.path,
          '/x/v3/fav/folder/created/list-all',
        );
      }
    },
  );

  test('ambiguous default folder markers fail closed', () async {
    final transport = _Transport(
      (uri) => {
        'code': 0,
        'data': {
          'has_more': false,
          'list': [
            {'id': 42, 'title': 'A', 'attr': 0},
            {'id': 43, 'title': 'B', 'attr': 1},
          ],
        },
      },
    );
    final client = HomeClient(BiliApiClient(transport: transport));
    await expectLater(
      client.load(channel: 'favorites', section: '我创建的收藏夹', page: 1, mid: '7'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.protocol,
        ),
      ),
    );
    expect(transport.requests, hasLength(1));
  });

  test(
    'risk controls stop created folder reads without any fallback',
    () async {
      final transport = _Transport((uri) => {'code': -352});
      final client = HomeClient(BiliApiClient(transport: transport));
      await expectLater(
        client.load(
          channel: 'favorites',
          section: '我创建的收藏夹',
          page: 1,
          mid: '7',
        ),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.rateLimited,
          ),
        ),
      );
      expect(transport.requests.single.path, '/x/v3/fav/folder/created/list');
    },
  );

  test(
    'subscriptions distinguish collections from folders with equal IDs',
    () async {
      var nextPage = 1;
      final transport = _Transport((uri) {
        if (uri.path.endsWith('/collected/list')) {
          expect(uri.queryParameters, {
            'up_mid': '7',
            'ps': '20',
            'pn': '1',
            'platform': 'web',
          });
          return {
            'code': 0,
            'data': {
              'count': 2,
              'has_more': false,
              'list': [
                {
                  'id': 42,
                  'title': '订阅合集',
                  'type': 21,
                  'media_count': 38,
                  'view_count': 1635000,
                  'cover': '//i0.hdslb.com/collection.jpg',
                },
                {'id': 42, 'title': '收藏的收藏夹', 'type': 11},
              ],
            },
          };
        }
        expect(uri.path, '/x/space/fav/season/list');
        expect(uri.queryParameters, {
          'season_id': '42',
          'pn': '${nextPage++}',
          'ps': '20',
        });
        return {
          'code': 0,
          'data': {
            'info': {'media_count': 21},
            'medias': [_video],
          },
        };
      });
      final client = HomeClient(BiliApiClient(transport: transport));
      final list = await client.load(
        channel: 'favorites',
        section: '我的收藏与订阅',
        page: 1,
        mid: '7',
      );
      expect(list.items.map((e) => e.kind), [
        ApiHomeEntryKind.collection,
        ApiHomeEntryKind.folder,
      ]);
      expect(list.items.first.contentCount, 38);
      expect(list.items.first.viewCount, 1635000);
      final videos = await client.load(
        channel: 'favorites',
        section: '我的收藏与订阅',
        page: 1,
        mid: '7',
        folderId: 'ugc:42',
      );
      expect(videos.items.single.bvid, 'BV1234567890');
      expect(videos.hasMore, isTrue);
      final next = await client.load(
        channel: 'favorites',
        section: '我的收藏与订阅',
        page: 2,
        mid: '7',
        folderId: 'ugc:42',
      );
      expect(next.hasMore, isFalse);
      expect(transport.requests.last.queryParameters['pn'], '2');
    },
  );

  for (final (section, type) in [('我的追番', '1'), ('我的追剧', '2')]) {
    test(
      '$section uses Web follow type $type and total-based pagination',
      () async {
        final transport = _Transport((uri) {
          expect(uri.path, '/x/space/bangumi/follow/list');
          expect(uri.queryParameters, {
            'vmid': '7',
            'type': type,
            'pn': '2',
            'ps': '20',
          });
          return {
            'code': 0,
            'data': {
              'total': 41,
              'list': [
                {
                  'season_id': '9007199254740993',
                  'title': section,
                  'new_ep': {'index_show': '更新至第3集'},
                  'progress': '看到第2集',
                  'badge': '大会员',
                },
              ],
            },
          };
        });
        final result = await HomeClient(
          BiliApiClient(transport: transport),
        ).load(channel: 'favorites', section: section, page: 2, mid: '7');
        expect(result.items.single.kind, ApiHomeEntryKind.season);
        expect(result.items.single.id, '9007199254740993');
        expect(result.items.single.subtitle, '更新至第3集');
        expect(result.items.single.progress, '看到第2集');
        expect(result.items.single.badges, ['大会员']);
        expect(result.hasMore, isTrue);
      },
    );
  }

  test(
    'PGC status applies to the requested page and rejects unknown values',
    () async {
      final transport = _Transport(
        (uri) => {
          'code': 0,
          'data': {'total': 0, 'list': null},
        },
      );
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      final client = HomeClient(api);
      Future<ApiPage<ApiHomeEntry>> load(int status) => client.load(
        channel: 'cinema',
        section: '我的追剧',
        mid: '7',
        page: 2,
        followStatus: status,
      );
      for (final status in [1, 2, 3]) {
        await load(status);
        expect(transport.requests.last.queryParameters, {
          'vmid': '7',
          'type': '2',
          'pn': '2',
          'ps': '20',
          'follow_status': '$status',
        });
      }
      await expectLater(load(4), throwsArgumentError);
      expect(transport.requests, hasLength(3));
    },
  );

  test(
    'unavailable favorites retain cover and do not expose playback',
    () async {
      final transport = _Transport(
        (_) => {
          'code': 0,
          'data': {
            'has_more': false,
            'medias': [
              {..._video, 'attr': 1},
              {..._video, 'title': '已失效视频'},
              {..._video, 'type': 12},
              {'id': 125, 'title': '不可用内容'},
            ],
          },
        },
      );
      final result = await HomeClient(
        BiliApiClient(transport: transport),
      ).load(channel: 'favorites', section: '我的收藏与订阅', page: 1, folderId: '42');
      expect(result.items.every((e) => e.bvid == null), isTrue);
      expect(result.items.first.coverUrl?.scheme, 'https');
      expect(result.items.map((e) => e.aid), ['124', '124', null, '125']);
    },
  );

  test(
    'explicit empty, malformed responses and permissions remain distinct',
    () async {
      final empty = HomeClient(
        BiliApiClient(
          transport: _Transport(
            (_) => {
              'code': 0,
              'data': {'total': 0, 'list': null},
            },
          ),
        ),
      );
      expect(
        (await empty.load(
          channel: 'favorites',
          section: '我的追剧',
          page: 1,
          mid: '7',
        )).items,
        isEmpty,
      );
      for (final data in [
        {'total': 1, 'list': null},
        {'list': <Object?>[]},
      ]) {
        final bad = HomeClient(
          BiliApiClient(
            transport: _Transport((_) => {'code': 0, 'data': data}),
          ),
        );
        await expectLater(
          bad.load(channel: 'favorites', section: '我的追番', page: 1, mid: '7'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.category,
              'category',
              ApiFailureCategory.protocol,
            ),
          ),
        );
      }
      final restricted = _Transport((_) => {'code': -403});
      await expectLater(
        HomeClient(
          BiliApiClient(transport: restricted),
        ).load(channel: 'favorites', section: '我的收藏与订阅', page: 1, mid: '7'),
        throwsA(isA<ApiFailure>()),
      );
      expect(restricted.requests, hasLength(1));
    },
  );

  test('cancellation prevents chained default folder requests', () async {
    final cancellation = ApiCancellation();
    final transport = _Transport((_) {
      cancellation.cancel();
      return _directory();
    });
    await expectLater(
      HomeClient(BiliApiClient(transport: transport)).load(
        channel: 'favorites',
        section: '默认收藏夹',
        page: 1,
        mid: '7',
        context: ApiRequestContext(cancellation: cancellation),
      ),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
    expect(transport.requests, hasLength(1));
  });

  test(
    'missing account and invalid folder identity never reach transport',
    () async {
      final transport = _Transport(
        (_) => throw StateError('Unexpected request'),
      );
      final client = HomeClient(BiliApiClient(transport: transport));
      await expectLater(
        client.load(channel: 'favorites', section: '我的追番', page: 1),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.authentication,
          ),
        ),
      );
      for (final folder in ['ugc:', 'ugc:x', '0', '42:3']) {
        await expectLater(
          client.load(
            channel: 'favorites',
            section: '我的收藏与订阅',
            page: 1,
            folderId: folder,
          ),
          throwsArgumentError,
        );
      }
      expect(transport.requests, isEmpty);
    },
  );
}
