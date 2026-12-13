import 'dart:async';

import 'package:bili_api/bili_api.dart' show VideoIdentifiers;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/playback_mode.dart';
import '../../../domain/video.dart';
import '../../../shared/ui/playback_page_commands.dart';
import '../../../shared/ui/state_view.dart';
import '../../feed/application/watch_later_removal_controller.dart';
import '../../playback/domain/casting.dart';
import '../application/playback_queue_controller.dart';
import '../application/video_controller.dart';
import '../application/video_extras_controller.dart';
import '../domain/video_playback_sequence.dart';
import '../domain/video_queue_order.dart';
import '../domain/watch_later_queue.dart';
import 'video_episode_list.dart';
import 'watch_later_queue_panel.dart';

final class VideoCastingEpisodes {
  final _details = <VideoId, VideoDetail>{};
  int? _epoch;

  CastingEpisodes bind({
    required WidgetRef ref,
    required VideoDetail seed,
    required bool Function() isOwnerCurrent,
    WatchLaterQueue? queue,
    VideoQueueSequence queueSequence = VideoQueueSequence.sequential,
    String? reversedPlaybackCollectionId,
    String? reversedDisplayCollectionId,
  }) {
    final epochOf = ref.read(sessionEpochProvider);
    final epoch = epochOf();
    if (_epoch != epoch) {
      _details.clear();
      _epoch = epoch;
    }
    return _VideoCastingSequence(
      cache: this,
      ref: ref,
      seed: seed,
      originalQueue: queue,
      queueSequence: queueSequence,
      reversedPlaybackCollectionId: reversedPlaybackCollectionId,
      reversedDisplayCollectionId: reversedDisplayCollectionId,
      isActive: () => epochOf() == epoch && isOwnerCurrent(),
    ).commands;
  }

  void _remember(VideoDetail detail) {
    final id = detail.summary.id;
    _details.remove(id);
    _details[id] = detail;
    if (_details.length > 4) _details.remove(_details.keys.first);
  }
}

final class _VideoCastingSequence {
  const _VideoCastingSequence({
    required this.cache,
    required this.ref,
    required this.seed,
    required this.originalQueue,
    required this.queueSequence,
    required this.reversedPlaybackCollectionId,
    required this.reversedDisplayCollectionId,
    required this.isActive,
  });

  final VideoCastingEpisodes cache;
  final WidgetRef ref;
  final VideoDetail seed;
  final WatchLaterQueue? originalQueue;
  final VideoQueueSequence queueSequence;
  final String? reversedPlaybackCollectionId, reversedDisplayCollectionId;
  final bool Function() isActive;

  CastingEpisodes get commands => CastingEpisodes(
    canPick: _canPick,
    titleFor: _titleFor,
    isInteractive: (current) {
      final id = _videoId(current);
      return id != null && isActive() && _cached(id)?.isInteractive == true;
    },
    picker: (current, select) => _canPick(current)
        ? _CastingVideoPicker(
            key: ValueKey((current.bvid, current.cid)),
            sequence: this,
            current: current,
            select: select,
          )
        : null,
    next: _next,
  );

  VideoId? _videoId(CastMediaRequest current) {
    if (current.isLive || current.episodeId != null) return null;
    final id = VideoId(current.bvid ?? '');
    if (id.isValid) return id;
    final known = [seed, ...cache._details.values];
    if (current.aid case final aid?) {
      final matched = known.where((video) => video.aid == aid).firstOrNull;
      if (matched != null) return matched.summary.id;
      final bvid = VideoIdentifiers.bvidFromAid(aid);
      if (bvid != null) return VideoId(bvid);
    }
    final cid = current.cid;
    if (cid == null) return null;
    return <VideoId>{
      for (final video in known)
        if (video.parts.any((part) => part.cid == cid)) video.summary.id,
      for (final entry
          in seed.collection?.entries ?? const <VideoCollectionEntry>[])
        if (entry.parts.any((part) => part.cid == cid)) entry.id,
    }.singleOrNull;
  }

  VideoDetail? _cached(VideoId id) =>
      id == seed.summary.id ? seed : cache._details[id];

  VideoCollectionEntry? _collectionEntry(VideoId id) =>
      seed.collection?.entries.where((entry) => entry.id == id).firstOrNull;

