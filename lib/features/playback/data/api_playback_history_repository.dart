import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/network/app_client_profile.dart';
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
    final epoch = requests.sessionEpoch;
    final recommendation = record.recommendationFor(epoch);
    final (useApp, appRevision) = record.reportingRoute(epoch);
    final mobile = record.mobile;
    final revision = recommendation?.appIdentityRevision;
    final aid = target.aid;
    final device = useApp
        ? await client.api.appDeviceInfo(context: context)
        : null;
    final identity = useApp
        ? await _appIdentity(scope, context, appRevision)
        : null;
    try {
      if (identity != null && aid != null && device != null) {
        await client.reportApp(
          aid: aid,
          cid: target.cid,
          mid: identity.mid,
          profile: identity.profile,
          buvid: identity.buvid,
          accessToken: identity.token,
          device: device,
          position: record.position,
          duration: record.duration,
          completed: record.completed,
          startedAtSeconds: record.startedAtSeconds ?? mobile?.startedAtSeconds,
          episodeId: target.episodeId,
          seasonId: target.seasonId,
          context: context,
        );
      } else {
        await client.report(
          target.video.value,
          target.cid,
          position: record.position,
          duration: record.duration,
          completed: record.completed,
          episodeId: target.episodeId,
          seasonId: target.seasonId,
          courseAid: target.courseAid,
          trackId: recommendation?.trackId,
          fromSpmid: recommendation?.fromSpmid,
          context: context,
        );
      }
    } finally {
      if (revision != null &&
          mobile != null &&
          aid != null &&
          target.courseAid == null) {
        try {
          final telemetryDevice =
              device ?? await client.api.appDeviceInfo(context: context);
          final telemetryIdentity = await _appIdentity(
            scope,
            context,
            revision,
          );
          await client.reportMobile(
            aid: aid,
            cid: target.cid,
            mid: telemetryIdentity.mid,
            profile: telemetryIdentity.profile,
            buvid: telemetryIdentity.buvid,
            accessToken: telemetryIdentity.token,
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
            trackId: recommendation?.trackId,
            device: telemetryDevice,
            context: context,
          );
        } on ApiFailure {
          // Playback statistics have their own outcome, independent of history.
        } on AppFailure {
          // The recommendation identity may have changed during the history write.
        } on ArgumentError {
          // Invalid statistics never change the history write's outcome.
        }
      }
    }
    _check(scope);
  }, cancellation: cancellation);

  Future<({ApiAppProfile profile, String buvid, String mid, String token})>
  _appIdentity(String scope, ApiRequestContext context, int? revision) async {
    final identity = await loadAppIdentity();
    _check(scope);
    final mid = identity.accountMid;
    final token = identity.accessToken;
    if (context.cancellation?.isCancelled == true ||
        context.sessionEpoch != requests.sessionEpoch ||
        (revision != null && identity.revision != revision) ||
        (mid != null && scope != 'user:$mid')) {
      throw const AppFailure(AppFailureKind.cancelled, 'App 登录身份已变更');
    }
    if (mid == null || token == null || token.isEmpty) {
      throw const AppFailure(AppFailureKind.authentication, '客户端进度上报需要 App 登录');
    }
    return (
      profile: identity.clientKind.apiProfile,
      buvid: identity.buvid,
      mid: mid,
      token: token,
    );
  }
}
