import '../../support/material_tooltip_finder.dart';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:bilisail/domain/video.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/video/application/video_controller.dart';
import 'package:bilisail/features/video/presentation/video_collection_panel.dart';
import 'package:bilisail/features/video/presentation/video_episode_list.dart';
import 'package:bilisail/shared/ui/full_text_tooltip.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

VideoPart _part(int number) => VideoPart(
  cid: '$number',
  page: number,
  title: '分 P $number',
  duration: const Duration(minutes: 1),
);

VideoDetail _video({
  int current = 40,
  int count = 80,
  int partCount = 12,
  bool unknownParts = false,
  String? firstTitle,
}) => VideoDetail(
  summary: VideoSummary(
    id: VideoId('BV${current.toString().padLeft(10, '0')}'),
    title: '当前视频',
    coverUrl: '',
    author: 'UP',
    duration: const Duration(minutes: 10),
  ),
  description: '',
  parts: List.generate(partCount, (index) => _part(index + 1)),
  collection: VideoCollection(
    id: '1',
    title: '测试合集',
    entries: List.generate(
      count,
      (index) => VideoCollectionEntry(
        id: VideoId('BV${index.toString().padLeft(10, '0')}'),
        title: index == 0 && firstTitle != null ? firstTitle : '合集视频 $index',
        parts: unknownParts && index == 0 ? const [] : [_part(1), _part(2)],
      ),
    ),
  ),
);

