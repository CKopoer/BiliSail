import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/comments/data/api_comments_repository.dart';
import 'package:bilisail/features/video/domain/video_comments_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('comment access', () {
    late _Transport transport;
    late ApiCommentsRepository repository;
    setUp(() {
      transport = _Transport();
      final requests = ApiRequests();
      final api = BiliApiClient(
        transport: transport,
        sessionProvider: requests,
        cookieJar: ApiCookieJar()
          ..receive(Uri.https('api.bilibili.com', '/'), [
            'SESSDATA=fixture; Path=/; Secure',
            'bili_jct=fixture-csrf; Path=/; Secure',
          ]),
      );
      addTearDown(api.close);
      repository = ApiCommentsRepository(
        api,
        requests,
        accountScope: () => 'user:7',
      );
    });
    Future<CommentPage> load() =>
        repository.load('42', 1, CommentSort.hot, RequestCancellation());

    test(
      'distinguishes closed sections from unrelated request failures',
      () async {
        for (final code in [12002, 12061, 12052]) {
          transport.code = code;
          await expectLater(load(), throwsA(isA<CommentSectionClosed>()));
        }
        transport.code = 12009;
        await expectLater(load(), throwsA(isA<AppFailure>()));
      },
    );

    test('selection and conditions in prompts allow posting', () async {
      transport.control = {'web_selection': true};
      var access = (await load()).access;
      expect(access.canPost, isTrue);
      expect(access.selected, isTrue);
      expect(access.notice(replying: false), contains('精选'));
      transport.control = {
        'root_input_text': '关注满 7 天才可发表评论',
        'child_input_text': '仅限粉丝回复',
      };
      access = (await load()).access;
      expect(access.canPost, isTrue);
      expect(access.selected, isFalse);
      expect(access.notice(replying: false), '关注满 7 天才可发表评论');
      expect(access.notice(replying: true), '仅限粉丝回复');
      transport.control = {'root_input_text': '仅粉丝可以评论'};
      expect((await load()).access.notice(replying: false), '仅粉丝可以评论');
    });

    test(
      'ordinary prompts are not restrictions and read-only keeps existing rows',
      () async {
        transport.control = {
          'root_input_text': '发一条友善的评论',
          'answer_guide_text': '需要升级成为lv2会员后才可以评论',
        };
        final ordinary = await load();
        expect(ordinary.access.canPost, isTrue);
        expect(ordinary.access.notice(replying: false), isNull);
        transport.readOnly = true;
        final readOnly = await load();
        expect(readOnly.items, isNotEmpty);
        expect(readOnly.access.canPost, isFalse);
        expect(readOnly.access.notice(replying: false), contains('仅供浏览'));
        transport.readOnly = false;
        transport.control = {
          'input_disable': true,
          'root_input_text': '当前评论区不可新增评论',
          'child_input_text': '暂时无法回复',
        };
        final disabled = (await load()).access;
        expect(disabled.canPost, isFalse);
        expect(disabled.notice(replying: false), '当前评论区不可新增评论');
        expect(disabled.notice(replying: true), '暂时无法回复');
      },
    );

    test(
      'submission denials explain the restriction without retrying',
      () async {
        for (final (code, reason) in [
          (12003, '不允许回复'),
          (12035, '黑名单'),
          (12045, '购买'),
        ]) {
          transport.code = code;
          await expectLater(
            repository.send('42', 'test', cancellation: RequestCancellation()),
            throwsA(
              isA<AppFailure>().having(
                (e) => e.message,
                'reason',
                contains(reason),
              ),
            ),
          );
        }
        expect(
          transport.requests.map((uri) => uri.path),
          List.filled(3, '/x/v2/reply/add'),
        );
      },
    );
  });

  test(
    'repository retains locations and mentions in comments and nested replies',
    () async {
      final requests = ApiRequests();
      final transport = _Transport();
      final api = BiliApiClient(
        transport: transport,
        sessionProvider: requests,
      );
      addTearDown(api.close);
      final repository = ApiCommentsRepository(
        api,
        requests,
        accountScope: () => 'guest',
      );
      for (final page in [
        await repository.load('42', 1, CommentSort.hot, RequestCancellation()),
        await repository.replies(
          '42',
          const CommentEntry(id: '10', author: '甲', message: '原评论'),
          1,
          RequestCancellation(),
          sort: CommentSort.latest,
        ),
      ]) {
        final root = page.items.single;
        expect(root.ipLocation, 'IP属地：广东');
        for (final entry in [
          root,
          root.withLike(true),
          root.withReplies(root.replies),
        ]) {
          expect(
            entry.pendantUrl.toString(),
            'https://i0.hdslb.com/pendant.webp',
          );
          expect(entry.isPinned, isTrue);
          expect(entry.isUpAuthor, isFalse);
          expect(entry.upLiked, isTrue);
          expect(entry.upReplied, isTrue);
          expect(entry.hasGoodsLink, isFalse);
          expect(entry.linkTitles, {'BV117BkBsEWw': '视频标题'});
          expect(() => entry.linkTitles.clear(), throwsUnsupportedError);
          expect(entry.replies.single.isUpAuthor, isTrue);
          expect(entry.replies.single.isPinned, isFalse);
        }
        for (final entry in [
          root.replies.single.withLike(true),
          root.replies.single.withReplies(const []),
        ]) {
          expect(entry.isUpAuthor, isTrue);
          expect(entry.isPinned, isFalse);
          expect(entry.upLiked, isFalse);
          expect(entry.upReplied, isFalse);
          expect(entry.hasGoodsLink, isTrue);
          expect(entry.linkTitles, {'av170001': '回复中的视频'});
        }
        expect(root.nicknameColor, 0xfb7299);
        expect(root.withLike(true).nicknameColor, 0xfb7299);
        expect(root.withReplies(root.replies).nicknameColor, 0xfb7299);
        expect(root.replies.single.nicknameColor, 0x123456);
        expect(root.replies.single.withLike(true).nicknameColor, 0x123456);
        expect(root.visibility, CommentVisibility.restricted);
        expect(root.withLike(true).visibility, CommentVisibility.restricted);
        expect(
          root.withReplies(root.replies).visibility,
          CommentVisibility.restricted,
        );
        expect(root.replies.single.visibility, CommentVisibility.normal);
        expect(root.replies.single.ipLocation, 'IP属地：上海');
        expect(root.mentionedUsers, {
          'reader': const UserId('9007199254740993'),
        });
        expect(root.replies.single.mentionedUsers, {
          'reader': const UserId('100'),
        });
        expect(root.withLike(true).mentionedUsers, root.mentionedUsers);
        expect(
          root.withReplies(root.replies).mentionedUsers,
          root.mentionedUsers,
        );
        expect(
          root.replies.single.withLike(true).mentionedUsers,
          root.replies.single.mentionedUsers,
        );
        expect(() => root.mentionedUsers.clear(), throwsUnsupportedError);
        expect(root.withLike(true).ipLocation, 'IP属地：广东');
        expect(
          root.withReplies(root.replies).replies.single.ipLocation,
          'IP属地：上海',
        );
      }
      expect(transport.requests[1].path, '/x/v2/reply/wbi/main');
      expect(transport.requests.last.path, '/x/v2/reply/reply');
    },
  );
}

