import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/network/app_client_profile.dart';
import '../../../core/storage/credential_store.dart';
import '../../../domain/app_failure.dart';
import '../domain/auth_repository.dart';
import '../domain/app_session_credentials.dart';
import '../domain/password_sms_auth_repository.dart';

part 'app_session_refresh.dart';

class SessionRepository
    implements AppSessionCredentialsPort, PasswordSmsAuthRepository {
  SessionRepository({
    required this.api,
    required this.requests,
    required this.credentials,
    required this.onSessionChanged,
    BiliApiClient Function()? loginClientFactory,
    DateTime Function()? clock,
    this.pollInterval = const Duration(seconds: 2),
    this.loadAppDevice,
  }) : _loginClientFactory = loginClientFactory ?? (() => BiliApiClient()),
       _clock = clock ?? DateTime.now;

  final BiliApiClient api;
  final ApiRequests requests;
  final CredentialStore credentials;
  final Future<void> Function(String oldScope) onSessionChanged;
  final BiliApiClient Function() _loginClientFactory;
  final Duration pollInterval;
  final DateTime Function() _clock;
  final Future<String> Function()? loadAppDevice;
  late final String _fallbackDevice =
      'XY${List.generate(35, (_) => Random.secure().nextInt(16).toRadixString(16)).join()}';
  AppSessionCredentials? _appCredentials;
  late final _renewal = _AppSessionRefresh(this);

  /// Foreground resumes and the scheduled check share the same budget.
  Future<void> checkAppSession() => _renewal.check();

  void appAuthorizationRejected(String accessToken) {
    final current = appCredentials;
    if (current == null || current.accessToken != accessToken) return;
    unawaited(_renewal.check(rejected: true));
  }

  @override
  AppSessionCredentials? get appCredentials =>
      _current.isSignedIn ? _appCredentials : null;
  bool get _hasApp => switch (_appCredentials) {
    final value? when !value.invalid && value.expiresAt.isAfter(_clock()) =>
      true,
    _ => false,
  };
  final _changes = StreamController<AuthState>.broadcast();
  AuthState _current = const AuthState();
  String _scope = 'guest';
  int _generation = 0;
  ApiCancellation? _loginCancellation;
  Completer<void>? _qrResume;
  Future<void> _credentialQueue = Future.value();
  bool _disposed = false;
  _PasswordSmsContext? _passwordSms;

  @override
  PasswordSmsLoginAttempt? beginPasswordSmsLogin({
    AppClientKind clientKind = AppClientKind.androidPhone,
  }) {
    if (_disposed || _current.isSignedIn || _current.isBusy) return null;
    cancelSignIn();
    final attempt = PasswordSmsLoginAttempt(clientKind: clientKind);
    final client = _loginClientFactory();
    final cancellation = ApiCancellation();
    _loginCancellation = cancellation;
    _passwordSms = _PasswordSmsContext(
      attempt,
      _generation,
      client,
      PasswordSmsLoginClient(
        client,
        profile: clientKind.apiProfile,
        clock: _clock,
      ),
      cancellation,
      _clock().add(const Duration(minutes: 10)),
    );
    _emit(const AuthState(status: AuthStatus.waitingPasswordSms));
    return attempt;
  }

  Future<PasswordSmsLoginStep> _passwordSmsOperation(
    PasswordSmsLoginAttempt attempt,
    Future<ApiAppLoginResult> Function(
      _PasswordSmsContext flow,
      ApiRequestContext context,
      String device,
    )
    action,
  ) async {
    const cancelled = AppFailure(AppFailureKind.cancelled, '登录已取消');
    final flow = _passwordSms;
    if (flow == null ||
        !identical(flow.attempt, attempt) ||
        flow.generation != _generation ||
        flow.busy) {
      throw cancelled;
    }
    if (!_clock().isBefore(flow.deadline)) {
      cancelSignIn();
      throw const AppFailure(AppFailureKind.timeout, '登录已超时，请重新打开');
    }
    flow.busy = true;
    _emit(const AuthState(status: AuthStatus.authenticating));
    final commandDeadline = _clock().add(const Duration(seconds: 25));
    final context = ApiRequestContext(
      cancellation: flow.cancellation,
      deadline: commandDeadline.isBefore(flow.deadline)
          ? commandDeadline
          : flow.deadline,
    );
    try {
      flow.device ??= await loadAppDevice?.call() ?? _fallbackDevice;
      if (flow.generation != _generation) throw cancelled;
      final device = flow.device!;
      final result = await action(flow, context, device);
      if (flow.generation != _generation) throw cancelled;
      switch (result) {
        case ApiAppLoginCaptcha(:final captcha):
          flow.captcha = captcha;
          return PasswordSmsLoginStep(
            PasswordSmsLoginStage.captcha,
            gt: captcha.gt,
            challenge: captcha.challenge,
            canRefreshCaptcha:
                flow.captchaRefreshable && flow.captchaRefreshes == 0,
          );
        case ApiAppLoginVerification(:final url):
          final phone = await flow.protocol.verificationPhone(
            url: url,
            buvid: device,
            context: context,
          );
          if (flow.generation != _generation) throw cancelled;
          flow.verification = url;
          flow.maskedPhone = phone;
          flow.smsKey = null;
          flow.captcha = null;
          return PasswordSmsLoginStep(
            PasswordSmsLoginStage.verifyPhone,
            maskedPhone: phone,
          );
        case ApiAppLoginSmsSent(:final captchaKey):
          flow.smsKey = captchaKey;
          flow.captcha = null;
          return PasswordSmsLoginStep(
            PasswordSmsLoginStage.smsSent,
            maskedPhone: flow.maskedPhone,
          );
        case ApiAppLoginSuccess(:final credentials, :final cookies):
          _installCookies(flow.client, cookies);
          await _completeLogin(
            flow.client,
            context,
            flow.generation,
            app: credentials,
            clientKind: attempt.clientKind,
            device: device,
          );
          if (flow.generation != _generation) throw cancelled;
          flow.close();
          _passwordSms = null;
          _loginCancellation = null;
          return const PasswordSmsLoginStep(PasswordSmsLoginStage.completed);
      }
    } on ApiFailure catch (error) {
      if (flow.generation != _generation ||
          error.category == ApiFailureCategory.cancelled) {
        throw cancelled;
      }
      if (error.endpointId == 'app_login_captcha') {
        throw const AppFailure(
          AppFailureKind.protocol,
          '登录验证码暂时不可用，请重新发起登录或使用扫码登录',
        );
      }
      if (error.endpointId == 'app_login_captcha_type') {
        throw const AppFailure(AppFailureKind.protocol, '当前人机验证类型暂不可用，请使用扫码登录');
      }
      if (error.category == ApiFailureCategory.authentication) {
        throw AppFailure(
          AppFailureKind.authentication,
          switch (error.businessCode) {
            -629 => '账号或密码错误，请重新输入',
            -626 => '账号不存在，请检查输入',
            1006 => '短信验证码错误，请重新输入',
            _ => '登录未完成，请检查输入后重试（${error.businessCode ?? 0}）',
          },
        );
      }
      throw mapApiFailure(error);
    } on ArgumentError {
      throw const AppFailure(AppFailureKind.protocol, '请检查账号、密码或验证码格式');
    } on AppFailure {
      rethrow;
    } catch (_) {
      throw const AppFailure(AppFailureKind.protocol, '登录未完成，或无法安全保存登录信息，请重试');
    } finally {
      flow.busy = false;
      if (flow.generation == _generation && !_current.isSignedIn) {
        _emit(const AuthState(status: AuthStatus.waitingPasswordSms));
      }
    }
  }

  ApiLoginCaptchaProof? _captchaProof(LoginCaptchaProof? proof) => proof == null
      ? null
      : ApiLoginCaptchaProof(proof.challenge, proof.validate, proof.seccode);

  @override
  Future<PasswordSmsLoginStep> loginWithPassword(
    PasswordSmsLoginAttempt attempt,
    String username,
    String password, {
    LoginCaptchaProof? proof,
  }) => _passwordSmsOperation(attempt, (flow, context, device) {
    flow.captchaRefreshable = false;
    flow.verification = null;
    flow.maskedPhone = null;
    flow.smsKey = null;
    return flow.protocol.password(
      username: username,
      password: password,
      buvid: device,
      captcha: flow.captcha,
      proof: _captchaProof(proof),
      context: context,
    );
  });

  @override
  Future<PasswordSmsLoginStep> sendLoginSms(
    PasswordSmsLoginAttempt attempt,
    String countryCode,
    String phone, {
    LoginCaptchaProof? proof,
  }) => _passwordSmsOperation(attempt, (flow, context, device) {
    flow.captchaRefreshable = true;
    if (proof == null) flow.captchaRefreshes = 0;
    if (flow.phone != phone || flow.countryCode != countryCode) {
      flow.captcha = null;
    }
    flow.phone = phone;
    flow.countryCode = countryCode;
    flow.smsKey = null;
    return flow.protocol.sendSms(
      countryCode: countryCode,
      phone: phone,
      buvid: device,
      captcha: flow.captcha,
      proof: _captchaProof(proof),
      context: context,
    );
  });

  @override
  Future<PasswordSmsLoginStep> loginWithSms(
    PasswordSmsLoginAttempt attempt,
    String code, {
    LoginCaptchaProof? proof,
  }) => _passwordSmsOperation(attempt, (flow, context, device) {
    flow.captchaRefreshable = false;
    final phone = flow.phone,
        countryCode = flow.countryCode,
        captchaKey = flow.smsKey;
    if (phone == null || countryCode == null || captchaKey == null) {
      throw const AppFailure(AppFailureKind.protocol, '请先获取短信验证码');
    }
    return flow.protocol.sms(
      countryCode: countryCode,
      phone: phone,
      code: code,
      captchaKey: captchaKey,
      buvid: device,
      captcha: flow.captcha,
      proof: _captchaProof(proof),
      context: context,
    );
  });

  @override
  Future<PasswordSmsLoginStep> refreshLoginCaptcha(
    PasswordSmsLoginAttempt attempt,
  ) => _passwordSmsOperation(attempt, (flow, context, device) async {
    if (!flow.captchaRefreshable ||
        flow.captcha == null ||
        flow.captchaRefreshes >= 1) {
      throw const AppFailure(
        AppFailureKind.protocol,
        '验证码配置已失效，请重新发起登录或使用扫码登录',
      );
    }
    flow.captchaRefreshes++;
    flow.captcha = null;
    return ApiAppLoginCaptcha(
      await flow.protocol.prepareCaptcha(buvid: device, context: context),
    );
  });

  @override
  Future<PasswordSmsLoginStep> sendVerificationSms(
    PasswordSmsLoginAttempt attempt, {
    LoginCaptchaProof? proof,
  }) => _passwordSmsOperation(attempt, (flow, context, device) async {
    flow.captchaRefreshable = true;
    if (proof == null) flow.captchaRefreshes = 0;
    final url = flow.verification;
    if (url == null) {
      throw const AppFailure(AppFailureKind.protocol, '请重新发起登录');
    }
    flow.smsKey = null;
    if (proof == null) {
      return ApiAppLoginCaptcha(
        await flow.protocol.prepareCaptcha(buvid: device, context: context),
      );
    }
    final captcha = flow.captcha;
    if (captcha == null) {
      throw const AppFailure(AppFailureKind.protocol, '请重新完成人机验证');
    }
    return flow.protocol.sendVerificationSms(
      url: url,
      buvid: device,
      captcha: captcha,
      proof: _captchaProof(proof)!,
      context: context,
    );
  });

  @override
  Future<PasswordSmsLoginStep> verifyLoginPhone(
    PasswordSmsLoginAttempt attempt,
    String code,
  ) => _passwordSmsOperation(attempt, (flow, context, device) {
    final url = flow.verification, key = flow.smsKey;
    if (url == null || key == null) {
      throw const AppFailure(AppFailureKind.protocol, '请先获取短信验证码');
    }
    return flow.protocol.verifyPhone(
      url: url,
      captchaKey: key,
      code: code,
      buvid: device,
      context: context,
    );
  });

  String get accountScope => _scope;
  @override
  AuthState get current => _current;
  @override
  Stream<AuthState> get changes => _changes.stream;

  void _emit(AuthState state) {
    if (_disposed) return;
    _current = state;
    _changes.add(state);
  }

  Future<void> _credentialOperation(Future<void> Function() action) {
    final task = _credentialQueue.then((_) => action());
    _credentialQueue = task.then<void>(
      (_) {},
      onError: (Object _, StackTrace stackTrace) {},
    );
    return task;
  }

  @override
  Future<void> restore() async {
    final generation = ++_generation;
    _renewal.reset();
    requests.advanceSession();
    api.cookieJar.clear();
    _appCredentials = null;
    _scope = 'guest';
    _emit(const AuthState(status: AuthStatus.restoring));
    try {
      await _credentialQueue;
      if (generation != _generation) return;
      final saved = await credentials.read();
      if (generation != _generation) return;
      if (saved == null) {
        _emit(const AuthState());
        return;
      }
      final Object? decoded = jsonDecode(saved);
      if (decoded is! Map<String, Object?> ||
          !const {1, 2, 3}.contains(decoded['version']) ||
          decoded['cookies'] is! Map<String, Object?> ||
          decoded['mid'] is! String) {
        throw const FormatException('Invalid secure session');
      }
      api.cookieJar.restoreFromSecureStorage(
        decoded['cookies'] as Map<String, Object?>,
        now: _clock(),
      );
      final app = decoded['app'];
      if (app != null) {
        if (app is! Map<String, Object?> ||
            app['mid'] != decoded['mid'] ||
            app['accessToken'] is! String ||
            (app['accessToken'] as String).isEmpty ||
            (app['accessToken'] as String).length > 4096 ||
            app['expiresAtMillis'] is! int ||
            (app['expiresAtMillis'] as int) < 0 ||
            (app['expiresAtMillis'] as int) > 8640000000000000 ||
            app['buvid'] is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{16,128}$')
                .hasMatch(app['buvid'] as String) ||
            (app['refreshToken'] != null &&
                (app['refreshToken'] is! String ||
                    (app['refreshToken'] as String).length > 4096))) {
          throw const FormatException('Invalid App session');
        }
        final hasProfile = decoded['version'] == 3;
        final kind = hasProfile
            ? AppClientKind.values
                  .where((k) => k.name == app['clientKind'])
                  .firstOrNull
            : null;
        _renewal.pending = app['refreshPending'] == true;
        _appCredentials = AppSessionCredentials(
          mid: app['mid'] as String,
          clientKind: kind,
          accessToken: app['accessToken'] as String,
          expiresAt: DateTime.fromMillisecondsSinceEpoch(
            app['expiresAtMillis'] as int,
          ),
          buvid: app['buvid'] as String,
          refreshToken: app['refreshToken'] as String?,
          // Unknown v3 profiles cannot be used as phone grants. Keep the
          // Web login and block legacy authorization fallback and renewal.
          invalid: app['invalid'] == true || (hasProfile && kind == null),
        );
      }
      final name = decoded['name'] is String
          ? decoded['name'] as String
          : '哔哩哔哩用户';
      try {
        final nav = await requests.run(
          (context) => api.getNav(context: context),
        );
        if (generation != _generation) return;
        if (!nav.isLogin || nav.mid == null || nav.mid != decoded['mid']) {
          _scope = 'user:${decoded['mid']}';
          await signOut();
          return;
        }
        _scope = 'user:${nav.mid}';
        _emit(
          AuthState(
            status: AuthStatus.signedIn,
            userName: nav.name ?? name,
            avatarUrl: nav.avatarUrl,
            mid: nav.mid,
            isVip: nav.isVip,
            appSessionAvailable: _hasApp,
            appClientKind: _appCredentials?.clientKind,
            message: _renewal.warning,
          ),
        );
        unawaited(checkAppSession());
      } on AppFailure catch (error) {
        if (generation != _generation) return;
        if (error.kind == AppFailureKind.authentication) {
          _scope = 'user:${decoded['mid']}';
          await signOut();
          return;
        }
        if (error.kind == AppFailureKind.network ||
            error.kind == AppFailureKind.timeout) {
          // Preserve encrypted credentials only when validation is unreachable.
          _scope = 'user:${decoded['mid']}';
          _emit(
            AuthState(
              status: AuthStatus.signedIn,
              userName: name,
              mid: decoded['mid'] as String,
              avatarUrl: decoded['avatarUrl'] is String
                  ? Uri.tryParse(decoded['avatarUrl'] as String)
                  : null,
              message: '已恢复本地会话，联网后将重新验证权限',
              appSessionAvailable: _hasApp,
              appClientKind: _appCredentials?.clientKind,
            ),
          );
          _renewal.schedule(retry: true);
          return;
        }
        api.cookieJar.clear();
        _emit(const AuthState(message: '暂时无法验证本地会话，请稍后重试'));
      }
    } catch (_) {
      if (generation != _generation) return;
      api.cookieJar.clear();
      _scope = 'guest';
      _emit(const AuthState(message: '无法读取安全存储，已使用游客模式；登录信息未写入普通文件'));
    }
  }

  @override
  void setQrPollingPaused(bool paused) {
    if (paused) {
      if (_current.qrUri != null) _qrResume ??= Completer<void>();
    } else {
      _qrResume?.complete();
      _qrResume = null;
    }
  }

  @override
  Future<void> signIn({
    AppClientKind clientKind = AppClientKind.androidPhone,
  }) async {
    if (_current.isSignedIn || _current.isBusy) return;
    cancelSignIn();
    final generation = ++_generation;
    final cancellation = ApiCancellation();
    _loginCancellation = cancellation;
    final client = _loginClientFactory();
    final deadline = _clock().add(const Duration(minutes: 3));
    final context = ApiRequestContext(
      cancellation: cancellation,
      deadline: deadline,
    );
    _emit(const AuthState(status: AuthStatus.creatingQr));
    try {
      final device = await loadAppDevice?.call() ?? _fallbackDevice;
      if (generation != _generation) return;
      final passport = AppPassportClient(
        client,
        profile: clientKind.apiProfile,
        clock: _clock,
      );
      final qr = await passport.generate(buvid: device, context: context);
      if (generation != _generation) return;
      _emit(AuthState(status: AuthStatus.waitingScan, qrUri: qr.url));
      while (generation == _generation && _clock().isBefore(deadline)) {
        await Future.any([
          Future<void>.delayed(pollInterval),
          cancellation.whenCancelled,
        ]);
        if (generation != _generation || cancellation.isCancelled) return;
        if (_qrResume case final resume?) {
          try {
            await resume.future.timeout(deadline.difference(_clock()));
          } on TimeoutException {
            break;
          }
          if (generation != _generation || cancellation.isCancelled) return;
        }
        if (!_clock().isBefore(deadline)) break;
        final result = await passport.poll(
          buvid: device,
          authCode: qr.authCode,
          context: context,
        );
        if (generation != _generation) return;
        switch (result.status) {
          case ApiQrStatus.waitingScan:
            break;
          case ApiQrStatus.waitingConfirm:
            _emit(AuthState(status: AuthStatus.waitingConfirm, qrUri: qr.url));
          case ApiQrStatus.expired:
            _emit(
              const AuthState(
                status: AuthStatus.expired,
                message: '二维码已过期，请刷新',
              ),
            );
            return;
          case ApiQrStatus.confirmed:
            final app = result.credentials;
            if (app == null || result.cookies.isEmpty) {
              throw const ApiFailure(
                ApiFailureCategory.protocol,
                'unified_login',
              );
            }
            _installCookies(client, result.cookies);
            await _completeLogin(
              client,
              context,
              generation,
              app: app,
              clientKind: clientKind,
              device: device,
            );
            return;
        }
      }
      if (generation == _generation) {
        _emit(
          const AuthState(status: AuthStatus.expired, message: '二维码已过期，请刷新'),
        );
      }
    } on ApiFailure catch (error) {
      if (generation == _generation &&
          error.category != ApiFailureCategory.cancelled) {
        _emit(
          AuthState(
            status: AuthStatus.failed,
            message: mapApiFailure(error).message,
          ),
        );
      }
    } catch (_) {
      if (generation == _generation) {
        _emit(
          const AuthState(
            status: AuthStatus.failed,
            message: '登录未完成，请重试；无法安全保存凭据时不会保留登录',
          ),
        );
      }
    } finally {
      cancellation.cancel();
      client.close();
      if (generation == _generation) {
        setQrPollingPaused(false);
        _loginCancellation = null;
      }
    }
  }

  void _installCookies(BiliApiClient client, List<ApiLoginCookie> cookies) {
    client.cookieJar.restoreFromSecureStorage({
      'version': 1,
      'cookies': [
        for (final cookie in cookies)
          {
            'name': cookie.name,
            'value': cookie.value,
            'domain': cookie.domain,
            'path': cookie.path,
            'hostOnly': false,
            'secure': cookie.secure,
            'expiresUtc': cookie.expires?.toUtc().toIso8601String(),
          },
      ],
    }, now: _clock());
  }

  Future<void> _completeLogin(
    BiliApiClient client,
    ApiRequestContext context,
    int generation, {
    required ApiAppCredentials app,
    required AppClientKind clientKind,
    required String device,
  }) async {
    final nav = await client.getNav(context: context);
    if (generation != _generation) return;
    if (!nav.isLogin ||
        nav.mid == null ||
        client.cookieJar.headerFor(Uri.https('api.bilibili.com', '/')) ==
            null) {
      throw const ApiFailure(
        ApiFailureCategory.authentication,
        'login_validate',
      );
    }
    if (app.mid != nav.mid || !app.expiresAt.isAfter(_clock())) {
      throw const ApiFailure(
        ApiFailureCategory.authentication,
        'unified_login',
      );
    }
    final appCredentials = AppSessionCredentials(
      mid: app.mid,
      clientKind: clientKind,
      accessToken: app.accessToken,
      refreshToken: app.refreshToken,
      expiresAt: app.expiresAt,
      buvid: device,
    );
    final snapshot = client.cookieJar.exportForSecureStorage();
    // Keep secure write, account cleanup and promotion in one queue operation.
    // A cancelled cleanup must roll back before a newer login can write.
    await _credentialOperation(() async {
      if (generation != _generation) return;
      final oldSaved = _current.isSignedIn ? await credentials.read() : null;
      final oldScope = _scope;
      Future<void> rollback() async {
        if (oldSaved != null && _current.isSignedIn && _scope == oldScope) {
          await credentials.write(oldSaved);
        } else {
          await credentials.delete();
        }
      }

      if (generation != _generation) return;
      try {
        await _writeSession(
          appCredentials,
          name: nav.name,
          avatar: nav.avatarUrl,
          cookies: snapshot,
        );
        if (generation != _generation) {
          await rollback();
          return;
        }
        requests.advanceSession();
        await onSessionChanged(oldScope);
        if (generation != _generation) {
          await rollback();
          return;
        }
        api.cookieJar.restoreFromSecureStorage(snapshot, now: _clock());
        _scope = 'user:${nav.mid}';
        _renewal.reset();
        _appCredentials = appCredentials;
        _emit(
          AuthState(
            status: AuthStatus.signedIn,
            userName: nav.name ?? '哔哩哔哩用户',
            avatarUrl: nav.avatarUrl,
            mid: nav.mid,
            isVip: nav.isVip,
            appSessionAvailable: _hasApp,
            appClientKind: _appCredentials?.clientKind,
          ),
        );
        _renewal.schedule();
      } catch (_) {
        // A storage implementation may fail after a partial secure write.
        if (generation == _generation) {
          requests.advanceSession();
          api.cookieJar.clear();
          _scope = 'guest';
          _appCredentials = null;
        }
        await credentials.delete();
        rethrow;
      }
    });
  }

  Future<void> _writeSession(
    AppSessionCredentials value, {
    required String? name,
    required Uri? avatar,
    required Map<String, Object?> cookies,
    bool refreshPending = false,
  }) async {
    final snapshot = jsonEncode({
      'version': value.clientKind == null ? 2 : 3,
      'mid': value.mid,
      'name': name,
      'avatarUrl': avatar?.toString(),
      'cookies': cookies,
      'app': {
        'mid': value.mid,
        'clientKind': ?value.clientKind?.name,
        'accessToken': value.accessToken,
        'refreshToken': value.refreshToken,
        'expiresAtMillis': value.expiresAt.millisecondsSinceEpoch,
        'buvid': value.buvid,
        'invalid': value.invalid,
        if (refreshPending) 'refreshPending': true,
      },
    });
    try {
      await credentials.write(snapshot);
    } catch (_) {
      // Secure storage exceptions may include platform-specific details.
      throw const ApiFailure(
        ApiFailureCategory.unavailable,
        'app_token_storage',
      );
    }
  }

  @override
  Future<void> invalidateAppCredentials(AppSessionCredentials expected) async {
    if (!identical(_appCredentials, expected)) return;
    _renewal.reset();
    final invalid = AppSessionCredentials(
      mid: expected.mid,
      clientKind: expected.clientKind,
      accessToken: expected.accessToken,
      refreshToken: expected.refreshToken,
      expiresAt: expected.expiresAt,
      buvid: expected.buvid,
      invalid: true,
    );
    _appCredentials = invalid;
    final generation = _generation;
    _emit(
      AuthState(
        status: _current.status,
        appClientKind: invalid.clientKind,
        mid: _current.mid,
        userName: _current.userName,
        avatarUrl: _current.avatarUrl,
        isVip: _current.isVip,
        message: _renewal.warning,
      ),
    );
    await _credentialOperation(() async {
      if (generation != _generation ||
          !identical(_appCredentials, invalid) ||
          !_current.isSignedIn) {
        return;
      }
      await _writeSession(
        invalid,
        name: _current.userName,
        avatar: _current.avatarUrl,
        cookies: api.cookieJar.exportForSecureStorage(),
      );
    });
  }

  @override
  void cancelSignIn() {
    _generation++;
    setQrPollingPaused(false);
    _loginCancellation?.cancel();
    _loginCancellation = null;
    _passwordSms?.close();
    _passwordSms = null;
    if (!_current.isSignedIn) _emit(const AuthState());
  }

  @override
  Future<void> signOut() async {
    _renewal.reset();
    cancelSignIn();
    requests.advanceSession();
    final oldScope = _scope;
    _scope = 'guest';
    _appCredentials = null;
    api.cookieJar.clear();
    _emit(const AuthState());
    var cleanupFailed = false;
    try {
      await onSessionChanged(oldScope);
    } catch (_) {
      cleanupFailed = true;
    }
    try {
      await _credentialOperation(credentials.delete);
      if (cleanupFailed) {
        _emit(const AuthState(message: '已退出登录，但部分会话资源清理失败，请重试'));
      }
    } catch (_) {
      _emit(const AuthState(message: '本次会话已退出，但系统凭据删除失败，请重试退出后再关闭应用'));
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _renewal.reset();
    cancelSignIn();
    await _credentialQueue;
    await _changes.close();
  }
}

final class _PasswordSmsContext {
  _PasswordSmsContext(
    this.attempt,
    this.generation,
    this.client,
    this.protocol,
    this.cancellation,
    this.deadline,
  );
  final PasswordSmsLoginAttempt attempt;
  final int generation;
  final BiliApiClient client;
  final PasswordSmsLoginClient protocol;
  final ApiCancellation cancellation;
  final DateTime deadline;
  bool busy = false, captchaRefreshable = false;
  int captchaRefreshes = 0;
  String? device, phone, countryCode, smsKey, maskedPhone;
  Uri? verification;
  ApiLoginCaptcha? captcha;
  void close() {
    cancellation.cancel();
    client.cookieJar.clear();
    client.close();
  }
}
