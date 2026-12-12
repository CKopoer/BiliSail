import 'package:bili_api/bili_api.dart';
import 'package:bili_api/src/app_profile.dart';
import 'package:test/test.dart';

import 'message_client_test.dart' show Transport, cookies, response;

const _device = 'fixture_device_0123456789';
const _context = ApiRequestContext();
const _token = {
  'mid': 42,
  'access_token': 'new-app',
  'refresh_token': 'new-refresh',
  'expires_in': 86400,
};
const _cookieInfo = {
  'cookies': [
    {'name': 'SESSDATA', 'value': 'fixture-session'},
  ],
};
void main() {
  final now = DateTime.utc(2026, 12, 12);
  late Transport transport;
  late BiliApiClient api;
  late AppPassportClient passport;
  setUp(() {
    transport = Transport();
    api = BiliApiClient(
      transport: transport,
      cookieJar: cookies(),
      clock: () => now,
    );
    passport = AppPassportClient(api, clock: () => now);
  });
  tearDown(() => api.close());

  Future<bool> check() => passport.needsRefresh(
    mid: '42',
    accessToken: 'old-app',
    buvid: _device,
    context: _context,
  );
  Future<({ApiAppCredentials credentials, List<ApiLoginCookie> cookies})>
  rotate() => passport.refresh(
    mid: '42',
    accessToken: 'old-app',
    refreshToken: 'old-refresh',
    buvid: _device,
    timestamp: 1234567890,
    context: _context,
  );

  void verify(String path, {bool post = false}) {
    final uri = transport.uri!;
    expect(uri.scheme, 'https');
    expect(uri.host, 'passport.bilibili.com');
    expect(uri.path, '/x/passport-login/$path');
    expect(uri.hasQuery, !post);
    final params = post ? transport.fields : uri.queryParameters;
    expect(params, AndroidPhoneProfile.sign(params, now));
    expect(params['mobi_app'], 'android');
    expect(params['local_id'], _device);
    expect(transport.headers['buvid'], _device);
    expect(transport.headers['User-Agent'], contains('mobi_app/android '));
    expect(
      transport.headers.keys.map((name) => name.toLowerCase()),
      isNot(contains('cookie')),
    );
  }

  test(
    'signed Passport reads, refresh and confirmation bind the correct grants',
    () async {
      transport.getResult = response({
        'mid': 42,
        'access_token': 'old-app',
        'refresh': true,
      });
      expect(await check(), isTrue);
      verify('oauth2/info');
      expect(
        transport.uri!.queryParameters,
        containsPair('access_key', 'old-app'),
      );
      expect(
        transport.uri!.queryParameters,
        containsPair('from_access_key', 'old-app'),
      );
      expect(transport.uri!.queryParameters, isNot(contains('refresh_token')));
      transport.getResult = response({'timestamp': 1234567890});
      expect(
        await passport.serverTimestamp(buvid: _device, context: _context),
        1234567890,
      );
      verify('timestamp');
      expect(transport.uri!.queryParameters, isNot(contains('access_key')));
      transport.postResult = response({
        'status': 0,
        'token_info': _token,
        'cookie_info': _cookieInfo,
      });
      final grant = await rotate();
      verify('oauth2/refresh_token', post: true);
      expect(transport.fields['access_key'], 'old-app');
      expect(transport.fields['from_access_key'], 'old-app');
      expect(transport.fields['refresh_token'], 'old-refresh');
      expect(transport.fields['sts'], '1234567890');
      expect(grant.credentials.expiresAt, now.add(const Duration(days: 1)));
      expect(grant.credentials.refreshToken, 'new-refresh');
      transport.postResult = response(null);
      await passport.confirmRefresh(
        oldAccessToken: 'old-app',
        oldRefreshToken: 'old-refresh',
        current: grant.credentials,
        session: grant.cookies.single.value,
        buvid: _device,
        timestamp: 1234567890,
        context: _context,
      );
      verify('confirm/refresh', post: true);
      expect(transport.fields['access_key'], 'old-app');
      expect(transport.fields['refresh_token'], 'old-refresh');
      expect(transport.fields['from_access_key'], 'new-app');
      expect(transport.fields['session'], 'fixture-session');
      expect(transport.fields['mid'], '42');
      expect(transport.fields['sts'], '1234567890');
      expect(transport.fields['revoke_api'], 'REFRESH_CONFIRM_REVOKE');
      expect(transport.posts, 2);
      expect(transport.gets, 2);
    },
  );

  final protocol = throwsA(
    isA<ApiFailure>().having(
      (e) => e.category,
      'category',
      ApiFailureCategory.protocol,
    ),
  );
  test(
    'mismatched or ambiguous authorization and invalid clock fail closed',
    () async {
      for (final info in [
        {'mid': 7, 'refresh': true},
        {'mid': 42, 'refresh': true, 'access_token': 'other'},
        {'mid': 42, 'refresh': 'unknown'},
        {'mid': 42},
      ]) {
        transport.getResult = response(info);
        await expectLater(check(), protocol);
      }
      transport.getResult = response({'timestamp': 0});
      await expectLater(
        passport.serverTimestamp(buvid: _device, context: _context),
        protocol,
      );
      expect(transport.posts, 0);
    },
  );

  test(
    'a successful envelope must contain a usable replacement for this account',
    () async {
      for (final data in [
        {'status': 1, 'token_info': _token, 'cookie_info': _cookieInfo},
        {'token_info': _token},
        for (final patch in [
          {'mid': 7},
          {'access_token': 'old-app'},
          {'access_token': 'invalid token'},
          {'refresh_token': null},
          {'expires_in': 0},
        ])
          {
            'token_info': {..._token, ...patch},
            'cookie_info': _cookieInfo,
          },
      ]) {
        transport.postResult = response(data);
        await expectLater(rotate(), protocol);
      }
      expect(transport.posts, 7);
      expect(transport.gets, 0);
    },
  );

  test(
    'no replay or redirect on a refresh write, cooldown applies to subsequent calls',
    () async {
      for (final code in [302, 503, 429]) {
        transport.postResult = response(null, status: code);
        await expectLater(
          rotate(),
          throwsA(
            isA<ApiFailure>().having((e) => e.httpStatus, 'status', code),
          ),
        );
      }
      await expectLater(
        rotate(),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.rateLimited,
          ),
        ),
      );
      expect(transport.posts, 3);
      expect(transport.gets, 0);
      await expectLater(
        api.requestAppJson(
          '/x/passport-login/oauth2/other',
          {},
          endpoint: 'unknown',
          buvid: _device,
        ),
        throwsArgumentError,
      );
    },
  );
}
