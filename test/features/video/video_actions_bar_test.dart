import '../../support/material_tooltip_finder.dart';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/core/platform/passport_captcha.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/application/favorite_folder_controller.dart';
import 'package:bilisail/features/feed/domain/favorite_folder_repository.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/video/application/video_actions_controller.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/features/video/presentation/video_actions_bar.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/interaction_icon.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';

import '../../support/desktop_windowing.dart';
import '../../support/input_test_app.dart';
import '../../support/memory_settings_repository.dart';

const testPart = VideoPart(
  cid: '22',
  page: 1,
  title: 'part',
  duration: Duration(minutes: 2),
);
const testDetail = VideoDetail(
  summary: VideoSummary(
    id: VideoId('BV1234567890'),
    title: 'video',
    coverUrl: '',
    author: 'author',
    duration: Duration(minutes: 2),
  ),
  description: '',
  parts: [testPart],
  aid: '11',
  likeCount: 0,
  coinCount: 0,
  favoriteCount: 0,
);

void main() {
  for (final width in [320.0, 800.0, 1920.0]) {
    testWidgets(
      'action captions align below icons at width $width and large text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const detail = VideoDetail(
          summary: VideoSummary(
            id: VideoId('BV1234567890'),
            title: 'video',
            coverUrl: '',
            author: '',
            duration: Duration.zero,
            likeCount: 14000,
          ),
          description: '',
          parts: [testPart],
          aid: '11',
          coinCount: 0,
          favoriteCount: 123000000,
          shareCount: 53,
        );
        var downloads = 0;
        Uri? officialPage;
        await pumpActions(
          tester,
          FakeActions(),
          detail: detail,
          signedIn: true,
          textScale: 2,
          onDownload: () => downloads++,
          openLink: (uri) async {
            officialPage = uri;
            return true;
          },
        );
        final styles = <TextStyle?>{};
        final baselines = <double>{};
        for (final (tooltip, caption) in [
          ('点赞 1.4万 · 长按一键三连', '1.4万'),
          ('投币 0', '0'),
          ('收藏 1.2亿', '1.2亿'),
          ('分享', '53'),
          ('官方页面', '官网'),
          ('下载视频', '下载'),
        ]) {
          final button = findMaterialTooltip(tooltip);
          await tester.ensureVisible(button);
          final label = find.descendant(
            of: button,
            matching: find.text(caption),
          );
          final icon = find.descendant(
            of: button,
            matching: find.byType(InteractionIcon),
          );
          expect(label.hitTestable(), findsOneWidget);
          expect(
            tester.getTopLeft(label).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(icon).dy),
          );
          expect(
            tester.getCenter(label).dx,
            moreOrLessEquals(tester.getCenter(icon).dx),
          );
          baselines.add(tester.getTopLeft(label).dy);
          styles.add(tester.widget<Text>(label).style);
          if (caption == '官网' || caption == '下载') await tester.tap(label);
        }
        expect(styles, hasLength(1));
        expect(baselines, hasLength(1));
        expect(
          officialPage.toString(),
          'https://www.bilibili.com/video/BV1234567890',
        );
        expect(downloads, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'the share caption follows the latest detail and distinguishes zero from missing',
    (tester) async {
      final repo = FakeActions();
      final share = findMaterialTooltip('分享');
      await pumpActions(tester, repo);
      expect(
        find.descendant(of: share, matching: find.text('—')),
        findsOneWidget,
      );
      for (final count in [0, 12]) {
        await pumpActions(
          tester,
          repo,
          detail: VideoDetail(
            summary: testDetail.summary,
            description: '',
            parts: [testPart],
            aid: testDetail.aid,
            shareCount: count,
          ),
        );
        expect(
          find.descendant(of: share, matching: find.text('$count')),
          findsOneWidget,
        );
      }
      expect(repo.calls, isEmpty);
    },
  );

  testWidgets('watch later and reload are available only through more menu', (
    tester,
  ) async {
    final repo = FakeActions();
    var logins = 0;
    var reloads = 0;
    await pumpActions(
      tester,
      repo,
      onLogin: () => logins++,
      menuOnly: true,
      onReload: () => reloads++,
    );
    expect(find.text('稍后再看'), findsNothing);
    expect(find.text('重新加载'), findsNothing);
    await tester.tap(findMaterialTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('稍后再看'));
    await tester.pumpAndSettle();
    expect(logins, 1);
    expect(repo.calls, isEmpty);
    await tester.tap(findMaterialTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(reloads, 1);
    await tester.tap(findMaterialTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不感兴趣'));
    await tester.pumpAndSettle();
    expect(logins, 2);
    expect(repo.calls, isEmpty);
  });

  testWidgets(
    'detail feedback requires a choice and undo reuses the submission',
    (tester) async {
      final feedback = FakeVideoFeedback();
      await pumpActions(
        tester,
        FakeActions(),
        menuOnly: true,
        signedIn: true,
        feedback: feedback,
      );
      Future<void> choose(String label) async {
        await tester.tap(findMaterialTooltip('更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      expect(feedback.reads, 0);
      await choose('不感兴趣');
      expect(find.text('我不想看该视频'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(feedback.writes, isEmpty);
      await choose('不感兴趣');
      await tester.tap(find.text('我不想看该视频'));
      await tester.pumpAndSettle();
      expect(feedback.writes.single.aid, '11');
      expect(find.text('已反馈，将减少此类内容推荐'), findsOneWidget);
      await choose('撤销不感兴趣');
      expect(feedback.undos.single, same(feedback.writes.single));
      expect(feedback.reads, 2);
    },
  );

  testWidgets('a session change invalidates an open feedback picker', (
    tester,
  ) async {
    final feedback = FakeVideoFeedback();
    var epoch = 1;
    await pumpActions(
      tester,
      FakeActions(),
      menuOnly: true,
      signedIn: true,
      feedback: feedback,
      epoch: () => epoch,
    );
    await tester.tap(findMaterialTooltip('更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不感兴趣'));
    await tester.pumpAndSettle();
    epoch++;
    await tester.tap(find.text('我不想看该视频'));
    await tester.pumpAndSettle();
    expect(feedback.writes, isEmpty);
  });
  testWidgets('guest actions request login without repository access', (
    tester,
  ) async {
    final repo = FakeActions();
    var logins = 0;
    await pumpActions(tester, repo, onLogin: () => logins++);
    for (final label in ['点赞 0 · 长按一键三连', '投币 0', '收藏 0']) {
      final button = findMaterialTooltip(label);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
    }
    expect(logins, 3);
    expect(repo.calls, isEmpty);
  });
  testWidgets(
    'coin requires dialog choice and suppresses duplicate while busy',
    (tester) async {
      enableDesktopWindowing(tester);
      final repo = FakeActions()..pending = Completer<void>();
      await pumpActions(tester, repo, signedIn: true);
      await tester.tap(findMaterialTooltip('投币 0'));
      await tester.pumpAndSettle();
      expect(find.text('为视频投币'), findsOneWidget);
      expect(repo.calls, ['load']);
      await tester.tap(find.text('2 枚'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['load', 'coin:2']);
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: findMaterialTooltip('投币 0'),
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNull,
      );
      repo.pending!.complete();
      await tester.pumpAndSettle();
      expect(findMaterialTooltip('已投 2 枚'), findsOneWidget);
    },
  );
  testWidgets('an uncertain coin action becomes a read-only status check', (
    tester,
  ) async {
    enableDesktopWindowing(tester);
    final repo = FakeActions()..pending = Completer<void>();
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('投币 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 枚'));
    await tester.pumpAndSettle();
    repo.pending!.completeError(const UnknownWriteOutcome());
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'coin:1']);

    await tester.tap(findMaterialTooltip('核对投币状态'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'coin:1', 'load']);
    expect(find.text('为视频投币'), findsNothing);
    expect(findMaterialTooltip('投币 0'), findsOneWidget);
  });

  testWidgets('Android reposts only allow one coin', (tester) async {
    final repo = FakeActions();
    await pumpActions(
      tester,
      repo,
      signedIn: true,
      detail: VideoDetail(
        summary: testDetail.summary,
        description: '',
        parts: testDetail.parts,
        aid: '11',
        coinCount: 0,
        coinLimit: 1,
      ),
    );
    await tester.tap(findMaterialTooltip('投币 0'));
    await tester.pumpAndSettle();
    expect(find.text('2 枚'), findsNothing);
    expect(repo.calls, ['load']);
    await tester.tap(find.text('1 枚'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'coin:1']);
    await tester.tap(findMaterialTooltip('已投 1 枚'));
    await tester.pumpAndSettle();
    expect(find.text('为视频投币'), findsNothing);
    expect(repo.calls, ['load', 'coin:1']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets(
    'coin verification stays in the app and completes the selected coin',
    (tester) async {
      final repo = FakeActions()..requiresCoinCaptcha = true;
      final proof = Completer<PassportCaptchaProof?>();
      await pumpActions(
        tester,
        repo,
        signedIn: true,
        openLink: (_) async => fail('Unexpected external launch'),
        presentCaptcha: (_, gt, challenge, cancellation) {
          expect(gt, 'fixture-gt');
          expect(challenge, 'fixture-challenge');
          expect(cancellation.isCancelled, isFalse);
          return proof.future;
        },
      );

      await tester.tap(findMaterialTooltip('投币 0'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 枚'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['load', 'coin:1', 'captcha']);
      expect(find.text('打开官方页面'), findsNothing);
      expect(findMaterialTooltip('已投 1 枚'), findsNothing);
      proof.complete(const PassportCaptchaProof('solved', 'result', 'proof'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['load', 'coin:1', 'captcha', 'verified:1']);
      expect(findMaterialTooltip('已投 1 枚'), findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('cancelling coin verification neither opens nor retries', (
    tester,
  ) async {
    final repo = FakeActions()..requiresCoinCaptcha = true;
    await pumpActions(
      tester,
      repo,
      signedIn: true,
      openLink: (_) async => fail('Unexpected external launch'),
      presentCaptcha: (_, _, _, _) async => null,
    );

    await tester.tap(findMaterialTooltip('投币 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 枚'));
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('投币 0'), findsOneWidget);
    expect(repo.calls, ['load', 'coin:1', 'captcha']);
  });
  for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
    testWidgets(
      'holding like triggers one triple and consumes release ($kind)',
      (tester) async {
        final repo = FakeActions()..pending = Completer<void>();
        await pumpActions(tester, repo, signedIn: true);
        final like = findMaterialTooltip('点赞 0 · 长按一键三连');
        final gesture = await tester.startGesture(
          tester.getCenter(like),
          kind: kind,
        );
        await tester.pump(const Duration(milliseconds: 510));
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(CircularProgressIndicator), findsNWidgets(3));
        expect(repo.calls, ['load']);
        await tester.pump(const Duration(milliseconds: 550));
        await tester.pump();
        expect(repo.calls, ['load', 'triple']);
        await gesture.up();
        await tester.tap(like);
        await tester.pump();
        expect(repo.calls, ['load', 'triple']);
        repo.pending!.complete();
        await tester.pumpAndSettle();
        expect(find.text('三连成功'), findsOneWidget);
        expect(findMaterialTooltip('已点赞'), findsOneWidget);
        expect(findMaterialTooltip('已投 2 枚'), findsOneWidget);
        expect(findMaterialTooltip('已收藏'), findsOneWidget);
        expect(find.text('1'), findsNWidgets(2));
        expect(find.text('2'), findsOneWidget);
        await tester.longPress(findMaterialTooltip('已点赞'));
        await tester.pump();
        expect(find.text('已完成三连'), findsOneWidget);
        expect(repo.calls, ['load', 'triple']);
      },
    );
  }

  testWidgets(
    'release, exit and pointer cancellation abandon a hold without liking',
    (tester) async {
      final repo = FakeActions();
      await pumpActions(tester, repo, signedIn: true);
      final like = findMaterialTooltip('点赞 0 · 长按一键三连');
      for (final reason in ['release', 'exit', 'cancel']) {
        final gesture = await tester.startGesture(tester.getCenter(like));
        await tester.pump(const Duration(milliseconds: 510));
        await tester.pump(const Duration(milliseconds: 400));
        if (reason == 'cancel') {
          await gesture.cancel();
        } else if (reason == 'release') {
          await gesture.up();
        } else {
          await gesture.moveBy(const Offset(120, 0));
        }
        await tester.pump(const Duration(seconds: 2));
        if (reason == 'exit') await gesture.up();
        expect(repo.calls, ['load']);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      }
      await tester.tap(like);
      await tester.pump();
      expect(repo.calls, ['load', 'like:true']);
    },
  );

  testWidgets('a relation refresh during a hold cancels its progress', (
    tester,
  ) async {
    final repo = FakeActions();
    await pumpActions(tester, repo, signedIn: true);
    final like = findMaterialTooltip('点赞 0 · 长按一键三连');
    final container = ProviderScope.containerOf(
      tester.element(like),
      listen: false,
    );
    final gesture = await tester.startGesture(tester.getCenter(like));
    await tester.pump(const Duration(milliseconds: 510));
    await tester.pump(const Duration(milliseconds: 500));
    await container
        .read(
          videoActionsControllerProvider((id: testDetail.summary.id, aid: '11'))
              .notifier,
        )
        .refresh();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    expect(repo.calls, ['load', 'load']);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'an uncertain triple is checked before another hold can spend coins',
    (tester) async {
      final repo = FakeActions()..pending = Completer<void>();
      await pumpActions(tester, repo, signedIn: true);
      final like = findMaterialTooltip('点赞 0 · 长按一键三连');
      final gesture = await tester.startGesture(tester.getCenter(like));
      await tester.pump(const Duration(milliseconds: 510));
      await tester.pump(const Duration(milliseconds: 1050));
      await gesture.up();
      repo.pending!.completeError(const UnknownWriteOutcome());
      await tester.pumpAndSettle();
      expect(findMaterialTooltip('核对投币状态'), findsOneWidget);
      expect(repo.calls, ['load', 'triple']);
      await tester.longPress(like);
      await tester.pumpAndSettle();
      expect(repo.calls, ['load', 'triple', 'load']);
      expect(findMaterialTooltip('投币 0'), findsOneWidget);
    },
  );

  testWidgets(
    'remapped like key cancels on release or focus change and ignores repeats and editors',
    (tester) async {
      final repo = FakeActions();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuth(true)),
            videoActionsRepositoryProvider.overrideWithValue(repo),
          ],
          child: InputTestApp(
            shortcuts: const ShortcutSettings.defaults().withKeys(
              ShortcutAction.likeVideo,
              ['L'],
            ),
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: VideoActionsScope(
                detail: testDetail,
                onLogin: () {},
                child: const Column(children: [VideoActionsBar(), TextField()]),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      const key = LogicalKeyboardKey.keyL;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 510));
      await tester.sendKeyRepeatEvent(key);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.sendKeyUpEvent(key);
      await tester.pump();
      expect(find.text('已取消三连'), findsOneWidget);
      expect(repo.calls, ['load']);

      await tester.sendKeyDownEvent(key);
      await tester.pump(const Duration(milliseconds: 510));
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.sendKeyUpEvent(key);
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(repo.calls, ['load']);
      tester.binding.focusManager.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(repo.calls, ['load', 'like:true']);
    },
  );

  testWidgets('a guest hold requests login once', (tester) async {
    var logins = 0;
    final repo = FakeActions();
    await pumpActions(tester, repo, onLogin: () => logins++);
    await tester.longPress(findMaterialTooltip('点赞 0 · 长按一键三连'));
    await tester.pumpAndSettle();
    expect(logins, 1);
    expect(repo.calls, isEmpty);
  });

  testWidgets('menu triple requires explicit confirmation', (tester) async {
    final repo = FakeActions();
    await pumpActions(tester, repo, signedIn: true, menuOnly: true);
    for (final choice in ['取消', '确认三连']) {
      await tester.tap(findMaterialTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('一键三连'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['load']);
      expect(find.textContaining('最多投入 2 枚'), findsOneWidget);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }
    expect(repo.calls, ['load', 'triple']);
  });

  testWidgets('like feedback uses a transient notice', (tester) async {
    final repo = FakeActions();
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('点赞 0 · 长按一键三连'));
    await tester.pump();
    expect(repo.calls, ['load', 'like:true']);
    expect(findMaterialTooltip('已点赞 · 长按一键三连'), findsOneWidget);
    expect(find.text('操作成功'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('操作成功'), findsNothing);
  });
  const defaultFolder = FavoriteFolder(
    id: '42',
    title: '已改名',
    containsVideo: false,
    isDefault: true,
  );
  const customFolder = FavoriteFolder(
    id: '33',
    title: '默认收藏夹',
    containsVideo: false,
  );
  CheckboxListTile tile(WidgetTester tester, FavoriteFolder folder) =>
      tester.widget(find.widgetWithText(CheckboxListTile, folder.title));

  List<FavoriteFolder> numberedFolders(int count) => [
    for (var i = 1; i <= count; i++)
      FavoriteFolder(id: '$i', title: '收藏夹 $i', containsVideo: false),
  ];

  testWidgets(
    'favorite picker fills rows left to right and keeps pending selections',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final folders = numberedFolders(5);
      final repo = FakeActions()..favoriteFolders = folders;
      await pumpActions(tester, repo, signedIn: true);
      await tester.tap(findMaterialTooltip('收藏 0'));
      await tester.pumpAndSettle();

      Offset position(int number) => tester.getTopLeft(
        find.widgetWithText(CheckboxListTile, '收藏夹 $number'),
      );
      expect(position(5).dx, position(1).dx);
      expect(position(5).dy, greaterThan(position(4).dy));
      await tester.tap(find.text('收藏夹 2'));
      await tester.pump();

      tester.view.physicalSize = const Size(1920, 800);
      await tester.pumpAndSettle();
      expect(position(2).dx, greaterThan(position(1).dx));
      expect(position(2).dy, position(1).dy);
      expect(position(3).dx, position(1).dx);
      expect(position(3).dy, greaterThan(position(2).dy));
      expect(position(4).dx, position(2).dx);
      expect(position(4).dy, position(3).dy);
      expect(position(5).dx, position(1).dx);
      expect(position(5).dy, greaterThan(position(4).dy));
      expect(tile(tester, folders[1]).value, isTrue);
      await tester.tap(find.text('收藏夹 5'));
      await tester.pump();

      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(position(5).dx, position(1).dx);
      expect(tile(tester, folders[4]).value, isTrue);
      expect(repo.calls, ['load', 'folders']);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['load', 'folders', 'favorite:2,5:']);
    },
  );

  testWidgets('both favorite columns scroll together with large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final folders = numberedFolders(90);
    folders[0] = const FavoriteFolder(
      id: '1',
      title: '这是一个需要换行显示的长收藏夹名称',
      containsVideo: false,
    );
    final repo = FakeActions()..favoriteFolders = folders;
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(find.text('收藏夹 2').hitTestable(), findsOneWidget);
    await tester.tap(find.text('收藏夹 2'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('收藏夹 90'),
      300,
      scrollable: find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('收藏夹 89').hitTestable(), findsOneWidget);
    await tester.tap(find.text('收藏夹 89'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders', 'favorite:2,89:']);
  });

  testWidgets('quick favorite saves once and modify can move the video', (
    tester,
  ) async {
    final repo = FakeActions()
      ..favoriteFolders = const [customFolder, defaultFolder]
      ..pending = Completer<void>();
    await pumpActions(tester, repo, signedIn: true, quickFavorite: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pump();
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pump();
    expect(repo.calls, ['load', 'folders', 'favorite:42:']);
    expect(find.text('收藏到'), findsNothing);
    expect(find.text('修改'), findsNothing);
    repo.pending!.complete();
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('已收藏'), findsOneWidget);
    expect(find.text('已收藏到默认收藏夹'), findsOneWidget);
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    expect(find.text('修改'), findsNothing);
    expect(tile(tester, defaultFolder).value, isTrue);
    expect(tile(tester, customFolder).value, isFalse);
    await tester.tap(find.text(defaultFolder.title));
    await tester.tap(find.text(customFolder.title));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders', 'favorite:42:', 'favorite:33:42']);
    expect(findMaterialTooltip('已收藏'), findsOneWidget);
  });

  testWidgets('long press picks a folder without quick saving', (tester) async {
    final repo = FakeActions()
      ..favoriteFolders = const [customFolder, defaultFolder];
    await pumpActions(tester, repo, signedIn: true, quickFavorite: true);
    await tester.longPress(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(tile(tester, defaultFolder).value, isTrue);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders']);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(VideoActionsBar)),
      listen: false,
    );
    await container
        .read(settingsControllerProvider.notifier)
        .setQuickFavorite(false);
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(find.text('收藏到'), findsOneWidget);
    expect(repo.calls, ['load', 'folders', 'folders']);
  });

  testWidgets('quick favorite never guesses a missing default by name', (
    tester,
  ) async {
    final repo = FakeActions()..favoriteFolders = const [customFolder];
    await pumpActions(tester, repo, signedIn: true, quickFavorite: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(tile(tester, customFolder).value, isFalse);
    expect(repo.calls, ['load', 'folders']);
  });

  testWidgets(
    'quick favorite preserves existing folders and opens the picker',
    (tester) async {
      const saved = FavoriteFolder(
        id: '33',
        title: '已选收藏夹',
        containsVideo: true,
      );
      final repo = FakeActions()
        ..favoriteFolders = const [defaultFolder, saved];
      await pumpActions(tester, repo, signedIn: true, quickFavorite: true);
      await tester.tap(findMaterialTooltip('已收藏'));
      await tester.pumpAndSettle();
      expect(tile(tester, defaultFolder).value, isFalse);
      expect(tile(tester, saved).value, isTrue);
      expect(repo.calls, ['load', 'folders']);
    },
  );

  testWidgets('failed quick favorite keeps state and offers no modification', (
    tester,
  ) async {
    final repo = FakeActions()
      ..favoriteFolders = const [defaultFolder]
      ..fail = true;
    await pumpActions(tester, repo, signedIn: true, quickFavorite: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(find.text('操作失败，请稍后重试'), findsOneWidget);
    expect(find.text('修改'), findsNothing);
    expect(findMaterialTooltip('收藏 0'), findsOneWidget);
    expect(repo.calls, ['load', 'folders', 'favorite:42:']);
  });

  testWidgets('a new login invalidates the quick favorite notice', (
    tester,
  ) async {
    var epoch = 0;
    final repo = FakeActions()..favoriteFolders = const [defaultFolder];
    await pumpActions(
      tester,
      repo,
      signedIn: true,
      quickFavorite: true,
      epoch: () => epoch,
    );
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    epoch++;
    await tester.tap(find.text('修改'));
    await tester.pumpAndSettle();
    expect(find.text('收藏到'), findsNothing);
    expect(repo.calls, ['load', 'folders', 'favorite:42:']);
  });

  testWidgets('first favorite preselects the default and waits for save', (
    tester,
  ) async {
    enableDesktopWindowing(tester);
    final repo = FakeActions()
      ..favoriteFolders = const [customFolder, defaultFolder];
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    expect(find.text('收藏到'), findsOneWidget);
    expect(tile(tester, customFolder).value, isFalse);
    expect(tile(tester, defaultFolder).value, isTrue);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders']);
    expect(findMaterialTooltip('收藏 0'), findsOneWidget);

    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders', 'folders', 'favorite:42:']);
    expect(findMaterialTooltip('已收藏'), findsOneWidget);
  });

  testWidgets('changing the suggested folder only adds the chosen one', (
    tester,
  ) async {
    final repo = FakeActions()
      ..favoriteFolders = const [customFolder, defaultFolder];
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('收藏 0'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(defaultFolder.title));
    await tester.pump();
    await tester.tap(find.text(customFolder.title));
    await tester.pump();
    expect(tile(tester, defaultFolder).value, isFalse);
    expect(repo.calls, ['load', 'folders']);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders', 'favorite:33:']);
    expect(findMaterialTooltip('已收藏'), findsOneWidget);
  });

  testWidgets('editing an existing favorite keeps only its saved folders', (
    tester,
  ) async {
    const saved = FavoriteFolder(id: '33', title: '已选收藏夹', containsVideo: true);
    final repo = FakeActions()..favoriteFolders = const [defaultFolder, saved];
    await pumpActions(tester, repo, signedIn: true);
    await tester.tap(findMaterialTooltip('已收藏'));
    await tester.pumpAndSettle();
    expect(tile(tester, defaultFolder).value, isFalse);
    expect(tile(tester, saved).value, isTrue);
    await tester.tap(find.text(saved.title));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repo.calls, ['load', 'folders', 'favorite::33']);
    expect(findMaterialTooltip('收藏 0'), findsOneWidget);
  });
}

Future<void> pumpActions(
  WidgetTester tester,
  FakeActions repo, {
  bool signedIn = false,
  bool quickFavorite = false,
  FavoriteFolderRepository? folderRepository,
  VoidCallback? onLogin,
  double textScale = 1,
  VideoDetail detail = testDetail,
  bool menuOnly = false,
  FakeVideoFeedback? feedback,
  int Function()? epoch,
  VoidCallback? onReload,
  VoidCallback? onDownload,
  Future<bool> Function(Uri)? openLink,
  VideoCoinCaptchaPresenter? presentCaptcha,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuth(signedIn)),
        settingsRepositoryProvider.overrideWithValue(
          MemorySettingsRepository()
            ..value = AppSettings.defaults(quickFavorite: quickFavorite),
        ),
        videoActionsRepositoryProvider.overrideWithValue(repo),
        if (folderRepository != null)
          favoriteFolderRepositoryProvider.overrideWithValue(folderRepository),
        if (feedback != null)
          videoFeedbackRepositoryProvider.overrideWithValue(feedback),
        if (epoch != null) sessionEpochProvider.overrideWithValue(epoch),
        if (openLink != null)
          externalLinkOpenerProvider.overrideWithValue(openLink),
        if (presentCaptcha != null)
          videoCoinCaptchaPresenterProvider.overrideWithValue(presentCaptcha),
      ],
      child: MaterialApp(
        builder: AppNoticeHost.builder,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: VideoActionsScope(
              detail: detail,
              onLogin: onLogin ?? () {},
              child: VideoActionsBar(
                menuOnly: menuOnly,
                onReload: onReload,
                onDownload: onDownload,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class FakeVideoFeedback implements VideoFeedbackRepository {
  final writes = <RecommendationFeedback>[];
  final undos = <RecommendationFeedback>[];
  RequestCancellation? lastWrite;
  int reads = 0;
  Completer<void>? pending;
  @override
  String get feedbackScope => 'session:1';
  @override
  Future<RecommendationFeedback> videoFeedback({
    required String aid,
    required String ownerMid,
    required String trackId,
    required bool story,
    RecommendationFeedback? storyCard,
    required String fromSpmid,
    required RequestCancellation cancellation,
  }) async {
    if (storyCard != null) return storyCard;
    reads++;
    return RecommendationFeedback(
      aid: aid,
      goto: 'av',
      trackId: trackId,
      ownerMid: ownerMid,
    );
  }

  @override
  Future<void> rejectRecommendation(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) async {
    writes.add(feedback);
    lastWrite = cancellation;
    await pending?.future;
  }

  @override
  Future<void> undoRecommendationFeedback(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  }) async {
    undos.add(feedback);
  }
}

class FakeAuth implements AuthRepository {
  FakeAuth(bool signedIn, {bool vip = false})
    : current = AuthState(
        status: signedIn ? AuthStatus.signedIn : AuthStatus.guest,
        mid: signedIn ? '1' : null,
        isVip: signedIn && vip,
      );
  @override
  final AuthState current;
  @override
  Stream<AuthState> get changes => const Stream.empty();
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  Future<void> signOut() async {}
  @override
  void cancelSignIn() {}
}

class FakeActions implements VideoActionsRepository {
  final calls = <String>[];
  List<FavoriteFolder> favoriteFolders = const [
    FavoriteFolder(id: '33', title: '测试收藏夹', containsVideo: false),
  ];
  Completer<void>? pending;
  bool fail = false;
  bool requiresCoinCaptcha = false;
  int tripleCoins = 2;
  String? sentText;
  Duration? sentPosition;
  @override
  String get accountScope => 'user:1';
  Future<void> write(String call) async {
    calls.add(call);
    if (pending != null) await pending!.future;
    if (fail) throw StateError('write failed');
  }

  @override
  Future<VideoInteraction> load(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) async {
    calls.add('load');
    return VideoInteraction(
      favorited: favoriteFolders.any((folder) => folder.containsVideo),
    );
  }

  @override
  Future<List<FavoriteFolder>> folders(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) async {
    calls.add('folders');
    return favoriteFolders;
  }

  @override
  Future<VideoTripleResult> triple(
    VideoActionTarget target,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) async {
    await write('triple');
    return (liked: true, coinsAdded: tripleCoins, favorited: true);
  }

  @override
  Future<void> coin(
    VideoActionTarget target,
    int count,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) async {
    await write('coin:$count');
    if (!requiresCoinCaptcha) return;
    calls.add('captcha');
    final proof = await solveCaptcha?.call(
      'fixture-gt',
      'fixture-challenge',
      cancellation,
    );
    if (proof == null) {
      throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
    }
    calls.add('verified:$count');
  }

  @override
  Future<void> like(
    VideoActionTarget target,
    bool liked,
    RequestCancellation cancellation,
  ) => write('like:$liked');
  @override
  Future<void> favorite(
    VideoActionTarget target,
    List<String> add,
    List<String> remove,
    RequestCancellation cancellation,
  ) => write('favorite:${add.join(",")}:${remove.join(",")}');
  @override
  Future<void> watchLater(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) => write('watchLater');
  @override
  Future<String?> sendDanmaku(
    VideoActionTarget target,
    String cid,
    String message,
    Duration position,
    int mode,
    int color,
    RequestCancellation cancellation, {
    bool colorful = false,
  }) async {
    sentText = message;
    sentPosition = position;
    await write('send:$cid:$mode:$color');
    return '9007199254740993';
  }
}
