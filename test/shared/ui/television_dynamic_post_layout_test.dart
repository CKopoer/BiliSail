import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/domain/dynamic_post.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/shared/ui/dynamic_post_card.dart';
import 'package:bilisail/shared/ui/sliver_dynamic_post_list.dart';
import 'package:bilisail/shared/ui/television_browse_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _video = VideoSummary(
  id: VideoId('BV1234567890'),
  title: '全球总决赛直播回放',
  coverUrl: '',
  author: 'UP',
  duration: Duration(seconds: 90),
  playCount: 120,
  danmakuCount: 32,
);

Widget _page(Widget child, {bool tv = true}) => ProviderScope(
  child: TelevisionScope(
    enabled: tv,
    safeInsetPercent: 0,
    economy: false,
    chooseMode: null,
    offerMode: null,
    child: MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: 600, height: 334, child: child)),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'TV linked media share the inline video layout in the list only',
    (tester) async {
      for (final kind in [
        DynamicCardKind.pgc,
        DynamicCardKind.live,
        DynamicCardKind.course,
        DynamicCardKind.season,
        DynamicCardKind.ugc,
      ]) {
        final post = DynamicPost(
          id: kind.name,
          authorName: '作者',
          typeLabel: '更新了',
          contentCards: [
            DynamicContentCard(
              kind: kind,
              title: '新一期节目',
              coverUrl: Uri.parse('test:cover'),
              detail: '播放与弹幕',
            ),
          ],
        );
        await tester.pumpWidget(
          _page(
            CustomScrollView(
              slivers: [
                SliverDynamicPostList(posts: [post]),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        final cover = tester.getRect(find.byType(AspectRatio));
        expect(cover.size, const Size(208, 117));
        expect(
          tester.getTopLeft(find.text('新一期节目')).dx,
          greaterThan(cover.right),
        );
        expect(
          tester.getSize(find.byType(TelevisionBrowseCard)).height,
          lessThanOrEqualTo(334),
        );
        await tester.pumpWidget(
          _page(
            SingleChildScrollView(
              child: DynamicPostCard(post: post, inDetail: true),
            ),
          ),
        );
        expect(
          tester.getTopLeft(find.text('新一期节目')).dy,
          greaterThan(tester.getBottomLeft(find.byType(AspectRatio)).dy),
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('TV video rows fit and offscreen extents match the focus frame', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final posts = List.generate(
      12,
      (i) => DynamicPost(
        id: '$i',
        authorName: 'UP',
        publishText: '22分钟前',
        typeLabel: '直播回放',
        text: '第一行\n第二行',
        video: _video,
      ),
    );
    await tester.pumpWidget(
      _page(
        CustomScrollView(
          controller: controller,
          slivers: [SliverDynamicPostList(posts: posts)],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final card = tester.getRect(find.byType(TelevisionBrowseCard).first);
    final cover = tester.getRect(find.byType(AspectRatio).first);
    final title = tester.getRect(find.text(_video.title).first);
    expect(card.height, lessThanOrEqualTo(334));
    expect(cover.width / cover.height, closeTo(16 / 9, .001));
    expect(title.left, greaterThan(cover.right));
    expect(title.center.dy, inInclusiveRange(cover.top, cover.bottom));
    expect(find.text('120播放 · 32弹幕').hitTestable(), findsOneWidget);
    expect(
      controller.position.maxScrollExtent,
      closeTo((card.height + 16) * posts.length - 334, .01),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV pictures keep all thumbnails and long posts still expand', (
    tester,
  ) async {
    for (final count in [1, 9, 18]) {
      await tester.pumpWidget(
        _page(
          SingleChildScrollView(
            child: DynamicPostCard(
              post: DynamicPost(
                id: 'pictures',
                text: '第一行\n第二行',
                imageUrls: List.generate(count, (i) => Uri.parse('test:$i')),
              ),
            ),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == '查看动态图片',
        ),
        findsNWidgets(count),
      );
      if (count <= 9) {
        expect(
          tester.getSize(find.byType(DynamicPostCard)).height,
          lessThanOrEqualTo(328),
        );
      }
    }
    await tester.pumpWidget(
      _page(
        SingleChildScrollView(
          child: DynamicPostCard(
            post: DynamicPost(id: 'text', text: '段落\n' * 12),
          ),
        ),
      ),
    );
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('non-TV and detail cards retain stacked video previews', (
    tester,
  ) async {
    for (final tv in [false, true]) {
      await tester.pumpWidget(
        _page(
          SingleChildScrollView(
            child: DynamicPostCard(
              inDetail: tv,
              post: DynamicPost(id: 'video', video: _video),
            ),
          ),
          tv: tv,
        ),
      );
      final cover = tester.getRect(find.byType(AspectRatio));
      expect(
        tester.getTopLeft(find.text(_video.title)).dy,
        greaterThan(cover.bottom),
      );
      expect(cover.width, 568);
    }
  });
}
