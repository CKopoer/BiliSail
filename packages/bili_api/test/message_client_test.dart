import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

ApiHttpResponse response(Object? data, {int code = 0, int status = 200}) =>
    ApiHttpResponse(
      status,
      Uint8List.fromList(utf8.encode(jsonEncode({'code': code, 'data': data}))),
      const {},
    );
Map<String, Object?> wbiKeyData() => {
  'wbi_img': {
    'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
    'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
  },
};
Map<String, Object?> message({
  String sequence = '9007199254740993123',
  int type = 1,
  int status = 0,
  String? content,
}) => {
  'sender_uid': '123',
  'msg_type': type,
  'msg_seqno': sequence,
  'msg_key': sequence,
  'timestamp': 1700000000,
  'msg_status': status,
  'content': content ?? jsonEncode({'content': '中文 & + %'}),
};
ApiCookieJar cookies({String domain = '.bilibili.com'}) =>
    ApiCookieJar()..receive(Uri.https('api.bilibili.com', '/'), [
      'SESSDATA=fixture; Domain=$domain; Path=/; Secure',
      'bili_jct=csrf-fixture; Domain=$domain; Path=/; Secure',
    ]);

final class Transport implements ApiTransport, ApiFormTransport {
  Object? Function(Uri) handler = (_) => {};
  ApiHttpResponse postResult = response({});
  ApiHttpResponse? getResult;
  Future<ApiHttpResponse>? pendingWbiKeys;
  bool provideWbiKeys = true;
  int posts = 0, gets = 0;
  Map<String, String> fields = {}, headers = {};
  Uri? uri;
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    gets++;
    this.uri = uri;
    this.headers = headers;
    if (provideWbiKeys && uri.path == '/x/web-interface/nav') {
      return pendingWbiKeys ?? response(wbiKeyData());
    }
    return getResult ?? response(handler(uri));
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
    return postResult;
  }
}

final class _Session implements ApiSessionProvider {
  @override
  int sessionEpoch = 0;
}

