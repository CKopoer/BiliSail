import 'dart:async';

import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/presentation/television_playback_scope.dart';
import 'package:bilisail/shared/ui/television_playback_layout.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:bilisail/features/playback/presentation/casting_player_view.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/casting_fakes.dart';
import '../../support/material_tooltip_finder.dart';
import '../../support/television_test_host.dart';

void main() {
  const options = [
    CastQuality(quality: 80, label: '1080P'),
    CastQuality(quality: 64, label: '720P'),
  ];

  Future<void> showRemote(
    WidgetTester tester,
    CastingHarness harness, {
    Size size = const Size(360, 202),
    double textScale = 1,
    bool television = false,
  }) async {
    final commands = ValueNotifier<PlaybackPageCommands?>(null);
    addTearDown(commands.dispose);
    await tester.pumpWidget(
      withTelevisionScope(
        MaterialApp(
          theme: BiliTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: SizedBox.fromSize(
                size: size,
                child: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: CastingPlayerView(
                    controller: harness.controller,
                    pageCommands: commands,
                    fullScreen: false,
                    onFullScreen: () {},
                    onDevices: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
        enabled: television,
      ),
    );
  }

  Future<CastingHarness> readyTelevision(
    WidgetTester tester, {
    bool cloud = false,
  }) async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv', bilibili: cloud));
    h.devices.status = CastRemoteStatus(
      transport: CastTransportState.playing,
      currentUri: h.devices.media.single.uri,
      position: const Duration(seconds: 4),
      duration: const Duration(seconds: 100),
      canSeek: true,
    );
    await showRemote(tester, h, size: const Size(800, 450), television: true);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    return h;
  }

  testWidgets('TV details take focus and return to the same cast session', (
    tester,
  ) async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv'));
    h.devices.status = CastRemoteStatus(
      transport: CastTransportState.playing,
      currentUri: h.devices.media.single.uri,
      position: const Duration(seconds: 20),
      duration: const Duration(minutes: 5),
      canSeek: true,
    );
    final details = ValueNotifier(false);
    final commands = ValueNotifier<PlaybackPageCommands?>(null);
    addTearDown(details.dispose);
    addTearDown(commands.dispose);
    await tester.pumpWidget(
      withTelevisionScope(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: details,
              builder: (_, visible, _) => TelevisionPlaybackScope(
                showingDetails: visible,
                openPanel: () {},
                toggleDetails: () => details.value = !details.value,
                child: Builder(
                  builder: (context) => TelevisionPlaybackLayout(
                    scope: TelevisionPlaybackScope.maybeOf(context)!,
                    player: CastingPlayerView(
                      controller: h.controller,
                      pageCommands: commands,
                      fullScreen: false,
                      onDevices: () {},
                      onFullScreen: () {},
                      seekSeconds: 7,
                    ),
                    info: const Text('投屏详情'),
                  ),
                ),
              ),
            ),
          ),
        ),
        enabled: true,
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(find.text('预览 00:13 · 松开跳转'), findsOneWidget);
    details.value = true;
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    expect(find.text('投屏详情'), findsOneWidget);
    expect(h.devices.calls.where((call) => call.startsWith('seek:')), isEmpty);
    await pressRemote(tester);
    expect(details.value, isFalse);
    expect(h.devices.media, hasLength(1));
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    expect(h.devices.calls.last, 'seek:tv:27000');
    await h.controller.control(CastCommand.stop);
  });

  for (final cloud in [false, true]) {
    testWidgets(
      'TV D-pad previews repeated seek and submits once on release (cloud=$cloud)',
      (tester) async {
        final h = await readyTelevision(tester, cloud: cloud);
        final seeks = h.devices.calls.where((call) => call.startsWith('seek:'));
        expect(find.text('设备进度 00:04 / 01:40'), findsOneWidget);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(find.text('预览 00:10 · 松开跳转'), findsOneWidget);
        expect(seeks, isEmpty);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(find.text('设备进度 00:04 / 01:40'), findsOneWidget);
        expect(find.text('待确认 00:10'), findsOneWidget);
        expect(seeks, ['seek:tv:10000']);
        await h.controller.control(CastCommand.stop);
      },
    );
  }

  testWidgets('TV stale key release cannot seek a replacement receiver', (
    tester,
  ) async {
    final h = await readyTelevision(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(find.text('预览 00:01 · 松开跳转'), findsOneWidget);
    await h.controller.connect(castDevice('next'));
    await tester.pump();
    final calls = h.devices.calls.toList();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(h.devices.calls, calls);
    expect(find.textContaining('松开跳转'), findsNothing);
    await h.controller.control(CastCommand.stop);
  });

  testWidgets('TV unconfirmed stop exposes a separate local disconnect', (
    tester,
  ) async {
    final h = await readyTelevision(tester);
    h.devices.failCommand = CastCommand.stop;
    Focus.of(tester.element(find.text('结束投屏'))).requestFocus();
    await tester.pumpAndSettle();
    await pressRemote(tester);
    await pressRemote(tester);
    expect(h.devices.calls.where((call) => call.startsWith('stop:')), isEmpty);
    await pressRemote(tester);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(h.controller.isCasting, isTrue);
    expect(find.text('接收设备状态未确认，可能仍在播放'), findsOneWidget);
    Focus.of(tester.element(find.text('仅断开控制（电视可能继续播放）'))).requestFocus();
    await tester.pumpAndSettle();
    await pressRemote(tester);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(h.controller.isCasting, isFalse);
    expect(h.controller.message, contains('可能仍在播放'));
    expect(h.devices.calls.where((call) => call.startsWith('stop:')), [
      'stop:tv',
    ]);
  });

  testWidgets('TV live remote has play controls and no positioning', (
    tester,
  ) async {
    final h = CastingHarness(
      request: const CastMediaRequest.live(roomId: '1', quality: 80),
    );
    addTearDown(h.dispose);
    await h.controller.connect(castDevice('tv'));
    await showRemote(tester, h, size: const Size(640, 360), television: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('设备进度'), findsNothing);
    expect(find.byType(Slider), findsNothing);
    await pressRemote(tester);
    expect(h.devices.calls, contains('pause:tv'));
    await h.controller.control(CastCommand.stop);
  });

  for (final cloud in [false, true]) {
    testWidgets(
      'tapping the timeline retains the target through receiver buffering (cloud=$cloud)',
      (tester) async {
        final h = CastingHarness();
        addTearDown(h.dispose);
        await h.controller.connect(castDevice('tv', bilibili: cloud));
        final uri = h.devices.media.single.uri;
        h.devices.status = CastRemoteStatus(
          transport: CastTransportState.playing,
          currentUri: uri,
          position: const Duration(seconds: 4),
          duration: const Duration(seconds: 100),
          canSeek: true,
        );
        await showRemote(tester, h);
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        final slider = find.byType(Slider);
        final ack = h.devices.pendingSeek = Completer<void>();
        await tester.tap(slider);
        await tester.pump();
        expect(tester.widget<Slider>(slider).value, 50);
        expect(tester.widget<Slider>(slider).onChanged, isNotNull);
        expect(find.text('00:50'), findsOneWidget);
        expect(h.controller.confirmedPosition, const Duration(seconds: 4));
        h.devices.status = CastRemoteStatus(
          transport: CastTransportState.transitioning,
          currentUri: uri,
        );
        ack.complete();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();
        expect(find.text('00:50'), findsOneWidget);
        expect(find.text('--:--'), findsNothing);
        expect(h.devices.calls.where((call) => call.startsWith('seek:')), [
          'seek:tv:50000',
        ]);
        await h.controller.control(CastCommand.stop);
      },
    );
  }

  for (final cloud in [false, true]) {
    testWidgets(
      'right edge taps let the receiver play through the tail (cloud=$cloud)',
      (tester) async {
        final h = CastingHarness();
        addTearDown(h.dispose);
        await h.controller.connect(castDevice('tv', bilibili: cloud));
        await showRemote(tester, h);
        Future<void> sample(int milliseconds) async {
          h.devices.status = CastRemoteStatus(
            transport: CastTransportState.playing,
            matchesMedia: true,
            position: Duration(milliseconds: milliseconds),
            duration: const Duration(milliseconds: 50400),
            canSeek: true,
          );
          await tester.pump(const Duration(seconds: 1));
          await tester.pump();
        }

        await sample(4000);
        final slider = find.byType(Slider);
        final edge =
            tester.getTopRight(slider) +
            Offset(-1, tester.getSize(slider).height / 2);
        await tester.tapAt(edge);
        await tester.pump();
        expect(tester.widget<Slider>(slider).value, 45);
        for (final ms in [45000, 46000, 47000, 48000, 49000, 50000, 50400]) {
          await sample(ms);
          if (ms == 48000) await tester.tapAt(edge);
          await tester.pump();
          expect(tester.widget<Slider>(slider).value, ms / 1000);
        }
        expect(h.devices.calls.where((c) => c.startsWith('seek:')), [
          'seek:tv:45000',
        ]);
      },
    );
  }

  testWidgets(
    'standard remote scrubs on release and restores paused quality at the TV position',
    (tester) async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.media.quality = 80;
      h.media.qualities = [
        const CastQuality(quality: 112, label: '1080P+'),
        ...options,
      ];
      await h.controller.connect(castDevice('tv'));
      final uri = h.devices.media.single.uri;
      h.devices.status = CastRemoteStatus(
        transport: CastTransportState.paused,
        currentUri: uri,
        position: const Duration(seconds: 12),
        duration: const Duration(seconds: 100),
        canSeek: true,
      );
      await showRemote(tester, h);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      final slider = find.byType(Slider);
      expect(tester.widget<Slider>(slider).value, 12);
      final gesture = await tester.startGesture(tester.getCenter(slider));
      await gesture.moveBy(const Offset(25, 0));
      await tester.pump();
      expect(
        h.devices.calls.where((call) => call.startsWith('seek:')),
        isEmpty,
      );
      await gesture.up();
      await tester.pump();
      expect(
        h.devices.calls.where((call) => call.startsWith('seek:')),
        hasLength(1),
      );
      final target = tester.widget<Slider>(slider).value;
      expect(target, greaterThan(12));
      expect(h.controller.confirmedPosition, const Duration(seconds: 12));
      expect(find.text('--:--'), findsNothing);
      // A receiver can still return the old position while it buffers the seek.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, target);
      expect(find.text('--:--'), findsNothing);
      h.devices.status = CastRemoteStatus(
        transport: CastTransportState.paused,
        currentUri: uri,
        position: Duration(seconds: target.round()),
        duration: const Duration(seconds: 100),
        canSeek: true,
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(findMaterialTooltip('此设备未提供电视弹幕'), findsOneWidget);
      expect(find.text('1080P'), findsOneWidget);
      h.media.quality =
          64; // The service also downgrades the advertised 112 to 64.
      await tester.tap(find.text('1080P'));
      await tester.pumpAndSettle();
      expect(find.text('1080P+'), findsNothing);
      expect(h.media.requests.map((r) => r.quality), [80, 112, 64]);
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, '720P'));
      await tester.pumpAndSettle();
      expect(h.media.requests.last.quality, 64);
      expect(find.text('720P'), findsOneWidget);
      expect(find.text('1080P'), findsNothing);
      expect(h.devices.calls.sublist(h.devices.calls.length - 3), [
        'play:tv',
        'seek:tv:${target.round() * 1000}',
        'pause:tv',
      ]);
      expect(tester.takeException(), isNull);
      await h.controller.control(CastCommand.stop);
    },
  );

  testWidgets(
    'compatible TV toggles danmaku in place while paused and can disconnect after Stop fails',
    (tester) async {
      final h = CastingHarness(
        request: const CastMediaRequest(
          aid: '1',
          cid: '2',
          quality: 80,
          danmakuEnabled: false,
        ),
      );
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('cloud', bilibili: true));
      h.devices.status = CastRemoteStatus(
        transport: CastTransportState.paused,
        aid: '1',
        cid: '2',
        currentUri: h.devices.media.single.uri,
        position: const Duration(seconds: 8),
        duration: const Duration(minutes: 1),
        canSeek: true,
      );
      await showRemote(tester, h, size: const Size(320, 180), textScale: 2);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      final before = h.devices.calls.length;
      for (final enabled in [true, false]) {
        await tester.ensureVisible(find.text('弹幕'));
        await tester.tap(find.text('弹幕'));
        await tester.pumpAndSettle();
        expect(h.controller.receiverDanmakuEnabled, enabled);
      }
      expect(h.devices.calls.skip(before), [
        'danmaku:cloud:true',
        'danmaku:cloud:false',
      ]);
      expect(h.devices.media.single.receiverDanmaku, isTrue);
      expect(h.media.calls, 1);
      expect(h.localPauses, 1);
      expect(h.controller.confirmedPosition, const Duration(seconds: 8));
      expect(findMaterialTooltip('继续投屏'), findsOneWidget);
      final stop = findMaterialTooltip('结束投屏');
      await tester.ensureVisible(stop);
      h.devices.failCommand = CastCommand.stop;
      await tester.tap(stop);
      await tester.pumpAndSettle();
      final leave = find.text('仅断开控制（电视可能继续播放）');
      await tester.ensureVisible(leave);
      await tester.tap(leave);
      await tester.pumpAndSettle();
      expect(h.controller.isCasting, isFalse);
      expect(
        h.devices.calls.where((call) => call == 'stop:cloud'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
