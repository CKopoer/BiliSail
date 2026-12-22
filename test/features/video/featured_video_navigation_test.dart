import 'dart:async';

import 'package:bili_player/bili_player.dart' show PlaybackPhase;
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/workspace_root_page.dart';
import 'package:bilisail/core/presentation/input_scope.dart';
import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/comments/application/comments_controller.dart';
import 'package:bilisail/features/comments/domain/comments_repository.dart';
import 'package:bilisail/features/feed/application/featured_feed_controller.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_actions_controller.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/features/video/presentation/featured_video_screen.dart';
import 'package:bilisail/features/video/presentation/video_actions_bar.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bilisail/shared/ui/comments_panel.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/featured_navigation_scope.dart';
import 'package:bilisail/shared/ui/featured_paging_scope.dart';
import 'package:bilisail/shared/ui/measured_list_view.dart';
import 'package:bilisail/shared/ui/playback_navigation.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/input_test_app.dart';
import '../../support/material_tooltip_finder.dart';
import '../../support/system_media_playback_fixture.dart';
import '../../support/text_selection.dart';
import '../../support/video_card_fake_engine.dart';
import '../../support/window_service_fake.dart';
import 'video_actions_bar_test.dart'
    show FakeActions, FakeAuth, FakeVideoFeedback;

