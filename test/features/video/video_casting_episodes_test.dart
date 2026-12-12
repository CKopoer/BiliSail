import 'dart:async';

import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/playback_mode.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:bilisail/features/video/application/playback_queue_controller.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/application/video_extras_controller.dart';
import 'package:bilisail/features/video/domain/video_queue_order.dart';
import 'package:bilisail/features/video/domain/watch_later_queue.dart';
import 'package:bilisail/features/video/presentation/video_casting_episodes.dart';
import 'package:bilisail/shared/application/recommendation_filter_provider.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/input_test_app.dart';

const _first = VideoId('BV1abc123456');
const _second = VideoId('BV17x411w7KC');
const _third = VideoId('BV1xyz123456');

VideoPart _part(String cid, int page) => VideoPart(
  cid: cid,
  page: page,
  title: '分 P $cid',
  duration: const Duration(minutes: 1),
);

VideoDetail _video(VideoId id, String title, List<VideoPart> parts) =>
    VideoDetail(
      summary: VideoSummary(
        id: id,
        title: title,
        coverUrl: '',
        author: '',
        duration: Duration(minutes: parts.length),
      ),
      description: '',
      parts: parts,
    );

CastMediaRequest _request(VideoId id, String cid) => CastMediaRequest(
  bvid: id.value,
  cid: cid,
  quality: 80,
  position: const Duration(seconds: 12),
  danmakuEnabled: false,
);

Future<CastingEpisode?> _next(
  CastingEpisodes episodes,
  CastMediaRequest current, {
  PlaybackMode mode = PlaybackMode.continuous,
  bool continuous = true,
  bool related = false,
}) => episodes.next(
  current,
  mode: mode,
  continuousPlayback: continuous,
  continuousRelatedPlayback: related,
  isCurrent: () => true,
);

