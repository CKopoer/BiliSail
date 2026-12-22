import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../auth/domain/app_session_credentials.dart';
import '../domain/video_actions_repository.dart';

final class ApiVideoActionsRepository implements VideoActionsRepository {
  ApiVideoActionsRepository(
    this.client,
    this.requests, {
    required String Function() accountScope,
    this._appCredentials,
    DateTime Function()? clock,
  }) : _scope = accountScope,
       _clock = clock ?? DateTime.now;
  final VideoActionsClient client;
  final ApiRequests requests;
  final String Function() _scope;
  final AppSessionCredentials? Function()? _appCredentials;
  final DateTime Function() _clock;
  @override
  String get accountScope => _scope();
  @override
  Future<VideoInteraction> load(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) => requests.run((context) async {
    final result = await client.loadState(
      target.id.value,
      target.aid,
      context: context,
    );
    return VideoInteraction(
      liked: result.liked,
      coins: result.coins,
      favorited: result.favorited,
    );
  }, cancellation: cancellation);
  @override
  Future<List<FavoriteFolder>> folders(
    VideoActionTarget target,
    RequestCancellation cancellation,
  ) => requests.run((context) async {
    final scope = accountScope;
    if (!scope.startsWith('user:')) {
      throw const ApiFailure(
        ApiFailureCategory.authentication,
        'favorite_folders',
      );
    }
    final entries = await client.folders(
      scope.substring(5),
      target.aid,
      context: context,
    );
    return List.unmodifiable(
      entries.map(
        (f) => FavoriteFolder(
          id: f.id,
          title: f.title,
          containsVideo: f.containsVideo,
          isDefault: f.isDefault,
        ),
      ),
    );
  }, cancellation: cancellation);
  Future<T> _write<T>(
    Future<T> Function(ApiRequestContext) operation,
    RequestCancellation cancellation,
  ) => requests.run((context) async {
    try {
      return await operation(context);
    } on ApiFailure catch (e) {
      if (context.cancellation?.isCancelled == true) rethrow;
      if (e.category == ApiFailureCategory.network ||
          e.category == ApiFailureCategory.timeout ||
          e.category == ApiFailureCategory.protocol ||
          e.category == ApiFailureCategory.http) {
        throw const UnknownWriteOutcome();
      }
      rethrow;
    }
  }, cancellation: cancellation);
  @override
  Future<void> like(VideoActionTarget t, bool liked, RequestCancellation c) =>
      _write((ctx) => client.like(t.id.value, liked, context: ctx), c);
  @override
  Future<void> coin(
    VideoActionTarget t,
    int count,
    RequestCancellation c, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) async {
    final scope = accountScope;
    final app = _appCredentials?.call();
    // Choose the transport before sending the write. A rejected App write must
    // not turn into another submission using Web credentials.
    if (app != null &&
        scope == 'user:${app.mid}' &&
        app.accessToken.isNotEmpty &&
        !app.invalid &&
        app.expiresAt.isAfter(_clock())) {
      await _write(
        (ctx) => client.coinWithApp(
          t.aid,
          count,
          buvid: app.buvid,
          accessToken: app.accessToken,
          accountMid: app.mid,
          context: ctx,
        ),
        c,
      );
      return;
    }
    return _webCoinWrite(
      c,
      solveCaptcha,
      (ctx, token) => client.coin(
        t.aid,
        count,
        captureChallenge: solveCaptcha != null,
        verification: token,
        context: ctx,
      ),
    );
  }

  @override
  Future<VideoTripleResult> triple(
    VideoActionTarget t,
    RequestCancellation c, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) => _webCoinWrite(
    c,
    solveCaptcha,
    (ctx, token) => client.triple(
      t.id.value,
      t.aid,
      captureChallenge: solveCaptcha != null,
      verification: token,
      context: ctx,
    ),
  );

  Future<T> _webCoinWrite<T>(
    RequestCancellation c,
    VideoCoinCaptchaSolver? solveCaptcha,
    Future<T> Function(ApiRequestContext, ApiVideoCoinToken?) submit,
  ) async {
    final epoch = requests.sessionEpoch;
    final scope = accountScope;
    void checkCurrent() {
      if (c.isCancelled ||
          requests.sessionEpoch != epoch ||
          accountScope != scope) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
    }

    final untrack = requests.trackLifetime(c);
    try {
      return await _write((ctx) => submit(ctx, null), c);
    } on ApiVideoCoinChallenge catch (challenge) {
      if (solveCaptcha == null) rethrow;
      checkCurrent();
      final captcha = await requests.run(
        (ctx) => client.registerCoinCaptcha(challenge, context: ctx),
        cancellation: c,
      );
      checkCurrent();
      final proof = await solveCaptcha(captcha.gt, captcha.challenge, c);
      checkCurrent();
      if (proof == null) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
      final verified = await requests.run(
        (ctx) => client.validateCoinCaptcha(
          captcha,
          challenge: proof.challenge,
          validate: proof.validate,
          seccode: proof.seccode,
          context: ctx,
        ),
        cancellation: c,
      );
      checkCurrent();
      return await _write((ctx) => submit(ctx, verified), c);
    } finally {
      untrack();
    }
  }

  @override
  Future<void> favorite(
    VideoActionTarget t,
    List<String> add,
    List<String> remove,
    RequestCancellation c,
  ) => _write((ctx) => client.favorite(t.aid, add, remove, context: ctx), c);
  @override
  Future<void> watchLater(VideoActionTarget t, RequestCancellation c) =>
      _write((ctx) => client.watchLater(t.id.value, context: ctx), c);
  @override
  Future<String?> sendDanmaku(
    VideoActionTarget t,
    String cid,
    String message,
    Duration position,
    int mode,
    int color,
    RequestCancellation c, {
    bool colorful = false,
  }) => _write(
    (ctx) => client.sendDanmaku(
      t.id.value,
      cid,
      message,
      position,
      mode: mode,
      color: color,
      colorful: colorful,
      context: ctx,
    ),
    c,
  );
}
