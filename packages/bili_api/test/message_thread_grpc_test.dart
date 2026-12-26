import 'dart:convert';

import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/grpc/proto.dart';
import 'package:test/test.dart';

import 'message_client_test.dart' show Transport, cookies;
import 'support/grpc_fixture.dart';

const _im = '/bilibili.im.interface.v1.ImInterface';
const _talker = 9007199254740993123;
const _seq = 9007199254740993001;

ProtoWriter _row(
  int sequence,
  int type,
  Map<String, Object> content, {
  int sender = _talker,
}) => ProtoWriter()
  ..integer(1, sender)
  ..integer(5, type)
  ..string(6, jsonEncode(content))
  ..integer(7, sequence)
  ..integer(8, 1700000000);

void main() {
  group('SyncFetchSessionMsgs', () {
    test(
      'only a notice with the chat hint source is exempt from ACK',
      () async {
        final fixture = GrpcFixture(
          (path, body) => ProtoWriter()
            ..message(1, _row(_seq, 18, {'content': '提示'})..integer(15, 18))
            ..message(1, _row(_seq - 1, 18, {'content': '消息'})..integer(15, 1)),
        );
        addTearDown(fixture.api.close);
        final page = await MessageClient(fixture.api).thread('$_talker', 1);
        expect(
          page.items.singleWhere((row) => row.isChatHint).sequence,
          '$_seq',
        );
      },
    );
    test('uses exact older-page bounds and preserves rich messages', () async {
      final requests = <ProtoMessage>[];
      final fixture = GrpcFixture((path, body) {
        requests.add(body);
        // msg_key = 2^64 - 1, distinct from the signed pagination sequence.
        final text = _row(_seq, 1, {'content': '你好[笑]'});
        return ProtoWriter()
          ..message(
            1,
            _row(_seq + 2, 7, {
              'source': 6,
              'id': '123',
              'headline': '文章',
            }, sender: 42),
          )
          ..message(1, _row(_seq + 1, 1, {'content': '已撤回原文'})..integer(12, 1))
          ..bytes(1, [...text.takeBytes(), 0x58, ...List.filled(9, 0xff), 1])
          ..integer(2, 1)
          ..message(
            5,
            ProtoWriter()
              ..string(1, '[笑]')
              ..string(2, '//i0.hdslb.com/still.png')
              ..string(4, '//i0.hdslb.com/motion.gif'),
          );
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      final page = await client.thread('$_talker', 1);
      expect(page.items.first.messageKey, '-1');
      expect(page.items.last.messageKey, isNull);
      expect(page.hasMore, isTrue);
      expect(page.nextCursor, '$_seq');
      expect(page.items.map((m) => m.sequence), [
        '$_seq',
        '${_seq + 1}',
        '${_seq + 2}',
      ]);
      final text = page.items.first;
      expect(text.id, '$_seq');
      expect(text.senderMid, '$_talker');
      expect(text.text, '你好[笑]');
      expect(text.emotes['[笑]']?.path, '/motion.gif');
      expect(text.time?.millisecondsSinceEpoch, 1700000000000);
      expect(page.items[1].text, '消息已撤回');
      expect(page.items.last.senderMid, '42');
      expect(page.items.last.title, '文章');
      expect(page.items.last.targetUrl?.path, '/read/cv123');
      final repeated = await client.thread(
        '$_talker',
        1,
        cursor: page.nextCursor,
      );
      expect(repeated.hasMore, isFalse);
      expect(fixture.paths, List.filled(2, '$_im/SyncFetchSessionMsgs'));
      expect(requests.first.integer(1), _talker);
      expect(requests.first.integer(2), 1);
      expect(requests.first.has(3), isFalse);
      expect(requests.first.has(4), isFalse);
      expect(requests.first.integer(5), 20);
      expect(requests.first.string(7), '1');
      expect(requests.last.integer(3), _seq);
      expect(requests.last.has(4), isTrue);
      expect(requests.last.integer(4), 0);
    });

    test('unknown types and broken JSON do not hide adjacent images', () async {
      final fixture = GrpcFixture((path, body) {
        final broken = ProtoWriter()
          ..integer(1, _talker)
          ..integer(5, 1)
          ..string(6, '{broken')
          ..integer(7, 2);
        return ProtoWriter()
          ..message(1, _row(3, 99, {'opaque': 'value'}))
          ..message(1, broken)
          ..message(
            1,
            _row(1, 2, {
              'url': '//i0.hdslb.com/test.jpg',
              'width': 160,
              'height': 80,
            }),
          );
      });
      addTearDown(fixture.api.close);
      final page = await MessageClient(fixture.api).thread('$_talker', 1);
      expect(page.hasMore, isFalse);
      expect(page.items.map((item) => item.kind), [
        ApiMessageContentKind.image,
        ApiMessageContentKind.unsupported,
        ApiMessageContentKind.unsupported,
      ]);
      expect(page.items.first.imageUrl?.scheme, 'https');
      expect(page.items.first.imageAspectRatio, 2);
      expect(page.items.last.text, contains('99'));
    });

    test(
      'accepts empty group history and rejects malformed nested rows',
      () async {
        var empty = true;
        final fixture = GrpcFixture((path, body) {
          expect(body.integer(2), 2);
          if (empty) return ProtoWriter();
          return ProtoWriter()..bytes(1, [0x80]);
        });
        addTearDown(fixture.api.close);
        final client = MessageClient(fixture.api);
        final page = await client.thread('123', 2);
        expect(page.items, isEmpty);
        expect(page.hasMore, isFalse);
        empty = false;
        await expectLater(
          client.thread('123', 2),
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
  });

  group('SendMsg', () {
    test('recall and video card each send one authenticated RPC', () async {
      final rows = <ProtoMessage>[];
      final fixture = GrpcFixture((path, body) {
        rows.add(body.message(1)!);
        return ProtoWriter();
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      await client.recall('42', '$_talker', '-9007199254740993125');
      await client.shareDynamic(
        '42',
        '$_talker',
        id: '77',
        title: 'video',
        author: 'up',
        authorId: '12',
        source: 5,
      );
      expect(fixture.paths, ['$_im/SendMsg', '$_im/SendMsg']);
      expect(rows.first.integer(3), _talker);
      expect(rows.first.integer(5), 5);
      expect(rows.first.string(6), '-9007199254740993125');
      expect(rows.last.integer(5), 7);
      expect(jsonDecode(rows.last.string(6))['source'], 5);
    });
    test('invalid or cancelled sends never leave the client', () async {
      final fixture = GrpcFixture((path, body) => ProtoWriter());
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      await expectLater(
        client.sendText('41', '123', 'test'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.authentication,
          ),
        ),
      );
      await expectLater(
        client.sendText('42', '9223372036854775808', 'test'),
        throwsA(isA<ApiFailure>()),
      );
      await expectLater(
        client.sendText(
          '42',
          '123',
          'test',
          context: ApiRequestContext(cancellation: ApiCancellation()..cancel()),
        ),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.cancelled,
          ),
        ),
      );
      expect(fixture.paths, isEmpty);
    });

    test('expired App credentials select Web before any RPC', () async {
      final grpc = GrpcFixture((path, body) => ProtoWriter());
      final web = Transport()..handler = (_) => {'messages': []};
      final api = BiliApiClient(
        transport: web,
        cookieJar: cookies(),
        grpcTransport: grpc,
        grpcIdentity: () => ApiGrpcIdentity(
          mid: '42',
          accessToken: 'test',
          buvid: 'XY1234567890123456',
          expiresAt: DateTime.utc(2000),
        ),
      );
      addTearDown(api.close);
      final client = MessageClient(api);
      await client.thread('123', 1);
      expect(web.uri?.path, '/svr_sync/v1/svr_sync/fetch_session_msgs');
      await client.sendText('42', '123', 'test');
      expect(web.uri?.path, '/web_im/v1/web_im/send_msg');
      expect(web.posts, 1);
      expect(grpc.paths, isEmpty);
    });

    test('sends text, uploaded pictures and share cards once each', () async {
      final requests = <ProtoMessage>[];
      final fixture = GrpcFixture((path, body) {
        requests.add(body);
        return ProtoWriter()..integer(1, _seq);
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      final image = Uri.https('i0.hdslb.com', '/picture.jpg');
      const text = '中文 &+% [笑]';
      await client.sendText('42', '$_talker', text);
      await client.sendImage(
        '42',
        '$_talker',
        ApiCommentPicture(image, 120, 80, 10.5),
        mimeType: 'image/jpeg',
      );
      await client.shareDynamic(
        '42',
        '$_talker',
        id: '$_seq',
        title: '专栏',
        author: '作者',
        authorId: '7',
        source: 6,
        thumbnail: image,
      );
      expect(fixture.paths, List.filled(3, '$_im/SendMsg'));
      final messages = <ProtoMessage>[];
      for (final request in requests) {
        expect(request.string(5), fixture.api.messageDeviceId);
        expect(request.has(2), isFalse);
        expect(request.has(3), isFalse);
        final message = request.message(1)!;
        expect(message.integer(1), 42);
        expect(message.integer(2), 1);
        expect(message.integer(3), _talker);
        expect(message.integer(8), isPositive);
        expect(message.integer(12), 0);
        expect(message.integer(16), 1);
        messages.add(message);
      }
      expect(messages.map((m) => m.integer(5)), [1, 2, 7]);
      expect(jsonDecode(messages[0].string(6)), {'content': text});
      expect(jsonDecode(messages[1].string(6)), {
        'url': image.toString(),
        'width': 120,
        'height': 80,
        'imageType': 'jpg',
        'original': 1,
        'size': 10.5,
      });
      expect(jsonDecode(messages[2].string(6)), {
        'id': '$_seq',
        'title': '- 哔哩哔哩专栏',
        'headline': '专栏',
        'source': 6,
        'author': '作者',
        'author_id': '7',
        'thumb': image.toString(),
      });
    });

    test('uncertain sends propagate the error without replay', () async {
      final fixture = GrpcFixture((path, body) {
        throw const ApiFailure(ApiFailureCategory.timeout, 'message_send');
      });
      addTearDown(fixture.api.close);
      final client = MessageClient(fixture.api);
      await expectLater(
        client.sendText('42', '123', 'test'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.timeout,
          ),
        ),
      );
      expect(fixture.paths, ['$_im/SendMsg']);
    });
  });
}
