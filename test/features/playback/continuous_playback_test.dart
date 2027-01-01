import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bilisail/core/platform/playback_window_chrome.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/pgc/application/pgc_controller.dart';
import 'package:bilisail/features/pgc/domain/pgc_playback_sequence.dart';
import 'package:bilisail/features/pgc/domain/pgc_repository.dart';
import 'package:bilisail/features/pgc/presentation/pgc_screen.dart';
import 'package:bilisail/features/profile/application/profile_controller.dart';
import 'package:bilisail/features/profile/domain/profile_repository.dart';
import 'package:bilisail/features/playback/application/playback_session.dart';
import 'package:bilisail/features/playback/domain/content_playback.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:bilisail/features/playback/presentation/playback_panel.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/video/application/interactive_video_controller.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/application/watch_later_queue_registry.dart';
import 'package:bilisail/features/video/domain/video_playback_sequence.dart';
import 'package:bilisail/features/video/domain/interactive_video_repository.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/video/presentation/video_screen.dart';
import 'package:bilisail/features/video/presentation/watch_later_queue_panel.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/featured_paging_scope.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/app_lifecycle.dart';
import '../../support/material_tooltip_finder.dart';
import '../../support/video_card_fake_engine.dart';

const _a = VideoId('BV1234567890'), _b = VideoId('BV1234567891');
const _parts = [
  VideoPart(cid: '101', page: 1, title: 'P1', duration: Duration(seconds: 20)),
  VideoPart(cid: '102', page: 2, title: 'P2', duration: Duration(seconds: 20)),
];
const _third = VideoPart(
  cid: '103',
  page: 1,
  title: 'B1',
  duration: Duration(seconds: 20),
);
const _collection = VideoCollection(
  id: '1',
  title: '测试合集',
  entries: [
    VideoCollectionEntry(id: _a, title: 'A', parts: _parts),
    VideoCollectionEntry(id: _b, title: 'B', parts: [_third]),
  ],
);
VideoDetail _video(VideoId id, List<VideoPart> parts) => VideoDetail(
  summary: VideoSummary(
    id: id,
    title: id == _a ? '视频 A' : '视频 B',
    coverUrl: '',
    author: 'UP',
    duration: const Duration(seconds: 20),
  ),
  description: '',
  parts: parts,
  collection: _collection,
);
const _episodes = [
  PgcEpisode(
    id: PgcEpisodeId('1'),
    title: '1',
    bvid: 'BV1234567890',
    cid: '101',
  ),
  PgcEpisode(
    id: PgcEpisodeId('2'),
    title: '2',
    bvid: 'BV1234567890',
    cid: '102',
  ),
  PgcEpisode(
    id: PgcEpisodeId('3'),
    title: 'SP',
    bvid: 'BV1234567891',
    cid: '103',
    sectionTitle: 'SP',
  ),
];
final _season = PgcSeason(
  id: const PgcSeasonId('1'),
  title: '影视',
  episodes: _episodes,
);

