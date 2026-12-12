import 'dart:async';

import 'package:bilisail/core/presentation/television_grid_focus.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/shared/ui/paged_scroll_viewport.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_grid.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

VideoSummary _video(int id, {String? cid}) => VideoSummary(
  id: VideoId('BV${id.toString().padLeft(10, '0')}'),
  title: '视频 $id',
  coverUrl: '',
  author: '作者',
  authorId: const UserId('12'),
  previewCid: cid,
  duration: const Duration(minutes: 1),
);

VideoSummary? get _focused => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<VideoCard>()
    ?.video;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

void main() {
  late TelevisionGridController controller;
  late List<TraversalDirection> edges;
  late List<VideoId> opens;
  late List<VideoCardMenuAction> actions;

  setUp(() {
    controller = TelevisionGridController();
    edges = [];
    opens = [];
    actions = [];
  });

  tearDown(() => controller.dispose());

  Widget grid(List<VideoSummary> items) => SliverVideoGrid(
    items: items,
    onOpen: opens.add,
    onOpenUser: (_) {},
    menuFor: (_) => VideoCardMenu(
      actions: const [VideoCardMenuAction.removeHistory],
      onSelected: actions.add,
    ),
  );

  Widget host(
    List<VideoSummary> items, {
    bool active = true,
    bool tv = true,
    Widget? viewport,
    double scale = 1,
    Future<void> Function()? load,
    Future<void> Function()? refresh,
    List<Widget>? slivers,
    ValueChanged<Uri>? background,
  }) {
    Widget list(ScrollController? scroll) => CustomScrollView(
      controller: scroll,
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      slivers: slivers ?? [grid(items)],
    );
    return MaterialApp(
      home: TelevisionScope(
        enabled: tv,
        safeInsetPercent: 4,
        economy: false,
        chooseMode: null,
        offerMode: null,
        child: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: const Size(800, 600),
              disableAnimations: true,
              textScaler: TextScaler.linear(scale),
            ),
            child: WorkspaceLinkScope(
              openBackground: background,
              child: WorkspaceActivity(
                active: active,
                child: TelevisionGridScope(
                  controller: controller,
                  onBoundary: (direction) {
                    edges.add(direction);
                    return true;
                  },
                  child:
                      viewport ??
                      (load == null
                          ? list(null)
                          : PagedScrollViewport(
                              active: active,
                              canLoadMore: true,
                              onRefresh: refresh,
                              contentVersion: items,
                              onLoadMore: load,
                              builder: list,
                            )),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> start(WidgetTester tester, Widget root) async {
    await tester.pumpWidget(root);
    expect(controller.restore(), isTrue);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'moving up a grid keeps the focused card below pinned profile tabs',
    (tester) async {
      final items = List.generate(24, _video);
      final viewport = NestedScrollView(
        headerSliverBuilder: (context, _) => [
          SliverOverlapAbsorber(
            handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
            sliver: const PinnedHeaderSliver(
              child: SizedBox(height: 52, child: Text('投稿')),
            ),
          ),
        ],
        body: Builder(
          builder: (context) => CustomScrollView(
            primary: true,
            slivers: [
              SliverOverlapInjector(
                handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                  context,
                ),
              ),
              grid(items),
            ],
          ),
        ),
      );
      await start(tester, host(items, viewport: viewport));
      for (var i = 0; i < 3; i++) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
      }
      for (var i = 0; i < 2; i++) {
        await _press(tester, LogicalKeyboardKey.arrowUp);
      }
      expect(_focused, items[3]);
      final card = find.byWidgetPredicate(
        (widget) => widget is VideoCard && widget.video == _focused,
      );
      expect(
        tester.getTopLeft(card).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.text('投稿')).dy),
      );
    },
  );

  testWidgets(
    'delayed first page announces availability only on entering an active grid',
    (tester) async {
      var ready = 0;
      controller.onReady = () => ready++;
      await tester.pumpWidget(host([]));
      expect(controller.hasCards, isFalse);
      await tester.pumpWidget(host([_video(1)]));
      expect(ready, 1);
      await tester.pumpWidget(host([_video(1), _video(2)]));
      expect(ready, 1);
      await tester.pumpWidget(host([_video(1)], active: false));
      expect(controller.hasCards, isFalse);
      await tester.pumpWidget(host([_video(1)]));
      expect(ready, 2);
    },
  );

  testWidgets(
    'toolbar only refreshes the active viewport once and restores the first row',
    (tester) async {
      var calls = 0;
      final done = Completer<void>();
      final items = List.generate(24, _video);
      Future<void> refresh() {
        calls++;
        return done.future;
      }

      await start(tester, host(items, load: () async {}, refresh: refresh));
      for (var i = 0; i < 4; i++) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(_focused, items[12]);
      expect(controller.scrollToTop(), isTrue);
      await tester.pumpAndSettle();
      expect(_focused, items.first);
      expect(controller.refresh(), isTrue);
      expect(controller.refresh(), isTrue);
      expect(calls, 1);
      done.complete();
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        host(items, active: false, load: () async {}, refresh: refresh),
      );
      expect(controller.refresh(), isFalse);
      expect(controller.scrollToTop(), isFalse);
    },
  );

  testWidgets(
    'lazy rows keep one focus, move across a screen and restore a card after resize',
    (tester) async {
      final items = List.generate(120, _video);
      await start(tester, host(items));
      expect(_focused, items.first);
      await _press(tester, LogicalKeyboardKey.arrowLeft);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(edges, [TraversalDirection.left, TraversalDirection.up]);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      expect(edges.last, TraversalDirection.right);
      for (var i = 1; i <= 7; i++) {
        await _press(tester, LogicalKeyboardKey.arrowDown);
        expect(_focused, items[3 * i + 2]);
      }
      expect(find.byType(VideoCard).evaluate().length, lessThan(20));
      await tester.pumpWidget(host(items, scale: 1.6));
      await tester.pumpAndSettle();
      expect(_focused, items[23]);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused, items[25]);
    },
  );

  testWidgets(
    'partial final row, identity on insertion and nearest column after removal',
    (tester) async {
      final items = List.generate(4, _video);
      await start(tester, host(items));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused, items[3]);
      await _press(tester, LogicalKeyboardKey.arrowUp);
      expect(_focused, items[1]);
      await tester.pumpWidget(host([_video(92), ...items]));
      await tester.pumpAndSettle();
      expect(_focused, items[1]);
      await tester.pumpWidget(host([_video(92), items.first, items[2]]));
      await tester.pumpAndSettle();
      expect(_focused, items[2]);
    },
  );

  testWidgets(
    'a card opens once on release and a held key only opens its own menu',
    (tester) async {
      final items = List.generate(6, _video);
      await start(tester, host(items, background: (_) {}));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      expect(opens, isEmpty);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(opens, [items.first.id]);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 501));
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      expect(opens, hasLength(1));
      expect(find.text('后台打开'), findsOneWidget);
      expect(find.text('查看 UP 主'), findsOneWidget);
      await tester.tap(find.text('删除记录'));
      await tester.pumpAndSettle();
      expect(actions, [VideoCardMenuAction.removeHistory]);
      expect(_focused, items.first);
      expect(controller.beginCardActions(), isTrue);
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.numpadEnter);
      expect(controller.choosingCard.value, isFalse);
      expect(find.text('删除记录'), findsOneWidget);
      expect(opens, hasLength(1));
    },
  );

  testWidgets(
    'a disabled page never receives focus or releases a previous hold',
    (tester) async {
      final items = List.generate(3, _video);
      await start(tester, host(items));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.pumpWidget(host(items, active: false));
      expect(controller.restore(), isFalse);
      await tester.pump(const Duration(milliseconds: 550));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(opens, isEmpty);
      expect(find.text('删除记录'), findsNothing);
      await tester.pumpWidget(host(items, tv: false));
      expect(controller.restore(), isFalse);
      expect(find.byKey(const ValueKey('video-card-title-menu')), findsWidgets);
    },
  );

  testWidgets('sections in one viewport transfer the same column', (
    tester,
  ) async {
    final items = List.generate(6, _video);
    await start(
      tester,
      host(
        items,
        slivers: [
          grid(items.sublist(0, 3)),
          const SliverToBoxAdapter(child: Text('上次看到这里')),
          grid(items.sublist(3)),
        ],
      ),
    );
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(_focused, items[4]);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(_focused, items[1]);
  });

  testWidgets(
    'holding down joins viewport pagination once and advances on append',
    (tester) async {
      final page = Completer<void>();
      var requests = 0;
      Future<void> load() {
        requests++;
        return page.future;
      }

      final items = List.generate(6, _video);
      await start(tester, host(items.sublist(0, 3), load: load));
      await _press(tester, LogicalKeyboardKey.arrowRight);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      await _press(tester, LogicalKeyboardKey.arrowDown);
      expect(_focused, items[1]);
      expect(requests, 1);
      await tester.pumpWidget(host(items, load: load));
      page.complete();
      await tester.pumpAndSettle();
      expect(_focused, items[4]);
      expect(requests, 1);
    },
  );
}
