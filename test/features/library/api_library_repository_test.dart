import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/library/data/api_library_repository.dart';
import 'package:bilisail/features/library/domain/library_repository.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> history(String bvid, {int page = 1, int progress = 20}) =>
    {
      'kid': '9007199254740997',
      'title': '云端 $bvid',
      'cover': '',
      'author_name': '云端作者',
      'author_mid': 123,
      'view_at': 1791324000,
      'duration': 100,
      'progress': progress,
      'history': {
        'business': 'archive',
        'bvid': bvid,
        'cid': '$page',
        'page': page,
        'part': '分 P',
      },
    };
Map<String, Object?> historyData(List<Object?> list) => {
  'list': list,
  'cursor': {'max': 0, 'view_at': 0, 'business': ''},
};

final class _Transport implements ApiTransport, ApiFormTransport {
  _Transport(this.handler);
  final FutureOr<Map<String, Object?>> Function(Uri) handler;
  final List<Uri> requests = [];
  final List<Uri> posts = [];
  @override
  Future<ApiHttpResponse> postForm(
    Uri uri, {
    required Map<String, String> fields,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    posts.add(uri);
    final data = await handler(uri);
    return ApiHttpResponse(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode(data))),
      {},
    );
  }

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    requests.add(uri);
    final data = await handler(uri);
    return ApiHttpResponse(
      200,
      Uint8List.fromList(utf8.encode(jsonEncode(data))),
      {},
    );
  }
}

