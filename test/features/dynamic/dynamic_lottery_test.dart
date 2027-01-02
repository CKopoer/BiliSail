import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/bilibili_webview.dart';
import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/dynamic/application/dynamic_actions_controller.dart';
import 'package:bilisail/shared/data/dynamic_post_mapper.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/dynamic_post_card.dart';
import 'package:bilisail/shared/ui/dynamic_post_interactions.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';

import '../../core/platform/fake_passport_webview.dart';
import '../../support/dynamic_fakes.dart';

const _id = '900719925474099312345';
final _url = Uri.https('www.bilibili.com', '/h5/lottery/result', {
  'business_id': _id,
});

void main() {
  final original = WebViewPlatform.instance;
  late FakePassportPlatform platform;
  late DynamicAuthFake auth;
  late DynamicRepositoryFake repository;
  late ApiRequests requests;
  late List<Uri> links;

  setUp(() {
    platform = FakePassportPlatform();
    WebViewPlatform.instance = platform;
    auth = DynamicAuthFake();
    repository = DynamicRepositoryFake();
    requests = ApiRequests();
    links = [];
  });
  tearDown(() {
    WebViewPlatform.instance = original ?? FakePassportPlatform();
    return auth.stream.close();
  });

  Future<void> show(
    WidgetTester tester,
    DynamicPost post, {
    bool inDetail = false,
  }) async {
    final jar = ApiCookieJar()
      ..receive(Uri.https('www.bilibili.com', '/'), [
        'SESSDATA=fixture%2Ctail%3D; Domain=.bilibili.com; Path=/; Secure; HttpOnly',
        'other=ignore; Domain=.bilibili.com; Path=/',
      ]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          dynamicRepositoryProvider.overrideWithValue(repository),
          externalLinkOpenerProvider.overrideWithValue((uri) async {
            links.add(uri);
            return true;
          }),
          lotteryPageOpenerProvider.overrideWithValue(
            (context, uri, {onRepost}) => showLotteryPage(
              context,
              uri,
              requests: requests,
              jar: jar,
              onRepost: onRepost,
            ),
          ),
        ],
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: Scaffold(
            body: SingleChildScrollView(
              child: InteractiveDynamicPostCard(
                post: post,
                inDetail: inDetail,
                onOpenLink: links.add,
              ),
            ),
          ),
        ),
      ),
    );
    expect(platform.controllers, isEmpty);
  }

  Future<void> loaded(WidgetTester tester, Uri url) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final controller = platform.controller;
    expect(controller.target, url);
    expect(controller.channels, isEmpty);
    controller.navigation.finished?.call(url.toString());
    await tester.pumpAndSettle();
    expect(find.text('抽奖详情'), findsOneWidget);
  }

  DynamicPost inline({bool blocked = false}) => DynamicPost(
    id: _id,
    repostForbidden: blocked,
    spans: [
      DynamicTextSpan(
        kind: DynamicTextKind.lottery,
        text: '互动抽奖',
        linkUrl: _url,
      ),
    ],
  );

  test('only official HTTPS lottery results with valid identities can start a session', () {
    expect(isLotteryPage(_url), isTrue);
    for (final uri in [
      _url.replace(scheme: 'http'),
      _url.replace(host: 'www.bilibili.com.example.org'),
      _url.replace(userInfo: 'name'),
      _url.replace(port: 444),
      _url.replace(path: '/h5/lottery/create'),
      _url.replace(query: 'business_id=1&business_id=2'),
      _url.replace(query: 'business_id=0'),
      _url.replace(query: 'lottery_id=1.5'),
      _url.replace(query: 'business_type=10'),
      _url.replace(query: 'business_id=%FF'),
    ]) {
      expect(isLotteryPage(uri), isFalse, reason: uri.toString());
    }
  });

  testWidgets(
    'forwarded lottery opens in place and reposts its source only after confirmation',
    (tester) async {
      await show(tester, DynamicPost(id: '222', original: inline()));
      await tester.tap(find.byIcon(Icons.redeem_outlined));
      await loaded(tester, _url);
      expect(platform.cookies.written.single.name, 'SESSDATA');
      expect(platform.cookies.written.single.isHttpOnly, isTrue);
      expect(
        platform.cookies.written.single.forUrlStore.toSetCookieHeader(),
        startsWith('SESSDATA=fixture%2Ctail%3D;'),
      );
      expect(links, isEmpty);
      expect(find.text('动态详情'), findsNothing);
      expect(repository.reposts, isEmpty);
      await tester.tap(find.text('转发原动态'));
      await tester.pumpAndSettle();
      expect(find.text('复制动态链接'), findsOneWidget);
      expect(repository.reposts, isEmpty);
      await tester.enterText(find.byType(TextField), '祝大家好运');
      await tester.tap(find.text('转发动态'));
      await tester.pumpAndSettle();
      expect(repository.reposts, [(_id, '祝大家好运')]);
      expect(platform.controller.closes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detail text opens the draw and account changes close the isolated view',
    (tester) async {
      await show(tester, inline(blocked: true), inDetail: true);
      final text = tester.renderObject<RenderParagraph>(
        find.byWidgetPredicate(
          (w) => w is RichText && w.text.toPlainText().contains('互动抽奖'),
        ),
      );
      final start = text.text.toPlainText().indexOf('互动抽奖');
      final box = text
          .getBoxesForSelection(
            TextSelection(baseOffset: start, extentOffset: start + 1),
          )
          .first;
      await tester.tapAt(text.localToGlobal(box.toRect().center));
      await loaded(tester, _url);
      expect(find.text('转发原动态'), findsNothing);
      final navigate = platform.controller.navigation.request!;
      for (final url in [
        'https://www.bilibili.com/h5/lottery/vip-faq',
        'https://www.bilibili.com/video/av1',
        'https://evil.invalid/h5/lottery/result',
        'bilibili://browser?url=bad',
      ]) {
        expect(
          await navigate(NavigationRequest(url: url, isMainFrame: true)),
          url.endsWith('vip-faq')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        );
      }
      requests.advanceSession();
      await tester.pumpAndSettle();
      expect(find.text('抽奖详情'), findsNothing);
      expect(platform.controller.closes, 1);
      expect(repository.reposts, isEmpty);
      expect(links, isEmpty);
    },
  );

  for (final reservation in [false, true]) {
    testWidgets(
      'prize is independent of attachment and action, reservation=$reservation',
      (tester) async {
        final prize = _url.replace(query: 'business_id=70&business_type=10');
        final card = Uri.https('www.bilibili.com', '/opus/21');
        final action = Uri.https('space.bilibili.com', '/22');
        final post = mapDynamicPost(
          ApiDynamicPost(
            id: '12',
            contentCards: [
              ApiDynamicContentCard(
                kind: reservation
                    ? ApiDynamicCardKind.reservation
                    : ApiDynamicCardKind.lottery,
                title: '活动标题',
                description: '下周开奖',
                url: card,
                lotteryPrize: (text: '限量周边', url: prize),
                actionLabel: '活动入口',
                actionUrl: action,
              ),
            ],
          ),
        );
        await show(tester, post);
        await tester.tap(find.text('限量周边'));
        await loaded(tester, prize);
        expect(find.text('转发原动态'), findsNothing);
        expect(links, isEmpty);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        await tester.tap(find.text('活动标题'));
        await tester.tap(find.text('活动入口'));
        expect(links, [if (!reservation) card, action]);
        expect(repository.reposts, isEmpty);
      },
    );
  }

  testWidgets(
    'read-only prize and button do not activate the enclosing charging link',
    (tester) async {
      final card = Uri.https('space.bilibili.com', '/22');
      await show(
        tester,
        DynamicPost(
          id: '10',
          contentCards: [
            DynamicContentCard(
              kind: DynamicCardKind.lottery,
              title: '活动详情',
              url: card,
              lotteryPrize: (text: '周边', url: null),
              actionLabel: '已参与',
            ),
          ],
        ),
      );
      await tester.tap(find.text('周边'));
      await tester.tap(find.text('已参与'));
      expect(links, isEmpty);
      await tester.tap(find.text('活动详情'));
      expect(links, [card]);
      expect(platform.controllers, isEmpty);
    },
  );

  testWidgets(
    'unavailable private view requires an explicit browser fallback',
    (tester) async {
      platform.modes = {};
      await show(tester, inline());
      await tester.tap(find.byIcon(Icons.redeem_outlined));
      await tester.pumpAndSettle();
      expect(find.text('无法加载抽奖详情'), findsOneWidget);
      expect(links, isEmpty);
      await tester.tap(find.text('在浏览器打开'));
      expect(links, [_url]);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(platform.cookies.written, isEmpty);
    },
  );

  testWidgets(
    'narrow dark card with scaled prizes matches the measurement pass',
    (tester) async {
      final post = DynamicPost(
        id: '1',
        original: DynamicPost(
          id: _id,
          spans: inline().spans,
          contentCards: [
            DynamicContentCard(
              kind: DynamicCardKind.lottery,
              title: '充电抽奖',
              lotteryPrize: (text: '这是一个特别长的奖品名称' * 3, url: _url),
              actionLabel: '已参与',
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 280,
                      child: DynamicPostCard(post: post, onOpenLink: links.add),
                    ),
                    SizedBox(
                      width: 280,
                      child: DynamicPostCard.forLayout(post: post),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final cards = find.byType(DynamicPostCard);
      expect(tester.getSize(cards.first), tester.getSize(cards.last));
      expect(tester.takeException(), isNull);
    },
  );
}
