import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/recommendation_playback_context.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/playback/data/api_playback_history_repository.dart';
import 'package:bilisail/features/playback/domain/playback_history_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const video = VideoId('BV17x411w7KC');
  const mobile = (
    startedAtSeconds: 1700000000,
    session: 'aabbccddeeff00112233445566778899',
    elapsed: Duration(seconds: 12),
    played: Duration(seconds: 7),
    paused: Duration(seconds: 3),
    actualPlayed: Duration(seconds: 14),
    maxPosition: Duration(seconds: 40),
    quality: 64,
    vertical: false,
  );
  late ApiRequests requests;
  late _Transport transport;
  late ApiPlaybackHistoryRepository repository;
  late BiliApiClient api;
  var identityReads = 0, revision = 0;
  var mid = '7';
  setUp(() {
    identityReads = revision = 0;
    mid = '7';
    requests = ApiRequests();
    transport = _Transport();
    api = BiliApiClient(
      transport: transport,
      sessionProvider: requests,
      cookieJar: ApiCookieJar()
        ..receive(Uri.https('api.bilibili.com'), [
          'SESSDATA=fixture; Path=/; Secure',
          'bili_jct=fixture; Path=/; Secure',
        ]),
    );
    repository = ApiPlaybackHistoryRepository(
      PlaybackHistoryClient(api),
      requests,
      accountScope: () => 'user:7',
      loadAppIdentity: () async {
        identityReads++;
        return (
          buvid: 'fixture_device_0123456789',
          accountMid: mid,
          accessToken: 'app-fixture',
          revision: revision,
        );
      },
    );
  });
  tearDown(() => api.close());
  const app = RecommendationPlaybackContext(
    videoId: 'BV17x411w7KC',
    sessionEpoch: 0,
    appIdentityRevision: 0,
    trackId: 'app-track',
  );
  Future<void> report(RecommendationPlaybackContext? context) =>
      repository.report(
        PlaybackHistoryRecord(
          target: const PlaybackHistoryTarget(video, '3', aid: '170001'),
          position: const Duration(seconds: 20),
          duration: const Duration(seconds: 60),
          completed: false,
          recommendation: context,
          mobile: context?.appIdentityRevision == null ? null : mobile,
        ),
        scope: 'user:7',
        cancellation: RequestCancellation(),
      );
  test(
    'matching card uses the mobile route once, including on server failure',
    () async {
      await report(app);
      expect(transport.posts.single.path, '/x/report/heartbeat/mobile');
      expect(transport.fields.single['spmid'], 'main.ugc-video-detail.0.0');
      expect(transport.fields.single['track_id'], 'app-track');
      transport.status = 503;
      await expectLater(report(app), throwsA(isA<AppFailure>()));
      expect(
        transport.posts.map((uri) => uri.path),
        List.filled(2, '/x/report/heartbeat/mobile'),
      );
    },
  );
  test('ordinary, Web and cookie-only App visits use Web history', () async {
    await report(null);
    await report(
      const RecommendationPlaybackContext(
        videoId: 'BV17x411w7KC',
        sessionEpoch: 0,
        fromSpmid: null,
        trackId: 'web-track',
      ),
    );
    await report(
      const RecommendationPlaybackContext(
        videoId: 'BV17x411w7KC',
        sessionEpoch: 0,
        trackId: 'cookie-only',
      ),
    );
    expect(identityReads, 0);
    expect(
      transport.posts.map((uri) => uri.path),
      List.filled(3, '/x/click-interface/web/heartbeat'),
    );
    expect(transport.fields.map((f) => f['track_id']), [
      null,
      'web-track',
      'cookie-only',
    ]);
  });
  test('replaced App identity cannot attribute the old card to another device or MID', () async {
    revision++;
    await expectLater(
      report(app),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    revision = 0;
    mid = '8';
    await expectLater(
      report(app),
      throwsA(
        isA<AppFailure>().having(
          (e) => e.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    expect(transport.posts, isEmpty);
  });
}

final class _Transport extends Fake implements ApiTransport, ApiFormTransport {
  final posts = <Uri>[];
  final fields = <Map<String, String>>[];
  int status = 200;
  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts.add(uri);
    this.fields.add(Map.of(fields));
    return ApiHttpResponse(
      status,
      Uint8List.fromList(utf8.encode('{"code":0,"data":""}')),
      const {},
    );
  }
}
