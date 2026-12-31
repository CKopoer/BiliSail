import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

ApiHttpResponse response(Object? data, {int status = 200}) => ApiHttpResponse(
  status,
  Uint8List.fromList(utf8.encode(jsonEncode({'code': 0, 'data': data}))),
  {},
);
ApiCookieJar cookies() =>
    ApiCookieJar()..receive(Uri.https('api.bilibili.com', '/'), [
      'SESSDATA=fixture-session; Path=/; Secure',
      'bili_jct=fixture-csrf; Path=/; Secure',
    ]);
void main() {
  test(
    'danmaku reads verify identity, writes use Web CSRF and never retry',
    () async {
      const id = '1318231402470386176';
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      transport.result = response({
        id: {'id_str': id, 'likes': 2, 'user_like': 1},
      });
      expect(await client.danmakuLikes('42', id), (count: 2, liked: true));
      expect(transport.gets.single.path, '/x/v2/dm/thumbup/stats');
      expect(transport.gets.single.queryParameters, {'oid': '42', 'ids': id});
      for (final row in [
        {'id_str': '123', 'likes': 1, 'user_like': 0},
        {'id_str': id, 'likes': 2},
        {'id_str': id, 'likes': -1, 'user_like': 0},
      ]) {
        transport.result = response({id: row});
        await expectLater(
          client.danmakuLikes('42', id),
          throwsA(isA<ApiFailure>()),
        );
      }
      transport.result = response(null);
      for (final liked in [true, false]) {
        await client.likeDanmaku('42', id, liked);
        expect(transport.uri?.path, '/x/v2/dm/thumbup/add');
        expect(transport.fields, {
          'oid': '42',
          'dmid': id,
          'op': liked ? '1' : '2',
          'platform': 'web_player',
          'csrf': 'fixture-csrf',
        });
      }
      await client.reportDanmaku('42', id, 11, content: '  测试 &+  ');
      expect(transport.uri?.path, '/x/dm/report/add');
      expect(transport.fields, {
        'cid': '42',
        'dmid': id,
        'originCid': '42',
        'reason': '11',
        'content': '测试 &+',
        'block': 'false',
        'csrf': 'fixture-csrf',
      });
      await expectLater(
        client.reportDanmaku('42', id, 11),
        throwsArgumentError,
      );
      await expectLater(
        client.likeDanmaku('42', 'sent:1:0', true),
        throwsArgumentError,
      );
      transport.result = response(null, status: 503);
      await expectLater(
        client.reportDanmaku('42', id, 9),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 4);
      expect(transport.fields.containsKey('content'), isFalse);
    },
  );

  test(
    'danmaku acknowledgements preserve style and optional IDs without replay',
    () async {
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      for (final (mode, color, data, id) in [
        (1, 0xffffff, null, null),
        (4, 0x00a1d6, {'dmid': 9007199254740993}, '9007199254740993'),
        (5, 0xff6699, {'dmid_str': '9007199254740995'}, '9007199254740995'),
      ]) {
        transport.result = response(data);
        expect(
          await client.sendDanmaku(
            'BV1234567890',
            '42',
            'styled',
            Duration.zero,
            mode: mode,
            color: color,
          ),
          id,
        );
        expect(transport.fields['mode'], '$mode');
        expect(transport.fields['color'], '$color');
      }
      expect(transport.posts, 3);
    },
  );

  test('comment writes require CSRF, retain targets and never retry', () async {
    final transport = _Transport();
    final api = BiliApiClient(transport: transport, cookieJar: cookies());
    await api.likeVideoComment('42', '9007199254740993', true);
    expect(transport.uri?.path, '/x/v2/reply/action');
    expect(transport.fields['action'], '1');
    expect(transport.fields['csrf'], 'fixture-csrf');
    transport.result = response({
      'reply': {
        'rpid_str': '9007199254740994',
        'root_str': '9007199254740993',
        'member': {'uname': 'Fixture'},
        'content': {'message': 'raw &+=%/#'},
      },
    });
    final added = await api.addVideoComment(
      '42',
      'raw &+=%/#',
      rootId: '9007199254740993',
    );
    expect(added.rootId, '9007199254740993');
    expect(transport.fields['message'], 'raw &+=%/#');
    expect(transport.fields['parent'], '9007199254740993');
    transport.result = response(null, status: 503);
    await expectLater(
      api.likeVideoComment('42', added.id, false),
      throwsA(isA<ApiFailure>()),
    );
    expect(transport.posts, 3);
    await expectLater(
      BiliApiClient(transport: transport).addVideoComment('42', 'hello'),
      throwsA(isA<ApiFailure>()),
    );
    expect(transport.posts, 3);
  });

  test('action parameters retain IDs, milliseconds and raw text', () async {
    final transport = _Transport();
    final client = VideoActionsClient(
      BiliApiClient(transport: transport, cookieJar: cookies()),
    );
    await client.favorite('9007199254740993', ['11', '12'], ['13']);
    expect(transport.fields, {
      'rid': '9007199254740993',
      'type': '2',
      'add_media_ids': '11,12',
      'del_media_ids': '13',
      'csrf': 'fixture-csrf',
    });
    transport.result = response({'dmid_str': '9007199254740993'});
    final id = await client.sendDanmaku(
      'BV1234567890',
      '9007199254740993',
      '测试 & % +',
      const Duration(milliseconds: 12345),
      mode: 5,
      color: 0x123456,
    );
    expect(id, '9007199254740993');
    expect(transport.fields['oid'], '9007199254740993');
    expect(transport.fields['msg'], '测试 & % +');
    expect(transport.fields['progress'], '12345');
    expect(transport.fields['mode'], '5');
    expect(transport.fields['color'], '${0x123456}');
    await client.like('BV1234567890', false);
    expect(transport.fields['like'], '2');
    expect(transport.posts, 3);
  });

  test(
    'App likes and folder changes sign the exact IDs without Web credentials',
    () async {
      final now = DateTime.utc(2026, 12, 23);
      const aid = '9007199254740993';
      const buvid = 'fixture-device-1234';
      const token = 'fixture-app-access';
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(
          transport: transport,
          cookieJar: cookies(),
          prepareWebRequests: true,
          clock: () => now,
        ),
      );
      void checkForm(Uri target, Map<String, String> fields) {
        expect(transport.uri, target);
        expect(
          transport.fields,
          ApiAppProfile.phone.sign({...fields, 'access_key': token}, now),
        );
        expect(
          transport.headers,
          allOf(
            isNot(contains('Cookie')),
            containsPair('buvid', buvid),
            containsPair('x-bili-mid', '123'),
          ),
        );
      }

      for (final liked in [true, false]) {
        await client.likeWithApp(
          aid,
          liked,
          buvid: buvid,
          accessToken: token,
          accountMid: '123',
        );
        checkForm(Uri.https('app.bilibili.com', '/x/v2/view/like'), {
          'aid': aid,
          'like': liked ? '0' : '1',
        });
      }
      Future<void> edit(List<String> add, List<String> remove) =>
          client.favoriteWithApp(
            aid,
            add,
            remove,
            buvid: buvid,
            accessToken: token,
            accountMid: '123',
          );
      final target = Uri.https(
        'api.bilibili.com',
        '/x/v3/fav/resource/batch-deal',
      );
      await edit(['11', '12'], ['13']);
      checkForm(target, {
        'resources': '$aid:2',
        'add_media_ids': '11,12',
        'del_media_ids': '13',
      });
      await edit([], ['11']);
      checkForm(target, {'resources': '$aid:2', 'del_media_ids': '11'});
      await edit(['13'], []);
      checkForm(target, {'resources': '$aid:2', 'add_media_ids': '13'});
      await edit([], []);
      await expectLater(edit(['11'], ['11']), throwsArgumentError);
      await expectLater(edit([], ['invalid']), throwsArgumentError);
      expect(transport.posts, 5);
      expect(transport.gets, isEmpty);
    },
  );

  test(
    'App likes and favorites cannot be sent after an account switch',
    () async {
      final session = _Session();
      final transport = _Transport();
      final device = Completer<AppDeviceInfo>();
      final client = VideoActionsClient(
        BiliApiClient(
          transport: transport,
          sessionProvider: session,
          loadAppDevice: () => device.future,
        ),
      );
      final pending = [
        client.likeWithApp(
          '42',
          true,
          buvid: 'fixture-device-1234',
          accessToken: 'fixture-app-access',
          accountMid: '123',
        ),
        client.favoriteWithApp(
          '42',
          ['11'],
          [],
          buvid: 'fixture-device-1234',
          accessToken: 'fixture-app-access',
          accountMid: '123',
        ),
      ];
      session.epoch++;
      device.complete(const AppDeviceInfo());
      await Future.wait(
        pending.map(
          (write) => expectLater(
            write,
            throwsA(
              isA<ApiFailure>().having(
                (e) => e.category,
                'category',
                ApiFailureCategory.cancelled,
              ),
            ),
          ),
        ),
      );
      expect(transport.posts, 0);
    },
  );

  test(
    'comment submission preserves server visibility and toast without replay',
    () async {
      final transport = _Transport()
        ..result = response({
          'success_toast': '评论正在处理中',
          'reply': {
            'rpid_str': '9007199254740994',
            'member': {'uname': 'Fixture'},
            'content': {'message': 'fixture'},
            'state': 17,
            'invisible': true,
          },
        });
      final result = await BiliApiClient(
        transport: transport,
        cookieJar: cookies(),
      ).addVideoComment('42', 'fixture');
      expect(result.state, 17);
      expect(result.invisible, true);
      expect(result.submissionMessage, '评论正在处理中');
      expect(transport.posts, 1);
    },
  );

  test(
    'CSRF comes from scoped cookie jar and caller cannot override it',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport, cookieJar: cookies());
      await api.submitForm('/x/v2/dm/post', 'test', {
        'msg': '中文 &+=%/#',
        'csrf': 'wrong',
      });
      expect(transport.fields['csrf'], 'fixture-csrf');
      expect(transport.fields['msg'], '中文 &+=%/#');
      expect(transport.headers['Cookie'], contains('SESSDATA=fixture-session'));
      expect(transport.headers['Cookie'], contains('bili_jct=fixture-csrf'));
      expect(transport.uri?.scheme, 'https');
    },
  );
  test('missing or wrong-domain credentials reject before transport', () async {
    for (final jar in [
      ApiCookieJar(),
      ApiCookieJar()..receive(Uri.https('live.bilibili.com', '/'), [
        'SESSDATA=fixture; Path=/; Secure',
        'bili_jct=fixture; Path=/; Secure',
      ]),
    ]) {
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: jar),
      );
      await expectLater(
        client.like('BV1234567890', true),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.authentication,
          ),
        ),
      );
      expect(transport.posts, 0);
    }
  });
  for (final category in [
    ApiFailureCategory.network,
    ApiFailureCategory.timeout,
  ]) {
    test('$category writes are sent once', () async {
      final transport = _Transport()..error = ApiFailure(category, 'transport');
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      await expectLater(
        client.watchLater('BV1234567890'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 1);
    });
  }
  test(
    'triple posts one Web form and reads the actual coin increment',
    () async {
      final transport = _Transport()
        ..result = response({
          'like': true,
          'coin': true,
          'fav': false,
          'multiply': 1,
        });
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      final result = await client.triple('BV1234567890', '9007199254740993');
      expect(result, (liked: true, coinsAdded: 1, favorited: false));
      expect(transport.posts, 1);
      expect(
        transport.uri,
        Uri.https('api.bilibili.com', '/x/web-interface/archive/like/triple'),
      );
      expect(
        transport.headers['Referer'],
        'https://www.bilibili.com/video/BV1234567890',
      );
      expect(transport.fields, {
        'aid': '9007199254740993',
        'source': 'web_normal',
        'ga': '1',
        'spmid': '333.788.0.0',
        'statistics': '{"appId":100,"platform":5}',
        'csrf': 'fixture-csrf',
      });
      transport.result = response({
        'like': true,
        'coin': false,
        'fav': true,
        'multiply': 2,
      });
      expect(await client.triple('BV1234567890', '42'), (
        liked: true,
        coinsAdded: 0,
        favorited: true,
      ));
    },
  );

  test(
    'triple refuses incomplete outcomes and never guesses the coin count',
    () async {
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      var attempts = 0;
      for (final data in [
        null,
        {'like': 1, 'coin': true, 'fav': true, 'multiply': 1},
        {'like': true, 'coin': true, 'multiply': 1},
        for (final n in [null, 0.5, -1, 3, '2'])
          {'like': true, 'coin': true, 'fav': true, 'multiply': n},
      ]) {
        transport.result = response(data);
        await expectLater(
          client.triple('BV1234567890', '42'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.category,
              'category',
              ApiFailureCategory.protocol,
            ),
          ),
        );
        expect(transport.posts, ++attempts);
      }
    },
  );

  test(
    'triple requires valid IDs and credentials and does not retry failed writes',
    () async {
      final transport = _Transport();
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      await expectLater(client.triple('invalid', '42'), throwsArgumentError);
      await expectLater(
        client.triple('BV1234567890', '0'),
        throwsArgumentError,
      );
      await expectLater(
        VideoActionsClient(
          BiliApiClient(transport: transport),
        ).triple('BV1234567890', '42'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 0);
      transport.result = response(null, status: 503);
      await expectLater(
        client.triple('BV1234567890', '42'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 1);
    },
  );

  test(
    'App triple signs only the target and grant and reads each outcome',
    () async {
      final now = DateTime.utc(2026, 12, 23);
      final transport = _Transport()
        ..result = response({
          'like': false,
          'coin': true,
          'fav': true,
          'multiply': 1,
        });
      final client = VideoActionsClient(
        BiliApiClient(
          transport: transport,
          cookieJar: cookies(),
          prepareWebRequests: true,
          clock: () => now,
        ),
      );
      final result = await client.tripleWithApp(
        '9007199254740993',
        buvid: 'fixture-device-1234',
        accessToken: 'fixture-app-access',
        accountMid: '123',
      );
      expect(result, (liked: false, coinsAdded: 1, favorited: true));
      expect(
        transport.uri,
        Uri.https('app.bilibili.com', '/x/v2/view/like/triple'),
      );
      expect(
        transport.fields,
        ApiAppProfile.phone.sign({
          'aid': '9007199254740993',
          'access_key': 'fixture-app-access',
        }, now),
      );
      expect(
        transport.headers,
        allOf(
          isNot(contains('Cookie')),
          containsPair('buvid', 'fixture-device-1234'),
          containsPair('x-bili-mid', '123'),
        ),
      );
      expect(transport.gets, isEmpty);
      expect(transport.posts, 1);
    },
  );

  test(
    'App triple requires a grant and rejects missing outcomes without replay',
    () async {
      final transport = _Transport();
      final client = VideoActionsClient(BiliApiClient(transport: transport));
      Future<ApiVideoTripleResult> submit(String token) => client.tripleWithApp(
        '42',
        buvid: 'fixture-device-1234',
        accessToken: token,
        accountMid: '123',
      );
      await expectLater(
        submit(''),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.authentication,
          ),
        ),
      );
      expect(transport.posts, 0);
      await expectLater(
        submit('fixture-app-access'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.protocol,
          ),
        ),
      );
      expect(transport.posts, 1);
    },
  );

  test('coin writes use the exact aid and Web form parameters', () async {
    final transport = _Transport();
    final client = VideoActionsClient(
      BiliApiClient(transport: transport, cookieJar: cookies()),
    );
    await client.coin('9007199254740993', 1);
    expect(
      transport.uri,
      Uri.https('api.bilibili.com', '/x/web-interface/coin/add'),
    );
    expect(transport.fields, {
      'aid': '9007199254740993',
      'multiply': '1',
      'select_like': '0',
      'cross_domain': 'true',
      'source': 'web_normal',
      'ga': '1',
      'csrf': 'fixture-csrf',
    });
    expect(transport.posts, 1);
  });
  test('App coin uses one signed form without Web credentials', () async {
    final now = DateTime.utc(2026, 11, 30, 12);
    final transport = _Transport();
    final client = VideoActionsClient(
      BiliApiClient(
        transport: transport,
        cookieJar: cookies(),
        prepareWebRequests: true,
        clock: () => now,
      ),
    );
    await client.coinWithApp(
      '9007199254740993',
      2,
      buvid: 'fixture-device-1234',
      accessToken: 'fixture-app-access',
      accountMid: '123',
    );
    expect(transport.uri, Uri.https('app.bilibili.com', '/x/v2/view/coin/add'));
    expect(
      transport.fields,
      ApiAppProfile.phone.sign({
        'aid': '9007199254740993',
        'multiply': '2',
        'select_like': '0',
        'access_key': 'fixture-app-access',
      }, now),
    );
    expect(
      transport.headers,
      allOf(
        isNot(contains('Cookie')),
        containsPair('buvid', 'fixture-device-1234'),
        containsPair(
          'User-Agent',
          ApiAppProfile.phone.userAgentFor(const AppDeviceInfo()),
        ),
        containsPair('x-bili-mid', '123'),
        containsPair('x-bili-aurora-eid', 'UFYC'),
      ),
    );
    expect(transport.gets, isEmpty);
    expect(transport.posts, 1);
  });

  test('App coin rejects an old session before it can send the form', () async {
    final session = _Session();
    final transport = _Transport();
    final deviceLoad = Completer<AppDeviceInfo>();
    final client = VideoActionsClient(
      BiliApiClient(
        transport: transport,
        sessionProvider: session,
        loadAppDevice: () => deviceLoad.future,
      ),
    );
    final pending = client.coinWithApp(
      '42',
      1,
      buvid: 'fixture-device-1234',
      accessToken: 'fixture-app-access',
      accountMid: '1',
    );
    session.epoch++;
    deviceLoad.complete(const AppDeviceInfo());
    await expectLater(
      pending,
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
    expect(transport.posts, 0);
  });
  test(
    'coin code -401 requires verification and never replays the POST',
    () async {
      final transport = _Transport()
        ..result = ApiHttpResponse(
          200,
          Uint8List.fromList(utf8.encode('{"code":-401}')),
          {},
        );
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      final challenge = isA<ApiFailure>()
          .having((e) => e.category, 'category', ApiFailureCategory.rateLimited)
          .having((e) => e.endpointId, 'endpoint', 'video_coin')
          .having((e) => e.businessCode, 'code', -401)
          .having((e) => e.requiresVerification, 'requiresVerification', true);
      await expectLater(client.coin('42', 1), throwsA(challenge));
      expect(transport.posts, 1);
      await expectLater(client.coin('42', 1), throwsA(challenge));
      expect(transport.posts, 1);
    },
  );
  test('video details carry the copyright-specific coin limit', () async {
    final transport = _Transport();
    final api = BiliApiClient(transport: transport);
    for (final (copyright, limit) in [(1, 2), (2, 1), (3, 2), (null, 2)]) {
      transport.result = response({
        'aid': 42,
        'bvid': 'BV1234567890',
        'title': 'Fixture',
        'pages': [
          {'cid': 9, 'page': 1},
        ],
        'copyright': ?copyright,
      });
      final detail = await api.getVideoDetail('BV1234567890');
      expect(detail.coinLimit, limit);
    }
  });
  for (final status in [500, 302]) {
    test('HTTP $status mutation is not replayed', () async {
      final transport = _Transport()..result = response(null, status: status);
      final client = VideoActionsClient(
        BiliApiClient(transport: transport, cookieJar: cookies()),
      );
      await expectLater(client.coin('42', 2), throwsA(isA<ApiFailure>()));
      expect(transport.posts, 1);
      expect(transport.fields['multiply'], '2');
      expect(transport.fields['select_like'], '0');
    });
  }
  test('late POST response is rejected after session epoch changes', () async {
    final session = _Session();
    final transport = _Transport()..pending = Completer<ApiHttpResponse>();
    final api = BiliApiClient(
      transport: transport,
      cookieJar: cookies(),
      sessionProvider: session,
    );
    final future = VideoActionsClient(api).like('BV1234567890', true);
    session.epoch++;
    transport.pending!.complete(response(null));
    await expectLater(
      future,
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
    expect(transport.posts, 1);
  });
  test('state and folders parse typed values and preserve large IDs', () async {
    final transport = _Transport()
      ..result = response({
        'like': true,
        'coin': 2,
        'favorite': false,
        'season_fav': true,
      });
    final client = VideoActionsClient(
      BiliApiClient(transport: transport, cookieJar: cookies()),
    );
    final state = await client.loadState('BV1234567890', '42');
    expect(transport.gets.single.path, '/x/web-interface/archive/relation');
    expect(transport.gets.single.queryParameters, {
      'bvid': 'BV1234567890',
      'aid': '42',
    });
    expect(transport.headers['Cookie'], contains('SESSDATA=fixture-session'));
    expect(state.liked, true);
    expect(state.coins, 2);
    expect(state.favorited, false);
    transport.result = response({
      'list': [
        {'id': '9007199254740993', 'title': '默认收藏夹', 'attr': 7, 'fav_state': 1},
        {'id': 17, 'title': '已改名', 'attr': 1, 'fav_state': 0},
        {'id': 18, 'title': '其他', 'fav_state': 0},
      ],
    });
    final folders = await client.folders('1', '42');
    expect(folders.first.id, '9007199254740993');
    expect(folders.map((folder) => folder.containsVideo), [true, false, false]);
    expect(folders.map((folder) => folder.isDefault), [false, true, false]);
    expect(transport.gets, hasLength(2));
    expect(transport.gets.last.path, '/x/v3/fav/folder/created/list-all');
    expect(transport.gets.last.queryParameters, {
      'up_mid': '1',
      'rid': '42',
      'type': '2',
    });
  });
  test('missing default marker leaves folder choice to the user', () async {
    final transport = _Transport()
      ..result = response({
        'list': [
          {'id': 17, 'title': '默认收藏夹', 'fav_state': 0},
          {'id': 18, 'title': '其他', 'attr': 22, 'fav_state': 0},
        ],
      });
    final client = VideoActionsClient(BiliApiClient(transport: transport));
    final folders = await client.folders('1', '42');
    expect(folders.map((folder) => folder.isDefault), [false, false]);
    expect(transport.gets, hasLength(1));
  });
  test(
    'video relation accepts integral coin counts and rejects partial state',
    () async {
      final transport = _Transport();
      final client = VideoActionsClient(BiliApiClient(transport: transport));
      const relation = {'like': false, 'coin': 1.0, 'favorite': true};
      transport.result = response(relation);
      final state = await client.loadState('BV1234567890', '42');
      expect(state.coins, 1);
      expect(state.favorited, isTrue);
      expect(state.liked, isFalse);
      for (final invalid in [
        for (final key in relation.keys) {...relation}..remove(key),
        {...relation, 'coin': 0.5},
        {...relation, 'coin': -1},
      ]) {
        transport.gets.clear();
        transport.result = response(invalid);
        await expectLater(
          client.loadState('BV1234567890', '42'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.category,
              'category',
              ApiFailureCategory.protocol,
            ),
          ),
        );
        expect(transport.gets.single.path, '/x/web-interface/archive/relation');
      }
    },
  );
  test('Dio form encodes once and never follows redirect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final bodies = <String>[];
    final subscription = server.listen((request) async {
      bodies.add(await utf8.decoder.bind(request).join());
      request.response.statusCode = 302;
      request.response.headers.set(
        'location',
        'http://127.0.0.1:${server.port}/redirected',
      );
      await request.response.close();
    });
    final transport = DioApiTransport();
    addTearDown(() async {
      transport.close();
      await subscription.cancel();
      await server.close(force: true);
    });
    final result = await transport.postForm(
      Uri.parse('http://127.0.0.1:${server.port}/post'),
      fields: {'msg': '中文 &+=%/#', 'csrf': 'fixture'},
      headers: {},
      timeout: const Duration(seconds: 2),
    );
    expect(result.statusCode, 302);
    expect(bodies.length, 1);
    expect(Uri.splitQueryString(bodies.single), {
      'msg': '中文 &+=%/#',
      'csrf': 'fixture',
    });
  });
}

final class _Session implements ApiSessionProvider {
  int epoch = 1;
  @override
  int get sessionEpoch => epoch;
}

final class _Transport implements ApiTransport, ApiFormTransport {
  int posts = 0;
  final gets = <Uri>[];
  Uri? uri;
  Map<String, String> fields = {};
  Map<String, String> headers = {};
  Object? error;
  Completer<ApiHttpResponse>? pending;
  ApiHttpResponse result = response(null);
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    gets.add(uri);
    this.headers = headers;
    return switch (uri.path) {
      '/x/v2/dm/thumbup/stats' ||
      '/x/web-interface/view' ||
      '/x/web-interface/archive/relation' ||
      '/x/v3/fav/folder/created/list-all' => result,
      _ => throw StateError('Unexpected video action read'),
    };
  }

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts++;
    this.uri = uri;
    this.fields = fields;
    this.headers = headers;
    if (error case final Object e) throw e;
    return pending == null ? result : await pending!.future;
  }
}
