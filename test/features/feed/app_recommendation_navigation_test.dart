import 'package:bilisail/core/platform/external_links.dart';
import 'package:bilisail/domain/recommendation_playback_context.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/features/playback/application/recommendation_playback_registry.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/presentation/feed_video_grid.dart';
import 'package:bilisail/shared/application/recommendation_filter_provider.dart';
import 'package:bilisail/shared/ui/card_cover_badge.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_card_cover.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  testWidgets(
    'App video click routes an opaque reference and retains server attribution',
    (tester) async {
      final registry = RecommendationPlaybackRegistry();
      const id = VideoId('BV17x411w7KC');
      const attribution = RecommendationPlaybackContext(
        videoId: 'BV17x411w7KC',
        trackId: 'raw-private-track',
        sessionEpoch: 0,
      );
      Uri? destination;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: CustomScrollView(
                slivers: [
                  FeedVideoGrid(
                    items: [
                      VideoSummary(
                        id: id,
                        title: 'tracked video',
                        coverUrl: '',
                        author: '',
                        duration: Duration.zero,
                        recommendationPlayback: attribution,
                      ),
                    ],
                    channel: HomeChannel.popular,
                    onReject: (_, _) {},
                    onUndo: (_) {},
                  ),
                ],
              ),
            ),
          ),
          GoRoute(
            path: '/video/:id',
            builder: (_, state) {
              destination = state.uri;
              return const Scaffold(body: Text('player'));
            },
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recommendationPlaybackRegistryProvider.overrideWithValue(registry),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      tester.widget<VideoCard>(find.byType(VideoCard)).onTap();
      await tester.pumpAndSettle();
      expect(destination.toString(), isNot(contains(attribution.trackId)));
      expect(
        registry.resolve(destination?.queryParameters['recommendation'], id, 0),
        same(attribution),
      );
      expect(
        registry.resolve(destination?.queryParameters['recommendation'], id, 1),
        isNull,
      );
    },
  );

  for (final (kind, id, route) in [
    (RecommendationTargetKind.episode, '42', '/pgc/episode/42'),
    (RecommendationTargetKind.season, '99', '/pgc/season/99'),
    (RecommendationTargetKind.live, '777', '/live/777'),
    (RecommendationTargetKind.video, 'BV17x411w7KC', '/video/BV17x411w7KC'),
  ]) {
    testWidgets('accepted $kind opens its own destination', (tester) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => _grid(RecommendationTarget(kind: kind, id: id)),
          ),
          GoRoute(
            path: route,
            builder: (_, _) => const Scaffold(body: Text('正确内容')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)),
      );
      await tester.pumpAndSettle();
      final badge = find.byType(CardCoverBadge);
      if (kind == RecommendationTargetKind.live) {
        expect(find.text('直播'), findsOneWidget);
        final cover = find.byType(VideoCardCover);
        expect(
          tester.getTopLeft(badge) - tester.getTopLeft(cover),
          const Offset(8, 8),
        );
      } else {
        expect(badge, findsNothing);
      }
      tester.widget<VideoCard>(find.byType(VideoCard)).onTap();
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, route);
      expect(find.text('正确内容'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Story parameters stay in the epoch-bound registry, off the URL',
    (tester) async {
      const id = 'BV17x411w7KC';
      const context = RecommendationPlaybackContext(
        videoId: id,
        sessionEpoch: 0,
        storyCard: (
          from: 7,
          fromSpmid: 'tm.recommend.0.0',
          requestFrom: 3,
          goto: 'av',
          storyParam: 'opaque-story-data',
        ),
      );
      final registry = RecommendationPlaybackRegistry();
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => _grid(
              const RecommendationTarget(
                kind: RecommendationTargetKind.video,
                id: id,
                story: true,
                storyAid: '170001',
              ),
              attribution: context,
            ),
          ),
          GoRoute(path: '/story/:id', builder: (_, _) => const Scaffold()),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recommendationSettingsProvider.overrideWithValue(
              RecommendationSettings(openStoryCardsInFeed: true),
            ),
            recommendationPlaybackRegistryProvider.overrideWithValue(registry),
          ],
          child: MaterialApp.router(
            theme: ThemeData(platform: TargetPlatform.android),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.widget<VideoCard>(find.byType(VideoCard)).onTap();
      await tester.pumpAndSettle();
      final uri = router.routeInformationProvider.value.uri;
      expect(uri.path, '/story/$id');
      expect(uri.toString(), isNot(contains('opaque-story-data')));
      final key = uri.queryParameters['recommendation'];
      expect(
        registry.resolve(key, const VideoId(id), 0)?.storyCard,
        context.storyCard,
      );
      expect(registry.resolve(key, const VideoId(id), 1), isNull);
    },
  );

  for (final (platform, enabled, opensStory) in [
    (TargetPlatform.android, true, true),
    (TargetPlatform.android, false, false),
    (TargetPlatform.iOS, true, true),
    (TargetPlatform.iOS, false, false),
    (TargetPlatform.windows, true, false),
  ]) {
    testWidgets('Story card opens the expected page on $platform ($enabled)', (
      tester,
    ) async {
      const id = 'BV17x411w7KC';
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => _grid(
              const RecommendationTarget(
                kind: RecommendationTargetKind.video,
                id: id,
                story: true,
                storyAid: '170001',
              ),
              cid: '123',
            ),
          ),
          for (final path in ['/story/:id', '/video/:id'])
            GoRoute(
              path: path,
              builder: (_, _) => const Scaffold(body: Text('视频')),
            ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            recommendationSettingsProvider.overrideWithValue(
              RecommendationSettings(openStoryCardsInFeed: enabled),
            ),
          ],
          child: MaterialApp.router(
            theme: ThemeData(platform: platform),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.widget<VideoCard>(find.byType(VideoCard)).onTap();
      await tester.pumpAndSettle();
      final uri = router.routeInformationProvider.value.uri;
      expect(uri.path, opensStory ? '/story/$id' : '/video/$id');
      expect(uri.queryParameters, {
        'cid': '123',
        if (opensStory) 'aid': '170001',
      });
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('dynamic recommendation uses the explicit link opener', (
    tester,
  ) async {
    final opened = <Uri>[];
    final url = Uri.parse('https://t.bilibili.com/9007199254740993123');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          externalLinkOpenerProvider.overrideWithValue((uri) async {
            opened.add(uri);
            return true;
          }),
        ],
        child: MaterialApp(
          home: _grid(
            RecommendationTarget(
              kind: RecommendationTargetKind.dynamic,
              url: url,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.widget<VideoCard>(find.byType(VideoCard)).onTap();
    await tester.pumpAndSettle();
    expect(opened, [url]);
    expect(tester.takeException(), isNull);
  });
}

Widget _grid(
  RecommendationTarget target, {
  String? cid,
  RecommendationPlaybackContext? attribution,
}) => Scaffold(
  body: CustomScrollView(
    slivers: [
      FeedVideoGrid(
        items: [
          VideoSummary(
            id: const VideoId('app:fixture:42'),
            title: '推荐内容',
            coverUrl: '',
            author: '',
            duration: Duration.zero,
            previewCid: cid,
            recommendationTarget: target,
            recommendationPlayback: attribution,
          ),
        ],
        channel: HomeChannel.recommended,
        onReject: (_, _) {},
        onUndo: (_) {},
      ),
    ],
  ),
);
