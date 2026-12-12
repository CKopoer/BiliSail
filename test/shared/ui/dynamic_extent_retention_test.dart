import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/shared/ui/dynamic_post_card.dart';
import 'package:bilisail/shared/ui/sliver_dynamic_post_list.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('wide resizing and long jumps reuse measured dynamic rows', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 700);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final width = ValueNotifier(1200.0);
    final scroll = ScrollController();
    addTearDown(width.dispose);
    addTearDown(scroll.dispose);
    final posts = List.generate(
      100,
      (i) => DynamicPost(
        id: '$i',
        authorName: 'Author',
        text: 'Card $i\n${'Extra line\n' * (i % 4)}',
      ),
    );
    var measures = 0;
    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget case DynamicPostCard(:final key)) {
        if (key == null) {
          builds++;
        } else {
          measures++;
        }
      }
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Center(
            child: ValueListenableBuilder(
              valueListenable: width,
              builder: (_, value, child) =>
                  SizedBox(width: value, child: child),
              child: CustomScrollView(
                controller: scroll,
                slivers: [SliverDynamicPostList(posts: posts)],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cards = find.byType(DynamicPostCard);
    final extent = scroll.position.maxScrollExtent;
    expect(measures, posts.length);
    measures = 0;
    for (final size in [1199.0, 1198.0, 781.0]) {
      width.value = size;
      await tester.pumpAndSettle();
      expect(measures, 0);
      expect(scroll.position.maxScrollExtent, extent);
      expect(tester.getSize(cards.first).width, 780);
      expect(tester.getCenter(cards.first).dx, 640);
    }
    // Overlapping scroll ranges use Flutter's own natural-height layout.
    // Compare actual screen coordinates with direct jumps from both ends.
    Map<String, Rect> visible() {
      final viewport = tester.getRect(find.byType(CustomScrollView));
      final rows = <String, Rect>{};
      for (final (i, card)
          in tester.widgetList<DynamicPostCard>(cards).indexed) {
        final rect = tester.getRect(cards.at(i));
        if (rect.overlaps(viewport)) rows[card.post.id] = rect;
      }
      return rows;
    }

    const middle = 6000.0;
    for (var offset = 500.0; offset <= middle; offset += 500) {
      scroll.jumpTo(offset);
      await tester.pump();
    }
    final reference = visible();
    expect(reference, isNotEmpty);
    for (final (offset, id) in [(extent, '99'), (0.0, '0')]) {
      builds = 0;
      scroll.jumpTo(offset);
      await tester.pumpAndSettle();
      expect(builds, lessThan(20));
      expect(measures, 0);
      expect(
        tester.widgetList<DynamicPostCard>(cards).map((c) => c.post.id),
        contains(id),
      );
      expect(scroll.position.maxScrollExtent, closeTo(extent, .01));
      scroll.jumpTo(middle);
      await tester.pumpAndSettle();
      expect(visible(), reference);
    }
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    width.value = 779;
    await tester.pumpAndSettle();
    expect(measures, posts.length);
    expect(tester.getSize(cards.first).width, 779);
    expect(tester.takeException(), isNull);
  });

  testWidgets('viewport insets preserve measured post heights', (tester) async {
    final metrics = ValueNotifier(const MediaQueryData(size: Size(800, 600)));
    final controller = ScrollController();
    addTearDown(metrics.dispose);
    addTearDown(controller.dispose);
    final posts = List.generate(
      300,
      (i) => DynamicPost(
        id: '$i',
        authorName: 'Author',
        text: 'Card $i\nMultiple lines of content',
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: metrics,
            builder: (_, value, child) =>
                MediaQuery(data: value, child: child!),
            child: CustomScrollView(
              controller: controller,
              slivers: [SliverDynamicPostList(posts: posts)],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    controller.jumpTo(12000);
    await tester.pumpAndSettle();
    final extent = controller.position.maxScrollExtent;
    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is DynamicPostCard) builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    metrics.value = metrics.value.copyWith(
      viewInsets: const EdgeInsets.only(bottom: 300),
    );
    await tester.pumpAndSettle();
    expect(
      builds,
      lessThan(20),
      reason: 'Do not remeasure all 300 loaded posts',
    );
    expect(controller.position.maxScrollExtent, extent);
    expect(controller.offset, 12000);
    builds = 0;
    metrics.value = metrics.value.copyWith(
      textScaler: const TextScaler.linear(1.5),
    );
    await tester.pumpAndSettle();
    expect(builds, greaterThanOrEqualTo(300));
    expect(controller.position.maxScrollExtent, greaterThan(extent));
    builds = 0;
    metrics.value = metrics.value.copyWith(boldText: true);
    await tester.pumpAndSettle();
    expect(builds, greaterThanOrEqualTo(300));
    expect(tester.takeException(), isNull);
  });
}