void main() {
  final first = _video(_first, '第一个视频', [_part('11', 1), _part('12', 2)]);
  final second = _video(_second, '第二个视频', [_part('21', 1), _part('22', 2)]);
  final third = _video(_third, '第三个视频', [_part('31', 1)]);

  testWidgets(
    'casting follows the remote part and retains a reversed collection',
    (tester) async {
      final seed = VideoDetail(
        summary: second.summary,
        parts: second.parts,
        description: '',
        collection: VideoCollection(
          id: '1',
          title: '合集',
          entries: [
            for (final video in [first, second])
              VideoCollectionEntry(
                id: video.summary.id,
                title: video.summary.title,
                parts: video.parts,
              ),
          ],
        ),
      );
      final ref = await _mount(tester, [first, second]);
      final episodes = VideoCastingEpisodes().bind(
        ref: ref,
        seed: seed,
        reversedPlaybackCollectionId: '1',
        isOwnerCurrent: () => true,
      );
      const reportedPart = CastMediaRequest(cid: '11', quality: 80);
      expect(episodes.canPick(reportedPart), isTrue);
      expect(episodes.titleFor(reportedPart), '第一个视频 · 分 P 11');
      final secondPart = await _next(episodes, _request(_second, '21'));
      expect(secondPart?.request.cid, '22');
      expect(secondPart?.request.position, Duration.zero);
      expect(secondPart?.request.quality, 80);
      expect(secondPart?.request.danmakuEnabled, isFalse);
      final crossVideo = await _next(episodes, secondPart!.request);
      expect(crossVideo?.request.bvid, _first.value);
      expect(crossVideo?.request.cid, '11');
      expect(episodes.canPick(crossVideo!.request), isTrue);
      expect((await _next(episodes, crossVideo.request))?.request.cid, '12');
      final wrapped = await _next(
        episodes,
        _request(_first, '12'),
        mode: PlaybackMode.listLoop,
      );
      expect(wrapped?.request.bvid, _second.value);
      expect(wrapped?.request.cid, '21');
    },
  );

  testWidgets(
    'casting uses related playback only when its normal sequence is exhausted',
    (tester) async {
      final ref = await _mount(
        tester,
        [first, third],
        related: [third.summary],
      );
      final episodes = VideoCastingEpisodes().bind(
        ref: ref,
        seed: first,
        isOwnerCurrent: () => true,
      );
      expect(
        await _next(
          episodes,
          _request(_first, '11'),
          continuous: false,
          related: true,
        ),
        isNull,
      );
      final related = await _next(
        episodes,
        _request(_first, '12'),
        continuous: false,
        related: true,
      );
      expect(related?.request.bvid, _third.value);
      expect(related?.request.cid, '31');
      expect(episodes.canPick(related!.request), isFalse);
    },
  );

  testWidgets(
    'the explicit cast queue selects a remote entry and advances its own parts',
    (tester) async {
      final picker = ValueNotifier<Widget?>(null);
      addTearDown(picker.dispose);
      final ref = await _mount(
        tester,
        [first, second, third],
        related: [third.summary],
        picker: picker,
      );
      final episodes = VideoCastingEpisodes().bind(
        ref: ref,
        seed: first,
        isOwnerCurrent: () => true,
        queue: WatchLaterQueue(
          id: 'folder',
          scope: 'guest',
          sessionEpoch: 0,
          favoriteTitle: '收藏',
          items: [
            for (final video in [first, second])
              WatchLaterQueueItem(video: video.summary),
          ],
        ),
      );
      final targets = <CastingEpisode>[];
      expect(
        episodes.titleFor(
          const CastMediaRequest(aid: '170001', cid: null, quality: 80),
        ),
        '第二个视频',
      );
      picker.value = episodes.picker(_request(_first, '11'), targets.add);
      await tester.pumpAndSettle();
      await tester.tap(find.text('第二个视频'));
      await tester.pumpAndSettle();
      expect(targets.single.request.cid, '21');
      final next = await _next(episodes, targets.single.request);
      expect(next?.request.cid, '22');
      expect(await _next(episodes, next!.request, related: true), isNull);
    },
  );

  testWidgets(
    'cast shuffle follows the queue order, finishes parts and reshuffles on loop',
    (tester) async {
      final ref = await _mount(tester, [first, second, third]);
      final queue = WatchLaterQueue(
        id: 'folder',
        scope: 'guest',
        sessionEpoch: 0,
        favoriteTitle: '收藏',
        items: [
          for (final video in [first, second, third])
            WatchLaterQueueItem(video: video.summary),
        ],
      );
      final sequence = VideoQueueSequence.shuffled(queue, _second);
      final episodes = VideoCastingEpisodes().bind(
        ref: ref,
        seed: second,
        isOwnerCurrent: () => true,
        queue: queue,
        queueSequence: sequence,
      );
      final order = sequence.items(queue);
      final part = await _next(episodes, _request(_second, '21'));
      expect(part?.request.cid, '22');
      final next = await _next(episodes, part!.request);
      expect(next?.request.bvid, order[1].video.id.value);
      final last = order.last.video.id;
      final end = _request(last, last == _first ? '12' : '31');
      expect(await _next(episodes, end), isNull);
      final wrapped = await _next(episodes, end, mode: PlaybackMode.listLoop);
      expect(wrapped?.request.bvid, sequence.items(queue).first.video.id.value);
      expect(wrapped?.request.bvid, isNot(last.value));
    },
  );

  testWidgets(
    'the active cast remembers an interactive episode without another detail read',
    (tester) async {
      final interactive = VideoDetail(
        summary: second.summary,
        description: '',
        parts: second.parts,
        isInteractive: true,
      );
      final ref = await _mount(tester, [first, interactive]);
      final episodes = VideoCastingEpisodes().bind(
        ref: ref,
        seed: first,
        isOwnerCurrent: () => true,
        queue: WatchLaterQueue(
          id: 'folder',
          scope: 'guest',
          sessionEpoch: 0,
          favoriteTitle: '收藏',
          items: [
            WatchLaterQueueItem(video: first.summary),
            WatchLaterQueueItem(video: interactive.summary),
          ],
        ),
      );
      final target = (await _next(episodes, _request(_first, '12')))!;
      expect(target.request.bvid, _second.value);
      expect(episodes.isInteractive?.call(target.request), isTrue);
      expect(await _next(episodes, target.request), isNull);
    },
  );

  testWidgets('cast queue offers a first-page retry after a loop wrap fails', (
    tester,
  ) async {
    final picker = ValueNotifier<Widget?>(null);
    addTearDown(picker.dispose);
    final queue = WatchLaterQueue(
      id: 'folder',
      scope: 'guest',
      sessionEpoch: 0,
      profileSource: const ProfileVideoQueueSource(
        userId: UserId('5'),
        name: '投稿',
        order: 'pubdate',
      ),
      items: [WatchLaterQueueItem(video: second.summary)],
      pages: [
        PlaybackQueuePage(
          page: 2,
          items: [WatchLaterQueueItem(video: second.summary)],
          hasMore: false,
        ),
      ],
    );
    final controller = _RestartQueue(queue, first.summary);
    final ref = await _mount(
      tester,
      [first, second],
      picker: picker,
      queueController: controller,
    );
    final subscription = ref.listenManual(
      playbackQueueProvider(queue.id),
      (_, _) {},
    );
    addTearDown(subscription.close);
    final episodes = VideoCastingEpisodes().bind(
      ref: ref,
      seed: second,
      queue: queue,
      isOwnerCurrent: () => true,
    );
    final targets = <CastingEpisode>[];
    picker.value = episodes.picker(_request(_second, '22'), targets.add);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(controller.restarts, [(_second, false)]);
    expect(find.text('第一个视频'), findsOneWidget);
    expect(targets, isEmpty);
  });

  testWidgets('a response from the previous account cannot advance the cast', (
    tester,
  ) async {
    var epoch = 0;
    final pending = Completer<VideoDetail>();
    final ref = await _mount(
      tester,
      [first, second],
      epoch: () => epoch,
      detail: (id) => pending.future,
    );
    final episodes = VideoCastingEpisodes().bind(
      ref: ref,
      seed: first,
      isOwnerCurrent: () => true,
      queue: WatchLaterQueue(
        id: 'folder',
        scope: 'guest',
        sessionEpoch: 0,
        favoriteTitle: '收藏',
        items: [
          for (final video in [first, second])
            WatchLaterQueueItem(video: video.summary),
        ],
      ),
    );
    final advancing = _next(episodes, _request(_first, '12'));
    await tester.pump();
    epoch++;
    pending.complete(second);
    expect(await advancing, isNull);
    expect(episodes.canPick(_request(_first, '12')), isFalse);
  });
}