final class _Transport implements ApiTransport, ApiFormTransport {
  final requests = <Uri>[];
  int code = 0;
  bool readOnly = false;
  Map<String, Object?> control = {};

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    requests.add(uri);
    return ApiHttpResponse(
      200,
      utf8.encode(jsonEncode({'code': code})),
      const {},
    );
  }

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
            'code': uri.path.endsWith('/nav') ? 0 : code,
            'data': uri.path.endsWith('/nav')
                ? {
                    'wbi_img': {
                      'img_url': 'https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png',
                      'sub_url': 'https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png',
                    },
                  }
                : {
                    'config': {'read_only': readOnly},
                    'control': control,
                    'cursor': {'is_end': true, 'all_count': 1},
                    'page': {'count': 1, 'size': 20},
                    'upper': {'mid': '9007199254740993'},
                    'replies': [
                      {
                        'rpid': '10',
                        'state': 17,
                        'up_action': {'like': true, 'reply': true},
                        'member': {
                          'uname': 'reader',
                          'pendant': {
                            'image_enhance': '//i0.hdslb.com/pendant.webp',
                          },
                          'vip': {'nickname_color': '#fb7299'},
                        },
                        'content': {
                          'message': 'comment',
                          'jump_url': {
                            'BV117BkBsEWw': {'title': '视频标题'},
                            'invalid': {'title': 123},
                            'empty': {'title': '  '},
                            'bad': 'unexpected',
                            'oversized': {'title': 'x' * 301},
                          },
                          'at_name_to_mid_str': {'reader': '9007199254740993'},
                        },
                        'reply_control': {
                          'location': 'IP属地：广东',
                          'is_up_top': true,
                        },
                        'replies': [
                          {
                            'rpid': '11',
                            'state': 0,
                            'member': {
                              'uname': 'reply author',
                              'mid': '9007199254740993',
                              'vip': {'nickname_color': '#123456'},
                            },
                            'content': {
                              'message': 'reply',
                              'jump_url': {
                                'av170001': {'title': '回复中的视频'},
                                'short': {
                                  'extra': {'goods_item_id': '123'},
                                },
                              },
                              'members': [
                                {'uname': 'reader', 'mid': '100'},
                              ],
                            },
                            'reply_control': {'location': 'IP属地：上海'},
                          },
                        ],
                      },
                    ],
                  },
          }),
        ),
      ),
      const {},
    );
  }
}