  String? _titleFor(CastMediaRequest current) {
    if (!isActive()) return null;
    final id = _videoId(current);
    if (id == null) return null;
    final video = _cached(id);
    final entry = _collectionEntry(id);
    final title =
        video?.summary.title ??
        entry?.title ??
        _queue(
          ref,
          id,
        )?.items.where((item) => item.video.id == id).firstOrNull?.video.title;
    return title == null
        ? null
        : _partTitle(
            title,
            video?.parts ?? entry?.parts ?? const [],
            current.cid,
          );
  }

  String _partTitle(String title, List<VideoPart> parts, String? cid) {
    if (parts.length < 2) return title;
    final part = parts.where((part) => part.cid == cid).firstOrNull;
    if (part == null) return title;
    final partTitle = part.title.trim();
    if (partTitle == title) return title;
    return '$title · ${partTitle.isEmpty ? 'P${part.page}' : partTitle}';
  }

  VideoCollection? _collection(VideoDetail detail) {
    final origin = seed.collection;
    if (origin?.entries.any((entry) => entry.id == detail.summary.id) == true) {
      return origin;
    }
    return detail.collection;
  }

  bool _canPick(CastMediaRequest current) {
    final id = _videoId(current);
    if (id == null || !isActive()) return false;
    final queue = _queue(ref, id);
    if (originalQueue != null) {
      final currentParts =
          _cached(id)?.parts.length ??
          queue?.items
              .where((item) => item.video.id == id)
              .firstOrNull
              ?.video
              .partCount;
      return queue != null &&
          (queue.items.any((item) => item.video.id != id) ||
              (queue.isPaged && (queue.hasPrevious || queue.hasMore)) ||
              (currentParts ?? 0) > 1);
    }
    final video = _cached(id);
    if (video == null) {
      final entry = _collectionEntry(id);
      return entry != null &&
          (entry.parts.length > 1 ||
              (seed.collection?.entries.length ?? 0) > 1);
    }
    return !video.isInteractive &&
        (video.parts.length > 1 ||
            _collection(video)?.entries.any((entry) => entry.id != id) == true);
  }

  WatchLaterQueue? _queue(
    WidgetRef reader,
    VideoId current, {
    bool watch = false,
  }) {
    final original = originalQueue;
    if (original == null || original.sessionEpoch != cache._epoch) return null;
    final provider = playbackQueueProvider(original.id);
    final latest = original.isPaged || original.isWatchLater
        ? (watch ? reader.watch(provider) : reader.read(provider)).queue
        : null;
    final queue = original.isPaged ? latest : latest ?? original;
    if (queue == null ||
        queue.scope != original.scope ||
        queue.sessionEpoch != original.sessionEpoch) {
      return null;
    }
    if (!queue.isWatchLater) return queue;
    final removal = watchLaterRemovalProvider(queue.scope);
    return queue.withoutRemoved(
      (watch ? reader.watch(removal) : reader.read(removal)).removed,
      current: current,
    );
  }

  Future<VideoDetail> _detail(WidgetRef reader, VideoId id) async {
    final cached = _cached(id);
    if (cached != null) return cached;
    final provider = videoDetailProvider(id);
    final subscription = reader.listenManual(provider, (_, _) {});
    try {
      return await reader
          .read(provider.future)
          .timeout(
            const Duration(seconds: 25),
            onTimeout: () =>
                throw const AppFailure(AppFailureKind.timeout, '视频详情加载超时，请重试'),
          );
    } finally {
      subscription.close();
    }
  }

  Future<CastingEpisode?> _resolve(
    WidgetRef reader,
    CastMediaRequest current,
    VideoSequenceTarget target,
    bool Function() active,
  ) async {
    if (!active()) return null;
    final detail = await _detail(reader, target.id);
    if (!active()) return null;
    final part = target.cid == null
        ? detail.parts.firstOrNull
        : detail.parts.where((part) => part.cid == target.cid).firstOrNull;
    if (part == null) {
      throw const AppFailure(AppFailureKind.notFound, '找不到要投屏的分 P');
    }
    cache._remember(detail);
    return (
      request: CastMediaRequest(
        aid: detail.aid,
        bvid: detail.summary.id.value,
        cid: part.cid,
        quality: current.quality,
        speed: current.speed,
        danmakuEnabled: current.danmakuEnabled,
      ),
      title: _partTitle(detail.summary.title, detail.parts, part.cid),
    );
  }

