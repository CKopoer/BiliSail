import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/shared/ui/dynamic_post_card.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/presentation/home_content.dart';
import 'package:bilisail/features/feed/presentation/home_feed_cards.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/bili_badges.dart';

import '../../support/material_tooltip_finder.dart';

void main() {
  testWidgets('wide live recommendations expand child areas before filtering', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _Repository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [homeRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: ThemeData(visualDensity: VisualDensity.compact),
          home: const Scaffold(
            body: HomeContent(
              channel: HomeChannel.live,
              section: '推荐直播',
              isSignedIn: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final game = find.widgetWithText(TextButton, '单机');
    final music = find.widgetWithText(TextButton, '演奏');
    final parent = find.text('游戏');
    final parentRect = tester.getRect(parent);
    final room = find.byType(LiveRoomCard).first;
    final initialTop = tester.getTopLeft(room).dy;
    final initialCalls = repository.calls.length;
    expect(game, findsNothing);
    expect(music, findsNothing);

    await tester.tap(findMaterialTooltip('展开分区'));
    await tester.pumpAndSettle();
    expect(tester.getRect(parent), parentRect);
    expect(game.hitTestable(), findsOneWidget);
    expect(music.hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(game).dy,
      greaterThan(tester.getBottomLeft(parent).dy),
    );
    expect(
      tester.getTopLeft(room).dy,
      greaterThan(tester.getBottomLeft(music).dy),
    );

    tester.view.physicalSize = const Size(599, 900);
    await tester.pumpAndSettle();
    expect(game, findsNothing);
    expect(music, findsNothing);
    expect(parent.hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(600, 900);
    await tester.pumpAndSettle();
    expect(game.hitTestable(), findsOneWidget);
    expect(music.hitTestable(), findsOneWidget);

    await tester.tap(findMaterialTooltip('收起分区'));
    await tester.pumpAndSettle();
    expect(tester.getRect(parent), parentRect);
    expect(game, findsNothing);
    expect(music, findsNothing);
    expect(tester.getTopLeft(room).dy, initialTop);
    expect(repository.calls, hasLength(initialCalls));

    await tester.tap(findMaterialTooltip('展开分区'));
    await tester.pumpAndSettle();
    await tester.tap(music);
    await tester.pumpAndSettle();
    expect(repository.calls.skip(initialCalls).map((q) => q.folderId), [
      '3:31',
    ]);
    expect(game, findsNothing);
    expect(music.hitTestable(), findsOneWidget);

    await tester.tap(findMaterialTooltip('收起分区'));
    await tester.pumpAndSettle();
    expect(music.hitTestable(), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '全部').last);
    await tester.pumpAndSettle();
    expect(repository.calls.last.folderId, '3');
    expect(tester.takeException(), isNull);
  });

  for (final (channel, group) in [
    (HomeChannel.videoDynamic, CardCoverGroup.videoDynamic),
    (HomeChannel.live, CardCoverGroup.home),
    (HomeChannel.favorites, CardCoverGroup.mine),
    (HomeChannel.watchLater, CardCoverGroup.mine),
  ]) {
    testWidgets('${channel.name} grid tracks its own cover ratio', (
      tester,
    ) async {
      final settings = ValueNotifier(const ResponsiveLayoutSettings.defaults());
      addTearDown(settings.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeRepositoryProvider.overrideWithValue(_Repository())],
          child: MaterialApp(
            home: ValueListenableBuilder(
              valueListenable: settings,
              builder: (context, value, child) =>
                  ResponsiveLayoutScope(settings: value, child: child!),
              child: Scaffold(
                body: HomeContent(
                  channel: channel,
                  section: channel.sections.first,
                  isSignedIn: true,
                ),
              ),
            ),
          ),
        ),
      );
      for (final changed in CardCoverGroup.values) {
        settings.value = ResponsiveLayoutSettings(
          cardCoverRatios: {changed: CardCoverRatio.standard},
        );
        await tester.pumpAndSettle();
        final card = find
            .byType(channel == HomeChannel.live ? LiveRoomCard : VideoCard)
            .first;
        final cover = find
            .descendant(of: card, matching: find.byType(AspectRatio))
            .first;
        expect(
          tester.getSize(cover).aspectRatio,
          closeTo(changed == group ? 4 / 3 : 16 / 9, .001),
        );
      }
    });
  }

  for (final width in [375.0, 1920.0]) {
    testWidgets('dynamic is a centered single column at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [homeRepositoryProvider.overrideWithValue(_Repository())],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: const Scaffold(
              body: HomeContent(
                channel: HomeChannel.dynamic,
                section: '全部',
                isSignedIn: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byType(DynamicPostCard).evaluate().length,
        inInclusiveRange(2, 6),
      );
      final first = tester.getRect(find.byType(DynamicPostCard).first);
      final second = tester.getRect(find.byType(DynamicPostCard).at(1));
      expect(first.left, second.left);
      expect(second.top, greaterThan(first.bottom));
      expect(first.width, lessThanOrEqualTo(780));
      expect(first.center.dx, width / 2);
      await tester.scrollUntilVisible(
        find.text('动态内容5'),
        300,
        scrollable: find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(find.text('动态内容5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final width in [320.0, 800.0, 1920.0]) {
    for (final (channel, section) in [
      (HomeChannel.favorites, '默认收藏夹'),
      (HomeChannel.watchLater, '全部'),
      (HomeChannel.watchLater, '未看完'),
    ]) {
      testWidgets(
        '${channel.name} $section uses common cards at $width with enlarged text',
        (tester) async {
          tester.view.physicalSize = Size(width, 1200);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                homeRepositoryProvider.overrideWithValue(_Repository()),
              ],
              child: MaterialApp(
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(2)),
                  child: child!,
                ),
                home: Scaffold(
                  body: HomeContent(
                    channel: channel,
                    section: section,
                    isSignedIn: true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final mountedCards = find.byType(VideoCard).evaluate().length;
          expect(mountedCards, inInclusiveRange(2, 6));
          expect(find.text('2万'), findsNWidgets(mountedCards));
          expect(find.text('100'), findsNWidgets(mountedCards));
          expect(find.text('02:05'), findsNWidgets(mountedCards));
          expect(find.text('测试UP'), findsNWidgets(mountedCards));
          expect(find.text('今天投稿'), findsNWidgets(mountedCards));
          final first = tester.getRect(find.byType(VideoCard).first);
          final inset = width < 600 ? 4.0 : 20.0;
          expect(first.left, inset);
          expect(first.width, lessThanOrEqualTo(width - inset * 2));
          await tester.scrollUntilVisible(
            find.text('这是第5条视频或直播标题'),
            300,
            scrollable: find.descendant(
              of: find.byType(CustomScrollView),
              matching: find.byType(Scrollable),
            ),
          );
          final lastCard = find.ancestor(
            of: find.text('这是第5条视频或直播标题'),
            matching: find.byType(VideoCard),
          );
          expect(
            find.descendant(of: lastCard, matching: find.text('2万')),
            findsOneWidget,
          );
          expect(
            find.descendant(of: lastCard, matching: find.text('今天投稿')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
    for (final channel in [HomeChannel.videoDynamic, HomeChannel.live]) {
      testWidgets('${channel.name} fits $width and preserves metadata', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _Repository();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [homeRepositoryProvider.overrideWithValue(repository)],
            child: MaterialApp(
              home: Scaffold(
                body: HomeContent(
                  channel: channel,
                  section: channel.sections.first,
                  isSignedIn: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (channel == HomeChannel.videoDynamic) {
          expect(find.text('投稿视频'), findsNothing);
          expect(
            find.byType(VideoDynamicCard).evaluate().length,
            inInclusiveRange(2, 6),
          );
          final mountedCards = find.byType(VideoCard).evaluate().length;
          expect(mountedCards, inInclusiveRange(2, 6));
          expect(find.byType(BiliUpBadge), findsNothing);
          expect(find.text('2万'), findsNWidgets(mountedCards));
          expect(find.text('100'), findsNWidgets(mountedCards));
          expect(find.text('今天投稿'), findsNWidgets(mountedCards));
          final a = tester.getTopLeft(find.byType(VideoDynamicCard).at(0));
          final b = tester.getTopLeft(find.byType(VideoDynamicCard).at(1));
          expect(a.dy, b.dy);
        } else {
          expect(
            find.byType(LiveRoomCard).evaluate().length,
            inInclusiveRange(2, 6),
          );
          final a = tester.getTopLeft(find.byType(LiveRoomCard).at(0));
          final b = tester.getTopLeft(
            find.byType(LiveRoomCard).at(width == 1920 ? 4 : 0),
          );
          expect(a.dy, b.dy);
          await tester.tap(find.text('游戏'));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(TextButton, '单机'));
          await tester.pumpAndSettle();
          expect(repository.calls.last.folderId, '2:21');
          expect(tester.takeException(), isNull);
        }
      });
    }
  }
}

final class _Repository implements HomeRepository {
  final calls = <HomeQuery>[];
  @override
  String get accountScope => 'guest';
  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    calls.add(query);
    if (query.section == '全部分区') {
      return const HomePage([
        HomeEntry(
          id: '2',
          title: '游戏',
          kind: HomeEntryKind.folder,
          children: [
            HomeEntry(id: '2:21', title: '单机', kind: HomeEntryKind.folder),
          ],
        ),
        HomeEntry(
          id: '3',
          title: '音乐',
          kind: HomeEntryKind.folder,
          children: [
            HomeEntry(id: '3:31', title: '演奏', kind: HomeEntryKind.folder),
          ],
        ),
      ], hasMore: false);
    }
    return HomePage(
      List.generate(
        6,
        (i) => HomeEntry(
          id: '$i',
          dynamicPost: query.channel == HomeChannel.dynamic
              ? DynamicPost(id: '$i', authorName: '动态作者', text: '动态内容$i')
              : null,
          title: '这是第$i条视频或直播标题',
          kind: query.channel == HomeChannel.live
              ? HomeEntryKind.live
              : HomeEntryKind.video,
          authorName: '测试UP',
          duration: const Duration(seconds: 125),
          bvid: query.channel == HomeChannel.live
              ? null
              : 'BV${i.toString().padLeft(10, '0')}',
          publishText: '今天投稿',
          playCountText: '2万',
          danmakuCountText: '100',
          popularityText: '8万',
          areaName: '单机',
        ),
      ),
      hasMore: false,
    );
  }
}
