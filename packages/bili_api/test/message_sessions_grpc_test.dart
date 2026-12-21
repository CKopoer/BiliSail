import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/clients/grpc_sessions.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'support/grpc_fixture.dart';

const _main = '/bilibili.app.im.v1.im/SessionMain';
const _secondary = '/bilibili.app.im.v1.im/SessionSecondary';
const _large = 9007199254740993123;

ProtoWriter _session(int type, int id) =>
    ProtoWriter()
      ..message(1, ProtoWriter()..message(type, ProtoWriter()..integer(1, id)));

// SessionMain assistant rows use a separate SessionId variant. Field 2 is
// the assistant kind, not the talker, even when no menu item is present.
ProtoWriter _assistant(int mid, int kind, String name) => ProtoWriter()
  ..message(
    1,
    ProtoWriter()..message(
      7,
      ProtoWriter()
        ..integer(1, mid)
        ..integer(2, kind),
    ),
  )
  ..message(2, ProtoWriter()..string(1, name))
  ..string(9, 'bilibili://im/chat/assistant/$mid');

ProtoWriter _offset(int key, int normal, int top) => ProtoWriter()
  ..integer(1, key)
  ..message(
    2,
    ProtoWriter()
      ..integer(1, normal)
      ..integer(2, top),
  );

ProtoWriter _page() => ProtoWriter()
  ..message(1, _offset(4, _large, -1))
  ..message(1, _offset(1, 0, _large - 1))
  ..integer(2, 1);

ProtoWriter _avatar(int kind) {
  final remote = ProtoWriter()..string(1, '//i0.hdslb.com/user.png');
  final src = ProtoWriter()..message(3, remote);
  final resource = ProtoWriter()..message(kind, ProtoWriter()..message(1, src));
  final layer = ProtoWriter()..message(5, resource);
  return ProtoWriter()..message(3, ProtoWriter()..message(2, layer));
}

