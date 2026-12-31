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
