import '../support/material_tooltip_finder.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bilisail/app/router.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/core/platform/bilibili_webview.dart';
import 'package:bilisail/core/presentation/app_image_provider.dart';
import 'package:bilisail/core/storage/image_byte_cache.dart';
import 'package:bilisail/domain/article_address.dart';
import 'package:bilisail/domain/comment_target.dart';
import 'package:bilisail/domain/content_link.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/article/application/article_provider.dart';
import 'package:bilisail/features/article/domain/article_document.dart';
import 'package:bilisail/features/article/domain/article_repository.dart';
import 'package:bilisail/features/article/presentation/article_screen.dart';
import 'package:bilisail/features/auth/application/account_overview_controller.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/auth/presentation/account_button.dart';
import 'package:bilisail/features/auth/presentation/account_menu.dart';
import 'package:bilisail/features/auth/presentation/account_screen.dart';
import 'package:bilisail/features/comments/application/comments_controller.dart';
import 'package:bilisail/features/comments/domain/comments_repository.dart';
import 'package:bilisail/features/downloads/application/download_controller.dart';
import 'package:bilisail/features/downloads/domain/download_repository.dart';
import 'package:bilisail/features/downloads/presentation/downloads_screen.dart';
import 'package:bilisail/features/dynamic/application/dynamic_actions_controller.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/image_viewer/application/image_viewer_controller.dart';
import 'package:bilisail/features/image_viewer/domain/original_image.dart';
import 'package:bilisail/features/library/application/library_controller.dart';
import 'package:bilisail/features/library/domain/library_repository.dart';
import 'package:bilisail/features/library/presentation/history_screen.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/shared/application/bilibili_link_resolver.dart';
import 'package:bilisail/shared/ui/comments_panel.dart';
import 'package:bilisail/shared/ui/app_network_image.dart';
import 'package:bilisail/shared/ui/image_viewer.dart';
import 'package:bilisail/shared/ui/paging_tab_strip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import '../support/input_test_app.dart';
import '../features/messages/message_fakes.dart';
import '../support/dynamic_fakes.dart';

const _dynamicTarget = CommentTarget('456', CommentTargetType.album);

