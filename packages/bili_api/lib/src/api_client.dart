import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'clients/recommendation_report_client.dart';
import 'cookies.dart';
import 'grpc/client.dart';
import 'grpc/identity.dart';
import 'grpc/proto.dart';
import 'grpc/transport.dart';
import 'decoding/pgc_season_decoder.dart';
import 'decoding/web_channel_directory.dart';
import 'models.dart';
import 'models/popular_models.dart';
import 'models/dynamic_composer_models.dart';
import 'models/pgc_models.dart';
import 'mappers/video_access_parser.dart';
import 'mappers/dash_audio_parser.dart';
import 'mappers/player_progress.dart';
import 'mappers/web_comment_target.dart';
import 'transport.dart';
import 'wbi.dart';
import 'video_identifiers.dart';
import 'app_profile.dart';
import 'risk_control.dart';
import 'web_device_context.dart';

final class _WbiKeyFlight {
  _WbiKeyFlight(this.epoch);
  final int? epoch;
  final cancellation = ApiCancellation();
  late final Future<WbiSigner> result;
}

/// Share a read limit across transport, WBI and payload recovery.
final class _ReadAttemptBudget {
  int used = 0;
  bool get isExhausted => used >= 3;
  void consume() => used++;
}

abstract interface class ApiSessionProvider {
  int get sessionEpoch;
}

final class BiliApiClient {
  BiliApiClient({
    ApiTransport? transport,
    ApiGrpcTransport? grpcTransport,
    ApiGrpcIdentity? Function()? grpcIdentity,
    void Function(String accessToken)? onGrpcAuthenticationFailure,
    ApiSessionProvider? sessionProvider,
    ApiCookieJar? cookieJar,
    this.onCookiesChanged,
    this.prepareWebRequests = false,
    this.loadWebDevice,
    this.saveWebDevice,
    this.loadAppDevice,
    this.timeout = const Duration(seconds: 12),
    DateTime Function()? clock,
    Future<List<ApiDanmakuItem>> Function(Uint8List)? danmakuDecoder,
    Future<ApiPgcSeason> Function(Uint8List)? pgcSeasonDecoder,
  }) : _transport = transport ?? DioApiTransport(),
       _ownsTransport = transport == null,
       _sessionProvider = sessionProvider,
       cookieJar = cookieJar ?? ApiCookieJar(),
       _clock = clock ?? DateTime.now,
       _danmakuDecoder = danmakuDecoder,
       _pgcSeasonDecoder = pgcSeasonDecoder ?? _decodePgcInIsolate {
    _grpc = GrpcClient(
      grpcIdentity,
      grpcTransport,
      _clock,
      _riskControl,
      onAuthenticationFailure: onGrpcAuthenticationFailure,
    );
  }

  final ApiTransport _transport;
  late final recommendationReports = RecommendationReportClient(
    _transport,
    cookieJar,
    _clock,
  );
  final bool _ownsTransport;
  final ApiSessionProvider? _sessionProvider;
  final ApiCookieJar cookieJar;
  final Future<void> Function()? onCookiesChanged;
  final bool prepareWebRequests;
  final Future<Map<String, String>?> Function()? loadWebDevice;
  final Future<void> Function(Map<String, String>)? saveWebDevice;
  final _riskControl = ApiRiskControl();
  late final GrpcClient _grpc;
  bool get hasGrpcIdentity => _grpc.available;
  String get messageDeviceId => _messageDeviceId;

  Future<ProtoMessage?> requestGrpc(
    String path,
    String endpoint,
    ProtoWriter request, {
    ApiRequestContext? context,
    String? expectedMid,
  }) {
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    return _grpc.request(
      path,
      endpoint,
      request,
      context: active,
      expectedMid: expectedMid,
      device: () => appDeviceInfo(context: active),
      checkContext: () => _checkDecodeContext(
        active,
        epoch,
        active.deadline!,
        endpoint: endpoint,
      ),
      sessionId: _appSessionId,
      traceId: '${_appRandomHex(16)}:${_appRandomHex(8)}:0:0',
    );
  }

  late final _webDevice = WebDeviceContext(
    transport: _transport,
    cookies: cookieJar,
    epoch: () => _sessionProvider?.sessionEpoch,
    clock: _clock,
    riskControl: _riskControl,
    timeout: timeout,
    load: loadWebDevice,
    save: saveWebDevice,
  );
  final Duration timeout;
  final Future<AppDeviceInfo> Function()? loadAppDevice;
  final _appRandom = Random.secure();
  late final String _appSessionId = _appRandomHex(4);
  String _appRandomHex(int bytes) => List.generate(
    bytes,
    (_) => _appRandom.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<AppDeviceInfo> appDeviceInfo({ApiRequestContext? context}) async {
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    void check() => _checkDecodeContext(
      active,
      epoch,
      active.deadline!,
      endpoint: 'app_device',
    );
    check();
    final value =
        await (loadAppDevice?.call() ?? Future.value(const AppDeviceInfo()))
            .timeout(
              active.deadline!.difference(_clock()),
              onTimeout: () => throw const ApiFailure(
                ApiFailureCategory.timeout,
                'app_device',
              ),
            );
    check();
    return value;
  }

  final DateTime Function() _clock;
  final Future<List<ApiDanmakuItem>> Function(Uint8List)? _danmakuDecoder;
  final Future<ApiPgcSeason> Function(Uint8List) _pgcSeasonDecoder;
  _WbiKeyFlight? _wbiInFlight;
  WbiSigner? _wbi;
  DateTime? _wbiFetched;

  static final _api = Uri.https('api.bilibili.com', '/');
  static final _passport = Uri.https('passport.bilibili.com', '/');
  static const _initialReadAttemptTimeout = Duration(seconds: 2);
  static const _messageSendPath = '/web_im/v1/web_im/send_msg';
  // Reuse one Web IM device ID for all sends from this client.
  late final String _messageDeviceId = [
    _appRandomHex(4),
    _appRandomHex(2),
    '4${_appRandomHex(2).substring(1)}',
    '${(8 + _appRandom.nextInt(4)).toRadixString(16)}'
        '${_appRandomHex(2).substring(1)}',
    _appRandomHex(6),
  ].join('-').toUpperCase();

  /// Pin one deadline and account epoch across a multi-step protocol read.
  ApiRequestContext boundedReadContext(ApiRequestContext? context) =>
      ApiRequestContext(
        cancellation: context?.cancellation,
        deadline: context?.deadline ?? _clock().add(timeout),
        sessionEpoch: context?.sessionEpoch ?? _sessionProvider?.sessionEpoch,
      );

  /// Establish the same Web identity before non-HTTP connection discovery.
  Future<void> prepareWebContext({ApiRequestContext? context}) =>
      prepareWebRequests
      ? _webDevice.ensure(boundedReadContext(context))
      : Future<void>.value();

  /// Registered Web reads share WBI keys and bounded re-signing.
  Future<Map<String, Object?>> requestWbiJson(
    String path,
    Map<String, String> parameters,
    String endpoint, {
    ApiRequestContext? context,
  }) {
    if (!const {
      '/x/space/wbi/arc/search',
      '/x/space/wbi/acc/info',
      '/x/web-interface/wbi/search/type',
      '/x/web-interface/wbi/search/all/v2',
      '/x/web-interface/suggest',
      '/x/relation/followings/search',
      '/x/player/wbi/v2',
      '/x/article/view',
      '/x/article/viewinfo',
      '/x/polymer/web-dynamic/v1/opus/detail',
    }.contains(path)) {
      throw ArgumentError('Unsupported WBI endpoint');
    }
    return _wbiJson(path, parameters, endpoint, context);
  }

  /// Probes the canonical article URL without sending credentials or following it.
  Future<Uri?> articleRedirect(String id, {ApiRequestContext? context}) async {
    if (!RegExp(r'^[1-9][0-9]{0,127}$').hasMatch(id)) {
      throw ArgumentError('Invalid article ID');
    }
    const endpoint = 'article_redirect';
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    final deadline = active.deadline!;
    void check() =>
        _checkDecodeContext(active, epoch, deadline, endpoint: endpoint);
    check();
    if (_transport is! ApiHeadTransport) return null;
    final uri = Uri.https('www.bilibili.com', '/read/cv$id/');
    final remaining = deadline.difference(_clock());
    final limit = remaining < _initialReadAttemptTimeout
        ? remaining
        : _initialReadAttemptTimeout;
    try {
      final response = await _readAttempt(
        uri,
        endpoint,
        const {'User-Agent': 'Mozilla/5.0'},
        limit,
        active.cancellation,
        head: true,
      );
      check();
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return null;
      }
      final location = response.header('location').firstOrNull;
      final parsed = location == null ? null : Uri.tryParse(location);
      return parsed == null ? null : uri.resolveUri(parsed);
    } on ApiFailure catch (error) {
      check();
      if (error.category == ApiFailureCategory.cancelled) rethrow;
      // Legacy article reads remain available when the migration probe fails.
      return null;
    }
  }

  /// Live Web connection discovery shares the account's WBI key single-flight.
  Future<Map<String, Object?>> requestLiveWbiJson(
    String path,
    Map<String, String> parameters,
    String endpoint, {
    ApiRequestContext? context,
  }) {
    if (!const {
      '/xlive/web-room/v1/index/getDanmuInfo',
      '/xlive/web-room/v2/index/getRoomPlayInfo',
    }.contains(path)) {
      throw ArgumentError('Unsupported live WBI endpoint');
    }
    return _wbiJson(
      path,
      parameters,
      endpoint,
      context,
      origin: Uri.https('api.live.bilibili.com', '/'),
    );
  }

  /// Web IM reads use the same WBI key flight as other signed Web requests.
  Future<Map<String, Object?>> requestMessageWbiJson(
    String path,
    Map<String, String> parameters,
    String endpoint, {
    ApiRequestContext? context,
  }) {
    if (!const {
      '/session_svr/v1/session_svr/get_sessions',
      '/svr_sync/v1/svr_sync/fetch_session_msgs',
    }.contains(path)) {
      throw ArgumentError('Unsupported message WBI endpoint');
    }
    return _wbiJson(
      path,
      parameters,
      endpoint,
      context,
      origin: Uri.https('api.vc.bilibili.com', '/'),
    );
  }

  void close() {
    _grpc.close();
    if (prepareWebRequests) _webDevice.close();
    _wbiInFlight?.cancellation.cancel();
    if (_ownsTransport && _transport is DioApiTransport) {
      (_transport).close();
    }
  }

