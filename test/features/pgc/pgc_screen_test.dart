import '../../support/material_tooltip_finder.dart';
import '../../support/television_test_host.dart';
import '../../support/television_playback_host.dart';

import 'package:bilisail/core/presentation/page_back_scope.dart';

import '../../support/input_test_app.dart';
import '../../support/playback_layout_session_fake.dart';

import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/casting.dart';

import '../../support/text_selection.dart';

import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:bilisail/shared/ui/paging_tab_strip.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/pgc/application/pgc_controller.dart';
import 'package:bilisail/features/pgc/application/pgc_follow_controller.dart';
import 'package:bilisail/features/pgc/domain/pgc_repository.dart';
import 'package:bilisail/features/pgc/presentation/pgc_episode_panel.dart';
import 'package:bilisail/features/pgc/presentation/pgc_screen.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/domain/shortcut_settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/playback_info_finder.dart';
import '../../support/pgc_follow_fake.dart';

final _season = PgcSeason(
  id: const PgcSeasonId('s1'),
  title: '测试番剧',
  description: '剧集简介内容',
  relatedSeasons: const [
    PgcSeasonSummary(id: PgcSeasonId('s1'), title: '测试番剧'),
    PgcSeasonSummary(id: PgcSeasonId('s2'), title: '测试番剧续作'),
  ],
  episodes: const [
    PgcEpisode(
      id: PgcEpisodeId('e1'),
      title: '第 1 集',
      longTitle: '开始',
      bvid: 'BV1ab411c7mD',
      cid: '101',
    ),
    PgcEpisode(
      id: PgcEpisodeId('e2'),
      title: '第 2 集',
      longTitle: '继续',
      bvid: 'BV1cd411c7mD',
      cid: '102',
    ),
    PgcEpisode(
      id: PgcEpisodeId('e3'),
      title: '第 3 集',
      available: false,
      permissionText: '会员专享',
    ),
  ],
);

