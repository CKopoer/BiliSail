import 'dart:convert';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

import 'dynamic_post_test.dart' show DynamicTransport, post;

Map<String, Object?> richPost({
  Map<String, Object?> major = const {},
  Map<String, Object?> additional = const {},
  List<Object?> nodes = const [],
  Map<String, Object?>? topic,
}) {
  final value = post(major: major, nodes: nodes);
  final modules = value['modules']! as Map<String, Object?>;
  final content = modules['module_dynamic']! as Map<String, Object?>;
  content['additional'] = additional;
  if (topic != null) content['topic'] = topic;
  modules['module_tag'] = {'text': '置顶'};
  modules['module_dispute'] = {'desc': '内容声明'};
  return value;
}

Future<ApiDynamicPost> load(
  Map<String, Object?> value, {
  bool home = true,
}) async {
  final api = BiliApiClient(transport: DynamicTransport([value]));
  if (home) {
    return (await HomeClient(api).load(
      channel: 'dynamic',
      section: '全部',
      page: 1,
    )).items.single.dynamicPost!;
  }
  return (await ProfileClient(api).loadDynamics('2')).items.single.dynamicPost!;
}

void main() {
  test(
    'incomplete product attachments and inline goods survive parsing',
    () async {
      final original = richPost(
        major: {
          'opus': {
            'summary': {'text': '另一段摘要'},
          },
        },
        additional: {'type': 'ADDITIONAL_TYPE_GOODS'},
      );
      final item = await load(post(id: '111', original: original));
      expect(item.hasGoods, isFalse);
      expect(item.original?.hasGoods, isTrue);
      expect(item.original?.text, '回退正文');
      expect(item.original?.opusSummary, '另一段摘要');
      final caption = await load(
        richPost(
          nodes: [
            {'type': 'RICH_TEXT_NODE_TYPE_TEXT', 'text': '展示正文'},
          ],
          major: {
            'opus': {
              'summary': {
                'text': '图文摘要',
                'rich_text_nodes': [
                  {'type': 'RICH_TEXT_NODE_TYPE_GOODS', 'text': '商品'},
                ],
              },
            },
          },
        ),
      );
      expect(caption.text, '展示正文');
      expect(caption.descriptionText, '回退正文');
      expect(caption.opusSummary, '图文摘要');
      expect(caption.hasGoods, isTrue);
      for (final (type, expected) in [
        ('RICH_TEXT_NODE_TYPE_GOODS', true),
        ('RICH_TEXT_NODE_TYPE_WEB', false),
      ]) {
        final inline = await load(
          richPost(
            nodes: [
              {'type': type, 'text': '链接'},
            ],
          ),
          home: false,
        );
        expect(inline.hasGoods, expected);
        expect(inline.text, '链接');
      }
    },
  );

  for (final home in [true, false]) {
    test(
      'lottery belongs to the forwarded post in ${home ? "feed" : "space"}',
      () async {
        final original = richPost(
          nodes: [
            {
              'type': 'RICH_TEXT_NODE_TYPE_LOTTERY',
              'text': '占位',
              'orig_text': '互动抽奖',
              'rid': '33',
              'jump_url': '//t.bilibili.com/111',
            },
            {'type': 'RICH_TEXT_NODE_TYPE_LOTTERY'},
          ],
        );
        final item = await load(
          post(id: '111', original: original),
          home: home,
        );
        final spans = item.original!.spans;
        expect(spans.map((span) => span.text), ['互动抽奖', '互动抽奖']);
        for (final span in spans) {
          expect(span.kind, ApiDynamicTextKind.lottery);
          expect(
            span.linkUrl,
            Uri.parse(
              'https://www.bilibili.com/h5/lottery/result?business_id=${original["id_str"]}',
            ),
          );
        }
      },
    );
  }

  test(
    'reservation prize retains its target separately from the action',
    () async {
      final item = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_RESERVE',
            'reserve': {
              'rid': '123',
              'reserve_total': 42,
              'desc2': {'text': '42人预约'},
              'desc3': {
                'text': '预约抽周边',
                'jump_url':
                    '//www.bilibili.com/h5/lottery/result?business_id=123&business_type=10',
              },
              'button': {'type': 2, 'status': 1},
            },
          },
        ),
      );
      final card = item.contentCards.single;
      expect(card.reservation?.id, '123');
      expect(card.reservation?.hasJump, isFalse);
      expect(card.detail, isEmpty);
      expect(card.lotteryPrize?.text, '预约抽周边');
      expect(
        card.lotteryPrize?.url,
        Uri.https('www.bilibili.com', '/h5/lottery/result', {
          'business_id': '123',
          'business_type': '10',
        }),
      );
    },
  );

  test(
    'upower distinguishes the card, prize, and button even without a status',
    () async {
      final item = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_UPOWER_LOTTERY',
            'upower_lottery': {
              'title': '充电抽奖',
              'hint': {'text': '周六开奖'},
              'desc': {
                'text': '限定徽章',
                'jump_url':
                    'bilibili://browser/?url=https%3A%2F%2Fwww.bilibili.com%2Fh5%2Flottery%2Fresult%3Flottery_id%3D7',
              },
              'jump_url': '//www.bilibili.com/opus/1',
              'button': {
                'check': {'text': '已参与'},
                'jump_url': '//space.bilibili.com/2',
              },
            },
          },
        ),
      );
      final card = item.contentCards.single;
      expect(card.kind, ApiDynamicCardKind.lottery);
      expect(card.description, '周六开奖');
      expect(card.detail, isEmpty);
      expect(card.lotteryPrize?.text, '限定徽章');
      expect(card.lotteryPrize?.url?.queryParameters['lottery_id'], '7');
      expect(card.url?.path, '/opus/1');
      expect(card.actionLabel, '已参与');
      expect(card.actionUrl?.path, '/2');
    },
  );

  test(
    'invalid lottery targets never become the parent post or another action',
    () async {
      final item = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_UPOWER_LOTTERY',
            'upower_lottery': {
              'jump_url': 'https://www.bilibili.com.example.org/',
              'desc': {
                'text': '奖品说明',
                'jump_url':
                    'https://name@www.bilibili.com/h5/lottery/result?business_id=1',
              },
              'button': {
                'jump_style': {'text': '去充电'},
                'check': {'text': '已充电'},
                'jump_url': 'javascript:void(0)',
              },
            },
          },
        ),
      );
      final card = item.contentCards.single;
      expect(card.lotteryPrize, (text: '奖品说明', url: null));
      expect(card.url, isNull);
      expect(card.actionLabel, '去充电');
      expect(card.actionUrl, isNull);
    },
  );

  test(
    'only full works get an article destination from dynamic data',
    () async {
      final column = await load(
        richPost(
          major: {
            'type': 'MAJOR_TYPE_ARTICLE',
            'article': {
              'id': '54048565',
              'title': '专栏标题',
              'desc': '摘要[图片]',
              'covers': ['//i0.hdslb.com/bfs/new_dyn/cover.png'],
            },
          },
        )..['type'] = 'DYNAMIC_TYPE_ARTICLE',
      );
      expect(column.articleUrl?.path, '/read/cv54048565');
      expect(column.imageUrls, isEmpty);

      for (final foldAction in ['展开', '全文']) {
        final work = await load(
          richPost(
            major: {
              'type': 'MAJOR_TYPE_OPUS',
              'opus': {
                'fold_action': [foldAction],
                'pics': [
                  {'url': '//i0.hdslb.com/bfs/new_dyn/preview.png'},
                ],
              },
            },
          )..['type'] = 'DYNAMIC_TYPE_DRAW',
        );
        expect(
          work.articleUrl?.path,
          foldAction == '全文' ? '/opus/${work.id}' : null,
        );
        expect(work.imageUrls, hasLength(1));
      }
    },
  );

  for (final home in [true, false]) {
    test(
      'inline pictures retain their own gallery in ${home ? "feed" : "space"}',
      () async {
        final value = await load(
          richPost(
            nodes: [
              {
                'type': 'RICH_TEXT_NODE_TYPE_VIEW_PICTURE',
                'text': '查看图片',
                'rid': '1271520214728572935',
                'jump_url': '//www.bilibili.com/read/cv/',
                'pics': [
                  {'src': 'http://i0.hdslb.com/bfs/new_dyn/one.jpg'},
                  {'src': '//i0.hdslb.com/bfs/new_dyn/two.jpg'},
                ],
              },
            ],
          ),
          home: home,
        );
        final span = value.spans.single;
        expect(span.kind, ApiDynamicTextKind.pictures);
        expect(span.text, '查看图片');
        expect(span.pictureUrls, [
          Uri.parse('https://i0.hdslb.com/bfs/new_dyn/one.jpg'),
          Uri.parse('https://i0.hdslb.com/bfs/new_dyn/two.jpg'),
        ]);
        expect(span.linkUrl, isNull);
        expect(value.imageUrls, isEmpty);
        expect(() => span.pictureUrls.clear(), throwsUnsupportedError);
      },
    );
  }

  test(
    'inline pictures reject unsafe sources and bound each gallery',
    () async {
      final value = await load(
        richPost(
          nodes: [
            {
              'type': 'RICH_TEXT_NODE_TYPE_VIEW_PICTURE',
              'text': '查看图片',
              'pics': [
                null,
                {'src': 'javascript:alert(1)'},
                {'src': 'file:///private/image.jpg'},
                {'src': 'https://user:password@example.test/image.jpg'},
                for (var i = 0; i < 20; i++)
                  {'src': 'https://i0.hdslb.com/$i.jpg'},
              ],
            },
          ],
        ),
      );
      expect(value.spans.single.pictureUrls, [
        for (var i = 0; i < 14; i++) Uri.parse('https://i0.hdslb.com/$i.jpg'),
      ]);
    },
  );

  for (final pics in [
    null,
    <Object?>[],
    'invalid',
    [
      null,
      {'src': 123},
    ],
  ]) {
    test(
      'unavailable inline pictures stay readable without a browser fallback: $pics',
      () async {
        final value = await load(
          richPost(
            nodes: [
              {
                'type': 'RICH_TEXT_NODE_TYPE_VIEW_PICTURE',
                'text': '查看图片',
                'jump_url': '//www.bilibili.com/read/cv/',
                'pics': pics,
              },
            ],
          ),
        );
        expect(value.spans.single.kind, ApiDynamicTextKind.pictures);
        expect(value.spans.single.text, '查看图片');
        expect(value.spans.single.pictureUrls, isEmpty);
        expect(value.spans.single.linkUrl, isNull);
      },
    );
  }

  for (final home in [true, false]) {
    test(
      'typed reservation retains exact identity and action state in ${home ? "feed" : "space"}',
      () async {
        final card = (await load(
          richPost(
            additional: {
              'type': 'ADDITIONAL_TYPE_RESERVE',
              'reserve': {
                'rid': '9007199254740993123',
                'title': '直播预约',
                'reserve_total': '42',
                'desc1': {'text': '明天20点'},
                'desc2': {'text': '42人预约'},
                'button': {
                  'type': 2,
                  'status': 1,
                  'check': {'text': '取消预约'},
                  'uncheck': {'text': '立即预约', 'disable': '1'},
                },
              },
            },
          ),
          home: home,
        )).contentCards.single;
        final r = card.reservation!;
        expect(
          (r.id, r.status, r.type, r.total),
          ('9007199254740993123', 1, 2, 42),
        );
        expect(
          (r.description, r.checkedText, r.uncheckedText),
          ('42人预约', '取消预约', '立即预约'),
        );
        expect((r.disabled, r.ended, r.hasJump), (true, false, false));
        expect(card.description, '明天20点');
      },
    );
  }
  test(
    'malformed reservation identity and counts never become writable',
    () async {
      for (final (rid, total) in <(Object?, Object?)>[
        (null, 1),
        (1.0, 1),
        ('0', 1),
        ('12', -1),
        ('12', 1.0),
        ('12', null),
      ]) {
        final card = (await load(
          richPost(
            additional: {
              'type': 'ADDITIONAL_TYPE_RESERVE',
              'reserve': {
                'rid': rid,
                'reserve_total': total,
                'button': {'type': 2, 'status': 1},
              },
            },
          ),
        )).contentCards.single;
        expect(card.reservation, isNull);
      }
    },
  );
  for (final home in [true, false]) {
    test(
      'poll identities override unrelated links in ${home ? "home" : "space"}',
      () async {
        final value = await load(
          richPost(
            nodes: [
              {
                'type': 'RICH_TEXT_NODE_TYPE_VOTE',
                'rid': '9007199254740993123',
                'text': '正文投票',
                'jump_url': 'https://t.bilibili.com/123',
              },
            ],
            additional: {
              'type': 'ADDITIONAL_TYPE_VOTE',
              'vote': {
                'vote_id': '9007199254740993123',
                'desc': '投票标题后备',
                'jump_url': 'https://t.bilibili.com/123',
              },
            },
          ),
          home: home,
        );
        final card = value.contentCards.single;
        expect(card.kind, ApiDynamicCardKind.vote);
        expect(card.title, '投票标题后备');
        expect(card.url?.path, '/vote/h5/index/');
        expect(card.url?.queryParameters['vote_id'], '9007199254740993123');
        expect(card.actionUrl, card.url);
        expect(value.spans.single.linkUrl, card.url);
      },
    );
  }
  test(
    'a rich topic rid takes precedence over an unrelated jump URL',
    () async {
      final value = await load(
        richPost(
          nodes: [
            {
              'type': 'RICH_TEXT_NODE_TYPE_TOPIC',
              'rid': '12',
              'text': '#话题#',
              'jump_url': 'https://m.bilibili.com/topic-detail?topic_id=99',
            },
          ],
        ),
      );
      expect(value.spans.single.linkUrl?.host, 'www.bilibili.com');
      expect(value.spans.single.linkUrl?.queryParameters['topic_id'], '12');
    },
  );
  for (final home in [true, false]) {
    for (final (status, type, label) in const <(Object?, Object?, String)>[
      (1, 2, '预约'),
      (2, 2, '已预约'),
      (1, 1, '已预约'),
      (1, 3, '预约'),
      (3, 3, '已预约'),
      ('1', '2', '预约'),
      (null, 2, '查看详情'),
      (1, null, '查看详情'),
      (null, null, '查看详情'),
      (0, 0, '查看详情'),
      ('1万', '1万', '查看详情'),
      (1.0, 1, '查看详情'),
      (-1, 2, '查看详情'),
    ]) {
      test(
        '${home ? 'feed' : 'space'} reservation status=$status type=$type shows $label',
        () async {
          final value = await load(
            richPost(
              additional: {
                'type': 'ADDITIONAL_TYPE_RESERVE',
                'reserve': {
                  'title': '视频预约',
                  'button': {
                    'status': status,
                    'type': type,
                    'check': {'text': '已预约'},
                    'uncheck': {'text': '预约'},
                  },
                },
              },
            ),
            home: home,
          );
          expect(value.contentCards.single.actionLabel, label);
        },
      );
    }
  }
  test(
    'known reservation state uses matching default labels when text is omitted',
    () async {
      for (final (status, label) in [(1, '预约'), (2, '已预约')]) {
        final value = await load(
          richPost(
            additional: {
              'type': 'ADDITIONAL_TYPE_RESERVE',
              'reserve': {
                'title': '视频预约',
                'button': {'status': status, 'type': 2},
              },
            },
          ),
        );
        expect(value.contentCards.single.actionLabel, label);
      }
    },
  );
  test('reservation jump text takes priority over a state label', () async {
    final value = await load(
      richPost(
        additional: {
          'type': 'ADDITIONAL_TYPE_RESERVE',
          'reserve': {
            'title': '视频预约',
            'button': {
              'status': 1,
              'type': 2,
              'jump_style': {'text': '观看视频'},
              'jump_url': 'https://www.bilibili.com/video/BV1234567890',
              'check': {'text': '已预约'},
              'uncheck': {'text': '预约'},
            },
          },
        },
      ),
    );
    expect(value.contentCards.single.actionLabel, '观看视频');
    expect(value.contentCards.single.actionUrl?.path, '/video/BV1234567890');
  });
  test(
    'a topic without an id retains its name as a search destination',
    () async {
      final value = await load(richPost(topic: {'name': '只有名称的话题'}));
      expect(value.topic?.id, isNull);
      expect(value.topic?.url?.host, 'search.bilibili.com');
      expect(value.topic?.url?.queryParameters['keyword'], '只有名称的话题');
    },
  );
  test('a tied match preserves both zero scores in server order', () async {
    final value = await load(
      richPost(
        additional: {
          'type': 'ADDITIONAL_TYPE_MATCH',
          'match': {
            'match_info': {
              'title': '赛事',
              'left_team': {'name': '蓝队'},
              'right_team': {'name': '红队'},
              'center_top': [0, 0],
            },
          },
        },
      ),
    );
    expect(value.contentCards.single.detail, '蓝队 · 0 · 0 · 红队');
  });
  test(
    'official space, course and short-link cards keep their destinations',
    () async {
      for (final (key, url) in [
        ('medialist', 'https://space.bilibili.com/12/lists/34'),
        ('courses', 'https://m.bilibili.com/cheese/play/ep12'),
        ('common', 'https://show.bilibili.com/platform/detail.html?id=12'),
        ('ugc_season', 'https://b23.tv/abc123'),
      ]) {
        final value = await load(
          richPost(
            major: {
              key: {'title': '内容', 'jump_url': url},
            },
          ),
        );
        expect(value.contentCards.single.url.toString(), url);
      }
    },
  );

  test(
    'finished reservations and missing module data remain readable',
    () async {
      final value = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_RESERVE',
            'reserve': {
              'title': '预约',
              'state': -1,
              'button': {
                'status': 1,
                'type': 1,
                'check': {'text': '已预约'},
              },
            },
          },
        ),
      );
      expect(value.contentCards.single.badge, '已结束');
      expect(value.contentCards.single.actionLabel, '查看详情');
      final malformed = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_MATCH',
            'match': ['invalid'],
          },
        ),
      );
      expect(malformed.contentCards.single.title, '赛事');
      expect(malformed.contentCards.single.url?.host, 't.bilibili.com');
    },
  );
  for (final home in [true, false]) {
    test(
      '${home ? 'feed' : 'space'} topic, goods and original keep separate identities',
      () async {
        final original = richPost(
          topic: {'id': '9007199254740993123', 'name': '话题名称'},
          additional: {
            'type': 'ADDITIONAL_TYPE_GOODS',
            'goods': {
              'head_text': '好物推荐',
              'items': [
                {
                  'name': '商品甲',
                  'price': '¥19.90',
                  'cover': '//i0.hdslb.com/goods.png',
                  'jump_url':
                      'https://mall.bilibili.com/detail.html?itemsId=12',
                  'jump_desc': '去看看',
                },
                {
                  'name': '商品乙',
                  'price': '¥29',
                  'jump_url': 'https://shop.example.test/item/2',
                },
              ],
            },
          },
        );
        final value = await load(
          post(id: '10', original: original),
          home: home,
        );
        final orig = value.original!;
        expect(value.topic, isNull);
        expect(orig.topic?.id, '9007199254740993123');
        expect(
          orig.topic?.url.toString(),
          'https://www.bilibili.com/v/topic/detail?topic_id=9007199254740993123',
        );
        expect(orig.contentCards.map((e) => e.kind), [
          ApiDynamicCardKind.goods,
          ApiDynamicCardKind.goods,
        ]);
        expect(orig.contentCards.first.description, '¥19.90');
        expect(orig.contentCards.first.actionLabel, '去看看');
        expect(orig.contentCards.first.coverUrl?.scheme, 'https');
        expect(orig.contentCards.last.url?.host, 'shop.example.test');
        expect(orig.badge, '置顶');
        expect(orig.notice, '内容声明');
        expect(() => orig.contentCards.clear(), throwsUnsupportedError);
      },
    );
  }

  for (final (key, kind) in [
    ('article', ApiDynamicCardKind.article),
    ('pgc', ApiDynamicCardKind.pgc),
    ('courses', ApiDynamicCardKind.course),
    ('ugc_season', ApiDynamicCardKind.season),
    ('music', ApiDynamicCardKind.music),
    ('medialist', ApiDynamicCardKind.medialist),
    ('common', ApiDynamicCardKind.common),
    ('upower_common', ApiDynamicCardKind.common),
  ]) {
    test('$key retains its major card alongside additions', () async {
      final value = await load(
        richPost(
          major: {
            key: {
              'id': '12',
              'epid': '21',
              'title': '卡片标题',
              'cover': '//i0.hdslb.com/cover.png',
              'desc': '卡片说明',
              'label': '音乐标签',
              'stat': {'play': 123, 'danmaku': '4'},
              'badge': {'text': '会员'},
            },
          },
          additional: {
            'type': 'ADDITIONAL_TYPE_VOTE',
            'vote': {'vote_id': '33', 'title': '你的选择', 'join_num': 1234},
          },
        ),
      );
      expect(value.contentCards.map((e) => e.kind), [
        kind,
        ApiDynamicCardKind.vote,
      ]);
      expect(value.contentCards.first.title, '卡片标题');
      expect(value.contentCards.first.badge, '会员');
      expect(value.contentCards.first.detail, '123播放 · 4弹幕');
      expect(value.contentCards.last.description, '1234人参与');
      expect(value.contentCards.last.url?.queryParameters['vote_id'], '33');
      if (key == 'pgc') {
        expect(value.contentCards.first.url?.path, '/bangumi/play/ep21');
      }
      if (key == 'music') {
        expect(value.contentCards.first.url?.path, '/audio/au12');
      }
    });
  }

  for (final (key, type, kind) in [
    ('ugc', 'UGC', ApiDynamicCardKind.ugc),
    ('reserve', 'RESERVE', ApiDynamicCardKind.reservation),
    ('upower_lottery', 'UPOWER_LOTTERY', ApiDynamicCardKind.lottery),
    ('match', 'MATCH', ApiDynamicCardKind.match),
    ('common', 'COMMON', ApiDynamicCardKind.common),
  ]) {
    test('$type includes description, secondary action and state', () async {
      final value = await load(
        richPost(
          additional: {
            'type': 'ADDITIONAL_TYPE_$type',
            key: {
              'title': '附加标题',
              'desc1': {'text': '明天开始'},
              'desc2': {'text': '第二行'},
              'desc3': {'text': '奖品'},
              'reserve_total': '230',
              'jump_url': 'https://www.bilibili.com/opus/12',
              'button': {
                'status': 1,
                'check': {'text': '已预约'},
                'jump_url': 'https://www.bilibili.com/opus/13',
                'type': 1,
              },
              'match_info': {
                'left_team': {'name': '蓝队'},
                'right_team': {'name': '红队'},
                'center_top': ['2', '1'],
                'center_bottom': '已结束',
              },
            },
          },
        ),
      );
      final card = value.contentCards.single;
      expect(card.kind, kind);
      expect(card.description, contains('明天开始'));
      expect(card.actionLabel, '已预约');
      expect(card.actionUrl?.path, '/opus/13');
      if (kind == ApiDynamicCardKind.match) {
        expect(card.detail, '蓝队 · 2 · 1 · 红队 · 已结束');
      }
      if (kind == ApiDynamicCardKind.reservation) {
        expect(card.detail, contains('230人预约'));
      }
    });
  }

  test('live JSON and subscription keep primary and attached goods', () async {
    final value = await load(
      richPost(
        major: {
          'subscription_new': {
            'live_rcmd': {
              'content': jsonEncode({
                'live_play_info': {
                  'room_id': '123',
                  'title': '直播标题',
                  'area_name': '游戏',
                  'live_status': 1,
                },
              }),
            },
          },
        },
        additional: {
          'type': 'ADDITIONAL_TYPE_GOODS',
          'goods': {
            'items': [
              {'name': '商品'},
            ],
          },
        },
      ),
    );
    expect(value.contentCards.map((e) => e.kind), [
      ApiDynamicCardKind.live,
      ApiDynamicCardKind.goods,
    ]);
    expect(value.contentCards.first.url?.host, 'live.bilibili.com');
  });

  test(
    'rich nodes keep orig_text and actionable BV, goods, vote and topic links',
    () async {
      final value = await load(
        richPost(
          nodes: [
            {
              'type': 'RICH_TEXT_NODE_TYPE_BV',
              'rid': 'BV1234567890',
              'text': '视频',
            },
            {
              'type': 'RICH_TEXT_NODE_TYPE_GOODS',
              'text': '商品',
              'jump_url': 'https://mall.bilibili.com/item/1',
            },
            {
              'type': 'RICH_TEXT_NODE_TYPE_TOPIC',
              'rid': '12',
              'orig_text': '#话题#',
            },
            {'type': 'RICH_TEXT_NODE_TYPE_VOTE', 'rid': '13', 'text': '投票'},
            {'type': 'RICH_TEXT_NODE_TYPE_LOTTERY', 'orig_text': '抽奖'},
            {
              'type': 'RICH_TEXT_NODE_TYPE_EMOJI',
              'emoji': {
                'text': '[表情]',
                'webp_url': '//i0.hdslb.com/emoji.webp',
              },
            },
          ],
        ),
      );
      expect(value.spans.map((e) => e.text), [
        '视频',
        '商品',
        '#话题#',
        '投票',
        '抽奖',
        '[表情]',
      ]);
      expect(value.spans.first.linkUrl?.path, '/video/BV1234567890');
      expect(value.spans[1].kind, ApiDynamicTextKind.link);
      expect(value.spans[2].linkUrl?.queryParameters['topic_id'], '12');
      expect(value.spans[3].linkUrl?.queryParameters['vote_id'], '13');
      expect(value.spans[4].linkUrl?.path, '/h5/lottery/result');
      expect(value.spans.last.kind, ApiDynamicTextKind.emoji);
    },
  );

  test(
    'unknown modules remain readable and goods have bounded safe destinations',
    () async {
      final value = await load(
        richPost(
          major: {
            'type': 'MAJOR_TYPE_FUTURE',
            'future': {'title': '未知'},
          },
          additional: {
            'type': 'ADDITIONAL_TYPE_GOODS',
            'goods': {
              'items': List.generate(
                30,
                (index) => {
                  'name': '商品$index',
                  'jump_url': index == 0
                      ? 'javascript:alert(1)'
                      : 'https://user:secret@evil.test/item',
                },
              ),
            },
          },
        ),
      );
      expect(value.contentCards, hasLength(11));
      expect(value.contentCards.first.kind, ApiDynamicCardKind.unknown);
      expect(value.contentCards.first.url?.host, 't.bilibili.com');
      expect(
        value.contentCards
            .skip(1)
            .every((e) => e.url == null && e.actionUrl == null),
        isTrue,
      );
      final malformed = await load(
        richPost(additional: {'type': 'ADDITIONAL_TYPE_NEW', 'future': []}),
      );
      expect(malformed.contentCards.single.kind, ApiDynamicCardKind.unknown);
    },
  );
}
