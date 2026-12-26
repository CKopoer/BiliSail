import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/network/app_client_profile.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../../auth/domain/app_session_credentials.dart';
import '../domain/video_actions_repository.dart';
import '../domain/video_share.dart';

final class ApiVideoActionsRepository
    implements VideoActionsRepository, VideoShareRepository {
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
  int get sessionEpoch => requests.sessionEpoch;

  @override
  Future<void> publish(String aid, String text, RequestCancellation request) =>
      _write((context) async {
        await DynamicClient(client.api).shareVideo(aid, text, context: context);
      }, request);

  @override
  Future<void> sendCard(
    VideoShare video,
    UserId receiver,
    RequestCancellation request,
  ) => _write((context) {
    final summary = video.detail.summary;
    final cover = Uri.tryParse(summary.coverUrl);
    return MessageClient(client.api).shareDynamic(
      accountScope.substring('user:'.length),
      receiver.value,
      id: video.detail.aid ?? '',
      title: summary.title,
      author: summary.author,
      authorId: video.authorId ?? '',
      source: 5,
      thumbnail:
          cover != null &&
              cover.host.isNotEmpty &&
              cover.userInfo.isEmpty &&
              const {'', 'https', 'http'}.contains(cover.scheme)
          ? cover.replace(scheme: 'https')
          : null,
      context: context,
    );
  }, request);

  @override
  Future<void> sendNote(
    UserId receiver,
    String text,
    RequestCancellation request,
  ) => _write(
    (context) => MessageClient(client.api).sendText(
      accountScope.substring('user:'.length),
      receiver.value,
      text,
      context: context,
    ),
    request,
  );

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
      _videoAction(
        c,
        submitApp: (ctx, app) => client.likeWithApp(
          t.aid,
          liked,
          profile: app.clientKind.apiProfile,
          buvid: app.buvid,
          accessToken: app.accessToken,
          accountMid: app.mid,
          context: ctx,
        ),
        submitWeb: (ctx, _) => client.like(t.id.value, liked, context: ctx),
      );

  @override
  Future<void> favorite(
    VideoActionTarget t,
    List<String> add,
    List<String> remove,
    RequestCancellation c,
  ) => _videoAction(
    c,
    submitApp: (ctx, app) => client.favoriteWithApp(
      t.aid,
      add,
      remove,
      profile: app.clientKind.apiProfile,
      buvid: app.buvid,
      accessToken: app.accessToken,
      accountMid: app.mid,
      context: ctx,
    ),
    submitWeb: (ctx, _) => client.favorite(t.aid, add, remove, context: ctx),
  );

  @override
  Future<void> coin(
    VideoActionTarget t,
    int count,
    RequestCancellation c, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) => _videoAction(
    c,
    solveCaptcha: solveCaptcha,
    submitApp: (ctx, app) => client.coinWithApp(
      t.aid,
      count,
      profile: app.clientKind.apiProfile,
      buvid: app.buvid,
      accessToken: app.accessToken,
      accountMid: app.mid,
      context: ctx,
    ),
    submitWeb: (ctx, token) => client.coin(
      t.aid,
      count,
      captureChallenge: solveCaptcha != null,
      verification: token,
      context: ctx,
    ),
  );

  @override
  Future<VideoTripleResult> triple(
    VideoActionTarget t,
    RequestCancellation c, {
    VideoCoinCaptchaSolver? solveCaptcha,
  }) => _videoAction(
    c,
    solveCaptcha: solveCaptcha,
    submitApp: (ctx, app) => client.tripleWithApp(
      t.aid,
      profile: app.clientKind.apiProfile,
      buvid: app.buvid,
      accessToken: app.accessToken,
      accountMid: app.mid,
      context: ctx,
    ),
    submitWeb: (ctx, token) => client.triple(
      t.id.value,
      t.aid,
      captureChallenge: solveCaptcha != null,
      verification: token,
      context: ctx,
    ),
  );

  Future<T> _videoAction<T>(
    RequestCancellation c, {
    VideoCoinCaptchaSolver? solveCaptcha,
    required Future<T> Function(ApiRequestContext, AppSessionCredentials)
    submitApp,
    required Future<T> Function(ApiRequestContext, ApiVideoCoinToken?)
    submitWeb,
  }) async {
    final epoch = requests.sessionEpoch;
    final scope = accountScope;
    final app = _appCredentials?.call();
    // Choose once before submitting. An App rejection or timeout must
    // never turn into a second submission through Web.
    if (app != null &&
        scope == 'user:${app.mid}' &&
        app.accessToken.isNotEmpty &&
        !app.invalid &&
        app.expiresAt.isAfter(_clock())) {
      return _write((ctx) => submitApp(ctx, app), c);
    }
    if (solveCaptcha == null) return _write((ctx) => submitWeb(ctx, null), c);

    void checkCurrent() {
      if (c.isCancelled ||
          requests.sessionEpoch != epoch ||
          accountScope != scope) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
    }

    final untrack = requests.trackLifetime(c);
    try {
      return await _write((ctx) => submitWeb(ctx, null), c);
    } on ApiVideoCoinChallenge catch (challenge) {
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
      return await _write((ctx) => submitWeb(ctx, verified), c);
    } finally {
      untrack();
    }
  }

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
