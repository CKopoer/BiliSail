import 'dart:async';

import 'package:bili_danmaku/bili_danmaku.dart' show DanmakuOverlay;
import 'package:bili_player/bili_player.dart'
    show PlaybackPhase, PlaybackPresentationControl, VideoSurface;
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/app/workspace_root_page.dart';
import 'package:bilisail/core/platform/window_service.dart'
    show FullScreenOrientation;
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
import 'package:bilisail/features/playback/application/danmaku_interaction_controller.dart';
import 'package:bilisail/features/playback/application/featured_prepared_engine.dart';
import 'package:bilisail/features/playback/application/playback_manager.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/danmaku_interaction.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart'
    show TimedComment;
import 'package:bilisail/features/playback/presentation/mini_player.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/playback/presentation/playback_timeline_bar.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:bilisail/features/video/application/featured_video_preparation.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_actions_controller.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/features/video/presentation/featured_video_overlay.dart';
import 'package:bilisail/features/video/presentation/featured_video_screen.dart';
import 'package:bilisail/features/video/presentation/video_actions_bar.dart';
import 'package:bilisail/features/video/presentation/video_danmaku_composer.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bilisail/shared/ui/comments_panel.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/featured_navigation_scope.dart';
import 'package:bilisail/shared/ui/featured_paging_scope.dart';
import 'package:bilisail/shared/ui/measured_list_view.dart';
import 'package:bilisail/shared/ui/playback_navigation.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:bilisail/shared/ui/player_picture.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/input_test_app.dart';
import '../../support/material_tooltip_finder.dart';
import '../../support/memory_settings_repository.dart';
import '../../support/system_media_playback_fixture.dart';
import '../../support/text_selection.dart';
import '../../support/video_card_fake_engine.dart';
import '../../support/window_service_fake.dart';
import 'video_actions_bar_test.dart'
    show FakeActions, FakeAuth, FakeVideoFeedback;

