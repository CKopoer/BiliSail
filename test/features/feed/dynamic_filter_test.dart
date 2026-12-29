import 'package:bilisail/domain/content_filter.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/feed/application/home_controller.dart';
import 'package:bilisail/features/feed/domain/home_channel.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/presentation/home_content.dart';
import 'package:bilisail/features/feed/presentation/home_feed_cards.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/shared/ui/dynamic_post_interactions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  for (final channel in [HomeChannel.dynamic, HomeChannel.videoDynamic]) {
    testWidgets(
      '${channel.name} filters the retained feed and restores it locally',
      (tester) async {
        tester.view.physicalSize = const Size(960, 1200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _Feed([
          DynamicPost(id: '1', authorName: '甲', text: 'SPAM'),
          DynamicPost(
            id: '2',
            authorName: '乙',
            original: DynamicPost(id: '4', hasGoods: true),
          ),
          DynamicPost(id: '3', authorName: 'spam', text: '讨论'),
        ]);
        final settings = MemorySettingsRepository();
        await _mount(tester, channel, repository, settings);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeContent)),
        );
        final controller = container.read(settingsControllerProvider.notifier);
        List<String> visible() => channel == HomeChannel.dynamic
            ? tester
                  .widgetList<InteractiveDynamicPostCard>(
                    find.byType(InteractiveDynamicPostCard),
                  )
                  .map((card) => card.post.id)
                  .toList()
            : tester
                  .widgetList<VideoDynamicCard>(find.byType(VideoDynamicCard))
                  .map((card) => card.entry.id)
                  .toList();
        expect(visible(), ['1', '2', '3']);
        await controller.update(
          (s) => s.copyWith(commentFilter: ContentFilter(keywords: ['讨论'])),
        );
        await tester.pumpAndSettle();
        expect(visible(), ['1', '2', '3']);
        await controller.update(
          (s) => s.copyWith(dynamicFilter: ContentFilter(keywords: ['spam'])),
        );
        await tester.pumpAndSettle();
        expect(visible(), ['2', '3']);
        await controller.update(
          (s) => s.copyWith(
            dynamicFilter: s.dynamicFilter.copyWith(blockGoods: true),
          ),
        );
        await tester.pumpAndSettle();
        expect(visible(), ['3']);
        await controller.resetToDefaults();
        await tester.pumpAndSettle();
        expect(visible(), ['1', '2', '3']);
        expect(repository.cursors, [null]);
      },
    );

    testWidgets(
      '${channel.name} bounds automatic reads of fully filtered pages',
      (tester) async {
        final settings = MemorySettingsRepository();
        settings.value = settings.value.copyWith(
          dynamicFilter: ContentFilter(blockGoods: true),
        );
        final repository = _Feed([
          for (var i = 1; i <= 4; i++)
            DynamicPost(
              id: '$i',
              hasGoods: i < 4,
              authorName: '作者',
              text: '动态$i',
            ),
        ], paged: true);
        await _mount(tester, channel, repository, settings);
        expect(repository.cursors, [null, 'next1', 'next2']);
        expect(find.text('已过滤当前列表中的全部动态'), findsOneWidget);
        await tester.tap(find.text('加载更多'));
        await tester.pumpAndSettle();
        expect(repository.cursors, [null, 'next1', 'next2', 'next3']);
        expect(find.text('已过滤当前列表中的全部动态'), findsNothing);
        expect(
          find.byType(
            channel == HomeChannel.dynamic
                ? InteractiveDynamicPostCard
                : VideoDynamicCard,
          ),
          findsOneWidget,
        );
      },
    );
  }
}

Future<void> _mount(
  WidgetTester tester,
  HomeChannel channel,
  _Feed repository,
  MemorySettingsRepository settings,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        homeRepositoryProvider.overrideWithValue(repository),
        settingsRepositoryProvider.overrideWithValue(settings),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: HomeContent(channel: channel, section: '全部', isSignedIn: true),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _Feed implements HomeRepository {
  _Feed(this.posts, {this.paged = false});
  final List<DynamicPost> posts;
  final bool paged;
  final cursors = <String?>[];
  @override
  String get accountScope => 'user:7';

  @override
  Future<HomePage> load(
    HomeQuery query, {
    required int page,
    String? cursor,
    required RequestCancellation cancellation,
  }) async {
    cursors.add(cursor);
    return HomePage(
      [
        for (final post in paged ? [posts[page - 1]] : posts)
          HomeEntry(
            id: post.id,
            title: post.text,
            kind: HomeEntryKind.video,
            dynamicPost: post,
            bvid: 'BV117BkBsEW${post.id}',
          ),
      ],
      hasMore: paged && page < posts.length,
      nextCursor: 'next$page',
    );
  }
}
