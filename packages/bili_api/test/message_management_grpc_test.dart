import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'support/grpc_fixture.dart';

const _service = '/bilibili.app.im.v1.im';
void main() {
  test(
    'unread maps notification keys and excludes duplicate and dustbin totals',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(path, '/bilibili.im.interface.v1.ImInterface/GetTotalUnread');
        expect(body.integer(1), 2);
        expect(body.integer(2), 1);
        final feed = ProtoWriter();
        for (final name in [
          'reply',
          'at',
          'like',
          'sys_msg',
          'chat',
          'unknown',
        ]) {
          feed.message(
            1,
            ProtoWriter()
              ..string(1, name)
              ..integer(2, 3),
          );
        }
        return ProtoWriter()
          ..message(
            1,
            ProtoWriter()
              ..integer(1, 1)
              ..integer(2, 2)
              ..integer(5, 50)
              ..integer(7, 4),
          )
          ..message(2, feed)
          ..integer(4, 100);
      });
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result, {
        for (final section in ApiInboxSection.values)
          section: section == ApiInboxSection.private ? 7 : 3,
      });
      expect(fixture.paths, hasLength(1));
    },
  );

  test('a rejected pin is not reported as success or replayed', () async {
    final fixture = GrpcFixture((path, body) {
      expect(body.message(1)?.message(1)?.integer(1), 9007199254740993123);
      return ProtoWriter()..integer(2, -403);
    });
    addTearDown(fixture.api.close);
    await expectLater(
      MessageManagementClient(
        fixture.api,
      ).setPinned('9007199254740993123', true),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.permission,
        ),
      ),
    );
    expect(fixture.paths, ['$_service/PinSession']);
  });

  test('pin, unpin and explicit clear target only a private ID', () async {
    final fixture = GrpcFixture((path, body) {
      final clear = path.endsWith('/ClearUnread');
      expect(body.has(clear ? 1 : 2), isFalse);
      final session = body.message(clear ? 2 : 1);
      expect(session?.message(1)?.integer(1), 456);
      return ProtoWriter();
    });
    addTearDown(fixture.api.close);
    final client = MessageManagementClient(fixture.api);
    await client.setPinned('456', true);
    await client.setPinned('456', false);
    await client.clearPrivateUnread('456');
    expect(fixture.paths, [
      '$_service/PinSession',
      '$_service/UnpinSession',
      '$_service/ClearUnread',
    ]);
  });

  test('keyword operations preserve Unicode and the server limits', () async {
    const word = '信件 +&%';
    final fixture = GrpcFixture((path, body) {
      if (path.endsWith('List')) {
        return ProtoWriter()
          ..message(1, ProtoWriter()..string(1, word))
          ..message(1, ProtoWriter()..string(1, word))
          ..integer(2, 300)
          ..integer(3, 25);
      }
      expect(body.string(1), word);
      return ProtoWriter();
    });
    addTearDown(fixture.api.close);
    final client = MessageCenterClient(fixture.api);
    final result = await client.blockedWords();
    expect(result.words, [word]);
    expect(result.limit, 300);
    expect(result.wordLength, 25);
    await client.addBlockedWord(word);
    await client.removeBlockedWord(word);
    expect(fixture.paths, [
      '$_service/KeywordBlockingList',
      '$_service/KeywordBlockingAdd',
      '$_service/KeywordBlockingDelete',
    ]);
  });
}
