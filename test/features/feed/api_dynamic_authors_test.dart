import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/feed/data/api_home_repository.dart';
import 'package:bilisail/features/feed/domain/dynamic_author.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late _Transport transport;
  late ApiRequests requests;
  late ApiHomeRepository repository;
  var scope = 'user:7';
  setUp(() {
    scope = 'user:7';
    transport = _Transport();
    requests = ApiRequests();
    final api = BiliApiClient(transport: transport, sessionProvider: requests);
    addTearDown(api.close);
    repository = ApiHomeRepository(
      HomeClient(api),
      requests,
      accountScope: () => scope,
    );
  });

  test(
    'maps author identity, avatar and unread marker without reordering',
    () async {
      final page = await repository.loadDynamicAuthors(
        scope: scope,
        cancellation: RequestCancellation(),
      );
      expect(page.items.map((item) => item.id.value), [
        '9007199254740993123',
        '7',
      ]);
      expect(page.items.first.avatarUrl?.scheme, 'https');
      expect(page.items.first.name, '测试 UP 主');
      expect(page.items.first.hasUpdate, isTrue);
    },
  );

  test('following uses the signed-in MID and relation page numbers', () async {
    final page = await repository.loadDynamicAuthors(
      scope: scope,
      source: DynamicAuthorSource.following,
      cursor: '18',
      cancellation: RequestCancellation(),
    );
    expect(transport.uri.path, '/x/relation/followings');
    expect(transport.uri.queryParameters, {
      'vmid': '7',
      'pn': '18',
      'ps': '30',
      'order': 'desc',
    });
    expect(page.items.single.id, const UserId('9007199254740993123'));
    expect(page.items.single.name, '已关注的作者');
    expect(page.items.single.avatarUrl?.scheme, 'https');
    expect(page.items.single.hasUpdate, isFalse);
    expect(page.hasMore, isTrue);
    expect(page.nextCursor, '19');
  });

  test('following rejects a recent-update cursor before HTTP', () async {
    await expectLater(
      repository.loadDynamicAuthors(
        scope: scope,
        source: DynamicAuthorSource.following,
        cursor: 'recent-offset',
        cancellation: RequestCancellation(),
      ),
      throwsA(isA<AppFailure>()),
    );
    expect(transport.calls, 0);
  });

  test('stale scope and guests are rejected before HTTP', () async {
    await expectLater(
      repository.loadDynamicAuthors(
        scope: 'user:8',
        cancellation: RequestCancellation(),
      ),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
    scope = 'guest';
    await expectLater(
      repository.loadDynamicAuthors(
        scope: scope,
        cancellation: RequestCancellation(),
      ),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.kind,
          'kind',
          AppFailureKind.authentication,
        ),
      ),
    );
    await expectLater(
      repository.loadAuthorFeed(
        (
          channel: HomeChannel.dynamic,
          section: '全部',
          scope: scope,
          folderId: null,
        ),
        const UserId('7'),
        page: 1,
        cancellation: RequestCancellation(),
      ),
      throwsA(
        isA<AppFailure>().having(
          (error) => error.kind,
          'kind',
          AppFailureKind.authentication,
        ),
      ),
    );
    expect(transport.calls, 0);
  });

  for (final (source, advanceEpoch) in [
    for (final source in DynamicAuthorSource.values)
      for (final advanceEpoch in [false, true]) (source, advanceEpoch),
  ]) {
    test(
      'pending $source read rejects account/epoch change ($advanceEpoch)',
      () async {
        transport.pending = Completer<void>();
        final load = repository.loadDynamicAuthors(
          scope: scope,
          source: source,
          cancellation: RequestCancellation(),
        );
        if (advanceEpoch) {
          requests.advanceSession();
          expect(transport.cancellation?.isCancelled, isTrue);
        } else {
          scope = 'user:8';
        }
        transport.pending?.complete();
        await expectLater(
          load,
          throwsA(
            isA<AppFailure>().having(
              (error) => error.kind,
              'kind',
              AppFailureKind.cancelled,
            ),
          ),
        );
      },
    );
  }
}

final class _Transport implements ApiTransport {
  late Uri uri;
  int calls = 0;
  Completer<void>? pending;
  ApiCancellation? cancellation;
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    calls++;
    this.uri = uri;
    this.cancellation = cancellation;
    await pending?.future;
    return ApiHttpResponse(
      200,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'code': 0,
            'data': uri.path == '/x/relation/followings'
                ? {
                    'total': 541,
                    'list': [
                      {
                        'mid': '9007199254740993123',
                        'uname': '已关注的作者',
                        'face': '//i0.hdslb.com/face.jpg',
                      },
                    ],
                  }
                : {
                    'up_list': {
                      'items': [
                        for (final mid in ['9007199254740993123', 7])
                          {
                            'mid': mid,
                            'uname': '测试 UP 主',
                            'face': '//i0.hdslb.com/face.jpg',
                            'has_update': true,
                          },
                      ],
                      'has_more': false,
                    },
                  },
          }),
        ),
      ),
      const {},
    );
  }
}