  Future<CastingEpisode?> _next(
    CastMediaRequest current, {
    required PlaybackMode mode,
    required bool continuousPlayback,
    required bool continuousRelatedPlayback,
    required bool Function() isCurrent,
  }) async {
    final id = _videoId(current);
    final cid = current.cid;
    final loop = mode == PlaybackMode.listLoop;
    bool active() => isActive() && isCurrent();
    if (id == null ||
        cid == null ||
        !active() ||
        (!loop && mode != PlaybackMode.continuous) ||
        (!loop &&
            !continuousPlayback &&
            (!continuousRelatedPlayback || originalQueue != null))) {
      return null;
    }
    try {
      final video = await _detail(ref, id);
      if (!active() ||
          video.isInteractive ||
          !video.parts.any((part) => part.cid == cid)) {
        return null;
      }
      cache._remember(video);
      var queue = _queue(ref, id);
      if (originalQueue != null && queue == null) return null;
      final collection = _collection(video);
      final reverseCollection =
          reversedPlaybackCollectionId != null &&
          reversedPlaybackCollectionId == collection?.id;
      VideoSequenceTarget? adjacent() => adjacentVideoSource(
        video,
        cid,
        1,
        queue: queue,
        collection: collection,
        queueSequence: queueSequence,
        reverseCollection: reverseCollection,
      );
      var target = adjacent();
      final direction = queueSequence.pageDirection;
      if (target == null &&
          queue != null &&
          queue.isPaged &&
          (queue.hasPageInDirection(direction) ||
              (queue.indexOf(id) < 0 && queue.pageOf(id) != null))) {
        final provider = playbackQueueProvider(queue.id);
        await ref
            .read(provider.notifier)
            .prepareAdjacent(id, 1, sequence: queueSequence);
        if (!active()) return null;
        _checkPageResult(queue.id, direction);
        queue = _queue(ref, id);
        if (queue == null) return null;
        target = adjacent();
      }
      if (target != null && !loop && !continuousPlayback) return null;
      if (target == null && loop) {
        if (queue != null && queue.hasPageInDirection(direction)) return null;
        if (queue != null && queue.hasPageInDirection(-direction)) {
          final provider = playbackQueueProvider(queue.id);
          await ref
              .read(provider.notifier)
              .prepareFirst(id, reversed: direction < 0);
          if (!active()) return null;
          _checkPageResult(queue.id, direction);
          queue = _queue(ref, id);
          if (queue == null) return null;
        }
        target = firstVideoSource(
          video,
          queue: queue,
          collection: collection,
          queueSequence: queueSequence,
          reverseCollection: reverseCollection,
        );
      }
      if (target == null &&
          !loop &&
          originalQueue == null &&
          continuousRelatedPlayback) {
        final provider = filteredRelatedVideosProvider(id);
        final subscription = ref.listenManual(provider, (_, _) {});
        try {
          final videos = await ref
              .read(provider.future)
              .timeout(
                const Duration(seconds: 25),
                onTimeout: () => throw const AppFailure(
                  AppFailureKind.timeout,
                  '相关视频加载超时，已停止连续播放',
                ),
              );
          if (!active()) return null;
          final related = videos.where((item) => item.id != id).firstOrNull;
          if (related != null) target = (id: related.id, cid: null);
        } finally {
          subscription.close();
        }
      }
      return target == null
          ? null
          : await _resolve(ref, current, target, active);
    } catch (_) {
      if (!active()) return null;
      rethrow;
    }
  }

  void _checkPageResult(String queueId, int direction) {
    final message = ref
        .read(playbackQueueProvider(queueId))
        .messageFor(direction);
    if (message != null) throw AppFailure(AppFailureKind.playback, message);
  }
}

final class _CastingVideoPicker extends ConsumerStatefulWidget {
  const _CastingVideoPicker({
    super.key,
    required this.sequence,
    required this.current,
    required this.select,
  });

  final _VideoCastingSequence sequence;
  final CastMediaRequest current;
  final ValueChanged<CastingEpisode> select;

  @override
  ConsumerState<_CastingVideoPicker> createState() =>
      _CastingVideoPickerState();
}