void main() {
  testWidgets(
    'TV PGC details skip static text and reach episodes before related seasons',
    (tester) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = _Auth();
      final details = ValueNotifier(false);
      final back = PageBackController();
      addTearDown(auth.dispose);
      addTearDown(details.dispose);
      addTearDown(back.dispose);
      final selections = <String>[];
      await tester.pumpWidget(
        televisionPlaybackHost(
          ProviderScope(
            overrides: [
              pgcRepositoryProvider.overrideWithValue(_Repo()),
              authRepositoryProvider.overrideWithValue(auth),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: PgcScreen(
                  seasonId: 's1',
                  commentsBuilder: (_, _, _) => const SizedBox(),
                  onOpenSeason: (_) =>
                      fail('Focusing episodes must not open a related season'),
                  autoCollapseSidebar: true,
                  onEpisodeChanged: (episode) =>
                      selections.add(episode.episodeId),
                  playerBuilder: (_, _, episode) =>
                      Text('画面 ${episode.episodeId}'),
                ),
              ),
            ),
          ),
          details: details,
          back: back,
        ),
      );
      await tester.pumpAndSettle();
      final player = tester.element(find.text('画面 e1'));
      details.value = true;
      await tester.pumpAndSettle();
      expect(tester.element(find.text('画面 e1')), same(player));
      Future<void> move(LogicalKeyboardKey key, String label) async {
        await pressRemote(tester, key);
        expect(
          Focus.of(tester.element(find.text(label))).hasFocus,
          isTrue,
          reason: 'Expected focus on $label after ${key.keyLabel}',
        );
      }

      const down = LogicalKeyboardKey.arrowDown;
      const up = LogicalKeyboardKey.arrowUp;
      await move(down, '简介');
      await move(down, '正片');
      await move(down, _season.episodes.first.displayTitle);
      await move(up, '正片');
      await pressRemote(tester, up); // Episode view toggle.
      await move(up, '展开');
      await move(up, '追番');
      await move(down, '展开');
      await pressRemote(tester);
      expect(find.text('收起'), findsOneWidget);
      await pressRemote(tester, down); // Episode view toggle.
      await move(down, '正片');
      await move(down, _season.episodes.first.displayTitle);
      await move(down, _season.episodes[1].displayTitle);
      expect(tester.element(find.text('画面 e1')), same(player));
      expect(selections, isEmpty);
      await pressRemote(tester);
      expect(selections, ['e2']);
      expect(back.goBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('画面 e2'), findsOneWidget);
      expect(find.text('返回画面'), findsNothing);
    },
  );

  testWidgets(
    'PGC cast advances from the remote episode without changing local selection',
    (tester) async {
      final auth = _Auth();
      addTearDown(auth.dispose);
      final localSelections = <String>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(_Repo()),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                onEpisodeChanged: (episode) =>
                    localSelections.add(episode.episodeId),
                playerBuilder: (_, _, episode) =>
                    Text('本地播放 ${episode.episodeId}'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final commands = tester.widget<PlaybackPageCommands>(
        find.byType(PlaybackPageCommands),
      );
      final episodes = commands.castingEpisodes!;
      const request = CastMediaRequest(
        episodeId: 'e1',
        seasonId: 's1',
        cid: '101',
        quality: 64,
      );
      Future<String?> next(CastMediaRequest current) async =>
          (await episodes.next(
            current,
            mode: PlaybackMode.continuous,
            continuousPlayback: true,
            continuousRelatedPlayback: true,
            isCurrent: () => true,
          ))?.request.episodeId;

      expect(episodes.canPick(request), isTrue);
      expect(await next(request), 'e2');
      expect(
        episodes.titleFor(
          const CastMediaRequest(episodeId: 'e2', cid: null, quality: 64),
        ),
        '测试番剧 · 第 2 集 继续',
      );
      expect(
        await next(
          const CastMediaRequest(
            episodeId: 'e2',
            seasonId: 's1',
            cid: '102',
            quality: 64,
          ),
        ),
        isNull,
      );
      expect(find.text('本地播放 e1'), findsOneWidget);
      expect(localSelections, isEmpty);
    },
  );

  testWidgets('course player switches lessons and stops at a locked lesson', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 920);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final course = PgcSeason(
      id: _season.id,
      title: '法语入门',
      course: true,
      instructor: '李老师',
      episodes: _season.episodes,
    );
    final auth = _Auth();
    addTearDown(auth.dispose);
    final layout = ValueNotifier(const ResponsiveLayoutSettings.defaults());
    addTearDown(layout.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          courseRepositoryProvider.overrideWithValue(_Repo()..value = course),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: ValueListenableBuilder(
            valueListenable: layout,
            builder: (context, value, child) =>
                ResponsiveLayoutScope(settings: value, child: child!),
            child: Scaffold(
              body: PgcScreen(
                course: true,
                episodeId: 'e1',
                playerBuilder: (_, _, episode) =>
                    Text('播放 ${episode.episodeId}'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('讲师 · 李老师'), findsOneWidget);
    expect(find.text('播放 e1'), findsOneWidget);
    expect(find.textContaining('课程目录'), findsOneWidget);
    expect(course.commentTarget(course.episodes.first)?.type.value, 33);
    expect(course.commentTarget(course.episodes.first)?.oid, 'e1');
    await tester.tap(find.byKey(const ValueKey('pgc-episode-e2')));
    await tester.pumpAndSettle();
    expect(find.text('播放 e2'), findsOneWidget);
    final pager = find.byKey(const ValueKey('pgc-info-swipe'));
    final episodes = tester.state(find.byType(PgcEpisodePanel));
    for (final width in [300.0, 420.0]) {
      layout.value = layout.value.copyWith(playbackSidebarWidth: width);
      await tester.pumpAndSettle();
      expect(tester.getSize(pager).width, width);
      expect(tester.state(find.byType(PgcEpisodePanel)), same(episodes));
      expect(find.text('播放 e2'), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('pgc-episode-e3')));
    await tester.pumpAndSettle();
    expect(find.text('播放 e2'), findsNothing);
    expect(find.text('会员专享'), findsWidgets);
  });

  testWidgets('custom PGC layout threshold switches without replacing player', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final layout = ValueNotifier(const ResponsiveLayoutSettings.defaults());
    addTearDown(layout.dispose);
    final auth = _Auth();
    addTearDown(auth.dispose);
    var created = 0, disposed = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(_Repo()),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: ValueListenableBuilder(
            valueListenable: layout,
            builder: (context, value, child) =>
                ResponsiveLayoutScope(settings: value, child: child!),
            child: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                playerBuilder: (_, _, episode) => _TrackedPlayer(
                  title: episode.displayTitle,
                  onCreate: () => created++,
                  onDispose: () => disposed++,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(_TrackedPlayer));
    expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
    layout.value = ResponsiveLayoutSettings(playbackSideBySideWidth: 900);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
    expect(tester.getSize(find.byType(_TrackedPlayer)).width, 520);
    final episodes = tester.state(find.byType(PgcEpisodePanel));
    final description = find.text(_season.description);
    expect(tester.widget<Text>(description).maxLines, 2);
    layout.value = layout.value.copyWith(playbackSidebarWidth: 300);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).width, 600);
    layout.value = layout.value.copyWith(
      playbackSidebarWidth: 420,
      playbackSplitStyles: {PlaybackSplitPage.pgc: PlaybackSplitStyle.below},
    );
    await tester.pumpAndSettle();
    final player = find.byType(_TrackedPlayer);
    expect(tester.getSize(player), const Size(480, 270));
    expect(
      tester.getTopLeft(find.text('测试番剧').first).dy,
      greaterThanOrEqualTo(270),
    );
    expect(tester.getTopLeft(find.text('选集')).dx, greaterThanOrEqualTo(480));
    expect(tester.state(find.byType(PgcEpisodePanel)), same(episodes));
    expect(tester.widget<Text>(description).maxLines, isNull);
    tester.view.physicalSize = const Size(899, 800);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(description).maxLines, 2);
    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(description).maxLines, isNull);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    togglePlaybackInfo(tester, findPlaybackInfo('收起影视信息'));
    await tester.pumpAndSettle();
    expect(tester.getSize(player), const Size(900, 800));
    togglePlaybackInfo(tester, findPlaybackInfo('展开影视信息'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(description).maxLines, 2);
    tester
        .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
        .toggleDescription!();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(description).maxLines, isNull);
    tester.view.physicalSize = const Size(899, 800);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
    expect(tester.widget<Text>(description).maxLines, isNull);
    layout.value = const ResponsiveLayoutSettings.defaults();
    tester.view.physicalSize = const Size(900, 800);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
    expect(tester.state(find.byType(_TrackedPlayer)), same(state));
    expect(created, 1);
    expect(disposed, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'episode entry follows its resolved season without recreating playback',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _Auth()
        ..emit(const AuthState(status: AuthStatus.signedIn, mid: '7'));
      addTearDown(auth.dispose);
      final follows = PgcFollowFake();
      var builds = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            pgcRepositoryProvider.overrideWithValue(_Repo()),
            pgcFollowRepositoryProvider.overrideWithValue(follows),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                episodeId: 'e2',
                playerBuilder: (_, _, episode) {
                  builds++;
                  return Text('播放 ${episode.episodeId}');
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('播放 e2'), findsOneWidget);
      expect(follows.reads, [const PgcSeasonId('s1')]);
      final button = find.byKey(const ValueKey('pgc-follow-button'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('已追番'), findsOneWidget);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(follows.writes, [
        (const PgcSeasonId('s1'), true),
        (const PgcSeasonId('s1'), false),
      ]);
      expect(builds, 1);
      expect(find.text('播放 e2'), findsOneWidget);
      follows.followed = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(find.text('已追番'), findsOneWidget);
      expect(follows.reads, hasLength(2));
      expect(follows.writes, hasLength(2));
      expect(builds, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('portrait PGC shares expansion and scroll collapse with video', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = _Auth();
    final session = PlaybackLayoutSessionFake();
    addTearDown(auth.dispose);
    addTearDown(session.dispose);
    session.snapshots.value = session.snapshots.value.copyWith(
      videoDimensions: const VideoDimensions(1080, 1920),
    );
    var creates = 0;
    var disposes = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackSessionProvider.overrideWithValue(session),
          pgcRepositoryProvider.overrideWithValue(_Repo()),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              episodeId: 'e1',
              playerBuilder: (context, _, episode) {
                ProviderScope.containerOf(context)
                    .read(playbackSessionProvider);
                return _TrackedPlayer(
                  title: episode.title,
                  onCreate: () => creates++,
                  onDispose: () => disposes++,
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final player = tester.state(find.byType(_TrackedPlayer));
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 520);
    await tester.dragFrom(const Offset(150, 720), const Offset(0, -380));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(_TrackedPlayer)).height, 390 * 9 / 16);
    expect(tester.state(find.byType(_TrackedPlayer)), same(player));
    expect(creates, 1);
    expect(disposes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'listening uses half the PGC page without recreating its player',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = _Auth();
      final session = PlaybackLayoutSessionFake();
      addTearDown(auth.dispose);
      addTearDown(session.dispose);
      var creates = 0;
      var disposes = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            pgcRepositoryProvider.overrideWithValue(_Repo()),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                episodeId: 'e1',
                playerBuilder: (context, _, episode) {
                  ProviderScope.containerOf(context)
                      .read(playbackSessionProvider);
                  return _TrackedPlayer(
                    title: episode.title,
                    onCreate: () => creates++,
                    onDispose: () => disposes++,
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
      await session.setAudioOnly(false);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(_TrackedPlayer)).height, 270);
      expect(creates, 1);
      expect(disposes, 0);
      expect(tester.takeException(), isNull);
    },
  );
  for (final (comments, width) in [
    for (final comments in [false, true])
      for (final width in [390.0, 1200.0]) (comments, width),
  ]) {
    testWidgets(
      'PGC default comments=$comments retains manual choice at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final auth = _Auth();
        addTearDown(auth.dispose);
        final repo = _Repo();
        var seasonId = 's1';
        var episodeId = 'e1';
        var preference = comments;
        var created = 0;
        var disposed = 0;
        late StateSetter update;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pgcRepositoryProvider.overrideWithValue(repo),
              authRepositoryProvider.overrideWithValue(auth),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) {
                    update = setState;
                    return PgcScreen(
                      seasonId: seasonId,
                      episodeId: episodeId,
                      defaultShowComments: preference,
                      playerBuilder: (_, _, episode) => _TrackedPlayer(
                        title: episode.title,
                        onCreate: () => created++,
                        onDispose: () => disposed++,
                      ),
                      commentsBuilder: (_, _, _) => const Text('默认评论内容'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        int? selectedTab() => tester
            .widget<PagingTabStrip<int>>(find.byType(PagingTabStrip<int>))
            .value;
        expect(selectedTab(), comments ? 1 : 0);
        expect(
          find.text('默认评论内容').hitTestable(),
          comments ? findsOneWidget : findsNothing,
        );
        await tester.tap(
          find.byKey(ValueKey('pgc-tab-${comments ? '简介' : '评论'}')),
        );
        await tester.pumpAndSettle();
        update(() {
          preference = !comments;
          episodeId = 'e2';
        });
        await tester.pumpAndSettle();
        update(() => preference = comments);
        await tester.pumpAndSettle();
        expect(selectedTab(), comments ? 0 : 1);
        expect(created, 1);
        expect(disposed, 0);
        repo.value = PgcSeason(
          id: const PgcSeasonId('s2'),
          title: '下一部作品',
          episodes: _season.episodes,
        );
        update(() => seasonId = 's2');
        await tester.pumpAndSettle();
        expect(selectedTab(), comments ? 1 : 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'PGC without a comments tab keeps intro when default is comments',
    (tester) async {
      final auth = _Auth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(_Repo()),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                defaultShowComments: true,
                playerBuilder: (_, _, _) => const SizedBox(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('评论'), findsNothing);
      expect(
        tester
            .widget<PagingTabStrip<int>>(find.byType(PagingTabStrip<int>))
            .value,
        0,
      );
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [390.0, 1200.0]) {
    testWidgets('series stay lazy and local controls retain player at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _Auth();
      addTearDown(auth.dispose);
      final repo = _Repo()
        ..value = PgcSeason(
          id: _season.id,
          title: _season.title,
          description: '剧集简介内容。' * 10,
          episodes: _season.episodes,
          relatedSeasons: [
            for (var i = 0; i < 100; i++)
              PgcSeasonSummary(id: PgcSeasonId('r$i'), title: '系列 $i'),
          ],
        );
      var playerBuilds = 0;
      PgcSeasonSummary? opened;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                playerBuilder: (_, _, episode) {
                  playerBuilds++;
                  return Text('player ${episode.episodeId}');
                },
                commentsBuilder: (_, _, _) => const Text('评论内容'),
                onOpenSeason: (season) => opened = season,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
      final tiles = find.byWidgetPredicate(
        (widget) =>
            widget is InkWell &&
            widget.key is ValueKey<String> &&
            (widget.key as ValueKey<String>).value.startsWith('pgc-related-'),
      );
      expect(tiles.evaluate().length, lessThan(25));
      expect(find.byKey(const ValueKey('pgc-related-r99')), findsNothing);
      final list = find.byKey(
        const ValueKey('pgc-related-list'),
        skipOffstage: false,
      );
      final delegate = tester.widget<SliverList>(list).delegate;
      final before = playerBuilds;
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(playerBuilds, before);
      expect(tester.widget<SliverList>(list).delegate, same(delegate));
      await tester.tap(find.byKey(const ValueKey('pgc-tab-评论')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pgc-tab-简介')));
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      expect(playerBuilds, before);
      if (width >= 1000) {
        togglePlaybackInfo(tester, findPlaybackInfo('收起影视信息'));
        await tester.pumpAndSettle();
        togglePlaybackInfo(tester, findPlaybackInfo('展开影视信息'));
        await tester.pumpAndSettle();
      }
      expect(playerBuilds, before);
      final intro = tester
          .widget<CustomScrollView>(find.byKey(const ValueKey('pgc-intro')))
          .controller!;
      intro.jumpTo(intro.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tiles.evaluate().length, lessThan(25));
      expect(find.byKey(const ValueKey('pgc-related-r0')), findsNothing);
      final last = find.byKey(const ValueKey('pgc-related-r99'));
      await tester.ensureVisible(last);
      await tester.tap(last);
      expect(opened?.id, const PgcSeasonId('r99'));
      intro.jumpTo(0);
      await tester.pumpAndSettle();
      expect(find.text('收起'), findsOneWidget);
      expect(playerBuilds, before);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('cached player still receives inherited theme changes', (
    tester,
  ) async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    final theme = ValueNotifier(Colors.blue);
    addTearDown(theme.dispose);
    final page = PgcScreen(
      seasonId: 's1',
      playerBuilder: (context, _, _) => Text(
        'player-theme',
        style: TextStyle(color: Theme.of(context).colorScheme.primary),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(_Repo()),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: ValueListenableBuilder<Color>(
          valueListenable: theme,
          builder: (_, color, _) => MaterialApp(
            theme: ThemeData(colorScheme: ColorScheme.light(primary: color)),
            home: Scaffold(body: page),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('player-theme')).style?.color,
      Colors.blue,
    );
    theme.value = Colors.red;
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text('player-theme')).style?.color,
      Colors.red,
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in [390.0, 1200.0]) {
    testWidgets(
      'episode drag reaches the real intro top and retains player at $width',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final repo = _Repo()
          ..value = PgcSeason(
            id: _season.id,
            title: _season.title,
            description: _season.description,
            episodes: [
              for (var i = 0; i < 100; i++)
                PgcEpisode(
                  id: PgcEpisodeId('e$i'),
                  title: '第 $i 集',
                  bvid: 'BV1ab411c7mD',
                  cid: '${i + 1}',
                ),
            ],
            relatedSeasons: [
              for (var i = 0; i < 20; i++)
                PgcSeasonSummary(id: PgcSeasonId('r$i'), title: '系列 $i'),
            ],
          );
        final auth = _Auth();
        addTearDown(auth.dispose);
        var created = 0;
        var disposed = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pgcRepositoryProvider.overrideWithValue(repo),
              authRepositoryProvider.overrideWithValue(auth),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: PgcScreen(
                  seasonId: 's1',
                  playerBuilder: (_, _, episode) => _TrackedPlayer(
                    title: episode.displayTitle,
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
        final player = tester.state(find.byType(_TrackedPlayer));
        final intro = tester
            .widget<CustomScrollView>(find.byKey(const ValueKey('pgc-intro')))
            .controller!;
        final list = find.byKey(const ValueKey('pgc-episode-list'));
        final inner = tester.widget<ListView>(list).controller!;
        intro.jumpTo(150);
        inner.jumpTo(35);
        await tester.pump();
        await tester.drag(list, const Offset(0, 450));
        await tester.pumpAndSettle();
        expect(intro.offset, 0);
        expect(inner.offset, 0);
        expect(tester.state(find.byType(_TrackedPlayer)), same(player));
        expect(created, 1);
        expect(disposed, 0);
        expect(repo.reads, 1);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }
  for (final dimensions in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets(
      'PGC keyboard resize retains player and editor at $dimensions',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = dimensions;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetViewInsets);
        final auth = _Auth();
        final repository = _Repo();
        final editor = TextEditingController(text: '番剧草稿');
        addTearDown(auth.dispose);
        addTearDown(editor.dispose);
        var playerBuilds = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              pgcRepositoryProvider.overrideWithValue(repository),
              authRepositoryProvider.overrideWithValue(auth),
            ],
            child: InputTestApp(
              home: Scaffold(
                body: PgcScreen(
                  seasonId: 's1',
                  playerBuilder: (_, _, _) {
                    playerBuilds++;
                    return SizedBox.expand(
                      key: const Key('keyboard-player'),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: TextField(
                          key: const Key('keyboard-editor'),
                          controller: editor,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
        await tester.tap(find.byKey(const Key('keyboard-editor')));
        await tester.pumpAndSettle();
        final focus = FocusManager.instance.primaryFocus;
        final player = tester.element(find.byKey(const Key('keyboard-player')));
        final reads = repository.reads;
        playerBuilds = 0;
        final maxInset = dimensions.width < dimensions.height ? 320.0 : 150.0;
        for (final inset in [maxInset / 2, maxInset, maxInset / 2, 0.0]) {
          tester.view.viewInsets = FakeViewPadding(bottom: inset);
          await tester.pump();
          expect(playerBuilds, 0);
          expect(
            tester.element(find.byKey(const Key('keyboard-player'))),
            same(player),
          );
          expect(FocusManager.instance.primaryFocus, same(focus));
          expect(editor.text, '番剧草稿');
          expect(repository.reads, reads);
        }
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  for (final width in [390.0, 1200.0]) {
    testWidgets('PGC info swipes retain comment scroll and player at $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final auth = _Auth();
      addTearDown(auth.dispose);
      var created = 0;
      var disposed = 0;
      var commentBuilds = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(_Repo()),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                playerBuilder: (_, _, episode) => _TrackedPlayer(
                  title: episode.displayTitle,
                  onCreate: () => created++,
                  onDispose: () => disposed++,
                ),
                commentsBuilder: (_, _, _) {
                  commentBuilds++;
                  return ListView.builder(
                    key: const ValueKey('test-pgc-comments'),
                    itemCount: 50,
                    itemBuilder: (_, index) =>
                        SizedBox(height: 60, child: Text('评论 $index')),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
      expect(commentBuilds, 0);
      final pager = find.byKey(const ValueKey('pgc-info-swipe'));
      final player = tester.state(find.byType(_TrackedPlayer));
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
      expect(commentBuilds, 0);
      await drag.moveBy(Offset(-pageWidth * .35, 0));
      await drag.up();
      await tester.pumpAndSettle();
      final comments = find.byKey(const ValueKey('test-pgc-comments'));
      final scrollable = find.descendant(
        of: comments,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      await tester.drag(comments, const Offset(0, -250));
      await tester.pumpAndSettle();
      final offset = position.pixels;
      expect(offset, greaterThan(0));
      await tester.drag(pager, Offset(pageWidth * .7, 0));
      await tester.pumpAndSettle();
      await tester.drag(pager, Offset(-pageWidth * .7, 0));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position,
        same(position),
      );
      expect(position.pixels, offset);
      expect(tester.state(find.byType(_TrackedPlayer)), same(player));
      expect(created, 1);
      expect(disposed, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('season title and description support drag copy', (tester) async {
    final auth = _Auth();
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(_Repo()),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              playerBuilder: (_, _, _) => const SizedBox(),
              commentsBuilder: (_, _, _) => const Text('评论区'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      await selectAndCopyText(tester, find.text(_season.title)),
      _season.title,
    );
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(
      await selectAndCopyText(tester, find.text(_season.description)),
      _season.description,
    );
    await tester.tap(find.byKey(const ValueKey('pgc-tab-评论')));
    await tester.pumpAndSettle();
    expect(find.text(_season.description), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('new request cancels and rejects a late season response', () async {
    final repo = _Repo();
    final auth = _Auth();
    final container = ProviderContainer(
      overrides: [
        pgcRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(auth),
      ],
    );
    addTearDown(() {
      container.dispose();
      auth.dispose();
    });
    const locator = PgcLocator(
      seasonId: PgcSeasonId('s1'),
      episodeId: PgcEpisodeId('e2'),
    );
    container.listen(pgcControllerProvider(locator), (_, _) {});
    await Future<void>.delayed(Duration.zero);
    final controller = container.read(pgcControllerProvider(locator).notifier);
    expect(repo.lastRefresh, isFalse);
    expect(
      container.read(pgcControllerProvider(locator)).selectedEpisodeId,
      const PgcEpisodeId('e2'),
    );

    final late = Completer<PgcSeason>();
    repo.pending = late;
    final old = controller.load();
    expect(repo.lastRefresh, isTrue);
    final oldCancellation = repo.lastCancellation;
    repo.pending = null;
    await controller.load();
    expect(oldCancellation?.isCancelled, true);
    late.complete(
      PgcSeason(id: const PgcSeasonId('s1'), title: '过期结果', episodes: const []),
    );
    await old;
    expect(
      container.read(pgcControllerProvider(locator)).season?.title,
      '测试番剧',
    );
  });

  test('account transition clears detail and cancels previous read', () async {
    final repo = _Repo();
    final auth = _Auth();
    final container = ProviderContainer(
      overrides: [
        pgcRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(auth),
      ],
    );
    addTearDown(() {
      container.dispose();
      auth.dispose();
    });
    const locator = PgcLocator(seasonId: PgcSeasonId('s1'));
    container.listen(pgcControllerProvider(locator), (_, _) {});
    await Future<void>.delayed(Duration.zero);
    final pending = Completer<PgcSeason>();
    repo.pending = pending;
    final old = container.read(pgcControllerProvider(locator).notifier).load();
    final oldCancellation = repo.lastCancellation;
    repo.pending = null;
    repo.scope = 'user:2';
    repo.epoch++;
    auth.emit(const AuthState(status: AuthStatus.signedIn, mid: '2'));
    await Future<void>.delayed(Duration.zero);
    expect(oldCancellation?.isCancelled, true);
    pending.complete(
      PgcSeason(
        id: const PgcSeasonId('s1'),
        title: '旧账号结果',
        episodes: const [],
      ),
    );
    await old;
    expect(
      container.read(pgcControllerProvider(locator)).season?.title,
      '测试番剧',
    );
  });

  testWidgets('selection and responsive layout retain the player state', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final repo = _Repo();
    final auth = _Auth();
    addTearDown(auth.dispose);
    var created = 0;
    var disposed = 0;
    PgcEpisode? changed;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(repo),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              episodeId: 'e1',
              onEpisodeChanged: (episode) => changed = episode,
              playerBuilder: (context, _, episode) => _TrackedPlayer(
                title: episode.displayTitle,
                onCreate: () => created++,
                onDispose: () => disposed++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 1 集 开始'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('pgc-episode-e2')));
    await tester.pumpAndSettle();
    expect(changed?.episodeId, 'e2');
    expect(find.text('第 2 集 继续'), findsWidgets);
    tester.view.physicalSize = const Size(480, 800);
    await tester.pumpAndSettle();
    expect(created, 1);
    expect(disposed, 0);
    final commands = tester.element(find.byType(_TrackedPlayer));
    PlaybackPageCommands.maybeOf(commands)?.previousPart();
    await tester.pumpAndSettle();
    expect(changed?.episodeId, 'e1');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'episode-only deep link keeps player mounted on same-season choice',
    (tester) async {
      final repo = _Repo();
      final auth = _Auth();
      addTearDown(auth.dispose);
      var currentEpisodeId = 'e1';
      var created = 0;
      var disposed = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, update) => PgcScreen(
                  episodeId: currentEpisodeId,
                  onEpisodeChanged: (episode) =>
                      update(() => currentEpisodeId = episode.episodeId),
                  playerBuilder: (_, _, episode) => _TrackedPlayer(
                    title: episode.displayTitle,
                    onCreate: () => created++,
                    onDispose: () => disposed++,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('pgc-episode-e2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pgc-episode-e2')));
      await tester.pumpAndSettle();
      expect(currentEpisodeId, 'e2');
      expect(created, 1);
      expect(disposed, 0);
      expect(find.text('第 2 集 继续'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('restricted episode shows reason without invoking player', (
    tester,
  ) async {
    final repo = _Repo();
    final auth = _Auth();
    addTearDown(auth.dispose);
    var playerCalls = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(repo),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              episodeId: 'e3',
              autoCollapseSidebar: true,
              playerBuilder: (_, _, _) {
                playerCalls++;
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('会员专享'), findsWidgets);
    expect(find.byKey(const ValueKey('pgc-tab-简介')), findsNothing);
    await tester.tap(findMaterialTooltip('展开影视信息'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pgc-tab-简介')), findsOneWidget);
    expect(playerCalls, 0);
  });

  testWidgets(
    'introduction includes episodes and switches to injected comments',
    (tester) async {
      final repo = _Repo();
      final auth = _Auth();
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(auth),
          ],
          child: InputTestApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: 's1',
                playerBuilder: (_, _, _) => const SizedBox(),
                commentsBuilder: (_, _, _) =>
                    const Center(child: Text('评论区已接入')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgc-episode-e1')), findsOneWidget);
      expect(find.text('剧集简介内容'), findsOneWidget);
      expect(find.text('评论区已接入'), findsNothing);
      expect(find.byKey(const ValueKey('pgc-tab-选集')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pgc-tab-简介')));
      await tester.pumpAndSettle();
      expect(find.text('剧集简介内容'), findsOneWidget);
      expect(find.text('评论区已接入'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pgc-tab-评论')));
      await tester.pumpAndSettle();
      expect(find.text('评论区已接入'), findsOneWidget);
      expect(find.text('剧集简介内容'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('invalid playback identifiers are visibly unavailable', () {
    const invalid = PgcEpisode(
      id: PgcEpisodeId('e4'),
      title: '编号异常',
      bvid: 'BV111',
      cid: '0',
    );
    expect(invalid.playable, false);
    expect(invalid.unavailableReason, contains('播放标识'));
  });

  testWidgets(
    'long season locates current episode across sort, grid and groups',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(380, 650);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final season = PgcSeason(
        id: const PgcSeasonId('s1'),
        title: '长篇番剧',
        episodes: [
          for (var index = 1; index <= 1275; index++)
            PgcEpisode(
              id: PgcEpisodeId('e$index'),
              title: '第$index话',
              bvid: 'BV1ab411c7mD',
              cid: '$index',
            ),
          const PgcEpisode(
            id: PgcEpisodeId('sp1'),
            title: '特别篇 1',
            sectionTitle: 'SP',
            bvid: 'BV1ab411c7mD',
            cid: '2001',
          ),
          const PgcEpisode(
            id: PgcEpisodeId('sp2'),
            title: '特别篇 2',
            sectionTitle: 'SP',
            bvid: 'BV1ab411c7mD',
            cid: '2002',
          ),
        ],
      );
      var selected = season.episodes[1000];
      await tester.pumpWidget(
        InputTestApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) => PgcEpisodePanel(
                season: season,
                selected: selected,
                onSelect: (episode) => update(() => selected = episode),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('选集 (1001/1277)'), findsOneWidget);
      expect(find.byKey(const ValueKey('pgc-episode-e1001')), findsOneWidget);
      expect(find.byKey(const ValueKey('pgc-episode-e1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('pgc-episode-order')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgc-episode-e1001')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pgc-episode-view')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgc-episode-e1001')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pgc-section-SP')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pgc-episode-sp2')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('pgc-episode-sp2')));
      await tester.pumpAndSettle();
      expect(selected.episodeId, 'sp2');
      expect(find.text('选集 (1277/1277)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('episode viewport grows rows for compact double-scale text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 650);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      InputTestApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: PgcEpisodePanel(
              season: _season,
              selected: _season.episodes.first,
              onSelect: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ListView>(find.byKey(const ValueKey('pgc-episode-list')))
          .itemExtent,
      88,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('intro state and player survive compact and collapsed layouts', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 450);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final repo = _Repo();
    final auth = _Auth();
    addTearDown(auth.dispose);
    var created = 0;
    var disposed = 0;
    PgcSeasonSummary? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(repo),
          authRepositoryProvider.overrideWithValue(auth),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              onOpenSeason: (summary) => opened = summary,
              playerBuilder: (_, _, episode) => _TrackedPlayer(
                title: episode.displayTitle,
                onCreate: () => created++,
                onDispose: () => disposed++,
              ),
              commentsBuilder: (_, _, _) => const Text('评论区已接入'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pgc-episode-order')));
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('切换为正序'), findsOneWidget);
    final introScroll = tester
        .widget<CustomScrollView>(find.byKey(const ValueKey('pgc-intro')))
        .controller;
    introScroll?.jumpTo(introScroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('pgc-related-s2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pgc-related-s2')));
    expect(opened?.seasonId, 's2');
    introScroll?.jumpTo(40);
    await tester.pump();
    expect(introScroll?.offset, 40);
    await tester.tap(find.byKey(const ValueKey('pgc-tab-评论')));
    await tester.pumpAndSettle();
    for (final width in [999.0, 1000.0, 999.0]) {
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();
      expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
      expect(find.text('评论区已接入'), findsOneWidget);
      expect(created, 1);
      expect(disposed, 0);
    }
    tester.view.physicalSize = const Size(480, 800);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('收起影视信息'), findsOneWidget);
    expect(created, 1);
    expect(disposed, 0);
    expect(find.text('评论区已接入'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pgc-tab-简介')));
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('切换为正序'), findsOneWidget);
    expect(introScroll?.offset, 40);
    tester.view.physicalSize = const Size(1200, 450);
    await tester.pumpAndSettle();
    togglePlaybackInfo(tester, findPlaybackInfo('收起影视信息'));
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('展开影视信息'), findsOneWidget);
    tester.view.physicalSize = const Size(999, 450);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('展开影视信息'), findsOneWidget);
    tester.view.physicalSize = const Size(1000, 450);
    await tester.pumpAndSettle();
    expect(findPlaybackInfo('展开影视信息'), findsOneWidget);
    expect(created, 1);
    expect(disposed, 0);
    togglePlaybackInfo(tester, findPlaybackInfo('展开影视信息'));
    await tester.pumpAndSettle();
    expect(findMaterialTooltip('切换为正序'), findsOneWidget);
    expect(introScroll?.offset, 40);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'refresh binding reloads retained episode during loading and when restricted',
    (tester) async {
      final repo = _Repo();
      final pending = Completer<PgcSeason>();
      repo.pending = pending;
      final auth = _Auth();
      final active = ValueNotifier<bool>(true);
      final settings = _SettingsRepo(
        AppSettings(
          shortcuts: ShortcutSettings(
            overrides: const {
              ShortcutAction.refresh: ['F8', 'MouseForward'],
            },
          ),
        ),
      );
      addTearDown(() {
        auth.dispose();
        active.dispose();
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pgcRepositoryProvider.overrideWithValue(repo),
            authRepositoryProvider.overrideWithValue(auth),
            settingsRepositoryProvider.overrideWithValue(settings),
          ],
          child: InputTestApp(
            shortcuts: settings.value.shortcuts,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(settingsControllerProvider);
                  return ValueListenableBuilder<bool>(
                    valueListenable: active,
                    builder: (context, isActive, _) => WorkspaceActivity(
                      active: isActive,
                      child: PgcScreen(
                        episodeId: 'e3',
                        playerBuilder: (_, _, _) => const SizedBox(),
                        commentsBuilder: (_, _, _) => const TextField(),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(repo.reads, 1);
      expect(repo.lastEpisodeId, const PgcEpisodeId('e3'));
      final oldCancellation = repo.lastCancellation;
      repo.pending = null;
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      expect(repo.reads, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pumpAndSettle();
      expect(repo.reads, 2);
      expect(oldCancellation?.isCancelled, true);
      expect(repo.lastEpisodeId, const PgcEpisodeId('e3'));
      expect(find.text('会员专享'), findsWidgets);
      pending.complete(_season);
      await tester.pump();
      final pointer = await tester.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kForwardMouseButton,
      );
      await pointer.down(
        tester.getCenter(find.byKey(const ValueKey('pgc-tab-简介'))),
      );
      await pointer.up();
      await tester.pumpAndSettle();
      expect(repo.reads, 3);
      await tester.tap(find.byKey(const ValueKey('pgc-tab-评论')));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(TextField));
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pump();
      expect(repo.reads, 3);
      FocusManager.instance.primaryFocus?.unfocus();
      active.value = false;
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f8);
      await tester.pump();
      expect(repo.reads, 3);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('refresh binding recovers detail error without a player', (
    tester,
  ) async {
    final repo = _Repo()
      ..failure = const AppFailure(AppFailureKind.network, '详情错误');
    final auth = _Auth();
    final settings = _SettingsRepo(const AppSettings.defaults());
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pgcRepositoryProvider.overrideWithValue(repo),
          authRepositoryProvider.overrideWithValue(auth),
          settingsRepositoryProvider.overrideWithValue(settings),
        ],
        child: InputTestApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: 's1',
              playerBuilder: (_, _, _) => const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('详情错误'), findsOneWidget);
    repo.failure = null;
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await tester.pumpAndSettle();
    expect(repo.reads, 2);
    expect(find.text('测试番剧'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

final class _Repo implements PgcRepository {
  bool? lastRefresh;
  PgcSeason value = _season;
  String scope = 'guest';
  int epoch = 0;
  int reads = 0;
  Completer<PgcSeason>? pending;
  Object? failure;
  RequestCancellation? lastCancellation;
  PgcEpisodeId? lastEpisodeId;
  @override
  String get accountScope => scope;
  @override
  int get sessionEpoch => epoch;
  @override
  Future<PgcSeason> detail({
    PgcSeasonId? seasonId,
    PgcEpisodeId? episodeId,
    bool refresh = false,
    required RequestCancellation cancellation,
  }) {
    reads++;
    lastRefresh = refresh;
    lastCancellation = cancellation;
    lastEpisodeId = episodeId;
    if (failure case final Object error) return Future<PgcSeason>.error(error);
    return pending?.future ?? Future.value(value);
  }
}

final class _SettingsRepo implements SettingsRepository {
  _SettingsRepo(this.value);
  AppSettings value;
  @override
  Future<AppSettings> load() async => value;
  @override
  Future<void> save(AppSettings settings) async {
    value = settings;
  }
}

final class _Auth implements AuthRepository {
  final controller = StreamController<AuthState>.broadcast(sync: true);
  AuthState state = const AuthState();
  void emit(AuthState next) {
    state = next;
    controller.add(next);
  }

  void dispose() => controller.close();
  @override
  AuthState get current => state;
  @override
  Stream<AuthState> get changes => controller.stream;
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  void cancelSignIn() {}
  @override
  Future<void> signOut() async {}
}

final class _TrackedPlayer extends StatefulWidget {
  const _TrackedPlayer({
    required this.title,
    required this.onCreate,
    required this.onDispose,
  });
  final String title;
  final VoidCallback onCreate, onDispose;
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
  Widget build(BuildContext context) => Center(
    child: Text(widget.title, style: const TextStyle(color: Colors.white)),
  );
}
