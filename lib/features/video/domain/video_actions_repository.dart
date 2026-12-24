import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';

typedef VideoActionTarget = ({VideoId id, String aid});
typedef VideoTripleResult = ({bool liked, int coinsAdded, bool favorited});

typedef VideoCoinCaptchaProof = ({
  String challenge,
  String validate,
  String seccode,
});
typedef VideoCoinCaptchaSolver = Future<VideoCoinCaptchaProof?> Function(
  String gt,
  String challenge,
  RequestCancellation cancellation,
);

final class VideoInteraction {
  const VideoInteraction({
    this.liked = false,
    this.coins = 0,
    this.favorited = false,
  });
  final bool liked;
  final int coins;
  final bool favorited;
  bool get hasTriple => liked && coins > 0 && favorited;
  VideoInteraction copyWith({bool? liked, int? coins, bool? favorited}) =>
      VideoInteraction(
        liked: liked ?? this.liked,
        coins: coins ?? this.coins,
        favorited: favorited ?? this.favorited,
      );
}

final class FavoriteFolder {
  const FavoriteFolder({
    required this.id,
    required this.title,
    required this.containsVideo,
    this.isDefault = false,
  });
  final String id;
  final String title;
  final bool containsVideo;
  final bool isDefault;

  FavoriteFolder withVideo() => FavoriteFolder(
    id: id,
    title: title,
    containsVideo: true,
    isDefault: isDefault,
  );
}

final class UnknownWriteOutcome implements Exception {
  const UnknownWriteOutcome();
}

abstract interface class VideoActionsRepository {
  String get accountScope;
  Future<VideoInteraction> load(
    VideoActionTarget target,
    RequestCancellation cancellation,
  );
  Future<List<FavoriteFolder>> folders(
    VideoActionTarget target,
    RequestCancellation cancellation,
  );
  Future<void> like(
    VideoActionTarget target,
    bool liked,
    RequestCancellation cancellation,
  );
  Future<VideoTripleResult> triple(
    VideoActionTarget target,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  });
  Future<void> coin(
    VideoActionTarget target,
    int count,
    RequestCancellation cancellation, {
    VideoCoinCaptchaSolver? solveCaptcha,
  });
  Future<void> favorite(
    VideoActionTarget target,
    List<String> add,
    List<String> remove,
    RequestCancellation cancellation,
  );
  Future<void> watchLater(
    VideoActionTarget target,
    RequestCancellation cancellation,
  );
  Future<String?> sendDanmaku(
    VideoActionTarget target,
    String cid,
    String message,
    Duration position,
    int mode,
    int color,
    RequestCancellation cancellation, {
    bool colorful = false,
  });
}
