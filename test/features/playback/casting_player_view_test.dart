import 'package:bilisail/app/theme.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:bilisail/features/playback/presentation/casting_player_view.dart';
import 'package:bilisail/shared/ui/playback_page_commands.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/casting_fakes.dart';
import '../../support/material_tooltip_finder.dart';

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
  }) async {
    final commands = ValueNotifier<PlaybackPageCommands?>(null);
    addTearDown(commands.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: BiliTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: SizedBox.fromSize(
              size: size,
              child: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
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
    );
  }

  testWidgets(
    'standard remote scrubs on release and restores paused quality at the TV position',
    (tester) async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.media.quality = 80;
      h.media.qualities = options;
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
      expect(h.controller.position, isNull);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(findMaterialTooltip('此设备未提供电视弹幕'), findsOneWidget);
      expect(find.text('1080P'), findsOneWidget);
      await tester.tap(find.text('1080P'));
      await tester.pumpAndSettle();
      h.media.quality = 64;
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<int>, '720P'));
      await tester.pumpAndSettle();
      expect(h.media.requests.last.quality, 64);
      expect(h.devices.calls.sublist(h.devices.calls.length - 3), [
        'play:tv',
        'seek:tv:12000',
        'pause:tv',
      ]);
      expect(tester.takeException(), isNull);
      await h.controller.control(CastCommand.stop);
    },
  );

  testWidgets(
    'compatible TV enables danmaku from remote and exposes local disconnect when Stop fails',
    (tester) async {
      final h = CastingHarness();
      addTearDown(h.dispose);
      await h.controller.connect(castDevice('cloud', bilibili: true));
      h.devices.status = CastRemoteStatus(
        transport: CastTransportState.playing,
        currentUri: h.devices.media.single.uri,
        position: const Duration(seconds: 8),
        duration: const Duration(minutes: 1),
        canSeek: true,
      );
      await showRemote(tester, h, size: const Size(320, 180), textScale: 2);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.ensureVisible(find.text('弹幕'));
      await tester.tap(find.text('弹幕'));
      await tester.pumpAndSettle();
      expect(h.media.receiversResolve, [false, false]);
      expect(h.controller.receiverOwnsContinuousPlayback, isFalse);
      expect(h.devices.media.last.receiverDanmaku, isTrue);
      expect(h.media.requests.last.position, const Duration(seconds: 8));
      await tester.ensureVisible(find.text('弹幕'));
      await tester.tap(find.text('弹幕'));
      await tester.pumpAndSettle();
      expect(h.devices.calls.last, 'danmaku:cloud:false');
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
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
    },
  );
}
