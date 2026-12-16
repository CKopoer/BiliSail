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

  const detailPath = '/bilibili.im.interface.v1.ImInterface/GetTotalUnread';
  const quickPath = '$_service/GetQuickLinkUnread';

  test(
    'avatar combines native session counters and one badge per supported tab',
    () async {
      final fixture = GrpcFixture((path, body) {
        if (path == detailPath) {
          expect(body.integer(1), 2);
          expect(body.integer(2), 1);
          final sessions = ProtoWriter()
            ..integer(1, 2)
            ..integer(2, 1);
          for (final field in [3, 4, 5, 6, 7, 8, 9, 10, 12, 99]) {
            sessions.integer(field, 70);
          }
          return ProtoWriter()
            ..message(1, sessions)
            ..message(
              2,
              ProtoWriter()..message(
                1,
                ProtoWriter()
                  ..string(1, 'chat')
                  ..integer(2, 777),
              ),
            )
            ..integer(4, 999)
            ..integer(5, 800)
            ..message(6, badge(2, 500));
        }
        expect(path, quickPath);
        expect(body.has(1) || body.has(2), isFalse);
        return ProtoWriter()
          ..message(1, shortcut(1, 50))
          ..message(1, shortcut(101, 3))
          ..message(1, shortcut(100, 2))
          ..message(1, shortcut(2, 65))
          ..message(1, shortcut(3, 1))
          ..message(1, shortcut(4, 4))
          ..message(1, shortcut(5, 2))
          ..message(1, shortcut(6, 1))
          ..message(1, shortcut(99, 99));
      });
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.total.count, 13);
      expect(result.total.dot, isFalse);
      expect(result.pendingBreakdown, isFalse);
      expect(result.shortcuts, {
        ApiMessageShortcut.likes,
        ApiMessageShortcut.replies,
        ApiMessageShortcut.system,
        ApiMessageShortcut.mentions,
        ApiMessageShortcut.fans,
        ApiMessageShortcut.huaHuo,
      });
      expect(result.fans.count, 1);
      expect(result.huaHuo.count, 2);
      expect(result.sections.map((k, b) => MapEntry(k, b.count)), {
        ApiInboxSection.private: 3,
        ApiInboxSection.mentions: 1,
        ApiInboxSection.replies: 2,
        ApiInboxSection.likes: 3,
        ApiInboxSection.system: 4,
      });
      expect(fixture.paths, unorderedEquals([detailPath, quickPath]));
    },
  );

  test(
    'web-only, auxiliary, unknown and aggregate reminders cannot become private or light the avatar',
    () async {
      final fixture = GrpcFixture((path, body) {
        if (path == detailPath) {
          return ProtoWriter()
            ..message(
              1,
              ProtoWriter()
                ..integer(1, -1)
                ..integer(3, 2)
                ..integer(6, 3)
                ..integer(7, 4)
                ..integer(9, 5),
            )
            ..integer(4, 200)
            ..message(6, badge(1, 99));
        }
        return ProtoWriter()
          ..message(1, shortcut(5, 9, style: 1))
          ..message(1, shortcut(6, 7))
          ..message(1, shortcut(77, 100))
          ..message(
            1,
            ProtoWriter()
              ..integer(1, 88)
              ..integer(2, 5),
          );
      });
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.total.count, 0);
      expect(result.total.dot, isFalse);
      expect(result.sections[ApiInboxSection.private]?.count, 0);
      expect(result.sections[ApiInboxSection.private]?.dot, isFalse);
      expect(result.fans.count, 7);
      expect(result.huaHuo.dot, isTrue);
      expect(result.pendingBreakdown, isFalse);
    },
  );

  for (final style in [0, 1, 2]) {
    test('legacy tab style $style is independent of the aggregate', () async {
      final fixture = GrpcFixture(
        (path, body) => path == detailPath
            ? ProtoWriter()
            : (ProtoWriter()..message(1, shortcut(2, 5, style: style))),
      );
      addTearDown(fixture.api.close);
      final result = await MessageClient(fixture.api).unread();
      expect(result.total.count, style == 2 ? 5 : 0);
      expect(result.total.dot, style == 1);
      expect(result.sections[ApiInboxSection.replies]?.dot, style == 1);
      expect(result.shortcuts, {ApiMessageShortcut.legacyReplies});
    });
  }

  for (final failedPath in [detailPath, quickPath]) {
    test(
      'only confirmed categories survive a temporary failure on $failedPath',
      () async {
        final fixture = GrpcFixture((path, body) {
          if (path == failedPath) {
            throw const ApiFailure(
              ApiFailureCategory.network,
              'message_unread',
            );
          }
          return path == detailPath
              ? (ProtoWriter()
                  ..message(1, ProtoWriter()..integer(1, 3))
                  ..integer(4, 56))
              : (ProtoWriter()..message(1, shortcut(3, 2)));
        });
        addTearDown(fixture.api.close);
        final result = await MessageClient(fixture.api).unread();
        expect(result.pendingBreakdown, isTrue);
        expect(result.total.count, failedPath == detailPath ? 2 : 3);
        expect(
          result.sections.containsKey(ApiInboxSection.private),
          failedPath != detailPath,
        );
        expect(fixture.paths, hasLength(2));
      },
    );
  }

  for (final category in [
    ApiFailureCategory.network,
    ApiFailureCategory.cancelled,
    ApiFailureCategory.authentication,
  ]) {
    test(
      'unavailable or invalid unread snapshot propagates $category',
      () async {
        final fixture = GrpcFixture((path, body) {
          if (path == detailPath && category != ApiFailureCategory.network) {
            return ProtoWriter()..message(1, ProtoWriter()..integer(1, 3));
          }
          throw ApiFailure(category, 'message_unread');
        });
        addTearDown(fixture.api.close);
        await expectLater(
          MessageClient(fixture.api).unread(),
          throwsA(
            isA<ApiFailure>().having((e) => e.category, 'category', category),
          ),
        );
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
