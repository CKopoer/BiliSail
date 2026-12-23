import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/domain/app_session_credentials.dart';
import 'package:bilisail/features/video/data/api_video_actions_repository.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _target = (id: VideoId('BV1234567890'), aid: '42');
const _proof = (challenge: 'solved', validate: 'result', seccode: 'proof');
const _coin = '/x/web-interface/coin/add';
const _triple = '/x/web-interface/archive/like/triple';
const _appCoin = '/x/v2/view/coin/add';
const _appTriple = '/x/v2/view/like/triple';
const _register = '/x/gaia-vgate/v1/register';
const _validate = '/x/gaia-vgate/v1/validate';
const _challenge = {
  'decisions': ['captcha'],
  'grisk_id': 'fixture-risk-id',
  'decision_ctx': 'fixture-context',
};

void main() {
  test('App triple at the coin limit acknowledges all actions without adding coins', () async {
    final transport = _Transport();
    final result =
        await _repository(
          transport,
          ApiRequests(),
          app: _appCredential(),
        ).triple(
          _target,
          RequestCancellation(),
          solveCaptcha: (_, _, _) async => fail('Unexpected Web verification'),
        );
    expect(transport.paths, [_appTriple]);
    expect(transport.posts.single.fields['aid'], '42');
    expect(result, (liked: true, coinsAdded: 0, favorited: true));
  });

  test('Web-only triple preserves the target through verification', () async {
    final transport = _Transport();
    final result = await _repository(transport, ApiRequests()).triple(
      _target,
      RequestCancellation(),
      solveCaptcha: (_, _, _) async => _proof,
    );
    expect(transport.paths, [_triple, _register, _validate, _triple]);
    expect(transport.posts.last.fields, {
      ...transport.posts.first.fields,
      'tk': 'fixture-token',
    });
    expect(transport.posts.last.fields['aid'], '42');
    expect(transport.posts.last.fields, isNot(contains('access_key')));
    expect(result, (liked: true, coinsAdded: 1, favorited: true));
  });

  test('triple cannot submit proof from an old session', () async {
    final transport = _Transport();
    final requests = ApiRequests();
    await expectLater(
      _repository(transport, requests).triple(
        _target,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async {
          requests.advanceSession();
          return _proof;
        },
      ),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    expect(transport.paths, [_triple, _register]);
  });

  for (final (path, app) in [(_appTriple, _appCredential()), (_triple, null)]) {
    test('$path never changes routes or splits an uncertain write', () async {
      final transport = _Transport()
        ..webChallenge = false
        ..finalStatus = 503;
      await expectLater(
        _repository(
          transport,
          ApiRequests(),
          app: app,
        ).triple(_target, RequestCancellation()),
        throwsA(isA<UnknownWriteOutcome>()),
      );
      expect(transport.paths, [path]);
    });

    for (final code in [-403, -404]) {
      test('$path reports triple rejection $code without replay', () async {
        final transport = _Transport()
          ..webChallenge = false
          ..tripleCode = code;
        await expectLater(
          _repository(
            transport,
            ApiRequests(),
            app: app,
          ).triple(_target, RequestCancellation()),
          throwsA(
            isA<AppFailure>().having(
              (error) => error.message,
              'message',
              allOf(contains('三连'), contains('$code'), isNot(contains('观看'))),
            ),
          ),
        );
        expect(transport.paths, [path]);
      });
    }
  }

  test(
    'matching App authorization chooses the App coin route up front',
    () async {
      final transport = _Transport();
      await _repository(transport, ApiRequests(), app: _appCredential()).coin(
        _target,
        2,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => fail('Unexpected Web verification'),
      );
      expect(transport.paths, [_appCoin]);
      expect(transport.posts.single.fields, containsPair('multiply', '2'));
    },
  );

  for (final (name, app) in [
    ('another account', _appCredential(mid: '2')),
    ('expired authorization', _appCredential(expiresAt: _now)),
    ('invalidated authorization', _appCredential(invalid: true)),
  ]) {
    test('$name keeps the Web coin route', () async {
      final transport = _Transport()..webChallenge = false;
      await _repository(
        transport,
        ApiRequests(),
        app: app,
      ).coin(_target, 1, RequestCancellation());
      expect(transport.paths, [_coin]);
    });
    test('$name keeps the Web triple route', () async {
      final transport = _Transport()..webChallenge = false;
      await _repository(
        transport,
        ApiRequests(),
        app: app,
      ).triple(_target, RequestCancellation());
      expect(transport.paths, [_triple]);
    });
  }

  test('App coin business rejection ends the operation', () async {
    final transport = _Transport()..appCode = 34002;
    await expectLater(
      _repository(transport, ApiRequests(), app: _appCredential()).coin(
        _target,
        1,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => fail('Unexpected Web verification'),
      ),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.message,
          'message',
          '不能给自己的稿件投币',
        ),
      ),
    );
    expect(transport.paths, [_appCoin]);
  });

  test('App coin risk rejection ends the operation', () async {
    final transport = _Transport()..appCode = -352;
    await expectLater(
      _repository(transport, ApiRequests(), app: _appCredential()).coin(
        _target,
        1,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => fail('Unexpected Web verification'),
      ),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.rateLimited,
        ),
      ),
    );
    expect(transport.paths, [_appCoin]);
  });

  test('App coin with unknown outcome never resubmits through Web', () async {
    final transport = _Transport()..finalStatus = 503;
    await expectLater(
      _repository(transport, ApiRequests(), app: _appCredential()).coin(
        _target,
        1,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => fail('Unexpected Web verification'),
      ),
      throwsA(isA<UnknownWriteOutcome>()),
    );
    expect(transport.paths, [_appCoin]);
  });

  test('verified coin keeps the original aid and count', () async {
    final transport = _Transport();
    final repo = _repository(transport, ApiRequests());
    await repo.coin(
      _target,
      2,
      RequestCancellation(),
      solveCaptcha: (gt, challenge, _) async {
        expect(transport.paths, [_coin, _register]);
        expect((gt, challenge), ('fixture-gt', 'fixture-challenge'));
        return _proof;
      },
    );
    expect(transport.paths, [_coin, _register, _validate, _coin]);
    expect(transport.posts[0].uri.query, isEmpty);
    expect(jsonDecode(transport.posts[1].fields['json_payload']!), _challenge);
    expect(transport.posts[2].fields, {
      'token': 'fixture-token',
      ..._proofFields,
      'csrf': 'fixture-csrf',
    });
    expect(transport.posts[3].uri.queryParameters, {
      'token': 'fixture-token',
      'gaia_vtoken': 'fixture-token',
    });
    expect(transport.posts[3].fields, {
      ...transport.posts[0].fields,
      'tk': 'fixture-token',
    });
    expect(transport.posts[3].fields['aid'], '42');
    expect(transport.posts[3].fields['multiply'], '2');
  });

  for (final reason in ['dismissed', 'page closed', 'account changed']) {
    test('$reason stops after registration', () async {
      final transport = _Transport();
      final requests = ApiRequests();
      final cancellation = RequestCancellation();
      await expectLater(
        _repository(transport, requests).coin(
          _target,
          1,
          cancellation,
          solveCaptcha: (_, _, _) async {
            if (reason == 'dismissed') return null;
            if (reason == 'page closed') cancellation.cancel();
            if (reason == 'account changed') requests.advanceSession();
            return _proof;
          },
        ),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.cancelled,
          ),
        ),
      );
      expect(transport.paths, [_coin, _register]);
    });
  }

  test('a rejected captcha does not send the verified coin', () async {
    final transport = _Transport()..accepted = false;
    await expectLater(
      _repository(transport, ApiRequests()).coin(
        _target,
        1,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => _proof,
      ),
      throwsA(isA<AppFailure>()),
    );
    expect(transport.paths, [_coin, _register, _validate]);
  });

  test('verified coin with an unknown outcome is never replayed', () async {
    final transport = _Transport()..finalStatus = 503;
    await expectLater(
      _repository(transport, ApiRequests()).coin(
        _target,
        1,
        RequestCancellation(),
        solveCaptcha: (_, _, _) async => _proof,
      ),
      throwsA(isA<UnknownWriteOutcome>()),
    );
    expect(transport.paths, [_coin, _register, _validate, _coin]);
  });
}

