import 'package:bilisail/features/settings/presentation/settings_screen.dart';

import '../support/material_tooltip_finder.dart';
import '../support/playback_info_finder.dart';

import 'package:bilisail/shared/ui/content_link_scope.dart';

import 'package:bilisail/features/video/application/video_author_controller.dart';
import 'package:bilisail/features/video/presentation/video_author_header.dart';
import 'package:bilisail/shared/ui/network_avatar.dart';

import '../support/follow_repository_fake.dart';

import '../support/input_test_app.dart';
import '../support/memory_settings_repository.dart';
import '../support/video_card_fake_engine.dart';
import '../support/detached_window_fake.dart';
import '../support/native_window_events.dart';
import '../support/system_back_gesture.dart';

import 'package:bilisail/app/workspace_playback_window.dart';
import 'package:bilisail/core/platform/detached_playback_window.dart';
import 'package:bilisail/core/platform/window_service.dart';

import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bilisail/features/video/application/watch_later_queue_registry.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/video/presentation/watch_later_queue_panel.dart';
import 'package:bilisail/shared/ui/playback_info_tabs.dart';
import 'package:bilisail/shared/ui/playback_navigation.dart';

import 'dart:async';
import 'dart:ui' show ViewFocusDirection, ViewFocusEvent, ViewFocusState;

import 'package:bili_player/bili_player.dart' show PlaybackPhase;
import 'package:bilisail/app/router.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/workspace_navigation.dart';
import 'package:bilisail/features/auth/presentation/account_screen.dart';
import 'package:bilisail/features/downloads/application/download_controller.dart';
import 'package:bilisail/features/downloads/domain/download_repository.dart';
import 'package:bilisail/shared/ui/retained_tab_view.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/shared/ui/app_dialog.dart';

import '../features/messages/message_fakes.dart';

