import '../../support/material_tooltip_finder.dart';
import '../../support/television_test_host.dart';
import '../../support/television_playback_host.dart';

import 'package:bilisail/core/presentation/page_back_scope.dart';

import '../../support/input_test_app.dart';
import '../../support/playback_layout_session_fake.dart';
import '../../support/text_selection.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/video/domain/video_extras_repository.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/application/watch_later_removal_controller.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/network_avatar.dart';
import 'package:bilisail/shared/ui/user_follow_button.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/playback_mode.dart';
import 'package:bilisail/domain/video_continuation.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_author_controller.dart';
import 'package:bilisail/features/video/domain/video_author_repository.dart';
import 'package:bilisail/features/video/presentation/video_author_header.dart';
import 'package:bilisail/features/video/presentation/video_actions_bar.dart';
import 'package:bilisail/features/video/domain/video_repository.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/features/video/presentation/video_collection_panel.dart';
import 'package:bilisail/features/video/domain/video_queue_order.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/video/presentation/watch_later_queue_panel.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:bilisail/features/video/application/video_card_preview_playback.dart';
import 'package:bilisail/features/video/domain/video_card_interactions.dart';
import 'package:bilisail/shared/ui/video_card_cover.dart';
import 'package:bilisail/shared/ui/horizontal_video_card.dart';
import 'package:bilisail/shared/ui/video_card_interaction_scope.dart';
import 'package:bilisail/shared/ui/smooth_scroll_behavior.dart';
import 'package:bilisail/shared/ui/paging_tab_strip.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/playback_info_finder.dart';
import '../../support/video_card_fake_engine.dart';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/features/profile/application/profile_controller.dart';
import 'package:bilisail/features/profile/domain/profile_repository.dart';
import 'package:bilisail/features/video/application/playback_queue_controller.dart';
import 'package:bilisail/features/video/application/watch_later_queue_registry.dart';

import '../../support/douyin_sans_test_font.dart';

