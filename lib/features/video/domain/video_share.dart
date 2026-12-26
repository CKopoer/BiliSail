import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../../../domain/video.dart';

/// Snapshot the current part and confirmed position when the menu opens.
final class VideoShare {
  const VideoShare(this.detail, {this.page = 1, this.position = Duration.zero});
  final VideoDetail detail;
  final int page;
  final Duration position;

  Uri link({bool timed = false}) {
    final query = {
      if (page > 1) 'p': '$page',
      if (timed && position.inSeconds > 0) 't': '${position.inSeconds}',
    };
    return Uri.https(
      'www.bilibili.com',
      '/video/${detail.summary.id.value}',
      query.isEmpty ? null : query,
    );
  }

  String get text {
    final summary = detail.summary;
    return [
      summary.title,
      if (summary.author.isNotEmpty) 'UP 主：${summary.author}',
      link(),
    ].join(' ');
  }

  String? get authorId =>
      UserId.tryParse(detail.authorMid)?.value ??
      detail.summary.authorId?.value;
}

abstract interface class VideoShareRepository {
  String get accountScope;
  int get sessionEpoch;
  Future<void> publish(String aid, String text, RequestCancellation request);
  Future<void> sendCard(
    VideoShare video,
    UserId receiver,
    RequestCancellation request,
  );
  Future<void> sendNote(
    UserId receiver,
    String text,
    RequestCancellation request,
  );
}
