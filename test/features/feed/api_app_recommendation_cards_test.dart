import 'package:bilisail/features/feed/domain/feed_repository.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/core/storage/credential_store.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/features/auth/domain/app_session_credentials.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/feed/application/feed_controller.dart';
import 'package:bilisail/features/feed/data/api_feed_repository.dart';
import 'package:bilisail/features/feed/data/api_home_repository.dart';
import 'package:bilisail/features/feed/data/app_recommendation_identity_store.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_video_grid.dart';
import 'package:bilisail/shared/ui/app_cover_image.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _device = 'fixture_device_0123456789';
Map<String, Object?> _entry(String type, {String param = '42', String? uri}) =>
    {
      'card_goto': type,
      'can_play': 1,
      'param': param,
      'title': '$type 推荐',
      'uri': uri,
      'player_args': {'aid': 170001, 'cid': 99, 'duration': 60},
      'desc_button': {'text': '系列作者'},
      'three_point_v2': [
        {
          'type': 'dislike',
          'reasons': [
            {'id': 1, 'name': '不感兴趣'},
          ],
        },
      ],
    };

void main() {
  late AppDatabase database;
  late StreamController<AuthState> changes;
  late AppRecommendationIdentityStore identity;
  late BiliApiClient api;
  late _Transport transport;
  late ApiFeedRepository repository;
  setUp(() async {
    database = AppDatabase(NativeDatabase.memory());
    await database.writeSetting('app-recommendation-device.v1', _device);
    changes = StreamController.broadcast();
    identity = AppRecommendationIdentityStore(
      database: database,
      credentials: _Secure(),
      accountScope: () => 'user:7',
      accountChanges: changes.stream,
      sessionCredentials: _Session(),
    );
    transport = _Transport();
    final requests = ApiRequests();
    api = BiliApiClient(transport: transport, sessionProvider: requests);
    repository = ApiFeedRepository(api, requests, appIdentity: identity);
  });
  tearDown(() async {
    api.close();
    await identity.close();
    await changes.close();
    await database.close();
  });

  test('guest Web, desktop, featured and live reads isolate even WBI and device setup', () async {
    final source = BiliApiClient(
      transport: transport,
      sessionProvider: repository.requests,
      prepareWebRequests: true,
      loadWebDevice: () async => {'buvid3': 'web-device', 'buvid4': 'device4'},
    );
    addTearDown(source.close);
    source.cookieJar.receive(Uri.https('api.bilibili.com'), [
      'SESSDATA=fixture; Domain=.bilibili.com; Path=/; Secure',
      'DedeUserID=7; Domain=.bilibili.com; Path=/; Secure',
    ]);
    final guest = ApiFeedRepository.guest(
      source,
      repository.requests,
      appIdentity: identity,
      transport: transport,
    );
    addTearDown(guest.api.close);
    transport.webEntries = [
      {
        'bvid': 'BV17x411w7KC',
        'id': 42,
        'goto': 'av',
        'cid': 19,
        'track_id': 'sample',
        'title': '推荐',
      },
    ];
    final web = await guest.loadFeed(
      page: 1,
      categoryId: null,
      cancellation: RequestCancellation(),
    );
    final desktop = await guest.loadDesktopRecommendations(
      page: 1,
      cancellation: RequestCancellation(),
    );
    expect(web.items.single.recommendationCard?.asGuest, isTrue);
    expect(desktop.items.single.recommendationCard?.asGuest, isTrue);
    await guest.loadFeatured(
      source: FeaturedSource.desktop,
      batch: 1,
      refresh: false,
      cancellation: RequestCancellation(),
    );
    await ApiHomeRepository(
      HomeClient(guest.api),
      repository.requests,
      accountScope: () => 'user:7',
    ).load(
      (
        channel: HomeChannel.live,
        section: '推荐',
        scope: 'user:7',
        folderId: null,
      ),
      page: 1,
      cancellation: RequestCancellation(),
    );
    expect(transport.uris.map((uri) => uri.path), [
      '/x/internal/gaia-gateway/ExClimbWuzhi',
      '/x/web-interface/nav',
      '/x/web-interface/index/top/feed/rcmd',
      '/x/web-interface/wbi/index/top/feed/rcmd',
      '/x/web-interface/wbi/index/top/feed/rcmd',
      '/xlive/web-interface/v1/index/getList',
    ]);
    for (final headers in transport.headers) {
      expect(headers['Cookie'], contains('buvid3=web-device'));
      expect(headers['Cookie'], isNot(contains('SESSDATA')));
      expect(headers['Cookie'], isNot(contains('DedeUserID')));
    }
    await source.getRecommended();
    expect(transport.headers.last['Cookie'], contains('SESSDATA=fixture'));
  });

  test('guest App and seeded Story requests use only the device, even on later batches', () async {
    final guest = ApiFeedRepository.guest(
      api,
      repository.requests,
      appIdentity: identity,
      transport: transport,
    );
    addTearDown(guest.api.close);
    transport.entries = [
      _entry('av', uri: 'bilibili://video/170001?trackid=guest'),
    ];
    final page = await guest.loadAppRecommendations(
      request: const AppRecommendationRequest(),
      cancellation: RequestCancellation(),
    );
    expect(page.items.single.recommendationCard?.asGuest, isTrue);
    expect(
      page.items.single.recommendationPlayback?.appIdentityRevision,
      isNull,
    );
    for (final batch in [1, 2]) {
      await guest.loadFeatured(
        source: FeaturedSource.mobile,
        batch: batch,
        refresh: false,
        seed: (
          video: const VideoId('BV17x411w7KC'),
          cid: '99',
          aid: '170001',
          trackId: 'account-track',
          storyCard: (
            from: 7,
            fromSpmid: 'tm.recommend.0.0',
            requestFrom: 0,
            goto: 'av',
            storyParam: 'account-param',
          ),
        ),
        cancellation: RequestCancellation(),
      );
      final query = transport.uris.last.queryParameters;
      expect(query['bvid'], 'BV17x411w7KC');
      expect(query['cid'], '99');
      expect(query['trackid'], isNull);
      expect(query['story_param'], isEmpty);
    }
    for (final uri in transport.uris) {
      expect(uri.queryParameters, isNot(contains('access_key')));
    }
    for (final headers in transport.headers) {
      expect(headers['buvid'], _device);
      expect(headers['Cookie'], isNull);
      expect(headers['x-bili-mid'], isNull);
      expect(headers['x-bili-aurora-eid'], isEmpty);
    }
    await repository.loadAppRecommendations(
      request: const AppRecommendationRequest(),
      cancellation: RequestCancellation(),
    );
    expect(transport.uris.last.queryParameters['access_key'], 'fixture-token');
    expect(transport.headers.last['x-bili-mid'], '7');
  });

  test(
    'Story keeps the selected channel and separates overlapping feedback IDs',
    () async {
      transport.storyEntries = [
        {
          ..._entry('vertical_av', param: '170001'),
          'track_id': 'story +&',
          'goto': 'vertical_av',
          'dislike_reasons_v3': {
            'dislike': {
              'items': [
                for (final tag in [17, 23])
                  {
                    'id': 3,
                    'title': '不看频道',
                    'sub_title': '#$tag#',
                    'tag_id': tag,
                    'rid': 9,
                    'upper_mid': 52,
                    'action_type': 1,
                    'toast': '已反馈',
                  },
              ],
            },
            'feedback': {
              'items': [
                {'id': 3, 'title': '内容不适'},
              ],
            },
          },
        },
      ];
      final page = await repository.loadFeatured(
        source: FeaturedSource.mobile,
        batch: 1,
        refresh: false,
        cancellation: RequestCancellation(),
      );
      final card = page.items.single.recommendationFeedback!;
      final options = await repository.videoFeedback(
        aid: card.aid,
        ownerMid: card.ownerMid,
        trackId: card.trackId,
        fromSpmid: '',
        story: true,
        storyCard: card,
        cancellation: RequestCancellation(),
      );
      expect(options, same(card));
      expect(transport.uris, hasLength(1));
      expect(card.reasons.map((r) => r.name), [
        '不看频道 #17#',
        '不看频道 #23#',
        '内容不适',
      ]);
      final selected = card.selectReason(card.reasons[1]);
      expect(selected.selectedReason?.toast, '已反馈');
      await repository.rejectRecommendation(
        selected,
        cancellation: RequestCancellation(),
      );
      final uri = transport.uris.last;
      expect(uri.path, '/x/feed/dislike');
      expect(uri.queryParameters, containsPair('id', '170001'));
      expect(uri.queryParameters['goto'], 'vertical_av');
      expect(uri.queryParameters['track_id'], 'story +&');
      expect(
        uri.queryParameters['spmid'],
        'main.ugc-video-detail-vertical.0.0',
      );
      expect(uri.queryParameters['mid'], '52');
      expect(uri.queryParameters['tag_id'], '23');
      expect(uri.queryParameters['rid'], '9');
      expect(uri.queryParameters['reason_id'], '3');
      expect(uri.queryParameters['feedback_id'], isNull);
      expect(transport.headers.last['Cookie'], isNull);
      await repository.rejectRecommendation(
        card.selectReason(card.reasons.last),
        cancellation: RequestCancellation(),
      );
      expect(transport.uris.last.queryParameters['feedback_id'], '3');
      expect(transport.uris.last.queryParameters['reason_id'], isNull);
      expect(transport.uris.last.queryParameters['tag_id'], isNull);
    },
  );

  test('details read reasons on demand, preserving uploader and origin for one write', () async {
    final card = await repository.videoFeedback(
      aid: '170001',
      ownerMid: '52',
      trackId: 'detail',
      story: false,
      fromSpmid: 'tm.recommend.0.0',
      cancellation: RequestCancellation(),
    );
    expect(transport.uris.single.path, '/x/v2/view');
    expect(transport.uris.single.queryParameters['aid'], '170001');
    expect(card.reasons.single.name, '不看作者');
    final selected = card.selectUploader()!;
    await repository.rejectRecommendation(
      selected,
      cancellation: RequestCancellation(),
    );
    final query = transport.uris.last.queryParameters;
    expect(transport.uris.length, 2);
    expect(query['mid'], '52');
    expect(query['reason_id'], '4');
    expect(query['spmid'], 'united.player-video-detail.0.0');
    expect(query['from_spmid'], 'tm.recommend.0.0');
    expect(query['goto'], 'av');
    expect(query['track_id'], 'detail');
    expect(transport.headers.last['x-bili-mid'], '7');
    expect(transport.headers.last['Cookie'], isNull);
    await repository.undoRecommendationFeedback(
      selected,
      cancellation: RequestCancellation(),
    );
    final undo = transport.uris.last;
    expect(undo.path, '/x/feed/dislike/cancel');
    expect(undo.queryParameters['id'], '170001');
    expect(undo.queryParameters['track_id'], 'detail');
    expect(undo.queryParameters['reason_id'], isNull);
    expect(undo.queryParameters['feedback_id'], isNull);
  });

  test(
    'a different video in the reason response cannot supply feedback',
    () async {
      await expectLater(
        repository.videoFeedback(
          aid: '170002',
          ownerMid: '52',
          trackId: '',
          story: true,
          fromSpmid: '',
          cancellation: RequestCancellation(),
        ),
        throwsA(
          isA<AppFailure>().having(
            (error) => error.kind,
            'kind',
            AppFailureKind.protocol,
          ),
        ),
      );
      expect(transport.uris.single.path, '/x/v2/view');
    },
  );

  test(
    'Cookie-only users get Web options before any App feedback attempt',
    () async {
      final legacy = ApiFeedRepository(api, repository.requests);
      final options = await legacy.videoFeedback(
        aid: '170001',
        ownerMid: '52',
        trackId: 'story',
        story: true,
        fromSpmid: '',
        storyCard: RecommendationFeedback.app(
          aid: '170001',
          ownerMid: '52',
          reasons: const [],
          identityRevision: 0,
        ),
        cancellation: RequestCancellation(),
      );
      expect(options.source, RecommendationSource.web);
      expect(options.trackId, 'story');
      expect(options.selectUploader()?.ownerMid, '52');
      expect(transport.uris, isEmpty);
    },
  );

  test(
    'Story keeps card context but sends entry fields only on the first pull',
    () async {
      transport.entries = [
        _entry(
          'vertical_av',
          uri:
              'bilibili://story/170001?jumpFrom=21&request_from=3'
              '&from_spmid=home.custom.0.0&goto=av&trackid=card-track'
              '&story_param=a%252Fb%2B%26%3D&display_id=99&pull=0',
        ),
      ];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final video = page.items.single;
      final attribution = video.recommendationPlayback!;
      final seed = (
        video: VideoId(video.recommendationTarget!.id),
        cid: video.previewCid,
        aid: video.recommendationTarget!.storyAid,
        trackId: attribution.trackId,
        storyCard: attribution.storyCard,
      );
      for (final batch in [1, 2]) {
        await repository.loadFeatured(
          source: FeaturedSource.mobile,
          batch: batch,
          refresh: false,
          seed: seed,
          cancellation: RequestCancellation(),
        );
        final query = transport.uris.last.queryParameters;
        expect(query['display_id'], '$batch');
        expect(query['pull'], batch == 1 ? '1' : '0');
        expect(query['request_from'], '3');
        expect(query['contain'], 'false');
        expect(query['trackid'], 'card-track');
        expect(query['story_param'], 'a%2Fb+&=');
        expect(query['goto'], batch == 1 ? 'av' : '');
        expect(query['from'], batch == 1 ? '21' : isNull);
        expect(query['from_spmid'], batch == 1 ? 'home.custom.0.0' : isNull);
        expect(
          query['spmid'],
          batch == 1 ? 'main.ugc-video-detail-vertical.0.0' : isNull,
        );
      }
    },
  );

  test(
    'Story defaults cover home, mismatched IDs and invalid or duplicate values',
    () async {
      for (final uri in [
        'bilibili://story/170001',
        'bilibili://story/999?jumpFrom=99&story_param=wrong&request_from=3',
        'bilibili://story/170001?jumpFrom=bad&request_from=9999999999'
            '&story_param=one&story_param=two&goto=x%0A&from_spmid=%0D',
      ]) {
        transport.entries = [_entry('vertical_av', uri: uri)];
        final page = await repository.loadAppRecommendations(
          request: const AppRecommendationRequest(),
          cancellation: RequestCancellation(),
        );
        expect(page.items.single.recommendationPlayback?.storyCard, (
          from: 7,
          fromSpmid: 'tm.recommend.0.0',
          requestFrom: 0,
          goto: 'vertical_av',
          storyParam: '',
        ));
      }
    },
  );

  test(
    'unseeded Story and video menu have separate first-page sources',
    () async {
      for (final seeded in [false, true]) {
        await repository.loadFeatured(
          source: FeaturedSource.mobile,
          batch: 1,
          refresh: !seeded,
          seed: seeded
              ? (
                  video: const VideoId('BV17x411w7KC'),
                  cid: '99',
                  aid: '170001',
                  trackId: null,
                  storyCard: null,
                )
              : null,
          cancellation: RequestCancellation(),
        );
        final query = transport.uris.last.queryParameters;
        expect(query['aid'], seeded ? '170001' : isNull);
        expect(query['from'], '6');
        expect(query['from_spmid'], seeded ? 'main.ugc-video-detail.0.0' : '');
        expect(
          query['spmid'],
          seeded
              ? 'main.ugc-video-detail-vertical.0.0'
              : 'main.switch-mode.story.0',
        );
        expect(query['pull'], '1');
        expect(query['request_from'], '0');
        expect(query['contain'], 'false');
        expect(query['story_param'], '');
        expect(query['goto'], '');
      }
    },
  );

  for (final (column, ratio) in [
    for (final column in appRecommendationColumns)
      for (final ratio in CardCoverRatio.values) (column, ratio),
  ]) {
    testWidgets(
      '$column uses the feed artwork and report style with $ratio cards',
      (tester) async {
        final singleColumn = column == 1 || column == 3;
        await tester.binding.setSurfaceSize(const Size(390, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        const cover = 'https://i0.hdslb.com/bfs/archive/cover.jpg';
        const cover43 = 'https://i0.hdslb.com/bfs/archive/cover43.jpg';
        transport.entries = [
          for (final (aid, reason) in [
            ('170001', '已关注'),
            ('170002', '3万点赞'),
            ('170003', null),
          ])
            {
              ..._entry('av', param: aid),
              'card_type': singleColumn
                  ? 'large_cover_single_v9'
                  : 'small_cover_v2',
              'title': '视频 $aid',
              'player_args': {'aid': aid, 'cid': 99},
              'cover': cover,
              'cover43': cover43,
              'pubdate': 1793505600,
              if (reason != null) 'rcmd_reason_style': {'text': reason},
              'like_button': {'aid': aid, 'count': 23100, 'show_count': true},
            },
        ];
        final page = await tester.runAsync(
          () => repository.loadAppRecommendations(
            request: AppRecommendationRequest(column: column),
            cancellation: RequestCancellation(),
          ),
        );
        expect(transport.uris.single.queryParameters['column'], '$column');
        expect(
          page!.items.first.recommendationCard!.appReportFields['style'],
          singleColumn ? '3' : '2',
        );
        expect(page.items.last.recommendationReason, isNull);
        expect(
          page.items.last.recommendationCard!.appReportFields.containsKey(
            'rcmd_reason',
          ),
          isFalse,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [feedRepositoryProvider.overrideWithValue(repository)],
            child: MaterialApp(
              home: Scaffold(
                body: ResponsiveLayoutScope(
                  settings: ResponsiveLayoutSettings(
                    cardCoverRatios: {CardCoverGroup.home: ratio},
                  ),
                  child: CustomScrollView(
                    slivers: [
                      FeedVideoGrid(
                        items: page.items,
                        channel: HomeChannel.recommended,
                        onReject: (_, _) {},
                        onUndo: (_) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('已关注'), findsOneWidget);
        expect(find.text('3万点赞'), findsOneWidget);
        expect(find.text('视频 170003'), findsOneWidget);
        expect(find.text('2.3万点赞'), findsNothing);
        final thumbnail = find.descendant(
          of: find.byType(VideoCard).first,
          matching: find.byType(AppCoverImage),
        );
        final size = tester.getSize(thumbnail);
        expect(size.aspectRatio, closeTo(ratio.aspectRatio, .001));
        final image = tester.widget<AppCoverImage>(thumbnail);
        expect(image.url, ratio == CardCoverRatio.standard ? cover43 : cover);
        expect(image.fit, BoxFit.cover);
        expect(transport.uris.single.path, '/x/v2/feed/index');
      },
    );
  }

  testWidgets('App live recommendation shows the anchor and opens its room', (
    tester,
  ) async {
    transport.entries = [
      {
        ..._entry('live', uri: 'https://live.bilibili.com/777?trackid=test'),
        'title': '直播推荐',
        'args': {'up_id': 7, 'up_name': '测试主播'},
        'desc_button': {'text': '进入直播间'},
      },
    ];
    final page = await tester.runAsync(
      () => repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      ),
    );
    final opened = <Uri>[];
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: CustomScrollView(
              slivers: [
                FeedVideoGrid(
                  items: page!.items,
                  channel: HomeChannel.recommended,
                  onReject: (_, _) {},
                  onUndo: (_) {},
                ),
              ],
            ),
          ),
        ),
        GoRoute(
          path: '/live/:roomId',
          builder: (_, state) => Text('房间 ${state.pathParameters['roomId']}'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          feedRepositoryProvider.overrideWithValue(repository),
          externalLinkOpenerProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return true;
          }),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试主播'), findsOneWidget);
    await tester.tap(find.text('直播推荐'));
    await tester.pumpAndSettle();
    expect(find.text('房间 777'), findsOneWidget);
    expect(opened, isEmpty);
  });

  test(
    'App card attribution preserves the URI track, target and account epoch',
    () async {
      transport.entries = [
        {'can_play': 0},
        {
          ..._entry('av', uri: 'bilibili://video/170001?trackid=av%252Ftrack'),
          'track_id': 'card-track',
          'args': {
            'track_id': 'click-track',
            'up_id': 8,
            'tid': '19',
            'rid': '20',
            'extra_info': {'secret': 'ignored'},
          },
          'pos_rec_unique_id': 'rank-5',
          'material_id': 23,
          'rcmd_reason_style': {'text': '已关注'},
        },

        _entry(
          'bangumi',
          param: '7',
          uri: 'bilibili://bangumi/play/ep7?trackid=episode-track',
        ),
      ];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final card = page.items[0].recommendationCard!;
      expect(card.trackId, 'card-track');
      expect(card.clickTrackId, 'click-track');
      expect(card.responsePosition, 2);
      expect(card.appReportFields, {
        'style': '2',
        'title': 'av 推荐',
        'up_id': '8',
        'tid': '19',
        'rid': '20',
        'card_rel_id': 'rank-5',
        'card_material_id': '23',
        'rcmd_reason': '已关注',
      });
      expect(
        page.items.first.recommendationPlayback?.appIdentityRevision,
        identity.revision,
      );
      expect(card.source, RecommendationSource.app);
      expect(card.identityRevision, identity.revision);
      expect(page.items[1].recommendationCard?.id, '7');
      expect(page.items[0].recommendationPlayback?.trackId, 'av%2Ftrack');
      expect(
        page.items[0].recommendationPlayback?.matches(
          page.items[0].id.value,
          0,
        ),
        isTrue,
      );
      expect(page.items[1].recommendationPlayback?.episodeId, '7');
      expect(
        page.items[1].recommendationPlayback?.matches(
          'resolved-video',
          0,
          episode: '7',
        ),
        isTrue,
      );
      expect(
        page.items[0].recommendationPlayback?.matches(
          page.items[0].id.value,
          1,
        ),
        isFalse,
      );
    },
  );

  test(
    'paginated double-column cards retain their App origin without a track id',
    () async {
      transport.entries = [_entry('av')];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(
          cursor: '123',
          reason: AppRecommendationLoadReason.loadMore,
        ),
        cancellation: RequestCancellation(),
      );
      expect(transport.uris.single.queryParameters['column'], '4');
      expect(transport.uris.single.queryParameters['idx'], '123');
      final video = page.items.single;
      expect(video.recommendationCard!.appReportFields, {
        'style': '2',
        'title': 'av 推荐',
      });
      expect(
        video.recommendationPlayback!.appIdentityRevision,
        identity.revision,
      );
      expect(video.recommendationPlayback!.trackId, isNull);
    },
  );

  test(
    'inline AV cards open as videos and retain their feed identity',
    () async {
      transport.entries = [
        {
          ..._entry('inline_av_v2'),
          'args': {'up_id': 7},
          'up_args': {'up_name': '列表作者'},
          'track_id': 'inline-track',
        },
      ];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final video = page.items.single;
      expect(video.author, '列表作者');
      expect(video.authorId?.value, '7');
      expect(video.id, const VideoId('BV17x411w7KC'));
      expect(video.recommendationTarget, isNull);
      expect(video.recommendationPlayback?.matches(video.id.value, 0), isTrue);
      expect(video.recommendationPlayback?.trackId, 'inline-track');
      expect(video.recommendationCard?.cardGoto, 'inline_av_v2');
      expect(video.recommendationFeedback?.goto, 'inline_av_v2');
      expect(video.recommendationFeedback?.aid, '42');
    },
  );

  test('Web and desktop cards retain their own response profile', () async {
    transport.webEntries = [
      {
        'bvid': 'BV17x411w7KC',
        'id': 42,
        'goto': 'av',
        'cid': 19,
        'track_id': 'sample',
        'title': '推荐',
      },
    ];
    final web = await repository.loadFeed(
      page: 1,
      categoryId: null,
      cancellation: RequestCancellation(),
    );
    final desktop = await repository.loadDesktopRecommendations(
      page: 1,
      cancellation: RequestCancellation(),
    );
    final card = web.items.single.recommendationCard!;
    expect(
      (card.source, card.freshType, card.id, card.cid, card.trackId),
      (RecommendationSource.web, 4, '42', '19', 'sample'),
    );
    final pc = desktop.items.single.recommendationCard!;
    expect((pc.source, pc.freshType), (RecommendationSource.desktop, 0));
  });
  test(
    'uploader filtering uses video names across sources and skips card labels',
    () async {
      transport.entries = [
        {
          ..._entry('av'),
          'args': {'up_name': '系列作者'},
        },
        {
          ..._entry('vertical_av'),
          'up_args': {'up_name': '系列作者'},
        },
        _entry('av'),
        _entry('bangumi'),
        _entry('picture', uri: 'bilibili://video/170001'),
      ];
      transport.webEntries = [
        {
          'bvid': 'BV17x411w7KC',
          'title': '推荐',
          'owner': {'name': '系列作者'},
        },
      ];
      final app = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final web = await repository.loadFeed(
        page: 1,
        categoryId: null,
        cancellation: RequestCancellation(),
      );
      final desktop = await repository.loadDesktopRecommendations(
        page: 1,
        cancellation: RequestCancellation(),
      );
      final filter = RecommendationFilter(
        RecommendationSettings(uploaderKeywords: ['系列']),
      );
      bool allows(VideoSummary video) =>
          filter.allows(video, RecommendationSurface.recommended);
      expect(app.items.map(allows), [false, false, true, true, true]);
      expect(allows(web.items.single), isFalse);
      expect(allows(desktop.items.single), isFalse);
      expect(
        transport.uris.where((uri) => uri.path.endsWith('/view')),
        isEmpty,
      );
    },
  );

  test(
    'Web and App recommendation mappings preserve publication timestamps',
    () async {
      const seconds = 1793505600;
      transport.entries = [
        {..._entry('av'), 'pubdate': seconds},
        _entry('av'),
      ];
      transport.webEntries = [
        {'bvid': 'BV17x411w7KC', 'title': 'Web 推荐', 'pubdate': seconds},
        {'bvid': 'BV17x411w7KC', 'title': '没有时间'},
      ];
      final expected = [
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true),
        null,
      ];
      final app = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final web = await repository.loadFeed(
        page: 1,
        categoryId: null,
        cancellation: RequestCancellation(),
      );
      expect(app.items.map((item) => item.publishedAt), expected);
      expect(web.items.map((item) => item.publishedAt), expected);
      expect(
        transport.uris.where((uri) => uri.path.endsWith('/view')),
        isEmpty,
      );
    },
  );

  test(
    'Web and App mappings retain independent reasons and follow metadata',
    () async {
      transport.entries = [
        {..._entry('av'), 'rcmd_reason': ' 3万点赞 ', 'is_followed': 1},
        {..._entry('av', param: '43'), 'rcmd_reason': '新关注'},
        _entry('av', param: '44'),
      ];
      final app = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      expect(app.items.map((item) => item.recommendationReason), [
        '3万点赞',
        null,
        null,
      ]);
      expect(app.items.map((item) => item.isFollowed), [true, true, null]);

      transport.webEntries = [
        {
          'bvid': 'BV17x411w7KC',
          'title': 'Web 推荐',
          'rcmd_reason': {'content': ' 3万点赞 '},
          'is_followed': 1,
        },
        {'bvid': 'BV17x411w7KC', 'title': 'Web 推荐', 'is_followed': 1},
        {'bvid': 'BV17x411w7KC', 'title': 'Web 推荐'},
      ];
      final web = await repository.loadFeed(
        page: 1,
        categoryId: null,
        cancellation: RequestCancellation(),
      );
      expect(web.items.map((item) => item.recommendationReason), [
        '3万点赞',
        null,
        null,
      ]);
      expect(web.items.map((item) => item.isFollowed), [true, true, null]);
    },
  );

  test('different playable types keep distinct keys, destinations and feedback IDs', () async {
    transport.entries = [
      _entry('av'),
      _entry('bangumi'),
      _entry(
        'picture',
        param: '9007199254740993123',
        uri: 'bilibili://following/9007199254740993123',
      ),
      _entry(
        'vertical_av',
        uri: 'bilibili://video/170001?player_width=1080&player_height=1920',
      ),
      _entry('future_card'),
    ];
    final page = await repository.loadAppRecommendations(
      request: const AppRecommendationRequest(),
      cancellation: RequestCancellation(),
    );
    expect(page.items.length, 5);
    expect(page.items.map((item) => item.id).toSet().length, 5);
    expect(page.items.first.id, const VideoId('BV17x411w7KC'));
    expect(page.items.first.recommendationTarget, isNull);
    final episode = page.items[1];
    expect(episode.id.isValid, isFalse);
    expect(
      episode.recommendationTarget?.kind,
      RecommendationTargetKind.episode,
    );
    expect(episode.recommendationTarget?.id, '42');
    expect(episode.author, '系列作者');
    final dynamic = page.items[2].recommendationTarget;
    expect(dynamic?.kind, RecommendationTargetKind.dynamic);
    expect(
      dynamic?.url,
      Uri.parse('https://t.bilibili.com/9007199254740993123'),
    );
    expect(
      page.items[3].recommendationTarget?.kind,
      RecommendationTargetKind.video,
    );
    expect(page.items[3].recommendationTarget?.id, 'BV17x411w7KC');
    expect(page.items[3].recommendationTarget?.story, isTrue);
    expect(page.items[3].recommendationTarget?.storyAid, '170001');
    expect(
      page.items.last.recommendationTarget?.kind,
      RecommendationTargetKind.unsupported,
    );
    final feedback = episode.recommendationFeedback!;
    final selected = feedback.selectReason(feedback.reasons.single);
    expect(selected.goto, 'bangumi');
    expect(
      selected.aid,
      '42',
      reason: 'Feedback uses param, not player_args.aid',
    );
    await repository.rejectRecommendation(
      selected,
      cancellation: RequestCancellation(),
    );
    expect(transport.uris.last.queryParameters['id'], '42');
    expect(transport.uris.last.queryParameters['goto'], 'bangumi');
    await repository.undoRecommendationFeedback(
      selected,
      cancellation: RequestCancellation(),
    );
    expect(transport.uris.last.path, '/x/feed/dislike/cancel');
    expect(transport.uris.last.queryParameters['id'], '42');
    expect(transport.uris.last.queryParameters['goto'], 'bangumi');
  });

  test(
    'App uploader shortcut uses only the returned dislike reason 4',
    () async {
      const feedbackGroup = {
        'type': 'feedback',
        'reasons': [
          {'id': 4, 'name': '封面党'},
        ],
      };
      transport.entries = [
        {
          ..._entry('av', param: '170001'),
          'three_point_v2': [
            feedbackGroup,
            {
              'type': 'dislike',
              'reasons': [
                {'id': 4, 'name': 'UP主:测试作者'},
              ],
            },
          ],
        },
        {
          ..._entry('av', param: '170002'),
          'three_point_v2': [feedbackGroup],
        },
      ];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      final available = page.items.first.recommendationFeedback!;
      final unavailable = page.items.last.recommendationFeedback!;
      expect(available.supportsUploaderFeedback, isTrue);
      expect(unavailable.supportsUploaderFeedback, isFalse);
      expect(unavailable.selectUploader(), isNull);
      final selected = available.selectUploader()!;
      expect(selected.selectedReason?.name, 'UP主:测试作者');
      expect(selected.target, RecommendationFeedbackTarget.uploader);
      await repository.rejectRecommendation(
        selected,
        cancellation: RequestCancellation(),
      );
      final uri = transport.uris.last;
      expect(uri.path, '/x/feed/dislike');
      expect(uri.queryParameters['reason_id'], '4');
      expect(uri.queryParameters['feedback_id'], isNull);
    },
  );

  test(
    'playable URI variants map without trusting malformed or non-public links',
    () async {
      final cases = [
        ('bilibili://bangumi/season/99', RecommendationTargetKind.season, '99'),
        (
          'bilibili://bangumi/play/ep123',
          RecommendationTargetKind.episode,
          '123',
        ),
        ('bilibili://live/777', RecommendationTargetKind.live, '777'),
        (
          'bilibili://video/BV17x411w7KC',
          RecommendationTargetKind.video,
          'BV17x411w7KC',
        ),
        (
          'https://www.bilibili.com/opus/42',
          RecommendationTargetKind.external,
          '',
        ),
        ('file:///C:/private', RecommendationTargetKind.unsupported, ''),
        ('https://evil.example/42', RecommendationTargetKind.unsupported, ''),
        (
          'https://name@www.bilibili.com/42',
          RecommendationTargetKind.unsupported,
          '',
        ),
        (
          'https://www.bilibili.com:444/42',
          RecommendationTargetKind.unsupported,
          '',
        ),
        (
          'bilibili://bangumi/season/invalid',
          RecommendationTargetKind.unsupported,
          '',
        ),
      ];
      transport.entries = [
        for (var i = 0; i < cases.length; i++)
          _entry('future_card', param: '${i + 1}', uri: cases[i].$1),
      ];
      final page = await repository.loadAppRecommendations(
        request: const AppRecommendationRequest(),
        cancellation: RequestCancellation(),
      );
      for (var i = 0; i < cases.length; i++) {
        final target = page.items[i].recommendationTarget;
        expect(target?.kind, cases[i].$2, reason: cases[i].$1);
        expect(target?.id, cases[i].$3, reason: cases[i].$1);
      }
    },
  );
}

final class _Session implements AppSessionCredentialsPort {
  @override
  AppSessionCredentials get appCredentials => AppSessionCredentials(
    mid: '7',
    accessToken: 'fixture-token',
    expiresAt: DateTime.utc(2099),
    buvid: _device,
  );
  @override
  Future<void> invalidateAppCredentials(AppSessionCredentials expected) async {}
}

final class _Secure implements CredentialStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<void> write(String value) async {}
  @override
  Future<void> delete() async {}
}

final class _Transport implements ApiTransport, ApiJsonTransport {
  List<Map<String, Object?>> entries = [];
  List<Map<String, Object?>> storyEntries = [];
  List<Map<String, Object?>> webEntries = [];
  final uris = <Uri>[];
  final headers = <Map<String, String>>[];
  @override
  Future<ApiHttpResponse> postJson(
    Uri uri, {
    required Map<String, Object?> body,
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) =>
      get(uri, headers: headers, timeout: timeout, cancellation: cancellation);
  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    uris.add(uri);
    this.headers.add(headers);
    return ApiHttpResponse(
      200,
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'code': 0,
            'data': switch (uri.path) {
              '/xlive/web-interface/v1/index/getList' => {
                'recommend_room_list': [],
              },
              '/x/v2/feed/index' => {'items': entries},
              '/x/v2/feed/index/story' => {'items': storyEntries},
              '/x/v2/view' => {
                'aid': 170001,
                'dislike_reasons_v2': {
                  'reasons': [
                    {'id': 4, 'mid': 52, 'name': '不看作者'},
                  ],
                },
              },
              '/x/web-interface/nav' => {
                'wbi_img': {
                  'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
                  'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
                },
              },
              '/x/web-interface/wbi/index/top/feed/rcmd' ||
              '/x/web-interface/index/top/feed/rcmd' => {'item': webEntries},
              _ => null,
            },
          }),
        ),
      ),
      const {},
    );
  }
}
