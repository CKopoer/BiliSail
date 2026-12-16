import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'message_client_test.dart' show Transport, cookies, response;
import 'support/grpc_fixture.dart';

const _gateway = '/bilibili.im.gateway.interface.v1.ImGatewayApi';
const _large = 9007199254740993123;

ProtoWriter _card(int kind, int id) {
  final body = ProtoWriter()
    ..message(1, ProtoWriter()..string(2, '互动'))
    ..message(1, ProtoWriter()..message(3, ProtoWriter()..string(1, '正文')));
  final common = ProtoWriter()
    ..integer(1, id)
    ..message(
      2,
      ProtoWriter()
        ..integer(1, _large)
        ..string(2, '用户甲'),
    )
    ..integer(6, 1)
    ..string(8, '封面')
    ..string(9, 'bilibili://video/123')
    ..message(11, ProtoWriter()..message(1, ProtoWriter()..message(3, body)));
  final detail = ProtoWriter()..message(1, common);
  if (kind == 1) {
    detail.message(
      2,
      ProtoWriter()
        ..integer(1, 123)
        ..integer(2, 456)
        ..integer(3, _large)
        ..string(5, '回复正文')
        ..string(7, '原文'),
    );
  } else {
    detail.integer(2, 1);
  }
  return ProtoWriter()
    ..integer(2, id)
    ..integer(3, 1700000000)
    ..message(4, ProtoWriter()..message(kind, detail));
}

void main() {
  test(
    'quick link IDs map to their own bubble tabs, including tab zero',
    () async {
      final tabs = <int>[];
      final fixture = GrpcFixture((path, body) {
        expect(path, '$_gateway/ClearBubbleMsg');
        expect(body.has(1), isTrue);
        tabs.add(body.integer(1));
        return ProtoWriter();
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      for (final shortcut in ApiMessageShortcut.values) {
        await client.acknowledgeShortcut(shortcut);
      }
      expect(tabs, [0, 1, 2, 3, 4, 5, 100, 101]);
    },
  );

  test(
    'received likes uses its App first page, cards and an isolated int64 cursor',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(path, '$_gateway/MsgFeedMsgList');
        expect(body.integer(2), 20);
        expect(body.integer(3), 101);
        if (body.message(1) case final cursor?) {
          expect(cursor.integer(2), _large);
          expect(cursor.integer(3), 1700000000);
          expect(cursor.integer(4), 300);
          return ProtoWriter()..message(1, ProtoWriter()..integer(1, 1));
        }
        return ProtoWriter()
          ..message(
            1,
            ProtoWriter()
              ..integer(2, _large)
              ..integer(3, 1700000000)
              ..integer(4, 300),
          )
          ..message(5, _card(4, 1))
          ..message(2, _card(4, 1))
          ..message(2, _card(5, 1))
          ..message(2, _card(6, 2));
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      final page = await client.notifications(
        ApiInboxSection.likes,
        useAppFeed: true,
      );
      expect(page.items.map((e) => e.title), [
        '用户甲赞了你',
        '用户甲投了币',
        '用户甲收藏了你的内容',
      ]);
      expect(page.items.first.text, '互动正文');
      expect(page.items.first.userMid, '$_large');
      expect(page.hasMore, isTrue);
      await expectLater(
        client.notifications(ApiInboxSection.replies, cursor: page.nextCursor),
        throwsArgumentError,
      );
      final second = await client.notifications(
        ApiInboxSection.likes,
        cursor: page.nextCursor,
      );
      expect(second.hasMore, isFalse);
      expect(fixture.paths, hasLength(2));
    },
  );

  test('App replies preserve the real reply target and parent', () async {
    final fixture = GrpcFixture((path, body) {
      expect(body.integer(3), 100);
      expect(body.has(1), isFalse);
      return ProtoWriter()..message(2, _card(1, 8));
    });
    addTearDown(fixture.api.close);
    final result = await MessageClient(
      fixture.api,
    ).notifications(ApiInboxSection.replies, useAppFeed: true);
    final entry = result.items.single;
    expect(entry.replyContext?.parentId, '$_large');
    expect(entry.replyContext?.rootId, '456');
    expect(entry.text, '回复正文');
    expect(entry.sourceText, '原文');
    expect(entry.targetUrl?.queryParameters['comment_secondary_id'], '$_large');
    expect(result.hasMore, isFalse);
  });

  test(
    'uncertain App list and bubble failures never replay or fall back to Web',
    () async {
      final fixture = GrpcFixture(
        (path, _) => throw const ApiFailure(ApiFailureCategory.timeout, 'feed'),
      );
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      await expectLater(
        client.notifications(ApiInboxSection.likes, useAppFeed: true),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        client.acknowledgeShortcut(ApiMessageShortcut.likes),
        throwsA(isA<ApiFailure>()),
      );
      expect(fixture.paths, [
        '$_gateway/MsgFeedMsgList',
        '$_gateway/ClearBubbleMsg',
      ]);
    },
  );

  for (final section in [
    ApiInboxSection.likes,
    ApiInboxSection.replies,
    ApiInboxSection.mentions,
  ]) {
    test('Web ${section.name} first page cannot be replayed', () async {
      final transport = Transport()..getResult = response(null, status: 503);
      final api = BiliApiClient(transport: transport, cookieJar: cookies());
      addTearDown(api.close);
      await expectLater(
        MessageClient(api).notifications(section),
        throwsA(isA<ApiFailure>()),
      );
      expect(transport.gets, 1);
    });
  }
}
