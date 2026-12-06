import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:test/test.dart';

const _bvid = 'BV1234567890';
const _cid = '9007199254740993';

void main() {
  late _Transport transport;
  late _Session session;
  late BiliApiClient api;
  late PlaybackHistoryClient client;
  setUp(() {
    transport = _Transport();
    session = _Session();
    api = BiliApiClient(
      transport: transport,
      sessionProvider: session,
      cookieJar: ApiCookieJar()
        ..receive(Uri.https('api.bilibili.com', '/'), [
          'SESSDATA=fixture; Path=/; Secure',
          'bili_jct=fixture-csrf; Path=/; Secure',
        ]),
    );
    client = PlaybackHistoryClient(api);
  });
  tearDown(() => api.close());
  Future<void> report({bool completed = false}) => client.report(
    _bvid,
    _cid,
    position: const Duration(milliseconds: 42678),
    duration: const Duration(minutes: 2),
    completed: completed,
    context: ApiRequestContext(sessionEpoch: session.sessionEpoch),
  );

  Future<void> appHistory({bool completed = false}) => client.reportApp(
    aid: '42',
    cid: _cid,
    mid: '7',
    buvid: 'fixture_device_0123456789',
    accessToken: 'app-fixture',
    device: const AppDeviceInfo(),
    position: const Duration(milliseconds: 42678),
    duration: const Duration(minutes: 2),
    completed: completed,
    startedAtSeconds: 1700000000,
    episodeId: completed ? '3' : null,
    seasonId: completed ? '4' : null,
  );
  test(
    'App history writes signed progress seconds without Web credentials',
    () async {
      await appHistory();
      await appHistory(completed: true);
      final [video, episode] = transport.posts;
      expect(video.uri, Uri.https('api.bilibili.com', '/x/v2/history/report'));
      expect(video.fields, containsPair('sign', isNotEmpty));
      expect(video.fields, containsPair('access_key', 'app-fixture'));
      expect(video.fields, containsPair('aid', '42'));
      expect(video.fields, containsPair('cid', _cid));
      expect(video.fields, containsPair('progress', '42'));
      expect(video.fields, containsPair('duration', '120'));
      expect(video.fields, containsPair('start_ts', '1700000000'));
      expect(video.fields, containsPair('scene', 'front'));
      expect(video.fields, containsPair('type', '3'));
      expect(video.fields, isNot(contains('csrf')));
      expect(video.headers, isNot(contains('Cookie')));
      expect(episode.fields, containsPair('type', '4'));
      expect(episode.fields, containsPair('epid', '3'));
      expect(episode.fields, containsPair('sid', '4'));
      expect(episode.fields, containsPair('progress', '-1'));
    },
  );
  test('an ambiguous App history timeout is not retried', () async {
    transport.failure = 'timeout';
    await expectLater(appHistory(), throwsA(isA<ApiFailure>()));
    expect(transport.posts.single.uri.path, '/x/v2/history/report');
    expect(transport.reads, isEmpty);
  });

  Future<void> mobile({bool pgc = false}) => client.reportMobile(
    aid: '42',
    cid: _cid,
    mid: '7',
    buvid: 'fixture_device_0123456789',
    accessToken: 'app-fixture',
    session: '0123456789abcdef0123456789abcdef',
    startedAtSeconds: 1700000000,
    position: const Duration(seconds: 73),
    duration: const Duration(seconds: 100),
    maxPosition: const Duration(seconds: 80),
    elapsed: const Duration(seconds: 22),
    played: const Duration(seconds: 11),
    actualPlayed: const Duration(seconds: 19),
    paused: const Duration(seconds: 6),
    quality: 80,
    vertical: !pgc,
    trackId: 'app%2Ftrack',
    device: const AppDeviceInfo(),
    episodeId: pgc ? '3' : null,
    seasonId: pgc ? '4' : null,
  );
  for (final pgc in [false, true]) {
    test(
      'mobile heartbeat uses App identity and measured seconds (PGC=$pgc)',
      () async {
        await mobile(pgc: pgc);
        final post = transport.posts.single;
        expect(
          post.uri.toString(),
          'https://api.bilibili.com/x/report/heartbeat/mobile',
        );
        expect(post.fields, containsPair('sign', isNotEmpty));
        expect(post.fields, containsPair('access_key', 'app-fixture'));
        expect(
          post.fields,
          containsPair('session', '0123456789abcdef0123456789abcdef'),
        );
        expect(post.fields, containsPair('mid', '7'));
        expect(post.fields, containsPair('cid', _cid));
        expect(post.fields, containsPair('track_id', 'app%2Ftrack'));
        expect(post.fields, containsPair('from_spmid', 'tm.recommend.0.0'));
        expect(post.fields['type'], pgc ? '4' : '3');
        expect(post.fields['play_type'], pgc ? '2' : '1');
        expect(post.fields['epid'], pgc ? '3' : null);
        expect(post.fields['sid'], pgc ? '4' : null);
        expect(
          post.fields['spmid'],
          pgc
              ? 'pgc.pgc-video-detail.0.0'
              : 'main.ugc-video-detail-vertical.0.0',
        );
        expect(
          [
            for (final key in [
              'played_time',
              'actual_played_time',
              'paused_time',
              'total_time',
              'last_play_progress_time',
              'max_play_progress_time',
              'video_duration',
              'quality',
            ])
              post.fields[key],
          ],
          ['11', '19', '6', '22', '73', '80', '100', '80'],
        );
        expect(post.fields.containsKey('csrf'), isFalse);
        expect(post.headers.containsKey('Cookie'), isFalse);
        expect(post.headers['buvid'], 'fixture_device_0123456789');
      },
    );
  }
  for (final failure in ['network', 'timeout', 'http']) {
    test('mobile $failure sends once without a Web replay', () async {
      transport.failure = failure;
      await expectLater(mobile(), throwsA(isA<ApiFailure>()));
      expect(transport.posts.single.uri.path, '/x/report/heartbeat/mobile');
      expect(transport.reads, isEmpty);
    });
  }

  test('WBI cloud read preserves large CID and millisecond progress', () async {
    expect(await client.read(_bvid, _cid), const Duration(milliseconds: 42678));
    final uri = transport.reads.last;
    expect(uri.path, '/x/player/wbi/v2');
    expect(uri.queryParameters['cid'], _cid);
    expect(uri.queryParameters['bvid'], _bvid);
    expect(uri.queryParameters['w_rid'], isNotEmpty);
  });

  test(
    'existing heartbeat carries the official track_id and source placement',
    () async {
      await client.report(
        _bvid,
        _cid,
        position: const Duration(seconds: 12),
        duration: const Duration(minutes: 2),
        completed: false,
        trackId: 'server%2Ftrack',
        fromSpmid: 'tm.recommend.0.0',
      );
      expect(transport.posts.single.fields['track_id'], 'server%2Ftrack');
      expect(transport.posts.single.fields['from_spmid'], 'tm.recommend.0.0');
      expect(transport.posts.single.fields['spmid'], '333.788.0.0');
      expect(
        transport.posts.single.uri.path,
        '/x/click-interface/web/heartbeat',
      );
      await expectLater(
        client.report(
          _bvid,
          _cid,
          position: Duration.zero,
          duration: const Duration(minutes: 2),
          completed: false,
          trackId: 'bad\r\nvalue',
        ),
        throwsArgumentError,
      );
      expect(transport.posts, hasLength(1));
    },
  );
  for (final (data, expected) in <(Map<String, Object?>, Duration?)>[
    ({}, null),
    ({'last_play_time': 0, 'last_play_cid': 0}, null),
    ({'last_play_time': 50000, 'last_play_cid': '2'}, null),
    ({'last_play_time': -1, 'last_play_cid': _cid}, Duration.zero),
    ({'last_play_time': 0, 'last_play_cid': _cid}, Duration.zero),
  ]) {
    test('cloud history $data resolves to $expected', () async {
      transport.data = data;
      expect(await client.read(_bvid, _cid), expected);
    });
  }
  for (final data in [
    {'last_play_time': '50000', 'last_play_cid': _cid},
    {'last_play_time': -2, 'last_play_cid': _cid},
    {'last_play_time': 5},
    {'last_play_time': 5, 'last_play_cid': 1.5},
  ]) {
    test('malformed history is classified instead of guessed: $data', () async {
      transport.data = data;
      await expectLater(
        client.read(_bvid, _cid),
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.protocol,
          ),
        ),
      );
    });
  }
  test(
    'heartbeat uses Cookie, CSRF, seconds and completion sentinel',
    () async {
      await report();
      expect(
        transport.posts.single.uri.path,
        '/x/click-interface/web/heartbeat',
      );
      expect(transport.posts.single.fields, {
        'bvid': _bvid,
        'cid': _cid,
        'played_time': '42',
        'video_duration': '120',
        'type': '3',
        'csrf': 'fixture-csrf',
      });
      await report(completed: true);
      expect(transport.posts.last.fields['played_time'], '-1');
    },
  );
  test('course history uses PUGV identity and a type 10 heartbeat', () async {
    transport.data = _pgcProgress('7', 42);
    expect(
      await client.read(
        _bvid,
        _cid,
        courseAid: '9',
        episodeId: '7',
        seasonId: '8',
      ),
      const Duration(seconds: 42),
    );
    expect(transport.reads.single.path, '/pugv/view/web/season');
    await client.report(
      _bvid,
      _cid,
      courseAid: '9',
      episodeId: '7',
      seasonId: '8',
      position: const Duration(seconds: 42),
      duration: const Duration(seconds: 120),
      completed: false,
    );
    expect(transport.posts.single.fields, {
      'aid': '9',
      'cid': _cid,
      'epid': '7',
      'sid': '8',
      'type': '10',
      'played_time': '42',
      'video_duration': '120',
      'csrf': 'fixture-csrf',
    });
  });

  test('PGC read and write carry real episode and season identity', () async {
    transport.data = _pgcProgress('7', 426);
    expect(
      await client.read(_bvid, _cid, episodeId: '7', seasonId: '8'),
      const Duration(seconds: 426),
    );
    expect(transport.reads.single.path, '/pgc/view/web/season');
    expect(transport.reads.last.queryParameters['ep_id'], '7');
    expect(transport.reads.last.queryParameters['season_id'], '8');
    await client.report(
      _bvid,
      _cid,
      position: Duration.zero,
      duration: const Duration(seconds: 120),
      completed: false,
      episodeId: '7',
      seasonId: '8',
    );
    expect(transport.posts.last.fields['epid'], '7');
    expect(transport.posts.last.fields['sid'], '8');
    expect(transport.posts.last.fields['type'], '4');
  });
  for (final (id, time, expected) in <(Object?, Object?, Duration?)>[
    ('7', 0, Duration.zero),
    ('7', -1, Duration.zero),
    ('7', '42', Duration(seconds: 42)),
    ('8', 42, null),
    (null, 42, null),
    ('7', null, null),
    ('7', -2, null),
    ('7', 604801, null),
  ]) {
    test('PGC history validates episode and seconds: $id / $time', () async {
      transport.data = _pgcProgress(id, time);
      expect(await client.read(_bvid, _cid, episodeId: '7'), expected);
      expect(transport.reads.single.path, '/pgc/view/web/season');
    });
  }

  test(
    'PGC progress discards a response after account epoch changes',
    () async {
      transport.pendingRead = Completer<ApiHttpResponse>();
      final result = client.read(
        _bvid,
        _cid,
        episodeId: '7',
        context: ApiRequestContext(sessionEpoch: session.sessionEpoch),
      );
      final assertion = expectLater(
        result,
        throwsA(
          isA<ApiFailure>().having(
            (e) => e.category,
            'category',
            ApiFailureCategory.cancelled,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      session.sessionEpoch++;
      transport.pendingRead!.complete(_response(_pgcProgress('7', 42)));
      await assertion;
    },
  );
  test('guest cannot submit a heartbeat', () async {
    api.cookieJar.clear();
    await expectLater(
      report(),
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.authentication,
        ),
      ),
    );
    expect(transport.posts, isEmpty);
  });
  for (final kind in ['http', 'network', 'timeout']) {
    test('$kind write failure is never retried', () async {
      transport.failure = kind;
      await expectLater(report(), throwsA(isA<ApiFailure>()));
      expect(transport.posts, hasLength(1));
    });
  }
  test('cancelled or old-epoch writes never transmit', () async {
    await expectLater(
      client.report(
        _bvid,
        _cid,
        position: Duration.zero,
        duration: const Duration(seconds: 120),
        completed: false,
        context: ApiRequestContext(cancellation: ApiCancellation()..cancel()),
      ),
      throwsA(isA<ApiFailure>()),
    );
    await expectLater(
      client.report(
        _bvid,
        _cid,
        position: Duration.zero,
        duration: const Duration(seconds: 120),
        completed: false,
        context: ApiRequestContext(sessionEpoch: 0),
      ),
      throwsA(isA<ApiFailure>()),
    );
    expect(transport.posts, isEmpty);
  });
  test('late response after epoch change is discarded', () async {
    transport.pending = Completer<ApiHttpResponse>();
    final result = report();
    final assertion = expectLater(
      result,
      throwsA(
        isA<ApiFailure>().having(
          (e) => e.category,
          'category',
          ApiFailureCategory.cancelled,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    session.sessionEpoch++;
    transport.pending!.complete(_response(null));
    await assertion;
  });
}

ApiHttpResponse _response(Object? data, {int status = 200}) => ApiHttpResponse(
  status,
  Uint8List.fromList(utf8.encode(jsonEncode({'code': 0, 'data': data}))),
  const {},
);

Map<String, Object?> _pgcProgress(Object? id, Object? time) => {
  'season_id': '8',
  'title': '测试番剧',
  'episodes': [],
  'user_status': {
    'progress': {'last_ep_id': id, 'last_time': time},
  },
};

final class _Session implements ApiSessionProvider {
  @override
  int sessionEpoch = 1;
}

final class _Transport implements ApiTransport, ApiFormTransport {
  Map<String, Object?> data = {'last_play_time': 42678, 'last_play_cid': _cid};
  final reads = <Uri>[];
  final posts =
      <({Uri uri, Map<String, String> fields, Map<String, String> headers})>[];
  String? failure;
  Completer<ApiHttpResponse>? pending;
  Completer<ApiHttpResponse>? pendingRead;
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    reads.add(uri);
    if (uri.path == '/x/web-interface/nav') {
      return _response({
        'wbi_img': {
          'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
          'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
        },
      });
    }
    return pendingRead?.future ?? _response(data);
  }

  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts.add((uri: uri, fields: Map.of(fields), headers: Map.of(headers)));
    if (failure == 'network') {
      throw const ApiFailure(ApiFailureCategory.network, 'fixture');
    }
    if (failure == 'timeout') throw TimeoutException('fixture');
    return pending?.future ??
        _response(null, status: failure == 'http' ? 503 : 200);
  }
}
