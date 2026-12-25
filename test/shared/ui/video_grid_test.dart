import 'package:bilisail/app/theme.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/shared/ui/responsive_card_grid.dart';
import 'package:bilisail/shared/ui/video_card.dart';
import 'package:bilisail/shared/ui/video_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'custom thresholds update wrap and sliver grids at exact boundaries',
    (tester) async {
      _setViewport(tester, 4000);
      final widths = [...ResponsiveLayoutSettings.defaultVideoGridMinWidths]
        ..[0] = 320
        ..[1] = 550
        ..[2] = 900;
      for (final sliver in [false, true]) {
        for (final (width, scale, columns) in [
          (319.0, 1.0, 1),
          (320.0, 1.0, 2),
          (549.0, 1.0, 2),
          (550.0, 1.0, 3),
          (899.0, 1.0, 3),
          (900.0, 1.0, 4),
          (1799.0, 2.0, 3),
          (1800.0, 2.0, 4),
          (4000.0, 1.0, 12),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ResponsiveLayoutScope(
                  settings: ResponsiveLayoutSettings(
                    videoGridMinWidths: widths,
                  ),
                  child: MediaQuery(
                    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: width,
                        child: sliver
                            ? CustomScrollView(
                                slivers: [
                                  SliverVideoGrid(
                                    items: _videos,
                                    onOpen: (_) {},
                                  ),
                                ],
                              )
                            : SingleChildScrollView(
                                child: VideoGrid(
                                  items: _videos,
                                  onOpen: (_) {},
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final cards = find.byType(VideoCard);
          final first = tester.getRect(cards.first);
          final last = tester.getRect(cards.at(columns - 1));
          expect(
            last.top,
            first.top,
            reason: 'sliver=$sliver width=$width scale=$scale',
          );
          expect(last.right, closeTo(width, .01));
          if (columns < 12) {
            expect(
              tester.getRect(cards.at(columns)).top,
              greaterThan(first.bottom),
            );
          }
          expect(tester.takeException(), isNull);
        }
      }
      await tester.pumpWidget(_gridApp(width: 900));
      await tester.pumpAndSettle();
      final cards = find.byType(VideoCard);
      expect(
        tester.getRect(cards.at(3)).top,
        greaterThan(tester.getRect(cards.first).bottom),
      );
    },
  );

  testWidgets('desktop grid fills the width with six flexible cards', (
    tester,
  ) async {
    _setViewport(tester, 1920);
    await tester.pumpWidget(_gridApp(width: 1880));

    final cards = find.byType(VideoCard);
    final first = tester.getRect(cards.at(0));
    final sixth = tester.getRect(cards.at(5));
    final seventh = tester.getRect(cards.at(6));
    expect(sixth.top, first.top);
    expect(seventh.top, greaterThan(first.bottom));
    expect(first.width, closeTo(296.67, .01));
    expect(sixth.right, closeTo(1880, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone widths show two cards per row after page padding', (
    tester,
  ) async {
    _setViewport(tester, 1920);
    for (final width in [320.0, 360.0, 375.0, 393.0, 412.0, 430.0]) {
      final extent = width - 8;
      await tester.pumpWidget(_gridApp(width: extent));
      await tester.pumpAndSettle();
      final cards = find.byType(VideoCard);
      final first = tester.getRect(cards.at(0));
      final second = tester.getRect(cards.at(1));
      final third = tester.getRect(cards.at(2));
      expect(second.top, first.top, reason: 'phone width=$width');
      expect(second.left - first.right, closeTo(6, .01));
      expect(first.width, closeTo((extent - 6) / 2, .01));
      expect(second.right, closeTo(extent, .01));
      expect(third.top - first.bottom, closeTo(16, .01));
      expect(tester.takeException(), isNull, reason: 'phone width=$width');
    }
  });

  testWidgets('sliver card insets follow allocated width inside a wider view', (
    tester,
  ) async {
    _setViewport(tester, 1920);
    for (final width in [320.0, 360.0, 390.0, 599.0, 600.0, 640.0, 1000.0]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: BiliTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: CustomScrollView(
                  slivers: [
                    SliverCardGridPadding(
                      sliver: SliverVideoGrid(items: _videos, onOpen: (_) {}),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.getRect(find.byType(VideoCard).at(0));
      final second = tester.getRect(find.byType(VideoCard).at(1));
      final inset = width < 600 ? 4.0 : 20.0;
      final gap = width - 2 * inset < 600 ? 6.0 : 20.0;
      expect(first.left, inset);
      expect(second.top, first.top);
      expect(second.left - first.right, closeTo(gap, .01));
      if (width < 600) {
        final lastInRow = tester.getRect(
          find.byType(VideoCard).at(width == 599 ? 2 : 1),
        );
        expect(lastInRow.right, closeTo(width - inset, .01));
      }
      if (width == 390) expect(first.width, 188);
      expect(tester.takeException(), isNull, reason: 'allocated width=$width');
    }
  });

  testWidgets('compact breakpoint respects narrow widths and enlarged text', (
    tester,
  ) async {
    _setViewport(tester, 1920);
    for (final (width, scale, columns) in [
      (285.0, 1.0, 1),
      (286.0, 1.0, 2),
      (327.0, 1.15, 1),
      (328.0, 1.15, 2),
      (491.0, 1.0, 2),
      (492.0, 1.0, 3),
      (599.0, 1.0, 3),
      (600.0, 1.0, 3),
      (939.0, 1.0, 3),
      (940.0, 1.0, 3),
      (1099.0, 1.0, 3),
      (1100.0, 1.0, 4),
      (1379.0, 1.0, 4),
      (1380.0, 1.0, 5),
      (1659.0, 1.0, 5),
      (1660.0, 1.0, 6),
      (1411.0, 1.3, 3),
      (1412.0, 1.3, 4),
      (425.0, 2.0, 1),
      (426.0, 2.0, 2),
      (720.0, 2.0, 2),
      (759.0, 2.0, 2),
      (760.0, 2.0, 3),
      (1859.0, 2.0, 3),
      (1860.0, 2.0, 4),
    ]) {
      await tester.pumpWidget(_gridApp(width: width, scale: scale));
      await tester.pumpAndSettle();
      final cards = find.byType(VideoCard);
      final first = tester.getRect(cards.first);
      final lastInRow = tester.getRect(cards.at(columns - 1));
      final nextRow = tester.getRect(cards.at(columns));
      expect(lastInRow.top, first.top);
      expect(lastInRow.right, closeTo(width, .01));
      expect(nextRow.top, greaterThan(first.bottom));
      expect(
        tester.takeException(),
        isNull,
        reason: 'width=$width, scale=$scale',
      );
    }
  });

  testWidgets('cards fit narrow windows and double text scale in both themes', (
    tester,
  ) async {
    _setViewport(tester, 1920);
    for (final width in [280.0, 400.0, 720.0, 1880.0]) {
      for (final dark in [false, true]) {
        await tester.pumpWidget(_gridApp(width: width, scale: 2, dark: dark));
        await tester.pumpAndSettle();
        final card = tester.getRect(find.byType(VideoCard).first);
        final author = tester.getRect(find.text('长名称的测试 UP 主').first);
        expect(author.bottom, lessThanOrEqualTo(card.bottom));
        expect(
          tester.takeException(),
          isNull,
          reason: 'width=$width, dark=$dark',
        );
      }
    }
  });

  testWidgets(
    'card highlights title and author independently and supports keyboard activation',
    (tester) async {
      var opened = 0;
      UserId? openedUser;
      await tester.pumpWidget(
        MaterialApp(
          theme: BiliTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 250,
                child: VideoCard(
                  video: _videos.first,
                  onTap: () => opened++,
                  onOpenUser: (id) => openedUser = id,
                ),
              ),
            ),
          ),
        ),
      );
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: const Offset(500, 500));
      addTearDown(pointer.removePointer);
      await pointer.moveTo(tester.getCenter(find.byType(VideoCard)));
      await tester.pumpAndSettle();
      expect(_borderColor(tester), Colors.transparent);
      expect(
        tester.widget<Text>(find.text(_videos.first.title)).style?.color,
        BiliTheme.accent,
      );

      await pointer.moveTo(tester.getCenter(find.text(_videos.first.author)));
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(VideoCard));
      expect(
        tester.widget<Text>(find.text(_videos.first.author)).style?.color,
        BiliTheme.accent,
      );
      expect(
        tester.widget<Text>(find.text(_videos.first.title)).style?.color,
        Theme.of(context).colorScheme.onSurface,
      );
      await tester.tap(find.text(_videos.first.author));
      expect(openedUser, const UserId('123'));
      expect(opened, 0);

      await pointer.moveTo(tester.getCenter(find.text(_videos.first.title)));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.text(_videos.first.title)).style?.color,
        BiliTheme.accent,
      );
      expect(
        tester.widget<Text>(find.text(_videos.first.author)).style?.color,
        Theme.of(context).textTheme.bodySmall?.color,
      );

      await pointer.moveTo(const Offset(500, 500));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(_borderColor(tester), BiliTheme.accent);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(opened, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed cover keeps the card available to open', (tester) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: BiliTheme.light(),
        home: Scaffold(
          body: SizedBox(
            width: 250,
            child: VideoCard(
              video: const VideoSummary(
                id: VideoId('BV1abc123456'),
                title: '封面加载失败的视频',
                coverUrl: 'https://example.invalid/cover.jpg',
                author: '测试 UP',
                duration: Duration(minutes: 3),
              ),
              onTap: () => opened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    await tester.tap(find.text('封面加载失败的视频'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });
}

Color _borderColor(WidgetTester tester) {
  final container = tester.widget<AnimatedContainer>(
    find.descendant(
      of: find.byType(VideoCard),
      matching: find.byType(AnimatedContainer),
    ),
  );
  return ((container.decoration as BoxDecoration).border as Border).top.color;
}

void _setViewport(WidgetTester tester, double width) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 900);
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Widget _gridApp({required double width, double scale = 1, bool dark = false}) =>
    MaterialApp(
      theme: dark ? BiliTheme.dark() : BiliTheme.light(),
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: VideoGrid(items: _videos, onOpen: (_) {}),
              ),
            ),
          ),
        ),
      ),
    );

final _videos = List.generate(
  12,
  (index) => VideoSummary(
    id: VideoId('BV1abc1234$index'),
    title: '这是一段需要换行并且在较大文字比例下仍然显示两行的视频标题 $index',
    coverUrl: '',
    author: '长名称的测试 UP 主',
    authorId: const UserId('123'),
    duration: const Duration(hours: 100, minutes: 28, seconds: 32),
    playCount: 192800000,
    danmakuCount: 32000,
  ),
);