void main() {
  late _HistoryRepository history;
  late _HomeRepository home;
  late _DownloadRepository downloads;
  late MessageRepositoryFake messages;

  setUp(() {
    history = _HistoryRepository();
    home = _HomeRepository();
    downloads = _DownloadRepository();
    messages = MessageRepositoryFake()..more = false;
  });

  Future<GoRouter> mount(
    WidgetTester tester, {
    double width = 1200,
    bool signedIn = true,
    bool showAccountMenu = false,
    String initialLocation = '/me',
    _AuthRepository? auth,
    int Function()? epoch,
    WorkspaceNavigationMode mode = WorkspaceNavigationMode.dualTabs,
    DynamicRepositoryFake? dynamics,
    CommentsRepository? dynamicComments,
    ArticleRepository? articles,
    AppImageCache? imageCache,
    (CommentTargetType, CommentsRepository)? articleComments,
    Future<bool> Function(Uri)? externalOpener,
    Future<bool> Function(BuildContext, Uri)? messageOpener,
    BilibiliLinkRepository? links,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 820);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final router = createBiliRouter(
      initialLocation: initialLocation,
      playerBuilder: (_, _, _) => const SizedBox(),
      accountBuilder: (context) => showAccountMenu
          ? AccountButton(onNavigate: context.go)
          : const SizedBox(width: 40, height: 40),
    );
    addTearDown(router.dispose);
    final repository = auth ?? _AuthRepository(signedIn);
    addTearDown(repository.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            _SettingsRepository(mode),
          ),
          authRepositoryProvider.overrideWithValue(repository),
          if (epoch != null) sessionEpochProvider.overrideWithValue(epoch),
          accountOverviewProvider.overrideWith((_) async => null),
          accountMessageIndicatorProvider.overrideWithValue(
            const AccountMessageIndicator(),
          ),
          libraryRepositoryProvider.overrideWithValue(history),
          homeRepositoryProvider.overrideWithValue(home),
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          downloadRepositoryProvider.overrideWithValue(downloads),
          messageRepositoryProvider.overrideWithValue(messages),
          if (dynamics != null)
            dynamicRepositoryProvider.overrideWithValue(dynamics),
          if (dynamicComments != null)
            commentsRepositoryProvider(_dynamicTarget.type)
                .overrideWithValue(dynamicComments),
          if (articles != null)
            articleRepositoryProvider.overrideWithValue(articles),
          if (imageCache != null)
            originalImageRepositoryProvider.overrideWithValue(
              _OriginalImages(),
            ),
          if (articleComments case (final type, final repository))
            commentsRepositoryProvider(type).overrideWithValue(repository),
          if (messageOpener != null)
            messagePageOpenerProvider.overrideWithValue(messageOpener),
          if (externalOpener != null)
            externalLinkOpenerProvider.overrideWithValue(externalOpener),
          if (links != null)
            bilibiliLinkRepositoryProvider.overrideWithValue(links),
        ],
        child: InputTestApp.router(
          routerConfig: router,
          builder: imageCache == null
              ? null
              : (_, child) =>
                    AppImageCacheScope(cache: imageCache, child: child!),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets(
    'creator cards open the WebView after the native ACK and never replay it',
    (tester) async {
      final target = Uri.parse(
        'https://member.bilibili.com/platform/home?from=im#/home',
      );
      final opened = <Uri>[], external = <Uri>[];
      messages.entries = [
        InboxEntry(
          id: '1:2',
          title: '创作助手',
          text: '查看数据',
          userId: privateMessage.senderId,
          sessionType: 1,
          system: true,
        ),
      ];
      messages.messages = [
        PrivateMessage(
          id: 'card',
          sequence: '10',
          senderId: privateMessage.senderId,
          text: '',
          type: 16,
          kind: MessageContentKind.commonCard,
          cards: [MessageCard(title: '查看创作数据', targetUrl: target)],
        ),
      ];
      final router = await mount(
        tester,
        initialLocation: '/messages',
        externalOpener: (uri) async {
          external.add(uri);
          return true;
        },
        messageOpener: (context, uri) async {
          opened.add(uri);
          messages.counts = {};
          return true;
        },
      );
      await tester.tap(find.text('创作助手').first);
      await tester.pumpAndSettle();
      final reads = messages.unreadReads;
      await tester.tap(find.text('查看创作数据'));
      await tester.pumpAndSettle();
      expect(opened, [target]);
      expect(external, isEmpty);
      expect(messages.unreadReads, reads);
      expect(messages.marks, 1);
      expect(router.routeInformationProvider.value.uri.path, '/messages');
      expect(find.text('查看创作数据'), findsOneWidget);
    },
  );

  for (final (section, mode, width, address, target) in [
    (
      InboxSection.replies,
      WorkspaceNavigationMode.singlePage,
      760.0,
      const ArticleAddress(ArticleKind.column, '100'),
      const CommentTarget('100', CommentTargetType.article),
    ),
    (
      InboxSection.replies,
      WorkspaceNavigationMode.singlePage,
      390.0,
      const ArticleAddress(ArticleKind.column, '100'),
      const CommentTarget('100', CommentTargetType.article),
    ),
    (
      InboxSection.mentions,
      WorkspaceNavigationMode.multipleTabs,
      1200.0,
      const ArticleAddress(ArticleKind.opus, '9007199254740993'),
      const CommentTarget('456', CommentTargetType.dynamic),
    ),
    (
      InboxSection.replies,
      WorkspaceNavigationMode.singlePage,
      390.0,
      const ArticleAddress(ArticleKind.opus, '9007199254740993'),
      _dynamicTarget,
    ),
  ]) {
    testWidgets(
      '$section ${address.kind.name} notification shows the images and locates its article comment at $width',
      (tester) async {
        messages.entries = [
          InboxEntry(
            id: '999',
            title: '专栏通知',
            text: '专栏通知正文',
            targetUrl: address.webUri.replace(
              queryParameters: {
                'comment_root_id': '200',
                'comment_secondary_id': '202',
              },
            ),
          ),
        ];
        final articles = _NotificationArticles(target);
        final cache = AppImageCache(
          ImageByteCache(
            directory: () async =>
                throw const FileSystemException('memory only'),
            loader: (_, _) async => base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGMwCasA'
              'IgYIBQAbNgQJ4mDIDgAAAABJRU5ErkJggg==',
            ),
          ),
        );
        final comments = _NotificationComments(showComments: true);
        final external = <Uri>[];
        final router = await mount(
          tester,
          width: width,
          mode: mode,
          initialLocation: '/messages',
          articles: articles,
          imageCache: cache,
          articleComments: (target.type, comments),
          externalOpener: (uri) async {
            external.add(uri);
            return true;
          },
        );
        await tester.tap(
          find.byKey(ValueKey('message-section-${section.name}')),
        );
        await tester.pumpAndSettle();
        final inbox = tester.state(find.byType(MessagesScreen));
        final reads = messages.reads;
        await tester.tap(
          find.text(section == InboxSection.replies ? '查看原内容' : '专栏通知正文'),
        );
        await tester.pumpAndSettle();

        final location = router.routeInformationProvider.value.uri;
        expect(location.path, address.location);
        expect(find.byType(Dialog), findsNothing);
        expect(articles.reads, [address]);
        final article = find.byType(ArticleScreen);
        final header = find.byKey(
          const ValueKey('workspace-integrated-header'),
        );
        if (width >= 900) {
          for (final label in ['在浏览器打开', '更多操作', '调节专栏与评论宽度']) {
            expect(
              find
                  .descendant(of: header, matching: findMaterialTooltip(label))
                  .hitTestable(),
              findsOneWidget,
            );
          }
          expect(
            find.descendant(of: article, matching: findMaterialTooltip('返回')),
            findsNothing,
          );
        }
        final panel = find.descendant(
          of: article,
          matching: find.byType(CommentsPanel),
        );
        expect(tester.widget<CommentsPanel>(panel).target, target);
        expect(comments.locations, [
          (target.oid, const CommentLocation('200', replyId: '202')),
        ]);
        expect(find.text('根楼层的评论正文').hitTestable(), findsOneWidget);
        expect(find.text('被定位的回复').hitTestable(), findsOneWidget);
        expect(external, isEmpty);
        expect(articles.history, isEmpty);

        await tester.tap(findMaterialTooltip('返回评论'));
        await tester.pumpAndSettle();
        expect(find.text('被定位的回复').hitTestable(), findsNothing);
        expect(find.text('普通评论').hitTestable(), findsOneWidget);

        if (width < 900) {
          if (width >= 600) {
            expect(
              find.descendant(of: header, matching: find.text('专栏评论')),
              findsOneWidget,
            );
            expect(findMaterialTooltip('在浏览器打开'), findsNothing);
            await tester.tap(find.byKey(const ValueKey('workspace-back')));
          } else {
            expect(find.text('专栏评论').hitTestable(), findsOneWidget);
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          expect(
            router.routeInformationProvider.value.uri.path,
            address.location,
          );
          expect(find.text('专栏评论'), findsNothing);
          expect(findMaterialTooltip('在浏览器打开').hitTestable(), findsOneWidget);
        }
        final photo = find.bySemanticsLabel('查看图片 2');
        await tester.ensureVisible(photo);
        expect(
          articles.history,
          target.type == CommentTargetType.article ? [target.oid] : isEmpty,
        );
        final pixels = find.descendant(
          of: photo,
          matching: find.byType(RawImage),
        );
        for (var i = 0; i < 50; i++) {
          if (tester
              .widgetList<RawImage>(pixels)
              .any((raw) => raw.image != null)) {
            break;
          }
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(tester.widget<RawImage>(pixels).image, isNotNull);
        await tester.tap(photo);
        await tester.pumpAndSettle();
        final viewer = tester.widget<ImageViewer>(find.byType(ImageViewer));
        expect(viewer.request.images, _NotificationArticles.photos);
        expect(viewer.request.initialIndex, 1);
        await tester.tap(findMaterialTooltip('关闭图片'));
        await tester.pumpAndSettle();
        await tester.tap(
          width >= 600
              ? find.byKey(const ValueKey('workspace-back'))
              : find.descendant(
                  of: article,
                  matching: findMaterialTooltip('返回'),
                ),
        );
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/messages');
        expect(tester.state(find.byType(MessagesScreen)), same(inbox));
        expect(find.text('专栏通知正文').hitTestable(), findsOneWidget);
        expect(messages.reads, reads);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await cache.close();
      },
    );
  }

  for (final (section, mode, width, targetPath) in [
    (
      InboxSection.replies,
      WorkspaceNavigationMode.singlePage,
      390.0,
      '/100?comment_root_id=200&comment_secondary_id=202',
    ),
    (InboxSection.likes, WorkspaceNavigationMode.dualTabs, 1200.0, '/100'),
    (
      InboxSection.mentions,
      WorkspaceNavigationMode.multipleTabs,
      1200.0,
      '/456?type=2&comment_root_id=200&comment_secondary_id=202',
    ),
  ]) {
    testWidgets(
      '$section opens dynamic detail and returns to the retained inbox',
      (tester) async {
        messages.entries = [
          InboxEntry(
            id: '999',
            title: '动态通知',
            text: '通知正文',
            targetUrl: Uri.parse('https://t.bilibili.com$targetPath'),
          ),
        ];
        final dynamicRepository = _NotificationDynamics();
        final comments = _NotificationComments();
        final external = <Uri>[];
        final router = await mount(
          tester,
          width: width,
          mode: mode,
          initialLocation: '/messages',
          dynamics: dynamicRepository,
          dynamicComments: comments,
          externalOpener: (uri) async {
            external.add(uri);
            return true;
          },
        );
        if (mode == WorkspaceNavigationMode.multipleTabs) {
          router.go('/history');
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('workspace-integrated-header')),
              matching: find.text('观看历史'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: find.byType(HistoryScreen),
              matching: find.text('观看历史'),
            ),
            findsNothing,
          );
          expect(
            find.byKey(const ValueKey('history-search')).hitTestable(),
            findsOneWidget,
          );
          router.go('/messages');
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.byKey(ValueKey('message-section-${section.name}')),
        );
        await tester.pumpAndSettle();
        final inbox = tester.state(find.byType(MessagesScreen));
        final reads = messages.reads;
        await tester.tap(
          find.text(section == InboxSection.replies ? '查看原内容' : '通知正文'),
        );
        await tester.pumpAndSettle();
        final byResourceId = section == InboxSection.mentions;
        final location = router.routeInformationProvider.value.uri;
        expect(
          location.path,
          byResourceId ? '/dynamic/resource/456' : '/dynamic/100',
        );
        expect(dynamicRepository.reads, [
          byResourceId ? ('456', true) : ('100', false),
        ]);
        expect(external, isEmpty);
        if (section == InboxSection.likes) {
          expect(find.text('原动态正文').hitTestable(), findsOneWidget);
          expect(comments.locations, isEmpty);
        } else {
          expect(comments.locations, [
            ('456', const CommentLocation('200', replyId: '202')),
          ]);
          expect(find.text('被定位的回复').hitTestable(), findsOneWidget);
          await tester.tap(findMaterialTooltip('返回评论'));
          await tester.pumpAndSettle();
        }
        final localBack = find.byKey(const ValueKey('dynamic-detail-back'));
        expect(localBack, width >= 600 ? findsNothing : findsOneWidget);
        await tester.tap(
          width >= 600
              ? find.byKey(const ValueKey('workspace-back'))
              : localBack,
        );
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/messages');
        expect(tester.state(find.byType(MessagesScreen)), same(inbox));
        expect(find.text('通知正文').hitTestable(), findsOneWidget);
        expect(messages.reads, reads);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets('opens an inline reply short link in ${mode.name}', (
      tester,
    ) async {
      const url = 'b23.tv/ArticleToken';
      const address = ArticleAddress(ArticleKind.column, '100');
      const target = CommentTarget('100', CommentTargetType.article);
      messages.entries = const [
        InboxEntry(id: '999', title: '含链接的回复', text: '专栏见 $url。'),
      ];
      final external = <Uri>[];
      final links = _ReplyContentLinks();
      final articles = _NotificationArticles(target);
      final router = await mount(
        tester,
        mode: mode,
        initialLocation: '/messages',
        articles: articles,
        articleComments: (target.type, _NotificationComments()),
        links: links,
        externalOpener: (uri) async {
          external.add(uri);
          return true;
        },
      );
      await tester.tap(find.byKey(const ValueKey('message-section-replies')));
      await tester.pumpAndSettle();
      final inbox = tester.state(find.byType(MessagesScreen));
      final link = find.textRange.ofSubstring(url);
      final inboxLocation = router.routeInformationProvider.value.uri;

      final range = link.evaluate().single;
      final paragraph = range.renderObject;
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: range.textRange.start,
          extentOffset: range.textRange.end,
        ),
      );
      await tester.tapAt(
        paragraph.localToGlobal(boxes.first.toRect().center),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri, inboxLocation);
      expect(articles.reads, isEmpty);
      expect(articles.history, isEmpty);

      if (mode == WorkspaceNavigationMode.multipleTabs) {
        expect(links.reads, [Uri.parse('https://$url')]);
        await tester.tap(find.text('专栏 · 100').hitTestable());
      } else {
        expect(links.reads, isEmpty);
        await tester.tapOnText(link);
      }
      await tester.pumpAndSettle();
      expect(links.reads, [Uri.parse('https://$url')]);
      expect(router.routeInformationProvider.value.uri.path, address.location);
      expect(articles.reads, [address]);
      expect(articles.history, ['100']);
      expect(external, isEmpty);

      if (mode == WorkspaceNavigationMode.multipleTabs) {
        await tester.tap(find.text('我的消息').hitTestable().first);
      } else {
        await tester.tap(find.byKey(const ValueKey('workspace-back')));
      }
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/messages');
      expect(findMaterialTooltip('在浏览器打开'), findsNothing);
      expect(tester.state(find.byType(MessagesScreen)), same(inbox));
      expect(tester.takeException(), isNull);
    });
  }

  Future<void> select(WidgetTester tester, String label) async {
    final target = find
        .descendant(
          of: find.byKey(const ValueKey('account-tab-strip')),
          matching: find.text(label),
        )
        .first;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'My tabs stay between the profile and content across layout changes',
    (tester) async {
      final router = await mount(
        tester,
        initialLocation: '/me?section=watchLater',
      );
      final strip = find.byKey(const ValueKey('account-tab-strip'));
      final header = find.byKey(const ValueKey('workspace-integrated-header'));
      final profile = find.byKey(const ValueKey('account-collapsing-profile'));
      final page = tester.state(find.byType(AccountScreen));
      final pages = find.byKey(const ValueKey('account-content-pages'));
      final pager = tester.element(pages);

      void check(AccountContentTab selected, {required bool wide}) {
        expect(tester.state(find.byType(AccountScreen)), same(page));
        expect(tester.element(pages), same(pager));
        expect(strip, findsOneWidget);
        expect(find.descendant(of: header, matching: strip), findsNothing);
        expect(tester.getRect(strip).top, tester.getRect(profile).bottom);
        expect(tester.getRect(pages).top, tester.getRect(strip).bottom + 1);
        final tabs = tester.widget<PagingTabStrip<AccountContentTab>>(
          find.byType(PagingTabStrip<AccountContentTab>),
        );
        expect(tabs.value, selected);
        expect(tabs.filledSelection, wide);
        expect(tabs.progress?.value, selected.index.toDouble());
        if (wide) {
          expect(
            find.descendant(of: header, matching: find.text('我的')),
            findsOneWidget,
          );
          expect(
            tester.getTopLeft(profile).dy,
            tester.getBottomLeft(header).dy,
          );
          expect(
            tester.getRect(find.byType(PagingTabStrip<AccountContentTab>)).left,
            tester.getRect(profile).left + 16,
          );
        }
      }

      check(AccountContentTab.watchLater, wide: true);
      await select(tester, '我的收藏');
      expect(
        router.routeInformationProvider.value.uri.queryParameters['section'],
        'favorites',
      );
      check(AccountContentTab.favorites, wide: true);
      router.go('/');
      await tester.pumpAndSettle();
      router.go('/me');
      await tester.pumpAndSettle();
      check(AccountContentTab.favorites, wide: true);
      tester.view.physicalSize = const Size(390, 820);
      await tester.pumpAndSettle();
      check(AccountContentTab.favorites, wide: false);
      expect(home.queries.map((q) => q.section), ['全部', '默认收藏夹', '默认收藏夹']);
      await select(tester, '历史记录');
      tester.view.physicalSize = const Size(1200, 820);
      await tester.pumpAndSettle();
      check(AccountContentTab.history, wide: true);
      expect(history.loads, 1);
      expect(tester.takeException(), isNull);
    },
  );

  Future<void> openAccountTab(
    WidgetTester tester,
    AccountContentTab tab,
  ) async {
    if (findMaterialTooltip('我的账号').evaluate().isEmpty) {
      await tester.tap(
        find.byKey(const ValueKey('workspace-nav-home')).evaluate().isNotEmpty
            ? find.byKey(const ValueKey('workspace-nav-home'))
            : find.byKey(const ValueKey('workspace-bottom-home')),
      );
      await tester.pumpAndSettle();
    }
    await tester.tap(findMaterialTooltip('我的账号'));
    await tester.pumpAndSettle();
    final item = find.descendant(
      of: find.byType(AccountMenu),
      matching: find.text(tab.label),
    );
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(find.byType(AccountMenu), findsNothing);
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final width in [390.0, 1200.0]) {
      testWidgets('account menu opens retained My tabs at $width in $mode', (
        tester,
      ) async {
        final router = await mount(
          tester,
          width: width,
          mode: mode,
          initialLocation: '/',
          showAccountMenu: true,
        );
        State? account;
        var watchLaterVisited = false;
        for (final tab in [
          AccountContentTab.watchLater,
          AccountContentTab.favorites,
          AccountContentTab.history,
          AccountContentTab.watchLater,
        ]) {
          await openAccountTab(tester, tab);
          final uri = router.routeInformationProvider.value.uri;
          expect(uri.path, '/me');
          expect(uri.queryParameters['section'], tab.name);
          final state = tester.state(find.byType(AccountScreen));
          if (account == null) {
            account = state;
          } else {
            expect(state, same(account));
          }
          expect(
            tester
                .widget<PagingTabStrip<AccountContentTab>>(
                  find.byType(PagingTabStrip<AccountContentTab>),
                )
                .value,
            tab,
          );
          if (tab == AccountContentTab.watchLater) {
            if (!watchLaterVisited) {
              await tester.tap(find.text('未看完'));
              await tester.pumpAndSettle();
              watchLaterVisited = true;
            }
            expect(find.text('稍后再看·未看完'), findsOneWidget);
          }
        }
        expect(history.loads, 1);
        expect(
          home.queries
              .where((query) => query.channel == HomeChannel.watchLater)
              .map((query) => query.section),
          ['全部', '未看完', '未看完'],
        );

        // A route can also change the selected tab while My stays visible.
        await select(tester, '我的收藏');
        expect(
          router.routeInformationProvider.value.uri.queryParameters['section'],
          'favorites',
        );
        router.go('/me?section=watchLater');
        await tester.pumpAndSettle();
        expect(find.text('稍后再看·未看完'), findsOneWidget);
        await openAccountTab(tester, AccountContentTab.watchLater);
        expect(tester.state(find.byType(AccountScreen)), same(account));
        expect(find.text('稍后再看·未看完'), findsOneWidget);
        if (mode == WorkspaceNavigationMode.multipleTabs) {
          expect(
            find.byKey(const ValueKey('workspace-tab-home')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('workspace-tab-tab-1')),
            findsNothing,
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }

  testWidgets(
    'the settings directory stays scrollable when it barely exceeds the viewport',
    (tester) async {
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        top: 32,
        bottom: 24,
      );
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await mount(tester, width: 390, mode: WorkspaceNavigationMode.singlePage);
      await tester.tap(find.byKey(const ValueKey('account-open-settings')));
      await tester.pumpAndSettle();
      final directory = find.byKey(
        const PageStorageKey('settings-index-false'),
      );
      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: directory, matching: find.byType(Scrollable)),
          )
          .position;
      // Leave less overflow than the bottom bar, regardless of font metrics.
      tester.view.physicalSize = Size(
        390,
        tester.view.physicalSize.height + position.maxScrollExtent - 32,
      );
      await tester.pumpAndSettle();
      expect(position.maxScrollExtent, closeTo(32, .1));
      final viewport = position.viewportDimension;

      final platform = Theme.of(tester.element(directory)).platform;
      Future<void> scroll(double dy) async {
        if (platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS) {
          await tester.drag(directory, Offset(0, -dy));
        } else {
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(directory),
              scrollDelta: Offset(0, dy),
            ),
          );
        }
        await tester.pumpAndSettle();
      }

      await scroll(100);
      expect(position.pixels, closeTo(32, .1));
      expect(position.viewportDimension, viewport);
      expect(bar.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-category-about')).hitTestable(),
        findsOneWidget,
      );
      await scroll(-100);
      expect(position.pixels, closeTo(0, .1));
      expect(bar.hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'a long settings directory and its details both allow bar collapse',
    (tester) async {
      await mount(tester, width: 390, initialLocation: '/settings');
      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final directory = find.byKey(
        const PageStorageKey('settings-index-false'),
      );
      tester.view.physicalSize = const Size(390, 640);
      await tester.pumpAndSettle();
      expect(find.byType(BackButton), findsNothing);
      await tester.drag(directory, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);

      await tester.tap(
        find.byKey(const ValueKey('settings-category-playback')),
      );
      await tester.pumpAndSettle();
      final detail = find.byKey(const PageStorageKey('settings-playback'));
      expect(bar.hitTestable(), findsOneWidget);
      await tester.drag(detail, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(directory.hitTestable(), findsOneWidget);
      expect(bar.hitTestable(), findsOneWidget);
      await tester.drag(directory, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'settings keeps a single return action across resizing in ${mode.name}',
      (tester) async {
        final router = await mount(
          tester,
          width: 1200,
          mode: mode,
          initialLocation: '/settings?returnTo=%2Fme%3Fsection%3DwatchLater',
        );
        final header = find.byKey(
          const ValueKey('workspace-integrated-header'),
        );
        final back = find.byKey(const ValueKey('workspace-back'));
        await tester.tap(find.byKey(const ValueKey('settings-category-cache')));
        await tester.pumpAndSettle();
        for (final width in [1200.0, 390.0, 1200.0]) {
          tester.view.physicalSize = Size(width, 820);
          await tester.pumpAndSettle();
          expect(
            find.byType(BackButton),
            width < 600 ? findsOneWidget : findsNothing,
          );
          expect(
            find.descendant(of: header, matching: back),
            width >= 600 ? findsOneWidget : findsNothing,
          );
          expect(
            router
                .routeInformationProvider
                .value
                .uri
                .queryParameters['section'],
            'cache',
          );
        }
        await tester.tap(back);
        await tester.pumpAndSettle();
        final location = router.routeInformationProvider.value.uri;
        expect(location.path, '/me');
        expect(location.queryParameters['section'], 'watchLater');
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'narrow settings has one back button and returns to the My section in ${mode.name}',
      (tester) async {
        final router = await mount(
          tester,
          width: 390,
          mode: mode,
          initialLocation: '/me?section=watchLater',
        );
        final openSettings = find.byKey(
          const ValueKey('account-open-settings'),
        );
        final back = find.byWidgetPredicate(
          (widget) =>
              widget is BackButton ||
              widget.key == const ValueKey('workspace-back'),
        );
        for (final systemBack in [false, true]) {
          await tester.tap(openSettings);
          await tester.pumpAndSettle();
          final cache = find.byKey(const ValueKey('settings-category-cache'));
          await tester.ensureVisible(cache);
          await tester.pumpAndSettle();
          await tester.tap(cache);
          await tester.pumpAndSettle();
          Future<void> goBack() async {
            expect(back, findsOneWidget);
            if (systemBack) {
              await tester.binding.handlePopRoute();
            } else {
              await tester.tap(back);
            }
            await tester.pumpAndSettle();
          }

          await goBack();
          expect(cache.hitTestable(), findsOneWidget);
          expect(router.routeInformationProvider.value.uri.path, '/settings');
          await goBack();
          final location = router.routeInformationProvider.value.uri;
          expect(location.path, '/me');
          expect(location.queryParameters['section'], 'watchLater');
        }
        router.go('/settings');
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(back, findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  for (final tab in AccountContentTab.values) {
    testWidgets('My deep link lazily opens ${tab.name}', (tester) async {
      await mount(tester, initialLocation: '/me?section=${tab.name}');
      expect(
        tester
            .widget<PagingTabStrip<AccountContentTab>>(
              find.byType(PagingTabStrip<AccountContentTab>),
            )
            .value,
        tab,
      );
      expect(history.loads, tab == AccountContentTab.history ? 1 : 0);
      expect(
        downloads.initializations,
        tab == AccountContentTab.downloads ? 1 : 0,
      );
      expect(
        home.queries,
        hasLength(
          tab == AccountContentTab.watchLater ||
                  tab == AccountContentTab.favorites
              ? 1
              : 0,
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('account content stays inline and retained at $width', (
      tester,
    ) async {
      final router = await mount(tester, width: width);
      final accountState = tester.state(find.byType(AccountScreen));
      expect(history.loads, 1);
      expect(home.queries, isEmpty);
      expect(downloads.initializations, 0);
      final historyView = tester.widget<CustomScrollView>(
        find.descendant(
          of: find.byType(HistoryScreen),
          matching: find.byType(CustomScrollView),
        ),
      );
      historyView.controller!.jumpTo(240);
      await tester.pump();

      await select(tester, '稍后再看');
      expect(home.queries.last.channel, HomeChannel.watchLater);
      await tester.tap(find.text('未看完'));
      await tester.pumpAndSettle();
      expect(home.queries.last.section, '未看完');

      await select(tester, '我的收藏');
      expect(home.queries.last.channel, HomeChannel.favorites);
      await tester.tap(find.text('我创建的收藏夹'));
      await tester.pumpAndSettle();
      expect(home.queries.last.section, '我创建的收藏夹');

      await select(tester, '下载');
      expect(find.byType(DownloadsScreen), findsOneWidget);
      expect(downloads.initializations, 1);
      final queueTab = find.widgetWithText(TextButton, '队列');
      final completedTab = find.widgetWithText(TextButton, '已完成');
      final refresh = find.byTooltip('刷新下载');
      final settings = find.byTooltip('下载设置');
      final tabCenter = tester.getCenter(queueTab).dy;
      expect(tester.getCenter(completedTab).dy, tabCenter);
      expect(tester.getCenter(refresh).dy, tabCenter);
      expect(tester.getCenter(settings).dy, tabCenter);
      expect(
        tester.getTopLeft(refresh).dx,
        greaterThanOrEqualTo(tester.getTopRight(completedTab).dx),
      );
      await tester.tap(find.text('已完成'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(DownloadsScreen),
          matching: find.byType(TextField),
        ),
        '保留下载筛选',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      final loaded = home.queries.length;
      // Starting at My exercises insertion of the feed before the retained
      // account branch, where keys must belong to the outer retained wrapper.
      router.go('/?channel=bangumi&section=时间表');
      await tester.pumpAndSettle();
      final feedState = tester.state(find.byType(FeedScreen));
      final feedLoads = home.queries.length;
      final historyLoads = history.loads;
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(home.queries.length, feedLoads + 1);
      expect(home.queries.last.channel, HomeChannel.bangumi);
      expect(history.loads, historyLoads);
      expect(downloads.refreshes, 0);
      final feedScroll = tester
          .widget<CustomScrollView>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is CustomScrollView &&
                  widget.key is PageStorageKey<String> &&
                  (widget.key as PageStorageKey<String>).value.startsWith(
                    'home-bangumi-时间表-',
                  ),
            ),
          )
          .controller!;
      expect(feedScroll.position.maxScrollExtent, greaterThan(360));
      feedScroll.jumpTo(360);
      await tester.pumpAndSettle();
      expect(feedScroll.offset, 360);
      router.go('/me');
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(AccountScreen)), same(accountState));
      expect(find.text('保留下载筛选'), findsOneWidget);
      final beforeAccountRefresh = home.queries.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(downloads.refreshes, 1);
      expect(home.queries.length, beforeAccountRefresh);

      await select(tester, '历史记录');
      expect(historyView.controller!.offset, 240);
      expect(history.loads, 2);
      expect(home.queries.length, beforeAccountRefresh);
      await select(tester, '稍后再看');
      expect(find.text('稍后再看·未看完'), findsOneWidget);
      await select(tester, '我的收藏');
      expect(find.text('我的收藏·我创建的收藏夹'), findsOneWidget);
      await select(tester, '下载');
      expect(find.text('保留下载筛选'), findsOneWidget);
      expect(
        home.queries.skip(beforeAccountRefresh).map((query) => query.section),
        ['未看完', '我创建的收藏夹'],
      );
      expect(home.queries.length, greaterThan(loaded));
      router.go('/?channel=bangumi&section=时间表');
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(FeedScreen)), same(feedState));
      expect(feedScroll.offset, 360);
      expect(home.queries.length, beforeAccountRefresh + 2);
      router.go('/me');
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(AccountScreen)), same(accountState));
      expect(find.text('保留下载筛选'), findsOneWidget);
      expect(router.routeInformationProvider.value.uri.path, '/me');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('refresh targets only the selected inline account tab', (
    tester,
  ) async {
    await mount(tester);
    await select(tester, '稍后再看');
    await tester.tap(find.text('未看完'));
    await tester.pumpAndSettle();
    final initialHome = home.queries.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(home.queries.length, initialHome + 1);
    expect(home.queries.last.section, '未看完');
    expect(home.queries.where((query) => query.section == '全部'), hasLength(1));
    expect(history.loads, 1);
    await select(tester, '下载');
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(downloads.refreshes, 1);
    expect(history.loads, 1);
    expect(home.queries.length, initialHome + 1);
    await select(tester, '历史记录');
    expect(history.loads, 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(history.loads, 3);
    expect(downloads.refreshes, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('desktop primary My uses the pinned home tab in multiple mode', (
    tester,
  ) async {
    await mount(tester, mode: WorkspaceNavigationMode.multipleTabs);
    final account = tester.state(find.byType(AccountScreen));
    await select(tester, '稍后再看');
    await tester.tap(find.text('未看完'));
    await tester.pumpAndSettle();
    for (var visit = 0; visit < 2; visit++) {
      await tester.tap(find.byKey(const ValueKey('workspace-nav-home')));
      await tester.pumpAndSettle();
      expect(find.byType(FeedScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace-nav-mine')));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(AccountScreen)), same(account));
      expect(find.text('稍后再看·未看完'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-home')), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
      expect(
        find.byKey(const ValueKey('close-workspace-tab-home')),
        findsNothing,
      );
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('legacy root routes normalize ranking and live sections', (
    tester,
  ) async {
    final router = await mount(
      tester,
      initialLocation: '/?channel=ranking&category=17&tab=home',
    );
    var uri = router.routeInformationProvider.value.uri;
    expect(uri.queryParameters['channel'], 'popular');
    expect(uri.queryParameters['section'], '排行榜');
    expect(uri.queryParameters['category'], '17');
    expect(uri.queryParameters['tab'], 'home');
    var feed = tester.widget<FeedScreen>(find.byType(FeedScreen));
    expect(feed.channel, HomeChannel.popular);
    expect(feed.initialSection, '排行榜');
    router.go('/?channel=live&section=全部分区&tab=home');
    await tester.pumpAndSettle();
    uri = router.routeInformationProvider.value.uri;
    expect(uri.queryParameters['section'], '推荐直播');
    feed = tester.widget<FeedScreen>(find.byType(FeedScreen));
    expect(feed.initialSection, '推荐直播');
    expect(feed.showLiveSectionTabs, isFalse);
    tester.view.physicalSize = const Size(390, 820);
    await tester.pumpAndSettle();
    feed = tester.widget<FeedScreen>(find.byType(FeedScreen));
    expect(feed.showLiveSectionTabs, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('wide tab alignment follows settings across retained pages', (
    tester,
  ) async {
    final router = await mount(
      tester,
      width: 1440,
      initialLocation: '/downloads',
    );
    final settings = find.byKey(const ValueKey('settings-pages'));
    final categories = find.byType(PagingTabStrip<SettingsCategory>);
    final downloadPage = find.byType(DownloadsScreen);
    final queue = find.byType(PagingTabStrip<bool>);
    final heading = find.byKey(const ValueKey('workspace-page-heading'));
    final refresh = find.byTooltip('刷新下载');
    final reset = find.byKey(const ValueKey('reset-settings'));
    final originalRefresh = tester.getRect(refresh);
    expect(tester.getRect(queue).left, tester.getRect(downloadPage).left + 10);
    await tester.tap(find.text('已完成'));
    await tester.pumpAndSettle();
    final filter = find.descendant(
      of: downloadPage,
      matching: find.byType(TextField),
    );
    await tester.enterText(filter, '测试筛选');
    FocusManager.instance.primaryFocus?.unfocus();

    router.go('/settings?section=danmaku');
    await tester.pumpAndSettle();
    final originalReset = tester.getRect(reset);
    final originalTitle = tester.getRect(heading);
    final directory = find.byKey(const ValueKey('settings-category-layout'));
    final initialPosition = tester.getRect(directory);
    expect(tester.getRect(categories).left, tester.getRect(settings).left + 10);
    await tester.tap(directory);
    await tester.pumpAndSettle();
    final center = find.widgetWithText(ChoiceChip, '居中');
    await tester.ensureVisible(center);
    await tester.pumpAndSettle();
    await tester.tap(center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-category-danmaku')));
    await tester.pumpAndSettle();
    expect(tester.getCenter(categories).dx, tester.getCenter(settings).dx);
    expect(tester.getRect(directory), initialPosition);
    expect(tester.getRect(heading), originalTitle);
    expect(tester.getRect(reset), originalReset);

    router.go('/downloads');
    await tester.pumpAndSettle();
    expect(tester.getCenter(queue).dx, tester.getCenter(downloadPage).dx);
    expect(tester.widget<PagingTabStrip<bool>>(queue).value, isTrue);
    expect(tester.widget<TextField>(filter).controller?.text, '测试筛选');
    expect(tester.getRect(refresh), originalRefresh);
    expect(downloads.initializations, 1);

    router.go('/me?section=downloads');
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byType(PagingTabStrip<AccountContentTab>)).dx,
      tester.getCenter(find.byType(AccountScreen)).dx,
    );
    expect(tester.widget<PagingTabStrip<bool>>(queue).filledSelection, isFalse);
    expect(tester.getRect(queue).left, tester.getRect(downloadPage).left + 10);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('alignment only moves horizontal message categories', (
    tester,
  ) async {
    await mount(tester, width: 900, initialLocation: '/messages');
    final messages = find.byType(MessagesScreen);
    final controller = ProviderScope.containerOf(
      tester.element(messages),
      listen: false,
    ).read(settingsControllerProvider.notifier);
    final heading = find.byKey(const ValueKey('workspace-page-heading'));
    final strip = find.byKey(const ValueKey('message-section-strip'));
    final fans = findMaterialTooltip('新增粉丝');
    final title = tester.getRect(heading);
    final action = tester.getRect(fans);
    expect(tester.getRect(strip).left, tester.getRect(messages).left);
    await controller.setWideTabAlignment(WideTabAlignment.center);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(strip).dx,
      closeTo(tester.getCenter(messages).dx, .1),
    );
    expect(tester.getRect(heading), title);
    expect(tester.getRect(fans), action);

    tester.view.physicalSize = const Size(1280, 820);
    await tester.pumpAndSettle();
    final sidebar = find.byKey(const ValueKey('message-sidebar'));
    final rail = tester.getRect(sidebar);
    final wideTitle = tester.getRect(heading);
    await controller.setWideTabAlignment(WideTabAlignment.left);
    await tester.pumpAndSettle();
    expect(strip, findsNothing);
    expect(tester.getRect(sidebar), rail);
    expect(tester.getRect(heading), wideTitle);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('messages downloads and settings retain one primary workspace', (
    tester,
  ) async {
    final router = await mount(
      tester,
      mode: WorkspaceNavigationMode.multipleTabs,
      initialLocation: '/messages?talker=2',
    );
    final inboxState = tester.state(find.byType(MessagesScreen));
    final inboxScope = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    expect(
      inboxScope.read(messagesControllerProvider).selected?.userId?.value,
      '2',
    );
    expect(
      router.routeInformationProvider.value.uri.queryParameters['talker'],
      isNull,
    );
    await tester.enterText(find.widgetWithText(TextField, '输入私信消息'), '保留根消息草稿');
    FocusManager.instance.primaryFocus?.unfocus();
    router.go('/downloads');
    await tester.pumpAndSettle();
    final downloadsPage = tester.element(find.byType(DownloadsScreen));
    final downloadSearch = find.descendant(
      of: find.byType(DownloadsScreen),
      matching: find.byType(TextField),
    );
    final searchController = tester
        .widget<TextField>(downloadSearch)
        .controller;
    await tester.enterText(downloadSearch, '保留根下载筛选');
    FocusManager.instance.primaryFocus?.unfocus();
    router.go('/settings?section=shortcuts');
    await tester.pumpAndSettle();
    final settingsState = tester.state(find.byType(SettingsScreen));
    await tester.tap(find.byKey(const ValueKey('settings-category-playback')));
    await tester.pumpAndSettle();
    final messageReads = messages.reads;
    final downloadRefreshes = downloads.refreshes;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(messages.reads, messageReads);
    expect(downloads.refreshes, downloadRefreshes);
    router.go('/?channel=bangumi');
    await tester.pumpAndSettle();
    final feedLoads = home.queries.length;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(home.queries.length, feedLoads + 1);
    expect(messages.reads, messageReads);
    expect(downloads.refreshes, downloadRefreshes);
    router.go('/messages');
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(MessagesScreen)), same(inboxState));
    expect(
      ProviderScope.containerOf(tester.element(find.byType(MessagesScreen))),
      same(inboxScope),
    );
    expect(find.text('保留根消息草稿'), findsOneWidget);
    final beforeMessagesRefresh = home.queries.length;
    final beforeMessageMarks = messages.marks;
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    // Explicit refresh reloads the displayed thread. Its ACK does not reload the inbox.
    expect(messages.marks, beforeMessageMarks + 1);
    expect(messages.reads, messageReads + 1);
    expect(home.queries.length, beforeMessagesRefresh);
    expect(downloads.refreshes, downloadRefreshes);
    router.go('/downloads');
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(DownloadsScreen)), same(downloadsPage));
    expect(
      tester.widget<TextField>(downloadSearch).controller,
      same(searchController),
    );
    expect(find.text('保留根下载筛选'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(downloads.refreshes, downloadRefreshes + 1);
    expect(messages.reads, messageReads + 1);
    await tester.tap(find.byKey(const ValueKey('workspace-nav-settings')));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(SettingsScreen)), same(settingsState));
    expect(
      tester.widget<SettingsScreen>(find.byType(SettingsScreen)).category?.name,
      'playback',
    );
    expect(find.byKey(const ValueKey('workspace-tab-home')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
    expect(downloads.initializations, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an account epoch resets all visited private root branches', (
    tester,
  ) async {
    final auth = _AuthRepository(true);
    var epoch = 1;
    final router = await mount(tester, auth: auth, epoch: () => epoch);
    final oldAccount = tester.state(find.byType(AccountScreen));
    await select(tester, '稍后再看');
    await tester.tap(find.text('未看完'));
    await tester.pumpAndSettle();
    router.go('/?channel=bangumi');
    await tester.pumpAndSettle();
    final oldFeed = tester.state(find.byType(FeedScreen));
    router.go('/messages?talker=2');
    await tester.pumpAndSettle();
    final messageRead = messages.threadRead;
    expect(messageRead, isNotNull);
    router.go('/me');
    await tester.pumpAndSettle();
    epoch++;
    auth.notifySession();
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(AccountScreen)), isNot(same(oldAccount)));
    expect(find.byType(HistoryScreen), findsOneWidget);
    expect(history.loads, 2);
    expect(find.byType(FeedScreen, skipOffstage: false), findsNothing);
    expect(find.byType(MessagesScreen, skipOffstage: false), findsNothing);
    expect(messageRead!.isCancelled, isTrue);
    router.go('/?channel=bangumi');
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(FeedScreen)), isNot(same(oldFeed)));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'guest account tabs keep downloads accessible without cloud reads',
    (tester) async {
      final router = await mount(tester, width: 390, signedIn: false);
      expect(find.text('登录后可查看历史记录'), findsOneWidget);
      await select(tester, '稍后再看');
      expect(find.text('登录后可查看稍后再看'), findsOneWidget);
      await select(tester, '我的收藏');
      expect(find.text('登录后可查看我的收藏'), findsOneWidget);
      await select(tester, '下载');
      expect(find.text('还没有下载任务'), findsOneWidget);
      expect(history.loads, 0);
      expect(home.queries, isEmpty);
      expect(downloads.initializations, 1);
      expect(router.routeInformationProvider.value.uri.path, '/me');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

final class _SettingsRepository implements SettingsRepository {
  const _SettingsRepository(this.mode);
  final WorkspaceNavigationMode mode;
  @override
  Future<AppSettings> load() async =>
      AppSettings.defaults(navigationMode: mode);
  @override
  Future<void> save(AppSettings settings) async {}
}

final class _AuthRepository extends Fake implements AuthRepository {
  _AuthRepository(this.signedIn);
  final bool signedIn;
  final _changes = StreamController<AuthState>.broadcast(sync: true);
  @override
  AuthState get current => signedIn
      ? AuthState(status: AuthStatus.signedIn, mid: '1', userName: '测试账号')
      : const AuthState();
  @override
  Stream<AuthState> get changes => _changes.stream;

  void notifySession() => _changes.add(current);
  Future<void> dispose() => _changes.close();
}

final class _NotificationDynamics extends DynamicRepositoryFake {
  final reads = <(String, bool)>[];

  @override
  Future<DynamicPost> detail(
    String id,
    RequestCancellation cancellation, {
    bool byResourceId = false,
  }) async {
    reads.add((id, byResourceId));
    return DynamicPost(id: '100', text: '原动态正文', commentTarget: _dynamicTarget);
  }
}

final class _OriginalImages extends Fake implements OriginalImageRepository {}

final class _ReplyContentLinks implements BilibiliLinkRepository {
  final reads = <Uri>[];

  @override
  Future<String?> resolve(
    Uri uri, {
    required RequestCancellation cancellation,
  }) async {
    reads.add(uri);
    return '/article/100';
  }
}

final class _NotificationArticles extends Fake implements ArticleRepository {
  static final photos = [
    Uri.https('i0.hdslb.com', '/bfs/new_dyn/first.jpg'),
    Uri.https('i0.hdslb.com', '/bfs/new_dyn/second.png'),
  ];
  @override
  Future<ArticleStats> viewInfo(
    String cvId,
    RequestCancellation cancellation,
  ) async => const ArticleStats();
  _NotificationArticles(this.target);
  final CommentTarget target;
  final reads = <ArticleAddress>[];
  final history = <String>[];

  @override
  Future<void> reportHistory(
    String cvId,
    RequestCancellation cancellation,
  ) async {
    history.add(cvId);
  }

  @override
  Future<ArticleDocument> read(
    ArticleAddress address,
    RequestCancellation cancellation,
  ) async {
    reads.add(address);
    return ArticleDocument(
      url: address.webUri,
      title: '通知原专栏',
      blocks: [
        for (final photo in photos)
          ArticleBlock(ArticleBlockKind.image, image: photo, aspectRatio: 2),
      ],
      commentTarget: target,
      commentCount: 2,
    );
  }
}

final class _NotificationComments extends Fake
    implements CommentsRepository, CommentLocationRepository {
  _NotificationComments({this.showComments = false});

  final bool showComments;
  final locations = <(String, CommentLocation)>[];

  @override
  String get accountScope => 'user:7';
  @override
  int get sessionEpoch => 1;

  @override
  Future<CommentPage> load(
    String oid,
    int page,
    CommentSort sort,
    RequestCancellation cancellation, {
    String? cursor,
  }) async => CommentPage(
    items: showComments
        ? const [CommentEntry(id: '203', author: '读者', message: '普通评论')]
        : const [],
    hasMore: false,
  );

  @override
  Future<LocatedCommentThread> locate(
    String oid,
    CommentLocation location,
    RequestCancellation cancellation,
  ) async {
    locations.add((oid, location));
    return const LocatedCommentThread(
      root: CommentEntry(id: '200', author: '评论作者', message: '根楼层的评论正文'),
      page: CommentPage(
        items: [
          CommentEntry(
            id: '202',
            author: '回复作者',
            message: '被定位的回复',
            rootId: '200',
          ),
        ],
        hasMore: false,
      ),
      pageNumber: 1,
    );
  }
}

final class _HistoryRepository implements LibraryRepository {
  int loads = 0;
  @override
  String get accountScope => 'user:1';
  @override
  Future<WatchHistoryPage> loadHistory({
    HistoryCategory category = HistoryCategory.all,
    String keyword = '',
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    loads++;
    return WatchHistoryPage([
      for (var index = 0; index < 24; index++)
        WatchHistoryEntry(
          video: VideoSummary(
            id: VideoId('BV12345678${index.toString().padLeft(2, '0')}'),
            title: '历史第 $index 条',
            coverUrl: '',
            author: '作者',
            duration: const Duration(minutes: 2),
          ),
          part: VideoPart(
            cid: '$index',
            page: 1,
            title: '视频',
            duration: const Duration(minutes: 2),
          ),
          position: const Duration(seconds: 30),
          watchedAt: DateTime(2026, 10, 25),
        ),
    ], hasMore: false);
  }
}

final class _HomeRepository implements HomeRepository {
  final queries = <HomeQuery>[];
  @override
  String get accountScope => 'user:1';
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    queries.add(query);
    return HomePage([
      for (
        var index = 0;
        index < (query.channel == HomeChannel.bangumi ? 24 : 1);
        index++
      )
        HomeEntry(
          id: '${query.section}-$index',
          title: '${query.channel.label}·${query.section}',
          kind: HomeEntryKind.video,
          coverUrl: query.channel == HomeChannel.bangumi ? Uri() : null,
          bvid: 'BV12345678${index.toString().padLeft(2, '0')}',
        ),
    ], hasMore: false);
  }
}

final class _FeedRepository extends Fake implements FeedRepository {
  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) async => const PageResult(items: [], hasMore: false);
}

final class _DownloadRepository extends Fake implements DownloadRepository {
  int initializations = 0;
  int refreshes = 0;
  @override
  DownloadQueueState get current => DownloadQueueState(initialized: true);
  @override
  Stream<DownloadQueueState> get changes => const Stream.empty();
  @override
  Future<void> initialize() async => initializations++;
  @override
  Future<void> refresh() async => refreshes++;
}
