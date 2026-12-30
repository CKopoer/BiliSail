part of 'playback_panel_test.dart';

void _televisionPlaybackCases() {
  late _FakeEngine engine;
  late PlaybackSession session;
  late WindowService window;
  late ValueNotifier<bool> details;
  late AppSettings settings;
  late TelevisionMiniPlayerController mini;
  var opened = 0;
  const up = LogicalKeyboardKey.arrowUp;
  const down = LogicalKeyboardKey.arrowDown;
  const left = LogicalKeyboardKey.arrowLeft;
  const right = LogicalKeyboardKey.arrowRight;
  const enter = LogicalKeyboardKey.enter;
  const select = LogicalKeyboardKey.select;

  Future<void> mount(
    WidgetTester tester, {
    VoidCallback? previous,
    VoidCallback? next,
    VoidCallback? feedback,
    bool autoplay = true,
    ContentPlaybackTarget? target,
    VoidCallback? chat,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    engine = _FakeEngine();
    session = _session(engine);
    addTearDown(session.close);
    settings = AppSettings(autoPlay: autoplay);
    window = _MobileWindowService();
    mini = TelevisionMiniPlayerController();
    addTearDown(mini.dispose);
    opened = 0;
    details = ValueNotifier(false);
    addTearDown(details.dispose);
    await tester.pumpWidget(
      TelevisionScope(
        enabled: true,
        economy: false,
        safeInsetPercent: 4,
        chooseMode: null,
        offerMode: null,
        child: ValueListenableBuilder<bool>(
          valueListenable: details,
          builder: (context, showing, child) => TelevisionPlaybackScope(
            showingDetails: showing,
            miniPlayer: mini,
            toggleDetails: () => details.value = !details.value,
            openPanel: () => opened++,
            child: child!,
          ),
          child: TelevisionPlaybackActions(
            previousFeatured: previous,
            nextFeatured: next,
            feedback: feedback == null
                ? null
                : (label: '不感兴趣', onTap: feedback),
            openChat: chat,
            child: Shortcuts(
              shortcuts: const {
                SingleActivator(
                  LogicalKeyboardKey.select,
                  includeRepeats: false,
                ): ActivateIntent(),
              },
              child: _app(
                session,
                window,
                settings,
                target: target,
                width: 950,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(engine.opens, 1);
    expect(engine.activeSurfaces, 1);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV picture');
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(
      key,
      physicalKey: key == select ? PhysicalKeyboardKey.select : null,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  testWidgets('TV shows video settings guidance until remote retry', (
    tester,
  ) async {
    await mount(tester);
    engine._failures.add(
      PlayerFailure(
        PlayerFailureKind.nativePlayback,
        '测试播放错误',
        engine.currentSnapshot.generation,
      ),
    );
    await _pumpFrames(tester);
    expect(find.text('测试播放错误'), findsOneWidget);
    expect(find.textContaining('切换视频编码或视频输出方式'), findsOneWidget);
    await key(tester, select);
    expect(engine.opens, 2);
    expect(find.textContaining('切换视频编码或视频输出方式'), findsNothing);
  });

  testWidgets('TV economy toggles retain playback ownership and manual pause', (
    tester,
  ) async {
    await mount(tester);
    await key(tester, select);
    final child = tester
        .widget<TelevisionScope>(find.byType(TelevisionScope))
        .child;
    final generation = session.sourceGeneration;
    for (final economy in [true, false, true]) {
      await tester.pumpWidget(
        TelevisionScope(
          enabled: true,
          economy: economy,
          safeInsetPercent: 4,
          chooseMode: null,
          offerMode: null,
          child: child,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      expect(session.sourceGeneration, generation);
      expect(settings.danmakuMaxOnScreen, 0);
      expect(engine.opens, 1);
      expect(engine.maxSurfaces, 1);
      expect(engine.activeSurfaces, 1);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV picture');
    }
  });

  testWidgets(
    'toggle briefly displays status, Down focuses controls without pausing',
    (tester) async {
      await mount(tester);
      await key(tester, select);
      expect(engine.pauses, 1);
      expect(find.text('播放'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('播放'), findsNothing);
      await key(tester, down);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV playback');
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('播放'), findsOneWidget);
      await key(tester, enter);
      expect(engine.currentSnapshot.desiredPlaying, isTrue);
      expect(engine.opens, 1);
      await back(tester);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV picture');
      expect(engine.maxSurfaces, 1);
    },
  );

  testWidgets(
    'preview reverses from pending target, commits exactly once and preserves pause',
    (tester) async {
      await mount(tester, autoplay: false);
      final step = Duration(seconds: settings.shortcuts.seekSeconds);
      await tester.sendKeyDownEvent(right);
      await tester.pump();
      await tester.sendKeyRepeatEvent(right);
      await tester.pump();
      expect(engine.seeks, 0);
      await tester.sendKeyDownEvent(left);
      await tester.pump();
      await tester.sendKeyUpEvent(right);
      await tester.pump();
      expect(engine.seeks, 0);
      expect(
        tester
            .widget<PlaybackTimelineBar>(find.byType(PlaybackTimelineBar))
            .position,
        step,
      );
      await tester.sendKeyUpEvent(left);
      await tester.pump();
      expect(engine.seeks, 1);
      expect(engine.currentSnapshot.position, step);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      await key(tester, left);
      await key(tester, left);
      expect(engine.currentSnapshot.position, Duration.zero);
      expect(engine.seeks, 2);
    },
  );

  testWidgets(
    'timeline editing uses confirm, step and two separate Back actions',
    (tester) async {
      await mount(tester);
      await key(tester, down);
      await key(tester, up);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV timeline');
      await key(tester, enter);
      await key(tester, right);
      expect(engine.seeks, 0);
      await back(tester);
      expect(engine.seeks, 0);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV timeline');
      await key(tester, select);
      await key(tester, up);
      await key(tester, right);
      await key(tester, enter);
      expect(engine.seeks, 1);
      expect(
        engine.currentSnapshot.position,
        Duration(seconds: settings.shortcuts.seekSeconds),
      );
      await back(tester);
      expect(find.byType(PlaybackTimelineBar), findsNothing);
    },
  );

  testWidgets('delayed key up after source change or timeout cannot seek', (
    tester,
  ) async {
    await mount(tester);
    await tester.sendKeyDownEvent(right);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.sendKeyUpEvent(right);
    await tester.pump();
    expect(engine.seeks, 0);
    await tester.sendKeyDownEvent(right);
    await tester.pump();
    await session.changeQuality(64);
    await tester.pump();
    final before = engine.seeks;
    await tester.sendKeyUpEvent(right);
    await tester.pump();
    expect(engine.seeks, before);
  });

  testWidgets('details and workspace actions preserve the same surface', (
    tester,
  ) async {
    await mount(tester);
    await key(tester, up);
    await key(tester, right);
    await key(tester, enter);
    expect(details.value, isTrue);
    expect(find.byType(PlaybackTimelineBar), findsNothing);
    details.value = false;
    await tester.pump();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV picture');
    await key(tester, up);
    await key(tester, right);
    await key(tester, right);
    await key(tester, enter);
    expect(opened, 1);
    expect(engine.opens, 1);
    expect(engine.maxSurfaces, 1);
  });

  testWidgets('featured vertical gestures change clips only on the picture', (
    tester,
  ) async {
    var index = 0;
    await mount(tester, previous: () => index--, next: () => index++);
    await key(tester, down);
    expect(index, 1);
    await key(tester, enter);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV playback');
    await key(tester, up);
    expect(index, 1);
    await back(tester);
    await key(tester, up);
    expect(index, 0);
  });

  Future<void> more(WidgetTester tester) async {
    await key(tester, up);
    await key(tester, right);
    await key(tester, right);
    await key(tester, right);
    await key(tester, enter);
    expect(find.text('更多播放选项'), findsOneWidget);
  }

  testWidgets('TV more menu routes feedback once to the featured video', (
    tester,
  ) async {
    var choices = 0;
    await mount(tester, feedback: () => choices++);
    await more(tester);
    expect(find.text('不感兴趣'), findsOneWidget);
    await key(tester, down);
    await key(tester, down);
    await key(tester, enter);
    expect(choices, 1);
    expect(find.text('更多播放选项'), findsNothing);
    expect(engine.opens, 1);
  });

  testWidgets('temporary speed restores when focus leaves the player', (
    tester,
  ) async {
    await mount(tester);
    await more(tester);
    await key(tester, down);
    await key(tester, down);
    await key(tester, enter);
    expect(engine.currentSnapshot.rate, settings.shortcuts.holdRate);
    expect(find.text('恢复倍速'), findsOneWidget);
    details.value = true;
    await tester.pump();
    await tester.pump();
    expect(engine.currentSnapshot.rate, 1);
    expect(engine.opens, 1);
  });

  testWidgets('quality menu owns navigation and Back restores its trigger', (
    tester,
  ) async {
    await mount(tester);
    await key(tester, down);
    await key(tester, right);
    await key(tester, enter);
    expect(find.byType(Dialog), findsOneWidget);
    await key(tester, down);
    expect(engine.seeks, 0);
    await back(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(Focus.of(tester.element(find.text('画质'))).hasFocus, isTrue);
    await back(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV picture');
  });

  testWidgets('live remote opens chat or stream selection without seeking', (
    tester,
  ) async {
    var chat = 0;
    await mount(
      tester,
      target: const LivePlaybackTarget('12'),
      chat: () => chat++,
    );
    await key(tester, right);
    expect(chat, 1);
    await key(tester, left);
    expect(find.byType(LiveStreamPicker), findsOneWidget);
    await back(tester);
    await key(tester, down);
    expect(find.byType(PlaybackTimelineBar), findsNothing);
    expect(engine.seeks, 0);
  });

  testWidgets(
    'in-app mini player moves, pauses and restores with a single output',
    (tester) async {
      await mount(tester);
      window.onMiniPlayerRequested!();
      await tester.pumpAndSettle();
      expect(mini.active, isTrue);
      final picture = find.byKey(const ValueKey('tv-mini-player'));
      expect(picture, findsOneWidget);
      final initial = tester.getTopLeft(picture);
      await key(tester, enter);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
      await key(tester, right);
      for (var i = 0; i < 3; i++) {
        await key(tester, enter);
        expect(tester.getTopLeft(picture), isNot(initial));
      }
      await key(tester, enter);
      expect(tester.getTopLeft(picture), initial);
      mini.focus();
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'TV mini playback',
      );
      mini.restore();
      await tester.pumpAndSettle();
      expect(mini.active, isFalse);
      expect(engine.opens, 1);
      expect(engine.activeSurfaces, 1);
      expect(engine.maxSurfaces, 1);
      expect(engine.currentSnapshot.desiredPlaying, isFalse);
    },
  );
}
