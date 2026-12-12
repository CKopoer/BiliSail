import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

final class _FakeTransport implements ApiTransport {
  _FakeTransport(this.handler);
  final Future<ApiHttpResponse> Function(Uri, Map<String, String>) handler;
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) => handler(uri, headers);
}

final class _Session implements ApiSessionProvider {
  @override
  int sessionEpoch = 1;
}

ApiHttpResponse _jsonResponse(
  Object payload, {
  Map<String, List<String>>? headers,
}) => ApiHttpResponse(
  200,
  Uint8List.fromList(utf8.encode(jsonEncode(payload))),
  headers ?? const {},
);

void main() {
  test(
    'legacy AV links resolve using a decimal aid and validate the BV result',
    () async {
      var calls = 0;
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          calls++;
          expect(uri.host, 'api.bilibili.com');
          expect(uri.path, '/x/web-interface/view');
          expect(uri.queryParameters, {'aid': '170001'});
          return _jsonResponse({
            'code': 0,
            'data': {'bvid': 'BV117BkBsEWw'},
          });
        }),
      );
      expect(await client.getVideoBvidByAid('170001'), 'BV117BkBsEWw');
      for (final aid in ['0', '-1', '17.0', 'av170001', '170001&bvid=other']) {
        await expectLater(
          client.getVideoBvidByAid(aid),
          throwsA(isA<ApiFailure>()),
        );
      }
      expect(calls, 1);
    },
  );

  for (final bvid in <Object?>[null, '', 170001, 'BVshort', 'BV117BkBsEWw0']) {
    test('AV conversion rejects malformed BV result: $bvid', () async {
      final client = BiliApiClient(
        transport: _FakeTransport(
          (_, _) async => _jsonResponse({
            'code': 0,
            'data': {'bvid': bvid},
          }),
        ),
      );
      await expectLater(
        client.getVideoBvidByAid('170001'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.protocol,
          ),
        ),
      );
    });
  }

  test(
    'recommendation reasons preserve optional text without invented labels',
    () async {
      final reasons = <Object?>[
        {'content': ' 3万点赞 '},
        '已关注',
        null,
        {},
        {'content': 12},
        {'content': ' '},
        [],
      ];
      final client = BiliApiClient(
        transport: _FakeTransport(
          (_, _) async => _jsonResponse({
            'code': 0,
            'data': {
              'list': [
                for (final reason in reasons)
                  {
                    'bvid': 'BV1234567890',
                    'title': '视频',
                    'rcmd_reason': reason,
                  },
              ],
              'no_more': true,
            },
          }),
        ),
      );
      final page = await client.getPopular();
      expect(page.items.map((video) => video.recommendationReason), [
        '3万点赞',
        '已关注',
        null,
        null,
        null,
        null,
        null,
      ]);
    },
  );
  test(
    'rich comments decode optional metadata and reject unsafe media',
    () async {
      final client = BiliApiClient(
        transport: _FakeTransport(
          (uri, _) async => _jsonResponse({
            'code': 0,
            'data': {
              'page': {'num': 1, 'size': 20, 'count': 1},
              'replies': [
                {
                  'rpid': 10,
                  'member': {
                    'uname': 'reader',
                    'level_info': {'current_level': 6},
                    'official_verify': {'type': 1},
                    'vip': {
                      'vipStatus': 1,
                      'nickname_color': '#fb7299',
                      'label': {'text': '年度大会员'},
                    },
                    'fans_detail': {'medal_name': 'medal', 'level': 5},
                    'user_sailing': {
                      'cardbg': {
                        'image': '//i0.hdslb.com/card.png',
                        'name': '装扮名称',
                        'fan': {'num_desc': '0014931', 'color': '#abcdef'},
                      },
                    },
                  },
                  'content': {
                    'message': 'hello[笑]',
                    'emote': {
                      '[笑]': {'url': '//i0.hdslb.com/e.png'},
                      '[坏]': {'url': 'file:///secret'},
                    },
                    'pictures': [
                      {'img_src': 'http://i0.hdslb.com/p.png'},
                      {'img_src': 'https://user:pass@example.com/a'},
                    ],
                  },
                  'replies': [
                    {
                      'rpid': 11,
                      'member': {
                        'uname': 'nested',
                        'level_info': {'current_level': 3},
                      },
                      'content': {
                        'message': 'reply',
                        'pictures': [
                          {'img_src': '//i0.hdslb.com/n.png'},
                        ],
                      },
                    },
                  ],
                },
              ],
            },
          }),
        ),
      );
      final c = (await client.getVideoComments('42')).items.single;
      expect(c.level, 6);
      expect(c.verifyType, 1);
      expect(c.vipLabel, '年度大会员');
      expect(c.nicknameColor, 0xfb7299);
      expect(c.medalLevel, 5);
      expect(c.decorationImageUrl, Uri.https('i0.hdslb.com', '/card.png'));
      expect(c.decorationName, '装扮名称');
      expect(c.decorationFanNumber, '0014931');
      expect(c.decorationFanColor, 0xabcdef);
      expect(c.emotes.keys, ['[笑]']);
      expect(c.emotes.values.single.scheme, 'https');
      expect(c.pictures.length, 1);
      expect(c.pictures.single.scheme, 'https');
      expect(c.replies.single.level, 3);
      expect(c.replies.single.pictures.length, 1);
    },
  );
  test(
    'comments and replies prefer enhanced decorations and fall back safely',
    () async {
      const preferred = '//i0.hdslb.com/enhanced.webp';
      for (final enhanced in [preferred, 'file:///bad', '', null]) {
        final client = BiliApiClient(
          transport: _FakeTransport(
            (_, _) async => _jsonResponse({
              'code': 0,
              'data': {
                'page': {'num': 1, 'size': 20, 'count': 1},
                'replies': [
                  {
                    'rpid': 1,
                    'member': {
                      'uname': 'reader',
                      'pendant': {
                        'image': '//i0.hdslb.com/pendant.png',
                        'image_enhance': enhanced,
                      },
                      'user_sailing': {
                        'cardbg': {
                          'image': '//i0.hdslb.com/card.png',
                          'image_enhance': enhanced,
                        },
                      },
                    },
                    'content': {'message': 'comment'},
                  },
                ],
              },
            }),
          ),
        );
        for (final replies in [false, true]) {
          final page = replies
              ? await client.getVideoReplies('42', '10')
              : await client.getVideoComments('42');
          final c = page.items.single;
          expect(
            c.pendantUrl.toString(),
            enhanced == preferred
                ? 'https://i0.hdslb.com/enhanced.webp'
                : 'https://i0.hdslb.com/pendant.png',
          );
          expect(
            c.decorationImageUrl.toString(),
            enhanced == preferred
                ? 'https://i0.hdslb.com/enhanced.webp'
                : 'https://i0.hdslb.com/card.png',
          );
        }
      }
    },
  );
  test(
    'comments reject unsafe decorations and malformed nickname or fan colors',
    () async {
      final values = <Object?>[null, -1, 0x1000000, 1.5, 'bad', {}, []];
      final client = BiliApiClient(
        transport: _FakeTransport(
          (_, _) async => _jsonResponse({
            'code': 0,
            'data': {
              'page': {'num': 1, 'size': 20, 'count': values.length},
              'replies': [
                for (var index = 0; index < values.length; index++)
                  {
                    'rpid': index + 1,
                    'member': {
                      'uname': 'reader',
                      'vip': {'nickname_color': values[index]},
                      'user_sailing': {
                        'cardbg': {
                          'image': index.isEven
                              ? 'file:///secret'
                              : 'https://user:pass@example.com/card.png',
                          'fan': {'color': values[index], 'num_desc': 123},
                        },
                      },
                    },
                    'content': {'message': 'comment'},
                  },
              ],
            },
          }),
        ),
      );
      final page = await client.getVideoComments('42');
      for (final comment in page.items) {
        expect(comment.nicknameColor, isNull);
        expect(comment.decorationImageUrl, isNull);
        expect(comment.decorationFanNumber, isNull);
        expect(comment.decorationFanColor, isNull);
      }
    },
  );
  test(
    'reply decoration preserves fan serial text and decimal or hex RGB',
    () async {
      final colors = <Object?>[0, '11259375', '#ABCdef', 'abcdef'];
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          expect(uri.path, '/x/v2/reply/reply');
          return _jsonResponse({
            'code': 0,
            'data': {
              'page': {'num': 1, 'size': 20, 'count': colors.length},
              'replies': [
                for (var index = 0; index < colors.length; index++)
                  {
                    'rpid': index + 1,
                    'member': {
                      'uname': 'reader',
                      'user_sailing': {
                        'cardbg': {
                          'image': 'http://i0.hdslb.com/card.png',
                          'fan': {'color': colors[index], 'num_desc': '000123'},
                        },
                      },
                    },
                    'content': {'message': 'reply'},
                  },
                {
                  'rpid': 10,
                  'member': {'uname': 'no decoration', 'user_sailing': null},
                  'content': {'message': 'reply'},
                },
              ],
            },
          });
        }),
      );
      final page = await client.getVideoReplies('42', '10');
      expect(page.items.take(4).map((c) => c.decorationFanColor), [
        0,
        0xabcdef,
        0xabcdef,
        0xabcdef,
      ]);
      expect(
        page.items.take(4).map((c) => c.decorationFanNumber),
        everyElement('000123'),
      );
      expect(page.items.first.decorationImageUrl?.scheme, 'https');
      expect(page.items.last.decorationImageUrl, isNull);
    },
  );
  test(
    'emote panel uses reply business and bounds untrusted packages',
    () async {
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          expect(uri.path, '/x/emote/user/panel/web');
          expect(uri.queryParameters, {'business': 'reply'});
          return _jsonResponse({
            'code': 0,
            'data': {
              'packages': List.generate(
                60,
                (i) => {
                  'text': 'package',
                  'emote': List.generate(
                    220,
                    (j) => {
                      'text': '[emote$j]',
                      'url': j == 0 ? 'javascript:bad' : '//i0.hdslb.com/e.png',
                      'type': j == 1 ? 4 : 1,
                    },
                  ),
                },
              ),
            },
          });
        }),
      );
      final p = await client.getCommentEmotes();
      expect(p.length, 50);
      expect(p.first.items.length, 200);
      expect(p.first.items.first.imageUrl, isNull);
      expect(p.first.items[1].imageUrl, isNull);
      expect(p.first.items[1].text, '[emote1]');
      expect(p.first.items[2].imageUrl?.scheme, 'https');
    },
  );

  test(
    'home endpoints keep distinct requests, fields and paging semantics',
    () async {
      final requests = <Uri>[];
      const entry = {
        'bvid': 'BV1234567890',
        'title': 'Home video',
        'tname': '音乐',
        'is_followed': 1,
        'cid': 12345,
        'duration': 60,
        'owner': {'name': 'Creator'},
        'stat': {'view': 42, 'danmaku': 2, 'like': 3},
      };
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          requests.add(uri);
          if (uri.path.endsWith('/nav')) {
            return _jsonResponse({
              'code': -101,
              'data': {
                'wbi_img': {
                  'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                  'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
                },
              },
            });
          }
          if (uri.path == '/x/web-interface/region/feed/rcmd' &&
              uri.queryParameters['display_id'] == '3') {
            return _jsonResponse({'code': 62013});
          }
          return _jsonResponse({
            'code': 0,
            'data': switch (uri.path) {
              '/x/web-interface/index/top/feed/rcmd' => {
                'item': [
                  {
                    ...entry,
                    'goto': 'av',
                    'rcmd_reason': {'content': '已关注'},
                  },
                  {'goto': 'live', 'title': 'Live card'},
                ],
              },
              '/x/web-interface/region/feed/rcmd' => {
                'archives': uri.queryParameters['display_id'] == '2'
                    ? [
                        {
                          'bvid': entry['bvid'],
                          'cid': 77,
                          'title': 'Animal video',
                          'cover': '//i0.hdslb.com/animal.jpg',
                          'author': {'mid': 7, 'name': '动物 UP'},
                          'duration': 60,
                          'pubdate': 1700000000,
                          'rec_reason': '动物推荐',
                          'stat': {'view': 42, 'danmaku': 2, 'like': 3},
                        },
                      ]
                    : [],
              },
              '/x/web-interface/ranking/v2' => {
                'list': [entry],
              },
              _ => throw StateError('Unexpected endpoint'),
            },
          });
        }),
      );
      final recommended = await client.getRecommended(page: 2);
      expect(recommended.items.single.title, 'Home video');
      expect(recommended.items.single.recommendationReason, '已关注');
      expect(recommended.items.single.previewCid, '12345');
      expect(recommended.items.single.likeCount, 3);
      expect(recommended.items.single.categoryName, '音乐');
      expect(recommended.items.single.isFollowed, isTrue);
      expect(recommended.hasMore, isTrue);
      expect(recommended.nextCursor, '3');
      expect(requests.last.queryParameters['fresh_idx'], '2');
      expect(requests.last.queryParameters['w_rid'], isNotNull);
      final region = await client.getRegionalVideos(
        categoryId: '1024',
        page: 2,
      );
      expect(region.hasMore, isTrue);
      expect(region.nextCursor, '3');
      final animal = region.items.single;
      expect(animal.title, 'Animal video');
      expect(animal.coverUrl, Uri.parse('https://i0.hdslb.com/animal.jpg'));
      expect(animal.ownerName, '动物 UP');
      expect(animal.ownerMid, '7');
      expect(animal.previewCid, '77');
      expect(animal.likeCount, 3);
      expect(animal.categoryName, isNull);
      expect(animal.recommendationReason, '动物推荐');
      expect(requests.last.path, '/x/web-interface/region/feed/rcmd');
      expect(requests.last.queryParameters, {
        'from_region': '1024',
        'display_id': '2',
        'request_cnt': '15',
        'device': 'web',
        'plat': '30',
        'w_rid': isNotEmpty,
        'wts': isNotEmpty,
      });
      expect(
        (await client.getRegionalVideos(categoryId: '1024', page: 3)).hasMore,
        isFalse,
      );
      expect(
        (await client.getRegionalVideos(categoryId: '1024')).hasMore,
        isFalse,
      );
      final ranking = await client.getRanking(categoryId: '1008');
      expect(ranking.items.single.playCount, 42);
      expect(ranking.hasMore, isFalse);
      expect(requests.last.queryParameters['rid'], '1008');
      expect(requests.last.queryParameters['type'], 'all');
      expect(requests.last.queryParameters['w_rid'], isNotNull);
      expect(requests.any((uri) => uri.path.endsWith('/popular')), isFalse);
    },
  );

  test(
    'ranking rate limit stops without retries or popularity fallback',
    () async {
      var rankingCalls = 0;
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          if (uri.path.endsWith('/nav')) {
            return _jsonResponse({
              'code': -101,
              'data': {
                'wbi_img': {
                  'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                  'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
                },
              },
            });
          }
          expect(uri.path, '/x/web-interface/ranking/v2');
          rankingCalls++;
          return _jsonResponse({'code': -352, 'data': null});
        }),
      );
      await expectLater(
        client.getRanking(),
        throwsA(
          isA<ApiFailure>().having(
            (failure) => failure.category,
            'category',
            ApiFailureCategory.rateLimited,
          ),
        ),
      );
      expect(rankingCalls, 1);
    },
  );

  test('popular and detail expose stable fields and string IDs', () async {
    final client = BiliApiClient(
      transport: _FakeTransport((uri, _) async {
        if (uri.path.endsWith('popular')) {
          return _jsonResponse({
            'code': 0,
            'data': {
              'no_more': false,
              'list': [
                {
                  'bvid': 'BV1234567890',
                  'title': 'Example',
                  'pic': 'http://i0.hdslb.com/a.jpg',
                  'duration': 90,
                  'owner': {'name': 'Creator'},
                  'stat': {'view': 1234, 'danmaku': 56},
                  'pubdate': 1700000000,
                },
              ],
            },
          });
        }
        return _jsonResponse({
          'code': 0,
          'data': {
            'aid': 9007199254740991,
            'bvid': 'BV1234567890',
            'title': 'Example',
            'desc': '',
            'owner': {'name': 'Creator'},
            'pic': 'http://i1.hdslb.com/b.jpg',
            'stat': {'view': 4567, 'danmaku': 89},
            'pubdate': 1700000001,
            'pages': [
              {'cid': 12345, 'page': 1, 'part': 'P1', 'duration': 90},
            ],
          },
        });
      }),
    );
    final popular = await client.getPopular();
    expect(popular.items.single.bvid, 'BV1234567890');
    expect(popular.items.single.coverUrl?.scheme, 'https');
    expect(popular.items.single.playCount, 1234);
    expect(popular.items.single.danmakuCount, 56);
    expect(
      popular.items.single.publishedAt,
      DateTime.utc(2023, 11, 14, 22, 13, 20),
    );
    expect(popular.nextCursor, '2');
    final detail = await client.getVideoDetail('BV1234567890');
    expect(detail.aid, '9007199254740991');
    expect(detail.pages.single.cid, '12345');
    expect(detail.coverUrl?.scheme, 'https');
    expect(detail.playCount, 4567);
    expect(detail.danmakuCount, 89);
    expect(detail.publishedAt, DateTime.utc(2023, 11, 14, 22, 13, 21));
  });

  test(
    'search leaves abbreviated count unknown and parses plain count',
    () async {
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          if (uri.path == '/x/web-interface/nav') {
            return _jsonResponse({
              'code': -101,
              'data': {
                'wbi_img': {
                  'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                  'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
                },
              },
            });
          }
          return _jsonResponse({
            'code': 0,
            'data': {
              'numPages': 1,
              'result': [
                {
                  'bvid': 'BV1234567890',
                  'title': 'Example',
                  'duration': '1:30',
                  'author': 'Creator',
                  'play': '1.2万',
                  'video_review': '300',
                  'pic': 'http://i0.hdslb.com/a.jpg',
                  'pubdate': 1700000000,
                },
              ],
            },
          });
        }),
      );
      final item = (await client.searchVideos('sample')).items.single;
      expect(item.playCount, isNull);
      expect(item.danmakuCount, 300);
      expect(item.duration, const Duration(seconds: 90));
      expect(item.coverUrl?.scheme, 'https');
    },
  );

  test('QR poll captures scoped cookies and maps state', () async {
    final jar = ApiCookieJar();
    final response = _jsonResponse(
      {
        'code': 0,
        'data': {'code': 0},
      },
      headers: {
        'set-cookie': ['SESSDATA=secret; Domain=.bilibili.com; Path=/; Secure'],
      },
    );
    final client = BiliApiClient(
      cookieJar: jar,
      transport: _FakeTransport((uri, _) async => response),
      // Cookie processing runs after risk inspection and before mapping.
      // Poison the buffer to prove mapping reuses the inspected envelope.
      onCookiesChanged: () async =>
          response.body.fillRange(0, response.body.length, 0xff),
    );
    expect((await client.pollQr('test-key')).status, ApiQrStatus.confirmed);
    expect(response.body.first, 0xff);
    expect(
      jar.headerFor(Uri.https('api.bilibili.com', '/x')),
      'SESSDATA=secret',
    );
    expect(jar.headerFor(Uri.https('example.com', '/x')), isNull);
  });

  test('old session response is discarded', () async {
    final session = _Session();
    final client = BiliApiClient(
      sessionProvider: session,
      transport: _FakeTransport((uri, _) async {
        session.sessionEpoch++;
        return _jsonResponse({
          'code': 0,
          'data': {'list': []},
        });
      }),
    );
    await expectLater(
      client.getPopular(context: const ApiRequestContext(sessionEpoch: 1)),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
  });

  test('missing required detail field is protocol failure', () async {
    final client = BiliApiClient(
      transport: _FakeTransport(
        (uri, _) async => _jsonResponse({
          'code': 0,
          'data': {'bvid': 'BV1234567890', 'title': 'Broken', 'pages': []},
        }),
      ),
    );
    await expectLater(
      client.getVideoDetail('BV1234567890'),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.protocol,
        ),
      ),
    );
  });

  test('guest WBI key is fetched once for concurrent searches', () async {
    var navCalls = 0;
    final client = BiliApiClient(
      transport: _FakeTransport((uri, _) async {
        if (uri.path == '/x/web-interface/nav') {
          navCalls++;
          return _jsonResponse({
            'code': -101,
            'data': {
              'isLogin': false,
              'wbi_img': {
                'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
              },
            },
          });
        }
        return _jsonResponse({
          'code': 0,
          'data': {'result': [], 'numPages': 0},
        });
      }),
    );
    await Future.wait([client.searchVideos('one'), client.searchVideos('two')]);
    expect(navCalls, 1);
  });

  test(
    '5xx retries never leak a small envelope into a large success',
    () async {
      var calls = 0;
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          calls++;
          if (calls < 3) {
            return ApiHttpResponse(503, utf8.encode('{"code":-403}'), const {});
          }
          return _jsonResponse({
            'code': 0,
            'padding': 'x' * (64 * 1024),
            'data': {'list': [], 'no_more': true},
          });
        }),
      );
      expect((await client.getPopular()).items, isEmpty);
      expect(calls, 3);
    },
  );

  for (final (body, expected) in [
    ('<html>invalid</html>', ApiFailureCategory.protocol),
    ('[]', ApiFailureCategory.protocol),
    ('{"code":-403}', ApiFailureCategory.permission),
    ('{"code":-101}', ApiFailureCategory.authentication),
  ]) {
    test('ordinary GET classifies $body without retry', () async {
      var calls = 0;
      final client = BiliApiClient(
        transport: _FakeTransport((uri, _) async {
          calls++;
          return ApiHttpResponse(200, utf8.encode(body), const {});
        }),
      );
      addTearDown(client.close);
      await expectLater(
        client.getVideoBvidByAid('170001'),
        throwsA(
          isA<ApiFailure>()
              .having((e) => e.category, 'category', expected)
              .having((e) => e.endpointId, 'endpoint', 'video_link'),
        ),
      );
      expect(calls, 1);
    });
  }

  test('small danmaku protobuf is decoded and truncated data fails', () {
    // DmSegMobileReply.elems = field 1; DanmakuElem.progress = 2,
    // mode = 3, content = 7. This fixture is handwritten and contains no user data.
    final bytes = Uint8List.fromList([
      10,
      13,
      8,
      1,
      16,
      232,
      7,
      24,
      1,
      58,
      4,
      116,
      101,
      115,
      116,
    ]);
    final item = decodeDanmakuSegment(bytes).single;
    expect(item.progress, const Duration(seconds: 1));
    expect(item.content, 'test');
    expect(
      () => decodeDanmakuSegment(Uint8List.fromList([10, 8, 58])),
      throwsA(isA<ApiFailure>()),
    );
  });

  test('large danmaku segment decodes off isolate boundary', () async {
    final bytes = _largeDanmakuBytes();
    final client = BiliApiClient(
      transport: _FakeTransport(
        (_, _) async => ApiHttpResponse(200, bytes, const {}),
      ),
    );
    final items = await client.getDanmakuSegment('12345', 1);
    expect(items.length, 2500);
    expect(items.last.content, 'test');
  });

  for (final length in [32 * 1024, 32 * 1024 + 1]) {
    test('maps $length bytes in wire order on the decode isolate', () async {
      // Three deliberately unsorted elements followed by an unknown field.
      final entries = [
        for (final id in [3, 1, 2]) ...[10, 7, 8, id, 16, id, 58, 1, 65],
      ];
      final padding = length - entries.length - 4;
      final bytes = Uint8List(length)
        ..setAll(0, [
          ...entries,
          18,
          128 | (padding & 127),
          128 | ((padding >> 7) & 127),
          padding >> 14,
        ]);
      final client = BiliApiClient(
        transport: _FakeTransport(
          (_, _) async => ApiHttpResponse(200, bytes, const {}),
        ),
      );
      addTearDown(client.close);
      final (port, ids) = await client.mapDanmakuSegment(
        '12345',
        1,
        _mapSegment,
      );
      expect(port == Isolate.current.controlPort, length <= 32 * 1024);
      expect(ids, ['3', '1', '2']);
      final raw = await client.getDanmakuSegment('12345', 1);
      expect(raw.map((item) => item.id), ids);
    });
  }

  test('completed decode is discarded after source cancellation', () async {
    final bytes = _largeDanmakuBytes();
    final entered = Completer<void>();
    final release = Completer<List<ApiDanmakuItem>>();
    final cancellation = ApiCancellation();
    final client = BiliApiClient(
      transport: _FakeTransport(
        (_, _) async => ApiHttpResponse(200, bytes, const {}),
      ),
      danmakuDecoder: (_) {
        entered.complete();
        return release.future;
      },
    );
    final request = client.mapDanmakuSegment(
      '12345',
      1,
      _mapSegment,
      context: ApiRequestContext(cancellation: cancellation),
    );
    await entered.future;
    cancellation.cancel();
    release.complete(const []);
    await expectLater(
      request,
      throwsA(
        isA<ApiFailure>().having(
          (error) => error.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
  });

  test(
    'queued decode is bounded and cancellation discards old result',
    () async {
      final bytes = _largeDanmakuBytes();
      final started = Completer<void>();
      final releases = [
        Completer<List<ApiDanmakuItem>>(),
        Completer<List<ApiDanmakuItem>>(),
      ];
      var active = 0;
      var highest = 0;
      var calls = 0;
      final client = BiliApiClient(
        transport: _FakeTransport(
          (_, _) async => ApiHttpResponse(200, bytes, const {}),
        ),
        danmakuDecoder: (_) {
          final index = calls++;
          active++;
          if (active > highest) highest = active;
          if (active == 2) started.complete();
          return releases[index].future.whenComplete(() => active--);
        },
      );
      final first = client.getDanmakuSegment('12345', 1);
      final second = client.getDanmakuSegment('12345', 2);
      await started.future;
      final cancellation = ApiCancellation();
      final third = client.getDanmakuSegment(
        '12345',
        3,
        context: ApiRequestContext(cancellation: cancellation),
      );
      await Future<void>.delayed(Duration.zero);
      cancellation.cancel();
      await expectLater(
        third,
        throwsA(
          isA<ApiFailure>().having(
            (error) => error.category,
            'category',
            ApiFailureCategory.cancelled,
          ),
        ),
      );
      releases[0].complete(const []);
      releases[1].complete(const []);
      await Future.wait([first, second]);
      expect(calls, 2);
      expect(highest, 2);
    },
  );

  test('decode queue rejects work beyond four waiting segments', () async {
    final bytes = _largeDanmakuBytes();
    final started = Completer<void>();
    final firstTwo = [
      Completer<List<ApiDanmakuItem>>(),
      Completer<List<ApiDanmakuItem>>(),
    ];
    var calls = 0;
    final client = BiliApiClient(
      transport: _FakeTransport(
        (_, _) async => ApiHttpResponse(200, bytes, const {}),
      ),
      danmakuDecoder: (_) {
        final index = calls++;
        if (index == 1) started.complete();
        return index < 2 ? firstTwo[index].future : Future.value(const []);
      },
    );
    final active = [
      client.getDanmakuSegment('12345', 1),
      client.getDanmakuSegment('12345', 2),
    ];
    await started.future;
    final queued = [
      for (var i = 3; i <= 6; i++) client.getDanmakuSegment('12345', i),
    ];
    await Future<void>.delayed(Duration.zero);
    await expectLater(
      client.getDanmakuSegment('12345', 7),
      throwsA(
        isA<ApiFailure>().having(
          (error) => error.category,
          'category',
          ApiFailureCategory.unavailable,
        ),
      ),
    );
    firstTwo[0].complete(const []);
    firstTwo[1].complete(const []);
    await Future.wait([...active, ...queued]);
    expect(calls, 6);
  });
}

(SendPort, List<String>) _mapSegment(List<ApiDanmakuItem> items) =>
    (Isolate.current.controlPort, [for (final item in items) item.id]);

Uint8List _largeDanmakuBytes() {
  const entry = <int>[
    10,
    13,
    8,
    1,
    16,
    232,
    7,
    24,
    1,
    58,
    4,
    116,
    101,
    115,
    116,
  ];
  return Uint8List.fromList([for (var i = 0; i < 2500; i++) ...entry]);
}
