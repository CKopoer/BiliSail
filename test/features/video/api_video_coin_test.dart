import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/video/data/api_video_actions_repository.dart';
import 'package:bilisail/features/video/domain/video_actions_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _target = (id: VideoId('BV1234567890'), aid: '42');
const _proof = (challenge: 'solved', validate: 'result', seccode: 'proof');
const _coin = '/x/web-interface/coin/add';
const _register = '/x/gaia-vgate/v1/register';
const _validate = '/x/gaia-vgate/v1/validate';
const _challenge = {
  'decisions': ['captcha'],
  'grisk_id': 'fixture-risk-id',
  'decision_ctx': 'fixture-context',
};

void main() {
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

ApiVideoActionsRepository _repository(
  _Transport transport,
  ApiRequests requests,
) => ApiVideoActionsRepository(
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
);

final class _Transport implements ApiTransport, ApiFormTransport {
  final posts = <({Uri uri, Map<String, String> fields})>[];
  List<String> get paths => [for (final post in posts) post.uri.path];
  bool accepted = true;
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
    expect(uri.host, 'api.bilibili.com');
    expect(headers['Cookie'], contains('SESSDATA=fixture-session'));
    expect(fields['csrf'], 'fixture-csrf');
    posts.add((uri: uri, fields: Map.of(fields)));
    final data = switch (uri.path) {
      _coin when uri.query.isEmpty => {'ga_data': _challenge},
      _coin => null,
      _register => {
        'token': 'fixture-token',
        'type': 'geetest',
        'geetest': {'gt': 'fixture-gt', 'challenge': 'fixture-challenge'},
      },
      _validate => {'is_valid': accepted ? 1 : 0},
      _ => throw StateError('Unexpected write'),
    };
    return ApiHttpResponse(
      uri.path == _coin && uri.hasQuery ? finalStatus : 200,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'code': uri.path == _coin && uri.query.isEmpty ? -401 : 0,
            'data': data,
          }),
        ),
      ),
      {},
    );
  }
}
