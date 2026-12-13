import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/presentation/television_grid_focus.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/features/feed/domain/home_repository.dart';
import 'package:bilisail/features/feed/presentation/pgc_shelf.dart';
import 'package:bilisail/shared/ui/season_card.dart';
import 'package:bilisail/shared/ui/television_browse_card.dart';
import 'package:bilisail/shared/ui/workspace_link.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _seasons = [
  HomeEntry(
    id: '1:7',
    kind: HomeEntryKind.season,
    title: '一部需要省略长标题的番剧',
    subtitle: '更新至第8话',
    progress: '看到第7话 12:34',
    badges: ['独播', '大会员'],
  ),
  HomeEntry(
    id: '2',
    kind: HomeEntryKind.season,
    title: '另一部番剧',
    subtitle: '更新至第3话',
    progress: ' ',
    badges: ['限免'],
  ),
];

void main() {
  testWidgets('followed seasons show progress, badges and open in context', (
    tester,
  ) async {
    final opened = <(HomeEntry, bool)>[];
    var viewedAll = 0;
    await tester.pumpWidget(
      _app(
        WorkspaceLinkScope(
          openBackground: (_) {},
          child: PgcShelf(
            title: '最近追番',
            items: _seasons,
            onOpen: (item) =>
                opened.add((item, WorkspaceLinkScope.openingInBackground)),
            onViewAll: () => viewedAll++,
          ),
        ),
      ),
    );

    expect(find.text('更新至第8话'), findsNothing);
    expect(find.text('看到第7话 12:34'), findsOneWidget);
    expect(find.text('更新至第3话'), findsOneWidget);
    for (final badge in ['独播', '大会员', '限免']) {
      expect(
        find.descendant(
          of: find.byType(SeasonPoster),
          matching: find.text(badge),
        ),
        findsOneWidget,
      );
    }
    await tester.tap(find.byType(SeasonPoster).first);
    await tester.tap(
      find.text('另一部番剧'),
      kind: PointerDeviceKind.mouse,
      buttons: kMiddleMouseButton,
    );
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(opened, [(_seasons.first, false), (_seasons.last, true)]);
    expect(viewedAll, 1);
  });

  testWidgets('the day selector stays usable when a day has no episodes', (
    tester,
  ) async {
    var selected = false;
    await tester.pumpWidget(
      _app(
        StatefulBuilder(
          builder: (context, setState) => PgcShelf(
            title: '追番时间表',
            items: selected ? _seasons : const [],
            onOpen: (_) {},
            header: TextButton(
              onPressed: () => setState(() => selected = true),
              child: const Text('明天'),
            ),
            emptyText: '今天暂无更新',
          ),
        ),
      ),
    );
    expect(find.text('查看全部'), findsNothing);
    expect(find.text('今天暂无更新'), findsOneWidget);
    expect(find.byType(ListView), findsNothing);
    final selector = find.text('明天');
    await tester.tap(selector);
    await tester.pumpAndSettle();
    expect(find.text('今天暂无更新'), findsNothing);
    expect(
      tester.getTopLeft(selector).dy,
      greaterThan(tester.getBottomLeft(find.text('追番时间表')).dy),
    );
    expect(
      tester.getTopLeft(find.byType(SeasonPoster).first).dy,
      greaterThan(tester.getBottomLeft(selector).dy),
    );
    await tester.pumpWidget(
      _app(PgcShelf(title: '最近追番', items: const [], onOpen: (_) {})),
    );
    expect(find.text('最近追番'), findsNothing);
    expect(tester.getSize(find.byType(PgcShelf)).height, 0);
  });

  testWidgets('compact posters follow local width and scaled captions', (
    tester,
  ) async {
    for (final (width, scale) in [(240.0, 2.0), (320.0, 1.0), (760.0, 1.0)]) {
      await tester.pumpWidget(
        _app(
          PgcShelf(
            title: '最近追剧',
            items: _seasons,
            onOpen: (_) {},
            onViewAll: () {},
          ),
          width: width,
          scale: scale,
        ),
      );
      await tester.pumpAndSettle();
      final poster = tester.getSize(find.byType(SeasonPoster).first);
      expect(poster.aspectRatio, closeTo(.75, .001));
      expect(poster.width, inInclusiveRange(100, 156));
      expect(tester.widget<Text>(find.text(_seasons.first.title)).maxLines, 1);
      expect(find.text('查看全部').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text(_seasons.first.progress)).dy,
        lessThan(tester.getBottomLeft(find.byType(ListView)).dy),
      );
      expect(
        tester.takeException(),
        isNull,
        reason: 'width=$width, scale=$scale',
      );
    }
  });

  testWidgets('the lazy strip scrolls by wheel, mouse and touch per day', (
    tester,
  ) async {
    Widget day(String date) => _app(
      PgcShelf(
        title: '追番时间表',
        items: [
          for (var i = 0; i < 100; i++)
            HomeEntry(
              id: '$date:$i',
              kind: HomeEntryKind.season,
              title: '番剧 $i',
              timelineDay: date,
            ),
        ],
        onOpen: (_) => fail('Dragging must not activate a poster'),
      ),
    );
    double offset() =>
        tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;

    await tester.pumpWidget(day('12-12'));
    expect(find.text('番剧 99'), findsNothing);
    final strip = find.byType(ListView);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(strip),
        kind: PointerDeviceKind.mouse,
        scrollDelta: const Offset(0, 180),
      ),
    );
    await tester.pumpAndSettle();
    expect(offset(), greaterThan(0));
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      final before = offset();
      await tester.drag(strip, const Offset(-140, 0), kind: kind);
      await tester.pumpAndSettle();
      expect(offset(), greaterThan(before));
    }
    final saved = offset();
    await tester.pumpWidget(day('12-13'));
    expect(offset(), 0);
    await tester.pumpWidget(day('12-12'));
    expect(offset(), saved);
  });

  testWidgets('TV distinguishes upcoming slots without claiming the grid', (
    tester,
  ) async {
    final slots = [
      for (final subtitle in ['12-13 09:30 · 第1话', '12-13 · 第2话'])
        HomeEntry(
          id: '3',
          kind: HomeEntryKind.season,
          title: '同一季',
          timelineDay: '12-13',
          subtitle: subtitle,
        ),
    ];
    final controller = TelevisionGridController();
    addTearDown(controller.dispose);
    final opened = <HomeEntry>[];
    await tester.pumpWidget(
      _app(
        TelevisionScope(
          enabled: true,
          safeInsetPercent: 0,
          economy: false,
          chooseMode: null,
          offerMode: null,
          child: TelevisionGridScope(
            controller: controller,
            onBoundary: (_) => false,
            child: PgcShelf(title: '追番时间表', items: slots, onOpen: opened.add),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.hasCards, isFalse);
    expect(find.text('09:30 · 第1话'), findsOneWidget);
    expect(find.text('第2话'), findsOneWidget);
    final cards = tester.widgetList<TelevisionBrowseCard>(
      find.byType(TelevisionBrowseCard),
    );
    expect(cards.first.identity, isNot(cards.last.identity));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(opened, [slots.last]);
  });
}

Widget _app(Widget child, {double width = 320, double scale = 1}) =>
    MaterialApp(
      theme: (scale > 1 ? BiliTheme.dark() : BiliTheme.light()).copyWith(
        platform: TargetPlatform.windows,
      ),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SizedBox(width: width, child: child),
        ),
      ),
    );