void main() {
  testWidgets(
    'TV keeps the same player and disclosure state across details and Back',
    (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final details = ValueNotifier(false);
      final back = PageBackController();
      addTearDown(details.dispose);
      addTearDown(back.dispose);
      int created = 0, disposed = 0;
      await tester.pumpWidget(
        televisionPlaybackHost(
          _relatedCardApp(
            _RelatedCardOperations(),
            onOpen: () {},
            playerBuilder: (_, _, _) => _TrackedPlayer(
              onCreate: () => created++,
              onDispose: () => disposed++,
            ),
          ),
          details: details,
          back: back,
        ),
      );
      await tester.pumpAndSettle();
      final player = find.byType(_TrackedPlayer);
      final retained = tester.state(player);
      final commands = tester.widget<PlaybackPageCommands>(
        find.byType(PlaybackPageCommands),
      );
      expect(commands.hasPrevious, isFalse);
      expect(tester.getSize(player), const Size(960, 540));
      expect(find.text('返回画面'), findsNothing);
      details.value = true;
      await tester.pumpAndSettle();
      expect(tester.getSize(player).width, lessThan(960));
      expect(Focus.of(tester.element(find.text('返回画面'))).hasFocus, isTrue);
      await pressRemote(tester);
      expect(details.value, isFalse);
      details.value = true;
      await tester.pumpAndSettle();
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      expect(Focus.of(tester.element(find.text('简介'))).hasFocus, isTrue);
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      expect(
        Focus.of(tester.element(find.text('视频选集 · 2 P'))).hasFocus,
        isTrue,
      );
      await pressRemote(tester, LogicalKeyboardKey.arrowUp);
      expect(Focus.of(tester.element(find.text('展开').first)).hasFocus, isTrue);
      await pressRemote(tester);
      expect(find.text('测试简介'), findsOneWidget);
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      expect(
        Focus.of(tester.element(find.text('视频选集 · 2 P'))).hasFocus,
        isTrue,
      );
      expect(back.goBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('测试简介'), findsNothing);
      expect(back.goBack(), isFalse);
      details.value = true;
      await tester.pumpAndSettle();
      expect(find.text('测试简介'), findsOneWidget);
      expect(tester.state(player), same(retained));
      expect((created, disposed), (1, 0));
    },
  );

  testWidgets(
    'closing a queue cancels pending EOF paging and ignores its result',
    (tester) async {
      const id = VideoId('BV1abc123456');
      final detail = await const _VideoRepository(includeCollection: false)
          .loadDetail(id, cancellation: RequestCancellation());
      final session = _ProfilePagingSession(detail);
      addTearDown(session.snapshots.dispose);
      final repository = _ProfilePagingRepository();
      final registry = WatchLaterQueueRegistry();
      WatchLaterQueue? queue = registry.capture(
        scope: 'user:7',
        sessionEpoch: 0,
        items: [WatchLaterQueueItem(video: detail.summary)],
        profileSource: const ProfileVideoQueueSource(
          userId: UserId('7'),
          name: '测试UP',
          order: 'pubdate',
        ),
        hasMore: true,
        nextPage: 2,
      );
      final opened = <VideoId>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            profileRepositoryProvider.overrideWithValue(repository),
            watchLaterQueueRegistryProvider.overrideWithValue(registry),
            authControllerProvider.overrideWith(_QueueSignedInAuth.new),
            videoRepositoryProvider.overrideWithValue(
              const _VideoRepository(includeCollection: false),
            ),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(),
            ),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, update) => VideoScreen(
                  id: id,
                  initialCid: detail.parts.last.cid,
                  queue: queue,
                  onCloseQueue: (_) => update(() => queue = null),
                  onOpenQueueVideo: (id, _) => opened.add(id),
                  playerBuilder: (_, _, _) => const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester
          .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
          .onCompleted
          ?.call();
      await tester.pump();
      expect(repository.reads, 1);
      expect(repository.cancellation?.isCancelled, isFalse);
      await tester.tap(findMaterialTooltip('关闭播放列表'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.widgetWithText(FilledButton, '关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(WatchLaterQueuePanel), findsNothing);
      expect(repository.cancellation?.isCancelled, isTrue);
      repository.pending.complete(
        ProfilePage(
          items: [
            ProfileEntry(
              id: 'BV2abc123456',
              kind: ProfileEntryKind.video,
              title: '迟到的下一条投稿',
              video: const VideoSummary(
                id: VideoId('BV2abc123456'),
                title: '迟到的下一条投稿',
                coverUrl: '',
                author: 'UP',
                duration: Duration(minutes: 1),
              ),
            ),
          ],
          hasMore: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(session.advances, isEmpty);
      expect(repository.reads, 1);
      expect(find.byType(WatchLaterQueuePanel), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'custom layout threshold and sidebar width update without replacing the player',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final layout = ValueNotifier(const ResponsiveLayoutSettings.defaults());
      addTearDown(layout.dispose);
      final session = PlaybackLayoutSessionFake();
      addTearDown(session.dispose);
      final extras = _ExtrasRepository(tags: const ['测试标签']);
      var created = 0, disposed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_GuestAuthController.new),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
            videoExtrasRepositoryProvider.overrideWithValue(extras),
          ],
          child: InputTestApp(
            home: ValueListenableBuilder(
              valueListenable: layout,
              builder: (context, value, child) =>
                  ResponsiveLayoutScope(settings: value, child: child!),
              child: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  playerBuilder: (context, _, _) {
                    ProviderScope.containerOf(context)
                        .read(playbackSessionProvider);
                    return _TrackedPlayer(
                      onCreate: () => created++,
                      onDispose: () => disposed++,
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = tester.state(find.byType(_TrackedPlayer));
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 900);
      layout.value = ResponsiveLayoutSettings(
        playbackSideBySideWidth: 900,
        playbackSplitStyles: {
          PlaybackSplitPage.video: PlaybackSplitStyle.automatic,
        },
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 520);
      layout.value = layout.value.copyWith(playbackSidebarWidth: 300);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 600);
      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('简介'));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(899, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 899);
      tester.view.physicalSize = const Size(900, 800);
      layout.value = layout.value.copyWith(playbackSidebarWidth: 380);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 520);
      // A real decoded aspect ratio enables auto in the already open split.
      expect(find.text('测试简介'), findsNothing);
      expect(extras.tagRequests, 0);
      session.snapshots.value = session.snapshots.value.copyWith(
        videoDimensions: const VideoDimensions(16, 9),
      );
      await tester.pumpAndSettle();
      final player = find.byType(_TrackedPlayer);
      expect(tester.getSize(player), const Size(520, 292.5));
      expect(
        tester.getTopLeft(find.text('测试视频')).dy,
        greaterThanOrEqualTo(292.5),
      );
      expect(
        tester.getTopLeft(find.text('选集与推荐')).dx,
        greaterThanOrEqualTo(520),
      );
      expect(find.text('测试简介').hitTestable(), findsOneWidget);
      expect(find.text('测试标签'), findsOneWidget);
      layout.value = layout.value.copyWith(playbackSidebarWidth: 420);
      await tester.pumpAndSettle();
      expect(tester.getSize(player), const Size(480, 270));
      expect(
        tester.getTopLeft(find.text('测试视频')).dy,
        greaterThanOrEqualTo(270),
      );
      togglePlaybackInfo(tester, findPlaybackInfo('收起视频信息'));
      await tester.pumpAndSettle();
      expect(tester.getSize(player), const Size(900, 800));
      togglePlaybackInfo(tester, findPlaybackInfo('展开视频信息'));
      await tester.pumpAndSettle();
      expect(extras.tagRequests, 1);
      tester
          .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
          .toggleDescription!();
      await tester.pumpAndSettle();
      expect(find.text('测试简介'), findsNothing);
      tester.view.physicalSize = const Size(900, 1000);
      await tester.pumpAndSettle();
      expect(find.text('测试简介'), findsNothing);
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      expect(find.text('测试简介').hitTestable(), findsOneWidget);
      layout.value = ResponsiveLayoutSettings(
        playbackSideBySideWidth: 900,
        playbackSplitStyles: {
          PlaybackSplitPage.video: PlaybackSplitStyle.right,
        },
      );
      tester.view.physicalSize = const Size(900, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(player).height, 800);
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('测试简介').hitTestable(), findsNothing);
      layout.value = layout.value.copyWith(
        playbackSideBySideWidth: 600,
        playbackSidebarWidth: 420,
      );
      tester.view.physicalSize = const Size(600, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(player).width, 220);
      tester.view.physicalSize = const Size(640, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(player).width, 220);
      tester.view.physicalSize = const Size(900, 800);
      layout.value = const ResponsiveLayoutSettings.defaults();
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 900);
      expect(tester.state(find.byType(_TrackedPlayer)), same(state));
      expect(created, 1);
      expect(disposed, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('right sidebar fits the author and follow button on one row', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final layout = ValueNotifier(
      ResponsiveLayoutSettings(playbackSidebarWidth: 300),
    );
    addTearDown(layout.dispose);
    UserId? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_QueueSignedInAuth.new),
          videoRepositoryProvider.overrideWithValue(
            const _VideoRepository(authorMid: '42', includeCollection: false),
          ),
          videoAuthorRepositoryProvider.overrideWithValue(_QueueAuthors()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: ValueListenableBuilder(
            valueListenable: layout,
            builder: (context, value, child) =>
                ResponsiveLayoutScope(settings: value, child: child!),
            child: Scaffold(
              body: VideoScreen(
                id: const VideoId('BV1abc123456'),
                playerBuilder: (_, _, _) => const SizedBox.expand(),
                onOpenUser: (user) => opened = user,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final header = find.byType(VideoAuthorHeader);
    final avatar = find.descendant(
      of: header,
      matching: find.byType(NetworkAvatar),
    );
    final identity = find
        .ancestor(of: avatar, matching: find.byType(InkWell))
        .first;
    final follow = find.descendant(
      of: header,
      matching: find.byType(UserFollowButton),
    );

    expect(tester.getSize(header).width, 276);
    expect(tester.getCenter(follow).dy, tester.getCenter(avatar).dy);
    expect(find.text('已关注').hitTestable(), findsOneWidget);
    await tester.tap(avatar);
    expect(opened, const UserId('42'));

    layout.value = layout.value.copyWith(playbackSidebarWidth: 380);
    await tester.pumpAndSettle();
    expect(tester.getRect(follow).right, tester.getRect(header).right);
    expect(
      tester.getRect(identity).right,
      lessThan(tester.getRect(follow).left - 8),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('below-player author shares a row with all six video actions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = PlaybackLayoutSessionFake();
    session.snapshots.value = session.snapshots.value.copyWith(
      videoDimensions: const VideoDimensions(9, 16),
    );
    addTearDown(session.dispose);
    final extras = _ExtrasRepository();
    var downloads = 0;
    UserId? opened;
    const player = ValueKey('video-area');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackSessionProvider.overrideWithValue(session),
          authControllerProvider.overrideWith(_QueueSignedInAuth.new),
          videoRepositoryProvider.overrideWithValue(
            const _VideoRepository(authorMid: '42', includeCollection: false),
          ),
          videoAuthorRepositoryProvider.overrideWithValue(_QueueAuthors()),
          videoExtrasRepositoryProvider.overrideWithValue(extras),
        ],
        child: InputTestApp(
          home: ResponsiveLayoutScope(
            settings: ResponsiveLayoutSettings(
              playbackSideBySideWidth: 900,
              playbackSplitStyles: {
                PlaybackSplitPage.video: PlaybackSplitStyle.below,
              },
            ),
            child: Scaffold(
              body: VideoScreen(
                id: const VideoId('BV1abc123456'),
                onLogin: () {},
                onOpenUser: (user) => opened = user,
                playerBuilder: (context, _, _) {
                  ProviderScope.containerOf(context)
                      .read(playbackSessionProvider);
                  return const SizedBox.expand(key: player);
                },
                actionsBuilder: (_, _, _) =>
                    VideoActionsBar(onDownload: () => downloads++),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final author = find.byType(VideoAuthorHeader);
    final bar = find.byType(VideoActionsBar);
    final stats = find.text('7.1万粉丝 · 1.2万获赞');
    void expectSingleStatsLine() {
      final paragraph = tester.renderObject<RenderParagraph>(stats);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(paragraph.didExceedMaxLines, isFalse);
    }

    void expectActionsAtRightEdge() {
      final download = find.widgetWithText(TextButton, '下载');
      final summaryToggle = find.widgetWithText(TextButton, '展开');
      expect(
        tester.getRect(download).right,
        tester.getRect(summaryToggle).right,
      );
    }

    final stackedPlayerHeight = tester.getSize(find.byKey(player)).height;
    expect(find.text('测试简介'), findsNothing);
    expect(extras.tagRequests, 0);
    expectSingleStatsLine();
    expect(
      tester.getTopLeft(bar).dy,
      greaterThan(tester.getBottomLeft(author).dy),
    );

    expectActionsAtRightEdge();
    for (final width in [1000.0, 1600.0]) {
      tester.view.physicalSize = Size(width, 600);
      await tester.pumpAndSettle();
      final authorRect = tester.getRect(author);
      expect(authorRect.width, inInclusiveRange(280, 320));
      expectSingleStatsLine();
      expect(
        tester.getCenter(find.text('已关注')).dy,
        closeTo(authorRect.center.dy, 1),
      );
      final buttons = find.descendant(
        of: bar,
        matching: find.byType(TextButton),
      );
      expect(buttons.hitTestable(), findsNWidgets(6));
      expectActionsAtRightEdge();
      for (var i = 0; i < 6; i++) {
        final center = tester.getCenter(buttons.at(i));
        expect(center.dx, greaterThan(authorRect.right));
        expect(center.dy, closeTo(authorRect.center.dy, 1));
      }
      expect(
        tester.getSize(find.byKey(player)).height - stackedPlayerHeight,
        greaterThanOrEqualTo(40),
      );
    }
    await tester.tap(find.text('UP'));
    await tester.tap(find.text('下载'));
    expect(opened, const UserId('42'));
    expect(downloads, 1);

    tester.view.physicalSize = const Size(1000, 600);
    await tester.pumpAndSettle();
    final playerSize = tester.getSize(find.byKey(player));
    final compactHeight = 600 - playerSize.height;
    final landscapeHeight = playerSize.width * 9 / 16;
    session.snapshots.value = session.snapshots.value.copyWith(
      videoDimensions: const VideoDimensions(16, 9),
    );
    tester.view.physicalSize = Size(1000, landscapeHeight + compactHeight + 12);
    await tester.pumpAndSettle();
    expect(find.text('展开'), findsOneWidget);
    expect(find.text('测试简介'), findsNothing);
    expect(extras.tagRequests, 0);
    tester.view.physicalSize = Size(1000, landscapeHeight + compactHeight + 80);
    await tester.pumpAndSettle();
    expect(find.text('测试简介').hitTestable(), findsOneWidget);
    expect(extras.tagRequests, 1);
    expect(
      tester.getSize(find.byKey(player)).height,
      closeTo(landscapeHeight, 1),
    );

    tester
        .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
        .toggleDescription!();
    tester.view.physicalSize = const Size(1000, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expectSingleStatsLine();
    expectActionsAtRightEdge();
    expect(
      tester.getTopLeft(bar).dy,
      greaterThan(tester.getBottomLeft(author).dy),
    );
    await tester.ensureVisible(find.text('下载'));
    await tester.tap(find.text('下载'));
    expect(downloads, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sidebar toggles reuse player and information builders', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var playerBuilds = 0, actionBuilds = 0, menuBuilds = 0;
    var created = 0, disposed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              playerBuilder: (_, _, _) {
                playerBuilds++;
                return _TrackedPlayer(
                  onCreate: () => created++,
                  onDispose: () => disposed++,
                );
              },
              actionsBuilder: (_, _, _) {
                actionBuilds++;
                return const SizedBox();
              },
              menuBuilder: (_, _, _) {
                menuBuilds++;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final player = tester.state(find.byType(_TrackedPlayer));
    final builds = (playerBuilds, actionBuilds, menuBuilds);
    for (var i = 0; i < 3; i++) {
      togglePlaybackInfo(tester, findPlaybackInfo('收起视频信息'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 1100);
      togglePlaybackInfo(tester, findPlaybackInfo('展开视频信息'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).width, 720);
    }
    expect((playerBuilds, actionBuilds, menuBuilds), builds);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(playerBuilds, builds.$1);
    expect(tester.state(find.byType(_TrackedPlayer)), same(player));
    expect(created, 1);
    expect(disposed, 0);
    await tester.pumpWidget(const SizedBox());
    expect(disposed, 1);
  });

  testWidgets('cached player receives inherited, part and builder updates', (
    tester,
  ) async {
    late StateSetter update;
    var dark = false, replacement = false;
    var created = 0, disposed = 0, replacementBuilds = 0;
    Widget player(BuildContext context, VideoDetail video, VideoPart part) =>
        Column(
          children: [
            Text('${part.cid}:${Theme.of(context).brightness.name}'),
            Expanded(
              child: _TrackedPlayer(
                onCreate: () => created++,
                onDispose: () => disposed++,
              ),
            ),
          ],
        );
    Widget otherPlayer(
      BuildContext context,
      VideoDetail video,
      VideoPart part,
    ) {
      replacementBuilds++;
      return player(context, video, part);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: StatefulBuilder(
          builder: (context, setState) {
            update = setState;
            return InputTestApp(
              theme: dark ? BiliTheme.dark() : BiliTheme.light(),
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  playerBuilder: replacement ? otherPlayer : player,
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(_TrackedPlayer));
    expect(find.text('1:light'), findsOneWidget);
    update(() => dark = true);
    await tester.pumpAndSettle();
    expect(find.text('1:dark'), findsOneWidget);
    final commands = tester.widget<PlaybackPageCommands>(
      find.byType(PlaybackPageCommands),
    );
    commands.nextPart();
    await tester.pumpAndSettle();
    expect(find.text('2:dark'), findsOneWidget);
    update(() => replacement = true);
    await tester.pumpAndSettle();
    expect(replacementBuilds, greaterThan(0));
    expect(find.text('2:dark'), findsOneWidget);
    expect(tester.state(find.byType(_TrackedPlayer)), same(state));
    expect(created, 1);
    expect(disposed, 0);
    await tester.pumpWidget(const SizedBox());
    expect(disposed, 1);
  });

  for (final (dimensions, expandedHeight) in [
    (const VideoDimensions(1080, 1920), 520.0),
    (const VideoDimensions(1080, 1080), 390.0),
  ]) {
    testWidgets(
      'decoded ${dimensions.width}x${dimensions.height} video expands and scrolls without replacing player',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final session = PlaybackLayoutSessionFake();
        addTearDown(session.dispose);
        var created = 0;
        var disposed = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(),
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  playerBuilder: (context, _, _) {
                    ProviderScope.containerOf(context)
                        .read(playbackSessionProvider);
                    return _TrackedPlayer(
                      onCreate: () => created++,
                      onDispose: () => disposed++,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final player = tester.state(find.byType(_TrackedPlayer));
        expect(
          tester.getSize(find.byType(_TrackedPlayer)).height,
          390 * 9 / 16,
        );
        session.snapshots.value = session.snapshots.value.copyWith(
          videoDimensions: dimensions,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(_TrackedPlayer)).height,
          expandedHeight,
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.text('测试视频')),
        );
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump();
        await gesture.moveBy(const Offset(0, -80));
        await tester.pump();
        final halfway = tester.getSize(find.byType(_TrackedPlayer)).height;
        expect(halfway, greaterThan(390 * 9 / 16));
        expect(halfway, lessThan(expandedHeight));
        await gesture.moveBy(const Offset(0, -320));
        await tester.pump();
        expect(
          tester.getSize(find.byType(_TrackedPlayer)).height,
          390 * 9 / 16,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.tap(find.text('评论'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('简介'));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(_TrackedPlayer)).height,
          390 * 9 / 16,
        );
        tester.view.physicalSize = const Size(1200, 800);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(_TrackedPlayer)),
          const Size(820, 800),
        );
        expect(tester.state(find.byType(_TrackedPlayer)), same(player));
        expect(created, 1);
        expect(disposed, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (width, complete, folderId, changeOrder) in [
    (360.0, true, '42', true),
    for (final folderId in [null, '42', 'home:42'])
      for (final width in [360.0, 1200.0])
        for (final complete in [false, true])
          (width, complete, folderId, false),
  ]) {
    testWidgets(
      '${folderId == null
          ? 'UP'
          : folderId == 'home:42'
          ? 'My favorite'
          : 'favorite'} playlist loads the next page at EOF once and retains player at $width continuous=$complete changeOrder=$changeOrder',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const current = VideoId('BV1abc123456');
        const next = VideoId('BV2abc123456');
        final detail = await const _VideoRepository().loadDetail(
          current,
          cancellation: RequestCancellation(),
        );
        final session = _ProfilePagingSession(detail);
        addTearDown(session.snapshots.dispose);
        final repository = _ProfilePagingRepository(
          expectedFolderId: folderId == 'home:42' ? '42' : folderId,
        );
        final registry = WatchLaterQueueRegistry();
        final queue = registry.capture(
          scope: 'user:7',
          sessionEpoch: 0,
          items: [WatchLaterQueueItem(video: detail.summary)],
          profileSource: folderId == 'home:42'
              ? null
              : ProfileVideoQueueSource(
                  userId: const UserId('7'),
                  name: '测试UP',
                  order: 'pubdate',
                  folderId: folderId,
                ),
          homeSource: folderId != 'home:42'
              ? null
              : const HomeQueueSource(
                  query: (
                    channel: HomeChannel.favorites,
                    section: '默认收藏夹',
                    scope: 'user:7',
                    folderId: '42',
                  ),
                  title: '测试收藏夹',
                  cursor: '42',
                ),
          favoriteTitle: folderId == null ? null : '测试收藏夹',
          hasMore: true,
          nextPage: 2,
        )!;
        final opened = <VideoId>[];
        var created = 0, disposed = 0;
        PlaybackPageCommands? commands;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              profileRepositoryProvider.overrideWithValue(repository),
              if (folderId == 'home:42')
                homeRepositoryProvider.overrideWithValue(
                  _HomeQueuePagingRepository(repository),
                ),
              watchLaterQueueRegistryProvider.overrideWithValue(registry),
              authControllerProvider.overrideWith(_QueueSignedInAuth.new),
              videoRepositoryProvider.overrideWithValue(
                const _VideoRepository(includeCollection: false),
              ),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(),
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: current,
                  queue: queue,
                  initialCid: detail.parts.last.cid,
                  onOpenQueueVideo: (id, _) => opened.add(id),
                  playerBuilder: (context, _, _) {
                    commands = PlaybackPageCommands.maybeOf(context);
                    return _TrackedPlayer(
                      onCreate: () => created++,
                      onDispose: () => disposed++,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        // The pending page displays a spinner; settling would run its timeout.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        final title = folderId == null ? '测试UP的投稿' : '测试收藏夹';
        expect(find.text(title), findsOneWidget);
        expect(repository.reads, 0);
        expect(commands?.hasNext, true);
        if (complete) {
          commands?.onCompleted?.call();
          commands?.onCompleted?.call();
        } else {
          tester
              .widget<WatchLaterQueuePanel>(find.byType(WatchLaterQueuePanel))
              .onLoadMore
              ?.call();
        }
        await tester.pump();
        expect(repository.reads, 1);
        if (changeOrder) session.playbackModeRevision++;
        repository.pending.complete(
          ProfilePage(
            items: [
              ProfileEntry(
                id: next.value,
                kind: ProfileEntryKind.video,
                title: '下一条投稿',
                video: VideoSummary(
                  id: next,
                  title: '下一条投稿',
                  coverUrl: '',
                  author: 'UP',
                  duration: const Duration(minutes: 1),
                ),
              ),
            ],
            hasMore: false,
          ),
        );
        await tester.pump();
        await tester.pumpAndSettle();
        expect(opened, complete && !changeOrder ? [next] : isEmpty);
        expect(
          session.advances,
          complete && !changeOrder ? [(id: next, completed: true)] : isEmpty,
        );
        final panel = tester.widget<WatchLaterQueuePanel>(
          find.byType(WatchLaterQueuePanel),
        );
        expect(panel.queue.items, hasLength(2));
        expect(panel.onRemove, isNull);
        expect(panel.queue.withoutRemoved({next.value}), same(panel.queue));
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(created, 1);
        expect(disposed, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final (cached, comments, width) in [
    for (final cached in [false, true])
      for (final comments in [false, true])
        for (final width in [390.0, 1200.0]) (cached, comments, width),
  ]) {
    testWidgets(
      'reused video page default comments=$comments cached=$cached width=$width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        const first = VideoId('BV1abc123456');
        const second = VideoId('BV1xyz123456');
        final next = Completer<VideoDetail>();
        final detail = await const _VideoRepository().loadDetail(
          second,
          cancellation: RequestCancellation(),
        );
        final container = ProviderContainer(
          overrides: [
            authControllerProvider.overrideWith(_GuestAuthController.new),
            videoRepositoryProvider.overrideWithValue(const _VideoRepository()),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(),
            ),
            videoDetailProvider(second).overrideWith((ref) => next.future),
          ],
        );
        addTearDown(container.dispose);
        final subscription = container.listen(
          videoDetailProvider(second),
          (_, _) {},
        );
        addTearDown(subscription.close);
        if (cached) {
          next.complete(detail);
          await container.read(videoDetailProvider(second).future);
        }
        var id = first;
        String? cid;
        late StateSetter update;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InputTestApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return VideoScreen(
                      key: const PageStorageKey('reused-video-slot'),
                      id: id,
                      defaultShowComments: comments,
                      initialCid: cid,
                      playerBuilder: (_, _, _) => const SizedBox(),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final screen = tester.state(find.byType(VideoScreen));
        expect(
          tester
              .widget<PagingTabStrip<int>>(find.byType(PagingTabStrip<int>))
              .value,
          comments ? 1 : 0,
        );
        await tester.tap(find.text(comments ? '简介' : '评论'));
        await tester.pumpAndSettle();
        update(() => cid = '2');
        await tester.pumpAndSettle();
        expect(
          find.text('暂无评论信息').hitTestable(),
          comments ? findsNothing : findsOneWidget,
        );
        update(() {
          id = second;
          cid = null;
        });
        await tester.pump();
        if (!cached) {
          expect(find.text('正在加载视频详情…'), findsOneWidget);
          next.complete(detail);
        }
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(VideoScreen)), same(screen));
        final strip = tester.widget<PagingTabStrip<int>>(
          find.byType(PagingTabStrip<int>),
        );
        expect(strip.value, comments ? 1 : 0);
        expect(strip.progress?.value, comments ? 1 : 0);
        expect(
          find.text('暂无评论信息').hitTestable(),
          comments ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'part drag reaches the real intro top and retains player at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        var created = 0;
        var disposed = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(
                _VideoRepository(
                  parts: [
                    for (var i = 0; i < 100; i++)
                      VideoPart(
                        cid: '${i + 1}',
                        page: i + 1,
                        title: '第 $i P',
                        duration: const Duration(minutes: 1),
                      ),
                  ],
                ),
              ),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(related: _manyRelated()),
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  onOpenVideo: (_) {},
                  playerBuilder: (_, _, _) => _TrackedPlayer(
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (findPlaybackInfo('展开视频信息').evaluate().isNotEmpty) {
          togglePlaybackInfo(tester, findPlaybackInfo('展开视频信息'));
          await tester.pumpAndSettle();
        }
        final player = tester.state(find.byType(_TrackedPlayer));
        final outer = tester
            .state<ScrollableState>(_introScrollable())
            .position;
        final list = find
            .descendant(
              of: find.byType(VideoCollectionPanel),
              matching: find.byType(ListView),
            )
            .first;
        final inner = tester
            .state<ScrollableState>(
              find
                  .descendant(of: list, matching: find.byType(Scrollable))
                  .first,
            )
            .position;
        outer.jumpTo(150);
        inner.jumpTo(35);
        await tester.pump();
        await tester.drag(list, const Offset(0, 450));
        await tester.pumpAndSettle();
        expect(outer.pixels, 0);
        expect(inner.pixels, 0);
        expect(tester.state(find.byType(_TrackedPlayer)), same(player));
        expect(created, 1);
        expect(disposed, 0);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
  testWidgets(
    'charging video retains detail and player with an official access action',
    (tester) async {
      final opened = <Uri>[];
      var players = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_GuestAuthController.new),
            videoRepositoryProvider.overrideWithValue(
              const _VideoRepository(
                access: VideoAccess(
                  kind: VideoAccessKind.chargingExclusive,
                  canWatch: false,
                  canPreview: true,
                ),
              ),
            ),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(),
            ),
            externalLinkOpenerProvider.overrideWithValue((uri) async {
              opened.add(uri);
              return true;
            }),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: VideoScreen(
                id: const VideoId('BV1abc123456'),
                playerBuilder: (_, _, _) {
                  players++;
                  return const SizedBox();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('测试视频'), findsOneWidget);
      expect(find.text('充电专属'), findsOneWidget);
      expect(players, greaterThan(0));
      expect(opened, isEmpty);
      final action = find.byKey(const ValueKey('video-access-official'));
      await tester.ensureVisible(action);
      await tester.tap(action);
      await tester.pump();
      expect(
        opened.single.toString(),
        'https://www.bilibili.com/video/BV1abc123456',
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [390.0, 1100.0]) {
    testWidgets('video info swipes retain scroll and player at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var created = 0;
      var disposed = 0;
      final extras = _ExtrasRepository();
      await tester.pumpWidget(
        _relatedCardApp(
          _RelatedCardOperations(),
          onOpen: () {},
          extras: extras,
          playerBuilder: (_, _, _) => _TrackedPlayer(
            onCreate: () => created++,
            onDispose: () => disposed++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final pager = find.byKey(const ValueKey('video-info-swipe'));
      final player = tester.state(find.byType(_TrackedPlayer));
      final playerRect = tester.getRect(find.byType(_TrackedPlayer));
      final intro = tester.state<ScrollableState>(_introScrollable()).position;
      intro.jumpTo(intro.maxScrollExtent);
      await tester.pumpAndSettle();
      final offset = intro.pixels;
      final pageWidth = tester.getSize(pager).width;
      final drag = await tester.startGesture(tester.getCenter(pager));
      await drag.moveBy(Offset(-pageWidth * .3, 0));
      await tester.pump();
      await tester.pump();
      final strip = tester.widget<PagingTabStrip<int>>(
        find.byType(PagingTabStrip<int>),
      );
      expect(strip.value, 0);
      expect(strip.progress?.value, inExclusiveRange(0, 1));
      expect(extras.commentPages, isEmpty);
      expect(tester.getRect(find.byType(_TrackedPlayer)), playerRect);
      await drag.moveBy(Offset(-pageWidth * .35, 0));
      await drag.up();
      await tester.pumpAndSettle();
      expect(find.text('暂无评论信息').hitTestable(), findsOneWidget);
      await tester.drag(pager, Offset(pageWidth * .7, 0));
      await tester.pumpAndSettle();
      expect(intro.pixels, offset);
      expect(tester.state(find.byType(_TrackedPlayer)), same(player));
      expect(created, 1);
      expect(disposed, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('video title, BV ID, and expanded description support copying', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const id = VideoId('BV1abc123456');
    var created = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          theme: BiliTheme.light().copyWith(platform: TargetPlatform.windows),
          home: Scaffold(
            body: VideoScreen(
              id: id,
              playerBuilder: (_, _, _) =>
                  _TrackedPlayer(onCreate: () => created++, onDispose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(await selectAndCopyText(tester, find.text('测试视频')), '测试视频');
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    final bvid = find.text(id.value);
    expect(await selectAndCopyText(tester, bvid), id.value);
    expect(await selectAndCopyText(tester, find.text('测试简介')), '测试简介');
    expect(await selectAndCopyText(tester, bvid, touch: true), id.value);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('测试简介'), findsNothing);
    expect(created, 1);
    expect(tester.takeException(), isNull);
  });

  setUpAll(() async {
    if (!const bool.fromEnvironment('VIDEO_TAGS_PREVIEW') &&
        const String.fromEnvironment('WATCH_LATER_PAGE_PREVIEW_CASE').isEmpty) {
      return;
    }
    await loadDouyinSansTestFont();
    await (FontLoader(
      'BiliIcons',
    )..addFont(rootBundle.load('assets/fonts/biliicon.ttf'))).load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets('queue toggles retain author state and player at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final authors = _QueueAuthors();
      final session = PlaybackSession(
        engine: CardFakeEngine(),
        repository: _UnusedPlaybackRepository(),
        progress: _UnusedProgressStore(),
        accountScope: () => 'user:7',
      );
      addTearDown(session.close);
      var playerCreates = 0;
      var playerBuilds = 0;
      var playerDisposes = 0;
      final queue = WatchLaterQueue(
        id: 'author-retention',
        scope: 'user:7',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(
            video: VideoSummary(
              id: const VideoId('BV1abc123456'),
              title: '队列视频',
              coverUrl: '',
              author: 'UP',
              duration: const Duration(minutes: 1),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_QueueSignedInAuth.new),
            videoRepositoryProvider.overrideWithValue(
              const _VideoRepository(authorMid: '42', includeCollection: false),
            ),
            videoAuthorRepositoryProvider.overrideWithValue(authors),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(related: _manyRelated()),
            ),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: VideoScreen(
                id: const VideoId('BV1abc123456'),
                queue: queue,
                playerBuilder: (_, _, _) {
                  playerBuilds++;
                  return _TrackedPlayer(
                    onCreate: () => playerCreates++,
                    onDispose: () => playerDisposes++,
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(authors.reads, 0, reason: 'Details load on first viewing');
      await tester.tap(find.text('稍后再看'));
      await tester.pumpAndSettle();
      expect(authors.reads, 1);
      expect(find.text('7.1万粉丝 · 1.2万获赞'), findsOneWidget);
      expect(find.text('已关注'), findsOneWidget);
      final header = tester.element(find.byType(VideoAuthorHeader));
      final container = ProviderScope.containerOf(header);
      final provider = videoAuthorControllerProvider(const VideoAuthorId('42'));
      final controller = container.read(provider.notifier);
      final scroll = tester.state<ScrollableState>(_introScrollable()).position;
      expect(scroll.maxScrollExtent, greaterThan(50));
      scroll.jumpTo(50);
      await tester.pump();
      final offset = scroll.pixels;
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('稍后再看'));
        await tester.pump();
        final builds = playerBuilds;
        for (var frame = 0; frame < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 40));
          expect(
            playerBuilds,
            builds,
            reason: 'Animation must not rebuild player',
          );
        }
        await tester.pumpAndSettle();
        expect(header.mounted, isTrue);
        expect(container.read(provider.notifier), same(controller));
        expect(authors.reads, 1);
        expect(find.text('已关注'), findsNothing);
        await tester.tap(find.text('稍后再看'));
        await tester.pumpAndSettle();
        expect(authors.reads, 1);
        expect(find.text('7.1万粉丝 · 1.2万获赞'), findsOneWidget);
        expect(find.text('已关注'), findsOneWidget);
        expect(
          tester.state<ScrollableState>(_introScrollable()).position.pixels,
          offset,
        );
      }
      expect(playerCreates, 1);
      expect(playerDisposes, 0);
      expect(authors.cancellation?.isCancelled, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(authors.cancellation?.isCancelled, isTrue);
      expect(playerDisposes, 1);
    });
  }

  test('watch-later additions are newest first and session scoped', () {
    var epoch = 7;
    final registry = WatchLaterQueueRegistry();
    final container = ProviderContainer(
      overrides: [
        watchLaterQueueRegistryProvider.overrideWithValue(registry),
        homeRepositoryProvider.overrideWithValue(_QueueHomeRepository()),
        sessionEpochProvider.overrideWithValue(() => epoch),
      ],
    );
    addTearDown(container.dispose);
    VideoSummary video(int index) => VideoSummary(
      id: VideoId('BV${index}abc123456'),
      title: '视频 $index',
      coverUrl: '',
      author: '',
      duration: Duration.zero,
    );
    final current = video(1);
    final queue = registry.capture(
      scope: 'user:7',
      sessionEpoch: epoch,
      items: [WatchLaterQueueItem(video: current)],
    )!;
    final provider = playbackQueueProvider(queue.id);
    final controller = container.read(provider.notifier);
    controller.onWatchLaterAdded(current.id, video(2));
    final shuffled = VideoQueueSequence.shuffled(
      container.read(provider).queue!,
      current.id,
    );
    controller.onWatchLaterAdded(current.id, video(3));
    final updated = container.read(provider).queue!;
    expect(updated.items.map((item) => item.video.id), [
      video(3).id,
      video(2).id,
      current.id,
    ]);
    expect(
      VideoQueueSequence.reversed.items(updated).map((item) => item.video.id),
      [current.id, video(2).id, video(3).id],
    );
    expect(shuffled.items(updated).map((item) => item.video.id), [
      current.id,
      video(2).id,
      video(3).id,
    ]);
    controller.onWatchLaterAdded(current.id, video(3));
    expect(container.read(provider).queue, same(updated));
    // A removed row can still exist in the snapshot when it is added again.
    controller.onWatchLaterAdded(current.id, video(2));
    final restored = container.read(provider).queue!;
    expect(restored.items.map((item) => item.video.id), [
      video(2).id,
      video(3).id,
      current.id,
    ]);
    epoch++;
    controller.onWatchLaterAdded(current.id, video(4));
    expect(container.read(provider).queue, same(restored));
    expect(registry.peek(queue.id), same(restored));
  });

  for (final (width, reversed) in [
    for (final width in [1100.0, 390.0])
      for (final reversed in [false, true]) (width, reversed),
  ]) {
    testWidgets(
      'adding a related card respects queue order at $width reversed=$reversed',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 850);
        addTearDown(tester.view.reset);
        const current = VideoId('BV1abc123456');
        const related = VideoSummary(
          id: VideoId('BV1xyz123456'),
          aid: '9007199254740997',
          title: '相关推荐视频',
          coverUrl: '',
          author: '推荐UP',
          duration: Duration(minutes: 2),
        );
        const videos = _VideoRepository(includeCollection: false);
        final detail = await videos.loadDetail(
          current,
          cancellation: RequestCancellation(),
        );
        final session = _ProfilePagingSession(detail);
        addTearDown(session.snapshots.dispose);
        final registry = WatchLaterQueueRegistry();
        final queue = registry.capture(
          scope: 'user:7',
          sessionEpoch: 0,
          items: [WatchLaterQueueItem(video: detail.summary)],
        )!;
        final operations = _RelatedQueueOperations();
        final opened = <VideoId>[];
        var created = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              watchLaterQueueRegistryProvider.overrideWithValue(registry),
              playbackSessionProvider.overrideWithValue(session),
              homeRepositoryProvider.overrideWithValue(_QueueHomeRepository()),
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(videos),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(related: [related]),
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoCardInteractionScope(
                  interactions: operations,
                  hoverPlaybackEnabled: false,
                  onNotice: (_, _) {},
                  child: VideoScreen(
                    id: current,
                    initialCid: '2',
                    queue: queue,
                    onOpenQueueVideo: (id, _) => opened.add(id),
                    playerBuilder: (_, _, _) => _TrackedPlayer(
                      onCreate: () => created++,
                      onDispose: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        PlaybackPageCommands commands() => tester.widget<PlaybackPageCommands>(
          find.byType(PlaybackPageCommands),
        );
        if (reversed) {
          await tester.tap(findMaterialTooltip('倒序播放'));
          await tester.pumpAndSettle();
        }
        final cast = commands().castingEpisodes!;
        expect(commands().hasNext, isFalse);
        await tester.tap(find.text('稍后再看'));
        await tester.pumpAndSettle();
        final title = find.text(related.title);
        await tester.ensureVisible(title);
        await tester.pumpAndSettle();
        if (width < 600) {
          await tester.longPress(title);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(ListTile, '稍后再看'));
        } else {
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(100, 100));
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(title));
          await tester.pump();
          await tester.tap(
            find.byKey(const ValueKey('video-card-watch-later')),
          );
          await mouse.moveTo(const Offset(100, 100));
        }
        await tester.pump();
        expect(operations.writtenIds, [related.id]);
        expect(registry.peek(queue.id), same(queue));
        operations.result.complete(WatchLaterResult.added);
        await tester.pumpAndSettle();
        expect(opened, isEmpty);
        expect(session.advances, isEmpty);
        expect(created, 1);
        expect(commands().hasNext, reversed);
        final updated = registry.resolve(
          queue.id,
          scope: queue.scope,
          sessionEpoch: 0,
        )!;
        expect(updated.items.map((item) => item.video.id), [
          related.id,
          current,
        ]);
        expect(updated.items.first.aid, related.aid);
        final next = await cast.next(
          CastMediaRequest(bvid: current.value, cid: '2', quality: 80),
          mode: PlaybackMode.continuous,
          continuousPlayback: true,
          videoContinuation: const VideoContinuation.defaults(),
          isCurrent: () => true,
        );
        expect(next?.request.bvid, reversed ? related.id.value : null);
        await tester.tap(find.text('稍后再看'));
        await tester.pumpAndSettle();
        double rowTop(VideoId id) => tester
            .getTopLeft(find.byKey(ValueKey('watch-later-queue-${id.value}')))
            .dy;
        final currentTop = rowTop(current);
        expect(
          rowTop(related.id),
          reversed ? greaterThan(currentTop) : lessThan(currentTop),
        );
        if (!reversed) {
          await commands().onCompleted?.call();
          expect(opened, isEmpty);
          await tester.tap(findMaterialTooltip('倒序播放'));
          await tester.pumpAndSettle();
          expect(rowTop(related.id), greaterThan(rowTop(current)));
          expect(commands().hasNext, isTrue);
        }
        await commands().onCompleted?.call();
        expect(opened, [related.id]);
        expect(session.advances.single.completed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('watch-later queue occupies sidebar and folds above intro', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final session = PlaybackSession(
      engine: CardFakeEngine(),
      repository: _UnusedPlaybackRepository(),
      progress: _UnusedProgressStore(),
      accountScope: () => 'user:7',
    );
    addTearDown(session.close);
    final queue = WatchLaterQueue(
      id: 'page-preview',
      scope: 'user:7',
      sessionEpoch: 0,
      items: [
        for (var i = 0; i < 58; i++)
          WatchLaterQueueItem(
            video: VideoSummary(
              id: i == 0
                  ? const VideoId('BV1abc123456')
                  : VideoId('BV${i.toString().padLeft(10, '0')}'),
              title: '第 ${i + 1} 条稍后再看视频，标题用于验证两行省略',
              coverUrl: '',
              author: '测试 UP 主',
              duration: const Duration(minutes: 4, seconds: 33),
            ),
            playCountText: '64.5万',
            danmakuCountText: '539',
          ),
      ],
    );
    for (final (name, dark, folded, width, scale) in [
      ('light-expanded', false, false, 1100.0, 1.0),
      ('light-folded', false, true, 1100.0, 1.0),
      ('dark-expanded', true, false, 1100.0, 1.0),
      ('narrow-large', false, false, 360.0, 2.0),
    ]) {
      const previewCase = String.fromEnvironment(
        'WATCH_LATER_PAGE_PREVIEW_CASE',
      );
      if (previewCase.isNotEmpty && previewCase != name) continue;
      tester.view.physicalSize = Size(width, 700);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_GuestAuthController.new),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(),
            ),
          ],
          child: InputTestApp(
            theme: dark ? BiliTheme.dark() : BiliTheme.light(),
            home: Scaffold(
              body: RepaintBoundary(
                key: const ValueKey('watch-later-page-preview'),
                child: MediaQuery(
                  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                  child: VideoScreen(
                    key: ValueKey('queue-page-$name'),
                    id: const VideoId('BV1abc123456'),
                    queue: queue,
                    playerBuilder: (_, _, _) =>
                        const ColoredBox(color: Colors.black),
                    onOpenQueueVideo: (_, _) {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(findPlaybackInfo('收起视频信息'), findsOneWidget);
      if (folded) {
        await tester.tap(find.text('稍后再看'));
        await tester.pumpAndSettle();
        expect(find.text('简介'), findsOneWidget);
      } else {
        expect(
          find.byKey(const ValueKey('watch-later-queue-list')),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull, reason: name);
      if (previewCase == name) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('watch-later-page-preview')),
        );
        final bytes = await tester.runAsync(() async {
          final image = await boundary.toImage();
          final result = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          return result;
        });
        final directory = Directory('build/watch-later-page-preview')
          ..createSync(recursive: true);
        File('${directory.path}/$name.png')
            .writeAsBytesSync(bytes!.buffer.asUint8List());
      }
    }
  });
  testWidgets(
    'favorite queue retains removed watch-later videos and has no delete action',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final home = _QueueHomeRepository();
      final session = PlaybackSession(
        engine: CardFakeEngine(),
        repository: _UnusedPlaybackRepository(),
        progress: _UnusedProgressStore(),
        accountScope: () => home.accountScope,
        sessionEpoch: () => 0,
      );
      addTearDown(session.close);
      final container = ProviderContainer(
        overrides: [
          homeRepositoryProvider.overrideWithValue(home),
          playbackSessionProvider.overrideWithValue(session),
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
      );
      addTearDown(container.dispose);
      final queue = WatchLaterQueue(
        id: 'favorites',
        scope: 'user:7',
        sessionEpoch: 0,
        favoriteTitle: '测试收藏夹',
        items: [
          for (final entry in home.entries)
            WatchLaterQueueItem(
              entryId: entry.id,
              aid: entry.aid,
              video: VideoSummary(
                id: VideoId(entry.bvid!),
                title: entry.title,
                coverUrl: '',
                author: 'UP',
                duration: Duration.zero,
              ),
            ),
        ],
      );
      final opened = <VideoId>[];
      var created = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: InputTestApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: VideoScreen(
                id: const VideoId('BV1abc123456'),
                queue: queue,
                onOpenQueueVideo: (id, _) => opened.add(id),
                playerBuilder: (_, _, _) =>
                    _TrackedPlayer(onCreate: () => created++, onDispose: () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('测试收藏夹'), findsOneWidget);
      expect(find.text('删除'), findsNothing);
      final removal = container
          .read(watchLaterRemovalProvider('user:7').notifier)
          .remove(home.entries[1]);
      home.writes.single.complete();
      await removal;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch-later-queue-BV2abc123456')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('watch-later-queue-BV2abc123456')),
      );
      await tester.pumpAndSettle();
      expect(opened, [const VideoId('BV2abc123456')]);
      await tester.tap(find.text('测试收藏夹'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('watch-later-queue-list')),
        findsNothing,
      );
      expect(created, 1);
      expect(tester.takeException(), isNull);
    },
  );

  for (final outcome in ['success', 'failure', 'uncertain', 'session-change']) {
    testWidgets(
      'watch-later queue deletion handles $outcome without changing player',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 720);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final home = _QueueHomeRepository();
        var epoch = 0;
        final session = PlaybackSession(
          engine: CardFakeEngine(),
          repository: _UnusedPlaybackRepository(),
          progress: _UnusedProgressStore(),
          accountScope: () => home.accountScope,
          sessionEpoch: () => epoch,
        );
        addTearDown(session.close);
        final container = ProviderContainer(
          overrides: [
            homeRepositoryProvider.overrideWithValue(home),
            playbackSessionProvider.overrideWithValue(session),
            sessionEpochProvider.overrideWithValue(() => epoch),
            authControllerProvider.overrideWith(_GuestAuthController.new),
            videoRepositoryProvider.overrideWithValue(_VideoRepository()),
            videoExtrasRepositoryProvider.overrideWithValue(
              _ExtrasRepository(),
            ),
          ],
        );
        addTearDown(container.dispose);
        final queries = [
          for (final section in HomeChannel.watchLater.sections)
            (
              channel: HomeChannel.watchLater,
              section: section,
              scope: 'user:7',
              folderId: null,
            ),
        ];
        for (final query in queries) {
          container.listen(homeControllerProvider(query), (_, _) {});
          await container
              .read(homeControllerProvider(query).notifier)
              .refresh();
        }
        final queue = WatchLaterQueue(
          id: 'remove-test',
          scope: 'user:7',
          sessionEpoch: 0,
          items: [
            for (final entry in home.entries)
              WatchLaterQueueItem(
                entryId: entry.id,
                aid: entry.aid,
                video: VideoSummary(
                  id: VideoId(entry.bvid ?? ''),
                  title: entry.title,
                  coverUrl: '',
                  author: '测试 UP',
                  duration: const Duration(minutes: 1),
                ),
              ),
          ],
        );
        final opened = <VideoId>[];
        var created = 0, disposed = 0;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: InputTestApp(
              builder: AppNoticeHost.builder,
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  queue: queue,
                  onOpenQueueVideo: (id, _) => opened.add(id),
                  playerBuilder: (_, _, _) => _TrackedPlayer(
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final player = tester.state(find.byType(_TrackedPlayer));
        final currentDelete = find.byKey(
          const ValueKey('watch-later-queue-remove-BV1abc123456'),
        );
        final targetDelete = find.byKey(
          const ValueKey('watch-later-queue-remove-BV2abc123456'),
        );
        final targetRow = find.byKey(
          const ValueKey('watch-later-queue-BV2abc123456'),
        );
        expect(currentDelete, findsNothing);
        await tester.tap(targetDelete);
        await tester.pump();
        expect(home.writes, hasLength(1));
        expect(home.removed.single.id, 'original-entry-2');
        expect(home.removed.single.aid, '9007199254740993');
        expect(tester.widget<TextButton>(targetDelete).onPressed, isNull);
        expect(targetRow, findsOneWidget);
        expect(opened, isEmpty);
        switch (outcome) {
          case 'success':
            home.writes.single.complete();
          case 'failure':
            home.writes.single.completeError(
              const AppFailure(AppFailureKind.network, '删除失败'),
            );
          case 'uncertain':
            home.writes.single.completeError(const UnknownWriteOutcome());
          case 'session-change':
            epoch++;
            container.invalidate(watchLaterRemovalProvider);
            expect(home.tokens.single.isCancelled, isTrue);
            home.writes.single.complete();
        }
        await tester.pumpAndSettle();
        expect(tester.state(find.byType(_TrackedPlayer)), same(player));
        expect(created, 1);
        expect(disposed, 0);
        expect(opened, isEmpty);
        for (final query in queries) {
          expect(
            container
                .read(homeControllerProvider(query))
                .items
                .requireValue
                .length,
            outcome == 'success' ? 2 : 3,
          );
        }
        if (outcome == 'success') {
          expect(targetRow, findsNothing);
          expect(find.text('1/2'), findsOneWidget);
          expect(find.text('已从稍后再看删除'), findsOneWidget);
          // Selection uses the latest filtered queue, even before the route changes.
          final panel = tester.widget<WatchLaterQueuePanel>(
            find.byType(WatchLaterQueuePanel),
          );
          panel.onSelect(const VideoId('BV2abc123456'));
          expect(opened, isEmpty);
          await tester.tap(
            find.byKey(const ValueKey('watch-later-queue-BV3abc123456')),
          );
          expect(opened, [const VideoId('BV3abc123456')]);
        } else if (outcome != 'session-change') {
          expect(targetRow, findsOneWidget);
          expect(
            find.text(outcome == 'failure' ? '删除失败' : '删除结果暂时无法确认，请刷新稍后再看列表核对'),
            findsOneWidget,
          );
          if (outcome == 'uncertain') {
            await tester.tap(targetDelete);
            await tester.pump();
            expect(home.writes, hasLength(2));
            expect(tester.widget<TextButton>(targetDelete).onPressed, isNull);
            home.writes.last.complete();
            await tester.pumpAndSettle();
            expect(targetRow, findsNothing);
            expect(tester.state(find.byType(_TrackedPlayer)), same(player));
            expect(opened, isEmpty);
          }
        } else {
          expect(find.text('已从稍后再看删除'), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final width in [360.0, 1100.0]) {
    testWidgets(
      'description and tags default to collapsed and toggle together at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const tag = 'Flutter & Dart/中文+测试';
        final extras = _ExtrasRepository(
          tags: const [tag, '编程', '教程', '跨平台开发'],
        );
        String? searched;
        var created = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoExtrasRepositoryProvider.overrideWithValue(extras),
            ],
            child: InputTestApp(
              theme: BiliTheme.light(),
              builder: (context, child) => RepaintBoundary(
                key: const ValueKey('video-tags-preview'),
                child: child ?? const SizedBox.shrink(),
              ),
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  onSearchTag: (value) => searched = value,
                  playerBuilder: (_, _, _) => _TrackedPlayer(
                    onCreate: () => created++,
                    onDispose: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('测试简介'), findsNothing);
        expect(find.text('标签'), findsNothing);
        expect(find.widgetWithText(ActionChip, tag), findsNothing);
        expect(find.text('展开'), findsOneWidget);
        expect(extras.tagRequests, 0);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        expect(extras.tagRequests, 1);
        expect(find.text('测试简介'), findsOneWidget);
        expect(find.text('标签'), findsOneWidget);
        await tester.ensureVisible(find.widgetWithText(ActionChip, tag));
        await tester.tap(find.widgetWithText(ActionChip, tag));
        expect(searched, tag);
        await _tagsSnapshot(tester, width >= 1000 ? 'wide' : 'narrow');
        await tester.ensureVisible(find.text('收起'));
        await tester.tap(find.text('收起'));
        await tester.pumpAndSettle();
        expect(find.text('测试简介'), findsNothing);
        expect(find.text('标签'), findsNothing);
        expect(find.widgetWithText(ActionChip, tag), findsNothing);
        tester.view.physicalSize = Size(width >= 1000 ? 360 : 1100, 800);
        await tester.pumpAndSettle();
        expect(findPlaybackInfo('收起视频信息'), findsOneWidget);
        expect(find.text('测试简介'), findsNothing);
        expect(find.text('标签'), findsNothing);
        await tester.tap(find.text('展开'));
        await tester.pump();
        expect(find.text('正在加载标签…'), findsNothing);
        await tester.pumpAndSettle();
        expect(find.text('测试简介'), findsOneWidget);
        expect(find.text('标签'), findsOneWidget);
        expect(extras.tagRequests, 1);
        expect(created, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [360.0, 1100.0]) {
    testWidgets(
      'tags survive collapse while loading and release on video change at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const firstId = VideoId('BV1abc123456');
        const secondId = VideoId('BV2abc123456');
        final id = ValueNotifier(firstId);
        addTearDown(id.dispose);
        final requests =
            <
              ({
                VideoId id,
                RequestCancellation signal,
                Completer<List<String>> result,
              })
            >[];
        final extras = _ExtrasRepository(
          onLoadTags: (id, signal) {
            final result = Completer<List<String>>();
            requests.add((id: id, signal: signal, result: result));
            return result.future;
          },
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoExtrasRepositoryProvider.overrideWithValue(extras),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: id,
                  builder: (_, id, _) => VideoScreen(
                    id: id,
                    playerBuilder: (_, _, _) => const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(requests, isEmpty);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        expect(requests, hasLength(1));
        final first = requests.single;
        expect(first.id, firstId);
        await tester.tap(find.text('收起'));
        await tester.pumpAndSettle();
        expect(first.signal.isCancelled, isFalse);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        expect(requests, hasLength(1));
        await tester.tap(find.text('收起'));
        await tester.pumpAndSettle();
        first.result.complete(['保留的标签']);
        await tester.pumpAndSettle();
        await tester.tap(find.text('展开'));
        await tester.pump();
        expect(find.text('正在加载标签…'), findsNothing);
        expect(find.widgetWithText(ActionChip, '保留的标签'), findsOneWidget);
        expect(requests, hasLength(1));
        await tester.pumpAndSettle();

        id.value = secondId;
        await tester.pumpAndSettle();
        expect(first.signal.isCancelled, isTrue);
        expect(requests, hasLength(1));
        expect(find.text('保留的标签'), findsNothing);
        await tester.tap(find.text('展开'));
        await tester.pumpAndSettle();
        expect(requests, hasLength(2));
        final second = requests.last;
        expect(second.id, secondId);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(second.signal.isCancelled, isTrue);
        second.result.complete(['关闭后返回的标签']);
        await tester.pumpAndSettle();
        expect(find.text('关闭后返回的标签'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    for (final failed in [false, true]) {
      testWidgets(
        'collapsed tags retain ${failed ? 'failure until explicit retry' : 'empty result'} at $width',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final extras = _ExtrasRepository(
            onLoadTags: (_, _) async {
              if (failed) {
                throw const AppFailure(AppFailureKind.network, '网络不可用');
              }
              return const [];
            },
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authControllerProvider.overrideWith(_GuestAuthController.new),
                videoRepositoryProvider.overrideWithValue(_VideoRepository()),
                videoExtrasRepositoryProvider.overrideWithValue(extras),
              ],
              child: InputTestApp(
                home: Scaffold(
                  body: VideoScreen(
                    id: const VideoId('BV1abc123456'),
                    playerBuilder: (_, _, _) => const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('展开'));
          await tester.pumpAndSettle();
          expect(extras.tagRequests, 1);
          await tester.tap(find.text('收起'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('展开'));
          await tester.pump();
          expect(find.text('正在加载标签…'), findsNothing);
          await tester.pumpAndSettle();
          expect(extras.tagRequests, 1);
          expect(find.text('标签'), findsNothing);
          if (failed) {
            await tester.ensureVisible(find.text('标签加载失败，点击重试'));
            await tester.tap(find.text('标签加载失败，点击重试'));
            await tester.pumpAndSettle();
            expect(extras.tagRequests, 2);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final reducedMotion in [false, true]) {
      testWidgets(
        'description transition at $width reducedMotion=$reducedMotion',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          const id = VideoId('BV1abc123456');
          final container = ProviderContainer(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(tags: const ['Flutter']),
              ),
            ],
          );
          addTearDown(container.dispose);
          var created = 0;
          var playerBuilds = 0;
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: InputTestApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: reducedMotion),
                  child: child!,
                ),
                home: Scaffold(
                  body: VideoScreen(
                    id: id,
                    playerBuilder: (_, _, _) {
                      playerBuilds++;
                      return _TrackedPlayer(
                        onCreate: () => created++,
                        onDispose: () {},
                      );
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(container.exists(videoTagsProvider(id)), isFalse);
          final description = find.text('测试简介');
          final bvid = find.text(id.value);
          expect(bvid, findsNothing);
          final transition = find
              .ancestor(of: description, matching: find.byType(SizeTransition))
              .first;

          await tester.tap(find.text('展开'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 55));
          final builds = playerBuilds;
          final openingHeight = tester.getSize(transition).height;
          await tester.pumpAndSettle();
          final expandedHeight = tester.getSize(transition).height;
          expect(openingHeight, greaterThan(0));
          expect(
            openingHeight,
            reducedMotion ? expandedHeight : lessThan(expandedHeight),
          );
          expect(playerBuilds, builds);
          expect(
            find.descendant(of: transition, matching: bvid),
            findsOneWidget,
          );
          expect(find.widgetWithText(ActionChip, 'Flutter'), findsOneWidget);

          await tester.tap(find.text('收起'));
          await tester.pump();
          if (!reducedMotion) {
            await tester.pump(const Duration(milliseconds: 55));
            expect(tester.getSize(transition).height, greaterThan(0));
            expect(tester.getSize(transition).height, lessThan(expandedHeight));
            final pointer = tester.widget<IgnorePointer>(
              find
                  .ancestor(
                    of: description,
                    matching: find.byType(IgnorePointer),
                  )
                  .first,
            );
            expect(pointer.ignoring, isTrue);
            expect(container.exists(videoTagsProvider(id)), isTrue);

            // Reverse an unfinished collapse without duplicating content.
            await tester.tap(find.text('展开'));
            await tester.pump();
            final reversingHeight = tester.getSize(transition).height;
            await tester.pump(const Duration(milliseconds: 40));
            expect(
              tester.getSize(transition).height,
              greaterThan(reversingHeight),
            );
            expect(description, findsOneWidget);
            await tester.pumpAndSettle();
            await tester.tap(find.text('收起'));
            await tester.pump();
          } else {
            expect(description, findsNothing);
          }
          await tester.pumpAndSettle();
          expect(description, findsNothing);
          expect(bvid, findsNothing);
          expect(find.widgetWithText(ActionChip, 'Flutter'), findsNothing);
          expect(container.exists(videoTagsProvider(id)), isTrue);
          expect(created, 1);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const SizedBox.shrink(),
            ),
          );
          await tester.pumpAndSettle();
          expect(container.exists(videoTagsProvider(id)), isFalse);
        },
      );
    }
  }

  testWidgets('listening uses half the narrow page and restores video height', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = PlaybackLayoutSessionFake();
    addTearDown(session.dispose);
    var created = 0;
    var disposed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackSessionProvider.overrideWithValue(session),
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              playerBuilder: (context, _, _) {
                ProviderScope.containerOf(context)
                    .read(playbackSessionProvider);
                return _TrackedPlayer(
                  onCreate: () => created++,
                  onDispose: () => disposed++,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 390 * 9 / 16);
    await session.setAudioOnly(true);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 400);
    tester.view.physicalSize = const Size(480, 660);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 330);
    tester.view.physicalSize = const Size(1100, 800);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 800);
    tester.view.physicalSize = const Size(390, 800);
    await session.setAudioOnly(false);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 390 * 9 / 16);
    expect(created, 1);
    expect(disposed, 0);
    expect(tester.takeException(), isNull);
  });

  for (final initialSize in [const Size(480, 660), const Size(1100, 800)]) {
    testWidgets(
      'video info defaults to expanded at ${initialSize.width} and retains user choice',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = initialSize;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var created = 0;
        var disposed = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              authControllerProvider.overrideWith(_GuestAuthController.new),
              videoRepositoryProvider.overrideWithValue(_VideoRepository()),
              videoExtrasRepositoryProvider.overrideWithValue(
                _ExtrasRepository(),
              ),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: VideoScreen(
                  id: const VideoId('BV1abc123456'),
                  playerBuilder: (_, _, _) => _TrackedPlayer(
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('简介'), findsOneWidget);
        expect(find.text('评论'), findsOneWidget);
        expect(findPlaybackInfo('收起视频信息'), findsOneWidget);
        expect(
          tester.getSize(find.byType(_TrackedPlayer)).height,
          initialSize.width >= 1000
              ? initialSize.height
              : initialSize.width * 9 / 16,
        );
        await tester.tap(find.text('评论'));
        await tester.pumpAndSettle();
        for (final width in [699.0, 700.0, 999.0, 1000.0, 1100.0, 480.0]) {
          tester.view.physicalSize = Size(width, 660);
          await tester.pumpAndSettle();
          expect(find.text('暂无评论信息'), findsOneWidget);
          expect(findPlaybackInfo('收起视频信息'), findsOneWidget);
          expect(
            tester.getSize(find.byType(_TrackedPlayer)).height,
            width >= 1000 ? 660 : width * 9 / 16,
          );
        }
        tester.view.physicalSize = const Size(1000, 660);
        await tester.pumpAndSettle();
        togglePlaybackInfo(tester, findPlaybackInfo('收起视频信息'));
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(_TrackedPlayer)),
          const Size(1000, 660),
        );
        for (final width in [1100.0, 480.0]) {
          tester.view.physicalSize = Size(width, 660);
          await tester.pumpAndSettle();
          expect(find.text('评论'), findsNothing);
          expect(findPlaybackInfo('展开视频信息'), findsOneWidget);
          expect(tester.getSize(find.byType(_TrackedPlayer)), Size(width, 660));
        }
        final commands = tester.widget<PlaybackPageCommands>(
          find.byType(PlaybackPageCommands),
        );
        commands.toggleInfo();
        await tester.pumpAndSettle();
        expect(find.text('暂无评论信息'), findsOneWidget);
        expect(findPlaybackInfo('收起视频信息'), findsOneWidget);
        expect(tester.getSize(find.byType(_TrackedPlayer)).height, 270);
        expect(created, 1);
        expect(disposed, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'long collection stays bounded and current nested parts stay in one card',
    (tester) async {
      final base = await _VideoRepository().loadDetail(
        const VideoId('BV1abc123456'),
        cancellation: RequestCancellation(),
      );
      VideoPart? selected;
      final video = VideoDetail(
        summary: base.summary,
        description: base.description,
        parts: base.parts,
        collection: VideoCollection(
          id: '1',
          title: '长合集',
          playCount: 12340000,
          entries: List.generate(
            40,
            (index) => VideoCollectionEntry(
              id: index == 9
                  ? base.summary.id
                  : VideoId('BV${index.toString().padLeft(10, '0')}'),
              title: '合集第${index + 1}集',
              parts: const [],
              duration: const Duration(seconds: 326),
            ),
          ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authControllerProvider.overrideWith(_GuestAuthController.new),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 356,
                  child: VideoCollectionPanel(
                    video: video,
                    selected: base.parts.first,
                    onSelectPart: (part) => selected = part,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('(10/40)'), findsOneWidget);
      expect(find.text('1234.0万播放'), findsOneWidget);
      expect(find.text('视频选集 · 2 P'), findsNothing);
      final tile = find
          .ancestor(of: find.text('合集第10集'), matching: find.byType(Material))
          .first;
      await tester.tap(
        find.descendant(of: tile, matching: findMaterialTooltip('展开分 P')),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('P2 第二集'));
      await tester.tap(find.text('P2 第二集'));
      expect(selected?.cid, '2');
      expect(
        tester.getSize(find.byType(VideoCollectionPanel)).height,
        lessThan(390),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('video subtabs load lazily and retain the player', (
    tester,
  ) async {
    final extras = _ExtrasRepository();
    var created = 0;
    VideoSummary? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(extras),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              onOpenVideo: (video) => opened = video,
              playerBuilder: (_, _, _) =>
                  _TrackedPlayer(onCreate: () => created++, onDispose: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(extras.relatedRequests, 1);
    expect(extras.commentPages, isEmpty);
    await tester.ensureVisible(find.text('评论'));
    await tester.tap(find.text('评论'));
    await tester.pumpAndSettle();
    expect(find.text('暂无评论信息'), findsOneWidget);
    expect(find.text('选集'), findsNothing);
    await tester.tap(find.text('简介').first);
    await tester.pumpAndSettle();
    expect(find.text('推荐'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('相关推荐视频'),
      150,
      scrollable: _introScrollable(),
    );
    expect(find.text('相关推荐视频'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('video-info-separator-intro')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('video-info-separator-collection')),
      findsOneWidget,
    );
    expect(extras.relatedRequests, 1);
    await tester.ensureVisible(find.text('相关推荐视频'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('相关推荐视频'));
    expect(opened?.id.value, 'BV1xyz123456');
    expect(created, 1);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(VideoScreen)),
    );
    container.invalidate(videoDetailProvider(const VideoId('BV1abc123456')));
    await tester.pumpAndSettle();
    expect(created, 1);
    await tester.ensureVisible(find.text('视频选集 · 2 P'));
    await tester.tap(find.text('视频选集 · 2 P'));
    await tester.pumpAndSettle();
    expect(find.text('第二集'), findsNothing);
    expect(find.text('相关推荐视频'), findsOneWidget);
    await tester.ensureVisible(find.text('评论'));
    await tester.tap(find.text('评论'));
    await tester.pumpAndSettle();
    expect(find.text('暂无评论信息'), findsOneWidget);
    expect(created, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'related videos scroll behind the gesture area and clear it at the end',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
        bottom: 34,
      );
      addTearDown(tester.view.reset);
      final operations = _RelatedCardOperations();
      addTearDown(() => unawaited(operations.previews.close()));
      await tester.pumpWidget(
        _relatedCardApp(
          operations,
          extras: _ExtrasRepository(related: _manyRelated()),
          onOpen: () {},
        ),
      );
      await tester.pumpAndSettle();
      final scroll = _introScrollable();
      expect(tester.getRect(scroll).bottom, 844);
      await tester.scrollUntilVisible(
        find.text('推荐视频 39'),
        500,
        scrollable: scroll,
      );
      await tester.drag(scroll, const Offset(0, -200));
      await tester.pumpAndSettle();
      final last = find.byType(HorizontalVideoCard).last;
      expect(tester.getRect(last).bottom, closeTo(844 - 34 - 12 - 10, .01));
      expect(last.hitTestable(), findsOneWidget);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
  for (final size in [const Size(1100, 800), const Size(480, 800)]) {
    testWidgets('related videos build lazily and retain player at $size', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final operations = _RelatedCardOperations();
      addTearDown(() => unawaited(operations.previews.close()));
      var created = 0;
      var disposed = 0;
      await tester.pumpWidget(
        _relatedCardApp(
          operations,
          extras: _ExtrasRepository(related: _manyRelated()),
          onOpen: () {},
          playerBuilder: (_, _, _) => _TrackedPlayer(
            onCreate: () => created++,
            onDispose: () => disposed++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(VideoCardCover).evaluate().length, lessThan(20));
      expect(find.byType(HorizontalVideoCard), findsWidgets);
      expect(find.text('推荐视频 39'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('推荐视频 39'),
        500,
        scrollable: _introScrollable(),
      );
      expect(find.text('推荐视频 0'), findsNothing);
      expect(find.byType(VideoCardCover).evaluate().length, lessThan(20));
      final position = tester
          .state<ScrollableState>(_introScrollable())
          .position;
      final offset = position.pixels;
      await tester.ensureVisible(find.text('评论'));
      await tester.tap(find.text('评论'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('简介'));
      await tester.pumpAndSettle();
      expect(position.pixels, closeTo(offset, .01));
      expect(find.text('推荐视频 39'), findsOneWidget);
      expect(created, 1);
      expect(disposed, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('wheel scrolling cancels preview and idle hover resumes it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final operations = _RelatedCardOperations();
    addTearDown(() => unawaited(operations.previews.close()));
    await tester.pumpWidget(
      _relatedCardApp(
        operations,
        extras: _ExtrasRepository(related: _manyRelated()),
        smoothScrolling: true,
        onOpen: () {},
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('推荐视频 0'),
      100,
      scrollable: _introScrollable(),
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 100));
    addTearDown(mouse.removePointer);
    final location = tester.getCenter(
      find.byWidgetPredicate(
        (widget) =>
            widget is VideoCardCover &&
            widget.video.id == const VideoId('BV0000000000'),
      ),
    );
    await mouse.moveTo(location);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 210));
    await tester.pump();
    expect(operations.reads, 1);
    final engine = operations.engines.single;
    final token = operations.token;
    final position = tester.state<ScrollableState>(_introScrollable()).position;
    final start = position.pixels;
    for (var frame = 0; frame < 192; frame++) {
      if (frame % 6 == 0) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: location,
            scrollDelta: const Offset(0, 25),
          ),
        );
      }
      await tester.pump(const Duration(milliseconds: 16));
      expect(operations.reads, 1, reason: 'No new preview while rolling');
      for (final cover in tester.widgetList<AnimatedScale>(
        find.byKey(const ValueKey('video-card-cover-scale')),
      )) {
        expect(cover.scale, 1, reason: 'No hover scale while rolling');
      }
    }
    expect(position.pixels - start, greaterThan(700));
    expect(token?.isCancelled, true);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(engine.disposals, 1);
    await tester.pumpAndSettle();
    expect(position.isScrollingNotifier.value, false);
    await tester.pump(const Duration(milliseconds: 210));
    await tester.pump();
    expect(operations.reads, 2);
    expect(operations.engines, hasLength(2));
    expect(find.byKey(const ValueKey('video-card-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final pendingOpen in [false, true]) {
    testWidgets(
      'related eviction releases ${pendingOpen ? 'pending' : 'playing'} preview once',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final operations = _RelatedCardOperations(
          opening: pendingOpen ? Completer<void>() : null,
        );
        addTearDown(() => unawaited(operations.previews.close()));
        await tester.pumpWidget(
          _relatedCardApp(
            operations,
            extras: _ExtrasRepository(related: _manyRelated()),
            onOpen: () {},
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('推荐视频 0'),
          100,
          scrollable: _introScrollable(),
        );
        final first = find.byWidgetPredicate(
          (widget) =>
              widget is VideoCardCover &&
              widget.video.id == const VideoId('BV0000000000'),
        );
        final state = tester.state<State<VideoCardCover>>(first);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(100, 100));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(find.text('推荐视频 0')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 210));
        await tester.pump();
        final token = operations.token;
        final engine = operations.engines.single;
        tester.state<ScrollableState>(_introScrollable()).position.jumpTo(3000);
        await tester.pump();
        await mouse.moveTo(const Offset(100, 100));
        await tester.pump(const Duration(milliseconds: 150));
        expect(state.mounted, false);
        expect(token?.isCancelled, true);
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        expect(engine.disposals, 1);
        operations.opening?.complete();
        await tester.pump(const Duration(milliseconds: 400));
        expect(engine.disposals, 1);
        expect(operations.reads, 1);
        expect(find.byKey(const ValueKey('video-card-preview')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  for (final width in [480.0, 1100.0]) {
    testWidgets(
      'related author opens space and highlights only its name at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final operations = _RelatedCardOperations();
        addTearDown(() => unawaited(operations.previews.close()));
        var opened = 0;
        var created = 0;
        final openedUsers = <UserId>[];
        await tester.pumpWidget(
          _relatedCardApp(
            operations,
            extras: _ExtrasRepository(
              related: const [
                VideoSummary(
                  id: VideoId('BV1xyz123456'),
                  title: '相关推荐视频',
                  coverUrl: '',
                  author: '推荐UP',
                  authorId: UserId('123'),
                  duration: Duration(minutes: 2),
                ),
              ],
            ),
            onOpen: () => opened++,
            onOpenUser: openedUsers.add,
            playerBuilder: (_, _, _) =>
                _TrackedPlayer(onCreate: () => created++, onDispose: () {}),
          ),
        );
        await tester.pumpAndSettle();
        final author = find.text('推荐UP');
        await tester.ensureVisible(author);
        await tester.pumpAndSettle();
        final theme = Theme.of(tester.element(author));
        final originalColor = tester.widget<Text>(author).style?.color;
        final authorLink = find
            .ancestor(of: author, matching: find.byType(InkWell))
            .first;
        expect(tester.getRect(authorLink), tester.getRect(author));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(0, 0));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(author));
        await tester.pump();
        expect(
          tester.widget<Text>(author).style?.color,
          theme.colorScheme.primary,
        );
        expect(
          tester.widget<Text>(find.text('相关推荐视频')).style?.color,
          theme.textTheme.titleSmall?.color,
        );
        expect(
          tester.widget<InkWell>(authorLink).hoverColor,
          Colors.transparent,
        );
        await tester.tap(author);
        expect(openedUsers, [const UserId('123')]);
        expect(opened, 0);

        final badge = find
            .ancestor(of: author, matching: find.byType(Row))
            .first;
        final icon = find
            .descendant(of: badge, matching: find.byType(Icon))
            .first;
        await mouse.moveTo(tester.getCenter(icon));
        await tester.pump();
        expect(tester.widget<Text>(author).style?.color, originalColor);
        await tester.tap(icon);
        expect(opened, 1);
        expect(openedUsers, [const UserId('123')]);

        await mouse.moveTo(const Offset(0, 0));
        Focus.of(tester.element(author)).requestFocus();
        await tester.pump();
        expect(
          tester.widget<Text>(author).style?.color,
          theme.colorScheme.primary,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump();
        expect(openedUsers, [const UserId('123'), const UserId('123')]);
        expect(opened, 1);
        await tester.tap(find.text('相关推荐视频'));
        expect(opened, 2);
        expect(created, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (authorId, provideNavigation) in [
    (null, true),
    (const UserId('0'), true),
    (const UserId('invalid'), true),
    (const UserId('123'), false),
  ]) {
    testWidgets(
      'related author without a usable space link ($authorId, $provideNavigation)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1100, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final operations = _RelatedCardOperations();
        addTearDown(() => unawaited(operations.previews.close()));
        var opened = 0;
        final openedUsers = <UserId>[];
        await tester.pumpWidget(
          _relatedCardApp(
            operations,
            extras: _ExtrasRepository(
              related: [
                VideoSummary(
                  id: const VideoId('BV1xyz123456'),
                  title: '相关推荐视频',
                  coverUrl: '',
                  author: '推荐UP',
                  authorId: authorId,
                  duration: const Duration(minutes: 2),
                ),
              ],
            ),
            onOpen: () => opened++,
            onOpenUser: provideNavigation ? openedUsers.add : null,
          ),
        );
        await tester.pumpAndSettle();
        final author = find.text('推荐UP');
        await tester.ensureVisible(author);
        await tester.pumpAndSettle();
        final originalColor = tester.widget<Text>(author).style?.color;
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: const Offset(0, 0));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(author));
        await tester.pump();
        expect(tester.widget<Text>(author).style?.color, originalColor);
        await tester.tap(author);
        expect(openedUsers, isEmpty);
        expect(opened, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('related title tooltip only shows truncated names on hover', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final operations = _RelatedCardOperations();
    addTearDown(() => unawaited(operations.previews.close()));
    const videos = [
      VideoSummary(
        id: VideoId('BV0000000000'),
        title:
            '相关推荐视频的完整长标题需要在鼠标悬停时显示，'
            '超出两行的这部分内容也必须完整展示，不能继续被省略',
        coverUrl: '',
        author: '推荐UP',
        duration: Duration(minutes: 2),
      ),
      VideoSummary(
        id: VideoId('BV0000000001'),
        title: '短标题',
        coverUrl: '',
        author: '推荐UP',
        duration: Duration(minutes: 2),
      ),
    ];
    var opened = 0;
    await tester.pumpWidget(
      _relatedCardApp(
        operations,
        extras: _ExtrasRepository(related: videos),
        onOpen: () => opened++,
      ),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 100));
    addTearDown(mouse.removePointer);
    for (final video in videos) {
      final title = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.maxLines == 2 &&
            widget.data == video.title,
      );
      await tester.ensureVisible(title);
      await tester.pumpAndSettle();
      final overflowing = video == videos.first;
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: title, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, overflowing);
      expect(
        findMaterialTooltip(video.title),
        overflowing ? findsOneWidget : findsNothing,
      );
      await mouse.moveTo(tester.getCenter(title));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is RichText && widget.text.toPlainText() == video.title,
        ),
        overflowing ? findsNWidgets(2) : findsOneWidget,
      );
      await tester.tap(title);
      await mouse.moveTo(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(opened, 2);
  });

  testWidgets(
    'related card previews from title hover and adds without opening',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final operations = _RelatedCardOperations();
      addTearDown(() => unawaited(operations.previews.close()));
      final notices = <String>[];
      var opened = 0;
      var created = 0;
      var disposed = 0;
      await tester.pumpWidget(
        _relatedCardApp(
          operations,
          onNotice: notices.add,
          onOpen: () => opened++,
          playerBuilder: (_, _, _) => _TrackedPlayer(
            onCreate: () => created++,
            onDispose: () => disposed++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('相关推荐视频'));
      final cover = find.byType(VideoCardCover);
      final card = find
          .ancestor(of: cover, matching: find.byType(InkWell))
          .first;
      final counts = find.descendant(of: card, matching: find.byType(Wrap));
      expect(
        tester.getRect(counts).bottom,
        closeTo(tester.getRect(cover).bottom, .01),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(100, 100));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.text('相关推荐视频')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(operations.reads, 0);
      expect(findMaterialTooltip('添加稍后再看'), findsOneWidget);
      expect(
        tester
            .widget<AnimatedScale>(
              find.byKey(const ValueKey('video-card-cover-scale')),
            )
            .scale,
        1.05,
      );
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pump();
      expect(operations.reads, 1);
      expect(operations.previewId, const VideoId('BV1xyz123456'));
      expect(operations.previewCid, '42');
      expect(
        find.byKey(const ValueKey('fake-card-video-surface')),
        findsOneWidget,
      );
      final engine = operations.engines.single;
      expect(engine.options?.play, true);
      expect(engine.options?.volume, 0);
      engine.advance(const Duration(seconds: 8));
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(const ValueKey('video-card-preview-progress')),
            )
            .value,
        .4,
      );
      await mouse.moveTo(tester.getCenter(find.byType(VideoCardCover)));
      await tester.pump(const Duration(milliseconds: 250));
      expect(operations.reads, 1);
      await tester.tap(find.byKey(const ValueKey('video-card-watch-later')));
      await tester.pump();
      expect(operations.writtenIds, [const VideoId('BV1xyz123456')]);
      expect(opened, 0);
      expect(notices, ['已加入稍后再看']);
      expect(findMaterialTooltip('已加入稍后再看'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('video-card-watch-later')));
      expect(operations.writtenIds, hasLength(1));
      await mouse.moveTo(const Offset(100, 100));
      await tester.pump();
      expect(operations.token?.isCancelled, true);
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(engine.disposals, 1);
      expect(find.byKey(const ValueKey('video-card-preview')), findsNothing);
      await tester.tap(find.text('相关推荐视频'));
      expect(opened, 1);
      expect(created, 1);
      expect(disposed, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('related card keyboard add and hidden sidebar cancel previews', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final operations = _RelatedCardOperations();
    addTearDown(() => unawaited(operations.previews.close()));
    var opened = 0;
    await tester.pumpWidget(
      _relatedCardApp(operations, onOpen: () => opened++),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('相关推荐视频'));
    for (
      var i = 0;
      i < 20 && findMaterialTooltip('添加稍后再看').evaluate().isEmpty;
      i++
    ) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(findMaterialTooltip('添加稍后再看'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(operations.writtenIds, [const VideoId('BV1xyz123456')]);
    expect(operations.reads, 0);
    expect(opened, 0);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 100));
    addTearDown(mouse.removePointer);
    Future<void> hoverRelated() async {
      await mouse.moveTo(const Offset(100, 100));
      await mouse.moveTo(tester.getCenter(find.text('相关推荐视频')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 210));
      await tester.pump();
      expect(find.byKey(const ValueKey('video-card-preview')), findsOneWidget);
    }

    await hoverRelated();
    await tester.tap(find.text('评论'));
    await tester.pump();
    expect(operations.token?.isCancelled, true);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(operations.engines.last.disposals, 1);
    await tester.tap(find.text('简介'));
    await tester.pumpAndSettle();
    await hoverRelated();
    togglePlaybackInfo(tester, findPlaybackInfo('收起视频信息'));
    await tester.pump();
    expect(operations.token?.isCancelled, true);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(operations.engines.last.disposals, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collection parts navigate with cid and collapse independently', (
    tester,
  ) async {
    VideoId? openedId;
    String? openedCid;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              onOpenVideoPart: (id, cid) {
                openedId = id;
                openedCid = cid;
              },
              playerBuilder: (_, _, _) => const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(findMaterialTooltip('展开分 P'));
    await tester.tap(findMaterialTooltip('展开分 P'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('P2 合集第二 P'));
    await tester.tap(find.text('P2 合集第二 P'));
    expect(openedId, const VideoId('BV1xyz123456'));
    expect(openedCid, '44');
    await tester.ensureVisible(find.text('测试合集'));
    await tester.tap(find.text('测试合集'));
    await tester.pumpAndSettle();
    expect(find.text('P2 合集第二 P'), findsNothing);
    expect(find.text('第二集'), findsOneWidget);
    await tester.ensureVisible(find.text('测试合集'));
    await tester.tap(find.text('测试合集'));
    await tester.pumpAndSettle();
    expect(find.text('P2 合集第二 P'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('selecting a part sends that part to the player slot', (
    tester,
  ) async {
    VideoPart? selectedPart;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              onPartChanged: (part) => selectedPart = part,
              playerBuilder: (context, detail, part) =>
                  Center(child: Text('播放 ${part.title}')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('播放 第一集'), findsOneWidget);
    await tester.ensureVisible(find.text('第二集'));
    await tester.tap(find.text('第二集'));
    await tester.pumpAndSettle();
    expect(find.text('播放 第二集'), findsOneWidget);
    expect(selectedPart?.title, '第二集');
  });

  testWidgets('retained fullscreen commands use the latest selected part', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              playerBuilder: (_, _, part) => Text('播放 ${part.title}'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final commands = tester.widget<PlaybackPageCommands>(
      find.byType(PlaybackPageCommands),
    );
    commands.nextPart();
    await tester.pumpAndSettle();
    expect(find.text('播放 第二集'), findsOneWidget);
    commands.previousPart();
    await tester.pumpAndSettle();
    expect(find.text('播放 第一集'), findsOneWidget);
    commands.nextPart();
    await tester.pumpAndSettle();
    expect(find.text('播放 第二集'), findsOneWidget);
  });

  testWidgets('changing between wide and narrow layouts retains player state', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var created = 0;
    var disposed = 0;
    var infoCreated = 0;
    var infoDisposed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authControllerProvider.overrideWith(_GuestAuthController.new),
          videoRepositoryProvider.overrideWithValue(_VideoRepository()),
          videoExtrasRepositoryProvider.overrideWithValue(_ExtrasRepository()),
        ],
        child: InputTestApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: Scaffold(
            body: VideoScreen(
              id: const VideoId('BV1abc123456'),
              menuBuilder: (_, _, _) => SizedBox(
                width: 24,
                height: 24,
                child: _TrackedPlayer(
                  onCreate: () => infoCreated++,
                  onDispose: () => infoDisposed++,
                ),
              ),
              playerBuilder: (context, detail, part) => _TrackedPlayer(
                onCreate: () => created++,
                onDispose: () => disposed++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(created, 1);
    final infoElement = tester.element(find.byType(Material).first);
    togglePlaybackInfo(tester, findPlaybackInfo('收起视频信息'));
    await tester.pumpAndSettle();
    expect(created, 1);
    expect(disposed, 0);
    togglePlaybackInfo(tester, findPlaybackInfo('展开视频信息'));
    await tester.pumpAndSettle();
    expect(created, 1);
    expect(disposed, 0);
    expect(infoElement.mounted, isTrue);
    tester.view.physicalSize = const Size(400, 800);
    await tester.pumpAndSettle();
    expect(created, 1);
    expect(disposed, 0);
    expect(infoCreated, 1);
    expect(infoDisposed, 0);
    expect(tester.takeException(), isNull);
  });
}

final class _GuestAuthController extends AuthController {
  @override
  AuthState build() => const AuthState();
}

final class _QueueSignedInAuth extends AuthController {
  @override
  AuthState build() => const AuthState(status: AuthStatus.signedIn, mid: '7');
}

final class _QueueAuthors extends Fake implements VideoAuthorRepository {
  int reads = 0;
  RequestCancellation? cancellation;
  @override
  String get accountScope => 'user:7';
  @override
  int get sessionEpoch => 0;
  @override
  Future<VideoAuthor> load(VideoAuthorId id, RequestCancellation token) async {
    reads++;
    cancellation = token;
    return const VideoAuthor(
      following: true,
      followerCount: 70700,
      likeCount: 12345,
    );
  }
}

Widget _relatedCardApp(
  _RelatedCardOperations operations, {
  required VoidCallback onOpen,
  ValueChanged<UserId>? onOpenUser,
  ValueChanged<String>? onNotice,
  VideoPlayerBuilder? playerBuilder,
  VideoExtrasRepository? extras,
  bool smoothScrolling = false,
}) => ProviderScope(
  overrides: [
    authControllerProvider.overrideWith(_GuestAuthController.new),
    videoRepositoryProvider.overrideWithValue(_VideoRepository()),
    videoExtrasRepositoryProvider.overrideWithValue(
      extras ?? _ExtrasRepository(),
    ),
  ],
  child: InputTestApp(
    theme: smoothScrolling
        ? BiliTheme.light().copyWith(platform: TargetPlatform.windows)
        : null,
    home: Scaffold(
      body: VideoCardInteractionScope(
        interactions: operations,
        onNotice: (_, message) => onNotice?.call(message),
        child: ScrollConfiguration(
          behavior: smoothScrolling
              ? const SmoothScrollBehavior()
              : const MaterialScrollBehavior(),
          child: VideoScreen(
            id: const VideoId('BV1abc123456'),
            onOpenVideo: (_) => onOpen(),
            onOpenUser: onOpenUser,
            playerBuilder: playerBuilder ?? (_, _, _) => const SizedBox(),
          ),
        ),
      ),
    ),
  ),
);

final class _RelatedCardOperations implements VideoCardOperations {
  _RelatedCardOperations({this.opening});
  final Completer<void>? opening;
  final engines = <CardFakeEngine>[];
  late final previews = VideoCardPreviewPlayback(
    createEngine: () {
      final engine = CardFakeEngine()..opening = opening;
      engines.add(engine);
      return engine;
    },
  );
  int reads = 0;
  VideoId? previewId;
  String? previewCid;
  RequestCancellation? token;
  final writtenIds = <VideoId>[];

  @override
  Future<VideoCardPreviewSession?> preview(
    VideoId id,
    RequestCancellation cancellation, {
    String? cid,
  }) {
    reads++;
    previewId = id;
    previewCid = cid;
    token = cancellation;
    return previews.start(cardPreviewMedia(), cancellation);
  }

  @override
  Future<WatchLaterResult> addWatchLater(VideoId id) async {
    writtenIds.add(id);
    return WatchLaterResult.added;
  }

  @override
  bool isAdded(VideoId id) => writtenIds.contains(id);
}

final class _RelatedQueueOperations extends _RelatedCardOperations
    implements VideoCardWatchLaterToggle {
  final result = Completer<WatchLaterResult>();

  @override
  Stream<VideoId> get watchLaterChanges => const Stream.empty();
  @override
  bool isWatchLaterBusy(VideoId id) => false;
  @override
  Future<bool> refreshWatchLater() async => true;
  @override
  Future<WatchLaterResult> addWatchLater(VideoId id) {
    writtenIds.add(id);
    return result.future;
  }

  @override
  Future<WatchLaterResult> removeWatchLater(VideoId id) =>
      throw UnimplementedError();
}

final class _ProfilePagingRepository extends Fake implements ProfileRepository {
  _ProfilePagingRepository({this.expectedFolderId});
  final String? expectedFolderId;
  @override
  String get accountScope => 'user:7';
  @override
  int get sessionEpoch => 0;
  final pending = Completer<ProfilePage>();
  int reads = 0;
  RequestCancellation? cancellation;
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
  }) {
    expect(id, const UserId('7'));
    expect(
      section,
      expectedFolderId == null ? ProfileSection.videos : ProfileSection.folders,
    );
    expect(folderId, expectedFolderId);
    expect(page, 2);
    this.cancellation = cancellation;
    reads++;
    return pending.future;
  }
}

final class _HomeQueuePagingRepository extends Fake implements HomeRepository {
  _HomeQueuePagingRepository(this.delegate);
  final _ProfilePagingRepository delegate;
  @override
  String get accountScope => delegate.accountScope;
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    expect(query.channel, HomeChannel.favorites);
    expect(cursor, '42');
    final result = await delegate.loadEntries(
      const UserId('7'),
      ProfileSection.folders,
      page: page,
      folderId: query.folderId,
      cancellation: cancellation,
    );
    return HomePage([
      for (final entry in result.items)
        HomeEntry(
          id: entry.id,
          kind: HomeEntryKind.video,
          title: entry.title,
          bvid: entry.video?.id.value,
        ),
    ], hasMore: result.hasMore);
  }
}

final class _ProfilePagingSession extends Fake
    with ChangeNotifier
    implements PlaybackSession {
  _ProfilePagingSession(this.detail);
  @override
  bool get isResolving => false;
  @override
  String? get error => null;
  @override
  bool get audioOnly => false;
  @override
  final VideoDetail detail;
  @override
  VideoPart get part => detail.parts.last;
  @override
  String Function() get accountScope =>
      () => 'user:7';
  @override
  int Function() get sessionEpoch =>
      () => 0;
  @override
  int get sourceGeneration => 1;
  @override
  PlaybackMode get playbackMode => PlaybackMode.continuous;
  @override
  VideoContinuation get videoContinuation => const VideoContinuation.defaults();
  @override
  bool get canContinueVideo => true;
  @override
  int playbackModeRevision = 0;
  @override
  final snapshots = ValueNotifier(
    const PlaybackSnapshot(phase: PlaybackPhase.ended, generation: 1),
  );
  final advances = <({VideoId id, bool completed})>[];
  @override
  void discardNextVideo() {}
  @override
  bool prepareNextVideo(
    VideoId id,
    String cid, {
    required VideoId nextId,
    String? nextCid,
    bool completed = false,
    bool useAutoPlay = false,
  }) {
    advances.add((id: nextId, completed: completed));
    return true;
  }
}

final class _UnusedPlaybackRepository extends Fake
    implements PlaybackRepository {}

final class _UnusedProgressStore extends Fake
    implements PlaybackProgressStore {}

final class _QueueHomeRepository
    implements HomeRepository, HomeWatchLaterRepository {
  @override
  String get accountScope => 'user:7';
  final entries = [
    for (var i = 1; i <= 3; i++)
      HomeEntry(
        id: 'original-entry-$i',
        aid: i == 2 ? '9007199254740993' : '$i',
        bvid: 'BV${i}abc123456',
        title: '队列视频 $i',
        kind: HomeEntryKind.video,
      ),
  ];
  final writes = <Completer<void>>[];
  final removed = <HomeEntry>[];
  final tokens = <RequestCancellation>[];

  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async => HomePage(entries, hasMore: false);

  @override
  Future<void> removeWatchLater(
    HomeEntry entry, {
    required String scope,
    required RequestCancellation cancellation,
  }) {
    removed.add(entry);
    tokens.add(cancellation);
    final write = Completer<void>();
    writes.add(write);
    return write.future;
  }
}

Future<void> _tagsSnapshot(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('VIDEO_TAGS_PREVIEW')) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('video-tags-preview')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) throw StateError('Preview encoding failed');
    await Directory('build/video-tags-preview').create(recursive: true);
    await File('build/video-tags-preview/$name.png')
        .writeAsBytes(bytes.buffer.asUint8List());
    image.dispose();
  });
}

final class _TrackedPlayer extends StatefulWidget {
  const _TrackedPlayer({required this.onCreate, required this.onDispose});

  final VoidCallback onCreate;
  final VoidCallback onDispose;

  @override
  State<_TrackedPlayer> createState() => _TrackedPlayerState();
}

final class _TrackedPlayerState extends State<_TrackedPlayer> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

final class _VideoRepository implements VideoRepository {
  const _VideoRepository({
    this.access = const VideoAccess(),
    this.parts,
    this.authorMid,
    this.includeCollection = true,
  });
  final VideoAccess access;
  final List<VideoPart>? parts;
  final String? authorMid;
  final bool includeCollection;
  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async => VideoDetail(
    summary: VideoSummary(
      access: access,
      id: id,
      title: '测试视频',
      coverUrl: '',
      author: 'UP',
      duration: Duration(minutes: 6),
    ),
    authorMid: authorMid,
    description: '测试简介',
    collection: !includeCollection
        ? null
        : VideoCollection(
            id: '1',
            title: '测试合集',
            entries: [
              VideoCollectionEntry(
                id: VideoId('BV1xyz123456'),
                title: '合集视频',
                parts: [
                  VideoPart(
                    cid: '33',
                    page: 1,
                    title: '合集第一 P',
                    duration: Duration(minutes: 1),
                  ),
                  VideoPart(
                    cid: '44',
                    page: 2,
                    title: '合集第二 P',
                    duration: Duration(minutes: 1),
                  ),
                ],
              ),
            ],
          ),
    parts:
        parts ??
        [
          VideoPart(
            cid: '1',
            page: 1,
            title: '第一集',
            duration: Duration(minutes: 3),
          ),
          VideoPart(
            cid: '2',
            page: 2,
            title: '第二集',
            duration: Duration(minutes: 3),
          ),
        ],
  );
}

final class _ExtrasRepository implements VideoExtrasRepository {
  _ExtrasRepository({this.tags = const [], this.related, this.onLoadTags});
  final List<String> tags;
  final List<VideoSummary>? related;
  final Future<List<String>> Function(VideoId, RequestCancellation)? onLoadTags;
  int relatedRequests = 0;
  int tagRequests = 0;
  final List<int> commentPages = [];
  @override
  Future<List<String>> loadTags(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async {
    tagRequests++;
    return onLoadTags?.call(id, cancellation) ?? tags;
  }

  @override
  Future<List<VideoSummary>> loadRelated(
    VideoId id, {
    required RequestCancellation cancellation,
  }) async {
    relatedRequests++;
    return related ??
        const [
          VideoSummary(
            id: VideoId('BV1xyz123456'),
            title: '相关推荐视频',
            coverUrl: '',
            author: '推荐UP',
            duration: Duration(minutes: 2),
            previewCid: '42',
          ),
        ];
  }

  @override
  Future<VideoCommentsPage> loadComments(
    VideoId id, {
    required int page,
    required RequestCancellation cancellation,
  }) async {
    commentPages.add(page);
    return VideoCommentsPage(
      comments: [
        VideoComment(
          id: '$page',
          author: '用户',
          avatarUrl: '',
          message: '评论第$page页',
          likeCount: 2,
        ),
      ],
      hasMore: page == 1,
    );
  }
}

Finder _introScrollable() => find
    .descendant(
      of: find.byKey(const ValueKey('video-intro-scroll')),
      matching: find.byType(Scrollable),
    )
    .first;

List<VideoSummary> _manyRelated() => [
  for (var i = 0; i < 40; i++)
    VideoSummary(
      id: VideoId('BV${i.toString().padLeft(10, '0')}'),
      title: '推荐视频 $i',
      coverUrl: '',
      author: 'UP 主',
      duration: const Duration(minutes: 2),
      previewCid: '${i + 100}',
    ),
];