Future<WidgetRef> _mount(
  WidgetTester tester,
  List<VideoDetail> videos, {
  List<VideoSummary> related = const [],
  int Function()? epoch,
  Future<VideoDetail> Function(VideoId)? detail,
  ValueNotifier<Widget?>? picker,
  _RestartQueue? queueController,
}) async {
  late WidgetRef reader;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoDetailProvider.overrideWith(
          (ref, id) =>
              detail?.call(id) ??
              Future.value(
                videos.firstWhere((video) => video.summary.id == id),
              ),
        ),
        relatedVideosProvider.overrideWith((ref, _) async => related),
        recommendationSettingsProvider.overrideWithValue(
          const RecommendationSettings.defaults(),
        ),
        if (epoch != null) sessionEpochProvider.overrideWithValue(epoch),
        if (queueController != null)
          playbackQueueProvider(queueController.id)
              .overrideWith(() => queueController),
      ],
      child: Consumer(
        builder: (_, ref, _) {
          reader = ref;
          return InputTestApp(
            home: Scaffold(
              body: picker == null
                  ? const SizedBox.shrink()
                  : ValueListenableBuilder(
                      valueListenable: picker,
                      builder: (_, child, _) =>
                          child ?? const SizedBox.shrink(),
                    ),
            ),
          );
        },
      ),
    ),
  );
  return reader;
}

final class _RestartQueue extends PlaybackQueueController {
  _RestartQueue(this.queue, this.first) : super(queue.id);

  final WatchLaterQueue queue;
  final VideoSummary first;
  final restarts = <(VideoId, bool)>[];

  @override
  PlaybackQueueState build() =>
      PlaybackQueueState(queue: queue, message: '请求失败', restartPending: true);

  @override
  Future<void> prepareFirst(VideoId current, {bool reversed = false}) async {
    restarts.add((current, reversed));
    state = PlaybackQueueState(
      queue: queue.withPages([
        PlaybackQueuePage(
          page: 1,
          items: [WatchLaterQueueItem(video: first)],
          hasMore: true,
        ),
      ]),
    );
  }
}