final class _CastingVideoPickerState
    extends ConsumerState<_CastingVideoPicker> {
  VideoSequenceTarget? _pending;
  Object? _error;
  bool _loading = false;

  Future<void> _select(VideoSequenceTarget target, {bool retry = false}) async {
    final sequence = widget.sequence;
    final current = widget.current;
    final select = widget.select;
    if (_loading ||
        !sequence.isActive() ||
        (target.id == sequence._videoId(current) &&
            (target.cid == null || target.cid == current.cid))) {
      return;
    }
    bool active() =>
        mounted && identical(current, widget.current) && sequence.isActive();
    if (retry) ref.invalidate(videoDetailProvider(target.id));
    setState(() {
      _loading = true;
      _pending = target;
      _error = null;
    });
    try {
      final next = await sequence._resolve(ref, current, target, active);
      if (next != null && active()) {
        select(next);
      }
    } catch (error) {
      if (active()) _error = error;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sequence = widget.sequence;
    final id = sequence._videoId(widget.current);
    if (id == null) return const SizedBox.shrink();
    if (_loading) return const StateView.loading(message: '正在准备投屏…');
    if ((_error, _pending) case (final error?, final target?)) {
      return StateView.error(
        message: error is AppFailure ? error.message : '选集加载失败，请重试',
        onAction: () => unawaited(_select(target, retry: true)),
      );
    }
    var video = sequence._cached(id);
    final cid = widget.current.cid;
    final queue = sequence._queue(ref, id, watch: true);
    if (video == null && (queue == null || queue.indexOf(id) >= 0)) {
      final provider = videoDetailProvider(id);
      final detail = ref.watch(provider);
      video = detail.asData?.value;
      if (video == null && queue == null) {
        return detail.hasError
            ? StateView.error(
                message: '当前投屏视频的选集加载失败',
                onAction: () => ref.invalidate(provider),
              )
            : const StateView.loading(message: '正在加载投屏选集…');
      }
    }
    if (queue != null) {
      final pageDirection = sequence.queueSequence.pageDirection;
      final provider = playbackQueueProvider(queue.id);
      final state = queue.isPaged ? ref.watch(provider) : null;
      Future<void> load(int direction) async {
        if (!sequence.isActive()) return;
        final controller = ref.read(provider.notifier);
        if (direction == pageDirection && ref.read(provider).restartPending) {
          await controller.prepareFirst(id, reversed: pageDirection < 0);
          return;
        }
        await (direction < 0
            ? controller.loadPrevious(id)
            : controller.loadMore(id));
      }

      return WatchLaterQueuePanel(
        queue: queue,
        current: id,
        currentCid: cid,
        currentParts: video?.parts ?? const [],
        expanded: true,
        onToggle: () {},
        sequence: sequence.queueSequence,
        titlesOnly: true,
        onSelect: (id) => unawaited(_select((id: id, cid: null))),
        onSelectPart: (id, part) => unawaited(_select((id: id, cid: part.cid))),
        onLoadMore:
            queue.isPaged &&
                (queue.hasPageInDirection(pageDirection) ||
                    state?.restartPending == true)
            ? () => unawaited(load(pageDirection))
            : null,
        onLoadPrevious:
            queue.isPaged && queue.hasPageInDirection(-pageDirection)
            ? () => unawaited(load(-pageDirection))
            : null,
        loadingMore:
            state?.loading == true && state?.direction == pageDirection,
        loadingPrevious:
            state?.loading == true && state?.direction == -pageDirection,
        loadMoreMessage: state?.messageFor(pageDirection),
        loadPreviousMessage: state?.messageFor(-pageDirection),
      );
    }
    final selected = video?.parts.where((part) => part.cid == cid).firstOrNull;
    if (video == null ||
        selected == null ||
        video.isInteractive ||
        sequence.originalQueue != null) {
      return const StateView.empty(message: '没有可供投屏的选集');
    }
    final collection = sequence._collection(video);
    return VideoCollectionPicker(
      video: video,
      selected: selected,
      collection: collection,
      reversed:
          sequence.reversedDisplayCollectionId != null &&
          sequence.reversedDisplayCollectionId == collection?.id,
      onSelect: (id, part) => unawaited(_select((id: id, cid: part?.cid))),
    );
  }
}
