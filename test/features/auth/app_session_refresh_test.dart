import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/storage/credential_store.dart';
import 'package:bilisail/features/auth/data/session_repository.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _device = 'fixture_device_0123456789';
const _nav = '/x/web-interface/nav';
const _info = '/x/passport-login/oauth2/info';
const _timestamp = '/x/passport-login/timestamp';
const _refresh = '/x/passport-login/oauth2/refresh_token';
const _confirm = '/x/passport-login/confirm/refresh';

void main() {
  late DateTime now;
  late _Storage store;
  late _Server server;
  late SessionRepository session;
  late int transitions;
  String? cookie() => session.api.cookieJar.headerFor(
    Uri.https('api.bilibili.com', '/'),
    now: now,
  );
  void seed({
    bool hd = false,
    bool invalid = false,
    bool refreshable = true,
    String mid = '42',
    Duration remaining = const Duration(days: 30),
  }) {
    final jar = ApiCookieJar()
      ..receive(Uri.https('passport.bilibili.com', '/'), [
        'SESSDATA=before; Domain=.bilibili.com; Path=/; Secure',
        'bili_jct=before; Domain=.bilibili.com; Path=/; Secure',
      ]);
    store.value = jsonEncode({
      'version': hd ? 3 : 2,
      'mid': mid,
      'cookies': jar.exportForSecureStorage(),
      'app': {
        if (hd) 'clientKind': 'androidHd',
        'mid': mid,
        'buvid': _device,
        'accessToken': 'old-app',
        if (refreshable) 'refreshToken': 'old-refresh',
        'expiresAtMillis': now.add(remaining).millisecondsSinceEpoch,
        'invalid': invalid,
      },
    });
  }

  Future<void> restore() async {
    await session.restore();
    await session.checkAppSession();
  }

  SessionRepository createSession() {
    final requests = ApiRequests();
    return SessionRepository(
      api: BiliApiClient(
        transport: server,
        sessionProvider: requests,
        clock: () => now,
      ),
      requests: requests,
      clock: () => now,
      credentials: store,
      loginClientFactory: () =>
          BiliApiClient(transport: server, clock: () => now),
      onSessionChanged: (_) async {
        transitions++;
      },
    );
  }

  setUp(() {
    now = DateTime.now().subtract(const Duration(days: 10));
    transitions = 0;
    store = _Storage();
    server = _Server();
    session = createSession();
    seed();
  });
  tearDown(() async {
    await session.dispose();
    session.api.close();
  });

  test(
    'all four Passport calls and both credential writes preserve HD',
    () async {
      seed(hd: true);
      server.before = (path) async {
        if (path == _refresh || path == _confirm) {
          expect(store.app['clientKind'], 'androidHd');
        }
      };
      await restore();
      expect(server.appClients, List.filled(4, 'android_hd'));
      expect(store.app['accessToken'], 'new-app');
      expect(store.app['clientKind'], 'androidHd');
      expect(session.current.appClientKind, AppClientKind.androidHd);
      expect(session.appCredentials?.clientKind, AppClientKind.androidHd);
      await session.invalidateAppCredentials(session.appCredentials!);
      expect(store.app['clientKind'], 'androidHd');
      expect(store.app['invalid'], isTrue);
      expect(session.current.appClientKind, AppClientKind.androidHd);
    },
  );

  test(
    'startup, resume and authorization failures join one rotation',
    () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final observations = <Object?>[];
      server.before = (path) async {
        if (path == _refresh) {
          observations.add(store.app['refreshPending']);
          started.complete();
          await gate.future;
        } else if (path == _nav && server.paths.length > 1) {
          observations.add(cookie());
          observations.add(store.app['accessToken']);
        } else if (path == _confirm) {
          observations.add(cookie());
          observations.add(store.app['accessToken']);
          observations.add(session.appCredentials?.accessToken);
        }
      };
      await session.restore();
      final epoch = session.requests.sessionEpoch;
      await started.future;
      final first = session.checkAppSession();
      session.appAuthorizationRejected('old-app');
      expect(session.checkAppSession(), same(first));
      gate.complete();
      await first;
      expect(server.paths, [_nav, _info, _timestamp, _refresh, _nav, _confirm]);
      expect(server.webCookies.last, contains('SESSDATA=after'));
      expect(observations, [
        true,
        contains('SESSDATA=before'),
        'old-app',
        contains('SESSDATA=after'),
        'new-app',
        'new-app',
      ]);
      expect(store.writes, 2);
      expect(store.app['refreshPending'], isNull);
      expect(store.app['refreshToken'], 'new-refresh');
      expect(session.appCredentials?.buvid, _device);
      expect(
        session.appCredentials?.expiresAt,
        now.add(const Duration(days: 90)),
      );
      expect(session.current.message, isNull);
      expect(session.accountScope, 'user:42');
      expect(session.requests.sessionEpoch, epoch);
      expect(transitions, 0);
      now = now.add(const Duration(minutes: 10));
      session.appAuthorizationRejected('old-app');
      await session.checkAppSession();
      expect(server.paths, hasLength(6));
      server.before = null;
      server.refresh = false;
      await restore();
      expect(server.webCookies.last, contains('SESSDATA=after'));
      expect(server.inspectedTokens, ['old-app', 'new-app']);
    },
  );

  test(
    'Passport decides whether an expired App grant can be renewed',
    () async {
      seed(remaining: const Duration(minutes: -1));
      await restore();
      expect(session.current.appSessionAvailable, isTrue);
      expect(session.current.message, isNull);
      expect(store.app['accessToken'], 'new-app');
    },
  );

  test(
    'foreground and rejected credentials respect the check intervals',
    () async {
      server.refresh = false;
      await restore();
      now = now.add(const Duration(minutes: 4));
      session.appAuthorizationRejected('old-app');
      await session.checkAppSession();
      expect(server.inspectedTokens, hasLength(1));
      now = now.add(const Duration(minutes: 1));
      session.appAuthorizationRejected('old-app');
      await session.checkAppSession();
      expect(server.inspectedTokens, hasLength(2));
      now = now.add(const Duration(hours: 6));
      await session.checkAppSession();
      expect(server.inspectedTokens, hasLength(3));
      expect(store.writes, 0);
      expect(session.current.appSessionAvailable, isTrue);
    },
  );

  testWidgets('scheduled checks run without a resume and stop at logout', (
    tester,
  ) async {
    // Keep the credential queue and all of its futures in the test clock zone.
    final timed = createSession();
    try {
      server.refresh = false;
      await timed.restore();
      await timed.checkAppSession();
      const interval = Duration(hours: 6);
      now = now.add(interval);
      await tester.pump(interval);
      expect(server.inspectedTokens, hasLength(2));
      await timed.signOut();
      now = now.add(interval);
      await tester.pump(interval);
      expect(server.inspectedTokens, hasLength(2));
    } finally {
      await timed.dispose();
      timed.api.close();
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('the final day is checked hourly and expiry stops App use', () async {
    server.refresh = false;
    seed(remaining: const Duration(hours: 2));
    await restore();
    for (var i = 1; i <= 2; i++) {
      now = now.add(const Duration(hours: 1));
      await session.checkAppSession();
      expect(server.inspectedTokens, hasLength(i + 1));
    }
    expect(session.current.appSessionAvailable, isFalse);
    expect(session.current.isSignedIn, isTrue);
    expect(store.writes, 0);
  });

  test('explicit 61000 disables only App access across restart', () async {
    server.infoCode = 61000;
    await restore();
    expect(store.app['invalid'], isTrue);
    expect(session.current.message, contains('重新登录'));
    await restore();
    expect(session.current.isSignedIn, isTrue);
    expect(session.current.appSessionAvailable, isFalse);
    expect(cookie(), contains('SESSDATA=before'));
    expect(server.paths, [_nav, _info, _nav]);
  });

  test('missing refresh token and revoked grants never use Passport', () async {
    seed(refreshable: false);
    await restore();
    expect(session.current.appSessionAvailable, isTrue);
    seed(invalid: true);
    await restore();
    expect(server.paths, [_nav, _nav]);
    expect(store.writes, 0);
  });

  test('transient failure leaves both identities and backs off', () async {
    server.infoCode = -500;
    await restore();
    expect(session.current.appSessionAvailable, isTrue);
    expect(store.writes, 0);
    now = now.add(const Duration(minutes: 10));
    session.appAuthorizationRejected('old-app');
    await session.checkAppSession();
    expect(server.inspectedTokens, hasLength(1));
    now = now.add(const Duration(minutes: 5));
    server.infoCode = 0;
    await session.checkAppSession();
    expect(store.app['accessToken'], 'new-app');
  });

  test(
    'definite refresh rejection clears pending and keeps the old pair',
    () async {
      server.refreshCode = -400;
      await restore();
      expect(store.app['refreshPending'], isNull);
      expect(session.appCredentials?.accessToken, 'old-app');
      expect(cookie(), contains('SESSDATA=before'));
      expect(server.paths, [_nav, _info, _timestamp, _refresh]);
      expect(session.current.message, isNull);
    },
  );

  for (final fault in [
    'lost reply',
    'wrong nav',
    'wrong cookie',
    'write failure',
  ]) {
    test(
      '$fault keeps the previous session without replay across restart',
      () async {
        switch (fault) {
          case 'lost reply':
            server.timeoutOn = _refresh;
          case 'wrong nav':
            server.candidateMid = 7;
          case 'wrong cookie':
            server.cookieMid = '7';
          case 'write failure':
            store.failAt = 2;
        }
        await restore();
        expect(store.app['refreshPending'], isTrue);
        expect(session.appCredentials?.accessToken, 'old-app');
        expect(session.current.message, contains('未确认'));
        expect(cookie(), contains('SESSDATA=before'));
        now = now.add(const Duration(days: 1));
        await restore();
        session.appAuthorizationRejected('old-app');
        await session.checkAppSession();
        expect(session.current.isSignedIn, isTrue);
        expect(server.paths.where((path) => path == _refresh), hasLength(1));
        expect(server.paths, isNot(contains(_confirm)));
        expect(store.app['accessToken'], 'old-app');
      },
    );
  }

  test(
    'a failed preflight save prevents submission and permits a later check',
    () async {
      store.failAt = 1;
      await restore();
      expect(server.paths, [_nav, _info, _timestamp]);
      expect(session.current.appSessionAvailable, isTrue);
      now = now.add(const Duration(minutes: 15));
      await session.checkAppSession();
      expect(store.app['accessToken'], 'new-app');
    },
  );

  test(
    'confirmation timeout does not revert or resubmit either grant',
    () async {
      server.timeoutOn = _confirm;
      await restore();
      await session.checkAppSession();
      expect(server.paths, [_nav, _info, _timestamp, _refresh, _nav, _confirm]);
      expect(session.current.message, isNull);
      expect(session.appCredentials?.accessToken, 'new-app');
      expect(store.app['refreshToken'], 'new-refresh');
      expect(cookie(), contains('SESSDATA=after'));
    },
  );

  test(
    'a late refresh cannot overwrite a different restored account',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      server.before = (path) async {
        if (path == _refresh) {
          started.complete();
          await gate.future;
        }
      };
      await session.restore();
      final check = session.checkAppSession();
      await started.future;
      await session.signOut();
      seed(mid: '7', refreshable: false);
      server.originalMid = 7;
      await restore();
      gate.complete();
      await check;
      expect(session.accountScope, 'user:7');
      expect(store.app['mid'], '7');
      expect(cookie(), contains('SESSDATA=before'));
      expect(server.paths, isNot(contains(_confirm)));
    },
  );

  for (final block in [_info, _refresh, _nav, 'save']) {
    test('sign-out cancels promotion during $block', () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      Future<void> pause() async {
        started.complete();
        await gate.future;
      }

      server.before = (path) async {
        if (path == block && server.paths.length > 1) await pause();
      };
      if (block == 'save') store.beforeReplacement = pause;
      await session.restore();
      final check = session.checkAppSession();
      await started.future;
      final logout = session.signOut();
      gate.complete();
      await Future.wait([check, logout]);
      expect(session.current.isSignedIn, isFalse);
      expect(session.appCredentials, isNull);
      expect(store.value, isNull);
      expect(cookie(), isNull);
      expect(server.paths, isNot(contains(_confirm)));
    });
  }
}