void main() {
  for (final seeded in [false, true]) {
    testWidgets('feedback removes only the confirmed card (seeded: $seeded)', (
      tester,
    ) async {
      _size(tester, seeded ? 390 : 1200);
      final videos = _Videos(withPanelContent: true);
      if (seeded) {
        videos.items[0] = VideoSummary(
          id: videos.items[0].id,
          previewCid: '1',
          title: '片段 1',
          coverUrl: '',
          author: '作者',
          duration: const Duration(minutes: 1),
          recommendationFeedback: RecommendationFeedback.app(
            aid: '1',
            ownerMid: '8',
            identityRevision: 1,
            goto: 'vertical_av',
            trackId: 'seed-track',
            reasons: const [
              RecommendationFeedbackReason(
                id: '3',
                name: '不看频道 #旅行#',
                kind: RecommendationFeedbackReasonKind.dislike,
                tagId: '32',
              ),
              RecommendationFeedbackReason(
                id: '3',
                name: '内容不适',
                kind: RecommendationFeedbackReasonKind.feedback,
              ),
            ],
          ),
        );
      }
      final feedback = FakeVideoFeedback();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuth(true)),
            videoRepositoryProvider.overrideWithValue(videos),
            videoActionsRepositoryProvider.overrideWithValue(FakeActions()),
            videoFeedbackRepositoryProvider.overrideWithValue(feedback),
          ],
          child: InputTestApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: _screen(
                videos,
                seeded: seeded,
                source: seeded ? FeaturedSource.mobile : FeaturedSource.desktop,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> submit({bool channel = false}) async {
        await tester.tap(findMaterialTooltip('更多'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('不感兴趣'));
        await tester.pumpAndSettle();
        if (channel) expect(find.text('内容反馈'), findsOneWidget);
        await tester.tap(find.text(channel ? '不看频道 #旅行#' : '我不想看该视频'));
        await tester.pumpAndSettle();
      }

      final first = feedback.pending = Completer<void>();
      await submit(channel: seeded);
      expect(feedback.writes.single.aid, '1');
      if (seeded) {
        expect(feedback.writes.single.trackId, 'seed-track');
        expect(feedback.writes.single.selectedReason?.tagId, '32');
      }
      await tester.tap(findMaterialTooltip('更多'));
      await tester.pumpAndSettle();
      for (final label in ['不感兴趣', '一键三连']) {
        final busyItem = tester.widget<PopupMenuItem<String>>(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(PopupMenuItem<String>),
          ),
        );
        expect(busyItem.enabled, isFalse);
      }
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
      first.completeError(const UnknownWriteOutcome());
      await tester.pumpAndSettle();
      expect(feedback.writes, hasLength(1));
      expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
      feedback.pending = null;
      await submit(channel: seeded);
      expect(feedback.writes, hasLength(2));
      expect(feedback.reads, 0);
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);

      // Swipe while the second write is pending. A late response must not
      // remove the new video or advance playback a second time.
      final delayed = feedback.pending = Completer<void>();
      await submit();
      expect(feedback.writes.last.aid, '2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-3')), findsOneWidget);
      expect(feedback.lastWrite?.isCancelled, isTrue);
      delayed.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-3')), findsOneWidget);
    });
  }
  for (final (width, prefix) in [
    (390.0, 'workspace-bottom'),
    (1200.0, 'workspace-nav'),
  ]) {
    testWidgets('$prefix refreshes only when featured is already selected', (
      tester,
    ) async {
      _size(tester, width);
      final videos = _Videos();
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (_, state, child) => BiliAppShell(
              location: state.uri.toString(),
              navigationMode: WorkspaceNavigationMode.singlePage,
              pageBuilder: (_, tab) => WorkspaceRootPage(
                location: tab.location,
                featuredBuilder: (_, _) => _screen(videos),
                feedBuilder: _placeholder,
                accountBuilder: _placeholder,
                messagesBuilder: _placeholder,
                downloadsBuilder: _placeholder,
                settingsBuilder: _placeholder,
              ),
              child: child,
            ),
            observers: [],
            routes: [
              for (final path in ['/', '/featured', '/me'])
                GoRoute(path: path, builder: (_, _) => const SizedBox()),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        _withVideos(videos, InputTestApp.router(routerConfig: router)),
      );
      await tester.pumpAndSettle();

      Future<void> select(String section, {String? using}) async {
        await tester.tap(find.byKey(ValueKey('${using ?? prefix}-$section')));
        await tester.pumpAndSettle();
      }

      expect(videos.refreshes, isEmpty);
      await select('featured');
      expect(videos.refreshes, [false]);
      expect(find.byTooltip('换一批'), findsNothing);
      expect(find.byTooltip('上一条'), findsNothing);
      expect(find.byTooltip('下一条'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('$prefix-featured')),
          matching: find.text('精选'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('workspace-media-title')),
        width > 600 ? findsOneWidget : findsNothing,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);

      videos.failNext = true;
      await select('featured');
      expect(videos.refreshes, [false, true]);
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      await tester.tap(find.textContaining('重试'));
      await tester.pumpAndSettle();
      expect(videos.refreshes, [false, true, true]);
      expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await select('mine');
      await select('featured');
      expect(videos.refreshes, [false, true, true]);
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      router.go('/me');
      await tester.pumpAndSettle();
      router.go('/featured?tab=home');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      expect(videos.refreshes, hasLength(3));
      final otherWidth = width > 600 ? 390.0 : 1200.0;
      tester.view.display.size = Size(otherWidth, 800);
      tester.view.physicalSize = Size(otherWidth, 800);
      await tester.pumpAndSettle();
      expect(videos.refreshes, hasLength(3));
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      await select(
        'featured',
        using: width > 600 ? 'workspace-bottom' : 'workspace-nav',
      );
      expect(videos.refreshes, [false, true, true, true]);
      expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
    });
  }

  testWidgets(
    'swiping hides the bottom bar and the player toolbar Back restores it',
    (tester) async {
      _size(tester, 390);
      final videos = _Videos();
      final session = PlaybackSession(
        engine: _PlaybackEngine(),
        repository: SystemMediaFixtureRepository(),
        progress: SystemMediaFixtureProgress(),
        accountScope: () => 'guest',
      );
      addTearDown(session.close);
      final settings = const AppSettings.defaults().copyWith(
        playerControlsMode: PlayerControlsMode.click,
      );
      final window = FakePlaybackWindowService(
        viewId: tester.view.viewId,
        setFullScreen: (_) async {},
        activate: () async {},
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoRepositoryProvider.overrideWithValue(videos),
            playbackSessionProvider.overrideWithValue(session),
          ],
          child: InputTestApp(
            home: BiliAppShell(
              location: '/featured',
              navigationMode: WorkspaceNavigationMode.singlePage,
              pageBuilder: (_, _) => _screen(
                videos,
                onOpenDetails: (_, _, _) {},
                playerBuilder: (_, detail, part) => PlaybackPanel(
                  detail: detail,
                  part: part,
                  settings: settings,
                  window: window,
                  onToggleComments: () {},
                ),
              ),
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final back = find.byKey(const ValueKey('player-back'));
      final topBar = find.byKey(const ValueKey('player-control-title-layer'));
      final pager = find.byType(PageView);
      final details = findMaterialTooltip('进入视频详情').hitTestable();
      expect(bar.hitTestable(), findsOneWidget);
      expect(back, findsNothing);

      await tester.timedDrag(
        pager,
        const Offset(0, -45),
        const Duration(milliseconds: 500),
      );
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(bar.hitTestable(), findsOneWidget);

      await tester.drag(pager, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      expect(bar, findsNothing);
      expect(back.hitTestable(), findsNothing);
      expect(details, findsNothing);

      await tester.tap(pager);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(details, findsOneWidget);
      expect(
        find.descendant(of: topBar, matching: back.hitTestable()),
        findsOneWidget,
      );
      expect(tester.getCenter(back).dy, tester.getCenter(details).dy);
      expect(
        tester.getRect(back).right,
        lessThanOrEqualTo(tester.getRect(details).left),
      );

      final player = tester.element(find.byType(PlaybackPanel));
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(bar.hitTestable(), findsOneWidget);
      expect(back, findsNothing);
      expect(tester.element(find.byType(PlaybackPanel)), same(player));
      expect(session.part?.cid, '2');

      await tester.drag(pager, const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(bar.hitTestable(), findsOneWidget);
      expect(back, findsNothing);

      await tester.drag(pager, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      expect(bar, findsNothing);
      expect(back.hitTestable(), findsNothing);
      await session.setAudioOnly(true);
      await tester.pumpAndSettle();
      expect(details, findsOneWidget);
      expect(
        tester.getRect(back).right,
        lessThanOrEqualTo(tester.getRect(details).left),
      );
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(bar.hitTestable(), findsOneWidget);
      expect(back, findsNothing);
      expect(videos.refreshes, [false]);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'featured shares the workspace sidebar controls and saved state',
    (tester) async {
      _size(tester, 1200);
      final videos = _Videos();
      final collapsed = ValueNotifier(true);
      final changes = <bool>[];
      addTearDown(collapsed.dispose);
      await tester.pumpWidget(
        _withVideos(
          videos,
          InputTestApp(
            home: ValueListenableBuilder<bool>(
              valueListenable: collapsed,
              builder: (context, value, child) => BiliAppShell(
                location: '/featured',
                navigationMode: WorkspaceNavigationMode.singlePage,
                sidebarCollapsed: value,
                onSidebarCollapsedChanged: (value) {
                  changes.add(value);
                  collapsed.value = value;
                },
                pageBuilder: (_, _) =>
                    _screen(videos, withNavigationToggle: true),
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final toolbar = find.byKey(const ValueKey('workspace-sidebar-toggle'));
      final sidebar = find.byKey(const ValueKey('workspace-sidebar-region'));
      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final player = find.byKey(const ValueKey('playing-1'));
      final playerElement = tester.element(player);
      Finder toggle(String tooltip) => find.descendant(
        of: find.byType(FeaturedNavigationToggle),
        matching: find.byTooltip(tooltip),
      );

      expect(tester.getSize(sidebar).width, 0);
      expect(toggle('展开侧栏').hitTestable(), findsOneWidget);
      await tester.tap(toggle('展开侧栏'));
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 76);
      expect(toggle('收起侧栏').hitTestable(), findsOneWidget);
      expect(changes, [false]);

      await tester.tap(toolbar);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 0);
      expect(toggle('展开侧栏').hitTestable(), findsOneWidget);
      expect(changes, [false, true]);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 76);
      expect(toggle('收起侧栏').hitTestable(), findsOneWidget);
      expect(changes, [false, true, false]);

      tester.view.display.size = const Size(390, 800);
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(toggle('收起侧栏'), findsNothing);
      await tester.tap(toggle('收起底栏'));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      expect(changes, [false, true, false]);

      tester.view.display.size = const Size(1200, 800);
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 76);
      expect(toggle('收起侧栏').hitTestable(), findsOneWidget);
      expect(tester.element(player), same(playerElement));
      expect(videos.refreshes, [false]);

      await tester.drag(find.byType(PageView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
      expect(tester.getSize(sidebar).width, 76);
      expect(find.byKey(const ValueKey('player-back')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'mobile Back closes featured details before restoring the bottom bar',
    (tester) async {
      _size(tester, 390);
      final videos = _Videos(withPanelContent: true);
      final router = GoRouter(
        initialLocation: '/featured',
        routes: [
          ShellRoute(
            builder: (_, state, child) => BiliAppShell(
              location: state.uri.toString(),
              navigationMode: WorkspaceNavigationMode.singlePage,
              pageBuilder: (_, tab) => tab.isFeatured
                  ? _screen(videos, withNavigationToggle: true)
                  : const SizedBox(),
              child: child,
            ),
            routes: [
              for (final path in ['/', '/featured'])
                GoRoute(path: path, builder: (_, _) => const SizedBox()),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_GuestAuth.new),
            videoRepositoryProvider.overrideWithValue(videos),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> back() async {
        if (defaultTargetPlatform == TargetPlatform.iOS) {
          await tester.dragFrom(const Offset(5, 310), const Offset(220, 0));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
      }

      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final exit = find.text('退出哔帆？');
      await tester.tap(find.byTooltip('收起底栏'));
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      await tester.tap(find.text('片段 1'));
      await tester.pumpAndSettle();
      expect(find.byType(CloseButton), findsOneWidget);

      await back();
      expect(find.byType(CloseButton), findsNothing);
      expect(bar, findsNothing);
      expect(exit, findsNothing);

      final player = find.byKey(const ValueKey('playing-1'));
      final retained = tester.element(player);
      await back();
      expect(bar.hitTestable(), findsOneWidget);
      expect(exit, findsNothing);
      expect(tester.element(player), same(retained));
      expect(videos.refreshes, [false]);

      await back();
      expect(router.routeInformationProvider.value.uri.path, '/');
      expect(exit, findsNothing);
      if (defaultTargetPlatform == TargetPlatform.android) {
        await back();
        expect(exit, findsOneWidget);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('featured introduction opens expanded and reuses video tags', (
    tester,
  ) async {
    _size(tester, 390);
    final videos = _Videos();
    final id = videos.items.first.id;
    const tag = '剪辑 & 配乐';
    final reads = <VideoId>[];
    final searches = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoRepositoryProvider.overrideWithValue(videos),
          videoTagsProvider.overrideWith((ref, id) {
            reads.add(id);
            return [tag];
          }),
        ],
        child: InputTestApp(
          home: Scaffold(body: _screen(videos, onSearchTag: searches.add)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, isEmpty);
    await tester.tap(find.text('片段 1'));
    await tester.pumpAndSettle();
    expect(find.text('1234'), findsOneWidget);
    expect(find.text('56'), findsOneWidget);
    expect(find.text('2026-11-28 12:00:00'), findsOneWidget);
    expect(find.text('简介'), findsOneWidget);
    expect(await selectAndCopyText(tester, find.text(id.value)), id.value);
    await tester.tap(find.text(tag));
    expect(searches, [tag]);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text(id.value), findsNothing);
    expect(find.text('简介'), findsNothing);
    expect(find.text(tag), findsNothing);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text(tag), findsOneWidget);
    expect(reads, [id]);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片段 1'));
    await tester.pumpAndSettle();
    expect(find.text(id.value), findsOneWidget);
    expect(find.text('简介'), findsOneWidget);
    expect(find.text(tag), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  for (final comments in [true, false]) {
    testWidgets(
      'featured ${comments ? 'comments' : 'description'} scroll leaves the bottom navigation alone',
      (tester) async {
        _size(tester, 390);
        final videos = _Videos(withPanelContent: true);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuth.new),
              videoRepositoryProvider.overrideWithValue(videos),
              videoCommentsRepositoryProvider.overrideWithValue(_Comments()),
            ],
            child: InputTestApp(
              home: BiliAppShell(
                location: '/featured',
                navigationMode: WorkspaceNavigationMode.singlePage,
                pageBuilder: (_, _) =>
                    _screen(videos, withNavigationToggle: true),
                child: const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
        final pager = find.byType(PageView);
        final list = find.byType(comments ? MeasuredListView : ListView);
        ScrollPosition position() => tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position;

        Future<void> openPanel(int clip) async {
          await tester.tap(
            comments
                ? find.descendant(
                    of: find.byType(FeaturedVideoActions),
                    matching: findMaterialTooltip('评论'),
                  )
                : find.text('片段 $clip'),
          );
          await tester.pumpAndSettle();
        }

        Future<void> wheel(Finder area, double dy) async {
          tester.binding.handlePointerEvent(
            PointerScrollEvent(
              kind: PointerDeviceKind.mouse,
              position: tester.getCenter(area),
              scrollDelta: Offset(0, dy),
            ),
          );
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 190));
        }

        Future<void> drag(double dy) async {
          await tester.timedDrag(
            list,
            Offset(0, dy),
            const Duration(milliseconds: 300),
          );
          await tester.pumpAndSettle();
        }

        expect(bar.hitTestable(), findsOneWidget);
        await openPanel(1);
        await drag(-160);
        final afterDrag = position().pixels;
        expect(afterDrag, greaterThan(0));
        expect(bar.hitTestable(), findsOneWidget);
        await wheel(list, 130);
        expect(position().pixels, greaterThan(afterDrag));
        expect(bar.hitTestable(), findsOneWidget);

        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        await wheel(pager, 130);
        expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
        expect(bar.hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('收起底栏'));
        await tester.pumpAndSettle();
        expect(bar, findsNothing);

        await openPanel(2);
        position().jumpTo(300);
        await tester.pumpAndSettle();
        await drag(120);
        final afterReverseDrag = position().pixels;
        expect(afterReverseDrag, lessThan(300));
        expect(bar, findsNothing);
        await wheel(list, -130);
        expect(position().pixels, lessThan(afterReverseDrag));
        expect(bar, findsNothing);
        position().jumpTo(0);
        await tester.pumpAndSettle();
        await wheel(list, -130);
        await drag(120);
        expect(bar, findsNothing);

        await tester.tap(find.byType(CloseButton));
        await tester.pumpAndSettle();
        await wheel(pager, -130);
        expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
        expect(bar, findsNothing);
        await tester.tap(find.byTooltip('展开底栏'));
        await tester.pumpAndSettle();
        expect(bar.hitTestable(), findsOneWidget);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('failed featured details still let the user restore navigation', (
    tester,
  ) async {
    _size(tester, 390);
    final videos = _Videos()..unavailableCid = '2';
    await tester.pumpWidget(
      _withVideos(
        videos,
        InputTestApp(
          home: BiliAppShell(
            location: '/featured',
            navigationMode: WorkspaceNavigationMode.singlePage,
            pageBuilder: (_, _) => _screen(videos, withNavigationToggle: true),
            child: const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
    await tester.tap(find.byTooltip('收起底栏'));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('找不到此视频分 P'), findsOneWidget);
    expect(bar, findsNothing);
    final back = find.byKey(const ValueKey('player-back'));
    expect(back.hitTestable(), findsOneWidget);
    final restore = find.byTooltip('展开底栏');
    expect(restore.hitTestable(), findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(bar.hitTestable(), findsOneWidget);
    expect(restore, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets(
    'arrows page without picture focus and yield to editors and narrow overlays',
    (tester) async {
      _size(tester, 390);
      final videos = _Videos();
      await tester.pumpWidget(
        _withVideos(
          videos,
          InputTestApp(
            shortcuts: const ShortcutSettings.defaults().withEnabled(false),
            home: Scaffold(body: _screen(videos, withEditor: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      final onFirst = find.byKey(const ValueKey('playing-1'));
      final onSecond = find.byKey(const ValueKey('playing-2'));
      expect(onFirst, findsOneWidget);
      await press(LogicalKeyboardKey.arrowDown);
      expect(onSecond, findsOneWidget);
      await press(LogicalKeyboardKey.arrowUp);
      expect(onFirst, findsOneWidget);

      final editor = find.byType(TextField);
      await tester.enterText(editor, 'draft');
      await press(LogicalKeyboardKey.arrowDown);
      expect(onFirst, findsOneWidget);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      final player = tester.element(
        find.byKey(const ValueKey('test-controls')),
      );
      await tester.tap(find.byKey(const ValueKey('open-test-comments')));
      await tester.pumpAndSettle();
      expect(find.text('暂无评论信息'), findsOneWidget);
      await press(LogicalKeyboardKey.arrowDown);
      expect(onFirst, findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();

      final navigator = Navigator.of(player);
      final input = InputScope.of<Object>(player)!;
      for (final presentation in [false, true]) {
        final route = RawDialogRoute<void>(
          requestFocus: false,
          pageBuilder: (_, _, _) =>
              Center(child: Text(presentation ? 'Fullscreen' : 'Menu')),
        );
        if (presentation) input.routes.presentation(route);
        navigator.push(route);
        await tester.pumpAndSettle();
        await press(LogicalKeyboardKey.arrowDown);
        expect(onSecond, findsNothing);
        navigator.pop();
        await tester.pumpAndSettle();
        expect(onFirst, findsOneWidget);
      }

      final pager = find.byType(PageView);
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(pager),
          scrollDelta: const Offset(0, 50),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 200));
      expect(onSecond, findsOneWidget);
    },
  );

  for (final (comments, seeded) in [(true, false), (false, true)]) {
    testWidgets(
      'wide ${seeded ? 'Story' : 'featured'} paging retains the ${comments ? 'comments' : 'description'} sidebar',
      (tester) async {
        _size(tester, 1200);
        final videos = _Videos(withPanelContent: true);
        final nextDetail = videos.delayedDetail = Completer<void>();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuth.new),
              videoRepositoryProvider.overrideWithValue(videos),
              videoTagsProvider.overrideWith((ref, id) => ['标签 ${id.value}']),
              videoCommentsRepositoryProvider.overrideWithValue(_Comments()),
            ],
            child: InputTestApp(
              home: Scaffold(body: _screen(videos, seeded: seeded)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          comments
              ? find.descendant(
                  of: find.byType(FeaturedVideoActions),
                  matching: findMaterialTooltip('评论'),
                )
              : find.text('片段 1'),
        );
        await tester.pumpAndSettle();

        final close = find.byType(CloseButton);
        final pager = find.byType(PageView);
        final header = tester.getRect(close);
        final viewport = tester.getRect(pager);
        final controller = tester.widget<PageView>(pager).controller!;
        final list = find.byType(comments ? MeasuredListView : ListView);
        ScrollPosition position() => tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position;

        void wheel(Offset point) {
          tester.binding.handlePointerEvent(
            PointerScrollEvent(
              kind: PointerDeviceKind.mouse,
              position: point,
              scrollDelta: const Offset(0, 130),
            ),
          );
        }

        void expectSidebarFor(int clip) {
          expect(tester.getRect(close), header);
          expect(tester.getRect(pager), viewport);
          if (comments) {
            expect(
              tester
                  .widget<CommentsPanel>(find.byType(CommentsPanel))
                  .target
                  .oid,
              '$clip',
            );
          } else {
            final id = videos.items[clip - 1].id.value;
            expect(find.text(id), findsOneWidget);
            expect(find.text('标签 $id'), findsOneWidget);
          }
        }

        expectSidebarFor(1);
        wheel(tester.getCenter(list));
        await tester.pumpAndSettle();
        expect(position().pixels, greaterThan(0));
        expect(controller.page, 0);

        wheel(viewport.center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(controller.page, inExclusiveRange(0, 1));
        expectSidebarFor(1);

        await tester.pump(const Duration(milliseconds: 220));
        await tester.pump();
        expect(controller.page, 1);
        expect(tester.getRect(close), header);
        expect(tester.getRect(pager), viewport);
        expect(list, findsNothing);

        nextDetail.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
        expectSidebarFor(2);
        expect(position().pixels, 0);

        if (!comments) {
          await tester.tap(find.text('收起'));
          await tester.pumpAndSettle();
          expect(find.text(videos.items[1].id.value), findsNothing);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
        expectSidebarFor(1);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('playing-2')), findsOneWidget);
        expectSidebarFor(2);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(controller.page, inExclusiveRange(1, 2));
        tester.view.physicalSize = const Size(390, 800);
        await tester.pumpAndSettle();
        expect(controller.page, 1);
        expect(tester.getTopLeft(close).dy, greaterThan(header.top));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(controller.page, 1);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  for (final (seeded, hasReturn) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'featured player navigation (seeded: $seeded, return: $hasReturn)',
      (tester) async {
        _size(tester, 390);
        final showWorkspaceNavigation =
            seeded &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS);
        final videos = _Videos();
        final back = PageBackController();
        addTearDown(back.dispose);
        final session = PlaybackSession(
          engine: _PlaybackEngine(),
          repository: SystemMediaFixtureRepository(),
          progress: SystemMediaFixtureProgress(),
          accountScope: () => 'guest',
        );
        addTearDown(session.close);
        final settings = const AppSettings.defaults().copyWith(
          playerControlsMode: PlayerControlsMode.click,
        );
        final window = FakePlaybackWindowService(
          viewId: tester.view.viewId,
          setFullScreen: (_) async {},
          activate: () async {},
        );
        var backs = 0;
        var homes = 0;
        var returns = 0;
        final opened = <(VideoId, String?)>[];
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              videoRepositoryProvider.overrideWithValue(videos),
              playbackSessionProvider.overrideWithValue(session),
            ],
            child: InputTestApp(
              home: PageBackScope(
                controller: back,
                child: Scaffold(
                  body: PlaybackNavigation(
                    onBack: () => backs++,
                    onHome: () => homes++,
                    showInPlayer: !showWorkspaceNavigation,
                    child: _screen(
                      videos,
                      seeded: seeded,
                      onOpenDetails: (id, cid, _) => opened.add((id, cid)),
                      onReturnToVideo: hasReturn ? () => returns++ : null,
                      playerBuilder: (_, detail, part) => PlaybackPanel(
                        detail: detail,
                        part: part,
                        settings: settings,
                        window: window,
                        onToggleComments: () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(session.error, isNull);
        final details = findMaterialTooltip('进入视频详情').hitTestable();
        final backButton = find
            .byKey(const ValueKey('player-back'))
            .hitTestable();
        final homeButton = find
            .byKey(const ValueKey('player-home'))
            .hitTestable();
        final titleLayer = find.byKey(
          const ValueKey('player-control-title-layer'),
        );
        final navigationCount = showWorkspaceNavigation
            ? findsOneWidget
            : findsNothing;

        Future<void> tapPicture() async {
          await tester.tap(find.byType(PageView));
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
        }

        Future<void> openControls() async {
          expect(details, findsNothing);
          await tapPicture();
          expect(
            find.descendant(of: titleLayer, matching: details),
            findsOneWidget,
          );
          expect(backButton, navigationCount);
          expect(homeButton, navigationCount);
        }

        await openControls();
        if (showWorkspaceNavigation) {
          expect(tester.getCenter(details).dy, tester.getCenter(backButton).dy);
          expect(tester.getCenter(details).dy, tester.getCenter(homeButton).dy);
          await tester.tap(backButton);
          await tester.tap(homeButton);
        }
        await tester.tap(details);
        await tapPicture();
        expect(details, findsNothing);
        expect(backButton, findsNothing);
        expect(homeButton, findsNothing);
        await tester.drag(find.byType(PageView), const Offset(0, -480));
        await tester.pumpAndSettle();
        await openControls();
        await tester.tap(details);
        expect(opened, [(videos.items[0].id, '1'), (videos.items[1].id, '2')]);

        await session.setAudioOnly(true);
        await tester.pumpAndSettle();
        expect(details, findsOneWidget);
        expect(backButton, navigationCount);
        expect(homeButton, navigationCount);
        expect(backs, showWorkspaceNavigation ? 1 : 0);
        expect(homes, showWorkspaceNavigation ? 1 : 0);
        expect(back.goBack(), hasReturn);
        expect(returns, hasReturn ? 1 : 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.linux,
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }
}

void _size(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.display.size = Size(width, 800);
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.display.resetSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _placeholder(BuildContext context, Uri location) => const SizedBox();

Widget _withVideos(_Videos videos, Widget child) => ProviderScope(
  overrides: [videoRepositoryProvider.overrideWithValue(videos)],
  child: child,
);

Widget _screen(
  _Videos videos, {
  FeaturedSource source = FeaturedSource.desktop,
  bool withEditor = false,
  bool withNavigationToggle = false,
  bool seeded = false,
  ValueChanged<String>? onSearchTag,
  void Function(VideoId id, String? cid, Duration? position)? onOpenDetails,
  VoidCallback? onReturnToVideo,
  VideoPlayerBuilder? playerBuilder,
}) => FeaturedVideoScreen(
  onSearchTag: onSearchTag,
  onOpenDetails: onOpenDetails,
  onReturnToVideo: onReturnToVideo,
  createController: () => FeaturedFeedController(
    videos,
    source,
    RecommendationFilter(const RecommendationSettings.defaults()),
    seed: seeded
        ? (
            video: videos.items.first.id,
            cid: '1',
            aid: null,
            trackId: null,
            storyCard: null,
          )
        : null,
  ),
  playerBuilder:
      playerBuilder ??
      (context, detail, part) => ColoredBox(
        key: ValueKey('playing-${part.cid}'),
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (withEditor)
              Center(
                key: const ValueKey('test-controls'),
                child: SizedBox(
                  width: 160,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const TextField(),
                      TextButton(
                        key: const ValueKey('open-test-comments'),
                        onPressed: () =>
                            PlaybackPageCommands.maybeOf(context)
                                ?.toggleComments
                                ?.call(),
                        child: const Text('测试评论'),
                      ),
                    ],
                  ),
                ),
              ),
            if (withNavigationToggle)
              const Align(
                alignment: Alignment.topCenter,
                child: Material(child: FeaturedNavigationToggle()),
              ),
            ?FeaturedPagingScope.maybeOf(context)?.videoOverlay
                ?.call(const AlwaysStoppedAnimation(0.0)),
          ],
        ),
      ),
  onLogin: () {},
  onOpenUser: (_) {},
  splitWidth: 1000,
);

class _PlaybackEngine extends CardFakeEngine {
  @override
  Future<void> setVolume(double volume) async =>
      publish(snapshot.copyWith(volume: volume));

  @override
  Future<void> play() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
  );

  @override
  Future<void> pause() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
  );
}

class _Videos implements FeaturedFeedRepository, VideoRepository {
  _Videos({this.withPanelContent = false});

  final bool withPanelContent;
  final items = List.generate(5, (index) {
    final i = index + 1;
    return VideoSummary(
      id: VideoId('BV123456789$i'),
      title: '片段 $i',
      coverUrl: '',
      author: '作者',
      playCount: 1234,
      danmakuCount: 56,
      publishedAt: DateTime(2026, 11, 28, 12),
      duration: const Duration(minutes: 1),
      previewCid: '$i',
    );
  });
  final refreshes = <bool>[];
  bool failNext = false;
  String? unavailableCid;
  Completer<void>? delayedDetail;

  @override
  Future<PageResult<VideoSummary>> loadFeatured({
    required FeaturedSource source,
    required int batch,
    required bool refresh,
    FeaturedSeed? seed,
    required RequestCancellation cancellation,
  }) async {
    refreshes.add(refresh);
    if (failNext) {
      failNext = false;
      throw StateError('offline');
    }
    return PageResult(items: items, hasMore: false);
  }

  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async {
    final item = items.singleWhere((video) => video.id == id);
    if (item.previewCid == '2') await delayedDetail?.future;
    return VideoDetail(
      summary: item,
      aid: withPanelContent ? item.previewCid : null,
      description: withPanelContent ? '分段简介\n' * 60 : '简介',
      parts: [
        if (item.previewCid != unavailableCid)
          VideoPart(
            cid: item.previewCid!,
            page: 1,
            title: item.title,
            duration: item.duration,
          ),
      ],
    );
  }
}

class _Comments extends Fake implements CommentsRepository {
  @override
  String get accountScope => 'guest';

  @override
  int get sessionEpoch => 0;

  @override
  Future<CommentPage> load(
    String oid,
    int page,
    CommentSort sort,
    RequestCancellation cancellation, {
    String? cursor,
  }) async => CommentPage(
    items: List.generate(
      40,
      (index) => CommentEntry(
        id: '$index',
        author: '用户 $index',
        message: '评论内容 $index',
      ),
    ),
    hasMore: false,
  );
}

class _GuestAuth extends AuthController {
  @override
  AuthState build() => const AuthState();
}
