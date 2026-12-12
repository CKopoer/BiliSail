import 'dart:math';

import '../../../domain/video.dart';
import 'watch_later_queue.dart';

enum VideoQueueOrder { sequential, reversed, shuffled }

/// One playback page owns this order. Source pages always retain their original
/// ordering so switching back or fetching an adjacent page needs no new query.
final class VideoQueueSequence {
  const VideoQueueSequence._(this.order, this.pageDirection, [this._shuffle]);

  static const sequential = VideoQueueSequence._(VideoQueueOrder.sequential, 1);
  static const reversed = VideoQueueSequence._(VideoQueueOrder.reversed, -1);

  factory VideoQueueSequence.shuffled(
    WatchLaterQueue queue,
    VideoId current, {
    Random? random,
  }) {
    // If opened on the last page, continue towards the remaining earlier pages.
    final direction = queue.hasPrevious && !queue.hasMore ? -1 : 1;
    final shuffle = _QueueShuffle(random ?? Random());
    shuffle.start(queue, current, keepCurrent: true);
    return VideoQueueSequence._(VideoQueueOrder.shuffled, direction, shuffle);
  }

  final VideoQueueOrder order;
  final int pageDirection;
  final _QueueShuffle? _shuffle;

  VideoQueueSequence next(WatchLaterQueue queue, VideoId current) =>
      switch (order) {
        VideoQueueOrder.sequential => reversed,
        VideoQueueOrder.reversed => VideoQueueSequence.shuffled(queue, current),
        VideoQueueOrder.shuffled => sequential,
      };

  List<WatchLaterQueueItem> items(WatchLaterQueue queue) {
    final shuffle = _shuffle;
    if (shuffle != null) {
      shuffle.sync(queue, pageDirection);
      return shuffle.items;
    }
    return pageDirection > 0
        ? queue.items
        : queue.items.reversed.toList(growable: false);
  }

  WatchLaterQueueItem? adjacent(WatchLaterQueue queue, VideoId id, int step) {
    final shuffle = _shuffle;
    if (shuffle == null) return queue.adjacent(id, step * pageDirection);
    shuffle.sync(queue, pageDirection);
    return shuffle.adjacent(id, step);
  }

  WatchLaterQueueItem? restart(WatchLaterQueue queue, VideoId current) {
    if (queue.hasPageInDirection(-pageDirection)) return null;
    _shuffle?.start(queue, current, keepCurrent: false);
    return items(queue).firstOrNull;
  }
}

/// Keep a permutation only for the bounded window. Rebuilds, removals and
/// paging must not change the relative order of surviving entries.
final class _QueueShuffle {
  _QueueShuffle(this._random);
  final Random _random;
  late WatchLaterQueue _source;
  late List<VideoId> _order;
  late Map<VideoId, WatchLaterQueueItem> _available;
  late List<WatchLaterQueueItem> items;

  void start(
    WatchLaterQueue queue,
    VideoId current, {
    required bool keepCurrent,
  }) {
    final ids = [for (final item in queue.items) item.video.id];
    final hasCurrent = ids.remove(current);
    ids.shuffle(_random);
    if (hasCurrent) {
      // At wrap, reinsert the previous video anywhere except the first slot.
      final index = keepCurrent || ids.isEmpty
          ? 0
          : 1 + _random.nextInt(ids.length);
      ids.insert(index, current);
    }
    _publish(queue, ids);
  }

  void sync(WatchLaterQueue queue, int direction) {
    if (identical(queue, _source)) return;
    final incoming = {for (final item in queue.items) item.video.id};
    // The window may evict the playing page. Keep its position while the
    // queue has a page hint, but never display or play an evicted entry.
    final retained = [
      for (final id in _order)
        if (incoming.remove(id) || queue.pageHints.containsKey(id)) id,
    ];
    final added = incoming.toList()..shuffle(_random);
    final prepend =
        queue.pages.isNotEmpty &&
        _source.pages.isNotEmpty &&
        (direction > 0
            ? queue.pages.first.page < _source.pages.first.page
            : queue.pages.last.page > _source.pages.last.page);
    _publish(
      queue,
      prepend ? [...added, ...retained] : [...retained, ...added],
    );
  }

  void _publish(WatchLaterQueue queue, List<VideoId> ids) {
    _source = queue;
    _order = ids;
    _available = {for (final item in queue.items) item.video.id: item};
    items = List.unmodifiable([for (final id in ids) ?_available[id]]);
  }

  WatchLaterQueueItem? adjacent(VideoId id, int step) {
    final index = _order.indexOf(id);
    if (index < 0 || step == 0) return null;
    for (var i = index + step; i >= 0 && i < _order.length; i += step) {
      if (_available[_order[i]] case final item?) return item;
    }
    return null;
  }
}
