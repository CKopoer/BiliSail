part of 'playback_panel_test.dart';

final class _Interactions implements DanmakuInteractionRepository {
  @override
  bool signedIn = true;
  int reads = 0;
  DanmakuTarget? last;
  final changes = <bool>[];
  final reports = <(int, String)>[];
  Completer<DanmakuWriteResult>? pending;
  RequestCancellation? readToken;

  @override
  Future<DanmakuLikes> likes(
    DanmakuTarget target,
    RequestCancellation cancellation,
  ) async {
    reads++;
    last = target;
    readToken = cancellation;
    return (count: 73, liked: false);
  }

  @override
  Future<DanmakuWriteResult> setLiked(DanmakuTarget target, bool liked) async {
    changes.add(liked);
    return pending?.future ?? DanmakuWriteResult.accepted;
  }

  @override
  Future<DanmakuWriteResult> report(
    DanmakuTarget target,
    int reason,
    String content,
  ) async {
    reports.add((reason, content));
    return DanmakuWriteResult.accepted;
  }
}

void _danmakuInteractionCases() {
  const target = (cid: '123', dmid: '1318231402470386176', own: false);
  const text = '测试弹幕';
  const menu = ValueKey('player-danmaku-menu');
  const surface = ValueKey('player-surface-tap-target');
  const event = TimedComment(
    id: '1318231402470386176',
    interactionCid: 123,
    position: Duration.zero,
    text: text,
    mode: 5,
    color: 0xffffff,
    fontSize: 24,
  );

  Future<PlaybackSession> showTopComment(
    WidgetTester tester,
    _Interactions repo, {
    double margin = 0,
    bool viewers = false,
    bool fullScreen = false,
    VoidCallback? onHome,
  }) async {
    final source = _FakePlaybackRepository()
      ..danmaku = [
        TimedComment(
          id: event.id,
          interactionCid: event.interactionCid,
          position: Duration.zero,
          text: '横跨整个画面的弹幕' * 6,
          mode: 5,
          color: 0xffffff,
          fontSize: 24,
        ),
      ];
    final session = _session(
      _FakeEngine(),
      repository: source,
      danmakuNow: () => Duration.zero,
    );
    addTearDown(session.close);
    final desktop = defaultTargetPlatform == TargetPlatform.windows;
    final app = _app(
      session,
      _FakeWindowService(desktop: desktop),
      AppSettings(
        playerControlsMode: defaultPlayerControlsMode,
        danmakuInteractionEnabled: true,
        danmakuTopMargin: margin,
      ),
      interactions: repo,
      viewers: viewers ? _ViewerRepository() : null,
      showNavigationInPlayer: true,
      onBack: () {},
      onHome: onHome ?? () {},
    );
    await tester.pumpWidget(
      fullScreen
          ? ProviderScope(
              overrides: [
                playerClockProvider.overrideWithValue(
                  () => DateTime(2026, 1, 1, 19, 42),
                ),
                playerBatteryReaderProvider.overrideWithValue(
                  () async => (percent: 68, charging: false),
                ),
              ],
              child: app,
            )
          : app,
    );
    await _pumpFrames(tester);
    await _showControls(tester);
    if (fullScreen) {
      await tester.tap(findMaterialTooltip('全屏（F）'));
      await _pumpFrames(tester);
    }
    return session;
  }

  testWidgets(
    'danmaku interaction passes through viewer text but respects header buttons',
    (tester) async {
      final repo = _Interactions();
      var homes = 0;
      final session = await showTopComment(
        tester,
        repo,
        margin: 14,
        viewers: true,
        onHome: () => homes++,
      );
      final origin = tester.getTopLeft(find.byKey(surface));
      Offset point(String key) {
        final center = tester.getCenter(find.byKey(ValueKey(key)));
        expect(session.danmaku.hitTest(center - origin)?.id, event.id);
        return center;
      }

      final home = point('player-home');
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: origin + const Offset(200, 120));
      await pointer.moveTo(home);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(menu), findsNothing);
      await pointer.removePointer();
      await tester.tapAt(home);
      await _pumpSurfaceTap(tester);
      expect(homes, 1);
      expect(repo.reads, 0);
      await _showControls(tester);
      await tester.tapAt(point('player-online-viewers'));
      await _pumpSurfaceTap(tester);
      expect(find.byKey(menu), findsOneWidget);
      expect(repo.last, target);
      expect(homes, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
  );

  testWidgets(
    'danmaku interaction passes through the fullscreen clock and battery',
    (tester) async {
      final repo = _Interactions();
      final session = await showTopComment(
        tester,
        repo,
        margin: 14,
        fullScreen: true,
      );
      for (final label in ['19:42', '68%']) {
        final box = tester.getRect(find.byKey(surface));
        final point = tester.getCenter(find.text(label));
        expect(session.danmaku.hitTest(point - box.topLeft)?.id, event.id);
        await tester.tapAt(point);
        await _pumpSurfaceTap(tester);
        expect(find.byKey(menu), findsOneWidget);
        expect(repo.last, target);
        await tester.tapAt(box.center);
        await _pumpSurfaceTap(tester);
        expect(find.byKey(menu), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  for (final (margin, fromRight) in [(0.0, false), (100.0, true)]) {
    testWidgets(
      'danmaku interaction anchors long hover menus at the pointer with margin $margin',
      (tester) async {
        final repo = _Interactions();
        final session = await showTopComment(tester, repo, margin: margin);
        final box = tester.getRect(find.byKey(surface));
        final start = Offset(
          fromRight ? box.right - 110 : box.left + 110,
          box.top + margin + 6,
        );
        expect(session.danmaku.hitTest(start - box.topLeft)?.id, event.id);
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: box.center);
        await pointer.moveTo(start);
        await tester.pump(const Duration(milliseconds: 160));
        await _pumpFrames(tester);
        final popup = find.byKey(menu);
        expect(popup, findsOneWidget);
        final initial = tester.getRect(popup);
        expect(initial.left, greaterThanOrEqualTo(box.left));
        expect(initial.right, lessThanOrEqualTo(box.right));
        expect(start.dx, inInclusiveRange(initial.left, initial.right));
        final copy = tester.getCenter(find.text('复制'));
        // Traverse the gap instead of teleporting directly onto the menu.
        for (var step = 1; step <= 20; step++) {
          await pointer.moveTo(start + (copy - start) * (step / 20));
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(tester.getRect(popup), initial);
        expect(find.text('复制').hitTestable(), findsOneWidget);
        expect(repo.reads, 1);
        await pointer.removePointer();
        await tester.pumpWidget(const SizedBox());
        await _pumpFrames(tester);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'danmaku interaction keeps an empty desktop header from pausing playback',
    (tester) async {
      final repo = _Interactions();
      final session = await showTopComment(tester, repo);
      const blank = Offset(200, 44);
      expect(session.danmaku.hitTest(blank), isNull);
      final pos = tester.getTopLeft(find.byKey(surface)) + blank;
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await pointer.addPointer(location: pos);
      await tester.pump(const Duration(seconds: 3));
      expect(
        find.byKey(const ValueKey('player-home')).hitTestable(),
        findsOneWidget,
      );
      final playing = session.snapshots.value.desiredPlaying;
      await tester.tapAt(pos);
      await _pumpSurfaceTap(tester);
      expect(session.snapshots.value.desiredPlaying, playing);
      expect(repo.reads, 0);
      await tester.tapAt(tester.getCenter(find.byKey(surface)));
      await _pumpSurfaceTap(tester);
      expect(session.snapshots.value.desiredPlaying, !playing);
      await pointer.removePointer();
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  test('danmaku interaction reconciles once, ignores duplicate input and stale writes', () async {
    var current = true;
    final repo = _Interactions();
    final controller = DanmakuInteractionController(
      repo,
      target,
      () => current,
    );
    await controller.load();
    final gate = repo.pending = Completer<DanmakuWriteResult>();
    final pending = controller.toggleLike();
    await controller.toggleLike();
    expect(repo.changes, [true]);
    gate.complete(DanmakuWriteResult.uncertain);
    await pending;
    expect(repo.reads, 2);
    expect(controller.likes?.liked, isFalse);
    final next = repo.pending = Completer<DanmakuWriteResult>();
    final late = controller.toggleLike();
    current = false;
    next.complete(DanmakuWriteResult.accepted);
    await late;
    expect(controller.likes?.liked, isFalse);
    controller.dispose();
    expect(repo.readToken?.isCancelled, isTrue);
  });

  for (final input in [
    'touch',
    'secondary',
    'hover',
    'guest',
    'disabled',
    'double',
    'fullscreen',
    'unverified',
    'switch off',
  ]) {
    testWidgets('danmaku interaction $input selects only on explicit input', (
      tester,
    ) async {
      final engine = _FakeEngine();
      final repo = _Interactions()..signedIn = input != 'guest';
      final source = _FakePlaybackRepository()
        ..danmaku = input == 'unverified'
            ? const [
                TimedComment(
                  id: '1318231402470386176',
                  interactionCid: 456,
                  position: Duration.zero,
                  text: text,
                  mode: 5,
                  color: 0xffffff,
                  fontSize: 24,
                ),
              ]
            : const [event];
      final session = _session(
        engine,
        repository: source,
        danmakuNow: () => Duration.zero,
      );
      final window = _FakeWindowService();
      addTearDown(session.close);
      final settings = AppSettings(
        playerDoubleTapAction: PlayerDoubleTapAction.playPause,
        danmakuTopMargin: 100,
        danmakuInteractionEnabled: input != 'disabled',
      );
      await tester.pumpWidget(
        _app(session, window, settings, interactions: repo),
      );
      await _pumpFrames(tester);
      if (input == 'fullscreen') {
        await _showControls(tester);
        await tester.tap(findMaterialTooltip('全屏（F）'));
        await _pumpFrames(tester);
        expect(window.fullScreen, isTrue);
      }
      final box = tester.getRect(find.byKey(surface));
      final position = box.topCenter + const Offset(0, 106);
      expect(session.danmaku.hitTest(const Offset(400, 106))?.text, text);
      expect(repo.reads, 0);
      final pauses = engine.pauses;
      if (input == 'double') {
        final playing = engine.currentSnapshot.desiredPlaying;
        await tester.tapAt(position);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(position);
        await _pumpSurfaceTap(tester);
        expect(engine.currentSnapshot.desiredPlaying, !playing);
        expect(find.byKey(menu), findsNothing);
        expect(repo.reads, 0);
      } else if (input == 'hover') {
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: box.center);
        await pointer.moveTo(position);
        await tester.pump(const Duration(milliseconds: 100));
        expect(repo.reads, 0);
        await tester.pump(const Duration(milliseconds: 60));
        await _pumpFrames(tester);
        expect(find.byKey(menu), findsOneWidget);
        expect(repo.reads, 1);
        final report = tester.getCenter(find.text('举报'));
        await pointer.moveTo(report);
        await pointer.down(report);
        await pointer.up();
        await _pumpSurfaceTap(tester);
        expect(find.text('举报弹幕'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await _pumpSurfaceTap(tester);
        expect(repo.reports, isEmpty);
        await pointer.moveTo(box.bottomLeft + const Offset(20, -100));
        await _pumpFrames(tester);
        await pointer.removePointer();
        expect(find.byKey(menu), findsNothing);
      } else {
        if (input == 'secondary') {
          await tester.tapAt(
            position,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
        } else {
          await tester.tapAt(position);
        }
        await _pumpSurfaceTap(tester);
        await _pumpFrames(tester);
        if (input == 'switch off') {
          expect(find.byKey(menu), findsOneWidget);
          await tester.pumpWidget(
            _app(
              session,
              window,
              settings.copyWith(danmakuInteractionEnabled: false),
              interactions: repo,
            ),
          );
          await _pumpSurfaceTap(tester);
          expect(repo.readToken?.isCancelled, isTrue);
          expect(find.byKey(menu), findsNothing);
        } else if (input == 'disabled') {
          expect(find.byKey(menu), findsNothing);
          expect(repo.reads, 0);
        } else {
          expect(find.byKey(menu), findsOneWidget);
          expect(find.text(text), findsOneWidget);
          expect(engine.pauses, pauses);
          if (input == 'unverified') {
            expect(repo.reads, 0);
            expect(find.text('举报'), findsNothing);
            expect(find.text('点赞'), findsNothing);
          } else if (input == 'guest') {
            expect(repo.reads, 0);
            await tester.tap(find.text('点赞'));
            await tester.pump();
            expect(find.text('请先登录'), findsOneWidget);
            expect(repo.changes, isEmpty);
          } else {
            expect(repo.last, target);
            expect(repo.reads, 1);
            await tester.tap(find.text('73'));
            await _pumpFrames(tester);
            expect(find.text('74'), findsOneWidget);
            await tester.tap(find.text('74'));
            await _pumpFrames(tester);
            expect(repo.changes, [true, false]);
          }
          if (input == 'touch') {
            await tester.tap(find.text('举报'));
            await _pumpSurfaceTap(tester);
            await tester.tap(find.text('其他'));
            await _pumpFrames(tester);
            final submit = find.widgetWithText(FilledButton, '提交举报');
            expect(tester.widget<FilledButton>(submit).onPressed, isNull);
            expect(repo.reports, isEmpty);
            await tester.enterText(find.byType(TextField).last, '补充理由');
            await _pumpFrames(tester);
            await tester.ensureVisible(submit);
            await tester.tap(submit);
            await _pumpSurfaceTap(tester);
            expect(repo.reports, [(11, '补充理由')]);
            expect(find.text('已举报'), findsOneWidget);
          }
          String? copied;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            (call) async {
              if (call.method == 'Clipboard.setData') {
                copied =
                    (call.arguments as Map<Object?, Object?>)['text']
                        as String?;
              }
              return null;
            },
          );
          addTearDown(
            () => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null),
          );
          await tester.tap(find.text('复制'));
          await _pumpSurfaceTap(tester);
          expect(copied, text);
          expect(find.byKey(menu), findsNothing);
          expect(engine.pauses, pauses);
        }
      }
      expect(engine.opens, 1);
      await tester.pumpWidget(const SizedBox());
      await _pumpFrames(tester);
    });
  }
}
