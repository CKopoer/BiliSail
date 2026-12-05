import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/playback_history_repository.dart';
import '../../feed/domain/app_recommendation_identity_repository.dart';

final class ApiPlaybackHistoryRepository implements PlaybackHistoryRepository {
  ApiPlaybackHistoryRepository(
    this.client,
    this.requests, {
    required this.accountScope,
    required this.loadAppIdentity,
  });
  final PlaybackHistoryClient client;
  final ApiRequests requests;
  final String Function() accountScope;
  final Future<AppRecommendationRequestIdentity> Function() loadAppIdentity;

  void _check(String scope) {
    if (scope != accountScope()) {
      throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
    }
    if (!scope.startsWith('user:')) {
      throw const AppFailure(AppFailureKind.authentication, '请先登录');
    }
  }

  @override
  Future<Duration?> read(
    PlaybackHistoryTarget target, {
    required String scope,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    _check(scope);
    final value = await client.read(
      target.video.value,
      target.cid,
      episodeId: target.episodeId,
      seasonId: target.seasonId,
      courseAid: target.courseAid,
      context: context,
    );
    _check(scope);
    return value;
  }, cancellation: cancellation);

  @override
  Future<void> report(
    PlaybackHistoryRecord record, {
    required String scope,
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    _check(scope);
    final target = record.target;
    final recommendation = record.recommendation;
    final validRecommendation =
        recommendation?.matches(
              target.video.value,
              requests.sessionEpoch,
              episode: target.episodeId,
            ) ==
            true
        ? recommendation
        : null;
    final mobile = record.mobile;
    final revision = validRecommendation?.appIdentityRevision;
    final aid = target.aid;
    if (revision != null &&
        mobile != null &&
        aid != null &&
        target.courseAid == null) {
      final device = await client.api.appDeviceInfo(context: context);
      final identity = await loadAppIdentity();
      _check(scope);
      final mid = identity.accountMid;
      final token = identity.accessToken;
      if (context.cancellation?.isCancelled == true ||
          identity.revision != revision ||
          context.sessionEpoch != requests.sessionEpoch ||
          mid == null ||
          scope != 'user:$mid' ||
          token == null) {
        throw const AppFailure(AppFailureKind.cancelled, '推荐身份已变更');
      }
      await client.reportMobile(
        aid: aid,
        cid: target.cid,
        mid: mid,
        buvid: identity.buvid,
        accessToken: token,
        session: mobile.session,
        startedAtSeconds: mobile.startedAtSeconds,
        position: record.position,
        duration: record.duration,
        maxPosition: mobile.maxPosition,
        elapsed: mobile.elapsed,
        played: mobile.played,
        actualPlayed: mobile.actualPlayed,
        paused: mobile.paused,
        quality: mobile.quality,
        vertical: mobile.vertical,
        episodeId: target.episodeId,
        seasonId: target.seasonId,
        trackId: validRecommendation?.trackId,
        device: device,
        context: context,
      );
      _check(scope);
      return;
    }
    await client.report(
      target.video.value,
      target.cid,
      position: record.position,
      duration: record.duration,
      completed: record.completed,
      episodeId: target.episodeId,
      seasonId: target.seasonId,
      courseAid: target.courseAid,
      trackId: validRecommendation?.trackId,
      fromSpmid: validRecommendation?.fromSpmid,
      context: context,
    );
    _check(scope);
  }, cancellation: cancellation);
}