import 'package:bilisail/features/pgc/application/pgc_controller.dart';
import 'package:bilisail/features/pgc/domain/pgc_repository.dart';
import 'package:bilisail/features/pgc/presentation/pgc_screen.dart';
import 'package:bilisail/features/live/application/live_controller.dart';
import 'package:bilisail/features/live/domain/live_repository.dart';
import 'package:bilisail/features/live/domain/live_room.dart';
import 'package:bilisail/features/live/presentation/live_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/domain/page_result.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/profile/application/profile_controller.dart';
import 'package:bilisail/features/profile/domain/profile_repository.dart';
import 'package:bilisail/features/profile/presentation/profile_screen.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/domain/feed_repository.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_screen.dart';
import 'package:bilisail/features/search/application/search_controller.dart';
import 'package:bilisail/features/search/domain/search_repository.dart';
import 'package:bilisail/features/search/domain/search_result.dart';
import 'package:bilisail/features/search/presentation/search_screen.dart';
import 'package:bilisail/features/search/presentation/search_category_bar.dart';
import 'package:bilisail/features/library/application/library_controller.dart';
import 'package:bilisail/features/library/domain/library_repository.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  _workspaceTestWidgets(
    'ordered home tabs keep the selected channel and follow the visible swipe order',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final settings = _SettingsRepository()
        ..settings = AppSettings(
          hiddenHomeTabs: {HomeTab.popular},
          homeTabOrder: const HomeTabOrder().updated({
            (compact: true, bar: HomeTabBar.home): [
              HomeTab.live,
              HomeTab.recommended,
              HomeTab.popular,
              HomeTab.cinema,
            ],
            (compact: true, bar: HomeTabBar.bottom): [HomeTab.mine],
            (compact: false, bar: HomeTabBar.home): [HomeTab.cinema],
            (compact: false, bar: HomeTabBar.sidebar): [
              HomeTab.settings,
              HomeTab.live,
              HomeTab.mine,
            ],
            (compact: false, bar: HomeTabBar.dynamic): [HomeTab.videoDynamic],
          }),
        );
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(_HomeRepository()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final router = createBiliRouter(
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String name) => find.byKey(ValueKey(name));
      FeedScreen feed() => tester.widget<FeedScreen>(find.byType(FeedScreen));
      double x(String name) => tester.getCenter(key(name)).dx;
      double y(String name) => tester.getCenter(key(name)).dy;
      final pager = key('home-channel-swipe');
      final original = tester.state(pager);
      expect(x('workspace-bottom-mine'), lessThan(x('workspace-bottom-home')));
      expect(x('channel-live'), lessThan(x('channel-recommended')));
      expect(feed().channel, HomeChannel.recommended);
      await tester.drag(pager, const Offset(-270, 0));
      await tester.pumpAndSettle();
      expect(feed().channel, HomeChannel.cinema);
      tester.view.physicalSize = const Size(1280, 844);
      await tester.pumpAndSettle();
      expect(tester.state(pager), same(original));
      expect(feed().channel, HomeChannel.cinema);
      expect(x('channel-cinema'), lessThan(x('channel-recommended')));
      expect(key('channel-live'), findsNothing);
      expect(y('workspace-nav-settings'), lessThan(y('workspace-nav-live')));
      expect(y('workspace-nav-live'), lessThan(y('workspace-nav-home')));
      await tester.drag(pager, const Offset(-820, 0));
      await tester.pumpAndSettle();
      expect(feed().channel, HomeChannel.recommended);
      await tester.tap(key('workspace-nav-dynamic'));
      await tester.pumpAndSettle();
      expect(x('channel-videoDynamic'), lessThan(x('channel-dynamic')));
      expect(feed().channel, HomeChannel.dynamic);
      await tester.tap(key('workspace-nav-home'));
      await tester.pumpAndSettle();
      expect(tester.state(pager), same(original));
      expect(feed().channel, HomeChannel.recommended);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets(
    'home tab visibility follows rotation, swipes and retained selections',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.display.resetSize);
      void resize(Size size) {
        tester.view.display.size = size;
        tester.view.physicalSize = size;
      }

      resize(const Size(390, 844));
      final auth = _AuthRepository();
      addTearDown(auth.dispose);
      final settings = _SettingsRepository()
        ..settings = AppSettings(
          defaultDynamicTab: DynamicPageTab.videoDynamic,
          hiddenHomeTabs: {HomeTab.popular, HomeTab.videoDynamic},
        );
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          settingsRepositoryProvider.overrideWithValue(settings),
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          libraryRepositoryProvider.overrideWithValue(_HistoryRepository()),
        ],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      final controller = container.read(settingsControllerProvider.notifier);
      final router = createBiliRouter(
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String name) => find.byKey(ValueKey(name));
      FeedScreen feed() => tester.widget<FeedScreen>(find.byType(FeedScreen));
      final original = tester.state(find.byType(FeedScreen));
      Future<void> tap(String name) async {
        await tester.ensureVisible(key(name));
        await tester.pumpAndSettle();
        await tester.tap(key(name));
        await tester.pumpAndSettle();
      }

      expect(key('channel-popular'), findsNothing);
      expect(key('channel-live'), findsOneWidget);
      resize(const Size(844, 390));
      await tester.pumpAndSettle();
      expect(feed().showLiveSectionTabs, isTrue);
      await tester.drag(key('home-channel-swipe'), const Offset(-520, 0));
      await tester.pumpAndSettle();
      expect(feed().channel, HomeChannel.live);
      resize(const Size(390, 844));
      router.go('/settings?section=layout');
      await tester.pumpAndSettle();
      await tap('home-tab-editor');
      await tap('home-tab-live');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await tap('workspace-bottom-home');
      expect(feed().channel, HomeChannel.recommended);
      expect(key('channel-live'), findsNothing);
      router.go('/?channel=live&section=我的关注');
      await tester.pumpAndSettle();
      expect(feed().channel, HomeChannel.live);
      expect(feed().initialSection, '我的关注');
      expect(key('channel-live'), findsNothing);
      await tap('workspace-bottom-home');
      expect(feed().channel, HomeChannel.recommended);
      await tester.drag(key('home-channel-swipe'), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(feed().channel, HomeChannel.bangumi);
      expect(router.state.uri.queryParameters['channel'], 'bangumi');

      resize(const Size(1280, 850));
      await tester.pumpAndSettle();
      expect(key('workspace-nav-live'), findsNothing);
      expect(feed().channel, HomeChannel.bangumi);
      await tap('workspace-nav-dynamic');
      expect(feed().channel, HomeChannel.dynamic);
      expect(key('channel-videoDynamic'), findsNothing);
      await tap('workspace-nav-settings');
      await controller.setHomeTabs((
        visibility: {for (final tab in HomeTab.optional) tab: false},
        orders: {},
      ));
      await tester.pumpAndSettle();
      expect(key('workspace-utility-navigation'), findsNothing);
      await tap('workspace-nav-home');
      expect(feed().channel, HomeChannel.recommended);
      expect(feed().channelGroups?.first, [HomeChannel.recommended]);
      expect(tester.state(find.byType(FeedScreen)), same(original));
      await tap('workspace-nav-mine');
      await tap('account-open-settings');
      expect(find.byType(SettingsScreen), findsOneWidget);
      await controller.setNavigationBarMode(NavigationBarMode.bottom);
      await tester.pumpAndSettle();
      expect(key('workspace-bottom-live'), findsNothing);
      expect(key('workspace-bottom-settings'), findsNothing);
      await controller.setHomeTabs((
        visibility: {HomeTab.live: true},
        orders: {},
      ));
      await tester.pumpAndSettle();
      expect(key('workspace-bottom-live'), findsOneWidget);
      await tap('workspace-bottom-home');
      resize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(key('channel-live'), findsOneWidget);
      expect(key('workspace-bottom-live'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    platform: TargetPlatform.android,
  );

  for (final location in ['/featured', '/story/BV1234567890?cid=1']) {
    _workspaceTestWidgets(
      'only the featured guest preference replaces the feed at $location',
      (tester) async {
        final account = _FeaturedWindowFeed(const []);
        final guest = _FeaturedWindowFeed(const []);
        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
            feedRepositoryProvider.overrideWithValue(account),
            guestFeedRepositoryProvider.overrideWithValue(guest),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          ],
        );
        addTearDown(container.dispose);
        await container.read(settingsControllerProvider.future);
        final router = createBiliRouter(
          initialLocation: location,
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        expect(account.refreshes, [false]);
        final settings = container.read(settingsControllerProvider.notifier);
        final other = RecommendationSettings(
          homeAsGuest: true,
          liveAsGuest: true,
        );
        await settings.setRecommendations(other);
        await tester.pumpAndSettle();
        expect(guest.refreshes, isEmpty);
        expect(account.refreshes, [false]);
        await settings.setRecommendations(
          other.copyWith(featuredAsGuest: true),
        );
        await tester.pumpAndSettle();
        expect(guest.refreshes, [false]);
        await settings.setRecommendations(other);
        await tester.pumpAndSettle();
        expect(account.refreshes, [false, false]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'featured restores playback after switching in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const first = VideoId('BV1234567890');
        const second = VideoId('BV0987654321');
        final feed = _FeaturedWindowFeed([
          for (final id in [first, second])
            VideoSummary(
              id: id,
              title: '精选 ${id.value}',
              coverUrl: '',
              author: '测试 UP',
              duration: const Duration(minutes: 2),
              previewCid: '1',
            ),
        ]);
        final manager = PlaybackManager(
          createSession: (timer) => PlaybackSession(
            engine: _WindowPlaybackEngine(() {}),
            repository: _WindowPlaybackRepository(),
            progress: _WindowPlaybackProgress(),
            accountScope: () => 'guest',
            sleepTimer: timer,
          ),
        );
        final settings = _SettingsRepository(navigationMode: mode);
        settings.settings = settings.settings.copyWith(
          danmakuEnabled: false,
          allowConcurrentPlayback: mode == WorkspaceNavigationMode.multipleTabs,
          playerControlsMode: PlayerControlsMode.click,
        );
        final window = WindowService();
        final titles = <String>[];
        final router = createBiliRouter(
          onWindowTitleChanged: titles.add,
          playerBuilder: (_, detail, part) => PlaybackPanel(
            detail: detail,
            part: part,
            settings: settings.settings,
            onToggleComments: () {},
            window: window,
          ),
        );
        addTearDown(router.dispose);

        Future<void> settle() async {
          await tester.pumpAndSettle(
            const Duration(milliseconds: 16),
            EnginePhase.sendSemanticsUpdate,
            const Duration(seconds: 5),
          );
        }

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                settingsRepositoryProvider.overrideWithValue(settings),
                playbackManagerProvider.overrideWithValue(manager),
                videoRepositoryProvider.overrideWithValue(_VideoRepository()),
                videoDetailProvider.overrideWith(
                  (ref, id) async => _videoWithTitle(id, '精选 ${id.value}'),
                ),
                feedRepositoryProvider.overrideWithValue(feed),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await settle();

          Future<void> select(String name) async {
            await tester.tap(find.byKey(ValueKey('workspace-nav-$name')));
            await settle();
          }

          expect(feed.refreshes, isEmpty);
          await select('featured');
          expect(feed.refreshes, [false]);
          final session = manager.selectedSession!;
          expect(session.detail?.summary.id, first);
          expect(titles.last, '精选 ${first.value} - BiliSail');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await settle();
          expect(session.detail?.summary.id, second);
          expect(titles.last, '精选 ${second.value} - BiliSail');
          const position = Duration(seconds: 7);
          (session.engine as _WindowPlaybackEngine).advance(position);
          final generation = session.sourceGeneration;
          final player = tester.element(find.byType(PlaybackPanel));

          for (final phase in [PlaybackPhase.playing, PlaybackPhase.paused]) {
            if (phase == PlaybackPhase.paused) await session.pause();
            await settle();
            expect(session.snapshots.value.phase, phase);
            await select('home');
            expect(titles.last, anyOf('首页 - BiliSail', '推荐 - BiliSail'));
            expect(session.snapshots.value.phase, PlaybackPhase.paused);
            await select('featured');
            expect(titles.last, '精选 ${second.value} - BiliSail');
            expect(feed.refreshes, [false]);
            expect(manager.selectedSession, same(session));
            expect(tester.element(find.byType(PlaybackPanel)), same(player));
            expect(session.detail?.summary.id, second);
            expect(session.sourceGeneration, generation);
            expect(session.snapshots.value.position, position);
            expect(session.snapshots.value.phase, phase);
          }

          await select('featured');
          expect(feed.refreshes, [false, true]);
          expect(session.detail?.summary.id, first);

          (session.engine as _WindowPlaybackEngine).advance(position);
          final surface = tester.getRect(find.byType(PlaybackPanel));
          await tester.tapAt(surface.centerLeft + Offset(surface.width / 3, 0));
          await tester.pump(const Duration(milliseconds: 350));
          await settle();
          await tester.tap(findMaterialTooltip('进入视频详情'));
          await settle();
          final details = find.byType(VideoScreen);
          expect(tester.widget<VideoScreen>(details).id, first);
          expect(tester.widget<VideoScreen>(details).initialCid, '1');
          expect(
            ContentLinkScope.of(tester.element(details)).position,
            position,
          );
        } finally {
          await tester.pumpWidget(const SizedBox());
          await settle();
          final closed = manager.close();
          // Riverpod's provider disposal and the session's broadcast streams
          // complete on different schedulers in a widget test.
          for (var frame = 0; frame < 5; frame++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump();
          }
          await tester.runAsync(
            () => closed.timeout(const Duration(seconds: 2)),
          );
          await window.dispose();
        }
      },
    );
  }

  for (final featuredInitially in ['empty', 'idle', 'playing', 'paused']) {
    _workspaceTestWidgets(
      'desktop playback can take focus with featured $featuredInitially',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final windows = FakeDetachedWindowFactory(tester.view);
        for (final name in ['bilisail/desktop_window', 'bilisail/text_input']) {
          final channel = MethodChannel(name);
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (_) async => null,
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(channel, null),
          );
        }
        const featuredId = VideoId('BV1234567890');
        const detachedId = VideoId('BV0987654321');
        final feed = _FeaturedWindowFeed(
          featuredInitially == 'empty'
              ? []
              : const [
                  VideoSummary(
                    id: featuredId,
                    title: '精选',
                    coverUrl: '',
                    author: '测试 UP',
                    duration: Duration(minutes: 2),
                    previewCid: '1',
                  ),
                ],
        );
        final engines = <_WindowPlaybackEngine>[];
        var simultaneousAudio = false;
        final manager = PlaybackManager(
          createSession: (timer) {
            final engine = _WindowPlaybackEngine(() {
              if (engines.where((e) => e.snapshot.desiredPlaying).length > 1) {
                simultaneousAudio = true;
              }
            });
            engines.add(engine);
            return PlaybackSession(
              engine: engine,
              repository: _WindowPlaybackRepository(),
              progress: _WindowPlaybackProgress(),
              accountScope: () => 'guest',
              sleepTimer: timer,
            );
          },
        );
        final settings = _SettingsRepository();
        final players =
            <
              VideoId,
              ({PlaybackSession session, VideoDetail detail, VideoPart part})
            >{};
        final router = createBiliRouter(
          initialLocation: '/featured',
          playbackWindowBuilder:
              (
                context, {
                required child,
                required playback,
                required playbackTitle,
                required keepPlaybackMounted,
                required activationToken,
                required onClose,
                required onBack,
                required onHome,
                required onError,
              }) => DesktopPlaybackWindow(
                title: playbackTitle,
                keepPlaybackMounted: keepPlaybackMounted,
                windowFactory: windows.call,
                onError: (error) => fail('$error'),
                onCloseRequested: onClose,
                activationToken: activationToken,
                waitForPlaybackRelease: manager.drainReleases,
                playback: playback == null
                    ? null
                    : WorkspacePlaybackWindow(
                        title: playbackTitle,
                        theme: Theme.of(context),
                        shortcuts: settings.settings.shortcuts,
                        onClose: onClose,
                        onBack: onBack,
                        onHome: onHome,
                        onActivateBrowser: () {},
                        child: playback,
                      ),
                child: child,
              ),
          playerBuilder: (context, detail, part) => Consumer(
            builder: (context, ref, _) {
              players[detail.summary.id] = (
                session: ref.watch(playbackSessionProvider),
                detail: detail,
                part: part,
              );
              return const SizedBox.expand();
            },
          ),
        );
        addTearDown(router.dispose);
        Future<void> settleWindowClose() async {
          for (var frame = 0; frame < 3; frame++) {
            await tester.pumpAndSettle();
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
          }
          await tester.pumpAndSettle();
        }

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                settingsRepositoryProvider.overrideWithValue(settings),
                playbackManagerProvider.overrideWithValue(manager),
                videoRepositoryProvider.overrideWithValue(_VideoRepository()),
                relatedVideosProvider.overrideWith((ref, id) async => []),
                videoTagsProvider.overrideWith((ref, id) async => []),
                feedRepositoryProvider.overrideWithValue(feed),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();

          Future<PlaybackSession> open(VideoId id) async {
            final player = players[id]!;
            await player.session.open(player.detail, player.part);
            await tester.pumpAndSettle();
            return player.session;
          }

          Future<void> focus(
            int id, [
            ViewFocusState state = ViewFocusState.focused,
          ]) async {
            tester.binding.handleViewFocusChanged(
              ViewFocusEvent(
                viewId: id,
                state: state,
                direction: ViewFocusDirection.undefined,
              ),
            );
            await tester.pumpAndSettle();
          }

          void expectPlayer(PlaybackSession? playing, {String? stage}) {
            for (final session in manager.sessions) {
              expect(
                session.snapshots.value.phase == PlaybackPhase.playing,
                identical(session, playing),
                reason:
                    '$stage ${session.detail?.summary.id.value} '
                    '${session.snapshots.value.phase} ${session.error}; '
                    'selection=${manager.selectedSession?.detail?.summary.id.value}',
              );
            }
            expect(simultaneousAudio, isFalse);
          }

          final featured = switch (featuredInitially) {
            'empty' => null,
            'idle' => players[featuredId]!.session,
            _ => await open(featuredId),
          };
          final featuredWasPlaying = featuredInitially == 'playing';
          if (featuredInitially == 'paused') await featured!.pause();
          expectPlayer(featuredWasPlaying ? featured : null);

          router.go('/video/${detachedId.value}');
          await tester.pumpAndSettle();
          final window = windows.lastWindow!;
          final detached = await open(detachedId);
          final generation = detached.sourceGeneration;
          expectPlayer(detached);

          await focus(tester.view.viewId);
          expect(router.routeInformationProvider.value.uri.path, '/featured');
          expectPlayer(featuredWasPlaying ? featured : detached);
          if (featuredWasPlaying) {
            router.go('/');
            await tester.pumpAndSettle();
            expectPlayer(detached);
            router.go('/featured');
            await tester.pumpAndSettle();
            expectPlayer(featured);
          }
          expect(feed.refreshes, [false]);
          await focus(window.viewId);
          expectPlayer(detached);
          expect(detached.sourceGeneration, generation);
          if (featuredWasPlaying) {
            await tester.tap(
              find.byKey(const ValueKey('workspace-nav-featured')),
            );
            await tester.pumpAndSettle();
            expectPlayer(featured);
            expect(feed.refreshes, [false]);
            await focus(window.viewId);
            expectPlayer(detached);
          }
          await focus(window.viewId, ViewFocusState.unfocused);
          expectPlayer(detached);

          if (featured != null && featuredInitially != 'idle') {
            await focus(tester.view.viewId);
            if (featuredWasPlaying) {
              await featured.pause();
              await tester.pumpAndSettle();
            }
            await featured.togglePlaying();
            await tester.pumpAndSettle();
            expectPlayer(featured);
            await featured.pause();
            await tester.pumpAndSettle();
            expectPlayer(detached);
            await focus(window.viewId);
            expectPlayer(detached);
            await detached.pause();
            await focus(tester.view.viewId);
            await focus(window.viewId);
            expectPlayer(null);
            await detached.play();
            await tester.pumpAndSettle();
            expectPlayer(detached);
          }

          window.requestClose();
          await settleWindowClose();
          expect(
            window.disposed,
            isTrue,
            reason:
                '${engines.map((engine) => (engine.stops, engine.disposals, engine.snapshot.phase))}',
          );
          expect(router.routeInformationProvider.value.uri.path, '/featured');
          expectPlayer(null);
          router.go('/video/${detachedId.value}');
          await tester.pumpAndSettle();
          final reopened = await open(detachedId);
          expect(reopened, isNot(same(detached)));
          expectPlayer(reopened, stage: 'new window');
          await focus(window.viewId);
          expectPlayer(reopened, stage: 'stale focus');
          expect(windows.creationCount, 2);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox());
          await settleWindowClose();
          final closed = manager.close();
          await settleWindowClose();
          await tester.runAsync(
            () => closed.timeout(const Duration(seconds: 2)),
          );
        }
      },
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets('middle-clicking a search result in $mode', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const id = VideoId('BV1234567890');
      final video = _videoWithTitle(id, '中键测试视频');
      final loads = <VideoId>[];
      final router = createBiliRouter(
        initialLocation: '/search?q=测试',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _SettingsRepository(navigationMode: mode),
            ),
            searchRepositoryProvider.overrideWithValue(
              _SearchRepository(items: [SearchVideoEntry(video.summary)]),
            ),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoDetailProvider.overrideWith((ref, id) {
              loads.add(id);
              return video;
            }),
            relatedVideosProvider.overrideWith((ref, id) => const []),
            videoTagsProvider.overrideWith((ref, id) => const []),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final searchUri = router.routeInformationProvider.value.uri;
      final searchPage = tester.element(find.byType(SearchScreen));
      final result = find.text(video.summary.title);
      final newTab = find.byKey(const ValueKey('workspace-tab-tab-2'));

      final cancelled = await tester.startGesture(
        tester.getCenter(result),
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(newTab, findsNothing);

      await tester.tap(
        result,
        kind: PointerDeviceKind.mouse,
        buttons: kMiddleMouseButton,
      );
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri, searchUri);
      expect(tester.element(find.byType(SearchScreen)), same(searchPage));
      expect(find.byType(VideoScreen, skipOffstage: false), findsNothing);
      expect(loads, isEmpty);

      if (mode == WorkspaceNavigationMode.multipleTabs) {
        expect(newTab, findsOneWidget);
        await tester.tap(newTab);
      } else {
        expect(newTab, findsNothing);
        await tester.tap(result, kind: PointerDeviceKind.mouse);
      }
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/video/$id');
      expect(find.byType(VideoScreen), findsOneWidget);
      expect(loads, [id]);
      expect(tester.takeException(), isNull);
    });
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'closing playback queue clears its route and retains the page in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const id = VideoId('BV1234567890');
        final registry = WatchLaterQueueRegistry();
        final queue = registry.capture(
          scope: 'guest',
          sessionEpoch: 0,
          favoriteTitle: '测试收藏夹',
          items: [
            WatchLaterQueueItem(video: _videoWithTitle(id, '测试视频').summary),
          ],
        )!;
        final engines = <CardFakeEngine>[];
        final sessions = <PlaybackSession>[];
        final manager = PlaybackManager(
          createSession: (sleepTimer) {
            final engine = CardFakeEngine();
            engines.add(engine);
            final session = PlaybackSession(
              sleepTimer: sleepTimer,
              engine: engine,
              repository: _UnusedPlaybackRepository(),
              progress: _UnusedProgressRepository(),
              accountScope: () => 'guest',
            );
            sessions.add(session);
            return session;
          },
        );
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          final closing = manager.close();
          for (var frame = 0; frame < 5; frame++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump();
          }
          await closing;
        });
        final router = createBiliRouter(
          initialLocation: '/video/${id.value}?queue=${queue.id}&cid=2',
          playerBuilder: (context, _, part) {
            ProviderScope.containerOf(context).read(playbackSessionProvider);
            return Text('保留播放 ${part.cid}');
          },
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(
                _SettingsRepository(navigationMode: mode),
              ),
              playbackManagerProvider.overrideWithValue(manager),
              watchLaterQueueRegistryProvider.overrideWithValue(registry),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              relatedVideosProvider.overrideWith((ref, id) => const []),
              videoTagsProvider.overrideWith((ref, id) => const []),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final page = tester.state(find.byType(VideoScreen));
        final session = sessions.single;
        final tab =
            router.routeInformationProvider.value.uri.queryParameters['tab'] ??
            'tab-1';
        await tester.tap(findMaterialTooltip('关闭播放列表'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['queue'],
          queue.id,
        );
        await tester.tap(findMaterialTooltip('关闭播放列表'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, '关闭'));
        await tester.pumpAndSettle();
        final uri = router.routeInformationProvider.value.uri;
        expect(uri.path, '/video/${id.value}');
        expect(uri.queryParameters['queue'], isNull);
        expect(uri.queryParameters['cid'], '2');
        expect(uri.queryParameters['tab'], tab);
        expect(tester.state(find.byType(VideoScreen)), same(page));
        expect(sessions.single, same(session));
        expect(engines.single.disposals, 0);
        expect(find.text('保留播放 2'), findsOneWidget);
        expect(find.byType(WatchLaterQueuePanel), findsNothing);
        // Later part changes must not restore the old queue parameter.
        final screen = tester.widget<VideoScreen>(find.byType(VideoScreen));
        screen.onPartChanged?.call(_videoWithTitle(id, '测试视频').parts.first);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.queryParameters['queue'],
          isNull,
        );
        expect(
          router.routeInformationProvider.value.uri.queryParameters['cid'],
          '1',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  _workspaceTestWidgets(
    'playback tabs can share the browsing sidebar without a second title',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);
      final settings = MemorySettingsRepository()
        ..value = const AppSettings.defaults(
          navigationMode: WorkspaceNavigationMode.multipleTabs,
          sidebarStyle: SidebarStyle.expanded,
        );
      final router = createBiliRouter(
        initialLocation: '/video/BV1234567890',
        playerBuilder: (_, _, _) => const Text('测试播放器'),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          ],
          child: InputTestApp.router(
            routerConfig: router,
            builder: AppNoticeHost.builder,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sidebar = find.byKey(const ValueKey('workspace-sidebar-region'));
      final toggle = find.byKey(const ValueKey('workspace-sidebar-toggle'));
      final video = find.byType(VideoScreen);
      final state = tester.state(video);
      expect(tester.getSize(sidebar).width, 0);
      expect(toggle, findsNothing);

      router.go('/settings?section=layout');
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 164);
      final option = find.widgetWithText(SwitchListTile, '在播放标签页显示侧边栏');
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(option).value, isFalse);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(settings.value.showSidebarInPlaybackTabs, isTrue);
      settings.failWrites = true;
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(option).value, isTrue);
      expect(find.text('设置保存失败，请重试'), findsOneWidget);
      settings.failWrites = false;

      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(tester.state(video), same(state));
      expect(tester.getSize(sidebar).width, 164);
      expect(
        find.byKey(const ValueKey('workspace-integrated-header')),
        findsNothing,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 0);
      expect(settings.value.sidebarCollapsed, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 164);
      expect(settings.value.sidebarCollapsed, isFalse);

      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 0);
      expect(toggle, findsNothing);
      expect(tester.state(video), same(state));
      expect(tester.takeException(), isNull);
    },
  );

  for (final (label, buttons) in [
    ('鼠标中键', kMiddleMouseButton),
    ('鼠标右键', kSecondaryMouseButton),
    ('鼠标双击', kPrimaryMouseButton),
  ]) {
    _workspaceTestWidgets('tab close setting applies immediately: $label', (
      tester,
    ) async {
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final search = _SearchRepository();
      final router = createBiliRouter(
        initialLocation: '/search?q=cat',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            searchRepositoryProvider.overrideWithValue(search),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/settings?section=layout');
      await tester.pumpAndSettle();
      final option = find.widgetWithText(FilterChip, label);
      await tester.ensureVisible(option);
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
      final tab = find.byKey(const ValueKey('workspace-tab-tab-1'));
      await tester.tap(tab, kind: PointerDeviceKind.mouse, buttons: buttons);
      if (buttons == kPrimaryMouseButton) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(tab, kind: PointerDeviceKind.mouse, buttons: buttons);
      }
      await tester.pumpAndSettle();
      expect(tab, findsNothing);
      expect(router.routeInformationProvider.value.uri.path, '/settings');
      expect(find.byType(SearchScreen, skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [390.0, 1280.0]) {
    for (final textScale in [1.0, 2.0]) {
      _workspaceTestWidgets(
        'video tab uses loaded titles and ellipsis at $width scale $textScale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          const first = VideoId('BV1ab411c7mD');
          const second = VideoId('BV1cd411c7mD');
          const shortTitle = '短标题';
          final longTitle = List.filled(12, '这是一个很长的视频标题').join();
          final titles = <String>[];
          final pending = Completer<VideoDetail>();
          final loads = <VideoId>[];
          final settings = _SettingsRepository(
            navigationMode: WorkspaceNavigationMode.multipleTabs,
          );
          final router = createBiliRouter(
            initialLocation: '/video/${first.value}',
            onWindowTitleChanged: titles.add,
            playerBuilder: (_, _, _) => const SizedBox(),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                settingsRepositoryProvider.overrideWithValue(settings),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
                videoDetailProvider.overrideWith((ref, id) {
                  loads.add(id);
                  return id == first
                      ? pending.future
                      : Future.value(_videoWithTitle(id, longTitle));
                }),
              ],
              child: InputTestApp.router(
                routerConfig: router,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(textScale)),
                  child: child!,
                ),
              ),
            ),
          );
          await tester.pump();
          Finder tabTitle(String tab, String title) => find.descendant(
            of: find.byKey(ValueKey('workspace-tab-$tab')),
            matching: find.text(title),
          );
          expect(tabTitle('tab-1', first.value), findsOneWidget);
          expect(titles.last, 'BiliSail');
          pending.complete(_videoWithTitle(first, shortTitle));
          await tester.pumpAndSettle();
          expect(tabTitle('tab-1', shortTitle), findsOneWidget);
          expect(tabTitle('tab-1', first.value), findsNothing);
          expect(titles.last, '短标题 · 第一集 - BiliSail');
          router.go('/video/${second.value}');
          await tester.pumpAndSettle();
          final label = tabTitle('tab-2', longTitle);
          expect(titles.last, '$longTitle · 第一集 - BiliSail');
          final text = tester.widget<Text>(label);
          final paragraph = tester.renderObject<RenderParagraph>(label);
          expect(text.maxLines, 1);
          expect(text.overflow, TextOverflow.ellipsis);
          expect(paragraph.didExceedMaxLines, isTrue);
          expect(tabTitle('tab-1', shortTitle), findsOneWidget);
          router.go('/video/${first.value}?tab=tab-1&cid=2');
          await tester.pumpAndSettle();
          expect(tabTitle('tab-1', shortTitle), findsOneWidget);
          expect(findMaterialTooltip('关闭$shortTitle'), findsOneWidget);
          expect(titles.last, '短标题 · 第二集 - BiliSail');
          expect(loads, [first, second]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final width in [390.0, 1280.0]) {
      _workspaceTestWidgets(
        'dynamic default loads and changes without restarting at $width in $mode',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final auth = _AuthRepository();
          addTearDown(auth.dispose);
          final settings = _SettingsRepository(navigationMode: mode)
            ..settings = AppSettings(
              navigationMode: mode,
              defaultDynamicTab: DynamicPageTab.videoDynamic,
            );
          final router = createBiliRouter(
            initialLocation: '/settings',
            playerBuilder: (_, _, _) => const SizedBox(),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                settingsRepositoryProvider.overrideWithValue(settings),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();
          final shell = tester.state(find.byType(BiliAppShell));
          final prefix = width < 600 ? 'workspace-bottom' : 'workspace-nav';
          Future<void> enter(String section) async {
            await tester.tap(find.byKey(ValueKey('$prefix-$section')));
            await tester.pumpAndSettle();
          }

          String? channel() => router
              .routeInformationProvider
              .value
              .uri
              .queryParameters['channel'];
          await enter('dynamic');
          expect(channel(), 'videoDynamic');
          await tester.tap(find.byKey(const ValueKey('channel-dynamic')));
          await tester.pumpAndSettle();
          await enter('home');
          await enter('dynamic');
          expect(channel(), 'dynamic');
          if (width < 600) {
            await enter('mine');
            await tester.tap(
              find.byKey(const ValueKey('account-open-settings')),
            );
            await tester.pumpAndSettle();
          } else {
            await enter('settings');
          }
          final layout = find.byKey(const ValueKey('settings-category-layout'));
          await tester.ensureVisible(layout);
          await tester.pumpAndSettle();
          await tester.tap(layout);
          await tester.pumpAndSettle();
          // Changing the preference replaces the previous in-session choice.
          for (final label in ['动态', '视频动态']) {
            final choice = find.widgetWithText(ChoiceChip, label);
            await tester.ensureVisible(choice);
            await tester.pumpAndSettle();
            await tester.tap(choice);
            await tester.pumpAndSettle();
          }
          await enter('dynamic');
          expect(channel(), 'videoDynamic');
          expect(tester.state(find.byType(BiliAppShell)), same(shell));
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
  for (final width in [800.0, 1680.0]) {
    _workspaceTestWidgets(
      'sidebar brand follows restored and repeatedly changed icons at width=$width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final settings = _SettingsRepository()
          ..settings = AppSettings(appIcon: AppIconPreference.bilibili);
        final router = createBiliRouter(
          initialLocation: '/settings?section=appearance',
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              appIconServiceProvider.overrideWithValue(_AppIcons()),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final shell = tester.state(find.byType(BiliAppShell));
        final pager = tester.element(
          find.byKey(const ValueKey('settings-detail-pages')),
        );
        final logo = find.byKey(const ValueKey('workspace-brand-logo'));
        String asset() =>
            (tester.widget<Image>(logo).image as AssetImage).assetName;
        expect(asset(), AppIconPreference.bilibili.asset);
        for (final icon in [
          AppIconPreference.bilisail,
          AppIconPreference.bilibili,
          AppIconPreference.bilisail,
        ]) {
          await tester.tap(find.widgetWithText(ChoiceChip, icon.label));
          await tester.pumpAndSettle();
          expect(settings.settings.appIcon, icon);
          expect(asset(), icon.asset);
          expect(tester.getSize(logo), const Size(36, 36));
          expect(tester.state(find.byType(BiliAppShell)), same(shell));
          expect(
            tester.element(find.byKey(const ValueKey('settings-detail-pages'))),
            same(pager),
          );
          expect(tester.takeException(), isNull);
        }
      },
    );
  }
  for (final manualChoice in [false, true]) {
    _workspaceTestWidgets(
      'video deep link applies delayed comment preference unless selected manually=$manualChoice',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 850);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final settings = _PendingSettingsRepository();
        final router = createBiliRouter(
          initialLocation: '/video/BV1234567890',
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              videoTagsProvider.overrideWith((ref, id) async => []),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final screen = tester.state(find.byType(VideoScreen));
        int selectedTab() => tester
            .widget<PlaybackInfoTabs>(find.byType(PlaybackInfoTabs))
            .value;
        expect(selectedTab(), 0);
        if (manualChoice) {
          await tester.tap(find.text('评论'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('简介'));
          await tester.pumpAndSettle();
        }
        settings.loaded.complete(
          const AppSettings.defaults().copyWith(defaultShowComments: true),
        );
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(VideoScreen)), same(screen));
        expect(selectedTab(), manualChoice ? 0 : 1);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(VideoScreen)),
        );
        await container
            .read(settingsControllerProvider.notifier)
            .setDefaultShowComments(false);
        await tester.pumpAndSettle();
        expect(selectedTab(), manualChoice ? 0 : 1);
        router.go('/video/BV0987654321');
        await tester.pumpAndSettle();
        expect(selectedTab(), 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final season in [false, true]) {
    _workspaceTestWidgets(
      'completed download opens the online ${season ? 'episode' : 'part'}',
      (tester) async {
        final video = _videoWithTitle(const VideoId('BV1234567890'), '分 P 样本');
        final item = season
            ? DownloadItem(
                video: video.summary,
                part: video.parts.first,
                seasonId: '28747',
                episodeId: '123',
              )
            : DownloadItem.fromVideo(video).last;
        final router = createBiliRouter(
          initialLocation: '/downloads',
          playerBuilder: (_, _, part) => Text('在线播放分 P ${part.cid}'),
          pgcPlayerBuilder: (_, _, episode) =>
              Text('在线播放剧集 ${episode.episodeId}'),
        );
        addTearDown(router.dispose);
        final auth = _AuthRepository();
        addTearDown(auth.dispose);
        final pgc = _ContentPgcRepository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(
                _SettingsRepository(
                  navigationMode: WorkspaceNavigationMode.singlePage,
                ),
              ),
              authRepositoryProvider.overrideWithValue(auth),
              downloadRepositoryProvider.overrideWithValue(
                _CompletedDownload(item),
              ),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              videoTagsProvider.overrideWith((ref, id) async => []),
              pgcRepositoryProvider.overrideWithValue(pgc),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('已完成'));
        await tester.pumpAndSettle();
        if (season) {
          await tester.tap(find.text('分 P 样本'));
          await tester.pumpAndSettle();
        }
        expect(pgc.reads, 0);
        await tester.tap(find.text('在线观看'));
        await tester.pumpAndSettle();
        if (season) {
          expect(find.byType(PgcScreen), findsOneWidget);
          expect(find.text('在线播放剧集 123'), findsOneWidget);
        } else {
          expect(
            tester.widget<VideoScreen>(find.byType(VideoScreen)).id,
            video.summary.id,
          );
          expect(find.text('在线播放分 P 2'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final (path, label, screenType) in [
    ('/video/BV1234567890', '视频', VideoScreen),
    ('/pgc/episode/123', '影视', PgcScreen),
    ('/course/episode/123', '课程', PgcScreen),
    ('/live/1024', '直播', LiveScreen),
  ]) {
    _workspaceTestWidgets('playback sidebar follows preference for $path', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _AuthRepository();
      addTearDown(auth.dispose);
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.singlePage,
      );
      settings.settings = settings.settings.copyWith(
        autoCollapsePlaybackSidebar: true,
      );
      final router = createBiliRouter(
        initialLocation: label == '课程' ? '/' : path,
        playerBuilder: (_, _, _) => const Text('测试播放器'),
        pgcPlayerBuilder: (_, _, _) => const Text('测试播放器'),
        livePlayerBuilder: (_, _, _) => const Text('测试播放器'),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            authRepositoryProvider.overrideWithValue(auth),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
            relatedVideosProvider.overrideWith((ref, id) async => []),
            videoTagsProvider.overrideWith((ref, id) async => []),
            pgcRepositoryProvider.overrideWithValue(_ContentPgcRepository()),
            courseRepositoryProvider.overrideWithValue(
              _ContentPgcRepository(course: true),
            ),
            liveRepositoryProvider.overrideWithValue(_ContentLiveRepository()),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      if (label == '课程') {
        await tester.enterText(
          find.byKey(const ValueKey('workspace-search')),
          'https://www.bilibili.com/cheese/play/ep123',
        );
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }
      final screen = find.byType(screenType);
      final screenState = tester.state(screen);
      final player = find.text('测试播放器');
      final playerElement = tester.element(player);
      final expand = findPlaybackInfo('展开$label信息');
      final collapse = findPlaybackInfo('收起$label信息');
      final info = find.byType(PlaybackInfoTabs);
      expect(expand, findsOneWidget);
      expect(info, findsNothing);

      tester.view.physicalSize = const Size(390, 900);
      await tester.pumpAndSettle();
      expect(expand, findsOneWidget);
      expect(info, findsNothing);

      final controller = ProviderScope.containerOf(tester.element(screen))
          .read(settingsControllerProvider.notifier);
      await controller.setAutoCollapsePlaybackSidebar(false);
      await tester.pumpAndSettle();
      expect(collapse, findsOneWidget);
      expect(info, findsOneWidget);
      await controller.setAutoCollapsePlaybackSidebar(true);
      await tester.pumpAndSettle();
      expect(info, findsNothing);
      final hiddenHeight = tester.getSize(player).height;
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(collapse, findsOneWidget);
      expect(info, findsOneWidget);
      expect(settings.settings.autoCollapsePlaybackSidebar, isTrue);
      expect(tester.getSize(player).height, lessThan(hiddenHeight));
      togglePlaybackInfo(tester, collapse);
      await tester.pumpAndSettle();
      expect(info, findsNothing);
      expect(tester.getSize(player).height, hiddenHeight);
      togglePlaybackInfo(tester, expand);
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1440, 900);
      await tester.pumpAndSettle();
      expect(collapse, findsOneWidget);
      expect(tester.state(screen), same(screenState));
      expect(tester.element(player), same(playerElement));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }
  for (final mode in [
    WorkspaceNavigationMode.singlePage,
    WorkspaceNavigationMode.dualTabs,
  ]) {
    _workspaceTestWidgets(
      'profile button backs out of details before navigation and retains playback in $mode',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final auth = AuthFake();
        addTearDown(auth.stream.close);
        final settings = _SettingsRepository(navigationMode: mode);
        final profiles = _ProfileRepository(withFolders: true);
        final engines = <CardFakeEngine>[];
        final sessions = <PlaybackSession>[];
        final manager = PlaybackManager(
          createSession: (sleepTimer) {
            final engine = CardFakeEngine();
            engines.add(engine);
            final session = PlaybackSession(
              sleepTimer: sleepTimer,
              engine: engine,
              repository: _UnusedPlaybackRepository(),
              progress: _UnusedProgressRepository(),
              accountScope: () => 'guest',
            );
            sessions.add(session);
            return session;
          },
        );
        addTearDown(manager.close);
        final router = createBiliRouter(
          playerBuilder: (_, _, part) => Consumer(
            builder: (context, ref, _) {
              ref.watch(playbackSessionProvider);
              return Text('保留播放 ${part.cid}');
            },
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              playbackManagerProvider.overrideWithValue(manager),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              profileRepositoryProvider.overrideWithValue(profiles),
              authRepositoryProvider.overrideWithValue(auth),
              videoAuthorRepositoryProvider.overrideWithValue(
                FollowRepositoryFake(),
              ),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              videoTagsProvider.overrideWith((ref, id) async => []),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        router.go('/video/BV1234567890?cid=2');
        await tester.pumpAndSettle();
        final original = tester.state(find.byType(VideoScreen));
        final session = sessions.single;
        router.go('/user/42?section=folders');
        await tester.pumpAndSettle();
        await tester.tap(find.text('返回测试收藏夹'));
        await tester.pumpAndSettle();
        final profileContext = tester.element(find.byType(ProfileScreen));
        final scope = ProviderScope.containerOf(profileContext);
        expect(
          scope.read(profileControllerProvider(const UserId('42'))).folderId,
          '12',
        );
        final bar = find.byKey(const ValueKey('workspace-integrated-header'));
        final back = find.descendant(
          of: bar,
          matching: find.byKey(const ValueKey('workspace-back')),
        );
        expect(find.byKey(const ValueKey('profile-back')), findsNothing);
        expect(
          find.descendant(of: bar, matching: find.text('个人空间')),
          findsOneWidget,
        );
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/user/42');
        expect(
          scope.read(profileControllerProvider(const UserId('42'))).folderId,
          isNull,
        );
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(
          router.routeInformationProvider.value.uri.path,
          mode == WorkspaceNavigationMode.singlePage
              ? '/video/BV1234567890'
              : '/',
        );
        expect(
          tester.state(find.byType(VideoScreen, skipOffstage: false)),
          same(original),
        );
        expect(sessions.single, same(session));
        expect(engines.single.disposals, 0);
        expect(
          find.byKey(const ValueKey('workspace-profile-back-header')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        final closing = manager.close();
        for (var frame = 0; frame < 5; frame++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await closing;
      },
    );
  }
  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    _workspaceTestWidgets(
      'single page avatar returns to the same video, part and session on $platform',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final settings = _SettingsRepository(
          navigationMode: WorkspaceNavigationMode.singlePage,
        );
        final profile = _ProfileRepository();
        final auth = AuthFake();
        addTearDown(auth.stream.close);
        final engines = <CardFakeEngine>[];
        final sessions = <PlaybackSession>[];
        final manager = PlaybackManager(
          createSession: (sleepTimer) {
            final engine = CardFakeEngine();
            engines.add(engine);
            final session = PlaybackSession(
              sleepTimer: sleepTimer,
              engine: engine,
              repository: _UnusedPlaybackRepository(),
              progress: _UnusedProgressRepository(),
              accountScope: () => 'guest',
            );
            sessions.add(session);
            return session;
          },
        );
        addTearDown(manager.close);
        final router = createBiliRouter(
          initialLocation: '/video/BV1234567890?cid=2',
          playerBuilder: (_, _, part) => Consumer(
            builder: (context, ref, _) {
              ref.watch(playbackSessionProvider);
              return Text('原播放分 P ${part.cid}');
            },
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              playbackManagerProvider.overrideWithValue(manager),
              videoRepositoryProvider.overrideWithValue(
                _VideoRepository(authorId: const UserId('42')),
              ),
              profileRepositoryProvider.overrideWithValue(profile),
              authRepositoryProvider.overrideWithValue(auth),
              videoAuthorRepositoryProvider.overrideWithValue(
                FollowRepositoryFake(),
              ),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              videoTagsProvider.overrideWith((ref, id) async => []),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final original = tester.state(find.byType(VideoScreen));
        final session = sessions.single;
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        expect(find.byKey(const ValueKey('new-workspace-tab')), findsNothing);
        for (var visit = 0; visit < 2; visit++) {
          final avatar = find.descendant(
            of: find.byType(VideoAuthorHeader),
            matching: find.byType(NetworkAvatar),
          );
          await tester.ensureVisible(avatar);
          await tester.tap(avatar);
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/user/42');
          expect(find.byType(VideoScreen), findsNothing);
          expect(find.byType(VideoScreen, skipOffstage: false), findsOneWidget);
          final signals = profile.signals['42']!.toList();
          if (visit == 0) {
            final dialog = showAppDialog<void>(
              context: tester.element(find.byType(ProfileScreen)),
              builder: (_) => const AlertDialog(content: Text('空间弹窗')),
            );
            await tester.pumpAndSettle();
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            await dialog;
            expect(find.byType(ProfileScreen), findsOneWidget);
          } else {
            router.go('/video/BV0987654321');
            await tester.pumpAndSettle();
            expect(sessions.single, same(session));
            expect(engines.single.disposals, 0);
            expect(find.text('原播放分 P 1'), findsOneWidget);
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            expect(find.byType(ProfileScreen), findsOneWidget);
          }
          if (platform == TargetPlatform.android) {
            if (visit == 0) {
              final space = tester.state(find.byType(ProfileScreen));
              await systemBackGesture(tester, 'startBackGesture');
              await tester.pump();
              await systemBackGesture(
                tester,
                'updateBackGestureProgress',
                progress: .5,
              );
              await tester.pump();
              expect(engines.first.disposals, 0);
              expect(sessions, hasLength(1));
              await systemBackGesture(tester, 'cancelBackGesture');
              await tester.pumpAndSettle();
              expect(tester.state(find.byType(ProfileScreen)), same(space));
            }
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.byKey(const ValueKey('profile-back')));
          }
          await tester.pumpAndSettle();
          expect(tester.state(find.byType(VideoScreen)), same(original));
          expect(find.text('原播放分 P 2'), findsOneWidget);
          expect(
            router.routeInformationProvider.value.uri.queryParameters['cid'],
            '2',
          );
          expect(find.byType(ProfileScreen, skipOffstage: false), findsNothing);
          expect(signals.every((signal) => signal.isCancelled), isTrue);
          expect(engines.first.disposals, 0);
          expect(identical(sessions.first, session), isTrue);
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/');
        expect(find.byType(VideoScreen, skipOffstage: false), findsNothing);
        await tester.pumpWidget(const SizedBox());
        final closing = manager.close();
        for (var frame = 0; frame < 5; frame++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await closing;
        expect(engines.every((engine) => engine.disposals == 1), isTrue);
        expect(tester.takeException(), isNull);
      },
      platform: platform,
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
      _workspaceTestWidgets(
        'inbox Back clears selection before returning to its root entry in $mode on $platform',
        (tester) async {
          tester.view.physicalSize = Size(
            platform == TargetPlatform.android ? 390 : 1280,
            850,
          );
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final auth = AuthFake();
          final messages = MessageRepositoryFake();
          final settings = _SettingsRepository()
            ..settings = const AppSettings.defaults().copyWith(
              navigationMode: mode,
            );
          final router = createBiliRouter(
            initialLocation: '/?channel=popular&section=每周必看',
            playerBuilder: (_, _, _) => const SizedBox(),
          );
          addTearDown(() async {
            router.dispose();
            await auth.stream.close();
          });
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                settingsRepositoryProvider.overrideWithValue(settings),
                messageRepositoryProvider.overrideWithValue(messages),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();
          final feed = tester.state(find.byType(FeedScreen));
          router.go('/messages');
          await tester.pumpAndSettle();
          await tester.tap(find.text('测试会话'));
          await tester.pumpAndSettle();
          final inbox = ProviderScope.containerOf(
            tester.element(find.byType(MessagesScreen)),
          );
          final composer = find.descendant(
            of: find.byType(MessagesScreen),
            matching: find.byType(TextField),
          );
          await tester.enterText(composer, '返回保留草稿');
          final dialog = showAppDialog<void>(
            context: tester.element(find.byType(MessagesScreen)),
            builder: (_) => const AlertDialog(content: Text('消息弹窗')),
          );
          await tester.pumpAndSettle();
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await dialog;
          expect(inbox.read(messagesControllerProvider).selected, isNotNull);
          if (mode == WorkspaceNavigationMode.dualTabs) {
            final chatBack = findMaterialTooltip('返回会话列表');
            await tester.tap(
              chatBack.evaluate().isNotEmpty
                  ? chatBack
                  : find.byKey(const ValueKey('workspace-back')),
            );
          } else {
            await tester.binding.handlePopRoute();
          }
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/messages');
          expect(inbox.read(messagesControllerProvider).selected, isNull);
          expect(composer, findsNothing);
          expect(find.text('另一会话'), findsOneWidget);
          if (platform == TargetPlatform.android) {
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            final location = router.routeInformationProvider.value.uri;
            expect(location.path, '/');
            expect(location.queryParameters['channel'], 'popular');
            expect(location.queryParameters['section'], '每周必看');
            expect(tester.state(find.byType(FeedScreen)), same(feed));
            expect(find.byType(AlertDialog), findsNothing);
            router.go('/messages');
            await tester.pumpAndSettle();
          }
          await tester.tap(find.text('测试会话'));
          await tester.pumpAndSettle();
          expect(find.text('返回保留草稿'), findsOneWidget);
          // An inactive conversation must not consume another root's Back.
          if (platform == TargetPlatform.android) {
            router.go('/me');
            await tester.pumpAndSettle();
            await tester.binding.handlePopRoute();
            await tester.pumpAndSettle();
            final location = router.routeInformationProvider.value.uri;
            expect(location.path, '/');
            expect(location.queryParameters['channel'], 'popular');
            expect(find.byType(AlertDialog), findsNothing);
            expect(inbox.read(messagesControllerProvider).selected, isNotNull);
          }
          expect(messages.sends, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        platform: platform,
      );
    }

    _workspaceTestWidgets(
      'Android profile chat Back returns to its profile and retained search in $mode',
      (tester) async {
        final auth = AuthFake();
        final search = _SearchRepository();
        final settings = _SettingsRepository()
          ..settings = const AppSettings.defaults().copyWith(
            navigationMode: mode,
          );
        final router = createBiliRouter(
          initialLocation: '/search?q=cat',
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(() async {
          router.dispose();
          await auth.stream.close();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(auth),
              settingsRepositoryProvider.overrideWithValue(settings),
              searchRepositoryProvider.overrideWithValue(search),
              profileRepositoryProvider.overrideWithValue(_ProfileRepository()),
              videoAuthorRepositoryProvider.overrideWithValue(
                FollowRepositoryFake()..accountScope = 'user:1',
              ),
              messageRepositoryProvider.overrideWithValue(
                MessageRepositoryFake(),
              ),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final searchState = tester.state(find.byType(SearchScreen));
        router.go('/user/2');
        await tester.pumpAndSettle();
        final profile = tester.state(find.byType(ProfileScreen));
        await tester.tap(find.byKey(const ValueKey('profile-message')));
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(MessagesScreen), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(MessagesScreen),
            matching: find.byType(TextField),
          ),
          findsNothing,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/user/2');
        expect(tester.state(find.byType(ProfileScreen)), same(profile));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, '/search');
        expect(tester.state(find.byType(SearchScreen)), same(searchState));
        expect(search.queries, ['cat']);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
      platform: TargetPlatform.android,
    );
  }

  for (final (platform, requestDetached) in [
    (TargetPlatform.android, false),
    (TargetPlatform.windows, false),
    (TargetPlatform.windows, true),
    (TargetPlatform.macOS, true),
  ]) {
    _workspaceTestWidgets(
      'dual playback reuses its scoped session through resize, back and close platform=$platform detached=$requestDetached',
      (tester) async {
        if (platform == TargetPlatform.macOS) {
          const channel = MethodChannel('bilisail/application_window');
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            (_) async => true,
          );
          await DetachedPlaybackWindow.prepareMacOSWindowing();
          addTearDown(() async {
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              (_) async => false,
            );
            await expectLater(
              DetachedPlaybackWindow.prepareMacOSWindowing(),
              throwsUnsupportedError,
            );
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              null,
            );
          });
        }
        final detached = requestDetached && DetachedPlaybackWindow.isSupported;
        if (platform == TargetPlatform.macOS) expect(detached, isTrue);
        final playerNavigation = platform == TargetPlatform.macOS && detached;
        var browserActivations = 0;
        final windowCalls = <String>[];
        final engines = <CardFakeEngine>[];
        final manager = PlaybackManager(
          createSession: (sleepTimer) {
            final engine = CardFakeEngine();
            engines.add(engine);
            return PlaybackSession(
              sleepTimer: sleepTimer,
              engine: engine,
              repository: _UnusedPlaybackRepository(),
              progress: _UnusedProgressRepository(),
              accountScope: () => 'guest',
            );
          },
        );
        addTearDown(manager.close);
        final settings = _SettingsRepository()
          ..settings = const AppSettings.defaults().copyWith(
            navigationMode: WorkspaceNavigationMode.dualTabs,
          );
        final scopes = <ProviderContainer>[];
        final sessions = <PlaybackSession>[];
        final windows = FakeDetachedWindowFactory(tester.view);
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('bilisail/desktop_window'),
          (call) async {
            windowCalls.add(call.method);
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('bilisail/desktop_window'),
            null,
          ),
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('bilisail/text_input'),
          (_) async => null,
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('bilisail/text_input'),
            null,
          ),
        );
        final router = createBiliRouter(
          onActivateBrowser: () => browserActivations++,
          playbackWindowBuilder: !detached
              ? null
              : (
                  context, {
                  required child,
                  required playback,
                  required playbackTitle,
                  required keepPlaybackMounted,
                  required activationToken,
                  required onClose,
                  required onBack,
                  required onHome,
                  required onError,
                }) => DesktopPlaybackWindow(
                  title: playbackTitle,
                  keepPlaybackMounted: keepPlaybackMounted,
                  windowFactory: windows.call,
                  onError: (error) => fail('$error'),
                  onCloseRequested: onClose,
                  activationToken: activationToken,
                  playback: playback == null
                      ? null
                      : WorkspacePlaybackWindow(
                          title: playbackTitle,
                          theme: Theme.of(context),
                          shortcuts: settings.settings.shortcuts,
                          onClose: onClose,
                          onBack: onBack,
                          onHome: onHome,
                          onActivateBrowser: () {},
                          child: playback,
                        ),
                  child: child,
                ),
          playerBuilder: (context, detail, part) => Consumer(
            builder: (context, ref, _) {
              scopes.add(ProviderScope.containerOf(context));
              sessions.add(ref.watch(playbackSessionProvider));
              final navigation = PlaybackNavigation.maybeOf(context)!;
              return Column(
                children: [
                  if (navigation.replacesWindowButtons)
                    PlaybackNavigationButtons(
                      onBack: navigation.onBack,
                      onHome: navigation.onHome,
                    ),
                  Text('playing ${detail.summary.id.value}/${part.cid}'),
                ],
              );
            },
          ),
        );
        addTearDown(router.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              playbackManagerProvider.overrideWithValue(manager),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              videoTagsProvider.overrideWith((ref, id) async => []),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final feedState = tester.state(find.byType(FeedScreen));
        router.go('/video/BV1234567890?cid=2');
        await tester.pumpAndSettle();
        final session = sessions.last;
        final scope = scopes.last;
        final videoState = tester.state(find.byType(VideoScreen));
        final back = find.byKey(const ValueKey('player-back'));
        final home = find.byKey(const ValueKey('player-home'));
        expect(back, playerNavigation ? findsOneWidget : findsNothing);
        expect(home, playerNavigation ? findsOneWidget : findsNothing);
        if (playerNavigation) {
          expect(windowCalls, isNot(contains('setBackButton')));
          expect(
            find.byKey(const ValueKey('playback-window-caption')),
            findsNothing,
          );
          final activations = browserActivations;
          await tester.tap(home);
          await tester.pumpAndSettle();
          expect(browserActivations, activations + 1);
          expect(tester.state(find.byType(VideoScreen)), same(videoState));
          expect(sessions.last, same(session));
          expect(windows.lastWindow!.disposed, isFalse);
        }
        await tester.tap(find.text('评论'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<PlaybackInfoTabs>(find.byType(PlaybackInfoTabs)).value,
          1,
        );
        router.go('/video/BV0987654321');
        await tester.pumpAndSettle();
        expect(
          tester.state(find.byType(VideoScreen)),
          platform == TargetPlatform.android
              ? isNot(same(videoState))
              : same(videoState),
        );
        expect(
          tester.widget<PlaybackInfoTabs>(find.byType(PlaybackInfoTabs)).value,
          0,
        );
        expect(find.text('正在加载…').hitTestable(), findsNothing);
        expect(sessions.last, same(session));
        expect(scopes.last, same(scope));
        expect(engines, hasLength(1));
        if (detached) {
          expect(windows.creationCount, 1);
          expect(tester.state(find.byType(FeedScreen)), same(feedState));
          expect(
            View.of(tester.element(find.byType(VideoScreen))).viewId,
            windows.lastWindow!.viewId,
          );
          router.go('/');
          await tester.pumpAndSettle();
          expect(find.byType(VideoScreen), findsOneWidget);
          expect(sessions.last, same(session));
        }
        for (final width in [390.0, 760.0, 1440.0]) {
          tester.view.physicalSize = Size(width, 900);
          await tester.pumpAndSettle();
          expect(sessions.last, same(session));
          expect(scopes.last, same(scope));
        }
        if (playerNavigation) {
          await tester.tap(back);
        } else if (detached) {
          await sendNativeWindowBack(tester, windows.lastWindow!.viewId);
        } else if (platform == TargetPlatform.android) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(findMaterialTooltip('返回上一视频'));
        }
        await tester.pumpAndSettle();
        expect(
          tester.widget<VideoScreen>(find.byType(VideoScreen)).initialCid,
          '2',
        );
        expect(find.text('playing BV1234567890/2'), findsOneWidget);
        expect(tester.state(find.byType(VideoScreen)), same(videoState));
        if (detached) {
          final controller = scope.read(settingsControllerProvider.notifier);
          for (final mode in [
            WorkspaceNavigationMode.multipleTabs,
            WorkspaceNavigationMode.dualTabs,
          ]) {
            await controller.setNavigationMode(mode);
            await tester.pumpAndSettle();
            expect(
              home,
              playerNavigation && mode == WorkspaceNavigationMode.dualTabs
                  ? findsOneWidget
                  : findsNothing,
            );
            expect(sessions.last, same(session));
            expect(scopes.last, same(scope));
            expect(engines, hasLength(1));
          }
          expect(windows.creationCount, 2);
        }
        if (playerNavigation) {
          await tester.tap(back);
        } else if (detached) {
          // Once the previous media visit was consumed, Back closes
          // the playback slot and releases its sole scoped session.
          await sendNativeWindowBack(tester, windows.lastWindow!.viewId);
        } else if (platform == TargetPlatform.android) {
          await tester.binding.handlePopRoute();
        } else {
          await tester.tap(findMaterialTooltip('关闭播放'));
        }
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(FeedScreen)), same(feedState));
        // Session shutdown drains asynchronous engine commands after the scope
        // is unmounted; no animation frame is needed to finish that drain.
        for (var frame = 0; frame < 5; frame++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        expect(engines.single.stops, greaterThan(0));
        expect(engines.single.disposals, 1);
        if (detached) {
          expect(windows.lastWindow!.disposed, isTrue);
          expect(find.byType(VideoScreen, skipOffstage: false), findsNothing);
        }
        if (platform != TargetPlatform.android) {
          final toggle = find.byKey(const ValueKey('workspace-sidebar-toggle'));
          final sidebar = find.byKey(
            const ValueKey('workspace-sidebar-region'),
          );
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(settings.settings.sidebarCollapsed, isTrue);
          expect(tester.getSize(sidebar).width, 0);
          await tester.tap(toggle);
          await tester.pumpAndSettle();
          expect(settings.settings.sidebarCollapsed, isFalse);
          expect(tester.getSize(sidebar).width, 76);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        await tester.runAsync(
          () => manager.close().timeout(const Duration(seconds: 2)),
        );
      },
      platform: platform,
    );
  }
  for (final mode in WorkspaceNavigationMode.values) {
    for (final (platform, width) in [
      (TargetPlatform.android, 390.0),
      (TargetPlatform.android, 1280.0),
      (TargetPlatform.windows, 390.0),
      (TargetPlatform.windows, 1280.0),
      (TargetPlatform.macOS, 390.0),
      (TargetPlatform.macOS, 1280.0),
    ]) {
      _workspaceTestWidgets(
        'root swipe groups stay isolated on $platform at $width in $mode',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 850);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final settings = _SettingsRepository()
            ..settings = const AppSettings.defaults().copyWith(
              navigationMode: mode,
            );
          final auth = _AuthRepository();
          addTearDown(auth.dispose);
          final router = createBiliRouter(
            playerBuilder: (_, _, _) => const SizedBox(),
            accountBuilder: (_) => const SizedBox(),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                settingsRepositoryProvider.overrideWithValue(settings),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();
          final originalState = tester.state(find.byType(FeedScreen));
          final scope = ProviderScope.containerOf(
            tester.element(find.byType(FeedScreen)),
          );
          final surface = find.byKey(const ValueKey('home-channel-swipe'));
          final compact = width < 600;
          expect(
            tester
                .widget<FeedScreen>(find.byType(FeedScreen))
                .showLiveSectionTabs,
            compact,
          );
          final home = HomeNavigation(compact: compact)
              .channels(WorkspaceSection.home);
          final dx = width * .65;
          void expectChannel(HomeChannel channel) {
            expect(
              router.routeInformationProvider.value.uri.queryParameters,
              containsPair('channel', channel.name),
            );
            expect(
              tester.widget<FeedScreen>(find.byType(FeedScreen)).channel,
              channel,
            );
          }

          // Visit the next root first so a boundary drag cannot reveal even an
          // already-mounted unrelated page.
          router.go('/?channel=dynamic&tab=home');
          await tester.pumpAndSettle();
          router.go('/?channel=recommended&tab=home');
          await tester.pumpAndSettle();
          for (final channel in home.skip(1)) {
            await tester.drag(surface, Offset(-dx, 0));
            await tester.pumpAndSettle();
            expectChannel(channel);
            if (channel == HomeChannel.popular) {
              expect(scope.read(feedControllerProvider).channel, channel);
            }
            expect(
              find.byKey(ValueKey('channel-${channel.name}')).hitTestable(),
              findsOneWidget,
            );
          }
          Future<void> boundary(HomeChannel channel, double direction) async {
            final position = tester
                .state<ScrollableState>(
                  find
                      .descendant(
                        of: surface,
                        matching: find.byType(Scrollable),
                      )
                      .first,
                )
                .position;
            final pixels = position.pixels;
            final gesture = await tester.startGesture(
              tester.getCenter(surface),
            );
            await gesture.moveBy(Offset(direction * dx, 0));
            await tester.pump();
            expect(
              position.pixels,
              closeTo(pixels, .01),
              reason: 'a boundary drag must not slide another root into view',
            );
            await gesture.up();
            await tester.pumpAndSettle();
            await tester.fling(surface, Offset(direction * dx, 0), 2000);
            await tester.pumpAndSettle();
            expectChannel(channel);
            await tester.sendEventToBinding(
              PointerScrollEvent(
                position: tester.getCenter(surface),
                scrollDelta: Offset(-direction * width * 2, 0),
              ),
            );
            await tester.pumpAndSettle();
            expectChannel(channel);
            final trackpad = await tester.createGesture(
              kind: PointerDeviceKind.trackpad,
            );
            await trackpad.panZoomStart(tester.getCenter(surface));
            await trackpad.panZoomUpdate(
              tester.getCenter(surface),
              pan: Offset(direction * dx, 0),
            );
            await tester.pump();
            expect(position.pixels, closeTo(pixels, .01));
            await trackpad.panZoomEnd();
            await tester.pumpAndSettle();
            expectChannel(channel);
          }

          await boundary(home.last, -1);
          for (final channel in home.reversed.skip(1)) {
            await tester.drag(surface, Offset(dx, 0));
            await tester.pumpAndSettle();
            expectChannel(channel);
          }
          await boundary(home.first, 1);

          final prefix = width < 600 ? 'workspace-bottom' : 'workspace-nav';
          final primary = find.byKey(
            const ValueKey('workspace-primary-content'),
          );
          final contentBounds = tester.getRect(primary);
          await tester.tap(find.byKey(ValueKey('$prefix-dynamic')));
          await tester.pump();
          expect(tester.getRect(primary), contentBounds);
          await tester.pump(const Duration(milliseconds: 50));
          expect(tester.getRect(primary), contentBounds);
          await tester.pumpAndSettle();
          expectChannel(HomeChannel.dynamic);
          await boundary(HomeChannel.dynamic, 1);
          final trackpad = await tester.createGesture(
            kind: PointerDeviceKind.trackpad,
          );
          await trackpad.panZoomStart(tester.getCenter(surface));
          await trackpad.panZoomUpdate(
            tester.getCenter(surface),
            pan: Offset(-dx, 0),
          );
          await trackpad.panZoomEnd();
          await tester.pumpAndSettle();
          expectChannel(HomeChannel.videoDynamic);
          await boundary(HomeChannel.videoDynamic, -1);
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(surface),
              scrollDelta: Offset(-width * 2, 0),
            ),
          );
          await tester.pumpAndSettle();
          expectChannel(HomeChannel.dynamic);

          if (!compact) {
            await tester.tap(find.byKey(ValueKey('$prefix-live')));
            await tester.pumpAndSettle();
            expectChannel(HomeChannel.live);
            expect(find.byKey(const ValueKey('channel-live')), findsNothing);
            expect(
              find.byKey(const ValueKey('workspace-live-section-strip')),
              findsOneWidget,
            );
            for (final section in HomeChannel.live.sections) {
              await tester.tap(
                find.byKey(ValueKey('workspace-live-section-$section')),
              );
              await tester.pumpAndSettle();
              await boundary(HomeChannel.live, -1);
              await boundary(HomeChannel.live, 1);
              expect(
                router
                    .routeInformationProvider
                    .value
                    .uri
                    .queryParameters['section'],
                section,
              );
            }
          }

          await tester.tap(find.byKey(ValueKey('$prefix-mine')));
          await tester.pumpAndSettle();
          final mine = find.byKey(const ValueKey('account-content-pages'));
          void expectAccount(AccountContentTab tab) => expect(
            tester
                .widget<RetainedTabView<AccountContentTab>>(
                  find.byType(RetainedTabView<AccountContentTab>),
                )
                .value,
            tab,
          );
          expectAccount(AccountContentTab.history);
          await tester.fling(mine, Offset(dx, 0), 2000);
          await tester.pumpAndSettle();
          expectAccount(AccountContentTab.history);
          for (final tab in AccountContentTab.values.skip(1)) {
            await tester.drag(mine, Offset(-dx, 0));
            await tester.pumpAndSettle();
            expectAccount(tab);
            expect(router.routeInformationProvider.value.uri.path, '/me');
          }
          await tester.fling(mine, Offset(-dx, 0), 2000);
          await tester.pumpAndSettle();
          expectAccount(AccountContentTab.downloads);
          await tester.tap(find.byKey(ValueKey('$prefix-home')));
          await tester.pumpAndSettle();
          expectChannel(HomeChannel.recommended);
          expect(tester.state(find.byType(FeedScreen)), same(originalState));
          expect(
            ProviderScope.containerOf(tester.element(find.byType(FeedScreen))),
            same(scope),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
        platform: platform,
      );
    }
  }
  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'profile private messages reuse inbox and drafts in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(375, 1000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final auth = AuthFake();
        final messages = MessageRepositoryFake();
        final settings = _SettingsRepository()
          ..settings = const AppSettings.defaults().copyWith(
            navigationMode: mode,
          );
        final router = createBiliRouter(
          initialLocation: '/user/2',
          playerBuilder: (_, _, _) => const SizedBox(),
          accountBuilder: (_) => const SizedBox(),
        );
        addTearDown(() async {
          router.dispose();
          await auth.stream.close();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(auth),
              settingsRepositoryProvider.overrideWithValue(settings),
              profileRepositoryProvider.overrideWithValue(_ProfileRepository()),
              videoAuthorRepositoryProvider.overrideWithValue(
                FollowRepositoryFake()..accountScope = 'user:1',
              ),
              messageRepositoryProvider.overrideWithValue(messages),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('profile-message')));
        await tester.pumpAndSettle();
        expect(find.byType(MessagesScreen), findsOneWidget);
        expect(findMaterialTooltip('聊天设置'), findsOneWidget);
        final inbox = ProviderScope.containerOf(
          tester.element(find.byType(MessagesScreen)),
        );
        expect(
          inbox.read(messagesControllerProvider).selected?.userId,
          const UserId('2'),
        );
        expect(
          router.routeInformationProvider.value.uri.queryParameters.containsKey(
            'talker',
          ),
          isFalse,
        );
        final composer = find.widgetWithText(TextField, '输入私信消息');
        await tester.enterText(composer, '用户2草稿');
        router.go('/user/3493276401272849');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('profile-message')));
        await tester.pumpAndSettle();
        expect(
          ProviderScope.containerOf(
            tester.element(find.byType(MessagesScreen)),
          ),
          same(inbox),
        );
        expect(
          inbox.read(messagesControllerProvider).selected?.userId,
          const UserId('3493276401272849'),
        );
        expect(
          inbox.read(messagesControllerProvider).selected?.title,
          '用户3493276401272849',
        );
        expect(tester.widget<TextField>(composer).controller?.text, isEmpty);
        router.go('/user/2');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('profile-message')));
        await tester.pumpAndSettle();
        expect(
          inbox.read(messagesControllerProvider).selected?.userId,
          const UserId('2'),
        );
        expect(tester.widget<TextField>(composer).controller?.text, '用户2草稿');
        expect(messages.sends, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'search header shares its tab state and preserves categories in $mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1440, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final settings = _SettingsRepository()
          ..settings = const AppSettings.defaults().copyWith(
            navigationMode: mode,
          );
        final search = _SearchRepository(
          countsByQuery: const {
            'cat': {SearchCategory.video: 123, SearchCategory.user: 0},
            'dog': {SearchCategory.video: 2},
          },
        );
        final router = createBiliRouter(
          initialLocation: '/search?q=cat',
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              searchRepositoryProvider.overrideWithValue(search),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        final root = ProviderScope.containerOf(
          tester.element(find.byType(MaterialApp)),
          listen: false,
        );
        ProviderContainer tabScope() => ProviderScope.containerOf(
          tester.element(find.byType(SearchScreen)),
          listen: false,
        );
        final catScope = tabScope();
        final searchInput = find.byKey(const ValueKey('workspace-search'));
        expect(tester.widget<TextField>(searchInput).controller!.text, 'cat');
        expect(root.read(searchControllerProvider).query, isEmpty);
        expect(find.byKey(const ValueKey('home-channel-strip')), findsNothing);
        expect(find.byType(SearchCategoryBar), findsOneWidget);
        expect(
          ProviderScope.containerOf(
            tester.element(find.byType(SearchCategoryBar)),
            listen: false,
          ),
          same(catScope),
        );
        expect(
          tester.getCenter(find.byType(SearchCategoryBar)).dy,
          tester.getCenter(searchInput).dy,
        );
        final categories = find.byKey(const ValueKey('search-category-strip'));
        final field = tester.getRect(searchInput);
        expect(tester.getRect(categories).left, closeTo(field.right + 10, .1));
        await root
            .read(settingsControllerProvider.notifier)
            .setWideTabAlignment(WideTabAlignment.center);
        await tester.pumpAndSettle();
        expect(tester.getCenter(categories).dx, closeTo(720, .1));
        expect(tester.getRect(searchInput), field);
        expect(tabScope(), same(catScope));
        expect(find.text('99+'), findsOneWidget);
        expect(find.text('0'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SearchScreen),
            matching: find.byKey(const ValueKey('search-category-video')),
          ),
          findsNothing,
        );
        await tester.tap(find.text('最多收藏'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('search-more-filters')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('60分钟以上'));
        await tester.tap(find.text('应用筛选'));
        await tester.pumpAndSettle();
        final priorSignal = search.cancellations.last;
        await tester.tap(find.byKey(const ValueKey('search-category-user')));
        await tester.pumpAndSettle();
        expect(priorSignal.isCancelled, isTrue);
        expect(search.calls.last, (
          query: 'cat',
          page: 1,
          category: SearchCategory.user,
          order: SearchOrder.relevance,
          duration: SearchDuration.any,
          userType: SearchUserType.any,
        ));
        expect(
          catScope.read(searchControllerProvider).category,
          SearchCategory.user,
        );
        expect(find.text('全部用户'), findsNothing);
        expect(find.text('粉丝数由高到低'), findsOneWidget);
        expect(
          router.routeInformationProvider.value.uri.queryParameters['q'],
          'cat',
        );
        expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
        await tester.enterText(searchInput, 'cat 教程');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        router.go('/search?q=dog');
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(searchInput).controller!.text, 'dog');
        expect(identical(catScope, tabScope()), isFalse);
        expect(
          tabScope().read(searchControllerProvider).category,
          SearchCategory.all,
        );
        expect(find.text('99+'), findsNothing);
        expect(find.text('2'), findsOneWidget);
        final callsBeforeReturn = search.calls.length;
        final dogSignal = search.cancellations.last;
        if (mode != WorkspaceNavigationMode.multipleTabs) {
          await tester.tap(find.byKey(const ValueKey('workspace-back')));
        } else {
          await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
        }
        await tester.pumpAndSettle();
        expect(identical(catScope, tabScope()), isTrue);
        expect(
          tester.widget<TextField>(searchInput).controller!.text,
          'cat 教程',
        );
        expect(catScope.read(searchControllerProvider).query, 'cat');
        expect(
          catScope.read(searchControllerProvider).category,
          SearchCategory.user,
        );
        expect(find.text('99+'), findsOneWidget);
        expect(find.text('粉丝数由高到低'), findsOneWidget);
        expect(search.calls.length, callsBeforeReturn);
        expect(
          dogSignal.isCancelled,
          mode != WorkspaceNavigationMode.multipleTabs,
        );
        expect(root.read(searchControllerProvider).query, isEmpty);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets(
      'video tag opens search in $mode and retains the part',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const tag = 'Flutter & Dart/中文+测试';
        final search = _SearchRepository();
        final settings = _SettingsRepository();
        settings.settings = settings.settings.copyWith(navigationMode: mode);
        var created = 0;
        final router = createBiliRouter(
          initialLocation: '/video/BV1234567890?cid=2',
          playerBuilder: (_, _, part) =>
              _TagTestPlayer(part: part, onCreate: () => created++),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoTagsProvider.overrideWith((ref, id) async => [tag]),
              relatedVideosProvider.overrideWith((ref, id) async => []),
              searchRepositoryProvider.overrideWithValue(search),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('播放 第二集'), findsOneWidget);
        expect(find.widgetWithText(ActionChip, tag), findsNothing);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ActionChip, tag));
        await tester.pumpAndSettle();
        expect(search.queries, [tag]);
        final uri = router.routeInformationProvider.value.uri;
        expect(uri.path, '/search');
        expect(uri.queryParameters['q'], tag);
        expect(
          tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
          tag,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        if (mode == WorkspaceNavigationMode.dualTabs) {
          expect(find.byType(SearchScreen, skipOffstage: false), findsNothing);
          expect(find.byType(FeedScreen), findsOneWidget);
          expect(find.text('播放 第二集', skipOffstage: false), findsOneWidget);
          router.go('/video/BV1234567890?cid=2');
          await tester.pumpAndSettle();
        }
        expect(find.text('播放 第二集'), findsOneWidget);
        expect(created, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final platform in TargetPlatform.values) {
    final savedMode = switch (platform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS => WorkspaceNavigationMode.multipleTabs,
      _ => WorkspaceNavigationMode.dualTabs,
    };
    _workspaceTestWidgets(
      '$platform starts in single-page mode and applies saved $savedMode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(420, 850);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final settings = _PendingSettingsRepository();
        final router = createBiliRouter(
          playerBuilder: (_, _, _) => const SizedBox(),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(settings),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pump();
        expect(
          tester.widget<BiliAppShell>(find.byType(BiliAppShell)).navigationMode,
          WorkspaceNavigationMode.singlePage,
        );
        expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
        settings.loaded.complete(AppSettings(navigationMode: savedMode));
        await tester.pumpAndSettle();
        expect(
          tester.widget<BiliAppShell>(find.byType(BiliAppShell)).navigationMode,
          savedMode,
        );
        final showsTabStrip = savedMode == WorkspaceNavigationMode.multipleTabs;
        expect(
          find.byKey(const ValueKey('workspace-tab-strip')),
          showsTabStrip ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('new-workspace-tab')),
          showsTabStrip ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
      platform: platform,
    );
  }
  _workspaceTestWidgets(
    'saved navigation modes apply live and back retains real search state',
    (tester) async {
      final settings = _SettingsRepository();
      final search = _SearchRepository();
      final router = createBiliRouter(
        initialLocation: '/search?q=cat',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            searchRepositoryProvider.overrideWithValue(search),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(search.queries, ['cat']);
      router.go('/settings?section=layout');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '双标签页'));
      await tester.pumpAndSettle();
      expect(
        settings.settings.navigationMode,
        WorkspaceNavigationMode.dualTabs,
      );
      expect(find.byKey(const ValueKey('workspace-tab-strip')), findsNothing);
      expect(find.byKey(const ValueKey('new-workspace-tab')), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '多标签页'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '双标签页'));
      await tester.pumpAndSettle();
      // Settings is a primary destination; Back does not turn it into a
      // transient visit. The retained search can still be selected explicitly.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/settings');
      expect(
        find.byKey(const ValueKey('settings-category-layout')),
        findsOneWidget,
      );
      expect(
        settings.settings.navigationMode,
        WorkspaceNavigationMode.dualTabs,
      );
      router.go('/search?q=cat');
      await tester.pumpAndSettle();
      router.go('/search?q=dog');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'cat',
      );
      expect(search.queries, ['cat', 'dog']);
      final signals = search.cancellations.toList();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(signals.every((signal) => signal.isCancelled), isTrue);
      final layout = find.byKey(const ValueKey('settings-category-layout'));
      expect(layout, findsOneWidget);
      await tester.tap(layout);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '双标签页'))
            .selected,
        isTrue,
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(BiliAppShell)),
        listen: false,
      );
      await container
          .read(settingsControllerProvider.notifier)
          .setNavigationMode(WorkspaceNavigationMode.multipleTabs);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      expect(signals.every((signal) => signal.isCancelled), isTrue);
      expect(tester.takeException(), isNull);
    },
  );
  _workspaceTestWidgets(
    'account destinations mount and preserve messages and select profile/live sections',
    (tester) async {
      final auth = AuthFake();
      final router = createBiliRouter(
        initialLocation: '/messages',
        playerBuilder: (_, _, _) => const SizedBox(),
        accountBuilder: (_) => const SizedBox(),
      );
      addTearDown(() async {
        router.dispose();
        await auth.stream.close();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            messageRepositoryProvider.overrideWithValue(
              MessageRepositoryFake(),
            ),
            settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoAuthorRepositoryProvider.overrideWithValue(
              FollowRepositoryFake(),
            ),
            profileRepositoryProvider.overrideWithValue(_ProfileRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MessagesScreen), findsOneWidget);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      router.go('/settings');
      await tester.pumpAndSettle();
      router.go('/messages');
      await tester.pumpAndSettle();
      expect(find.text('测试私信正文'), findsOneWidget);
      router.go('/user/1?section=followers');
      await tester.pumpAndSettle();
      final profile = ProviderScope.containerOf(
        tester.element(find.byType(ProfileScreen)),
      );
      expect(
        profile.read(profileControllerProvider(const UserId('1'))).section,
        ProfileSection.followers,
      );
      router.go('/?channel=live&section=我的关注');
      await tester.pumpAndSettle();
      expect(
        tester.widget<FeedScreen>(find.byType(FeedScreen)).initialSection,
        '我的关注',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  _workspaceTestWidgets(
    'close shortcut works on every real workspace page after unfocus',
    (tester) async {
      final auth = _AuthRepository();
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(() async {
        router.dispose();
        await auth.dispose();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            searchRepositoryProvider.overrideWithValue(_SearchRepository()),
            libraryRepositoryProvider.overrideWithValue(_HistoryRepository()),
            videoAuthorRepositoryProvider.overrideWithValue(
              FollowRepositoryFake(),
            ),
            profileRepositoryProvider.overrideWithValue(_ProfileRepository()),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
            pgcRepositoryProvider.overrideWithValue(_ContentPgcRepository()),
            liveRepositoryProvider.overrideWithValue(_ContentLiveRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      for (final path in [
        '/',
        '/search?q=test',
        '/history',
        '/user/42',
        '/video/BV1234567890',
        '/pgc/season/28747',
        '/live/42',
      ]) {
        await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
        await tester.pumpAndSettle();
        final tabId =
            router.routeInformationProvider.value.uri.queryParameters['tab']!;
        final uri = Uri.parse(path);
        router.go(
          uri
              .replace(queryParameters: {...uri.queryParameters, 'tab': tabId})
              .toString(),
        );
        await tester.pumpAndSettle();
        // Clicking outside a toolbar editor can leave the route scope focused.
        FocusScope.of(
          tester.element(find.byKey(ValueKey('workspace-tab-$tabId'))),
        ).requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('workspace-tab-$tabId')),
          findsNothing,
          reason: path,
        );
        expect(
          router.routeInformationProvider.value.uri.queryParameters['tab'],
          'home',
          reason: path,
        );
        expect(tester.takeException(), isNull, reason: path);
      }
    },
  );

  _workspaceTestWidgets('PGC related season opens its own workspace player', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = _AuthRepository();
    final router = createBiliRouter(
      initialLocation: '/pgc/season/28747',
      playerBuilder: (_, _, _) => const SizedBox(),
      pgcPlayerBuilder: (_, season, _) => Text('影视作品 ${season.seasonId}'),
    );
    addTearDown(() async {
      router.dispose();
      await auth.dispose();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          pgcRepositoryProvider.overrideWithValue(_ContentPgcRepository()),
        ],
        child: InputTestApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    final related = find.byKey(const ValueKey('pgc-related-99999'));
    await tester.ensureVisible(related);
    await tester.tap(related);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, '/pgc/season/99999');
    expect(find.text('影视作品 99999'), findsOneWidget);
    expect(find.byType(PgcScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  for (final channel in [
    HomeChannel.bangumi,
    HomeChannel.guochuang,
    HomeChannel.cinema,
    HomeChannel.live,
  ]) {
    _workspaceTestWidgets(
      '${channel.label} card opens the in-app content player with a named tab',
      (tester) async {
        final auth = _AuthRepository();
        final isLive = channel == HomeChannel.live;
        final titles = <String>[];
        final router = createBiliRouter(
          initialLocation: '/?channel=${channel.name}',
          onWindowTitleChanged: titles.add,
          playerBuilder: (_, _, _) => const Text('视频播放器'),
          pgcPlayerBuilder: (_, _, episode) =>
              Text('影视播放器 ${episode.episodeId}'),
          livePlayerBuilder: (_, id, room) =>
              Text('直播播放器 ${(room?.id ?? id).value}'),
        );
        addTearDown(() async {
          router.dispose();
          await auth.dispose();
        });
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(auth),
              settingsRepositoryProvider.overrideWithValue(
                _SettingsRepository(
                  navigationMode: WorkspaceNavigationMode.multipleTabs,
                ),
              ),
              feedRepositoryProvider.overrideWithValue(_FeedRepository()),
              homeRepositoryProvider.overrideWithValue(
                _HomeRepository(
                  entries: [
                    HomeEntry(
                      id: isLive ? '42' : '28747:123',
                      title: '频道播放样本',
                      kind: isLive ? HomeEntryKind.live : HomeEntryKind.season,
                    ),
                  ],
                ),
              ),
              pgcRepositoryProvider.overrideWithValue(_ContentPgcRepository()),
              liveRepositoryProvider.overrideWithValue(
                _ContentLiveRepository(),
              ),
            ],
            child: InputTestApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('频道播放样本').last);
        await tester.pumpAndSettle();
        expect(titles.last, isLive ? '房间样本 - BiliSail' : '作品样本 · 1 - BiliSail');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('workspace-tab-tab-1')),
            matching: find.text(isLive ? '主播' : '作品样本'),
          ),
          findsOneWidget,
        );
        if (isLive) {
          expect(find.byType(LiveScreen), findsOneWidget);
          expect(find.text('直播播放器 42'), findsOneWidget);
        } else {
          expect(find.byType(PgcScreen), findsOneWidget);
          expect(find.text('影视播放器 123'), findsOneWidget);
          expect(
            router.routeInformationProvider.value.uri.queryParameters['ep'],
            '123',
          );
        }
        expect(find.text('外部打开 ↗'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      },
    );
  }
  _workspaceTestWidgets(
    'PGC refresh key reloads current detail without another owner session',
    (tester) async {
      final auth = _AuthRepository();
      final pgc = _ContentPgcRepository();
      final router = createBiliRouter(
        initialLocation: '/pgc/episode/123',
        playerBuilder: (_, _, _) => const SizedBox(),
        pgcPlayerBuilder: (_, _, episode) => Text('影视播放器 ${episode.episodeId}'),
      );
      addTearDown(() async {
        router.dispose();
        await auth.dispose();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            settingsRepositoryProvider.overrideWithValue(
              _SettingsRepository(
                navigationMode: WorkspaceNavigationMode.multipleTabs,
              ),
            ),
            pgcRepositoryProvider.overrideWithValue(pgc),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      expect(pgc.reads, 1);
      expect(find.text('影视播放器 123'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('workspace-tab-tab-1')),
          matching: find.text('作品样本'),
        ),
        findsOneWidget,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(pgc.reads, 2);
      expect(tester.takeException(), isNull);
    },
  );
  for (final mode in WorkspaceNavigationMode.values) {
    for (final width in [390.0, 1280.0]) {
      _workspaceTestWidgets(
        'primary navigation jumps without paging and retains feed at $width in $mode',
        (tester) async {
          tester.view.physicalSize = Size(width, 850);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final auth = _AuthRepository();
          final settings = _SettingsRepository()
            ..settings = const AppSettings.defaults().copyWith(
              navigationMode: mode,
            );
          final router = createBiliRouter(
            playerBuilder: (_, _, _) => const SizedBox(),
          );
          addTearDown(() async {
            router.dispose();
            await auth.dispose();
          });
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                settingsRepositoryProvider.overrideWithValue(settings),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();
          final feed = tester.state(find.byType(FeedScreen));
          final surface = find.byKey(const ValueKey('home-channel-swipe'));
          final retainedPages = <HomeChannel, Object>{
            HomeChannel.recommended: tester.state(
              find.byKey(const ValueKey(HomeChannel.recommended)),
            ),
          };
          ScrollPosition position() => tester
              .state<ScrollableState>(
                find
                    .descendant(of: surface, matching: find.byType(Scrollable))
                    .first,
              )
              .position;
          final prefix = width < 600 ? 'workspace-bottom' : 'workspace-nav';
          for (final (section, channel) in [
            ('dynamic', HomeChannel.dynamic),
            ('home', HomeChannel.recommended),
            ('dynamic', HomeChannel.dynamic),
            ('mine', null),
            ('home', HomeChannel.recommended),
            ('featured', null),
            ('dynamic', HomeChannel.dynamic),
            ('home', HomeChannel.recommended),
          ]) {
            await tester.tap(find.byKey(ValueKey('$prefix-$section')));
            await tester.pump();
            await tester.pump();
            if (channel != null) {
              expect(tester.state(find.byType(FeedScreen)), same(feed));
              expect(
                tester.widget<FeedScreen>(find.byType(FeedScreen)).channel,
                channel,
              );
              expect(
                tester.getRect(find.byKey(ValueKey(channel))),
                tester.getRect(surface),
                reason: 'selected $section fills the pager without sliding',
              );
              final page = tester.state(find.byKey(ValueKey(channel)));
              expect(
                page,
                same(retainedPages.putIfAbsent(channel, () => page)),
              );
              expect(position().isScrollingNotifier.value, isFalse);
            } else {
              expect(surface, findsNothing);
            }
            expect(tester.takeException(), isNull);
          }
          // An interrupted inner-channel animation must also yield to a root tap.
          await tester.tap(find.byKey(const ValueKey('channel-popular')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(position().isScrollingNotifier.value, isTrue);
          await tester.tap(find.byKey(ValueKey('$prefix-dynamic')));
          await tester.pump();
          await tester.pump();
          expect(
            tester.getRect(find.byKey(const ValueKey(HomeChannel.dynamic))),
            tester.getRect(surface),
          );
          expect(position().isScrollingNotifier.value, isFalse);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
        platform: TargetPlatform.android,
      );
      _workspaceTestWidgets(
        'home channel highlights survive retained settings at $width in $mode',
        (tester) async {
          tester.view.physicalSize = Size(width, 850);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final auth = _AuthRepository();
          addTearDown(auth.dispose);
          final settings = _SettingsRepository()
            ..settings = const AppSettings.defaults().copyWith(
              navigationMode: mode,
            );
          final router = createBiliRouter(
            playerBuilder: (_, _, _) => const SizedBox(),
          );
          addTearDown(router.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(auth),
                settingsRepositoryProvider.overrideWithValue(settings),
                feedRepositoryProvider.overrideWithValue(_FeedRepository()),
                homeRepositoryProvider.overrideWithValue(_HomeRepository()),
              ],
              child: InputTestApp.router(routerConfig: router),
            ),
          );
          await tester.pumpAndSettle();
          final feed = tester.state(find.byType(FeedScreen));
          final colors = Theme.of(tester.element(find.byType(FeedScreen)))
              .colorScheme;
          Future<void> checkSkippedTab(String key) async {
            final skipped = find.byKey(ValueKey(key));
            await tester.pump();
            for (var frame = 0; frame < 12; frame++) {
              await tester.pump(const Duration(milliseconds: 16));
              final style = tester.widget<TextButton>(skipped).style!;
              expect(style.backgroundColor?.resolve({}), Colors.transparent);
              expect(
                style.foregroundColor?.resolve({}),
                colors.onSurfaceVariant,
              );
            }
          }

          void expectHighlight(HomeChannel selected) {
            expect(
              tester.widget<FeedScreen>(find.byType(FeedScreen)).channel,
              selected,
            );
            for (final channel in [
              HomeChannel.recommended,
              HomeChannel.popular,
              HomeChannel.bangumi,
            ]) {
              final button = find.byKey(ValueKey('channel-${channel.name}'));
              final color = channel == selected
                  ? colors.primary
                  : width >= 600
                  ? colors.onSurfaceVariant
                  : colors.onSurface;
              final icon = find.descendant(
                of: button,
                matching: find.byType(Icon),
              );
              if (width >= 600) {
                expect(icon, findsNothing);
                final style = tester.widget<TextButton>(button).style!;
                expect(
                  style.backgroundColor?.resolve({}),
                  channel == selected
                      ? colors.primaryContainer
                      : Colors.transparent,
                );
              } else {
                expect(
                  IconTheme.of(tester.element(icon)).color,
                  color,
                  reason: '${channel.name} icon with ${selected.name} selected',
                );
              }
              expect(
                DefaultTextStyle.of(
                  tester.element(
                    find.descendant(of: button, matching: find.byType(Text)),
                  ),
                ).style.color,
                color,
              );
            }
          }

          expectHighlight(HomeChannel.recommended);
          final prefix = width < 600 ? 'workspace-bottom' : 'workspace-nav';
          Future<void> openSettings() async {
            if (width < 600) {
              await tester.tap(find.byKey(ValueKey('$prefix-mine')));
              await tester.pumpAndSettle();
              await tester.tap(
                find.byKey(const ValueKey('account-open-settings')),
              );
            } else {
              await tester.tap(find.byKey(ValueKey('$prefix-settings')));
            }
            await tester.pumpAndSettle();
          }

          await openSettings();
          final settingsPager = tester.state(find.byType(SettingsScreen));
          final cache = find.byKey(const ValueKey('settings-category-cache'));
          await tester.ensureVisible(cache);
          await tester.pumpAndSettle();
          await tester.tap(cache);

          await tester.pumpAndSettle();
          await tester.tap(find.byKey(ValueKey('$prefix-home')));
          await tester.pumpAndSettle();
          for (final channel in [
            HomeChannel.popular,
            HomeChannel.bangumi,
            HomeChannel.recommended,
          ]) {
            final button = find.byKey(ValueKey('channel-${channel.name}'));
            await tester.ensureVisible(button);
            await tester.tap(button);
            if (width >= 600 && channel == HomeChannel.recommended) {
              await checkSkippedTab('channel-popular');
            }
            await tester.pumpAndSettle();
            expectHighlight(channel);
            expect(tester.state(find.byType(FeedScreen)), same(feed));
          }
          await openSettings();
          expect(
            tester.state(find.byType(SettingsScreen)),
            same(settingsPager),
          );
          for (final category in ['cache', 'appearance']) {
            final button = find.byKey(ValueKey('settings-category-$category'));
            if (button.evaluate().isEmpty) {
              await tester.tap(
                find.byWidgetPredicate(
                  (w) =>
                      w is BackButton ||
                      w.key == const ValueKey('workspace-back'),
                ),
              );
              await tester.pumpAndSettle();
            }
            await tester.ensureVisible(button);
            await tester.pumpAndSettle();
            await tester.tap(button);
            await tester.pumpAndSettle();
            expect(
              find.byKey(PageStorageKey('settings-$category')),
              findsOneWidget,
            );
            if (button.evaluate().isNotEmpty) {
              expect(
                tester
                    .widget<TextButton>(button)
                    .style
                    ?.foregroundColor
                    ?.resolve({}),
                colors.primary,
              );
            }
          }

          if (width >= 600) {
            await tester.tap(find.byKey(const ValueKey('workspace-nav-live')));
            await tester.pumpAndSettle();
            final sections = HomeChannel.live.sections;
            final last = find.byKey(
              ValueKey('workspace-live-section-${sections.last}'),
            );
            await tester.tap(last);
            await checkSkippedTab('workspace-live-section-${sections[1]}');
            await tester.pumpAndSettle();
            expect(
              tester
                  .widget<TextButton>(last)
                  .style
                  ?.backgroundColor
                  ?.resolve({}),
              colors.primaryContainer,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  _workspaceTestWidgets(
    'settings directory and detail share one workspace route',
    (tester) async {
      tester.view.physicalSize = const Size(375, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = createBiliRouter(
        initialLocation: '/settings',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final title = find.byKey(const ValueKey('settings-page-title'));
      expect(tester.widget<Text>(title).data, '设置');
      final cache = find.byKey(const ValueKey('settings-category-cache'));
      await tester.ensureVisible(cache);
      await tester.pumpAndSettle();
      await tester.tap(cache);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(title).data, '网络与缓存');
      final route = router.routeInformationProvider.value.uri;
      expect(route.queryParameters['section'], 'cache');
      expect(route.queryParameters['tab'], isNotEmpty);
      await tester.drag(
        find.byKey(const ValueKey('settings-detail-pages')),
        const Offset(-230, 0),
      );
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri, route);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(cache.hitTestable(), findsOneWidget);
      final directory = router.routeInformationProvider.value.uri;
      expect(directory.queryParameters['section'], isNull);
      expect(directory.queryParameters['tab'], route.queryParameters['tab']);

      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      expect(tester.takeException(), isNull);
    },
    platform: TargetPlatform.android,
  );

  _workspaceTestWidgets(
    'settings deep links and category changes show only their matching controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final router = createBiliRouter(
        initialLocation: '/settings?section=shortcuts',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(_SettingsRepository()),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final group = find.text('标签页与页面');
      await tester.ensureVisible(group);
      await tester.pumpAndSettle();
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(find.text('关闭当前标签页'), findsOneWidget);
      expect(find.text('抖音美好体'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('settings-category-appearance')),
      );
      await tester.pumpAndSettle();
      expect(find.text('抖音美好体'), findsOneWidget);
      expect(find.text('关闭当前标签页'), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey('settings-category-playback')),
      );
      await tester.pumpAndSettle();
      expect(find.text('自动播放'), findsOneWidget);
      expect(find.text('抖音美好体'), findsNothing);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  _workspaceTestWidgets(
    'user routes isolate and retain profiles until their tab closes',
    (tester) async {
      final profiles = _ProfileRepository();
      final auth = _AuthRepository();
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      addTearDown(auth.dispose);
      final router = createBiliRouter(
        initialLocation: '/user/42',
        playerBuilder: (_, _, _) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            videoAuthorRepositoryProvider.overrideWithValue(
              FollowRepositoryFake(),
            ),
            profileRepositoryProvider.overrideWithValue(profiles),
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('用户42'), findsOneWidget);
      final first = ProviderScope.containerOf(
        tester.element(find.byType(ProfileScreen)),
      );
      router.go('/user/99');
      await tester.pumpAndSettle();
      expect(find.text('用户99'), findsOneWidget);
      final second = ProviderScope.containerOf(
        tester.element(find.byType(ProfileScreen)),
      );
      expect(identical(first, second), isFalse);
      router.go('/user/42');
      await tester.pumpAndSettle();
      expect(find.text('用户42'), findsOneWidget);
      expect(profiles.loaded, ['42', '99']);
      final signals = profiles.signals['42']!;
      expect(signals.every((signal) => !signal.isCancelled), isTrue);
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(signals.every((signal) => signal.isCancelled), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets('invalid user deep links do not request a profile', (
    tester,
  ) async {
    final profiles = _ProfileRepository();
    final router = createBiliRouter(
      initialLocation: '/user/0',
      playerBuilder: (_, _, _) => const SizedBox(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          videoAuthorRepositoryProvider.overrideWithValue(
            FollowRepositoryFake(),
          ),
          profileRepositoryProvider.overrideWithValue(profiles),
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(_HomeRepository()),
        ],
        child: InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('用户地址无效'), findsOneWidget);
    expect(profiles.loaded, isEmpty);
  });

  for (final mode in WorkspaceNavigationMode.values) {
    _workspaceTestWidgets('profile live entry opens and reuses room in $mode', (
      tester,
    ) async {
      final profiles = _ProfileRepository(
        liveRoom: const ProfileLiveRoom(id: RoomId('1024'), isLive: true),
      );
      final auth = _AuthRepository();
      final settings = _SettingsRepository()
        ..settings = const AppSettings.defaults().copyWith(
          navigationMode: mode,
        );
      addTearDown(auth.dispose);
      final router = createBiliRouter(
        initialLocation: '/user/42',
        playerBuilder: (_, _, _) => const SizedBox(),
        livePlayerBuilder: (_, id, room) =>
            Text('直播播放器 ${(room?.id ?? id).value}'),
        liveComposerBuilder: (_, _, {required compact}) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            settingsRepositoryProvider.overrideWithValue(settings),
            videoAuthorRepositoryProvider.overrideWithValue(
              FollowRepositoryFake(),
            ),
            profileRepositoryProvider.overrideWithValue(profiles),
            liveRepositoryProvider.overrideWithValue(_ContentLiveRepository()),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('profile-live-room')));
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/live/1024');
      expect(find.text('直播播放器 1024'), findsOneWidget);
      final roomScope = ProviderScope.containerOf(
        tester.element(find.byType(LiveScreen)),
      );
      router.go('/user/42');
      await tester.pumpAndSettle();
      expect(profiles.loaded, ['42']);
      await tester.tap(find.byKey(const ValueKey('profile-live-room')));
      await tester.pumpAndSettle();
      expect(
        identical(
          roomScope,
          ProviderScope.containerOf(tester.element(find.byType(LiveScreen))),
        ),
        true,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  _workspaceTestWidgets(
    'workspace shortcuts work after focusing a real channel section',
    (tester) async {
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        playerBuilder: (_, detail, part) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
      await tester.pumpAndSettle();
      final bangumi = find.byKey(const ValueKey('channel-bangumi'));
      await tester.ensureVisible(bangumi);
      await tester.tap(bangumi);
      await tester.pumpAndSettle();
      final timetable = find.byKey(const ValueKey('home-section-时间表'));
      await tester.tap(timetable);
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(
          find.descendant(of: timetable, matching: find.text('时间表')),
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['tab'],
        'tab-2',
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['tab'],
        'home',
      );
    },
  );

  _workspaceTestWidgets(
    'selected video part survives switching to another tab',
    (tester) async {
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        initialLocation: '/video/BV1abc123456',
        playerBuilder: (_, detail, part) => Text('正在播放 ${part.cid}'),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('第二集'));
      await tester.tap(find.text('第二集'));
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.queryParameters['cid'],
        '2',
      );
      expect(find.text('正在播放 2'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
      await tester.pumpAndSettle();
      expect(find.text('正在播放 2'), findsNothing);
      expect(find.text('正在播放 2', skipOffstage: false), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('正在播放 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _workspaceTestWidgets('browse tabs isolate their selected feed channel', (
    tester,
  ) async {
    final settings = _SettingsRepository(
      navigationMode: WorkspaceNavigationMode.multipleTabs,
    );
    final router = createBiliRouter(
      playerBuilder: (_, detail, part) => const SizedBox(),
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(settings),
          feedRepositoryProvider.overrideWithValue(_FeedRepository()),
          homeRepositoryProvider.overrideWithValue(_HomeRepository()),
        ],
        child: InputTestApp.router(
          builder: AppNoticeHost.builder,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final homeElement = tester.element(find.byType(FeedScreen));
    final homeScope = ProviderScope.containerOf(homeElement);
    await tester.tap(find.byKey(const ValueKey('new-workspace-tab')));
    await tester.pumpAndSettle();
    final browseScope = ProviderScope.containerOf(
      tester.element(find.byType(FeedScreen)),
    );
    expect(identical(homeScope, browseScope), isFalse);
    await tester.tap(find.byKey(const ValueKey('channel-popular')));
    await tester.pumpAndSettle();
    expect(
      browseScope.read(feedControllerProvider).channel,
      HomeChannel.popular,
    );
    expect(
      homeScope.read(feedControllerProvider).channel,
      HomeChannel.recommended,
    );
    await tester.tap(find.byKey(const ValueKey('workspace-tab-home')));
    await tester.pumpAndSettle();
    expect(
      homeScope.read(feedControllerProvider).channel,
      HomeChannel.recommended,
    );
  });

  _workspaceTestWidgets(
    'changing the playback tab limit blocks new videos without closing existing ones',
    (tester) async {
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        initialLocation: '/video/BV1abc123456',
        playerBuilder: (_, detail, part) => Text(detail.summary.id.value),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.state(find.byType(VideoScreen));
      final controller = ProviderScope.containerOf(
        tester.element(find.byType(VideoScreen)),
        listen: false,
      ).read(settingsControllerProvider.notifier);
      await controller.setPlaybackTabLimit(1);
      await tester.pumpAndSettle();
      router.go('/video/BV2abc123456');
      await tester.pumpAndSettle();
      expect(find.textContaining('最多打开 1 个播放标签页'), findsOneWidget);
      expect(tester.state(find.byType(VideoScreen)), same(first));
      expect(
        router.routeInformationProvider.value.uri.path,
        '/video/BV1abc123456',
      );
      await controller.setPlaybackTabLimit(0);
      await tester.pumpAndSettle();
      router.go('/video/BV2abc123456');
      await tester.pumpAndSettle();
      expect(
        router.routeInformationProvider.value.uri.path,
        '/video/BV2abc123456',
      );
      await controller.setPlaybackTabLimit(1);
      await tester.pumpAndSettle();
      expect(find.byType(VideoScreen, skipOffstage: false), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(tester.state(find.byType(VideoScreen)), same(first));
    },
  );

  _workspaceTestWidgets(
    'at capacity new navigation preserves all existing tabs',
    (tester) async {
      final search = _SearchRepository();
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        playerBuilder: (_, detail, part) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            searchRepositoryProvider.overrideWithValue(search),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var index = 0; index < 15; index++) {
        router.go('/search?q=query$index');
        await tester.pumpAndSettle();
      }
      final previousSignal = search.cancellations.last;
      await tester.enterText(
        find.byKey(const ValueKey('workspace-search')),
        'old draft',
      );
      router.go('/search?q=replacement');
      await tester.pumpAndSettle();
      expect(previousSignal.isCancelled, isFalse);
      expect(
        find.byKey(const ValueKey('workspace-tab-tab-15')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('workspace-tab-tab-16')), findsNothing);
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'query14',
      );
      final field = tester.widget<TextField>(
        find.byKey(const ValueKey('workspace-search')),
      );
      expect(field.controller?.text, 'old draft');
      expect(search.cancellations.last.isCancelled, isFalse);
    },
  );

  _workspaceTestWidgets(
    'deep links isolate cached search queries and close cancels their controller',
    (tester) async {
      final search = _SearchRepository();
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        initialLocation: '/search?q=cat',
        playerBuilder: (_, detail, part) => const SizedBox(),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            searchRepositoryProvider.overrideWithValue(search),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(search.queries, ['cat']);
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'cat',
      );
      router.go('/search?q=dog');
      await tester.pumpAndSettle();
      expect(search.queries, ['cat', 'dog']);
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'dog',
      );
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'cat',
      );
      expect(search.queries, ['cat', 'dog']);
      expect(
        search.cancellations.every((signal) => !signal.isCancelled),
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('close-workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(search.cancellations.first.isCancelled, isTrue);
      expect(search.cancellations.last.isCancelled, isFalse);
      router.go('/search?q=dog');
      await tester.pumpAndSettle();
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'dog',
      );
      expect(find.byKey(const ValueKey('workspace-tab-tab-3')), findsNothing);
      expect(search.cancellations[1].isCancelled, isFalse);
      expect(search.queries, ['cat', 'dog']);
    },
  );

  _workspaceTestWidgets(
    'account transition discards all cached tab scopes and reloads their queries',
    (tester) async {
      final search = _SearchRepository();
      final auth = _AuthRepository();
      final settings = _SettingsRepository(
        navigationMode: WorkspaceNavigationMode.multipleTabs,
      );
      final router = createBiliRouter(
        initialLocation: '/search?q=cat',
        accountBuilder: (_) => const Text('account'),
        playerBuilder: (_, detail, part) => const SizedBox(),
      );
      addTearDown(router.dispose);
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settings),
            feedRepositoryProvider.overrideWithValue(_FeedRepository()),
            homeRepositoryProvider.overrideWithValue(_HomeRepository()),
            searchRepositoryProvider.overrideWithValue(search),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      router.go('/search?q=dog');
      await tester.pumpAndSettle();
      final oldSignals = search.cancellations.toList();
      auth.setState(
        const AuthState(status: AuthStatus.signedIn, userName: 'tester'),
      );
      await tester.pumpAndSettle();
      expect(oldSignals.every((signal) => signal.isCancelled), isTrue);
      expect(search.queries.where((query) => query == 'cat').length, 2);
      expect(search.queries.where((query) => query == 'dog').length, 2);
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'dog',
      );
      await tester.tap(find.byKey(const ValueKey('workspace-tab-tab-1')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'cat',
      );
      expect(search.queries.length, 4);
    },
  );
}

final class _UnusedPlaybackRepository extends Fake
    implements PlaybackRepository {}

final class _UnusedProgressRepository extends Fake
    implements PlaybackProgressStore {}

final class _HistoryRepository implements LibraryRepository {
  @override
  String get accountScope => 'user:1';
  @override
  Future<WatchHistoryPage> loadHistory({
    HistoryCategory category = HistoryCategory.all,
    String keyword = '',
    String? cursor,
    required RequestCancellation cancellation,
  }) async => const WatchHistoryPage([], hasMore: false);
}

final class _AppIcons implements AppIconService {
  @override
  AppIconSurface get surface => AppIconSurface.dock;
  @override
  Future<AppIconPreference> restore(AppIconPreference saved) async => saved;
  @override
  Future<void> apply(AppIconPreference icon) async {}
}

final class _SettingsRepository implements SettingsRepository {
  _SettingsRepository({
    WorkspaceNavigationMode navigationMode = WorkspaceNavigationMode.dualTabs,
  }) : settings = AppSettings.defaults(navigationMode: navigationMode);

  AppSettings settings;
  @override
  Future<AppSettings> load() async => settings;
  @override
  Future<void> save(AppSettings value) async {
    settings = value;
  }
}

final class _PendingSettingsRepository implements SettingsRepository {
  final loaded = Completer<AppSettings>();
  @override
  Future<AppSettings> load() => loaded.future;
  @override
  Future<void> save(AppSettings value) async {}
}

void _workspaceTestWidgets(
  String description,
  WidgetTesterCallback callback, {
  TargetPlatform platform = TargetPlatform.windows,
}) => testWidgets(
  description,
  callback,
  variant: TargetPlatformVariant.only(platform),
);

VideoDetail _videoWithTitle(VideoId id, String title) => VideoDetail(
  summary: VideoSummary(
    id: id,
    title: title,
    coverUrl: '',
    author: '测试 UP',
    duration: const Duration(minutes: 2),
  ),
  description: '',
  parts: const [
    VideoPart(cid: '1', page: 1, title: '第一集', duration: Duration(minutes: 1)),
    VideoPart(cid: '2', page: 2, title: '第二集', duration: Duration(minutes: 1)),
  ],
);

final class _CompletedDownload extends Fake implements DownloadRepository {
  _CompletedDownload(DownloadItem item)
    : current = DownloadQueueState(
        initialized: true,
        tasks: [
          DownloadTask(
            id: 'local',
            scope: 'guest',
            item: item,
            selection: const DownloadSelection(),
            status: DownloadStatus.completed,
            directory: '',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
        ],
      );
  @override
  final DownloadQueueState current;
  @override
  Stream<DownloadQueueState> get changes => const Stream.empty();
  @override
  Future<void> initialize() async {}
}

final class _VideoRepository implements VideoRepository {
  _VideoRepository({this.authorId});
  final UserId? authorId;
  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async => VideoDetail(
    summary: VideoSummary(
      id: id,
      title: '多分 P 视频',
      coverUrl: '',
      author: '测试 UP',
      authorId: authorId,
      duration: const Duration(minutes: 2),
    ),
    description: '',
    parts: const [
      VideoPart(
        cid: '1',
        page: 1,
        title: '第一集',
        duration: Duration(minutes: 1),
      ),
      VideoPart(
        cid: '2',
        page: 2,
        title: '第二集',
        duration: Duration(minutes: 1),
      ),
    ],
  );
}

final class _TagTestPlayer extends StatefulWidget {
  const _TagTestPlayer({required this.part, required this.onCreate});
  final VideoPart part;
  final VoidCallback onCreate;
  @override
  State<_TagTestPlayer> createState() => _TagTestPlayerState();
}

final class _TagTestPlayerState extends State<_TagTestPlayer> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  Widget build(BuildContext context) => Text('播放 ${widget.part.title}');
}

final class _SearchRepository implements SearchRepository {
  _SearchRepository({this.countsByQuery = const {}, this.items = const []});
  final Map<String, Map<SearchCategory, int>> countsByQuery;
  final List<SearchEntry> items;
  final queries = <String>[];
  final cancellations = <RequestCancellation>[];
  final calls =
      <
        ({
          String query,
          int page,
          SearchCategory category,
          SearchOrder order,
          SearchDuration duration,
          SearchUserType userType,
        })
      >[];
  @override
  Future<SearchPage> search({
    required String query,
    required int page,
    required SearchCategory category,
    required SearchOrder order,
    required SearchDuration duration,
    required SearchUserType userType,
    SearchVideoZone videoZone = SearchVideoZone.any,
    SearchArticleZone articleZone = SearchArticleZone.any,
    SearchPublicationRange? publicationRange,
    required RequestCancellation cancellation,
  }) async {
    queries.add(query);
    cancellations.add(cancellation);
    calls.add((
      query: query,
      page: page,
      category: category,
      order: order,
      duration: duration,
      userType: userType,
    ));
    return SearchPage(
      items: items,
      hasMore: false,
      counts: countsByQuery[query] ?? const {},
    );
  }
}

final class _FeedRepository implements FeedRepository {
  @override
  Future<List<VideoCategory>> loadCategories({
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  }) async => const PageResult(items: [], hasMore: false);
  @override
  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  }) async => const PageResult(items: [], hasMore: false);
}

final class _FeaturedWindowFeed extends _FeedRepository
    implements FeaturedFeedRepository {
  _FeaturedWindowFeed(this.items);

  final List<VideoSummary> items;
  final refreshes = <bool>[];

  @override
  Future<PageResult<VideoSummary>> loadFeatured({
    required FeaturedSource source,
    required int batch,
    required bool refresh,
    FeaturedSeed? seed,
    required RequestCancellation cancellation,
  }) async {
    refreshes.add(refresh);
    return PageResult(items: items, hasMore: false);
  }
}

final class _WindowPlaybackEngine extends CardFakeEngine {
  _WindowPlaybackEngine(this.onPlay);

  final VoidCallback onPlay;

  @override
  Future<void> play() async {
    publish(
      snapshot.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
    );
    onPlay();
  }

  @override
  Future<void> pause() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
  );
}

final class _WindowPlaybackRepository extends Fake
    implements PlaybackRepository {
  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => cardPreviewMedia();

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async => [];

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => [];
}

final class _WindowPlaybackProgress extends Fake
    implements PlaybackProgressStore {
  @override
  Future<Duration?> read(String scope, VideoId video, String cid) async => null;

  @override
  Future<void> write(
    String scope,
    VideoSummary video,
    VideoPart part,
    Duration position,
    Duration duration, {
    String? episodeId,
  }) async {}
}

final class _AuthRepository implements AuthRepository {
  final _changes = StreamController<AuthState>.broadcast(sync: true);
  AuthState _current = const AuthState();
  void setState(AuthState state) {
    _current = state;
    _changes.add(state);
  }

  @override
  AuthState get current => _current;
  @override
  Stream<AuthState> get changes => _changes.stream;
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  Future<void> signOut() async => setState(const AuthState());
  @override
  void cancelSignIn() {}
  Future<void> dispose() => _changes.close();
}

final class _HomeRepository implements HomeRepository {
  _HomeRepository({this.entries = const []});
  final List<HomeEntry> entries;
  @override
  String get accountScope => 'guest';
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async => HomePage(query.section == '全部分区' ? [] : entries, hasMore: false);
}

final class _ProfileRepository implements ProfileRepository {
  _ProfileRepository({this.liveRoom, this.withFolders = false});
  final ProfileLiveRoom? liveRoom;
  final bool withFolders;
  @override
  Future<ProfileLiveRoom?> loadLiveRoom(
    UserId id, {
    required RequestCancellation cancellation,
  }) async {
    signals.putIfAbsent(id.value, () => []).add(cancellation);
    return liveRoom;
  }

  final loaded = <String>[];
  final signals = <String, List<RequestCancellation>>{};
  @override
  String get accountScope => 'guest';
  @override
  int get sessionEpoch => 0;
  @override
  Future<UserProfile> loadProfile(
    UserId id, {
    required RequestCancellation cancellation,
  }) async {
    loaded.add(id.value);
    signals.putIfAbsent(id.value, () => []).add(cancellation);
    return UserProfile(id: id, name: '用户${id.value}');
  }

  @override
  Future<ProfilePage> loadEntries(
    UserId id,
    ProfileSection section, {
    required int page,
    String? cursor,
    String order = 'pubdate',
    String keyword = '',
    String? folderId,
    ProfileCollectionId? collection,
    required RequestCancellation cancellation,
  }) async {
    signals.putIfAbsent(id.value, () => []).add(cancellation);
    if (withFolders && section == ProfileSection.folders && folderId == null) {
      return const ProfilePage(
        items: [
          ProfileEntry(
            id: '12',
            kind: ProfileEntryKind.folder,
            title: '返回测试收藏夹',
          ),
        ],
        hasMore: false,
      );
    }
    return const ProfilePage(items: [], hasMore: false);
  }
}

final class _ContentPgcRepository implements PgcRepository {
  _ContentPgcRepository({this.course = false});
  final bool course;
  int reads = 0;
  @override
  String get accountScope => 'guest';
  @override
  int get sessionEpoch => 0;
  @override
  Future<PgcSeason> detail({
    PgcSeasonId? seasonId,
    PgcEpisodeId? episodeId,
    bool refresh = false,
    required RequestCancellation cancellation,
  }) async {
    reads++;
    return PgcSeason(
      course: course,
      id: seasonId ?? const PgcSeasonId('28747'),
      title: '作品样本',
      relatedSeasons: const [
        PgcSeasonSummary(id: PgcSeasonId('99999'), title: '系列作品样本'),
      ],
      episodes: const [
        PgcEpisode(
          id: PgcEpisodeId('123'),
          title: '1',
          bvid: 'BV1234567890',
          cid: '1',
        ),
      ],
    );
  }
}

final class _ContentLiveRepository implements LiveRepository {
  @override
  String get accountScope => 'guest';
  @override
  int get sessionEpoch => 0;
  @override
  Future<LiveRoom> loadRoom(
    RoomId id, {
    required RequestCancellation cancellation,
  }) async => LiveRoom(id: id, title: '房间样本', anchorName: '主播', isLive: true);
  @override
  Future<List<LiveChatMessage>> loadChatHistory(
    RoomId id, {
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<List<LiveSuperChatMessage>> loadSuperChats(
    RoomId id, {
    required RequestCancellation cancellation,
  }) async => [];
  @override
  Future<LivePlayInfo> loadPlayInfo(
    RoomId id, {
    int quality = 10000,
    required RequestCancellation cancellation,
  }) async => LivePlayInfo(roomId: id, isLive: true, streams: const []);
}
