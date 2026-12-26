import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_client_kind.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/playback_progress_reporting.dart';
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
  AppClientKind? kind;
  String? mid = '7';
  setUp(() {
    kind = null;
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
          clientKind: kind,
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
  Future<void> report(
    RecommendationPlaybackContext? context, {
    PlaybackProgressReporting reporting = PlaybackProgressReporting.automatic,
    PlaybackHistoryTarget target = const PlaybackHistoryTarget(
      video,
      '3',
      aid: '170001',
    ),
  }) => repository.report(
    PlaybackHistoryRecord(
      target: target,
      position: const Duration(seconds: 20),
      duration: const Duration(seconds: 60),
      completed: false,
      reporting: reporting,
      recommendation: context,
      mobile: context?.appIdentityRevision == null ? null : mobile,
    ),
    scope: 'user:7',
    cancellation: RequestCancellation(),
  );
  test(
    'both history and mobile heartbeat use the selected HD profile',
    () async {
      kind = AppClientKind.androidHd;
      await report(app);
      expect(transport.fields, hasLength(2));
      for (final fields in transport.fields) {
        expect(fields['mobi_app'], 'android_hd');
        expect(fields['build'], '2001100');
        expect(fields['access_key'], 'app-fixture');
      }
    },
  );
  test('App recommendation writes App history separately from its mobile heartbeat', () async {
    await report(app);
    expect(transport.posts.map((uri) => uri.path), [
      '/x/v2/history/report',
      '/x/report/heartbeat/mobile',
    ]);
    expect(transport.fields.first['progress'], '20');
    expect(transport.fields.last['spmid'], 'main.ugc-video-detail.0.0');
    expect(transport.fields.last['track_id'], 'app-track');
  });
  test(
    'a mobile heartbeat failure leaves a successful history write intact',
    () async {
      transport.failedPath = '/x/report/heartbeat/mobile';
      await report(app);
      expect(transport.posts.map((uri) => uri.path), [
        '/x/v2/history/report',
        '/x/report/heartbeat/mobile',
      ]);
    },
  );
  test(
    'an unsuccessful App history write is never repeated through Web',
    () async {
      transport.failedPath = '/x/v2/history/report';
      await expectLater(report(app), throwsA(isA<AppFailure>()));
      expect(transport.posts.map((uri) => uri.path), [
        '/x/v2/history/report',
        '/x/report/heartbeat/mobile',
      ]);
    },
  );
  test(
    'the reporting preference overrides recommendation attribution',
    () async {
      await report(app, reporting: PlaybackProgressReporting.web);
      await report(null, reporting: PlaybackProgressReporting.app);
      expect(transport.posts.map((uri) => uri.path), [
        '/x/click-interface/web/heartbeat',
        '/x/report/heartbeat/mobile',
        '/x/v2/history/report',
      ]);
    },
  );
  test(
    'explicit App reporting requires App credentials for this account',
    () async {
      mid = null;
      await expectLater(
        report(null, reporting: PlaybackProgressReporting.app),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.authentication,
          ),
        ),
      );
      expect(transport.posts, isEmpty);
    },
  );
  test('courses retain their Web history contract', () async {
    await report(
      null,
      reporting: PlaybackProgressReporting.app,
      target: const PlaybackHistoryTarget(
        video,
        '3',
        aid: '42',
        courseAid: '42',
        episodeId: '5',
        seasonId: '6',
      ),
    );
    expect(transport.posts.single.path, '/x/click-interface/web/heartbeat');
    expect(transport.fields.single['type'], '10');
  });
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
  String? failedPath;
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
      uri.path == failedPath ? 503 : 200,
      Uint8List.fromList(utf8.encode('{"code":0,"data":""}')),
      const {},
    );
  }
}