void main() {
  for (final (category, type) in [
    (HistoryCategory.all, 'all'),
    (HistoryCategory.video, 'archive'),
    (HistoryCategory.live, 'live'),
    (HistoryCategory.article, 'article'),
  ]) {
    test(
      '$category selects the server category for browsing and search',
      () async {
        final transport = _Transport(
          (_) => {'code': 0, 'data': historyData([])},
        );
        final requests = ApiRequests();
        final api = BiliApiClient(
          transport: transport,
          sessionProvider: requests,
        );
        addTearDown(api.close);
        final repository = ApiLibraryRepository(
          WatchHistoryClient(api),
          requests,
          accountScope: () => 'user:1',
        );
        await repository.loadHistory(
          category: category,
          cancellation: RequestCancellation(),
        );
        expect(transport.requests.single.queryParameters, {
          'type': type,
          'ps': '20',
          'max': '0',
          'view_at': '0',
          'business': '',
        });
        await repository.loadHistory(
          category: category,
          keyword: '记录',
          cursor: '2',
          cancellation: RequestCancellation(),
        );
        expect(transport.requests.last.path, '/x/web-interface/history/search');
        expect(transport.requests.last.queryParameters, {
          'keyword': '记录',
          'pn': '2',
          'business': type,
        });
      },
    );
  }

  test(
    'browse and search keep episode labels separate from authors and parts',
    () async {
      final transport = _Transport(
        (_) => {
          'code': 0,
          'data': historyData([
            {...history('BV1234567890'), 'show_title': '普通分 P'},
            for (final business in ['pgc', 'cheese'])
              {
                'title': '系列标题',
                'show_title': '第8话 归来',
                'view_at': 1791324000,
                'duration': 100,
                'progress': 20,
                'history': {'business': business, 'epid': 18, 'part': '原分 P'},
              },
          ]),
        },
      );
      final requests = ApiRequests();
      final api = BiliApiClient(
        transport: transport,
        sessionProvider: requests,
      );
      addTearDown(api.close);
      final repository = ApiLibraryRepository(
        WatchHistoryClient(api),
        requests,
        accountScope: () => 'user:1',
      );
      for (final keyword in ['', '系列']) {
        final page = await repository.loadHistory(
          keyword: keyword,
          cancellation: RequestCancellation(),
        );
        final [video, pgc, course] = page.items;
        expect(video.episodeTitle, isNull);
        expect(video.author, '云端作者');
        expect(pgc.part?.title, '原分 P');
        for (final entry in [pgc, course]) {
          expect(entry.episodeTitle, '第8话 归来');
          expect(entry.author, isEmpty);
        }
      }
      expect(transport.requests, hasLength(2));
    },
  );

  test('mixed history maps destinations without fetching video details for other types', () async {
    final transport = _Transport(
      (_) => {
        'code': 0,
        'data': historyData([
          for (final business in ['live', 'article', 'article-list', 'cheese'])
            {
              'kid': 99,
              'title': business,
              'author_name': '作者',
              'view_at': 1791324000,
              'live_status': 1,
              'history': {
                'business': business,
                'oid': 12,
                'cid': 13,
                'epid': 14,
              },
            },
          {
            'kid': 100,
            'title': 'Collection without a saved CV',
            'view_at': 1791324000,
            'history': {'business': 'article-list', 'oid': 12, 'cid': 0},
          },
        ]),
      },
    );
    final requests = ApiRequests();
    final api = BiliApiClient(transport: transport, sessionProvider: requests);
    addTearDown(api.close);
    final repository = ApiLibraryRepository(
      WatchHistoryClient(api),
      requests,
      accountScope: () => 'user:1',
    );
    final result = await repository.loadHistory(
      cancellation: RequestCancellation(),
    );
    expect(transport.requests, hasLength(1));
    expect(result.items.map((e) => e.location.toString()), [
      '/live/12',
      '/article/12',
      '/article/13',
      '/course/episode/14',
      '/article-list/12',
    ]);
    expect(result.items.map((e) => e.type), [
      HistoryContentType.live,
      HistoryContentType.article,
      HistoryContentType.articleList,
      HistoryContentType.course,
      HistoryContentType.articleList,
    ]);
    expect(result.items.every((e) => e.video == null && e.part == null), true);
    expect(result.items.first.isLive, true);
    final collection = result.items[2];
    expect(collection.identity, (HistoryContentType.articleList, '12', '13'));
    expect(collection.deletionKey, 'article-list_99');
    expect(result.items[3].deletionKey, 'cheese_99');
    expect(result.items.last.identity, (
      HistoryContentType.articleList,
      '12',
      null,
    ));
  });
  test(
    'search reads progress and navigation from the history response alone',
    () async {
      final transport = _Transport(
        (uri) => {
          'code': 0,
          'data': {
            'list': [history('BV1234567890')],
          },
        },
      );
      final requests = ApiRequests();
      final api = BiliApiClient(
        transport: transport,
        sessionProvider: requests,
      );
      addTearDown(api.close);
      final repository = ApiLibraryRepository(
        WatchHistoryClient(api),
        requests,
        accountScope: () => 'user:1',
      );
      final page = await repository.loadHistory(
        keyword: '关键词',
        cursor: '2',
        cancellation: RequestCancellation(),
      );
      expect(transport.requests.single.path, '/x/web-interface/history/search');
      expect(transport.requests.first.queryParameters, {
        'keyword': '关键词',
        'pn': '2',
        'business': 'all',
      });
      expect(page.nextCursor, '3');
      expect(page.items.single.position.inSeconds, 20);
      expect(page.items.single.video!.playCount, isNull);
      expect(
        page.items.single.location.toString(),
        '/video/BV1234567890?cid=1',
      );
      expect(page.items.single.deletionKey, 'archive_9007199254740997');
    },
  );
  for (final clear in [false, true]) {
    for (final change in [
      'none',
      'scope',
      'epoch',
      'cancel',
      'guest',
      'uncertain',
      'denied',
    ]) {
      test('${clear ? 'clear' : 'delete'} write handles $change', () async {
        final gate = Completer<Map<String, Object?>>();
        final requests = ApiRequests();
        var scope = change == 'guest' ? 'guest' : 'user:1';
        final token = RequestCancellation();
        final transport = _Transport((_) => gate.future);
        final api = BiliApiClient(
          transport: transport,
          sessionProvider: requests,
          cookieJar: ApiCookieJar()
            ..receive(Uri.https('api.bilibili.com', '/'), [
              'SESSDATA=fixture; Path=/; Secure',
              'bili_jct=fixture-csrf; Path=/; Secure',
            ]),
        );
        addTearDown(api.close);
        final repository = ApiLibraryRepository(
          WatchHistoryClient(api),
          requests,
          accountScope: () => scope,
        );
        final pending = clear
            ? repository.clearHistory(cancellation: token)
            : repository.deleteHistory(
                'archive_9007199254740997',
                cancellation: token,
              );
        final assertion = change == 'none'
            ? expectLater(pending, completes)
            : expectLater(
                pending,
                throwsA(
                  change == 'uncertain'
                      ? isA<HistoryWriteUncertain>()
                      : isA<AppFailure>().having(
                          (e) => e.kind,
                          'kind',
                          switch (change) {
                            'guest' => AppFailureKind.authentication,
                            'denied' => AppFailureKind.permission,
                            _ => AppFailureKind.cancelled,
                          },
                        ),
                ),
              );
        if (change == 'scope') scope = 'user:2';
        if (change == 'epoch') requests.advanceSession();
        if (change == 'cancel') token.cancel();
        if (change == 'uncertain') {
          gate.completeError(
            const ApiFailure(ApiFailureCategory.network, 'fixture'),
          );
        } else {
          gate.complete({'code': change == 'denied' ? -403 : 0, 'data': null});
        }
        await assertion;
        expect(transport.posts, hasLength(change == 'guest' ? 0 : 1));
      });
    }
  }
  test(
    'one cloud request retains per-part progress without video detail reads',
    () async {
      final transport = _Transport(
        (uri) => {
          'code': 0,
          'data': historyData([
            {...history('BV1234567890'), 'is_upower_exclusive': 1},
            history('BV1234567890', page: 2, progress: -1),
          ]),
        },
      );
      final requests = ApiRequests();
      final repository = ApiLibraryRepository(
        WatchHistoryClient(
          BiliApiClient(transport: transport, sessionProvider: requests),
        ),
        requests,
        accountScope: () => 'user:1',
      );
      final page = await repository.loadHistory(
        cancellation: RequestCancellation(),
      );
      expect(transport.requests.single.path, '/x/web-interface/history/cursor');
      final entry = page.items.first;
      expect(entry.video!.title, '云端 BV1234567890');
      expect(entry.video!.access.label, '充电专属');
      expect(page.items.last.video!.access.label, isNull);
      expect(entry.deletionKey, 'archive_9007199254740997');
      expect(entry.video!.playCount, isNull);
      expect(entry.video!.danmakuCount, isNull);
      expect(entry.position.inSeconds, 20);
      expect(entry.video!.authorId?.value, '123');
      expect(entry.video!.publishedAt, isNull);
      expect(entry.video!.duration.inSeconds, 100);
      expect(entry.location.toString(), '/video/BV1234567890?cid=1');
      expect(page.items.last.location.queryParameters['cid'], '2');
      expect(page.items.last.position.inSeconds, 100);
    },
  );

  test(
    'guest requests explain login without a network read or local fallback',
    () async {
      final transport = _Transport((_) => {'code': 0});
      final requests = ApiRequests();
      final repository = ApiLibraryRepository(
        WatchHistoryClient(
          BiliApiClient(transport: transport, sessionProvider: requests),
        ),
        requests,
        accountScope: () => 'guest',
      );
      await expectLater(
        repository.loadHistory(cancellation: RequestCancellation()),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.authentication,
          ),
        ),
      );
      expect(transport.requests, isEmpty);
    },
  );

  for (final changeEpoch in [false, true]) {
    test(
      '${changeEpoch ? 'same-account epoch' : 'account scope'} change rejects late history',
      () async {
        final gate = Completer<void>();
        final started = Completer<void>();
        final requests = ApiRequests();
        var scope = 'user:1';
        final transport = _Transport((uri) async {
          started.complete();
          await gate.future;
          return {
            'code': 0,
            'data': historyData([history('BV1234567890')]),
          };
        });
        final repository = ApiLibraryRepository(
          WatchHistoryClient(
            BiliApiClient(transport: transport, sessionProvider: requests),
          ),
          requests,
          accountScope: () => scope,
        );
        final pending = repository.loadHistory(
          cancellation: RequestCancellation(),
        );
        final assertion = expectLater(
          pending,
          throwsA(
            isA<AppFailure>().having(
              (e) => e.kind,
              'kind',
              AppFailureKind.cancelled,
            ),
          ),
        );
        await started.future;
        if (changeEpoch) {
          requests.advanceSession();
        } else {
          scope = 'user:2';
        }
        gate.complete();
        await assertion;
      },
    );
  }
}
