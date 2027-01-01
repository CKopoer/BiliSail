import 'dart:async';

import 'package:bilisail/app/router.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/presentation/quick_setup_screen.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';

void main() {
  group('Quick setup persistence', () {
    late AppDatabase db;
    late SqliteSettingsRepository repo;
    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      repo = SqliteSettingsRepository(db);
    });
    tearDown(() => db.close());

    test(
      'first use and explicit skip never create a preference snapshot',
      () async {
        expect(await repo.quickSetupEntry(), QuickSetupEntry.firstUse);
        await repo.finishQuickSetup(QuickSetupOutcome.skipped, repo.defaults);
        expect(await db.readSetting('preferences.v1'), isNull);
        expect(await repo.quickSetupEntry(), QuickSetupEntry.handled);
        await repo.save(repo.defaults);
        expect(
          await SqliteSettingsRepository(db).quickSetupEntry(),
          QuickSetupEntry.handled,
        );
      },
    );

    test('an upgrade with no changes keeps the exact saved snapshot', () async {
      await repo.save(repo.defaults.copyWith(theme: AppThemePreference.dark));
      final old = await db.readSetting('preferences.v1');
      expect(await repo.quickSetupEntry(), QuickSetupEntry.upgrade);
      await repo.finishQuickSetup(QuickSetupOutcome.completed, null);
      expect(await db.readSetting('preferences.v1'), old);
      expect(await repo.quickSetupEntry(), QuickSetupEntry.handled);
    });

    test('a failed marker rolls back preferences and allows retry', () async {
      await repo.save(repo.defaults);
      final before = await db.readSetting('preferences.v1');
      await db.customStatement(
        """CREATE TRIGGER reject_setup BEFORE INSERT ON settings
        WHEN NEW.key = 'onboarding.quickSetup.v1'
        BEGIN SELECT RAISE(ABORT, 'test failure'); END""",
      );
      final updated = repo.defaults.copyWith(theme: AppThemePreference.dark);
      await expectLater(
        repo.finishQuickSetup(QuickSetupOutcome.completed, updated),
        throwsA(isA<Exception>()),
      );
      expect(await db.readSetting('preferences.v1'), before);
      expect(await repo.quickSetupEntry(), QuickSetupEntry.upgrade);
      await db.customStatement('DROP TRIGGER reject_setup');
      await repo.finishQuickSetup(QuickSetupOutcome.completed, updated);
      expect((await repo.load()).theme, AppThemePreference.dark);
      expect(await repo.quickSetupEntry(), QuickSetupEntry.handled);
    });
  });

  test(
    'queued settings and setup changes merge without publishing unsaved values',
    () async {
      final repo = _Repository()..wait = Completer<void>();
      final container = await _container(repo);
      final controller = container.read(settingsControllerProvider.notifier);
      final original = repo.settings;
      final writing = controller.commitQuickSetup(
        apply: (s) => s.copyWith(theme: AppThemePreference.dark),
        outcome: QuickSetupOutcome.completed,
      );
      final toggling = controller.setAutoPlay(!original.autoPlay);
      await Future<void>.delayed(Duration.zero);
      expect(
        container.read(settingsControllerProvider).requireValue,
        same(original),
      );
      repo.wait?.complete();
      await Future.wait([writing, toggling]);
      expect(repo.settings.theme, AppThemePreference.dark);
      expect(repo.settings.autoPlay, !original.autoPlay);
      final visible = container.read(settingsControllerProvider).requireValue;
      expect(visible.theme, repo.settings.theme);
      expect(visible.autoPlay, repo.settings.autoPlay);
    },
  );

  testWidgets(
    'router defers the destination, skip once and reopen from settings',
    (tester) async {
      final repo = _Repository();
      final container = await _container(repo);
      final router = createBiliRouter(
        playerBuilder: (_, _, _) => const SizedBox.shrink(),
        initialLocation: '/settings',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('欢迎使用哔帆'), findsOneWidget);
      expect(find.byType(BiliAppShell), findsNothing);
      await _tap(tester, _key('quick-step-home'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('欢迎使用哔帆'), findsOneWidget);
      await _tap(tester, find.text('跳过引导'));
      expect(repo.outcomes, [QuickSetupOutcome.skipped]);
      expect(repo.writes, 0);
      expect(router.state.uri.path, '/settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
      await _tap(tester, _key('quick-setup'));
      await _tap(tester, _key('quick-step-playback'));
      await _tap(tester, find.text('自动播放').last);
      await _tap(tester, _key('quick-review'));
      await _tap(tester, _key('quick-next'));
      expect(find.byType(QuickSetupScreen), findsNothing);
      expect(repo.writes, 1);
      expect(repo.outcomes, [QuickSetupOutcome.skipped]);
    },
  );

  testWidgets(
    'completed setup can be reopened from the phone settings directory after restart',
    (tester) async {
      const size = Size(390, 844);
      final repo = _Repository();
      await _show(tester, repo, size: size);
      await _tap(tester, find.widgetWithText(ChoiceChip, '深色'));
      await _tap(tester, _key('quick-review'));
      await _tap(tester, find.text('保存并进入'));
      expect(repo.outcomes, [QuickSetupOutcome.completed]);
      expect(repo.settings.theme, AppThemePreference.dark);

      // A fresh container must read the persisted completion, not the state
      // that dismissed the first-run screen in the previous app instance.
      final container = await _container(repo);
      final router = createBiliRouter(
        playerBuilder: (_, _, _) => const SizedBox.shrink(),
        initialLocation: '/settings',
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(QuickSetupScreen), findsNothing);
      await _tap(tester, find.text('快速设置'));
      expect(find.text('按现有设置开始'), findsOneWidget);
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '深色'))
            .selected,
        isTrue,
      );
      await _tap(tester, find.widgetWithText(ChoiceChip, '浅色'));
      await _tap(tester, _key('quick-review'));
      await _tap(tester, find.text('保存更改'));
      expect(repo.settings.theme, AppThemePreference.light);
      expect(find.byType(QuickSetupScreen), findsNothing);
      await _tap(tester, find.text('快速设置'));
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '浅色'))
            .selected,
        isTrue,
      );
      await _tap(tester, find.text('取消'));
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('快速设置'), findsOneWidget);
      expect(repo.writes, 2);
      expect(repo.outcomes, [QuickSetupOutcome.completed]);
      expect(container.read(pendingQuickSetupProvider), isNull);
    },
  );

  testWidgets(
    'draft visualizes the grid breakpoint and saves only the edited field',
    (tester) async {
      final repo = _Repository()..entry = QuickSetupEntry.upgrade;
      repo.settings = repo.settings.copyWith(
        recommendations: RecommendationSettings(
          appColumn: 2,
          titleKeywords: ['keep'],
        ),
      );
      final container = await _show(tester, repo);
      expect(find.text('按现有设置开始'), findsOneWidget);
      await _tap(tester, find.text('视频卡片列数阈值'));
      await _tap(tester, _key('video-grid-column-2'));
      expect(find.text('示例网格宽度 286 · 2 列'), findsOneWidget);
      await tester.enterText(_key('video-grid-exact-width'), '320');
      await tester.pumpAndSettle();
      expect(find.text('示例网格宽度 286 · 1 列'), findsOneWidget);
      await _tap(tester, find.text('应用到预览'));
      expect(repo.writes, 0);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .responsiveLayout
            .videoGridMinWidths,
        isNull,
      );
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('2 列 320'), findsOneWidget);
      await _tap(tester, _key('quick-edit-appearance'));
      await _tap(tester, find.text('返回确认'));
      await container
          .read(settingsControllerProvider.notifier)
          .setTheme(AppThemePreference.dark);
      await _tap(tester, _key('quick-next'));
      expect(repo.outcomes, [QuickSetupOutcome.completed]);
      expect(repo.settings.responsiveLayout.videoGridMinWidths?.first, 320);
      expect(repo.settings.recommendations.appColumn, 2);
      expect(repo.settings.recommendations.titleKeywords, ['keep']);
      expect(repo.settings.theme, AppThemePreference.dark);
    },
  );

  testWidgets(
    'new users can configure sources before enabling continuous playback',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo, size: const Size(390, 844));
      await _tap(tester, _key('quick-step-playback'));
      expect(find.textContaining('切换为「连续播放」后生效'), findsOneWidget);
      await _tap(tester, find.text('连续播放顺序'));
      await _tap(tester, _key('continuation-collection'));
      await _tap(tester, find.text('确定'));
      expect(find.text('分 P → 视频列表'), findsOneWidget);
      expect(find.textContaining('播完后　停在本集末尾'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      expect(
        find.textContaining('连续播放顺序　「分 P → 视频列表 → 视频合集」 → 「分 P → 视频列表」'),
        findsOneWidget,
      );
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-next'));
      expect(repo.settings.playbackMode, PlaybackMode.pause);
      expect(repo.settings.videoContinuation.active, [
        VideoContinuationSource.part,
        VideoContinuationSource.queue,
      ]);
    },
  );

  testWidgets(
    'preview follows the actual priority, queue boundary and draft edits',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-playback'));
      await _tap(tester, find.text('播放模式'));
      await _tap(tester, find.text('连续播放'));
      expect(find.textContaining('只想连播分 P 和列表'), findsOneWidget);
      expect(find.textContaining('从列表打开　P1 → P2 → 列表下一条'), findsOneWidget);
      expect(find.textContaining('直接打开　P1 → P2 → 合集第 3 集'), findsOneWidget);

      await _tap(tester, find.text('连续播放顺序'));
      await _tap(tester, findMaterialTooltip('上移视频列表'));
      await _tap(tester, _key('continuation-collection'));
      await _tap(tester, find.text('确定'));
      expect(find.textContaining('从列表打开　P1 → 列表下一条'), findsOneWidget);
      expect(find.textContaining('直接打开　P1 → P2 → 停止'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-edit-playback'));
      expect(find.text('视频列表 → 分 P'), findsOneWidget);
      await _tap(tester, find.text('返回确认'));
      await _tap(tester, _key('quick-next'));
      expect(repo.settings.playbackMode, PlaybackMode.continuous);
      expect(repo.settings.videoContinuation.active, [
        VideoContinuationSource.queue,
        VideoContinuationSource.part,
      ]);
    },
  );

  testWidgets(
    'upgrade previews queue restrictions and discards skipped changes',
    (tester) async {
      final repo = _Repository()
        ..entry = QuickSetupEntry.upgrade
        ..settings = AppSettings(
          playbackMode: PlaybackMode.continuous,
          videoContinuation: VideoContinuation(
            order: [VideoContinuationSource.related],
            enabled: VideoContinuationSource.values.toSet(),
          ),
        );
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-playback'));
      expect(find.textContaining('从列表打开　P1 → P2 → 列表下一条'), findsOneWidget);
      expect(find.textContaining('直接打开　P1 → 相关推荐'), findsOneWidget);
      await _tap(tester, find.text('连续播放顺序'));
      await _tap(tester, find.text('允许跳出播放列表'));
      await _tap(tester, find.text('确定'));
      expect(find.textContaining('从列表打开　P1 → 相关推荐'), findsOneWidget);
      await _tap(tester, find.text('跳过引导'));
      await _tap(tester, find.text('放弃并跳过'));
      expect(repo.writes, 0);
      expect(repo.settings.videoContinuation.allowLeavingQueue, isFalse);
    },
  );

  testWidgets(
    'back, discard and failure recovery leave the old settings intact',
    (tester) async {
      final repo = _Repository();
      final container = await _show(tester, repo);
      final initial = repo.settings;
      await _tap(tester, _key('quick-step-playback'));
      await _tap(tester, find.text('自动播放').last);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('推荐来源'), findsOneWidget);
      await _tap(tester, find.text('跳过引导'));
      await _tap(tester, find.text('继续设置'));
      await _tap(tester, _key('quick-review'));
      repo.fail = true;
      await _tap(tester, _key('quick-next'));
      expect(find.text('设置保存失败'), findsOneWidget);
      expect(
        container.read(settingsControllerProvider).requireValue,
        same(initial),
      );
      expect(repo.outcomes, isEmpty);
      await _tap(tester, find.text('返回编辑'));
      await _tap(tester, find.text('跳过引导'));
      repo.fail = false;
      await _tap(tester, find.text('放弃并跳过'));
      expect(repo.outcomes, [QuickSetupOutcome.skipped]);
      expect(repo.settings, same(initial));
    },
  );

  testWidgets(
    'narrow editor accepts exact input, reset restores automatic layout',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo, size: const Size(320, 690));
      await _tap(tester, find.text('视频卡片列数阈值'));
      await _tap(tester, _key('video-grid-column-2'));
      await tester.enterText(_key('video-grid-exact-width'), '350');
      await tester.pumpAndSettle();
      await _tap(tester, find.text('应用到预览'));
      expect(find.textContaining('示例网格宽度 312 · 1 列'), findsOneWidget);
      await _tap(tester, find.text('视频卡片列数阈值'));
      await _tap(tester, find.text('恢复默认'));
      await _tap(tester, find.text('应用到预览'));
      expect(find.textContaining('示例网格宽度 312 · 2 列'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      expect(find.text('沿用当前设置'), findsOneWidget);
      await _tap(tester, _key('quick-next'));
      expect(repo.writes, 0);
    },
  );

  testWidgets(
    'failure bypass is temporary and a later retry commits only once',
    (tester) async {
      final repo = _Repository()..fail = true;
      await _show(tester, repo);
      await _tap(tester, find.text('跳过引导'));
      await _tap(tester, find.text('本次先进入'));
      expect(find.byType(QuickSetupScreen), findsNothing);
      expect(await repo.quickSetupEntry(), QuickSetupEntry.firstUse);
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-skip'));
      await _tap(tester, find.text('跳过赞助'));
      expect(find.text('再试一次'), findsOneWidget);
      await _tap(tester, find.text('自动跳过官方片头／片尾'));
      await _tap(tester, _key('quick-next'));
      await _tap(tester, _key('quick-next'));
      repo.fail = false;
      await _tap(tester, find.text('重试'));
      expect(repo.writes, 1);
      expect(repo.outcomes, [QuickSetupOutcome.completed]);
    },
  );

  testWidgets(
    'wide desktop uses the window for a readable six-column preview and form',
    (tester) async {
      const window = Size(1920, 1031);
      final repo = _Repository()..entry = QuickSetupEntry.upgrade;
      repo.settings = repo.settings.copyWith(
        navigationMode: WorkspaceNavigationMode.dualTabs,
      );
      await _show(
        tester,
        repo,
        size: window,
        windowControls: const SizedBox(height: 44),
      );
      final panel = tester.getRect(_key('quick-setup-panel'));
      final frame = tester.getRect(_key('quick-preview-frame'));
      expect(panel.top, greaterThanOrEqualTo(44));
      expect(panel.width, greaterThan(window.width * .9));
      expect(panel.height, greaterThan((window.height - 44) * .9));
      expect(frame.width, greaterThan(panel.width * .5));
      expect(frame.height, greaterThan(panel.height * .5));
      expect(find.textContaining('示例网格宽度 1804 · 6 列'), findsOneWidget);
      expect(find.text('独立播放窗口'), findsOneWidget);
      expect(find.text('在海边等一场日落'), findsWidgets);
      expect(tester.getRect(find.text('界面主题')).left, greaterThan(frame.right));
      expect(find.text('界面字体'), findsOneWidget);
      await _tap(tester, _key('quick-more'));
      expect(find.text('界面字体'), findsNothing);
      await _tap(tester, _key('quick-step-playback'));
      expect(
        tester.getSize(_key('quick-preview-frame')).width,
        greaterThan(900),
      );
      await _tap(tester, _key('quick-step-playbackLayout'));
      final layoutFrame = tester.getRect(_key('quick-preview-frame'));
      expect(layoutFrame.width, greaterThan(900));
      expect(
        layoutFrame.bottom,
        lessThan(tester.getTopLeft(_key('quick-next')).dy),
      );
      await _tap(tester, _key('quick-review'));
      expect(
        tester.getRect(_key('quick-summary')).left,
        greaterThan(tester.getRect(_key('quick-preview-frame')).right),
      );
      await _tap(tester, _key('quick-edit-appearance'));
      for (final size in [
        const Size(390, 844),
        const Size(1366, 768),
        window,
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(find.text('界面字体'), findsNothing);
        expect(
          find.text('收起预览'),
          size.width < 760 ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
      expect(repo.writes, 0);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('subtitle preference previews the draft until confirmation', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo, size: const Size(390, 844));
    await _tap(tester, _key('quick-step-danmaku'));
    await _tap(tester, find.text('自动开启字幕'));
    await _tap(tester, find.widgetWithText(ListTile, '静音下允许 AI 字幕'));
    expect(find.textContaining('静音下允许 AI 字幕'), findsAtLeastNWidgets(2));
    await _tap(tester, _key('quick-review'));
    expect(find.textContaining('默认不显示字幕 → 静音下允许 AI 字幕'), findsOneWidget);
    expect(repo.settings.subtitlePreference, SubtitlePreference.off);
    expect(repo.writes, 0);
    await _tap(tester, _key('quick-next'));
    expect(
      repo.settings.subtitlePreference,
      SubtitlePreference.allowAiWhenMuted,
    );
    expect(repo.writes, 1);
  });

  testWidgets('home tab edits update the preview and wait for confirmation', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo, size: const Size(1440, 900));
    final preview = _key('quick-preview-frame');
    Finder live() => find.descendant(of: preview, matching: find.text('直播'));
    expect(live(), findsOneWidget);
    await _tap(tester, _key('home-tab-editor'));
    await _tap(tester, _key('home-tab-popular'));
    await _tap(tester, _key('home-tab-popular'));
    await _tap(tester, findMaterialTooltip('下移推荐'));
    await _tap(
      tester,
      find.descendant(of: find.byType(Dialog), matching: find.text('侧边栏')),
    );
    await _tap(tester, _key('home-tab-live'));
    await _tap(tester, find.text('确定'));
    expect(live(), findsNothing);
    expect(
      find.descendant(
        of: preview,
        matching: find.textContaining('热门　推荐', findRichText: true),
      ),
      findsOneWidget,
    );
    await _tap(tester, _key('quick-review'));
    expect(find.textContaining('宽屏首页顶部顺序'), findsOneWidget);
    expect(find.textContaining('显示直播入口'), findsOneWidget);
    expect(find.textContaining('显示热门入口'), findsNothing);
    expect(repo.settings.hiddenHomeTabs, isEmpty);
    expect(repo.settings.homeTabOrder.toJson(), isEmpty);
    expect(repo.writes, 0);
    await _tap(tester, _key('quick-next'));
    expect(repo.settings.hiddenHomeTabs, {HomeTab.live});
    expect(
      repo.settings.homeTabOrder[(compact: false, bar: HomeTabBar.home)].first,
      HomeTab.popular,
    );
    expect(repo.writes, 1);
  });

  testWidgets(
    'filter presets preview followed exemptions and merge with newer keywords',
    (tester) async {
      final repo = _Repository()..entry = QuickSetupEntry.upgrade;
      repo.settings = repo.settings.copyWith(
        recommendations: RecommendationSettings(minimumPlayCount: 75),
      );
      final container = await _show(tester, repo, size: const Size(390, 844));
      await _tap(tester, _key('quick-step-home'));
      Future<void> pick(String field, String value) async {
        await _tap(tester, find.text(field));
        await _tap(tester, find.widgetWithText(ListTile, value));
      }

      expect(find.textContaining('4 条示例中保留 3 条'), findsOneWidget);
      await pick('最低播放量', '不限');
      expect(find.textContaining('4 条示例中保留 4 条'), findsOneWidget);
      await pick('最低播放量', '75');
      expect(find.text('查看设置'), findsOneWidget);
      await pick('最低播放量', '500');
      await pick('最低点赞率', '3%');
      expect(find.textContaining('4 条示例中保留 2 条'), findsOneWidget);
      expect(find.text('已关注 · 沿线日记'), findsOneWidget);
      await _tap(tester, find.text('已关注 UP 豁免推荐过滤'));
      expect(find.textContaining('4 条示例中保留 1 条'), findsOneWidget);
      expect(find.text('蓝调时刻的城市'), findsOneWidget);
      expect(find.text('屏蔽带货评论'), findsNothing);
      await _tap(tester, find.textContaining('带货过滤'));
      await _tap(tester, find.text('屏蔽带货评论'));
      await _tap(tester, find.text('屏蔽带货动态'));
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('最低播放量　75 → 500'), findsOneWidget);
      expect(find.textContaining('最低点赞率　不限 → 3%'), findsOneWidget);
      expect(repo.writes, 0);

      await container
          .read(settingsControllerProvider.notifier)
          .update(
            (s) => s.copyWith(
              recommendations: s.recommendations.copyWith(
                titleKeywords: ['日落'],
              ),
              commentFilter: s.commentFilter.copyWith(keywords: ['示例']),
            ),
          );
      await _tap(tester, _key('quick-next'));
      final saved = repo.settings;
      expect(saved.recommendations.minimumPlayCount, 500);
      expect(saved.recommendations.minimumLikeRatio, 3);
      expect(saved.recommendations.exemptFollowed, isFalse);
      expect(saved.recommendations.titleKeywords, ['日落']);
      expect(saved.commentFilter.keywords, ['示例']);
      expect(saved.commentFilter.blockGoods, isTrue);
      expect(saved.dynamicFilter.blockGoods, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'display and mobile playback edits stay local when setup is skipped',
    (tester) async {
      final repo = _Repository();
      final initial = repo.settings;
      await _show(tester, repo, size: const Size(390, 844));
      await _tap(tester, _key('quick-more'));
      expect(findMaterialTooltip('在海边等一场日落'), findsWidgets);
      await _tap(tester, find.text('显示全文提示'));
      expect(findMaterialTooltip('在海边等一场日落'), findsNothing);
      await _tap(tester, find.text('全局过渡动画'));
      await _tap(tester, _key('quick-step-playback'));
      await _tap(tester, find.text('全屏方向'));
      await _tap(tester, find.widgetWithText(ListTile, '按视频方向'));
      await _tap(tester, _key('quick-more'));
      await _tap(tester, find.text('精选／上下滑自动连播'));
      expect(find.textContaining('播完进入下一条'), findsOneWidget);
      await _tap(tester, find.widgetWithText(ChoiceChip, '跟随播放控件'));
      expect(find.textContaining('视频信息和互动按钮　跟随播放控件'), findsOneWidget);
      await _tap(tester, find.text('快速收藏'));
      await _tap(tester, find.text('高能进度条'));
      await _tap(tester, find.text('允许与其他应用同时播放'));
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('全屏方向　自动 → 按视频方向'), findsOneWidget);
      expect(find.textContaining('快速收藏　关闭 → 开启'), findsOneWidget);
      expect(find.textContaining('视频信息和互动按钮　默认显示 → 跟随播放控件'), findsOneWidget);
      expect(find.text('确认这 8 项更改'), findsOneWidget);
      await _tap(tester, find.text('跳过引导'));
      await _tap(tester, find.text('放弃并跳过'));
      expect(repo.writes, 0);
      expect(repo.settings, same(initial));
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'mobile fullscreen and Android output are previewed and saved together',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo, size: const Size(390, 844));
      await _tap(tester, _key('quick-step-playback'));
      expect(
        tester.getTopLeft(find.text('全屏方向')).dy,
        lessThan(tester.getTopLeft(find.text('自动播放')).dy),
      );
      await _tap(tester, find.text('全屏方向'));
      await _tap(tester, find.widgetWithText(ListTile, '横屏'));
      expect(find.textContaining('全屏方向　横屏'), findsOneWidget);
      await _tap(tester, _key('quick-step-quality'));
      expect(find.text('Android 视频输出'), findsOneWidget);
      expect(find.text('兼容渲染'), findsOneWidget);
      await _tap(tester, find.text('解码直出纹理（实验）'));
      expect(find.textContaining('输出偏好　解码直出纹理（实验）'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('全屏方向　自动 → 横屏'), findsOneWidget);
      expect(
        find.textContaining('Android 视频输出　原生独立分层（默认） → 解码直出纹理（实验）'),
        findsOneWidget,
      );
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-next'));
      expect(repo.writes, 1);
      expect(repo.settings.fullScreenDirection, FullScreenDirection.landscape);
      expect(
        repo.settings.androidVideoOutput,
        AndroidVideoOutputPreference.directTexture,
      );
      expect(repo.settings.nativeVideoLayer, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'Apple and desktop output edits can be undone without touching Android',
    (tester) async {
      final repo = _Repository()..entry = QuickSetupEntry.upgrade;
      repo.settings = repo.settings.copyWith(nativeVideoLayer: false);
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-quality'));
      expect(find.text('视频输出'), findsOneWidget);
      expect(find.text('解码直出纹理（实验）'), findsNothing);
      expect(find.textContaining('输出偏好　兼容渲染'), findsOneWidget);
      await _tap(tester, find.text('原生独立分层（默认）'));
      await _tap(tester, find.text('兼容渲染'));
      expect(find.text('查看设置'), findsOneWidget);
      await _tap(tester, find.text('原生独立分层（默认）'));
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('视频输出　兼容渲染 → 原生独立分层（默认）'), findsOneWidget);
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-next'));
      expect(repo.settings.nativeVideoLayer, isTrue);
      expect(
        repo.settings.androidVideoOutput,
        AppSettings.defaultAndroidVideoOutput,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'software decoding retains a disabled output preference in setup',
    (tester) async {
      final repo = _Repository();
      repo.settings = repo.settings.copyWith(
        videoDecoding: VideoDecodingPreference.software,
      );
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-quality'));
      final layered = tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, '原生独立分层（默认）'),
      );
      expect(layered.selected, isTrue);
      expect(layered.onSelected, isNull);
      expect(find.textContaining('输出偏好　兼容渲染（软件解码）'), findsOneWidget);
      expect(find.textContaining('软件解码使用兼容渲染'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      await _tap(tester, _key('quick-next'));
      expect(repo.writes, 0);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'volume, video enhancement and danmaku preview follow the draft until saved',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo, size: const Size(1440, 900));
      await _tap(tester, _key('quick-step-playback'));
      expect(find.text('全屏方向'), findsNothing);
      expect(find.text('允许与其他应用同时播放'), findsNothing);
      await _tap(tester, _key('quick-step-quality'));
      await _tap(tester, _key('quick-默认音量'));
      expect(find.textContaining('默认音量 50%'), findsOneWidget);
      await _tap(tester, find.text('全局音量记忆'));
      expect(_key('quick-默认音量'), findsNothing);
      expect(find.textContaining('启动时沿用上次音量'), findsOneWidget);
      await _tap(tester, find.text('全局音量记忆'));
      expect(find.text('仅对番剧和国创自动开启'), findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, '效率'));
      expect(find.textContaining('效率档 · 仅番剧和国创'), findsOneWidget);
      await _tap(tester, find.text('仅对番剧和国创自动开启'));
      expect(find.textContaining('效率档 · 兼容的点播视频'), findsOneWidget);
      await _tap(tester, _key('quick-step-danmaku'));
      await _tap(tester, _key('quick-滚动速度'));
      expect(find.textContaining('· 1.25×'), findsOneWidget);
      await _tap(tester, _key('quick-review'));
      expect(find.text('确认这 4 项更改'), findsOneWidget);
      expect(find.textContaining('默认音量　100% → 50%'), findsOneWidget);
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-next'));
      expect(repo.writes, 1);
      expect(repo.settings.defaultVolume, 50);
      expect(repo.settings.superResolution, SuperResolution.efficiency);
      expect(repo.settings.animeOnlySuperResolution, isFalse);
      expect(repo.settings.danmakuSpeed, 1.25);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'playback layout previews each page and merges only confirmed changes',
    (tester) async {
      final repo = _Repository()..entry = QuickSetupEntry.upgrade;
      repo.settings = repo.settings.copyWith(
        responsiveLayout: ResponsiveLayoutSettings(
          playbackSplitStyles: {
            PlaybackSplitPage.pgc: PlaybackSplitStyle.below,
          },
        ),
      );
      final container = await _show(tester, repo);
      await _tap(tester, _key('quick-step-playback'));
      await _tap(tester, _key('quick-next'));
      final player = _key('quick-layout-player');
      final summary = _key('quick-layout-summary');
      final info = _key('quick-layout-info');
      Future<void> choose(String text) =>
          _tap(tester, find.widgetWithText(ChoiceChip, text));
      void expectRight() {
        expect(
          tester.getTopLeft(summary).dx,
          closeTo(tester.getTopRight(player).dx, .01),
        );
        expect(tester.getTopLeft(info), tester.getTopLeft(summary));
      }

      void expectBelow() {
        expect(
          tester.getTopLeft(summary).dy,
          closeTo(tester.getBottomLeft(player).dy, .01),
        );
        expect(tester.getTopLeft(summary).dx, tester.getTopLeft(player).dx);
        expect(
          tester.getTopLeft(info).dx,
          closeTo(tester.getTopRight(player).dx, .01),
        );
      }

      expectRight();
      await choose('番剧');
      expectBelow();
      expect(find.text('选集 · 评论'), findsOneWidget);
      expect(find.text('查看设置'), findsOneWidget);
      await choose('课程');
      expectRight();
      expect(find.text('课时 · 评论'), findsOneWidget);
      await choose('信息在下方');
      expectBelow();
      await choose('直播');
      expect(find.text('直播聊天'), findsOneWidget);
      expectRight();
      await choose('自动');
      expectBelow();
      final width = _key('quick-layout-preview-width');
      tester.widget<Slider>(width).onChanged?.call(1920);
      await tester.pumpAndSettle();
      expectRight();
      await choose('视频');
      await choose('信息在下方');
      expectBelow();
      await choose('信息在右侧');
      expectRight();
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-review'));
      expect(find.text('确认这 2 项更改'), findsOneWidget);
      expect(find.textContaining('课程页左右布局样式　信息在右侧 → 信息在下方'), findsOneWidget);
      expect(find.textContaining('直播页左右布局样式　信息在右侧 → 自动'), findsOneWidget);
      final controller = container.read(settingsControllerProvider.notifier);
      await controller.setPlaybackSplitStyle(
        PlaybackSplitPage.video,
        PlaybackSplitStyle.automatic,
      );
      await controller.setNavigationBreakpoints(720, 1440);
      await _tap(tester, _key('quick-next'));
      final saved = repo.settings.responsiveLayout;
      expect(saved.navigationBarBreakpoint, 720);
      expect(saved.playbackSplitStyles, {
        PlaybackSplitPage.video: PlaybackSplitStyle.automatic,
        PlaybackSplitPage.pgc: PlaybackSplitStyle.below,
        PlaybackSplitPage.course: PlaybackSplitStyle.below,
        PlaybackSplitPage.live: PlaybackSplitStyle.automatic,
      });
    },
  );

  testWidgets(
    'playback layout uses the exact split threshold, sidebar size and initial visibility',
    (tester) async {
      final repo = _Repository();
      await _show(tester, repo);
      await _tap(tester, _key('quick-step-playbackLayout'));
      await _tap(tester, find.text('播放页左右布局阈值'));
      expect(_key('setup-grid-preview-width'), findsNothing);
      final field = _key('layout-breakpoint-0');
      await tester.enterText(field, '599');
      await _tap(tester, find.text('应用到预览'));
      expect(find.text('请输入 600–6000 之间的整数'), findsOneWidget);
      await tester.enterText(field, '1281');
      await _tap(tester, find.text('应用到预览'));
      final info = _key('quick-layout-info');
      final player = _key('quick-layout-player');
      expect(tester.getTopLeft(info), tester.getBottomLeft(player));
      expect(find.textContaining('上下布局 · 页宽达到 1281'), findsOneWidget);
      tester
          .widget<Slider>(_key('quick-layout-preview-width'))
          .onChanged
          ?.call(1281);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(info), tester.getTopRight(player));
      final sidebar = tester.widget<Slider>(_key('quick-播放页右侧栏宽度'));
      expect(sidebar.divisions, 12);
      sidebar.onChanged?.call(300);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(info).width /
            (tester.getSize(info).width + tester.getSize(player).width),
        closeTo(300 / 1281, .001),
      );
      await _tap(tester, find.text('自动收起播放页侧边栏'));
      expect(info, findsNothing);
      await _tap(tester, find.text('展开示例信息'));
      expect(info, findsOneWidget);
      expect(repo.writes, 0);
      await _tap(tester, _key('quick-review'));
      expect(find.text('确认这 3 项更改'), findsOneWidget);
      expect(
        find.textContaining('播放页左右布局阈值　1000 逻辑像素 → 1281 逻辑像素'),
        findsOneWidget,
      );
      await _tap(tester, _key('quick-next'));
      expect(repo.writes, 1);
      expect(repo.settings.responsiveLayout.playbackSideBySideWidth, 1281);
      expect(repo.settings.responsiveLayout.playbackSidebarWidth, 300);
      expect(repo.settings.autoCollapsePlaybackSidebar, isTrue);
    },
  );

  testWidgets('narrow playback layout can reset and discard custom widths', (
    tester,
  ) async {
    final repo = _Repository()..entry = QuickSetupEntry.upgrade;
    repo.settings = repo.settings.copyWith(
      responsiveLayout: ResponsiveLayoutSettings(
        playbackSideBySideWidth: 6000,
        playbackSidebarWidth: 300,
      ),
    );
    await _show(tester, repo, size: const Size(360, 740));
    await _tap(tester, _key('quick-step-playbackLayout'));
    expect(find.text('示例页宽 6000 逻辑像素'), findsOneWidget);
    expect(_key('quick-layout-summary'), findsOneWidget);
    await _tap(tester, find.text('播放页左右布局阈值'));
    await _tap(tester, find.text('恢复默认'));
    await _tap(tester, find.text('应用到预览'));
    await _tap(tester, find.widgetWithText(ChoiceChip, '信息在下方'));
    await _tap(tester, _key('quick-review'));
    expect(
      find.textContaining('播放页左右布局阈值　6000 逻辑像素 → 1000 逻辑像素'),
      findsOneWidget,
    );
    await _tap(tester, _key('quick-edit-playbackLayout'));
    expect(find.textContaining('视频页 · 左右布局 · 信息在下方'), findsOneWidget);
    await _tap(tester, find.text('跳过引导'));
    await _tap(tester, find.text('放弃并跳过'));
    expect(repo.writes, 0);
    expect(repo.settings.responsiveLayout.playbackSideBySideWidth, 6000);
    expect(repo.settings.responsiveLayout.playbackSplitStyles, isEmpty);
  });

  testWidgets('only the quick setup form moves between steps and review', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo, size: const Size(1300, 900));
    final frame = _key('quick-preview-frame');
    final next = _key('quick-next');
    await tester.tap(next);
    await tester.pump();
    final title = find.text('让首页更合心意');
    final start = tester.getTopLeft(title);
    final preview = tester.getRect(frame);
    final button = tester.getRect(next);
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.getTopLeft(title).dx, lessThan(start.dx));
    expect(tester.getRect(frame), preview);
    expect(tester.getRect(next), button);
    await tester.tap(find.text('上一步'));
    await tester.pump();
    final form = _key('quick-more');
    final returning = tester.getTopLeft(form).dx;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(form).dx, greaterThan(returning));
    await tester.tap(_key('quick-review'));
    await tester.pump();
    final edit = _key('quick-edit-appearance');
    final reviewStart = tester.getTopLeft(edit).dx;
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(edit).dx, lessThan(reviewStart));
    expect(repo.writes, 0);
  });

  testWidgets(
    'quick setup previews both dark palettes before saving',
    (tester) async {
      tester.binding.platformDispatcher.platformBrightnessTestValue =
          Brightness.dark;
      addTearDown(
        tester.binding.platformDispatcher.clearPlatformBrightnessTestValue,
      );
      final repo = _Repository();
      await _show(tester, repo);
      for (final label in ['跟随系统', '中性深灰', '深色', '中性深灰']) {
        await _tap(tester, find.widgetWithText(ChoiceChip, label));
        final theme = Theme.of(tester.element(find.text('界面主题')));
        expect(theme.brightness, Brightness.dark);
        expect(
          theme.scaffoldBackgroundColor,
          label == '中性深灰' ? const Color(0xFF141414) : const Color(0xFF141D27),
        );
        final content = label == '中性深灰'
            ? const Color(0xFF1C1C1C)
            : const Color(0xFF1C2530);
        for (final key in ['quick-setup-panel', 'quick-preview-frame']) {
          expect(tester.widget<Material>(_key(key)).color, content);
        }
        expect(repo.writes, 0);
      }
      await _tap(tester, _key('quick-review'));
      expect(find.textContaining('跟随系统 → 中性深灰'), findsOneWidget);
      expect(repo.settings.theme, AppThemePreference.system);
      await _tap(tester, _key('quick-next'));
      expect(repo.settings.theme, AppThemePreference.darkNeutral);
      expect(repo.writes, 1);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets('rotation keeps theme preview and step without applying early', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo, size: const Size(390, 844));
    await _tap(tester, find.widgetWithText(ChoiceChip, '深色'));
    await _tap(tester, _key('quick-step-home'));
    await _tap(tester, find.text('首页推荐使用游客身份'));
    for (final size in [
      const Size(844, 390),
      const Size(1200, 840),
      const Size(390, 844),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(find.text('推荐来源'), findsOneWidget);
      expect(
        Theme.of(tester.element(find.text('推荐来源'))).brightness,
        Brightness.dark,
      );
      expect(find.text('查看更改 (2)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(repo.writes, 0);
    await _tap(tester, _key('quick-review'));
    await _tap(tester, _key('quick-next'));
    expect(repo.settings.theme, AppThemePreference.dark);
    expect(repo.settings.recommendations.homeAsGuest, isTrue);
    expect(repo.writes, 1);
  });

  testWidgets('TV uses remote steps for volume and hides mobile controls', (
    tester,
  ) async {
    final repo = _Repository();
    repo.settings = repo.settings.copyWith(defaultVolume: 99.7);
    await _show(tester, repo, tv: true, size: const Size(1280, 720));
    await _tap(tester, _key('quick-step-playback'));
    await _tap(tester, _key('quick-more'));
    expect(find.text('全屏方向'), findsNothing);
    expect(find.text('允许与其他应用同时播放'), findsNothing);
    await _tap(tester, _key('quick-step-quality'));
    Future<void> adjust(int from, LogicalKeyboardKey direction) async {
      await _tap(tester, find.text('默认音量 · $from%'));
      await tester.sendKeyEvent(direction);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await adjust(100, LogicalKeyboardKey.arrowLeft);
    expect(find.text('默认音量 · 99%'), findsOneWidget);
    await adjust(99, LogicalKeyboardKey.arrowRight);
    expect(find.text('查看设置'), findsOneWidget);
    await adjust(100, LogicalKeyboardKey.arrowLeft);
    expect(repo.writes, 0);
    await _tap(tester, _key('quick-review'));
    await _tap(tester, _key('quick-next'));
    expect(repo.settings.defaultVolume, 99);
  });

  testWidgets('TV directional focus can select a step, go back and skip', (
    tester,
  ) async {
    final repo = _Repository();
    await _show(tester, repo, tv: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('推荐来源'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('欢迎使用哔帆'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(repo.outcomes, [QuickSetupOutcome.skipped]);
  });

  for (final tv in [false, true]) {
    testWidgets(
      'all ${tv ? 'six' : 'seven'} steps fit ${tv ? 'TV' : 'narrow phone with large text'}',
      (tester) async {
        final repo = _Repository();
        await _show(
          tester,
          repo,
          tv: tv,
          size: tv ? const Size(1280, 720) : const Size(320, 700),
          scale: tv ? 1 : 1.4,
        );
        expect(find.text('视频卡片列数阈值'), tv ? findsNothing : findsOneWidget);
        expect(
          _key('quick-step-playbackLayout'),
          tv ? findsNothing : findsOneWidget,
        );
        for (var i = 0; i < (tv ? 6 : 7); i++) {
          if (!tv) {
            await _tap(tester, find.text('收起预览'));
            await _tap(tester, find.text('展开预览'));
          }
          final more = find.textContaining('更多');
          if (more.evaluate().isNotEmpty) await _tap(tester, more.last);
          await _tap(tester, _key('quick-next'));
          expect(tester.takeException(), isNull);
        }
        expect(find.text('沿用当前设置'), findsOneWidget);
        await _tap(tester, _key('quick-next'));
        expect(repo.writes, 0);
        expect(repo.outcomes, [QuickSetupOutcome.completed]);
      },
    );
  }
}

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<ProviderContainer> _container(_Repository repo) async {
  final container = ProviderContainer(
    overrides: [
      authControllerProvider.overrideWith(_Guest.new),
      settingsRepositoryProvider.overrideWithValue(repo),
      quickSetupRepositoryProvider.overrideWithValue(repo),
      networkQualitySupportedProvider.overrideWithValue(true),
    ],
  );
  addTearDown(container.dispose);
  await container.read(settingsControllerProvider.future);
  await container.read(quickSetupStartupProvider.future);
  return container;
}

Future<ProviderContainer> _show(
  WidgetTester tester,
  _Repository repo, {
  Size size = const Size(1100, 820),
  Widget? windowControls,
  bool tv = false,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final container = await _container(repo);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: TelevisionScope(
            enabled: tv,
            safeInsetPercent: 4,
            economy: false,
            chooseMode: null,
            offerMode: null,
            child: child!,
          ),
        ),
        home: Consumer(
          builder: (context, ref, _) {
            final entry = ref.watch(pendingQuickSetupProvider);
            return entry == null
                ? const SizedBox.shrink()
                : QuickSetupScreen(
                    entry: entry,
                    windowControls: windowControls,
                  );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

class _Guest extends AuthController {
  @override
  AuthState build() => const AuthState();
}

class _Repository implements SettingsRepository, QuickSetupRepository {
  AppSettings settings = const AppSettings.defaults();
  QuickSetupEntry entry = QuickSetupEntry.firstUse;
  final outcomes = <QuickSetupOutcome>[];
  int writes = 0;
  bool fail = false;
  Completer<void>? wait;

  @override
  Future<AppSettings> load() async => settings;

  @override
  Future<void> save(AppSettings value) async {
    writes++;
    settings = value;
  }

  @override
  Future<QuickSetupEntry> quickSetupEntry() async => entry;

  @override
  Future<void> finishQuickSetup(
    QuickSetupOutcome outcome,
    AppSettings? changes,
  ) async {
    await wait?.future;
    if (fail) throw Exception('test failure');
    if (changes != null) await save(changes);
    outcomes.add(outcome);
    entry = QuickSetupEntry.handled;
  }
}
