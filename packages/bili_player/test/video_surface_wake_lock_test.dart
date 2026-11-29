import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

final class _ScreenLock extends WakelockPlusPlatformInterface {
  final requests = <bool>[];

  @override
  Future<void> toggle({required bool enable}) async => requests.add(enable);
}

final class _VideoEngine extends Fake
    implements PlayerEngine, VideoOutputSource {
  final _snapshots = StreamController<PlaybackSnapshot>.broadcast(sync: true);

  @override
  final videoOutput = _VideoOutput();

  @override
  Stream<PlaybackSnapshot> get snapshots => _snapshots.stream;

  @override
  PlaybackSnapshot currentSnapshot = const PlaybackSnapshot(
    phase: PlaybackPhase.paused,
    generation: 1,
  );

  void publish(PlaybackPhase phase, {bool desiredPlaying = true}) {
    currentSnapshot = currentSnapshot.copyWith(
      phase: phase,
      desiredPlaying: desiredPlaying,
    );
    _snapshots.add(currentSnapshot);
  }

  @override
  Future<void> dispose() => _snapshots.close();
}

final class _VideoOutput extends Fake implements FlutterVideoOutput {
  @override
  Widget buildVideoSurface() => const SizedBox.expand();

  @override
  void attach(Object owner) {}

  @override
  void detach(Object owner) {}

  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {}
}

void main() {
  final mobile = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });
  late _ScreenLock screenLock;

  setUp(() {
    screenLock = _ScreenLock();
    final platform = wakelockPlusPlatformInstance;
    wakelockPlusPlatformInstance = screenLock;
    addTearDown(() => wakelockPlusPlatformInstance = platform);
  });

  void lifecycle(WidgetTester tester, AppLifecycleState state) =>
      tester.binding.handleAppLifecycleStateChanged(state);

  _VideoEngine createEngine() {
    final engine = _VideoEngine();
    addTearDown(engine.dispose);
    return engine;
  }

  testWidgets(
    'keeps video awake through opening and buffering, then releases',
    (tester) async {
      final engine = createEngine();
      lifecycle(tester, AppLifecycleState.resumed);
      await tester.pumpWidget(VideoSurface(engine: engine, keepScreenOn: true));
      expect(screenLock.requests, isEmpty);

      engine.publish(PlaybackPhase.opening);
      await tester.pump();
      engine.publish(PlaybackPhase.playing);
      await tester.pump(const Duration(minutes: 3));
      engine.publish(PlaybackPhase.buffering);
      await tester.pump();
      expect(screenLock.requests, [true]);

      engine.publish(PlaybackPhase.buffering, desiredPlaying: false);
      await tester.pump();
      expect(screenLock.requests, [true, false]);
      engine.publish(PlaybackPhase.playing);
      await tester.pump();
      engine.publish(PlaybackPhase.ended);
      await tester.pump();
      expect(screenLock.requests, [true, false, true, false]);

      engine.publish(PlaybackPhase.playing);
      await tester.pump();
      engine.publish(PlaybackPhase.failed);
      await tester.pump();
      expect(screenLock.requests, [true, false, true, false, true, false]);
    },
    variant: mobile,
  );

  testWidgets('releases in the background and follows playback on return', (
    tester,
  ) async {
    final engine = createEngine()..publish(PlaybackPhase.playing);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpWidget(VideoSurface(engine: engine, keepScreenOn: true));
    expect(screenLock.requests, [true]);

    lifecycle(tester, AppLifecycleState.inactive);
    await tester.idle();
    expect(screenLock.requests, [true]);
    lifecycle(tester, AppLifecycleState.hidden);
    lifecycle(tester, AppLifecycleState.paused);
    await tester.idle();
    expect(screenLock.requests, [true, false]);

    engine.publish(PlaybackPhase.buffering);
    await tester.idle();
    expect(screenLock.requests, [true, false]);
    lifecycle(tester, AppLifecycleState.hidden);
    lifecycle(tester, AppLifecycleState.inactive);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.idle();
    expect(screenLock.requests, [true, false, true]);

    lifecycle(tester, AppLifecycleState.hidden);
    lifecycle(tester, AppLifecycleState.paused);
    await tester.idle();
    engine.publish(PlaybackPhase.paused, desiredPlaying: false);
    lifecycle(tester, AppLifecycleState.hidden);
    lifecycle(tester, AppLifecycleState.inactive);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.idle();
    expect(screenLock.requests, [true, false, true, false]);

    engine.publish(PlaybackPhase.playing);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(screenLock.requests, [true, false, true, false, true, false]);
  }, variant: mobile);

  testWidgets('hands off surfaces and ignores a replaced engine', (
    tester,
  ) async {
    final first = createEngine()..publish(PlaybackPhase.playing);
    final second = createEngine()..publish(PlaybackPhase.playing);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpWidget(
      Stack(
        textDirection: TextDirection.ltr,
        children: [
          VideoSurface(
            key: const ValueKey('inline'),
            engine: first,
            keepScreenOn: true,
          ),
          VideoSurface(
            key: const ValueKey('fullscreen'),
            engine: first,
            keepScreenOn: true,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      VideoSurface(
        key: const ValueKey('new surface'),
        engine: first,
        keepScreenOn: true,
      ),
    );
    await tester.pumpWidget(
      VideoSurface(
        key: const ValueKey('new surface'),
        engine: second,
        keepScreenOn: true,
      ),
    );
    first.publish(PlaybackPhase.paused, desiredPlaying: false);
    await tester.pump();
    expect(screenLock.requests, [true]);

    await tester.pumpWidget(
      VideoSurface(key: const ValueKey('new surface'), engine: second),
    );
    expect(screenLock.requests, [true, false]);
    second.publish(PlaybackPhase.playing);
    await tester.pump();
    expect(screenLock.requests, [true, false]);
  }, variant: mobile);

  testWidgets('ignores previews on mobile', (tester) async {
    final engine = createEngine()..publish(PlaybackPhase.playing);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpWidget(VideoSurface(engine: engine));
    expect(screenLock.requests, isEmpty);
    expect(engine._snapshots.hasListener, isFalse);
  }, variant: mobile);

  testWidgets('does not manage desktop screen locks', (tester) async {
    final engine = createEngine()..publish(PlaybackPhase.playing);
    lifecycle(tester, AppLifecycleState.resumed);
    await tester.pumpWidget(VideoSurface(engine: engine, keepScreenOn: true));
    expect(screenLock.requests, isEmpty);
    expect(engine._snapshots.hasListener, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
