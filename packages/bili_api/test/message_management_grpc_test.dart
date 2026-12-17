import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'support/grpc_fixture.dart';

const _service = '/bilibili.app.im.v1.im';
void main() {
  test(
    'an explicit read-all uses the advertised page type, never a session ID',
    () async {
      final pages = <int>[];
      final fixture = GrpcFixture((path, body) {
        expect(path, '$_service/ClearUnread');
        expect(body.has(2), isFalse);
        pages.add(body.integer(1));
        return ProtoWriter();
      });
      addTearDown(fixture.api.close);
      final client = MessageManagementClient(fixture.api);
      for (final page in [null, ...ApiSessionFolder.values]) {
        await client.clearPageUnread(page);
      }
      expect(pages, [1, 2, 3, 5, 8, 7, 4]);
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

  test('pin and unpin target only a private ID', () async {
    final fixture = GrpcFixture((path, body) {
      expect(body.has(2), isFalse);
      expect(body.message(1)?.message(1)?.integer(1), 456);
      return ProtoWriter();
    });
    addTearDown(fixture.api.close);
    final client = MessageManagementClient(fixture.api);
    await client.setPinned('456', true);
    await client.setPinned('456', false);
    expect(fixture.paths, ['$_service/PinSession', '$_service/UnpinSession']);
  });

  test(
    'manual read uses SessionDetail ack_seqno, preserving 64-bit values',
    () async {
      final fixture = GrpcFixture((path, body) {
        expect(path, '/bilibili.im.interface.v1.ImInterface/SessionDetail');
        expect(body.integer(1), 456);
        expect(body.integer(2), 1);
        expect(body.has(3), isFalse);
        return ProtoWriter()
          ..integer(1, 456)
          ..integer(2, 1)
          ..integer(9, 9007199254740993123)
          ..integer(17, 9007199254740993222);
      });
      addTearDown(fixture.api.close);
      expect(
        await MessageClient(fixture.api).sessionAckSequence('456'),
        '9007199254740993123',
      );
    },
  );

  test(
    'manual read rejects an unrelated or malformed session detail',
    () async {
      for (final response in [
        ProtoWriter()
          ..integer(1, 457)
          ..integer(2, 1),
        ProtoWriter()
          ..integer(1, 456)
          ..integer(2, 2),
        ProtoWriter()
          ..integer(1, 456)
          ..integer(2, 1)
          ..integer(9, -1),
        ProtoWriter()
          ..integer(1, 456)
          ..integer(2, 1)
          ..string(9, '3'),
      ]) {
        final fixture = GrpcFixture((path, body) => response);
        addTearDown(fixture.api.close);
        await expectLater(
          MessageClient(fixture.api).sessionAckSequence('456'),
          throwsA(
            isA<ApiFailure>().having(
              (e) => e.category,
              'category',
              ApiFailureCategory.protocol,
            ),
          ),
        );
      }
    },
  );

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
