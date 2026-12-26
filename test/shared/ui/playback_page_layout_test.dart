import 'package:bilisail/domain/responsive_layout_settings.dart';
import 'package:bilisail/shared/ui/responsive_layout_scope.dart';
import 'package:bilisail/shared/ui/playback_page_layout.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/shared/ui/scroll_collapsing_header.dart';
import 'package:bilisail/shared/ui/scroll_boundary_handoff.dart';
import 'package:bilisail/shared/ui/smooth_scroll_behavior.dart';
import 'package:bili_player/bili_player.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'hidden sidebar stops activity and tickers while retaining state',
    (tester) async {
      var showInfo = true, active = true, previewing = false;
      late StateSetter update;
      var ticks = 0, disposals = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return WorkspaceActivity(
                active: active,
                previewing: previewing,
                child: Scaffold(
                  body: PlaybackPageLayout(
                    splitPage: PlaybackSplitPage.video,
                    wide: true,
                    showInfo: showInfo,
                    listening: false,
                    dimensions: null,
                    collapsedHeight: 200,
                    contentKey: 'one',
                    player: const SizedBox(),
                    toggleInfo: () {},
                    toggleTooltip: '信息',
                    info: _SidebarProbe(
                      onTick: () => ticks++,
                      onDispose: () => disposals++,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
      final probe = tester.state<_SidebarProbeState>(
        find.byType(_SidebarProbe),
      );
      expect(probe.active, isTrue);
      final initialTicks = ticks;
      await tester.pump(const Duration(milliseconds: 40));
      expect(ticks, greaterThan(initialTicks));

      update(() => showInfo = false);
      await tester.pump();
      expect(probe.active, isFalse);
      expect(probe.visible, isFalse);
      final hiddenTicks = ticks;
      await tester.pump(const Duration(seconds: 1));
      expect(ticks, hiddenTicks);
      expect(disposals, 0);

      update(() => showInfo = true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(ticks, greaterThan(hiddenTicks));
      expect(tester.state(find.byType(_SidebarProbe)), same(probe));
      update(() {
        active = false;
        previewing = true;
      });
      await tester.pump();
      expect(probe.active, isFalse);
      expect(probe.visible, isTrue);
      update(() => previewing = false);
      await tester.pump();
      final inactiveTicks = ticks;
      await tester.pump(const Duration(seconds: 1));
      expect(probe.visible, isFalse);
      expect(ticks, inactiveTicks);
      await tester.pumpWidget(const SizedBox());
      expect(disposals, 1);
    },
  );

  testWidgets(
    'split measures compact information at the candidate width and uses separate entry and exit heights',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      late StateSetter update;
      VideoDimensions? dimensions;
      var style = PlaybackSplitStyle.automatic;
      var expanded = false, showInfo = true, listening = false;
      var scale = 1.0;
      const player = ValueKey('split-player');
      const summary = ValueKey('split-summary');
      Future<void> resize(double height) async {
        tester.view.physicalSize = Size(1020, height);
        await tester.pumpAndSettle();
      }

      double playerHeight() => tester.getSize(find.byKey(player)).height;
      await resize(544);
      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: ResponsiveLayoutScope(
                  settings: ResponsiveLayoutSettings(
                    playbackSplitStyles: {PlaybackSplitPage.video: style},
                  ),
                  child: PlaybackPageLayout(
                    splitPage: PlaybackSplitPage.video,
                    wide: true,
                    showInfo: showInfo,
                    listening: listening,
                    dimensions: dimensions,
                    collapsedHeight: 360,
                    contentKey: 1,
                    player: const SizedBox(key: player),
                    info: const SizedBox(),
                    summaryBuilder: (context, {required measuring}) => SizedBox(
                      key: measuring ? null : summary,
                      height: !measuring && expanded
                          ? 600
                          : MediaQuery.textScalerOf(context).scale(160),
                    ),
                    toggleInfo: () {},
                    toggleTooltip: '信息',
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(summary), findsNothing);
      // The 360-pixel player and 160-pixel summary leave a 3-pixel margin.
      await resize(523);
      update(() => dimensions = const VideoDimensions(1920, 1080));
      await tester.pumpAndSettle();
      expect(playerHeight(), 523);
      await resize(524);
      expect(tester.getSize(find.byKey(player)), const Size(640, 360));
      expect(tester.getTopLeft(find.byKey(summary)).dy, 360);
      update(() => expanded = true);
      await tester.pumpAndSettle();
      await resize(520);
      expect(playerHeight(), 360);
      update(() => showInfo = false);
      await tester.pumpAndSettle();
      expect(playerHeight(), 520);
      update(() => showInfo = true);
      await tester.pumpAndSettle();
      expect(playerHeight(), 360);
      await resize(519);
      expect(find.byKey(summary), findsNothing);
      await resize(544);
      update(() => scale = 2);
      await tester.pumpAndSettle();
      expect(find.byKey(summary), findsNothing);
      await resize(720);
      expect(playerHeight(), 360);
      update(() => dimensions = const VideoDimensions(9, 16));
      await tester.pumpAndSettle();
      expect(find.byKey(summary), findsNothing);
      update(() => style = PlaybackSplitStyle.below);
      await tester.pumpAndSettle();
      expect(playerHeight(), 432); // forced: at most 40% for information.
      update(() => showInfo = false);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(player)), const Size(1020, 720));
      update(() {
        showInfo = true;
        listening = true;
      });
      await tester.pumpAndSettle();
      expect(find.byKey(summary), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  late HeaderScrollController scroll;
  var taps = 0;

  setUp(() {
    scroll = HeaderScrollController();
    taps = 0;
  });
  tearDown(() => scroll.dispose());

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(390, 800),
    VideoDimensions? dimensions = const VideoDimensions(1080, 1920),
    bool listening = false,
    bool showInfo = true,
    double minimumInfoHeight = 0,
    Object contentKey = 'one',
    int items = 50,
    ScrollController? nested,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const SmoothScrollBehavior(),
        home: Scaffold(
          body: PlaybackPageLayout(
            splitPage: PlaybackSplitPage.video,
            wide: size.width >= 1000,
            showInfo: showInfo,
            listening: listening,
            dimensions: dimensions,
            collapsedHeight: listening ? size.height / 2 : size.width * 9 / 16,
            minimumInfoHeight: minimumInfoHeight,
            contentKey: contentKey,
            toggleInfo: () {},
            toggleTooltip: '信息',
            player: GestureDetector(
              onTap: () => taps++,
              child: const ColoredBox(
                key: ValueKey('player'),
                color: Colors.black,
              ),
            ),
            info: Builder(
              builder: (context) {
                scroll.configure(context, active: showInfo);
                return Column(
                  key: const ValueKey('info'),
                  children: [
                    const SizedBox(height: 48, child: Text('简介')),
                    Expanded(
                      child: ListView.builder(
                        controller: scroll,
                        itemExtent: 60,
                        itemCount: items,
                        itemBuilder: (_, index) => index == 0 && nested != null
                            ? ScrollBoundaryHandoff(
                                child: ListView.builder(
                                  key: const ValueKey('nested'),
                                  controller: nested,
                                  itemExtent: 30,
                                  itemCount: 10,
                                  itemBuilder: (_, item) => Text('分 P $item'),
                                ),
                              )
                            : Text('内容 $index'),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double height(WidgetTester tester) =>
      tester.getSize(find.byKey(const ValueKey('player'))).height;

  testWidgets('only a player reaching the bottom inherits the gesture inset', (
    tester,
  ) async {
    tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
      bottom: 34,
    );
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await show(tester);
    final player = tester.element(find.byKey(const ValueKey('player')));
    expect(MediaQuery.paddingOf(player).bottom, 0);
    expect(
      MediaQuery.paddingOf(tester.element(find.byKey(const ValueKey('info'))))
          .bottom,
      34,
    );
    await show(tester, showInfo: false);
    expect(tester.element(find.byKey(const ValueKey('player'))), same(player));
    expect(height(tester), 800);
    expect(MediaQuery.paddingOf(player).bottom, 34);
    await show(tester);
    expect(MediaQuery.paddingOf(player).bottom, 0);
  });

  for (final (dimensions, expandedHeight) in [
    (const VideoDimensions(1080, 1920), 520.0),
    (const VideoDimensions(1080, 1080), 390.0),
    (const VideoDimensions(1081, 1080), 390 * 1080 / 1081),
    (const VideoDimensions(1440, 1080), 292.5),
  ]) {
    testWidgets(
      '${dimensions.width}x${dimensions.height} reserves information space and collapses continuously',
      (tester) async {
        await show(tester, dimensions: dimensions);
        expect(height(tester), expandedHeight);
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('info'))).dy,
          expandedHeight,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('info'))).height,
          800 - expandedHeight,
        );
        await tester.tapAt(Offset(100, expandedHeight / 2));
        await tester.pump();
        expect(taps, 1);

        final gesture = await tester.startGesture(const Offset(150, 680));
        await gesture.moveBy(const Offset(0, -24));
        await tester.pump();
        final first = height(tester);
        expect(first, lessThan(expandedHeight));
        expect(first, greaterThan(390 * 9 / 16));
        expect(scroll.offset, 0);
        await gesture.moveBy(const Offset(0, -40));
        await tester.pump();
        expect(first - height(tester), closeTo(40, .01));
        expect(scroll.offset, 0);
        await gesture.moveBy(const Offset(0, -450));
        await tester.pump();
        expect(height(tester), 390 * 9 / 16);
        expect(scroll.offset, greaterThan(0));
        await gesture.up();
        await tester.pumpAndSettle();
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(height(tester), expandedHeight);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('short information still permits collapsing and expanding', (
    tester,
  ) async {
    await show(tester, items: 1);
    await tester.drag(find.text('内容 0'), const Offset(0, -360));
    await tester.pumpAndSettle();
    expect(height(tester), 390 * 9 / 16);
    await tester.drag(find.text('内容 0'), const Offset(0, 360));
    await tester.pumpAndSettle();
    expect(height(tester), 520);
  });

  testWidgets(
    'nested part list hands a downward drag back to portrait height',
    (tester) async {
      final nested = ScrollController();
      addTearDown(nested.dispose);
      await show(tester, nested: nested);
      tester
          .state<NestedScrollViewState>(find.byType(NestedScrollView))
          .outerController
          .jumpTo(520 - 390 * 9 / 16);
      nested.jumpTo(30);
      await tester.pumpAndSettle();
      expect(height(tester), 390 * 9 / 16);
      expect(scroll.offset, 0);
      await tester.drag(
        find.byKey(const ValueKey('nested')),
        const Offset(0, 430),
      );
      await tester.pumpAndSettle();
      expect(nested.offset, 0);
      expect(height(tester), 520);
    },
  );

  testWidgets('desktop wheel shares the collapse distance with the list', (
    tester,
  ) async {
    await show(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(100, 650));
    await tester.sendEventToBinding(
      const PointerScrollEvent(
        position: Offset(100, 650),
        scrollDelta: Offset(0, 100),
      ),
    );
    await tester.pumpAndSettle();
    expect(height(tester), closeTo(420, 1));
    expect(scroll.offset, 0);
    await mouse.removePointer();
  });

  for (final dimensions in [
    null,
    const VideoDimensions(1920, 1080),
    const VideoDimensions(2560, 1080),
    const VideoDimensions(0, 1920),
    const VideoDimensions(1080, 0),
  ]) {
    testWidgets('wide or missing dimensions $dimensions keep regular height', (
      tester,
    ) async {
      await show(tester, dimensions: dimensions);
      expect(height(tester), 390 * 9 / 16);
      await tester.dragFrom(const Offset(100, 650), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(height(tester), 390 * 9 / 16);
      expect(scroll.offset, greaterThan(0));
    });
  }

  testWidgets('16:9 keeps the information space at fractional page widths', (
    tester,
  ) async {
    await show(
      tester,
      size: const Size(1280 / 3.375, 640),
      dimensions: const VideoDimensions(1920, 1080),
      minimumInfoHeight: 480,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('info'))).height,
      closeTo(480, .01),
    );
  });

  testWidgets('available height and aspect ratio cap portrait expansion', (
    tester,
  ) async {
    await show(tester, size: const Size(480, 660));
    expect(height(tester), 420);
    await show(tester, dimensions: const VideoDimensions(1000, 1100));
    expect(height(tester), closeTo(429, .01));
    await show(tester, size: const Size(700, 600));
    expect(height(tester), 700 * 9 / 16);
  });

  testWidgets('near-square video respects both page height limits', (
    tester,
  ) async {
    const dimensions = VideoDimensions(1100, 1080);
    await show(tester, size: const Size(600, 800), dimensions: dimensions);
    expect(height(tester), 520);
    await show(tester, size: const Size(480, 660), dimensions: dimensions);
    expect(height(tester), 420);
  });

  testWidgets('stacked player controls fit inside a short window', (
    tester,
  ) async {
    await show(
      tester,
      size: const Size(844, 390),
      dimensions: null,
      minimumInfoHeight: 480,
    );
    expect(height(tester), 390);
  });

  testWidgets('square expansion respects available space and player modes', (
    tester,
  ) async {
    const square = VideoDimensions(1080, 1080);
    await show(tester, size: const Size(480, 660), dimensions: square);
    expect(height(tester), 420);
    await show(tester, size: const Size(700, 600), dimensions: square);
    expect(height(tester), 700 * 9 / 16);
    await show(tester, dimensions: square, listening: true);
    expect(height(tester), 400);
    await show(tester, dimensions: square, showInfo: false);
    expect(height(tester), 800);
  });

  testWidgets('wide listening and hidden information keep their own heights', (
    tester,
  ) async {
    await show(tester, size: const Size(1200, 800));
    expect(
      tester.getSize(find.byKey(const ValueKey('player'))),
      const Size(820, 800),
    );
    await show(tester, listening: true);
    expect(height(tester), 400);
    await show(tester, showInfo: false);
    expect(height(tester), 800);
    await show(tester);
    expect(height(tester), 520);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new content restores expansion without replacing the player', (
    tester,
  ) async {
    await show(tester);
    final player = tester.element(find.byKey(const ValueKey('player')));
    await tester.drag(find.text('内容 1'), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(height(tester), 390 * 9 / 16);
    await show(tester, contentKey: 'two');
    expect(height(tester), 520);
    expect(tester.element(find.byKey(const ValueKey('player'))), same(player));
  });
}

class _SidebarProbe extends StatefulWidget {
  const _SidebarProbe({required this.onTick, required this.onDispose});
  final VoidCallback onTick;
  final VoidCallback onDispose;

  @override
  State<_SidebarProbe> createState() => _SidebarProbeState();
}

class _SidebarProbeState extends State<_SidebarProbe>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..addListener(() => widget.onTick());
  bool active = true, visible = true;

  @override
  void initState() {
    super.initState();
    _animation.repeat();
  }

  @override
  Widget build(BuildContext context) {
    active = WorkspaceActivity.isActive(context);
    visible = WorkspaceActivity.isVisible(context);
    return const SizedBox();
  }

  @override
  void dispose() {
    _animation.dispose();
    widget.onDispose();
    super.dispose();
  }
}