void main() {
  test(
    'a read-all action belongs only to the page that advertised it',
    () async {
      final fixture = GrpcFixture(
        (path, body) => path == _main
            ? (ProtoWriter()..message(6, ProtoWriter()..integer(4, 1)))
            : (ProtoWriter()..message(
                4,
                ProtoWriter()..integer(4, body.integer(3) == 8 ? 1 : 2),
              )),
      );
      addTearDown(fixture.api.close);
      final home = await MessageClient(fixture.api).sessions();
      final center = MessageCenterClient(fixture.api);
      final customer = await center.foldedSessions(ApiSessionFolder.customer);
      final ai = await center.foldedSessions(ApiSessionFolder.ai);
      expect((home as ApiSessionPage).canReadAll, isTrue);
      expect((customer as ApiSessionPage).canReadAll, isTrue);
      expect((ai as ApiSessionPage).canReadAll, isFalse);
      expect(
        await center.assistantSessions(fanGroups: false),
        isNot(isA<ApiSessionPage>()),
      );
    },
  );

  final protocol = isA<ApiFailure>().having(
    (e) => e.category,
    'category',
    ApiFailureCategory.protocol,
  );
  test(
    'SessionMain maps direct and folder identities without a card request',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(body.message(2)?.has(1), isFalse);
        expect(body.has(3), isFalse);
        final user = _session(1, _large)
          ..message(
            2,
            ProtoWriter()
              ..string(1, '昵称')
              ..message(3, _avatar(2)),
          )
          ..message(
            3,
            ProtoWriter()
              ..integer(1, 2)
              ..integer(2, 17),
          )
          ..message(4, ProtoWriter()..string(1, '消息摘要'))
          ..integer(5, 1700000000123456)
          ..integer(6, 1)
          ..integer(7, _large - 1)
          ..integer(8, 1);
        return ProtoWriter()
          ..message(5, user)
          ..message(5, _session(3, 4)..message(3, ProtoWriter()..integer(1, 1)))
          ..message(5, _session(3, 5))
          ..message(5, _session(3, 3))
          ..message(5, _session(4, 8))
          ..message(5, _session(5, 12))
          ..message(5, _session(1, 844424930131966));
      });
      addTearDown(fixture.api.close);
      final page = await MessageClient(fixture.api).sessions();
      expect(fixture.paths, [_main]);
      expect(page.items, hasLength(7));
      final notice = page.items[4], shop = page.items[5];
      expect(notice.id, 'system');
      expect(
        shop.targetUrl.toString(),
        'https://message.bilibili.com/#/whisper/customer/shop12',
      );
      for (final item in [notice, shop]) {
        expect(item.userMid, isNull);
        expect(item.sessionType, isNull);
        expect(item.canClearSessionUnread, isFalse);
      }
      final user = page.items.first;
      expect(user.id, '1:$_large');
      expect(user.userMid, '$_large');
      expect(user.title, '昵称');
      expect(user.avatarUrl.toString(), 'https://i0.hdslb.com/user.png');
      expect(user.text, '消息摘要');
      expect(user.unread, 17);
      expect(user.time?.microsecondsSinceEpoch, 1700000000123456);
      expect(user.pinned && user.muted, isTrue);
      expect(user.system, isFalse);
      expect(user.lastSequence, isNull);
      expect(user.canClearSessionUnread, isTrue);
      final folders = page.items.skip(1).take(3);
      expect(folders.map((e) => e.folder), ApiSessionFolder.values.take(3));
      expect(folders.first.unread, 0);
      expect(folders.first.unreadDot, isTrue);
      for (final folder in folders) {
        expect(folder.userMid, isNull);
        expect(folder.sessionType, isNull);
        expect(folder.canClearSessionUnread, isFalse);
      }
      expect(page.items.last.system, isTrue);
      expect(page.hasMore, isFalse);
    },
  );

  test(
    'SessionMain keeps server assistant rows in place and merges menu duplicates by talker',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(path, _main);
        return ProtoWriter()
          ..message(
            5,
            _assistant(_large, 2, '创作助手')
              ..message(3, ProtoWriter()..integer(1, 1))
              ..message(4, ProtoWriter()..string(1, '创作提醒'))
              ..integer(5, 1700000000123456)
              ..integer(6, 1),
          )
          ..message(5, _session(1, 42))
          ..message(
            5,
            _assistant(202, 4, '社区中心')
              ..message(
                3,
                ProtoWriter()
                  ..integer(1, 2)
                  ..integer(2, 3),
              )
              ..integer(8, 1),
          )
          ..message(5, _assistant(303, 3, '其他助手'))
          ..message(
            6,
            ProtoWriter()
              ..string(1, '助手入口')
              ..string(3, 'bilibili://im/chat/assistant/$_large')
              ..integer(4, 4),
          );
      });
      addTearDown(fixture.api.close);
      final stats = <(int, int, int, int)>[];
      final page = await MessageClient(
        fixture.api,
        onSessionPage: (r, f, s, u) => stats.add((r, f, s, u)),
      ).sessions();
      expect(stats, [(4, 0, 0, 0)]);
      expect(page.items.map((e) => e.id), [
        '1:$_large',
        '1:42',
        '1:202',
        '1:303',
      ]);
      expect(page.items[1].system, isFalse);
      final menu = await MessageCenterClient(
        fixture.api,
      ).assistantSessions(fanGroups: false);
      for (final items in [page.items.where((e) => e.system), menu.items]) {
        expect(items.map((e) => e.title), ['创作助手', '社区中心', '其他助手']);
        expect(items.map((e) => e.userMid), ['$_large', '202', '303']);
        for (final e in items) {
          expect(e.sessionType, 1);
          expect(e.system, isTrue);
          expect(e.targetUrl, isNull);
          expect(e.canClearSessionUnread, isTrue);
          expect(e.lastSequence, isNull);
        }
        expect(items.first.text, '创作提醒');
        expect(items.first.time?.microsecondsSinceEpoch, 1700000000123456);
        expect(items.first.pinned && items.first.unreadDot, isTrue);
        expect(items.elementAt(1).unread, 3);
        expect(items.elementAt(1).muted, isTrue);
      }
      expect(fixture.paths, [_main, _main]);
    },
  );

  test(
    'assistant kind alone cannot identify a chat or a read receipt',
    () async {
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(
            5,
            ProtoWriter()
              ..message(
                1,
                ProtoWriter()..message(7, ProtoWriter()..integer(2, 4)),
              )
              ..message(3, ProtoWriter()..integer(1, 1)),
          )
          ..message(5, _session(1, 42)),
      );
      addTearDown(fixture.api.close);
      final page = await MessageClient(fixture.api).sessions();
      expect(page.items.single.id, '1:42');
      final menu = await MessageCenterClient(
        fixture.api,
      ).assistantSessions(fanGroups: false);
      expect(menu.items, isEmpty);
    },
  );

  test(
    'conflicting assistant and direct IDs do not select either talker',
    () async {
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(
            5,
            ProtoWriter()..message(
              1,
              ProtoWriter()
                ..message(1, ProtoWriter()..integer(1, 42))
                ..message(7, ProtoWriter()..integer(1, 202)),
            ),
          ),
      );
      addTearDown(fixture.api.close);
      await expectLater(
        MessageClient(fixture.api).sessions(),
        throwsA(protocol),
      );
    },
  );

  test(
    'skips link-only pages and stops on equivalent reordered map offsets',
    () async {
      final requests = <ProtoMessage>[];
      final fixture = GrpcFixture((path, body) {
        requests.add(body);
        if (requests.length == 1) {
          return ProtoWriter()
            ..message(1, _page())
            ..message(5, _session(4, 88));
        }
        final repeated = ProtoWriter()
          ..message(1, _offset(1, 0, _large - 1))
          ..message(1, _offset(4, _large, -1))
          ..integer(2, 1);
        return ProtoWriter()
          ..message(1, repeated)
          ..message(5, _session(1, 47));
      });
      addTearDown(fixture.api.close);
      final page = await MessageClient(fixture.api).sessions();
      expect(fixture.paths, [_main, _main]);
      final params = requests.last.message(2)!;
      expect(params.has(2), isFalse);
      final offsets = params.messages(1);
      expect(offsets.map((v) => v.integer(1)), [1, 4]);
      expect(offsets.first.message(2)?.integer(2), _large - 1);
      expect(offsets.last.message(2)?.integer(1), _large);
      expect(offsets.last.message(2)?.integer(2), -1);
      expect(page.items.single.id, '1:47');
      expect(page.hasMore, isFalse);
      expect(page.nextCursor, isNull);
    },
  );

  for (final (kind, pageType) in [
    (ApiSessionFolder.unfollowed, 2),
    (ApiSessionFolder.stranger, 3),
    (ApiSessionFolder.fanGroups, 5),
    (ApiSessionFolder.customer, 8),
    (ApiSessionFolder.ai, 7),
    (ApiSessionFolder.dustbin, 4),
  ]) {
    test(
      'SessionSecondary isolates $kind and preserves group identity',
      () async {
        final group = kind == ApiSessionFolder.fanGroups;
        final fixture = GrpcFixture((path, body) {
          expect(body.integer(3), pageType);
          final row = _session(group ? 2 : 1, 100)
            ..message(2, ProtoWriter()..message(3, _avatar(group ? 3 : 4)));
          return ProtoWriter()
            ..message(1, _page())
            ..message(3, row)
            ..message(3, _session(group ? 1 : 2, 20));
        });
        addTearDown(fixture.api.close);
        final center = MessageCenterClient(fixture.api);
        final page = group
            ? await center.assistantSessions(fanGroups: true)
            : await center.foldedSessions(kind);
        final item = page.items.single;
        expect(item.sessionType, group ? 2 : 1);
        expect(item.system, group);
        expect(item.avatarUrl?.path, '/user.png');
        expect(item.canClearSessionUnread, !group);
        expect(page.hasMore, isTrue);
        await expectLater(
          MessageClient(fixture.api).sessions(cursor: page.nextCursor),
          throwsA(protocol),
        );
        final repeated = await center.foldedSessions(
          kind,
          cursor: page.nextCursor,
        );
        expect(repeated.hasMore, isFalse);
        expect(fixture.paths, [_secondary, _secondary]);
      },
    );
  }

  test(
    'App folds, read-only shop links and menu-only assistant pages',
    () async {
      const creator = 'https://member.bilibili.com/platform/home';
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(5, _session(3, 6))
          ..message(5, _session(3, 7))
          ..message(5, _session(3, 9))
          ..message(5, _session(3, 10))
          ..message(
            5,
            _session(5, 42)..string(9, 'bilibili://im/chat/customer/3/42'),
          )
          ..message(
            5,
            _session(1, 844424930131957)
              ..string(9, creator)
              ..message(3, ProtoWriter()..integer(1, 1)),
          )
          ..message(
            6,
            ProtoWriter()
              ..string(1, '创作助手')
              ..string(3, creator)
              ..integer(4, 4),
          ),
      );
      addTearDown(fixture.api.close);
      final page = await MessageClient(fixture.api).sessions();
      expect(page.items.take(4).map((e) => e.folder), [
        ApiSessionFolder.dustbin,
        ApiSessionFolder.customer,
        ApiSessionFolder.ai,
        ApiSessionFolder.customer,
      ]);
      expect(page.items[4].targetUrl?.fragment, '/whisper/customer/shop42');
      expect(page.items[4].userMid, isNull);
      final assistants = await MessageCenterClient(
        fixture.api,
      ).assistantSessions(fanGroups: false);
      expect(assistants.items.first.unreadDot, isTrue);
      expect(assistants.items.first.targetUrl, isNull);
      expect(page.items.last.targetUrl, isNull);
      expect(assistants.items.last.targetUrl, Uri.parse(creator));
      expect(assistants.items.last.sessionType, isNull);
    },
  );

  test(
    'nested folders do not turn into users or point to themselves',
    () async {
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(3, _session(3, 4))
          ..message(3, _session(3, 5)),
      );
      addTearDown(fixture.api.close);
      final page = await MessageCenterClient(
        fixture.api,
      ).foldedSessions(ApiSessionFolder.unfollowed);
      expect(page.items.single.folder, ApiSessionFolder.stranger);
      expect(page.items.single.userMid, isNull);
      expect(page.items.single.canClearSessionUnread, isFalse);
    },
  );

  test(
    'UP assistant uses menu identities with no URL navigation or Web search',
    () async {
      ProtoWriter menu(String url, {int type = 4}) => ProtoWriter()
        ..string(1, '创作助手')
        ..string(2, 'http://i0.hdslb.com/icon.png')
        ..string(3, url)
        ..integer(4, type);
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(6, menu('bilibili://im/chat/123?from=test'))
          ..message(6, menu('bilibili://im/chat/234', type: 8))
          ..message(7, menu('bilibili://im/chat/123'))
          ..message(7, menu('bilibili://im/chat/$_large'))
          ..message(7, menu('bilibili://im/chat/invalid'))
          ..message(7, menu('bilibili://im/chat/customer/3/900123'))
          ..message(5, _session(1, 20))
          ..message(5, _session(1, 123))
          ..message(5, _session(1, 844424930131966)),
      );
      addTearDown(fixture.api.close);
      final page = await MessageCenterClient(
        fixture.api,
      ).assistantSessions(fanGroups: false);
      expect(page.items.map((e) => e.userMid), [
        '123',
        '$_large',
        '844424930131966',
      ]);
      expect(page.items.every((e) => e.system && e.sessionType == 1), isTrue);
      expect(page.items.first.avatarUrl?.scheme, 'https');
      final home = await MessageClient(fixture.api).sessions();
      expect(home.items.map((e) => e.system), [false, true, true]);
      expect(fixture.paths, [_main, _main]);
    },
  );

  test(
    'numeric Web pages stay on Web and App pages require App credentials',
    () async {
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(1, _page())
          ..message(5, _session(1, 44)),
      );
      addTearDown(fixture.api.close);
      expect(
        await grpcSessions(fixture.api, cursor: '1700000000000001'),
        isNull,
      );
      final page = await MessageClient(fixture.api).sessions();
      final web = BiliApiClient(transport: fixture);
      addTearDown(web.close);
      await expectLater(
        MessageClient(web).sessions(cursor: page.nextCursor),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.unavailable,
          ),
        ),
      );
      expect(fixture.paths, [_main]);
    },
  );

  test(
    'skipped unread rows are counted without exposing session identifiers',
    () async {
      final fixture = GrpcFixture(
        (path, body) => ProtoWriter()
          ..message(
            5,
            _session(4, 88)..message(3, ProtoWriter()..integer(1, 1)),
          )
          ..message(5, _session(3, 9))
          ..message(5, _session(1, 123)),
      );
      addTearDown(fixture.api.close);
      final stats = <(int, int, int, int)>[];
      final result = await MessageClient(
        fixture.api,
        onSessionPage: (rows, folds, skipped, unread) =>
            stats.add((rows, folds, skipped, unread)),
      ).sessions();
      expect(result.items, hasLength(2));
      expect(stats, [(3, 1, 1, 1)]);
    },
  );

  test('malformed private identity fails without switching protocol', () async {
    final fixture = GrpcFixture(
      (path, body) => ProtoWriter()..message(5, _session(1, 0)),
    );
    addTearDown(fixture.api.close);
    await expectLater(MessageClient(fixture.api).sessions(), throwsA(protocol));
    expect(fixture.paths, [_main]);
  });
}
