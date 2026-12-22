import '../../../domain/recommendation_card.dart';
import '../../../domain/recommendation_playback_context.dart';
import '../../../domain/recommendation_settings.dart';
import '../../../domain/page_result.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import 'popular_feed.dart';
import 'app_recommendation_request.dart';
export 'app_recommendation_request.dart';

final class VideoCategory {
  const VideoCategory({required this.id, required this.name});

  final String id;
  final String name;
}

abstract interface class FeedRepository {
  Future<List<VideoCategory>> loadCategories({
    required RequestCancellation cancellation,
  });

  /// A null category selects the recommendation feed.
  Future<PageResult<VideoSummary>> loadFeed({
    required int page,
    required String? categoryId,
    required RequestCancellation cancellation,
  });

  Future<PageResult<VideoSummary>> loadPopular({
    required int page,
    required RequestCancellation cancellation,
  });
}

/// Rankings are an optional capability, separate from recommendation pagination.
abstract interface class RankingFeedRepository {
  /// Only regions listed in the official ranking directory have charts.
  Future<List<VideoCategory>> loadRankingCategories({
    required RequestCancellation cancellation,
  });

  Future<PageResult<VideoSummary>> loadRanking({
    required String categoryId,
    required RequestCancellation cancellation,
  });
}

abstract interface class PopularFeedRepository {
  Future<List<PopularWeek>> loadPopularWeeks({
    required RequestCancellation cancellation,
  });

  Future<PageResult<VideoSummary>> loadPopularWeek({
    required int number,
    required RequestCancellation cancellation,
  });

  Future<PageResult<VideoSummary>> loadPrecious({
    required RequestCancellation cancellation,
  });
}

abstract interface class RecommendationFeedbackRepository {
  String get feedbackScope;
  Future<void> rejectRecommendation(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  });
  Future<void> undoRecommendationFeedback(
    RecommendationFeedback feedback, {
    required RequestCancellation cancellation,
  });
}

abstract interface class VideoFeedbackRepository
    implements RecommendationFeedbackRepository {
  Future<RecommendationFeedback> videoFeedback({
    required String aid,
    required String ownerMid,
    required String trackId,
    required bool story,
    RecommendationFeedback? storyCard,
    required String fromSpmid,
    required RequestCancellation cancellation,
  });
}

abstract interface class AppRecommendationFeedRepository {
  Future<PageResult<VideoSummary>> loadAppRecommendations({
    required AppRecommendationRequest request,
    required RequestCancellation cancellation,
  });
}

abstract interface class DesktopRecommendationFeedRepository {
  Future<PageResult<VideoSummary>> loadDesktopRecommendations({
    required int page,
    required RequestCancellation cancellation,
  });
}

/// Optional metadata for recommendation sources that omit publication times.
abstract interface class RecommendationPublicationTimeRepository {
  Future<DateTime?> loadPublicationTime(
    VideoId id, {
    required RequestCancellation cancellation,
  });
}

abstract interface class RecommendationReportingRepository {
  Future<void> reportRecommendations(
    List<RecommendationEvent> events, {
    required RequestCancellation cancellation,
  });
}

typedef FeaturedSeed = ({
  VideoId video,
  String? cid,
  String? aid,
  String? trackId,
  StoryCardContext? storyCard,
});

abstract interface class FeaturedFeedRepository {
  Future<PageResult<VideoSummary>> loadFeatured({
    required FeaturedSource source,
    required int batch,
    required bool refresh,
    FeaturedSeed? seed,
    required RequestCancellation cancellation,
  });
}
