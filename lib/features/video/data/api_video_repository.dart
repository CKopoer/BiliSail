import '../../../domain/user.dart';

import 'package:bili_api/bili_api.dart';

import '../../../shared/data/video_access_mapper.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../domain/interactive_video_repository.dart';
import '../domain/video_repository.dart';

class ApiVideoRepository
    implements VideoRepository, InteractiveVideoRepository {
  ApiVideoRepository(this.api, this.requests);
  final BiliApiClient api;
  final ApiRequests requests;

  @override
  Future<String> loadGraphVersion(
    VideoId id,
    String cid, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) =>
        api.getInteractiveVideoGraphVersion(id.value, cid, context: context),
    cancellation: cancellation,
  );

  @override
  Future<List<InteractiveVideoChoice>> loadChoices(
    VideoId id,
    String graphVersion, {
    String? edgeId,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final choices = await api.getInteractiveVideoChoices(
      id.value,
      graphVersion,
      edgeId: edgeId,
      context: context,
    );
    return List.unmodifiable(
      choices.map(
        (choice) => InteractiveVideoChoice(
          edgeId: choice.edgeId,
          cid: choice.cid,
          label: choice.label,
        ),
      ),
    );
  }, cancellation: cancellation);

  @override
  Future<VideoDetail> loadDetail(
    VideoId id, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final detail = await api.getVideoDetail(id.value, context: context);
    final collection = detail.collection;
    return VideoDetail(
      isInteractive: detail.isInteractive,
      aid: detail.aid,
      replyCount: detail.replyCount,
      collection: collection == null
          ? null
          : VideoCollection(
              id: collection.id,
              title: collection.title,
              playCount: collection.playCount,
              entries: collection.entries
                  .map(
                    (entry) => VideoCollectionEntry(
                      id: VideoId(entry.bvid),
                      title: entry.title,
                      duration: entry.duration,
                      aid: entry.aid,
                      coverUrl: entry.coverUrl,
                      author: entry.ownerName,
                      description: entry.description,
                      parts: entry.pages
                          .map(
                            (p) => VideoPart(
                              cid: p.cid,
                              page: p.page,
                              title: p.title,
                              duration: p.duration,
                            ),
                          )
                          .toList(growable: false),
                    ),
                  )
                  .toList(growable: false),
            ),
      authorMid: detail.ownerMid,
      staff: List.unmodifiable(
        detail.staff.map(
          (member) => VideoStaffMember(
            id: UserId.tryParse(member.mid),
            name: member.name,
            title: member.title,
            avatarUrl: member.avatarUrl,
            highlightedRole: member.highlightedRole,
            nicknameColor: member.nicknameColor,
          ),
        ),
      ),
      likeCount: detail.likeCount,
      coinCount: detail.coinCount,
      coinLimit: detail.coinLimit,
      favoriteCount: detail.favoriteCount,
      shareCount: detail.shareCount,
      summary: VideoSummary(
        id: VideoId(detail.bvid),
        access: mapVideoAccess(detail.access),
        previewCid: detail.pages.firstOrNull?.cid,
        title: detail.title,
        coverUrl: detail.coverUrl?.toString() ?? '',
        author: detail.ownerName,
        authorAvatarUrl: detail.ownerAvatarUrl,
        authorId: UserId.tryParse(detail.ownerMid),
        playCount: detail.playCount,
        danmakuCount: detail.danmakuCount,
        publishedAt: detail.publishedAt,
        duration: detail.pages.fold(
          Duration.zero,
          (sum, page) => sum + page.duration,
        ),
      ),
      description: detail.description,
      parts: detail.pages
          .map(
            (page) => VideoPart(
              cid: page.cid,
              page: page.page,
              title: page.title,
              duration: page.duration,
            ),
          )
          .toList(growable: false),
    );
  }, cancellation: cancellation);
}
