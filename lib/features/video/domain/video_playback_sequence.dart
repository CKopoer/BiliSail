import '../../../domain/video.dart';
import 'watch_later_queue.dart';

typedef VideoSequenceTarget = ({VideoId id, String? cid});

/// Parts keep metadata order; collection direction is independent of UI sorting.
VideoSequenceTarget? adjacentVideoSource(
  VideoDetail video,
  String cid,
  int direction, {
  WatchLaterQueue? queue,
  VideoCollection? collection,
  bool reverseQueue = false,
  bool reverseCollection = false,
}) {
  final index = video.parts.indexWhere((part) => part.cid == cid);
  if (index < 0 || (direction != -1 && direction != 1)) return null;
  final nextPart = index + direction;
  if (nextPart >= 0 && nextPart < video.parts.length) {
    return (id: video.summary.id, cid: video.parts[nextPart].cid);
  }
  // A watch-later entry retains its originating queue as the outer sequence.
  if (queue != null) {
    final next = queue.adjacent(
      video.summary.id,
      reverseQueue ? -direction : direction,
    );
    return next == null ? null : (id: next.video.id, cid: null);
  }
  final entries = (collection ?? video.collection)?.entries;
  if (entries == null) return null;
  final current = entries.indexWhere((entry) => entry.id == video.summary.id);
  final next = current + (reverseCollection ? -direction : direction);
  if (current < 0 || next < 0 || next >= entries.length) return null;
  final entry = entries[next];
  return (id: entry.id, cid: entry.parts.firstOrNull?.cid);
}

/// A completed outer queue wraps before the current video's own parts do.
VideoSequenceTarget? firstVideoSource(
  VideoDetail video, {
  WatchLaterQueue? queue,
  VideoCollection? collection,
  bool reverseQueue = false,
  bool reverseCollection = false,
}) {
  if (queue != null) {
    if (queue.hasPageInDirection(reverseQueue ? 1 : -1)) return null;
    final first = reverseQueue
        ? queue.items.lastOrNull
        : queue.items.firstOrNull;
    return first == null ? null : (id: first.video.id, cid: null);
  }
  if ((collection ?? video.collection) case final available?) {
    if (!available.entries.any((entry) => entry.id == video.summary.id)) {
      return null;
    }
    final first = reverseCollection
        ? available.entries.lastOrNull
        : available.entries.firstOrNull;
    return first == null
        ? null
        : (id: first.id, cid: first.parts.firstOrNull?.cid);
  }
  final first = video.parts.firstOrNull;
  return first == null ? null : (id: video.summary.id, cid: first.cid);
}