  /// Shared authenticated, bounded GET pipeline for the package's Web clients.
  Future<Map<String, Object?>> requestJson(
    Uri uri,
    String endpoint, {
    ApiRequestContext? context,
  }) async {
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        (uri.host == 'app.bilibili.com' &&
            !const {
              '/x/topic/web/details/top',
              '/x/topic/pub/search',
            }.contains(uri.path)) ||
        !const {
          'api.bilibili.com',
          'app.bilibili.com',
          'api.live.bilibili.com',
          'api.vc.bilibili.com',
          'message.bilibili.com',
        }.contains(uri.host)) {
      throw ArgumentError('Unsupported Web API destination');
    }
    final value = await _jsonValue(uri, endpoint, context);
    // Timeline APIs return a top-level result array instead of a data object.
    return value is List<Object?> ? {'list': value} : _map(value, endpoint);
  }

  Future<Object?> requestValue(
    Uri uri,
    String endpoint, {
    ApiRequestContext? context,
  }) {
    if (uri.scheme != 'https' ||
        uri.host != 'api.bilibili.com' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443) {
      throw ArgumentError('Unsupported Web API destination');
    }
    return _jsonValue(uri, endpoint, context);
  }

  /// App profile: no Web cookies, fixed destinations, and single-attempt writes.
  Future<Map<String, Object?>> requestAppJson(
    String path,
    Map<String, String> parameters, {
    required String endpoint,
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    String? accessToken,
    String? appAccountMid,
    AppDeviceInfo? deviceInfo,
    ApiRequestContext? context,
  }) async {
    const feedPaths = {
      '/x/v2/feed/index',
      '/x/v2/feed/index/story',
      '/x/v2/view',
      '/x/feed/dislike',
      '/x/feed/dislike/cancel',
    };
    const passportPaths = {
      '/x/passport-tv-login/qrcode/auth_code',
      '/x/passport-tv-login/qrcode/poll',
    };
    final passport = passportPaths.contains(path);
    final sessionRead =
        path == '/x/passport-login/oauth2/info' ||
        path == '/x/passport-login/timestamp';
    final sessionWrite =
        path == '/x/passport-login/oauth2/refresh_token' ||
        path == '/x/passport-login/confirm/refresh';
    final session = sessionRead || sessionWrite;
    final favorite = path == '/x/v3/fav/resource/batch-deal';
    final triple = path == '/x/v2/view/like/triple';
    final videoAction =
        favorite ||
        triple ||
        path == '/x/v2/view/like' ||
        path == '/x/v2/view/coin/add';
    final heartbeat = path == '/x/report/heartbeat/mobile';
    final history = path == '/x/v2/history/report';
    if (!passport &&
        !session &&
        !videoAction &&
        !heartbeat &&
        !history &&
        !feedPaths.contains(path)) {
      throw ArgumentError('Unsupported App destination');
    }
    if (!RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(buvid)) {
      throw ArgumentError('Invalid App device identity');
    }
    final feedback = path.startsWith('/x/feed/dislike');
    if ((feedback || videoAction || heartbeat || history) &&
        (accessToken == null || accessToken.isEmpty)) {
      throw ApiFailure(ApiFailureCategory.authentication, endpoint);
    }
    if (appAccountMid != null &&
        (accessToken == null ||
            accessToken.isEmpty ||
            !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(appAccountMid))) {
      throw ArgumentError('Invalid App account identity');
    }
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    void check() => _checkDecodeContext(
      active,
      epoch,
      active.deadline!,
      endpoint: endpoint,
    );
    check();
    final device = deviceInfo ?? await appDeviceInfo(context: active);
    check();
    final signed = passport
        ? profile.signQr(parameters, _clock())
        : profile.sign({
            ...parameters,
            if (accessToken != null && accessToken.isNotEmpty)
              'access_key': accessToken,
          }, _clock());
    final headers = {
      'Accept': 'application/json',
      'User-Agent': profile.userAgentFor(device),
      'buvid': buvid,
      'app-key': profile.appKeyHeader,
      'env': 'prod',
      if (videoAction || history) ...{
        'referer': 'https://www.bilibili.com/',
        'x-bili-aurora-zone': 'sh001',
        if (appAccountMid != null) ...appAccountHeaders(appAccountMid),
      } else if (path == '/x/v2/feed/index' ||
          path == '/x/v2/feed/index/story' ||
          path == '/x/v2/view' ||
          feedback && parameters.containsKey('spmid'))
        ...ApiAppProfile.recommendationHeaders(
          appAccountMid,
          sessionId: _appSessionId,
          traceId: '${_appRandomHex(16)}:${_appRandomHex(8)}:0:0',
        ),
    };
    final uri = Uri.https(
      passport || session
          ? 'passport.bilibili.com'
          : heartbeat || history || favorite
          ? 'api.bilibili.com'
          : 'app.bilibili.com',
      path,
    );
    _riskControl.check(uri, endpoint, epoch, _clock());
    ApiHttpResponse response;
    if (passport || sessionWrite || videoAction || heartbeat || history) {
      final transport = _transport;
      if (transport is! ApiFormTransport) {
        throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
      }
      final budget = active.deadline!.difference(_clock());
      try {
        response = await (transport as ApiFormTransport)
            .postForm(
              uri,
              fields: signed,
              headers: headers,
              timeout: budget,
              cancellation: active.cancellation,
            )
            .timeout(budget);
      } on TimeoutException {
        throw ApiFailure(ApiFailureCategory.timeout, endpoint);
      }
    } else {
      response = await _sendWithRetry(
        uri.replace(queryParameters: signed),
        endpoint,
        headers,
        active,
        epoch,
        maxAttempts: feedback
            ? 1
            : sessionRead
            ? 2
            : 3,
        readOnly: !feedback,
        maxBytes: 2 * 1024 * 1024,
      );
    }
    check();
    _riskControl.inspect(uri, endpoint, response, epoch, _clock());
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiFailure(
        response.statusCode == 429
            ? ApiFailureCategory.rateLimited
            : response.statusCode == 401 || response.statusCode == 403
            ? ApiFailureCategory.authentication
            : ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.body.length > 2 * 1024 * 1024) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    if (path.endsWith('/qrcode/poll')) {
      Object? root;
      try {
        root = jsonDecode(utf8.decode(response.body));
      } on FormatException {
        throw ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      final code = root is Map<String, Object?> ? _int(root['code']) : null;
      if (const {86039, 86101, 86090, 86038}.contains(code)) {
        return {'status_code': code};
      }
    }
    final value = _decodeJson(response, endpoint);
    // A triple needs the individual outcomes and actual coin increment.
    return (videoAction && !triple) || heartbeat || history || value == null
        ? const {}
        : _map(value, endpoint);
  }

  /// Passport login responses retain explicit captcha and verification states.
  /// Every form submission is a single attempt, isolated from Web credentials.
  Future<Map<String, Object?>> requestPasswordSmsJson(
    String path,
    Map<String, String> parameters, {
    required String buvid,
    required String endpoint,
    required ApiAppProfile profile,
    bool post = true,
    String? referer,
    ApiRequestContext? context,
  }) async {
    const reads = {'/x/passport-login/web/key', '/x/safecenter/user/info'};
    const writes = {
      '/x/passport-login/oauth2/login',
      '/x/passport-login/sms/send',
      '/x/passport-login/login/sms',
      '/x/safecenter/captcha/pre',
      '/x/safecenter/common/sms/send',
      '/x/safecenter/login/tel/verify',
      '/x/passport-login/oauth2/access_token',
    };
    if (!(post ? writes : reads).contains(path) ||
        !RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(buvid)) {
      throw ArgumentError('Unsupported Passport request');
    }
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    void check() => _checkDecodeContext(
      active,
      epoch,
      active.deadline!,
      endpoint: endpoint,
    );
    check();
    final uri = Uri.https('passport.bilibili.com', path);
    final isCaptchaRegistration = path == '/x/safecenter/captcha/pre';
    final device = isCaptchaRegistration
        ? null
        : await appDeviceInfo(context: active);
    check();
    final headers = {
      'Accept': 'application/json',
      'User-Agent': device == null
          ? webUserAgent
          : profile.userAgentFor(device),
      // This Web registration endpoint chooses Geetest 4 when given App buvid
      // headers. Like the reference flow, request its Web/fullpage registration
      // separately, then use that registration's token for the signed SMS form.
      if (!isCaptchaRegistration) ...{
        'buvid': buvid,
        'env': 'prod',
        'app-key': profile.appKeyHeader,
        'x-bili-trace-id': '${_appRandomHex(16)}:${_appRandomHex(8)}:0:0',
        'x-bili-aurora-eid': '',
        'x-bili-aurora-zone': '',
      },
      'Referer': ?referer,
    };
    final budget = active.deadline!.difference(_clock());
    ApiHttpResponse response;
    try {
      if (post) {
        final transport = _transport;
        if (transport is! ApiFormTransport) {
          throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
        }
        response = await (transport as ApiFormTransport)
            .postForm(
              uri,
              fields: isCaptchaRegistration
                  ? parameters
                  : profile.sign(parameters, _clock()),
              headers: headers,
              timeout: budget,
              cancellation: active.cancellation,
            )
            .timeout(budget);
      } else {
        response = await _sendWithRetry(
          uri.replace(queryParameters: parameters),
          endpoint,
          headers,
          active,
          epoch,
          maxAttempts: 3,
          maxBytes: 256 * 1024,
        );
      }
    } on TimeoutException {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
    check();
    // Captcha registration is handled by this login flow, not feed cooldowns.
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiFailure(
        ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.body.length > 256 * 1024) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    try {
      final Object? root = jsonDecode(utf8.decode(response.body));
      if (root is Map<String, Object?> && root['code'] is int) return root;
    } on FormatException {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  /// Fixed TV projection endpoint. App credentials never share Web cookies.
  Future<Map<String, Object?>> requestCastJson(
    Map<String, String> parameters, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'cast_playurl';
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    void check() => _checkDecodeContext(
      active,
      epoch,
      active.deadline!,
      endpoint: endpoint,
    );
    check();
    final response = await _sendWithRetry(
      Uri.https(
        'api.bilibili.com',
        '/x/tv/playurl',
        ApiAppProfile.hd.sign(parameters, _clock()),
      ),
      endpoint,
      {
        'Accept': 'application/json',
        'User-Agent': ApiAppProfile.hd.userAgentFor(const AppDeviceInfo()),
      },
      active,
      epoch,
      maxAttempts: 2,
      maxBytes: 512 * 1024,
    );
    check();
    if (response.body.length > 512 * 1024) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiFailure(
        response.statusCode == 429
            ? ApiFailureCategory.rateLimited
            : response.statusCode == 401 || response.statusCode == 403
            ? ApiFailureCategory.authentication
            : ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    return _map(_decodeJson(response, endpoint), endpoint);
  }

  /// PGC metadata shares the HTTP/session budget and the process decode gate.
  /// Large bodies move UTF-8, JSON and all DTO parsing together off the caller.
  Future<ApiPgcSeason> requestPgcSeason(
    Uri uri, {
    bool requireEpisodes = false,
    ApiRequestContext? context,
  }) async {
    final course = uri.path == '/pugv/view/web/season';
    final endpoint = course ? 'course_season' : 'pgc_season';
    if (uri.scheme != 'https' ||
        uri.host != 'api.bilibili.com' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        (!course && uri.path != '/pgc/view/web/season')) {
      throw ArgumentError('Unsupported PGC destination');
    }
    final active = boundedReadContext(context);
    final epoch = _sessionProvider?.sessionEpoch;
    final deadline = active.deadline!;
    final attempts = _ReadAttemptBudget();
    void check() =>
        _checkDecodeContext(active, epoch, deadline, endpoint: endpoint);
    while (true) {
      check();
      final response = await _request(
        uri,
        endpoint,
        active,
        attemptBudget: attempts,
      );
      check();
      final season = await _decodePgcSeason(
        response,
        active,
        endpoint,
        check,
        course,
      );
      check();
      if (!requireEpisodes || season.episodes.isNotEmpty) return season;
      if (attempts.isExhausted) {
        throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
      }
      await _retryDelay(attempts.used - 1, deadline, active.cancellation);
    }
  }

  Future<ApiPgcSeason> _decodePgcSeason(
    ApiHttpResponse response,
    ApiRequestContext context,
    String endpoint,
    void Function() check,
    bool course,
  ) async {
    // Also enforce the transport's 4 MiB limit for injected transports and
    // before copying bytes into the worker message.
    if (response.body.length > 4 * 1024 * 1024) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    if (response.body.length < 512 * 1024) {
      return decodePgcSeasonBytes(response.body, course: course);
    }
    await _decodeGate.enter(
      context.cancellation,
      context.deadline!,
      _clock,
      endpoint: endpoint,
    );
    try {
      check();
      return course
          ? await _decodePgcInIsolate(response.body, course: true)
          : await _pgcSeasonDecoder(response.body);
    } finally {
      // Cancellation discards output; the running worker retains its slot
      // until it really finishes, so cancelled work cannot exceed the budget.
      _decodeGate.leave();
    }
  }

  /// Authenticated form writes are sent once. Unknown outcomes must be
  /// reconciled by the caller, never automatically replayed.
  Future<Object?> submitForm(
    String path,
    String endpoint,
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) async {
    if (!const {
      '/x/web-interface/archive/like',
      '/x/web-interface/coin/add',
      '/x/gaia-vgate/v1/register',
      '/x/gaia-vgate/v1/validate',
      '/x/v3/fav/resource/deal',
      '/x/v3/fav/resource/batch-deal',
      '/x/v3/fav/folder/del',
      '/x/v3/fav/folder/unfav',
      '/x/v3/fav/season/unfav',
      '/x/v3/fav/season/fav',
      '/pgc/web/follow/add',
      '/pgc/web/follow/del',
      '/x/v3/fav/folder/add',
      '/x/v3/fav/folder/edit',
      '/x/v2/history/toview/add',
      '/x/v2/history/toview/del',
      '/x/v2/history/toview/clear',
      '/x/v2/history/delete',
      '/x/v2/history/clear',
      '/x/v2/history/report',
      '/x/web-interface/feedback/dislike',
      '/x/web-interface/feedback/dislike/cancel',
      '/x/click-interface/web/heartbeat',
      '/x/v2/dm/post',
      '/x/v2/dm/thumbup/add',
      '/x/dm/report/add',
      '/x/v2/reply/action',
      '/x/v2/reply/add',
      '/x/v2/reply/del',
      '/x/v2/reply/top',
      '/x/v2/reply/report',
      '/x/relation/modify',
      '/x/relation/tags/addUsers',
      '/x/relation/tag/create',
      '/x/relation/tag/update',
      '/x/relation/tag/del',
      '/x/relation/tags/update_sort',
      '/x/topic/fav/sub/add',
      '/x/topic/fav/sub/cancel',
      '/x/topic/report',
      '/x/article/favorites/add',
      '/x/article/favorites/del',
    }.contains(path)) {
      throw ArgumentError('Unsupported mutation');
    }
    return _submitForm(_api.replace(path: path), endpoint, fields, context);
  }

  Future<Object?> submitVideoCoinForm(
    Map<String, String> fields, {
    required bool captureChallenge,
    String? tripleBvid,
    String? verifiedToken,
    ApiRequestContext? context,
  }) {
    if (tripleBvid != null) _validateBvid(tripleBvid);
    return _submitForm(
      _api.replace(
        path: tripleBvid == null
            ? '/x/web-interface/coin/add'
            : '/x/web-interface/archive/like/triple',
        queryParameters: verifiedToken == null
            ? null
            : {'token': verifiedToken, 'gaia_vtoken': verifiedToken},
      ),
      tripleBvid == null ? 'video_coin' : 'video_triple',
      {...fields, 'tk': ?verifiedToken},
      context,
      videoBvid: tripleBvid,
      captureCoinChallenge: captureChallenge && verifiedToken == null,
    );
  }

  /// Reports profile fields through the space site's legacy status envelope.
  Future<void> reportMember(
    String mid, {
    required Set<int> contents,
    int? reason,
    ApiRequestContext? context,
  }) async {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(mid) ||
        contents.isEmpty ||
        contents.any((value) => value < 1 || value > 3) ||
        (reason != null && (reason < 1 || reason > 6))) {
      throw ArgumentError('Invalid profile report');
    }
    final ordered = contents.toList()..sort();
    await _submitForm(
      Uri.https('space.bilibili.com', '/ajax/report/add'),
      'profile_report',
      {
        'mid': mid,
        'reason': ordered.join(','),
        if (reason != null) 'reason_v2': '$reason',
      },
      context,
    );
  }

  /// The live host has its own Cookie scope, Origin and mutation allowlist.
  Future<Object?> submitLiveForm(
    String path,
    String endpoint,
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) {
    if (path != '/msg/send') throw ArgumentError('Unsupported live mutation');
    return _submitForm(
      Uri.https('api.live.bilibili.com', path),
      endpoint,
      fields,
      context,
    );
  }

  /// Web room entry uses JSON with CSRF in the query, sent only once.
  Future<void> reportLiveEntry(
    String roomId, {
    ApiRequestContext? context,
  }) async {
    final id = int.tryParse(roomId);
    if (id == null || id <= 0 || !RegExp(r'^[1-9][0-9]*$').hasMatch(roomId)) {
      throw ArgumentError.value(roomId, 'roomId');
    }
    await _submitForm(
      Uri.https(
        'api.live.bilibili.com',
        '/xlive/web-room/v1/index/roomEntryAction',
      ),
      'live_history_report',
      const {},
      context,
      jsonBody: {'room_id': id, 'platform': 'pc'},
    );
  }

  /// Web IM writes are single attempts and use the destination's Cookie scope.
  Future<Object?> submitMessageForm(
    String path,
    String endpoint,
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) {
    if (!const {
      _messageSendPath,
      '/session_svr/v1/session_svr/set_top',
      '/session_svr/v1/session_svr/remove_session',
      '/link_setting/v1/link_setting/set_msg_dnd',
      '/link_setting/v1/link_setting/set',
      '/link_setting/v1/link_setting/set_push_ss',
      '/x/im/link_setting/add_block_word',
      '/x/im/link_setting/del_block_word',
      '/x/bplus/im/report/add',
    }.contains(path)) {
      throw ArgumentError('Unsupported message mutation');
    }
    final uri = Uri.https('api.vc.bilibili.com', path);
    if (path != _messageSendPath) {
      return _submitForm(uri, endpoint, fields, context);
    }
    final sender = fields['msg[sender_uid]'];
    final receiver = fields['msg[receiver_id]'];
    if (sender == null || receiver == null) {
      throw ArgumentError('Message sender and receiver are required');
    }
    return _submitForm(
      uri,
      endpoint,
      {...fields, 'msg[dev_id]': _messageDeviceId},
      context,
      wbiParameters: {
        'w_sender_uid': sender,
        'w_receiver_id': receiver,
        'w_dev_id': _messageDeviceId,
      },
    );
  }

  /// Opening these first pages can advance the server's last-view time.
  /// A lost GET response is not safe to replay.
  Future<Map<String, Object?>> openMessageList(
    String path,
    String endpoint, {
    Map<String, String>? query,
    ApiRequestContext? context,
  }) async {
    const fans = '/x/relation/followers/Unread/detail';
    if (!const {
      fans,
      '/x/msgfeed/like',
      '/x/msgfeed/reply',
      '/x/msgfeed/at',
    }.contains(path)) {
      throw ArgumentError('Invalid message list');
    }
    final response = await _request(
      Uri.https('api.bilibili.com', path, query),
      endpoint,
      context,
      maxAttempts: 1,
      readOnly: false,
      referer: path == fans
          ? 'https://www.bilibili.com/h5/follow/newFans'
          : 'https://message.bilibili.com/',
    );
    return _map(_decodeJson(response, endpoint), endpoint);
  }

  /// WBI key acquisition is read-only. The signed GET changes the read
  /// cursor, so it must never go through the retrying WBI read pipeline.
  Future<void> acknowledgeSession(
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'message_mark_read';
    final uri = Uri.https(
      'api.vc.bilibili.com',
      '/session_svr/v1/session_svr/update_ack',
    );
    final active = boundedReadContext(context);
    final csrf = _mutationCredentials(uri, endpoint).csrf;
    final query = await _signed({
      ...fields,
      'csrf': csrf,
      'csrf_token': csrf,
    }, active);
    if (active.sessionEpoch != _sessionProvider?.sessionEpoch ||
        csrf != _mutationCredentials(uri, endpoint).csrf) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final response = await _request(
      uri.replace(queryParameters: query),
      endpoint,
      active,
      maxAttempts: 1,
      readOnly: false,
      referer: 'https://message.bilibili.com/',
    );
    _decodeJson(response, endpoint);
  }

  /// The message site's read acknowledgement uses a single authenticated GET.
  Future<void> acknowledgeSystemNotifications(
    String cursor, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'message_system_mark_read';
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(cursor)) {
      throw ArgumentError('Invalid notification cursor');
    }
    final uri = Uri.https('message.bilibili.com', '/x/sys-msg/update_cursor');
    final credentials = _mutationCredentials(uri, endpoint);
    // This GET mutates read state: keep the normal cancellation/deadline checks,
    // but never replay an uncertain acknowledgement.
    final response = await _request(
      uri.replace(
        queryParameters: {'cursor': cursor, 'csrf': credentials.csrf},
      ),
      endpoint,
      context,
      maxAttempts: 1,
      readOnly: false,
      referer: 'https://message.bilibili.com/',
    );
    _decodeJson(response, endpoint);
  }

  /// Dynamic writes use JSON and query CSRF, as in the official Web client.
  Future<Object?> submitDynamicJson(
    String path,
    String endpoint,
    Map<String, Object?> body, {
    ApiRequestContext? context,
  }) {
    if (!const {
      '/x/dynamic/feed/dyn/thumb',
      '/x/community/cosmo/interface/simple_action',
      '/x/dynamic/feed/reserve/click',
      '/x/dynamic/feed/create/dyn',
      '/x/vote/create',
      '/x/vote/do_vote',
      '/x/dynamic/feed/operate/remove',
      '/x/dynamic/feed/dyn/private_pub_setting',
      '/x/dynamic/feed/space/set_top',
      '/x/dynamic/feed/space/rm_top',
    }.contains(path)) {
      throw ArgumentError('Unsupported dynamic mutation');
    }
    final uri = _api.replace(path: path);
    final voteCsrf = path == '/x/vote/do_vote'
        ? _mutationCredentials(uri, endpoint).csrf
        : null;
    return _submitForm(
      _api.replace(
        path: path,
        queryParameters:
            const {
              '/x/dynamic/feed/create/dyn',
              '/x/dynamic/feed/operate/remove',
              '/x/dynamic/feed/dyn/private_pub_setting',
            }.contains(path)
            ? const {'platform': 'web'}
            : null,
      ),
      endpoint,
      const {},
      context,
      jsonBody: voteCsrf == null
          ? body
          : {...body, 'csrf': voteCsrf, 'csrf_token': voteCsrf},
    );
  }

  Future<Object?> createDynamicReserve(
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) => _submitForm(
    _api.replace(path: '/x/new-reserve/up/reserve/create'),
    'dynamic_reserve_create',
    fields,
    context,
  );

  Future<Object?> submitDynamicForm(
    String path,
    String endpoint,
    Map<String, String> fields, {
    ApiRequestContext? context,
  }) {
    if (!const {
      '/x/dynamic/feed/space/set_top',
      '/x/dynamic/feed/space/rm_top',
      '/x/dynamic/feed/dynamic_report/add',
      '/x/v2/reply/subject/modify',
    }.contains(path)) {
      throw ArgumentError('Unsupported dynamic form');
    }
    return _submitForm(_api.replace(path: path), endpoint, fields, context);
  }

  Future<void> editDynamic(
    Map<String, Object?> body, {
    required String uploadId,
    ApiRequestContext? context,
  }) async {
    const endpoint = 'dynamic_edit';
    final uri = _api.replace(path: '/x/dynamic/feed/edit/dyn');
    final credentials = _mutationCredentials(uri, endpoint);
    final parameters = await _signed({
      'platform': 'web',
      'csrf': credentials.csrf,
      'x-bili-device-req-json':
          '{"platform":"web","device":"pc","spmid":"333.1368"}',
      'w_dyn_req.upload_id': uploadId,
      'w_dyn_req.meta':
          '{"app_meta":{"from":"create.dynamic.web","mobi_app":"web"}}',
    }, context);
    // Signing reads may refresh their key; the mutation itself is attempted once.
    await _submitForm(
      uri.replace(queryParameters: parameters),
      endpoint,
      const {},
      context,
      jsonBody: body,
    );
  }

  Future<Map<String, Object?>> publicDynamicDetail(
    String id, {
    ApiRequestContext? context,
  }) async {
    if (!RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(id)) {
      throw ArgumentError('Invalid dynamic identity');
    }
    final publicApi = BiliApiClient(
      transport: _transport,
      sessionProvider: _sessionProvider,
      timeout: timeout,
      clock: _clock,
    );
    try {
      return await publicApi.requestJson(
        Uri.https('api.bilibili.com', '/x/polymer/web-dynamic/v1/detail', {
          'id': id,
          'features': 'itemOpusStyle',
        }),
        'dynamic_public_check',
        context: context,
      );
    } finally {
      publicApi.close();
    }
  }

  ({String cookie, String csrf}) _mutationCredentials(
    Uri uri,
    String endpoint,
  ) {
    final cookie = cookieJar.headerFor(uri, now: _clock()) ?? '';
    final cookies = <String, String>{};
    for (final pair in cookie.split('; ')) {
      final separator = pair.indexOf('=');
      if (separator > 0) {
        cookies.putIfAbsent(
          pair.substring(0, separator),
          () => pair.substring(separator + 1),
        );
      }
    }
    final csrf = cookies['bili_jct'];
    if (csrf == null ||
        csrf.isEmpty ||
        cookies['SESSDATA']?.isNotEmpty != true) {
      throw ApiFailure(ApiFailureCategory.authentication, endpoint);
    }
    return (cookie: cookie, csrf: csrf);
  }

  Future<Object?> _submitForm(
    Uri uri,
    String endpoint,
    Map<String, String> fields,
    ApiRequestContext? context, {
    Map<String, Object?>? jsonBody,
    ({Uint8List bytes, String mimeType})? upload,
    Map<String, String>? wbiParameters,
    bool captureCoinChallenge = false,
    String? videoBvid,
  }) async {
    final live = uri.host == 'api.live.bilibili.com';
    final message = uri.host == 'api.vc.bilibili.com';
    final space = uri.host == 'space.bilibili.com';
    final epoch = _sessionProvider?.sessionEpoch;
    void check() {
      if (context?.cancellation?.isCancelled == true ||
          (context?.sessionEpoch != null && context?.sessionEpoch != epoch) ||
          (epoch != null && _sessionProvider?.sessionEpoch != epoch)) {
        throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
      }
    }

    check();
    context = boundedReadContext(context);
    _mutationCredentials(uri, endpoint);
    _riskControl.check(uri, endpoint, epoch, _clock());
    if (prepareWebRequests) await _webDevice.ensure(context);
    if (wbiParameters != null) {
      // Key acquisition is a read. The signed mutation below still runs once.
      final signed = await _signed(wbiParameters, context);
      uri = uri.replace(queryParameters: signed);
    }
    check();
    final credentials = _mutationCredentials(uri, endpoint);
    final cookie = credentials.cookie, csrf = credentials.csrf;
    final transport = _transport;
    if (upload != null
        ? transport is! ApiMultipartTransport
        : jsonBody == null
        ? transport is! ApiFormTransport
        : transport is! ApiJsonTransport) {
      throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
    }
    final remaining = context.deadline!.difference(_clock());
    if (remaining <= Duration.zero) {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
    final budget = remaining < timeout ? remaining : timeout;
    ApiHttpResponse response;
    try {
      final headers = <String, String>{
        'Accept': 'application/json',
        'User-Agent': webUserAgent,
        'Referer': message
            ? 'https://message.bilibili.com/'
            : live
            ? 'https://live.bilibili.com/'
            : space
            ? 'https://space.bilibili.com/${fields['mid']}/'
            : videoBvid != null
            ? 'https://www.bilibili.com/video/$videoBvid'
            : 'https://www.bilibili.com/',
        'Origin': message
            ? 'https://message.bilibili.com'
            : live
            ? 'https://live.bilibili.com'
            : space
            ? 'https://space.bilibili.com'
            : 'https://www.bilibili.com',
        'Cookie': cookie,
      };
      final operation = upload != null
          ? (transport as ApiMultipartTransport).postMultipart(
              uri,
              fields: {...fields, 'csrf': csrf},
              bytes: upload.bytes,
              mimeType: upload.mimeType,
              headers: headers,
              timeout: budget,
              cancellation: context.cancellation,
            )
          : jsonBody == null
          ? (transport as ApiFormTransport).postForm(
              uri,
              fields: {
                ...fields,
                'csrf': csrf,
                if (live || message) 'csrf_token': csrf,
              },
              headers: headers,
              timeout: budget,
              cancellation: context.cancellation,
            )
          : (transport as ApiJsonTransport).postJson(
              uri.replace(
                queryParameters: {...uri.queryParameters, 'csrf': csrf},
              ),
              body: jsonBody,
              headers: headers,
              timeout: budget,
              cancellation: context.cancellation,
            );
      response = await operation.timeout(budget);
    } on TimeoutException {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
    check();
    if (captureCoinChallenge) {
      final challenge = ApiVideoCoinChallenge.fromResponse(response);
      if (challenge != null) throw challenge;
    }
    _riskControl.inspect(uri, endpoint, response, epoch, _clock());
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiFailure(
        response.statusCode == 429
            ? ApiFailureCategory.rateLimited
            : response.statusCode == 401 || response.statusCode == 403
            ? ApiFailureCategory.authentication
            : ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (space) {
      Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(response.body));
      } on FormatException {
        throw ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      final root = _map(decoded, endpoint);
      // A code envelope may carry an authentication/risk-control rejection.
      // A missing or false status must never become a successful report.
      if (root.containsKey('code')) _decodeJson(response, endpoint);
      if (root['status'] != true) {
        throw ApiFailure(
          root['status'] == false
              ? ApiFailureCategory.unavailable
              : ApiFailureCategory.protocol,
          endpoint,
        );
      }
      return null;
    }
    final result = _decodeJson(response, endpoint);
    if (live) {
      final root = _map(jsonDecode(utf8.decode(response.body)), endpoint);
      // Live may reject a message with code=0 (e.g. a muted account). Keep
      // server text out of diagnostics and do not report a false success.
      if (['message', 'msg'].any((key) {
        final message = root[key];
        return message is String && message.isNotEmpty && message != '0';
      })) {
        throw ApiFailure(ApiFailureCategory.permission, endpoint);
      }
    }
    return result;
  }

  Future<List<String>> getVideoTags(
    String bvid, {
    ApiRequestContext? context,
  }) async {
    _validateBvid(bvid);
    const endpoint = 'video_tags';
    final data = await _jsonValue(
      _api.replace(
        path: '/x/tag/archive/tags',
        queryParameters: {'bvid': bvid},
      ),
      endpoint,
      context,
    );
    final tags = <String>{};
    for (final value in _list(data, endpoint).take(100)) {
      final name = _requiredString(
        _map(value, endpoint)['tag_name'],
        endpoint,
      ).trim();
      if (name.isNotEmpty) tags.add(name);
    }
    return List.unmodifiable(tags);
  }

  Future<List<ApiVideoSummary>> getRelatedVideos(
    String bvid, {
    ApiRequestContext? context,
  }) async {
    _validateBvid(bvid);
    final data = await _jsonValue(
      _api.replace(
        path: '/x/web-interface/archive/related',
        queryParameters: {'bvid': bvid},
      ),
      'video_related',
      context,
    );
    return List.unmodifiable(
      _list(data, 'video_related').map(
        (entry) => _videoSummary(_map(entry, 'video_related'), 'video_related'),
      ),
    );
  }

  Future<ApiCommentPage> getVideoComments(
    String aid, {
    int page = 1,
    ApiCommentSort sort = ApiCommentSort.hot,
    int commentType = 1,
    ApiRequestContext? context,
  }) => _comments(
    aid,
    page,
    sort: sort,
    commentType: commentType,
    context: context,
  );

  Future<ApiCommentPage> getVideoCommentsByCursor(
    String aid, {
    String? cursor,
    ApiCommentSort sort = ApiCommentSort.hot,
    ApiRequestContext? context,
  }) async {
    _validateCommentId(aid);
    _validateCommentCursor(cursor);
    const endpoint = 'video_comments';
    final data = await _wbiJson(
      '/x/v2/reply/wbi/main',
      {
        'oid': aid,
        'type': '1',
        'mode': sort == ApiCommentSort.hot ? '3' : '2',
        'pagination_str': jsonEncode({'offset': cursor ?? ''}),
        'ps': '20',
        'plat': '1',
        'web_location': '1315875',
      },
      endpoint,
      context,
    );
    final items = _commentPageItems(
      data,
      endpoint,
      includePinned: cursor == null,
    );
    return _commentCursorPage(data, items, endpoint);
  }

  static void _validateCommentCursor(String? cursor) {
    if (cursor != null && (cursor.isEmpty || cursor.length > 4096)) {
      throw ArgumentError.value(cursor, 'cursor');
    }
  }

  static ApiCommentControl _commentControl(Map<String, Object?> data) {
    final control = _commentMap(data['control']);
    String? prompt(Object? value) =>
        _text(value is String ? value.trim() : null);
    return ApiCommentControl(
      readOnly: _bool(_commentMap(data['config'])['read_only']) == true,
      inputDisabled: _bool(control['input_disable']) == true,
      webSelection: _bool(control['web_selection']) == true,
      rootInputText: prompt(control['root_input_text']),
      childInputText: prompt(control['child_input_text']),
    );
  }

  ApiCommentPage _commentCursorPage(
    Map<String, Object?> data,
    List<ApiVideoComment> items,
    String endpoint, {
    int? totalCount,
  }) {
    final paging = _map(data['cursor'], endpoint);
    final isEnd = _bool(paging['is_end']);
    if (isEnd == null) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final hasMore = !isEnd && items.isNotEmpty;
    final next = _optionalMap(paging['pagination_reply'])?['next_offset'];
    if (hasMore && (next is! String || next.isEmpty || next.length > 4096)) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiCommentPage(
      List.unmodifiable(items),
      control: _commentControl(data),
      upperMid: _userMid(_commentMap(data['upper'])['mid']),
      hasMore: hasMore,
      nextCursor: hasMore ? next as String : null,
      totalCount: totalCount ?? _count(paging['all_count']),
    );
  }

  /// Resolves a comment ID to its exact reply page without scanning siblings.
  Future<({ApiVideoComment root, ApiCommentPage page, int pageNumber})>
  getVideoCommentLocation(
    String aid,
    String rootId, {
    String? replyId,
    int commentType = 1,
    ApiRequestContext? context,
  }) async {
    _validateCommentId(aid);
    _validateCommentId(rootId);
    if (replyId != null) _validateCommentId(replyId);
    _validateCommentType(commentType);
    const endpoint = 'comment_location';
    final focusId = replyId ?? rootId;
    late final Map<String, Object?> data;
    try {
      data = await _json(
        _api.replace(
          path: '/x/v2/reply/jump',
          queryParameters: {
            'oid': aid,
            'type': '$commentType',
            'rpid': focusId,
          },
        ),
        endpoint,
        context,
      );
    } on ApiFailure catch (failure) {
      if (const {12006, 12022}.contains(failure.businessCode)) {
        throw ApiFailure(
          ApiFailureCategory.notFound,
          endpoint,
          businessCode: failure.businessCode,
        );
      }
      rethrow;
    }
    Map<String, Object?>? rawRoot;
    for (final value in _list(
      data['replies'] ?? const [],
      endpoint,
    ).take(100)) {
      final entry = _map(value, endpoint);
      if (_id(entry['rpid_str'] ?? entry['rpid'], endpoint) == rootId) {
        rawRoot = entry;
        break;
      }
    }
    if (rawRoot == null) {
      throw const ApiFailure(ApiFailureCategory.notFound, endpoint);
    }
    if (_id(rawRoot['oid_str'] ?? rawRoot['oid'], endpoint) != aid ||
        _requiredInt(rawRoot['type'], endpoint) != commentType) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final root = _comment(
      rawRoot,
      endpoint,
      upperMid: _userMid(_commentMap(data['upper'])['mid']),
    );
    if (root.rootId != null && root.rootId != rootId) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    var pageNumber = 1;
    if (focusId != rootId) {
      final jumpPage = _requiredInt(
        _map(data['page'], endpoint)['rt_num'],
        endpoint,
      );
      if (jumpPage < 1 || jumpPage > 0x7fffffff) {
        throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      // Web jump's rt_num uses 10 replies per page, independently of the
      // main list's page.size. Shared reply pagination uses 20 per page.
      pageNumber = (jumpPage - 1) ~/ 2 + 1;
    }
    final page = await getVideoReplies(
      aid,
      rootId,
      page: pageNumber,
      commentType: commentType,
      context: context,
    );
    if (focusId != rootId &&
        !page.items.any(
          (entry) => entry.id == focusId && entry.rootId == rootId,
        )) {
      throw const ApiFailure(ApiFailureCategory.notFound, endpoint);
    }
    return (root: root, page: page, pageNumber: pageNumber);
  }

  /// Reads a root even when it is absent from the main comment pages.
  Future<ApiVideoComment> getVideoCommentRoot(
    String aid,
    String rootId, {
    int commentType = 1,
    ApiRequestContext? context,
  }) async {
    _validateCommentId(aid);
    _validateCommentId(rootId);
    _validateCommentType(commentType);
    const endpoint = 'video_replies';
    final data = await _json(
      _api.replace(
        path: '/x/v2/reply/reply',
        queryParameters: {
          'oid': aid,
          'type': '$commentType',
          'root': rootId,
          'pn': '1',
          'ps': '20',
        },
      ),
      endpoint,
      context,
    );
    if (data['root'] == null) {
      throw const ApiFailure(ApiFailureCategory.notFound, endpoint);
    }
    final root = _comment(
      _map(data['root'], endpoint),
      endpoint,
      upperMid: _userMid(_commentMap(data['upper'])['mid']),
    );
    if (root.id != rootId || root.rootId != null && root.rootId != rootId) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return root;
  }

  static const _commentPageSize = 20;

  /// Ordinary thread browsing. Message jumps use [getVideoReplies] in the
  /// original forward page order so the addressed page stays meaningful.
  Future<ApiCommentPage> getVideoRepliesByCursor(
    String aid,
    String rootId, {
    required ApiCommentSort sort,
    required int replyCount,
    String? cursor,
    int commentType = 1,
    ApiRequestContext? context,
  }) async {
    _validateCommentCursor(cursor);
    if (sort == ApiCommentSort.latest) {
      // Both Web time modes return oldest first. Start at the tail and walk
      // backwards, correcting a stale preview count once on the first read.
      int lastPage(int count) => max(0, count - 1) ~/ _commentPageSize + 1;
      var page = cursor == null ? lastPage(replyCount) : int.tryParse(cursor);
      if (page == null || page < 1) throw ArgumentError.value(cursor, 'cursor');
      final active = boundedReadContext(context);
      final budget = _ReadAttemptBudget();
      Future<ApiCommentPage> read(int number) => _comments(
        aid,
        number,
        rootId: rootId,
        commentType: commentType,
        context: active,
        attemptBudget: budget,
      );
      var result = await read(page);
      final tail = lastPage(result.totalCount ?? replyCount);
      if (cursor == null && page != tail) {
        page = tail;
        result = await read(page);
      }
      final hasMore = page > 1 && result.items.isNotEmpty;
      return ApiCommentPage(
        List.unmodifiable(result.items.reversed),
        control: result.control,
        upperMid: result.upperMid,
        totalCount: result.totalCount,
        hasMore: hasMore,
        nextCursor: hasMore ? '${page - 1}' : null,
      );
    }

    _validateCommentId(aid);
    _validateCommentId(rootId);
    _validateCommentType(commentType);
    const endpoint = 'video_replies';
    final data = await _json(
      _api.replace(
        path: '/x/v2/reply/detail',
        queryParameters: {
          'oid': aid,
          'type': '$commentType',
          'root': rootId,
          'mode': '3',
          'ps': '$_commentPageSize',
          'pagination_str': jsonEncode({'offset': cursor ?? ''}),
        },
      ),
      endpoint,
      context,
    );
    final root = _map(data['root'], endpoint);
    if (_id(root['rpid_str'] ?? root['rpid'], endpoint) != rootId ||
        _id(root['oid_str'] ?? root['oid'], endpoint) != aid ||
        _requiredInt(root['type'], endpoint) != commentType) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final items = _commentPageItems(
      {'upper': data['upper'], 'replies': root['replies']},
      endpoint,
      includePinned: false,
    );
    return _commentCursorPage(
      data,
      items,
      endpoint,
      totalCount: _count(root['rcount']),
    );
  }

  Future<ApiCommentPage> getVideoReplies(
    String aid,
    String rootId, {
    int page = 1,
    int commentType = 1,
    ApiRequestContext? context,
  }) => _comments(
    aid,
    page,
    rootId: rootId,
    commentType: commentType,
    context: context,
  );

  Future<ApiCommentPage> _comments(
    String aid,
    int page, {
    ApiCommentSort sort = ApiCommentSort.hot,
    String? rootId,
    int commentType = 1,
    ApiRequestContext? context,
    _ReadAttemptBudget? attemptBudget,
  }) async {
    _validateCommentId(aid);
    _validateCommentType(commentType);
    if (rootId != null) _validateCommentId(rootId);
    if (page < 1) throw ArgumentError('Invalid comment page');
    final endpoint = rootId == null ? 'video_comments' : 'video_replies';
    final data = await _json(
      _api.replace(
        path: rootId == null ? '/x/v2/reply' : '/x/v2/reply/reply',
        queryParameters: {
          'oid': aid,
          'type': '$commentType',
          'pn': '$page',
          'ps': '$_commentPageSize',
          'root': ?rootId,
          if (rootId == null) 'sort': sort == ApiCommentSort.hot ? '1' : '0',
          if (rootId == null) 'nohot': '1',
        },
      ),
      endpoint,
      context,
      attemptBudget: attemptBudget,
    );
    final items = _commentPageItems(
      data,
      endpoint,
      includePinned: page == 1 && rootId == null,
    );
    final paging = _map(data['page'], endpoint);
    final count = _requiredInt(paging['count'], endpoint);
    final size = _requiredInt(paging['size'], endpoint);
    // Legacy time order can return this explicit empty page to guests.
    // It is a successful server result, not a malformed comment or transport error.
    if (count == 0 && size == 0 && data['replies'] == null && items.isEmpty) {
      return ApiCommentPage(
        const [],
        control: _commentControl(data),
        hasMore: false,
        totalCount: 0,
        upperMid: _userMid(_commentMap(data['upper'])['mid']),
      );
    }
    if (count < 0 || size < 1) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final hasMore = items.isNotEmpty && page * size < count;
    return ApiCommentPage(
      List.unmodifiable(items),
      control: _commentControl(data),
      upperMid: _userMid(_commentMap(data['upper'])['mid']),
      hasMore: hasMore,
      nextCursor: hasMore ? '${page + 1}' : null,
      totalCount: count,
    );
  }

  List<ApiVideoComment> _commentPageItems(
    Map<String, Object?> data,
    String endpoint, {
    required bool includePinned,
  }) {
    final upper = _commentMap(data['upper']);
    final upperMid = _userMid(upper['mid']);
    final top = _commentMap(data['top']);
    final upperPinIds = {
      for (final pin in [
        upper['top'],
        top['upper'],
      ].whereType<Map<String, Object?>>())
        _id(pin['rpid_str'] ?? pin['rpid'], endpoint),
    };
    final pinned = <Object?>[
      if (includePinned) ...[
        ..._list(data['top_replies'] ?? const [], endpoint).take(100),
        if (upper['top'] is Map<String, Object?>) upper['top'],
        for (final key in ['admin', 'upper', 'vote'])
          if (top[key] is Map<String, Object?>) top[key],
      ],
    ];
    // Parse pinned copies first so de-duplication retains their marker.
    final values = [
      for (final value in pinned) (value, true),
      for (final value in _list(
        data['replies'] ?? const [],
        endpoint,
      ).take(100))
        (value, false),
    ];
    final seen = <String>{};
    final items = <ApiVideoComment>[];
    for (final (value, isPinned) in values.take(100)) {
      final raw = _map(value, endpoint);
      final comment = _comment(
        raw,
        endpoint,
        isUpPinned:
            isPinned &&
            upperPinIds.contains(_id(raw['rpid_str'] ?? raw['rpid'], endpoint)),
        isPinned: isPinned,
        upperMid: upperMid,
      );
      if (seen.add(comment.id)) items.add(comment);
    }
    return items;
  }

  ApiVideoComment _comment(
    Map<String, Object?> entry,
    String endpoint, {
    int depth = 0,
    String? submissionMessage,
    bool isPinned = false,
    bool isUpPinned = false,
    String? upperMid,
  }) {
    final member = _map(entry['member'], endpoint);
    final content = _map(entry['content'], endpoint);
    final pictures = List<Uri>.unmodifiable(
      (content['pictures'] is List<Object?>
              ? content['pictures'] as List<Object?>
              : const <Object?>[])
          .take(9)
          .map((v) => _commentImage(_commentMap(v)['img_src']))
          .whereType<Uri>(),
    );
    final links = _commentMap(content['jump_url']).entries.take(100);
    final location = _text(
      _commentMap(entry['reply_control'])['location'],
    )?.trim();
    final card = _commentMap(_commentMap(member['user_sailing'])['cardbg']);
    final fan = _commentMap(card['fan']);
    final pendant = _commentMap(member['pendant']);
    final authorMid =
        _userMid(member['mid']) ?? _userMid(entry['mid_str'] ?? entry['mid']);
    final upAction = _commentMap(entry['up_action']);
    String? optionalId(Object? value) =>
        value == null || value == 0 || value == '0'
        ? null
        : _id(value, endpoint);
    final upPin =
        isUpPinned ||
        _bool(_commentMap(entry['reply_control'])['is_up_top']) == true;
    return ApiVideoComment(
      id: _id(entry['rpid_str'] ?? entry['rpid'], endpoint),
      author: _requiredString(member['uname'], endpoint),
      authorMid: authorMid,
      isPinned: isPinned || upPin,
      isUpPinned: upPin,
      isUpAuthor: upperMid != null && authorMid == upperMid,
      upLiked: _bool(upAction['like']) ?? false,
      upReplied: _bool(upAction['reply']) ?? false,
      state: _int(entry['state']),
      invisible: _bool(entry['invisible']) ?? false,
      submissionMessage: submissionMessage,
      avatarUrl: _commentImage(member['avatar']),
      level: _int(_commentMap(member['level_info'])['current_level']),
      verifyType: _int(_commentMap(member['official_verify'])['type']),
      nicknameColor: _commentColor(
        _commentMap(member['vip'])['nickname_color'],
      ),
      vipLabel:
          _int(_commentMap(member['vip'])['vipStatus']) == 1 ||
              _int(_commentMap(member['vip'])['vip_status']) == 1
          ? _text(_commentMap(_commentMap(member['vip'])['label'])['text']) ??
                '大会员'
          : null,
      medalName: _text(_commentMap(member['fans_detail'])['medal_name']),
      medalLevel: _int(_commentMap(member['fans_detail'])['level']),
      pendantUrl:
          _commentImage(pendant['image_enhance']) ??
          _commentImage(pendant['image']),
      decorationImageUrl:
          _commentImage(card['image_enhance']) ?? _commentImage(card['image']),
      decorationName: _text(card['name']),
      decorationFanNumber: _text(fan['num_desc']),
      decorationFanColor: _commentColor(fan['color']),
      emotes: Map.unmodifiable({
        for (final e in _commentMap(content['emote']).entries.take(100))
          if (e.key.isNotEmpty &&
              e.key.length <= 100 &&
              _commentImage(_commentMap(e.value)['url']) != null)
            e.key: _commentImage(_commentMap(e.value)['url'])!,
      }),
      mentionedUsers: _commentMentionedUsers(content),
      hasGoodsLink: links.any(_isGoodsLink),
      linkTitles: Map.unmodifiable({
        for (final entry in links)
          if (_commentMap(entry.value)['title'] case final String title)
            if (entry.key.isNotEmpty &&
                entry.key.length <= 2048 &&
                title.trim().isNotEmpty &&
                title.length <= 300)
              entry.key: title.trim(),
      }),
      pictures: pictures,
      message: content['message'] == '' && pictures.isNotEmpty
          ? ''
          : _requiredString(content['message'], endpoint),
      likeCount: _count(entry['like']) ?? 0,
      liked: _int(entry['action']) == 1,
      replyCount: _count(entry['rcount'] ?? entry['count']) ?? 0,
      rootId: optionalId(entry['root_str'] ?? entry['root']),
      parentId: optionalId(entry['parent_str'] ?? entry['parent']),
      replies: depth >= 1
          ? const []
          : List.unmodifiable(
              _list(entry['replies'] ?? const [], endpoint)
                  .take(20)
                  .map(
                    (value) => _comment(
                      _map(value, endpoint),
                      endpoint,
                      depth: depth + 1,
                      upperMid: upperMid,
                    ),
                  ),
            ),
      publishedAt: _publishedAt(entry['ctime']),
      ipLocation: location?.isNotEmpty == true ? location : null,
    );
  }

  // Web replies can include the same product metadata as reply Url.Extra.
  // A normal search or video link can also have an extra object.
  static bool _isGoodsLink(MapEntry<String, Object?> entry) {
    if (entry.key.startsWith('https://gaoneng.bilibili.com/tetris')) {
      return true;
    }
    final link = _commentMap(entry.value);
    final extra = _commentMap(link['extra']);
    final id = extra['goods_item_id'] ?? extra['goodsItemId'];
    final cache =
        extra['goods_prefetched_cache'] ?? extra['goodsPrefetchedCache'];
    return _int(extra['goods_cm_control'] ?? extra['goodsCmControl']) == 1 ||
        (_int(id) ?? 0) > 0 ||
        cache is String && cache.trim().isNotEmpty;
  }

  static Map<String, String> _commentMentionedUsers(
    Map<String, Object?> content,
  ) {
    final users = <String, String>{};
    void add(Object? name, Object? value) {
      final mid = _userMid(value);
      if (name is String &&
          name.trim().isNotEmpty &&
          name.length <= 100 &&
          mid != null &&
          users.length < 100) {
        users.putIfAbsent(name, () => mid);
      }
    }

    // Prefer decimal strings; older Web responses may only supply members.
    for (final field in ['at_name_to_mid_str', 'at_name_to_mid']) {
      for (final entry in _commentMap(content[field]).entries.take(100)) {
        add(entry.key, entry.value);
      }
    }
    final members = content['members'];
    if (members is List<Object?>) {
      for (final value in members.take(100)) {
        final member = _commentMap(value);
        add(member['uname'], member['mid']);
      }
    }
    return Map.unmodifiable(users);
  }

  /// Web reply panel, optional Cookie; bounded GET with the shared deadline.
  Future<List<ApiCommentEmotePackage>> getCommentEmotes({
    ApiRequestContext? context,
  }) async {
    const endpoint = 'comment_emotes';
    final data = await requestJson(
      Uri.https('api.bilibili.com', '/x/emote/user/panel/web', {
        'business': 'reply',
      }),
      endpoint,
      context: context,
    );
    return List.unmodifiable(
      _list(data['packages'] ?? const [], endpoint).take(50).map((v) {
        final p = _map(v, endpoint);
        return ApiCommentEmotePackage(
          _text(p['text']) ?? '表情',
          List.unmodifiable(
            _list(p['emote'] ?? const [], endpoint)
                .take(200)
                .map((v) {
                  final e = _map(v, endpoint);
                  return ApiCommentEmote(
                    _text(e['text']) ?? '',
                    _int(e['type']) == 4 ? null : _commentImage(e['url']),
                  );
                })
                .where((e) => e.text.isNotEmpty && e.text.length <= 100),
          ),
        );
      }),
    );
  }

  static String? _text(Object? value) => value is String && value.isNotEmpty
      ? value.substring(0, value.length.clamp(0, 200))
      : null;
  static Map<String, Object?> _commentMap(Object? value) =>
      value is Map<String, Object?> ? value : const {};
  static int? _commentColor(Object? value) {
    final rgb = switch (value) {
      int() => value,
      String() when RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value) =>
        int.tryParse(value.substring(1), radix: 16),
      String() =>
        int.tryParse(value) ??
            (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)
                ? int.tryParse(value, radix: 16)
                : null),
      _ => null,
    };
    return rgb != null && rgb >= 0 && rgb <= 0xffffff ? rgb : null;
  }

  static Uri? _commentImage(Object? value) {
    if (value is! String || value.length > 2048) return null;
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (uri.hasPort && uri.port != 80 && uri.port != 443)) {
      return null;
    }
    return uri.replace(scheme: 'https', port: 443);
  }

  void _validateCommentId(String value) {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(value)) {
      throw ArgumentError('Invalid comment ID');
    }
  }

  Future<void> likeVideoComment(
    String aid,
    String commentId,
    bool liked, {
    int commentType = 1,
    ApiRequestContext? context,
  }) async {
    await _commentAction(
      'action',
      'comment_like',
      aid,
      commentId,
      commentType,
      {'action': liked ? '1' : '0'},
      context,
    );
  }

  Future<void> deleteComment(
    String oid,
    String id, {
    required int commentType,
    ApiRequestContext? context,
  }) => _commentAction(
    'del',
    'comment_delete',
    oid,
    id,
    commentType,
    const {},
    context,
  );

  Future<void> setCommentPinned(
    String oid,
    String id,
    bool pinned, {
    required int commentType,
    ApiRequestContext? context,
  }) => _commentAction('top', 'comment_pin', oid, id, commentType, {
    'action': pinned ? '1' : '0',
  }, context);

  Future<void> reportComment(
    String oid,
    String id, {
    required int commentType,
    required int reason,
    String content = '',
    ApiRequestContext? context,
  }) async {
    final description = content.trim();
    if (!const {
          0,
          1,
          2,
          3,
          4,
          5,
          7,
          8,
          9,
          10,
          12,
          15,
          17,
          18,
          19,
          20,
          22,
          23,
        }.contains(reason) ||
        ((reason == 0 || reason == 22) && description.isEmpty) ||
        description.runes.length > 500) {
      throw ArgumentError('Invalid comment report');
    }
    await _commentAction('report', 'comment_report', oid, id, commentType, {
      'reason': '$reason',
      if (description.isNotEmpty) 'content': description,
      'add_blacklist': 'false',
      'gaia_source': 'main_h5',
      'scene': 'main',
      'platform': 'web',
    }, context);
  }

  Future<void> _commentAction(
    String path,
    String endpoint,
    String oid,
    String id,
    int type,
    Map<String, String> fields,
    ApiRequestContext? context,
  ) async {
    _validateCommentId(oid);
    _validateCommentType(type);
    _validateCommentId(id);
    await submitForm('/x/v2/reply/$path', endpoint, {
      'oid': oid,
      'rpid': id,
      'type': '$type',
      ...fields,
    }, context: context);
  }

  Future<ApiVideoComment> addVideoComment(
    String aid,
    String message, {
    String? rootId,
    String? parentId,
    List<ApiCommentPicture> pictures = const [],
    Map<String, String> mentions = const {},
    bool syncToDynamic = false,
    int commentType = 1,
    ApiRequestContext? context,
  }) async {
    _validateCommentId(aid);
    _validateCommentType(commentType);
    if (rootId != null) _validateCommentId(rootId);
    if (parentId != null) _validateCommentId(parentId);
    for (final mid in mentions.values) {
      _validateCommentId(mid);
    }
    if ((message.trim().isEmpty && pictures.isEmpty) ||
        message.runes.length > 1000 ||
        pictures.length > 9 ||
        (pictures.isNotEmpty && rootId != null) ||
        pictures.any(
          (p) =>
              p.url.scheme != 'https' ||
              p.url.userInfo.isNotEmpty ||
              p.url.hasQuery ||
              !(p.url.host == 'hdslb.com' ||
                  p.url.host.endsWith('.hdslb.com')) ||
              p.width <= 0 ||
              p.height <= 0 ||
              !p.sizeKiB.isFinite ||
              p.sizeKiB <= 0,
        ) ||
        (parentId != null && rootId == null)) {
      throw ArgumentError('Invalid comment content or reply target');
    }
    final data = _map(
      await submitForm('/x/v2/reply/add', 'comment_add', {
        'oid': aid,
        'type': '$commentType',
        'message': message,
        'root': rootId ?? '0',
        'parent': parentId ?? rootId ?? '0',
        if (pictures.isNotEmpty)
          'pictures': jsonEncode(pictures.map((p) => p.toJson()).toList()),
        if (mentions.isNotEmpty)
          'at_name_to_mid': jsonEncode({
            for (final entry in mentions.entries)
              entry.key: int.parse(entry.value),
          }),
        if (syncToDynamic) 'sync_to_dynamic': '1',
      }, context: context),
      'comment_add',
    );
    return _comment(
      _map(data['reply'], 'comment_add'),
      'comment_add',
      submissionMessage: _text(data['success_toast'])?.trim(),
    );
  }

  Future<List<ApiCommentMention>> searchCommentMentions(
    String keyword, {
    ApiRequestContext? context,
  }) async {
    if (keyword.runes.length > 50) {
      throw ArgumentError.value(keyword, 'keyword');
    }
    const endpoint = 'comment_mentions';
    final data = await requestJson(
      _api.replace(
        path: '/x/polymer/web-dynamic/v1/mention/search',
        queryParameters: {
          if (keyword.trim().isNotEmpty) 'keyword': keyword.trim(),
        },
      ),
      endpoint,
      context: context,
    );
    final items = <String, ApiCommentMention>{};
    for (final group in _list(data['groups'] ?? const [], endpoint).take(20)) {
      for (final item in _list(
        _map(group, endpoint)['items'] ?? const [],
        endpoint,
      ).take(100)) {
        final value = _map(item, endpoint);
        final mid = _id(value['uid'], endpoint);
        final name = _text(value['name']);
        if (RegExp(r'^[1-9][0-9]*$').hasMatch(mid) && name != null) {
          items[mid] = ApiCommentMention(mid, name, _uri(value['face']));
        }
        if (items.length >= 100) return List.unmodifiable(items.values);
      }
    }
    return List.unmodifiable(items.values);
  }

  Future<ApiCommentPicture> uploadCommentPicture(
    Uint8List bytes,
    String mimeType, {
    ApiRequestContext? context,
  }) => _uploadDailyPicture(bytes, mimeType, 'comment_picture_upload', context);

  Future<ApiDynamicPicture> uploadDynamicPicture(
    Uint8List bytes,
    String mimeType, {
    bool forPoll = false,
    ApiRequestContext? context,
  }) async {
    final picture = await _uploadDailyPicture(
      bytes,
      mimeType,
      'dynamic_picture_upload',
      context,
      biz: forPoll ? 'vote' : 'new_dyn',
    );
    return ApiDynamicPicture(
      picture.url,
      picture.width,
      picture.height,
      picture.sizeKiB,
    );
  }

  Future<ApiCommentPicture> _uploadDailyPicture(
    Uint8List bytes,
    String mimeType,
    String endpoint,
    ApiRequestContext? context, {
    String biz = 'new_dyn',
  }) async {
    if (bytes.isEmpty ||
        bytes.length > 10 * 1024 * 1024 ||
        !const {'image/jpeg', 'image/png', 'image/gif'}.contains(mimeType)) {
      throw ArgumentError('Invalid comment image');
    }
    final data = _map(
      await _submitForm(
        _api.replace(path: '/x/dynamic/feed/draw/upload_bfs'),
        endpoint,
        {'category': 'daily', 'biz': biz},
        context,
        upload: (bytes: bytes, mimeType: mimeType),
      ),
      endpoint,
    );
    final url = _uri(data['image_url']);
    final width = _int(data['image_width']),
        height = _int(data['image_height']);
    if (url == null ||
        url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        url.hasQuery ||
        url.hasFragment ||
        !(url.host == 'hdslb.com' ||
            url.host.endsWith('.hdslb.com') ||
            url.host.endsWith('.biliimg.com')) ||
        width == null ||
        width <= 0 ||
        height == null ||
        height <= 0 ||
        width > 20000 ||
        height > 20000 ||
        width * height > 40000000) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiCommentPicture(url, width, height, bytes.length / 1024);
  }

  /// Uploads one private-message attachment only after an explicit send action.
  Future<ApiCommentPicture> uploadMessagePicture(
    Uint8List bytes,
    String mimeType, {
    ApiRequestContext? context,
  }) async {
    if (bytes.isEmpty ||
        bytes.length > 10 * 1024 * 1024 ||
        !const {'image/jpeg', 'image/png', 'image/gif'}.contains(mimeType)) {
      throw ArgumentError('Invalid message image');
    }
    const endpoint = 'message_picture_upload';
    final data = _map(
      await _submitForm(
        _api.replace(path: '/x/dynamic/feed/draw/upload_bfs'),
        endpoint,
        {'biz': 'im'},
        context,
        upload: (bytes: bytes, mimeType: mimeType),
      ),
      endpoint,
    );
    final url = _uri(data['image_url']);
    final width = _int(data['image_width']);
    final height = _int(data['image_height']);
    if (url == null ||
        url.scheme != 'https' ||
        url.userInfo.isNotEmpty ||
        url.port != 443 ||
        url.hasQuery ||
        !(url.host.endsWith('.hdslb.com') ||
            url.host.endsWith('.biliimg.com')) ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0 ||
        width > 20000 ||
        height > 20000 ||
        width * height > 40000000) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiCommentPicture(url, width, height, bytes.length / 1024);
  }

  static void _validateCommentType(int type) {
    if (!supportedWebCommentTypes.contains(type)) {
      throw ArgumentError.value(type, 'commentType');
    }
  }

  Future<ApiPage<ApiVideoSummary>> getPopular({
    int page = 1,
    ApiRequestContext? context,
  }) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final data = await _json(
      _api.replace(
        path: '/x/web-interface/popular',
        queryParameters: {'pn': '$page', 'ps': '20'},
      ),
      'popular',
      context,
    );
    final list = _list(data['list'], 'popular');
    final items = list
        .map((entry) => _videoSummary(_map(entry, 'popular'), 'popular'))
        .toList();
    return ApiPage(
      items,
      hasMore: _bool(data['no_more']) != true && items.isNotEmpty,
      nextCursor: items.isEmpty ? null : '${page + 1}',
    );
  }

  Future<List<ApiPopularWeek>> getPopularWeeks({
    ApiRequestContext? context,
  }) async {
    const endpoint = 'popular_weeks';
    final data = await _wbiJson(
      '/x/web-interface/popular/series/list',
      const {'web_location': '333.934'},
      endpoint,
      context,
    );
    final list = _list(data['list'], endpoint);
    if (list.length > 1024) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final seen = <int>{};
    final weeks = <ApiPopularWeek>[];
    for (final item in list) {
      final entry = _map(item, endpoint);
      final number = _requiredInt(entry['number'], endpoint);
      final name = _requiredString(entry['name'], endpoint);
      final subject = _string(entry['subject']) ?? '';
      if (number < 1 ||
          number > 1000000 ||
          name.length > 256 ||
          subject.length > 1024) {
        throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      if (seen.add(number)) {
        weeks.add(ApiPopularWeek(number: number, name: name, subject: subject));
      }
    }
    return List.unmodifiable(weeks);
  }

  Future<ApiPage<ApiVideoSummary>> getPopularWeek({
    required int number,
    ApiRequestContext? context,
  }) async {
    if (number < 1 || number > 1000000) {
      throw ArgumentError.value(number, 'number');
    }
    return _popularSelection(
      '/x/web-interface/popular/series/one',
      {'number': '$number'},
      'popular_week',
      context,
    );
  }

  Future<ApiPage<ApiVideoSummary>> getPreciousVideos({
    ApiRequestContext? context,
  }) => _popularSelection(
    '/x/web-interface/popular/precious',
    const {'page_size': '100', 'page': '1'},
    'popular_precious',
    context,
  );

  Future<ApiPage<ApiVideoSummary>> _popularSelection(
    String path,
    Map<String, String> parameters,
    String endpoint,
    ApiRequestContext? context,
  ) async {
    final data = await _wbiJson(
      path,
      {...parameters, 'web_location': '333.934'},
      endpoint,
      context,
    );
    final list = _list(data['list'], endpoint);
    if (list.length > 500) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiPage(
      list
          .map((item) => _videoSummary(_map(item, endpoint), endpoint))
          .toList(growable: false),
      // The official weekly/precious views each display one complete selection.
      hasMore: false,
    );
  }

  Future<ApiPage<ApiVideoSummary>> getRecommended({
    int page = 1,
    ApiRequestContext? context,
  }) async {
    if (page < 1) throw ArgumentError.value(page, 'page');
    final data = await _wbiJson(
      '/x/web-interface/index/top/feed/rcmd',
      {
        'ps': '20',
        'fresh_idx': '$page',
        'fresh_idx_1h': '$page',
        'fresh_type': '4',
        'feed_version': 'V8',
        'y_num': '5',
      },
      'recommended',
      context,
    );
    return _recommendedPage(data, page + 1);
  }

  Uri get _videoCoverCardsUri => _api.replace(path: '/x/article/cards');

  Duration get videoCover43Cooldown => _riskControl.remaining(
    _videoCoverCardsUri,
    _sessionProvider?.sessionEpoch,
    _clock(),
  );

  Future<Map<String, Uri>> getVideoCover43Urls(
    Iterable<String> bvids, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'video_covers_43';
    const maxBytes = 512 * 1024;
    final requested = bvids.toSet();
    if (requested.isEmpty) return const {};
    if (requested.length > 30 ||
        requested.any((id) => !RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(id))) {
      throw ArgumentError('Expected up to 30 valid BV IDs');
    }
    final limit = _clock().add(const Duration(seconds: 2));
    final deadline = context?.deadline;
    final response = await _request(
      _videoCoverCardsUri.replace(
        queryParameters: {'ids': requested.join(',')},
      ),
      endpoint,
      ApiRequestContext(
        cancellation: context?.cancellation,
        sessionEpoch: context?.sessionEpoch,
        deadline: deadline != null && deadline.isBefore(limit)
            ? deadline
            : limit,
      ),
      maxAttempts: 1,
      maxBytes: maxBytes,
      includeWebIdentity: false,
    );
    if (response.body.length > maxBytes) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final value = _decodeJson(response, endpoint);
    if (value == null) return const {};
    final covers = <String, Uri>{};
    for (final entry in _map(value, endpoint).values) {
      final card = _optionalMap(entry);
      final id = _string(card?['bvid']);
      if (id == null || !requested.contains(id)) continue;
      final cover = _cover43Uri(card?['cover43']);
      if (cover != null) covers[id] = cover;
    }
    return Map.unmodifiable(covers);
  }

  /// Uses the desktop client's Web profile; [freshIndex] starts at zero.
  /// Later first-page requests refresh, while [loadMore] selects pagination.
  Future<ApiPage<ApiVideoSummary>> getDesktopRecommended({
    required int freshIndex,
    bool loadMore = false,
    ApiRequestContext? context,
  }) async {
    if (freshIndex < 0) throw ArgumentError.value(freshIndex, 'freshIndex');
    final data = await _wbiJson(
      '/x/web-interface/wbi/index/top/feed/rcmd',
      {
        'plat': '1',
        'feed_version': 'V1',
        'ps': '30',
        'fresh_idx': '$freshIndex',
        'fresh_type': freshIndex == 0 ? '0' : (loadMore ? '4' : '3'),
        'x_num': '3',
        'y_num': '4',
      },
      'recommended',
      context,
    );
    return _recommendedPage(data, freshIndex + 1);
  }

  Future<ApiPage<ApiVideoSummary>> getDesktopFeatured({
    required int batch,
    bool refresh = false,
    ApiRequestContext? context,
  }) async {
    if (batch < 1) throw ArgumentError.value(batch, 'batch');
    final data = await _wbiJson(
      '/x/web-interface/wbi/index/top/feed/rcmd',
      {
        'plat': '1',
        'ps': '10',
        'feed_version': 'CLIENT_SELECTED',
        'fresh_idx': '$batch',
        'fresh_type': batch > 1
            ? '4'
            : refresh
            ? '3'
            : '0',
        'web_location': 'bilibili-electron',
      },
      'desktop_featured',
      context,
    );
    return _featuredPage(data, mobile: false);
  }

  Future<ApiPage<ApiVideoSummary>> getStoryFeatured({
    required int batch,
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    String? accessToken,
    String? appAccountMid,
    String? aid,
    String? bvid,
    String? cid,
    String? trackId,
    int from = 6,
    String fromSpmid = '',
    String spmid = 'main.ugc-video-detail-vertical.0.0',
    int requestFrom = 0,
    String goto = '',
    String storyParam = '',
    ApiRequestContext? context,
  }) async {
    if (batch < 1) throw ArgumentError.value(batch, 'batch');
    final active = boundedReadContext(context);
    final device = await appDeviceInfo(context: active);
    final data = await requestAppJson(
      '/x/v2/feed/index/story',
      {
        'display_id': '$batch',
        'pull': batch == 1 ? '1' : '0',
        'request_from': '$requestFrom',
        // The current feed never requests a refresh pinned to the playing card.
        'contain': 'false',
        'story_param': storyParam,
        'goto': batch == 1 ? goto : '',
        if (batch == 1) ...{
          'from': '$from',
          'from_spmid': fromSpmid,
          'spmid': spmid,
        },
        'build': profile.build,
        'mobi_app': profile.mobiApp,
        'platform': 'android',
        'network': device.network,
        'statistics': profile.statistics,
        'aid': ?aid,
        'bvid': ?bvid,
        'cid': ?cid,
        'trackid': ?trackId,
      },
      endpoint: 'story_featured',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: appAccountMid,
      deviceInfo: device,
      context: active,
    );
    return _featuredPage(data, mobile: true);
  }

  ApiPage<ApiVideoSummary> _featuredPage(
    Map<String, Object?> data, {
    required bool mobile,
  }) {
    final endpoint = mobile ? 'story_featured' : 'desktop_featured';
    final raw = _list(data[mobile ? 'items' : 'item'], endpoint);
    if (raw.length > 100) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final items = <ApiVideoSummary>[];
    for (final entry in raw.whereType<Map<String, Object?>>()) {
      final kind = mobile ? entry['card_goto'] ?? entry['goto'] : entry['goto'];
      if (!(kind == 'av' || mobile && kind == 'vertical_av') ||
          entry['ad_info'] != null ||
          entry['is_ad'] == true ||
          entry['is_ad'] == 1) {
        continue;
      }
      final args =
          _optionalMap(entry['player_args']) ?? const <String, Object?>{};
      final aid = _userMid(
        mobile ? args['aid'] ?? entry['param'] : entry['id'],
      );
      final id =
          _string(entry['bvid']) ??
          (aid == null ? null : VideoIdentifiers.bvidFromAid(aid));
      final cid = _userMid(mobile ? args['cid'] : entry['cid']);
      if (id == null ||
          !RegExp(r'^BV[0-9a-zA-Z]{10}$').hasMatch(id) ||
          (!mobile && cid == null) ||
          (_string(entry['title']) ?? '').trim().isEmpty) {
        continue;
      }
      items.add(
        _videoSummary({
          ...entry,
          'bvid': id,
          'aid': aid,
          'cid': cid,
          if (mobile) 'pic': entry['cover'],
        }, endpoint),
      );
    }
    return ApiPage(List.unmodifiable(items), hasMore: raw.isNotEmpty);
  }

  ApiPage<ApiVideoSummary> _recommendedPage(
    Map<String, Object?> data,
    int nextIndex,
  ) {
    // Feed cards can also advertise non-video destinations.
    final items = _list(data['item'], 'recommended')
        .map((entry) => _map(entry, 'recommended'))
        .where((entry) => entry['goto'] == null || entry['goto'] == 'av')
        .map((entry) => _videoSummary(entry, 'recommended'))
        .toList();
    return ApiPage(
      items,
      hasMore: items.isNotEmpty,
      nextCursor: items.isEmpty ? null : '$nextIndex',
    );
  }

  Future<List<({String id, String name})>> getVideoRegions({
    ApiRequestContext? context,
  }) async {
    const endpoint = 'video_regions';
    final data = await _json(WebChannelDirectory.uri, endpoint, context);
    return WebChannelDirectory.decode(
      data,
      orderKey: 'channel_list.sort',
      endpoint: endpoint,
    );
  }

  Future<ApiPage<ApiVideoSummary>> getRegionalVideos({
    required String categoryId,
    int page = 1,
    ApiRequestContext? context,
  }) async {
    if ((int.tryParse(categoryId) ?? 0) < 1 || page < 1) {
      throw ArgumentError('Invalid region input');
    }
    const endpoint = 'regional_videos';
    final Map<String, Object?> data;
    try {
      data = await _wbiJson(
        '/x/web-interface/region/feed/rcmd',
        {
          'from_region': categoryId,
          'display_id': '$page',
          'request_cnt': '15',
          'device': 'web',
          'plat': '30',
        },
        endpoint,
        context,
      );
    } on ApiFailure catch (failure) {
      if (failure.businessCode != 62013) rethrow;
      return const ApiPage([], hasMore: false);
    }
    final items = [
      for (final entry in _list(data['archives'], endpoint))
        _videoSummary(_map(entry, endpoint), endpoint),
    ];
    final hasMore = items.isNotEmpty;
    return ApiPage(
      items,
      hasMore: hasMore,
      nextCursor: hasMore ? '${page + 1}' : null,
    );
  }

  Future<ApiPage<ApiVideoSummary>> getRanking({
    String categoryId = '0',
    ApiRequestContext? context,
  }) async {
    if ((int.tryParse(categoryId) ?? -1) < 0) {
      throw ArgumentError.value(categoryId, 'categoryId');
    }
    final data = await _wbiJson(
      '/x/web-interface/ranking/v2',
      {'rid': categoryId, 'type': 'all'},
      'ranking',
      context,
    );
    final items = _list(
      data['list'],
      'ranking',
    ).map((entry) => _videoSummary(_map(entry, 'ranking'), 'ranking')).toList();
    return ApiPage(items, hasMore: false);
  }

  Future<ApiPage<ApiVideoSummary>> searchVideos(
    String query, {
    int page = 1,
    ApiRequestContext? context,
  }) async {
    if (query.trim().isEmpty || page < 1) {
      throw ArgumentError('Invalid search input');
    }
    final data = await _wbiJson(
      '/x/web-interface/wbi/search/type',
      {
        'search_type': 'video',
        'keyword': query.trim(),
        'page': '$page',
        'page_size': '20',
      },
      'search',
      context,
    );
    final list = data['result'] == null
        ? const <Object?>[]
        : _list(data['result'], 'search');
    // Search can include inline live cards with an empty bvid even for video.
    final items = list
        .map((entry) => _map(entry, 'search'))
        .where((entry) => _string(entry['bvid'])?.isNotEmpty == true)
        .map((entry) => _videoSummary(entry, 'search'))
        .toList();
    final pages = _int(data['numPages']);
    return ApiPage(
      items,
      hasMore: pages == null ? items.length >= 20 : page < pages,
      nextCursor: items.isEmpty ? null : '${page + 1}',
    );
  }

  /// Resolve legacy AV links without changing the BV identity used by players.
  Future<String> getVideoBvidByAid(
    String aid, {
    ApiRequestContext? context,
  }) async {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(aid)) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'video_link');
    }
    final data = await _json(
      _api.replace(
        path: '/x/web-interface/view',
        queryParameters: {'aid': aid},
      ),
      'video_link',
      context,
    );
    final bvid = _requiredString(data['bvid'], 'video_link');
    if (!RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid)) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'video_link');
    }
    return bvid;
  }

  Future<ApiVideoDetail> getVideoDetail(
    String bvid, {
    ApiRequestContext? context,
  }) async {
    _validateBvid(bvid);
    final data = await _json(
      _api.replace(
        path: '/x/web-interface/view',
        queryParameters: {'bvid': bvid},
      ),
      'video_detail',
      context,
    );
    final pages = _list(data['pages'], 'video_detail').map((value) {
      final page = _map(value, 'video_detail');
      return ApiVideoPage(
        cid: _id(page['cid'], 'video_detail'),
        page: _requiredInt(page['page'], 'video_detail'),
        title: _string(page['part']) ?? '',
        duration: Duration(seconds: _int(page['duration']) ?? 0),
      );
    }).toList();
    if (pages.isEmpty) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'video_detail');
    }
    final stats = _optionalMap(data['stat']);
    return ApiVideoDetail(
      access: parseVideoAccess(data),
      isInteractive: _int(_optionalMap(data['rights'])?['is_stein_gate']) == 1,
      aid: _id(data['aid'], 'video_detail'),
      bvid: _requiredString(data['bvid'], 'video_detail'),
      title: _requiredString(data['title'], 'video_detail'),
      description: _string(data['desc']) ?? '',
      coverUrl: _uri(data['pic']),
      ownerName: _string(_optionalMap(data['owner'])?['name']) ?? '',
      ownerAvatarUrl: _uri(_optionalMap(data['owner'])?['face']),
      ownerMid: _optionalMap(data['owner'])?['mid'] == null
          ? null
          : _id(_optionalMap(data['owner'])?['mid'], 'video_detail'),
      likeCount: _count(stats?['like']),
      coinCount: _count(stats?['coin']),
      coinLimit: switch (_int(data['copyright'])) {
        null || 1 || 3 => 2,
        _ => 1,
      },
      favoriteCount: _count(stats?['favorite']),
      shareCount: _count(stats?['share']),
      replyCount: _count(stats?['reply']),
      collection: _collection(data['ugc_season']),
      staff: _videoStaff(data['staff']),
      pages: List.unmodifiable(pages),
      playCount: _count(stats?['view']),
      danmakuCount: _count(stats?['danmaku']),
      publishedAt: _publishedAt(data['pubdate']),
    );
  }

  Future<String> getInteractiveVideoGraphVersion(
    String bvid,
    String cid, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'interactive_video_graph';
    _validateBvid(bvid);
    final data = await _wbiJson(
      '/x/player/wbi/v2',
      {'bvid': bvid, 'cid': _positiveId(cid, endpoint)},
      endpoint,
      context,
    );
    return _positiveId(
      _optionalMap(data['interaction'])?['graph_version'],
      endpoint,
    );
  }

  Future<List<ApiInteractiveVideoChoice>> getInteractiveVideoChoices(
    String bvid,
    String graphVersion, {
    String? edgeId,
    ApiRequestContext? context,
  }) async {
    const endpoint = 'interactive_video_edge';
    _validateBvid(bvid);
    final data = await _json(
      _api.replace(
        path: '/x/stein/edgeinfo_v2',
        queryParameters: {
          'bvid': bvid,
          'graph_version': _positiveId(graphVersion, endpoint),
          if (edgeId != null) 'edge_id': _positiveId(edgeId, endpoint),
        },
      ),
      endpoint,
      context,
    );
    if (_int(data['is_leaf']) == 1) return const [];
    final edges = data['edges'];
    if (edges == null) return const [];
    final questionList = _map(edges, endpoint)['questions'];
    if (questionList == null) return const [];
    final question = _list(questionList, endpoint).firstOrNull;
    if (question == null) return const [];
    final choices = _list(_map(question, endpoint)['choices'], endpoint);
    if (choices.length > 64) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return List.unmodifiable(
      choices.map((value) {
        final choice = _map(value, endpoint);
        final label = _string(choice['option'])?.trim();
        if (label == null || label.isEmpty || label.length > 512) {
          throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
        }
        return ApiInteractiveVideoChoice(
          edgeId: _positiveId(choice['id'], endpoint),
          cid: _positiveId(choice['cid'], endpoint),
          label: label,
        );
      }),
    );
  }

  static String _positiveId(Object? value, String endpoint) {
    final id = _id(value, endpoint);
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(id)) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return id;
  }

  static String? _recommendationReason(Object? value) {
    final content = (_string(_optionalMap(value)?['content']) ?? _string(value))
        ?.trim();
    return content == null || content.isEmpty ? null : content;
  }

  static List<ApiVideoStaffMember> _videoStaff(Object? value) {
    if (value == null) return const [];
    return List.unmodifiable(
      _list(value, 'video_detail').take(100).map((value) {
        final member = _map(value, 'video_detail');
        return ApiVideoStaffMember(
          mid: _userMid(member['mid']),
          name: _string(member['name']) ?? '',
          title: _string(member['title']) ?? '',
          avatarUrl: _uri(member['face']),
          highlightedRole: _int(member['label_style']) == 1,
          nicknameColor: _string(
            _optionalMap(member['vip'])?['nickname_color'],
          ),
        );
      }),
    );
  }

  ApiVideoCollection? _collection(Object? value) {
    if (value == null) return null;
    const endpoint = 'video_detail';
    final season = _map(value, endpoint);
    final entries = <ApiVideoCollectionEntry>[];
    final seen = <String>{};
    // View returns the complete collection, including videos beyond the 500th.
    // Keep its order and identities; the HTTP response has a byte limit.
    for (final section in _list(season['sections'] ?? const [], endpoint)) {
      for (final value in _list(
        _map(section, endpoint)['episodes'] ?? const [],
        endpoint,
      )) {
        final episode = _map(value, endpoint);
        final arc = _optionalMap(episode['arc']);
        final bvid = _requiredString(episode['bvid'] ?? arc?['bvid'], endpoint);
        if (!seen.add(bvid)) continue;
        final pages = <ApiVideoPage>[];
        for (final value in _list(
          episode['pages'] ?? arc?['pages'] ?? const [],
          endpoint,
        )) {
          final page = _map(value, endpoint);
          pages.add(
            ApiVideoPage(
              cid: _id(page['cid'], endpoint),
              page: _requiredInt(page['page'], endpoint),
              title: _string(page['part']) ?? '',
              duration: Duration(seconds: _int(page['duration']) ?? 0),
            ),
          );
        }
        entries.add(
          ApiVideoCollectionEntry(
            bvid: bvid,
            title: _requiredString(episode['title'] ?? arc?['title'], endpoint),
            aid: _userMid(episode['aid'] ?? arc?['aid']),
            coverUrl: _uri(arc?['pic']),
            ownerName: _string(
              _optionalMap(arc?['author'] ?? arc?['owner'])?['name'],
            ),
            description: _string(arc?['desc']),
            pages: List.unmodifiable(pages),
            duration: switch (_int(arc?['duration'] ?? episode['duration'])) {
              final int seconds when seconds >= 0 => Duration(seconds: seconds),
              _ => null,
            },
          ),
        );
      }
    }
    return ApiVideoCollection(
      id: _id(season['id'], endpoint),
      title: _requiredString(season['title'], endpoint),
      entries: List.unmodifiable(entries),
      playCount: _count(_optionalMap(season['stat'])?['view']),
    );
  }

  Future<ApiPlayInfo> getPlayInfo(
    String bvid,
    String cid, {
    int qn = 80,
    String language = '',
    int productionType = 0,
    ApiRequestContext? context,
  }) => _getPlayInfo(
    bvid,
    cid,
    qn: qn,
    language: language,
    productionType: productionType,
    context: context,
  );

  /// Homepage inline playback uses the same endpoint with a browser profile.
  /// Missing audio is allowed here because the caller explicitly requests video.
  Future<ApiPlayInfo> getVideoPreviewInfo(
    String bvid,
    String cid, {
    ApiRequestContext? context,
  }) => _getPlayInfo(bvid, cid, qn: 32, preview: true, context: context);

  Future<ApiPlayInfo> _getPlayInfo(
    String bvid,
    String cid, {
    required int qn,
    bool preview = false,
    String language = '',
    int productionType = 0,
    ApiRequestContext? context,
  }) async {
    final active = boundedReadContext(context);
    final attempts = _ReadAttemptBudget();
    // Reuse entitlement within this operation. Complete media with audio
    // needs no extra detail request.
    late final access = getVideoDetail(
      bvid,
      context: active,
    ).then((detail) => detail.access);
    while (true) {
      try {
        return await _getPlayInfoAttempt(
          bvid,
          cid,
          qn: qn,
          preview: preview,
          language: language,
          productionType: productionType,
          context: active,
          attempts: attempts,
          readAccess: () => access,
        );
      } on ApiFailure catch (failure) {
        if (failure.endpointId != 'playurl' ||
            failure.category != ApiFailureCategory.unavailable ||
            attempts.isExhausted) {
          rethrow;
        }
        await _retryDelay(
          attempts.used - 1,
          active.deadline!,
          active.cancellation,
        );
      }
    }
  }

  Future<ApiPlayInfo> _getPlayInfoAttempt(
    String bvid,
    String cid, {
    required int qn,
    required bool preview,
    required String language,
    required int productionType,
    required ApiRequestContext context,
    required _ReadAttemptBudget attempts,
    required Future<ApiVideoAccess> Function() readAccess,
  }) async {
    _validateBvid(bvid);
    if (int.tryParse(cid) == null ||
        qn < 1 ||
        !const [0, 1, 2].contains(productionType) ||
        (productionType == 0) != language.isEmpty ||
        language.length > 32 ||
        (language.isNotEmpty &&
            !RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(language))) {
      throw ArgumentError('Invalid play target');
    }
    late final Map<String, Object?> data;
    try {
      data = await _wbiJson(
        '/x/player/wbi/playurl',
        {
          'bvid': bvid,
          'cid': cid,
          'qn': '$qn',
          'fnver': '0',
          'fnval': preview ? '2000' : '4048',
          'fourk': '1',
          if (!preview) ...{
            ..._playurlWebContext(),
            'voice_balance': '1',
            'cur_language': language,
            'cur_production_type': '$productionType',
            'client_attr': '1',
          },
          if (preview) ...{'from_client': 'BROWSER', 'need_fragment': 'false'},
        },
        'playurl',
        context,
        attemptBudget: attempts,
      );
    } on ApiFailure catch (failure) {
      if (failure.category != ApiFailureCategory.permission &&
          failure.category != ApiFailureCategory.unavailable) {
        rethrow;
      }
      throw await _videoPlaybackFailure(readAccess, originalFailure: failure);
    }
    final trial =
        !preview && (data['is_preview'] == true || data['is_preview'] == 1);
    final segments = data['durl'];
    if (!preview &&
        data['dash'] == null &&
        segments is List &&
        segments.length == 1) {
      final descriptions = data['accept_description'];
      if (trial || descriptions is List && descriptions.contains('试看')) {
        throw await _videoPlaybackFailure(readAccess, trial: true);
      }
      return _progressivePlayInfo(data, _map(segments.single, 'playurl'), cid);
    }
    final dash = _optionalMap(data['dash']);
    if (dash == null || dash['video'] == null) {
      throw await _videoPlaybackFailure(readAccess, trial: trial);
    }
    final videos = _list(
      dash['video'],
      'playurl',
    ).map((v) => _track(_map(v, 'playurl'))).toList();
    final audios = preview
        ? const <ApiMediaTrack>[]
        : dashAudioEntries(dash, 'playurl').map(_track).toList();
    // Silent uploads explicitly declare every audio variant absent. Missing
    // fields or empty arrays alone can also be an incomplete response.
    final dolby = _optionalMap(dash['dolby']);
    final silent =
        !preview &&
        audios.isEmpty &&
        dash.containsKey('audio') &&
        dash['audio'] == null &&
        dash.containsKey('flac') &&
        dash['flac'] == null &&
        _int(dolby?['type']) == 0 &&
        dolby?.containsKey('audio') == true &&
        dolby?['audio'] == null;
    if (videos.isEmpty || !preview && audios.isEmpty && !silent) {
      throw await _videoPlaybackFailure(readAccess, trial: trial);
    }
    // A trial must never be treated as the complete video by downloads,
    // progress reporting or automatic queue advancement.
    if (trial) {
      throw await _videoPlaybackFailure(readAccess, trial: true);
    }
    if (silent) {
      // Explicit silence must not turn restricted content into full playback.
      final failure = await _videoPlaybackFailure(readAccess);
      if (failure.category == ApiFailureCategory.permission) throw failure;
    }
    final dashSeconds = _num(dash['duration']);
    final durationMs = dashSeconds == null
        ? _int(data['timelength']) ?? 0
        : (dashSeconds * 1000).round();
    return ApiPlayInfo(
      cloudPosition: preview || trial ? null : playerProgress(data, cid),
      duration: Duration(milliseconds: durationMs),
      dashVideo: List.unmodifiable(videos),
      isDrm: data['is_drm'] == true || _int(data['is_drm']) == 1,
      loudness: ApiAudioLoudness.parse(data['volume']),
      dashAudio: List.unmodifiable(audios),
      isIntentionallySilent: silent,
      acceptQuality: List.unmodifiable(
        (_list(
          data['accept_quality'],
          'playurl',
        )).map((v) => _int(v)).whereType<int>(),
      ),
      voices: _playbackVoices(data['language']),
      currentLanguage: _string(data['cur_language']) ?? '',
      productionType: _int(data['cur_production_type']) ?? 0,
      isPreview: data['is_preview'] == true || data['is_preview'] == 1,
    );
  }

  static ApiPlayInfo _progressivePlayInfo(
    Map<String, Object?> data,
    Map<String, Object?> segment,
    String cid,
  ) {
    Uri? mediaUrl(Object? value) {
      final url = _uri(value);
      return url != null && url.host.isNotEmpty && url.userInfo.isEmpty
          ? url
          : null;
    }

    final url = mediaUrl(segment['url']);
    final quality = _int(data['quality']);
    final durationMs = _int(data['timelength']) ?? _int(segment['length']) ?? 0;
    if (url == null || quality == null || quality <= 0 || durationMs <= 0) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'playurl');
    }
    final backups = segment['backup_url'];
    final format = _string(data['format']) ?? '';
    return ApiPlayInfo(
      cloudPosition: playerProgress(data, cid),
      duration: Duration(milliseconds: durationMs),
      dashVideo: const [],
      dashAudio: const [],
      acceptQuality: List.unmodifiable([quality]),
      isDrm: data['is_drm'] == true || _int(data['is_drm']) == 1,
      progressive: ApiMediaTrack(
        id: quality,
        url: url,
        backupUrls: List.unmodifiable(
          backups is List
              ? backups.map(mediaUrl).whereType<Uri>()
              : const <Uri>[],
        ),
        bandwidth: 0,
        mimeType: format.startsWith('mp4')
            ? 'video/mp4'
            : format.startsWith('flv')
            ? 'video/x-flv'
            : '',
        codecs: switch (_int(data['video_codecid'])) {
          7 => 'avc1',
          12 => 'hev1',
          13 => 'av01',
          _ => '',
        },
      ),
    );
  }

  static Map<String, String> _playurlWebContext() {
    final random = Random.secure();
    String placeholder(int bytes) => base64Encode(
      List<int>.generate(bytes, (_) => random.nextInt(256)),
    ).replaceAll('=', '');
    // Web player context uses fresh noise, never real device fingerprints.
    return {
      'gaia_source': 'pre-load',
      'isGaiaAvoided': 'true',
      'web_location': '1315873',
      'dm_img_list': '[]',
      'dm_img_str': placeholder(24),
      'dm_cover_img_str': placeholder(48),
      'dm_img_inter': '{"ds":[],"wh":[0,0,0],"of":[0,0,0]}',
    };
  }

  Future<ApiFailure> _videoPlaybackFailure(
    Future<ApiVideoAccess> Function() readAccess, {
    bool trial = false,
    ApiFailure? originalFailure,
  }) async {
    // The detail response distinguishes restricted content from an unavailable
    // stream and confirms entitlement for explicitly silent DASH media.
    final access = await readAccess();
    if (trial ||
        access.kind != ApiVideoAccessKind.normal && access.canWatch != true) {
      return ApiFailure(
        ApiFailureCategory.permission,
        'playurl',
        businessCode: originalFailure?.businessCode,
        httpStatus: originalFailure?.httpStatus,
        videoAccessKind: access.kind == ApiVideoAccessKind.normal
            ? ApiVideoAccessKind.paid
            : access.kind,
      );
    }
    return originalFailure ??
        const ApiFailure(ApiFailureCategory.unavailable, 'playurl');
  }

  Future<List<ApiSubtitleTrack>> getSubtitleTracks(
    String aid,
    String cid, {
    ApiRequestContext? context,
  }) async {
    if (int.tryParse(aid) == null || int.tryParse(cid) == null) {
      throw ArgumentError('Invalid video identifiers');
    }
    final data = await _wbiJson(
      '/x/player/wbi/v2',
      {'aid': aid, 'cid': cid},
      'subtitle_index',
      context,
    );
    final subtitle = _optionalMap(data['subtitle']);
    if (subtitle == null) return const [];
    final entries = subtitle['subtitles'];
    if (entries == null) return const [];
    return List.unmodifiable(
      _list(entries, 'subtitle_index').map((v) {
        final entry = _map(v, 'subtitle_index');
        final url = _uri(entry['subtitle_url']);
        if (url == null) {
          throw const ApiFailure(ApiFailureCategory.protocol, 'subtitle_index');
        }
        return ApiSubtitleTrack(
          languageCode: _string(entry['lan']) ?? '',
          label: _string(entry['lan_doc']) ?? '',
          url: url,
          id: _string(entry['id_str']) ?? _int(entry['id'])?.toString() ?? '',
          type: _int(entry['type']),
          aiType: _int(entry['ai_type']),
          aiStatus: _int(entry['ai_status']),
        );
      }),
    );
  }

  Future<List<ApiSubtitleCue>> getSubtitleCues(
    Uri url, {
    ApiRequestContext? context,
  }) async {
    if (url.scheme != 'https' ||
        !(url.host == 'hdslb.com' ||
            url.host.endsWith('.hdslb.com') ||
            url.host == 'bilibili.com' ||
            url.host.endsWith('.bilibili.com'))) {
      throw ArgumentError.value(url, 'url');
    }
    final data = await _json(url, 'subtitle_body', context);
    return List.unmodifiable(
      _list(data['body'], 'subtitle_body')
          .map((v) {
            final cue = _map(v, 'subtitle_body');
            final from = _num(cue['from']);
            final to = _num(cue['to']);
            if (from == null ||
                to == null ||
                !from.isFinite ||
                !to.isFinite ||
                from < 0 ||
                to < from ||
                cue['content'] is! String) {
              throw const ApiFailure(
                ApiFailureCategory.protocol,
                'subtitle_body',
              );
            }
            return ApiSubtitleCue(
              start: Duration(milliseconds: (from * 1000).round()),
              end: Duration(milliseconds: (to * 1000).round()),
              text: cue['content'] as String,
            );
          })
          .where((cue) => cue.text.trim().isNotEmpty),
    );
  }

  static List<ApiPlaybackVoice> _playbackVoices(Object? value) {
    final language = _optionalMap(value);
    if (language == null || language['support'] != true) return const [];
    final items = language['items'];
    if (items is! List<Object?>) return const [];
    final voices = <ApiPlaybackVoice>[];
    final keys = <String>{};
    for (final value in items.take(32)) {
      final item = _optionalMap(value);
      if (item == null) continue;
      final code = _string(item['lang']);
      final type = _int(item['production_type']);
      if (code == null ||
          code.isEmpty ||
          type == null ||
          !const [1, 2].contains(type) ||
          !keys.add('$type:$code')) {
        continue;
      }
      voices.add(
        ApiPlaybackVoice(
          languageCode: code,
          label: _string(item['title']) ?? code,
          productionType: type,
          subtitleLanguage: _string(item['subtitle_lang']) ?? '',
          videoDetext: item['video_detext'] == true,
          videoMouthShapeChange: item['video_mouth_shape_change'] == true,
        ),
      );
    }
    return List.unmodifiable(voices);
  }

  Future<List<ApiDanmakuItem>> getDanmakuSegment(
    String cid,
    int segmentIndex, {
    ApiRequestContext? context,
  }) =>
      mapDanmakuSegment(cid, segmentIndex, _keepDanmakuItems, context: context);

  /// Maps a decoded segment within the existing bounded decode job. Pass a
  /// pure top-level or static function and return an isolate-sendable result.
  Future<T> mapDanmakuSegment<T>(
    String cid,
    int segmentIndex,
    T Function(List<ApiDanmakuItem>) transform, {
    ApiRequestContext? context,
  }) async {
    if (int.tryParse(cid) == null || segmentIndex < 1) {
      throw ArgumentError('Invalid segment');
    }
    final epoch = _sessionProvider?.sessionEpoch;
    final deadline = context?.deadline ?? _clock().add(timeout);
    final activeContext = ApiRequestContext(
      cancellation: context?.cancellation,
      deadline: deadline,
      sessionEpoch: context?.sessionEpoch,
    );
    _checkDecodeContext(activeContext, epoch, deadline);
    final response = await _request(
      _api.replace(
        path: '/x/v2/dm/web/seg.so',
        queryParameters: {
          'type': '1',
          'oid': cid,
          'segment_index': '$segmentIndex',
        },
      ),
      'danmaku_segment',
      activeContext,
      maxBytes: _maxDanmakuSegmentBytes,
    );
    _checkDecodeContext(activeContext, epoch, deadline);
    if (response.body.length > _maxDanmakuSegmentBytes) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'danmaku_segment');
    }
    if (response.body.length <= 32 * 1024) {
      final items = transform(decodeDanmakuSegment(response.body));
      _checkDecodeContext(activeContext, epoch, deadline);
      return items;
    }
    await _decodeGate.enter(activeContext.cancellation, deadline, _clock);
    try {
      _checkDecodeContext(activeContext, epoch, deadline);
      final decoder = _danmakuDecoder;
      final T items;
      if (decoder == null) {
        items = await _decodeInIsolate(response.body, transform);
      } else {
        final decoded = await decoder(response.body);
        _checkDecodeContext(activeContext, epoch, deadline);
        items = transform(decoded);
      }
      _checkDecodeContext(activeContext, epoch, deadline);
      return items;
    } finally {
      _decodeGate.leave();
    }
  }

  void _checkDecodeContext(
    ApiRequestContext context,
    int? epoch,
    DateTime deadline, {
    String endpoint = 'danmaku_segment',
  }) {
    if (context.cancellation?.isCancelled == true ||
        (epoch != null && _sessionProvider?.sessionEpoch != epoch) ||
        (context.sessionEpoch != null && context.sessionEpoch != epoch)) {
      throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    if (!deadline.isAfter(_clock())) {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
  }

  Future<ApiQrCode> generateQr({ApiRequestContext? context}) async {
    final data = await _json(
      _passport.replace(path: '/x/passport-login/web/qrcode/generate'),
      'qr_generate',
      context,
    );
    final url = _uri(data['url']);
    final key = _string(data['qrcode_key']);
    if (url == null || key == null || key.isEmpty) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'qr_generate');
    }
    return ApiQrCode(url: url, key: key);
  }

  Future<ApiQrPollResult> pollQr(
    String qrcodeKey, {
    ApiRequestContext? context,
  }) async {
    if (qrcodeKey.isEmpty) throw ArgumentError.value(qrcodeKey, 'qrcodeKey');
    final data = await _json(
      _passport.replace(
        path: '/x/passport-login/web/qrcode/poll',
        queryParameters: {'qrcode_key': qrcodeKey},
      ),
      'qr_poll',
      context,
    );
    return switch (_int(data['code'])) {
      0 => const ApiQrPollResult(ApiQrStatus.confirmed),
      86101 => const ApiQrPollResult(ApiQrStatus.waitingScan),
      86090 => const ApiQrPollResult(ApiQrStatus.waitingConfirm),
      86038 => const ApiQrPollResult(ApiQrStatus.expired),
      final code => throw ApiFailure(
        ApiFailureCategory.protocol,
        'qr_poll',
        businessCode: code,
      ),
    };
  }

  Future<ApiNavInfo> getNav({ApiRequestContext? context}) async {
    final data = await _json(
      _api.replace(path: '/x/web-interface/nav'),
      'nav',
      context,
    );
    return ApiNavInfo(
      isLogin: _bool(data['isLogin']) ?? false,
      isVip:
          _int(data['vipStatus'] ?? _optionalMap(data['vip'])?['status']) == 1,
      mid: data['mid'] == null ? null : _id(data['mid'], 'nav'),
      name: _string(data['uname']),
      avatarUrl: _uri(data['face']),
    );
  }

  Future<Map<String, String>> _signed(
    Map<String, String> values,
    ApiRequestContext? context,
  ) async {
    final now = _clock();
    final epoch = _sessionProvider?.sessionEpoch;
    final deadline = context?.deadline ?? now.add(timeout);
    _checkWbiContext(context, epoch, deadline);
    if (_wbi == null ||
        _wbiFetched == null ||
        now.difference(_wbiFetched!) > const Duration(hours: 1)) {
      var flight = _wbiInFlight;
      if (flight == null ||
          flight.epoch != epoch ||
          flight.cancellation.isCancelled) {
        flight?.cancellation.cancel();
        flight = _WbiKeyFlight(epoch);
        _wbiInFlight = flight;
        final active = flight;
        // Public keys are shared, but the first consumer must not own their
        // cancellation/deadline. A session change starts a separate flight.
        active.result =
            _loadWbi(
                  ApiRequestContext(
                    cancellation: active.cancellation,
                    sessionEpoch: epoch,
                    deadline: now.add(timeout),
                  ),
                )
                .then((signer) {
                  if (identical(_wbiInFlight, active) &&
                      !active.cancellation.isCancelled &&
                      _sessionProvider?.sessionEpoch == epoch) {
                    _wbi = signer;
                    _wbiFetched = _clock();
                  }
                  return signer;
                })
                .whenComplete(() {
                  // A late old-session completion cannot clear a newer flight.
                  if (identical(_wbiInFlight, active)) _wbiInFlight = null;
                });
      }
      final pending = flight;
      try {
        final signer = await Future.any<WbiSigner>([
          pending.result,
          pending.cancellation.whenCancelled.then(
            (_) =>
                throw const ApiFailure(ApiFailureCategory.cancelled, 'wbi_key'),
          ),
          if (context?.cancellation case final cancellation?)
            cancellation.whenCancelled.then(
              (_) => throw const ApiFailure(
                ApiFailureCategory.cancelled,
                'wbi_key',
              ),
            ),
        ]).timeout(deadline.difference(_clock()));
        _checkWbiContext(context, epoch, deadline);
        return signer.sign(values, _clock());
      } on TimeoutException {
        throw const ApiFailure(ApiFailureCategory.timeout, 'wbi_key');
      }
    }
    return _wbi!.sign(values, now);
  }

  void _checkWbiContext(
    ApiRequestContext? context,
    int? epoch,
    DateTime deadline,
  ) {
    if (context?.cancellation?.isCancelled == true ||
        _sessionProvider?.sessionEpoch != epoch ||
        context?.sessionEpoch != null && context?.sessionEpoch != epoch) {
      throw const ApiFailure(ApiFailureCategory.cancelled, 'wbi_key');
    }
    if (!deadline.isAfter(_clock())) {
      throw const ApiFailure(ApiFailureCategory.timeout, 'wbi_key');
    }
  }

  Future<WbiSigner> _loadWbi(ApiRequestContext? context) async {
    final nav = await _json(
      _api.replace(path: '/x/web-interface/nav'),
      'wbi_key',
      context,
    );
    final wbi = _map(nav['wbi_img'], 'wbi_key');
    try {
      return WbiSigner.fromUrls(
        _requiredString(wbi['img_url'], 'wbi_key'),
        _requiredString(wbi['sub_url'], 'wbi_key'),
      );
    } on FormatException {
      throw const ApiFailure(ApiFailureCategory.protocol, 'wbi_key');
    }
  }

  Future<Map<String, Object?>> _wbiJson(
    String path,
    Map<String, String> parameters,
    String endpoint,
    ApiRequestContext? context, {
    Uri? origin,
    _ReadAttemptBudget? attemptBudget,
  }) async {
    context = boundedReadContext(context);
    _checkWbiContext(
      context,
      _sessionProvider?.sessionEpoch,
      context.deadline!,
    );
    final base = origin ?? _api;
    _riskControl.check(
      base.replace(path: path),
      endpoint,
      _sessionProvider?.sessionEpoch,
      _clock(),
    );
    var signed = await _signed(parameters, context);
    try {
      return await _json(
        base.replace(path: path, queryParameters: signed),
        endpoint,
        context,
        attemptBudget: attemptBudget,
      );
    } on ApiFailure catch (failure) {
      if (failure.category == ApiFailureCategory.rateLimited ||
          failure.businessCode != -403 ||
          attemptBudget?.isExhausted == true) {
        rethrow;
      }
      _wbi = null;
      _wbiFetched = null;
      signed = await _signed(parameters, context);
      return _json(
        base.replace(path: path, queryParameters: signed),
        endpoint,
        context,
        attemptBudget: attemptBudget,
      );
    }
  }

  Future<Map<String, Object?>> _json(
    Uri uri,
    String endpoint,
    ApiRequestContext? context, {
    _ReadAttemptBudget? attemptBudget,
  }) async => _map(
    await _jsonValue(uri, endpoint, context, attemptBudget: attemptBudget),
    endpoint,
  );

  Future<Object?> _jsonValue(
    Uri uri,
    String endpoint,
    ApiRequestContext? context, {
    _ReadAttemptBudget? attemptBudget,
  }) async {
    Map<String, Object?>? envelope;
    final response = await _request(
      uri,
      endpoint,
      context,
      attemptBudget: attemptBudget,
      onEnvelope: (root) => envelope = root,
    );
    return _decodeJson(response, endpoint, envelope: envelope);
  }

  Object? _decodeJson(
    ApiHttpResponse response,
    String endpoint, {
    Map<String, Object?>? envelope,
  }) {
    Object? decoded;
    try {
      decoded = envelope ?? jsonDecode(utf8.decode(response.body));
    } on FormatException {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final root = _map(decoded, endpoint);
    if (endpoint == 'subtitle_body') return root;
    if (hasRiskVoucher(root)) {
      throw ApiFailure(
        ApiFailureCategory.rateLimited,
        endpoint,
        requiresVerification: true,
        retryAfter: const Duration(seconds: 30),
      );
    }
    final code = _int(root['code']);
    if (code == null) throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    // Guest nav returns -101 while still carrying the public WBI image keys.
    if (code == -101 && (endpoint == 'nav' || endpoint == 'wbi_key')) {
      return _map(root['data'], endpoint);
    }
    if (code != 0) {
      final category = switch (code) {
        -101 || -111 || -400 => ApiFailureCategory.authentication,
        -403 || -404 => ApiFailureCategory.permission,
        -412 || -352 || -509 || -799 => ApiFailureCategory.rateLimited,
        62002 || 62004 => ApiFailureCategory.notFound,
        _ => ApiFailureCategory.unavailable,
      };
      throw ApiFailure(category, endpoint, businessCode: code);
    }
    // An explicit null ends the system notification list. A missing data
    // field still indicates a malformed response.
    if (endpoint == 'message_system' && root.containsKey('data')) {
      return root['data'] ?? const <Object?>[];
    }
    return root['data'] ?? root['result'];
  }

  Future<ApiHttpResponse> _request(
    Uri uri,
    String endpoint,
    ApiRequestContext? context, {
    int? maxAttempts,
    int? maxBytes,
    _ReadAttemptBudget? attemptBudget,
    bool readOnly = true,
    bool includeWebIdentity = true,
    void Function(Map<String, Object?> root)? onEnvelope,
    String referer = 'https://www.bilibili.com/',
  }) async {
    if (context?.cancellation?.isCancelled ?? false) {
      throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final epoch = _sessionProvider?.sessionEpoch;
    if (context?.sessionEpoch != null && context!.sessionEpoch != epoch) {
      throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    context = boundedReadContext(context);
    _riskControl.check(uri, endpoint, epoch, _clock());
    if (includeWebIdentity &&
        prepareWebRequests &&
        uri.host.endsWith('.bilibili.com') &&
        uri.path != '/x/frontend/finger/spi') {
      await _webDevice.ensure(context);
    }
    final spaceDetails = endpoint == 'profile_details';
    final message = endpoint.startsWith('message_');
    final popularReferer = switch (endpoint) {
      'popular_weeks' => 'https://www.bilibili.com/v/popular/weekly',
      'popular_week' =>
        'https://www.bilibili.com/v/popular/weekly?num=${uri.queryParameters['number']}',
      'popular_precious' => 'https://www.bilibili.com/v/popular/history',
      _ => null,
    };
    final headers = <String, String>{
      'Accept': endpoint == 'danmaku_segment'
          ? 'application/octet-stream'
          : 'application/json',
      'User-Agent': webUserAgent,
      'Referer': spaceDetails
          ? 'https://space.bilibili.com/${uri.queryParameters['mid']}/dynamic'
          : message
          ? 'https://message.bilibili.com/'
          : popularReferer ?? referer,
      'Origin': spaceDetails
          ? 'https://space.bilibili.com'
          : message
          ? 'https://message.bilibili.com'
          : 'https://www.bilibili.com',
    };
    if (includeWebIdentity) {
      final cookie = cookieJar.headerFor(uri, now: _clock());
      if (cookie != null) headers['Cookie'] = cookie;
    }
    final response = await _sendWithRetry(
      uri,
      endpoint,
      headers,
      context,
      epoch,
      // The official progress preview retries on the next interaction, rather
      // than replaying a failed videoshot request inside the same interaction.
      maxAttempts: maxAttempts ?? (endpoint == 'video_storyboard' ? 1 : 3),
      maxBytes: maxBytes,
      onEnvelope: onEnvelope,
      attemptBudget: attemptBudget,
      readOnly: readOnly,
    );
    if (epoch != null && _sessionProvider?.sessionEpoch != epoch ||
        context.cancellation?.isCancelled == true) {
      throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    if (response.statusCode >= 300 && response.statusCode < 400) {
      // Redirects are never followed: a redirect must not receive credentials.
      throw ApiFailure(
        ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.statusCode == 429) {
      throw ApiFailure(
        ApiFailureCategory.rateLimited,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw ApiFailure(
        ApiFailureCategory.authentication,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiFailure(
        ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (endpoint == 'qr_poll' && response.header('set-cookie').isNotEmpty) {
      cookieJar.receive(uri, response.header('set-cookie'), now: _clock());
      await onCookiesChanged?.call();
    }
    return response;
  }

  /// Public pvdata is big-endian uint16 timestamps, without a JSON envelope.
  /// Keep this CDN read credential-free and bounded before decoding it.
  Future<Uint8List> storyboardIndexBytes(
    Uri uri, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'video_storyboard_index';
    const maxBytes = 40002; // 20,000 frames plus the leading zero sentinel.
    if (uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.port != 443 ||
        !(uri.host == 'hdslb.com' ||
            uri.host.endsWith('.hdslb.com') ||
            uri.host == 'bilibili.com' ||
            uri.host.endsWith('.bilibili.com'))) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final epoch = _sessionProvider?.sessionEpoch;
    if (context?.sessionEpoch != null && context?.sessionEpoch != epoch) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final response = await _sendWithRetry(
      uri,
      endpoint,
      const {
        'Accept': 'application/octet-stream',
        'User-Agent': 'Mozilla/5.0',
        'Referer': 'https://www.bilibili.com/',
      },
      context,
      epoch,
      maxAttempts: 1,
      maxBytes: maxBytes,
    );
    if (context?.cancellation?.isCancelled == true ||
        (epoch != null && _sessionProvider?.sessionEpoch != epoch)) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    if (response.statusCode != 200) {
      throw ApiFailure(
        response.statusCode == 429
            ? ApiFailureCategory.rateLimited
            : ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.body.length > maxBytes) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return response.body;
  }

  /// Public PBP loader has no business-code envelope and never carries cookies.
  /// Its host/path and response budget are deliberately not caller configurable.
  Future<Uint8List> highEnergyBytes(
    String aid,
    String cid,
    String bvid, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'high_energy';
    if (!RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(aid) ||
        !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(cid) ||
        !RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid)) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final epoch = _sessionProvider?.sessionEpoch;
    if (context?.sessionEpoch != null && context?.sessionEpoch != epoch) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final budget = _clock().add(const Duration(seconds: 6));
    final requested = context?.deadline;
    final limited = ApiRequestContext(
      cancellation: context?.cancellation,
      sessionEpoch: context?.sessionEpoch,
      deadline: requested != null && requested.isBefore(budget)
          ? requested
          : budget,
    );
    final response = await _sendWithRetry(
      Uri.https('bvc.bilivideo.com', '/pbp/data', {
        'aid': aid,
        'cid': cid,
        'bvid': bvid,
        'r': 'loader',
      }),
      endpoint,
      const {
        'Accept': 'application/json',
        'User-Agent': 'Mozilla/5.0',
        'Referer': 'https://www.bilibili.com/',
      },
      limited,
      epoch,
      maxAttempts: 2,
      maxBytes: 256 * 1024,
    );
    if (context?.cancellation?.isCancelled == true ||
        (epoch != null && _sessionProvider?.sessionEpoch != epoch)) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    if (response.statusCode != 200) {
      throw ApiFailure(
        response.statusCode == 429
            ? ApiFailureCategory.rateLimited
            : ApiFailureCategory.http,
        endpoint,
        httpStatus: response.statusCode,
      );
    }
    if (response.body.length > 256 * 1024) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return response.body;
  }

  Future<ApiHttpResponse> _sendWithRetry(
    Uri uri,
    String endpoint,
    Map<String, String> headers,
    ApiRequestContext? context,
    int? epoch, {
    int maxAttempts = 3,
    _ReadAttemptBudget? attemptBudget,
    bool readOnly = true,
    int? maxBytes,
    void Function(Map<String, Object?> root)? onEnvelope,
  }) async {
    final deadline = context?.deadline ?? _clock().add(timeout);
    bool canRetry(int attempt) =>
        attempt + 1 < maxAttempts && attemptBudget?.isExhausted != true;
    for (
      var attempt = 0;
      attempt < maxAttempts && attemptBudget?.isExhausted != true;
      attempt++
    ) {
      if (context?.cancellation?.isCancelled == true ||
          (epoch != null && _sessionProvider?.sessionEpoch != epoch)) {
        throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
      }
      final remaining = deadline.difference(_clock());
      if (remaining <= Duration.zero) {
        throw ApiFailure(ApiFailureCategory.timeout, endpoint);
      }
      _riskControl.check(uri, endpoint, epoch, _clock());
      attemptBudget?.consume();
      final retryIndex = attemptBudget == null
          ? attempt
          : attemptBudget.used - 1;
      try {
        final limit = readOnly
            ? _initialReadAttemptTimeout * (1 << retryIndex)
            : remaining;
        final attemptTimeout = limit < remaining ? limit : remaining;
        final response = await _readAttempt(
          uri,
          endpoint,
          headers,
          attemptTimeout,
          context?.cancellation,
          maxBytes: maxBytes,
        );
        if (context?.cancellation?.isCancelled == true ||
            (epoch != null && _sessionProvider?.sessionEpoch != epoch)) {
          throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
        }
        // Share the small successful envelope only with this request's decoder.
        // A retry must never reuse a body parsed from a failed attempt.
        _riskControl.inspect(
          uri,
          endpoint,
          response,
          epoch,
          _clock(),
          onEnvelope: response.statusCode >= 200 && response.statusCode < 300
              ? onEnvelope
              : null,
        );
        if (canRetry(attempt) &&
            const [500, 502, 503, 504].contains(response.statusCode)) {
          await _retryDelay(retryIndex, deadline, context?.cancellation);
          continue;
        }
        return response;
      } on TimeoutException {
        if (!canRetry(attempt)) {
          throw ApiFailure(ApiFailureCategory.timeout, endpoint);
        }
      } on ApiFailure catch (failure) {
        if (!canRetry(attempt) ||
            (failure.category != ApiFailureCategory.timeout &&
                failure.category != ApiFailureCategory.network)) {
          throw ApiFailure(
            failure.category,
            endpoint,
            httpStatus: failure.httpStatus,
            businessCode: failure.businessCode,
            retryAfter: failure.retryAfter,
            requiresVerification: failure.requiresVerification,
          );
        }
      }
      await _retryDelay(retryIndex, deadline, context?.cancellation);
    }
    throw ApiFailure(ApiFailureCategory.timeout, endpoint);
  }

  Future<ApiHttpResponse> _readAttempt(
    Uri uri,
    String endpoint,
    Map<String, String> headers,
    Duration timeout,
    ApiCancellation? cancellation, {
    int? maxBytes,
    bool head = false,
  }) async {
    final attemptCancellation = ApiCancellation();
    final removeListener = cancellation?.onCancel(attemptCancellation.cancel);
    try {
      final transport = _transport;
      final read = head
          ? (transport as ApiHeadTransport).head(
              uri,
              headers: headers,
              timeout: timeout,
              cancellation: attemptCancellation,
            )
          : maxBytes != null && transport is ApiBoundedTransport
          ? (transport as ApiBoundedTransport).getBounded(
              uri,
              headers: headers,
              timeout: timeout,
              maxBytes: maxBytes,
              cancellation: attemptCancellation,
            )
          : transport.get(
              uri,
              headers: headers,
              timeout: timeout,
              cancellation: attemptCancellation,
            );
      return await Future.any<ApiHttpResponse>([
        read,
        attemptCancellation.whenCancelled.then<ApiHttpResponse>(
          (_) => throw ApiFailure(ApiFailureCategory.cancelled, endpoint),
        ),
      ]).timeout(timeout);
    } on TimeoutException {
      attemptCancellation.cancel();
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    } on ApiFailure {
      attemptCancellation.cancel();
      rethrow;
    } finally {
      removeListener?.call();
    }
  }

  Future<void> _retryDelay(
    int attempt,
    DateTime deadline,
    ApiCancellation? cancellation,
  ) async {
    final delay = Duration(
      milliseconds: 200 * (1 << attempt) + Random().nextInt(100),
    );
    final remaining = deadline.difference(_clock());
    if (remaining <= Duration.zero) return;
    final wait = delay < remaining ? delay : remaining;
    if (cancellation == null) {
      await Future<void>.delayed(wait);
    } else {
      await Future.any<void>([
        Future<void>.delayed(wait),
        cancellation.whenCancelled.then(
          (_) => throw const ApiFailure(ApiFailureCategory.cancelled, 'retry'),
        ),
      ]);
    }
  }

  static ApiVideoSummary _videoSummary(
    Map<String, Object?> data,
    String endpoint,
  ) {
    final owner = _optionalMap(data['owner']) ?? _optionalMap(data['author']);
    final duration =
        _int(data['duration']) ??
        _parseDuration(_string(data['duration']) ?? '');
    final stat = _optionalMap(data['stat']);
    return ApiVideoSummary(
      access: parseVideoAccess(data),
      bvid: _requiredString(data['bvid'], endpoint),
      aid: _userMid(data['aid']),
      partCount: endpoint == 'video_related' ? _int(data['videos']) : null,
      previewCid: _userMid(data['cid']),
      title: _requiredString(
        data['title'],
        endpoint,
      ).replaceAll(RegExp(r'<[^>]*>'), ''),
      coverUrl:
          _uri(data['pic']) ??
          (endpoint == 'regional_videos' ? _uri(data['cover']) : null),
      cover43Url:
          _cover43Uri(data['cover43']) ??
          (endpoint == 'recommended' ? _cover43Uri(data['pic_4_3']) : null),
      ownerName: _string(owner?['name']) ?? _string(data['author']) ?? '',
      ownerMid: _userMid(owner?['mid'] ?? data['mid']),
      ownerAvatarUrl: _uri(owner?['face'] ?? data['upic']),
      duration: Duration(seconds: duration),
      playCount: _count(stat?['view'] ?? data['play']),
      likeCount: _count(stat?['like']),
      categoryName: _string(data['tname']),
      isFollowed: switch (data['is_followed']) {
        true || 1 => true,
        false || 0 => false,
        _ => null,
      },
      danmakuCount: _count(stat?['danmaku'] ?? data['video_review']),
      publishedAt: _publishedAt(data['pubdate']),
      recommendationReason: _recommendationReason(
        endpoint == 'regional_videos'
            ? data['rec_reason']
            : data['rcmd_reason'],
      ),
      featuredTrackId: switch (data['track_id']) {
        final String id
            when (endpoint == 'desktop_featured' ||
                    endpoint == 'story_featured') &&
                id.isNotEmpty &&
                id.length <= 2048 &&
                !RegExp(r'[\x00-\x1f\x7f]').hasMatch(id) =>
          id,
        _ => null,
      },
      storyFeedback: endpoint == 'story_featured'
          ? (
              goto: data['goto'] == 'av' || data['goto'] == 'vertical_av'
                  ? '${data['goto']}'
                  : '${data['card_goto']}',
              reasons: ApiAppFeedbackReason.forVideo(data),
            )
          : null,
      recommendationFeedback:
          endpoint == 'recommended' || endpoint == 'desktop_featured'
          ? _recommendationFeedback(data, owner)
          : null,
    );
  }

  static ApiRecommendationFeedback? _recommendationFeedback(
    Map<String, Object?> data,
    Map<String, Object?>? owner,
  ) {
    final rawId = data['id'];
    final aid = rawId is int || rawId is String ? '$rawId' : '';
    final trackId = _string(data['track_id']) ?? '';
    if (!RegExp(r'^[1-9]\d*$').hasMatch(aid) || data['goto'] != 'av') {
      return null;
    }
    return ApiRecommendationFeedback(
      aid: aid,
      goto: 'av',
      trackId: trackId,
      ownerMid: _userMid(owner?['mid']) ?? '0',
    );
  }

  static ApiMediaTrack _track(Map<String, Object?> data) {
    final url = _uri(data['baseUrl'] ?? data['base_url']);
    if (url == null) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'playurl');
    }
    final backups = data['backupUrl'] ?? data['backup_url'];
    return ApiMediaTrack(
      id: _requiredInt(data['id'], 'playurl'),
      url: url,
      backupUrls: List.unmodifiable(
        backups is List ? backups.map(_uri).whereType<Uri>() : const <Uri>[],
      ),
      bandwidth: _int(data['bandwidth']) ?? 0,
      mimeType: _string(data['mimeType'] ?? data['mime_type']) ?? '',
      codecs: _string(data['codecs']) ?? '',
    );
  }

  static Map<String, Object?> _map(Object? value, String endpoint) {
    if (value is Map<String, Object?>) return value;
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  static Map<String, Object?>? _optionalMap(Object? value) =>
      value is Map<String, Object?> ? value : null;
  static List<Object?> _list(Object? value, String endpoint) {
    if (value is List) return value;
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  static String? _userMid(Object? value) {
    final text = value is int
        ? value.toString()
        : value is String
        ? value
        : null;
    return text != null && RegExp(r'^[1-9][0-9]*$').hasMatch(text)
        ? text
        : null;
  }

  static String? _string(Object? value) => value is String ? value : null;
  static String _requiredString(Object? value, String endpoint) {
    if (value is String && value.isNotEmpty) return value;
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  static String _id(Object? value, String endpoint) {
    if (value is int && value >= 0) return '$value';
    if (value is String && RegExp(r'^\d+$').hasMatch(value)) return value;
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  static int? _int(Object? value) => value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
  static int _requiredInt(Object? value, String endpoint) =>
      _int(value) ?? (throw ApiFailure(ApiFailureCategory.protocol, endpoint));
  static num? _num(Object? value) => value is num ? value : null;
  static bool? _bool(Object? value) => value is bool ? value : null;
  static int? _count(Object? value) {
    if (value is int && value >= 0) return value;
    if (value is String && RegExp(r'^\d+$').hasMatch(value)) {
      return int.tryParse(value);
    }
    return null;
  }

  static DateTime? _publishedAt(Object? value) {
    final seconds = _int(value);
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  static Uri? _uri(Object? value) {
    if (value is! String || value.isEmpty) return null;
    final absolute = value.startsWith('//') ? 'https:$value' : value;
    final uri = Uri.tryParse(absolute);
    if (uri == null) return null;
    if (uri.scheme == 'https') return uri;
    final host = uri.host.toLowerCase();
    if (uri.scheme == 'http' &&
        (host == 'hdslb.com' ||
            host.endsWith('.hdslb.com') ||
            host == 'bilibili.com' ||
            host.endsWith('.bilibili.com'))) {
      return uri.replace(scheme: 'https');
    }
    return null;
  }

  static Uri? _cover43Uri(Object? value) {
    final url = _uri(value);
    return url != null && url.host.isNotEmpty && url.userInfo.isEmpty
        ? url
        : null;
  }

  static int _parseDuration(String value) {
    final parts = value.split(':').map(int.tryParse).toList();
    if (parts.isEmpty || parts.any((v) => v == null)) return 0;
    var seconds = 0;
    for (final part in parts) {
      seconds = seconds * 60 + part!;
    }
    return seconds;
  }

  static void _validateBvid(String bvid) {
    if (!RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid)) {
      throw ArgumentError.value(bvid, 'bvid');
    }
  }
}

final _decodeGate = _DecodeGate();

List<ApiDanmakuItem> _keepDanmakuItems(List<ApiDanmakuItem> items) => items;

Future<T> _decodeInIsolate<T>(
  Uint8List bytes,
  T Function(List<ApiDanmakuItem>) transform,
) {
  final payload = TransferableTypedData.fromList([bytes]);
  return Isolate.run(
    () => transform(decodeDanmakuSegment(payload.materialize().asUint8List())),
  );
}

Future<ApiPgcSeason> _decodePgcInIsolate(
  Uint8List bytes, {
  bool course = false,
}) {
  final payload = TransferableTypedData.fromList([bytes]);
  return Isolate.run(
    () => decodePgcSeasonBytes(
      payload.materialize().asUint8List(),
      course: course,
    ),
  );
}

final class _DecodeGate {
  int _active = 0;
  final Queue<_DecodeWaiter> _waiting = Queue<_DecodeWaiter>();

  Future<void> enter(
    ApiCancellation? cancellation,
    DateTime deadline,
    DateTime Function() clock, {
    String endpoint = 'danmaku_segment',
  }) async {
    if (cancellation?.isCancelled == true) {
      throw ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final remaining = deadline.difference(clock());
    if (remaining <= Duration.zero) {
      throw ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
    if (_active < 2 && _waiting.isEmpty) {
      _active++;
      return;
    }
    if (_waiting.length >= 4) {
      throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
    }
    final waiter = _DecodeWaiter();
    _waiting.add(waiter);
    final expired = Completer<void>();
    final timer = Timer(
      remaining,
      () => expired.completeError(
        ApiFailure(ApiFailureCategory.timeout, endpoint),
      ),
    );
    try {
      await Future.any<void>([
        waiter.ready.future,
        expired.future,
        if (cancellation != null)
          cancellation.whenCancelled.then<void>(
            (_) => throw ApiFailure(ApiFailureCategory.cancelled, endpoint),
          ),
      ]);
    } catch (_) {
      if (waiter.granted) {
        leave();
      } else {
        _waiting.remove(waiter);
      }
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  void leave() {
    if (_waiting.isEmpty) {
      _active--;
      return;
    }
    final waiter = _waiting.removeFirst();
    waiter.granted = true;
    waiter.ready.complete();
  }
}

final class _DecodeWaiter {
  final Completer<void> ready = Completer<void>();
  bool granted = false;
}

// Dense signed-in pools can exceed 3 MiB even with ordinary-sized elements.
// The wire budget also applies before decoding, including streamed responses.
const _maxDanmakuSegmentBytes = 8 * 1024 * 1024;

// Tiny protobuf messages can expand into many objects. Budget retained data
// separately from the wire size. The per-item estimate allows for the model,
// Duration, string headers and indexing, plus up to two bytes per code unit.
const _maxDecodedDanmakuBytes = 8 * 1024 * 1024;

int _danmakuItemBytes(ApiDanmakuItem item) =>
    256 + 2 * (item.id.length + item.content.length);

final class _DanmakuSegmentBuffer {
  final _items = <ApiDanmakuItem>[];
  int _bytes = 0;
  int _stride = 1;
  int _seen = 0;
  ApiDanmakuItem? _last;

  void add(ApiDanmakuItem item) {
    _last = item;
    if (_seen++ % _stride != 0) return;
    _items.add(item);
    _bytes += _danmakuItemBytes(item);
    if (_bytes <= _maxDecodedDanmakuBytes) return;

    // Only under memory pressure, thin both past and future entries evenly.
    // Compact in place so that the rest of the reply can still be validated
    // and represented without holding a second full list.
    _stride *= 2;
    _bytes = 0;
    var write = 0;
    for (var read = 0; read < _items.length; read += 2) {
      final retained = _items[read];
      _items[write++] = retained;
      _bytes += _danmakuItemBytes(retained);
    }
    _items.length = write;
  }

  List<ApiDanmakuItem> finish() {
    final last = _last;
    if (last != null && !identical(_items.last, last)) {
      _bytes += _danmakuItemBytes(last);
      while (_bytes > _maxDecodedDanmakuBytes) {
        _bytes -= _danmakuItemBytes(_items.removeLast());
      }
      _items.add(last);
    }
    return List.unmodifiable(_items);
  }
}

/// Small bounded decoder for only the fields used by ordinary video comments.
List<ApiDanmakuItem> decodeDanmakuSegment(Uint8List bytes) {
  if (bytes.length > _maxDanmakuSegmentBytes) {
    throw const ApiFailure(ApiFailureCategory.protocol, 'danmaku_segment');
  }
  final reader = _ProtoReader(bytes, 0, bytes.length);
  final items = _DanmakuSegmentBuffer();
  while (!reader.done) {
    final tag = reader.varint();
    if (tag >> 3 == 1 && tag & 7 == 2) {
      final element = reader.message(4096);
      String id = '';
      int? stringIdStart;
      var stringIdEnd = 0;
      int? oid;
      var ordinary = true;
      var progress = 0, mode = 1, fontSize = 25, color = 0xffffff;
      var weight = 0, colorful = 0;
      String content = '';
      while (!element.done) {
        final field = element.varint();
        final number = field >> 3;
        final wire = field & 7;
        if (wire == 0) {
          final value = element.varint();
          switch (number) {
            case 1:
              id = '$value';
            case 2:
              progress = value;
            case 3:
              mode = value;
            case 4:
              fontSize = value;
            case 5:
              color = value;
            case 9:
              weight = value.clamp(0, 10);
            case 24:
              colorful = value;
            case 25: // type
            case 27: // dmFrom
              ordinary = ordinary && value == 1;
            case 26:
              oid = value;
          }
        } else if (wire == 2) {
          // Keep offsets into the response only during this decode. Unknown
          // metadata is still length-checked without creating a typed view.
          final start = element.readBlock(1024);
          if (number == 12) {
            stringIdStart = start;
            stringIdEnd = element.offset;
          }
          if (number == 7) {
            try {
              content = utf8.decoder.convert(bytes, start, element.offset);
            } on FormatException {
              throw const ApiFailure(
                ApiFailureCategory.protocol,
                'danmaku_segment',
              );
            }
          }
        } else {
          element.skip(wire);
        }
      }
      if (content.isNotEmpty && (mode == 1 || mode == 4 || mode == 5)) {
        // Keep the numeric decode on the hot path. Only allocate another
        // string if the segment supplies no numeric ID.
        if (stringIdStart != null) {
          final length = stringIdEnd - stringIdStart;
          if (id.isEmpty &&
              length <= 20 &&
              Uint8List.sublistView(
                bytes,
                stringIdStart,
                stringIdEnd,
              ).every((byte) => byte >= 48 && byte <= 57)) {
            id = String.fromCharCodes(bytes, stringIdStart, stringIdEnd);
          } else if (id.length != length) {
            ordinary = false;
          } else {
            for (var i = 0; i < id.length; i++) {
              if (id.codeUnitAt(i) != bytes[stringIdStart + i]) {
                ordinary = false;
                break;
              }
            }
          }
        }
        items.add(
          ApiDanmakuItem(
            id: id,
            interactionCid: ordinary ? oid : null,
            progress: Duration(milliseconds: progress),
            mode: mode,
            fontSize: fontSize,
            color: color,
            content: content,
            weight: weight,
            colorful: colorful,
          ),
        );
      }
    } else {
      reader.skip(tag & 7);
    }
  }
  return items.finish();
}

final class _ProtoReader {
  _ProtoReader(this.data, this.offset, this._end);
  final Uint8List data;
  int offset;
  final int _end;
  bool get done => offset == _end;

  int varint() {
    var value = 0;
    for (var shift = 0; shift < 64; shift += 7) {
      if (offset >= _end) _invalid();
      final byte = data[offset++];
      value |= (byte & 0x7f) << shift;
      if (byte & 0x80 == 0) return value;
    }
    _invalid();
  }

  _ProtoReader message(int max) {
    final start = readBlock(max);
    return _ProtoReader(data, start, offset);
  }

  /// Returns the start of the payload and moves the cursor to its end.
  int readBlock(int max) {
    final length = varint();
    if (length > max) _invalid();
    final start = offset;
    _advance(length);
    return start;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        _advance(8);
      case 2:
        _advance(varint());
      case 5:
        _advance(4);
      default:
        _invalid();
    }
  }

  void _advance(int count) {
    if (count < 0 || count > _end - offset) _invalid();
    offset += count;
  }

  Never _invalid() =>
      throw const ApiFailure(ApiFailureCategory.protocol, 'danmaku_segment');
}
