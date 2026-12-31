import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/danmaku_interaction.dart';

final class ApiDanmakuInteractionRepository
    implements DanmakuInteractionRepository {
  ApiDanmakuInteractionRepository(this.client, this.requests, this._signedIn);
  final VideoActionsClient client;
  final ApiRequests requests;
  final bool Function() _signedIn;
  // Survives a dismissed menu or another view of the same part. Account changes
  // cancel the underlying requests and get a distinct session epoch.
  final _pending = <(int, String, String)>{};

  @override
  bool get signedIn => _signedIn();

  @override
  Future<DanmakuLikes> likes(
    DanmakuTarget target,
    RequestCancellation cancellation,
  ) => requests.run(
    (context) => client.danmakuLikes(target.cid, target.dmid, context: context),
    cancellation: cancellation,
  );

  @override
  Future<DanmakuWriteResult> setLiked(DanmakuTarget target, bool liked) =>
      _write(
        target,
        liked ? 65006 : 65004,
        (context) => client.likeDanmaku(
          target.cid,
          target.dmid,
          liked,
          context: context,
        ),
      );

  @override
  Future<DanmakuWriteResult> report(
    DanmakuTarget target,
    int reason,
    String content,
  ) {
    if (target.own) {
      throw const AppFailure(AppFailureKind.permission, '不能举报自己的弹幕');
    }
    return _write(
      target,
      36204,
      (context) => client.reportDanmaku(
        target.cid,
        target.dmid,
        reason,
        content: content,
        context: context,
      ),
    );
  }

  Future<DanmakuWriteResult> _write(
    DanmakuTarget target,
    int duplicateCode,
    Future<void> Function(ApiRequestContext) operation,
  ) async {
    if (!signedIn) {
      throw const AppFailure(AppFailureKind.authentication, '请先登录');
    }
    final key = (requests.sessionEpoch, target.cid, target.dmid);
    if (!_pending.add(key)) {
      throw const AppFailure(AppFailureKind.unknown, '操作正在提交，请稍候');
    }
    try {
      return await requests.run((context) async {
        try {
          await operation(context);
          return DanmakuWriteResult.accepted;
        } on ApiFailure catch (error) {
          if (error.businessCode == duplicateCode) {
            return DanmakuWriteResult.duplicate;
          }
          if (error.businessCode == null &&
              const {
                ApiFailureCategory.timeout,
                ApiFailureCategory.network,
                ApiFailureCategory.protocol,
                ApiFailureCategory.http,
              }.contains(error.category)) {
            return DanmakuWriteResult.uncertain;
          }
          rethrow;
        }
      });
    } finally {
      _pending.remove(key);
    }
  }
}
