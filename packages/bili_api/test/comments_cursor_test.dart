import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

Map<String, Object?> comment(
  String id, {
  int state = 0,
  bool invisible = false,
}) => {
  'rpid_str': id,
  'member': {'uname': 'fixture'},
  'content': {'message': 'fixture'},
  'state': state,
  'invisible': invisible,
};

void main() {
  test('an empty selected WBI page keeps the visibility condition', () async {
    const prompt = '评论被up主精选后，对所有人可见';
    final transport = _Transport()
      ..data = {
        'cursor': {'is_end': true},
        'replies': null,
        'config': {'read_only': false},
        'control': {
          'web_selection': true,
          'input_disable': false,
          'root_input_text': prompt,
          'child_input_text': ' $prompt ',
          'show_type': 2,
          'answer_guide_text': '需要升级成为lv2会员后才可以评论',
        },
      };
    final api = BiliApiClient(transport: transport);
    addTearDown(api.close);
    final page = await api.getVideoCommentsByCursor('117002609891274');
    expect(page.items, isEmpty);
    expect(page.totalCount, isNull);
    expect(page.hasMore, isFalse);
    expect(page.control.webSelection, isTrue);
    expect(page.control.inputDisabled, isFalse);
    expect(page.control.readOnly, isFalse);
    expect(page.control.rootInputText, prompt);
    expect(page.control.childInputText, prompt);
  });

  test(
    'subject restrictions survive numbered and reversed reply pages',
    () async {
      final transport = _Transport()
        ..data = {
          'page': {'count': 0, 'size': 0},
          'config': {'read_only': true},
          'control': {
            'input_disable': true,
            'root_input_text': '当前评论区不可新增评论',
            'child_input_text': '当前评论区不可回复',
          },
        };
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      final empty = await api.getVideoComments('42');
      expect(empty.control.readOnly, isTrue);
      expect(empty.control.rootInputText, '当前评论区不可新增评论');
      transport.data.addAll({
        'page': {'count': 1, 'size': 20},
        'replies': [comment('12')],
      });
      final replies = await api.getVideoRepliesByCursor(
        '42',
        '10',
        sort: ApiCommentSort.latest,
        replyCount: 1,
      );
      expect(replies.items.single.id, '12');
      expect(replies.control.inputDisabled, isTrue);
      expect(replies.control.childInputText, '当前评论区不可回复');
    },
  );

  test(
    'malformed controls and display mode do not restrict comments',
    () async {
      final transport = _Transport()
        ..data = {
          'cursor': {'is_end': true},
          'config': {'read_only': 'true'},
          'control': {
            'input_disable': 1,
            'web_selection': 'false',
            'show_type': 2,
            'root_input_text': '  ',
            'child_input_text': 123,
          },
        };
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      final access = (await api.getVideoCommentsByCursor('42')).control;
      expect(access.readOnly, isFalse);
      expect(access.inputDisabled, isFalse);
      expect(access.webSelection, isFalse);
      expect(access.rootInputText, isNull);
      expect(access.childInputText, isNull);
    },
  );

  test('hot replies follow the thread ranking and opaque cursor', () async {
    final transport = _Transport();
    final api = BiliApiClient(transport: transport);
    addTearDown(api.close);
    const oid = '9007199254740993';
    const rootId = '9007199254740995';
    final root = {
      'oid_str': oid,
      'type': 17,
      'rpid_str': rootId,
      'rcount': 42,
      'replies': [
        {...comment('12'), 'mid': 123, 'like': 1},
        {...comment('11'), 'like': 10},
        comment('12'),
      ],
    };
    transport.data = {
      'root': root,
      'upper': {'mid': 123},
      'top_replies': [comment('99')],
      'cursor': {
        'is_end': false,
        'pagination_reply': {'next_offset': transport.nextOffset},
      },
    };
    Future<ApiCommentPage> load([String? cursor]) =>
        api.getVideoRepliesByCursor(
          oid,
          rootId,
          commentType: 17,
          sort: ApiCommentSort.hot,
          replyCount: 40,
          cursor: cursor,
        );
    final first = await load();
    expect(transport.requests.single.path, '/x/v2/reply/detail');
    expect(transport.requests.single.queryParameters, {
      'oid': oid,
      'type': '17',
      'root': rootId,
      'mode': '3',
      'ps': '20',
      'pagination_str': '{"offset":""}',
    });
    expect(first.items.map((entry) => entry.id), ['12', '11']);
    expect(first.items.first.isUpAuthor, isTrue);
    expect(first.totalCount, 42);
    expect(first.nextCursor, transport.nextOffset);
    transport.data['cursor'] = {'is_end': true};
    final end = await load(first.nextCursor);
    expect(
      jsonDecode(transport.requests.last.queryParameters['pagination_str']!),
      {'offset': transport.nextOffset},
    );
    expect(end.hasMore, isFalse);
    expect(end.nextCursor, isNull);
    for (final key in ['rpid_str', 'oid_str', 'type']) {
      transport.data['root'] = {...root, key: 123};
      await expectLater(load(), throwsA(isA<ApiFailure>()));
    }
  });

  test(
    'latest replies start at the tail and page towards older replies',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      Future<ApiCommentPage> load([String? cursor]) =>
          api.getVideoRepliesByCursor(
            '42',
            '10',
            sort: ApiCommentSort.latest,
            replyCount: 42,
            cursor: cursor,
          );
      for (var page = 3; page > 0; --page) {
        transport.data = {
          'page': {'size': 20, 'count': 42},
          'replies': [comment('${page}1'), comment('${page}2')],
        };
        final result = await load(page == 3 ? null : '$page');
        expect(transport.requests.last.path, '/x/v2/reply/reply');
        expect(transport.requests.last.queryParameters['pn'], '$page');
        expect(result.items.map((entry) => entry.id), ['${page}2', '${page}1']);
        expect(result.hasMore, page > 1);
        expect(result.nextCursor, page > 1 ? '${page - 1}' : null);
      }
      await expectLater(load('hot-offset'), throwsArgumentError);
      expect(transport.requests, hasLength(3));
    },
  );

  test('latest corrects a stale reply count without scanning pages', () async {
    for (final count in [0, 600]) {
      final transport = _Transport()
        ..data = {
          'page': {'size': 20, 'count': 560},
          'replies': [comment('10')],
        };
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      final page = await api.getVideoRepliesByCursor(
        '42',
        '10',
        sort: ApiCommentSort.latest,
        replyCount: count,
      );
      expect(transport.requests.map((u) => u.queryParameters['pn']), [
        count == 0 ? '1' : '30',
        '28',
      ]);
      expect(page.nextCursor, '27');
    }
  });

  test(
    'WBI comments keep restricted entries, pinned IDs and opaque cursors',
    () async {
      final transport = _Transport();
      final api = BiliApiClient(transport: transport);
      addTearDown(api.close);
      final first = await api.getVideoCommentsByCursor('9007199254740993');
      final request = transport.requests.last;
      expect(request.path, '/x/v2/reply/wbi/main');
      expect(request.queryParameters['oid'], '9007199254740993');
      expect(request.queryParameters['type'], '1');
      expect(request.queryParameters['mode'], '3');
      expect(request.queryParameters['pagination_str'], '{"offset":""}');
      expect(request.queryParameters['w_rid'], isNotEmpty);
      expect(first.items.map((c) => c.id), ['50', '51']);
      expect(first.items.last.state, 17);
      expect(first.items.last.invisible, false);
      expect(first.nextCursor, transport.nextOffset);
      expect(first.totalCount, 42);
      expect(first.hasMore, true);

      final cursor = first.nextCursor!;
      transport.data = {
        'top_replies': [comment('50')],
        'replies': [comment('52', invisible: true)],
        'cursor': {'is_end': true, 'all_count': 42},
      };
      final next = await api.getVideoCommentsByCursor(
        '9007199254740993',
        cursor: cursor,
        sort: ApiCommentSort.latest,
      );
      expect(transport.requests.last.queryParameters['mode'], '2');
      expect(
        jsonDecode(transport.requests.last.queryParameters['pagination_str']!),
        {'offset': cursor},
      );
      expect(next.items.single.id, '52');
      expect(next.items.single.invisible, true);
      expect(next.hasMore, false);
      expect(next.nextCursor, isNull);
      expect(
        transport.requests.where((u) => u.path.endsWith('/nav')),
        hasLength(1),
      );
    },
  );

  test('empty cursor pages end without fabricating page numbers', () async {
    final transport = _Transport()
      ..data = {
        'cursor': {'is_end': false, 'all_count': 0},
        'replies': null,
      };
    final result = await BiliApiClient(
      transport: transport,
    ).getVideoCommentsByCursor('42');
    expect(result.items, isEmpty);
    expect(result.hasMore, false);
    expect(result.nextCursor, isNull);
  });

  for (final next in [null, '', 1]) {
    test('nonterminal pages reject invalid cursor $next', () async {
      final transport = _Transport()
        ..data = {
          'replies': [comment('51')],
          'cursor': {
            'is_end': false,
            'pagination_reply': {'next_offset': next},
          },
        };
      await expectLater(
        BiliApiClient(
          transport: transport,
        ).getVideoCommentsByCursor('42', cursor: 'same'),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.protocol,
          ),
        ),
      );
    });
  }

  test(
    'hot pages may return a repeated opaque cursor with different entries',
    () async {
      final transport = _Transport()
        ..data = {
          'replies': [comment('52')],
          'cursor': {
            'is_end': false,
            'pagination_reply': {'next_offset': 'same'},
          },
        };
      final result = await BiliApiClient(
        transport: transport,
      ).getVideoCommentsByCursor('42', cursor: 'same');
      expect(result.items.single.id, '52');
      expect(result.nextCursor, 'same');
      expect(result.hasMore, true);
    },
  );

  test('invalid caller cursors and IDs do not reach transport', () async {
    final transport = _Transport();
    final api = BiliApiClient(transport: transport);
    for (final cursor in ['', 'x' * 4097]) {
      await expectLater(
        api.getVideoCommentsByCursor('42', cursor: cursor),
        throwsArgumentError,
      );
    }
    await expectLater(api.getVideoCommentsByCursor('1.2'), throwsArgumentError);
    expect(transport.requests, isEmpty);
  });
}

final class _Transport implements ApiTransport {
  final requests = <Uri>[];
  final nextOffset = 'opaque+/%="\\cursor';
  late Map<String, Object?> data = {
    'top_replies': [comment('50')],
    'upper': {'top': comment('50')},
    'replies': [comment('50'), comment('51', state: 17)],
    'cursor': {
      'is_end': false,
      'all_count': 42,
      'pagination_reply': {'next_offset': nextOffset},
    },
  };

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    requests.add(uri);
    return ApiHttpResponse(
      200,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'code': 0,
            'data': uri.path.endsWith('/nav')
                ? {
                    'wbi_img': {
                      'img_url':
                          'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
                      'sub_url':
                          'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
                    },
                  }
                : data,
          }),
        ),
      ),
      const {},
    );
  }
}
