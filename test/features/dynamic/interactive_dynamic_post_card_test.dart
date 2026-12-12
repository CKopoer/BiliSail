import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/core/presentation/television_scope.dart';

import 'dart:async';
import 'dart:convert';

import 'package:bilisail/shared/ui/television_card_focus.dart';

import 'package:bilisail/domain/comment_target.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/image_viewer/application/image_viewer_controller.dart';
import 'package:bilisail/features/image_viewer/domain/original_image.dart';
import 'package:bilisail/shared/ui/image_viewer.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:bilisail/features/comments/domain/comments_repository.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/comments/application/comments_controller.dart';
import 'package:bilisail/shared/ui/comments_panel.dart';
import 'package:bilisail/shared/ui/comment_rich_content.dart';
import 'package:bilisail/shared/ui/network_avatar.dart';
import 'package:bilisail/features/dynamic/application/dynamic_actions_controller.dart';
import 'package:bilisail/features/dynamic/domain/dynamic_repository.dart';
import 'package:bilisail/shared/ui/dynamic_post_interactions.dart';
import 'package:bilisail/shared/ui/dynamic_detail_layout.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/dynamic_fakes.dart';
import '../../support/input_test_app.dart';
import '../../support/television_test_host.dart';

class _OfflineImages implements OriginalImageRepository {
  @override
  Future<OriginalImage> load(
    Uri source,
    RequestCancellation cancellation,
  ) async => OriginalImage(
    bytes: base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGNgAAIAAAUAAarVyFEAAAAASUVORK5CYII=',
    ),
    width: 1,
    height: 1,
  );
}

