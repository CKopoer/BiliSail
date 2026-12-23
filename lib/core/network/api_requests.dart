import 'package:bili_api/bili_api.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/app_failure.dart';
import '../../domain/request_cancellation.dart';
import '../logging/core_diagnostic_log.dart';

/// Read the current account-session generation without exposing ApiRequests.
final sessionEpochProvider = Provider<int Function()>(
  (ref) =>
      () => 0,
);

/// Process-owned cancellation scope. Every account transition invalidates reads.
class ApiRequests implements ApiSessionProvider {
  ApiRequests({this.diagnostics});
  final CoreDiagnosticLog? diagnostics;
  int _epoch = 0;
  final Set<ApiCancellation> _active = {};
  final Set<RequestCancellation> _lifetimes = {};

  /// Long-lived transports must be cancelled at the same instant as HTTP reads.
  void Function() trackLifetime(RequestCancellation cancellation) {
    _lifetimes.add(cancellation);
    return () => _lifetimes.remove(cancellation);
  }

  @override
  int get sessionEpoch => _epoch;

  void advanceSession() {
    diagnostics?.record(
      CoreDiagnosticEvent.sessionChanged,
      active: _active.length,
    );
    _epoch++;
    for (final lifetime in _lifetimes.toList()) {
      lifetime.cancel();
    }
    _lifetimes.clear();
    for (final operation in _active.toList()) {
      operation.cancel();
    }
    _active.clear();
  }

  Future<T> run<T>(
    Future<T> Function(ApiRequestContext) operation, {
    RequestCancellation? cancellation,
  }) async {
    final epoch = _epoch;
    final signal = ApiCancellation();
    final detach = cancellation?.onCancel(signal.cancel);
    _active.add(signal);
    final watch = Stopwatch()..start();
    var outcome = CoreDiagnosticOutcome.success;
    Object? failure;
    try {
      if (signal.isCancelled) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
      final result = await operation(
        ApiRequestContext(
          cancellation: signal,
          sessionEpoch: epoch,
          deadline: DateTime.now().add(const Duration(seconds: 25)),
        ),
      );
      if (signal.isCancelled || epoch != _epoch) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
      return result;
    } on ApiFailure catch (error) {
      failure = mapApiFailure(error);
      outcome =
          error.category == ApiFailureCategory.cancelled ||
              signal.isCancelled ||
              epoch != _epoch
          ? CoreDiagnosticOutcome.cancelled
          : CoreDiagnosticOutcome.failed;
      if (signal.isCancelled || epoch != _epoch) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
      throw mapApiFailure(error);
    } catch (error) {
      failure = error;
      outcome = error is AppFailure && error.kind == AppFailureKind.cancelled
          ? CoreDiagnosticOutcome.cancelled
          : CoreDiagnosticOutcome.failed;
      rethrow;
    } finally {
      detach?.call();
      _active.remove(signal);
      diagnostics?.record(
        CoreDiagnosticEvent.requestFinished,
        error: failure,
        outcome: outcome,
        elapsed: watch.elapsed,
        active: _active.length,
      );
    }
  }
}

const _tripleEndpoints = {'video_triple', 'video_triple_app'};
const _videoInteractionLabels = {
  'video_like': '点赞',
  'video_like_app': '点赞',
  'video_favorite': '收藏',
  'video_favorite_app': '收藏',
  'favorite_folders': '读取收藏夹',
  'video_action_state': '读取互动状态',
};

AppFailure _videoInteractionFailure(ApiFailure error) {
  final action = _videoInteractionLabels[error.endpointId];
  final denied = error.category == ApiFailureCategory.permission;
  final message = switch ((error.endpointId, error.businessCode)) {
    ('video_like' || 'video_like_app', 65004) => '取消点赞失败',
    ('video_like' || 'video_like_app', 65006) => '已点赞，请刷新互动状态',
    ('video_favorite' || 'video_favorite_app', 11201) => '已收藏，请刷新收藏夹',
    ('video_favorite' || 'video_favorite_app', 11202) => '已取消收藏，请刷新收藏夹',
    ('video_favorite' || 'video_favorite_app', 11203) => '已达到收藏上限',
    (_, -400) => '$action请求参数有误',
    (_, 10003) => '$action失败，稿件不存在',
    _ => denied ? '哔哩哔哩拒绝了$action请求' : '$action失败',
  };
  final code = error.businessCode;
  return AppFailure(
    denied ? AppFailureKind.permission : AppFailureKind.unknown,
    code == null ? message : '$message（错误码 $code）',
  );
}

