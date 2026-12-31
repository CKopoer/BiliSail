import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/features/playback/data/api_danmaku_interaction_repository.dart';
import 'package:bilisail/features/playback/domain/danmaku_interaction.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const target = (cid: '12', dmid: '1318231402470386176', own: false);
  late ApiRequests requests;
  late _Transport transport;
  late ApiDanmakuInteractionRepository repository;
  setUp(() {
    requests = ApiRequests();
    transport = _Transport();
    final client = BiliApiClient(
      transport: transport,
      sessionProvider: requests,
      cookieJar: ApiCookieJar()
        ..receive(Uri.https('api.bilibili.com', '/'), [
          'SESSDATA=fixture-session; Path=/; Secure',
          'bili_jct=fixture-csrf; Path=/; Secure',
        ]),
    );
    addTearDown(client.close);
    repository = ApiDanmakuInteractionRepository(
      VideoActionsClient(client),
      requests,
      () => true,
    );
  });

  test('classifies duplicate and ambiguous writes without replay', () async {
    for (final liked in [true, false]) {
      transport.code = liked ? 65006 : 65004;
      expect(
        await repository.setLiked(target, liked),
        DanmakuWriteResult.duplicate,
      );
    }
    transport.code = 36204;
    expect(
      await repository.report(target, 2, ''),
      DanmakuWriteResult.duplicate,
    );
    transport.status = 503;
    expect(
      await repository.report(target, 2, ''),
      DanmakuWriteResult.uncertain,
    );
    expect(transport.posts, 4);
  });

  test(
    'pending writes survive menu dismissal and are isolated by account epoch',
    () async {
      final gate = transport.gate = Completer<void>();
      final old = repository.setLiked(target, true);
      await transport.started.future;
      await expectLater(
        repository.report(target, 1, ''),
        throwsA(isA<AppFailure>()),
      );
      expect(transport.posts, 1);
      requests.advanceSession();
      transport.gate = null;
      expect(
        await repository.report(target, 1, ''),
        DanmakuWriteResult.accepted,
      );
      gate.complete();
      await expectLater(
        old,
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.cancelled,
          ),
        ),
      );
      expect(transport.posts, 2);
    },
  );
}

final class _Transport extends Fake implements ApiTransport, ApiFormTransport {
  final started = Completer<void>();
  Completer<void>? gate;
  int code = 0;
  int status = 200;
  int posts = 0;

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts++;
    if (!started.isCompleted) started.complete();
    await gate?.future;
    return ApiHttpResponse(
      status,
      Uint8List.fromList(utf8.encode(jsonEncode({'code': code}))),
      const {},
    );
  }
}