void main() {
  late Transport transport;
  late MessageClient client;
  setUp(() {
    transport = Transport();
    client = MessageClient(
      BiliApiClient(transport: transport, cookieJar: cookies()),
    );
  });
  test(
    'home combines six private counters and four feed categories, excluding chat, dustbin and total',
    () async {
      transport.handler = (uri) {
        expect(uri.queryParameters['web_location'], '333.1365');
        if (uri.host == 'api.vc.bilibili.com') {
          expect(uri.path, '/session_svr/v1/session_svr/single_unread');
          expect(uri.queryParameters['unread_type'], '0');
          return {
            'follow_unread': 1,
            'unfollow_unread': 2,
            'biz_msg_unfollow_unread': 7,
            'biz_msg_follow_unread': 9,
            'custom_unread': 99,
            'dustbin_unread': 1,
            'unfollow_push_msg': 17,
          };
        }
        expect(uri.host, 'api.bilibili.com');
        expect(uri.path, '/x/msgfeed/unread');
        return {
          'chat': 30,
          'reply': 1,
          'at': 2,
          'like': 4,
          'sys_msg': 5,
          'new_type': 6,
          'total': 55,
        };
      };
      final result = await client.unread();
      expect(transport.gets, 2);
      expect(result.sections[ApiInboxSection.private]?.count, 135);
      expect(result.total.count, 147);
      expect(result.total.dot, isFalse);
      expect(result.pendingBreakdown, isFalse);
    },
  );

  test(
    'Web counts customer once and ignores aggregates, dustbin and invalid numbers',
    () async {
      transport.handler = (_) => {
        'chat': 12,
        'follow_unread': -4,
        'dustbin_push_msg': 12,
        'total': 44,
        'custom_unread': 5,
        'like': -4,
      };
      final result = await client.unread();
      expect(result.total.count, 5);
      expect(result.total.dot, isFalse);
      final feed = await client.inboxUnread();
      expect(feed.sections.containsKey(ApiInboxSection.private), isFalse);
      expect(feed.total.count, 0);
      expect(transport.gets, 3);
    },
  );

  test(
    'sessions keep microsecond cursor, large IDs and keyed user cards',
    () async {
      transport.handler = (uri) {
        if (uri.path.endsWith('/cards')) {
          expect(uri.queryParameters['build'], '0');
          expect(uri.queryParameters['mobi_app'], 'web');
          return {
            '9007199254740993123': {'mid': '9007199254740993123', 'name': '甲'},
          };
        }
        expect(uri.host, 'api.vc.bilibili.com');
        expect(uri.queryParameters['end_ts'], '1700000000000000');
        return {
          'session_list': [
            {
              'talker_id': '9007199254740993123',
              'session_type': 1,
              'session_ts': '1690000000000000',
              'unread_count': 2,
              'max_seqno': '9007199254740993123',
              'last_msg': message(),
            },
          ],
          'has_more': 1,
        };
      };
      final result = await client.sessions(cursor: '1700000000000000');
      expect(result.items.single.title, '甲');
      expect(result.items.single.userMid, '9007199254740993123');
      expect(result.nextCursor, '1690000000000000');
      expect(result.items.single.unread, 2);
      expect(result.hasMore, isTrue);
    },
  );
  test(
    'Web assistant business notifications use a dot instead of a numeric badge',
    () async {
      transport.handler = (uri) {
        expect(uri.path, '/session_svr/v1/session_svr/get_sessions');
        return {
          'session_list': [
            for (final (id, count, biz) in [
              (101, 0, 2),
              (102, 1, 3),
              (103, 4, -1),
            ])
              {
                'talker_id': id,
                'session_type': 1,
                'system_msg_type': 7,
                'session_ts': 1700000000000000 - id,
                'account_info': {'name': '助手$id'},
                'unread_count': count,
                'biz_msg_unread_count': biz,
              },
          ],
          'has_more': 0,
        };
      };
      final page = await client.sessions();
      expect(page.items.map((e) => e.unreadDot), [true, true, false]);
      expect(page.items.map((e) => e.unread), [0, 0, 4]);
      expect(page.items.every((e) => e.system && e.sessionType == 1), isTrue);
      expect(transport.gets, 2);
      expect(transport.posts, 0);
    },
  );
  test(
    'empty sessions stop without fetching cards; malformed responses fail',
    () async {
      transport.handler = (_) => {'session_list': null, 'has_more': 1};
      expect((await client.sessions()).hasMore, isFalse);
      expect(transport.gets, 2); // Shared WBI keys and the session page.
      transport.handler = (_) => {};
      await expectLater(client.sessions(), throwsA(isA<ApiFailure>()));
    },
  );
  test('thread sorts decimal sequences without float conversion', () async {
    transport.handler = (uri) {
      expect(uri.queryParameters['end_seqno'], '9007199254740993999');
      return {
        'messages': [
          {...message(sequence: '9007199254740993124'), 'msg_key': 0},
          {...message(), 'msg_key': 0},
        ],
        'has_more': 1,
      };
    };
    final page = await client.thread('123', 1, cursor: '9007199254740993999');
    expect(page.items.first.sequence, '9007199254740993123');
    expect(page.items.map((item) => item.id).toSet().length, 2);
    expect(page.nextCursor, '9007199254740993123');
    transport.handler = (_) => {
      'messages': [message()],
      'has_more': 1,
    };
    expect(
      (await client.thread('123', 1, cursor: '9007199254740993123')).hasMore,
      isFalse,
    );
  });
  test('recalled text and pictures are never exposed', () async {
    transport.handler = (_) => {
      'messages': [
        message(status: 1, type: 2, content: 'private malformed content'),
      ],
      'has_more': 0,
    };
    final entry = (await client.thread('123', 1)).items.single;
    expect(entry.text, '消息已撤回');
    expect(entry.imageUrl, isNull);
    expect(entry.targetUrl, isNull);
  });
  test('unknown and malformed content degrade within the message', () async {
    transport.handler = (_) => {
      'messages': [message(type: 99, content: '{}')],
      'has_more': 0,
    };
    expect((await client.thread('123', 1)).items.single.text, contains('99'));
    transport.handler = (_) => {
      'messages': [message(content: '{bad')],
      'has_more': 0,
    };
    final malformed = (await client.thread('123', 1)).items.single;
    expect(malformed.kind, ApiMessageContentKind.unsupported);
    expect(malformed.text, contains('无法解析'));
  });
  test('reply cursor keeps exact ID/time; empty notices are valid', () async {
    transport.handler = (uri) {
      expect(uri.queryParameters['id'], '9007199254740993123');
      expect(uri.queryParameters['reply_time'], '1700000000');
      return {
        'items': [],
        'cursor': {'id': 0, 'time': 0, 'is_end': true},
      };
    };
    expect(
      (await client.notifications(
        ApiInboxSection.replies,
        cursor: '9007199254740993123:1700000000',
      )).hasMore,
      isFalse,
    );
  });
  test('likes merge latest and total without duplicates', () async {
    final item = {
      'id': '9',
      'users': [
        {'mid': '123', 'nickname': '甲'},
      ],
      'item': {
        'title': '视频',
        'uri': 'http://www.bilibili.com/video/BV1234567890',
      },
      'like_time': 1700000000,
    };
    transport.handler = (_) => {
      'latest': {
        'items': [item],
      },
      'total': {
        'items': [item],
        'cursor': {'id': 9, 'time': 1700000000, 'is_end': true},
      },
    };
    final list = (await client.notifications(ApiInboxSection.likes)).items;
    expect(list.length, 1);
    expect(list.single.targetUrl?.scheme, 'https');
  });
  test('system notices use message host and accept formatted dates', () async {
    transport.handler = (uri) {
      expect(uri.host, 'message.bilibili.com');
      return {
        'system_notify_list': [
          {
            'id': 9,
            'cursor': 1705288500000000001,
            'title': '通知',
            'content': '正文',
            'time_at': '2026-10-05 12:00:00',
          },
        ],
      };
    };
    final item = (await client.notifications(
      ApiInboxSection.system,
    )).items.single;
    expect(item.time, isNotNull);
    expect(item.readCursor, '1705288500000000001');
  });
  test(
    'system read keeps exact cursor, destination cookies and CSRF',
    () async {
      transport.getResult = response(null);
      await client.markSystemNotificationsRead('1705288500000000001');
      expect(transport.uri?.host, 'message.bilibili.com');
      expect(transport.uri?.path, '/x/sys-msg/update_cursor');
      expect(transport.uri?.queryParameters, {
        'cursor': '1705288500000000001',
        'csrf': 'csrf-fixture',
      });
      expect(transport.headers['Referer'], 'https://message.bilibili.com/');
      expect(transport.headers['Cookie'], contains('SESSDATA=fixture'));
      expect(transport.gets, 1);
      expect(transport.posts, 0);
    },
  );
  test('system read is a mutation and never retries HTTP failures', () async {
    transport.getResult = response(null, status: 503);
    await expectLater(
      client.markSystemNotificationsRead('1705288500000000001'),
      throwsA(isA<ApiFailure>()),
    );
    expect(transport.gets, 1);
  });
  test(
    'system read rejects wrong cookie scope, cancellation and bad cursor',
    () async {
      final scoped = MessageClient(
        BiliApiClient(
          transport: transport,
          cookieJar: cookies(domain: 'api.bilibili.com'),
        ),
      );
      await expectLater(
        scoped.markSystemNotificationsRead('1705288500000000001'),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        client.markSystemNotificationsRead(
          '1705288500000000001',
          context: ApiRequestContext(cancellation: ApiCancellation()..cancel()),
        ),
        throwsA(isA<ApiFailure>()),
      );
      expect(
        () => client.markSystemNotificationsRead('1.7e18'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.gets, 0);
    },
  );
  test(
    'empty system response stops pagination and validates the cursor',
    () async {
      transport.handler = (_) => {};
      expect(
        (await client.notifications(ApiInboxSection.system)).items,
        isEmpty,
      );
      transport.handler = (_) => null;
      final end = await client.notifications(
        ApiInboxSection.system,
        cursor: '123',
      );
      expect(end.hasMore, isFalse);
      expect(transport.uri?.queryParameters['cursor'], '123');
      await expectLater(
        client.notifications(ApiInboxSection.system, cursor: '1.5'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.gets, 2);
    },
  );
  test('a missing system notification payload is a protocol error', () async {
    transport.getResult = ApiHttpResponse(
      200,
      utf8.encode('{"code":0}'),
      const {},
    );
    await expectLater(
      client.notifications(ApiInboxSection.system),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.protocol,
        ),
      ),
    );
  });
  test('system list uses the oldest exact cursor and Web markup', () async {
    transport.handler = (uri) {
      expect(uri.path, '/x/sys-msg/query_notify_list');
      expect(uri.queryParameters['web_location'], '333.40164');
      return List.generate(
        20,
        (i) => {
          'id': i + 1,
          'cursor': 1705288500000000020 - i,
          'content': jsonEncode({'web': '<p>正文</p>', 'app': '详情'}),
        },
      );
    };
    final first = await client.notifications(ApiInboxSection.system);
    expect(first.hasMore, isTrue);
    expect(first.items.first.readCursor, '1705288500000000020');
    expect(first.items.first.text, '正文');
    expect(first.nextCursor, '1705288500000000001');
    final next = await client.notifications(
      ApiInboxSection.system,
      cursor: first.nextCursor,
    );
    expect(transport.uri?.queryParameters['cursor'], first.nextCursor);
    expect(next.hasMore, isFalse);
  });
  test(
    'send preserves raw Unicode/form text and destination-scoped CSRF',
    () async {
      await client.sendText('123', '456', '中文 & + %\n第二行');
      expect(transport.uri?.host, 'api.vc.bilibili.com');
      expect(
        jsonDecode(transport.fields['msg[content]'] ?? '')['content'],
        '中文 & + %\n第二行',
      );
      expect(transport.fields['csrf'], 'csrf-fixture');
      expect(transport.fields['csrf_token'], 'csrf-fixture');
      expect(transport.headers['Origin'], 'https://message.bilibili.com');
      final query = transport.uri!.queryParameters;
      expect(query['w_sender_uid'], '123');
      expect(query['w_receiver_id'], '456');
      expect(query['w_dev_id'], transport.fields['msg[dev_id]']);
      expect(query['w_dev_id'], matches(r'^[0-9A-F-]{36}$'));
      expect(query['w_rid'], matches(r'^[0-9a-f]{32}$'));
      expect(transport.posts, 1);
    },
  );
  test(
    'Web recall uses the original key verbatim and never guesses a key',
    () async {
      const key = '9007199254740993125';
      transport.handler = (_) => {
        'messages': [
          {...message(sequence: '1'), 'msg_key': int.parse(key)},
          {...message(sequence: '2'), 'msg_key': 0},
          {...message(sequence: '3'), 'msg_key': 1.2},
          {...message(sequence: '4', status: 1), 'msg_key': key},
        ],
        'has_more': 0,
      };
      final page = await client.thread('456', 1);
      expect(page.items.map((row) => row.messageKey), [key, null, null, null]);
      await client.recall('123', '456', key);
      expect(transport.uri?.path, '/web_im/v1/web_im/send_msg');
      expect(transport.uri?.queryParameters['w_receiver_id'], '456');
      expect(transport.fields['msg[msg_type]'], '5');
      expect(transport.fields['msg[content]'], key);
      expect(transport.fields['csrf'], 'csrf-fixture');
      for (final invalid in ['0', '', '1.2', '00', '9223372036854775808']) {
        await expectLater(
          client.recall('123', '456', invalid),
          throwsArgumentError,
        );
      }
      expect(transport.posts, 1);
    },
  );
  test(
    'a recall marker and stale original yield one redacted bubble',
    () async {
      transport.handler = (_) => {
        'messages': [
          message(sequence: '19', type: 5, content: '17'),
          message(sequence: '17', content: '{"content":"residual"}'),
        ],
        'has_more': 1,
      };
      final page = await client.thread('456', 1);
      expect(page.items.single.text, '消息已撤回');
      expect(page.items.single.messageKey, isNull);
      expect(page.items.single.sequence, '17');
      expect(page.nextCursor, '17');
    },
  );
  test('Web video share encodes a native card with the exact aid', () async {
    await client.shareDynamic(
      '123',
      '456',
      id: '9007199254740993123',
      title: '标题 & 测试',
      author: 'UP',
      authorId: '789',
      source: 5,
      thumbnail: Uri.https('i0.hdslb.com', '/cover.jpg'),
    );
    expect(transport.fields['msg[msg_type]'], '7');
    expect(jsonDecode(transport.fields['msg[content]'] ?? ''), {
      'source': 5,
      'id': '9007199254740993123',
      'title': '标题 & 测试',
      'headline': '标题 & 测试',
      'author': 'UP',
      'author_id': '789',
      'thumb': 'https://i0.hdslb.com/cover.jpg',
    });
    expect(transport.posts, 1);
  });
  test(
    'article share signs the Web send and carries the CV card in its form',
    () async {
      const sender = '9007199254740993123';
      const receiver = '9007199254740993124';
      const cv = '9007199254740993125';
      final cover = Uri.https('i0.hdslb.com', '/cover.png');
      await client.shareDynamic(
        sender,
        receiver,
        id: cv,
        title: '专栏标题 & 分享',
        author: '作者',
        authorId: '7',
        source: 6,
        thumbnail: cover,
      );
      expect(transport.uri!.path, '/web_im/v1/web_im/send_msg');
      final query = transport.uri!.queryParameters;
      final device = transport.fields['msg[dev_id]']!;
      final expectedQuery =
          WbiSigner.fromUrls(
            'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
            'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
          ).sign(
            {
              'w_sender_uid': sender,
              'w_receiver_id': receiver,
              'w_dev_id': device,
            },
            DateTime.fromMillisecondsSinceEpoch(
              int.parse(query['wts']!) * 1000,
            ),
          );
      expect(query, expectedQuery);
      expect(transport.fields['msg[msg_type]'], '7');
      expect(transport.fields['csrf'], 'csrf-fixture');
      expect(jsonDecode(transport.fields['msg[content]']!), {
        'id': cv,
        'title': '- 哔哩哔哩专栏',
        'headline': '专栏标题 & 分享',
        'source': 6,
        'thumb': cover.toString(),
        'author': '作者',
        'author_id': '7',
      });
      expect(transport.posts, 1);

      transport.postResult = response(null, code: -403);
      await expectLater(
        client.sendText(sender, receiver, '确认过的另一条消息'),
        throwsA(isA<ApiFailure>().having((e) => e.businessCode, 'code', -403)),
      );
      expect(transport.gets, 1);
      expect(transport.posts, 2);
      expect(transport.fields['msg[dev_id]'], device);
    },
  );
  test(
    'an account change during key retrieval prevents sending the old message',
    () async {
      final session = _Session();
      final keys = Completer<ApiHttpResponse>();
      transport.pendingWbiKeys = keys.future;
      final api = BiliApiClient(
        transport: transport,
        cookieJar: cookies(),
        sessionProvider: session,
      );
      addTearDown(api.close);
      final pending = MessageClient(api).sendText('123', '456', '旧会话的消息');
      expect(transport.gets, 1);
      session.sessionEpoch++;
      keys.complete(response(wbiKeyData()));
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
    },
  );
  test(
    'send failures never retry and host-only cookies cannot leak to VC',
    () async {
      transport.postResult = response(null, status: 503);
      await expectLater(
        client.sendText('123', '456', 'hello'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 1);
      expect(transport.gets, 1);
      final scoped = MessageClient(
        BiliApiClient(
          transport: transport,
          cookieJar: cookies(domain: 'api.bilibili.com'),
        ),
      );
      await expectLater(
        scoped.sendText('123', '456', 'hello'),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.posts, 1);
      expect(transport.gets, 1);
    },
  );
  test('cancelled sends and invalid input never reach transport', () async {
    await expectLater(
      client.sendText(
        '123',
        '456',
        'hello',
        context: ApiRequestContext(cancellation: ApiCancellation()..cancel()),
      ),
      throwsA(isA<ApiFailure>()),
    );
    await expectLater(client.sendText('123', '456', ''), throwsArgumentError);
    await expectLater(
      client.sendText('123', '456', '啊' * 1001),
      throwsArgumentError,
    );
    expect(transport.posts, 0);
  });
  test('ack preserves sequence and is sent once', () async {
    await client.markRead('123', 1, '9007199254740993123');
    expect(transport.uri?.path, '/session_svr/v1/session_svr/update_ack');
    final fields = transport.uri!.queryParameters;
    expect(fields['ack_seqno'], '9007199254740993123');
    expect(fields['talker_id'], '123');
    expect(fields['session_type'], '1');
    expect(fields['csrf'], 'csrf-fixture');
    expect(fields['csrf_token'], fields['csrf']);
    expect(fields['w_rid'], isNotEmpty);
    expect(transport.gets, 2); // WBI key and one signed acknowledgement.
    expect(transport.posts, 0);
  });
  test('a lost signed ACK is never replayed', () async {
    transport.getResult = response(null, status: 503);
    await expectLater(
      client.markRead('123', 1, '77'),
      throwsA(isA<ApiFailure>()),
    );
    expect(transport.gets, 2);
    expect(transport.posts, 0);
  });
  test('switching accounts while acquiring WBI keys cancels the ACK', () async {
    final session = _Session();
    final api = BiliApiClient(
      transport: transport,
      cookieJar: cookies(),
      sessionProvider: session,
    );
    addTearDown(api.close);
    final keys = Completer<ApiHttpResponse>();
    transport.pendingWbiKeys = keys.future;
    final result = MessageClient(api).markRead('123', 1, '77');
    await Future<void>.delayed(Duration.zero);
    session.sessionEpoch++;
    keys.complete(response(wbiKeyData()));
    await expectLater(result, throwsA(isA<ApiFailure>()));
    expect(transport.gets, 1);
    expect(transport.posts, 0);
  });
  test('overview handles full level and unavailable next experience', () async {
    transport.provideWbiKeys = false;
    transport.handler = (uri) => uri.path.endsWith('/stat')
        ? {'following': 80, 'follower': 10, 'dynamic_count': 29}
        : {
            'isLogin': true,
            'mid': 123,
            'level_info': {
              'current_level': 6,
              'current_exp': 43362,
              'next_exp': '--',
            },
          };
    final data = await AccountClient(
      BiliApiClient(transport: transport),
    ).overview('123');
    expect(data.level, 6);
    expect(data.nextExperience, isNull);
    expect(data.dynamics, 29);
  });
}