AppFailure mapApiFailure(ApiFailure error) => switch (error.category) {
  ApiFailureCategory.cancelled => const AppFailure(
    AppFailureKind.cancelled,
    '请求已取消',
  ),
  ApiFailureCategory.timeout => const AppFailure(
    AppFailureKind.timeout,
    '连接超时，请稍后重试',
  ),
  ApiFailureCategory.network => const AppFailure(
    AppFailureKind.network,
    '暂时无法连接哔哩哔哩，请检查网络后重试',
  ),
  ApiFailureCategory.http =>
    error.httpStatus == 404
        ? const AppFailure(AppFailureKind.notFound, '请求的内容不存在')
        : (error.httpStatus ?? 0) >= 500
        ? const AppFailure(AppFailureKind.network, '服务暂时不可用，请稍后重试')
        : const AppFailure(AppFailureKind.protocol, '服务返回了暂不支持的状态，请稍后重试'),
  ApiFailureCategory.authentication
      when error.businessCode == -400 &&
          _videoInteractionLabels.containsKey(error.endpointId) =>
    _videoInteractionFailure(error),
  ApiFailureCategory.permission || ApiFailureCategory.unavailable
      when _videoInteractionLabels.containsKey(error.endpointId) =>
    _videoInteractionFailure(error),
  ApiFailureCategory.authentication => const AppFailure(
    AppFailureKind.authentication,
    '需要登录，或当前登录已失效',
  ),
  ApiFailureCategory.permission
      when _tripleEndpoints.contains(error.endpointId) =>
    AppFailure(AppFailureKind.permission, switch (error.businessCode) {
      final int code => '哔哩哔哩拒绝了三连请求（错误码 $code）',
      null => '哔哩哔哩拒绝了三连请求',
    }),
  ApiFailureCategory.permission
      when error.endpointId == 'video_coin_verification' =>
    const AppFailure(AppFailureKind.permission, '暂时无法完成投币安全验证，请稍后重试'),
  ApiFailureCategory.permission => AppFailure(
    AppFailureKind.permission,
    switch (error.videoAccessKind) {
      ApiVideoAccessKind.chargingExclusive =>
        '这是充电专属视频，当前账号未取得完整播放内容。请登录已开通对应充电档位的账号，或在哔哩哔哩官网开通后重试；试看请前往官网。',
      ApiVideoAccessKind.paid =>
        '这是付费视频，当前账号未取得完整播放内容。请登录已购买的账号，或在哔哩哔哩官网购买后重试；试看请前往官网。',
      _ => '当前账号没有观看权限，或内容存在地区限制',
    },
  ),
  ApiFailureCategory.rateLimited
      when error.requiresVerification &&
          const {
            'video_coin',
            'video_coin_app',
            ..._tripleEndpoints,
            'video_coin_verification',
          }.contains(error.endpointId) =>
    const AppFailure(AppFailureKind.rateLimited, '暂时无法完成投币安全验证，请稍后重试'),
  ApiFailureCategory.rateLimited => AppFailure(
    AppFailureKind.rateLimited,
    error.requiresVerification
        ? '请求需要安全验证，请前往哔哩哔哩官网完成验证后重试'
        : error.retryAfter != null
        ? '请求触发了限流或风控，请等待 ${error.retryAfter!.inSeconds + 1} 秒后重试；若持续出现，请前往哔哩哔哩官网检查登录和验证状态'
        : '请求触发了限流或风控，请稍后重试；若持续出现，请前往哔哩哔哩官网检查登录和验证状态',
  ),
  ApiFailureCategory.notFound => const AppFailure(
    AppFailureKind.notFound,
    '视频不存在或已被删除',
  ),
  ApiFailureCategory.protocol => const AppFailure(
    AppFailureKind.protocol,
    '服务返回了暂不支持的数据，请稍后重试',
  ),
  ApiFailureCategory.unavailable
      when const {
        'video_coin',
        'video_coin_app',
        ..._tripleEndpoints,
      }.contains(error.endpointId) =>
    AppFailure(AppFailureKind.unknown, switch (error.businessCode) {
      -102 => '账号已被封停，无法投币',
      -104 => '硬币余额不足',
      10003 => '稿件不存在，无法投币',
      34002 => '不能给自己的稿件投币',
      34003 => '所选硬币数量不符合稿件的投币限制',
      34004 => '投币间隔太短，请稍后再试',
      34005 => '已达到该稿件的投币上限',
      final int code when _tripleEndpoints.contains(error.endpointId) =>
        '三连失败（哔哩哔哩错误码 $code）',
      null when _tripleEndpoints.contains(error.endpointId) => '三连暂不可用，请稍后重试',
      final int code => '投币失败（哔哩哔哩错误码 $code）',
      null => '投币暂不可用，请稍后重试',
    }),
  ApiFailureCategory.unavailable
      when error.endpointId == 'video_coin_verification' =>
    const AppFailure(AppFailureKind.unknown, '暂时无法完成投币安全验证，请稍后重试'),
  ApiFailureCategory.unavailable => const AppFailure(
    AppFailureKind.playback,
    '当前内容暂不可用，请稍后重试',
  ),
};
