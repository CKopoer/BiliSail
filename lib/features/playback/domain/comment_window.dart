import '../../../domain/request_cancellation.dart';
import 'playback_repository.dart';

/// Optional capability for sources that can index inside their decoder.
/// Other callers of PlaybackRepository.comments still receive wire order.
abstract interface class IndexedCommentRepository {
  Future<CommentSegment> commentSegment(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  });
}

/// A bounded protocol segment, indexed once when its response arrives.
final class CommentSegment {
  // Repositories bound decoded data before indexing. A second prefix limit
  // here would remove the end of a dense segment, including after a seek.
  CommentSegment(List<TimedComment> comments) : this._index(comments);

  CommentSegment.fromEvents(Iterable<TimedComment> events)
    : this._index(events.toList(growable: false), owned: true);

  static Future<CommentSegment> load(
    PlaybackRepository repository,
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) async {
    if (repository case final IndexedCommentRepository indexed) {
      return indexed.commentSegment(cid, segment, cancellation: cancellation);
    }
    return CommentSegment(
      await repository.comments(cid, segment, cancellation: cancellation),
    );
  }

  CommentSegment._index(List<TimedComment> comments, {bool owned = false}) {
    for (var i = 1; i < comments.length; i++) {
      if (comments[i - 1].position <= comments[i].position) continue;
      // Only unsorted replies need temporary indices for stable tie-breaking.
      final indices = List<int>.generate(comments.length, (i) => i);
      indices.sort((a, b) {
        final time = comments[a].position.compareTo(comments[b].position);
        return time != 0 ? time : a.compareTo(b);
      });
      _comments = [for (final index in indices) comments[index]];
      return;
    }
    _comments = owned ? comments : comments.toList(growable: false);
  }

  late final List<TimedComment> _comments;

  Iterable<TimedComment> between(
    Duration start,
    Duration end, {
    bool includeEnd = true,
  }) => _comments.getRange(_bound(start), _bound(end, after: includeEnd));

  int _bound(Duration position, {bool after = false}) {
    var low = 0;
    var high = _comments.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_comments[mid].position < position ||
          after && _comments[mid].position == position) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

/// Merge only the requested slices. Use half-open slices for consecutive
/// appends so all comments in one media second share a single density budget.
Iterable<TimedComment> mergeCommentWindow(
  Iterable<CommentSegment> segments,
  Duration start,
  Duration end, {
  bool includeEnd = true,
}) sync* {
  final cursors = [
    for (final segment in segments)
      segment.between(start, end, includeEnd: includeEnd).iterator,
  ]..removeWhere((cursor) => !cursor.moveNext());
  while (cursors.isNotEmpty) {
    var earliest = 0;
    for (var index = 1; index < cursors.length; index++) {
      if (cursors[index].current.position <
          cursors[earliest].current.position) {
        earliest = index;
      }
    }
    final cursor = cursors[earliest];
    yield cursor.current;
    if (!cursor.moveNext()) cursors.removeAt(earliest);
  }
}
