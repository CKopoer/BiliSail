part of 'session_repository.dart';

/// One maintenance operation per session. Rotation keeps the same account
/// epoch so playback, downloads and user-initiated writes can finish normally.
final class _AppSessionRefresh {
  _AppSessionRefresh(this.owner);

  final SessionRepository owner;
  Timer? _timer;
  DateTime? _nextCheck, _allowRejectionAt;
  ApiCancellation? _signal;
  Future<void>? _flight;
  bool pending = false;

  String? get warning {
    final app = owner._appCredentials;
    if (app == null) return null;
    if (!owner._hasApp) return 'App 登录已失效，请退出后重新登录';
    if (pending) return 'App 登录续期结果未确认，请退出后重新登录';
    return null;
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _signal?.cancel();
    _signal = null;
    _flight = null;
    _nextCheck = _allowRejectionAt = null;
    pending = false;
  }

  void schedule({bool retry = false, Duration? cooldown}) {
    _timer?.cancel();
    final app = owner.appCredentials;
    if (owner._disposed || app == null || app.invalid) return;
    final now = owner._clock();
    final left = app.expiresAt.difference(now);
    final canRefresh = !pending && (app.refreshToken?.isNotEmpty ?? false);
    if (!canRefresh && left <= Duration.zero) return;
    var interval = retry
        ? const Duration(minutes: 15)
        : left > Duration.zero && left <= const Duration(days: 1)
        ? const Duration(hours: 1)
        : const Duration(hours: 6);
    if (left > Duration.zero && left < interval) interval = left;
    if (interval < const Duration(minutes: 5)) {
      interval = const Duration(minutes: 5);
    }
    if (cooldown != null && cooldown > interval) interval = cooldown;
    if (retry) _allowRejectionAt = now.add(interval);
    _nextCheck = now.add(interval);
    _arm(canRefresh ? interval : left, left);
  }

  void _arm(Duration wake, Duration left) {
    // Expiry changes availability even while Passport is cooling down or the
    // old grant has no usable refresh token. Bound long native timers.
    if (left > Duration.zero && left < wake) wake = left;
    if (wake > const Duration(days: 7)) wake = const Duration(days: 7);
    _timer = Timer(wake, () => unawaited(check()));
  }

  Future<void> check({bool rejected = false}) {
    final inFlight = _flight;
    if (inFlight != null) return inFlight;
    final app = owner.appCredentials;
    if (owner._disposed || app == null || app.invalid) {
      return Future.value();
    }
    final now = owner._clock();
    final refresh = app.refreshToken;
    if (pending || refresh == null || refresh.isEmpty) {
      if (rejected && !pending) return _invalidate(app);
      _publishAvailability();
      schedule();
      return Future.value();
    }
    final due = rejected ? _allowRejectionAt : _nextCheck;
    if (due != null && now.isBefore(due)) {
      _publishAvailability();
      if (_timer?.isActive != true) {
        _arm(due.difference(now), app.expiresAt.difference(now));
      }
      return Future.value();
    }
    _timer?.cancel();
    _allowRejectionAt = now.add(const Duration(minutes: 5));
    final signal = _signal = ApiCancellation();
    return _flight = _run(app, refresh, signal).whenComplete(() {
      if (identical(signal, _signal)) {
        _signal = null;
        _flight = null;
      }
    });
  }

  Future<void> _invalidate(AppSessionCredentials app) async {
    try {
      await owner.invalidateAppCredentials(app);
    } on ApiFailure {
      // Memory already rejects the grant and shows the sign-in warning.
      // A failed secure write requires a fresh server check on next launch.
    }
  }

  void _publishAvailability() {
    final state = owner.current;
    if (!state.isSignedIn ||
        (state.appSessionAvailable == owner._hasApp &&
            state.message == warning)) {
      return;
    }
    owner._emit(
      AuthState(
        status: AuthStatus.signedIn,
        mid: state.mid,
        userName: state.userName,
        avatarUrl: state.avatarUrl,
        isVip: state.isVip,
        appSessionAvailable: owner._hasApp,
        appClientKind: owner._appCredentials?.clientKind,
        message: warning,
      ),
    );
  }