void main() {
  const part = VideoContinuationSource.part;
  const queue = VideoContinuationSource.queue;
  const collection = VideoContinuationSource.collection;
  const related = VideoContinuationSource.related;
  const c = VideoId('BV1234567892');
  for (final (name, sources, inQueue, leave, expected, expectedCid) in [
    ('parts and queue', [part, queue], true, false, _a, '102'),
    ('queue first', [queue, part], true, false, c, '104'),
    (
      'locked queue skips collection',
      [collection, queue],
      true,
      false,
      c,
      '104',
    ),
    (
      'locked queue, no queue advance',
      [related, collection],
      true,
      false,
      _a,
      '101',
    ),
    ('leave for collection', [collection, queue, part], true, true, _b, '103'),
    ('leave for related', [related, queue], true, true, c, '104'),
    ('only parts without a queue', [part, queue], false, false, _a, '102'),
    ('all disabled', <VideoContinuationSource>[], false, false, _a, '101'),
    ('collection before parts', [collection, part], false, false, _b, '103'),
    ('recommendation before parts', [related, part], false, false, c, '104'),
    ('empty recommendation', [related, part], false, false, _a, '102'),
  ]) {
    testWidgets('continuous video sources: $name', (tester) async {
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      final a = _video(_a, _parts);
      final b = _video(_b, [_third]);
      final other = _video(c, const [
        VideoPart(
          cid: '104',
          page: 1,
          title: 'C',
          duration: Duration(seconds: 20),
        ),
      ]);
      final original = WatchLaterQueue(
        id: 'priority',
        scope: 'guest',
        sessionEpoch: 0,
        favoriteTitle: '收藏夹',
        items: [
          WatchLaterQueueItem(video: a.summary),
          WatchLaterQueueItem(video: other.summary),
        ],
      );
      var playlist = inQueue ? original : null;
      var id = _a;
      String? cid;
      var changes = 0;
      final settings = AppSettings(
        playbackMode: PlaybackMode.continuous,
        videoContinuation: VideoContinuation(
          order: sources,
          enabled: sources.toSet(),
          allowLeavingQueue: leave,
        ),
        danmakuEnabled: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            for (final video in [a, b, other]) ...[
              videoDetailProvider(video.summary.id).overrideWith((_) => video),
              videoTagsProvider(video.summary.id).overrideWith((_) => const []),
              relatedVideosProvider(video.summary.id).overrideWith(
                (_) => [
                  a.summary,
                  if (name != 'empty recommendation') other.summary,
                ],
              ),
            ],
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, update) {
                  void open(
                    VideoId next,
                    String? nextCid, {
                    bool exit = false,
                  }) => update(() {
                    changes++;
                    id = next;
                    cid = nextCid;
                    if (exit) playlist = null;
                  });
                  return VideoScreen(
                    id: id,
                    initialCid: cid,
                    queue: playlist,
                    onOpenQueueVideo: (next, cid) => open(next, cid),
                    onAdvanceVideo: (next, cid) => open(next, cid, exit: true),
                    onPartChanged: (part) => open(id, part.cid),
                    playerBuilder: (_, detail, part) => PlaybackPanel(
                      detail: detail,
                      part: part,
                      settings: settings,
                      window: _Window(),
                      onToggleComments: () {},
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      final owner = tester.state(find.byType(PlaybackPanel));
      engine.end();
      engine.end();
      await _frames(tester);
      expect(session.detail?.summary.id, expected);
      expect(session.part?.cid, expectedCid);
      expect(playlist != null, inQueue && !leave);
      expect(tester.state(find.byType(PlaybackPanel)), same(owner));
      if (expectedCid == '101') {
        expect(changes, 0);
        expect(session.snapshots.value.phase, PlaybackPhase.ended);
        tester
            .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
            .nextPart();
        await _frames(tester);
        expect(session.part?.cid, '102');
      } else {
        expect(changes, 1);
        expect(engine.options?.startPosition, Duration.zero);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
      }
      if (sources.firstOrNull == part) {
        engine.end();
        await _frames(tester);
        expect(session.detail?.summary.id, inQueue ? c : _a);
        if (!inQueue) {
          expect(session.snapshots.value.phase, PlaybackPhase.ended);
          tester
              .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
              .nextPart();
          await _frames(tester);
          expect(session.detail?.summary.id, _b);
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    });
  }

  for (final source in ['queue', 'collection', 'parts', 'single']) {
    testWidgets(
      'episode picker uses the active $source and selects the exact CID',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(source == 'parts' ? 320 : 1400, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final engine = _Engine(), window = _Window();
        final session = _session(engine);
        addTearDown(session.close);
        final a = VideoDetail(
          summary: _video(_a, _parts).summary,
          description: '',
          parts: source == 'single' ? [_parts.first] : _parts,
          collection: source == 'collection' || source == 'queue'
              ? _collection
              : null,
        );
        final b = _video(_b, [
          _third,
          const VideoPart(
            cid: '104',
            page: 2,
            title: 'B 的第二段',
            duration: Duration(seconds: 20),
          ),
        ]);
        final queue = source == 'queue'
            ? WatchLaterQueue(
                id: 'picker',
                scope: 'guest',
                sessionEpoch: 0,
                items: [
                  WatchLaterQueueItem(video: a.summary),
                  WatchLaterQueueItem(video: b.summary),
                ],
              )
            : null;
        var id = _a;
        String? cid;
        var readsB = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              videoDetailProvider(_a).overrideWith((_) => a),
              videoDetailProvider(_b).overrideWith((_) {
                readsB++;
                return b;
              }),
              for (final video in [_a, _b]) ...[
                relatedVideosProvider(video).overrideWith((_) => const []),
                videoTagsProvider(video).overrideWith((_) => const []),
              ],
            ],
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, update) {
                    void open(VideoId next, String? target) => update(() {
                      id = next;
                      cid = target;
                    });
                    return VideoScreen(
                      id: id,
                      initialCid: cid,
                      queue: queue,
                      onOpenQueueVideo: open,
                      onAdvanceVideo: open,
                      onPartChanged: (part) => update(() => cid = part.cid),
                      playerBuilder: (_, detail, part) => PlaybackPanel(
                        detail: detail,
                        part: part,
                        settings: AppSettings(
                          autoPlay: false,
                          danmakuEnabled: false,
                          playerControlsMode: PlayerControlsMode.dynamic,
                        ),
                        window: window,
                        onToggleComments: () {},
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        );

        await _frames(tester);
        final button = findMaterialTooltip('选集');
        if (source == 'parts') {
          expect(button, findsNothing);
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _frames(tester);
        }
        if (source == 'single') {
          expect(button, findsNothing);
        } else {
          final surface = find.byKey(
            const ValueKey('player-surface-tap-target'),
          );
          final bounds = tester.getRect(surface);
          if (source == 'parts') {
            expect(button, findsNothing);
            await tester.tap(findMaterialTooltip('更多播放选项'));
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(ListTile, '选集'));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('player-more-dialog')),
              findsNothing,
            );
          } else {
            await tester.tap(button);
          }
          await _frames(tester);
          final panel = find.byKey(const ValueKey('player-episode-picker'));
          expect(tester.getRect(panel).right, closeTo(bounds.right, 1));
          expect(tester.getRect(panel).top, closeTo(bounds.top, 1));
          expect(tester.getRect(panel).left, greaterThan(bounds.left));
          expect(
            find.descendant(of: panel, matching: find.byType(Image)),
            findsNothing,
          );
          Finder inside(Finder finder) =>
              find.descendant(of: panel, matching: finder);
          expect(engine.opens, 1);
          if (source == 'queue') {
            expect(inside(find.text('视频 B')), findsOneWidget);
            expect(inside(find.text('B')), findsNothing);
            expect(readsB, 0);
            await tester.tap(inside(findMaterialTooltip('展开分 P')));
            await _frames(tester);
            expect(readsB, 1);
            expect(engine.opens, 1);
            await tester.tap(inside(find.text('B 的第二段')));
            await _frames(tester);
            expect(id, _b);
            expect(cid, '104');
            expect(session.part?.cid, '104');
            final sidebar = find.byKey(
              const ValueKey('watch-later-queue-list'),
            );
            expect(
              find.descendant(of: sidebar, matching: find.text('2P')),
              findsWidgets,
            );
            await tester.tap(
              find.descendant(of: sidebar, matching: find.text('B1')),
            );
            await _frames(tester);
            expect(id, _b);
            expect(session.part?.cid, '103');
          } else if (source == 'collection') {
            expect(inside(find.text('A')), findsOneWidget);
            await tester.tap(inside(find.text('B')));
            await _frames(tester);
            expect(session.detail?.summary.id, _b);
            expect(session.part?.cid, '103');
          } else {
            await tester.tap(inside(find.text('P2')));
            await _frames(tester);
            expect(session.part?.cid, '102');
            expect(window.fullscreen, isTrue);
          }
          expect(panel, findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _frames(tester);
      },
    );
  }

  for (final course in [false, true]) {
    testWidgets(
      'episode picker switches PGC sections and lessons (course=$course)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final engine = _Engine();
        final session = _session(engine);
        addTearDown(session.close);
        String? changed;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              (course ? courseRepositoryProvider : pgcRepositoryProvider)
                  .overrideWithValue(_PgcRepo()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: PgcScreen(
                  course: course,
                  seasonId: '1',
                  onEpisodeChanged: (episode) => changed = episode.episodeId,
                  playerBuilder: (_, season, episode) => PlaybackPanel(
                    target: course
                        ? CoursePlaybackTarget(
                            episode.episodeId,
                            episode.cid!,
                            seasonId: season.seasonId,
                          )
                        : PgcPlaybackTarget(
                            episode.episodeId,
                            cid: episode.cid,
                          ),
                    settings: AppSettings(
                      autoPlay: false,
                      playerControlsMode: PlayerControlsMode.dynamic,
                    ),
                    window: _Window(),
                    onToggleComments: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await _frames(tester);
        await tester.tap(findMaterialTooltip('选集'));
        await _frames(tester);
        final panel = find.byKey(const ValueKey('player-episode-picker'));
        expect(
          find.descendant(of: panel, matching: find.text('SP')),
          findsNWidgets(2),
        );
        await tester.tap(
          find.descendant(of: panel, matching: find.text('SP')).last,
        );
        await _frames(tester);
        expect(changed, '3');
        expect(
          session.contentTarget?.key,
          course ? 'course:3:103' : 'episode:3:103',
        );
        expect(panel, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await _frames(tester);
      },
    );
  }

  for (final (fullscreen, listening) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      'interactive choices wait for EOF and open at zero, fullscreen=$fullscreen listening=$listening',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = fullscreen
            ? const Size(1200, 800)
            : const Size(390, 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final engine = _Engine();
        final session = _session(engine);
        final interactive = _InteractiveVideo();
        final window = _Window();
        addTearDown(session.close);
        final video = _interactiveFixture();
        var advances = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              interactiveVideoRepositoryProvider.overrideWithValue(interactive),
              videoDetailProvider(_a).overrideWith((_) => video),
              relatedVideosProvider(_a).overrideWith((_) => const []),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: VideoScreen(
                  id: _a,
                  onAdvanceVideo: (_, _) => advances++,
                  playerBuilder: (_, detail, part) => PlaybackPanel(
                    detail: detail,
                    part: part,
                    settings: AppSettings(
                      continuousPlayback: true,
                      continuousRelatedPlayback: true,
                      playbackMode: fullscreen
                          ? PlaybackMode.listLoop
                          : PlaybackMode.continuous,
                      danmakuEnabled: false,
                      playerControlsMode: PlayerControlsMode.dynamic,
                    ),
                    window: window,
                    onToggleComments: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await _frames(tester);
        expect(engine.options?.startPosition, const Duration(seconds: 8));
        expect(find.text('第一条路线'), findsNothing);
        if (listening) {
          await session.setAudioOnly(true);
          await _frames(tester);
          expect(session.audioOnly, isTrue);
        }
        final opens = engine.opens;
        if (fullscreen) {
          await tester.tap(findMaterialTooltip('全屏（F）'));
          await _frames(tester);
          expect(window.fullscreen, isTrue);
        }
        engine.end();
        await _frames(tester);
        expect(find.text('正在加载剧情选项…'), findsOneWidget);
        expect(advances, 0);
        interactive.root.complete(const [
          InteractiveVideoChoice(edgeId: '1', cid: '101', label: '第一条路线'),
          InteractiveVideoChoice(edgeId: '2', cid: '102', label: '第二条路线'),
        ]);
        await _frames(tester);
        await tester.tap(find.text('第一条路线'));
        await _frames(tester);
        expect(session.part?.playbackKey, ('101', '1'));
        expect(engine.opens, opens + 1);
        expect(engine.options?.startPosition, Duration.zero);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        expect(session.audioOnly, listening);
        expect(find.text('第一条路线'), findsNothing);
        engine.end();
        await _frames(tester);
        expect(find.text('继续剧情'), findsOneWidget);
        await tester.tap(find.text('继续剧情'));
        await _frames(tester);
        expect(session.part?.playbackKey, ('102', '2'));
        expect(engine.options?.startPosition, Duration.zero);
        engine.end();
        await _frames(tester);
        expect(find.text('从头再看'), findsOneWidget);
        await tester.tap(find.text('从头再看'));
        await _frames(tester);
        expect(session.part?.playbackKey, ('101', null));
        expect(engine.options?.startPosition, Duration.zero);
        expect(interactive.versions, 1);
        expect(interactive.nodes, [null, '1', '2', null]);
        expect(window.fullscreen, fullscreen);
        expect(advances, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        await _frames(tester);
      },
    );
  }

  test(
    'interactive provider cancels abandoned nodes and isolates late results',
    () async {
      final interactive = _InteractiveVideo();
      final container = ProviderContainer(
        overrides: [
          interactiveVideoRepositoryProvider.overrideWithValue(interactive),
        ],
      );
      addTearDown(container.dispose);
      const graph = (id: _a, cid: '101', epoch: 0);
      final root = container.listen(
        interactiveVideoChoicesProvider((graph: graph, edgeId: null)),
        (_, _) {},
      );
      await interactive.rootStarted.future;
      expect(interactive.nodes, [null]);
      final currentProvider = interactiveVideoChoicesProvider((
        graph: graph,
        edgeId: '1',
      ));
      final current = container.listen(currentProvider, (_, _) {});
      root.close();
      await container.read(currentProvider.future);
      await container.pump();
      expect(interactive.cancellations.first.isCancelled, isTrue);
      interactive.root.complete(const [
        InteractiveVideoChoice(edgeId: '1', cid: '101', label: '旧选项'),
      ]);
      await container.pump();
      expect(current.read().requireValue.single.label, '继续剧情');
      expect(interactive.versions, 1);
    },
  );

  for (final width in [390.0, 1200.0]) {
    for (final mode in [PlaybackMode.continuous, PlaybackMode.listLoop]) {
      for (final favorite in [false, true]) {
        testWidgets(
          'closing queue restores standalone playback width=$width mode=$mode favorite=$favorite',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = Size(width, 900);
            addTearDown(tester.view.resetDevicePixelRatio);
            addTearDown(tester.view.resetPhysicalSize);
            final engine = _Engine();
            final session = _session(engine);
            addTearDown(session.close);
            final parts = width == 390 ? [_parts.last] : _parts;
            final a = VideoDetail(
              summary: _video(_a, parts).summary,
              description: '',
              parts: parts,
            );
            WatchLaterQueue? queue = WatchLaterQueue(
              id: 'close-queue',
              scope: 'guest',
              sessionEpoch: 0,
              favoriteTitle: favorite ? '测试收藏夹' : null,
              items: [
                WatchLaterQueueItem(video: _video(_b, [_third]).summary),
                WatchLaterQueueItem(video: a.summary),
                WatchLaterQueueItem(
                  video: _video(const VideoId('BV1234567892'), [
                    _third,
                  ]).summary,
                ),
              ],
            );
            final originalQueue = queue;
            final opened = <VideoId>[];
            String? cid = '102';
            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  playbackSessionProvider.overrideWithValue(session),
                  authControllerProvider.overrideWith(_Auth.new),
                  videoDetailProvider(_a).overrideWith((_) => a),
                  relatedVideosProvider(_a).overrideWith((_) => const []),
                  videoTagsProvider(_a).overrideWith((_) => const []),
                ],
                child: MaterialApp(
                  home: Scaffold(
                    body: StatefulBuilder(
                      builder: (_, update) => VideoScreen(
                        id: _a,
                        initialCid: cid,
                        queue: queue,
                        onCloseQueue: (part) => update(() {
                          queue = null;
                          cid = part.cid;
                        }),
                        onOpenQueueVideo: (id, _) => opened.add(id),
                        onAdvanceVideo: (id, _) => opened.add(id),
                        onPartChanged: (part) => update(() => cid = part.cid),
                        playerBuilder: (_, detail, part) => PlaybackPanel(
                          detail: detail,
                          part: part,
                          settings: AppSettings(
                            playbackMode: mode,
                            danmakuEnabled: false,
                          ),
                          window: _Window(),
                          onToggleComments: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await _frames(tester);
            final player = tester.state(find.byType(PlaybackPanel));
            final commands = tester.widget<PlaybackPageCommands>(
              find.byType(PlaybackPageCommands),
            );
            expect(commands.hasNext, isTrue);
            await session.pause();
            await _frames(tester);
            final opens = engine.opens;
            final position = session.snapshots.value.position;
            // The close action also remains available while folded.
            if (favorite) {
              await tester.tap(find.text('测试收藏夹'));
              await tester.pumpAndSettle();
            }
            await tester.tap(findMaterialTooltip('关闭播放列表'));
            await tester.pumpAndSettle();
            expect(find.text('关闭播放列表？'), findsOneWidget);
            await tester.tap(find.text('取消'));
            await tester.pumpAndSettle();
            expect(queue, same(originalQueue));
            expect(find.byType(WatchLaterQueuePanel), findsOneWidget);
            expect(
              tester
                  .widget<WatchLaterQueuePanel>(
                    find.byType(WatchLaterQueuePanel),
                  )
                  .expanded,
              !favorite,
            );
            await tester.tap(findMaterialTooltip('关闭播放列表'));
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(FilledButton, '关闭'));
            await tester.pumpAndSettle();
            expect(find.byType(WatchLaterQueuePanel), findsNothing);
            expect(findMaterialTooltip('关闭播放列表'), findsNothing);
            expect(tester.state(find.byType(PlaybackPanel)), same(player));
            expect(engine.opens, opens);
            expect(engine.disposals, 0);
            expect(session.part?.cid, '102');
            expect(session.snapshots.value.position, position);
            expect(session.snapshots.value.desiredPlaying, isFalse);
            final standaloneCommands = tester.widget<PlaybackPageCommands>(
              find.byType(PlaybackPageCommands),
            );
            expect(standaloneCommands.hasNext, isFalse);
            expect(standaloneCommands.onCompleted, isNotNull);
            // Fullscreen can retain the original callbacks across a rebuild.
            commands.nextPart();
            await _frames(tester);
            expect(opened, isEmpty);
            engine.end();
            await _frames(tester);
            expect(opened, isEmpty);
            expect(session.detail?.summary.id, _a);
            expect(
              session.part?.cid,
              mode == PlaybackMode.listLoop ? parts.first.cid : '102',
            );
            expect(
              session.snapshots.value.phase,
              mode == PlaybackMode.listLoop
                  ? PlaybackPhase.playing
                  : PlaybackPhase.ended,
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await _frames(tester);
          },
        );
      }
    }
  }

  test(
    'reverse collection preserves part order, boundaries and outer queues',
    () {
      final a = _video(_a, _parts), b = _video(_b, [_third]);
      expect(adjacentVideoSource(a, '101', 1, reverseCollection: true), (
        id: _a,
        cid: '102',
      ));
      expect(adjacentVideoSource(a, '102', 1, reverseCollection: true), isNull);
      expect(adjacentVideoSource(b, '103', 1, reverseCollection: true), (
        id: _a,
        cid: '101',
      ));
      expect(adjacentVideoSource(a, '101', -1, reverseCollection: true), (
        id: _b,
        cid: '103',
      ));
      expect(
        adjacentVideoSource(b, '103', -1, reverseCollection: true),
        isNull,
      );
      expect(firstVideoSource(a, reverseCollection: true), (
        id: _b,
        cid: '103',
      ));
      final queue = WatchLaterQueue(
        id: 'queue',
        scope: 'guest',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: a.summary),
          WatchLaterQueueItem(video: b.summary),
        ],
      );
      expect(
        adjacentVideoSource(a, '102', 1, queue: queue, reverseCollection: true),
        (id: _b, cid: null),
      );
      expect(firstVideoSource(b, queue: queue, reverseCollection: true), (
        id: _a,
        cid: null,
      ));
    },
  );

  for (final (mode, control) in [
    for (final mode in [PlaybackMode.continuous, PlaybackMode.listLoop])
      for (final control in ['倒序播放', '倒序']) (mode, control),
  ]) {
    testWidgets(
      'reverse collection uses $mode via $control without reopening the current source',
      (tester) async {
        final engine = _Engine();
        final session = _session(engine);
        addTearDown(session.close);
        final a = _video(_a, _parts), b = _video(_b, [_third]);
        var id = _b;
        String? cid = '103';
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              for (final video in [a, b]) ...[
                videoDetailProvider(video.summary.id)
                    .overrideWith((_) => video),
                relatedVideosProvider(video.summary.id)
                    .overrideWith((_) => const []),
                videoTagsProvider(video.summary.id)
                    .overrideWith((_) => const []),
              ],
            ],
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, update) => VideoScreen(
                    id: id,
                    initialCid: cid,
                    onPartChanged: (part) => update(() => cid = part.cid),
                    onAdvanceVideo: (next, nextCid) => update(() {
                      id = next;
                      cid = nextCid;
                    }),
                    playerBuilder: (_, detail, part) => PlaybackPanel(
                      detail: detail,
                      part: part,
                      settings: AppSettings(
                        playbackMode: mode,
                        danmakuEnabled: false,
                      ),
                      window: _Window(),
                      onToggleComments: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _frames(tester);
        final commands = tester.widget<PlaybackPageCommands>(
          find.byType(PlaybackPageCommands),
        );
        final opens = engine.opens;
        await tester.ensureVisible(findMaterialTooltip(control));
        await tester.tap(findMaterialTooltip(control));
        await _frames(tester);
        expect(engine.opens, opens);
        expect(session.detail?.summary.id, _b);
        commands.previousPart();
        await _frames(tester);
        expect(engine.opens, opens);
        if (control == '倒序播放') {
          await tester.tap(findMaterialTooltip('倒序'));
          await _frames(tester);
        } else {
          expect(
            tester
                .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
                .hasNext,
            isTrue,
          );
          await tester.tap(findMaterialTooltip('顺序'));
          await _frames(tester);
          expect(
            tester
                .widget<PlaybackPageCommands>(find.byType(PlaybackPageCommands))
                .hasNext,
            isFalse,
          );
          expect(findMaterialTooltip('倒序播放'), findsOneWidget);
          await tester.tap(findMaterialTooltip('倒序'));
          await _frames(tester);
          expect(engine.opens, opens);
        }
        engine.end();
        await _frames(tester);
        expect(session.detail?.summary.id, _a);
        expect(session.part?.cid, '101');
        expect(findMaterialTooltip('正序播放'), findsOneWidget);
        expect(findMaterialTooltip('顺序'), findsOneWidget);
        engine.end();
        await _frames(tester);
        expect(session.part?.cid, '102');
        engine.end();
        await _frames(tester);
        expect(
          session.detail?.summary.id,
          mode == PlaybackMode.listLoop ? _b : _a,
        );
        expect(
          session.part?.cid,
          mode == PlaybackMode.listLoop ? '103' : '102',
        );
        expect(
          session.snapshots.value.phase,
          mode == PlaybackMode.listLoop
              ? PlaybackPhase.playing
              : PlaybackPhase.ended,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await _frames(tester);
      },
    );
  }

  test(
    'video order prioritizes parts, then collection or originating queue',
    () {
      final a = _video(_a, _parts), b = _video(_b, [_third]);
      expect(adjacentVideoSource(a, '101', 1), (id: _a, cid: '102'));
      expect(adjacentVideoSource(a, '102', 1), (id: _b, cid: '103'));
      expect(adjacentVideoSource(b, '103', 1), isNull);
      expect(adjacentVideoSource(a, 'missing', 1), isNull);
      final queue = WatchLaterQueue(
        id: '1',
        scope: 'guest',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: b.summary),
          WatchLaterQueueItem(video: a.summary),
        ],
      );
      expect(adjacentVideoSource(a, '102', 1, queue: queue), isNull);
      expect(adjacentVideoSource(b, '103', 1, queue: queue), (
        id: _a,
        cid: null,
      ));
    },
  );

  test(
    'PGC stays within the current section and stops at unavailable episodes',
    () {
      expect(adjacentPgcEpisode(_season, _episodes[0], 1), _episodes[1]);
      expect(adjacentPgcEpisode(_season, _episodes[1], 1), isNull);
      expect(adjacentPgcEpisode(_season, _episodes[2], 1), isNull);
      final restricted = PgcSeason(
        id: _season.id,
        title: '',
        episodes: [
          _episodes[0],
          const PgcEpisode(id: PgcEpisodeId('4'), title: '4', available: false),
          _episodes[1],
        ],
      );
      expect(adjacentPgcEpisode(restricted, _episodes[0], 1), isNull);
    },
  );

  test(
    'list loops use the outer sequence and preserve PGC section restrictions',
    () {
      final a = _video(_a, _parts), b = _video(_b, [_third]);
      expect(firstVideoSource(b), (id: _a, cid: '101'));
      final queue = WatchLaterQueue(
        id: 'queue',
        scope: 'guest',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: b.summary),
          WatchLaterQueueItem(video: a.summary),
        ],
      );
      expect(firstVideoSource(a, queue: queue), (id: _b, cid: null));
      expect(
        adjacentPgcEpisode(_season, _episodes[1], 1, loop: true),
        _episodes[0],
      );
      expect(
        adjacentPgcEpisode(_season, _episodes[2], 1, loop: true),
        _episodes[2],
      );
      final restricted = PgcSeason(
        id: _season.id,
        title: '',
        episodes: [
          const PgcEpisode(id: PgcEpisodeId('4'), title: '4', available: false),
          _episodes[1],
        ],
      );
      expect(
        adjacentPgcEpisode(restricted, _episodes[1], 1, loop: true),
        isNull,
      );
    },
  );

  for (final kind in ['parts', 'collection', 'queue', 'single']) {
    for (final listening in [false, true]) {
      testWidgets('list looping wraps $kind and retains listening=$listening', (
        tester,
      ) async {
        final engine = _Engine();
        final session = _session(engine);
        addTearDown(session.close);
        VideoDetail standalone(List<VideoPart> parts) => VideoDetail(
          summary: _video(_a, parts).summary,
          description: '',
          parts: parts,
        );
        final a = kind == 'parts'
            ? standalone(_parts)
            : kind == 'single'
            ? standalone([_parts[0]])
            : _video(_a, _parts);
        final b = _video(_b, [_third]);
        final queue = kind == 'queue'
            ? WatchLaterQueue(
                id: 'loop',
                scope: 'guest',
                sessionEpoch: 0,
                items: [
                  WatchLaterQueueItem(video: b.summary),
                  WatchLaterQueueItem(video: a.summary),
                ],
              )
            : null;
        var id = kind == 'collection' ? _b : _a;
        String? cid = kind == 'single'
            ? '101'
            : kind == 'parts' || kind == 'queue'
            ? '102'
            : '103';
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              for (final video in [a, b]) ...[
                videoDetailProvider(video.summary.id)
                    .overrideWith((_) => video),
                relatedVideosProvider(video.summary.id)
                    .overrideWith((_) => const []),
                videoTagsProvider(video.summary.id)
                    .overrideWith((_) => const []),
              ],
            ],
            child: MaterialApp(
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (_, update) => VideoScreen(
                    id: id,
                    initialCid: cid,
                    queue: queue,
                    onPartChanged: (part) => update(() => cid = part.cid),
                    onAdvanceVideo: (next, nextCid) => update(() {
                      id = next;
                      cid = nextCid;
                    }),
                    onOpenQueueVideo: (next, _) => update(() {
                      id = next;
                      cid = null;
                    }),
                    playerBuilder: (_, detail, part) => PlaybackPanel(
                      detail: detail,
                      part: part,
                      settings: AppSettings(
                        playbackMode: PlaybackMode.listLoop,
                        danmakuEnabled: false,
                      ),
                      window: _Window(),
                      onToggleComments: () {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _frames(tester);
        if (listening) await session.setAudioOnly(true);
        final opens = engine.opens;
        engine.end();
        engine.end();
        await _frames(tester);
        expect(session.detail?.summary.id, kind == 'queue' ? _b : _a);
        expect(session.part?.cid, kind == 'queue' ? '103' : '101');
        expect(session.audioOnly, listening);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        if (kind == 'single') {
          expect(engine.opens, opens);
          expect(engine.seeks, 1);
          engine.end();
          await _frames(tester);
          expect(engine.seeks, 2);
        } else {
          expect(engine.opens, opens + 1);
          expect(engine.options?.startPosition, Duration.zero);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await _frames(tester);
      });
    }
  }

  for (final (mode, shuffle) in [
    for (final mode in [PlaybackMode.continuous, PlaybackMode.listLoop])
      for (final shuffle in [false, true]) (mode, shuffle),
  ]) {
    testWidgets('queue order keeps source, $mode shuffle=$shuffle', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      final a = _video(_a, _parts), b = _video(_b, [_third]);
      final paged = mode == PlaybackMode.listLoop;
      final registry = WatchLaterQueueRegistry();
      final repository = _ProfileQueueRepo()..failure = false;
      final queue = paged
          ? registry.capture(
              scope: 'guest',
              sessionEpoch: 0,
              items: [WatchLaterQueueItem(video: b.summary)],
              profileSource: const ProfileVideoQueueSource(
                userId: UserId('7'),
                name: 'UP',
                order: 'click',
              ),
              nextPage: 3,
            )!
          : WatchLaterQueue(
              id: 'reverse-queue',
              scope: 'guest',
              sessionEpoch: 0,
              items: [
                WatchLaterQueueItem(video: a.summary),
                WatchLaterQueueItem(video: b.summary),
              ],
            );
      final settings = AppSettings(playbackMode: mode, danmakuEnabled: false);
      final window = _Window();
      var current = _b;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            watchLaterQueueRegistryProvider.overrideWithValue(registry),
            profileRepositoryProvider.overrideWithValue(repository),
            for (final video in [a, b]) ...[
              videoDetailProvider(video.summary.id).overrideWith((_) => video),
              relatedVideosProvider(video.summary.id).overrideWith((_) => []),
              videoTagsProvider(video.summary.id).overrideWith((_) => []),
            ],
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, update) => VideoScreen(
                  id: current,
                  queue: queue,
                  onCloseQueue: (_) {},
                  onOpenQueueVideo: (id, _) => update(() => current = id),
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
      );
      await _frames(tester);
      final panel = find.byType(WatchLaterQueuePanel);
      Finder row(VideoId id) =>
          find.descendant(of: panel, matching: find.byKey(ValueKey(id.value)));
      final reverse = findMaterialTooltip('倒序播放');
      final close = findMaterialTooltip('关闭播放列表');
      expect(
        tester.getCenter(reverse).dx,
        lessThan(tester.getCenter(close).dx),
      );
      if (!paged) {
        expect(
          tester.getCenter(row(_a)).dy,
          lessThan(tester.getCenter(row(_b)).dy),
        );
      }
      final initialPosition = session.snapshots.value.position;
      final initialGeneration = session.sourceGeneration;
      await tester.tap(reverse);
      await _frames(tester);
      expect(findMaterialTooltip('随机播放'), findsOneWidget);
      if (shuffle) {
        await tester.tap(findMaterialTooltip('随机播放'));
        await _frames(tester);
        expect(find.byIcon(Icons.shuffle), findsOneWidget);
        expect(findMaterialTooltip('顺序播放'), findsOneWidget);
      }
      if (paged) {
        final reversed = tester.widget<WatchLaterQueuePanel>(panel);
        expect(reversed.onLoadPrevious, isNull);
        expect(reversed.onLoadMore, isNotNull);
        expect(repository.calls, 0);
      } else {
        expect(
          tester.getCenter(row(_b)).dy,
          lessThan(tester.getCenter(row(_a)).dy),
        );
      }
      expect(session.detail?.summary.id, _b);
      expect(session.sourceGeneration, initialGeneration);
      expect(session.snapshots.value.position, initialPosition);
      expect(engine.opens, 1);

      for (final (id, cid) in [(_a, '101'), (_a, '102')]) {
        engine.end();
        await _frames(tester);
        expect(session.detail?.summary.id, id);
        expect(session.part?.cid, cid);
        expect(findMaterialTooltip(shuffle ? '顺序播放' : '随机播放'), findsOneWidget);
      }
      engine.end();
      await _frames(tester);
      expect(
        session.detail?.summary.id,
        mode == PlaybackMode.listLoop ? _b : _a,
      );
      expect(engine.opens, mode == PlaybackMode.listLoop ? 4 : 3);
      expect(repository.calls, paged ? 1 : 0);
      if (!shuffle) {
        await tester.tap(findMaterialTooltip('随机播放'));
        await _frames(tester);
      }
      await tester.tap(findMaterialTooltip('顺序播放'));
      await _frames(tester);
      expect(findMaterialTooltip('倒序播放'), findsOneWidget);
      expect(
        tester.getCenter(row(_a)).dy,
        lessThan(tester.getCenter(row(_b)).dy),
      );
    });
  }

  testWidgets(
    'watch later advances and wraps while the mini player stays open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final engine = _Engine();
      final session = _session(engine);
      final window = _Window(desktop: true);
      addTearDown(session.close);
      final a = _video(_a, [_parts.first]);
      final b = _video(_b, [_third]);
      final nextDetail = Completer<VideoDetail>();
      final queue = WatchLaterQueue(
        id: 'mini-loop',
        scope: 'guest',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: a.summary),
          WatchLaterQueueItem(video: b.summary),
        ],
      );
      var id = _a;
      final settings = AppSettings(
        playbackMode: PlaybackMode.listLoop,
        danmakuEnabled: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            videoDetailProvider(_a).overrideWith((_) => a),
            videoDetailProvider(_b).overrideWith((_) => nextDetail.future),
            for (final video in [a, b]) ...[
              relatedVideosProvider(video.summary.id).overrideWith((_) => []),
              videoTagsProvider(video.summary.id).overrideWith((_) => []),
            ],
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  PlaybackWindowChrome(
                    window: window,
                    onBack: () {},
                    onHome: () {},
                    onClose: () {},
                  ),
                  Expanded(
                    child: StatefulBuilder(
                      builder: (_, update) => VideoScreen(
                        id: id,
                        queue: queue,
                        onOpenQueueVideo: (next, _) => update(() => id = next),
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
                ],
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      expect(engine.opens, 1);
      expect(session.detail?.summary.id, _a);
      expect(engine.options?.startPosition, const Duration(seconds: 8));

      final captionMiniButton = find.descendant(
        of: find.byType(PlaybackWindowChrome),
        matching: findMaterialTooltip('迷你小窗'),
      );
      await tester.tap(captionMiniButton);
      await _frames(tester);
      tester.view.physicalSize = const Size(320, 180);
      await _frames(tester);
      final miniPlayer = find.byKey(const ValueKey('mini-player'));
      final miniElement = tester.element(miniPlayer);
      expect(window.miniPlayer.value, isTrue);

      for (final (next, opens) in [(_b, 2), (_a, 3)]) {
        engine.end();
        if (next == _b) {
          await _frames(tester);
          expect(id, _b);
          expect(session.detail?.summary.id, _a);
          expect(tester.element(miniPlayer), same(miniElement));
          nextDetail.complete(b);
        }
        await _frames(tester);
        expect(session.detail?.summary.id, next);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        expect(engine.opens, opens);
        expect(engine.options?.startPosition, Duration.zero);
        expect(window.miniPlayer.value, isTrue);
        expect(tester.element(miniPlayer), same(miniElement));
        expect(find.byType(VideoSurface), findsOneWidget);
      }

      expect(findMaterialTooltip('还原播放页'), findsNothing);
      await tester.tap(miniPlayer);
      await _frames(tester);
      await tester.tap(findMaterialTooltip('还原播放页'));
      tester.view.physicalSize = const Size(1200, 800);
      await _frames(tester);
      expect(miniPlayer, findsNothing);
      expect(window.miniPlayer.value, isFalse);
      expect(session.detail?.summary.id, _a);
      expect(session.snapshots.value.phase, PlaybackPhase.playing);
      expect(engine.opens, 3);
      expect(captionMiniButton, findsOneWidget);
      expect(find.byKey(const ValueKey('player-controls')), findsOneWidget);
    },
  );

  testWidgets(
    'featured always repeats the current source and ordinary playback restores its configured mode',
    (tester) async {
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      final video = _video(_a, _parts);
      final window = _Window();
      var advances = 0;

      Future<void> show(PlaybackMode mode, {required bool featured}) async {
        final player = PlaybackPageCommands(
          previousPart: () {},
          nextPart: () {},
          toggleInfo: () {},
          hasNext: true,
          onCompleted: () {
            advances++;
          },
          onLoopCompleted: () {
            advances++;
          },
          child: PlaybackPanel(
            detail: video,
            part: _parts.first,
            settings: AppSettings(playbackMode: mode, danmakuEnabled: false),
            window: window,
            onToggleComments: () {},
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [playbackSessionProvider.overrideWithValue(session)],
            child: MaterialApp(
              home: Scaffold(
                body: featured ? FeaturedPagingScope(child: player) : player,
              ),
            ),
          ),
        );
        await _frames(tester);
      }

      for (final mode in PlaybackMode.values) {
        await show(mode, featured: true);
        final seeks = engine.seeks;
        final opens = engine.opens;
        engine.end();
        engine.end();
        await _frames(tester);
        expect(engine.seeks, seeks + 1, reason: mode.name);
        expect(engine.opens, opens);
        expect(advances, 0);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        expect(session.snapshots.value.position, Duration.zero);
      }

      await show(PlaybackMode.continuous, featured: false);
      engine.end();
      await _frames(tester);
      expect(advances, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    },
  );

  for (final mode in [PlaybackMode.singleLoop, PlaybackMode.listLoop]) {
    testWidgets('$mode repeats a standalone or offline source more than once', (
      tester,
    ) async {
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      final video = _video(_a, _parts);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [playbackSessionProvider.overrideWithValue(session)],
          child: MaterialApp(
            home: Scaffold(
              body: PlaybackPanel(
                detail: video,
                part: _parts.first,
                target: mode == PlaybackMode.listLoop
                    ? const OfflinePlaybackTarget('offline')
                    : null,
                settings: AppSettings(
                  playbackMode: mode,
                  danmakuEnabled: false,
                ),
                window: _Window(),
                onToggleComments: () {},
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      final opens = engine.opens;
      for (var repeat = 1; repeat <= 3; repeat++) {
        engine.end();
        engine.end();
        await _frames(tester);
        expect(engine.opens, opens);
        expect(engine.seeks, repeat);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        expect(session.snapshots.value.position, Duration.zero);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    });

    testWidgets('expired timer blocks $mode without acknowledging it', (
      tester,
    ) async {
      final engine = _Engine();
      final session = _session(engine, now: tester.binding.clock.now);
      addTearDown(session.close);
      session.configureSettings(AppSettings(playbackMode: mode));
      await session.open(_video(_a, _parts), _parts.first);
      await session.setAudioOnly(true);
      session.sleepTimer.start(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 2));
      engine.end();
      await session.repeatCompleted(session.sourceGeneration);
      expect(session.sleepTimer.elapsed, isTrue);
      expect(engine.seeks, 0);
      expect(session.snapshots.value.desiredPlaying, isFalse);
    });
  }

  testWidgets('PGC list looping wraps within the selected section', (
    tester,
  ) async {
    final engine = _Engine();
    final session = _session(engine);
    addTearDown(session.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playbackSessionProvider.overrideWithValue(session),
          authControllerProvider.overrideWith(_Auth.new),
          pgcRepositoryProvider.overrideWithValue(_PgcRepo()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PgcScreen(
              seasonId: '1',
              playerBuilder: (_, season, episode) {
                final part = _parts.firstWhere(
                  (part) => part.cid == episode.cid,
                );
                return PlaybackPanel(
                  detail: _video(_a, [part]),
                  part: part,
                  target: PgcPlaybackTarget(
                    episode.episodeId,
                    cid: episode.cid,
                  ),
                  settings: AppSettings(
                    playbackMode: PlaybackMode.listLoop,
                    danmakuEnabled: false,
                  ),
                  window: _Window(),
                  onToggleComments: () {},
                );
              },
            ),
          ),
        ),
      ),
    );
    await _frames(tester);
    for (final cid in ['102', '101', '102']) {
      engine.end();
      engine.end();
      await _frames(tester);
      expect(session.danmakuCid, cid);
      expect(engine.options?.startPosition, Duration.zero);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await _frames(tester);
  });

  test('failed automatic replay seek stops without playing or replaying the command', () async {
    final engine = _Engine();
    final session = _session(engine);
    addTearDown(session.close);
    session.configureSettings(
      AppSettings(playbackMode: PlaybackMode.singleLoop),
    );
    await session.open(_video(_a, _parts), _parts.first);
    engine.end();
    engine.playCommands = 0;
    engine.seekFailure = const PlayerFailure(
      PlayerFailureKind.nativePlayback,
      'seek failed',
      0,
    );
    await session.repeatCompleted(session.sourceGeneration);
    expect(engine.playCommands, 0);
    expect(session.error, 'seek failed');
    expect(session.snapshots.value.desiredPlaying, isFalse);
  });

  for (final manualPlay in [false, true]) {
    test(
      'late failed loop seek cannot overwrite manual ${manualPlay ? 'play' : 'seek'}',
      () async {
        final engine = _Engine();
        final session = _session(engine);
        addTearDown(session.close);
        session.configureSettings(
          AppSettings(playbackMode: PlaybackMode.singleLoop),
        );
        await session.open(_video(_a, _parts), _parts.first);
        engine.end();
        engine.playCommands = 0;
        engine.seekFailure = const PlayerFailure(
          PlayerFailureKind.nativePlayback,
          'old seek failed',
          0,
        );
        final pending = engine.seeking = Completer<void>();
        final repeat = session.repeatCompleted(session.sourceGeneration);
        await Future<void>.delayed(Duration.zero);
        engine.seekFailure = null;
        final manual = manualPlay
            ? session.play()
            : session.seek(const Duration(seconds: 7));
        engine.seeking = null;
        pending.complete();
        await repeat;
        await manual;
        expect(session.error, isNull);
        expect(
          engine.snapshot.position,
          manualPlay ? Duration.zero : const Duration(seconds: 7),
        );
        expect(engine.playCommands, manualPlay ? 1 : 0);
      },
    );
  }

  for (final action in [
    'pause',
    'seek',
    'source',
    'permission',
    'mode',
    'mode_restore',
    'account',
  ]) {
    test('automatic replay yields to $action during its seek', () async {
      final engine = _Engine();
      var epoch = 0;
      final session = _session(engine, epoch: () => epoch);
      addTearDown(session.close);
      session.configureSettings(
        AppSettings(playbackMode: PlaybackMode.singleLoop),
      );
      await session.open(_video(_a, _parts), _parts.first);
      engine.end();
      engine.playCommands = 0;
      final pending = engine.seeking = Completer<void>();
      final replay = session.repeatCompleted(session.sourceGeneration);
      await Future<void>.delayed(Duration.zero);
      Future<void>? other;
      switch (action) {
        case 'pause':
          other = session.pause();
        case 'seek':
          other = session.seek(const Duration(seconds: 7));
        case 'source':
          other = session.open(
            _video(_b, [_third]),
            _third,
            desiredPlaying: false,
          );
        case 'permission':
          other = session.setPlaybackAllowed(false);
        case 'mode':
          session.configureSettings(
            AppSettings(playbackMode: PlaybackMode.pause),
          );
        case 'mode_restore':
          session.configureSettings(
            AppSettings(playbackMode: PlaybackMode.pause),
          );
          session.configureSettings(
            AppSettings(playbackMode: PlaybackMode.singleLoop),
          );
        case 'account':
          epoch++;
      }
      engine.seeking = null;
      pending.complete();
      await replay;
      await other;
      expect(engine.playCommands, 0);
      if (action == 'seek') {
        expect(engine.snapshot.position, const Duration(seconds: 7));
      }
      if (action == 'source') expect(session.detail?.summary.id, _b);
    });
  }

  for (final width in [390.0, 1400.0]) {
    for (final fullscreen in [false, true]) {
      testWidgets(
        'manual and continuous parts and collection width=$width fullscreen=$fullscreen',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 900);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final engine = _Engine();
          final session = _session(engine);
          addTearDown(session.close);
          final settings = ValueNotifier(
            AppSettings(continuousPlayback: false, danmakuEnabled: false),
          );
          addTearDown(settings.dispose);
          var id = _a;
          String? cid;
          final window = _Window();
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                playbackSessionProvider.overrideWithValue(session),
                authControllerProvider.overrideWith(_Auth.new),
                for (final video in [
                  _video(_a, _parts),
                  _video(_b, [_third]),
                ]) ...[
                  videoDetailProvider(video.summary.id).overrideWith((_) async {
                    if (video.summary.id == _b) {
                      await Future<void>.delayed(
                        const Duration(milliseconds: 50),
                      );
                    }
                    return video;
                  }),
                  relatedVideosProvider(video.summary.id)
                      .overrideWith((_) => const []),
                  videoTagsProvider(video.summary.id)
                      .overrideWith((_) => const []),
                ],
              ],
              child: MaterialApp(
                builder: AppNoticeHost.builder,
                home: Scaffold(
                  body: ValueListenableBuilder(
                    valueListenable: settings,
                    builder: (_, value, _) => StatefulBuilder(
                      builder: (_, update) => VideoScreen(
                        id: id,
                        initialCid: cid,
                        onPartChanged: (part) => update(() => cid = part.cid),
                        onAdvanceVideo: (next, nextCid) => update(() {
                          id = next;
                          cid = nextCid;
                        }),
                        playerBuilder: (_, detail, part) => PlaybackPanel(
                          detail: detail,
                          part: part,
                          settings: value,
                          onToggleComments: () {},
                          window: window,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await _frames(tester);
          await tester.tapAt(
            tester.getTopLeft(
                  find.byKey(const ValueKey('player-surface-tap-target')),
                ) +
                const Offset(130, 70),
          );
          await tester.pump(const Duration(milliseconds: 350));
          await tester.pump(const Duration(milliseconds: 216));
          if (fullscreen) {
            await tester.tap(findMaterialTooltip('全屏（F）'));
            await _frames(tester);
          }
          engine.end();
          await _frames(tester);
          expect(session.part?.cid, '101');
          expect(engine.opens, 1);
          final next = find.byKey(const ValueKey('player-next-episode'));
          expect(next, findsOneWidget);
          expect(tester.widget<IconButton>(next).onPressed, isNotNull);
          await tester.tap(next);
          await _frames(tester);
          expect(session.part?.cid, '102');
          expect(session.snapshots.value.desiredPlaying, isTrue);
          settings.value = settings.value.copyWith(continuousPlayback: true);
          await _frames(tester);
          engine.end();
          engine.end();
          await _frames(tester);
          expect(session.detail?.summary.id, _b);
          expect(session.part?.cid, '103');
          expect(engine.opens, 3);
          expect(engine.options?.startPosition, Duration.zero);
          expect(session.snapshots.value.desiredPlaying, isTrue);
          expect(window.fullscreen, fullscreen);
          expect(tester.widget<IconButton>(next).onPressed, isNull);
          engine.end();
          await _frames(tester);
          expect(engine.opens, 3);
          expect(session.snapshots.value.phase, PlaybackPhase.ended);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await _frames(tester);
        },
      );
    }
  }

  for (final mode in [
    'video',
    'manual',
    'disabled',
    'background',
    'background-disabled',
  ]) {
    testWidgets('parts, collection and related playback preserve $mode mode', (
      tester,
    ) async {
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      const c = VideoId('BV1234567892');
      final videos = {
        _a: _video(_a, _parts),
        _b: _video(_b, [_third]),
        c: VideoDetail(
          summary: const VideoSummary(
            id: c,
            title: '相关视频',
            coverUrl: '',
            author: 'UP',
            duration: Duration(seconds: 20),
          ),
          description: '',
          parts: const [_third],
        ),
      };
      var id = _a;
      String? cid;
      var advances = 0;
      final background = mode.startsWith('background');
      final backgroundPlayback = mode != 'background-disabled';
      final nextDetail = Completer<VideoDetail>();
      final window = _Window();
      Future<void> settlePlayback() =>
          background ? tester.idle() : _frames(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            for (final video in videos.values) ...[
              videoDetailProvider(video.summary.id).overrideWith(
                (_) async => background && video.summary.id == _b
                    ? nextDetail.future
                    : video,
              ),
              relatedVideosProvider(video.summary.id)
                  .overrideWith((_) => const []),
              filteredRelatedVideosProvider(video.summary.id).overrideWith(
                (_) => video.summary.id == c
                    ? const []
                    : [video.summary, videos[c]!.summary],
              ),
              videoTagsProvider(video.summary.id).overrideWith((_) => const []),
            ],
          ],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, update) => VideoScreen(
                  id: id,
                  initialCid: cid,
                  onPartChanged: (part) => update(() => cid = part.cid),
                  onAdvanceVideo: (next, nextCid) => update(() {
                    advances++;
                    id = next;
                    cid = nextCid;
                  }),
                  playerBuilder: (_, detail, part) => PlaybackPanel(
                    detail: detail,
                    part: part,
                    settings: AppSettings(
                      continuousPlayback: true,
                      continuousRelatedPlayback: mode != 'disabled',
                      backgroundPlayback: backgroundPlayback,
                      danmakuEnabled: false,
                    ),
                    window: window,
                    onToggleComments: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      if (background) await _pauseFrames(tester);
      if (!backgroundPlayback) {
        expect(session.snapshots.value.phase, PlaybackPhase.paused);
        engine.end();
        await tester.idle();
        expect(session.part?.cid, '101');
        expect(engine.opens, 1);
        await sendAppLifecycleState(tester, AppLifecycleState.resumed);
        await _frames(tester);
        expect(engine.opens, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        return;
      }
      if (mode == 'manual') await session.setAudioOnly(true);
      final listening = mode == 'manual';
      for (final expected in ['102', '103']) {
        final opens = engine.opens;
        engine.end();
        engine.end();
        if (background && expected == '103') {
          await tester.idle();
          expect(advances, 1);
          expect(engine.opens, opens);
          nextDetail.complete(videos[_b]);
        }
        await settlePlayback();
        expect(session.part?.cid, expected);
        expect(engine.opens, opens + 1);
        expect(session.snapshots.value.phase, PlaybackPhase.playing);
        expect(engine.options?.startPosition, Duration.zero);
        expect(session.audioOnly, listening);
        expect(
          engine.source,
          listening ? isA<ProgressiveSource>() : isA<DashPairSource>(),
        );
      }
      expect(session.detail?.summary.id, _b);
      engine.end();
      engine.end();
      await settlePlayback();
      expect(session.detail?.summary.id, mode == 'disabled' ? _b : c);
      expect(advances, mode == 'disabled' ? 1 : 2);
      expect(session.audioOnly, listening);
      if (mode != 'disabled') {
        expect(engine.options?.startPosition, Duration.zero);
        expect(
          engine.source,
          listening ? isA<ProgressiveSource>() : isA<DashPairSource>(),
        );
        engine.end();
        await settlePlayback();
        expect(advances, 2);
      }
      if (background) {
        expect(tester.binding.lifecycleState, AppLifecycleState.paused);
        final opens = engine.opens;
        await sendAppLifecycleState(tester, AppLifecycleState.resumed);
        await _frames(tester);
        expect(engine.opens, opens);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    });
  }

  for (final cancel in [
    'none',
    'pause',
    'setting',
    'account',
    'dispose',
    'error',
    'priority_restore',
  ]) {
    testWidgets('pending related completion stops on $cancel', (tester) async {
      var epoch = 0;
      final engine = _Engine();
      final session = _session(engine, epoch: () => epoch);
      addTearDown(session.close);
      final pending = Completer<List<VideoSummary>>();
      var advances = 0;
      final video = _video(_b, [_third]);
      final settings = ValueNotifier(
        AppSettings(continuousRelatedPlayback: true, danmakuEnabled: false),
      );
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            videoDetailProvider(_b).overrideWith((_) => video),
            relatedVideosProvider(_b).overrideWith((_) => const []),
            filteredRelatedVideosProvider(_b)
                .overrideWith((_) => pending.future),
            videoTagsProvider(_b).overrideWith((_) => const []),
          ],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: settings,
                builder: (_, value, _) => VideoScreen(
                  id: _b,
                  onAdvanceVideo: (_, _) => advances++,
                  playerBuilder: (_, detail, part) => PlaybackPanel(
                    detail: detail,
                    part: part,
                    settings: value,
                    window: _Window(),
                    onToggleComments: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      engine.end();
      await _frames(tester);
      switch (cancel) {
        case 'pause':
          await session.pause();
        case 'setting':
          settings.value = settings.value.copyWith(
            continuousRelatedPlayback: false,
          );
        case 'priority_restore':
          final original = settings.value;
          settings.value = original.copyWith(
            videoContinuation: const VideoContinuation.defaults().copyWith(
              order: VideoContinuationSource.values.reversed,
            ),
          );
          await _frames(tester);
          settings.value = original;
        case 'account':
          epoch++;
        case 'dispose':
          await tester.pumpWidget(const SizedBox.shrink());
        case 'error':
        case 'none':
          break;
      }
      await _frames(tester);
      if (cancel == 'error') {
        pending.completeError(const AppFailure(AppFailureKind.network, '网络异常'));
      } else {
        pending.complete([_video(_a, _parts).summary]);
      }
      await _frames(tester);
      expect(advances, cancel == 'none' ? 1 : 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    });
  }

  for (final background in [false, true]) {
    testWidgets('PGC next episode keeps playback mode background=$background', (
      tester,
    ) async {
      final engine = _Engine();
      final session = _session(engine);
      Future<void> settlePlayback() =>
          background ? tester.idle() : _frames(tester);
      addTearDown(session.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            pgcRepositoryProvider.overrideWithValue(_PgcRepo()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: PgcScreen(
                seasonId: '1',
                playerBuilder: (_, season, episode) {
                  final part = _parts.firstWhere(
                    (part) => part.cid == episode.cid,
                  );
                  return PlaybackPanel(
                    detail: _video(_a, [part]),
                    part: part,
                    target: PgcPlaybackTarget(
                      episode.episodeId,
                      cid: episode.cid,
                    ),
                    settings: AppSettings(
                      continuousPlayback: true,
                      continuousRelatedPlayback: true,
                      danmakuEnabled: false,
                    ),
                    window: _Window(),
                    onToggleComments: () {},
                  );
                },
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      if (background) {
        await _pauseFrames(tester, platform: TargetPlatform.iOS);
      } else {
        await session.setAudioOnly(true);
      }
      engine.end();
      engine.end();
      await settlePlayback();
      expect(session.contentTarget, const PgcPlaybackTarget('2', cid: '102'));
      expect(session.audioOnly, !background);
      expect(session.snapshots.value.phase, PlaybackPhase.playing);
      expect(
        engine.source,
        background ? isA<DashPairSource>() : isA<ProgressiveSource>(),
      );
      expect(engine.options?.startPosition, Duration.zero);
      engine.end();
      await settlePlayback();
      expect(session.contentTarget, const PgcPlaybackTarget('2', cid: '102'));
      if (background) {
        await sendAppLifecycleState(tester, AppLifecycleState.resumed);
      }
      expect(session.audioOnly, !background);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    });
  }

  testWidgets(
    'explicit queue keeps its boundary with related autoplay enabled',
    (tester) async {
      final engine = _Engine();
      final session = _session(engine);
      addTearDown(session.close);
      final a = _video(_a, _parts), b = _video(_b, [_third]);
      final queue = WatchLaterQueue(
        id: 'queue',
        scope: 'guest',
        sessionEpoch: 0,
        items: [
          WatchLaterQueueItem(video: a.summary),
          WatchLaterQueueItem(video: b.summary),
        ],
      );
      var id = _a;
      String? cid;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            for (final video in [a, b]) ...[
              videoDetailProvider(video.summary.id).overrideWith((_) => video),
              relatedVideosProvider(video.summary.id)
                  .overrideWith((_) => [a.summary]),
              videoTagsProvider(video.summary.id).overrideWith((_) => const []),
            ],
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (_, update) => VideoScreen(
                  id: id,
                  initialCid: cid,
                  queue: queue,
                  onOpenQueueVideo: (next, _) => update(() {
                    id = next;
                    cid = null;
                  }),
                  onPartChanged: (part) => update(() => cid = part.cid),
                  playerBuilder: (_, detail, part) => PlaybackPanel(
                    detail: detail,
                    part: part,
                    settings: AppSettings(
                      continuousPlayback: true,
                      continuousRelatedPlayback: true,
                      danmakuEnabled: false,
                    ),
                    window: _Window(),
                    onToggleComments: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      await session.setAudioOnly(true);
      for (final expected in ['102', '103']) {
        engine.end();
        await _frames(tester);
        expect(session.part?.cid, expected);
        expect(session.audioOnly, isTrue);
        expect(engine.source, isA<ProgressiveSource>());
      }
      engine.end();
      await _frames(tester);
      expect(session.detail?.summary.id, _b);
      expect(session.snapshots.value.phase, PlaybackPhase.ended);
      await tester.pumpWidget(const SizedBox.shrink());
      await _frames(tester);
    },
  );

  testWidgets(
    'hidden PGC page continues once and starts next episode at zero',
    (tester) async {
      final engine = _Engine();
      final repository = _PlaybackRepo();
      final session = _session(engine, repository: repository);
      addTearDown(session.close);
      final visible = ValueNotifier(true);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playbackSessionProvider.overrideWithValue(session),
            authControllerProvider.overrideWith(_Auth.new),
            pgcRepositoryProvider.overrideWithValue(_PgcRepo()),
          ],
          child: MaterialApp(
            builder: AppNoticeHost.builder,
            home: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: visible,
                builder: (_, active, _) => Offstage(
                  offstage: !active,
                  child: WorkspaceActivity(
                    active: active,
                    child: PgcScreen(
                      seasonId: '1',
                      playerBuilder: (_, season, episode) {
                        final part = _parts.firstWhere(
                          (part) => part.cid == episode.cid,
                        );
                        return PlaybackPanel(
                          detail: _video(_a, [part]),
                          part: part,
                          target: PgcPlaybackTarget(
                            episode.episodeId,
                            cid: episode.cid,
                          ),
                          settings: AppSettings(
                            continuousPlayback: true,
                            danmakuEnabled: true,
                          ),
                          onToggleComments: () {},
                          window: _Window(),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await _frames(tester);
      expect(session.contentTarget, const PgcPlaybackTarget('1', cid: '101'));
      expect(repository.commentRequests, isNotEmpty);
      visible.value = false;
      await _frames(tester);
      final requests = repository.commentRequests.length;
      engine.end();
      engine.end();
      await _frames(tester);
      expect(session.contentTarget, const PgcPlaybackTarget('2', cid: '102'));
      expect(engine.options?.startPosition, Duration.zero);
      expect(session.snapshots.value.desiredPlaying, isTrue);
      expect(repository.commentRequests, hasLength(requests));
      var commentNotifications = 0;
      session.danmaku.addListener(() => commentNotifications++);
      engine.publish(
        engine.snapshot.copyWith(position: const Duration(seconds: 10)),
      );
      await _frames(tester);
      expect(commentNotifications, 0);
      expect(repository.commentRequests, hasLength(requests));
      expect(session.snapshots.value.position, const Duration(seconds: 10));
      visible.value = true;
      await _frames(tester);
      expect(repository.commentRequests, contains('102:1'));
      expect(session.danmaku.frame().map((item) => item.event.id), ['current']);
      expect(engine.opens, 2);
      engine.end();
      await _frames(tester);
      expect(engine.opens, 2);
      await tester.pumpWidget(const SizedBox());
      await _frames(tester);
    },
  );

  test(
    'next source rejects account epoch changes and preserves manual pause',
    () async {
      var epoch = 0;
      final engine = _Engine();
      final session = _session(engine, epoch: () => epoch);
      final owner = Object();
      session.attach(owner);
      session.configureSettings(AppSettings(autoPlay: false));
      final video = _video(_a, _parts);
      await session.activate(owner, video, _parts[0]);
      expect(
        session.prepareNextVideo(_a, '101', nextId: _a, nextCid: '102'),
        isTrue,
      );
      await session.activate(owner, video, _parts[1]);
      expect(engine.options?.play, isFalse);
      engine.end();
      epoch++;
      expect(
        session.prepareNextVideo(_a, '102', nextId: _b, completed: true),
        isFalse,
      );
      await session.close();
    },
  );

  for (final cancel in ['none', 'mode', 'mode_restore', 'source']) {
    testWidgets(
      'failed first-page loop retries explicitly and respects $cancel',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1400, 900);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final engine = _Engine();
        final session = _session(engine);
        addTearDown(session.close);
        final registry = WatchLaterQueueRegistry();
        final repository = _ProfileQueueRepo();
        final a = _video(_a, _parts), b = _video(_b, [_third]);
        const c = VideoId('BV1234567892');
        final other = VideoDetail(
          summary: VideoSummary(
            id: c,
            title: '其他视频',
            coverUrl: '',
            author: 'UP',
            duration: const Duration(seconds: 20),
          ),
          description: '',
          parts: const [_third],
        );
        final initial = registry.capture(
          scope: 'guest',
          sessionEpoch: 0,
          items: [WatchLaterQueueItem(video: a.summary)],
          profileSource: const ProfileVideoQueueSource(
            userId: UserId('7'),
            name: 'UP',
            order: 'click',
          ),
        )!;
        final queue = initial.withPages([
          PlaybackQueuePage(
            page: 2,
            items: [WatchLaterQueueItem(video: b.summary)],
            hasMore: false,
          ),
        ]);
        registry.update(queue);
        final settings = ValueNotifier(
          AppSettings(
            playbackMode: PlaybackMode.listLoop,
            danmakuEnabled: false,
          ),
        );
        addTearDown(settings.dispose);
        final current = ValueNotifier(_b);
        var advances = 0;
        addTearDown(current.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              playbackSessionProvider.overrideWithValue(session),
              authControllerProvider.overrideWith(_Auth.new),
              watchLaterQueueRegistryProvider.overrideWithValue(registry),
              profileRepositoryProvider.overrideWithValue(repository),
              for (final video in [a, b, other]) ...[
                videoDetailProvider(video.summary.id)
                    .overrideWith((_) => video),
                relatedVideosProvider(video.summary.id)
                    .overrideWith((_) => const []),
                videoTagsProvider(video.summary.id)
                    .overrideWith((_) => const []),
              ],
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ValueListenableBuilder(
                  valueListenable: settings,
                  builder: (_, value, _) => ValueListenableBuilder(
                    valueListenable: current,
                    builder: (_, id, _) => VideoScreen(
                      id: id,
                      queue: queue,
                      onOpenQueueVideo: (id, _) {
                        advances++;
                        current.value = id;
                      },
                      playerBuilder: (_, detail, part) => PlaybackPanel(
                        detail: detail,
                        part: part,
                        settings: value,
                        window: _Window(),
                        onToggleComments: () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await _frames(tester);
        engine.end();
        await _frames(tester);
        expect(repository.calls, 1);
        final retry = find.widgetWithText(TextButton, '重试');
        await tester.ensureVisible(retry);
        await _frames(tester);
        expect(tester.widget<TextButton>(retry).onPressed, isNotNull);
        expect(session.detail?.summary.id, _b);
        if (cancel == 'mode') {
          settings.value = settings.value.copyWith(
            playbackMode: PlaybackMode.pause,
          );
        }
        if (cancel == 'mode_restore') {
          settings.value = settings.value.copyWith(
            playbackMode: PlaybackMode.pause,
          );
          await _frames(tester);
          settings.value = settings.value.copyWith(
            playbackMode: PlaybackMode.listLoop,
          );
        }
        if (cancel == 'source') current.value = c;
        await _frames(tester);
        repository.failure = false;
        final opens = engine.opens;
        await tester.tap(retry);
        await _frames(tester);
        expect(repository.calls, 2);
        expect(
          session.detail?.summary.id,
          cancel == 'none'
              ? _a
              : cancel == 'source'
              ? c
              : _b,
        );
        expect(engine.opens, opens + (cancel == 'none' ? 1 : 0));
        expect(advances, cancel == 'none' ? 1 : 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await _frames(tester);
      },
    );
  }
}

class _ProfileQueueRepo extends Fake implements ProfileRepository {
  bool failure = true;
  int calls = 0;
  @override
  String get accountScope => 'guest';
  @override
  int get sessionEpoch => 0;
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
    calls++;
    if (failure) throw const AppFailure(AppFailureKind.network, '首页加载失败');
    return ProfilePage(
      items: [
        ProfileEntry(
          id: _a.value,
          kind: ProfileEntryKind.video,
          title: 'A',
          video: _video(_a, _parts).summary,
        ),
      ],
      hasMore: false,
    );
  }
}

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _pauseFrames(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.android,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final binding = tester.binding;
  addTearDown(() => sendAppLifecycleState(tester, AppLifecycleState.resumed));
  await sendAppLifecycleState(tester, AppLifecycleState.paused);
  // Drain the last request made while resumed before injecting a media event.
  await tester.pump();
  expect(binding.framesEnabled, isFalse);
  expect(binding.hasScheduledFrame, isFalse);
}

PlaybackSession _session(
  _Engine engine, {
  int Function()? epoch,
  _PlaybackRepo? repository,
  DateTime Function()? now,
}) => PlaybackSession(
  engine: engine,
  repository: repository ?? _PlaybackRepo(),
  contentRepository: _ContentRepo(),
  progress: _Progress(),
  accountScope: () => 'guest',
  sessionEpoch: epoch,
  danmakuNow: () => Duration.zero,
  sleepTimerNow: now,
);

VideoDetail _interactiveFixture() => VideoDetail(
  summary: _video(_a, _parts).summary,
  description: '',
  parts: [_parts.first],
  collection: _collection,
  isInteractive: true,
);

final class _InteractiveVideo implements InteractiveVideoRepository {
  final rootStarted = Completer<void>();
  final root = Completer<List<InteractiveVideoChoice>>();
  final nodes = <String?>[];
  final cancellations = <RequestCancellation>[];
  int versions = 0;

  @override
  Future<String> loadGraphVersion(
    VideoId id,
    String cid, {
    required RequestCancellation cancellation,
  }) async {
    versions++;
    return '100';
  }

  @override
  Future<List<InteractiveVideoChoice>> loadChoices(
    VideoId id,
    String graphVersion, {
    String? edgeId,
    required RequestCancellation cancellation,
  }) async {
    nodes.add(edgeId);
    cancellations.add(cancellation);
    if (edgeId == null && !rootStarted.isCompleted) rootStarted.complete();
    return switch (edgeId) {
      null => root.future,
      '1' => const [
        InteractiveVideoChoice(edgeId: '2', cid: '102', label: '继续剧情'),
      ],
      _ => const [],
    };
  }
}

class _Engine extends CardFakeEngine {
  Completer<void>? seeking;
  PlayerFailure? seekFailure;
  int playCommands = 0;
  @override
  Future<void> seek(Duration target) async {
    final failure = seekFailure;
    await seeking?.future;
    if (failure != null) throw failure;
    await super.seek(target);
  }

  void end() => publish(
    snapshot.copyWith(
      phase: PlaybackPhase.ended,
      position: const Duration(seconds: 20),
      desiredPlaying: false,
    ),
  );
  @override
  Future<void> play() async {
    playCommands++;
    publish(
      snapshot.copyWith(phase: PlaybackPhase.playing, desiredPlaying: true),
    );
  }

  @override
  Future<void> pause() async => publish(
    snapshot.copyWith(phase: PlaybackPhase.paused, desiredPlaying: false),
  );
  @override
  Future<void> setRate(double value) async =>
      publish(snapshot.copyWith(rate: value));
  @override
  Future<void> setVolume(double value) async =>
      publish(snapshot.copyWith(volume: value));
}

class _PlaybackRepo extends Fake implements PlaybackRepository {
  final commentRequests = <String>[];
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
  }) async {
    commentRequests.add('$cid:$segment');
    return [
      for (final (id, second) in [('expired', 0), ('current', 9)])
        TimedComment(
          id: id,
          position: Duration(seconds: second),
          text: id,
          mode: 1,
          color: 0xffffff,
          fontSize: 24,
        ),
    ];
  }

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) async => [];
}

class _ContentRepo extends Fake implements ContentPlaybackRepository {
  @override
  Future<PlaybackMedia> resolve(
    ContentPlaybackTarget target, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) async => cardPreviewMedia();
}

class _Progress extends Fake implements PlaybackProgressStore {
  @override
  Future<Duration?> read(String scope, VideoId video, String cid) async =>
      const Duration(seconds: 8);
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

class _Window extends WindowService {
  _Window({this.desktop = false});

  final bool desktop;
  bool fullscreen = false;
  @override
  bool get hasDesktopWindow => desktop;
  @override
  bool get supportsBackgroundAudio => true;
  @override
  Future<void> setMiniPlayer(bool enabled) async => miniPlayer.value = enabled;
  @override
  Future<void> setFullScreen(
    bool value, {
    FullScreenOrientation? orientation,
  }) async {
    fullscreen = value;
  }
}

class _Auth extends AuthController {
  @override
  AuthState build() => const AuthState();
}

class _PgcRepo extends Fake implements PgcRepository {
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
  }) async => _season;
}
