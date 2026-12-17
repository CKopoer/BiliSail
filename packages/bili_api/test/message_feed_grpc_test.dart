import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'message_client_test.dart' show Transport, cookies, response;
import 'support/grpc_fixture.dart';

void main() {
  const detailPath = '/bilibili.im.interface.v1.ImInterface/GetTotalUnread';
  test(
    'message page reads only four feed counts from one App request',
    () async {
      ProtoWriter count(String name, int value) => ProtoWriter()
        ..string(1, name)
        ..integer(2, value);
      final fixture = GrpcFixture((path, body) {
        expect(path, detailPath);
        expect(body.integer(1), 2);
        expect(body.integer(2), 1);
        return ProtoWriter()
          ..message(1, ProtoWriter()..integer(1, 200))
          ..message(
            2,
            ProtoWriter()
              ..message(1, count('reply', 1))
              ..message(1, count('at', 2))
              ..message(1, count('like', 3))
              ..message(1, count('sys_msg', 4))
              ..message(1, count('chat', 8))
              ..message(1, count('fans', 16))
              ..message(1, count('unknown', 32)),
          )
          ..integer(4, 500)
          ..integer(5, 600);
      });
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).inboxUnread();
      expect(result.sections.map((k, b) => MapEntry(k, b.count)), {
        ApiInboxSection.replies: 1,
        ApiInboxSection.mentions: 2,
        ApiInboxSection.likes: 3,
        ApiInboxSection.system: 4,
      });
      expect(fixture.paths, [detailPath]);
    },
  );

  test('a bad App feed is never replayed or switched to Web', () async {
    final fixture = GrpcFixture((path, body) => ProtoWriter()..integer(2, 2));
    addTearDown(fixture.api.close);
    await expectLater(
      MessageClient(fixture.api).inboxUnread(),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.protocol,
        ),
      ),
    );
    expect(fixture.paths, [detailPath]);
  });

  test(
    'an App account uses Web for the home total and opening feeds',
    () async {
      final transport = Transport()
        ..handler = (uri) => switch (uri.path) {
          '/session_svr/v1/session_svr/single_unread' => {'custom_unread': 1},
          '/x/msgfeed/unread' => {'like': 2, 'chat': 20},
          '/x/msgfeed/like' => {
            'total': {
              'items': [],
              'cursor': {'is_end': true, 'id': 0, 'time': 0},
            },
          },
          _ => fail('unexpected request'),
        };
      final fixture = GrpcFixture((path, body) => fail('unexpected RPC'));
      final api = BiliApiClient(
        transport: transport,
        cookieJar: cookies(),
        grpcTransport: fixture,
        grpcIdentity: () => ApiGrpcIdentity(
          mid: '42',
          accessToken: 'test',
          buvid: 'XY1234567890123456',
          expiresAt: DateTime(2099),
        ),
      );
      addTearDown(api.close);
      final client = MessageClient(api);
      expect((await client.unread()).total.count, 3);
      expect(
        (await client.notifications(ApiInboxSection.likes)).items,
        isEmpty,
      );
      expect(transport.gets, 3);
      expect(fixture.paths, isEmpty);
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