Future<void> _pump(
  WidgetTester tester,
  VideoDetail video, {
  double width = 356,
  double textScale = 1,
  int selectedPart = 9,
  Future<VideoDetail>? pendingDetail,
  VoidCallback? onTogglePlaybackOrder,
}) async {
  var displayReversed = false;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWith(_Auth.new),
        if (pendingDetail != null)
          videoDetailProvider(video.collection!.entries.first.id)
              .overrideWith((_) => pendingDetail),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
              child: SizedBox(
                width: width,
                child: StatefulBuilder(
                  builder: (_, update) => VideoCollectionPanel(
                    video: video,
                    selected: video.parts[selectedPart],
                    onSelectPart: (_) {},
                    onTogglePlaybackOrder: onTogglePlaybackOrder,
                    displayReversed: displayReversed,
                    onToggleDisplayOrder: () =>
                        update(() => displayReversed = !displayReversed),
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
}

ScrollController _controller(WidgetTester tester) => tester
    .widget<ListView>(
      find.descendant(
        of: find.byType(VideoCollectionPanel),
        matching: find.byType(ListView),
      ),
    )
    .controller!;

Future<void> _tap(WidgetTester tester, String tooltip) async {
  await tester.tap(findMaterialTooltip(tooltip));
  await tester.pumpAndSettle();
}

void _expectVisible(WidgetTester tester, String title) {
  final item = tester.getRect(find.text(title));
  final viewport = tester.getRect(find.byType(ListView));
  expect(item.top, greaterThanOrEqualTo(viewport.top));
  expect(item.bottom, lessThanOrEqualTo(viewport.bottom));
}

void main() {
  testWidgets('player episode titles follow the full text tooltip setting', (
    tester,
  ) async {
    const title = 'A collection video with a title too long to fit in one row';
    final video = _video(current: 0, count: 2, partCount: 2, firstTitle: title);
    VideoPart? selected;
    final picker = ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: VideoCollectionPicker(
              video: video,
              selected: video.parts.first,
              onSelect: (_, part) => selected = part,
            ),
          ),
        ),
      ),
    );
    final longTitle = find.text(title, findRichText: true);
    final shortTitle = find.text('分 P 2', findRichText: true);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer();
    for (final enabled in [true, false]) {
      await tester.pumpWidget(
        FullTextTooltipScope(enabled: enabled, child: picker),
      );
      await mouse.moveTo(tester.getCenter(shortTitle));
      await tester.pumpAndSettle();
      expect(shortTitle, findsOneWidget);
      expect(longTitle, findsOneWidget);
      await mouse.moveTo(tester.getCenter(longTitle));
      await tester.pumpAndSettle();
      expect(longTitle, enabled ? findsNWidgets(2) : findsOneWidget);
      expect(findMaterialTooltip('收起分 P'), findsOneWidget);
    }
    await mouse.removePointer();
    await tester.tap(shortTitle);
    expect(selected, video.parts.last);
  });

  testWidgets('hover reveals only truncated collection video titles', (
    tester,
  ) async {
    const title = 'A collection video with a title too long to fit in one row';
    await _pump(
      tester,
      _video(current: 0, count: 2, partCount: 1, firstTitle: title),
      width: 240,
      selectedPart: 0,
    );
    final longTitle = find.text(title, findRichText: true);
    final shortTitle = find.text('合集视频 1', findRichText: true);
    expect(longTitle, findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(shortTitle));
    await tester.pumpAndSettle();
    expect(shortTitle, findsOneWidget);

    await mouse.moveTo(tester.getCenter(longTitle));
    await tester.pumpAndSettle();
    expect(longTitle, findsNWidgets(2));

    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(longTitle, findsOneWidget);
  });

  for (final reversed in [false, true]) {
    testWidgets('978 videos remain reachable with reversed=$reversed', (
      tester,
    ) async {
      final video = _video(current: 605, count: 978, partCount: 1);
      await _pump(tester, video, selectedPart: 0);
      expect(find.text('(606/978)'), findsOneWidget);
      _expectVisible(tester, '合集视频 605');
      if (reversed) await _tap(tester, '倒序');
      _expectVisible(tester, '合集视频 605');

      final controller = _controller(tester);
      final list = tester.widget<ListView>(find.byType(ListView));
      expect(
        controller.position.maxScrollExtent,
        closeTo(
          978 * list.itemExtent! +
              4 -
              tester.getSize(find.byType(ListView)).height,
          0.01,
        ),
      );
      await _tap(tester, '跳至顶部');
      _expectVisible(tester, '合集视频 ${reversed ? 977 : 0}');
      await tester.scrollUntilVisible(
        find.text('合集视频 605'),
        180,
        scrollable: find.descendant(
          of: find.byType(VideoCollectionPanel),
          matching: find.byType(Scrollable),
        ),
        maxScrolls: 160,
      );
      await tester.pumpAndSettle();
      _expectVisible(tester, '合集视频 605');
      await _tap(tester, '跳至底部');
      _expectVisible(tester, '合集视频 ${reversed ? 0 : 977}');
      await _tap(tester, '跳至当前');
      _expectVisible(tester, '合集视频 605');
      expect(tester.takeException(), isNull);
    });
  }

  for (final reversed in [false, true]) {
    testWidgets('collection jumps respect display reversed=$reversed', (
      tester,
    ) async {
      var playbackToggles = 0;
      final video = _video();
      await _pump(
        tester,
        video,
        onTogglePlaybackOrder: () => playbackToggles++,
      );
      if (reversed) await _tap(tester, '倒序');
      expect(playbackToggles, 0);
      final controller = _controller(tester);
      await _tap(tester, '跳至顶部');
      expect(controller.offset, 0);
      _expectVisible(tester, '合集视频 ${reversed ? 79 : 0}');

      final entry = find
          .ancestor(
            of: find.text('合集视频 ${reversed ? 79 : 0}'),
            matching: find.byType(Material),
          )
          .first;
      await tester.tap(
        find.descendant(of: entry, matching: findMaterialTooltip('展开分 P')),
      );
      await tester.pumpAndSettle();
      await _tap(tester, '跳至底部');
      expect(controller.offset, controller.position.maxScrollExtent);
      _expectVisible(tester, '合集视频 ${reversed ? 0 : 79}');

      await _tap(tester, '跳至当前');
      _expectVisible(tester, 'P10 分 P 10');
      // The current part can be far below its collection heading.
      expect(find.text('合集视频 40'), findsNothing);
      await _tap(tester, '倒序播放');
      expect(playbackToggles, 1);
      _expectVisible(tester, 'P10 分 P 10');
      expect(video.collection!.entries.first.title, '合集视频 0');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('loaded nested parts retain exact long-distance positioning', (
    tester,
  ) async {
    final video = _video(unknownParts: true);
    final pending = Completer<VideoDetail>();
    await _pump(tester, video, pendingDetail: pending.future);
    await _tap(tester, '跳至顶部');
    final first = find
        .ancestor(of: find.text('合集视频 0'), matching: find.byType(Material))
        .first;
    await tester.tap(
      find.descendant(of: first, matching: findMaterialTooltip('展开分 P')),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    pending.complete(video);
    await tester.pumpAndSettle();
    await _tap(tester, '跳至底部');
    _expectVisible(tester, '合集视频 79');
    await _tap(tester, '跳至当前');
    _expectVisible(tester, 'P10 分 P 10');
    expect(tester.takeException(), isNull);
  });

  testWidgets('toolbar wraps on narrow layouts with large text', (
    tester,
  ) async {
    final video = _video();
    await _pump(tester, video, width: 240, textScale: 2);
    for (final tooltip in ['跳至顶部', '跳至底部', '跳至当前', '倒序播放', '倒序']) {
      expect(findMaterialTooltip(tooltip), findsOneWidget);
    }
    await _tap(tester, '跳至底部');
    _expectVisible(tester, '合集视频 79');
    await _tap(tester, '倒序');
    await _tap(tester, '跳至当前');
    _expectVisible(tester, 'P10 分 P 10');
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing current entry disables locating and playback changes', (
    tester,
  ) async {
    await _pump(tester, _video(current: 90));
    for (final tooltip in ['跳至当前', '倒序播放']) {
      expect(
        tester
            .widget<IconButton>(
              find.ancestor(
                of: findMaterialTooltip(tooltip),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed,
        isNull,
      );
    }
    expect(tester.takeException(), isNull);
  });
}

class _Auth extends AuthController {
  @override
  AuthState build() => const AuthState();
}
