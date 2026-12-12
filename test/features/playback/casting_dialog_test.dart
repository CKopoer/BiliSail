import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:bilisail/app/theme.dart';
import 'package:bilisail/features/playback/presentation/casting_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';

import '../../support/casting_fakes.dart';
import '../../support/material_tooltip_finder.dart';
import '../../support/television_test_host.dart';

void main() {
  testWidgets(
    'TV IP editing only searches after Save and explicit selection hands off',
    (tester) async {
      const channel = MethodChannel('dev.bilisail.bilisail/text_input');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final h = CastingHarness();
      addTearDown(h.dispose);
      h.devices.found = [castDevice('a'), castDevice('a'), castDevice('b')];
      await tester.pumpWidget(
        withTelevisionScope(
          MaterialApp(
            home: Scaffold(body: CastingDialog(controller: h.controller)),
          ),
          enabled: true,
        ),
      );
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('指定 IP 地址'))).requestFocus();
      await tester.pumpAndSettle();
      await pressRemote(tester);
      await tester.enterText(find.byType(TextField), '192.168.1.2');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await pressRemote(tester);
      expect(h.devices.searchedAddress, isNull);
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      await pressRemote(tester);
      expect(h.devices.searchedAddress, '192.168.1.2');
      expect(find.text('客厅电视 a'), findsOneWidget);
      expect(Focus.of(tester.element(find.text('按 IP 查找'))).hasFocus, isTrue);
      expect(h.devices.media, isEmpty);
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      await pressRemote(tester);
      expect(h.controller.selected?.id, 'a');
      expect(h.localPauses, 1);
      await h.controller.control(CastCommand.stop);
    },
  );

  testWidgets('an entered IP finds a device and uses the usual cast handoff', (
    tester,
  ) async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    h.devices.found = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CastingDialog(controller: h.controller)),
      ),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, '192.168.1.2');
    await tester.tap(findMaterialTooltip('按 IP 查找设备'));
    await tester.pumpAndSettle();
    expect(h.devices.searchedAddress, '192.168.1.2');
    expect(find.text('指定 IP 地址未发现 DLNA 投屏设备'), findsOneWidget);
    h.devices.found = [castDevice('manual', bilibili: true)];
    await tester.tap(field);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(h.devices.media, isEmpty);
    await tester.tap(find.text('客厅电视 manual'));
    await tester.pumpAndSettle();
    expect(h.devices.calls, [
      'set:manual',
      'play:manual',
      'danmaku:manual:true',
    ]);
    expect(h.localPauses, 1);
  });

  for (final compatible in [false, true]) {
    testWidgets(
      'selecting a receiver negotiates its controls on the first handoff (compatible=$compatible)',
      (tester) async {
        final h = CastingHarness();
        addTearDown(h.dispose);
        h.devices.found = [castDevice('tv', bilibili: compatible)];
        await h.controller.search();
        await tester.pumpWidget(
          MaterialApp(
            theme: BiliTheme.light(),
            home: Scaffold(body: CastingDialog(controller: h.controller)),
          ),
        );
        expect(find.byType(SwitchListTile), findsNothing);
        await tester.tap(find.text('客厅电视 tv'));
        await tester.pumpAndSettle();
        expect(h.media.calls, 1);
        expect(h.devices.media.single.receiverDanmaku, compatible);
        expect(h.controller.canSetReceiverDanmaku, compatible);
        expect(h.localPauses, 1);
        await h.controller.control(CastCommand.stop);
      },
    );
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'device selection opens the remote only after handoff on narrow $brightness dialog',
      (tester) async {
        final h = CastingHarness();
        addTearDown(h.dispose);
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await h.controller.search();
        var connected = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: brightness == Brightness.dark
                ? BiliTheme.dark()
                : BiliTheme.light(),
            home: Scaffold(
              body: CastingDialog(
                controller: h.controller,
                onConnected: () => connected = true,
              ),
            ),
          ),
        );
        h.devices.failCommand = CastCommand.play;
        await tester.tap(find.text('客厅电视 a'));
        await tester.pumpAndSettle();
        expect(connected, isFalse);
        expect(h.localPauses, 0);
        h.devices.failCommand = null;
        await tester.tap(find.text('客厅电视 a'));
        await tester.pumpAndSettle();
        expect(connected, isTrue);
        expect(h.localPauses, 1);
        expect(tester.takeException(), isNull);
        await h.controller.control(CastCommand.stop);
      },
    );
  }
  testWidgets('short large-text dialog scrolls and exposes invalidation', (
    tester,
  ) async {
    final h = CastingHarness();
    addTearDown(h.dispose);
    tester.view.physicalSize = const Size(320, 280);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(body: CastingDialog(controller: h.controller)),
        ),
      ),
    );
    h.current = false;
    h.source.value++;
    await tester.pump();
    expect(find.text('播放内容或账号已变化，请关闭后重新打开投屏'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