void main() {
  late DynamicAuthFake auth;
  late DynamicRepositoryFake repository;
  late DynamicCommentsFake comments;
  late List<CommentTargetType> types;
  final post = DynamicPost(
    id: '100',
    authorName: '动态作者',
    text: '动态正文',
    likeCount: 4,
    repostCount: 2,
    commentCount: 1,
    commentTarget: const CommentTarget('11', CommentTargetType.album),
  );

  setUp(() {
    auth = DynamicAuthFake();
    repository = DynamicRepositoryFake();
    comments = DynamicCommentsFake();
    types = [];
  });
  tearDown(() => auth.stream.close());

  Future<void> show(
    WidgetTester tester, {
    double width = 800,
    double height = 900,
    double keyboardInset = 0,
    double scale = 1,
    DynamicPost? value,
    bool television = false,
    void Function(String)? onOpenCommentLink,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, height));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (onOpenCommentLink != null)
            workspaceContentLinksProvider.overrideWithValue(
              WorkspaceContentLinks(onOpenCommentLink),
            ),
          authRepositoryProvider.overrideWithValue(auth),
          dynamicRepositoryProvider.overrideWithValue(repository),
          originalImageRepositoryProvider.overrideWithValue(_OfflineImages()),
          commentsRepositoryProvider.overrideWith((ref, type) {
            types.add(type);
            return comments;
          }),
        ],
        child: InputTestApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              viewInsets: EdgeInsets.only(bottom: keyboardInset),
            ),
            child: TelevisionScope(
              enabled: television,
              safeInsetPercent: 4,
              economy: false,
              chooseMode: null,
              offerMode: null,
              child: AppNoticeHost(child: child!),
            ),
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: InteractiveDynamicPostCard(post: value ?? post),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('TV dynamic card opens its own detail before nested actions', (
    tester,
  ) async {
    await show(tester, television: true);
    final target = find.byType(TelevisionCardFocus);
    expect(target, findsOneWidget);
    final focus = tester
        .widgetList<Focus>(
          find.descendant(of: target, matching: find.byType(Focus)),
        )
        .firstWhere((node) => node.focusNode?.debugLabel == 'Television card');
    focus.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DynamicDetailPage>(find.byType(DynamicDetailPage)).post.id,
      post.id,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focus.focusNode!.hasFocus, isTrue);
  });

  testWidgets('TV comment entry does not focus a picture above comments', (
    tester,
  ) async {
    await show(
      tester,
      television: true,
      width: 960,
      height: 540,
      value: DynamicPost(
        id: '100',
        text: '动态正文',
        imageUrls: [Uri.parse('test:picture')],
        commentTarget: post.commentTarget,
      ),
    );
    await openCardActions(tester);
    await pressRemote(tester, LogicalKeyboardKey.arrowDown);
    await pressRemote(tester);
    final detail = find.byType(DynamicDetailPage);
    expect(tester.widget<DynamicDetailPage>(detail).focusComments, isTrue);
    final picture = find.descendant(
      of: detail,
      matching: find.byIcon(Icons.image_outlined),
    );
    expect(Focus.of(tester.element(picture)).hasFocus, isFalse);
    expect(find.byType(CommentsPanel), findsOneWidget);
  });

  for (final (width, count, forwarded) in [
    (960.0, 9, false),
    (800.0, 4, true),
    (960.0, 1, true),
  ]) {
    testWidgets(
      'TV opens and restores picture focus at $width, $count pictures, forwarded=$forwarded',
      (tester) async {
        final images = List.generate(
          count,
          (i) => Uri.parse('test:picture-$i'),
        );
        final album = DynamicPost(
          id: '101',
          text: '图文正文',
          imageUrls: images,
          commentTarget: post.commentTarget,
        );
        await show(
          tester,
          width: width,
          height: 540,
          television: true,
          value: forwarded
              ? DynamicPost(
                  id: '100',
                  text: '转发动态',
                  original: album,
                  commentTarget: post.commentTarget,
                )
              : album,
        );
        await focusRemoteCard(tester);
        final card = FocusManager.instance.primaryFocus;
        await pressRemote(tester);
        final pictures = find.descendant(
          of: find.byType(DynamicDetailPage),
          matching: find.byIcon(Icons.image_outlined),
        );
        expect(pictures, findsNWidgets(count));
        FocusNode picture(int index) =>
            Focus.of(tester.element(pictures.at(index)));
        expect(picture(0).hasPrimaryFocus, isTrue);
        var index = 0;
        if (count > 1) {
          await pressRemote(tester, LogicalKeyboardKey.arrowRight);
          expect(picture(1).hasPrimaryFocus, isTrue);
          await pressRemote(tester, LogicalKeyboardKey.arrowDown);
          index = count == 4 ? 3 : 4;
        }
        final origin = picture(index);
        expect(origin.hasPrimaryFocus, isTrue);
        await pressRemote(tester);
        final viewer = tester.widget<ImageViewer>(find.byType(ImageViewer));
        expect(viewer.request.images, images);
        expect(viewer.request.initialIndex, index);
        expect(find.text('${index + 1} / $count'), findsOneWidget);
        expect(find.byType(InteractiveViewer), findsOneWidget);
        await remoteBack(tester);
        expect(find.byType(ImageViewer), findsNothing);
        expect(origin.hasPrimaryFocus, isTrue);
        await remoteBack(tester);
        expect(card?.hasPrimaryFocus, isTrue);
        expect(repository.likes, isEmpty);
        expect(repository.reposts, isEmpty);
      },
    );
  }

  for (final width in [320.0, 360.0, 600.0]) {
    testWidgets('comment decoration stays beside the avatar at $width pixels', (
      tester,
    ) async {
      comments.items = [
        CommentEntry(
          id: '50',
          author: '十六點半到家',
          message: '负担走了，真是一身轻松啊',
          level: 6,
          vipLabel: '年度大会员',
          publishedAt: DateTime.now().subtract(const Duration(minutes: 43)),
          ipLocation: 'IP属地：天津',
          decorationImageUrl: Uri.https('i0.hdslb.com', '/card.png'),
          decorationFanNumber: '000006',
        ),
      ];
      await show(tester, width: width);
      await tester.tap(findMaterialTooltip('查看评论'));
      await tester.pumpAndSettle();
      final panel = find.byType(CommentsPanel);
      final avatar = tester.getRect(
        find.descendant(of: panel, matching: find.byType(NetworkAvatar)),
      );
      final decoration = tester.getRect(find.byType(CommentAuthorDecoration));
      final header = tester.getRect(find.byType(CommentAuthorHeader));
      final author = tester.getRect(find.text('十六點半到家'));
      final body = tester.getRect(find.text('负担走了，真是一身轻松啊'));
      expect(decoration.center.dy, closeTo(avatar.center.dy, .01));
      expect(avatar.center.dy, closeTo(header.center.dy, .01));
      expect(author.top, greaterThanOrEqualTo(header.top));
      expect(decoration.left, greaterThan(author.right));
      expect(body.left, closeTo(author.left, .01));
      expect(body.top, greaterThanOrEqualTo(decoration.bottom));
      expect(body.top, greaterThan(avatar.bottom));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('iOS Back closes a dynamic comment thread before its dialog', (
    tester,
  ) async {
    comments.items = const [
      CommentEntry(id: '50', author: '评论作者', message: '一级评论', replyCount: 3),
    ];
    await show(tester, width: 390);
    await tester.tap(findMaterialTooltip('查看评论'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('共 3 条回复 ›'));
    await tester.pumpAndSettle();
    expect(find.text('评论详情'), findsOneWidget);

    await tester.dragFrom(const Offset(5, 300), const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(find.text('评论详情'), findsNothing);
    expect(find.text('一级评论'), findsOneWidget);

    await tester.dragFrom(const Offset(5, 300), const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(find.byType(CommentsPanel), findsNothing);
    expect(findMaterialTooltip('查看评论'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final (url, location) in [
    ('https://b23.tv/BV117BkBsEWw', '/video/BV117BkBsEWw'),
    ('https://space.bilibili.com/123', '/user/123'),
    ('https://www.bilibili.com/read/cv123', '/article/123'),
    ('https://live.bilibili.com/blanc/12', '/live/12'),
  ]) {
    testWidgets('dynamic comment link opens $location and closes its dialog', (
      tester,
    ) async {
      comments.items = [CommentEntry(id: '50', author: '评论作者', message: url)];
      final opened = <String>[];
      await show(tester, onOpenCommentLink: opened.add);
      await tester.tap(findMaterialTooltip('查看评论'));
      await tester.pumpAndSettle();
      expect(find.byType(CommentsPanel), findsOneWidget);
      await tester.tapOnText(find.textRange.ofSubstring(url));
      await tester.pumpAndSettle();
      expect(opened, [location]);
      expect(find.byType(CommentsPanel), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(comments.writes, isEmpty);
    });
  }

  testWidgets(
    'card likes and cancels, opens typed comments, and sends directed replies',
    (tester) async {
      await show(tester);
      await tester.tap(findMaterialTooltip('点赞动态'));
      await tester.pumpAndSettle();
      expect(repository.likes, [('100', true)]);
      expect(findMaterialTooltip('取消点赞动态'), findsOneWidget);
      await tester.tap(findMaterialTooltip('取消点赞动态'));
      await tester.pumpAndSettle();
      expect(repository.likes.last, ('100', false));
      await tester.tap(findMaterialTooltip('查看评论'));
      await tester.pumpAndSettle();
      expect(find.byType(CommentsPanel), findsOneWidget);
      expect(findMaterialTooltip('选择表情'), findsNothing);
      expect(find.text('发布'), findsNothing);
      expect(types, [CommentTargetType.album]);
      expect(comments.reads, ['11']);
      expect(find.text('测试评论'), findsOneWidget);
      expect(find.textContaining('楼中楼回复'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('点赞评论'));
      await tester.pumpAndSettle();
      expect(comments.likes, [('11', '50', true)]);
      await tester.tap(find.bySemanticsLabel('回复评论'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '回复内容');
      await tester.pump();
      await tester.tap(find.text('发布'));
      await tester.pumpAndSettle();
      expect(comments.writes.single, ('11', '回复内容', '50', '50'));
      await tester.tap(findMaterialTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(CommentsPanel), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('copy is available to guests and opening share never publishes', (
    tester,
  ) async {
    auth.change(const AuthState());
    final clipboard = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await show(tester);
    await tester.tap(findMaterialTooltip('分享动态'));
    await tester.pumpAndSettle();
    expect(repository.reposts, isEmpty);
    await tester.tap(find.text('复制动态链接'));
    await tester.pumpAndSettle();
    expect(clipboard, ['https://t.bilibili.com/100']);
    await tester.tap(find.text('登录后转发'));
    await tester.pumpAndSettle();
    expect(repository.reposts, isEmpty);
    expect(find.text('请先登录后操作'), findsOneWidget);
  });

  testWidgets(
    'repost submits the retained draft only on Publish and keeps uncertain draft',
    (tester) async {
      await show(tester);
      await tester.tap(findMaterialTooltip('分享动态'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留转发草稿');
      repository.error = const DynamicWriteUncertain();
      await tester.tap(find.text('转发动态'));
      await tester.pumpAndSettle();
      expect(repository.reposts, [('100', '保留转发草稿')]);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '保留转发草稿',
      );
      expect(find.text('我已核对结果，允许再次转发'), findsOneWidget);
      repository.error = null;
      await tester.tap(find.text('我已核对结果，允许再次转发'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('转发动态'));
      await tester.pumpAndSettle();
      expect(repository.reposts, hasLength(2));
      expect(find.byType(Dialog), findsNothing);
    },
  );

  testWidgets('same signed-in account switch clears the comment draft', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(findMaterialTooltip('查看评论'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '账号七的草稿');
    comments.accountScope = 'user:8';
    comments.sessionEpoch++;
    repository.accountScope = 'user:8';
    repository.sessionEpoch++;
    auth.change(const AuthState(status: AuthStatus.signedIn, mid: '8'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      isEmpty,
    );
    expect(comments.writes, isEmpty);
  });

  for (final width in [320.0, 375.0]) {
    testWidgets('share and comments fit $width with doubled text', (
      tester,
    ) async {
      await show(tester, width: width, scale: 2);
      await tester.tap(findMaterialTooltip('分享动态'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(findMaterialTooltip('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(findMaterialTooltip('查看评论'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('missing comment target is resolved from detail before opening', (
    tester,
  ) async {
    repository.loaded = post;
    await show(
      tester,
      value: DynamicPost(id: '100', text: '无目标'),
    );
    await tester.tap(findMaterialTooltip('查看评论'));
    await tester.pumpAndSettle();
    expect(comments.reads, ['11']);
    expect(types, [CommentTargetType.album]);
    expect(comments.writes, isEmpty);
  });

  testWidgets(
    'wide detail places post left and comments right, resizing retains the draft and replies',
    (tester) async {
      await show(tester, width: 1280);
      await tester.tap(findMaterialTooltip('查看动态详情'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      final content = find.descendant(of: dialog, matching: find.text('动态正文'));
      final panel = find.byType(CommentsPanel);
      expect(
        tester.getRect(content).right,
        lessThan(tester.getRect(panel).left),
      );
      final panelState = tester.state(panel);
      await tester.tap(find.bySemanticsLabel('回复评论'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '窗口缩放保留草稿');
      await tester.binding.setSurfaceSize(const Size(375, 900));
      await tester.pumpAndSettle();
      expect(tester.state(panel), same(panelState));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '窗口缩放保留草稿',
      );
      expect(
        tester.getRect(content).bottom,
        lessThanOrEqualTo(tester.getRect(panel).top),
      );
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      await tester.pumpAndSettle();
      expect(tester.state(panel), same(panelState));
      await tester.tap(find.text('发布'));
      await tester.pumpAndSettle();
      expect(comments.writes.single, ('11', '窗口缩放保留草稿', '50', '50'));
      expect(comments.reads, ['11']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow detail scrolls the whole post away and keeps comments reachable',
    (tester) async {
      await show(
        tester,
        width: 375,
        value: DynamicPost(
          id: '100',
          text: List.filled(30, '长动态正文').join('\n'),
          commentTarget: post.commentTarget,
        ),
      );
      await tester.tap(findMaterialTooltip('查看动态详情'));
      await tester.pumpAndSettle();
      final nested = find.descendant(
        of: find.byType(DynamicDetailLayout),
        matching: find.byType(NestedScrollView),
      );
      final state = tester.state<NestedScrollViewState>(nested);
      expect(state.outerController.position.maxScrollExtent, greaterThan(500));
      await tester.drag(nested, const Offset(0, -1600));
      await tester.pumpAndSettle();
      expect(state.outerController.offset, greaterThan(500));
      expect(find.text('测试评论'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('closed comments still allow reading content in detail', (
    tester,
  ) async {
    await show(
      tester,
      value: DynamicPost(id: 'closed', text: '仅展示正文', commentForbidden: true),
    );
    await tester.tap(findMaterialTooltip('查看动态详情'));
    await tester.pumpAndSettle();
    expect(find.text('该动态已关闭评论'), findsOneWidget);
    expect(find.byType(CommentsPanel), findsNothing);
    expect(comments.reads, isEmpty);
    expect(repository.likes, isEmpty);
    expect(repository.reposts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing the card during a like ignores the late completion', (
    tester,
  ) async {
    await show(tester);
    repository.pendingLike = Completer<void>();
    await tester.tap(findMaterialTooltip('点赞动态'));
    await tester.pumpWidget(const SizedBox());
    repository.pendingLike!.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'comment composer remains usable above a keyboard with enlarged text',
    (tester) async {
      await show(tester, width: 375, height: 700, scale: 2, keyboardInset: 300);
      await tester.tap(findMaterialTooltip('查看评论'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '第一行\n第二行\n第三行\n第四行');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('发布'), findsOneWidget);
      await tester.ensureVisible(find.text('发布'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('发布'));
      await tester.pumpAndSettle();
      expect(comments.writes.single.$2, '第一行\n第二行\n第三行\n第四行');
    },
  );
}
