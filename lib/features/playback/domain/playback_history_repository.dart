import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/recommendation_playback_context.dart';

final class PlaybackHistoryTarget {
  const PlaybackHistoryTarget(
    this.video,
    this.cid, {
    this.aid,
    this.episodeId,
    this.seasonId,
    this.courseAid,
  });
  final VideoId video;
  final String cid;
  final String? aid, episodeId, seasonId, courseAid;
  String get key =>
      '${video.value}:$cid:${episodeId ?? ''}${courseAid == null ? '' : ':course:$courseAid'}';
}

typedef MobilePlaybackObservation = ({
  String session,
  int startedAtSeconds,
  Duration elapsed,
  Duration played,
  Duration actualPlayed,
  Duration paused,
  Duration maxPosition,
  int quality,
  bool vertical,
});

final class PlaybackHistoryRecord {
  const PlaybackHistoryRecord({
    required this.target,
    required this.position,
    required this.duration,
    required this.completed,
    this.recommendation,
    this.mobile,
  });
  final PlaybackHistoryTarget target;
  final Duration position, duration;
  final bool completed;
  final MobilePlaybackObservation? mobile;
  final RecommendationPlaybackContext? recommendation;

  int? get mobileIdentityRevision =>
      mobile != null && target.aid != null && target.courseAid == null
      ? recommendation?.appIdentityRevision
      : null;
}

abstract interface class PlaybackHistoryRepository {
  Future<Duration?> read(
    PlaybackHistoryTarget target, {
    required String scope,
    required RequestCancellation cancellation,
  });
  Future<void> report(
    PlaybackHistoryRecord record, {
    required String scope,
    required RequestCancellation cancellation,
  });
}