  Future<void> _run(
    AppSessionCredentials old,
    String refresh,
    ApiCancellation signal,
  ) async {
    final epoch = owner.requests.sessionEpoch;
    final deadline = owner._clock().add(const Duration(seconds: 25));
    final context = owner.api.boundedReadContext(
      ApiRequestContext(cancellation: signal, deadline: deadline),
    );
    final passport = AppPassportClient(
      owner.api,
      profile: old.clientKind.apiProfile,
      clock: owner._clock,
    );
    var expected = old;
    bool active() =>
        !owner._disposed &&
        !signal.isCancelled &&
        owner.requests.sessionEpoch == epoch &&
        owner.accountScope == 'user:${old.mid}' &&
        identical(owner.appCredentials, expected);

    // Persist the pending marker before sending the single-use refresh grant.
    // A crash, lost response or failed validation must not replay it on restart.
    Future<void> save(
      AppSessionCredentials app, {
      required bool unresolved,
      Map<String, Object?>? cookies,
    }) => owner._credentialOperation(() async {
      if (!active()) return;
      final snapshot = cookies ?? owner.api.cookieJar.exportForSecureStorage();
      await owner._writeSession(
        app,
        name: owner.current.userName,
        avatar: owner.current.avatarUrl,
        cookies: snapshot,
        refreshPending: unresolved,
      );
      if (!active()) return;
      if (cookies != null) {
        owner.api.cookieJar.restoreFromSecureStorage(
          cookies,
          now: owner._clock(),
        );
        owner._appCredentials = expected = app;
      }
      pending = unresolved;
    });

    var retry = false;
    Duration? cooldown;
    try {
      final required = await passport.needsRefresh(
        mid: old.mid,
        accessToken: old.accessToken,
        buvid: old.buvid,
        context: context,
      );
      if (!active() || !required) return;
      final timestamp = await passport.serverTimestamp(
        buvid: old.buvid,
        context: context,
      );
      if (!active()) return;
      await save(old, unresolved: true);
      if (!active()) return;
      final grant = await passport.refresh(
        mid: old.mid,
        accessToken: old.accessToken,
        refreshToken: refresh,
        buvid: old.buvid,
        timestamp: timestamp,
        context: context,
      );
      if (!active()) return;
      final next = grant.credentials;
      final candidate = owner._loginClientFactory();
      try {
        try {
          owner._installCookies(candidate, grant.cookies);
        } on FormatException {
          throw const ApiFailure(
            ApiFailureCategory.protocol,
            'app_token_cookies',
          );
        } on ArgumentError {
          throw const ApiFailure(
            ApiFailureCategory.protocol,
            'app_token_cookies',
          );
        }
        final session = _validatedSessionCookie(candidate, old.mid);
        final nav = await candidate.getNav(
          context: ApiRequestContext(cancellation: signal, deadline: deadline),
        );
        if (!active()) return;
        if (!nav.isLogin ||
            nav.mid != old.mid ||
            _validatedSessionCookie(candidate, old.mid) != session ||
            !next.expiresAt.isAfter(owner._clock())) {
          throw const ApiFailure(
            ApiFailureCategory.protocol,
            'app_token_validate',
          );
        }
        final replacement = AppSessionCredentials(
          mid: next.mid,
          clientKind: old.clientKind,
          accessToken: next.accessToken,
          refreshToken: next.refreshToken,
          expiresAt: next.expiresAt,
          buvid: old.buvid,
        );
        await save(
          replacement,
          unresolved: false,
          cookies: candidate.cookieJar.exportForSecureStorage(),
        );
        if (!active() || !identical(expected, replacement)) return;
        _publishAvailability();
        await passport.confirmRefresh(
          oldAccessToken: old.accessToken,
          oldRefreshToken: refresh,
          current: next,
          session: session,
          buvid: old.buvid,
          timestamp: timestamp,
          context: context,
        );
      } finally {
        candidate.close();
      }
    } on ApiFailure catch (error) {
      if (!active()) return;
      if (error.endpointId == 'app_token_info' && error.businessCode == 61000) {
        await _invalidate(old);
        return;
      }
      // A definite business rejection did not issue a new grant. Ambiguous
      // writes retain the marker. Confirmation never rolls back the new pair.
      if (error.endpointId == 'app_token_refresh' &&
          pending &&
          (error.businessCode != null ||
              error.category == ApiFailureCategory.rateLimited)) {
        try {
          await save(old, unresolved: false);
        } on ApiFailure {
          // The pending marker is still durable. Never replay this write.
          return;
        }
      }
      retry = identical(expected, old) && !pending;
      cooldown = error.retryAfter;
    } on Exception {
      // The platform device provider can fail before a request is sent.
      // Never expose its error details or repeat an ambiguous form submission.
      retry = identical(expected, old) && !pending;
    } finally {
      if (active()) {
        _publishAvailability();
        schedule(retry: retry, cooldown: cooldown);
      }
    }
  }

  String _validatedSessionCookie(BiliApiClient candidate, String mid) {
    final header = candidate.cookieJar.headerFor(
      Uri.https('api.bilibili.com', '/'),
      now: owner._clock(),
    );
    final values = <String, String>{};
    for (final pair in header?.split('; ') ?? const <String>[]) {
      final split = pair.indexOf('=');
      if (split <= 0) continue;
      final name = pair.substring(0, split);
      if (values.containsKey(name)) {
        throw const ApiFailure(
          ApiFailureCategory.protocol,
          'app_token_cookies',
        );
      }
      values[name] = pair.substring(split + 1);
    }
    final session = values['SESSDATA'];
    if (session == null ||
        session.isEmpty ||
        values['DedeUserID'] != mid ||
        (values['bili_jct'] ?? '').isEmpty) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'app_token_cookies');
    }
    return session;
  }
}
