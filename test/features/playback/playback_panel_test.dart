import '../../support/material_tooltip_finder.dart';

import '../../support/fake_video_output.dart';

import 'package:bilisail/features/playback/application/player_device_status.dart';
import 'package:bilisail/features/playback/application/player_screenshot.dart';

import '../../support/casting_fakes.dart';

import 'package:bilisail/features/playback/application/casting_controller.dart';
import 'package:bilisail/features/playback/domain/casting.dart';

import '../../support/input_test_app.dart';
import '../../support/detached_window_fake.dart';

import 'package:bilisail/app/platform_defaults.dart';
import 'package:bilisail/domain/playback_network.dart';
import 'package:bilisail/app/workspace_playback_window.dart';
import 'package:bilisail/core/platform/detached_playback_window.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/core/presentation/television_playback_scope.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/core/presentation/input_scope.dart';
import 'package:bilisail/core/presentation/android_system_ui.dart';
import 'package:bilisail/core/input/input_stroke.dart';
import 'package:bilisail/core/input/shortcut_dispatcher.dart';

import 'dart:async';

import 'package:bilisail/domain/content_link.dart';
import 'package:bilisail/shared/ui/content_link_scope.dart';

import 'dart:io';

import 'package:bilisail/features/playback/presentation/live_stream_picker.dart';

import 'dart:ui'
    show PointerDeviceKind, Tristate, ImageByteFormat, SemanticsAction;

import 'package:bili_danmaku/bili_danmaku.dart';
import 'package:bilisail/features/playback/application/listening_sleep_timer.dart';
import 'package:bilisail/app/router.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/danmaku_composer_draft.dart';
import 'package:bilisail/shared/ui/featured_navigation_scope.dart';
import 'package:bilisail/shared/ui/featured_paging_scope.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/video/presentation/featured_video_overlay.dart';
import 'package:bilisail/features/video/application/video_actions_controller.dart';
import 'package:bilisail/features/video/presentation/video_danmaku_composer.dart';
import 'package:bilisail/features/video/presentation/video_actions_bar.dart';

import '../video/video_actions_bar_test.dart'
    show FakeActions, FakeAuth, testDetail, testPart;

import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:bilisail/shared/ui/playback_navigation.dart';
import 'package:bilisail/shared/ui/playback_info_tabs.dart';
import 'package:bilisail/shared/ui/playback_sidebar_toggle.dart';
import 'package:bilisail/features/playback/application/playback_viewers_controller.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/application/danmaku_interaction_controller.dart';
import 'package:bilisail/features/playback/domain/danmaku_interaction.dart';
import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/playback/domain/high_energy_trend.dart';
import 'package:bilisail/features/playback/domain/sponsor_repository.dart';
import 'package:bilisail/features/playback/domain/content_playback.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/playback/presentation/player_seek_controls.dart';
import 'package:bilisail/features/playback/presentation/player_picture_controls.dart';
import 'package:bilisail/features/playback/presentation/playback_timeline_bar.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/douyin_sans_test_font.dart';

part 'television_playback_cases.dart';
part 'danmaku_interaction_cases.dart';

final _composerScopeProvider = Provider<String>((ref) => 'root');

void main() {
  _danmakuInteractionCases();
  testWidgets(
    'mobile handover offers a voluntary downgrade only for the current network',
    (tester) async {
      final network = ValueNotifier(PlaybackNetwork.wifi);
      final engine = _FakeEngine();
      final settings = AppSettings(preferredMobileQuality: 64);
      final session = _session(engine, playbackNetwork: network)
        ..configureSettings(settings);
      addTearDown(network.dispose);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(desktop: false), settings),
      );
      await _pumpFrames(tester);
      final opens = engine.opens;
      network.value = PlaybackNetwork.offline;
      network.value = PlaybackNetwork.mobile;
      await _pumpFrames(tester);
      expect(engine.opens, opens);
      expect(find.textContaining('已切换到移动数据'), findsOneWidget);
      network.value = PlaybackNetwork.wifi;
      await tester.tap(find.text('切到720P'));
      await _pumpFrames(tester);
      expect(engine.opens, opens);
      network.value = PlaybackNetwork.mobile;
      await _pumpFrames(tester);
      await tester.tap(find.text('切到720P'));
      await _pumpFrames(tester);
      expect(session.requestedQuality, 64);
      expect(engine.opens, opens + 1);
    },
  );
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'mobile mini player browses, restores and closes in ${mode.name}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.display.size = tester.view.physicalSize;
        addTearDown(tester.view.display.resetSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        void expectStatusBar(Brightness brightness) {
          if (defaultTargetPlatform != TargetPlatform.iOS) return;
          final style = tester.binding.renderViews.single.debugLayer!
              .find<SystemUiOverlayStyle>(const Offset(195, 0));
          expect(style?.statusBarBrightness, brightness);
        }

        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        final settings = AppSettings.defaults(navigationMode: mode)
            .copyWith(autoMiniPlayerOnBack: true);
        addTearDown(session.close);
        final path = '/video/${_detail.summary.id.value}';
        final router = createBiliRouter(
          initialLocation: path,
          playerBuilder: (_, detail, part) => PlaybackPanel(
            detail: detail,
            part: part,
            settings: settings,
            onToggleComments: () {},
            window: window,
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = settings,
              ),
              videoDetailProvider(_detail.summary.id)
                  .overrideWith((_) => _detail),
              relatedVideosProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
              videoTagsProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
            ],
            child: InputTestApp.router(
              builder: AppNoticeHost.builder,
              routerConfig: router,
            ),
          ),
        );
        await _pumpFrames(tester);
        await session.seek(const Duration(seconds: 27));
        await session.play();
        await _pumpFrames(tester);
        final opens = engine.opens;
        final mini = find.byKey(const ValueKey('mobile-mini-player'));
        expectStatusBar(Brightness.dark);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('收起视频信息'));
        await _pumpFrames(tester);
        expect(find.byType(PlaybackInfoTabs), findsNothing);
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(find.byType(PlaybackInfoTabs), findsOneWidget);
        expect(mini, findsNothing);
        expect(router.routeInformationProvider.value.uri.path, path);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        expect(engine.opens, opens);

        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(mini, findsOneWidget);
        expect(router.routeInformationProvider.value.uri.path, '/');
        expectStatusBar(Brightness.light);
        expect(engine.maxSurfaces, 1);
        expect(engine.activeSurfaces, 1);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        expect(tester.getBottomRight(mini).dy, lessThanOrEqualTo(844 - 52));
        await tester.tap(findMaterialTooltip('暂停'));
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        await tester.tap(findMaterialTooltip('还原播放页'));
        await _pumpFrames(tester);
        expect(mini, findsNothing);
        expect(router.routeInformationProvider.value.uri.path, path);
        expectStatusBar(Brightness.dark);
        expect(engine.currentSnapshot.position, const Duration(seconds: 27));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.opens, opens);
        final navigation = PlaybackNavigation.maybeOf(
          tester.element(find.byType(PlaybackPanel)),
        );
        expect(navigation!.mobile!.coordinator.onBack!(), isFalse);
        if (mode == WorkspaceNavigationMode.singlePage) {
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isTrue);
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('打开应用内小窗'));
          // First the fullscreen route releases its surface and orientation.
          await _pumpFrames(tester);
        } else {
          window.onMiniPlayerRequested!();
        }
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(mini, findsOneWidget);
        expectStatusBar(Brightness.light);
        await tester.tap(findMaterialTooltip('播放'));
        await _pumpFrames(tester);
        await tester.tap(findMaterialTooltip('关闭小窗'));
        await _pumpFrames(tester);
        expect(mini, findsNothing);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(router.routeInformationProvider.value.uri.path, '/');
        expect(engine.maxSurfaces, 1);
        expect(engine.opens, opens);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'mobile controls save from compact menu or side and lock fullscreen gestures',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: false, phoneRotation: false);
      addTearDown(session.close);
      final saved = <Uint8List>[];
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          screenshot: PlayerScreenshot((bytes) async {
            saved.add(bytes);
          }),
          width: 390,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final lock = findMaterialTooltip('锁定播放控件');
      final unlock = findMaterialTooltip('解锁播放控件');
      final camera = findMaterialTooltip('截取当前画面');
      final title = find.byKey(const ValueKey('player-mobile-title'));
      expect(title, findsNothing);
      expect(lock, findsNothing);
      expect(camera, findsNothing);
      await tester.tap(findMaterialTooltip('更多播放选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('截取当前画面'));
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await _showControls(tester);
      expect(window.fullScreen, isTrue);
      expect(title, findsOneWidget);
      expect(tester.getCenter(lock).dy, tester.getCenter(camera).dy);
      expect(tester.getCenter(lock).dx, lessThan(tester.getCenter(camera).dx));
      engine.frameReady.value = false;
      await tester.pump();
      expect(camera, findsNothing);
      engine.frameReady.value = true;
      await tester.pump();
      await tester.tap(camera);
      await _pumpFrames(tester);
      expect(saved, hasLength(2));
      final before = (
        engine.pauses,
        engine.seeks,
        engine.currentSnapshot.rate,
        engine.currentSnapshot.volume,
      );
      await tester.tap(lock);
      await tester.pump(const Duration(milliseconds: 250));
      expect(camera, findsNothing);
      expect(unlock, findsOneWidget);
      const middle = Offset(400, 300);
      await tester.tapAt(middle);
      await tester.pump();
      expect(unlock.hitTestable(), findsNothing);
      await tester.pump(const Duration(milliseconds: 216));
      expect(unlock, findsNothing);
      await tester.dragFrom(middle, const Offset(240, 0));
      await tester.dragFrom(const Offset(620, 300), const Offset(0, -150));
      await tester.longPressAt(middle);
      await tester.pump();
      expect(unlock, findsNothing);
      await tester.tapAt(middle);
      await tester.pump(const Duration(milliseconds: 80));
      expect(unlock.hitTestable(), findsOneWidget);
      await tester.tapAt(middle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 216));
      expect(unlock, findsNothing);
      expect((
        engine.pauses,
        engine.seeks,
        engine.currentSnapshot.rate,
        engine.currentSnapshot.volume,
      ), before);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      expect(lock, findsOneWidget);
      await tester.tap(lock);
      await _pumpFrames(tester);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(260, 600);
      await _pumpFrames(tester);
      expect(unlock.hitTestable(), findsOneWidget);
      expect(window.fullScreen, isTrue);
      tester.view.physicalSize = const Size(390, 844);
      await _pumpFrames(tester);
      await tester.tap(unlock);
      await _pumpFrames(tester);
      expect(camera, findsOneWidget);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final mode in PlayerControlsMode.values) {
    testWidgets(
      'mobile lock follows ${mode.name} visibility without toggling playback',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(accessibleNavigation: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        final window = _FakeWindowService(desktop: false, phoneRotation: false);
        await tester.pumpWidget(
          _app(session, window, AppSettings(playerControlsMode: mode)),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        final lock = findMaterialTooltip('锁定播放控件');
        final unlock = findMaterialTooltip('解锁播放控件');
        final controls = find.byKey(const ValueKey('player-controls'));
        final playing = engine.currentSnapshot.desiredPlaying;
        final pauses = engine.pauses;
        await tester.tap(lock);
        await tester.pump();
        expect(unlock.hitTestable(), findsOneWidget);
        const middle = Offset(400, 300);
        final dynamicMode = mode == PlayerControlsMode.dynamic;
        final delay = Duration(milliseconds: dynamicMode ? 2500 : 5000);
        await tester.pump(delay - const Duration(milliseconds: 100));
        expect(unlock.hitTestable(), findsOneWidget);
        if (dynamicMode) {
          // A second tap renews the timeout, even with accessible navigation.
          await tester.tapAt(middle);
          await tester.pump(const Duration(milliseconds: 200));
          expect(unlock.hitTestable(), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 2300));
        } else {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(unlock.hitTestable(), findsNothing);
        await tester.pump(const Duration(milliseconds: 216));
        expect(unlock, findsNothing);
        final action = find.semantics.byLabel('解锁播放控件');
        expect(action, findsOne);
        expect(controls, findsNothing);
        await tester.tapAt(middle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 216));
        expect(unlock.hitTestable(), findsOneWidget);
        expect(controls, findsNothing);
        expect(engine.currentSnapshot.desiredPlaying, playing);
        expect(engine.pauses, pauses);
        tester.semantics.performAction(
          action,
          SemanticsAction.didGainAccessibilityFocus,
        );
        await tester.pump(delay);
        expect(unlock.hitTestable(), findsOneWidget);
        tester.semantics.performAction(
          action,
          SemanticsAction.didLoseAccessibilityFocus,
        );
        await tester.pump(delay);
        await tester.pump(const Duration(milliseconds: 216));
        expect(unlock, findsNothing);
        tester.semantics.tap(action);
        await _pumpFrames(tester);
        expect(lock, findsOneWidget);
        expect(controls, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'mobile header aligns device status and tools with their row after rotation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      final window = _FakeWindowService(desktop: false, phoneRotation: false);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerClockProvider.overrideWithValue(
              () => DateTime(2026, 1, 1, 19, 42),
            ),
            playerBatteryReaderProvider.overrideWithValue(
              () async => (percent: 68, charging: false),
            ),
          ],
          child: _app(
            session,
            window,
            const AppSettings.defaults(),
            showNavigationInPlayer: true,
            onBack: () {},
            onHome: () {},
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);

      for (final size in [const Size(784, 376), const Size(390, 844)]) {
        tester.view.physicalSize = size;
        await _pumpFrames(tester);
        final navigation = tester
            .getCenter(find.byIcon(Icons.arrow_back_rounded))
            .dy;
        final title = tester
            .getCenter(find.byKey(const ValueKey('player-mobile-title')))
            .dy;
        final tool = size.width > size.height ? Icons.tune : Icons.more_horiz;
        expect(tester.getCenter(find.byIcon(tool)).dy, navigation);
        expect(tester.getCenter(find.byIcon(Icons.battery_5_bar)).dy, title);
        expect(tester.getCenter(find.text('68%')).dy, title);
        expect(tester.getCenter(find.text('19:42')).dy, title);
        expect(
          title,
          size.width > size.height ? equals(navigation) : lessThan(navigation),
        );
      }
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'mobile title keeps its scrolling position through the fullscreen fade',
    (tester) async {
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      final window = _FakeWindowService(desktop: false, phoneRotation: false);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerBatteryReaderProvider.overrideWithValue(
              () async => (percent: 68, charging: false),
            ),
          ],
          child: _app(session, window, const AppSettings.defaults()),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      session.contentTitle = '正在滚动的视频标题' * 15;
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      final title = find.byKey(const ValueKey('player-mobile-title'));
      final start = tester.getTopLeft(title).dx;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 500));
      final scrolled = tester.getTopLeft(title).dx;
      expect(scrolled, lessThan(start));
      expect(find.text('68%'), findsOneWidget);

      await tester.tapAt(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 350));
      final fading = tester.getTopLeft(title).dx;
      expect(fading, lessThanOrEqualTo(scrolled));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(title).dx, fading);
      expect(find.text('68%'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 116));
      expect(title, findsNothing);
      expect(find.text('68%'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'mobile controls yield to featured paging and restore the clean overlay after fullscreen',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      final window = _FakeWindowService(desktop: false, phoneRotation: false);
      var pages = 0;
      await tester.pumpWidget(
        GestureDetector(
          onVerticalDragStart: (_) => pages++,
          child: _app(
            session,
            window,
            const AppSettings.defaults(),
            width: 390,
            playerHeight: 530,
            featured: true,
            screenshot: PlayerScreenshot((_) async {}),
          ),
        ),
      );
      await _pumpFrames(tester);
      // Featured players retain their toolbar offstage during the fade.
      if (findMaterialTooltip('隐藏视频信息和互动按钮').hitTestable().evaluate().isEmpty) {
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
      }
      final title = find.byKey(const ValueKey('player-mobile-title'));
      final camera = findMaterialTooltip('截取当前画面');
      final lock = findMaterialTooltip('锁定播放控件');
      expect(title, findsNothing);
      expect(camera, findsNothing);
      expect(lock, findsNothing);
      final volume = engine.currentSnapshot.volume;
      await tester.dragFrom(
        tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        ),
        const Offset(0, -130),
      );
      expect(pages, 1);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, volume);
      expect(window.fullScreen, isFalse);
      await tester.tap(findMaterialTooltip('隐藏视频信息和互动按钮'));
      await _pumpFrames(tester);
      expect(title, findsOneWidget);
      expect(camera, findsOneWidget);
      expect(lock, findsNothing);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(lock, findsOneWidget);
      expect(camera, findsOneWidget);
      await tester.tap(findMaterialTooltip('显示视频信息和互动按钮'));
      await _pumpFrames(tester);
      expect(find.byType(FeaturedVideoOverlay), findsOneWidget);
      expect(camera, findsNothing);
      expect(title, findsNothing);
      await tester.tap(findMaterialTooltip('更多播放选项'));
      await tester.pumpAndSettle();
      expect(find.text('截取当前画面'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _showControls(tester);
      await tester.tap(lock);
      await _pumpFrames(tester);
      expect(find.byType(FeaturedVideoOverlay), findsNothing);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      expect(find.byType(FeaturedVideoOverlay), findsOneWidget);
      await tester.tap(findMaterialTooltip('隐藏视频信息和互动按钮'));
      await _pumpFrames(tester);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(find.byType(FeaturedVideoOverlay), findsNothing);
      expect(camera, findsOneWidget);
      expect(title, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  group('TV player', _televisionPlaybackCases);
  for (final (cloud, mode) in [
    (false, PlaybackMode.continuous),
    (true, PlaybackMode.continuous),
    (true, PlaybackMode.pause),
  ]) {
    testWidgets(
      'cast handoff keeps BiliSail playback mode and selection across fullscreen (cloud=$cloud, mode=$mode)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 820);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        final media = FakeCastMedia();
        final devices = FakeCastDevices()
          ..found = [castDevice('a', bilibili: cloud)];
        final settings = AppSettings(
          autoPlay: true,
          playbackMode: mode,
          continuousPlayback: true,
        );
        final detail = VideoDetail(
          summary: _detail.summary,
          description: '',
          parts: const [
            _part,
            VideoPart(
              cid: '456',
              page: 2,
              title: '第二集',
              duration: Duration(minutes: 3),
            ),
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              castMediaRepositoryProvider.overrideWithValue(media),
              castDeviceRepositoryFactoryProvider.overrideWithValue(
                () => devices,
              ),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = settings,
              ),
              videoDetailProvider(detail.summary.id)
                  .overrideWith((_) => detail),
              relatedVideosProvider(detail.summary.id)
                  .overrideWith((_) => const []),
              videoTagsProvider(detail.summary.id)
                  .overrideWith((_) => const []),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: detail.summary.id,
                  playerBuilder: (_, video, part) => PlaybackPanel(
                    detail: video,
                    part: part,
                    settings: settings,
                    onToggleComments: () {},
                    window: window,
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('投屏'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('客厅电视 a'));
        await tester.pumpAndSettle();
        final remote = find.byKey(const ValueKey('casting-player-view'));
        expect(remote, findsOneWidget);
        expect(engine.activeSurfaces, 0);
        expect(session.isCastingRemotely, isTrue);
        await session.play();
        expect(engine.currentSnapshot.desiredPlaying, isFalse);

        await tester.tap(findMaterialTooltip('全屏'));
        await _pumpFrames(tester);
        expect(remote, findsOneWidget);
        expect(devices.media, hasLength(1));
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(tester);
        expect(findMaterialTooltip('全屏'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _pumpFrames(tester);
        expect(devices.calls.last, 'pause:a');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await _pumpFrames(tester);
        expect(devices.calls.last, 'play:a');
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        // Confirm a real receiver EOF. Continuous mode advances from the cast item.
        final track = devices.media.single.uri;
        devices.status = CastRemoteStatus(
          transport: CastTransportState.playing,
          currentUri: track,
          matchesMedia: true,
          position: const Duration(seconds: 179),
          duration: const Duration(minutes: 3),
          canSeek: true,
        );
        await tester.pump(const Duration(seconds: 2));
        devices.status = CastRemoteStatus(
          transport: cloud
              ? CastTransportState.completed
              : CastTransportState.stopped,
          currentUri: cloud ? null : track,
          matchesMedia: true,
          position: cloud ? null : const Duration(minutes: 3),
          duration: cloud ? null : const Duration(minutes: 3),
          canSeek: true,
        );
        await tester.pump(const Duration(seconds: 2));
        await _pumpFrames(tester);
        final advanced = mode == PlaybackMode.continuous;
        final history = advanced ? ['123', '456'] : ['123'];
        expect(devices.media.map((m) => m.request.cid), history);
        expect(
          find.descendant(
            of: remote,
            matching: find.text(advanced ? '测试视频 · 第二集' : '测试视频 · 第一集'),
          ),
          findsOneWidget,
        );
        expect(session.part?.cid, '123');

        await tester.tap(
          find.descendant(of: remote, matching: find.text('选集')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text(advanced ? '第一集' : '第二集'),
          ),
        );
        await tester.pumpAndSettle();
        expect(devices.media.map((m) => m.request.cid), [
          ...history,
          advanced ? '123' : '456',
        ]);
        devices.status = CastRemoteStatus(
          transport: CastTransportState.playing,
          currentUri: devices.media.last.uri,
          matchesMedia: true,
          position: const Duration(seconds: 2),
          duration: const Duration(seconds: 60),
          canSeek: true,
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        await tester.tap(
          find.descendant(of: remote, matching: find.byType(Slider)),
        );
        await tester.pump();
        expect(devices.calls.last, 'seek:a:30000');
        expect(engine.opens, 1);
        await tester.tap(findMaterialTooltip('暂停投屏'));
        await _pumpFrames(tester);
        expect(devices.calls.last, 'pause:a');
        await tester.tap(findMaterialTooltip('结束投屏'));
        await _pumpFrames(tester);
        expect(devices.calls.last, 'stop:a');
        expect(remote, findsNothing);
        expect(session.isCastingRemotely, isFalse);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final watchLater in [false, true]) {
    testWidgets(
      'cloud cast keeps the final three seconds before advancing (watchLater=$watchLater)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 820);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        final window = _FakeWindowService();
        const duration = Duration(minutes: 3);
        const next = VideoDetail(
          summary: VideoSummary(
            id: VideoId('BV1abc654321'),
            title: '列表里的下一条视频',
            coverUrl: '',
            author: 'UP',
            duration: duration,
          ),
          description: '',
          parts: [
            VideoPart(cid: '456', page: 1, title: '下一条', duration: duration),
          ],
        );
        final queue = WatchLaterQueue(
          id: 'cast-queue',
          scope: 'guest',
          sessionEpoch: 0,
          favoriteTitle: watchLater ? null : '公开收藏夹',
          items: [
            WatchLaterQueueItem(video: _detail.summary),
            WatchLaterQueueItem(video: next.summary),
          ],
        );
        final localNavigation = <VideoId>[];
        final devices = FakeCastDevices()
          ..found = [castDevice('a', bilibili: true)];
        final media = FakeCastMedia()..duration = duration;
        final settings = AppSettings(
          autoPlay: true,
          playbackMode: PlaybackMode.continuous,
          continuousPlayback: true,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              castMediaRepositoryProvider.overrideWithValue(media),
              castDeviceRepositoryFactoryProvider.overrideWithValue(
                () => devices,
              ),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = settings,
              ),
              videoDetailProvider(_detail.summary.id)
                  .overrideWith((_) => _detail),
              videoDetailProvider(next.summary.id).overrideWith((_) => next),
              relatedVideosProvider(_detail.summary.id).overrideWith((_) => []),
              videoTagsProvider(_detail.summary.id).overrideWith((_) => []),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: _detail.summary.id,
                  queue: queue,
                  onOpenQueueVideo: (id, _) => localNavigation.add(id),
                  onAdvanceVideo: (id, _) => localNavigation.add(id),
                  playerBuilder: (_, video, part) => PlaybackPanel(
                    detail: video,
                    part: part,
                    settings: settings,
                    onToggleComments: () {},
                    window: window,
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('投屏'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('客厅电视 a'));
        await tester.pumpAndSettle();
        final remote = find.byKey(const ValueKey('casting-player-view'));
        Finder remoteTitle(String title) =>
            find.descendant(of: remote, matching: find.text(title));
        expect(remoteTitle(_detail.summary.title), findsOneWidget);
        final track = devices.media.single.uri;
        for (final position in [
          for (final second in [176, 177, 178, 179]) Duration(seconds: second),
          const Duration(milliseconds: 179999),
        ]) {
          devices.status = CastRemoteStatus(
            transport: CastTransportState.playing,
            currentUri: track,
            matchesMedia: true,
            position: position,
            duration: duration,
          );
          await tester.pump(const Duration(seconds: 1));
          await tester.pump();
          expect(
            devices.media,
            hasLength(1),
            reason: 'Still playing at $position',
          );
          expect(remoteTitle(_detail.summary.title), findsOneWidget);
          final slider = find.descendant(
            of: remote,
            matching: find.byType(Slider),
          );
          expect(
            tester.widget<Slider>(slider).value,
            position.inMilliseconds / 1000,
          );
        }
        expect(media.requests, hasLength(2), reason: 'The next URL is ready');
        devices.status = CastRemoteStatus(
          transport: CastTransportState.playing,
          currentUri: track,
          matchesMedia: true,
          position: duration,
          duration: duration,
        );
        await tester.pump(const Duration(seconds: 1));
        await _pumpFrames(tester);

        expect(devices.calls, [
          'set:a',
          'play:a',
          'danmaku:a:true',
          'set:a',
          'play:a',
          'danmaku:a:true',
        ]);
        final handoff = devices.media.last.request;
        expect(handoff.bvid, next.summary.id.value);
        expect(handoff.cid, '456');
        expect(handoff.position, Duration.zero);
        expect(remoteTitle(next.summary.title), findsOneWidget);
        expect(remoteTitle(_detail.summary.title), findsNothing);
        // The last item keeps playing its tail without another handoff.
        for (final second in [177, 178, 179]) {
          devices.status = CastRemoteStatus(
            transport: CastTransportState.playing,
            matchesMedia: true,
            position: Duration(seconds: second),
            duration: duration,
          );
          await tester.pump(const Duration(seconds: 1));
        }
        expect(devices.media, hasLength(2));
        expect(media.requests, hasLength(2));
        expect(findMaterialTooltip('暂停投屏'), findsOneWidget);
        expect(session.isCastingRemotely, isTrue);
        expect(session.part?.cid, _part.cid);
        expect(engine.opens, 1);
        expect(engine.activeSurfaces, 0);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(localNavigation, isEmpty);
        devices.status = const CastRemoteStatus(
          transport: CastTransportState.completed,
          matchesMedia: true,
          position: duration,
          duration: duration,
        );
        await tester.pump(const Duration(seconds: 1));
        await _pumpFrames(tester);
        expect(remoteTitle('播放完毕'), findsOneWidget);
        final slider = find.descendant(
          of: remote,
          matching: find.byType(Slider),
        );
        expect(
          tester.widget<Slider>(slider).value,
          duration.inSeconds.toDouble(),
        );
        expect(devices.media, hasLength(2));
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final featured in [false, true]) {
    testWidgets('chooses autoplay for the player mode (featured=$featured)', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(autoPlay: true, featuredAutoPlay: false),
          featured: featured,
        ),
      );
      await _pumpFrames(tester);
      expect(engine.opens, 1);
      expect(session.snapshots.value.desiredPlaying, !featured);
      expect(
        engine.currentSnapshot.phase,
        featured ? PlaybackPhase.ready : PlaybackPhase.playing,
      );
    });
  }

  for (final (featured, duringMediaLookup) in [
    (true, false),
    (false, false),
    (false, true),
  ]) {
    testWidgets(
      featured
          ? 'featured casting repeats with its configured single-loop mode'
          : 'mode revision revokes cast advance during ${duringMediaLookup ? 'media lookup' : 'episode lookup'}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 820);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final session = _session(_FakeEngine());
        addTearDown(session.close);
        final window = _FakeWindowService();
        final media = FakeCastMedia();
        final devices = FakeCastDevices()..found = [castDevice('a')];
        final initial = AppSettings(
          autoPlay: true,
          featuredAutoPlay: false,
          playbackMode: featured ? PlaybackMode.pause : PlaybackMode.continuous,
        );
        final settings = ValueNotifier(initial);
        addTearDown(settings.dispose);
        const nextEpisode = (
          request: CastMediaRequest(
            bvid: 'BV1abc123456',
            cid: '456',
            quality: 80,
          ),
          title: '下一集',
        );
        final episodeLookup = Completer<CastingEpisode?>();
        var lookups = 0;
        final commands = CastingEpisodes(
          canPick: (_) => false,
          titleFor: (_) => null,
          picker: (_, _) => null,
          next:
              (
                _, {
                required mode,
                required continuousPlayback,
                required videoContinuation,
                required isCurrent,
              }) {
                lookups++;
                return duringMediaLookup
                    ? Future.value(nextEpisode)
                    : episodeLookup.future;
              },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              castMediaRepositoryProvider.overrideWithValue(media),
              castDeviceRepositoryFactoryProvider.overrideWithValue(
                () => devices,
              ),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = initial,
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: settings,
                  builder: (_, settings, _) => PlaybackPageCommands(
                    previousPart: () {},
                    nextPart: () {},
                    toggleInfo: () {},
                    castingEpisodes: commands,
                    child: _wrapFeaturedPlayer(
                      featured,
                      PlaybackPanel(
                        detail: _detail,
                        part: _part,
                        settings: settings,
                        onToggleComments: () {},
                        window: window,
                      ),
                      navigationPlacement: null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        expect(
          session.playbackMode,
          featured ? PlaybackMode.singleLoop : PlaybackMode.continuous,
        );
        expect(castRequestFor(session), isNotNull);
        await _showControls(tester);
        if (featured) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await _pumpFrames(tester);
          await _showControls(tester);
        }
        await tester.tap(findMaterialTooltip('投屏'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('客厅电视 a'));
        await tester.pumpAndSettle();
        final track = devices.media.single.uri;
        if (duringMediaLookup) media.pending = Completer<Uri>();
        devices.status = CastRemoteStatus(
          transport: CastTransportState.playing,
          currentUri: track,
          position: const Duration(seconds: 179),
          duration: const Duration(minutes: 3),
        );
        await tester.pump(const Duration(seconds: 2));
        devices.status = CastRemoteStatus(
          transport: CastTransportState.stopped,
          currentUri: track,
          position: const Duration(minutes: 3),
          duration: const Duration(minutes: 3),
        );
        await tester.pump(const Duration(seconds: 2));
        await _pumpFrames(tester);

        if (featured) {
          expect(lookups, 0);
          expect(devices.media.map((item) => item.request.cid), ['123', '123']);
          expect(devices.media.last.request.position, Duration.zero);
        } else {
          expect(lookups, 1);
          expect(media.requests, hasLength(duringMediaLookup ? 2 : 1));
          final revision = session.playbackModeRevision;
          settings.value = initial.copyWith(playbackMode: PlaybackMode.pause);
          await _pumpFrames(tester);
          settings.value = initial;
          await _pumpFrames(tester);
          expect(session.playbackMode, PlaybackMode.continuous);
          expect(session.playbackModeRevision, greaterThan(revision));
          if (duringMediaLookup) {
            media.pending!.complete(Uri.parse('https://cdn.example/next.mp4'));
          } else {
            episodeLookup.complete(nextEpisode);
          }
          await _pumpFrames(tester);
          expect(devices.media.map((item) => item.request.cid), ['123']);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final mobileNavigation in [true, false]) {
    testWidgets(
      'narrow video collapses and resumes the same player, navigation=$mobileNavigation',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        final settings = AppSettings(autoPlay: false);
        final window = _FakeWindowService(desktop: !mobileNavigation);
        addTearDown(session.close);
        var backs = 0, homes = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = settings,
              ),
              videoDetailProvider(_detail.summary.id)
                  .overrideWith((_) => _detail),
              relatedVideosProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
              videoTagsProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: PlaybackNavigation(
                  showInPlayer: mobileNavigation,
                  onBack: () => backs++,
                  onHome: () => homes++,
                  child: VideoScreen(
                    id: _detail.summary.id,
                    playerBuilder: (_, detail, part) => PlaybackPanel(
                      detail: detail,
                      part: part,
                      settings: settings,
                      onToggleComments: () {},
                      window: window,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final surface = find.byType(VideoSurface);
        double height() => tester.getBottomLeft(surface).dy;
        final expanded = height();
        final gesture = await tester.startGesture(const Offset(150, 600));
        await gesture.moveBy(const Offset(0, -24));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -85));
        await tester.pump();
        expect(height(), inExclusiveRange(kToolbarHeight, expanded));
        await gesture.moveBy(const Offset(0, -170));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(height(), kToolbarHeight);
        final header = find.byType(NavigationToolbar);
        Finder inHeader(String tooltip) => find
            .descendant(of: header, matching: findMaterialTooltip(tooltip))
            .hitTestable();
        if (mobileNavigation) {
          await tester.tap(inHeader('返回'));
          await tester.tap(inHeader('回到主页'));
          expect((backs, homes), (1, 1));
        } else {
          expect(inHeader('返回'), findsNothing);
          expect(inHeader('回到主页'), findsNothing);
        }
        await tester.tap(inHeader('更多播放选项'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('player-more-dialog')),
          findsOneWidget,
        );
        await tester.tap(findMaterialTooltip('关闭更多播放选项'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('立即播放'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(height(), inExclusiveRange(kToolbarHeight, expanded));
        await tester.pumpAndSettle();
        expect(height(), expanded);
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        Future<void> scrollUp() async {
          await tester.dragFrom(const Offset(150, 620), const Offset(0, -380));
          await tester.pumpAndSettle();
        }

        await scrollUp();
        expect(height(), expanded);
        final position = const Duration(seconds: 12);
        await session.seek(position);
        await session.pause();
        await tester.pumpAndSettle();
        await scrollUp();
        expect(find.text('继续播放').hitTestable(), findsOneWidget);
        await tester.dragFrom(const Offset(150, 300), const Offset(0, 600));
        await tester.pumpAndSettle();
        expect(height(), expanded);
        await scrollUp();
        await tester.tap(find.text('继续播放'));
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.position, position);
        engine._emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.ended,
            desiredPlaying: false,
          ),
        );
        await tester.pumpAndSettle();
        await scrollUp();
        await tester.tap(find.text('重新播放'));
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.position, Duration.zero);
        expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final desktop in [false, true]) {
    testWidgets(
      'PGC exposes sponsor configuration in more menu: desktop=$desktop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(desktop: desktop),
            const AppSettings.defaults(),
            width: 480,
            target: const PgcPlaybackTarget('12', cid: '123'),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('更多播放选项'));
        await tester.pumpAndSettle();
        final entry = find.text('空降助手');
        await tester.ensureVisible(entry);
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(
          DefaultTabController.of(tester.element(find.byType(TabBar))).index,
          3,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'content link seeks once without replacing the retained surface',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _MiniWindowService(desktop: true);
      addTearDown(session.close);
      final settings = AppSettings();
      Future<void> show(ContentLink link) async {
        await tester.pumpWidget(_app(session, window, settings, link: link));
        await _pumpFrames(tester);
      }

      await show(
        const ContentLink(position: Duration(seconds: 12), requestId: '1'),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 12));
      final surface = tester.element(
        find.byKey(const ValueKey('player-surface-tap-target')),
      );
      await session.pause();
      await show(
        const ContentLink(position: Duration(seconds: 24), requestId: '2'),
      );
      expect(engine.currentSnapshot.position, const Duration(seconds: 24));
      expect(engine.opens, 1);
      expect(engine.seeks, 1);
      expect(engine.currentSnapshot.phase, PlaybackPhase.paused);
      expect(
        tester.element(find.byKey(const ValueKey('player-surface-tap-target'))),
        same(surface),
      );
      await show(
        const ContentLink(position: Duration(seconds: 24), requestId: '2'),
      );
      expect(engine.seeks, 1);
      expect(engine.maxSurfaces, 1);
    },
  );
  testWidgets(
    'hiding a page while native mini enter is pending restores its window',
    (tester) async {
      const channel = MethodChannel('bilisail/desktop_window');
      final entering = Completer<void>();
      final transitions = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'setMiniPlayer') {
          final enabled =
              (call.arguments as Map<Object?, Object?>)['enabled'] as bool;
          transitions.add(enabled);
          if (enabled) await entering.future;
        }
        return null;
      });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      final window = WindowService.forView(
        viewId: 42,
        setFullScreen: (_) async {},
        activate: () async {},
      );
      final settings = AppSettings();
      await tester.pumpWidget(_app(session, window, settings));
      await _pumpFrames(tester);
      window.onMiniPlayerRequested?.call();
      await _pumpFrames(tester);
      expect(transitions, [true]);
      await tester.pumpWidget(_app(session, window, settings, active: false));
      await tester.pump();
      entering.complete();
      await _pumpFrames(tester);
      expect(transitions, [true, false]);
      expect(window.miniPlayer.value, isFalse);
      expect(find.byKey(const ValueKey('mini-player')), findsNothing);
      expect(engine.maxSurfaces, 1);
    },
  );

  for (final mode in PlayerControlsMode.values) {
    testWidgets(
      'desktop mini player follows ${mode.name} activity, hover and idle deadlines',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _MiniWindowService(desktop: true);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, AppSettings(playerControlsMode: mode)),
        );
        await _pumpFrames(tester);
        final playing = engine.currentSnapshot.desiredPlaying;
        window.onMiniPlayerRequested?.call();
        await _pumpFrames(tester);
        final mini = find.byKey(const ValueKey('mini-player'));
        final center = tester.getCenter(mini);
        final restore = findMaterialTooltip('还原播放页');
        final click = mode == PlayerControlsMode.click;
        final idle = Duration(milliseconds: click ? 5000 : 2500);
        const outside = Offset(-10, -10);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: outside);
        await mouse.moveTo(center);
        await tester.pump();
        if (click) {
          expect(restore, findsNothing);
          await tester.tapAt(center);
          await _pumpSurfaceTap(tester);
        }
        expect(restore.hitTestable(), findsOneWidget);
        for (final region in [restore, find.byType(Slider)]) {
          await mouse.moveTo(tester.getCenter(region));
          await tester.pump(const Duration(seconds: 6));
          expect(restore.hitTestable(), findsOneWidget);
        }
        await mouse.moveTo(center);
        await tester.pump(idle - const Duration(milliseconds: 1));
        await mouse.moveTo(center + const Offset(10, 0));
        await tester.pump(idle - const Duration(milliseconds: 1));
        expect(restore.hitTestable(), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1));
        expect(restore.hitTestable(), findsNothing);
        await tester.pump(const Duration(milliseconds: 100));
        final fade = find
            .ancestor(of: restore, matching: find.byType(FadeTransition))
            .first;
        expect(
          tester.widget<FadeTransition>(fade).opacity.value,
          inExclusiveRange(0, 1),
        );
        await tester.pump(const Duration(milliseconds: 116));
        expect(restore, findsNothing);
        await mouse.moveTo(center);
        await tester.pump();
        if (click) {
          expect(restore, findsNothing);
          await tester.tapAt(center);
          await _pumpSurfaceTap(tester);
        }
        await tester.pump(const Duration(milliseconds: 216));
        expect(restore.hitTestable(), findsOneWidget);
        await mouse.moveTo(outside);
        await tester.pump();
        expect(restore.hitTestable(), click ? findsOneWidget : findsNothing);
        if (click) {
          await tester.tapAt(center);
          await _pumpSurfaceTap(tester);
          expect(restore, findsNothing);
        }
        await mouse.removePointer();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await _pumpFrames(tester);
        expect(mini, findsNothing);
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
        expect(engine.currentSnapshot.desiredPlaying, playing);
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
      },
    );
  }

  for (final live in [false, true]) {
    testWidgets('desktop mini player applies dynamic surface taps live=$live', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _MiniWindowService(desktop: true);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          window,
          AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
          target: live ? const LivePlaybackTarget('12') : null,
        ),
      );
      await _pumpFrames(tester);
      window.onMiniPlayerRequested?.call();
      await _pumpFrames(tester);
      final point = tester.getCenter(find.byKey(const ValueKey('mini-player')));
      final restore = findMaterialTooltip('还原播放页');
      final playing = engine.currentSnapshot.desiredPlaying;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));
      await mouse.moveTo(point);
      await tester.pump(const Duration(seconds: 1));
      await mouse.down(point);
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(engine.currentSnapshot.desiredPlaying, live ? playing : !playing);
      expect(restore.hitTestable(), live ? findsNothing : findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 216));
      expect(restore, findsNothing);
      await mouse.down(point);
      await mouse.up();
      await _pumpSurfaceTap(tester);
      expect(engine.currentSnapshot.desiredPlaying, playing);
      expect(restore.hitTestable(), live ? findsNothing : findsOneWidget);
      await mouse.removePointer();
    });
  }

  testWidgets('desktop mini player respects window visibility without focus', (
    tester,
  ) async {
    _resumeApp(tester);
    addTearDown(() => _resumeApp(tester));
    final session = _session(_FakeEngine());
    final window = _MiniWindowService(desktop: true);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        window,
        AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
      ),
    );
    await _pumpFrames(tester);
    window.onMiniPlayerRequested?.call();
    await _pumpFrames(tester);
    final restore = findMaterialTooltip('还原播放页');
    final center = tester.getCenter(find.byKey(const ValueKey('mini-player')));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(-10, -10));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 2500));
    await tester.pump(const Duration(milliseconds: 216));
    expect(restore, findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await mouse.moveTo(center);
    await tester.pump();
    expect(restore, findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await mouse.moveTo(center + const Offset(10, 0));
    await tester.pump();
    expect(restore.hitTestable(), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets(
    'desktop mini player follows mode changes and protects a held seek',
    (tester) async {
      final session = _session(_FakeEngine());
      final window = _MiniWindowService(desktop: true);
      addTearDown(session.close);
      Future<void> setMode(PlayerControlsMode mode) async {
        await tester.pumpWidget(
          _app(session, window, AppSettings(playerControlsMode: mode)),
        );
        await _pumpFrames(tester);
      }

      await setMode(PlayerControlsMode.click);
      await _showControls(tester);
      window.onMiniPlayerRequested?.call();
      await _pumpFrames(tester);
      final restore = findMaterialTooltip('还原播放页');
      expect(restore.hitTestable(), findsOneWidget);
      final drag = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await drag.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(seconds: 6));
      expect(restore.hitTestable(), findsOneWidget);
      await drag.up();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 216));
      expect(restore, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));
      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('mini-player'))),
      );
      await tester.pump();
      expect(restore, findsNothing);
      await setMode(PlayerControlsMode.dynamic);
      expect(restore.hitTestable(), findsOneWidget);
      await setMode(PlayerControlsMode.click);
      await tester.pump(const Duration(seconds: 3));
      expect(restore.hitTestable(), findsOneWidget);
      await mouse.removePointer();
      await tester.tap(restore);
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
    },
  );

  testWidgets(
    'desktop mini player shares the danmaku toggle and waits for video frames',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _MiniWindowService(desktop: true);
      addTearDown(session.close);
      var settings = AppSettings(danmakuEnabled: false);
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => _app(
            session,
            window,
            settings,
            onToggleComments: () => setState(() {
              settings = settings.copyWith(
                danmakuEnabled: !settings.danmakuEnabled,
              );
            }),
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      window.onMiniPlayerRequested?.call();
      await _pumpFrames(tester);
      final overlay = find.byType(DanmakuOverlay);
      expect(overlay, findsNothing);
      await tester.tap(findMaterialTooltip('开启弹幕'));
      await _pumpFrames(tester);
      expect(session.danmakuEnabled, isTrue);
      expect(
        tester.widget<DanmakuOverlay>(overlay).controller,
        same(session.danmaku),
      );
      expect(findMaterialTooltip('关闭弹幕').hitTestable(), findsOneWidget);
      engine.frameReady.value = false;
      await tester.pump();
      expect(overlay, findsNothing);
      engine.frameReady.value = true;
      await tester.pump();
      expect(overlay, findsOneWidget);
      final mini = find.byKey(const ValueKey('mini-player'));
      await tester.tap(mini);
      await _pumpSurfaceTap(tester);
      expect(findMaterialTooltip('关闭弹幕'), findsNothing);
      expect(overlay, findsOneWidget);
      await tester.tap(mini);
      await _pumpSurfaceTap(tester);
      await tester.tap(findMaterialTooltip('关闭弹幕'));
      await _pumpFrames(tester);
      expect(overlay, findsNothing);
      await tester.tap(findMaterialTooltip('还原播放页'));
      await _pumpFrames(tester);
      expect(findMaterialTooltip('开启弹幕'), findsOneWidget);
      expect(overlay, findsNothing);
      expect(session.danmakuEnabled, isFalse);
      expect(session.snapshots.value.desiredPlaying, isFalse);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
    },
  );

  testWidgets(
    'desktop mini player scales only danmaku and preserves active comments',
    (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _MiniWindowService(desktop: true);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, AppSettings(danmakuFontScale: 1.2)),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      session.danmaku.replaceEvents(const [
        DanmakuEvent(id: 'active', at: Duration.zero, text: 'active'),
      ]);
      session.danmaku.seekConfirmed(const Duration(seconds: 4));
      await _pumpFrames(tester);
      final comment = session.danmaku.frame().single.event;
      final layouts = session.danmaku.textLayoutBuildCount;
      window.onMiniPlayerRequested?.call();
      await _pumpFrames(tester);

      Offset paintedUnit(Finder finder) {
        final box = tester.renderObject<RenderBox>(finder);
        return box.localToGlobal(const Offset(1, 1)) -
            box.localToGlobal(Offset.zero);
      }

      final overlay = find.byType(DanmakuOverlay);
      for (final (size, scale) in [
        (const Size(800, 450), 1.0),
        (const Size(640, 360), 1.0),
        (const Size(400, 225), .625),
        (const Size(800, 270), .75),
        (const Size(320, 480), .5),
        (const Size(240, 135), .5),
        (const Size(800, 450), 1.0),
        (const Size(400, 225), .625),
      ]) {
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        await _pumpFrames(tester);
        expect(tester.getSize(overlay), size / scale);
        expect(paintedUnit(overlay), Offset(scale, scale));
        expect(paintedUnit(find.byType(VideoSurface)), const Offset(1, 1));
        expect(findMaterialTooltip('关闭弹幕').hitTestable(), findsOneWidget);
        expect(session.danmaku.frame().single.event, same(comment));
        expect(session.danmaku.textLayoutBuildCount, layouts);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(findMaterialTooltip('还原播放页'));
      await _pumpFrames(tester);
      expect(paintedUnit(overlay), const Offset(1, 1));
      expect(session.danmaku.frame().single.event, same(comment));
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
    },
  );

  for (final desktop in [true, false]) {
    testWidgets(
      'mini player preserves session, pause intent and one surface desktop=$desktop',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _MiniWindowService(desktop: desktop);
        addTearDown(session.close);
        await tester.pumpWidget(_app(session, window, AppSettings()));
        await _pumpFrames(tester);
        await session.seek(const Duration(seconds: 7));
        await session.pause();
        final opens = engine.opens;
        window.onMiniPlayerRequested?.call();
        await _pumpFrames(tester);
        expect(find.byKey(const ValueKey('mini-player')), findsOneWidget);
        expect(engine.opens, opens);
        expect(engine.maxSurfaces, 1);
        expect(engine.activeSurfaces, 1);
        expect(session.snapshots.value.desiredPlaying, isFalse);
        expect(session.snapshots.value.position, const Duration(seconds: 7));
        if (desktop) {
          await tester.tap(find.byKey(const ValueKey('mini-player')));
          await _pumpSurfaceTap(tester);
        } else {
          expect(find.byType(DanmakuOverlay), findsNothing);
          expect(findMaterialTooltip('关闭弹幕'), findsNothing);
        }
        final seeks = engine.seeks;
        await tester.drag(find.byType(Slider), const Offset(40, 0));
        await _pumpFrames(tester);
        expect(engine.seeks, seeks + 1);
        expect(session.snapshots.value.desiredPlaying, isFalse);
        if (desktop) {
          expect(window.miniPlayer.value, isTrue);
          await tester.tap(findMaterialTooltip('取消置顶'));
          await tester.pump();
          expect(window.alwaysOnTop.value, isFalse);
        }
        await tester.tap(findMaterialTooltip('还原播放页'));
        await _pumpFrames(tester);
        expect(find.byKey(const ValueKey('mini-player')), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await _pumpFrames(tester);
        expect(find.byKey(const ValueKey('mini-player')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
        await _pumpFrames(tester);
        expect(find.byKey(const ValueKey('mini-player')), findsNothing);
        expect(engine.opens, opens);
        expect(engine.maxSurfaces, 1);
        expect(engine.activeSurfaces, 1);
        expect(session.snapshots.value.desiredPlaying, isFalse);
        expect(window.miniPlayer.value, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final compact in [false, true]) {
    testWidgets(
      'custom rate menu and keyboard steps share options compact=$compact',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(compact ? 390 : 1400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            AppSettings(playbackRates: [1.75, 4]),
            width: compact ? 360 : 1200,
          ),
        );
        await _pumpFrames(tester);
        await session.pause();
        await _showControls(tester);
        if (compact) {
          await tester.tap(findMaterialTooltip('更多播放选项'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ExpansionTile, '播放速度'));
        } else {
          await tester.tap(findMaterialTooltip('播放速度'));
        }
        await tester.pumpAndSettle();
        expect(find.text('1.25x'), findsNothing);
        final custom = compact
            ? find.widgetWithText(ListTile, '1.75x')
            : find.widgetWithText(PopupMenuItem<double>, '1.75x');
        await tester.ensureVisible(custom);
        await tester.tap(custom);
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.rate, 1.75);
        if (compact) {
          await tester.tapAt(const Offset(1, 1));
          await tester.pumpAndSettle();
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 4);
        await tester.sendKeyEvent(LogicalKeyboardKey.f1);
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 2);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final (name, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('live', const LivePlaybackTarget('12')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    testWidgets(
      '$name pinch and fullscreen gestures share output state without playback commands',
      (tester) async {
        final engine = _FakeEngine()..interactiveSurface = true;
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults(), target: target),
        );
        await _pumpFrames(tester);
        await session.pause();
        await session.setVolume(50);
        await _pumpFrames(tester);
        await _showControls(tester);
        final before = engine.currentSnapshot;
        final opens = engine.opens;
        final seeks = engine.seeks;
        final picture = tester
            .widget<PlayerPicture>(find.byType(PlayerPicture))
            .controller;
        await _pinchPicture(tester);
        expect(picture.value.scale, closeTo(1.5, .001));
        expect(
          find.byKey(const ValueKey('player-restore-picture')).hitTestable(),
          findsOneWidget,
        );
        final transformed = picture.value;
        var surface = tester.getRect(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        await tester.dragFrom(surface.center, const Offset(0, -65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        expect(
          tester.widget<PlayerPicture>(find.byType(PlayerPicture)).controller,
          same(picture),
        );
        expect(picture.value, transformed);
        await _pinchPicture(tester);
        expect(picture.value.scale, 2);
        surface = tester.getRect(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        await tester.dragFrom(surface.center, const Offset(0, 65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(picture.value.scale, 2);
        await _showControls(tester);
        await tester.tap(find.byKey(const ValueKey('player-restore-picture')));
        expect(picture.value, PlayerPictureController.identity);
        expect(engine.currentSnapshot.volume, before.volume);
        expect(engine.currentSnapshot.rate, before.rate);
        expect(engine.currentSnapshot.position, before.position);
        expect(engine.currentSnapshot.desiredPlaying, before.desiredPlaying);
        expect(engine.opens, opens);
        expect(engine.seeks, seeks);
        expect(engine.surfaceGestures, 0);
        expect(engine.maxSurfaces, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final firstAction in ['seek', 'volume', 'hold']) {
    testWidgets(
      'a second finger cancels $firstAction before manipulating picture',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            window,
            const AppSettings.defaults(
              swipeVolumeTarget: SwipeVolumeTarget.player,
            ),
          ),
        );
        await _pumpFrames(tester);
        await session.pause();
        await session.setVolume(50);
        await _pumpFrames(tester);
        final surface = tester.getRect(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        final a = await tester.startGesture(
          surface.topLeft + Offset(surface.width * .75, surface.height * .4),
          pointer: 1,
        );
        if (firstAction == 'seek') {
          await a.moveBy(const Offset(30, 0));
        } else if (firstAction == 'volume') {
          await a.moveBy(const Offset(0, -30));
        } else {
          await tester.pump(const Duration(milliseconds: 501));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 2);
        }
        await tester.pump();
        final volume = engine.currentSnapshot.volume;
        final seeks = engine.seeks;
        final b = await tester.startGesture(
          surface.topLeft + Offset(surface.width * .3, surface.height * .4),
          pointer: 2,
        );
        await b.moveBy(const Offset(-30, 20));
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 1);
        expect(engine.currentSnapshot.volume, volume);
        expect(
          find.byKey(const ValueKey('player-swipe-seek-preview')),
          findsNothing,
        );
        final controller = tester
            .widget<PlayerPicture>(find.byType(PlayerPicture))
            .controller;
        expect(controller.value.scale, greaterThan(1));
        await a.up();
        final transform = controller.value;
        await b.moveBy(const Offset(50, -80));
        await b.up();
        await _pumpFrames(tester);
        expect(controller.value, transform);
        expect(engine.seeks, seeks);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(window.fullScreen, isFalse);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }
  testWidgets('picture resets on source changes and audio-only transitions', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService();
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _pinchPicture(tester);
    final controller = tester
        .widget<PlayerPicture>(find.byType(PlayerPicture))
        .controller;
    expect(controller.value.scale, greaterThan(1));
    await session.retry();
    await _pumpFrames(tester);
    expect(controller.value, PlayerPictureController.identity);
    await _pinchPicture(tester);
    await session.setAudioOnly(true);
    await _pumpFrames(tester);
    expect(controller.value, PlayerPictureController.identity);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final reverse in [false, true]) {
    testWidgets(
      'fullscreen gesture reverse=$reverse works with side swipes disabled',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        final settings = AppSettings(
          fullscreenSwipeControls: false,
          playerFullscreenGestureReverse: reverse,
        );
        await tester.pumpWidget(_app(session, window, settings));
        await _pumpFrames(tester);
        var center = tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        await tester.dragFrom(center, Offset(0, reverse ? -65 : 65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        await tester.dragFrom(center, Offset(0, reverse ? 65 : -65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        center = tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        await tester.dragFrom(center, Offset(0, reverse ? -65 : 65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        await tester.pumpWidget(
          _app(
            session,
            window,
            settings.copyWith(playerFullscreenGesture: false),
          ),
        );
        await _pumpFrames(tester);
        await tester.dragFrom(center, Offset(0, reverse ? 65 : -65));
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'Windows HDR follows fullscreen and live settings without reopening media',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      bool switching() => tester
          .widget<VideoSurface>(find.byType(VideoSurface))
          .autoSwitchSystemHdr;
      Future<void> show(WindowsHdrSwitch mode) async {
        await tester.pumpWidget(
          _app(session, window, AppSettings(windowsHdrSwitch: mode)),
        );
        await _pumpFrames(tester);
      }

      await show(WindowsHdrSwitch.fullscreenOnly);
      expect(switching(), isFalse);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      expect(switching(), isTrue);
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      expect(switching(), isFalse);
      await show(WindowsHdrSwitch.always);
      expect(switching(), isTrue);
      await show(WindowsHdrSwitch.off);
      expect(switching(), isFalse);
      expect(engine.opens, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
  testWidgets(
    'iOS listening fullscreen Back exits presentation without workspace navigation',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: false);
      addTearDown(session.close);
      var navigationCalls = 0;
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          width: 390,
          onBack: () => navigationCalls++,
          onHome: () => navigationCalls++,
        ),
      );
      await _pumpFrames(tester);
      await session.setAudioOnly(true);
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('player-back')), findsNothing);
      await tester.tap(findMaterialTooltip('全屏'));
      await _pumpFrames(tester);
      final generation = session.sourceGeneration;
      final opens = engine.opens;
      final back = find.byKey(const ValueKey('player-back'));
      expect(back.hitTestable(), findsOneWidget);
      expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(47));
      await tester.tap(back);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(navigationCalls, 0);
      expect(session.audioOnly, isTrue);
      expect(session.sourceGeneration, generation);
      expect(engine.opens, opens);
      expect(find.byKey(const ValueKey('player-back')), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets(
      'mobile playback navigation stays reachable and fullscreen Back preserves ${mode.name}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        final settings = AppSettings.defaults(navigationMode: mode);
        addTearDown(session.close);
        final router = createBiliRouter(
          initialLocation: '/video/${_detail.summary.id.value}',
          playerBuilder: (_, detail, part) => PlaybackPanel(
            detail: detail,
            part: part,
            settings: settings,
            onToggleComments: () {},
            window: window,
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              settingsRepositoryProvider.overrideWithValue(
                _Settings()..value = settings,
              ),
              videoDetailProvider(_detail.summary.id)
                  .overrideWith((_) => _detail),
              relatedVideosProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
              videoTagsProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
            ],
            child: InputTestApp.router(
              builder: AppNoticeHost.builder,
              routerConfig: router,
            ),
          ),
        );
        await _pumpFrames(tester);
        await session.pause();
        await session.seek(const Duration(seconds: 45));
        await _pumpFrames(tester);
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
        final home = find.byKey(const ValueKey('player-home'));
        final back = find.byKey(const ValueKey('player-back'));
        final close = findMaterialTooltip('关闭播放');
        expect(
          find.byKey(const ValueKey('workspace-playback-header')),
          findsNothing,
        );
        if (mode != WorkspaceNavigationMode.multipleTabs) {
          final surface = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          expect(tester.getTopLeft(surface).dy, 47);
        }
        expect(home.hitTestable(), findsNothing);
        expect(back.hitTestable(), findsNothing);
        expect(close.hitTestable(), findsNothing);
        await _showControls(tester);
        expect(home.hitTestable(), findsOneWidget);
        expect(back.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(47));
        expect(
          close.hitTestable(),
          mode == WorkspaceNavigationMode.dualTabs
              ? findsOneWidget
              : findsNothing,
        );
        expect(findMaterialTooltip('回到主页'), findsOneWidget);
        final opens = engine.opens;
        final generation = session.sourceGeneration;
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        expect(back.hitTestable(), findsOneWidget);
        expect(close.hitTestable(), findsNothing);
        expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(47));
        tester.view.physicalSize = const Size(844, 390);
        tester.view.padding = const FakeViewPadding(
          left: 47,
          right: 47,
          bottom: 21,
        );
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        expect(back.hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(back).dx, 47);
        expect(tester.getTopLeft(back).dy, lessThan(52));
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
        expect(back.hitTestable(), findsNothing);
        await _showControls(tester);
        expect(back.hitTestable(), findsOneWidget);
        final fullScreenContext = tester.element(back);
        unawaited(
          showDialog<void>(
            context: fullScreenContext,
            builder: (_) => const AlertDialog(content: Text('iOS modal')),
          ),
        );
        await _pumpFrames(tester);
        expect(back.hitTestable(), findsNothing);
        await tester.dragFrom(const Offset(5, 150), const Offset(500, 0));
        await _pumpFrames(tester);
        expect(find.text('iOS modal'), findsOneWidget);
        Navigator.of(fullScreenContext).pop();
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        if (mode == WorkspaceNavigationMode.singlePage ||
            defaultTargetPlatform == TargetPlatform.android) {
          await tester.tap(back);
        } else {
          await tester.flingFrom(
            const Offset(5, 150),
            const Offset(120, 0),
            950,
          );
        }
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(
          router.routeInformationProvider.value.uri.path,
          '/video/${_detail.summary.id.value}',
        );
        expect(session.sourceGeneration, generation);
        expect(engine.opens, opens);
        expect(engine.maxSurfaces, 1);
        expect(engine.currentSnapshot.position, const Duration(seconds: 45));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        if (mode == WorkspaceNavigationMode.dualTabs) {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.padding = const FakeViewPadding(top: 20);
          await session.setAudioOnly(true);
          await _pumpFrames(tester);
          expect(back.hitTestable(), findsOneWidget);
          expect(home.hitTestable(), findsOneWidget);
          expect(close.hitTestable(), findsOneWidget);
          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(router.routeInformationProvider.value.uri.path, '/');
          expect(find.byType(PlaybackPanel, skipOffstage: false), findsNothing);
          expect(findMaterialTooltip('返回播放'), findsNothing);
        }
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.iOS,
        if (mode != WorkspaceNavigationMode.multipleTabs)
          TargetPlatform.android,
      }),
    );
  }
  for (final fullScreen in [false, true]) {
    testWidgets(
      'compact more menu switches audio quality fullscreen=$fullScreen',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(400, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(
          engine,
          repository: _MenuRepository(withAudioTracks: true),
        );
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: 320,
            textScale: 2,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        if (fullScreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        await session.pause();
        await session.seek(const Duration(seconds: 45));
        await session.setRate(1.5);
        await session.setVolume(36);
        await _pumpFrames(tester);

        Future<void> openChoices() async {
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('更多播放选项'));
          await tester.pumpAndSettle();
          final audio = find.widgetWithText(ExpansionTile, '音质');
          await tester.ensureVisible(audio);
          await tester.pumpAndSettle();
          await tester.tap(audio);
          await tester.pumpAndSettle();
        }

        Finder choice(String quality) => find.byWidgetPredicate(
          (widget) =>
              widget is ListTile &&
              widget.title is Text &&
              (widget.title as Text).data == quality,
        );
        bool checked(String quality) =>
            tester.widget<ListTile>(choice(quality)).selected;

        await openChoices();
        expect(checked('AAC · 192K'), isTrue);
        expect(find.text('杜比音频'), findsNothing);
        final lossless = choice('Hi-Res / FLAC 无损');
        await tester.ensureVisible(lossless);
        await tester.pumpAndSettle();
        expect(lossless.hitTestable(), findsOneWidget);
        await tester.tap(lossless);
        await _pumpFrames(tester);
        expect(session.media?.audioQuality, AudioQualityPreference.lossless);
        expect(engine.currentSnapshot.position, const Duration(seconds: 45));
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.volume, 36);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        if (findMaterialTooltip('关闭更多播放选项').evaluate().isNotEmpty) {
          await tester.tap(findMaterialTooltip('关闭更多播放选项'));
          await tester.pumpAndSettle();
        }
        await openChoices();
        expect(checked('Hi-Res / FLAC 无损'), isTrue);
        final aac = choice('AAC · 192K');
        await tester.ensureVisible(aac);
        await tester.pumpAndSettle();
        await tester.tap(aac);
        await _pumpFrames(tester);
        expect(session.media?.audioQuality, AudioQualityPreference.aac192);
        expect(engine.opens, 3);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }
  group('standard volume menu', () {
    for (final fullScreen in [false, true]) {
      testWidgets(
        'switches available audio quality and preserves playback state fullscreen=$fullScreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1400, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(
            engine,
            repository: _MenuRepository(withAudioTracks: true),
          );
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              const AppSettings.defaults(),
              width: 1200,
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullScreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          await session.pause();
          await session.seek(const Duration(seconds: 45));
          await session.setRate(1.5);
          await session.setVolume(36);
          await _pumpFrames(tester);
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('音量'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('player-volume-slider')),
            findsOneWidget,
          );
          expect(find.text('音质'), findsOneWidget);
          expect(find.text('杜比音频'), findsNothing);
          final current = find.widgetWithText(
            CheckedPopupMenuItem<AudioQualityPreference>,
            'AAC · 192K',
          );
          expect(
            tester
                .widget<CheckedPopupMenuItem<AudioQualityPreference>>(current)
                .checked,
            isTrue,
          );
          final lossless = find.widgetWithText(
            CheckedPopupMenuItem<AudioQualityPreference>,
            'Hi-Res / FLAC 无损',
          );
          await tester.tap(lossless);
          await _pumpFrames(tester);
          expect(session.media?.audioQuality, AudioQualityPreference.lossless);
          expect(engine.opens, 2);
          expect(engine.currentSnapshot.position, const Duration(seconds: 45));
          expect(engine.currentSnapshot.rate, 1.5);
          expect(engine.currentSnapshot.volume, 36);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('音量'));
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CheckedPopupMenuItem<AudioQualityPreference>>(lossless)
                .checked,
            isTrue,
          );
          await tester.tap(current);
          await _pumpFrames(tester);
          expect(session.media?.audioQuality, AudioQualityPreference.aac192);
          expect(engine.opens, 3);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  });
  for (final (content, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('live', const LivePlaybackTarget('12')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'small window groups tools and full layout places rate after quality for $content text=$textScale',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1800, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine, repository: _MenuRepository());
          final window = _FakeWindowService();
          addTearDown(session.close);
          Future<void> resize(double width) async {
            await tester.pumpWidget(
              _app(
                session,
                window,
                const AppSettings.defaults(),
                width: width,
                textScale: textScale,
                target: target,
                onBack: () {},
                onHome: () {},
                showNavigationInPlayer: true,
                nextPart: () {},
                composer: (_) => const TextField(),
              ),
            );
            await _pumpFrames(tester);
            await _showControls(tester);
          }

          List<String> buttons() =>
              tester
                  .widgetList<Tooltip>(
                    find.descendant(
                      of: find.byType(PlaybackPanel),
                      matching: find.byType(Tooltip),
                    ),
                  )
                  .map((tooltip) => tooltip.message)
                  .whereType<String>()
                  .where((message) => message != '发送弹幕')
                  .toList()
                ..sort();

          await resize(1400);
          expect(
            find.byKey(const ValueKey('standard-control-row')),
            findsOneWidget,
          );
          final completeButtons = buttons();
          expect(completeButtons, containsAll(['音量', '播放配置', '关闭弹幕']));
          expect(findMaterialTooltip('发送弹幕'), findsNothing);
          void expectRateAtBottom() {
            final rate = findMaterialTooltip('播放速度');
            expect(rate, session.isLive ? findsNothing : findsOneWidget);
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('player-control-title-layer')),
                matching: rate,
              ),
              findsNothing,
            );
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('player-controls')),
                matching: rate,
              ),
              session.isLive ? findsNothing : findsOneWidget,
            );
            if (!session.isLive &&
                findMaterialTooltip('清晰度').evaluate().isNotEmpty) {
              expect(
                tester.getTopLeft(rate).dx,
                tester.getTopRight(findMaterialTooltip('清晰度')).dx,
              );
            }
          }

          expectRateAtBottom();
          await resize(320);
          expect(
            find.byKey(const ValueKey('small-window-control-row')),
            findsOneWidget,
          );
          expect(buttons(), containsAll(['播放配置', '关闭弹幕', '更多播放选项']));
          expect(findMaterialTooltip('发送弹幕'), findsOneWidget);
          expect(findMaterialTooltip('更多播放选项'), findsOneWidget);
          expect(find.byIcon(Icons.more_horiz), findsOneWidget);
          final liveQuality = findMaterialTooltip('直播清晰度与线路');
          expect(
            liveQuality.hitTestable(),
            session.isLive && textScale == 1 ? findsOneWidget : findsNothing,
          );
          for (final tooltip in [
            '清晰度',
            '播放速度',
            '音量',
            '字幕',
            '语音翻译',
            '弹幕配置',
            '字幕样式',
          ]) {
            expect(findMaterialTooltip(tooltip), findsNothing);
          }
          final topButtons =
              tester
                  .widgetList<Tooltip>(
                    find.descendant(
                      of: find.byKey(
                        const ValueKey('player-control-title-layer'),
                      ),
                      matching: find.byType(Tooltip),
                    ),
                  )
                  .map((tooltip) => tooltip.message)
                  .whereType<String>()
                  .toList()
                ..sort();
          final pinInMore = session.canListen && content != 'offline';
          final expectedTopButtons = [
            '迷你小窗',
            if (!pinInMore) '置顶',
            '返回',
            '回到主页',
            if (content != 'offline') '投屏',
            if (session.canListen) '听视频',
            '播放配置',
            '更多播放选项',
          ]..sort();
          expect(topButtons, expectedTopButtons);
          expect(
            tester.getTopLeft(findMaterialTooltip('更多播放选项')).dx,
            greaterThan(tester.getTopLeft(findMaterialTooltip('播放配置')).dx),
          );
          expect(
            find.byKey(const ValueKey('small-window-quality-audio-row')),
            findsNothing,
          );
          await tester.tap(findMaterialTooltip('更多播放选项'));
          await tester.pumpAndSettle();
          final drawer = find.byKey(const ValueKey('player-more-dialog'));
          expect(
            find.widgetWithText(ListTile, '置顶'),
            pinInMore ? findsOneWidget : findsNothing,
          );
          for (final label in [
            '播放',
            '暂停',
            '上一分 P',
            '下一集',
            '发送弹幕',
            '关闭弹幕',
            '开启弹幕',
            '听视频',
            '投屏',
            '全屏',
            '退出全屏',
            '返回',
            '回到主页',
            '显示／隐藏信息区',
          ]) {
            expect(
              find.descendant(
                of: drawer,
                matching: find.widgetWithText(ListTile, label),
              ),
              findsNothing,
            );
          }
          for (final title in [
            '播放配置',
            '弹幕配置',
            '音量 ${session.snapshots.value.volume.round()}%',
          ]) {
            expect(find.text(title), findsOneWidget);
          }
          expect(
            find.widgetWithText(ExpansionTile, '字幕'),
            session.subtitleTracks.isEmpty ? findsNothing : findsOneWidget,
          );
          expect(
            find.widgetWithText(ExpansionTile, '语音翻译'),
            session.voiceTracks.isEmpty ? findsNothing : findsOneWidget,
          );
          expect(
            find.widgetWithText(ExpansionTile, '播放速度'),
            session.isLive ? findsNothing : findsOneWidget,
          );
          expect(
            find.text('直播流与线路'),
            session.isLive ? findsOneWidget : findsNothing,
          );
          if (!session.isLive) {
            final speeds = find.widgetWithText(ExpansionTile, '播放速度');
            await tester.ensureVisible(speeds);
            await tester.pumpAndSettle();
            await tester.tap(speeds);
            await tester.pumpAndSettle();
            await tester.pump(const Duration(seconds: 6));
            final rate = find.widgetWithText(ListTile, '3.0x');
            await tester.ensureVisible(rate);
            await tester.pumpAndSettle();
            await tester.tap(rate);
            await tester.pumpAndSettle();
            expect(session.snapshots.value.rate, 3);
            expect(
              find.byKey(const ValueKey('player-more-dialog')),
              findsOneWidget,
            );
          }
          await tester.tap(findMaterialTooltip('关闭更多播放选项'));
          await tester.pumpAndSettle();
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final size in [
    const Size(320, 800),
    const Size(844, 390),
    const Size(1400, 900),
  ]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'more drawer fits $size text=$textScale and keeps session actions',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine, repository: _MenuRepository());
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              const AppSettings.defaults(),
              width: 320,
              textScale: textScale,
              theme: BiliTheme.light().copyWith(
                platform: size.width < 600
                    ? TargetPlatform.android
                    : TargetPlatform.windows,
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          await session.seek(const Duration(seconds: 35));
          final generation = session.sourceGeneration;
          await tester.tap(findMaterialTooltip('更多播放选项'));
          await tester.pumpAndSettle();
          final drawer = find.byKey(const ValueKey('player-more-dialog'));
          expect(
            tester.widget<Dialog>(drawer).alignment,
            size.width < 600 ? Alignment.bottomCenter : Alignment.centerRight,
          );
          final surface = find
              .descendant(of: drawer, matching: find.byType(Material))
              .first;
          final bounds = tester.getRect(surface);
          expect(bounds.left, greaterThanOrEqualTo(12));
          expect(bounds.right, lessThanOrEqualTo(size.width - 12));
          expect(bounds.top, greaterThanOrEqualTo(12));
          expect(bounds.bottom, lessThanOrEqualTo(size.height - 12));
          if (size.width < 600) {
            expect(
              bounds.top,
              greaterThanOrEqualTo(
                tester.getBottomLeft(find.byType(VideoSurface)).dy,
              ),
            );
            expect(
              find.byKey(const ValueKey('player-more-wide-backdrop')),
              findsNothing,
            );
            expect(
              tester
                  .widgetList<ModalBarrier>(find.byType(ModalBarrier))
                  .map((barrier) => barrier.color?.a ?? 0.0),
              everyElement(0.0),
            );
          }
          if (size.width >= 600) expect(bounds.width, lessThanOrEqualTo(400));
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.pumpAndSettle();
          expect(session.snapshots.value.desiredPlaying, isFalse);
          expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
          await tester.ensureVisible(
            find.byKey(const ValueKey('player-more-volume')),
          );
          await tester.pumpAndSettle();
          await tester.drag(
            find.byKey(const ValueKey('player-more-volume')),
            const Offset(-30, 0),
          );
          await tester.pumpAndSettle();
          expect(session.snapshots.value.volume, lessThan(80));
          final settings = find.widgetWithText(ListTile, '字幕样式');
          await tester.ensureVisible(settings);
          await tester.pumpAndSettle();
          await tester.tap(settings);
          await tester.pumpAndSettle();
          expect(find.text('播放器设置'), findsOneWidget);
          expect(
            DefaultTabController.of(tester.element(find.byType(TabBar))).index,
            2,
          );
          await tester.tap(findMaterialTooltip('关闭'));
          await tester.pumpAndSettle();
          expect(drawer, findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(drawer, findsNothing);
          expect(session.sourceGeneration, generation);
          expect(session.snapshots.value.position, const Duration(seconds: 35));
          expect(session.snapshots.value.desiredPlaying, isFalse);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final playerHeight in <double?>[null, 650, 720]) {
    testWidgets(
      'more drawer stays below video through resize height=$playerHeight',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 900);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetViewInsets);
        final engine = _FakeEngine();
        final session = _session(engine, repository: _MenuRepository());
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            playerHeight: playerHeight,
            textScale: 2,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        final generation = session.sourceGeneration;
        final videoBefore = tester.getRect(find.byType(VideoSurface));
        await tester.tap(findMaterialTooltip('更多播放选项'));
        await tester.pumpAndSettle();
        final drawer = find.byKey(const ValueKey('player-more-dialog'));
        void expectBelowVideo() {
          final surface = find
              .descendant(of: drawer, matching: find.byType(Material))
              .first;
          final bounds = tester.getRect(surface);
          final video = tester.getRect(find.byType(VideoSurface));
          final insets = tester.view.viewInsets.bottom;
          final safeBottom = insets > 24 ? insets : 24;
          expect(bounds.height, greaterThan(0));
          expect(bounds.top, greaterThanOrEqualTo(video.bottom));
          expect(
            bounds.bottom,
            lessThanOrEqualTo(tester.view.physicalSize.height - safeBottom),
          );
          expect(
            find.byKey(const ValueKey('player-more-wide-backdrop')),
            findsNothing,
          );
          expect(
            tester
                .widgetList<ModalBarrier>(find.byType(ModalBarrier))
                .map((barrier) => barrier.color?.a ?? 0.0),
            everyElement(0.0),
          );
          expect(tester.takeException(), isNull);
        }

        expectBelowVideo();
        expect(tester.getRect(find.byType(VideoSurface)), videoBefore);
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expectBelowVideo();
        tester.view.physicalSize = const Size(320, 900);
        await tester.pumpAndSettle();
        expectBelowVideo();
        if (playerHeight == null) {
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
          expectBelowVideo();
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expectBelowVideo();
        }
        tester.view.physicalSize = const Size(900, 900);
        await tester.pumpAndSettle();
        expect(tester.widget<Dialog>(drawer).alignment, Alignment.centerRight);
        expect(
          find.byKey(const ValueKey('player-more-wide-backdrop')),
          findsOneWidget,
        );
        tester.view.physicalSize = const Size(320, 900);
        await tester.pumpAndSettle();
        expectBelowVideo();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(drawer, findsNothing);
        expect(session.sourceGeneration, generation);
        expect(session.snapshots.value.desiredPlaying, isFalse);
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('more drawer quality and voice reuse paused playback', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine, repository: _MenuRepository());
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 320,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    await session.seek(const Duration(seconds: 35));
    for (final (title, label) in [
      ('清晰度', '清晰度 720P'),
      ('语音翻译', '语音 English · AI 翻译'),
    ]) {
      await tester.tap(findMaterialTooltip('更多播放选项'));
      await tester.pumpAndSettle();
      final section = find.widgetWithText(ExpansionTile, title);
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      await tester.tap(section);
      await tester.pumpAndSettle();
      final choice = find.widgetWithText(ListTile, label);
      await tester.ensureVisible(choice);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-more-dialog')), findsNothing);
      expect(session.snapshots.value.position, const Duration(seconds: 35));
      expect(session.snapshots.value.desiredPlaying, isFalse);
      expect(session.media?.quality, 64);
      expect(find.byType(VideoSurface), findsOneWidget);
    }
    expect(session.selectedVoice.languageCode, 'en');
    expect(session.media?.audio?.urls.single.path, '/audio/en');
    expect(engine.opens, 3);
    expect(engine.maxSurfaces, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('more drawer dismisses on source change and hidden owner', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService();
    addTearDown(session.close);
    ContentPlaybackTarget? target;
    var active = true;
    late StateSetter rebuild;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return _app(
            session,
            window,
            const AppSettings.defaults(),
            width: 320,
            target: target,
            active: active,
          );
        },
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('更多播放选项'));
    await tester.pumpAndSettle();
    rebuild(() => target = const PgcPlaybackTarget('12', cid: '123'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-more-dialog')), findsNothing);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('更多播放选项'));
    await tester.pumpAndSettle();
    rebuild(() => active = false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-more-dialog')), findsNothing);
    expect(tester.takeException(), isNull);
    expect(engine.maxSurfaces, 1);
    rebuild(() => active = true);
    await tester.pumpAndSettle();
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('更多播放选项'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'changing the owner source or hiding it dismisses the send dialog',
    (tester) async {
      final session = _session(_FakeEngine());
      final window = _FakeWindowService();
      addTearDown(session.close);
      ContentPlaybackTarget? target;
      var active = true;
      late StateSetter rebuild;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return _app(
              session,
              window,
              const AppSettings.defaults(),
              width: 320,
              target: target,
              active: active,
              composer: (context) => TextField(
                controller: DanmakuComposerDraft.maybeOf(context),
                key: const Key('owner-draft'),
              ),
            );
          },
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('发送弹幕'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('owner-draft')), '旧源草稿');
      rebuild(() => target = const PgcPlaybackTarget('12', cid: '123'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-danmaku-dialog')), findsNothing);
      expect(tester.takeException(), isNull);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('发送弹幕'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('owner-draft')))
            .controller!
            .text,
        isEmpty,
      );
      rebuild(() => active = false);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-danmaku-dialog')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final width in [320.0, 390.0, 800.0, 1400.0]) {
    for (final textScale in [1.0, 2.0]) {
      testWidgets(
        'small-window send dialog adapts at $width text=$textScale and retains draft',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetViewInsets);
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              window,
              AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
              width: 320,
              textScale: textScale,
              scopedComposer: true,
              composer: (context) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Consumer(
                    builder: (_, ref, _) =>
                        Text(ref.watch(_composerScopeProvider)),
                  ),
                  TextField(
                    key: const Key('dialog-editor'),
                    controller: DanmakuComposerDraft.maybeOf(context),
                  ),
                ],
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          await session.seek(const Duration(seconds: 35));
          final generation = session.sourceGeneration;
          await tester.tap(findMaterialTooltip('发送弹幕'));
          await tester.pumpAndSettle();
          final dialog = find.byKey(const ValueKey('player-danmaku-dialog'));
          expect(dialog, findsOneWidget);
          expect(find.text('房间草稿'), findsOneWidget);
          final field = find.byKey(const Key('dialog-editor'));
          await tester.enterText(field, '保留发送草稿');
          await tester.pump(const Duration(seconds: 6));
          expect(dialog, findsOneWidget);
          expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
          tester.view.viewInsets = const FakeViewPadding(bottom: 300);
          await tester.pumpAndSettle();
          final rect = tester.getRect(
            find.descendant(of: dialog, matching: find.byType(Material)).first,
          );
          expect(rect.width, lessThanOrEqualTo(560));
          expect(rect.left, greaterThanOrEqualTo(12));
          expect(rect.bottom, lessThanOrEqualTo(500));
          expect(
            tester.widget<Dialog>(find.byType(Dialog)).alignment,
            width < 600 ? Alignment.bottomCenter : Alignment.center,
          );
          expect(find.text('保留发送草稿'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(findMaterialTooltip('关闭发送窗口'));
          await tester.pumpAndSettle();
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('发送弹幕'));
          await tester.pumpAndSettle();
          expect(find.text('保留发送草稿'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          if (findMaterialTooltip('发送弹幕').evaluate().isNotEmpty) {
            await tester.tap(findMaterialTooltip('发送弹幕'));
            await _pumpFrames(tester);
          }
          expect(find.text('保留发送草稿'), findsOneWidget);
          expect(session.sourceGeneration, generation);
          expect(session.snapshots.value.position, const Duration(seconds: 35));
          expect(session.snapshots.value.desiredPlaying, isFalse);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final fullscreen in [false, true]) {
    testWidgets(
      'video interaction shortcuts share the action bar, fullscreen=$fullscreen',
      (tester) async {
        final actions = FakeActions();
        final session = _session(_FakeEngine());
        final window = _FakeWindowService();
        final settings = AppSettings(
          shortcuts: const ShortcutSettings.defaults()
              .withKeys(ShortcutAction.coinVideo, ['Alt+W'])
              .withKeys(ShortcutAction.composeDanmaku, ['J']),
        );
        String? clipboard;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              clipboard =
                  (call.arguments as Map<Object?, Object?>)['text'] as String?;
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
        addTearDown(session.close);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authRepositoryProvider.overrideWithValue(FakeAuth(true)),
              videoActionsRepositoryProvider.overrideWithValue(actions),
              playbackSessionProvider.overrideWithValue(session),
            ],
            child: InputTestApp(
              theme: BiliTheme.light(),
              shortcuts: settings.shortcuts,
              builder: AppNoticeHost.builder,
              home: Scaffold(
                body: VideoActionsScope(
                  detail: testDetail,
                  onLogin: () {},
                  child: Column(
                    children: [
                      const VideoActionsBar(),
                      Expanded(
                        child: PlaybackPanel(
                          detail: testDetail,
                          part: testPart,
                          settings: settings,
                          window: window,
                          onToggleComments: () {},
                          danmakuComposerBuilder: (_) => VideoDanmakuComposer(
                            detail: testDetail,
                            part: testPart,
                            onLogin: () {},
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        if (fullscreen) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await _pumpFrames(tester);
          expect(window.fullScreen, isTrue);
          expect(findMaterialTooltip('分享').hitTestable(), findsNothing);
        }
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _pumpFrames(tester);
        expect(session.commandVolume, 90);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await _pumpFrames(tester);
        expect(session.commandVolume, 100);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
        await _pumpFrames(tester);
        expect(session.commandRate, 2);
        await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await _pumpFrames(tester);
        expect(session.commandRate, 1);
        expect(actions.calls, ['load']);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyQ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
        await _pumpFrames(tester);
        expect(actions.calls, ['load', 'like:true']);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyE);
        await tester.pumpAndSettle();
        expect(find.text('收藏到'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        expect(actions.calls, ['load', 'like:true', 'folders']);
        await tester.tap(find.text('测试收藏夹'));
        await tester.tap(find.text('保存'));
        await tester.pumpAndSettle();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
        await tester.pumpAndSettle();
        expect(find.text('为视频投币'), findsOneWidget);
        expect(actions.calls.last, 'favorite:33:');
        await tester.tap(find.text('1 枚'));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
        await tester.pump();
        expect(clipboard, 'https://www.bilibili.com/video/BV1234567890');
        expect(actions.calls.last, 'coin:1');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        await tester.pumpAndSettle();
        final dialog = find.byKey(const ValueKey('player-danmaku-dialog'));
        expect(dialog, findsOneWidget);
        final editor = find.descendant(
          of: dialog,
          matching: find.byType(EditableText),
        );
        final edit = tester.widget<EditableText>(editor);
        expect(edit.focusNode.hasPrimaryFocus, isTrue);
        await tester.enterText(editor, '测试弹幕');
        await tester.pump();
        expect(edit.controller.text, '测试弹幕');
        expect(edit.style.color, Colors.white);
        expect(Theme.of(tester.element(editor)).brightness, Brightness.dark);
        final decorator = tester.widget<InputDecorator>(
          find.descendant(of: dialog, matching: find.byType(InputDecorator)),
        );
        expect(decorator.decoration.filled, isNot(true));
        await tester.tap(findMaterialTooltip('关闭发送窗口'));
        await tester.pumpAndSettle();
        // Remove the like so a triple can fill the remaining actions.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
        await _pumpFrames(tester);
        expect(actions.calls.last, 'like:false');
        actions.tripleCoins = 1;
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ);
        await tester.pump(const Duration(milliseconds: 510));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyQ);
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('继续按住一键三连，松开取消'), findsOneWidget);
        expect(actions.calls.last, 'like:false');
        await tester.pump(const Duration(milliseconds: 650));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
        await _pumpFrames(tester);
        expect(actions.calls.last, 'triple');
        expect(
          actions.calls.where((action) => action == 'triple'),
          hasLength(1),
        );
        expect(find.text('三连成功'), findsOneWidget);
        expect(window.fullScreen, fullscreen);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'dialog sends once through the video composer and clears shared draft',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final actions = FakeActions();
      addTearDown(session.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuth(true)),
            videoActionsRepositoryProvider.overrideWithValue(actions),
          ],
          child: _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: 320,
            composer: (_) => VideoDanmakuComposer(
              detail: VideoDetail(
                summary: _detail.summary,
                description: '',
                parts: [_part],
                aid: '1',
              ),
              part: _part,
              onLogin: () {},
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      await session.seek(const Duration(seconds: 35));
      await tester.tap(findMaterialTooltip('发送弹幕'));
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, '单次弹幕');
      await tester.tap(findMaterialTooltip('关闭发送窗口'));
      await tester.pumpAndSettle();
      await tester.tap(findMaterialTooltip('发送弹幕'));
      await tester.pumpAndSettle();
      expect(find.text('单次弹幕'), findsOneWidget);
      expect(actions.calls.where((call) => call.startsWith('send:')), isEmpty);
      actions.pending = Completer<void>();
      await tester.tap(find.widgetWithText(TextButton, '发送'));
      await tester.pump();
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '发送中'))
            .onPressed,
        isNull,
      );
      await tester.tap(findMaterialTooltip('关闭发送窗口'));
      await tester.pumpAndSettle();
      actions.pending!.complete();
      await tester.pumpAndSettle();
      expect(
        actions.calls.where((call) => call.startsWith('send:')),
        hasLength(1),
      );
      expect(actions.sentPosition, const Duration(seconds: 35));
      await tester.tap(findMaterialTooltip('发送弹幕'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await session.retry();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-danmaku-dialog')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final (content, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('live', const LivePlaybackTarget('12')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    for (final customOverlay in [false, true]) {
      if (content == 'live' && !customOverlay) continue;
      testWidgets(
        'danmaku follows video frame readiness for $content custom=$customOverlay',
        (tester) async {
          final engine = _FakeEngine();
          final opening = Completer<void>();
          engine.nextOpen = opening;
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              window,
              const AppSettings.defaults(),
              target: target,
              overlay: customOverlay ? (_) => const Text('首帧弹幕') : null,
            ),
          );
          await _pumpFrames(tester);
          final overlay = customOverlay
              ? find.text('首帧弹幕')
              : find.byType(DanmakuOverlay);
          expect(session.isResolving, isTrue);
          expect(overlay, findsNothing);
          expect(find.byType(VideoSurface), findsOneWidget);

          // An output from the previous source cannot bypass native opening.
          engine.frameReady.value = true;
          await tester.pump();
          expect(overlay, findsNothing);
          engine.frameReady.value = false;
          opening.complete();
          await _pumpFrames(tester);
          expect(session.media, isNotNull);
          expect(session.isResolving, isFalse);
          expect(overlay, findsNothing);

          engine.frameReady.value = true;
          await tester.pump();
          expect(overlay, findsOneWidget);
          await session.pause();
          await _pumpFrames(tester);
          expect(overlay, findsOneWidget);
          engine._emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.buffering,
              isBuffering: true,
            ),
          );
          await tester.pump();
          expect(overlay, findsOneWidget);

          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isTrue);
          expect(overlay, findsOneWidget);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);

          final replacement = Completer<void>();
          engine.nextOpen = replacement;
          final retry = session.retry();
          await _pumpFrames(tester);
          expect(session.isResolving, isTrue);
          expect(overlay, findsNothing);
          engine.frameReady.value = false;
          replacement.complete();
          await retry;
          await _pumpFrames(tester);
          expect(overlay, findsNothing);
          engine.frameReady.value = true;
          await tester.pump();
          expect(overlay, findsOneWidget);
          expect(engine.opens, 2);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final mode in PlayerControlsMode.values) {
    for (final (content, target) in <(String, ContentPlaybackTarget?)>[
      ('video', null),
      ('pgc', const PgcPlaybackTarget('12', cid: '123')),
      ('live', const LivePlaybackTarget('12')),
      ('offline', const OfflinePlaybackTarget('local-task')),
    ]) {
      testWidgets(
        'small window retains transport and groups tools for $content ${mode.name}',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1400, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          var settings = AppSettings(playerControlsMode: mode);
          var toggles = 0;
          var nextCalls = 0;
          var infoToggles = 0;
          await tester.pumpWidget(
            PlaybackInfoScope(
              showInfo: true,
              tooltip: '收起播放信息',
              onToggle: () => infoToggles++,
              child: StatefulBuilder(
                builder: (context, setState) => _app(
                  session,
                  window,
                  settings,
                  width: 320,
                  textScale: 2,
                  target: target,
                  onBack: () {},
                  onHome: () {},
                  showNavigationInPlayer: true,
                  nextPart: () => nextCalls++,
                  composer: (_) => const TextField(key: Key('small-editor')),
                  overlay: (_) => const Text('画面弹幕'),
                  onToggleComments: () => setState(() {
                    toggles++;
                    settings = settings.copyWith(
                      danmakuEnabled: !settings.danmakuEnabled,
                    );
                  }),
                ),
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          final generation = session.sourceGeneration;
          if (!session.isLive) {
            engine._emit(
              engine.currentSnapshot.copyWith(
                duration: const Duration(hours: 1),
              ),
            );
          }
          await session.seek(const Duration(seconds: 35));
          await _pumpFrames(tester);
          var position = session.snapshots.value.position;
          void expectAllControls() {
            expect(
              find.descendant(
                of: find.byKey(const ValueKey('player-controls')),
                matching: find.byType(IconButton),
              ),
              findsNWidgets(target is OfflinePlaybackTarget ? 5 : 6),
            );
            expect(
              findMaterialTooltip('重新加载直播').hitTestable(),
              session.isLive ? findsOneWidget : findsNothing,
            );
            for (final key in ['player-back', 'player-home']) {
              expect(find.byKey(ValueKey(key)).hitTestable(), findsOneWidget);
            }
            final top = find.byKey(
              const ValueKey('player-control-title-layer'),
            );
            for (final tooltip in [
              if (content != 'offline') '投屏',
              if (session.canListen) '听视频',
              '播放配置',
              '更多播放选项',
            ]) {
              final button = findMaterialTooltip(tooltip).hitTestable();
              expect(
                find.descendant(of: top, matching: button),
                findsOneWidget,
              );
              expect(
                tester.getBottomLeft(button).dy,
                lessThan(
                  tester
                      .getTopLeft(
                        find.byKey(const ValueKey('small-window-control-row')),
                      )
                      .dy,
                ),
              );
            }
            final next = find.byKey(const ValueKey('player-next-episode'));
            if (!session.isLive && target is! OfflinePlaybackTarget) {
              expect(next.hitTestable(), findsOneWidget);
              expect(
                tester.getTopLeft(next).dx,
                tester
                    .getTopRight(
                      findMaterialTooltip(
                        session.snapshots.value.desiredPlaying
                            ? '暂停（空格）'
                            : '播放（空格）',
                      ),
                    )
                    .dx,
              );
            } else {
              expect(next, findsNothing);
            }
            final time = session.isLive
                ? find.text('直播中')
                : find.textContaining(' / 1:00:00');
            expect(time, findsOneWidget);
            expect(
              tester.renderObject<RenderParagraph>(time).didExceedMaxLines,
              isFalse,
            );
            expect(find.byKey(const Key('small-editor')), findsNothing);
            final hiddenEditor = find.descendant(
              of: find.byKey(const Key('small-editor'), skipOffstage: false),
              matching: find.byType(EditableText, skipOffstage: false),
            );
            expect(
              tester
                  .widget<EditableText>(hiddenEditor)
                  .focusNode
                  .canRequestFocus,
              isFalse,
            );
            expect(findMaterialTooltip('发送弹幕'), findsOneWidget);
            expect(findMaterialTooltip('发送弹幕').hitTestable(), findsOneWidget);
            expect(findMaterialTooltip('字幕'), findsNothing);
            expect(findMaterialTooltip('更多播放选项'), findsOneWidget);
            expect(find.byIcon(Icons.more_horiz), findsOneWidget);
            expect(
              findMaterialTooltip('听视频').hitTestable(),
              session.canListen ? findsOneWidget : findsNothing,
            );
            expect(findMaterialTooltip('全屏（F）').hitTestable(), findsOneWidget);
            expect(
              find
                  .byKey(const ValueKey('playback-timeline-slider'))
                  .hitTestable(),
              session.isLive ? findsNothing : findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }

          expectAllControls();
          if (!session.isLive && target is! OfflinePlaybackTarget) {
            await tester.tap(find.byKey(const ValueKey('player-next-episode')));
            await _pumpFrames(tester);
            expect(nextCalls, 1);
          }
          await tester.tap(findMaterialTooltip('暂停（空格）'));
          await _pumpFrames(tester);
          expect(session.snapshots.value.desiredPlaying, isFalse);
          await tester.tap(findMaterialTooltip('播放（空格）'));
          await _pumpFrames(tester);
          expect(session.snapshots.value.desiredPlaying, isTrue);
          await tester.tap(findMaterialTooltip('关闭弹幕'));
          await _pumpFrames(tester);
          expect(find.text('画面弹幕'), findsNothing);
          await tester.tap(findMaterialTooltip('开启弹幕'));
          await _pumpFrames(tester);
          expect(find.text('画面弹幕'), findsOneWidget);
          expect(toggles, 2);
          await session.pause();
          await _pumpFrames(tester);
          if (!session.isLive) {
            final seeks = engine.seeks;
            await tester.drag(
              find.byKey(const ValueKey('playback-timeline-slider')),
              const Offset(80, 0),
            );
            await _pumpFrames(tester);
            expect(engine.seeks, seeks + 1);
            expect(session.snapshots.value.position, greaterThan(position));
            expect(session.snapshots.value.desiredPlaying, isFalse);
            position = session.snapshots.value.position;
          }
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isTrue);
          if (!session.isLive) {
            expect(
              tester
                  .renderObject<RenderParagraph>(
                    find.textContaining(' / 1:00:00'),
                  )
                  .didExceedMaxLines,
              isFalse,
            );
          }
          expect(findMaterialTooltip('音量'), findsOneWidget);
          expect(find.byKey(const Key('small-editor')), findsOneWidget);
          expect(session.snapshots.value.desiredPlaying, isFalse);
          await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isFalse);
          expectAllControls();
          expect(session.snapshots.value.position, position);
          expect(session.sourceGeneration, generation);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          if (mode == PlayerControlsMode.dynamic) {
            await tester.pump(const Duration(seconds: 3));
            await tester.pump(const Duration(milliseconds: 216));
          } else {
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
          }
          expect(
            find.byKey(const ValueKey('player-collapsed-progress')),
            session.isLive ? findsNothing : findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final width in [320.0, 1200.0]) {
    for (final fullscreen in [false, true]) {
      for (final mode in PlayerControlsMode.values) {
        testWidgets(
          'top settings open and save at $width fullscreen=$fullscreen ${mode.name}',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, 800);
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final engine = _FakeEngine();
            final session = _session(engine);
            final settings = _Settings()
              ..value = AppSettings(playerControlsMode: mode);
            addTearDown(session.close);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                settings.value,
                width: width,
                textScale: 2,
                settingsRepository: settings,
              ),
            );
            await _pumpFrames(tester);
            await _showControls(tester);
            if (fullscreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            await session.pause();
            await session.seek(const Duration(seconds: 35));
            final generation = session.sourceGeneration;
            for (final (index, title) in const [
              (0, '播放配置'),
              (1, '弹幕配置'),
              (2, '字幕样式'),
              (3, '空降助手'),
            ]) {
              if (index == 3) {
                await tester.tap(findMaterialTooltip('播放配置'));
                await tester.pumpAndSettle();
                final tab = find.widgetWithText(Tab, '空降助手');
                await tester.ensureVisible(tab);
                await tester.pumpAndSettle();
                await tester.tap(tab);
              } else {
                final smallWindow = find
                    .byKey(const ValueKey('small-window-control-row'))
                    .evaluate()
                    .isNotEmpty;
                if (smallWindow && index != 0) {
                  await tester.tap(findMaterialTooltip('更多播放选项'));
                  await tester.pumpAndSettle();
                  final option = find.widgetWithText(ListTile, title);
                  await tester.ensureVisible(option);
                  await tester.pumpAndSettle();
                  await tester.tap(option);
                } else {
                  final button = findMaterialTooltip(title).hitTestable();
                  expect(
                    find.descendant(
                      of: find.byKey(
                        const ValueKey('player-control-title-layer'),
                      ),
                      matching: button,
                    ),
                    findsOneWidget,
                  );
                  await tester.tap(button);
                }
              }
              await tester.pumpAndSettle();
              await tester.pump(const Duration(seconds: 6));
              expect(find.text('播放器设置'), findsOneWidget);
              expect(
                DefaultTabController.of(tester.element(find.byType(TabBar)))
                    .index,
                index,
              );
              if (index == 0) {
                final previous = settings.value;
                for (final label in ['自动播放', '精选／上下滑自动播放']) {
                  final toggle = find.widgetWithText(SwitchListTile, label);
                  await tester.scrollUntilVisible(
                    toggle,
                    150,
                    scrollable: find.descendant(
                      of: find.byType(Dialog),
                      matching: find.byWidgetPredicate(
                        (widget) =>
                            widget is Scrollable &&
                            widget.axisDirection == AxisDirection.down,
                      ),
                    ),
                  );
                  await Scrollable.ensureVisible(
                    tester.element(toggle),
                    alignment: .5,
                  );
                  await tester.pumpAndSettle();
                  await tester.tap(toggle);
                  await tester.pumpAndSettle();
                  expect(settings.value.autoPlay, !previous.autoPlay);
                  expect(
                    settings.value.featuredAutoPlay,
                    label == '自动播放'
                        ? previous.featuredAutoPlay
                        : !previous.featuredAutoPlay,
                  );
                }
              }
              await tester.tap(findMaterialTooltip('关闭'));
              await tester.pumpAndSettle();
              if (findMaterialTooltip('关闭更多播放选项').evaluate().isNotEmpty) {
                await tester.tap(findMaterialTooltip('关闭更多播放选项'));
                await tester.pumpAndSettle();
              }
              expect(findMaterialTooltip('播放配置').hitTestable(), findsOneWidget);
              expect(tester.takeException(), isNull);
            }
            expect(session.sourceGeneration, generation);
            expect(engine.opens, 1);
            expect(
              engine.currentSnapshot.position,
              const Duration(seconds: 35),
            );
            expect(engine.currentSnapshot.desiredPlaying, isFalse);
            expect(engine.maxSurfaces, 1);
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
          },
        );
      }
    }
  }

  for (final mode in PlayerControlsMode.values) {
    testWidgets(
      'small window drawer subtitle and listening work in ${mode.name} mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 1000);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine, repository: _MenuRepository());
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            AppSettings(playerControlsMode: mode),
            width: 320,
            textScale: 2,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        await session.seek(const Duration(seconds: 35));
        await session.setRate(1.5);
        await session.setVolume(31);
        await _pumpFrames(tester);
        final generation = session.sourceGeneration;
        for (final tooltip in ['听视频', '关闭弹幕', '全屏（F）']) {
          expect(findMaterialTooltip(tooltip), findsOneWidget);
        }
        expect(findMaterialTooltip('更多播放选项'), findsOneWidget);
        await tester.tap(findMaterialTooltip('更多播放选项'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ExpansionTile, '字幕'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(seconds: 6));
        await tester.tap(find.widgetWithText(ListTile, '中文 · AI'));
        await _pumpFrames(tester);
        expect(session.selectedSubtitle, 0);
        expect(find.text('字幕回归'), findsOneWidget);
        expect(
          tester
              .widget<ListTile>(find.widgetWithText(ListTile, '中文 · AI'))
              .selected,
          isTrue,
        );
        await tester.tap(find.widgetWithText(ListTile, 'English · AI 翻译'));
        await _pumpFrames(tester);
        expect(session.selectedSubtitle, 1);
        await tester.tap(find.widgetWithText(ListTile, '关闭字幕'));
        await _pumpFrames(tester);
        expect(session.selectedSubtitle, -1);
        expect(find.text('字幕回归'), findsNothing);
        expect(session.sourceGeneration, generation);
        expect(engine.opens, 1);

        await tester.tap(findMaterialTooltip('关闭更多播放选项'));
        await tester.pumpAndSettle();
        await tester.tap(findMaterialTooltip('听视频'));
        await _pumpFrames(tester);
        expect(session.audioOnly, isTrue);
        expect(find.byType(VideoSurface), findsNothing);
        expect(
          find.byKey(const ValueKey('audio-return-video')),
          findsOneWidget,
        );
        expect(engine.currentSnapshot.position, const Duration(seconds: 35));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.volume, 31);
        await tester.tap(find.byKey(const ValueKey('audio-return-video')));
        await _pumpFrames(tester);
        await _showControls(tester);
        expect(session.audioOnly, isFalse);
        expect(find.byType(VideoSurface), findsOneWidget);
        expect(findMaterialTooltip('听视频').hitTestable(), findsOneWidget);
        expect(engine.currentSnapshot.position, const Duration(seconds: 35));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('live sidebar edge follows dynamic controls and holds on hover', (
    tester,
  ) async {
    final session = _session(_FakeEngine());
    addTearDown(session.close);
    await tester.pumpWidget(
      PlaybackInfoScope(
        showInfo: true,
        hasEdgeToggle: true,
        tooltip: '收起直播信息',
        onToggle: () {},
        child: _app(
          session,
          _FakeWindowService(),
          AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
          target: const LivePlaybackTarget('12'),
        ),
      ),
    );
    await _pumpFrames(tester);
    final edge = findMaterialTooltip('收起右侧信息栏');
    final controls = find.byKey(const ValueKey('player-controls'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(-10, -10));
    await mouse.moveTo(tester.getCenter(edge));
    await tester.pump(const Duration(seconds: 3));
    expect(edge.hitTestable(), findsOneWidget);
    expect(controls.hitTestable(), findsOneWidget);
    await mouse.moveTo(_surfacePoint(tester));
    await tester.pump(const Duration(milliseconds: 2500));
    expect(edge.hitTestable(), findsNothing);
    expect(controls.hitTestable(), findsNothing);
    await tester.pump(const Duration(milliseconds: 216));
    expect(edge, findsNothing);
    await mouse.moveTo(_surfacePoint(tester) + const Offset(5, 0));
    await tester.pump();
    expect(edge.hitTestable(), findsOneWidget);
    await mouse.moveTo(const Offset(-10, -10));
    await tester.pumpAndSettle();
    expect(edge, findsNothing);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'portrait controls use the same width budget with and without fullscreen scale=$scale',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        _usePhoneDisplay(tester);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        addTearDown(session.close);
        await tester.pumpWidget(
          PlaybackInfoScope(
            showInfo: false,
            tooltip: '展开视频信息',
            onToggle: () {},
            child: _app(
              session,
              window,
              const AppSettings.defaults(),
              theme: BiliTheme.light().copyWith(
                platform: TargetPlatform.android,
              ),
              playerHeight: 500,
              textScale: scale,
              nextPart: () {},
              composer: (_) => const SizedBox(height: 36, child: TextField()),
            ),
          ),
        );
        await _pumpFrames(tester);
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1080, 1920),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);

        final bar = find.byKey(const ValueKey('small-window-control-row'));
        final header = find.byKey(const ValueKey('player-control-title-layer'));
        final more = findMaterialTooltip('更多播放选项');
        final horizontal = find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              axisDirectionToAxis(widget.axisDirection) == Axis.horizontal,
        );
        List<double> positions(bool fullscreen) {
          expect(bar, findsOneWidget);
          expect(more, findsOneWidget);
          expect(
            find.descendant(of: header, matching: more.hitTestable()),
            findsOneWidget,
          );
          for (final region in [header, bar]) {
            expect(
              find.descendant(of: region, matching: horizontal),
              findsNothing,
            );
          }
          final time = find.byKey(const ValueKey('player-time-label'));
          final actions = [
            findMaterialTooltip('暂停（空格）'),
            findMaterialTooltip('下一集'),
            time,
            findMaterialTooltip('发送弹幕'),
            findMaterialTooltip('关闭弹幕'),
            findMaterialTooltip(fullscreen ? '返回播放页并展开信息' : '展开视频信息'),
            findMaterialTooltip(fullscreen ? '退出全屏（Esc）' : '全屏（F）'),
          ];
          final xs = <double>[];
          for (final action in actions) {
            expect(find.descendant(of: bar, matching: action), findsOneWidget);
            if (action != time) {
              expect(action.hitTestable(), findsOneWidget);
            }
            xs.add(tester.getCenter(action).dx);
          }
          expect(xs, orderedEquals([...xs]..sort()));
          return xs;
        }

        final inline = positions(false);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        expect(window.orientations.last, FullScreenOrientation.portrait);
        expect(positions(true), inline);
        expect(findMaterialTooltip('锁定播放控件').hitTestable(), findsOneWidget);
        var previous = <String>{};
        for (final width in [
          320.0,
          360.0,
          390.0,
          452.0,
          453.0,
          500.0,
          550.0,
          700.0,
        ]) {
          tester.view.physicalSize = Size(width, 844);
          await _pumpFrames(tester);
          final direct = <String>{};
          for (final label in ['清晰度', '播放速度']) {
            final button = findMaterialTooltip(label);
            if (button.evaluate().isNotEmpty) {
              expect(button.hitTestable(), findsOneWidget);
              direct.add(label);
            }
          }
          expect(direct, containsAll(previous), reason: 'width=$width');
          previous = direct;
          if (bar.evaluate().isNotEmpty) {
            expect(
              find.descendant(of: bar, matching: horizontal),
              findsNothing,
            );
            await tester.tap(more);
            await tester.pumpAndSettle();
            for (final label in ['清晰度', '播放速度']) {
              expect(
                find.widgetWithText(ExpansionTile, label),
                direct.contains(label) ? findsNothing : findsOneWidget,
              );
            }
            await tester.tap(findMaterialTooltip('关闭更多播放选项'));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
        }
        if (scale == 1) expect(previous, containsAll(['清晰度', '播放速度']));
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'compact toolbar moves the editor to More when even the send button cannot fit',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        PlaybackInfoScope(
          showInfo: false,
          tooltip: '展开视频信息',
          onToggle: () {},
          child: _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: 240,
            playerHeight: 300,
            nextPart: () {},
            composer: (_) => const TextField(),
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      expect(findMaterialTooltip('发送弹幕'), findsNothing);
      expect(findMaterialTooltip('全屏（F）').hitTestable(), findsOneWidget);
      await tester.tap(findMaterialTooltip('更多播放选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '发送弹幕'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('player-danmaku-dialog')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-more-dialog')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final width in [320.0, 999.0, 1440.0]) {
    testWidgets('video info button stays left of fullscreen at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            settingsRepositoryProvider.overrideWithValue(_Settings()),
            videoDetailProvider(_detail.summary.id)
                .overrideWith((_) => _detail),
            relatedVideosProvider(_detail.summary.id)
                .overrideWith((_) => const []),
            videoTagsProvider(_detail.summary.id).overrideWith((_) => const []),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: VideoScreen(
                id: _detail.summary.id,
                playerBuilder: (_, detail, part) => PlaybackPanel(
                  detail: detail,
                  part: part,
                  settings: const AppSettings.defaults(),
                  onToggleComments: () {},
                  window: window,
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      await session.pause();
      final generation = session.sourceGeneration;
      final sidebar = find.byType(PlaybackSidebarToggle);
      final fullscreen = findMaterialTooltip('全屏（F）');
      final collapseEdge = findMaterialTooltip('收起右侧信息栏');
      final expandEdge = findMaterialTooltip('展开右侧信息栏');
      void expectAdjacent(Finder button) {
        expect(sidebar.hitTestable(), findsOneWidget);
        expect(tester.getCenter(sidebar).dy, tester.getCenter(button).dy);
        expect(tester.getTopRight(sidebar).dx, tester.getTopLeft(button).dx);
      }

      expect(collapseEdge, findsNothing);
      await _showControls(tester);
      expectAdjacent(fullscreen);
      if (width >= 1000) {
        final player = tester.getRect(find.byType(PlaybackPanel));
        expect(tester.getRect(collapseEdge).centerRight, player.centerRight);
        expect(tester.getSize(collapseEdge), const Size(36, 56));
        await tester.pump(const Duration(seconds: 5));
        expect(sidebar.hitTestable(), findsNothing);
        expect(collapseEdge.hitTestable(), findsNothing);
        await tester.pump(const Duration(milliseconds: 216));
        expect(collapseEdge, findsNothing);
        await _showControls(tester);
        expect(collapseEdge.hitTestable(), findsOneWidget);
      } else {
        expect(collapseEdge, findsNothing);
      }
      expect(
        find.descendant(
          of: sidebar,
          matching: find.byIcon(Icons.zoom_out_map_rounded),
        ),
        findsOneWidget,
      );
      await tester.tap(findMaterialTooltip('收起视频信息'));
      await _pumpFrames(tester);
      expect(find.byType(PlaybackInfoTabs), findsNothing);
      if (width >= 1000) {
        await _showControls(tester);
        final edgeCenter = tester.getCenter(expandEdge);
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
        expect(sidebar.hitTestable(), findsNothing);
        expect(expandEdge, findsNothing);
        await tester.tapAt(edgeCenter);
        await _pumpSurfaceTap(tester);
        expect(find.byType(PlaybackInfoTabs), findsNothing);
        expect(expandEdge.hitTestable(), findsOneWidget);
        await tester.tap(expandEdge);
        await _pumpFrames(tester);
        expect(find.byType(PlaybackInfoTabs), findsOneWidget);
        await _showControls(tester);
        expect(findMaterialTooltip('收起视频信息').hitTestable(), findsOneWidget);
        await tester.tap(collapseEdge);
        await _pumpFrames(tester);
      } else {
        expect(expandEdge, findsNothing);
      }
      await _showControls(tester);
      expectAdjacent(fullscreen);
      expect(
        find.descendant(
          of: sidebar,
          matching: find.byIcon(Icons.zoom_in_map_rounded),
        ),
        findsOneWidget,
      );
      if (width < 600) {
        await tester.tap(findMaterialTooltip('更多播放选项'));
        await tester.pumpAndSettle();
        final close = findMaterialTooltip('关闭更多播放选项');
        expect(close.hitTestable(), findsOneWidget);
        expect(find.text('重新加载').hitTestable(), findsOneWidget);
        await tester.tap(close);
        await tester.pumpAndSettle();
        expect(find.byType(PlaybackInfoTabs), findsNothing);
      }
      await tester.tap(fullscreen);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      await _showControls(tester);
      expect(expandEdge.hitTestable(), findsNothing);
      expectAdjacent(find.widgetWithIcon(IconButton, Icons.fullscreen_exit));
      await tester.tap(findMaterialTooltip('返回播放页并展开信息'));
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(
        tester.widget<PlaybackInfoTabs>(find.byType(PlaybackInfoTabs)).value,
        1,
      );
      expect(session.sourceGeneration, generation);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    });
  }

  for (final mode in PlayerControlsMode.values) {
    for (final (content, target) in <(String, ContentPlaybackTarget?)>[
      ('video', null),
      ('pgc', const PgcPlaybackTarget('12', cid: '123')),
      ('live', const LivePlaybackTarget('12')),
      ('offline', const OfflinePlaybackTarget('local-task')),
    ]) {
      testWidgets(
        '${mode.name} controls start with the expected visibility for $content',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              AppSettings(playerControlsMode: mode),
              target: target,
            ),
          );
          await _pumpFrames(tester);
          final controls = find.byKey(const ValueKey('player-controls'));
          expect(
            controls,
            mode == PlayerControlsMode.click ? findsNothing : findsOneWidget,
          );
          if (mode == PlayerControlsMode.click) {
            final playing = engine.currentSnapshot.desiredPlaying;
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
            expect(controls.hitTestable(), findsOneWidget);
            expect(engine.currentSnapshot.desiredPlaying, playing);
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
            expect(controls.hitTestable(), findsOneWidget);
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
            expect(controls, findsNothing);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await _pumpFrames(tester);
            expect(controls, findsNothing);
            expect(engine.opens, 1);
            expect(engine.maxSurfaces, 1);
          }
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  testWidgets('click controls stay hidden while preparing the video', (
    tester,
  ) async {
    final gate = Completer<void>();
    final session = _session(
      _FakeEngine(),
      repository: _FakePlaybackRepository(gate),
    );
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    expect(find.text('正在准备音视频…'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-controls')), findsNothing);
    gate.complete();
    await _pumpFrames(tester);
    expect(find.text('正在准备音视频…'), findsNothing);
    expect(find.byKey(const ValueKey('player-controls')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final fullscreen in [false, true]) {
    for (final controlsVisible in [true, false]) {
      testWidgets(
        'picture seek holds its target until confirmed (fullscreen: $fullscreen, controls: $controlsVisible)',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          final composition = _PaintCountingComposition();
          await tester.pumpWidget(
            VideoCompositionScope(
              adapter: composition,
              child: _app(
                session,
                _FakeWindowService(),
                const AppSettings.defaults().copyWith(
                  danmakuEnabled: false,
                  fullscreenSwipeControls: false,
                  playerControlsMode: PlayerControlsMode.click,
                ),
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          if (controlsVisible) {
            await session.pause();
          } else if (!session.snapshots.value.desiredPlaying) {
            await session.togglePlaying();
          }
          await session.seek(const Duration(seconds: 30));
          await _pumpFrames(tester);
          if (!controlsVisible) {
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
          }
          final picture = tester.getRect(
            find.byKey(const ValueKey('player-surface-tap-target')),
          );
          final before = engine.currentSnapshot;
          final seeks = engine.seeks;
          final opens = engine.opens;
          final paints = composition.paints;
          final drag = await tester.startGesture(
            picture.topLeft + Offset(picture.width * .3, picture.height * .35),
          );
          for (var i = 0; i < 10; i++) {
            await drag.moveBy(Offset(picture.width * .02, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          final seekControls = tester.widget<PlayerSeekControls>(
            find.byType(PlayerSeekControls),
          );
          expect(seekControls.enabled, isTrue);
          expect(
            seekControls.preview.value,
            const Duration(milliseconds: 43400),
            reason:
                'picture $picture; duration ${seekControls.duration}; foreground ${tester.binding.lifecycleState}; phase ${engine.currentSnapshot.phase}',
          );
          expect(find.text('00:43 / 03:00'), findsOneWidget);
          expect(
            find.byKey(const ValueKey('player-swipe-seek-preview')),
            findsOneWidget,
          );
          expect(engine.currentSnapshot.position, before.position);
          expect(engine.seeks, seeks);
          expect(engine.currentSnapshot.volume, before.volume);
          expect(engine.currentSnapshot.rate, before.rate);
          expect(engine.currentSnapshot.desiredPlaying, before.desiredPlaying);
          expect(composition.paints, paints);
          if (controlsVisible) {
            expect(
              tester
                  .widget<Slider>(
                    find.byKey(const ValueKey('playback-timeline-slider')),
                  )
                  .value,
              closeTo(43400, 1),
            );
          } else {
            expect(
              tester
                  .widget<LinearProgressIndicator>(
                    find.byKey(const ValueKey('player-collapsed-progress')),
                  )
                  .value,
              closeTo(43.4 / 180, .001),
            );
          }
          final seekGate = Completer<void>();
          addTearDown(() {
            if (!seekGate.isCompleted) seekGate.complete();
          });
          engine.nextSeek = seekGate;
          await drag.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.position, before.position);
          expect(engine.seeks, seeks + 1);
          expect(
            find.byKey(const ValueKey('player-swipe-seek-preview')),
            findsNothing,
          );
          // Old clock samples can still arrive while the backend is seeking.
          engine._emit(
            engine.currentSnapshot.copyWith(
              position: const Duration(seconds: 31),
            ),
          );
          await _pumpFrames(tester);
          if (controlsVisible) {
            expect(
              tester
                  .widget<Slider>(
                    find.byKey(const ValueKey('playback-timeline-slider')),
                  )
                  .value,
              closeTo(43400, 1),
            );
          } else {
            expect(
              tester
                  .widget<LinearProgressIndicator>(
                    find.byKey(const ValueKey('player-collapsed-progress')),
                  )
                  .value,
              closeTo(43.4 / 180, .001),
            );
          }
          seekGate.complete();
          await _pumpFrames(tester);
          expect(
            engine.currentSnapshot.position,
            const Duration(milliseconds: 43400),
          );
          expect(engine.seeks, seeks + 1);
          expect(engine.opens, opens);
          expect(engine.currentSnapshot.desiredPlaying, before.desiredPlaying);
          expect(
            find.byKey(const ValueKey('player-swipe-seek-preview')),
            findsNothing,
          );
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final fullscreen in [false, true]) {
    for (final playing in [false, true]) {
      for (final firstInput in ['picture', 'timeline']) {
        testWidgets(
          'successive picture seeks accumulate from the latest target (fullscreen: $fullscreen, playing: $playing, first: $firstInput)',
          (tester) async {
            final engine = _FakeEngine();
            final session = _session(engine);
            addTearDown(session.close);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                const AppSettings.defaults().copyWith(
                  playerControlsMode: PlayerControlsMode.click,
                ),
              ),
            );
            await _pumpFrames(tester);
            await _showControls(tester);
            if (fullscreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            if (playing != session.snapshots.value.desiredPlaying) {
              await session.togglePlaying();
            }
            await session.seek(const Duration(seconds: 30));
            await _pumpFrames(tester);
            final picture = tester.getRect(
              find.byKey(const ValueKey('player-surface-tap-target')),
            );
            final start =
                picture.topLeft +
                Offset(picture.width * .3, picture.height * .35);
            final gates = List.generate(3, (_) => Completer<void>());
            addTearDown(() {
              for (final gate in gates) {
                if (!gate.isCompleted) gate.complete();
              }
            });
            final seeks = engine.seeks;
            final firstTarget = firstInput == 'picture'
                ? const Duration(milliseconds: 43400)
                : const Duration(seconds: 90);
            engine.nextSeek = gates[0];
            if (firstInput == 'picture') {
              final first = await tester.startGesture(start);
              await first.moveBy(Offset(picture.width * .2, 0));
              await first.up();
            } else {
              await tester.tapAt(
                tester
                    .getRect(
                      find.byKey(const ValueKey('playback-timeline-slider')),
                    )
                    .center,
              );
            }
            await _pumpFrames(tester);
            expect(engine.seeks, seeks + 1);
            expect(
              engine.currentSnapshot.position,
              const Duration(seconds: 30),
            );

            final second = await tester.startGesture(start);
            await second.moveBy(Offset(picture.width * .2, 0));
            await tester.pump();
            final controls = tester.widget<PlayerSeekControls>(
              find.byType(PlayerSeekControls),
            );
            final secondTarget =
                firstTarget + const Duration(milliseconds: 13400);
            expect(controls.preview.value, secondTarget);
            gates[0].complete();
            await _pumpFrames(tester);
            expect(controls.preview.value, secondTarget);
            engine.nextSeek = gates[1];
            await second.up();
            await _pumpFrames(tester);

            // Cancelling an uncommitted drag must retain the session's target.
            final cancelled = await tester.startGesture(start);
            await cancelled.moveBy(Offset(picture.width * .1, 0));
            await cancelled.cancel();
            await _pumpFrames(tester);
            expect(controls.preview.value, isNull);
            expect(engine.seeks, seeks + 2);

            final third = await tester.startGesture(start);
            await third.moveBy(Offset(-picture.width * .1, 0));
            await tester.pump();
            final thirdTarget =
                secondTarget - const Duration(milliseconds: 6700);
            expect(controls.preview.value, thirdTarget);
            engine.nextSeek = gates[2];
            await third.up();
            gates[1].complete();
            await _pumpFrames(tester);
            expect(controls.preview.value, thirdTarget);
            gates[2].complete();
            await _pumpFrames(tester);
            expect(controls.preview.value, isNull);
            expect(engine.currentSnapshot.position, thirdTarget);

            // Once confirmed, a new gesture follows the advancing real clock.
            engine._emit(
              engine.currentSnapshot.copyWith(
                position: thirdTarget + const Duration(seconds: 1),
              ),
            );
            final fourth = await tester.startGesture(start);
            await fourth.moveBy(Offset(picture.width * .1, 0));
            await fourth.up();
            await _pumpFrames(tester);
            expect(
              engine.currentSnapshot.position,
              thirdTarget + const Duration(milliseconds: 7700),
            );
            expect(engine.seeks, seeks + 4);
            expect(engine.opens, 1);
            expect(engine.currentSnapshot.desiredPlaying, playing);
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final fullscreen in [false, true]) {
    for (final playing in [false, true]) {
      testWidgets(
        'timeline click keeps target and state until confirmation (fullscreen: $fullscreen, playing: $playing)',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              const AppSettings.defaults().copyWith(
                playerControlsMode: PlayerControlsMode.click,
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          if (playing != session.snapshots.value.desiredPlaying) {
            await session.togglePlaying();
          }
          await session.seek(const Duration(seconds: 30));
          await _pumpFrames(tester);
          final timeline = find.byType(PlaybackTimelineBar);
          final state = tester.state(timeline);
          final slider = find.byKey(const ValueKey('playback-timeline-slider'));
          final track = tester.getRect(slider);
          final opens = engine.opens;
          final seeks = engine.seeks;
          final gate = Completer<void>();
          addTearDown(() {
            if (!gate.isCompleted) gate.complete();
          });
          engine.nextSeek = gate;
          final click = await tester.startGesture(
            Offset(track.left + track.width * .7, track.center.dy),
            kind: PointerDeviceKind.mouse,
          );
          await tester.pump();
          final target = tester.widget<Slider>(slider).value.roundToDouble();
          expect(target, greaterThan(100000));
          expect(engine.seeks, seeks);
          await click.up();
          await _pumpFrames(tester);
          expect(engine.seeks, seeks + 1);
          expect(tester.state(timeline), same(state));
          expect(tester.widget<Slider>(slider).value, target);

          engine._emit(
            engine.currentSnapshot.copyWith(
              position: const Duration(seconds: 31),
              phase: PlaybackPhase.buffering,
              isSeeking: true,
              isBuffering: true,
            ),
          );
          await _pumpFrames(tester);
          expect(tester.state(timeline), same(state));
          expect(tester.widget<Slider>(slider).value, target);
          gate.complete();
          await _pumpFrames(tester);
          expect(
            engine.currentSnapshot.position.inMilliseconds,
            target.round(),
          );
          expect(tester.widget<Slider>(slider).value, target);
          engine._emit(
            engine.currentSnapshot.copyWith(
              position:
                  engine.currentSnapshot.position + const Duration(seconds: 1),
              phase: playing ? PlaybackPhase.playing : PlaybackPhase.paused,
              isSeeking: false,
              isBuffering: false,
            ),
          );
          await _pumpFrames(tester);
          expect(tester.state(timeline), same(state));
          expect(tester.widget<Slider>(slider).value, target + 1000);
          expect(engine.opens, opens);
          expect(engine.seeks, seeks + 1);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('a failed timeline seek releases its pending target', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    await session.seek(const Duration(seconds: 30));
    await _pumpFrames(tester);
    final gate = Completer<void>();
    engine.nextSeek = gate;
    final slider = find.byKey(const ValueKey('playback-timeline-slider'));
    await tester.tapAt(tester.getRect(slider).center);
    await _pumpFrames(tester);
    expect(tester.widget<Slider>(slider).value, 90000);
    gate.completeError(
      PlayerFailure(
        PlayerFailureKind.nativePlayback,
        'Seek confirmation timed out',
        engine.currentSnapshot.generation,
      ),
    );
    await _pumpFrames(tester);
    expect(tester.widget<Slider>(slider).value, 30000);
    expect(session.error, 'Seek confirmation timed out');
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('a failed picture seek releases its pending progress', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await session.pause();
    await session.seek(const Duration(seconds: 30));
    await _pumpFrames(tester);
    final seekGate = Completer<void>();
    engine.nextSeek = seekGate;
    final drag = await tester.startGesture(_surfacePoint(tester));
    await drag.moveBy(const Offset(80, 0));
    await drag.up();
    await _pumpFrames(tester);
    final controls = tester.widget<PlayerSeekControls>(
      find.byType(PlayerSeekControls),
    );
    expect(controls.preview.value, isNotNull);
    seekGate.completeError(
      PlayerFailure(
        PlayerFailureKind.nativePlayback,
        'Seek confirmation timed out',
        engine.currentSnapshot.generation,
      ),
    );
    await _pumpFrames(tester);
    expect(controls.preview.value, isNull);
    expect(engine.currentSnapshot.position, const Duration(seconds: 30));
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    expect(session.error, 'Seek confirmation timed out');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final action in ['hide', 'dispose']) {
    testWidgets('$action during a picture drag discards its preview', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final drag = await tester.startGesture(_surfacePoint(tester));
      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('player-swipe-seek-preview')),
        findsOneWidget,
      );
      final seeks = engine.seeks;
      await tester.pumpWidget(
        action == 'hide'
            ? _app(session, window, const AppSettings.defaults(), active: false)
            : const SizedBox(),
      );
      await _pumpFrames(tester);
      await drag.up();
      expect(engine.seeks, seeks);
      if (action == 'hide') {
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        expect(
          tester
              .widget<Slider>(
                find.byKey(const ValueKey('playback-timeline-slider')),
              )
              .value,
          engine.currentSnapshot.position.inMilliseconds.toDouble(),
        );
      }
      expect(
        find.byKey(const ValueKey('player-swipe-seek-preview')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'a source change before the next frame discards the old release',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      final drag = await tester.startGesture(_surfacePoint(tester));
      await drag.moveBy(const Offset(80, 0));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('player-swipe-seek-preview')),
        findsOneWidget,
      );
      await session.retry();
      final seeks = engine.seeks;
      // Release before pumping a frame with the new source generation.
      await drag.up();
      expect(engine.seeks, seeks);
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('player-swipe-seek-preview')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'live picture does not scrub even when the engine reports a duration',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          target: const LivePlaybackTarget('123'),
        ),
      );
      await _pumpFrames(tester);
      final before = engine.currentSnapshot;
      final seeks = engine.seeks;
      await tester.dragFrom(_surfacePoint(tester), const Offset(80, 0));
      await _pumpFrames(tester);
      expect(engine.seeks, seeks);
      expect(engine.currentSnapshot.position, before.position);
      expect(
        find.byKey(const ValueKey('player-swipe-seek-preview')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final fullscreen in [false, true]) {
    for (final (enabled, target) in [
      (true, SwipeVolumeTarget.player),
      (false, SwipeVolumeTarget.player),
      (true, const AppSettings.defaults().swipeVolumeTarget),
    ]) {
      testWidgets(
        'picture swipes adjust brightness and volume (fullscreen: $fullscreen, enabled: $enabled, target: $target)',
        (tester) async {
          final brightnessWrites = _mockWindowBrightness(tester);
          final systemVolume = target == SwipeVolumeTarget.system;
          const channel = MethodChannel('bilisail/system_media_volume');
          final messenger = tester.binding.defaultBinaryMessenger;
          final systemWrites = <double>[];
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'get') return .3;
            expect(call.method, 'set');
            systemWrites.add(call.arguments as double);
            return null;
          });
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              window,
              AppSettings(
                fullscreenSwipeControls: enabled,
                swipeVolumeTarget: target,
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          await session.setVolume(50);
          await _pumpFrames(tester);
          final before = engine.currentSnapshot;
          final opens = engine.opens;
          final picture = tester.getRect(
            find.byKey(const ValueKey('player-surface-tap-target')),
          );
          final delta = picture.height * .1;
          await tester.dragFrom(
            picture.topLeft + Offset(picture.width * .75, picture.height * .4),
            Offset(0, -delta),
          );
          await _pumpFrames(tester);
          final expectedPlayerVolume = enabled && !systemVolume ? 60 : 50;
          expect(
            engine.currentSnapshot.volume,
            closeTo(expectedPlayerVolume, .01),
          );
          expect(
            find.text(systemVolume ? '系统音量 40%' : '音量 60%'),
            enabled ? findsOneWidget : findsNothing,
          );
          if (systemVolume) {
            expect(systemWrites.last, closeTo(.4, .01));
          } else {
            expect(systemWrites, isEmpty);
          }

          await tester.dragFrom(
            picture.topLeft + Offset(picture.width * .25, picture.height * .4),
            Offset(0, delta),
          );
          await _pumpFrames(tester);
          expect(find.text('亮度 50%'), enabled ? findsOneWidget : findsNothing);
          expect(
            find.byKey(const ValueKey('player-brightness-dimmer')),
            findsNothing,
          );
          if (enabled) {
            expect(brightnessWrites.last, closeTo(.5, .01));
          } else {
            expect(brightnessWrites, isEmpty);
          }
          expect(
            engine.currentSnapshot.volume,
            closeTo(expectedPlayerVolume, .01),
          );
          expect(engine.currentSnapshot.desiredPlaying, before.desiredPlaying);
          expect(engine.currentSnapshot.rate, before.rate);
          expect(engine.currentSnapshot.position, before.position);
          expect(engine.opens, opens);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
            await _pumpFrames(tester);
          }
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant({
          TargetPlatform.android,
          TargetPlatform.iOS,
        }),
      );
    }
  }

  for (final fullscreen in [false, true]) {
    for (final visible in [false, true]) {
      testWidgets(
        'phone picture swipes work over interactive video after a rate hold fullscreen=$fullscreen controls=$visible',
        (tester) async {
          final brightnessWrites = _mockWindowBrightness(tester);
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine()..interactiveSurface = true;
          final session = _session(engine);
          final window = _FakeWindowService(desktop: false);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              window,
              const AppSettings.defaults(
                swipeVolumeTarget: SwipeVolumeTarget.player,
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          await session.pause();
          await session.setVolume(50);
          await session.seek(const Duration(seconds: 30));
          await _pumpFrames(tester);
          if (!visible) {
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
          }
          final hold = await _startRateHold(tester);
          expect(engine.currentSnapshot.rate, 2);
          await hold.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1);
          final opens = engine.opens;
          final generation = session.sourceGeneration;
          final picture = tester.getRect(
            find.byKey(const ValueKey('player-surface-tap-target')),
          );
          final start =
              picture.topLeft + Offset(picture.width * .7, picture.height * .4);
          final seeks = engine.seeks;
          Future<void> swipe(Offset start, Offset delta) async {
            final gesture = await tester.startGesture(start);
            for (var i = 0; i < 10; i++) {
              await gesture.moveBy(delta / 10);
              await tester.pump(const Duration(milliseconds: 16));
            }
            await gesture.up();
            await _pumpFrames(tester);
          }

          await swipe(start, Offset(-picture.width * .2, 0));
          await _pumpFrames(tester);
          expect(engine.seeks, seeks + 1);
          expect(
            engine.currentSnapshot.position,
            const Duration(milliseconds: 16600),
          );
          await swipe(start, Offset(picture.width * .2, 0));
          expect(engine.seeks, seeks + 2);
          expect(engine.currentSnapshot.position, const Duration(seconds: 30));
          await swipe(start, Offset(0, -picture.height * .1));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, closeTo(60, .01));
          await swipe(start, Offset(0, picture.height * .1));
          expect(engine.currentSnapshot.volume, closeTo(50, .01));
          await swipe(
            picture.topLeft + Offset(picture.width * .3, picture.height * .4),
            Offset(0, picture.height * .1),
          );
          await _pumpFrames(tester);
          expect(find.text('亮度 50%'), findsOneWidget);
          expect(brightnessWrites.last, closeTo(.5, .01));
          await swipe(
            picture.topLeft + Offset(picture.width * .3, picture.height * .4),
            Offset(0, -picture.height * .1),
          );
          expect(find.text('亮度 60%'), findsOneWidget);
          expect(brightnessWrites.last, closeTo(.6, .01));
          expect(engine.surfaceGestures, 0);
          expect(engine.currentSnapshot.rate, 1);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.position, const Duration(seconds: 30));
          expect(engine.opens, opens);
          expect(engine.maxSurfaces, 1);
          expect(session.sourceGeneration, generation);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  testWidgets(
    'workspace visibility updates player navigation inline and fullscreen without reopening',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      final viewers = _ViewerRepository();
      addTearDown(session.close);
      Widget app(bool show) => _app(
        session,
        window,
        const AppSettings.defaults(),
        viewers: viewers,
        onBack: () {},
        onHome: () {},
        showNavigationInPlayer: show,
      );
      await tester.pumpWidget(app(false));
      await _pumpFrames(tester);
      await _showControls(tester);
      final opens = engine.opens;
      for (final fullscreen in [false, true]) {
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        for (final show in [false, true, false]) {
          await tester.pumpWidget(app(show));
          await _pumpFrames(tester);
          expect(
            find.byKey(const ValueKey('player-back')),
            show ? findsOneWidget : findsNothing,
          );
          expect(
            find.byKey(const ValueKey('player-home')),
            show ? findsOneWidget : findsNothing,
          );
          expect(find.text('92 人正在看'), findsOneWidget);
          expect(engine.opens, opens);
          expect(engine.maxSurfaces, 1);
        }
      }
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'detail failure groups mobile actions and keeps detached window controls',
    (tester) async {
      final pending = Completer<VideoDetail>();
      final id = _detail.summary.id;
      final detached = defaultTargetPlatform == TargetPlatform.macOS;
      var backs = 0, homes = 0;
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            videoDetailProvider(id).overrideWith(
              (_) => pending.isCompleted ? _detail : pending.future,
            ),
            relatedVideosProvider(id).overrideWith((_) => const []),
            videoTagsProvider(id).overrideWith((_) => const []),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PlaybackNavigation(
                replacesWindowButtons: detached,
                mobilePlayback: !detached,
                onBack: () => backs++,
                onHome: () => homes++,
                child: VideoScreen(
                  id: id,
                  playerBuilder: (_, _, _) => const Text('ready'),
                ),
              ),
            ),
          ),
        ),
      );
      final back = detached
          ? find.byKey(const ValueKey('player-back'))
          : find.text('返回');
      final home = detached
          ? find.byKey(const ValueKey('player-home'))
          : find.text('回到主页');
      expect(find.text('正在加载视频详情…'), findsOneWidget);
      expect(back, detached ? findsOneWidget : findsNothing);
      expect(home, detached ? findsOneWidget : findsNothing);
      if (!detached) {
        expect(find.byType(PlaybackNavigationButtons), findsNothing);
      }
      pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(find.text('视频详情加载失败'), findsOneWidget);
      if (!detached) {
        expect(find.byType(PlaybackNavigationButtons), findsNothing);
        final retry = tester.getCenter(find.text('重试'));
        expect(tester.getCenter(back).dy, retry.dy);
        expect(tester.getCenter(home).dy, retry.dy);
        expect(tester.getCenter(back).dx, lessThan(retry.dx));
        expect(tester.getCenter(home).dx, greaterThan(retry.dx));
        // A short split pane and large text must leave every action reachable.
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(260, 180);
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(home).dy,
          greaterThan(tester.getCenter(back).dy),
        );
        await tester.ensureVisible(home);
      }
      await tester.tap(home);
      expect(homes, 1);
      if (!detached) await tester.ensureVisible(back);
      await tester.tap(back);
      expect(backs, 1);
      if (!detached) {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('ready'), findsOneWidget);
      expect(back, findsNothing);
      expect(home, findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  for (final casting in [false, true]) {
    testWidgets(
      'macOS playback window waits for fullscreen exit before Home (casting=$casting)',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        final exit = Completer<void>();
        final window = _DelayedWindow(exitGate: exit)..gate.complete();
        final devices = FakeCastDevices()..found = [castDevice('a')];
        var backs = 0, homes = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              settingsRepositoryProvider.overrideWithValue(_Settings()),
              castMediaRepositoryProvider.overrideWithValue(FakeCastMedia()),
              castDeviceRepositoryFactoryProvider.overrideWithValue(
                () => devices,
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: PlaybackNavigation(
                  replacesWindowButtons: true,
                  onBack: () => backs++,
                  onHome: () => homes++,
                  child: PlaybackPanel(
                    detail: _detail,
                    part: _part,
                    settings: AppSettings(
                      playerControlsMode: PlayerControlsMode.click,
                    ),
                    onToggleComments: () {},
                    window: window,
                  ),
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        final back = find.byKey(const ValueKey('player-back')).hitTestable();
        final home = find.byKey(const ValueKey('player-home')).hitTestable();
        expect(back, findsNothing);
        expect(home, findsNothing);
        await _showControls(tester);
        final opens = engine.opens;
        if (casting) {
          await tester.tap(findMaterialTooltip('投屏'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('客厅电视 a'));
          await tester.pumpAndSettle();
          expect(session.isCastingRemotely, isTrue);
        }
        final fullscreen = findMaterialTooltip(casting ? '全屏' : '全屏（F）');
        expect(tester.getCenter(back).dx, lessThan(tester.getCenter(home).dx));
        await tester.tap(back);
        await tester.pump();
        expect(backs, 1);
        await tester.tap(fullscreen);
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        await tester.tap(home);
        await _pumpFrames(tester);
        expect(window.exitCalls, 1);
        expect(homes, 0);
        exit.complete();
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(homes, 1);
        await tester.tap(fullscreen);
        await _pumpFrames(tester);
        await tester.tap(back);
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(backs, 1);
        expect(homes, 1);
        expect(engine.opens, opens);
        expect(engine.maxSurfaces, 1);
        expect(session.isCastingRemotely, casting);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'Android small window retains top navigation and fullscreen actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      final window = _FakeWindowService();
      var backs = 0;
      var homes = 0;
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          width: 320,
          textScale: 2,
          onBack: () => backs++,
          onHome: () => homes++,
          showNavigationInPlayer: true,
        ),
      );
      await _pumpFrames(tester);
      final back = find.byKey(const ValueKey('player-back'));
      final home = find.byKey(const ValueKey('player-home'));
      expect(back.hitTestable(), findsNothing);
      expect(home.hitTestable(), findsNothing);
      await _showControls(tester);
      expect(
        find.byKey(const ValueKey('small-window-control-row')),
        findsOneWidget,
      );
      final top = find.byKey(const ValueKey('player-control-title-layer'));
      for (final button in [back, home]) {
        expect(find.descendant(of: top, matching: button), findsOneWidget);
        expect(button.hitTestable(), findsOneWidget);
        expect(
          tester.getCenter(button).dy,
          lessThan(tester.getTopLeft(top).dy + 52),
        );
      }
      expect(tester.getTopLeft(back).dx, tester.getTopLeft(top).dx);
      expect(tester.getTopLeft(home).dx, tester.getTopRight(back).dx);
      final opens = engine.opens;
      await tester.tap(back);
      await tester.pump();
      expect(backs, 1);
      await tester.tap(home);
      await tester.pump();
      expect(homes, 1);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.tap(back);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(backs, 1);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.tap(home);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(homes, 2);
      expect(engine.opens, opens);
      expect(engine.maxSurfaces, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'top controls show navigation and viewers without title or skip status',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      var backs = 0;
      var homes = 0;
      final viewers = _ViewerRepository();
      Widget app({bool active = true}) => _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 1200,
        textScale: 2,
        active: active,
        viewers: viewers,
        onBack: () => backs++,
        onHome: () => homes++,
        showNavigationInPlayer: true,
      );
      await tester.pumpWidget(app());
      await _pumpFrames(tester);
      await _showControls(tester);
      final top = find.byKey(const ValueKey('player-control-title-layer'));
      expect(
        find.descendant(of: top, matching: find.text('测试视频')),
        findsNothing,
      );
      expect(find.text('92 人正在看'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('92 人正在看')).textAlign,
        TextAlign.end,
      );
      expect(viewers.reads, ['123']);
      final opens = engine.opens;
      await tester.tap(find.byKey(const ValueKey('player-back')));
      await tester.pump();
      expect(backs, 1);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(find.text('92 人正在看'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-back')));
      await _pumpFrames(tester);
      expect(backs, 1);
      expect(find.byType(Dialog), findsNothing);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const ValueKey('player-home')));
      await _pumpFrames(tester);
      expect(homes, 1);
      expect(find.byType(Dialog), findsNothing);
      expect(engine.opens, opens);
      expect(engine.maxSurfaces, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(app(active: false));
      await _pumpFrames(tester);
      final reads = viewers.reads.length;
      await tester.pump(const Duration(seconds: 60));
      expect(viewers.reads, hasLength(reads));
    },
  );

  testWidgets('detached fullscreen stays on its playback view and fills it', (
    tester,
  ) async {
    const playbackSize = Size(1920, 1080);
    tester.view.display.size = playbackSize;
    addTearDown(tester.view.display.resetSize);
    for (final name in ['bilisail/desktop_window', 'bilisail/text_input']) {
      final channel = MethodChannel(name);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
    }
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final mainWindow = _FakeWindowService();
    final windows = FakeDetachedWindowFactory(tester.view, size: playbackSize);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playbackSessionProvider.overrideWithValue(session)],
        child: InputTestApp(
          home: DesktopPlaybackWindow(
            windowFactory: windows.call,
            onCloseRequested: () {},
            onError: (error) => fail('$error'),
            playback: WorkspacePlaybackWindow(
              theme: BiliTheme.light(),
              shortcuts: const ShortcutSettings.defaults(),
              onBack: () {},
              onClose: () {},
              onActivateBrowser: () {},
              child: Builder(
                builder: (context) => Center(
                  child: SizedBox(
                    width: 640,
                    height: 360,
                    child: PlaybackPanel(
                      detail: _detail,
                      part: _part,
                      settings: const AppSettings.defaults(),
                      onToggleComments: () {},
                      window: WindowServiceScope.maybeOf(context) ?? mainWindow,
                    ),
                  ),
                ),
              ),
            ),
            child: const Scaffold(body: Text('browser window')),
          ),
        ),
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    final panel = tester.element(find.byType(PlaybackPanel));
    final playbackNavigator = Navigator.of(panel);
    final browserNavigator = Navigator.of(
      tester.element(find.text('browser window')),
    );
    final opens = engine.opens;
    for (final dimensions in const [
      VideoDimensions(1080, 1920),
      VideoDimensions(1440, 1080),
    ]) {
      engine._emit(
        engine.currentSnapshot.copyWith(videoDimensions: dimensions),
      );
      await tester.pump();
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      final fullscreen = tester.element(find.byType(Dialog));
      expect(View.of(fullscreen).viewId, windows.lastWindow!.viewId);
      expect(Navigator.of(fullscreen), same(playbackNavigator));
      expect(browserNavigator.canPop(), isFalse);
      expect(playbackNavigator.canPop(), isTrue);
      final surface = find.byKey(const ValueKey('player-surface-tap-target'));
      final controls = find.byKey(const ValueKey('player-controls'));
      expect(tester.getRect(surface), Offset.zero & playbackSize);
      expect(
        tester.getRect(find.byType(DanmakuOverlay)),
        Offset.zero & playbackSize,
      );
      expect(tester.getSize(controls).width, playbackSize.width);
      expect(
        tester.getSize(find.byType(PlaybackTimelineBar)).width,
        playbackSize.width,
      );
      expect(MediaQuery.sizeOf(fullscreen), playbackSize);
      expect(engine.opens, opens);
      expect(engine.activeSurfaces, 1);
      expect(engine.maxSurfaces, 1);
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      expect(playbackNavigator.canPop(), isFalse);
      expect(tester.element(find.byType(PlaybackPanel)), same(panel));
    }
    expect(windows.creationCount, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final (controlsVisible, fullScreen) in [
    for (final controls in [true, false])
      for (final fullscreen in [false, true]) (controls, fullscreen),
  ]) {
    testWidgets('progress repaint stays inside HUD: controls $controlsVisible, '
        'fullscreen $fullScreen', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine, repository: _MenuRepository());
      addTearDown(session.close);
      final composition = _PaintCountingComposition();
      await tester.pumpWidget(
        VideoCompositionScope(
          adapter: composition,
          child: _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults().copyWith(
              danmakuEnabled: false,
              playerControlsMode: PlayerControlsMode.click,
            ),
            width: 1200,
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.selectSubtitle(0);
      await _pumpFrames(tester);
      if (fullScreen) {
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
      }
      if (!controlsVisible) {
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
      }
      final before = composition.paints;
      for (var i = 1; i <= 12; i++) {
        engine._emit(
          engine.currentSnapshot.copyWith(
            position: Duration(milliseconds: i * 250),
            buffered: Duration(seconds: 30 + i),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      if (controlsVisible) {
        expect(find.text('00:03 / 03:00'), findsOneWidget);
      } else {
        final progress = tester.widget<LinearProgressIndicator>(
          find.byKey(const ValueKey('player-collapsed-progress')),
        );
        expect(progress.value, closeTo(3 / 180, .0001));
      }
      expect(composition.paints - before, 0);
      expect(find.text('字幕回归'), findsOneWidget);
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(minutes: 3)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('字幕回归'), findsNothing);
      expect(composition.paints - before, 0);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final fullScreen in [false, true]) {
    testWidgets(
      'position ticks retain control decoration: fullscreen $fullScreen',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults().copyWith(danmakuEnabled: false),
            width: 1200,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        if (fullScreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('player-controls')),
                matching: find.byType(RepaintBoundary),
              )
              .first,
        );
        List<Object?> paints() {
          final pictures = <Object?>[];
          void visit(Layer layer) {
            if (layer.runtimeType == OffsetLayer &&
                !identical(layer, boundary.debugLayer)) {
              return;
            }
            if (layer is PictureLayer) pictures.add(layer.picture);
            if (layer is ContainerLayer) {
              var child = layer.firstChild;
              while (child != null) {
                visit(child);
                child = child.nextSibling;
              }
            }
          }

          visit(boundary.debugLayer!);
          return pictures;
        }

        final before = paints();
        expect(before, isNotEmpty, reason: boundary.debugLayer!.toStringDeep());
        for (var i = 1; i <= 12; i++) {
          engine._emit(
            engine.currentSnapshot.copyWith(
              position: Duration(milliseconds: i * 250),
              buffered: Duration(seconds: 30 + i),
            ),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(find.text('00:03 / 03:00'), findsOneWidget);
        expect(paints(), orderedEquals(before));
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('composition strategy follows the same output into fullscreen', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine, repository: _MenuRepository());
    addTearDown(session.close);
    final composition = _RecordingComposition();
    await tester.pumpWidget(
      VideoCompositionScope(
        adapter: composition,
        child: _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
        ),
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    final opens = engine.opens;
    final inlineCompositions = composition.compositions;
    expect(inlineCompositions, greaterThan(0));
    expect(composition.outputs, contains(same(engine.videoOutput)));
    expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(composition.compositions, greaterThan(inlineCompositions));
    expect(
      composition.outputs.every((o) => identical(o, engine.videoOutput)),
      isTrue,
    );
    expect(engine.opens, opens);
    expect(engine.maxSurfaces, 1);
    await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
    await _pumpFrames(tester);
    expect(engine.opens, opens);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    expect(engine.activeSurfaces, 0);
  });

  for (final fullScreen in [false, true]) {
    testWidgets(
      'skip shortcut follows the current button once per press, fullscreen=$fullScreen',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(
          engine,
          sponsorRepository: _SponsorRepository(),
        );
        addTearDown(session.close);
        const defaults = ShortcutSettings.defaults();
        final settings = AppSettings(
          shortcuts: fullScreen
              ? defaults.withKeys(ShortcutAction.skipSegment, ['K'])
              : defaults,
        );
        await tester.pumpWidget(_app(session, _FakeWindowService(), settings));
        await _pumpFrames(tester);
        if (fullScreen) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await _pumpFrames(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
        } else {
          await tester.tap(find.byKey(const Key('search-field')));
          await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
          FocusManager.instance.primaryFocus?.unfocus();
          await _pumpFrames(tester);
        }
        final key = fullScreen
            ? LogicalKeyboardKey.keyK
            : LogicalKeyboardKey.keyJ;
        expect(
          findMaterialTooltip(fullScreen ? '跳过赞助广告（K）' : '跳过赞助广告（J）'),
          findsOneWidget,
        );
        expect(engine.seeks, 0);
        await tester.sendKeyDownEvent(key);
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.position, const Duration(seconds: 20));
        expect(find.byKey(const ValueKey('player-sponsor-skip')), findsNothing);
        engine._emit(engine.currentSnapshot.copyWith(position: Duration.zero));
        await tester.sendKeyRepeatEvent(key);
        await tester.sendKeyUpEvent(key);
        expect(engine.seeks, 1);
        await tester.sendKeyEvent(key);
        await _pumpFrames(tester);
        expect(engine.seeks, 2);
        await tester.sendKeyEvent(key);
        expect(engine.seeks, 2);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final width in [400.0, 1280.0]) {
    for (final fullScreen in [false, true]) {
      testWidgets(
        'hovering the sponsor button keeps its default position width=$width fullscreen=$fullScreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1440, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(
            engine,
            sponsorRepository: _SponsorRepository(),
          );
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
              width: width,
            ),
          );
          await _pumpFrames(tester);
          if (fullScreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final controls = find.byKey(const ValueKey('player-controls'));
          final button = find.byKey(const ValueKey('player-sponsor-skip'));
          await tester.pump(const Duration(seconds: 3));
          await tester.pump(const Duration(milliseconds: 216));
          await tester.pump();
          expect(controls, findsNothing);
          final before = tester.getRect(button);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(-10, -10));
          await mouse.moveTo(before.center);
          await _pumpFrames(tester);
          expect(controls.hitTestable(), findsOneWidget);
          expect(tester.getRect(button), before);
          await mouse.down(before.center);
          await mouse.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.position, const Duration(seconds: 20));
          expect(button, findsNothing);
          await mouse.removePointer();
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }

    for (final bottom in [40.0, 120.0, 240.0]) {
      testWidgets(
        'sponsor button uses bottom distance $bottom at width $width',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1440, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(
            engine,
            sponsorRepository: _SponsorRepository(),
          );
          addTearDown(session.close);
          final window = _FakeWindowService();
          final settings = AppSettings(
            sponsorBlockBottomPadding: bottom,
            playerControlsMode: PlayerControlsMode.click,
          );
          await tester.pumpWidget(
            _app(session, window, settings, width: width),
          );
          await _pumpFrames(tester);
          await session.pause();
          await _showControls(tester);
          final button = find.byKey(const ValueKey('player-sponsor-skip'));
          final controls = find.byKey(const ValueKey('player-controls'));
          final surface = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          void expectPosition({required bool controlsVisible}) {
            final player = tester.getRect(surface);
            final rect = tester.getRect(button);
            final clearance = controlsVisible
                ? tester.getSize(controls).height + 8
                : 0.0;
            final distance = bottom > clearance ? bottom : clearance;
            final expected = (player.bottom - distance - rect.height).clamp(
              player.top,
              player.bottom,
            );
            expect(rect.top, closeTo(expected, 1));
            expect(rect.right, closeTo(player.right - 16, 1));
            expect(rect.top, greaterThanOrEqualTo(player.top));
            expect(rect.bottom, lessThanOrEqualTo(player.bottom));
            expect(button.hitTestable(), findsOneWidget);
            expect(tester.takeException(), isNull);
          }

          expectPosition(controlsVisible: true);
          final shown = tester.getRect(button);
          final barHeight = tester.getSize(controls).height;
          await tester.tapAt(_surfacePoint(tester));
          await _pumpSurfaceTap(tester);
          expect(controls, findsNothing);
          expectPosition(controlsVisible: false);
          if (bottom >= barHeight + 8) {
            expect(tester.getRect(button), shown);
          }
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          expectPosition(controlsVisible: true);
          await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
          await _pumpFrames(tester);
          await tester.tap(button);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.position, const Duration(seconds: 20));
          expect(button, findsNothing);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }

    testWidgets('subtitles clear the actual control bar at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine, repository: _MenuRepository());
      addTearDown(session.close);
      final window = _FakeWindowService();
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          width: width,
          composer: (_) => const SizedBox(height: 54, child: Text('弹幕编辑器')),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      await session.selectSubtitle(0);
      await tester.pump();
      final subtitle = find.text('字幕回归');
      final background = find
          .ancestor(of: subtitle, matching: find.byType(Container))
          .first;
      final controls = find.byKey(const ValueKey('player-controls'));
      void expectClearance() {
        final gap =
            tester.getRect(controls).top - tester.getRect(background).bottom;
        expect(gap, inInclusiveRange(7, 9));
        expect(tester.takeException(), isNull);
      }

      expectClearance();
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expectClearance();
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(controls, findsNothing);
      final player = tester.getRect(find.byType(PlaybackPanel));
      expect(player.bottom - tester.getRect(background).bottom, closeTo(24, 1));
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  testWidgets('subtitle fonts update in normal and fullscreen playback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine, repository: _MenuRepository());
    addTearDown(session.close);
    final window = _FakeWindowService();
    final repository = _Settings();
    const defaults = AppSettings.defaults();
    final theme = BiliTheme.light(
      font: AppFontPreference.installed,
      systemFontFamily: 'Segoe UI',
    );

    Future<void> updateFont(SubtitleFontPreference font) async {
      await tester.pumpWidget(
        _app(
          session,
          window,
          defaults.copyWith(subtitleFont: font),
          width: 1280,
          theme: theme,
          settingsRepository: repository,
        ),
      );
      await _pumpFrames(tester);
    }

    String? renderedFont() => tester
        .renderObject<RenderParagraph>(find.text('字幕回归'))
        .text
        .style
        ?.fontFamily;

    await updateFont(SubtitleFontPreference.interface);
    await session.pause();
    await session.selectSubtitle(0);
    await _pumpFrames(tester);
    final generation = session.sourceGeneration;
    expect(renderedFont(), 'Segoe UI');

    await updateFont(SubtitleFontPreference.douyinSans);
    expect(renderedFont(), 'Douyin Sans');
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(renderedFont(), 'Douyin Sans');

    await updateFont(SubtitleFontPreference.system);
    expect(renderedFont(), isNull);
    await updateFont(SubtitleFontPreference.interface);
    expect(renderedFont(), 'Segoe UI');
    expect(session.sourceGeneration, generation);
    expect(engine.opens, 1);
  });

  testWidgets('large subtitle distance stays fixed and within the player', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1000);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = _session(_FakeEngine(), repository: _MenuRepository());
    addTearDown(session.close);
    final window = _FakeWindowService();
    final settings = const AppSettings.defaults().copyWith(
      subtitleBottomPadding: 240,
    );
    await tester.pumpWidget(_app(session, window, settings, width: 1280));
    await _pumpFrames(tester);
    await session.pause();
    await session.selectSubtitle(0);
    await tester.pump();
    final background = find
        .ancestor(of: find.text('字幕回归'), matching: find.byType(Container))
        .first;
    final player = tester.getRect(find.byType(PlaybackPanel));
    final shownBottom = tester.getRect(background).bottom;
    expect(player.bottom - shownBottom, closeTo(240, 1));
    await tester.tapAt(_surfacePoint(tester));
    await _pumpSurfaceTap(tester);
    expect(tester.getRect(background).bottom, closeTo(shownBottom, 1));
    await tester.pumpWidget(_app(session, window, settings, width: 400));
    await _pumpFrames(tester);
    final smallPlayer = tester.getRect(find.byType(PlaybackPanel));
    final subtitle = tester.getRect(background);
    expect(subtitle.top, greaterThanOrEqualTo(smallPlayer.top));
    expect(subtitle.bottom, lessThanOrEqualTo(smallPlayer.bottom));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'subtitle cue stays mounted between boundaries and ignores buffer',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine, repository: _MenuRepository());
      addTearDown(session.close);
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await session.pause();
      await session.selectSubtitle(0);
      await _pumpFrames(tester);
      final subtitle = find.text('字幕回归');
      expect(subtitle, findsOneWidget);
      var builds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        final widget = element.widget;
        if (widget is Text && widget.data == '字幕回归') builds++;
      };
      for (var i = 1; i <= 20; i++) {
        engine._emit(
          engine.currentSnapshot.copyWith(
            position: Duration(milliseconds: i * 100),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(builds, 0);
      final lookups = session.subtitleLookupCount;
      for (var i = 1; i <= 20; i++) {
        engine._emit(
          engine.currentSnapshot.copyWith(buffered: Duration(seconds: i)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(session.subtitleLookupCount, lookups);
      expect(builds, 0);
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(minutes: 3)),
      );
      await tester.pump();
      expect(subtitle, findsNothing);
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 1)),
      );
      await tester.pump();
      expect(subtitle, findsOneWidget);
      expect(builds, 1);
    },
  );

  testWidgets('snapshot ticks only rebuild their displayed values', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 1200,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    await _pumpFrames(tester);
    final opens = engine.opens;
    for (final kind in ['position', 'buffer', 'same']) {
      final counts = <String, int>{};
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        final name = element.widget.runtimeType.toString();
        counts[name] = (counts[name] ?? 0) + 1;
      };
      for (var i = 1; i <= 20; i++) {
        final snapshot = engine.currentSnapshot;
        engine._emit(switch (kind) {
          'position' => snapshot.copyWith(
            position: Duration(milliseconds: i * 100),
          ),
          'buffer' => snapshot.copyWith(buffered: Duration(seconds: i)),
          _ => snapshot.copyWith(),
        });
        await tester.pump(const Duration(milliseconds: 16));
      }
      debugOnRebuildDirtyWidget = null;
      for (final stable in [
        'VideoSurface',
        'DanmakuOverlay',
        'RawGestureDetector',
        '_ControlBar',
        '_PlayerView',
        'PlaybackPanel',
      ]) {
        expect(counts[stable] ?? 0, 0, reason: '$kind rebuilt $stable');
      }
      if (kind == 'same') expect(counts, isEmpty);
      expect(engine.opens, opens);
      expect(engine.maxSurfaces, 1);
    }
    expect(find.text('00:02 / 03:00'), findsOneWidget);
    expect(session.danmaku.position, const Duration(seconds: 2));
  });

  for (final fullScreen in [true]) {
    testWidgets(
      'keyboard resize retains video content, draft, focus and one source fullscreen=$fullScreen',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        final editor = TextEditingController(text: '保留输入草稿');
        addTearDown(session.close);
        addTearDown(editor.dispose);
        var playerBuilds = 0;
        var composerBuilds = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              settingsRepositoryProvider.overrideWithValue(_Settings()),
              videoDetailProvider(_detail.summary.id)
                  .overrideWith((_) => _detail),
              relatedVideosProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
              videoTagsProvider(_detail.summary.id)
                  .overrideWith((_) => const []),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: _detail.summary.id,
                  playerBuilder: (_, detail, part) {
                    playerBuilds++;
                    return PlaybackPanel(
                      detail: detail,
                      part: part,
                      settings: const AppSettings.defaults(),
                      onToggleComments: () {},
                      window: window,
                      danmakuComposerBuilder: (_) {
                        composerBuilds++;
                        return TextField(
                          key: const Key('keyboard-editor'),
                          controller: editor,
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        await _pumpFrames(tester);
        if (fullScreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        await tester.tap(findMaterialTooltip('发送弹幕'));
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const Key('keyboard-editor')));
        await tester.pumpAndSettle();
        final focus = FocusManager.instance.primaryFocus;
        final opens = engine.opens;
        final generation = session.sourceGeneration;
        final before = tester.getRect(find.byType(VideoSurface));
        playerBuilds = composerBuilds = 0;
        for (final inset in [
          for (var i = 1; i <= 16; i++) i * 20.0,
          for (var i = 15; i >= 0; i--) i * 20.0,
        ]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump(const Duration(milliseconds: 16));
          expect(playerBuilds, 0);
          expect(composerBuilds, 0);
          expect(FocusManager.instance.primaryFocus, same(focus));
          expect(editor.text, '保留输入草稿');
          final rect = tester.getRect(find.byType(VideoSurface));
          expect(rect.width, before.width);
          expect(
            rect.height,
            fullScreen ? before.height - inset : before.height,
          );
        }
        expect(engine.opens, opens);
        expect(session.sourceGeneration, generation);
        expect(engine.maxSurfaces, 1);
        expect(session.snapshots.value.desiredPlaying, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('playback time fits with proportional digits in both layouts', (
    tester,
  ) async {
    const fontFamily = 'Playback time test font';
    await tester.runAsync(
      () =>
          (FontLoader(fontFamily)..addFont(
                rootBundle.load('assets/fonts/douyin_sans/DouyinSansBold.ttf'),
              ))
              .load(),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService();
    final theme = BiliTheme.light(
      font: AppFontPreference.installed,
      systemFontFamily: fontFamily,
    );
    addTearDown(session.close);

    for (final (width, textScale, row) in [
      (1200.0, 1.0, 'standard-control-row'),
      (320.0, 2.0, 'small-window-control-row'),
    ]) {
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          width: width,
          textScale: textScale,
          theme: theme,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      engine._emit(
        engine.currentSnapshot.copyWith(
          duration: const Duration(milliseconds: 690105), // BV1jEyZzHEUY
        ),
      );
      await _pumpFrames(tester);
      expect(find.byKey(ValueKey(row)), findsOneWidget);

      for (final (seconds, label) in [(209, '03:29'), (488, '08:08')]) {
        await session.seek(Duration(seconds: seconds));
        await _pumpFrames(tester);
        final time = find.text('$label / 11:30');
        expect(
          tester.renderObject<RenderParagraph>(time).didExceedMaxLines,
          isFalse,
          reason: '$row at $label',
        );
        expect(
          tester.getRect(time).width,
          closeTo(tester.getSize(time).width, 0.01),
          reason: '$row should fit $label at the configured text scale',
        );
      }
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('cached controls sizing follows duration, rate and text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService();
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults(), width: 1200),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    engine._emit(
      engine.currentSnapshot.copyWith(
        duration: const Duration(minutes: 59, seconds: 59),
      ),
    );
    await _pumpFrames(tester);
    final timeSlot = find.byKey(const ValueKey('player-time-label'));
    expect(find.text('00:00 / 59:59'), findsOneWidget);
    final initialWidth = tester.getSize(timeSlot).width;
    engine._emit(
      engine.currentSnapshot.copyWith(
        duration: const Duration(hours: 10),
        rate: 3,
      ),
    );
    await _pumpFrames(tester);
    expect(find.text('00:00 / 10:00:00'), findsOneWidget);
    final longWidth = tester.getSize(timeSlot).width;
    expect(longWidth, greaterThan(initialWidth));
    expect(find.text('3.0x'), findsOneWidget);
    await session.seek(const Duration(hours: 1));
    await _pumpFrames(tester);
    final elapsed = find.text('1:00:00 / 10:00:00');
    expect(tester.getSize(timeSlot).width, longWidth);
    await tester.pumpWidget(
      _app(
        session,
        window,
        const AppSettings.defaults(),
        width: 1200,
        textScale: 2,
      ),
    );
    await _pumpFrames(tester);
    expect(tester.getSize(timeSlot).width, greaterThan(longWidth));
    expect(
      tester.renderObject<RenderParagraph>(elapsed).didExceedMaxLines,
      isFalse,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final target in <ContentPlaybackTarget?>[
    null,
    const PgcPlaybackTarget('1', cid: '123'),
    const LivePlaybackTarget('12'),
  ]) {
    for (final narrowWindow in [false, true]) {
      testWidgets(
        'tablet fullscreen leaves direction unchanged target=$target narrow=$narrowWindow',
        (tester) async {
          tester.view.devicePixelRatio = 2;
          tester.view.display.size = const Size(2560, 1600);
          tester.view.physicalSize = narrowWindow
              ? const Size(800, 1600)
              : const Size(2560, 1600);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.display.resetSize);
          addTearDown(tester.view.resetPhysicalSize);
          final initialSize = tester.view.physicalSize;
          final platformCalls = <MethodCall>[];
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              platformCalls.add(call);
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _MobileWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(session, window, const AppSettings.defaults(), target: target),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          final opens = engine.opens;
          final generation = session.sourceGeneration;
          for (final systemBack in [false, true]) {
            // Enter with a portrait video on a landscape tablet (#290).
            engine._emit(
              engine.currentSnapshot.copyWith(
                videoDimensions: const VideoDimensions(1080, 1920),
              ),
            );
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
            expect(window.isFullScreen, isTrue);
            expect(
              tester.getSize(find.byType(Dialog)),
              initialSize / tester.view.devicePixelRatio,
            );
            for (final dimensions in [
              const VideoDimensions(1920, 1080),
              const VideoDimensions(1080, 1920),
              const VideoDimensions(1080, 1080),
            ]) {
              engine._emit(
                engine.currentSnapshot.copyWith(videoDimensions: dimensions),
              );
              await _pumpFrames(tester);
              expect(
                platformCalls.where(
                  (call) =>
                      call.method == 'SystemChrome.setPreferredOrientations',
                ),
                isEmpty,
              );
            }
            if (systemBack) {
              await tester.binding.handlePopRoute();
            } else {
              await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
            }
            await _pumpFrames(tester);
            expect(window.isFullScreen, isFalse);
            expect(tester.view.physicalSize, initialSize);
            expect(findMaterialTooltip('全屏（F）'), findsOneWidget);
            expect(
              platformCalls.where(
                (call) =>
                    call.method == 'SystemChrome.setPreferredOrientations',
              ),
              isEmpty,
            );
            expect(
              platformCalls
                  .where(
                    (call) =>
                        call.method == 'SystemChrome.setEnabledSystemUIMode',
                  )
                  .last
                  .arguments,
              'SystemUiMode.edgeToEdge',
            );
          }
          expect(
            platformCalls
                .where(
                  (call) =>
                      call.method == 'SystemChrome.setEnabledSystemUIMode',
                )
                .where((call) => call.arguments == 'SystemUiMode.edgeToEdge'),
            hasLength(2),
          );
          expect(engine.opens, opens);
          expect(session.sourceGeneration, generation);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final target in <ContentPlaybackTarget?>[
    null,
    const PgcPlaybackTarget('1', cid: '123'),
    const LivePlaybackTarget('12'),
  ]) {
    testWidgets(
      'phone rotation presents and restores ${target?.runtimeType ?? 'video'}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        _usePhoneDisplay(tester);
        tester.view.physicalSize = const Size(400, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults(), target: target),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1920, 1080),
            position: const Duration(seconds: 37),
            rate: 1.5,
          ),
        );
        final opens = engine.opens;
        final generation = session.sourceGeneration;
        tester.view.physicalSize = const Size(800, 400);
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        expect(
          tester.getRect(find.byType(Dialog)),
          const Rect.fromLTWH(0, 0, 800, 400),
        );
        expect(find.byType(VideoSurface), findsOneWidget);
        await session.pause();
        tester.view.physicalSize = const Size(400, 800);
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(findMaterialTooltip('全屏（F）'), findsOneWidget);
        expect(engine.opens, opens);
        expect(session.sourceGeneration, generation);
        expect(engine.currentSnapshot.position, const Duration(seconds: 37));
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('unsupported phone rotation keeps manual fullscreen', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    _usePhoneDisplay(tester);
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService(desktop: false, phoneRotation: false);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
      ),
    );
    tester.view.physicalSize = const Size(800, 400);
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    tester.view.physicalSize = const Size(400, 800);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('rotation policy resets pending entry and exit', (tester) async {
    tester.view.devicePixelRatio = 1;
    _usePhoneDisplay(tester);
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final events = StreamController<FullScreenOrientation?>.broadcast(
      sync: true,
    );
    addTearDown(events.close);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService(
      desktop: false,
      orientationEvents: events.stream,
    );
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
      ),
    );
    events.add(FullScreenOrientation.portrait);
    events.add(FullScreenOrientation.landscape);
    events.add(null); // Lock before the scheduled entry executes.
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);

    // Unlocking establishes the current posture without treating it as a turn.
    events.add(FullScreenOrientation.landscape);
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    events.add(FullScreenOrientation.portrait);
    events.add(FullScreenOrientation.landscape);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    events.add(FullScreenOrientation.portrait);
    events.add(null); // Lock before the scheduled exit executes.
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    events.add(FullScreenOrientation.portrait);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    events.add(FullScreenOrientation.landscape);
    events.add(FullScreenOrientation.portrait);
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'phone fullscreen button waits for physical landscape before portrait exit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      _usePhoneDisplay(tester);
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final events = StreamController<FullScreenOrientation>.broadcast(
        sync: true,
      );
      addTearDown(events.close);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(
        desktop: false,
        orientationEvents: events.stream,
      );
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.orientations, [FullScreenOrientation.landscape]);
      expect(events.hasListener, isTrue);
      events.add(FullScreenOrientation.portrait);
      tester.view.physicalSize = const Size(800, 400);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      events.add(FullScreenOrientation.landscape);
      events.add(FullScreenOrientation.portrait);
      events.add(FullScreenOrientation.landscape);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      events.add(FullScreenOrientation.portrait);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      // Inline horizontal playback keeps observing rotation while the browse
      // window is portrait-locked.
      expect(events.hasListener, isTrue);
      // Still-landscape metrics and player events cannot reopen a dismissed route.
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 12)),
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 100);
      addTearDown(tester.view.resetViewInsets);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(engine.maxSurfaces, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final kind in [
    'paused',
    'portrait',
    'unknown',
    'tablet',
    'desktop',
    'hidden',
    'background',
    'modal',
  ]) {
    testWidgets('phone rotation does not take fullscreen for $kind', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      _usePhoneDisplay(tester);
      tester.view.physicalSize = const Size(400, 800);
      if (kind == 'tablet') tester.view.display.size = const Size(800, 1200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: kind == 'desktop');
      addTearDown(session.close);
      _resumeApp(tester);
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          active: kind != 'hidden',
        ),
      );
      await _pumpFrames(tester);
      if (kind != 'unknown') {
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: kind == 'portrait'
                ? const VideoDimensions(1080, 1920)
                : const VideoDimensions(1920, 1080),
          ),
        );
      }
      if (kind == 'paused') await session.pause();
      if (kind == 'background') {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        addTearDown(() => _resumeApp(tester));
      }
      if (kind == 'modal') {
        unawaited(
          showDialog<void>(
            context: tester.element(find.byType(PlaybackPanel)),
            builder: (_) => const AlertDialog(content: Text('保留弹窗')),
          ),
        );
        await _pumpFrames(tester);
      }
      tester.view.physicalSize = const Size(800, 400);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      if (kind == 'modal') expect(find.text('保留弹窗'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'phone rotation waits for decoded dimensions and cancels when hidden',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      _usePhoneDisplay(tester);
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final events = StreamController<FullScreenOrientation>.broadcast(
        sync: true,
      );
      addTearDown(events.close);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(
        desktop: false,
        orientationEvents: events.stream,
      );
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      tester.view.physicalSize = const Size(800, 400);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), active: false),
      );
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(events.hasListener, isFalse);
      events.add(FullScreenOrientation.landscape);
      events.add(FullScreenOrientation.portrait);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone rotation restores video information scroll and selection',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      _usePhoneDisplay(tester);
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: false);
      addTearDown(session.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            settingsRepositoryProvider.overrideWithValue(_Settings()),
            videoDetailProvider(_detail.summary.id)
                .overrideWith((_) => _detail),
            relatedVideosProvider(_detail.summary.id).overrideWith(
              (_) => [
                for (var i = 0; i < 30; i++)
                  VideoSummary(
                    id: VideoId('BV1abc1234$i'),
                    title: '推荐视频 $i',
                    coverUrl: '',
                    author: 'UP',
                    duration: const Duration(minutes: 3),
                  ),
              ],
            ),
            videoTagsProvider(_detail.summary.id).overrideWith((_) => const []),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: VideoScreen(
                id: _detail.summary.id,
                playerBuilder: (_, detail, part) => PlaybackPanel(
                  detail: detail,
                  part: part,
                  settings: const AppSettings.defaults(),
                  window: window,
                  onToggleComments: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      final scrollable = find
          .descendant(
            of: find.byKey(const ValueKey('video-intro-scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(180);
      await _pumpFrames(tester);
      expect(position.pixels, 180);
      final opens = engine.opens;
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      for (var i = 0; i < 2; i++) {
        tester.view.physicalSize = const Size(800, 400);
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        expect(find.text('简介').hitTestable(), findsNothing);
        expect(find.text('评论').hitTestable(), findsNothing);
        tester.view.physicalSize = const Size(400, 800);
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(find.text('简介').hitTestable(), findsOneWidget);
        expect(tester.state<ScrollableState>(scrollable).position.pixels, 180);
      }
      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(800, 400);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      tester.view.physicalSize = const Size(400, 800);
      await _pumpFrames(tester);
      expect(
        tester.widget<PlaybackInfoTabs>(find.byType(PlaybackInfoTabs)).value,
        1,
      );
      await tester.tap(find.text('简介'));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(scrollable).position.pixels, 180);
      expect(engine.opens, opens);
      expect(engine.maxSurfaces, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
  );

  for (final mode in WorkspaceNavigationMode.values) {
    testWidgets('phone rotation covers workspace navigation in ${mode.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      _usePhoneDisplay(tester);
      tester.view.physicalSize = const Size(400, 800);
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: false);
      final settings = AppSettings.defaults(navigationMode: mode);
      addTearDown(session.close);
      final router = createBiliRouter(
        initialLocation: '/video/${_detail.summary.id.value}',
        playerBuilder: (_, detail, part) => PlaybackPanel(
          detail: detail,
          part: part,
          settings: settings,
          onToggleComments: () {},
          window: window,
        ),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            settingsRepositoryProvider.overrideWithValue(
              _Settings()..value = settings,
            ),
            videoDetailProvider(_detail.summary.id)
                .overrideWith((_) => _detail),
            relatedVideosProvider(_detail.summary.id)
                .overrideWith((_) => const []),
            videoTagsProvider(_detail.summary.id).overrideWith((_) => const []),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester);
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      final opens = engine.opens;
      tester.view.physicalSize = const Size(800, 400);
      await tester.pumpAndSettle();
      expect(window.fullScreen, isTrue);
      expect(
        tester.getRect(find.byType(Dialog)),
        const Rect.fromLTWH(0, 0, 800, 400),
      );
      expect(find.text('简介').hitTestable(), findsNothing);
      expect(
        find
            .byKey(const ValueKey('workspace-primary-transition'))
            .hitTestable(),
        findsNothing,
      );
      tester.view.physicalSize = const Size(400, 800);
      await tester.pumpAndSettle();
      expect(window.fullScreen, isFalse);
      expect(find.text('简介').hitTestable(), findsOneWidget);
      expect(engine.opens, opens);
      expect(engine.maxSurfaces, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('iOS physical rotation under portrait browse lock', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    _usePhoneDisplay(tester);
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final orientations = _recordOrientationRequests(tester);
    MockStreamHandlerEventSink? events;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('bilisail/device_orientation'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
        onCancel: (_) {
          events = null;
        },
      ),
    );
    final window = _MobileWindowService.platform();
    await window.updateDisplaySize(const Size(400, 800));
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
        position: const Duration(seconds: 23),
      ),
    );
    await _pumpFrames(tester);
    expect(events, isNotNull);
    final opens = engine.opens;
    events!.success('portrait');
    events!.success('landscape');
    await _pumpFrames(tester);
    expect(window.isFullScreen, isTrue);
    expect(orientations.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    // Interface metrics alone cannot exit a fullscreen whose orientation was
    // forced by the player. The physical posture owns this transition.
    tester.view.physicalSize = const Size(800, 400);
    await _pumpFrames(tester);
    events!.success('portrait');
    await _pumpFrames(tester);
    expect(window.isFullScreen, isFalse);
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    expect(engine.opens, opens);
    expect(engine.currentSnapshot.position, const Duration(seconds: 23));
    expect(engine.maxSurfaces, 1);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    await window.clearDisplayOrientationPolicy();
    expect(events, isNull);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final fullscreen in [false, true]) {
    testWidgets(
      'wide playback rotation retains fullscreen=$fullscreen across folding',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.display.size = const Size(800, 1200);
        tester.view.physicalSize = const Size(800, 1200);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.display.resetSize);
        addTearDown(tester.view.resetPhysicalSize);
        final events = StreamController<FullScreenOrientation>.broadcast(
          sync: true,
        );
        addTearDown(events.close);
        final window = _FakeWindowService(
          desktop: false,
          orientationEvents: events.stream,
        );
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults(), width: 800),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1920, 1080),
          ),
        );
        await _pumpFrames(tester);
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        final opens = engine.opens;
        for (final (display, viewport) in [
          (const Size(1200, 800), const Size(1200, 800)),
          (const Size(800, 1200), const Size(800, 1200)),
          (const Size(400, 900), const Size(400, 900)),
          (const Size(900, 1200), const Size(900, 1200)),
          (const Size(1200, 900), const Size(1200, 900)),
          (const Size(400, 900), const Size(400, 900)),
        ]) {
          tester.view.display.size = display;
          tester.view.physicalSize = viewport;
          await _pumpFrames(tester);
          expect(window.fullScreen, fullscreen, reason: '$display');
          if (display.shortestSide >= 600) {
            expect(events.hasListener, isFalse);
            events.add(FullScreenOrientation.landscape);
            events.add(FullScreenOrientation.portrait);
            await _pumpFrames(tester);
            expect(window.fullScreen, fullscreen);
          } else {
            events.add(FullScreenOrientation.portrait);
            await _pumpFrames(tester);
            expect(
              window.fullScreen,
              fullscreen,
              reason: 'Folding is not a rotation gesture',
            );
          }
        }
        // Once folded, a new actual landscape/portrait cycle resumes narrow mode
        // behavior, whether fullscreen was entered manually or by that rotation.
        events.add(FullScreenOrientation.landscape);
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        events.add(FullScreenOrientation.portrait);
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(engine.opens, opens);
        expect(engine.maxSurfaces, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        expect(events.hasListener, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (display, direction, followsVideo) in [
    (const Size(412, 915), FullScreenDirection.automatic, true),
    (const Size(1200, 800), FullScreenDirection.automatic, false),
    (const Size(1200, 800), FullScreenDirection.video, true),
  ]) {
    testWidgets(
      'Android multi-window before manual fullscreen on $display with $direction',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.display.size = display;
        tester.view.physicalSize = const Size(360, 640);
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.resetSize);
        final orientations = _recordOrientationRequests(tester);
        final window = _MobileWindowService();
        await window.initialize();
        addTearDown(window.dispose);
        await window.updateDisplaySize(display);
        await _sendMultiWindowMode(tester, true);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, AppSettings(fullScreenDirection: direction)),
        );
        await _pumpFrames(tester);
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1920, 1080),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        expect(window.isFullScreen, isFalse);
        orientations.clear();
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        const landscape = [
          'DeviceOrientation.landscapeLeft',
          'DeviceOrientation.landscapeRight',
        ];
        expect(orientations, followsVideo ? [landscape] : isEmpty);
        expect(window.multiWindowMode.value, isTrue);
        expect(window.isFullScreen, isTrue);
        expect(tester.getSize(find.byType(Dialog)), const Size(360, 640));

        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1080, 1920),
          ),
        );
        await _pumpFrames(tester);
        const portrait = ['DeviceOrientation.portraitUp'];
        expect(orientations, followsVideo ? [landscape, portrait] : isEmpty);
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(window.isFullScreen, isFalse);
        expect(window.multiWindowMode.value, isTrue);
        expect(engine.opens, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets('tablet split rotation preserves manual fullscreen intent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.display.size = const Size(800, 1200);
    tester.view.physicalSize = const Size(500, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.display.resetSize);
    addTearDown(tester.view.resetPhysicalSize);
    final window = _FakeWindowService(desktop: false);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
      ),
    );
    tester.view.display.size = const Size(1200, 800);
    // Split-window geometry may stay portrait-shaped on a landscape display.
    tester.view.physicalSize = const Size(500, 800);
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    expect(window.orientations, [null]);
    // Moving to a wide layout and then rotating must keep manual fullscreen.
    tester.view.physicalSize = const Size(600, 400);
    await _pumpFrames(tester);
    tester.view.physicalSize = const Size(600, 900);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    tester.view.physicalSize = const Size(500, 900);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    tester.view.physicalSize = const Size(500, 400);
    await _pumpFrames(tester);
    tester.view.display.size = const Size(800, 1200);
    tester.view.physicalSize = const Size(500, 900);
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    expect(window.orientations, [null, null]);
    expect(engine.opens, 1);
    expect(engine.maxSurfaces, 1);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fullscreen override survives source changes and ends on exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.display.size = tester.view.physicalSize;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.display.resetSize);
    final window = _FakeWindowService(desktop: false);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final settings = _Settings()
      ..value = AppSettings(fullScreenDirection: FullScreenDirection.landscape);
    await tester.pumpWidget(
      _app(session, window, settings.value, settingsRepository: settings),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await session.pause();
    expect(window.orientations, [FullScreenOrientation.landscape]);
    Future<void> choose(String label) async {
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('播放配置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本次全屏方向'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, label));
      await tester.pumpAndSettle();
      await tester.tap(findMaterialTooltip('关闭'));
      await tester.pumpAndSettle();
    }

    await choose('竖屏');
    expect(window.orientations.last, FullScreenOrientation.portrait);
    expect(engine.opens, 1);
    await session.retry();
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
      ),
    );
    await _pumpFrames(tester);
    expect(window.orientations.last, FullScreenOrientation.portrait);
    expect(window.fullScreen, isTrue);
    await choose('使用默认（横屏）');
    expect(window.orientations.last, FullScreenOrientation.landscape);
    await choose('不改变当前方向');
    expect(window.orientations.last, isNull);
    expect(settings.value.fullScreenDirection, FullScreenDirection.landscape);
    await tester.binding.handlePopRoute();
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(window.orientations.last, FullScreenOrientation.landscape);
    expect(engine.maxSurfaces, 1);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'explicit fullscreen direction suppresses phone rotation actions',
    (tester) async {
      _usePhoneDisplay(tester);
      final events = StreamController<FullScreenOrientation>.broadcast(
        sync: true,
      );
      addTearDown(events.close);
      final window = _FakeWindowService(
        desktop: false,
        orientationEvents: events.stream,
      );
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      Future<void> show(FullScreenDirection direction) async {
        await tester.pumpWidget(
          _app(session, window, AppSettings(fullScreenDirection: direction)),
        );
        await _pumpFrames(tester);
      }

      await show(FullScreenDirection.portrait);
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      await _pumpFrames(tester);
      expect(events.hasListener, isFalse);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.orientations, [FullScreenOrientation.portrait]);
      await show(FullScreenDirection.landscape);
      expect(window.orientations.last, FullScreenOrientation.landscape);
      expect(events.hasListener, isFalse);
      events.add(FullScreenOrientation.landscape);
      events.add(FullScreenOrientation.portrait);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      await show(FullScreenDirection.followApp);
      expect(window.orientations.last, isNull);
      await show(FullScreenDirection.automatic);
      expect(events.hasListener, isTrue);
      expect(window.orientations.last, FullScreenOrientation.landscape);
      expect(engine.opens, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    '540 dp TV with standard UI ignores mobile direction preferences',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 540);
      tester.view.display.size = tester.view.physicalSize;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.display.resetSize);
      final window = _FakeWindowService(desktop: false);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        TelevisionScope(
          enabled: false,
          televisionDisplay: true,
          safeInsetPercent: 0,
          economy: false,
          chooseMode: null,
          offerMode: null,
          child: _app(
            session,
            window,
            AppSettings(fullScreenDirection: FullScreenDirection.portrait),
          ),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.orientations, [null]);
      await tester.tap(findMaterialTooltip('播放配置'));
      await tester.pumpAndSettle();
      expect(find.text('播放器设置'), findsOneWidget);
      expect(find.text('本次全屏方向'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unfolding during fullscreen releases the phone direction lock', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 3;
    tester.view.display.size = const Size(2400, 1080);
    tester.view.physicalSize = const Size(2400, 1080);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.display.resetSize);
    addTearDown(tester.view.resetPhysicalSize);
    final orientations = _recordOrientationRequests(tester);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _MobileWindowService();
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1920, 1080),
      ),
    );
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(orientations, [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
    ]);
    // Exactly 600 dp is a large display. Keep fullscreen but release the lock.
    tester.view.display.size = const Size(2400, 1800);
    await _pumpFrames(tester);
    expect(window.isFullScreen, isTrue);
    expect(orientations, [
      ['DeviceOrientation.landscapeLeft', 'DeviceOrientation.landscapeRight'],
      <String>[],
    ]);
    await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
    await _pumpFrames(tester);
    expect(window.isFullScreen, isFalse);
    expect(orientations, hasLength(2));
    expect(orientations.last, isEmpty);
    expect(engine.opens, 1);
    expect(engine.maxSurfaces, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final placement in FeaturedNavigationPlacement.values) {
    testWidgets(
      '${placement.name}-navigation featured uses the playback info icons',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: 360,
            playerHeight: 440,
            onBack: () {},
            onHome: () {},
            showNavigationInPlayer: true,
            featured: true,
            featuredNavigationPlacement: placement,
          ),
        );
        await _pumpFrames(tester);
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
        final hide = findMaterialTooltip('收起${placement.label}');
        final show = findMaterialTooltip('展开${placement.label}');
        final hideOverlays = findMaterialTooltip('隐藏视频信息和互动按钮');
        final back = find.byKey(const ValueKey('player-back'));
        final home = find.byKey(const ValueKey('player-home'));
        Finder icon(Finder button, IconData icon) =>
            find.descendant(of: button, matching: find.byIcon(icon));

        expect(back.hitTestable(), findsNothing);
        expect(home.hitTestable(), findsNothing);
        expect(hide.hitTestable(), findsOneWidget);
        expect(icon(hide, Icons.zoom_out_map_rounded), findsOneWidget);
        expect(
          tester.getRect(hide).right,
          tester.getRect(findMaterialTooltip('全屏（F）')).left,
        );
        await tester.tap(hide);
        await _pumpFrames(tester);
        final backWhenCollapsed =
            placement == FeaturedNavigationPlacement.bottom
            ? findsOneWidget
            : findsNothing;
        expect(back.hitTestable(), backWhenCollapsed);
        expect(icon(show, Icons.zoom_in_map_rounded), findsOneWidget);
        expect(hideOverlays.hitTestable(), findsOneWidget);
        expect(find.byType(FeaturedVideoOverlay), findsOneWidget);

        await session.setAudioOnly(true);
        await _pumpFrames(tester);
        expect(back.hitTestable(), backWhenCollapsed);
        expect(home.hitTestable(), findsNothing);
        expect(show.hitTestable(), findsOneWidget);
        await tester.tap(show);
        await _pumpFrames(tester);
        expect(back.hitTestable(), findsNothing);
        expect(icon(hide, Icons.zoom_out_map_rounded), findsOneWidget);
        expect(hideOverlays.hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'edge-to-edge featured picture keeps actions and controls above gestures',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(desktop: false),
          const AppSettings.defaults(),
          featured: true,
          playerHeight: 844,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final picture = find.byKey(const ValueKey('player-surface-tap-target'));
      final controls = find.byKey(const ValueKey('player-controls'));
      final actions = find.byType(FeaturedVideoActions);
      final rect = tester.getRect(picture);
      final initialActions = tester.getRect(actions);
      final opens = engine.opens;
      expect(rect.bottom, 844);
      expect(tester.getRect(controls).bottom, rect.bottom);
      for (final bottom in [34.0, 24.0, 0.0]) {
        tester.view.padding = tester.view.viewPadding = FakeViewPadding(
          bottom: bottom,
        );
        await _pumpFrames(tester);
        expect(tester.getRect(picture), rect);
        expect(tester.getRect(controls).bottom, rect.bottom - bottom);
        expect(
          tester.getRect(actions).bottom,
          closeTo(initialActions.bottom - bottom, .01),
        );
        expect(engine.opens, opens);
      }
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final (width, kind) in [
    (800.0, PointerDeviceKind.mouse),
    (360.0, PointerDeviceKind.touch),
  ]) {
    testWidgets('featured $kind docks overlays against the visible controls', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      Future<void> setHighEnergyEnabled(bool enabled) async {
        await tester.pumpWidget(
          _app(
            session,
            window,
            AppSettings(
              playerControlsMode: PlayerControlsMode.click,
              highEnergyProgressEnabled: enabled,
            ),
            width: width,
            playerHeight: 440,
            featured: true,
          ),
        );
        await _pumpFrames(tester);
      }

      final timelineFinder = find.byType(PlaybackTimelineBar);
      final slider = find.byKey(const ValueKey('playback-timeline-slider'));
      await setHighEnergyEnabled(false);
      expect(
        tester.getSize(timelineFinder).height,
        tester.getSize(slider).height,
      );
      await setHighEnergyEnabled(true);

      final controls = find.byKey(const ValueKey('player-controls'));
      final title = find.text(_detail.summary.title);
      final comments = findMaterialTooltip('评论');
      final identity = find
          .ancestor(
            of: title,
            matching: find.byWidgetPredicate(
              (widget) => widget is Material && widget.color == Colors.black54,
            ),
          )
          .first;
      final actions = find.byType(FeaturedVideoActions);
      final overlay = find.byType(FeaturedVideoOverlay);
      double opacity() =>
          tester.widget<FeaturedVideoOverlay>(overlay).controlsOpacity.value;
      final surface = _surfacePoint(tester);
      (Rect, Rect) positions() =>
          (tester.getRect(title), tester.getRect(comments));
      final hiddenPosition = positions();
      final initialPlayback = engine.currentSnapshot.desiredPlaying;
      final heatHeight = width < 600 ? 16.0 : 24.0;
      final playerEdge = tester.getBottomLeft(overlay).dy;
      void expectDockedAt(double bottom) {
        expect(tester.getRect(identity).bottom, moreOrLessEquals(bottom));
        expect(tester.getRect(actions).bottom, moreOrLessEquals(bottom));
      }

      expect(opacity(), 0);
      expectDockedAt(playerEdge - 12);

      Future<void> tapSurface() async {
        await tester.tapAt(_surfacePoint(tester), kind: kind);
        await _pumpSurfaceTap(tester);
      }

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));

      Future<void> checkHover({required bool visible}) async {
        final before = positions();
        for (final point in [
          surface,
          before.$1.center,
          surface,
          before.$2.center,
          surface,
        ]) {
          await mouse.moveTo(point);
          await tester.pump(const Duration(milliseconds: 250));
          expect(
            controls.hitTestable(),
            visible ? findsOneWidget : findsNothing,
          );
          expect(positions(), before);
        }
      }

      await checkHover(visible: false);
      final timeline = tester.state(timelineFinder);
      final hiddenTimeline = tester.widget<PlaybackTimelineBar>(timelineFinder);
      final updatedPosition =
          hiddenTimeline.position + const Duration(seconds: 3);
      engine._emit(engine.currentSnapshot.copyWith(position: updatedPosition));
      await tester.pump();
      expect(
        tester.widget<PlaybackTimelineBar>(timelineFinder),
        same(hiddenTimeline),
      );
      final titleWidget = tester.widget(title);
      final actionsWidget = tester.widget(actions);
      void toggleControls() => tester
          .widget<GestureDetector>(
            find.byKey(const ValueKey('player-surface-tap-target')),
          )
          .onTap!();
      double checkFadePosition() {
        final opacity = tester
            .widget<FadeTransition>(
              find
                  .ancestor(of: controls, matching: find.byType(FadeTransition))
                  .first,
            )
            .opacity
            .value;
        expect(opacity, inExclusiveRange(0, 1));
        expectDockedAt(
          playerEdge - 12 - (tester.getSize(controls).height - 8) * opacity,
        );
        expect(tester.widget(title), same(titleWidget));
        expect(tester.widget(actions), same(actionsWidget));
        expect(comments.hitTestable(), findsOneWidget);
        return opacity;
      }

      // Use the accepted single tap to reverse before the double-tap deadline.
      toggleControls();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final rising = checkFadePosition();
      toggleControls();
      await tester.pump();
      expect(checkFadePosition(), closeTo(rising, .001));
      await tester.pump(const Duration(milliseconds: 50));
      expect(checkFadePosition(), lessThan(rising));
      await tester.pump(const Duration(milliseconds: 180));
      expectDockedAt(playerEdge - 12);
      expect(controls.hitTestable(), findsNothing);

      await tapSurface();
      expect(tester.state(timelineFinder), same(timeline));
      expect(
        tester.widget<PlaybackTimelineBar>(timelineFinder).position,
        updatedPosition,
      );
      final reservedControlsHeight = tester.getSize(controls).height;
      final visiblePosition = positions();
      expectDockedAt(tester.getRect(controls).top - 4);
      await checkHover(visible: true);

      final highEnergy = find.byKey(const ValueKey('playback-high-energy'));
      final sliderRect = tester.getRect(slider);
      expect(highEnergy, findsNothing);
      expect(
        tester.getSize(timelineFinder).height,
        sliderRect.height + heatHeight,
      );
      session.highEnergy.value = HighEnergyTrend(
        step: const Duration(seconds: 1),
        span: engine.currentSnapshot.duration,
        points: const [HighEnergyPoint(0, 0), HighEnergyPoint(1, 1)],
      );
      await tester.pump();
      expect(highEnergy, findsOneWidget);
      expect(tester.getSize(controls).height, reservedControlsHeight);
      expect(tester.getRect(slider), sliderRect);
      expect(positions(), visiblePosition);

      // Switching sources clears the previous curve before the next one loads.
      session.highEnergy.value = null;
      await tester.pump();
      expect(highEnergy, findsNothing);
      expect(tester.getRect(slider), sliderRect);
      expect(positions(), visiblePosition);

      await tapSurface();
      await checkHover(visible: false);
      expectDockedAt(playerEdge - 12);
      await _pumpFrames(tester);
      expect(highEnergy, findsNothing);
      expect(opacity(), 0);
      expect(positions(), hiddenPosition);
      expect(engine.currentSnapshot.desiredPlaying, initialPlayback);

      final hide = findMaterialTooltip('隐藏视频信息和互动按钮');
      final show = findMaterialTooltip('显示视频信息和互动按钮');
      final fullscreen = findMaterialTooltip('全屏（F）');
      expect(hide.hitTestable(), findsNothing);
      await tapSurface();
      expect(hide.hitTestable(), findsOneWidget);
      expect(tester.getRect(hide).right, tester.getRect(fullscreen).left);
      expect(
        tester.getSemantics(hide).flagsCollection.isToggled,
        Tristate.isTrue,
      );
      await tester.tap(hide, kind: kind);
      await _pumpFrames(tester);
      expect(title, findsNothing);
      expect(comments, findsNothing);
      expect(
        tester.getSemantics(show).flagsCollection.isToggled,
        Tristate.isFalse,
      );

      // The old title and rail locations belong to the picture while hidden.
      await tester.tapAt(visiblePosition.$1.center, kind: kind);
      await _pumpSurfaceTap(tester);
      expect(controls.hitTestable(), findsNothing);
      await tester.tapAt(visiblePosition.$2.center, kind: kind);
      await _pumpSurfaceTap(tester);
      expect(show.hitTestable(), findsOneWidget);
      await tester.tap(show, kind: kind);
      await _pumpFrames(tester);
      expect(positions(), visiblePosition);
      expect(engine.currentSnapshot.desiredPlaying, initialPlayback);

      if (kind == PointerDeviceKind.mouse) {
        await tester.tap(fullscreen);
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        expect(hide.hitTestable(), findsOneWidget);
        expect(show.hitTestable(), findsNothing);
        expect(title.hitTestable(), findsOneWidget);
        expect(comments.hitTestable(), findsOneWidget);
        expectDockedAt(tester.getTopLeft(controls).dy - 4);
        await tapSurface();
        expect(controls.hitTestable(), findsNothing);
        expectDockedAt(tester.getBottomLeft(overlay).dy - 12);
        await mouse.moveTo(_surfacePoint(tester));
        await _pumpFrames(tester);
        expect(controls.hitTestable(), findsNothing);
        expect(engine.currentSnapshot.desiredPlaying, initialPlayback);
        await tapSurface();
        await tester.tap(hide);
        await _pumpFrames(tester);
        expect(overlay, findsNothing);
        expect(show.hitTestable(), findsOneWidget);
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(show.hitTestable(), findsOneWidget);
        expect(overlay, findsNothing);
      } else {
        await tester.tap(hide, kind: kind);
        await _pumpFrames(tester);
        await session.setAudioOnly(true);
        await _pumpFrames(tester);
        expect(
          find.byKey(const ValueKey('audio-playback-view')),
          findsOneWidget,
        );
        expect(show.hitTestable(), findsOneWidget);
        await tester.tap(show, kind: kind);
        await _pumpFrames(tester);
        expect(find.byType(FeaturedVideoOverlay), findsOneWidget);
        expect(comments, findsOneWidget);
        expect(
          tester.getBottomLeft(comments).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const ValueKey('audio-timeline'))).dy,
          ),
        );
      }

      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  testWidgets(
    'featured controls follow live settings and hover across the whole card',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);

      Future<void> setMode(PlayerControlsMode mode) async {
        await tester.pumpWidget(
          _app(
            session,
            window,
            AppSettings(playerControlsMode: mode),
            featured: true,
            playerHeight: 440,
          ),
        );
        await _pumpFrames(tester);
      }

      await setMode(PlayerControlsMode.dynamic);
      final bar = find.byKey(const ValueKey('player-controls')).hitTestable();
      expect(bar, findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));
      await mouse.moveTo(_surfacePoint(tester));
      await tester.pump(const Duration(seconds: 3));
      expect(bar, findsNothing);
      await mouse.moveTo(_surfacePoint(tester) + const Offset(3, 0));
      await _pumpSurfaceTap(tester);
      expect(bar, findsOneWidget);
      final comment = findMaterialTooltip('评论');
      final before = tester.getCenter(comment);
      await mouse.moveTo(before);
      await tester.pump(const Duration(milliseconds: 250));
      expect(bar, findsOneWidget);
      expect(tester.getCenter(comment), before);
      await mouse.moveTo(const Offset(-10, -10));
      await _pumpSurfaceTap(tester);
      expect(bar, findsNothing);

      final playing = engine.currentSnapshot.desiredPlaying;
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(engine.currentSnapshot.desiredPlaying, !playing);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);

      await setMode(PlayerControlsMode.click);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(bar, findsNothing);
      await mouse.moveTo(_surfacePoint(tester));
      await _pumpFrames(tester);
      expect(bar, findsNothing);
      expect(engine.currentSnapshot.desiredPlaying, !playing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      await mouse.moveTo(_surfacePoint(tester));
      await _pumpFrames(tester);
      expect(bar, findsNothing);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(bar, findsOneWidget);
      expect(engine.currentSnapshot.desiredPlaying, !playing);
      expect(engine.opens, 1);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets('featured overlays hold dynamic controls until hover ends', (
    tester,
  ) async {
    final session = _session(_FakeEngine());
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
        width: 800,
        playerHeight: 440,
        featured: true,
      ),
    );
    await _pumpFrames(tester);
    final bar = find.byKey(const ValueKey('player-controls')).hitTestable();
    final overlay = find.byType(FeaturedVideoOverlay);
    final title = find.descendant(
      of: overlay,
      matching: find.text(_detail.summary.title),
    );
    final comment = findMaterialTooltip('评论');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(-10, -10));
    for (final target in [title, comment]) {
      final point = tester.getCenter(target);
      await mouse.moveTo(point);
      await tester.pump(const Duration(seconds: 3));
      expect(bar, findsOneWidget);
      expect(tester.getCenter(target), point);
    }

    final gap = Offset(
      tester.getRect(find.byType(FeaturedVideoActions)).left - 4,
      tester.getCenter(title).dy,
    );
    await mouse.moveTo(gap);
    await tester.pump(const Duration(milliseconds: 2499));
    expect(bar, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(bar, findsNothing);

    await mouse.moveTo(_surfacePoint(tester));
    await _pumpSurfaceTap(tester);
    await mouse.moveTo(tester.getCenter(comment));
    // A separate touch can remove the overlay without moving the mouse.
    await tester.tap(findMaterialTooltip('隐藏视频信息和互动按钮'));
    await tester.pump();
    expect(overlay, findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(bar, findsNothing);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  group('featured More menu', () {
    Future<ValueListenable<double>> pumpPlayer(
      WidgetTester tester,
      PlayerControlsMode mode,
    ) async {
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(playerControlsMode: mode),
          featured: true,
          playerHeight: 440,
        ),
      );
      await _pumpFrames(tester);
      final overlay = find.byType(FeaturedVideoOverlay);
      return tester.widget<FeaturedVideoOverlay>(overlay).controlsOpacity;
    }

    Future<void> waitForAutoHide(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 250));
    }

    testWidgets('does not reveal controls in click mode', (tester) async {
      final opacity = await pumpPlayer(tester, PlayerControlsMode.click);
      expect(opacity.value, 0);
      await tester.tap(findMaterialTooltip('更多'));
      await _pumpSurfaceTap(tester);
      expect(find.text('重新加载'), findsOneWidget);
      expect(opacity.value, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpSurfaceTap(tester);
      expect(opacity.value, 0);
      await tester.pumpWidget(const SizedBox());
    });

    for (final dismiss in ['cancel', 'select', 'resize']) {
      testWidgets('holds and releases dynamic controls on $dismiss', (
        tester,
      ) async {
        final opacity = await pumpPlayer(tester, PlayerControlsMode.dynamic);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(-10, -10));
        final more = findMaterialTooltip('更多');
        final button = tester.getCenter(more);
        await mouse.moveTo(button);
        await mouse.down(button);
        await mouse.up();
        await _pumpFrames(tester);
        await tester.pump(const Duration(milliseconds: 350));
        final reload = find.text('重新加载');
        expect(reload, findsOneWidget);
        // The modal barrier blocks hit testing even when controls are visible.
        expect(opacity.value, 1);
        await mouse.moveTo(tester.getCenter(reload));
        await waitForAutoHide(tester);
        expect(opacity.value, 1);
        expect(tester.getCenter(more), button);

        if (dismiss == 'resize') {
          final actions = find.byType(FeaturedVideoActions);
          expect(
            tester.widget<FeaturedVideoActions>(actions).horizontal,
            isFalse,
          );
          tester.view.physicalSize =
              const Size(800, 340) * tester.view.devicePixelRatio;
          addTearDown(tester.view.resetPhysicalSize);
          await _pumpFrames(tester);
          expect(
            tester.widget<FeaturedVideoActions>(actions).horizontal,
            isTrue,
          );
          await waitForAutoHide(tester);
          expect(reload, findsOneWidget);
          expect(opacity.value, 1);
        }
        if (dismiss == 'select') {
          await mouse.down(tester.getCenter(reload));
          await mouse.up();
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await _pumpFrames(tester);
        await tester.pump(const Duration(milliseconds: 350));
        expect(reload, findsNothing);
        await mouse.moveTo(_surfacePoint(tester));
        await waitForAutoHide(tester);
        expect(opacity.value, 0);
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      });
    }
  });

  testWidgets('featured overlays settle immediately with reduced motion', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(reduceMotion: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final session = _session(_FakeEngine());
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 360,
        playerHeight: 440,
        featured: true,
      ),
    );
    await _pumpFrames(tester);
    final overlay = find.byType(FeaturedVideoOverlay);
    final edge = tester.getRect(overlay).bottom;
    final actions = find.byType(FeaturedVideoActions);
    final controls = find.byKey(const ValueKey('player-controls'));
    final surface = find.byKey(const ValueKey('player-surface-tap-target'));
    for (final opacity in [1.0, 0.0]) {
      tester.widget<GestureDetector>(surface).onTap!();
      await tester.pump();
      expect(
        tester.widget<FeaturedVideoOverlay>(overlay).controlsOpacity.value,
        opacity,
      );
      expect(
        tester.getRect(actions).bottom,
        edge - (opacity == 1 ? tester.getSize(controls).height + 4 : 12),
      );
    }
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final live in [false, true]) {
    for (final dimensions in [
      const VideoDimensions(1920, 1080),
      const VideoDimensions(1080, 1920),
      const VideoDimensions(1080, 1080),
    ]) {
      testWidgets(
        'mobile ${live ? 'live' : 'video'} fullscreen follows ${dimensions.width}x${dimensions.height}',
        (tester) async {
          _usePhoneDisplay(tester);
          tester.view.physicalSize = const Size(800, 400);
          addTearDown(tester.view.resetPhysicalSize);
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService(desktop: false);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              window,
              const AppSettings.defaults(),
              target: live ? const LivePlaybackTarget('12') : null,
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          expect(session.isLive, live);
          await session.pause();
          engine._emit(
            engine.currentSnapshot.copyWith(videoDimensions: dimensions),
          );
          final generation = engine.currentSnapshot.generation;
          final opens = engine.opens;
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isTrue);
          expect(
            window.orientations.single,
            dimensions.width >= dimensions.height
                ? FullScreenOrientation.landscape
                : FullScreenOrientation.portrait,
          );
          for (var i = 0; i < 10; i++) {
            engine._emit(engine.currentSnapshot.copyWith(volume: 50));
          }
          await _pumpFrames(tester);
          expect(window.orientations, hasLength(1));
          await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
          await _pumpFrames(tester);
          expect(window.fullScreen, isFalse);
          expect(window.orientations.last, isNull);
          expect(engine.opens, opens);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.maxSurfaces, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  testWidgets(
    'mobile fullscreen follows delayed dimensions and source changes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      _usePhoneDisplay(tester);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService(desktop: false);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(window.orientations, [FullScreenOrientation.portrait]);
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      await _pumpFrames(tester);
      expect(window.orientations.last, FullScreenOrientation.landscape);
      await session.retry();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.videoDimensions, isNull);
      expect(window.orientations, hasLength(2));
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1080, 1920),
        ),
      );
      await _pumpFrames(tester);
      expect(window.orientations.last, FullScreenOrientation.portrait);
      expect(engine.maxSurfaces, 1);
      // A system back closes only the presentation and releases orientation.
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      expect(window.orientations.last, isNull);
      final calls = window.orientations.length;
      engine._emit(
        engine.currentSnapshot.copyWith(
          videoDimensions: const VideoDimensions(1920, 1080),
        ),
      );
      await _pumpFrames(tester);
      expect(window.orientations, hasLength(calls));
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final dispose in [false, true]) {
    testWidgets(
      'mobile fullscreen releases orientation when ${dispose ? 'disposed' : 'hidden'}',
      (tester) async {
        _usePhoneDisplay(tester);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: false);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1920, 1080),
          ),
        );
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        await tester.pumpWidget(
          dispose
              ? const SizedBox()
              : _app(
                  session,
                  window,
                  const AppSettings.defaults(),
                  active: false,
                ),
        );
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(window.orientations.last, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final dark in [false, true]) {
    testWidgets(
      'mobile fullscreen paints black before rotating and keeps hidden bar style dark=$dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.view.display.size = const Size(390, 844);
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.resetSize);
        final engine = _FakeEngine();
        final session = _session(engine);
        final boundary = GlobalKey();
        var enteredAfterPaint = false;
        final window = _DelayedWindow(
          desktop: false,
          onEnter: () {
            expect(find.byType(Dialog), findsOneWidget);
            final render = boundary.currentContext!.findRenderObject()!;
            expect(render.debugNeedsPaint, isFalse);
            enteredAfterPaint = true;
          },
        );
        addTearDown(() async {
          if (!window.gate.isCompleted) window.gate.complete();
          await session.close();
        });
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: AndroidSystemUi(
              child: _app(
                session,
                window,
                const AppSettings.defaults(),
                theme: dark ? BiliTheme.dark() : BiliTheme.light(),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        final opens = engine.opens;
        final generation = session.sourceGeneration;

        Future<void> expectBlackStatusBar() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = (await tester.runAsync(() => render.toImage()))!;
          try {
            final pixels = (await tester.runAsync(
              () => image.toByteData(format: ImageByteFormat.rawRgba),
            ))!;
            final offset = (12 * image.width + image.width ~/ 2) * 4;
            expect(pixels.getUint32(offset), 0x000000ff);
          } finally {
            image.dispose();
          }
          final style = tester.binding.renderViews.single.debugLayer!
              .find<SystemUiOverlayStyle>(
                Offset(tester.view.physicalSize.width / 2, 0),
              );
          expect(style?.statusBarIconBrightness, Brightness.light);
          expect(style?.statusBarBrightness, Brightness.dark);
        }

        await tester.tap(findMaterialTooltip('全屏（F）'));
        // Late dimensions must not issue a native rotation before the route's
        // first paint, even while the explicit entry waits for endOfFrame.
        engine._emit(
          engine.currentSnapshot.copyWith(
            videoDimensions: const VideoDimensions(1920, 1080),
          ),
        );
        await _pumpFrames(tester);
        // The platform request is still pending; the fullscreen route must
        // already cover the browsing page before it can rotate or hide bars.
        expect(window.fullScreen, isFalse);
        expect(enteredAfterPaint, isTrue);
        expect(find.byType(Dialog), findsOneWidget);
        await expectBlackStatusBar();
        tester.view.physicalSize = const Size(844, 390);
        tester.view.display.size = const Size(844, 390);
        tester.view.padding = const FakeViewPadding();
        tester.view.viewPadding = const FakeViewPadding();
        await _pumpFrames(tester);
        await expectBlackStatusBar();
        window.gate.complete();
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
        // Transient system bars also retain the black area and white icons.
        tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
        await _pumpFrames(tester);
        await expectBlackStatusBar();
        await tester.binding.handlePopRoute();
        await _pumpFrames(tester);
        expect(window.fullScreen, isFalse);
        expect(engine.opens, opens);
        expect(session.sourceGeneration, generation);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  for (final mode in [DanmakuMode.top, DanmakuMode.scroll]) {
    testWidgets(
      'Android multi-window preserves first-row ${mode.name} danmaku',
      (tester) async {
        const landscape = Size(932, 430);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = landscape;
        tester.view.display.size = landscape;
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.resetSize);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        final window = _FakeWindowService(desktop: false);
        await window.initialize();
        addTearDown(window.dispose);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: _app(
              session,
              window,
              const AppSettings.defaults(),
              onBack: () {},
              onHome: () {},
              showNavigationInPlayer: true,
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
        await tester.pumpAndSettle();
        session.danmaku.replaceEvents([
          DanmakuEvent(id: 'first', at: Duration.zero, text: 'Top', mode: mode),
        ]);
        // Freeze a scrolling comment halfway across the screen.
        session.danmaku.seekConfirmed(
          mode == DanmakuMode.scroll
              ? const Duration(seconds: 4)
              : Duration.zero,
        );
        await _pumpFrames(tester);
        final surface = tester.state(find.byType(VideoSurface));
        final opens = engine.opens;
        const inset = FakeViewPadding(top: 20);
        tester.view.padding = tester.view.viewPadding = inset;
        await _pumpFrames(tester);
        // A transient system bar on a normal fullscreen video stays black.
        expect(await _litTopPixels(tester, boundary), 0);

        tester.view.physicalSize = const Size(640, 400);
        tester.view.padding = tester.view.viewPadding = const FakeViewPadding();
        await _sendMultiWindowMode(tester, true);
        final visible = await _litTopPixels(tester, boundary);
        expect(visible, greaterThan(0));
        tester.view.padding = tester.view.viewPadding = inset;
        await _pumpFrames(tester);
        expect(await _litTopPixels(tester, boundary), visible);
        expect(session.danmaku.frame().single.y, 0);
        final style = tester.binding.renderViews.single.debugLayer!
            .find<SystemUiOverlayStyle>(const Offset(320, 0));
        expect(style?.statusBarIconBrightness, Brightness.light);
        expect(style?.statusBarBrightness, Brightness.dark);

        // Mode can change independently of window metrics.
        await _sendMultiWindowMode(tester, false);
        expect(await _litTopPixels(tester, boundary), 0);
        await _sendMultiWindowMode(tester, true);
        expect(await _litTopPixels(tester, boundary), visible);
        await _showControls(tester);
        final back = find.byKey(const ValueKey('player-back'));
        expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(inset.top));
        expect(tester.state(find.byType(VideoSurface)), same(surface));
        expect(engine.opens, opens);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  for (final mode in ['audio', 'error']) {
    testWidgets(
      'iOS fullscreen protects the $mode header without a top inset',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(844, 390);
        tester.view.display.size = tester.view.physicalSize;
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.resetSize);
        final window = await _iosWindow(tester);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        expect(window.isFullScreen, isTrue);
        await _reportStatusBarHeight(tester, 44);
        if (mode == 'audio') {
          await session.setAudioOnly(true);
        } else {
          engine._failures.add(
            PlayerFailure(
              PlayerFailureKind.nativePlayback,
              '测试播放错误',
              engine.currentSnapshot.generation,
            ),
          );
        }
        await _pumpFrames(tester);
        final action = find.byKey(const ValueKey('player-back'));
        expect(
          mode == 'audio' ? find.text('听视频') : findMaterialTooltip('播放错误选项'),
          findsOneWidget,
        );
        expect(tester.getTopLeft(action).dy, greaterThanOrEqualTo(44));
        await _reportStatusBarHeight(tester, 0);
        // The error toolbar also centers the action within a minimum height.
        expect(tester.getTopLeft(action).dy, lessThan(12));
        await tester.tap(action);
        await _pumpFrames(tester);
        expect(window.isFullScreen, isFalse);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  }

  testWidgets(
    'iOS fullscreen yields the header to a visible system bar without a top inset',
    (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(2436, 1125);
      const sides = FakeViewPadding(left: 132, right: 132, bottom: 63);
      tester.view.padding = tester.view.viewPadding = sides;
      addTearDown(tester.view.reset);
      final window = await _iosWindow(tester);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerClockProvider.overrideWithValue(
              () => DateTime(2026, 1, 1, 22, 46),
            ),
            playerBatteryReaderProvider.overrideWithValue(
              () async => (percent: 98, charging: false),
            ),
          ],
          child: _app(session, window, const AppSettings.defaults()),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      final surface = tester.state(find.byType(VideoSurface));
      final opens = engine.opens;
      final back = find.byKey(const ValueKey('player-back'));
      final origin = tester.getTopLeft(back);
      expect(find.text('22:46'), findsOneWidget);
      expect(find.text('98%'), findsOneWidget);

      await tester.tap(findMaterialTooltip('锁定播放控件'));
      await _pumpFrames(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await _pumpFrames(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _reportStatusBarHeight(tester, 132);
      expect(findMaterialTooltip('解锁播放控件'), findsOneWidget);
      expect(back, findsNothing);
      expect(find.text('22:46'), findsNothing);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(window.isFullScreen, isTrue);
      expect(find.text('22:46'), findsNothing);
      expect(find.text('98%'), findsNothing);
      expect(tester.getTopLeft(back), origin + const Offset(0, 44));
      expect(
        tester.getTopLeft(find.byIcon(Icons.tune)).dy,
        greaterThanOrEqualTo(44),
      );
      expect(find.byKey(const ValueKey('player-mobile-title')), findsOneWidget);
      // UIKit can deliver safe-area metrics separately from the status bar.
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        top: 150,
        left: 132,
        right: 132,
        bottom: 63,
      );
      await _pumpFrames(tester);
      expect(tester.getTopLeft(back), origin + const Offset(0, 50));
      await _reportStatusBarHeight(tester, 0);
      expect(find.text('22:46'), findsOneWidget);
      expect(find.text('98%'), findsOneWidget);
      expect(tester.getTopLeft(back), origin + const Offset(0, 50));
      tester.view.padding = tester.view.viewPadding = sides;
      await _pumpFrames(tester);
      expect(tester.getTopLeft(back), origin);
      expect(tester.state(find.byType(VideoSurface)), same(surface));
      expect(engine.opens, opens);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('iOS landscape fullscreen keeps top danmaku above the inset', (
    tester,
  ) async {
    const landscape = Size(932, 430);
    const sideInsets = FakeViewPadding(left: 59, right: 59, bottom: 21);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = landscape;
    tester.view.display.size = landscape;
    tester.view.padding = tester.view.viewPadding = sideInsets;
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.resetSize);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: _app(
          session,
          _FakeWindowService(desktop: false),
          const AppSettings.defaults(),
        ),
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await tester.tapAt(_surfacePoint(tester));
    await _pumpSurfaceTap(tester);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-controls')), findsNothing);

    session.danmaku.replaceEvents(const [
      DanmakuEvent(
        id: 'top',
        at: Duration.zero,
        text: 'Top danmaku',
        mode: DanmakuMode.top,
      ),
    ]);
    session.danmaku.seekConfirmed(Duration.zero);
    await _pumpFrames(tester);

    final visiblePixels = await _litTopPixels(tester, boundary);
    expect(visiblePixels, greaterThan(0));
    const reportedInsets = FakeViewPadding(
      top: 20,
      left: 59,
      right: 59,
      bottom: 21,
    );
    tester.view.padding = tester.view.viewPadding = reportedInsets;
    await _pumpFrames(tester);
    expect(await _litTopPixels(tester, boundary), visiblePixels);
    expect(
      tester.binding.renderViews.single.debugLayer!
          .find<SystemUiOverlayStyle>(const Offset(466, 0))
          ?.statusBarBrightness,
      Brightness.dark,
    );
    await _showControls(tester);
    final back = find.byKey(const ValueKey('player-back'));
    expect(
      tester.getTopLeft(back).dy,
      greaterThanOrEqualTo(reportedInsets.top),
    );
    // An iPad in split view still has a black video surface in fullscreen.
    tester.view.display.size = const Size(1366, 1024);
    await _pumpFrames(tester);
    expect(
      tester.binding.renderViews.single.debugLayer!
          .find<SystemUiOverlayStyle>(const Offset(466, 10))
          ?.statusBarBrightness,
      Brightness.dark,
    );
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final action in ['button', 'back', 'escape', 'swipe', 'multi-window']) {
    for (final dark in [false, true]) {
      testWidgets(
        'mobile fullscreen exit waits for portrait insets action=$action dark=$dark',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          tester.view.display.size = const Size(390, 844);
          tester.view.padding = const FakeViewPadding(top: 24);
          tester.view.viewPadding = const FakeViewPadding(top: 24);
          addTearDown(tester.view.reset);
          addTearDown(tester.view.display.resetSize);
          final engine = _FakeEngine()..surfaceColor = Colors.white;
          final session = _session(engine);
          final exitGate = Completer<void>();
          final window = _DelayedWindow(
            desktop: false,
            keepPortrait: true,
            exitGate: exitGate,
          )..gate.complete();
          if (action == 'multi-window') {
            await window.initialize();
            addTearDown(window.dispose);
          }
          addTearDown(() async {
            if (!exitGate.isCompleted) exitGate.complete();
            await session.close();
          });
          final boundary = GlobalKey();
          Future<void> expectBlackFrame() async {
            final render =
                boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            final image = (await tester.runAsync(() => render.toImage()))!;
            try {
              final pixels = (await tester.runAsync(
                () => image.toByteData(format: ImageByteFormat.rawRgba),
              ))!;
              final offset = (12 * image.width + image.width ~/ 2) * 4;
              expect(pixels.getUint32(offset), 0x000000ff);
            } finally {
              image.dispose();
            }
          }

          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: _app(
                session,
                window,
                const AppSettings.defaults(),
                theme: dark ? BiliTheme.dark() : BiliTheme.light(),
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          engine._emit(
            engine.currentSnapshot.copyWith(
              videoDimensions: const VideoDimensions(1920, 1080),
            ),
          );
          final opens = engine.opens;
          final generation = session.sourceGeneration;
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
          tester.view.physicalSize = const Size(844, 390);
          tester.view.display.size = const Size(844, 390);
          tester.view.padding = const FakeViewPadding();
          tester.view.viewPadding = const FakeViewPadding();
          await _pumpFrames(tester);
          switch (action) {
            case 'button':
              await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
            case 'multi-window':
              tester.view.physicalSize = const Size(640, 400);
              tester.view.padding = tester.view.viewPadding =
                  const FakeViewPadding(top: 24);
              await _sendMultiWindowMode(tester, true);
              expect(await _litTopPixels(tester, boundary), greaterThan(0));
              await tester.binding.handlePopRoute();
            case 'back':
              await tester.binding.handlePopRoute();
            case 'escape':
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            case 'swipe':
              await tester.dragFrom(
                tester.getCenter(
                  find.byKey(const ValueKey('player-surface-tap-target')),
                ),
                const Offset(0, 65),
              );
          }
          await _pumpFrames(tester);
          expect(window.exitCalls, 1);
          expect(window.fullScreen, isTrue);
          expect(find.byType(Dialog), findsOneWidget);
          await expectBlackFrame();
          if (action == 'multi-window') {
            // Dismissing the floating window removes its caption before
            // portrait status-bar insets arrive. The exit cover must persist.
            tester.view.padding = tester.view.viewPadding =
                const FakeViewPadding();
            await _sendMultiWindowMode(tester, false);
            await expectBlackFrame();
          }
          // A second Back cannot remove the cover or enqueue another restore.
          await tester.binding.handlePopRoute();
          await _pumpFrames(tester);
          expect(window.exitCalls, 1);
          exitGate.complete();
          await _pumpFrames(tester);
          expect(window.fullScreen, isFalse);
          expect(find.byType(Dialog), findsOneWidget);
          // Native method completion, portrait metrics and status-bar insets
          // arrive separately. Every intermediate frame must stay covered.
          tester.view.physicalSize = const Size(390, 844);
          tester.view.display.size = const Size(390, 844);
          await _pumpFrames(tester);
          expect(find.byType(Dialog), findsOneWidget);
          var portraitPainted = false;
          tester.binding.addPostFrameCallback((_) {
            expect(find.byType(Dialog), findsOneWidget);
            portraitPainted = true;
          });
          tester.view.padding = const FakeViewPadding(top: 24);
          tester.view.viewPadding = const FakeViewPadding(top: 24);
          await tester.pump();
          expect(portraitPainted, isTrue);
          await expectBlackFrame();
          await _pumpFrames(tester);
          expect(find.byType(Dialog), findsNothing);
          expect(window.exitCalls, 1);
          expect(engine.opens, opens);
          expect(session.sourceGeneration, generation);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
        variant: TargetPlatformVariant({
          TargetPlatform.android,
          if (action != 'multi-window') TargetPlatform.iOS,
        }),
      );
    }
  }

  for (final finish in ['timeout', 'hidden', 'disposed']) {
    testWidgets('mobile fullscreen exit releases layout wait when $finish', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(844, 390);
      tester.view.display.size = const Size(844, 390);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.resetSize);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _DelayedWindow(desktop: false, keepPortrait: true)
        ..gate.complete();
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.binding.handlePopRoute();
      await _pumpFrames(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(window.fullScreen, isFalse);
      switch (finish) {
        case 'timeout':
          await tester.pump(const Duration(seconds: 2));
        case 'hidden':
          await tester.pumpWidget(
            _app(session, window, const AppSettings.defaults(), active: false),
          );
        case 'disposed':
          await tester.pumpWidget(const SizedBox());
      }
      await _pumpFrames(tester);
      expect(find.byType(Dialog), findsNothing);
      expect(window.exitCalls, 1);
      expect(engine.maxSurfaces, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  testWidgets('cancelled mobile fullscreen drops queued orientation updates', (
    tester,
  ) async {
    _usePhoneDisplay(tester);
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _DelayedWindow(desktop: false);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    engine._emit(
      engine.currentSnapshot.copyWith(
        videoDimensions: const VideoDimensions(1080, 1920),
      ),
    );
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults(), active: false),
    );
    await _pumpFrames(tester);
    window.gate.complete();
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    expect(window.orientations, [FullScreenOrientation.landscape, null]);
    expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'workspace close exits fullscreen and held repeats cannot close a new page',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await _focusRecommendation(
        tester,
        session,
        settings: const AppSettings.defaults(
          navigationMode: WorkspaceNavigationMode.multipleTabs,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await _pumpFrames(tester);
      await _showControls(tester);
      expect(findMaterialTooltip('退出全屏（Esc）'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyW);
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('workspace-tab-tab-1')), findsNothing);
      expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsOneWidget);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyW);
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('workspace-tab-tab-2')), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(engine.maxSurfaces, 1);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final (mode, concurrent) in [
    for (final mode in WorkspaceNavigationMode.values)
      for (final allowed in [false, true]) (mode, allowed),
  ]) {
    testWidgets(
      'workspace scopes players and enforces ${mode.name} playback (concurrent: $concurrent)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final sessions = <PlaybackSession>[];
        final manager = PlaybackManager(
          createSession: (sleepTimer) {
            final session = _session(_FakeEngine(), sleepTimer: sleepTimer);
            sessions.add(session);
            return session;
          },
        );
        addTearDown(manager.close);
        final settings = _Settings()
          ..value = AppSettings.defaults(
            navigationMode: mode,
            allowConcurrentPlayback: concurrent,
            closeTabOnDoubleClick: true,
          );
        final second = VideoDetail(
          summary: const VideoSummary(
            id: VideoId('BV2abc123456'),
            title: '第二个视频',
            coverUrl: '',
            author: 'UP',
            duration: Duration(minutes: 3),
          ),
          description: '',
          parts: const [
            VideoPart(
              cid: '456',
              page: 1,
              title: '第二个视频',
              duration: Duration(minutes: 3),
            ),
          ],
        );
        final router = createBiliRouter(
          initialLocation: '/video/${_detail.summary.id.value}',
          playerBuilder: (_, detail, part) => PlaybackPanel(
            detail: detail,
            part: part,
            settings: settings.value,
            onToggleComments: () {},
            window: _FakeWindowService(),
          ),
        );
        addTearDown(router.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackManagerProvider.overrideWithValue(manager),
              settingsRepositoryProvider.overrideWithValue(settings),
              for (final video in [_detail, second]) ...[
                videoDetailProvider(video.summary.id)
                    .overrideWith((_) => video),
                relatedVideosProvider(video.summary.id).overrideWith((_) => []),
              ],
            ],
            child: InputTestApp.router(
              builder: AppNoticeHost.builder,
              routerConfig: router,
            ),
          ),
        );
        await _pumpFrames(tester);
        expect(sessions.length, 1);
        final firstSession = sessions.first;
        await firstSession.seek(const Duration(milliseconds: 1234));
        final generation = firstSession.sourceGeneration;
        router.go('/video/${second.summary.id.value}');
        await _pumpFrames(tester);
        if (mode != WorkspaceNavigationMode.multipleTabs) {
          expect(sessions.length, 1);
          expect(firstSession.sourceGeneration, greaterThan(generation));
          expect(firstSession.detail?.summary.id, second.summary.id);
          expect((firstSession.engine as _FakeEngine).activeSurfaces, 1);
          await firstSession.pause();
          await firstSession.seek(const Duration(seconds: 24));
          await tester.binding.handlePopRoute();
          await _pumpFrames(tester);
          expect(firstSession.detail?.summary.id, _detail.summary.id);
          expect(firstSession.snapshots.value.phase, PlaybackPhase.playing);
          await firstSession.pause();
          await firstSession.setRate(1.5);
          expect(
            firstSession.snapshots.value.position,
            const Duration(milliseconds: 1234),
          );
          router.go('/video/${second.summary.id.value}');
          await _pumpFrames(tester);
          expect(
            firstSession.snapshots.value.position,
            const Duration(seconds: 24),
          );
          expect(firstSession.snapshots.value.desiredPlaying, isFalse);
          expect(
            firstSession.snapshots.value.phase,
            isNot(PlaybackPhase.playing),
          );
          final container = ProviderScope.containerOf(
            tester.element(find.byType(PlaybackPanel)),
          );
          final controller = container.read(
            settingsControllerProvider.notifier,
          );
          final beforeModeChange = firstSession.sourceGeneration;
          for (final targetMode in [
            WorkspaceNavigationMode.multipleTabs,
            WorkspaceNavigationMode.singlePage,
            WorkspaceNavigationMode.dualTabs,
          ]) {
            await controller.setNavigationMode(targetMode);
            await _pumpFrames(tester);
            expect(sessions.length, 1);
            expect(firstSession.sourceGeneration, beforeModeChange);
            expect(firstSession.snapshots.value.desiredPlaying, isFalse);
            expect(
              firstSession.snapshots.value.phase,
              isNot(PlaybackPhase.playing),
            );
          }
          await tester.binding.handlePopRoute();
          await _pumpFrames(tester);
          expect(firstSession.detail?.summary.id, _detail.summary.id);
          expect(firstSession.snapshots.value.desiredPlaying, isFalse);
          expect(
            firstSession.snapshots.value.phase,
            isNot(PlaybackPhase.playing),
          );
          expect(firstSession.snapshots.value.rate, 1.5);
          await tester.binding.handlePopRoute();
          await _pumpFrames(tester);
          expect(find.byType(PlaybackPanel), findsNothing);
          expect(firstSession.media, isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          final closing = manager.close();
          for (var i = 0; i < 5; i++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump();
          }
          await closing;
          return;
        }
        expect(sessions.length, 2);
        final secondSession = sessions.last;
        expect(secondSession.detail?.summary.id, second.summary.id);
        expect(secondSession.snapshots.value.phase, PlaybackPhase.playing);
        final muteButton = findMaterialTooltip('将标签页静音');
        final unmuteButton = findMaterialTooltip('取消标签页静音');
        if (mode == WorkspaceNavigationMode.multipleTabs) {
          expect(muteButton, findsNWidgets(concurrent ? 2 : 1));
          if (concurrent) {
            final activeRoute = router.routeInformationProvider.value.uri;
            final secondVolume = secondSession.commandVolume;
            await firstSession.setVolume(37);
            await tester.tap(muteButton.first, kind: PointerDeviceKind.mouse);
            await _pumpFrames(tester);
            expect(firstSession.snapshots.value.volume, 0);
            expect(firstSession.snapshots.value.phase, PlaybackPhase.playing);
            expect(secondSession.commandVolume, secondVolume);
            expect(muteButton, findsOneWidget);
            expect(unmuteButton, findsOneWidget);
            await firstSession.pause();
            await _pumpFrames(tester);
            expect(unmuteButton, findsNothing);
            await firstSession.togglePlaying();
            await _pumpFrames(tester);
            await tester.tap(unmuteButton, kind: PointerDeviceKind.mouse);
            await _pumpFrames(tester);
            expect(firstSession.snapshots.value.volume, 37);
            expect(muteButton, findsNWidgets(2));
            expect(router.routeInformationProvider.value.uri, activeRoute);
            expect(manager.selectedSession, same(secondSession));
          }
        } else {
          expect(muteButton, findsNothing);
        }
        expect(
          firstSession.snapshots.value.phase,
          mode == WorkspaceNavigationMode.multipleTabs && concurrent
              ? PlaybackPhase.playing
              : PlaybackPhase.paused,
        );
        expect(firstSession.sourceGeneration, generation);
        expect((firstSession.engine as _FakeEngine).activeSurfaces, 0);
        expect((secondSession.engine as _FakeEngine).activeSurfaces, 1);

        // Reorder the hidden player, then the visible one. Neither move
        // should be interpreted as a visit, even with concurrent playback.
        final route = router.routeInformationProvider.value.uri;
        final engines = sessions.map((s) => s.engine as _FakeEngine).toList();
        final counts = [for (final e in engines) (e.opens, e.pauses, e.seeks)];
        final secondGeneration = secondSession.sourceGeneration;
        if (concurrent) {
          await firstSession.toggleMute(tabOnly: true);
          await _pumpFrames(tester);
        }
        for (final id in [1, 2]) {
          final tab = find.byKey(ValueKey('workspace-tab-tab-$id'));
          final label = find.descendant(of: tab, matching: find.byType(Text));
          final start = tester.getCenter(tab);
          final drag = await tester.startGesture(
            tester.getCenter(label),
            kind: PointerDeviceKind.mouse,
          );
          await drag.moveBy(const Offset(140, 0));
          await _pumpFrames(tester);
          expect(manager.selectedSession, same(secondSession));
          await drag.up();
          await tester.pump(const Duration(milliseconds: 300));
          await _pumpFrames(tester);
          expect(tester.getCenter(tab).dx, greaterThan(start.dx));
          expect(router.routeInformationProvider.value.uri, route);
          expect(manager.selectedSession, same(secondSession));
          expect(manager.sessionFor('tab-1'), same(firstSession));
          expect(manager.sessionFor('tab-2'), same(secondSession));
          expect(firstSession.sourceGeneration, generation);
          expect(secondSession.sourceGeneration, secondGeneration);
          expect(engines.first.activeSurfaces, 0);
          expect(engines.last.activeSurfaces, 1);
          expect([
            for (final e in engines) (e.opens, e.pauses, e.seeks),
          ], counts);
          if (concurrent) expect(unmuteButton, findsOneWidget);
        }
        if (concurrent) {
          await tester.tap(unmuteButton, kind: PointerDeviceKind.mouse);
          await _pumpFrames(tester);
          expect(firstSession.snapshots.value.volume, 37);
        }
        // The click hands off the surface and playback before the double-click
        // window expires. Switching back quickly must not close either tab.
        for (final (id, target, other) in [
          (1, firstSession, secondSession),
          (2, secondSession, firstSession),
        ]) {
          final tab = find.byKey(ValueKey('workspace-tab-tab-$id'));
          // A playing tab's center can fall inside the mute button.
          await tester.tap(
            find.descendant(of: tab, matching: find.byType(Text)),
            kind: PointerDeviceKind.mouse,
          );
          await _pumpFrames(tester);
          expect(
            router.routeInformationProvider.value.uri.queryParameters['tab'],
            'tab-$id',
          );
          expect(manager.selectedSession, same(target));
          expect((target.engine as _FakeEngine).activeSurfaces, 1);
          expect((other.engine as _FakeEngine).activeSurfaces, 0);
          expect(target.snapshots.value.phase, PlaybackPhase.playing);
          expect(
            other.snapshots.value.phase,
            concurrent ? PlaybackPhase.playing : PlaybackPhase.paused,
          );
        }
        expect(sessions, hasLength(2));
        expect(firstSession.sourceGeneration, generation);
        // Mode changes preserve the page/provider identity and media sources.
        final container = ProviderScope.containerOf(
          tester.element(find.byType(PlaybackPanel).last),
          listen: false,
        );
        final controller = container.read(settingsControllerProvider.notifier);
        await controller.setNavigationMode(WorkspaceNavigationMode.dualTabs);
        await _pumpFrames(tester);
        expect(firstSession.snapshots.value.phase, PlaybackPhase.paused);
        expect(secondSession.snapshots.value.phase, PlaybackPhase.playing);
        await controller.setNavigationMode(
          WorkspaceNavigationMode.multipleTabs,
        );
        await _pumpFrames(tester);
        expect(
          firstSession.snapshots.value.phase,
          concurrent ? PlaybackPhase.playing : PlaybackPhase.paused,
        );
        await controller.setAllowConcurrentPlayback(true);
        await _pumpFrames(tester);
        expect(firstSession.snapshots.value.phase, PlaybackPhase.playing);
        // The real settings page changes policy without replacing either source.
        router.go('/settings?section=layout');
        await _pumpFrames(tester);
        final toggle = find.widgetWithText(SwitchListTile, '允许多个标签页同时播放');
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await _pumpFrames(tester);
        expect(settings.value.allowConcurrentPlayback, isFalse);
        expect(firstSession.snapshots.value.phase, PlaybackPhase.paused);
        expect(secondSession.snapshots.value.phase, PlaybackPhase.playing);
        expect(firstSession.sourceGeneration, generation);
        await firstSession.pause();
        await tester.tap(toggle);
        await _pumpFrames(tester);
        expect(settings.value.allowConcurrentPlayback, isTrue);
        expect(firstSession.snapshots.value.phase, PlaybackPhase.paused);
        expect(secondSession.snapshots.value.phase, PlaybackPhase.playing);
        await firstSession.togglePlaying();
        await _pumpFrames(tester);
        expect(sessions.length, 2);
        router.go('/video/${_detail.summary.id.value}');
        await _pumpFrames(tester);
        expect(
          firstSession.snapshots.value.position,
          const Duration(milliseconds: 1234),
        );
        expect(firstSession.sourceGeneration, generation);
        // Closing the visible tab must leave the other tab's stream running.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _pumpFrames(tester);
        expect(secondSession.snapshots.value.phase, PlaybackPhase.playing);
        expect(firstSession.media, isNull);
        expect(muteButton, findsOneWidget);
        final remainingEngine = secondSession.engine as _FakeEngine;
        remainingEngine._emit(
          remainingEngine.currentSnapshot.copyWith(phase: PlaybackPhase.ended),
        );
        await _pumpFrames(tester);
        expect(muteButton, findsNothing);
        expect(unmuteButton, findsNothing);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        final closing = manager.close();
        // Provider disposal and broadcast stream closure cross Riverpod's real
        // scheduler and the widget test's fake clock; drain both before teardown.
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
          await tester.pump();
        }
        await closing;
      },
    );
  }

  testWidgets(
    'control visibility preserves scrolling danmaku inline and fullscreen',
    (tester) async {
      final engine = _FakeEngine();
      var now = Duration.zero;
      final session = _session(engine, danmakuNow: () => now);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), AppSettings(danmakuMaxOnScreen: 1)),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      for (final fullscreen in [false, true]) {
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        session.danmaku.replaceEvents(const [
          DanmakuEvent(
            id: 'warmup',
            at: Duration.zero,
            text: 'warmup',
            mode: DanmakuMode.top,
          ),
          DanmakuEvent(
            id: 'dropped',
            at: Duration(seconds: 1),
            text: 'dropped',
          ),
          DanmakuEvent(
            id: 'visible',
            at: Duration(seconds: 4),
            text: 'visible',
          ),
        ]);
        session.danmaku.seekConfirmed(Duration.zero);
        for (var halfSecond = 0; halfSecond <= 10; halfSecond++) {
          now += const Duration(milliseconds: 500);
          engine._emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.playing,
              position: Duration(milliseconds: halfSecond * 500),
            ),
          );
          await tester.pump();
        }
        await session.pause();
        await tester.pump();
        final before = session.danmaku.frame().single;
        expect(before.event.id, 'visible');
        final generation = engine.currentSnapshot.generation;
        final controls = find.byKey(const ValueKey('player-controls'));
        final target = find.byKey(const ValueKey('player-surface-tap-target'));
        for (final visible in [false, true, false, true]) {
          await tester.tapAt(tester.getTopLeft(target) + const Offset(130, 70));
          await _pumpSurfaceTap(tester);
          await tester.pump();
          expect(controls, visible ? findsOneWidget : findsNothing);
          expect(
            tester
                .widget<DanmakuOverlay>(find.byType(DanmakuOverlay))
                .bottomInset,
            48,
          );
          final after = session.danmaku.frame().single;
          expect(after.event.id, before.event.id);
          expect(after.x, before.x);
          expect(after.y, before.y);
          expect(engine.currentSnapshot.position, const Duration(seconds: 5));
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
        }
      }
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final (content, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    for (final mode in PlayerControlsMode.values) {
      for (final (width, area) in [(320.0, .75), (800.0, 1.0)]) {
        testWidgets(
          'control visibility preserves all danmaku lanes for $content ${mode.name} width=$width',
          (tester) async {
            final engine = _FakeEngine();
            final session = _session(engine, danmakuNow: () => Duration.zero);
            addTearDown(session.close);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                AppSettings(playerControlsMode: mode, danmakuArea: area),
                width: width,
                target: target,
              ),
            );
            await _pumpFrames(tester);
            await session.pause();
            final controls = find.byKey(const ValueKey('player-controls'));
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: const Offset(-10, -10));

            Future<void> setControls(bool visible) async {
              if (mode == PlayerControlsMode.dynamic) {
                // Enter before exiting so the initial dynamic controls also hide.
                await mouse.moveTo(_surfacePoint(tester));
                await tester.pump();
                if (!visible) {
                  await mouse.moveTo(const Offset(-10, -10));
                }
              } else if (controls.evaluate().isNotEmpty != visible) {
                await tester.tapAt(_surfacePoint(tester));
              }
              await _pumpSurfaceTap(tester);
              expect(controls, visible ? findsOneWidget : findsNothing);
            }

            for (final fullscreen in [false, true]) {
              if (fullscreen) {
                await setControls(true);
                await tester.tap(findMaterialTooltip('全屏（F）'));
                await _pumpFrames(tester);
              }
              await setControls(false);
              session.danmaku.replaceEvents([
                for (final mode in DanmakuMode.values)
                  for (var lane = 0; lane < 20; lane++)
                    DanmakuEvent(
                      id: '${mode.name}-$lane',
                      at: Duration.zero,
                      text: '${mode.name} $lane',
                      mode: mode,
                    ),
              ]);
              session.danmaku.seekConfirmed(const Duration(seconds: 1));
              await _pumpFrames(tester);
              final before = [
                for (final item in session.danmaku.frame())
                  (item.event.id, item.x, item.y),
              ];
              for (final mode in DanmakuMode.values) {
                expect(
                  before.where((item) => item.$1.startsWith(mode.name)).length,
                  greaterThan(1),
                );
              }
              final generation = session.sourceGeneration;
              final pending = session.danmaku.pendingCount;
              final dropped = session.danmaku.dropped;
              for (final visible in [true, false, true, false]) {
                await setControls(visible);
                expect([
                  for (final item in session.danmaku.frame())
                    (item.event.id, item.x, item.y),
                ], before);
                expect(session.danmaku.pendingCount, pending);
                expect(session.danmaku.dropped, dropped);
                expect(session.sourceGeneration, generation);
                expect(session.snapshots.value.desiredPlaying, isFalse);
                expect(engine.opens, 1);
                expect(engine.maxSurfaces, 1);
              }
            }
            await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  for (final controlsVisible in [true, false]) {
    testWidgets(
      'fullscreen round trips preserve scrolling danmaku with controls $controlsVisible',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        var now = Duration.zero;
        final session = _session(engine, danmakuNow: () => now);
        final window = _FakeWindowService();
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, window, AppSettings(danmakuMaxOnScreen: 1), width: 800),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        final target = find.byKey(const ValueKey('player-surface-tap-target'));
        if (!controlsVisible) {
          await tester.tapAt(tester.getTopLeft(target) + const Offset(130, 70));
          await _pumpSurfaceTap(tester);
        }
        session.danmaku.replaceEvents(const [
          DanmakuEvent(
            id: 'warmup',
            at: Duration.zero,
            text: 'warmup',
            mode: DanmakuMode.top,
          ),
          DanmakuEvent(
            id: 'dropped',
            at: Duration(seconds: 1),
            text: 'dropped',
          ),
          DanmakuEvent(
            id: 'visible',
            at: Duration(seconds: 4),
            text: 'visible',
          ),
          DanmakuEvent(id: 'future', at: Duration(seconds: 14), text: 'future'),
        ]);
        session.danmaku.seekConfirmed(Duration.zero);
        for (var halfSecond = 0; halfSecond <= 10; halfSecond++) {
          now += const Duration(milliseconds: 500);
          engine._emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.playing,
              position: Duration(milliseconds: halfSecond * 500),
            ),
          );
          await tester.pump();
        }
        await session.pause();
        await tester.pump();
        final before = session.danmaku.frame().single;
        expect(before.event.id, 'visible');
        final generation = session.sourceGeneration;
        final pending = session.danmaku.pendingCount;
        final dropped = session.danmaku.dropped;
        final layouts = session.danmaku.textLayoutCount;
        final inlineWidth = tester.getSize(find.byType(DanmakuOverlay)).width;
        for (final fullscreen in [true, false, true, false]) {
          final point = tester.getTopLeft(target) + const Offset(130, 70);
          await tester.tapAt(point, kind: PointerDeviceKind.mouse);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tapAt(point, kind: PointerDeviceKind.mouse);
          await _pumpFrames(tester);
          await _pumpSurfaceTap(tester);
          expect(window.fullScreen, fullscreen);
          final controls = find.byKey(const ValueKey('player-controls'));
          expect(controls, controlsVisible ? findsOneWidget : findsNothing);
          expect(session.danmaku.visibleCount, 1);
          expect(session.danmaku.pendingCount, pending);
          expect(session.danmaku.textLayoutCount, layouts);
          final after = session.danmaku.frame().single;
          final width = tester.getSize(find.byType(DanmakuOverlay)).width;
          expect(after.event.id, before.event.id);
          expect(
            after.x,
            closeTo(before.x + (width - inlineWidth) * 7 / 8, .001),
          );
          expect(after.y, before.y);
          expect(session.danmaku.dropped, dropped);
          expect(engine.currentSnapshot.position, const Duration(seconds: 5));
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(session.sourceGeneration, generation);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
        }
        await session.togglePlaying();
        now += const Duration(milliseconds: 500);
        engine._emit(
          engine.currentSnapshot.copyWith(
            position: const Duration(milliseconds: 5500),
          ),
        );
        await tester.pump();
        final resumed = session.danmaku.frame().single;
        expect(resumed.event.id, before.event.id);
        expect(resumed.x, lessThan(before.x));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('top margin settings reach the shared playback overlay', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final window = _FakeWindowService();
    for (final margin in [40.0, 80.0, 0.0]) {
      await tester.pumpWidget(
        _app(
          session,
          window,
          AppSettings(danmakuTopMargin: margin),
          width: 800,
        ),
      );
      await _pumpFrames(tester);
      await session.pause();
      session.danmaku.replaceEvents(const [
        DanmakuEvent(id: 'one', at: Duration.zero, text: 'one'),
      ]);
      session.danmaku.seekConfirmed(const Duration(seconds: 1));
      await tester.pump();
      expect(session.danmaku.frame().single.y, margin);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
    }
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  testWidgets('row gap settings update VOD without reopening the player', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final window = _FakeWindowService();
    double? textHeight;
    for (final gap in [0.0, 20.0, 0.0, 5.0]) {
      await tester.pumpWidget(
        _app(session, window, AppSettings(danmakuLineSpacing: gap), width: 800),
      );
      await _pumpFrames(tester);
      await session.pause();
      session.danmaku.replaceEvents(const [
        DanmakuEvent(id: 'one', at: Duration(seconds: 1), text: 'line'),
        DanmakuEvent(id: 'two', at: Duration(seconds: 1), text: 'line'),
      ]);
      session.danmaku.seekConfirmed(const Duration(seconds: 1));
      final frame = session.danmaku.frame();
      expect(frame, hasLength(2));
      final laneHeight = frame[1].y - frame[0].y;
      textHeight ??= laneHeight;
      expect(laneHeight, textHeight + gap);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
    }
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final width in [320.0, 1200.0]) {
    testWidgets('volume drags continuously at width $width and fullscreen', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      final compact = width == 320;
      tester.view.physicalSize = Size(compact ? 400 : 1400, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          width: width,
          textScale: compact ? 2 : 1,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      await session.seek(const Duration(seconds: 45));
      final generation = engine.currentSnapshot.generation;
      final slider = find.byKey(
        ValueKey(compact ? 'player-more-volume' : 'player-volume-slider'),
      );
      final menu = findMaterialTooltip(compact ? '更多播放选项' : '音量');

      for (final fullscreen in [false, true]) {
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        expect(
          findMaterialTooltip('音量'),
          compact ? findsNothing : findsOneWidget,
        );
        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(slider, findsOneWidget);
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).divisions, isNull);
        final rect = tester.getRect(slider);
        final gesture = await tester.startGesture(rect.center);
        await tester.pump();
        await gesture.moveTo(
          Offset(rect.left + rect.width * .38, rect.center.dy),
        );
        await tester.pump();
        expect(engine.currentSnapshot.volume, inExclusiveRange(25, 50));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(slider, findsOneWidget);
        expect(
          find.text('音量 ${engine.currentSnapshot.volume.round()}%'),
          findsOneWidget,
        );

        await session.setVolume(63.5);
        await tester.pump();
        expect(tester.widget<Slider>(slider).value, 63.5);
        expect(find.text('音量 64%'), findsOneWidget);
        await tester.tapAt(Offset(rect.left + 1, rect.center.dy));
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.volume, 0);
        expect(find.text('音量 0%'), findsOneWidget);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(slider, findsNothing);
        expect(
          find.byIcon(Icons.volume_off_outlined),
          compact ? findsNothing : findsOneWidget,
        );

        await tester.tap(menu);
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).value, 0);
        await tester.ensureVisible(slider);
        await tester.pumpAndSettle();
        final reopenedRect = tester.getRect(slider);
        await tester.tapAt(
          Offset(reopenedRect.right - 1, reopenedRect.center.dy),
        );
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.volume, 100);
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.position, const Duration(seconds: 45));
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(engine.currentSnapshot.generation, generation);
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        expect(tester.takeException(), isNull);
      }
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final (content, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('live', const LivePlaybackTarget('12')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    testWidgets(
      '$content player wheel adjusts volume inline and fullscreen',
      (tester) async {
        final engine = _FakeEngine()..interactiveSurface = true;
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            AppSettings(shortcuts: ShortcutSettings(enabled: false)),
            target: target,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await session.pause();
        final generation = engine.currentSnapshot.generation;
        final position = engine.currentSnapshot.position;
        final wheelDistance = defaultTargetPlatform == TargetPlatform.macOS
            ? 40.0
            : 120.0;
        for (final fullscreen in [false, true]) {
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏'));
            await _pumpFrames(tester);
          }
          final point = tester.getCenter(
            find.byKey(const ValueKey('player-surface-tap-target')),
          );
          await session.setVolume(50);
          _wheel(tester, point, Offset(0, -wheelDistance));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 55);
          expect(find.text('音量 55%'), findsOneWidget);
          _wheel(tester, point, Offset(0, wheelDistance));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 50);
          await session.setVolume(98);
          _wheel(tester, point, Offset(0, -wheelDistance));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 100);
          await session.setVolume(2);
          _wheel(tester, point, Offset(0, wheelDistance));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 0);
          expect(engine.currentSnapshot.position, position);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.surfaceGestures, 0);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
        }
        await tester.tap(findMaterialTooltip('退出全屏'));
        await _pumpFrames(tester);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.windows,
      }),
    );
  }

  testWidgets(
    'macOS player wheel preserves distance across split events inline and fullscreen',
    (tester) async {
      final engine = _FakeEngine()..interactiveSurface = true;
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(shortcuts: ShortcutSettings(enabled: false)),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      final generation = engine.currentSnapshot.generation;
      final position = engine.currentSnapshot.position;
      for (final fullscreen in [false, true]) {
        if (fullscreen) {
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏'));
          await _pumpFrames(tester);
        }
        final point = tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        for (final (count, dy, expected) in <(int, double, double)>[
          (1, -40, 55),
          (20, -2, 55),
          (1, -120, 65),
          (20, -6, 65),
          (1, 120, 35),
          (20, 6, 35),
          (10, -.01, 50.0125),
          (10, .01, 49.9875),
          (1, -400, 100),
          (1, 400, 0),
        ]) {
          await session.setVolume(50);
          for (var i = 0; i < count; i++) {
            _wheel(tester, point, Offset(0, dy));
          }
          expect(session.commandVolume, closeTo(expected, .000001));
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, closeTo(expected, .000001));
          expect(engine.currentSnapshot.position, position);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.generation, generation);
          expect(engine.surfaceGestures, 0);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
        }
      }
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('退出全屏'));
      await _pumpFrames(tester);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'macOS player wheel accumulates split distances before engine confirmation',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await session.pause();
      await session.setVolume(50);
      final gate = Completer<void>();
      engine.nextVolume = gate;
      final point = tester.getCenter(
        find.byKey(const ValueKey('player-surface-tap-target')),
      );
      for (var i = 0; i < 20; i++) {
        _wheel(tester, point, const Offset(0, -2));
      }
      expect(session.commandVolume, 55);
      expect(engine.currentSnapshot.volume, 50);
      gate.complete();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, 55);
      expect(find.text('音量 55%'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('player wheel consumes scrolling only inside the picture', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    final scroll = ScrollController();
    addTearDown(session.close);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playbackSessionProvider.overrideWithValue(session)],
        child: InputTestApp(
          builder: AppNoticeHost.builder,
          home: Scaffold(
            body: SingleChildScrollView(
              controller: scroll,
              child: Column(
                children: [
                  SizedBox(
                    width: 600,
                    height: 340,
                    child: PlaybackPanel(
                      detail: _detail,
                      part: _part,
                      settings: const AppSettings.defaults(),
                      onToggleComments: () {},
                      window: _FakeWindowService(),
                    ),
                  ),
                  const SizedBox(height: 1200),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await _pumpFrames(tester);
    await session.pause();
    final point = tester.getCenter(find.byType(PlaybackPanel));
    _wheel(tester, point, const Offset(0, 120));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 95);
    expect(scroll.offset, 0);
    _wheel(tester, const Offset(400, 500), const Offset(0, 120));
    await _pumpFrames(tester);
    expect(scroll.offset, greaterThan(0));
    expect(engine.currentSnapshot.volume, 95);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('player wheel respects modal, lifecycle and hidden-page guards', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    addTearDown(() => _resumeApp(tester));
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await session.pause();
    final surface = find.byKey(const ValueKey('player-surface-tap-target'));
    final point = tester.getCenter(surface);
    _wheel(tester, point, const Offset(-120, 0));
    _wheel(
      tester,
      point,
      const Offset(0, 120),
      kind: PointerDeviceKind.trackpad,
    );
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 100);
    final context = tester.element(surface);
    unawaited(
      showDialog<void>(
        context: context,
        requestFocus: false,
        builder: (_) => const AlertDialog(content: Text('wheel guard')),
      ),
    );
    await tester.pumpAndSettle();
    _wheel(tester, point, const Offset(0, 120));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 100);
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    _wheel(tester, point, const Offset(0, 120));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 100);
    _resumeApp(tester);
    _wheel(tester, point, const Offset(0, 120));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 95);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        active: false,
      ),
    );
    await _pumpFrames(tester);
    _wheel(tester, point, const Offset(0, 120));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 95);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('rapid player wheel input accumulates pending volume targets', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await session.pause();
    await session.setVolume(50);
    final gate = Completer<void>();
    engine.nextVolume = gate;
    final point = tester.getCenter(
      find.byKey(const ValueKey('player-surface-tap-target')),
    );
    for (var i = 0; i < 5; i++) {
      _wheel(tester, point, const Offset(0, -120));
    }
    expect(session.commandVolume, 75);
    expect(engine.currentSnapshot.volume, 50);
    gate.complete();
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 75);
    expect(find.text('音量 75%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('fullscreen composers retain the owning page provider scope', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 1200,
        scopedComposer: true,
        composer: (_) => Consumer(
          builder: (_, ref, _) => Text(ref.watch(_composerScopeProvider)),
        ),
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    expect(find.text('房间草稿'), findsOneWidget);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(find.text('房间草稿'), findsOneWidget);
    expect(find.text('root'), findsNothing);
    expect(engine.maxSurfaces, 1);
    await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
    await _pumpFrames(tester);
    expect(find.text('房间草稿'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final fullscreen in [false, true]) {
    testWidgets(
      'completed video fills the displayed timeline fullscreen=$fullscreen',
      (tester) async {
        const duration = Duration(milliseconds: 16113);
        const lastPosition = Duration(milliseconds: 15760);
        const buffered = Duration(milliseconds: 15900);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, _FakeWindowService(), const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }

        engine._emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.paused,
            position: lastPosition,
            duration: duration,
            buffered: buffered,
            desiredPlaying: false,
          ),
        );
        await tester.pump();
        final timeline = find.byType(PlaybackTimelineBar);
        expect(
          tester.widget<PlaybackTimelineBar>(timeline).position,
          lastPosition,
        );
        expect(find.text('00:15 / 00:16'), findsOneWidget);

        // A backend can report completion without another position sample.
        engine._emit(
          engine.currentSnapshot.copyWith(phase: PlaybackPhase.ended),
        );
        await tester.pump();
        expect(tester.widget<PlaybackTimelineBar>(timeline).position, duration);
        expect(tester.widget<PlaybackTimelineBar>(timeline).buffered, buffered);
        expect(find.text('00:16 / 00:16'), findsOneWidget);
        expect(session.snapshots.value.position, lastPosition);
        expect(session.snapshots.value.buffered, buffered);

        await tester.tapAt(_surfacePoint(tester));
        await tester.pump(const Duration(milliseconds: 400));
        final collapsed = find.byKey(
          const ValueKey('player-collapsed-progress'),
        );
        final cache = find.byKey(const ValueKey('player-collapsed-buffer'));
        expect(tester.widget<LinearProgressIndicator>(collapsed).value, 1);
        expect(
          tester.widget<LinearProgressIndicator>(cache).value,
          buffered.inMilliseconds / duration.inMilliseconds,
        );

        engine._emit(
          engine.currentSnapshot.copyWith(phase: PlaybackPhase.paused),
        );
        await tester.pump();
        expect(
          tester.widget<LinearProgressIndicator>(collapsed).value,
          lastPosition.inMilliseconds / duration.inMilliseconds,
        );
      },
    );
  }

  testWidgets(
    'collapsed small-window progress tracks position, buffer, setting and content kind',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), width: 320),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 90)),
      );
      await tester.pump();
      const progressKey = ValueKey('player-collapsed-progress');
      const bufferKey = ValueKey('player-collapsed-buffer');
      expect(find.byKey(progressKey), findsNothing);
      expect(find.byKey(bufferKey), findsNothing);
      await tester.tapAt(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(progressKey)).value,
        .5,
      );
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(bufferKey)).value,
        0,
      );
      engine._emit(
        engine.currentSnapshot.copyWith(buffered: const Duration(seconds: 135)),
      );
      await tester.pump();
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(bufferKey)).value,
        .75,
      );
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(progressKey)).value,
        .5,
      );
      session.contentTarget = const PgcPlaybackTarget('7', cid: '123');
      engine._emit(
        engine.currentSnapshot.copyWith(
          position: const Duration(seconds: 180),
          buffered: const Duration(seconds: 240),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(progressKey)).value,
        1,
      );
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(bufferKey)).value,
        1,
      );
      await tester.tapAt(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.tapAt(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 400));
      engine._emit(
        engine.currentSnapshot.copyWith(buffered: const Duration(seconds: 90)),
      );
      await tester.pump();
      expect(
        tester.widget<LinearProgressIndicator>(find.byKey(bufferKey)).value,
        .5,
      );
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
      await tester.tapAt(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      await tester.tapAt(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(
        _app(
          session,
          window,
          AppSettings(showCollapsedProgress: false),
          width: 320,
        ),
      );
      await _pumpFrames(tester);
      expect(find.byKey(progressKey), findsNothing);
      expect(find.byKey(bufferKey), findsNothing);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), width: 320),
      );
      await _pumpFrames(tester);
      session.contentTarget = const LivePlaybackTarget('12');
      engine._emit(
        engine.currentSnapshot.copyWith(position: const Duration(seconds: 45)),
      );
      await tester.pump();
      expect(find.byKey(progressKey), findsNothing);
      expect(find.byKey(bufferKey), findsNothing);
      session.contentTarget = const PgcPlaybackTarget('7', cid: '123');
      engine._emit(engine.currentSnapshot.copyWith(duration: Duration.zero));
      await tester.pump();
      expect(find.byKey(progressKey), findsNothing);
      expect(find.byKey(bufferKey), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets(
    'live overlay follows visibility, settings and fullscreen surface',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      Widget overlay(BuildContext context) =>
          const IgnorePointer(child: Text('实时弹幕覆盖层'));
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), overlay: overlay),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      expect(find.text('实时弹幕覆盖层'), findsOneWidget);
      final generation = engine.currentSnapshot.generation;
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      expect(find.text('实时弹幕覆盖层'), findsOneWidget);
      expect(engine.maxSurfaces, 1);
      expect(engine.currentSnapshot.generation, generation);
      await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
      await _pumpFrames(tester);
      expect(find.text('实时弹幕覆盖层'), findsOneWidget);
      await tester.pumpWidget(
        _app(
          session,
          window,
          AppSettings(danmakuEnabled: false),
          overlay: overlay,
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('实时弹幕覆盖层'), findsNothing);
      await tester.pumpWidget(
        _app(
          session,
          window,
          const AppSettings.defaults(),
          overlay: overlay,
          active: false,
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('实时弹幕覆盖层'), findsNothing);
      expect(engine.currentSnapshot.generation, generation);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets(
    'side keys act once on the active player from the sidebar and respect modal/input guards',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await _focusRecommendation(
        tester,
        session,
        settings: AppSettings(
          shortcuts: const ShortcutSettings.defaults()
              .withKeys(ShortcutAction.closeTab, ['Ctrl+W'])
              .withKeys(ShortcutAction.volumeDown, ['MouseBack'])
              .withKeys(ShortcutAction.seekForward, ['Ctrl+MouseForward']),
        ),
      );
      final pointer = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kBackMouseButton,
      );
      final point = tester.getCenter(find.text('推荐视频 0'));
      await session.setVolume(50);
      await pointer.down(point);
      await pointer.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, 45);
      final forward = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kForwardMouseButton,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await forward.down(point);
      await forward.up();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      expect(engine.currentSnapshot.rate, 1);
      final context = tester.element(find.text('推荐视频 0'));
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const AlertDialog(content: Text('mouse guard')),
        ),
      );
      await tester.pumpAndSettle();
      await pointer.down(point);
      await pointer.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, 45);
      Navigator.of(context, rootNavigator: true).pop();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(
            shortcuts: const ShortcutSettings.defaults()
                .withKeys(ShortcutAction.closeTab, ['Ctrl+W'])
                .withKeys(ShortcutAction.volumeDown, ['MouseBack']),
          ),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(find.byKey(const Key('search-field')));
      await tester.pump();
      final volume = engine.currentSnapshot.volume;
      await pointer.down(tester.getCenter(find.byType(PlaybackPanel)));
      await pointer.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, volume);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    },
  );
  for (final desktop in [false, true]) {
    testWidgets(
      '${desktop ? 'desktop' : 'mobile'} system pause uses playback ownership when its tab is hidden',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService(desktop: desktop);
        addTearDown(session.close);
        addTearDown(() {
          _resumeApp(tester);
        });
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        final pauses = engine.pauses;
        await tester.pumpWidget(
          _app(session, window, const AppSettings.defaults(), active: false),
        );
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        expect(engine.pauses, pauses);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, desktop);
        expect(engine.pauses, pauses + (desktop ? 0 : 1));
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await _pumpFrames(tester);
        expect(engine.pauses, pauses + (desktop ? 0 : 2));
        _resumeApp(tester);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('only the retained playback owner pauses for mobile background', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService(desktop: false);
    addTearDown(session.close);
    addTearDown(() {
      _resumeApp(tester);
    });
    Widget app(int active) => ProviderScope(
      overrides: [playbackSessionProvider.overrideWithValue(session)],
      child: InputTestApp(
        home: Scaffold(
          body: Stack(
            children: [
              for (var i = 0; i < 2; i++)
                Offstage(
                  key: ValueKey(i),
                  offstage: active != i,
                  child: WorkspaceActivity(
                    active: active == i,
                    child: SizedBox(
                      width: 400,
                      height: 225,
                      child: PlaybackPanel(
                        detail: _detail,
                        part: _part,
                        settings: const AppSettings.defaults(),
                        onToggleComments: () {},
                        window: window,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(0));
    await _pumpFrames(tester);
    await tester.pumpWidget(app(1));
    await _pumpFrames(tester);
    await tester.pumpWidget(app(-1));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.desiredPlaying, isTrue);
    final pauses = engine.pauses;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    expect(engine.pauses, pauses + 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await _pumpFrames(tester);
    expect(engine.pauses, pauses + 2);
    _resumeApp(tester);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('rate keys follow menu steps and clamp at both ends', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final focus = await _focusRecommendation(tester, session);
    await session.setRate(.5);
    for (final rate in [.75, 1.0, 1.25, 1.5, 2.0, 3.0, 3.0]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, rate);
    }
    for (final rate in [2.0, 1.5, 1.25, 1.0, .75, .5, .5]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, rate);
    }
    // Existing sessions can carry a speed selected by the old continuous UI.
    await session.setRate(1.8);
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 2);
    await session.setRate(1.8);
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 1.5);
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final volumeKeys in [true, false]) {
    testWidgets(
      '${volumeKeys ? 'volume' : 'rate'} keys work while a recommendation keeps focus',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        final focus = await _focusRecommendation(tester, session);
        final scroll = Scrollable.of(focus.context!).position;
        final offset = scroll.pixels;
        if (volumeKeys) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 95);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 90);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.volume, 95);
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.f2);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1.25);
          await tester.sendKeyEvent(LogicalKeyboardKey.f1);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1);
          await tester.sendKeyEvent(LogicalKeyboardKey.quote);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1.25);
          await tester.sendKeyEvent(LogicalKeyboardKey.semicolon);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1);
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.digit1);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 2);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 450));
          expect(engine.currentSnapshot.rate, 2);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 2);
          expect(engine.currentSnapshot.position, Duration.zero);
        }
        expect(focus.hasPrimaryFocus, isTrue);
        expect(scroll.pixels, offset);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        // Disposed players must remove their page-wide handlers.
        await tester.sendKeyEvent(LogicalKeyboardKey.f2);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('sidebar shortcuts respect disabled actions and custom keys', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await _focusRecommendation(
      tester,
      session,
      settings: AppSettings(
        shortcuts: const ShortcutSettings.defaults()
            .withKeys(ShortcutAction.volumeDown, ['V'])
            .withActionEnabled(ShortcutAction.faster, false),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 100);
    expect(engine.currentSnapshot.rate, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.volume, 95);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('a modal blocks shortcuts even when focus stays on the sidebar', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    final focus = await _focusRecommendation(tester, session);
    final context = tester.element(find.byType(PlaybackPanel));
    unawaited(
      showDialog<void>(
        context: context,
        requestFocus: false,
        builder: (_) => const AlertDialog(content: Text('modal')),
      ),
    );
    await tester.pumpAndSettle();
    expect(focus.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 1);
    expect(engine.currentSnapshot.volume, 100);
    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 1.25);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'resizing replaces the editor before switching to compact controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      Future<void> resize(double width, {double textScale = 1}) async {
        await tester.pumpWidget(
          _app(
            session,
            window,
            const AppSettings.defaults(),
            width: width,
            textScale: textScale,
            composer: (context) => SizedBox(
              height: 36,
              child: TextField(
                key: const Key('responsive-composer'),
                controller: DanmakuComposerDraft.maybeOf(context),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        expect(tester.takeException(), isNull);
      }

      await resize(1200);
      await session.pause();
      await session.seek(const Duration(seconds: 45));
      final field = find.byKey(const Key('responsive-composer'));
      await tester.enterText(field, '保留弹幕草稿');
      final largeWidth = tester.getSize(field).width;
      await resize(780);
      expect(
        find.byKey(const ValueKey('standard-control-row')),
        findsOneWidget,
      );
      expect(tester.getSize(field).width, lessThan(largeWidth));
      expect(tester.getSize(field).width, greaterThanOrEqualTo(200));
      final baseline = tester.getCenter(findMaterialTooltip('全屏（F）')).dy;
      for (final tooltip in ['播放（空格）', '关闭弹幕', '清晰度', '音量']) {
        expect(
          tester.getCenter(findMaterialTooltip(tooltip)).dy,
          closeTo(baseline, .1),
        );
      }
      expect(
        tester.getCenter(findMaterialTooltip('播放速度')).dy,
        closeTo(baseline, .1),
      );
      expect(tester.getCenter(field).dy, closeTo(baseline, .1));
      for (final label in ['1080P', '1.0x', '00:45 / 03:00']) {
        expect(
          tester
              .renderObject<RenderParagraph>(find.text(label))
              .didExceedMaxLines,
          isFalse,
        );
      }
      await resize(900);
      expect(
        find.byKey(const ValueKey('standard-control-row')),
        findsOneWidget,
      );
      expect(tester.getSize(field).width, greaterThanOrEqualTo(200));
      expect(find.byIcon(Icons.airplanemode_active), findsNothing);
      await tester.tap(findMaterialTooltip('播放配置'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Tab, '空降助手'));
      await tester.pumpAndSettle();
      expect(
        DefaultTabController.of(tester.element(find.byType(TabBar))).index,
        3,
      );
      await tester.tap(findMaterialTooltip('关闭'));
      await tester.pumpAndSettle();
      final send = findMaterialTooltip('发送弹幕');
      await resize(640);
      expect(
        find.byKey(const ValueKey('standard-control-row')),
        findsOneWidget,
      );
      expect(field, findsNothing);
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.getSize(send).width, 40);
      expect(findMaterialTooltip('更多播放选项'), findsNothing);
      await tester.tap(send);
      await tester.pumpAndSettle();
      final dialog = find.byKey(const ValueKey('player-danmaku-dialog'));
      expect(dialog, findsOneWidget);
      expect(find.text('保留弹幕草稿'), findsOneWidget);
      await tester.enterText(field, '弹窗编辑后的草稿');
      await tester.tap(findMaterialTooltip('关闭发送窗口'));
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      for (final width in [480.0, 320.0]) {
        await resize(width);
        expect(
          find.byKey(const ValueKey('small-window-control-row')),
          findsOneWidget,
        );
        expect(field, findsNothing);
        expect(
          tester.getSize(find.byKey(const ValueKey('player-controls'))).height,
          lessThan(140),
        );
        expect(findMaterialTooltip('全屏（F）').hitTestable(), findsOneWidget);
      }
      expect(findMaterialTooltip('发送弹幕').hitTestable(), findsOneWidget);
      await tester.tap(findMaterialTooltip('播放（空格）'));
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.desiredPlaying, isTrue);
      await tester.tap(findMaterialTooltip('暂停（空格）'));
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      await resize(1200);
      expect(find.text('弹窗编辑后的草稿'), findsOneWidget);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
      expect(engine.currentSnapshot.position, const Duration(seconds: 45));
      await resize(940, textScale: 2);
      expect(
        find.byKey(const ValueKey('standard-control-row')),
        findsOneWidget,
      );
      expect(field, findsNothing);
      expect(send.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final (content, target, width)
      in <(String, ContentPlaybackTarget?, double)>[
        ('video', null, 780),
        ('pgc', const PgcPlaybackTarget('12', cid: '123'), 780),
        ('live', const LivePlaybackTarget('12'), 520),
        ('offline', const OfflinePlaybackTarget('local-task'), 740),
      ]) {
    testWidgets(
      'toolbar keeps full controls with a send button when resizing $content',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 1000);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        Future<void> resize(double width) async {
          await tester.pumpWidget(
            _app(
              session,
              window,
              const AppSettings.defaults(),
              width: width,
              target: target,
              composer: (_) => const TextField(key: Key('threshold-composer')),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          expect(tester.takeException(), isNull);
        }

        await resize(width);
        await session.pause();
        expect(
          find.byKey(const ValueKey('standard-control-row')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.airplanemode_active), findsNothing);
        expect(
          findMaterialTooltip('投屏'),
          content != 'offline' ? findsOneWidget : findsNothing,
        );
        void expectCastingInTopBar() {
          final casting = findMaterialTooltip('投屏').hitTestable();
          expect(casting, content != 'offline' ? findsOneWidget : findsNothing);
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('player-control-title-layer')),
              matching: casting,
            ),
            content != 'offline' ? findsOneWidget : findsNothing,
          );
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('player-controls')),
              matching: casting,
            ),
            findsNothing,
          );
        }

        final field = find.byKey(const Key('threshold-composer'));
        expectCastingInTopBar();
        expect(tester.getSize(field).width, greaterThanOrEqualTo(200));
        void expectSendWithFullControls() {
          final bar = find.byKey(const ValueKey('standard-control-row'));
          final send = findMaterialTooltip('发送弹幕');
          final danmakuToggle = findMaterialTooltip('关闭弹幕');
          expect(bar, findsOneWidget);
          expect(field, findsNothing);
          expect(findMaterialTooltip('更多播放选项'), findsNothing);
          for (final tooltip in [
            '发送弹幕',
            '音量',
            session.isLive ? '直播清晰度与线路' : '清晰度',
            if (!session.isLive) '播放速度',
          ]) {
            expect(
              find.descendant(
                of: bar,
                matching: findMaterialTooltip(tooltip).hitTestable(),
              ),
              findsOneWidget,
            );
          }
          expect(
            tester.getRect(send).right,
            tester.getRect(danmakuToggle).left,
          );
        }

        await resize(width - 80);
        expectSendWithFullControls();
        expectCastingInTopBar();
        await resize(320);
        expect(
          find.byKey(const ValueKey('small-window-control-row')),
          findsOneWidget,
        );
        expectCastingInTopBar();
        expect(findMaterialTooltip('更多播放选项'), findsOneWidget);
        expect(find.byIcon(Icons.more_horiz), findsOneWidget);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        expect(
          find.byKey(const ValueKey('standard-control-row')),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.airplanemode_active), findsNothing);
        expectCastingInTopBar();
        tester.view.physicalSize = Size(width - 80, 1000);
        await _pumpFrames(tester);
        expectSendWithFullControls();
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final pgc in [false, true]) {
    for (final fullScreen in [true]) {
      testWidgets(
        'compact transport stays at bottom left while composing pgc=$pgc fullscreen=$fullScreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          var nextCalls = 0;
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              const AppSettings.defaults(),
              width: 390,
              target: pgc ? const PgcPlaybackTarget('1', cid: '123') : null,
              nextPart: () => nextCalls++,
              composer: (_) => const SizedBox(
                height: 36,
                child: TextField(key: Key('compact-transport-draft')),
              ),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullScreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final next = find.byKey(const ValueKey('player-next-episode'));
          final bar = find.byKey(const ValueKey('small-window-control-row'));
          void expectTransportInBar() {
            final pause = findMaterialTooltip('暂停（空格）');
            expect(pause.hitTestable(), findsOneWidget);
            expect(find.descendant(of: bar, matching: pause), findsOneWidget);
            expect(find.descendant(of: bar, matching: next), findsOneWidget);
            expect(tester.getTopLeft(pause).dx, tester.getTopLeft(bar).dx);
            expect(tester.getCenter(next).dy, tester.getCenter(pause).dy);
            expect(tester.getTopLeft(next).dx, tester.getTopRight(pause).dx);
          }

          expectTransportInBar();
          expect(findMaterialTooltip('暂停（空格）').hitTestable(), findsOneWidget);
          expect(next, findsOneWidget);
          final generation = session.sourceGeneration;
          final opens = engine.opens;
          await tester.tap(findMaterialTooltip('发送弹幕'));
          await _pumpFrames(tester);
          await tester.enterText(
            find.byKey(const Key('compact-transport-draft')),
            '保留草稿',
          );
          for (final width in [390.0, 320.0]) {
            tester.view.physicalSize = Size(width, 900);
            await _pumpFrames(tester);
            expectTransportInBar();
            expect(next, findsOneWidget);
            expect(tester.widget<IconButton>(next).onPressed, isNotNull);
            final beforeNext = nextCalls;
            await tester.tap(next);
            await _pumpFrames(tester);
            expect(nextCalls, beforeNext + 1);
            expect(
              tester
                  .renderObject<RenderParagraph>(find.text('00:00 / 03:00'))
                  .didExceedMaxLines,
              isFalse,
            );
            await tester.tap(findMaterialTooltip('暂停（空格）'));
            await _pumpFrames(tester);
            expect(session.snapshots.value.desiredPlaying, isFalse);
            await tester.tap(findMaterialTooltip('播放（空格）'));
            await _pumpFrames(tester);
            expect(session.snapshots.value.desiredPlaying, isTrue);
            expect(find.text('保留草稿'), findsOneWidget);
            expect(tester.takeException(), isNull);
          }
          await tester.tap(findMaterialTooltip('收起弹幕输入'));
          await _pumpFrames(tester);
          expectTransportInBar();
          expect(next, findsOneWidget);
          expect(session.sourceGeneration, generation);
          expect(engine.opens, opens);
          expect(engine.maxSurfaces, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final mode in PlayerControlsMode.values) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'danmaku style applies after idle and pointer exit mode=$mode fullscreen=$fullscreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1400, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine);
          final actions = FakeActions();
          final settings = _Settings();
          addTearDown(session.close);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authRepositoryProvider.overrideWithValue(FakeAuth(true)),
                videoActionsRepositoryProvider.overrideWithValue(actions),
                settingsRepositoryProvider.overrideWithValue(settings),
              ],
              child: _app(
                session,
                _FakeWindowService(),
                AppSettings(playerControlsMode: mode),
                settingsRepository: settings,
                width: 1200,
                composer: (_) => VideoDanmakuComposer(
                  detail: VideoDetail(
                    summary: _detail.summary,
                    description: '',
                    parts: [_part],
                    aid: '1',
                  ),
                  part: _part,
                  onLogin: () {},
                ),
              ),
            ),
          );
          await _pumpFrames(tester);
          await session.pause();
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: _surfacePoint(tester));
          await tester.pump();
          await tester.tap(findMaterialTooltip('发送弹幕样式'));
          await tester.pumpAndSettle();
          await mouse.moveTo(const Offset(-10, -10));
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ChoiceChip, '顶部'));
          await tester.tap(findMaterialTooltip('粉色'));
          await tester.tap(find.text('完成'));
          await tester.pumpAndSettle();
          expect(session.danmakuSendStyle.value, (
            mode: 5,
            color: 0xff6699,
            colorful: false,
          ));
          expect(
            actions.calls.where((call) => call.startsWith('send:')),
            isEmpty,
          );
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('发送弹幕样式'));
          await tester.pumpAndSettle();
          expect(find.text('预览 · 顶部 · #FF6699'), findsOneWidget);
          await tester.tap(findMaterialTooltip('蓝色'));
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
          final editor = find.descendant(
            of: find.byType(VideoDanmakuComposer),
            matching: find.byType(TextField),
          );
          await tester.enterText(editor, '保留发送格式');
          await tester.tap(find.widgetWithText(TextButton, '发送'));
          await tester.pumpAndSettle();
          expect(actions.calls.where((call) => call.startsWith('send:')), [
            'send:${_part.cid}:5:${0xff6699}',
          ]);
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.pump(const Duration(seconds: 6));
          await tester.pumpAndSettle();
          expect(find.byType(VideoDanmakuComposer), findsNothing);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await mouse.removePointer();
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  testWidgets('dynamic menu selection survives idle and pointer exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
        width: 1200,
      ),
    );
    await _pumpFrames(tester);
    await session.pause();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: _surfacePoint(tester));
    await tester.pump();
    await tester.tap(findMaterialTooltip('播放速度'));
    await tester.pump(const Duration(milliseconds: 300));
    await mouse.moveTo(const Offset(-10, -10));
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.widgetWithText(PopupMenuItem<double>, '3.0x'));
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 3);
    expect(engine.opens, 1);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final fullscreen in [false, true]) {
    testWidgets(
      'compact menu keeps quality and playback rate available fullscreen=$fullscreen',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, _FakeWindowService(), const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _pumpFrames(tester);
        }
        await session.pause();
        final more = findMaterialTooltip('更多播放选项');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('player-control-title-layer')),
            matching: more.hitTestable(),
          ),
          findsOneWidget,
        );
        await tester.tap(more);
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ExpansionTile, '清晰度'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ListTile, '清晰度 720P'), findsOneWidget);
        expect(find.widgetWithText(ListTile, '清晰度 1080P'), findsOneWidget);
        final speeds = find.widgetWithText(ExpansionTile, '播放速度');
        await tester.ensureVisible(speeds);
        await tester.pumpAndSettle();
        await tester.tap(speeds);
        await tester.pumpAndSettle();
        final rate = find.widgetWithText(ListTile, '3.0x');
        await tester.ensureVisible(rate);
        await tester.tap(rate);
        await tester.pumpAndSettle();
        expect(engine.currentSnapshot.rate, 3);
        expect(engine.opens, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets('live menu follows video menu theme in ${brightness.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final theme = brightness == Brightness.light
          ? BiliTheme.light(
              font: AppFontPreference.installed,
              systemFontFamily: 'Player Test Font',
            )
          : BiliTheme.dark(
              font: AppFontPreference.installed,
              systemFontFamily: 'Player Test Font',
            );
      final session = _session(
        _FakeEngine(),
        repository: _MenuRepository(),
        contentRepository: _LiveMenuRepository(),
      );
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          width: 1200,
          theme: theme,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.pause();
      await tester.tap(findMaterialTooltip('清晰度'));
      await tester.pumpAndSettle();
      final videoText = find.text('720P');
      final videoParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: videoText, matching: find.byType(RichText)),
      );
      expect(videoParagraph.text.style?.fontFamily, 'Player Test Font');
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          width: 1200,
          theme: theme,
          target: const LivePlaybackTarget('12'),
        ),
      );
      await _pumpFrames(tester);
      await tester.tap(findMaterialTooltip('直播清晰度与线路'));
      await tester.pumpAndSettle();
      final liveText = find.text('720P 超清');
      final liveParagraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: liveText, matching: find.byType(RichText)),
      );
      expect(liveParagraph.text.style?.fontFamily, 'Player Test Font');
      expect(find.byType(Dialog), findsOneWidget);
      expect(Theme.of(tester.element(liveText)).brightness, brightness);
      expect(find.text('直播线路 主线'), findsOneWidget);
      expect(find.text('直播线路 备线2'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final compact in [false, true]) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'live quality, auto and line choices work compact=$compact fullscreen=$fullscreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(compact ? 300 : 1400, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(
            engine,
            contentRepository: _LiveMenuRepository(),
          );
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
              width: compact ? 320 : 1200,
              target: const LivePlaybackTarget('12'),
            ),
          );
          await _pumpFrames(tester);
          await session.pause();
          await session.setVolume(32);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          Future<void> openMenu() async {
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: _surfacePoint(tester));
            await tester.pump();
            await tester.tap(
              findMaterialTooltip(compact ? '更多播放选项' : '直播清晰度与线路'),
            );
            if (compact) {
              await tester.pumpAndSettle();
              final stream = find.widgetWithText(ListTile, '直播流与线路');
              await tester.ensureVisible(stream);
              await tester.pumpAndSettle();
              await tester.tap(stream);
            }
            await tester.pump(const Duration(milliseconds: 300));
            await mouse.moveTo(const Offset(-10, -10));
            await tester.pump(const Duration(seconds: 3));
            await mouse.removePointer();
          }

          await openMenu();
          expect(find.text('直播线路 主线'), findsOneWidget);
          expect(find.text('直播线路 备线2'), findsOneWidget);
          final line = find.widgetWithText(ListTile, '直播线路 备线1');
          await tester.ensureVisible(line);
          await tester.tap(line);
          expect(engine.opens, 1);
          await tester.tap(find.text('应用'));
          await tester.pumpAndSettle();
          expect(session.liveLine, 1);
          expect(engine.opens, 2);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.currentSnapshot.volume, 32);
          await openMenu();
          final quality = find.text('720P 超清');
          await tester.ensureVisible(quality);
          await tester.tap(quality);
          await tester.tap(find.text('应用'));
          await tester.pumpAndSettle();
          expect(session.media?.quality, 250);
          expect(session.liveLine, 1);
          await openMenu();
          final auto = find.text('自动');
          await tester.ensureVisible(auto);
          await tester.tap(auto);
          await tester.tap(find.text('应用'));
          await tester.pumpAndSettle();
          expect(session.requestedQuality, 0);
          expect(session.liveLine, 1);
          expect(engine.opens, 4);
          expect(engine.maxSurfaces, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final size in [
    const Size(390, 844),
    const Size(844, 390),
    const Size(1400, 900),
  ]) {
    testWidgets('live stream picker stages, saves and applies HEVC at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = _Settings();
      final engine = _FakeEngine();
      final session = _session(
        engine,
        contentRepository: _LiveMenuRepository(),
      );
      addTearDown(session.close);
      final captureKey = GlobalKey();
      if (Platform.environment['BILI_CAPTURE_LIVE_PICKER'] == 'true') {
        await loadDouyinSansTestFont();
      }
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: size.height < 500 ? 320 : 1200,
            target: const LivePlaybackTarget('12'),
            settingsRepository: settings,
          ),
        ),
      );
      await _pumpFrames(tester);
      // Open the shared selector directly so viewport coverage is independent of the controls' width.
      final context = tester.element(find.byType(PlaybackPanel));
      unawaited(
        showLiveStreamPicker(
          context,
          session: session,
          media: session.media!,
          onMenuChanged: (_) {},
        ),
      );
      await tester.pumpAndSettle();
      if (Platform.environment['BILI_CAPTURE_LIVE_PICKER'] == 'true') {
        await tester.runAsync(() async {
          final boundary =
              captureKey.currentContext?.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ImageByteFormat.png);
          image.dispose();
          if (bytes != null) {
            final file = File(
              'artifacts/live-picker/${size.width.toInt()}x${size.height.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes.buffer.asUint8List());
          }
        });
      }
      final hevc = find.widgetWithText(ChoiceChip, 'HLS · fMP4 · HEVC');
      expect(find.text('av1-0.example'), findsOneWidget);
      await tester.ensureVisible(hevc);
      await tester.tap(hevc);
      await tester.pumpAndSettle();
      expect(find.text('hevc-0.example'), findsOneWidget);
      await tester.tap(find.text('恢复自动'));
      await tester.pumpAndSettle();
      expect(find.text('av1-0.example'), findsOneWidget);
      await tester.ensureVisible(hevc);
      await tester.tap(hevc);
      expect(engine.opens, 1);
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(settings.value.liveStreamPreference.codec, 'hevc');
      expect(session.media?.video.codec, 'hevc');
      expect(engine.opens, 2);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'live preference save failure stays open and stale selection cannot switch source',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = _Settings()..failWrites = true;
      final engine = _FakeEngine();
      final session = _session(
        engine,
        contentRepository: _LiveMenuRepository(),
      );
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          width: 1200,
          target: const LivePlaybackTarget('12'),
          settingsRepository: settings,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('直播清晰度与线路'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'HLS · fMP4 · HEVC'));
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.text('偏好保存失败，请重试'), findsOneWidget);
      expect(engine.opens, 1);
      expect(settings.value.liveStreamPreference.isAutomatic, isTrue);
      settings.failWrites = false;
      await session.changeQuality(250);
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(find.text('播放内容已变化，请关闭后重新选择'), findsOneWidget);
      expect(engine.opens, 2);
    },
  );

  for (final compact in [false, true]) {
    for (final fullscreen in [false, true]) {
      for (final menu in ['quality', 'rate', 'subtitle', 'voice']) {
        testWidgets(
          'dynamic $menu menu applies after idle compact=$compact fullscreen=$fullscreen',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(compact ? 320 : 1400, 900);
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final engine = _FakeEngine();
            final session = _session(engine, repository: _MenuRepository());
            addTearDown(session.close);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
                width: compact ? 400 : 1200,
              ),
            );
            await _pumpFrames(tester);
            await session.pause();
            if (fullscreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: _surfacePoint(tester));
            await tester.pump();
            final title = switch (menu) {
              'quality' => '清晰度',
              'rate' => '播放速度',
              'subtitle' => '字幕',
              _ => '语音翻译',
            };
            final trigger = findMaterialTooltip(compact ? '更多播放选项' : title);
            await tester.ensureVisible(trigger);
            await tester.pumpAndSettle();
            await tester.tap(trigger);
            if (compact) {
              await tester.pumpAndSettle();
              final section = find.widgetWithText(ExpansionTile, title);
              await tester.ensureVisible(section);
              await tester.pumpAndSettle();
              await tester.tap(section);
            }
            await tester.pump(const Duration(milliseconds: 300));
            await mouse.moveTo(const Offset(-10, -10));
            await tester.pump(const Duration(seconds: 6));
            await tester.pump(const Duration(milliseconds: 300));
            final label = switch (menu) {
              'quality' => compact ? '清晰度 720P' : '720P',
              'rate' => '3.0x',
              'subtitle' => '中文 · AI',
              _ => compact ? '语音 English · AI 翻译' : 'English · AI 翻译',
            };
            final item = find
                .ancestor(
                  of: find.text(label),
                  matching: find.byWidgetPredicate(
                    (widget) =>
                        compact ? widget is ListTile : widget is PopupMenuEntry,
                  ),
                )
                .last;
            await tester.ensureVisible(item);
            await tester.tap(item);
            await _pumpFrames(tester);
            switch (menu) {
              case 'quality':
                expect(session.media?.quality, 64);
              case 'rate':
                expect(engine.currentSnapshot.rate, 3);
              case 'subtitle':
                expect(session.selectedSubtitle, 0);
                expect(session.subtitleCues.single.text, '字幕回归');
                expect(find.text('字幕回归'), findsOneWidget);
              case 'voice':
                expect(session.selectedVoice.languageCode, 'en');
                expect(session.media?.video.urls.single.path, '/video/en');
                expect(session.media?.audio?.urls.single.path, '/audio/en');
            }
            expect(engine.currentSnapshot.desiredPlaying, isFalse);
            expect(engine.maxSurfaces, 1);
            expect(tester.takeException(), isNull);
            await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
          },
        );
      }
    }
  }

  testWidgets('full toolbar exposes and applies the 3.0x menu step', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 1200,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.pause();
    await tester.tap(findMaterialTooltip('播放速度'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<double>, '3.0x'));
    await tester.pumpAndSettle();
    expect(engine.currentSnapshot.rate, 3);
    expect(engine.opens, 1);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'workspace player keys work on entry and after returning to video',
    (tester) async {
      final engine = _FakeEngine();
      // Keep interpolation active so this test cannot pass by waiting for a
      // real Stopwatch to expire on a slower machine.
      final session = _session(engine, danmakuNow: () => Duration.zero);
      final window = _FakeWindowService();
      var danmakuToggles = 0;
      addTearDown(session.close);
      final router = createBiliRouter(
        initialLocation: '/video/${_detail.summary.id.value}',
        playerBuilder: (_, detail, part) => PlaybackPanel(
          detail: detail,
          part: part,
          settings: const AppSettings.defaults(),
          onToggleComments: () => danmakuToggles++,
          window: window,
        ),
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            settingsRepositoryProvider.overrideWithValue(_Settings()),
            videoDetailProvider(_detail.summary.id)
                .overrideWith((_) => _detail),
            relatedVideosProvider(_detail.summary.id).overrideWith((_) => []),
          ],
          child: InputTestApp.router(
            builder: AppNoticeHost.builder,
            routerConfig: router,
          ),
        ),
      );
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
      expect(session.danmaku.isAnimating, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.25);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, 95);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.volume, 100);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, Duration.zero);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, const Duration(seconds: 90));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      expect(danmakuToggles, 2);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.quote);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.25);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await _pumpFrames(tester);
      expect(window.fullScreen, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await _pumpFrames(tester);
      expect(window.fullScreen, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1);

      router.go('/downloads');
      await _pumpFrames(tester);
      expect(find.byType(PlaybackPanel), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1);
      router.go('/video/${_detail.summary.id.value}');
      await _pumpFrames(tester);
      expect(find.byType(PlaybackPanel), findsOneWidget);
      expect(session.danmaku.isAnimating, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.f2);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.25);
      expect(engine.maxSurfaces, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final visible in [false, true]) {
    testWidgets(
      'portrait fullscreen rate hint clears the safe area and header with controls=$visible',
      (tester) async {
        const size = Size(390, 844);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = tester.view.display.size = size;
        addTearDown(tester.view.reset);
        addTearDown(tester.view.display.resetSize);
        final session = _session(_FakeEngine());
        addTearDown(session.close);
        final window = _FakeWindowService(desktop: false, phoneRotation: false);
        await tester.pumpWidget(
          _app(
            session,
            window,
            const AppSettings.defaults(),
            showNavigationInPlayer: true,
            onBack: () {},
            onHome: () {},
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        final center = tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        if (!visible) {
          await tester.tapAt(center);
          await _pumpSurfaceTap(tester);
        }

        final hold = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 450));
        for (final top in [47.0, 0.0]) {
          tester.view.padding = tester.view.viewPadding = FakeViewPadding(
            top: top,
          );
          await _pumpFrames(tester);
          final hint = tester.getRect(
            find.byKey(const ValueKey('player-rate-feedback')),
          );
          final back = find.byKey(const ValueKey('player-back'));
          if (visible) {
            final title = find.byKey(const ValueKey('player-mobile-title'));
            expect(
              tester.getBottomLeft(title).dy,
              lessThan(tester.getTopLeft(back).dy),
            );
            expect(
              hint.top,
              greaterThanOrEqualTo(tester.getBottomLeft(back).dy),
            );
          } else {
            expect(back, findsNothing);
            expect(hint.top, top + 16);
          }
          expect(find.text('长按倍速 2.0x'), findsOneWidget);
          expect(find.text('上滑固定倍速'), findsOneWidget);
        }
        await hold.up();
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  for (final fullscreen in [false, true]) {
    for (final visible in [false, true]) {
      testWidgets(
        'touch hold uses configured delay and rate with ${visible ? 'visible' : 'hidden'} controls ${fullscreen ? 'fullscreen' : 'inline'}',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService(desktop: false);
          addTearDown(session.close);
          final settings = const AppSettings.defaults().copyWith(
            shortcuts: const ShortcutSettings.defaults()
                .withEnabled(false)
                .withPlayback(holdDelayMs: 700, holdRate: 2),
          );
          await tester.pumpWidget(_app(session, window, settings));
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.setRate(1.5);
          await session.seek(const Duration(seconds: 12));
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏'));
            await _pumpFrames(tester);
          }
          if (!visible) {
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
          }
          // A hold changes speed without changing the user's pause intent.
          if (visible) await session.pause();
          final playing = engine.currentSnapshot.desiredPlaying;
          final opens = engine.opens;
          final generation = session.sourceGeneration;
          final gesture = await tester.startGesture(_surfacePoint(tester));
          await tester.pump(const Duration(milliseconds: 699));
          expect(engine.currentSnapshot.rate, 1.5);
          await tester.pump(const Duration(milliseconds: 2));
          expect(engine.currentSnapshot.rate, 2);
          expect(find.text('长按倍速 2.0x'), findsOneWidget);
          await gesture.up();
          await _pumpFrames(tester);
          await _pumpSurfaceTap(tester);
          expect(engine.currentSnapshot.rate, 1.5);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          expect(engine.currentSnapshot.position, const Duration(seconds: 12));
          expect(engine.opens, opens);
          expect(session.sourceGeneration, generation);
          expect(engine.maxSurfaces, 1);
          expect(find.byKey(const ValueKey('player-rate-hud')), findsNothing);
          expect(
            find.byKey(const ValueKey('player-controls')),
            visible ? findsOneWidget : findsNothing,
          );
          expect(window.fullScreen, fullscreen);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final fullscreen in [false, true]) {
    for (final visible in [false, true]) {
      testWidgets(
        'touch rate pin and unpin preserve playback fullscreen=$fullscreen controls=$visible',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService(desktop: false);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(session, window, const AppSettings.defaults()),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.setRate(1.5);
          await session.seek(const Duration(seconds: 12));
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          if (!visible) {
            await tester.tapAt(_surfacePoint(tester));
            await _pumpSurfaceTap(tester);
          } else {
            await session.pause();
          }
          final playing = engine.currentSnapshot.desiredPlaying;
          final opens = engine.opens;
          final generation = session.sourceGeneration;
          final hold = await _startRateHold(tester);
          expect(engine.currentSnapshot.rate, 2);
          expect(find.text('上滑固定倍速'), findsOneWidget);
          expect(
            tester.getTopLeft(find.text('上滑固定倍速')).dy,
            greaterThan(tester.getTopLeft(find.text('长按倍速 2.0x')).dy),
          );
          await hold.moveBy(const Offset(0, -60));
          await _pumpFrames(tester);
          expect(find.text('已固定倍速'), findsOneWidget);
          // Continuing to move must not toggle the mode a second time.
          await hold.moveBy(const Offset(0, -25));
          await hold.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 2);
          expect(find.text('固定倍速 2.0x'), findsOneWidget);
          await tester.pump(const Duration(seconds: 2));
          await tester.pump();
          expect(find.byKey(const ValueKey('player-rate-hud')), findsNothing);

          final normal = await _startRateHold(tester);
          expect(engine.currentSnapshot.rate, 1);
          expect(find.text('上滑解除固定'), findsOneWidget);
          await normal.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 2);

          final unpin = await _startRateHold(tester);
          await unpin.moveBy(const Offset(0, -60));
          await _pumpFrames(tester);
          expect(find.text('已解除固定'), findsOneWidget);
          await unpin.moveBy(const Offset(0, -25));
          await unpin.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1);
          final next = await _startRateHold(tester);
          expect(engine.currentSnapshot.rate, 2);
          expect(find.text('上滑固定倍速'), findsOneWidget);
          await next.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          expect(engine.currentSnapshot.position, const Duration(seconds: 12));
          expect(engine.opens, opens);
          expect(session.sourceGeneration, generation);
          expect(engine.maxSurfaces, 1);
          expect(
            find.byKey(const ValueKey('player-controls')),
            visible ? findsOneWidget : findsNothing,
          );
          expect(window.fullScreen, fullscreen);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final offset in [
    const Offset(0, -24),
    const Offset(80, -50),
    const Offset(0, 60),
  ]) {
    testWidgets('touch rate pin ignores non-upward swipe $offset', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await session.setRate(1.5);
      final hold = await _startRateHold(tester);
      await hold.moveBy(offset);
      await hold.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.5);
      final next = await _startRateHold(tester);
      expect(find.text('上滑固定倍速'), findsOneWidget);
      await next.up();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final action in [
    'cancel',
    'fullscreen',
    'source',
    'manual rate',
    'keyboard',
  ]) {
    testWidgets('touch rate pin handles $action after fixing', (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _pinTouchRate(tester);
      expect(engine.currentSnapshot.rate, 2);
      switch (action) {
        case 'cancel':
          final hold = await _startRateHold(tester);
          expect(engine.currentSnapshot.rate, 1);
          await hold.cancel();
        case 'fullscreen':
          await _showControls(tester);
          await tester.tap(findMaterialTooltip('全屏（F）'));
        case 'source':
          await session.retry();
        case 'manual rate':
          await session.setRate(1.25);
          await session.setRate(2);
        case 'keyboard':
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump(const Duration(milliseconds: 450));
          expect(engine.currentSnapshot.rate, 2);
          expect(find.text('上滑解除固定'), findsNothing);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      }
      await _pumpFrames(tester);
      final stillFixed = action != 'source' && action != 'manual rate';
      expect(engine.currentSnapshot.rate, 2);
      final hold = await _startRateHold(tester);
      expect(engine.currentSnapshot.rate, 1);
      expect(find.text(stillFixed ? '上滑解除固定' : '上滑恢复 1.0x'), findsOneWidget);
      await hold.moveBy(const Offset(0, -60));
      await _pumpFrames(tester);
      expect(find.text(stillFixed ? '已解除固定' : '已恢复 1.0x'), findsOneWidget);
      await hold.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
    });
  }

  for (final unpin in [false, true]) {
    testWidgets('touch rate pin commits pending native rate unpin=$unpin', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await session.setRate(1.5);
      if (unpin) await _pinTouchRate(tester);
      final gate = Completer<void>();
      engine.nextRate = gate;
      final hold = await _startRateHold(tester);
      await hold.moveBy(const Offset(0, -60));
      await hold.up();
      gate.complete();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, unpin ? 1 : 2);
      final next = await _startRateHold(tester);
      expect(engine.currentSnapshot.rate, unpin ? 2 : 1);
      await next.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, unpin ? 1 : 2);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final action in ['hidden', 'background', 'modal']) {
    testWidgets(
      'touch rate pin survives $action during temporary normal speed',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        const settings = AppSettings.defaults();
        addTearDown(session.close);
        _resumeApp(tester);
        addTearDown(() => _resumeApp(tester));
        await tester.pumpWidget(_app(session, window, settings));
        await _pumpFrames(tester);
        await _pinTouchRate(tester);
        final normal = await _startRateHold(tester);
        expect(engine.currentSnapshot.rate, 1);
        switch (action) {
          case 'hidden':
            await tester.pumpWidget(
              _app(session, window, settings, active: false),
            );
          case 'background':
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
          case 'modal':
            unawaited(
              showDialog<void>(
                context: tester.element(find.byType(PlaybackPanel)),
                requestFocus: false,
                builder: (_) => const AlertDialog(content: Text('modal')),
              ),
            );
        }
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 2);
        await normal.moveBy(const Offset(0, -60));
        await normal.up();
        switch (action) {
          case 'hidden':
            await tester.pumpWidget(_app(session, window, settings));
          case 'background':
            _resumeApp(tester);
          case 'modal':
            Navigator.of(tester.element(find.text('modal'))).pop();
        }
        await _pumpFrames(tester);
        await tester.pump(const Duration(milliseconds: 300));
        final next = await _startRateHold(tester);
        expect(engine.currentSnapshot.rate, 1);
        expect(find.text('上滑解除固定'), findsOneWidget);
        await next.up();
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 2);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (target, rate) in [
    (const PgcPlaybackTarget('12', cid: '123'), 3.0),
    (const OfflinePlaybackTarget('local-task'), 1.5),
  ]) {
    testWidgets(
      'touch rate pin uses configured speed for ${target.runtimeType}',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            AppSettings(
              shortcuts: const ShortcutSettings.defaults().withPlayback(
                holdRate: rate,
              ),
            ),
            target: target,
          ),
        );
        await _pumpFrames(tester);
        await _pinTouchRate(tester);
        expect(engine.currentSnapshot.rate, rate);
        final next = await _startRateHold(tester);
        expect(engine.currentSnapshot.rate, 1);
        expect(find.text('上滑解除固定'), findsOneWidget);
        await next.up();
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, rate);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final started in [false, true]) {
    for (final cancel in [
      'pointer',
      'hidden',
      'background',
      'modal',
      'source',
      'settings',
      'disposed',
    ]) {
      testWidgets(
        'touch hold ${started ? 'restores' : 'stays cancelled'} on $cancel cancellation',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService(desktop: false);
          var settings = const AppSettings.defaults();
          addTearDown(session.close);
          _resumeApp(tester);
          addTearDown(() => _resumeApp(tester));
          await tester.pumpWidget(_app(session, window, settings));
          await _pumpFrames(tester);
          await session.setRate(1.5);
          final gesture = await tester.startGesture(_surfacePoint(tester));
          await tester.pump(Duration(milliseconds: started ? 450 : 150));
          expect(engine.currentSnapshot.rate, started ? 2 : 1.5);
          switch (cancel) {
            case 'pointer':
              await gesture.cancel();
            case 'hidden':
              await tester.pumpWidget(
                _app(session, window, settings, active: false),
              );
            case 'background':
              tester.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.inactive,
              );
            case 'modal':
              unawaited(
                showDialog<void>(
                  context: tester.element(find.byType(PlaybackPanel)),
                  requestFocus: false,
                  builder: (_) => const AlertDialog(content: Text('modal')),
                ),
              );
            case 'source':
              await session.retry();
            case 'settings':
              settings = settings.copyWith(
                shortcuts: settings.shortcuts.withPlayback(
                  holdDelayMs: 900,
                  holdRate: 1.25,
                ),
              );
              await tester.pumpWidget(_app(session, window, settings));
            case 'disposed':
              await tester.pumpWidget(const SizedBox());
          }
          await _pumpFrames(tester);
          await tester.pump(const Duration(milliseconds: 600));
          expect(engine.currentSnapshot.rate, 1.5);
          if (cancel != 'pointer') await gesture.up();
          await _pumpFrames(tester);
          expect(engine.currentSnapshot.rate, 1.5);
          if (cancel == 'settings') {
            final next = await tester.startGesture(_surfacePoint(tester));
            await tester.pump(const Duration(milliseconds: 899));
            expect(engine.currentSnapshot.rate, 1.5);
            await tester.pump(const Duration(milliseconds: 2));
            expect(engine.currentSnapshot.rate, 1.25);
            await next.up();
            await _pumpFrames(tester);
            expect(engine.currentSnapshot.rate, 1.5);
          }
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final touchFirst in [false, true]) {
    testWidgets(
      'releasing ${touchFirst ? 'touch' : 'keyboard'} does not cancel the newer rate hold',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(session, _FakeWindowService(), const AppSettings.defaults()),
        );
        await _pumpFrames(tester);
        await session.setRate(1.5);
        late TestGesture touch;
        if (touchFirst) {
          touch = await tester.startGesture(_surfacePoint(tester));
        } else {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        }
        await tester.pump(const Duration(milliseconds: 450));
        expect(engine.currentSnapshot.rate, 2);
        if (touchFirst) {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
          await touch.up();
        } else {
          touch = await tester.startGesture(_surfacePoint(tester));
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        }
        await tester.pump(const Duration(milliseconds: 450));
        expect(engine.currentSnapshot.rate, 2);
        if (touchFirst) {
          await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        } else {
          await touch.up();
        }
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.rate, 1.5);
        expect(engine.currentSnapshot.position, Duration.zero);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets('touch hold released during pending native rate restores speed', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await session.setRate(1.5);
    final gate = Completer<void>();
    engine.nextRate = gate;
    final gesture = await tester.startGesture(_surfacePoint(tester));
    await tester.pump(const Duration(milliseconds: 450));
    expect(engine.currentSnapshot.rate, 1.5);
    await gesture.up();
    gate.complete();
    await _pumpFrames(tester);
    expect(engine.currentSnapshot.rate, 1.5);
    expect(engine.currentSnapshot.position, Duration.zero);
    expect(find.byKey(const ValueKey('player-rate-hud')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  for (final action in ['drag', 'short touch', 'mouse', 'button', 'live']) {
    testWidgets('$action does not trigger touch acceleration', (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          target: action == 'live' ? const LivePlaybackTarget('12') : null,
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final gesture = await tester.startGesture(
        action == 'button'
            ? tester.getCenter(findMaterialTooltip('暂停（空格）'))
            : _surfacePoint(tester),
        kind: action == 'mouse'
            ? PointerDeviceKind.mouse
            : PointerDeviceKind.touch,
      );
      if (action == 'drag') await gesture.moveBy(const Offset(60, 0));
      await tester.pump(
        Duration(milliseconds: action == 'short touch' ? 150 : 1700),
      );
      expect(engine.currentSnapshot.rate, 1);
      await gesture.up();
      await _pumpFrames(tester);
      await _pumpSurfaceTap(tester);
      expect(engine.currentSnapshot.rate, 1);
      expect(find.byKey(const ValueKey('player-rate-hud')), findsNothing);
      if (action == 'short touch') {
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final (content, target) in <(String, ContentPlaybackTarget?)>[
    ('video', null),
    ('pgc', const PgcPlaybackTarget('12', cid: '123')),
    ('live', const LivePlaybackTarget('12')),
    ('offline', const OfflinePlaybackTarget('local-task')),
  ]) {
    for (final mode in PlayerControlsMode.values) {
      for (final fullscreen in [false, true]) {
        for (final visible in [false, true]) {
          testWidgets(
            'touch double tap toggles playback once content=$content mode=${mode.name} fullscreen=$fullscreen controls=$visible',
            (tester) async {
              final engine = _FakeEngine();
              final session = _session(engine);
              final window = _FakeWindowService();
              addTearDown(session.close);
              await tester.pumpWidget(
                _app(
                  session,
                  window,
                  AppSettings(
                    playerControlsMode: mode,
                    playerDoubleTapAction: PlayerDoubleTapAction.playPause,
                  ),
                  target: target,
                ),
              );
              await _pumpFrames(tester);
              await _showControls(tester);
              if (fullscreen) {
                await tester.tap(findMaterialTooltip('全屏（F）'));
                await _pumpFrames(tester);
              }
              await session.pause();
              await session.seek(const Duration(seconds: 12));
              if (!visible) {
                await tester.pump(const Duration(seconds: 5));
                await tester.pump(const Duration(milliseconds: 216));
                await tester.pump();
              }
              final controls = find.byKey(const ValueKey('player-controls'));
              final expectedControls = visible ? findsOneWidget : findsNothing;
              final generation = session.sourceGeneration;
              final pauses = engine.pauses;
              final opens = engine.opens;
              final seeks = engine.seeks;
              final position = engine.currentSnapshot.position;
              expect(controls, expectedControls);

              for (final playing in [true, false]) {
                await tester.tapAt(_surfacePoint(tester));
                await tester.pump(const Duration(milliseconds: 50));
                expect(engine.currentSnapshot.desiredPlaying, !playing);
                await tester.tapAt(_surfacePoint(tester));
                await _pumpSurfaceTap(tester);
                expect(engine.currentSnapshot.desiredPlaying, playing);
                expect(window.fullScreen, fullscreen);
                expect(controls, expectedControls);
              }

              expect(engine.pauses, pauses + 1);
              expect(engine.opens, opens);
              expect(engine.seeks, seeks);
              expect(session.sourceGeneration, generation);
              expect(engine.currentSnapshot.position, position);
              expect(engine.currentSnapshot.rate, 1);
              expect(find.byType(VideoSurface), findsOneWidget);
              expect(engine.maxSurfaces, 1);
              expect(tester.takeException(), isNull);
              await tester.pumpWidget(const SizedBox());
              await _pumpFrames(tester);
            },
          );
        }
      }
    }
  }

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'double tap follows ${platform.name} defaults for touch and mouse',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            window,
            AppSettings.defaults(
              playerControlsMode: defaultPlayerControlsMode,
              playerDoubleTapAction: defaultPlayerDoubleTapAction,
            ),
          ),
        );
        await _pumpFrames(tester);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        final mobile =
            platform == TargetPlatform.android ||
            platform == TargetPlatform.iOS;
        for (final kind in [PointerDeviceKind.touch, PointerDeviceKind.mouse]) {
          final playing = engine.currentSnapshot.desiredPlaying;
          final fullscreen = window.fullScreen;
          final point = _surfacePoint(tester);
          await tester.tapAt(point, kind: kind);
          await tester.pump(const Duration(milliseconds: 50));
          await tester.tapAt(point, kind: kind);
          await _pumpFrames(tester);
          await _pumpSurfaceTap(tester);
          expect(
            engine.currentSnapshot.desiredPlaying,
            mobile ? !playing : playing,
          );
          expect(window.fullScreen, mobile ? fullscreen : !fullscreen);
        }
        expect(engine.opens, 1);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }

  for (final cancel in [false, true]) {
    testWidgets(
      'second touch ${cancel ? 'cancel' : 'drag'} is not a double tap',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            window,
            const AppSettings.defaults(
              playerDoubleTapAction: PlayerDoubleTapAction.playPause,
            ),
          ),
        );
        await _pumpFrames(tester);
        await session.pause();
        await tester.tapAt(_surfacePoint(tester));
        await tester.pump(const Duration(milliseconds: 50));
        final second = await tester.startGesture(_surfacePoint(tester));
        if (cancel) {
          await second.cancel();
        } else {
          await second.moveBy(const Offset(60, 0));
          await second.up();
        }
        await _pumpSurfaceTap(tester);
        expect(engine.currentSnapshot.desiredPlaying, isFalse);
        expect(window.fullScreen, isFalse);
        // Cancellation must also leave the next complete double tap usable.
        await tester.tapAt(_surfacePoint(tester));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(_surfacePoint(tester));
        await _pumpSurfaceTap(tester);
        expect(engine.currentSnapshot.desiredPlaying, isTrue);
        expect(window.fullScreen, isFalse);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  for (final kind in [
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.touch,
  ]) {
    for (final visible in [true, false]) {
      testWidgets(
        '${kind.name} double tap preserves ${visible ? 'visible' : 'hidden'} controls across fullscreen',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(session, window, const AppSettings.defaults()),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          await session.seek(const Duration(seconds: 12));
          final generation = session.sourceGeneration;
          final opens = engine.opens;
          final target = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          final controls = find.byKey(const ValueKey('player-controls'));
          Offset surfacePoint() =>
              tester.getTopLeft(target) + const Offset(130, 70);

          Future<void> singleTap() async {
            await tester.tapAt(surfacePoint(), kind: kind);
            await _pumpSurfaceTap(tester);
          }

          Future<void> doubleTap() async {
            final point = surfacePoint();
            await tester.tapAt(point, kind: kind);
            await tester.pump(const Duration(milliseconds: 50));
            await tester.tapAt(point, kind: kind);
            await _pumpFrames(tester);
            await _pumpSurfaceTap(tester);
          }

          void expectControls(bool shown) =>
              expect(controls, shown ? findsOneWidget : findsNothing);

          if (!visible) await singleTap();
          expectControls(visible);
          await doubleTap();
          expect(window.fullScreen, isTrue);
          expectControls(visible);
          await doubleTap();
          expect(window.fullScreen, isFalse);
          expectControls(visible);

          // A single tap in fullscreen changes the state that returns inline.
          await doubleTap();
          expect(window.fullScreen, isTrue);
          await singleTap();
          expectControls(!visible);
          await doubleTap();
          expect(window.fullScreen, isFalse);
          expectControls(!visible);
          await singleTap();
          expectControls(visible);

          expect(engine.opens, opens);
          expect(session.sourceGeneration, generation);
          expect(engine.currentSnapshot.position, const Duration(seconds: 12));
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(find.byType(VideoSurface), findsOneWidget);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final live in [false, true]) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'dynamic controls reveal on hover and hide after 2.5 seconds or exit live=$live fullscreen=$fullscreen',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
              target: live ? const LivePlaybackTarget('12') : null,
            ),
          );
          await _pumpFrames(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final controls = find.byKey(const ValueKey('player-controls'));
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(-10, -10));
          final point = _surfacePoint(tester);
          final playing = engine.currentSnapshot.desiredPlaying;
          double opacity() => tester
              .widget<FadeTransition>(
                find
                    .ancestor(
                      of: controls,
                      matching: find.byType(FadeTransition),
                    )
                    .first,
              )
              .opacity
              .value;
          await mouse.moveTo(point);
          await tester.pump();
          expect(controls, findsOneWidget);
          if (live) {
            await tester.pump(const Duration(milliseconds: 600));
            await mouse.down(point);
            await mouse.up();
            // A live surface click must not restart the hover deadline.
            await tester.pump(const Duration(milliseconds: 1899));
          } else {
            await tester.pump(const Duration(milliseconds: 2499));
          }
          expect(controls, findsOneWidget);
          await tester.pump(const Duration(milliseconds: 1));
          expect(controls.hitTestable(), findsNothing);
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), inExclusiveRange(0, 1));
          await tester.pump(const Duration(milliseconds: 116));
          await tester.pump();
          expect(controls, findsNothing);
          await mouse.moveTo(point + const Offset(5, 0));
          await tester.pump();
          expect(opacity(), 0);
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), inExclusiveRange(0, 1));
          await tester.pump(const Duration(milliseconds: 600));
          expect(controls, findsOneWidget);
          await mouse.moveTo(point + const Offset(10, 0));
          await tester.pump(const Duration(milliseconds: 2499));
          expect(controls, findsOneWidget);
          await tester.pump(const Duration(milliseconds: 1));
          expect(controls.hitTestable(), findsNothing);
          await tester.pump(const Duration(milliseconds: 216));
          await tester.pump();
          expect(controls, findsNothing);
          await mouse.moveTo(point + const Offset(15, 0));
          await tester.pump();
          expect(controls, findsOneWidget);
          await tester.pump(const Duration(milliseconds: 200));
          await mouse.moveTo(const Offset(-10, -10));
          await tester.pump();
          expect(controls.hitTestable(), findsNothing);
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), inExclusiveRange(0, 1));
          await tester.pump(const Duration(milliseconds: 116));
          await tester.pump();
          expect(controls, findsNothing);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          expect(engine.opens, 1);
          expect(engine.maxSurfaces, 1);
          await mouse.removePointer();
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );

      for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
        testWidgets(
          'dynamic ${kind.name} single taps follow double tap changes live=$live fullscreen=$fullscreen',
          (tester) async {
            final engine = _FakeEngine();
            final session = _session(engine);
            final window = _FakeWindowService();
            addTearDown(session.close);
            Future<void> setAction(PlayerDoubleTapAction action) async {
              await tester.pumpWidget(
                _app(
                  session,
                  window,
                  AppSettings(
                    playerControlsMode: PlayerControlsMode.dynamic,
                    playerDoubleTapAction: action,
                  ),
                  target: live ? const LivePlaybackTarget('12') : null,
                ),
              );
              await _pumpFrames(tester);
            }

            await setAction(PlayerDoubleTapAction.toggleFullscreen);
            if (fullscreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            final controls = find.byKey(const ValueKey('player-controls'));
            final mouse = kind == PointerDeviceKind.mouse
                ? await tester.createGesture(kind: PointerDeviceKind.mouse)
                : null;
            if (mouse != null) {
              await mouse.addPointer(location: const Offset(-10, -10));
              await mouse.moveTo(_surfacePoint(tester));
              await tester.pump();
            }
            await tester.pump(const Duration(milliseconds: 2500));
            await tester.pump(const Duration(milliseconds: 216));
            await tester.pump();
            expect(controls, findsNothing);
            final playing = engine.currentSnapshot.desiredPlaying;
            await tester.tapAt(_surfacePoint(tester), kind: kind);
            await _pumpSurfaceTap(tester);
            expect(
              engine.currentSnapshot.desiredPlaying,
              live ? playing : !playing,
            );
            expect(controls, live ? findsNothing : findsOneWidget);
            await tester.tapAt(_surfacePoint(tester), kind: kind);
            await _pumpSurfaceTap(tester);
            expect(engine.currentSnapshot.desiredPlaying, playing);
            expect(controls, live ? findsNothing : findsOneWidget);

            Future<void> doubleTap() async {
              final point = _surfacePoint(tester);
              await tester.tapAt(point, kind: kind);
              await tester.pump(const Duration(milliseconds: 50));
              await tester.tapAt(point, kind: kind);
              await _pumpFrames(tester);
              await _pumpSurfaceTap(tester);
            }

            await setAction(PlayerDoubleTapAction.playPause);
            for (var i = 0; i < 2; i++) {
              final wasVisible = controls.evaluate().isNotEmpty;
              await tester.tapAt(_surfacePoint(tester), kind: kind);
              await _pumpSurfaceTap(tester);
              expect(engine.currentSnapshot.desiredPlaying, playing);
              expect(controls, wasVisible ? findsNothing : findsOneWidget);
            }
            await doubleTap();
            expect(engine.currentSnapshot.desiredPlaying, !playing);
            expect(window.fullScreen, fullscreen);
            expect(controls, live ? findsNothing : findsOneWidget);

            await setAction(PlayerDoubleTapAction.toggleFullscreen);
            await doubleTap();
            expect(window.fullScreen, !fullscreen);
            expect(engine.currentSnapshot.desiredPlaying, !playing);
            expect(engine.opens, 1);
            expect(engine.maxSurfaces, 1);
            if (mouse != null) await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
          },
        );
      }
    }
  }

  for (final live in [false, true]) {
    testWidgets('dynamic controls retain a pressed control live=$live', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
          target: live ? const LivePlaybackTarget('12') : null,
        ),
      );
      await _pumpFrames(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      final gesture = await tester.startGesture(
        tester.getCenter(findMaterialTooltip('音量')),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(seconds: 4));
      expect(controls, findsOneWidget);
      await gesture.cancel();
      await gesture.moveTo(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      await gesture.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final live in [false, true]) {
    for (final fullscreen in [false, true]) {
      for (final inactiveAtMount in [false, true]) {
        testWidgets(
          'dynamic controls respond without window focus live=$live fullscreen=$fullscreen inactiveAtMount=$inactiveAtMount',
          (tester) async {
            _resumeApp(tester);
            addTearDown(() => _resumeApp(tester));
            if (inactiveAtMount) {
              tester.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.inactive,
              );
            }
            final engine = _FakeEngine();
            final session = _session(engine);
            addTearDown(session.close);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
                target: live ? const LivePlaybackTarget('12') : null,
              ),
            );
            await _pumpFrames(tester);
            if (fullscreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            final controls = find.byKey(const ValueKey('player-controls'));
            final barPoint = tester.getCenter(controls);
            final playing = engine.currentSnapshot.desiredPlaying;
            final generation = session.sourceGeneration;
            await tester.pump(const Duration(seconds: 3));
            await tester.pump(const Duration(milliseconds: 216));
            await tester.pump();
            expect(controls, findsNothing);
            if (!inactiveAtMount) {
              tester.binding.handleAppLifecycleStateChanged(
                AppLifecycleState.inactive,
              );
            }
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: const Offset(-10, -10));
            final point = _surfacePoint(tester);
            await mouse.moveTo(point);
            await tester.pump();
            expect(controls.hitTestable(), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 2499));
            expect(controls.hitTestable(), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 1));
            expect(controls.hitTestable(), findsNothing);
            await tester.pump(const Duration(milliseconds: 216));
            await tester.pump();
            expect(controls, findsNothing);

            // Moving within the unfocused window reveals controls again.
            await mouse.moveTo(point + const Offset(5, 0));
            await tester.pump();
            expect(controls.hitTestable(), findsOneWidget);
            await mouse.moveTo(barPoint);
            await tester.pump(const Duration(seconds: 6));
            expect(controls.hitTestable(), findsOneWidget);
            await mouse.moveTo(const Offset(-10, -10));
            await tester.pump();
            expect(controls.hitTestable(), findsNothing);
            expect(tester.binding.lifecycleState, AppLifecycleState.inactive);
            expect(engine.currentSnapshot.desiredPlaying, playing);
            expect(session.sourceGeneration, generation);
            expect(engine.opens, 1);
            expect(engine.maxSurfaces, 1);
            await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
          },
        );
      }
    }
  }

  for (final state in [
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.detached,
  ]) {
    testWidgets('dynamic controls ignore hover while $state', (tester) async {
      _resumeApp(tester);
      addTearDown(() => _resumeApp(tester));
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
        ),
      );
      await _pumpFrames(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      if (state != AppLifecycleState.hidden) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      }
      if (state == AppLifecycleState.detached) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }
      tester.binding.handleAppLifecycleStateChanged(state);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));
      final point = _surfacePoint(tester);
      await mouse.moveTo(point);
      await tester.pump();
      expect(controls, findsNothing);
      if (state == AppLifecycleState.paused) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      } else if (state == AppLifecycleState.detached) {
        _resumeApp(tester);
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await mouse.moveTo(point + const Offset(5, 0));
      await tester.pump();
      expect(controls.hitTestable(), findsOneWidget);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  testWidgets(
    'click controls mounted without focus suspend idle hiding and stay hidden after a click',
    (tester) async {
      _resumeApp(tester);
      addTearDown(() => _resumeApp(tester));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      await tester.pump(const Duration(seconds: 6));
      expect(controls.hitTestable(), findsOneWidget);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(controls, findsNothing);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(-10, -10));
      await mouse.moveTo(_surfacePoint(tester));
      await tester.pump();
      expect(controls, findsNothing);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'changing modes cancels hide timers and hidden views dispose them',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      final window = _FakeWindowService();
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      await mouse.moveTo(_surfacePoint(tester) + const Offset(5, 0));
      await tester.pump();
      expect(controls, findsNothing);
      final dynamicSettings = AppSettings(
        playerControlsMode: PlayerControlsMode.dynamic,
      );
      await tester.pumpWidget(_app(session, window, dynamicSettings));
      await _pumpFrames(tester);
      expect(controls, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(controls, findsOneWidget);
      await tester.pumpWidget(_app(session, window, dynamicSettings));
      await _pumpFrames(tester);
      await tester.pumpWidget(
        _app(session, window, dynamicSettings, active: false),
      );
      await _pumpFrames(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(_app(session, window, dynamicSettings));
      await _pumpFrames(tester);
      await mouse.moveTo(_surfacePoint(tester) + const Offset(10, 0));
      await tester.pump();
      expect(controls, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
      await mouse.removePointer();
    },
  );

  testWidgets(
    'dynamic controls stay mounted during a touch hold without tapping',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(
            playerControlsMode: PlayerControlsMode.dynamic,
            shortcuts: const ShortcutSettings.defaults().withPlayback(
              holdDelayMs: 200,
              holdRate: 3,
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      final playing = engine.currentSnapshot.desiredPlaying;
      final controls = find.byKey(const ValueKey('player-controls'));
      final touch = await tester.startGesture(_surfacePoint(tester));
      await tester.pump(const Duration(milliseconds: 250));
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 3);
      await tester.pump(const Duration(seconds: 4));
      expect(controls, findsOneWidget);
      await touch.up();
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1);
      expect(engine.currentSnapshot.desiredPlaying, playing);
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final fullscreen in [false, true]) {
    for (final width in [400.0, 1200.0]) {
      testWidgets(
        'click controls fade, release input and reverse at width=$width fullscreen=$fullscreen',
        (tester) async {
          tester.view.physicalSize = const Size(1280, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(engine);
          final window = _FakeWindowService();
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(session, window, const AppSettings.defaults(), width: width),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          await session.pause();
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final controls = find.byKey(const ValueKey('player-controls'));
          final generation = session.sourceGeneration;
          final opens = engine.opens;
          // Invoke the accepted single tap to isolate animation timing from the
          // double-tap recognizer's deadline (gestures have separate coverage).
          void tapSurface() => tester
              .widget<GestureDetector>(
                find.byKey(const ValueKey('player-surface-tap-target')),
              )
              .onTap!();
          double opacity() => tester
              .widget<FadeTransition>(
                find
                    .ancestor(
                      of: controls,
                      matching: find.byType(FadeTransition),
                    )
                    .first,
              )
              .opacity
              .value;

          expect(opacity(), 1);
          tapSurface();
          await tester.pump();
          expect(controls, findsOneWidget);
          expect(controls.hitTestable(), findsNothing);
          await tester.pump(const Duration(milliseconds: 100));
          final fadingOut = opacity();
          expect(fadingOut, inExclusiveRange(0, 1));
          tapSurface();
          await tester.pump();
          expect(opacity(), closeTo(fadingOut, .001));
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), greaterThan(fadingOut));
          await tester.pump(const Duration(milliseconds: 200));
          expect(opacity(), 1);

          tapSurface();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 216));
          await tester.pump();
          expect(controls, findsNothing);
          tapSurface();
          await tester.pump();
          expect(opacity(), 0);
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), inExclusiveRange(0, 1));
          await tester.pump(const Duration(milliseconds: 100));
          expect(opacity(), 1);
          expect(session.sourceGeneration, generation);
          expect(engine.opens, opens);
          expect(engine.currentSnapshot.desiredPlaying, isFalse);
          expect(engine.maxSurfaces, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
    for (final (content, target) in <(String, ContentPlaybackTarget?)>[
      ('video', null),
      ('pgc', const PgcPlaybackTarget('12', cid: '123')),
      ('live', const LivePlaybackTarget('12')),
    ]) {
      testWidgets(
        'click controls hide after five seconds content=$content fullscreen=$fullscreen',
        (tester) async {
          final engine = _FakeEngine();
          final session = _session(engine);
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              const AppSettings.defaults(),
              target: target,
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final controls = find.byKey(const ValueKey('player-controls'));
          final playing = engine.currentSnapshot.desiredPlaying;
          final surface = tester.widget<GestureDetector>(
            find.byKey(const ValueKey('player-surface-tap-target')),
          );
          surface.onTap!();
          surface.onTap!();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 4999));
          expect(controls, findsOneWidget);
          expect(controls.hitTestable(), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 1));
          expect(controls, findsOneWidget);
          expect(controls.hitTestable(), findsNothing);
          await tester.pump(const Duration(milliseconds: 100));
          final fade = tester.widget<FadeTransition>(
            find
                .ancestor(of: controls, matching: find.byType(FadeTransition))
                .first,
          );
          expect(fade.opacity.value, inExclusiveRange(0, 1));
          await tester.pump(const Duration(milliseconds: 116));
          await tester.pump();
          expect(controls, findsNothing);
          expect(engine.currentSnapshot.desiredPlaying, playing);
          expect(engine.opens, 1);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final mode in PlayerControlsMode.values) {
    for (final width in [320.0, 1200.0]) {
      for (final fullscreen in [false, true]) {
        for (final live in [false, true]) {
          testWidgets(
            '${mode.name} controls stay visible during mouse activity and hover width=$width live=$live fullscreen=$fullscreen',
            (tester) async {
              tester.view.physicalSize = Size(width, 800);
              tester.view.devicePixelRatio = 1;
              addTearDown(tester.view.resetPhysicalSize);
              addTearDown(tester.view.resetDevicePixelRatio);
              final engine = _FakeEngine();
              final session = _session(engine);
              addTearDown(session.close);
              await tester.pumpWidget(
                _app(
                  session,
                  _FakeWindowService(),
                  AppSettings(playerControlsMode: mode),
                  width: width,
                  target: live ? const LivePlaybackTarget('12') : null,
                ),
              );
              await _pumpFrames(tester);
              await _showControls(tester);
              if (fullscreen) {
                await tester.tap(findMaterialTooltip('全屏（F）'));
                await _pumpFrames(tester);
              }
              final controls = find.byKey(const ValueKey('player-controls'));
              final barPoint = tester.getCenter(controls);
              final mouse = await tester.createGesture(
                kind: PointerDeviceKind.mouse,
              );
              await mouse.addPointer(location: const Offset(-10, -10));
              final playing = engine.currentSnapshot.desiredPlaying;
              final generation = session.sourceGeneration;
              final idleMilliseconds = mode == PlayerControlsMode.dynamic
                  ? 2500
                  : 5000;
              for (var i = 0; i < 3; i++) {
                await mouse.moveTo(_surfacePoint(tester) + Offset(i * 5, 0));
                await tester.pump(
                  Duration(milliseconds: idleMilliseconds - 1000),
                );
                expect(controls.hitTestable(), findsOneWidget);
              }
              for (final region in [
                controls,
                find.byKey(const ValueKey('player-control-title-layer')),
                controls,
              ]) {
                await mouse.moveTo(tester.getCenter(region));
                await tester.pump(const Duration(seconds: 6));
                expect(controls.hitTestable(), findsOneWidget);
              }
              await mouse.moveTo(_surfacePoint(tester));
              await tester.pump(Duration(milliseconds: idleMilliseconds - 1));
              expect(controls.hitTestable(), findsOneWidget);
              await tester.pump(const Duration(milliseconds: 1));
              expect(controls.hitTestable(), findsNothing);
              await tester.pump(const Duration(milliseconds: 216));
              await tester.pump();
              expect(controls, findsNothing);
              await mouse.moveTo(barPoint);
              await tester.pump();
              await tester.pump(const Duration(seconds: 6));
              expect(
                controls,
                mode == PlayerControlsMode.dynamic
                    ? findsOneWidget
                    : findsNothing,
              );
              expect(engine.currentSnapshot.desiredPlaying, playing);
              expect(session.sourceGeneration, generation);
              expect(engine.opens, 1);
              expect(engine.maxSurfaces, 1);
              await mouse.removePointer();
              await tester.pumpWidget(const SizedBox());
              await _pumpFrames(tester);
            },
          );
        }
      }
    }

    testWidgets(
      '${mode.name} controls release hover when resizing moves transport buttons',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _FakeEngine();
        final session = _session(engine);
        final window = _FakeWindowService();
        final settings = AppSettings(playerControlsMode: mode);
        addTearDown(session.close);
        await tester.pumpWidget(_app(session, window, settings, width: 320));
        await _pumpFrames(tester);
        await _showControls(tester);
        final controls = find.byKey(const ValueKey('player-controls'));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(-10, -10));
        await mouse.moveTo(tester.getCenter(findMaterialTooltip('暂停（空格）')));
        await tester.pump(const Duration(seconds: 6));
        expect(controls.hitTestable(), findsOneWidget);
        await tester.pumpWidget(_app(session, window, settings, width: 1200));
        await tester.pump(const Duration(seconds: 5));
        await tester.pump(const Duration(milliseconds: 216));
        await tester.pump();
        expect(controls, findsNothing);
        expect(engine.opens, 1);
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }

  testWidgets(
    'click controls wait for drags and menus, then restart the idle deadline',
    (tester) async {
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      await tester.pump(const Duration(seconds: 4));
      final gesture = await tester.startGesture(
        tester.getCenter(findMaterialTooltip('音量')),
      );
      await tester.pump(const Duration(seconds: 6));
      expect(controls, findsOneWidget);
      await gesture.up();
      await _pumpFrames(tester);
      await tester.tap(findMaterialTooltip('音量'));
      await _pumpFrames(tester);
      expect(
        find.byKey(const ValueKey('player-volume-slider')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 10));
      expect(controls, findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await _pumpFrames(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(controls, findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  for (final content in ['video', 'pgc', 'live']) {
    for (final fullScreen in [false, true]) {
      for (final compact in [false, true]) {
        if (compact && !fullScreen) continue;
        testWidgets(
          'dynamic controls preserve IME composition through idle and exit '
          'content=$content fullscreen=$fullScreen compact=$compact',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(compact ? 320 : 1400, 900);
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final engine = _FakeEngine();
            final session = _session(engine);
            addTearDown(session.close);
            final editorFocus = FocusNode();
            final text = TextEditingController();
            addTearDown(editorFocus.dispose);
            addTearDown(text.dispose);
            await tester.pumpWidget(
              _app(
                session,
                _FakeWindowService(),
                AppSettings(playerControlsMode: PlayerControlsMode.dynamic),
                width: compact ? 400 : 1200,
                target: switch (content) {
                  'pgc' => const PgcPlaybackTarget('1', cid: '123'),
                  'live' => const LivePlaybackTarget('12'),
                  _ => null,
                },
                composer: (_) => TextField(
                  key: const Key('dynamic-editor'),
                  focusNode: editorFocus,
                  controller: text,
                ),
              ),
            );
            await _pumpFrames(tester);
            if (fullScreen) {
              await tester.tap(findMaterialTooltip('全屏（F）'));
              await _pumpFrames(tester);
            }
            if (compact) {
              expect(
                find.byKey(const ValueKey('small-window-control-row')),
                findsOneWidget,
              );
              await tester.tap(findMaterialTooltip('发送弹幕'));
              await _pumpFrames(tester);
            }
            final controls = find.byKey(const ValueKey('player-controls'));
            final editor = find.byKey(const Key('dynamic-editor'));
            final generation = session.sourceGeneration;
            final opens = engine.opens;
            final playing = engine.currentSnapshot.desiredPlaying;
            final mouse = await tester.createGesture(
              kind: PointerDeviceKind.mouse,
            );
            await mouse.addPointer(location: _surfacePoint(tester));
            await tester.tap(editor);
            await tester.showKeyboard(editor);
            const composing = TextEditingValue(
              text: 'ni',
              selection: TextSelection.collapsed(offset: 2),
              composing: TextRange(start: 0, end: 2),
            );
            tester.testTextInput.updateEditingValue(composing);
            await tester.pump();
            await tester.pump(const Duration(seconds: 10));
            expect(editorFocus.hasPrimaryFocus, isTrue);
            expect(text.value, composing);
            expect(controls.hitTestable(), findsOneWidget);

            // Candidate UI may take the pointer outside the Flutter surface.
            await mouse.moveTo(const Offset(-10, -10));
            await _pumpFrames(tester);
            expect(editorFocus.hasPrimaryFocus, isTrue);
            expect(controls.hitTestable(), findsOneWidget);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.inactive,
            );
            await tester.pump(const Duration(seconds: 10));
            expect(editorFocus.hasPrimaryFocus, isTrue);
            expect(text.value, composing);
            expect(controls.hitTestable(), findsOneWidget);
            _resumeApp(tester);
            await tester.pump();
            tester.testTextInput.updateEditingValue(
              const TextEditingValue(
                text: '你',
                selection: TextSelection.collapsed(offset: 1),
              ),
            );
            await tester.pump(const Duration(seconds: 10));
            expect(text.text, '你');
            expect(text.value.composing, TextRange.empty);
            expect(editorFocus.hasPrimaryFocus, isTrue);
            expect(controls.hitTestable(), findsOneWidget);

            editorFocus.unfocus();
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 2499));
            expect(controls.hitTestable(), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 1));
            await tester.pump(const Duration(milliseconds: 216));
            await tester.pump();
            expect(controls, findsNothing);
            expect(engine.currentSnapshot.desiredPlaying, playing);
            expect(session.sourceGeneration, generation);
            expect(engine.opens, opens);
            expect(engine.maxSurfaces, 1);
            await mouse.removePointer();
            await tester.pumpWidget(const SizedBox());
            await _pumpFrames(tester);
          },
        );
      }
    }
  }

  testWidgets(
    'click controls retain the focused editor and release it when hidden',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      final editorFocus = FocusNode();
      addTearDown(editorFocus.dispose);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          const AppSettings.defaults(),
          width: 1200,
          composer: (_) =>
              TextField(key: const Key('click-editor'), focusNode: editorFocus),
        ),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      await tester.tap(find.byKey(const Key('click-editor')));
      await tester.enterText(find.byKey(const Key('click-editor')), '草稿');
      await tester.pump(const Duration(seconds: 10));
      expect(editorFocus.hasFocus, isTrue);
      expect(controls, findsOneWidget);
      await tester.tapAt(_surfacePoint(tester));
      await _pumpSurfaceTap(tester);
      expect(editorFocus.hasFocus, isFalse);
      expect(editorFocus.canRequestFocus, isFalse);
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets(
    'click controls suspend idle hiding in background and hidden views',
    (tester) async {
      final session = _session(_FakeEngine());
      addTearDown(session.close);
      final window = _FakeWindowService();
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final controls = find.byKey(const ValueKey('player-controls'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 10));
      expect(controls, findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 4));
      expect(controls, findsOneWidget);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), active: false),
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      expect(controls, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 216));
      await tester.pump();
      expect(controls, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );

  testWidgets('click controls stay hidden during mouse activity and keys', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    final target = find.byKey(const ValueKey('player-surface-tap-target'));
    final controls = find.byKey(const ValueKey('player-controls'));
    final point = tester.getTopLeft(target) + const Offset(130, 70);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await tester.tapAt(point);
    await _pumpSurfaceTap(tester);
    expect(controls, findsNothing);
    await mouse.moveTo(point + const Offset(5, 0));
    await tester.pump();
    expect(controls, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.pump();
    expect(engine.currentSnapshot.rate, 1.25);
    expect(controls, findsNothing);
    expect(find.byKey(const ValueKey('player-rate-feedback')), findsOneWidget);
    expect(find.text('播放速度 1.25x'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(find.byKey(const ValueKey('player-rate-feedback')), findsNothing);
    expect(controls, findsNothing);
    await tester.tapAt(point);
    await _pumpSurfaceTap(tester);
    expect(controls, findsOneWidget);
    await mouse.moveTo(point + const Offset(10, 0));
    await tester.pump(const Duration(seconds: 4));
    expect(controls, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 216));
    await tester.pump();
    expect(controls, findsNothing);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets(
    'surface tap only toggles controls while Space toggles playback',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      final target = find.byKey(const ValueKey('player-surface-tap-target'));
      final controls = find.byKey(const ValueKey('player-controls'));
      final playing = engine.currentSnapshot.desiredPlaying;
      await tester.tapAt(tester.getTopLeft(target) + const Offset(130, 70));
      await _pumpSurfaceTap(tester);
      expect(engine.currentSnapshot.desiredPlaying, playing);
      expect(controls, findsNothing);
      await tester.tapAt(tester.getTopLeft(target) + const Offset(130, 70));
      await _pumpSurfaceTap(tester);
      expect(engine.currentSnapshot.desiredPlaying, playing);
      expect(controls, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.desiredPlaying, !playing);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets(
    'short Right seeks once and held Right restores speed on release and focus loss',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      final target = find.byKey(const ValueKey('player-surface-tap-target'));
      await tester.tapAt(tester.getTopLeft(target) + const Offset(130, 70));
      await _pumpSurfaceTap(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      await session.setRate(1.5);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 450));
      expect(engine.currentSnapshot.rate, 2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.5);
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 450));
      expect(engine.currentSnapshot.rate, 2);
      await tester.tap(find.byKey(const Key('search-field')));
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.rate, 1.5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await _pumpFrames(tester);
      expect(engine.currentSnapshot.position, const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets('disabled action and modal dialog do not handle player keys', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await tester.tapAt(
      tester.getTopLeft(
            find.byKey(const ValueKey('player-surface-tap-target')),
          ) +
          const Offset(130, 70),
    );
    await _pumpSurfaceTap(tester);
    final pauses = engine.pauses;
    final context = tester.element(find.byType(PlaybackPanel));
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(content: Text('modal')),
      ),
    );
    // Playback's interpolation ticker uses a real monotonic clock. Wait only
    // for the dialog transition instead of settling every playback frame.
    await _pumpFrames(tester);
    await _pumpSurfaceTap(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await _pumpFrames(tester);
    expect(engine.pauses, pauses);
    expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
    Navigator.of(context).pop();
    await _pumpFrames(tester);
    await _pumpSurfaceTap(tester);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final compact in [false, true]) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'live reload sits beside transport compact=$compact fullscreen=$fullscreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(compact ? 300 : 1400, 900);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final session = _session(
            engine,
            contentRepository: _LiveMenuRepository(),
          );
          addTearDown(session.close);
          await tester.pumpWidget(
            _app(
              session,
              _FakeWindowService(),
              AppSettings(autoPlay: false),
              width: compact ? 300 : 1200,
              target: const LivePlaybackTarget('12'),
              composer: (_) => const TextField(),
            ),
          );
          await _pumpFrames(tester);
          await _showControls(tester);
          expect(engine.currentSnapshot.phase, PlaybackPhase.playing);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
          }
          final pause = findMaterialTooltip('暂停（空格）').hitTestable();
          final reload = findMaterialTooltip('重新加载直播').hitTestable();
          final bar = find.byKey(const ValueKey('player-controls'));
          expect(find.descendant(of: bar, matching: pause), findsOneWidget);
          expect(find.descendant(of: bar, matching: reload), findsOneWidget);
          final pauseRect = tester.getRect(pause);
          final reloadRect = tester.getRect(reload);
          expect(reloadRect.center.dy, pauseRect.center.dy);
          expect(reloadRect.left, closeTo(pauseRect.right, 1));

          await session.changeLiveLine(1);
          await session.setVolume(32);
          if (compact) {
            await tester.tap(pause);
          } else {
            engine._emit(
              engine.currentSnapshot.copyWith(
                phase: PlaybackPhase.buffering,
                isBuffering: true,
              ),
            );
          }
          engine._emit(
            engine.currentSnapshot.copyWith(
              position: const Duration(seconds: 12),
            ),
          );
          await _pumpFrames(tester);
          final opens = engine.opens;
          await tester.tap(reload);
          await _pumpFrames(tester);
          expect(engine.opens, opens + 1);
          expect(engine.currentSnapshot.position, Duration.zero);
          expect(engine.currentSnapshot.desiredPlaying, !compact);
          expect(engine.currentSnapshot.volume, 32);
          expect(session.liveLine, 1);
          expect(engine.maxSurfaces, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  testWidgets('a buffering online source can be manually reloaded from More', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        width: 320,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    expect(findMaterialTooltip('重新加载直播'), findsNothing);
    engine._emit(
      engine.currentSnapshot.copyWith(
        position: const Duration(seconds: 12),
        phase: PlaybackPhase.buffering,
        desiredPlaying: true,
        isBuffering: true,
      ),
    );
    await tester.pump();
    await tester.tap(findMaterialTooltip('更多播放选项'));
    await _pumpFrames(tester);
    final reload = find.widgetWithText(ListTile, '重新加载');
    await tester.ensureVisible(reload);
    await tester.tap(reload);
    await _pumpFrames(tester);
    expect(engine.opens, 2);
    expect(engine.currentSnapshot.position, const Duration(seconds: 12));
    expect(session.error, isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final (target, hint, scale)
      in <(ContentPlaybackTarget?, String?, double)>[
        (null, '切换视频编码或视频输出方式', 1),
        (null, '切换视频编码或视频输出方式', 2),
        (const OfflinePlaybackTarget('local-task'), '切换视频输出方式', 1),
        (const LivePlaybackTarget('12'), null, 1),
      ]) {
    testWidgets(
      'compact video playback error guidance for ${target?.key ?? "video"} at $scale',
      (tester) async {
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(desktop: false),
            const AppSettings.defaults(),
            width: 320,
            textScale: scale,
            target: target,
          ),
        );
        await _pumpFrames(tester);
        engine._failures.add(
          PlayerFailure(
            PlayerFailureKind.nativePlayback,
            '音视频播放失败，请重新加载或切换线路',
            engine.currentSnapshot.generation,
          ),
        );
        await _pumpFrames(tester);
        expect(findMaterialTooltip('播放错误选项').hitTestable(), findsOneWidget);
        if (hint == null) {
          expect(find.textContaining('画质与声音'), findsNothing);
        } else {
          final guidance = find.text('可在「设置 → 画质与声音」$hint');
          expect(guidance, findsOneWidget);
          expect(
            tester.getBottomLeft(guidance).dy,
            lessThanOrEqualTo(
              tester
                  .getTopLeft(find.byKey(const ValueKey('player-controls')))
                  .dy,
            ),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'failed playback reloads from its overflow menu and keeps pause',
    (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, _FakeWindowService(), const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await session.seek(const Duration(seconds: 12));
      await session.pause();
      await tester.tapAt(
        tester.getTopLeft(
              find.byKey(const ValueKey('player-surface-tap-target')),
            ) +
            const Offset(130, 70),
      );
      await _pumpSurfaceTap(tester);
      expect(find.byKey(const ValueKey('player-controls')), findsNothing);
      engine._failures.add(
        PlayerFailure(
          PlayerFailureKind.nativePlayback,
          '测试播放错误',
          engine.currentSnapshot.generation,
        ),
      );
      await _pumpFrames(tester);
      expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
      expect(find.text('测试播放错误'), findsOneWidget);
      expect(find.textContaining('切换视频编码或视频输出方式'), findsOneWidget);
      expect(findMaterialTooltip('音量').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('player-back')), findsNothing);
      expect(find.byKey(const ValueKey('player-home')), findsNothing);
      expect(findMaterialTooltip('全屏（F）').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(find.text('重新加载'), findsNothing);
      await tester.tap(findMaterialTooltip('播放错误选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新加载'));
      await _pumpFrames(tester);
      expect(find.textContaining('切换视频编码或视频输出方式'), findsNothing);
      expect(engine.opens, 2);
      expect(engine.currentSnapshot.position, const Duration(seconds: 12));
      expect(engine.currentSnapshot.phase, isNot(PlaybackPhase.playing));
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      expect(engine.maxSurfaces, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets('fullscreen refresh preserves paused position and one source', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await session.seek(const Duration(seconds: 12));
    await session.pause();
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await _pumpFrames(tester);
    expect(engine.opens, 2);
    expect(engine.currentSnapshot.position, const Duration(seconds: 12));
    expect(engine.currentSnapshot.desiredPlaying, isFalse);
    expect(engine.maxSurfaces, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFrames(tester);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });

  testWidgets('native failure keeps fullscreen controls and settings usable', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final session = _session(engine);
    final window = _FakeWindowService();
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    engine._failures.add(
      PlayerFailure(
        PlayerFailureKind.nativePlayback,
        '测试播放错误',
        engine.currentSnapshot.generation,
      ),
    );
    await _pumpFrames(tester);
    expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
    await tester.tap(findMaterialTooltip('播放配置'));
    await _pumpFrames(tester);
    await _pumpSurfaceTap(tester);
    expect(find.byType(Dialog), findsWidgets);
    Navigator.of(tester.element(find.byType(TabBar))).pop();
    await _pumpFrames(tester);
    await _pumpSurfaceTap(tester);
    await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    expect(engine.maxSurfaces, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  for (final width in [320.0, 800.0]) {
    testWidgets(
      'composer controls at $width keep video visible and text focus local',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1000, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            const AppSettings.defaults(),
            width: width,
            composer: (_) => const SizedBox(
              height: 36,
              child: TextField(
                key: Key('composer'),
                decoration: InputDecoration(isDense: true, hintText: '发送弹幕'),
              ),
            ),
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        expect(tester.takeException(), isNull);
        tester.view.physicalSize = Size(width, 1000);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        if (findMaterialTooltip('发送弹幕').evaluate().isNotEmpty) {
          await tester.tap(findMaterialTooltip('发送弹幕'));
          await tester.pump();
        }
        final playerRect = tester.getRect(find.byType(PlaybackPanel));
        final composerRect = tester.getRect(find.byKey(const Key('composer')));
        expect(composerRect.top, greaterThan(playerRect.top + 40));
        await tester.tap(find.byKey(const Key('composer')));
        final pauses = engine.pauses;
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await _pumpFrames(tester);
        expect(engine.pauses, pauses);
        expect(findMaterialTooltip('退出全屏（Esc）'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
    );
  }
  testWidgets('settings dialog at 400 width and doubled text has no overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        _FakeWindowService(),
        const AppSettings.defaults(),
        textScale: 2,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await tester.tap(findMaterialTooltip('更多播放选项'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.ensureVisible(find.text('播放配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放配置'));
    await _pumpFrames(tester);
    expect(find.text('播放器设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  testWidgets(
    'switching from fullscreen to another tab mounts only one surface',
    (tester) async {
      final engine = _FakeEngine();
      final window = _FakeWindowService();
      final session = _session(engine);
      addTearDown(session.close);
      Widget app(int active) => ProviderScope(
        overrides: [playbackSessionProvider.overrideWithValue(session)],
        child: InputTestApp(
          home: Scaffold(
            body: Stack(
              children: [
                for (var i = 0; i < 2; i++)
                  Offstage(
                    key: ValueKey(i),
                    offstage: active != i,
                    child: WorkspaceActivity(
                      active: active == i,
                      child: SizedBox(
                        width: 400,
                        height: 225,
                        child: PlaybackPanel(
                          detail: _detail,
                          part: _part,
                          settings: const AppSettings.defaults(),
                          onToggleComments: () {},
                          window: window,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(0));
      await _pumpFrames(tester);
      await _showControls(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.pumpWidget(app(1));
      await _pumpFrames(tester);
      expect(engine.maxSurfaces, 1);
      expect(engine.activeSurfaces, 1);
      expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
      expect(window.fullScreen, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets('pending fullscreen is cancelled when its page becomes hidden', (
    tester,
  ) async {
    final engine = _FakeEngine();
    final window = _DelayedWindow();
    final session = _session(engine);
    addTearDown(session.close);
    final observer = _FocusAtPopObserver();
    await tester.pumpWidget(
      _app(
        session,
        window,
        const AppSettings.defaults(),
        navigatorObserver: observer,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await tester.pumpWidget(
      _app(
        session,
        window,
        const AppSettings.defaults(),
        active: false,
        navigatorObserver: observer,
      ),
    );
    await _pumpFrames(tester);
    expect(observer.popCount, 0);
    window.gate.complete();
    await _pumpFrames(tester);
    expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
    expect(engine.activeSurfaces, 0);
    expect(window.fullScreen, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
  });
  testWidgets(
    'an open fullscreen closes when hidden without navigator mutation during build',
    (tester) async {
      final engine = _FakeEngine();
      final window = _FakeWindowService();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      await _pumpFrames(tester);
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults(), active: false),
      );
      await _pumpFrames(tester);
      expect(findMaterialTooltip('退出全屏（Esc）'), findsNothing);
      expect(window.fullScreen, isFalse);
      expect(engine.activeSurfaces, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
  );
  testWidgets('compact controls retain fullscreen and one surface', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final engine = _FakeEngine();
    final window = _FakeWindowService();
    final session = _session(engine);
    addTearDown(session.close);

    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults(), textScale: 2),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    expect(tester.takeException(), isNull);
    expect(findMaterialTooltip('全屏（F）'), findsOneWidget);
    expect(engine.maxSurfaces, 1);

    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(window.fullScreen, isTrue);
    expect(findMaterialTooltip('退出全屏（Esc）'), findsOneWidget);
    expect(engine.maxSurfaces, 1);
    expect(engine.opens, 1);

    await tester.pumpWidget(
      _app(session, window, AppSettings(danmakuEnabled: false), textScale: 2),
    );
    await _pumpFrames(tester);
    expect(findMaterialTooltip('开启弹幕'), findsOneWidget);

    await tester.tap(findMaterialTooltip('退出全屏（Esc）'));
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    expect(engine.maxSurfaces, 1);
    expect(engine.opens, 1);
    expect(tester.takeException(), isNull);

    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _pumpFrames(tester);
    expect(window.fullScreen, isFalse);
    expect(engine.opens, 1);
    expect(engine.maxSurfaces, 1);
  });

  testWidgets('player shortcuts do not steal focus from search', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final engine = _FakeEngine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, _FakeWindowService(), const AppSettings.defaults()),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final initialPauses = engine.pauses;
    final initialRate = engine.currentSnapshot.rate;
    final initialVolume = engine.currentSnapshot.volume;
    await tester.tap(find.byKey(const Key('search-field')));
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.f2);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(engine.pauses, initialPauses);
    expect(engine.currentSnapshot.rate, initialRate);
    expect(engine.currentSnapshot.volume, initialVolume);
  });

  testWidgets('fullscreen exit releases focus before one route pop', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final engine = _FakeEngine();
    final window = _FakeWindowService();
    final observer = _FocusAtPopObserver();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(
        session,
        window,
        const AppSettings.defaults(),
        textScale: 2,
        navigatorObserver: observer,
      ),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'video player');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(observer.popCount, 0);
    expect(window.fullScreen, isTrue);
    expect(findMaterialTooltip('退出全屏（Esc）'), findsOneWidget);

    await _pumpFrames(tester);
    expect(observer.popCount, 1);
    expect(observer.focusAtPop, isNot('video player'));
    expect(window.fullScreen, isFalse);
    expect(engine.maxSurfaces, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pending fullscreen exit does not pop a disposed navigator', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final engine = _FakeEngine();
    final window = _FakeWindowService();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults(), textScale: 2),
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpWidget(const SizedBox());
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
  });

  for (final (width, fullscreen) in [
    (320.0, false),
    (1200.0, false),
    (1200.0, true),
  ]) {
    for (final controlsVisible in [false, true]) {
      testWidgets(
        'central loading spans buffering and network retry width=$width fullscreen=$fullscreen controls=$controlsVisible',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(1400, 1000);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final engine = _FakeEngine();
          final repository = _FakePlaybackRepository();
          final session = _session(engine, repository: repository);
          final window = _FakeWindowService();
          final playing = Completer<void>();
          addTearDown(() async {
            if (!playing.isCompleted) playing.complete();
            await session.close();
          });
          await tester.pumpWidget(
            _app(
              session,
              window,
              AppSettings(
                danmakuEnabled: false,
                autoPlay: true,
                playerControlsMode: PlayerControlsMode.click,
              ),
              width: width,
            ),
          );
          await _pumpFrames(tester);
          if (fullscreen || controlsVisible) await _showControls(tester);
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _pumpFrames(tester);
            if (!controlsVisible) {
              await tester.tapAt(_surfacePoint(tester));
              await _pumpSurfaceTap(tester);
            }
          }
          final controls = find.byKey(const ValueKey('player-controls'));
          expect(controls, controlsVisible ? findsOneWidget : findsNothing);
          final message = find.text('正在恢复播放…');
          void expectLoading({bool buffering = false}) {
            final hint = buffering ? find.text('播放缓冲中…') : message;
            expect(hint, findsOneWidget);
            final centered = find
                .ancestor(
                  of: hint,
                  matching: find.byWidgetPredicate(
                    (widget) => widget is Center && widget.child is Column,
                  ),
                )
                .last;
            final surface = find.byKey(
              const ValueKey('player-surface-tap-target'),
            );
            expect(
              (tester.getCenter(centered) - tester.getCenter(surface)).distance,
              lessThan(1),
            );
          }

          void interrupt([
            PlayerFailureKind kind = PlayerFailureKind.networkOpen,
          ]) {
            engine._emit(
              engine.currentSnapshot.copyWith(
                phase: PlaybackPhase.failed,
                desiredPlaying: false,
                isBuffering: false,
              ),
            );
            engine._failures.add(
              PlayerFailure(
                kind,
                'fixture stream interrupted',
                engine.currentSnapshot.generation,
              ),
            );
          }

          final surfaceBeforeSeek = tester.state(find.byType(VideoSurface));
          engine._emit(engine.currentSnapshot.copyWith(isSeeking: true));
          await tester.pump();
          expect(find.text('正在准备音视频…'), findsNothing);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(
            tester.state(find.byType(VideoSurface)),
            same(surfaceBeforeSeek),
          );
          engine._emit(
            engine.currentSnapshot.copyWith(
              isSeeking: false,
              phase: PlaybackPhase.buffering,
              isBuffering: true,
              desiredPlaying: true,
            ),
          );
          await tester.pump();
          expect(find.text('播放缓冲中…'), findsNothing);
          await tester.pump(const Duration(milliseconds: 300));
          expectLoading(buffering: true);
          engine._emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.playing,
              isBuffering: false,
            ),
          );
          await tester.pump();
          expect(find.text('播放缓冲中…'), findsNothing);
          expect(message, findsNothing);

          interrupt();
          await tester.pump();
          expectLoading();
          expect(find.textContaining('切换视频编码或视频输出方式'), findsNothing);
          await tester.pump(const Duration(milliseconds: 2999));
          expect(engine.opens, 1);
          engine.nextPlay = playing;
          await tester.pump(const Duration(milliseconds: 1));
          expect(engine.opens, 2);
          expectLoading();
          // A native playing event can precede initial audio validation.
          engine._emit(
            engine.currentSnapshot.copyWith(
              phase: PlaybackPhase.playing,
              desiredPlaying: true,
            ),
          );
          await tester.pump();
          expectLoading();
          playing.complete();
          await tester.pump();
          expect(message, findsNothing);

          interrupt(PlayerFailureKind.nativePlayback);
          await tester.pump();
          expect(session.error, 'fixture stream interrupted');
          expect(find.textContaining('切换视频编码或视频输出方式'), findsOneWidget);
          expect(message, findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _pumpFrames(tester);
        },
      );
    }
  }

  for (final action in ['pause', 'permission', 'stop', 'replace']) {
    testWidgets('central retry hint clears on $action', (tester) async {
      final engine = _FakeEngine();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(
          session,
          _FakeWindowService(),
          AppSettings(danmakuEnabled: false, autoPlay: true),
          width: 320,
        ),
      );
      await _pumpFrames(tester);
      void interrupt() {
        engine._emit(
          engine.currentSnapshot.copyWith(
            phase: PlaybackPhase.failed,
            desiredPlaying: false,
            isBuffering: false,
          ),
        );
        engine._failures.add(
          PlayerFailure(
            PlayerFailureKind.networkOpen,
            'fixture stream interrupted',
            engine.currentSnapshot.generation,
          ),
        );
      }

      interrupt();
      await tester.pump();
      expect(find.text('正在恢复播放…'), findsOneWidget);
      switch (action) {
        case 'pause':
          await session.pause();
        case 'permission':
          await session.setPlaybackAllowed(false);
        case 'stop':
          await session.stop();
        case 'replace':
          await session.open(_detail, _part, force: true);
      }
      await tester.pump();
      expect(find.text('正在恢复播放…'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(engine.opens, action == 'replace' ? 2 : 1);
      expect(find.text('正在恢复播放…'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }

  for (final fullscreen in [false, true]) {
    testWidgets('ended playback hides stale buffering fullscreen=$fullscreen', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final window = _FakeWindowService();
      final session = _session(engine);
      addTearDown(session.close);
      await tester.pumpWidget(
        _app(session, window, const AppSettings.defaults()),
      );
      await _pumpFrames(tester);
      await _showControls(tester);
      if (fullscreen) {
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
      }

      engine._emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.buffering,
          isBuffering: true,
          desiredPlaying: true,
        ),
      );
      await _pumpFrames(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('播放缓冲中…'), findsOneWidget);

      // Completion takes precedence even if a backend retains its last flag.
      engine._emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.ended,
          position: engine.currentSnapshot.duration,
          desiredPlaying: false,
        ),
      );
      await _pumpFrames(tester);
      expect(find.text('播放缓冲中…'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(findMaterialTooltip('播放（空格）'), findsOneWidget);

      // A later position sample must not bring the completion spinner back.
      engine._emit(engine.currentSnapshot);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('播放缓冲中…'), findsNothing);

      engine._emit(
        engine.currentSnapshot.copyWith(
          phase: PlaybackPhase.buffering,
          position: Duration.zero,
          desiredPlaying: true,
        ),
      );
      await _pumpFrames(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('播放缓冲中…'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('player group keeps its name and exposes controls', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final gate = Completer<void>();
    final engine = _FakeEngine();
    final window = _FakeWindowService();
    final session = _session(engine, repository: _FakePlaybackRepository(gate));
    addTearDown(session.close);
    await tester.pumpWidget(
      _app(session, window, const AppSettings.defaults()),
    );
    await _pumpFrames(tester);
    expect(find.text('正在准备音视频…'), findsOneWidget);
    await _showControls(tester);
    _expectPlayerSemantics(tester, '全屏（F）', focused: true);

    await tester.tap(findMaterialTooltip('全屏（F）'));
    await _pumpFrames(tester);
    expect(window.fullScreen, isTrue);
    _expectPlayerSemantics(tester, '退出全屏（Esc）', focused: true);

    gate.complete();
    await _pumpFrames(tester);
    expect(find.text('正在准备音视频…'), findsNothing);
    _expectPlayerSemantics(tester, '退出全屏（Esc）', focused: true);
    await session.seek(const Duration(seconds: 40));
    await _pumpFrames(tester);
    _expectPlayerSemantics(tester, '退出全屏（Esc）', focused: true);
    semantics.dispose();
  });

  for (final mode in PlayerControlsMode.values) {
    for (final (content, target) in <(String, ContentPlaybackTarget?)>[
      ('video', null),
      ('pgc', const PgcPlaybackTarget('12', cid: '123')),
      ('live', const LivePlaybackTarget('12')),
      ('offline', const OfflinePlaybackTarget('local-task')),
    ]) {
      testWidgets('$content fullscreen cursor idles and restores in $mode', (
        tester,
      ) async {
        _resumeApp(tester);
        final engine = _FakeEngine();
        final session = _session(engine);
        addTearDown(session.close);
        await tester.pumpWidget(
          _app(
            session,
            _FakeWindowService(),
            AppSettings(playerControlsMode: mode),
            target: target,
          ),
        );
        await _pumpFrames(tester);
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        final mouse = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
          pointer: 1,
        );
        await mouse.addPointer(location: const Offset(-10, -10));
        final point = tester.getCenter(
          find.byKey(const ValueKey('player-surface-tap-target')),
        );
        await mouse.moveTo(point);
        await tester.pump();
        await tester.pump(const Duration(seconds: 6));
        await tester.pump(const Duration(milliseconds: 216));
        await tester.pump();
        final tracker = RendererBinding.instance.mouseTracker;
        expect(find.byKey(const ValueKey('player-controls')), findsNothing);
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.none);

        if (target == null) {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          await tester.pump();
          expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
          _resumeApp(tester);
          await tester.pump(const Duration(seconds: 6));
          await tester.pump(const Duration(milliseconds: 216));
          await tester.pump();
          expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.none);
        }

        await mouse.moveTo(point + const Offset(5, 0));
        await tester.pump();
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
        await tester.pump(const Duration(milliseconds: 2499));
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.none);
        await mouse.moveTo(point + const Offset(10, 0));
        await tester.pump();
        if (mode == PlayerControlsMode.click) {
          expect(find.byKey(const ValueKey('player-controls')), findsNothing);
          await tester.tapAt(point);
          await _pumpSurfaceTap(tester);
        }
        await mouse.moveTo(tester.getCenter(findMaterialTooltip('音量')));
        await tester.pump();
        await tester.pump(const Duration(seconds: 6));
        expect(
          tracker.debugDeviceActiveCursor(1),
          isNot(SystemMouseCursors.none),
        );
        expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
        await mouse.moveTo(point);
        await tester.pump();
        await tester.pump(const Duration(seconds: 6));
        await _pumpFrames(tester);
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.none);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _pumpFrames(tester);
        await mouse.moveTo(_surfacePoint(tester));
        await tester.pump(const Duration(seconds: 6));
        expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.basic);
        expect(engine.opens, 1);
        expect(engine.maxSurfaces, 1);
        await mouse.removePointer();
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      });
    }
  }
}

void _expectPlayerSemantics(
  WidgetTester tester,
  String fullscreenLabel, {
  bool focused = false,
}) {
  final group = find.byWidgetPredicate(
    (widget) => widget is Semantics && widget.properties.label == '视频播放器',
  );
  expect(group, findsOneWidget);
  final groupNode = tester.getSemantics(group);
  expect(groupNode.label, '视频播放器');
  expect(
    groupNode.flagsCollection.isFocused,
    focused ? Tristate.isTrue : Tristate.isFalse,
  );
  final fullscreenButton = findMaterialTooltip(fullscreenLabel);
  expect(fullscreenButton, findsOneWidget);
  expect(tester.getSemantics(fullscreenButton).tooltip, fullscreenLabel);
}

List<double> _mockWindowBrightness(WidgetTester tester) {
  const channel = MethodChannel('bilisail/window_brightness');
  final messenger = tester.binding.defaultBinaryMessenger;
  final writes = <double>[];
  messenger.setMockMethodCallHandler(channel, (call) async {
    if (call.method == 'get') return writes.lastOrNull ?? .6;
    if (call.method == 'set') {
      final arguments = call.arguments as Map<Object?, Object?>;
      writes.add(arguments['value'] as double);
    }
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return writes;
}

Future<TestGesture> _startRateHold(WidgetTester tester) async {
  final gesture = await tester.startGesture(_surfacePoint(tester));
  await tester.pump(const Duration(milliseconds: 450));
  return gesture;
}

Future<void> _pinTouchRate(WidgetTester tester) async {
  final gesture = await _startRateHold(tester);
  await gesture.moveBy(const Offset(0, -60));
  await gesture.up();
  await _pumpFrames(tester);
}

Future<WindowService> _iosWindow(WidgetTester tester) async {
  const channel = MethodChannel('bilisail/mobile_window');
  final messenger = tester.binding.defaultBinaryMessenger;
  for (final target in [SystemChannels.platform, channel]) {
    messenger.setMockMethodCallHandler(target, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(target, null));
  }
  final window = _MobileWindowService();
  await window.initialize();
  addTearDown(window.dispose);
  return window;
}

Future<void> _reportStatusBarHeight(WidgetTester tester, double pixels) async {
  const channel = MethodChannel('bilisail/mobile_window');
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(
      MethodCall('statusBarHeightChanged', pixels),
    ),
    null,
  );
  await _pumpFrames(tester);
}

List<Object?> _recordOrientationRequests(WidgetTester tester) {
  final orientations = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemChrome.setPreferredOrientations') {
      orientations.add(call.arguments);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return orientations;
}

Future<void> _sendMultiWindowMode(WidgetTester tester, bool active) async {
  const channel = MethodChannel('bilisail/mobile_window');
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    channel.name,
    channel.codec.encodeMethodCall(
      MethodCall('multiWindowModeChanged', active),
    ),
    null,
  );
  await _pumpFrames(tester);
}

Future<int> _litTopPixels(WidgetTester tester, GlobalKey boundary) async {
  final render =
      boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await render.toImage();
    try {
      final pixels = (await image.toByteData(format: ImageByteFormat.rawRgba))!;
      var lit = 0;
      for (var y = 0; y < 20; y++) {
        for (var x = image.width ~/ 2 - 100; x < image.width ~/ 2 + 100; x++) {
          if (pixels.getUint8((y * image.width + x) * 4) > 0) lit++;
        }
      }
      return lit;
    } finally {
      image.dispose();
    }
  }))!;
}

Future<void> _pumpFrames(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void _wheel(
  WidgetTester tester,
  Offset position,
  Offset delta, {
  PointerDeviceKind kind = PointerDeviceKind.mouse,
}) => tester.binding.handlePointerEvent(
  PointerScrollEvent(kind: kind, position: position, scrollDelta: delta),
);

Future<void> _pumpSurfaceTap(WidgetTester tester) async {
  // Accept the single tap after the double-tap deadline, then finish fading.
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump(const Duration(milliseconds: 216));
  await tester.pump();
}

Future<void> _showControls(WidgetTester tester) async {
  // Featured layouts keep the hidden toolbar mounted to measure the overlay.
  final controls = find.byKey(const ValueKey('player-controls')).hitTestable();
  if (controls.evaluate().isNotEmpty) return;
  final surface = find.byKey(const ValueKey('player-surface-tap-target'));
  await tester.tapAt(
    _surfacePoint(tester),
    view: View.of(tester.element(surface)),
  );
  await _pumpSurfaceTap(tester);
  expect(controls, findsOneWidget);
}

Future<FocusNode> _focusRecommendation(
  WidgetTester tester,
  PlaybackSession session, {
  AppSettings settings = const AppSettings.defaults(),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final window = _FakeWindowService();
  final router = createBiliRouter(
    initialLocation: '/video/${_detail.summary.id.value}',
    playerBuilder: (_, detail, part) => PlaybackPanel(
      detail: detail,
      part: part,
      settings: settings,
      onToggleComments: () {},
      window: window,
    ),
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playbackSessionProvider.overrideWithValue(session),
        settingsRepositoryProvider.overrideWithValue(
          _Settings()..value = settings,
        ),
        videoDetailProvider(_detail.summary.id).overrideWith((_) => _detail),
        relatedVideosProvider(_detail.summary.id).overrideWith(
          (_) => List.generate(
            12,
            (i) => VideoSummary(
              id: VideoId('BV${i.toString().padLeft(10, '0')}'),
              title: '推荐视频 $i',
              coverUrl: '',
              author: 'UP',
              duration: const Duration(minutes: 3),
            ),
          ),
        ),
      ],
      child: InputTestApp.router(
        builder: AppNoticeHost.builder,
        routerConfig: router,
      ),
    ),
  );
  await _pumpFrames(tester);
  await session.pause();
  await tester.pumpAndSettle();
  final recommendation = find.text('推荐视频 0');
  await tester.ensureVisible(recommendation);
  final focus = Focus.of(tester.element(recommendation));
  focus.requestFocus();
  await tester.pumpAndSettle();
  expect(focus.hasPrimaryFocus, isTrue);
  expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('video player'));
  return focus;
}

Widget _app(
  PlaybackSession session,
  WindowService window,
  AppSettings settings, {
  DanmakuInteractionRepository? interactions,
  PlayerScreenshot? screenshot,
  double textScale = 1,
  double width = 800,
  double? playerHeight,
  ThemeData? theme,
  WidgetBuilder? composer,
  WidgetBuilder? overlay,
  bool active = true,
  bool scopedComposer = false,
  NavigatorObserver? navigatorObserver,
  ContentPlaybackTarget? target,
  VoidCallback? nextPart,
  VoidCallback? onBack,
  VoidCallback? onHome,
  PlaybackViewerRepository? viewers,
  bool showNavigationInPlayer = false,
  SettingsRepository? settingsRepository,
  VoidCallback? onToggleComments,
  bool featured = false,
  FeaturedNavigationPlacement? featuredNavigationPlacement,
  ContentLink link = const ContentLink(),
}) => ProviderScope(
  overrides: [
    if (interactions != null)
      danmakuInteractionRepositoryProvider.overrideWithValue(interactions),
    playbackSessionProvider.overrideWithValue(session),
    settingsRepositoryProvider.overrideWithValue(
      settingsRepository ?? _Settings(),
    ),
    playerScreenshotProvider.overrideWithValue(screenshot),
    playbackViewerRepositoryProvider.overrideWithValue(viewers),
  ],
  child: InputTestApp(
    shortcuts: settings.shortcuts,
    theme: theme ?? BiliTheme.light(),
    navigatorObservers: [?navigatorObserver],
    builder: (context, child) => AppNoticeHost(
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: ContentLinkScope(
          link: link,
          child: WorkspaceActivity(
            active: active,
            child: child ?? const SizedBox(),
          ),
        ),
      ),
    ),
    home: CommandTargetScope<Object>(
      scope: CommandScope.page,
      active: active,
      commands: {
        ShortcutAction.refresh: (stroke) async {
          if (stroke.phase != InputPhase.down) return CommandOutcome.noOp;
          await session.retry();
          return CommandOutcome.completed;
        },
      },
      child: _pageScope(
        Scaffold(
          body: Column(
            children: [
              const TextField(key: Key('search-field')),
              Flexible(
                child: SizedBox(
                  width: width,
                  height: playerHeight,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _wrapFeaturedPlayer(
                      featured,
                      PlaybackPanel(
                        detail: target == null ? _detail : null,
                        part: target == null ? _part : null,
                        target: target,
                        settings: settings,
                        onToggleComments: onToggleComments ?? () {},
                        window: window,
                        danmakuComposerBuilder: composer,
                        danmakuOverlayBuilder: overlay,
                      ),
                      navigationPlacement: featuredNavigationPlacement,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        scopedComposer,
        nextPart: nextPart,
        onBack: onBack,
        onHome: onHome,
        showNavigationInPlayer: showNavigationInPlayer,
      ),
    ),
  ),
);

Widget _wrapFeaturedPlayer(
  bool featured,
  Widget player, {
  required FeaturedNavigationPlacement? navigationPlacement,
}) {
  if (!featured) return player;
  var showOverlays = true;
  var showNavigation = true;
  return StatefulBuilder(
    builder: (context, setState) {
      final content = FeaturedPlayerMouseRegion(
        child: FeaturedPagingScope(
          showVideoOverlays: showOverlays,
          onToggleVideoOverlays: () =>
              setState(() => showOverlays = !showOverlays),
          videoOverlay: showOverlays
              ? (opacity) => FeaturedVideoOverlay(
                  detail: _detail,
                  controlsOpacity: opacity,
                  onLogin: () {},
                  onOpenUser: (_) {},
                  onShowDescription: () {},
                  onShowComments: () {},
                )
              : null,
          child: player,
        ),
      );
      return FeaturedNavigationScope(
        navigation: navigationPlacement == null
            ? null
            : (
                placement: navigationPlacement,
                visible: showNavigation,
                onToggle: () =>
                    setState(() => showNavigation = !showNavigation),
              ),
        child: content,
      );
    },
  );
}

Widget _pageScope(
  Widget child,
  bool scoped, {
  VoidCallback? nextPart,
  VoidCallback? onBack,
  VoidCallback? onHome,
  bool showNavigationInPlayer = false,
}) {
  if (onBack != null && onHome != null) {
    child = PlaybackNavigation(
      onBack: onBack,
      onHome: onHome,
      showInPlayer: showNavigationInPlayer,
      child: child,
    );
  }
  if (nextPart != null) {
    child = PlaybackPageCommands(
      previousPart: () {},
      nextPart: nextPart,
      hasNext: true,
      toggleInfo: () {},
      child: child,
    );
  }
  return scoped
      ? ProviderScope(
          overrides: [_composerScopeProvider.overrideWithValue('房间草稿')],
          child: child,
        )
      : child;
}

void _usePhoneDisplay(WidgetTester tester) {
  tester.view.display.size =
      const Size(400, 800) * tester.view.devicePixelRatio;
  addTearDown(tester.view.display.resetSize);
}

Offset _surfacePoint(WidgetTester tester) =>
    tester.getTopLeft(find.byKey(const ValueKey('player-surface-tap-target'))) +
    const Offset(130, 54);

void _resumeApp(WidgetTester tester) {
  if (tester.binding.lifecycleState == AppLifecycleState.paused) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  }
  if (tester.binding.lifecycleState == AppLifecycleState.hidden) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  }
  if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }
}

PlaybackSession _session(
  PlayerEngine engine, {
  ValueNotifier<PlaybackNetwork>? playbackNetwork,
  PlaybackRepository? repository,
  SponsorRepository? sponsorRepository,
  ContentPlaybackRepository? contentRepository,
  Duration Function()? danmakuNow,
  ListeningSleepTimer? sleepTimer,
}) => PlaybackSession(
  playbackNetwork: playbackNetwork,
  sleepTimer: sleepTimer,
  engine: engine,
  repository: repository ?? _FakePlaybackRepository(),
  sponsorRepository: sponsorRepository,
  contentRepository: contentRepository ?? _FakeContentPlaybackRepository(),
  progress: _FakeProgressStore(),
  accountScope: () => 'guest',
  danmakuNow: danmakuNow,
);

final class _SponsorRepository implements SponsorRepository {
  @override
  Future<List<SponsorSegment>> segments(
    VideoId video,
    String cid, {
    required List<String> categories,
    Uri? serverUrl,
    required RequestCancellation cancellation,
  }) async => const [
    SponsorSegment(
      id: 'sponsor',
      category: 'sponsor',
      start: Duration.zero,
      end: Duration(seconds: 20),
      videoDuration: Duration(minutes: 3),
    ),
  ];
}

const _part = VideoPart(
  cid: '123',
  page: 1,
  title: '第一集',
  duration: Duration(minutes: 3),
);
const _detail = VideoDetail(
  summary: VideoSummary(
    id: VideoId('BV1abc123456'),
    title: '测试视频',
    coverUrl: '',
    author: 'UP',
    duration: Duration(minutes: 3),
  ),
  description: '',
  parts: [_part],
);

final class _MiniWindowService extends _FakeWindowService {
  _MiniWindowService({required super.desktop});
  @override
  Future<void> setMiniPlayer(bool enabled) async {
    miniPlayer.value = enabled;
    alwaysOnTop.value = enabled;
  }

  @override
  Future<void> setAlwaysOnTop(bool enabled) async =>
      alwaysOnTop.value = enabled;
}

class _FakeWindowService extends WindowService {
  _FakeWindowService({
    this.desktop = true,
    this.phoneRotation = true,
    this.orientationEvents = const Stream.empty(),
  });
  final bool desktop;
  final bool phoneRotation;
  final Stream<FullScreenOrientation?> orientationEvents;
  bool fullScreen = false;
  final orientations = <FullScreenOrientation?>[];

  @override
  bool get hasDesktopWindow => desktop;

  @override
  bool get supportsPhoneRotationActions => phoneRotation;

  @override
  Stream<FullScreenOrientation?> get deviceOrientations => orientationEvents;

  @override
  Future<void> setFullScreen(
    bool value, {
    FullScreenOrientation? orientation,
  }) async {
    fullScreen = value;
    orientations.add(value ? orientation : null);
  }
}

final class _MobileWindowService extends WindowService {
  _MobileWindowService() : _orientationEvents = const Stream.empty();
  _MobileWindowService.platform() : _orientationEvents = null;
  final Stream<FullScreenOrientation?>? _orientationEvents;

  @override
  Stream<FullScreenOrientation?> get deviceOrientations =>
      _orientationEvents ?? super.deviceOrientations;

  @override
  bool get hasDesktopWindow => false;
}

final class _FocusAtPopObserver extends NavigatorObserver {
  int popCount = 0;
  String? focusAtPop;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popCount++;
    focusAtPop = FocusManager.instance.primaryFocus?.debugLabel;
  }
}

final class _PaintCountingComposition implements VideoCompositionAdapter {
  int paints = 0;

  @override
  Widget buildVideoSurface(BuildContext context, VideoOutput output) =>
      const FlutterVideoCompositionAdapter().buildVideoSurface(context, output);

  @override
  Widget compose(BuildContext context, {required List<Widget> layers}) =>
      const FlutterVideoCompositionAdapter().compose(
        context,
        layers: [
          CustomPaint(painter: _CountPaint(() => paints++)),
          ...layers,
        ],
      );
}

final class _CountPaint extends CustomPainter {
  _CountPaint(this.onPaint);
  final VoidCallback onPaint;
  @override
  void paint(Canvas canvas, Size size) => onPaint();
  @override
  bool shouldRepaint(_CountPaint oldDelegate) => false;
}

final class _RecordingComposition implements VideoCompositionAdapter {
  int compositions = 0;
  final outputs = <VideoOutput>[];

  @override
  Widget buildVideoSurface(BuildContext context, VideoOutput output) {
    outputs.add(output);
    return const FlutterVideoCompositionAdapter().buildVideoSurface(
      context,
      output,
    );
  }

  @override
  Widget compose(BuildContext context, {required List<Widget> layers}) {
    compositions++;
    return const FlutterVideoCompositionAdapter().compose(
      context,
      layers: layers,
    );
  }
}

final class _FakeEngine implements PlayerEngine, VideoOutputSource {
  Color surfaceColor = Colors.black;
  bool interactiveSurface = false;
  int surfaceGestures = 0;
  final _snapshots = StreamController<PlaybackSnapshot>.broadcast(sync: true);
  final _failures = StreamController<PlayerFailure>.broadcast(sync: true);
  PlaybackSnapshot _current = const PlaybackSnapshot(
    phase: PlaybackPhase.idle,
    generation: 0,
  );
  int opens = 0;
  int pauses = 0;
  int seeks = 0;
  int activeSurfaces = 0;
  int maxSurfaces = 0;
  Completer<void>? nextRate;
  Completer<void>? nextVolume;
  Completer<void>? nextSeek;
  Completer<void>? nextPlay;
  Completer<void>? nextOpen;
  final frameReady = ValueNotifier(true);

  @override
  Stream<PlaybackSnapshot> get snapshots => _snapshots.stream;
  @override
  Stream<PlayerFailure> get failures => _failures.stream;
  @override
  PlaybackSnapshot get currentSnapshot => _current;
  @override
  PlayerCapabilities get capabilities =>
      const PlayerCapabilities(externalAudio: true, externalAudioHeaders: true);

  void _emit(PlaybackSnapshot value) {
    _current = value;
    _snapshots.add(value);
  }

  @override
  Future<void> open(ResolvedMediaSource source, OpenOptions options) async {
    opens++;
    final gate = nextOpen;
    nextOpen = null;
    if (gate != null) {
      _emit(PlaybackSnapshot(phase: PlaybackPhase.opening, generation: opens));
      await gate.future;
    }
    _emit(
      PlaybackSnapshot(
        phase: PlaybackPhase.ready,
        generation: opens,
        position: options.startPosition,
        duration: const Duration(minutes: 3),
        rate: options.rate,
        volume: options.volume,
      ),
    );
  }

  @override
  Future<void> play() async {
    final gate = nextPlay;
    nextPlay = null;
    if (gate != null) await gate.future;
    _emit(
      _current.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
    );
  }

  @override
  Future<void> pause() async {
    pauses++;
    _emit(
      _current.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
    );
  }

  @override
  Future<void> seek(Duration target) async {
    seeks++;
    final gate = nextSeek;
    nextSeek = null;
    if (gate != null) await gate.future;
    _emit(_current.copyWith(position: target));
  }

  @override
  Future<void> setRate(double rate) async {
    final gate = nextRate;
    nextRate = null;
    if (gate != null) await gate.future;
    _emit(_current.copyWith(rate: rate));
  }

  @override
  Future<void> setVolume(double volume) async {
    final gate = nextVolume;
    nextVolume = null;
    if (gate != null) await gate.future;
    _emit(_current.copyWith(volume: volume));
  }

  @override
  Future<void> stop() async =>
      _emit(_current.copyWith(phase: PlaybackPhase.idle));
  @override
  Future<void> dispose() async {
    await _snapshots.close();
    await _failures.close();
    frameReady.dispose();
  }

  @override
  late final VideoOutput videoOutput = FakeVideoOutput(
    () => _FakeSurface(this),
    export: () async => Uint8List.fromList([255, 216, 255]),
    frameReady: frameReady,
  );
}

final class _FakeSurface extends StatefulWidget {
  const _FakeSurface(this.engine);
  final _FakeEngine engine;

  @override
  State<_FakeSurface> createState() => _FakeSurfaceState();
}

final class _FakeSurfaceState extends State<_FakeSurface> {
  @override
  void initState() {
    super.initState();
    widget.engine.activeSurfaces++;
    if (widget.engine.activeSurfaces > widget.engine.maxSurfaces) {
      widget.engine.maxSurfaces = widget.engine.activeSurfaces;
    }
  }

  @override
  void dispose() {
    widget.engine.activeSurfaces--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.engine.interactiveSurface
      // Match the pinned media-kit Video's low-slop scale recognizer, even
      // though its panEnabled is false and the app uses NoVideoControls.
      ? MediaQuery(
          data: MediaQuery.of(context).copyWith(
            gestureSettings: const DeviceGestureSettings(touchSlop: 4),
          ),
          child: InteractiveViewer(
            panEnabled: false,
            minScale: .75,
            maxScale: 2,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            onInteractionStart: (_) => widget.engine.surfaceGestures++,
            child: const ColoredBox(color: Colors.black),
          ),
        )
      : ColoredBox(color: widget.engine.surfaceColor);
}

final class _FakePlaybackRepository implements PlaybackRepository {
  _FakePlaybackRepository([this.gate]);

  List<TimedComment> danmaku = const [];
  final Completer<void>? gate;
  Completer<void>? nextResolve;

  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async {
    final waitForRelease = nextResolve ?? gate;
    nextResolve = null;
    if (waitForRelease != null) await waitForRelease.future;
    return PlaybackMedia(
      video: PlaybackTrack(
        urls: [Uri.parse('https://example.test/video')],
        codec: 'avc1',
        bandwidth: 1000,
      ),
      audio: PlaybackTrack(
        urls: [Uri.parse('https://example.test/audio')],
        codec: 'mp4a',
        bandwidth: 128,
      ),
      quality: 80,
      qualities: const [64, 80],
      duration: const Duration(minutes: 3),
      headers: const {},
    );
  }

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async => danmaku;

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => [];

  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) async => [];
}

final class _MenuRepository extends Fake
    implements PlaybackRepository, VoicePlaybackRepository {
  _MenuRepository({this.withAudioTracks = false});
  final bool withAudioTracks;
  static const voice = PlaybackVoice(
    languageCode: 'en',
    label: 'English',
    productionType: 2,
    subtitleLanguage: 'ai-en',
  );
  PlaybackMedia _media(int quality, PlaybackVoice selected) {
    final audio = PlaybackTrack(
      urls: [Uri.https('example.test', '/audio/${selected.languageCode}')],
      codec: 'mp4a',
      bandwidth: 128,
    );
    return PlaybackMedia(
      video: PlaybackTrack(
        urls: [Uri.https('example.test', '/video/${selected.languageCode}')],
        codec: 'avc1',
        bandwidth: 1000,
      ),
      audio: audio,
      audioTracks: withAudioTracks
          ? [
              PlaybackAudioTrack(
                quality: AudioQualityPreference.aac192,
                track: audio,
              ),
              PlaybackAudioTrack(
                quality: AudioQualityPreference.lossless,
                track: PlaybackTrack(
                  urls: [
                    Uri.https('example.test', '/flac/${selected.languageCode}'),
                  ],
                  codec: 'fLaC',
                  bandwidth: 900000,
                ),
              ),
            ]
          : const [],
      quality: quality,
      qualities: const [64, 80],
      duration: const Duration(minutes: 3),
      headers: const {},
      voices: const [voice],
      voice: selected,
    );
  }

  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => _media(quality, const PlaybackVoice.original());
  @override
  Future<PlaybackMedia> resolveVoice(
    VideoId video,
    String cid, {
    required PlaybackVoice voice,
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
  }) async => _media(quality, voice);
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
  }) async => [
    SubtitleTrack(
      '中文',
      Uri.https('example.test', '/zh'),
      languageCode: 'ai-zh',
      type: 1,
      aiType: 0,
    ),
    SubtitleTrack(
      'English',
      Uri.https('example.test', '/en'),
      languageCode: 'ai-en',
      type: 1,
      aiType: 1,
    ),
  ];
  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) async => [const SubtitleCue(Duration.zero, Duration(minutes: 3), '字幕回归')];
}

final class _FakeProgressStore implements PlaybackProgressStore {
  @override
  Future<Duration> read(String scope, VideoId video, String cid) async =>
      Duration.zero;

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

final class _DelayedWindow extends WindowService {
  _DelayedWindow({
    this.desktop = true,
    this.onEnter,
    this.keepPortrait = false,
    this.exitGate,
  });
  final bool desktop;
  final VoidCallback? onEnter;
  final bool keepPortrait;
  final Completer<void>? exitGate;
  final gate = Completer<void>();
  int exitCalls = 0;
  bool fullScreen = false;
  final orientations = <FullScreenOrientation?>[];
  @override
  bool get hasDesktopWindow => desktop;
  @override
  Stream<FullScreenOrientation?> get deviceOrientations => const Stream.empty();
  @override
  bool get keepsBrowsePortrait => keepPortrait;
  @override
  Future<void> setFullScreen(
    bool value, {
    FullScreenOrientation? orientation,
  }) async {
    if (value) {
      onEnter?.call();
      await gate.future;
    } else {
      exitCalls++;
      await exitGate?.future;
    }
    fullScreen = value;
    orientations.add(value ? orientation : null);
  }
}

final class _FakeContentPlaybackRepository
    implements ContentPlaybackRepository {
  @override
  Future<PlaybackMedia> resolve(
    ContentPlaybackTarget target, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) => _FakePlaybackRepository().resolve(
    _detail.summary.id,
    _part.cid,
    quality: quality,
    preferredCodec: preferredCodec,
    cancellation: cancellation,
  );
}

final class _LiveMenuRepository
    implements ContentPlaybackRepository, LiveStreamPlaybackRepository {
  LiveStreamPreference preference = LiveStreamPreference.automatic;
  static const av1 = LiveStreamPreference(
    protocol: 'http_hls',
    format: 'ts',
    codec: 'av1',
  );
  static const avc = LiveStreamPreference(
    protocol: 'http_hls',
    format: 'fmp4',
    codec: 'avc',
  );
  static const hevc = LiveStreamPreference(
    protocol: 'http_hls',
    format: 'fmp4',
    codec: 'hevc',
  );
  static List<Uri> _lines(LiveStreamPreference stream) => List.generate(
    3,
    (line) => Uri.https('${stream.codec}-$line.example', '/live.m3u8'),
  );
  @override
  Future<PlaybackMedia> resolveLive(
    LivePlaybackTarget target, {
    required int quality,
    required LiveStreamPreference preference,
    required RequestCancellation cancellation,
  }) {
    this.preference = preference;
    return resolve(target, quality: quality, cancellation: cancellation);
  }

  @override
  Future<PlaybackMedia> resolve(
    ContentPlaybackTarget target, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => PlaybackMedia(
    liveStream: preference.isAutomatic ? av1 : preference,
    liveStreams: [
      for (final key in [av1, avc, hevc])
        LivePlaybackStream(
          preference: key,
          urls: _lines(key),
          quality: quality == 0 ? 400 : quality,
          qualities: const [10000, 400, 250],
        ),
    ],
    video: PlaybackTrack(
      urls: _lines(preference.isAutomatic ? av1 : preference),
      codec: preference.isAutomatic ? av1.codec : preference.codec,
      bandwidth: 0,
    ),
    audio: null,
    quality: quality == 0 ? 400 : quality,
    qualities: const [10000, 400, 250],
    qualityLabels: const {10000: '1080P 原画', 400: '1080P 蓝光', 250: '720P 超清'},
    duration: Duration.zero,
    headers: const {},
    kind: PlaybackMediaKind.liveHls,
  );
}

final class _Settings implements SettingsRepository {
  AppSettings value = const AppSettings.defaults();
  bool failWrites = false;
  @override
  Future<AppSettings> load() async => value;
  @override
  Future<void> save(AppSettings settings) async {
    if (failWrites) throw StateError('fixture save failed');
    value = settings;
  }
}

class _ViewerRepository implements PlaybackViewerRepository {
  final reads = <String>[];
  @override
  Future<String?> onlineViewers(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async {
    reads.add(cid);
    return '92';
  }
}

Future<void> _pinchPicture(WidgetTester tester) async {
  final surface = tester.getRect(
    find.byKey(const ValueKey('player-surface-tap-target')),
  );
  final a = await tester.startGesture(
    surface.topLeft + Offset(surface.width * .4, surface.height * .4),
    pointer: 1,
  );
  final b = await tester.startGesture(
    surface.topLeft + Offset(surface.width * .6, surface.height * .4),
    pointer: 2,
  );
  await a.moveBy(Offset(-surface.width * .05, 0));
  await b.moveBy(Offset(surface.width * .05, 0));
  await tester.pump();
  await a.up();
  await b.up();
  await _pumpFrames(tester);
}