void main() {
  for (final mode in PlayerControlsMode.values) {
    final dynamicMode = mode == PlayerControlsMode.dynamic;
    testWidgets(
      'featured overlays follow ${mode.name} controls without intercepting hidden taps',
      (tester) async {
        final engine = _PlaybackEngine();
        final preferences = MemorySettingsRepository()
          ..value = AppSettings.defaults(
            playerControlsMode: mode,
            featuredOverlayMode: FeaturedOverlayMode.followControls,
          );
        await _pumpPlayer(
          tester,
          _Videos(),
          engine,
          _FeaturedWindow(tester),
          seeded: !dynamicMode,
          preferences: preferences,
        );
        final overlay = find.byType(FeaturedVideoOverlay);
        final element = tester.element(overlay);
        final title = find.descendant(of: overlay, matching: find.text('片段 1'));
        final more = find.descendant(
          of: overlay,
          matching: findMaterialTooltip('更多'),
        );
        final controls = find.byKey(const ValueKey('player-controls'));
        final fade = find
            .ancestor(of: overlay, matching: find.byType(FadeTransition))
            .first;
        void check(bool visible) {
          final expected = visible ? findsOneWidget : findsNothing;
          expect(controls.hitTestable(), expected);
          expect(title.hitTestable(), expected);
          expect(more.hitTestable(), expected);
          expect(
            tester.widget<FadeTransition>(fade).opacity.value,
            visible ? 1 : 0,
          );
          expect(tester.element(overlay), same(element));
        }

        check(dynamicMode);
        const center = Offset(450, 300);
        if (dynamicMode) {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(-10, -10));
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpAndSettle();
          check(false);
          await mouse.moveTo(center);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          final opacity = tester.widget<FadeTransition>(fade).opacity.value;
          expect(opacity, inExclusiveRange(0, 1));
          expect(
            opacity,
            tester.widget<FeaturedVideoOverlay>(overlay).controlsOpacity.value,
          );
          await tester.pumpAndSettle();
          check(true);
          await mouse.moveTo(tester.getCenter(more));
          await tester.pump(const Duration(seconds: 3));
          check(true);
          await tester.tap(more);
          await tester.pumpAndSettle();
          await tester.pump(const Duration(seconds: 3));
          expect(find.text('重新加载'), findsOneWidget);
          expect(tester.widget<FadeTransition>(fade).opacity.value, 1);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          await mouse.moveTo(const Offset(-10, -10));
          await tester.pumpAndSettle();
          check(false);
          await mouse.removePointer();
        } else {
          await tester.tapAt(center);
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          check(true);
          final point = tester.getCenter(more);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          check(false);
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          check(true);
          expect(find.text('重新加载'), findsNothing);
        }
        expect(engine.opens, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(
        dynamicMode ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }

  for (final seeded in [false, true]) {
    testWidgets(
      '${seeded ? 'Story' : 'featured'} keeps the page still while editing inline danmaku',
      (tester) async {
        await _pumpPlayer(
          tester,
          _Videos(withPanelContent: true),
          _PlaybackEngine(),
          _FeaturedWindow(tester),
          seeded: seeded,
          withComposer: true,
        );
        await tester.tapAt(const Offset(450, 300));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        final field = find.descendant(
          of: find.byType(VideoDanmakuComposer),
          matching: find.byType(TextField),
        );
        final pages = tester
            .widget<PageView>(find.byType(PageView))
            .controller!;
        // A final page check would miss a small scroll that snaps back.
        final offsets = <double>[];
        pages.addListener(() => offsets.add(pages.offset));
        await tester.tap(
          field.hitTestable(),
          kind: defaultTargetPlatform == TargetPlatform.windows
              ? PointerDeviceKind.mouse
              : PointerDeviceKind.touch,
        );
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(tester.testTextInput.isVisible, isTrue);
        expect(offsets, isEmpty);

        tester.testTextInput.enterText('弹幕' * 40);
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        final editor = tester.state<EditableTextState>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        expect(editor.renderEditable.offset.pixels, greaterThan(0));
        expect(offsets, isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      '${seeded ? 'Story' : 'featured'} starts hidden and keeps the eye override across clips',
      (tester) async {
        final window = _FeaturedWindow(tester);
        final engine = _PlaybackEngine();
        final preferences = MemorySettingsRepository()
          ..value = const AppSettings.defaults(
            featuredOverlayMode: FeaturedOverlayMode.hidden,
          );
        final session = await _pumpPlayer(
          tester,
          _Videos(),
          engine,
          window,
          seeded: seeded,
          preferences: preferences,
        );
        final overlay = find.byType(FeaturedVideoOverlay);
        expect(overlay, findsNothing);
        await tester.tapAt(const Offset(450, 300));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(overlay, findsNothing);
        await tester.tap(findMaterialTooltip('显示视频信息和互动按钮'));
        await tester.pumpAndSettle();
        expect(find.text('片段 1').hitTestable(), findsOneWidget);
        final controller = ProviderScope.containerOf(tester.element(overlay))
            .read(settingsControllerProvider.notifier);
        await controller.setFeaturedOverlayBackgroundOpacity(25);
        await tester.pumpAndSettle();
        expect(overlay, findsOneWidget);
        expect(
          preferences.value.featuredOverlayMode,
          FeaturedOverlayMode.hidden,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(session.part?.cid, '2');
        expect(find.text('片段 2').hitTestable(), findsOneWidget);

        final opens = engine.opens;
        await controller.setFeaturedOverlayMode(FeaturedOverlayMode.shown);
        await tester.pumpAndSettle();
        await controller.setFeaturedOverlayMode(FeaturedOverlayMode.hidden);
        await tester.pumpAndSettle();
        expect(overlay, findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(overlay, findsNothing);
        expect(window.changes, ['fullscreen', 'restore']);
        expect(engine.opens, opens);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'featured danmaku follows the selected clip without stealing vertical drags (seeded: $seeded)',
      (tester) async {
        final danmaku = _FeaturedDanmaku();
        final window = _FeaturedWindow(tester);
        final settings = ValueNotifier(
          const AppSettings.defaults().copyWith(
            danmakuInteractionEnabled: true,
            danmakuTopMargin: 180,
          ),
        );
        addTearDown(settings.dispose);
        final session = await _pumpPlayer(
          tester,
          _Videos(),
          _PlaybackEngine(),
          window,
          seeded: seeded,
          settings: settings,
          danmaku: danmaku,
        );
        final desktop = defaultTargetPlatform == TargetPlatform.windows;
        if (!desktop) {
          tester.view.physicalSize = const Size(390, 800);
          await tester.pumpAndSettle();
        }
        const menu = ValueKey('player-danmaku-menu');
        Offset point(String cid) {
          final rect = tester.getRect(find.byType(DanmakuOverlay));
          final local = Offset(rect.width / 2, 186);
          expect(session.part?.cid, cid);
          expect(session.danmaku.hitTest(local)?.text, '弹幕 $cid');
          return rect.topLeft + local;
        }

        Future<void> select(String cid) async {
          if (desktop && cid == '2') {
            await tester.tapAt(
              point(cid),
              kind: PointerDeviceKind.mouse,
              buttons: kSecondaryMouseButton,
            );
          } else {
            await tester.tapAt(point(cid));
          }
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pumpAndSettle();
          expect(find.byKey(menu), findsOneWidget);
          expect(find.text('弹幕 $cid'), findsOneWidget);
          expect(find.text('复制'), findsOneWidget);
          expect(find.text('举报'), findsOneWidget);
          final target = (cid: cid, dmid: '100$cid', own: false);
          expect(danmaku.reads.last, target);
          await tester.tap(
            find.descendant(of: find.byKey(menu), matching: find.text('6')),
          );
          await tester.pumpAndSettle();
          expect(danmaku.likesSent.last, target);
          expect(session.engine.currentSnapshot.desiredPlaying, isTrue);
          await tester.tapAt(const Offset(8, 8));
          await tester.pumpAndSettle();
          expect(find.byKey(menu), findsNothing);
        }

        await select('1');
        await tester.timedDragFrom(
          point('1'),
          const Offset(0, -160),
          const Duration(milliseconds: 240),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(menu), findsNothing);
        expect(danmaku.reads, hasLength(1));
        if (seeded && desktop) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
          await tester.pumpAndSettle();
          expect(window.isFullScreen, isTrue);
        }
        await select('2');
        expect(danmaku.reads, hasLength(2));
        expect(danmaku.likesSent, danmaku.reads);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.android,
      }),
    );
  }

  for (final mode in ['inline', 'fullscreen', 'mini']) {
    testWidgets(
      'featured $mode pages while inactive, keeps its host and advances once',
      (tester) async {
        final videos = _Videos();
        final engine = _PlaybackEngine();
        final window = _FeaturedWindow(tester);
        final session = await _pumpPlayer(
          tester,
          videos,
          engine,
          window,
          seeded: mode == 'mini',
        );
        if (mode != 'inline') {
          await tester.sendKeyEvent(
            mode == 'mini' ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.keyF,
          );
          await tester.pumpAndSettle();
        }
        void check(int cid) {
          expect(session.part?.cid, '$cid');
          expect(window.isFullScreen, mode == 'fullscreen');
          expect(window.miniPlayer.value, mode == 'mini');
          expect(
            find.byType(MiniPlayer),
            mode == 'mini' ? findsOneWidget : findsNothing,
          );
          expect(
            tester
                .widget<DanmakuOverlay>(find.byType(DanmakuOverlay))
                .controller,
            same(session.danmaku),
          );
          expect(
            find.byKey(const ValueKey('fake-card-video-surface')),
            findsOneWidget,
          );
          expect(window.changes, mode == 'inline' ? isEmpty : [mode]);
        }

        check(1);
        final initialVolume = engine.snapshot.volume;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        check(2);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        check(1);
        void wheel(double dy) => tester.binding.handlePointerEvent(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: const Offset(450, 300),
            scrollDelta: Offset(0, dy),
          ),
        );
        wheel(40);
        wheel(60);
        await tester.pumpAndSettle();
        check(2);
        expect(engine.snapshot.volume, initialVolume);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump(const Duration(milliseconds: 200));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        check(2);
        wheel(-50);
        await tester.pumpAndSettle();
        check(1);
        final before = engine.opens;
        engine.complete();
        engine.complete();
        await tester.pumpAndSettle();
        check(2);
        expect(engine.opens, before + 1);
        expect(engine.snapshot.phase, PlaybackPhase.playing);
        expect(engine.snapshot.position, Duration.zero);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        if (mode != 'inline') {
          await tester.sendKeyEvent(
            mode == 'mini'
                ? LogicalKeyboardKey.keyS
                : LogicalKeyboardKey.escape,
          );
          await tester.pumpAndSettle();
          expect(window.changes, [mode, 'restore']);
        }
        expect(
          tester.widget<PageView>(find.byType(PageView)).controller!.page,
          1,
        );
        expect(session.part?.cid, '2');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(session.part?.cid, '3');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  for (final seeded in [false, true]) {
    testWidgets(
      '${seeded ? 'Story' : 'featured'} restores a pinched picture above the action bar',
      (tester) async {
        final session = await _pumpPlayer(
          tester,
          _Videos(),
          _PlaybackEngine(),
          _FeaturedWindow(tester),
          seeded: seeded,
        );
        // The horizontal action bar overlaps the restore button in a short view.
        tester.view.physicalSize = Size(seeded ? 390 : 520, 320);
        await tester.pumpAndSettle();
        final surface = find.byKey(const ValueKey('player-surface-tap-target'));
        final center = tester.getCenter(surface);
        final left = await tester.startGesture(center - const Offset(40, 0));
        final right = await tester.startGesture(center + const Offset(40, 0));
        await left.moveBy(const Offset(-20, 0));
        await right.moveBy(const Offset(20, 0));
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        final picture = tester
            .widget<PlayerPicture>(find.byType(PlayerPicture))
            .controller;
        expect(picture.value.scale, greaterThan(1));

        await tester.tap(surface);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        final restore = find.byKey(const ValueKey('player-restore-picture'));
        final actions = tester.getRect(find.byType(FeaturedVideoActions));
        expect(actions.contains(tester.getCenter(restore)), isTrue);
        final controls = find.byKey(const ValueKey('player-controls'));
        expect(
          tester.getBottomLeft(restore).dy,
          lessThan(tester.getTopLeft(controls).dy),
        );
        expect(restore.hitTestable(), findsOneWidget);
        await tester.tap(restore);
        await tester.pumpAndSettle();
        expect(picture.value, PlayerPictureController.identity);
        expect(restore, findsNothing);
        expect(session.part?.cid, '1');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'fullscreen ${seeded ? 'Story' : 'featured'} keeps actions and panels on the selected clip',
      (tester) async {
        final videos = _Videos(withPanelContent: true);
        final engine = _PlaybackEngine();
        final window = _FeaturedWindow(tester);
        final opened = <(VideoId, String?)>[];
        final session = await _pumpPlayer(
          tester,
          videos,
          engine,
          window,
          seeded: seeded,
          onOpenDetails: (id, cid, _) => opened.add((id, cid)),
        );
        final panel = find.byKey(const ValueKey('featured-info-panel'));
        final comments = find.descendant(
          of: find.byType(FeaturedVideoActions),
          matching: findMaterialTooltip('评论'),
        );
        final picture = find.byKey(const ValueKey('fake-card-video-surface'));
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        // Also cover entering fullscreen with an already open sidebar.
        if (seeded) {
          await tester.tap(comments);
          await tester.pumpAndSettle();
        }
        await press(LogicalKeyboardKey.keyF);
        expect(find.text('片段 1').hitTestable(), findsOneWidget);
        expect(comments.hitTestable(), findsOneWidget);
        if (!seeded) {
          await tester.tap(comments);
          await tester.pumpAndSettle();
        }
        final sidebar = tester.getRect(panel);
        expect(tester.getRect(picture).right, lessThanOrEqualTo(sidebar.left));
        expect(find.byType(CommentsPanel, skipOffstage: false), findsOneWidget);
        tester.binding.handlePointerEvent(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: sidebar.center,
            scrollDelta: const Offset(0, 130),
          ),
        );
        await tester.pumpAndSettle();
        expect(session.part?.cid, '1');
        await press(LogicalKeyboardKey.arrowDown);
        expect(session.part?.cid, '2');
        expect(find.text('片段 2').hitTestable(), findsOneWidget);
        expect(tester.getRect(panel), sidebar);
        expect(
          tester.widget<CommentsPanel>(find.byType(CommentsPanel)).target.oid,
          '2',
        );

        await tester.tap(find.text('片段 2'));
        await tester.pumpAndSettle();
        expect(find.byType(CommentsPanel), findsNothing);
        expect(find.text('标签 ${videos.items[1].id.value}'), findsOneWidget);
        engine.complete();
        await tester.pumpAndSettle();
        expect(tester.getRect(panel), sidebar);
        expect(find.text('标签 ${videos.items[2].id.value}'), findsOneWidget);
        expect(picture, findsOneWidget);
        await press(LogicalKeyboardKey.escape);
        expect(panel, findsNothing);
        expect(window.changes, ['fullscreen']);
        await tester.tapAt(const Offset(450, 300));
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        await tester.tap(findMaterialTooltip('进入视频详情'));
        await tester.pumpAndSettle();
        expect(opened, [(videos.items[2].id, '3')]);
        expect(window.changes, ['fullscreen', 'restore']);
        expect(find.text('片段 3').hitTestable(), findsOneWidget);
        expect(comments.hitTestable(), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  for (final (key, title, switchKey) in [
    (LogicalKeyboardKey.keyX, '视频信息', LogicalKeyboardKey.keyC),
    (LogicalKeyboardKey.keyC, '评论', LogicalKeyboardKey.keyW),
  ]) {
    testWidgets(
      'featured panel shortcut toggles $title without leaving fullscreen',
      (tester) async {
        final window = _FeaturedWindow(tester);
        final settings = ValueNotifier(
          const AppSettings.defaults().copyWith(
            shortcuts: const ShortcutSettings.defaults()
                .withKeys(ShortcutAction.nextPart, ['M'])
                .withKeys(ShortcutAction.toggleVideoDescription, ['X']),
          ),
        );
        addTearDown(settings.dispose);
        final session = await _pumpPlayer(
          tester,
          _Videos(withPanelContent: true),
          _PlaybackEngine(),
          window,
          settings: settings,
        );
        final panel = find.byKey(const ValueKey('featured-info-panel'));
        final heading = find.descendant(of: panel, matching: find.text(title));
        Future<void> press(LogicalKeyboardKey key) async {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }

        await press(LogicalKeyboardKey.keyF);
        expect(panel, findsNothing);
        await press(key);
        expect(window.changes, ['fullscreen']);
        expect(heading, findsOneWidget);
        await press(key);
        expect(panel, findsNothing);
        await press(key);
        await press(switchKey);
        expect(heading, findsNothing);
        expect(panel, findsOneWidget);
        await press(LogicalKeyboardKey.escape);
        expect(panel, findsNothing);
        expect(window.changes, ['fullscreen']);
        await press(LogicalKeyboardKey.escape);
        expect(window.changes, ['fullscreen', 'restore']);
        await press(key);
        expect(heading, findsOneWidget);
        await press(key);
        expect(panel, findsNothing);
        expect(session.part?.cid, '1');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'narrow fullscreen closes the featured bottom panel before exiting',
    (tester) async {
      final window = _FeaturedWindow(tester);
      final session = await _pumpPlayer(
        tester,
        _Videos(withPanelContent: true),
        _PlaybackEngine(),
        window,
      );
      tester.view.physicalSize = const Size(520, 800);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      await tester.tap(find.text('片段 1'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('featured-info-panel'));
      expect(tester.getRect(panel).width, 520);
      expect(tester.getRect(panel).top, greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(window.changes, ['fullscreen']);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(window.changes, ['fullscreen', 'restore']);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final mode in ['inline', 'fullscreen', 'mini']) {
    testWidgets(
      '$mode cancels a revoked advance during animation and honors reduced motion',
      (tester) async {
        final engine = _PlaybackEngine();
        final window = _FeaturedWindow(tester);
        final settings = ValueNotifier(
          const AppSettings.defaults().copyWith(featuredAutoAdvance: true),
        );
        addTearDown(settings.dispose);
        final session = await _pumpPlayer(
          tester,
          _Videos(),
          engine,
          window,
          settings: settings,
        );
        if (mode != 'inline') {
          await tester.sendKeyEvent(
            mode == 'mini' ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.keyF,
          );
          await tester.pumpAndSettle();
        }
        final picture = find.byKey(const ValueKey('fake-card-video-surface'));
        final initial = tester.getRect(picture);
        engine.complete();
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(tester.getRect(picture).top, lessThan(initial.top));
        expect(session.part?.cid, '1');
        settings.value = settings.value.copyWith(featuredAutoAdvance: false);
        await tester.pumpAndSettle();
        expect(session.part?.cid, '1');
        expect(tester.getRect(picture), initial);
        expect(window.changes, mode == 'inline' ? isEmpty : [mode]);
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(reduceMotion: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        for (var i = 0; i < 5; i++) {
          await tester.pump();
        }
        expect(session.part?.cid, '2');
        expect(tester.getRect(picture), initial);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      '$mode slides two prepared pictures before handing off the active surface',
      (tester) async {
        final engine = _PlaybackEngine();
        final window = _FeaturedWindow(tester);
        final manager = PlaybackManager(
          createSession: (_) => throw UnimplementedError(),
        );
        final session = await _pumpPlayer(
          tester,
          _Videos(),
          engine,
          window,
          seeded: mode == 'mini',
          manager: manager,
        );
        engine.publish(
          engine.snapshot.copyWith(
            position: const Duration(seconds: 7),
            duration: const Duration(seconds: 35),
            buffered: const Duration(seconds: 15),
          ),
        );
        await tester.pumpAndSettle();
        final prepared = session.featuredStandby?.preview((
          'guest',
          session.sessionEpoch(),
          const VideoId('BV1234567892'),
          '2',
        ), owner: session);
        expect(prepared, isNotNull);
        if (mode != 'inline') {
          await tester.sendKeyEvent(
            mode == 'mini' ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.keyF,
          );
          await tester.pumpAndSettle();
        }
        final active = find.byWidgetPredicate(
          (widget) =>
              widget is VideoSurface &&
              identical(widget.engine, session.engine),
          skipOffstage: false,
        );
        expect(active, findsOneWidget);
        final frame = tester.getRect(active);
        Future<State> checkMotion(int direction, String cid) async {
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 72));
          final next = session.featuredPreview(VideoId('BV123456789$cid'), cid);
          expect(next, isNotNull);
          expect(next?.currentSnapshot.volume, 0);
          expect(next?.currentSnapshot.desiredPlaying, isTrue);
          final incoming = find.byWidgetPredicate(
            (w) => w is VideoSurface && identical(w.engine, next),
            skipOffstage: false,
          );
          expect(incoming, findsOneWidget);
          final sourceRect = tester.getRect(active);
          final targetRect = tester.getRect(incoming);
          expect(sourceRect.size, frame.size);
          expect(targetRect.size, frame.size);
          expect(
            (frame.top - sourceRect.top) * direction,
            inExclusiveRange(0, frame.height),
          );
          expect(
            targetRect.top - sourceRect.top,
            closeTo(direction * frame.height, .001),
          );
          return tester.state(incoming);
        }

        tester.binding.handlePointerEvent(
          const PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: Offset(450, 300),
            scrollDelta: Offset(0, 100),
          ),
        );
        final forward = await checkMotion(1, '2');
        expect(window.changes, mode == 'inline' ? isEmpty : [mode]);
        expect(session.engine, same(engine));
        expect(session.part?.cid, '1');
        final pause = engine.pauseBarrier = Completer<void>();
        addTearDown(() {
          if (!pause.isCompleted) pause.complete();
        });
        final incoming = prepared as _PlaybackEngine;
        incoming.publish(
          incoming.snapshot.copyWith(
            position: const Duration(milliseconds: 333),
            buffered: const Duration(seconds: 8),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump(const Duration(milliseconds: 180));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(session.isResolving, isTrue);
        expect(session.engine, same(engine));
        final landing = find.byWidgetPredicate(
          (widget) =>
              widget is VideoSurface && identical(widget.engine, prepared),
          skipOffstage: false,
        );
        expect(tester.state(landing), same(forward));
        expect(tester.getRect(landing), frame);
        if (mode == 'fullscreen') {
          expect(find.text('片段 2').hitTestable(), findsOneWidget);
        }
        // Hold the outgoing engine past the loading grace period. The incoming
        // picture, progress, and buffer move together before it owns playback.
        await tester.pump(const Duration(milliseconds: 350));
        expect(session.snapshots.value.position, const Duration(seconds: 7));
        expect(
          incoming.seeks,
          0,
          reason: 'Landing must not rewind the muted preview',
        );
        expect(find.text('正在准备音视频…'), findsNothing);
        if (mode == 'mini') {
          await tester.tapAt(frame.center);
          await tester.pump();
          final slider = tester.widget<Slider>(find.byType(Slider));
          expect(slider.max, 20000);
          expect(slider.value, 333);
        } else {
          final bar = tester.widget<PlaybackTimelineBar>(
            find.byType(PlaybackTimelineBar),
          );
          expect(bar.position, const Duration(milliseconds: 333));
          expect(bar.duration, const Duration(seconds: 20));
          expect(bar.buffered, const Duration(seconds: 8));
          expect(find.text('00:07 / 00:35'), findsNothing);
          expect(find.text('00:00 / 00:20'), findsOneWidget);
          double? fraction(String key) => tester
              .widget<LinearProgressIndicator>(
                find.byKey(ValueKey('player-collapsed-$key')),
              )
              .value;
          expect(fraction('progress'), closeTo(333 / 20000, .0001));
          expect(fraction('buffer'), .4);
          incoming.advance(const Duration(seconds: 2));
          await tester.pump();
          expect(fraction('progress'), .1);
          incoming.publish(
            incoming.snapshot.copyWith(
              isBuffering: true,
              phase: PlaybackPhase.buffering,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(find.text('播放缓冲中…'), findsOneWidget);
          incoming.publish(
            incoming.snapshot.copyWith(
              isBuffering: false,
              phase: PlaybackPhase.playing,
            ),
          );
        }
        pause.complete();
        engine.pauseBarrier = null;
        await tester.pumpAndSettle();
        expect(session.engine, same(prepared));
        expect(incoming.seeks, 0);
        expect(incoming.opens, 1);
        expect(find.text('播放缓冲中…'), findsNothing);
        expect(session.part?.cid, '2');
        expect(active, findsOneWidget);
        expect(tester.state(active), same(forward));
        expect(engine.snapshot.desiredPlaying, isFalse);
        expect(tester.getRect(active), frame);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        final reverse = await checkMotion(-1, '1');
        expect(session.engine, same(prepared));
        await tester.pumpAndSettle();
        expect(session.engine, same(engine));
        expect(session.part?.cid, '1');
        expect(tester.state(active), same(reverse));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(session.part?.cid, '2');
        await _drainEngines(tester);
        (session.engine as _PlaybackEngine).complete();
        final automatic = await checkMotion(1, '3');
        expect(session.part?.cid, '2');
        await tester.pumpAndSettle();
        expect(session.part?.cid, '3');
        expect(active, findsOneWidget);
        expect(tester.state(active), same(automatic));
        expect(tester.getRect(active), frame);
        if (mode == 'fullscreen') {
          final overlay = tester.widget<FeaturedVideoOverlay>(
            find.byType(FeaturedVideoOverlay),
          );
          final feedback = overlay.feedback;
          expect(feedback?.item.id, session.detail?.summary.id);
          feedback?.onRejected();
          await _drainEngines(tester);
          await tester.pumpAndSettle();
          expect(session.part?.cid, '4');
          expect(session.isResolving, isFalse);
          expect(session.snapshots.value.phase, PlaybackPhase.playing);
          expect(active, findsOneWidget);
        }
        if (mode == 'mini') {
          final current = session.engine as _PlaybackEngine;
          current.publish(
            current.snapshot.copyWith(buffered: const Duration(seconds: 6)),
          );
          await _drainEngines(tester);
          expect(
            session.featuredPreview(const VideoId('BV1234567894'), '4'),
            isNotNull,
          );
        }
        if (mode != 'inline') {
          expect(window.changes, [mode]);
          await tester.sendKeyEvent(
            mode == 'mini'
                ? LogicalKeyboardKey.keyS
                : LogicalKeyboardKey.escape,
          );
          await tester.pumpAndSettle();
          expect(window.changes, [mode, 'restore']);
        }
        expect(active, findsOneWidget);
        if (mode == 'mini') {
          // A neighbor prepared under the mini overlay must become visible
          // again when the inline PageView takes back the next slide.
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await checkMotion(1, '4');
          await tester.pumpAndSettle();
          expect(session.part?.cid, '4');
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        final closing = session.close();
        await _drainEngines(tester);
        await closing;
        await manager.close();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  for (final mini in [false, true]) {
    testWidgets(
      'leaving ${mini ? 'mini' : 'fullscreen'} cancels a step during the slide',
      (tester) async {
        final engine = _PlaybackEngine();
        final window = _FeaturedWindow(tester);
        final session = await _pumpPlayer(tester, _Videos(), engine, window);
        await tester.sendKeyEvent(
          mini ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.keyF,
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.sendKeyEvent(
          mini ? LogicalKeyboardKey.keyS : LogicalKeyboardKey.escape,
        );
        await tester.pumpAndSettle();
        expect(window.changes, [mini ? 'mini' : 'fullscreen', 'restore']);
        expect(session.part?.cid, '1');
        expect(engine.opens, 1);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(session.part?.cid, '2');
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  for (final delayDetails in [false, true]) {
    testWidgets(
      'featured progress follows readiness during handoff (delayDetails=$delayDetails)',
      (tester) async {
        final videos = _Videos();
        final gate = Completer<void>();
        final next = _PlaybackEngine();
        if (delayDetails) {
          videos.delayedDetail = gate;
        } else {
          next.opening = gate;
        }
        final presentation = next.presentationBarrier = Completer<void>();
        final manager = PlaybackManager(
          createSession: (_) => throw UnimplementedError(),
        );
        final engine = _PlaybackEngine();
        final settings = ValueNotifier(
          const AppSettings.defaults().copyWith(
            playerControlsMode: PlayerControlsMode.dynamic,
          ),
        );
        addTearDown(settings.dispose);
        final session = await _pumpPlayer(
          tester,
          videos,
          engine,
          _FeaturedWindow(tester),
          manager: manager,
          createStandby: () => next,
          settings: settings,
          seeded: true,
        );
        engine.publish(
          engine.snapshot.copyWith(
            position: const Duration(seconds: 7),
            duration: const Duration(seconds: 35),
            buffered: const Duration(seconds: 15),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('00:07 / 00:35'), findsNothing);
        if (delayDetails) {
          expect(next.currentSnapshot.desiredPlaying, isTrue);
          expect(find.byType(CircularProgressIndicator), findsNothing);
        } else {
          expect(find.text('正在准备音视频…'), findsOneWidget);
          expect(
            tester
                .widget<PlaybackTimelineBar>(find.byType(PlaybackTimelineBar))
                .duration,
            Duration.zero,
          );
        }
        gate.complete();
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(session.isResolving, isTrue);
        expect(session.engine, same(engine));
        next.advance(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('00:02 / 00:20'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        final unmute = next.volumeBarrier = Completer<void>();
        presentation.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(session.isResolving, isTrue);
        expect(session.engine, same(next));
        expect(find.text('正在准备音视频…'), findsNothing);
        unmute.complete();
        await tester.pumpAndSettle();
        expect(session.engine, same(next));
        expect(next.opens, 1);
        expect(next.seeks, 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
        final closing = session.close();
        await _drainEngines(tester);
        await closing;
        await manager.close();
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'fullscreen stays on the current video when the next part is unavailable',
    (tester) async {
      final videos = _Videos()..unavailableCid = '2';
      final window = _FeaturedWindow(tester);
      final session = await _pumpPlayer(
        tester,
        videos,
        _PlaybackEngine(),
        window,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(find.text('视频详情不可用，请重试'), findsOneWidget);
      expect(window.changes, ['fullscreen']);
      await tester.tap(find.text('跳过'));
      await tester.pumpAndSettle();
      expect(session.part?.cid, '3');
      expect(window.changes, ['fullscreen']);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'pending pagination advances only the current clip and stops at the end',
    (tester) async {
      final videos = _Videos();
      final next = videos.nextBatch = Completer<void>();
      final engine = _PlaybackEngine();
      final window = _FeaturedWindow(tester);
      final session = await _pumpPlayer(
        tester,
        videos,
        engine,
        window,
        seeded: true,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
      await tester.pumpAndSettle();
      engine.complete();
      await tester.pump();
      expect(session.part?.cid, '1');
      expect(videos.refreshes, [false, false]);
      next.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      expect(engine.opens, 2);
      engine.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      expect(engine.snapshot.phase, PlaybackPhase.ended);
      expect(engine.opens, 2);
      expect(window.changes, ['mini']);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'manual direction and leaving fullscreen cancel pending details',
    (tester) async {
      final videos = _Videos();
      final pending = videos.delayedDetail = Completer<void>();
      final engine = _PlaybackEngine();
      final window = _FeaturedWindow(tester);
      final session = await _pumpPlayer(tester, videos, engine, window);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      engine.complete();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      pending.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(window.changes, ['fullscreen']);
      final second = videos.delayedDetail = Completer<void>();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      second.complete();
      await tester.pumpAndSettle();
      expect(window.changes, ['fullscreen', 'restore']);
      expect(session.part?.cid, '1');
      expect(engine.opens, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'switching off auto advance revokes a late step independently of autoplay',
    (tester) async {
      final videos = _Videos();
      final pending = videos.delayedDetail = Completer<void>();
      final engine = _PlaybackEngine();
      final settings = ValueNotifier(
        const AppSettings.defaults().copyWith(
          featuredAutoAdvance: true,
          featuredAutoPlay: false,
        ),
      );
      addTearDown(settings.dispose);
      final session = await _pumpPlayer(
        tester,
        videos,
        engine,
        _FeaturedWindow(tester),
        settings: settings,
      );
      expect(engine.snapshot.desiredPlaying, isFalse);
      await session.play();
      engine.complete();
      await tester.pump();
      expect(session.part?.cid, '1');
      settings.value = settings.value.copyWith(featuredAutoAdvance: false);
      await tester.pump();
      pending.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(session.playbackMode, PlaybackMode.singleLoop);
      await session.play();
      engine.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '1');
      expect(engine.snapshot.phase, PlaybackPhase.playing);
      settings.value = settings.value.copyWith(featuredAutoAdvance: true);
      await tester.pumpAndSettle();
      engine.complete();
      await tester.pumpAndSettle();
      expect(session.part?.cid, '2');
      expect(engine.snapshot.phase, PlaybackPhase.playing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(session.part?.cid, '3');
      expect(engine.snapshot.desiredPlaying, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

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

  testWidgets(
    'featured keeps a pending comments page through closing and fullscreen',
    (tester) async {
      final pending = Completer<void>();
      final comments = _Comments()..secondPage = pending;
      await _pumpPlayer(
        tester,
        _Videos(withPanelContent: true),
        _PlaybackEngine(),
        _FeaturedWindow(tester),
        comments: comments,
      );
      final provider = videoCommentsControllerProvider('1');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(FeaturedVideoScreen)),
      );
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      await press(LogicalKeyboardKey.keyC);
      final end = _commentPosition(tester).maxScrollExtent;
      _commentPosition(tester).jumpTo(end);
      await tester.pump();
      expect(comments.reads, [
        ('1', 1, CommentSort.hot),
        ('1', 2, CommentSort.hot),
      ]);
      await press(LogicalKeyboardKey.keyC);
      expect(find.byType(CommentsPanel, skipOffstage: false), findsNothing);
      expect(container.exists(provider), isTrue);
      pending.complete();
      await tester.pumpAndSettle();
      expect(container.read(provider).page, 2);

      await press(LogicalKeyboardKey.keyF);
      await press(LogicalKeyboardKey.keyC);
      expect(_commentPosition(tester).pixels, end);
      await press(LogicalKeyboardKey.keyF);
      expect(_commentPosition(tester).pixels, end);
      expect(comments.reads, hasLength(2));
      await press(LogicalKeyboardKey.keyC);
      await press(LogicalKeyboardKey.arrowDown);
      expect(container.exists(provider), isFalse);
      expect(comments.reads, hasLength(2));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final seeded in [false, true]) {
    testWidgets(
      '${seeded ? 'Story' : 'featured'} reopens the current comments and thread at their reading positions',
      (tester) async {
        _size(tester, seeded ? 390 : 1200);
        final videos = _Videos(withPanelContent: true);
        final comments = _Comments();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuth.new),
              videoRepositoryProvider.overrideWithValue(videos),
              videoCommentsRepositoryProvider.overrideWithValue(comments),
              videoTagsProvider.overrideWith((ref, id) => ['标签']),
            ],
            child: InputTestApp(
              home: Scaffold(body: _screen(videos, seeded: seeded)),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final open = find.descendant(
          of: find.byType(FeaturedVideoActions),
          matching: findMaterialTooltip('评论'),
        );
        final close = find.byType(CloseButton);
        Future<void> tap(Finder target) async {
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        expect(comments.reads, isEmpty);
        await tap(open);
        await tap(find.text('最新'));
        _commentPosition(tester).jumpTo(320);
        await tester.pumpAndSettle();
        await tap(close);
        expect(find.byType(CommentsPanel), findsNothing);
        await tap(open);
        expect(comments.reads, [
          ('1', 1, CommentSort.hot),
          ('1', 1, CommentSort.latest),
        ]);
        expect(_commentPosition(tester).pixels, 320);

        await tap(find.text('共 40 条回复 ›').hitTestable().first);
        _commentPosition(tester).jumpTo(460);
        await tester.pumpAndSettle();
        if (seeded) {
          await tap(close);
        } else {
          await tap(find.text('片段 1'));
          expect(find.text('视频信息'), findsOneWidget);
        }
        await tap(open);
        expect(find.text('评论详情'), findsOneWidget);
        expect(comments.threadReads, 1);
        expect(_commentPosition(tester).pixels, 460);
        await tap(findMaterialTooltip('返回评论'));
        expect(_commentPosition(tester).pixels, 320);
        await tap(findMaterialTooltip('刷新评论'));
        expect(comments.reads.last, ('1', 1, CommentSort.latest));
        expect(comments.reads, hasLength(3));

        await tap(close);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        expect(comments.reads, hasLength(3));
        await tap(open);
        expect(comments.reads.last, ('2', 1, CommentSort.hot));
        expect(_commentPosition(tester).pixels, 0);
      },
    );
  }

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

  for (final seeded in [false, true]) {
    testWidgets(
      'mobile detail failure adds playback actions only to Story (seeded: $seeded)',
      (tester) async {
        _size(tester, 320);
        final videos = _Videos()..unavailableCid = '1';
        await tester.pumpWidget(
          _withVideos(
            videos,
            InputTestApp(
              home: BiliAppShell(
                location: seeded ? '/story/1' : '/featured',
                navigationMode: WorkspaceNavigationMode.dualTabs,
                pageBuilder: (_, tab) => tab.isStory || tab.isFeatured
                    ? _screen(videos, seeded: seeded)
                    : const SizedBox(),
                child: const SizedBox(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('找不到此视频分 P'), findsOneWidget);
        final expected = seeded ? findsOneWidget : findsNothing;
        expect(find.text('返回').hitTestable(), expected);
        expect(find.text('回到主页').hitTestable(), expected);
        expect(findMaterialTooltip('关闭播放'), findsNothing);
        videos.unavailableCid = null;
        await tester.tap(find.text('重试'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('playing-1')), findsOneWidget);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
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

  for (final (seeded, hasReturn, detached) in [
    (false, false, false),
    (true, false, false),
    (true, true, false),
    (true, true, true),
  ]) {
    testWidgets(
      'featured player navigation (seeded: $seeded, return: $hasReturn, detached: $detached)',
      (tester) async {
        final mobileDual =
            seeded &&
            hasReturn &&
            (defaultTargetPlatform == TargetPlatform.iOS ||
                defaultTargetPlatform == TargetPlatform.android);
        _size(tester, mobileDual ? 320 : 390);
        final showWorkspaceNavigation =
            seeded &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS ||
                detached);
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
        var closes = 0;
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
                    onClose: mobileDual ? () => closes++ : null,
                    showInPlayer: mobileDual || !showWorkspaceNavigation,
                    replacesWindowButtons: detached,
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
        final close = findMaterialTooltip('关闭播放').hitTestable();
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
          expect(close, mobileDual ? findsOneWidget : findsNothing);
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
        if (mobileDual) {
          await tester.tap(close);
          expect(closes, 1);
        }
        expect(details, findsOneWidget);
        expect(backButton, navigationCount);
        expect(homeButton, navigationCount);
        if (mobileDual) {
          session.startSleepTimer(const Duration(minutes: 120));
          await tester.pumpAndSettle();
          final timer = find.byKey(const ValueKey('listening-sleep-timer'));
          final video = find.byKey(const ValueKey('audio-return-video'));
          final timerRect = tester.getRect(timer);
          final videoRect = tester.getRect(video);
          await tester.drag(homeButton, const Offset(-120, 0));
          await tester.pumpAndSettle();
          expect(details, findsOneWidget);
          expect(tester.getRect(timer), timerRect);
          expect(tester.getRect(video), videoRect);
        }
        expect(backs, showWorkspaceNavigation ? 1 : 0);
        expect(homes, showWorkspaceNavigation ? 1 : 0);
        expect(back.goBack(), hasReturn);
        expect(returns, hasReturn ? 1 : 0);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      },
      variant: detached
          ? TargetPlatformVariant.only(TargetPlatform.macOS)
          : TargetPlatformVariant({
              TargetPlatform.android,
              TargetPlatform.iOS,
              TargetPlatform.linux,
              TargetPlatform.macOS,
              TargetPlatform.windows,
            }),
    );
  }
}

ScrollPosition _commentPosition(WidgetTester tester) => tester
    .widget<MeasuredListView>(find.byType(MeasuredListView))
    .controller!
    .position;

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

class _FeaturedWindow extends FakePlaybackWindowService {
  _FeaturedWindow(WidgetTester tester)
    : super(
        viewId: tester.view.viewId,
        setFullScreen: (_) async {},
        activate: () async => fail('paging must not activate the window'),
      );
  final changes = <String>[];

  @override
  Future<void> setMiniPlayer(bool enabled) async {
    changes.add(enabled ? 'mini' : 'restore');
    miniPlayer.value = enabled;
  }

  @override
  Future<void> setFullScreen(
    bool value, {
    FullScreenOrientation? orientation,
  }) async {
    changes.add(value ? 'fullscreen' : 'restore');
    await super.setFullScreen(value, orientation: orientation);
  }
}

// Engine retirement can finish without scheduling another Flutter frame.
Future<void> _drainEngines(WidgetTester tester) async {
  for (var i = 0; i < 7; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<PlaybackSession> _pumpPlayer(
  WidgetTester tester,
  _Videos videos,
  _PlaybackEngine engine,
  _FeaturedWindow window, {
  bool seeded = false,
  _Comments? comments,
  void Function(VideoId, String?, Duration?)? onOpenDetails,
  PlaybackManager? manager,
  _PlaybackEngine Function()? createStandby,
  ValueNotifier<AppSettings>? settings,
  MemorySettingsRepository? preferences,
  _FeaturedDanmaku? danmaku,
  bool withComposer = false,
}) async {
  _size(tester, 1200);
  final repository = danmaku ?? SystemMediaFixtureRepository();
  final session = PlaybackSession(
    engine: engine,
    repository: repository,
    featuredStandby: manager == null
        ? null
        : FeaturedPreparedEngine(
            createEngine: createStandby ?? _PlaybackEngine.new,
          ),
    resolveFeatured: manager == null ? null : repository.resolve,
    progress: SystemMediaFixtureProgress(),
    accountScope: () => 'guest',
  );
  if (manager == null) addTearDown(session.close);
  final values =
      settings ??
      ValueNotifier(
        const AppSettings.defaults().copyWith(featuredAutoAdvance: true),
      );
  if (settings == null) addTearDown(values.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoRepositoryProvider.overrideWithValue(videos),
        if (preferences != null)
          settingsRepositoryProvider.overrideWithValue(preferences),
        if (videos.withPanelContent) ...[
          authControllerProvider.overrideWith(_GuestAuth.new),
          videoTagsProvider.overrideWith((ref, id) => ['标签 ${id.value}']),
          videoCommentsRepositoryProvider.overrideWithValue(
            comments ?? _Comments(),
          ),
        ],
        if (manager != null) ...[
          playbackManagerProvider.overrideWithValue(manager),
          featuredPlayInfoPreparationProvider.overrideWithValue(
            (_, _, {required neighbor}) => () {},
          ),
        ],
        playbackSessionProvider.overrideWithValue(session),
        if (danmaku != null)
          danmakuInteractionRepositoryProvider.overrideWithValue(danmaku),
      ],
      child: InputTestApp(
        shortcuts: values.value.shortcuts,
        builder: AppNoticeHost.builder,
        home: Scaffold(
          body: _screen(
            videos,
            seeded: seeded,
            onOpenDetails: onOpenDetails,
            playerBuilder: (_, detail, part) {
              Widget player(AppSettings value) => PlaybackPanel(
                detail: detail,
                part: part,
                settings: value,
                danmakuComposerBuilder: withComposer
                    ? (_) => VideoDanmakuComposer(
                        detail: detail,
                        part: part,
                        onLogin: () {},
                      )
                    : null,
                window: window,
                onToggleComments: () {},
              );
              if (preferences != null) {
                return Consumer(
                  builder: (_, ref, _) => player(
                    ref.watch(settingsControllerProvider).value ??
                        preferences.value,
                  ),
                );
              }
              return ValueListenableBuilder(
                valueListenable: values,
                builder: (_, value, _) => player(value),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return session;
}

class _FeaturedDanmaku extends SystemMediaFixtureRepository
    implements DanmakuInteractionRepository {
  final reads = <DanmakuTarget>[];
  final likesSent = <DanmakuTarget>[];

  @override
  Future<DanmakuWriteResult> setLiked(DanmakuTarget target, bool liked) async {
    expect(liked, isTrue);
    likesSent.add(target);
    return DanmakuWriteResult.accepted;
  }

  @override
  bool get signedIn => true;

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async => [
    TimedComment(
      id: '100$cid',
      position: Duration.zero,
      text: '弹幕 $cid',
      mode: 5,
      color: 0xffffff,
      fontSize: 24,
      interactionCid: int.parse(cid),
    ),
  ];

  @override
  Future<DanmakuLikes> likes(
    DanmakuTarget target,
    RequestCancellation cancellation,
  ) async {
    reads.add(target);
    return (count: 6, liked: false);
  }
}

class _PlaybackEngine extends CardFakeEngine
    implements PlaybackPresentationControl {
  Completer<void>? pauseBarrier;
  Completer<void>? presentationBarrier;
  Completer<void>? volumeBarrier;
  @override
  Future<void> confirmPreparedPresentation(Duration timeout) async {
    await presentationBarrier?.future;
  }

  void complete() => publish(
    snapshot.copyWith(
      phase: PlaybackPhase.ended,
      position: snapshot.duration,
      desiredPlaying: false,
    ),
  );
  @override
  Future<void> setVolume(double volume) async {
    if (volumeBarrier case final gate?) await gate.future;
    publish(snapshot.copyWith(volume: volume));
  }

  @override
  Future<void> play() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
  );

  @override
  Future<void> pause() async {
    publish(
      snapshot.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
    );
    await pauseBarrier?.future;
  }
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
  Completer<void>? nextBatch;

  @override
  Future<PageResult<VideoSummary>> loadFeatured({
    required FeaturedSource source,
    required int batch,
    required bool refresh,
    FeaturedSeed? seed,
    required RequestCancellation cancellation,
  }) async {
    refreshes.add(refresh);
    if (nextBatch case final pending?) {
      if (batch == 1) return PageResult(items: [items.first], hasMore: true);
      await pending.future;
      return PageResult(items: [items[1]], hasMore: false);
    }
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
  final reads = <(String, int, CommentSort)>[];
  int threadReads = 0;
  Completer<void>? secondPage;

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
  }) async {
    reads.add((oid, page, sort));
    if (page == 2) await secondPage?.future;
    return _page(page: page);
  }

  @override
  Future<CommentPage> replies(
    String oid,
    CommentEntry thread,
    int page,
    RequestCancellation cancellation, {
    required CommentSort? sort,
    String? cursor,
  }) async {
    threadReads++;
    return _page(rootId: thread.id);
  }

  CommentPage _page({String? rootId, int page = 1}) => CommentPage(
    items: List.generate(
      40,
      (index) => CommentEntry(
        id: rootId == null ? '$page-$index' : 'reply-$index',
        rootId: rootId,
        replyCount: rootId == null ? 40 : 0,
        author: '用户 $index',
        message: '评论内容 $index',
      ),
    ),
    hasMore: rootId == null && page == 1 && secondPage != null,
  );
}

class _GuestAuth extends AuthController {
  @override
  AuthState build() => const AuthState();
}