final class _Storage implements CredentialStore {
  String? value;
  int writes = 0;
  int? failAt;
  Future<void> Function()? beforeReplacement;
  Map<String, Object?> get app =>
      (jsonDecode(value!) as Map<String, Object?>)['app']
          as Map<String, Object?>;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async {
    writes++;
    if (writes == failAt) throw StateError('fixture storage unavailable');
    if (writes == 2) await beforeReplacement?.call();
    this.value = value;
  }

  @override
  Future<void> delete() async {
    value = null;
  }
}

final class _Server implements ApiTransport, ApiFormTransport {
  final paths = <String>[];
  final appClients = <String?>[];
  final webCookies = <String?>[];
  final inspectedTokens = <String?>[];
  Future<void> Function(String path)? before;
  String? timeoutOn;
  bool refresh = true;
  int originalMid = 42, candidateMid = 42, infoCode = 0, refreshCode = 0;
  String cookieMid = '42';
  ApiHttpResponse reply(Object? data, {int code = 0}) => ApiHttpResponse(
    200,
    Uint8List.fromList(utf8.encode(jsonEncode({'code': code, 'data': data}))),
    const {},
  );
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    paths.add(uri.path);
    if (uri.path != _nav) appClients.add(headers['app-key']);
    await before?.call(uri.path);
    switch (uri.path) {
      case _nav:
        final cookies = headers['Cookie'];
        webCookies.add(cookies);
        return reply({
          'isLogin': true,
          'mid': cookies?.contains('SESSDATA=after') == true
              ? candidateMid
              : originalMid,
          'uname': 'fixture',
        });
      case _info:
        inspectedTokens.add(uri.queryParameters['access_key']);
        return reply({'mid': 42, 'refresh': refresh}, code: infoCode);
      case _timestamp:
        return reply({'timestamp': 1234567890});
      default:
        throw StateError('Unexpected GET');
    }
  }

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    paths.add(uri.path);
    if (uri.path != _nav) appClients.add(headers['app-key']);
    await before?.call(uri.path);
    if (uri.path == timeoutOn) throw TimeoutException('fixture');
    if (uri.path == _confirm) return reply(null);
    if (uri.path != _refresh) throw StateError('Unexpected POST');
    return reply({
      'status': 0,
      'token_info': {
        'mid': 42,
        'access_token': 'new-app',
        'refresh_token': 'new-refresh',
        'expires_in': 90 * 86400,
      },
      'cookie_info': {
        'cookies': [
          {'name': 'SESSDATA', 'value': 'after'},
          {'name': 'bili_jct', 'value': 'after'},
          {'name': 'DedeUserID', 'value': cookieMid},
        ],
      },
    }, code: refreshCode);
  }
}