const _proofFields = {
  'challenge': 'solved',
  'validate': 'result',
  'seccode': 'proof',
};

final _now = DateTime.utc(2026, 11, 30, 12);

AppSessionCredentials _appCredential({
  String mid = '1',
  DateTime? expiresAt,
  bool invalid = false,
}) => AppSessionCredentials(
  mid: mid,
  accessToken: 'fixture-app-access',
  expiresAt: expiresAt ?? _now.add(const Duration(hours: 1)),
  buvid: 'fixture-device-1234',
  invalid: invalid,
);

ApiVideoActionsRepository _repository(
  _Transport transport,
  ApiRequests requests, {
  AppSessionCredentials? app,
}) => ApiVideoActionsRepository(
  VideoActionsClient(
    BiliApiClient(
      transport: transport,
      sessionProvider: requests,
      cookieJar: ApiCookieJar()
        ..receive(Uri.https('api.bilibili.com', '/'), [
          'SESSDATA=fixture-session; Path=/; Secure',
          'bili_jct=fixture-csrf; Path=/; Secure',
        ]),
    ),
  ),
  requests,
  accountScope: () => 'user:1',
  appCredentials: () => app,
  clock: () => _now,
);

final class _Transport implements ApiTransport, ApiFormTransport {
  final posts = <({Uri uri, Map<String, String> fields})>[];
  List<String> get paths => [for (final post in posts) post.uri.path];
  bool accepted = true;
  bool webChallenge = true;
  int appCode = 0;
  int tripleCode = 0;
  int finalStatus = 200;

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async => throw StateError('Unexpected read');

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts.add((uri: uri, fields: Map.of(fields)));
    if (uri.path == _appCoin || uri.path == _appTriple) {
      expect(uri.host, 'app.bilibili.com');
      expect(headers, isNot(contains('Cookie')));
      expect(fields, containsPair('access_key', 'fixture-app-access'));
      final body = uri.path == _appTriple
          ? {
              'code': tripleCode,
              'data': {'like': true, 'coin': true, 'fav': true, 'multiply': 0},
            }
          : {'code': appCode};
      return ApiHttpResponse(
        finalStatus,
        Uint8List.fromList(utf8.encode(jsonEncode(body))),
        {},
      );
    }
    expect(uri.host, 'api.bilibili.com');
    expect(headers['Cookie'], contains('SESSDATA=fixture-session'));
    expect(fields['csrf'], 'fixture-csrf');
    final isCoinWrite = uri.path == _coin || uri.path == _triple;
    final challengeCoin = webChallenge && isCoinWrite && uri.query.isEmpty;
    final data = switch (uri.path) {
      _coin || _triple when challengeCoin => {'ga_data': _challenge},
      _coin => null,
      _triple => {'like': true, 'coin': true, 'fav': true, 'multiply': 1},
      _register => {
        'token': 'fixture-token',
        'type': 'geetest',
        'geetest': {'gt': 'fixture-gt', 'challenge': 'fixture-challenge'},
      },
      _validate => {'is_valid': accepted ? 1 : 0},
      _ => throw StateError('Unexpected write'),
    };
    final code = switch (uri.path) {
      _coin || _triple when challengeCoin => -401,
      _triple => tripleCode,
      _ => 0,
    };
    return ApiHttpResponse(
      isCoinWrite && !challengeCoin ? finalStatus : 200,
      Uint8List.fromList(utf8.encode(jsonEncode({'code': code, 'data': data}))),
      {},
    );
  }
}
