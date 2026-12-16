import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'support/grpc_fixture.dart';

const _service = '/bilibili.app.im.v1.im';
void main() {
  ProtoWriter badge(int style, int count) => ProtoWriter()
    ..integer(1, style)
    ..integer(2, count);
  ProtoWriter shortcut(int kind, int count, {int style = 2}) => ProtoWriter()
    ..integer(1, kind)
    ..message(2, badge(style, count));

  test(
    'one official total, migrated shortcuts and the private remainder',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(body.has(1) || body.has(2), isFalse);
        if (path == '$_service/GetTotalUnread') {
          return ProtoWriter()
            ..message(1, badge(2, 12))
            ..integer(4, 999);
        }
        expect(path, '$_service/GetQuickLinkUnread');
        return ProtoWriter()
          ..message(1, shortcut(1, 50))
          ..message(1, shortcut(101, 3))
          ..message(1, shortcut(100, 2))
          ..message(1, shortcut(2, 65))
          ..message(1, shortcut(3, 1))
          ..message(1, shortcut(4, 66, style: 1))
          ..message(1, shortcut(5, 2))
          ..message(1, shortcut(6, 1))
          ..message(1, shortcut(99, 99));
      });
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.total.count, 12);
      expect(result.fans.count, 1);
      expect(result.huaHuo.count, 2);
      expect(result.sections.map((k, b) => MapEntry(k, b.count)), {
        ApiInboxSection.private: 3,
        ApiInboxSection.mentions: 1,
        ApiInboxSection.replies: 2,
        ApiInboxSection.likes: 3,
        ApiInboxSection.system: 0,
      });
      expect(result.sections[ApiInboxSection.system]?.dot, isTrue);
      expect(
        fixture.paths,
        unorderedEquals([
          '$_service/GetQuickLinkUnread',
          '$_service/GetTotalUnread',
        ]),
      );
    },
  );

  for (final style in [0, 1, 2]) {
    test('total style $style wins over stale shortcut counts', () async {
      final fixture = GrpcFixture(
        (path, body) => path.endsWith('/GetTotalUnread')
            ? (ProtoWriter()..message(1, badge(style, 1)))
            : (ProtoWriter()..message(1, shortcut(2, 5))),
      );
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.total.count, style == 2 ? 1 : 0);
      expect(result.total.dot, style == 1);
      expect(result.sections[ApiInboxSection.private]?.count, 0);
      expect(result.sections[ApiInboxSection.replies]?.dot, style != 0);
      expect(result.sections[ApiInboxSection.replies]?.count, 0);
    });
  }

  test(
    'dot with no quick links lands on private without inventing a count',
    () async {
      final fixture = GrpcFixture(
        (path, body) => path.endsWith('/GetTotalUnread')
            ? (ProtoWriter()..message(1, badge(1, 99)))
            : ProtoWriter(),
      );
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.sections[ApiInboxSection.private]?.dot, isTrue);
      expect(result.total.count, 0);
    },
  );

  for (final category in [
    ApiFailureCategory.network,
    ApiFailureCategory.cancelled,
    ApiFailureCategory.authentication,
  ]) {
    test(
      'shortcut failure $category preserves only confirmed, current totals',
      () async {
        final fixture = GrpcFixture((path, body) {
          if (path.endsWith('/GetTotalUnread')) {
            return ProtoWriter()..message(1, badge(2, 6));
          }
          throw ApiFailure(category, 'message_quick_unread');
        });
        addTearDown(fixture.api.close);
        final request = MessageClient(fixture.api).unread();
        if (category == ApiFailureCategory.network) {
          final result = await request;
          expect(result.total.count, 6);
          expect(result.sections, isEmpty);
        } else {
          await expectLater(
            request,
            throwsA(
              isA<ApiFailure>().having((e) => e.category, 'category', category),
            ),
          );
        }
        expect(fixture.paths, hasLength(2));
      },
    );
  }

  test(
    'malformed unread item fails without retrying or switching to Web',
    () async {
      final fixture = GrpcFixture(
        (path, body) => path.endsWith('/GetTotalUnread')
            ? ProtoWriter()
            : (ProtoWriter()..integer(1, 2)),
      );
      addTearDown(fixture.api.close);
      await expectLater(
        MessageClient(fixture.api).unread(),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.protocol,
          ),
        ),
      );
      expect(fixture.paths, hasLength(2));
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
