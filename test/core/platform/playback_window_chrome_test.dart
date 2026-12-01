import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/core/platform/desktop_window_chrome.dart';
import 'package:bilisail/core/platform/playback_window_chrome.dart';
import 'package:bilisail/core/platform/window_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:window_manager/window_manager.dart';

void main() {
  const channel = MethodChannel('window_manager');

  testWidgets('main caption keeps window actions and maximize events', (
    tester,
  ) async {
    final calls = <String>[];
    var maximized = false;
    final previousListeners = windowManager.listeners;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      return switch (call.method) {
        'isMaximized' => maximized,
        'isMinimized' => false,
        _ => null,
      };
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: DesktopWindowControls(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(findMaterialTooltip('最小化'));
    await tester.pumpAndSettle();
    expect(calls, contains('minimize'));
    await tester.tap(findMaterialTooltip('最大化'));
    await tester.pumpAndSettle();
    expect(calls, contains('maximize'));
    Future<void> sendMaximized(bool value) async {
      maximized = value;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'window_manager',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onEvent', {
            'eventName': value ? 'maximize' : 'unmaximize',
          }),
        ),
        null,
      );
      await tester.pumpAndSettle();
    }

    await sendMaximized(true);
    expect(findMaterialTooltip('还原'), findsOneWidget);
    await tester.tap(findMaterialTooltip('还原'));
    await tester.pumpAndSettle();
    expect(calls, contains('unmaximize'));
    await sendMaximized(false);
    expect(findMaterialTooltip('最大化'), findsOneWidget);
    await tester.tap(findMaterialTooltip('关闭窗口'));
    await tester.pumpAndSettle();
    expect(calls, contains('close'));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(windowManager.listeners, previousListeners);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playback caption actions route controls to its own window', (
    tester,
  ) async {
    final window = _Window();
    var closes = 0;
    window.onPlaybackWindowClose = () => closes++;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: PlaybackWindowCaptionActions(window: window),
          ),
        ),
      ),
    );
    expect(tester.getSize(findMaterialTooltip('最小化')), const Size(46, 44));
    await tester.tap(findMaterialTooltip('最小化'));
    await tester.pump();
    expect(window.minimizes, 1);
    await tester.tap(findMaterialTooltip('最大化'));
    await tester.pump();
    expect(window.maximizes, 1);
    window.updateWindowPresentation(
      maximized: true,
      minimized: false,
      fullScreen: false,
    );
    await tester.pump();
    expect(findMaterialTooltip('还原'), findsOneWidget);
    await tester.tap(findMaterialTooltip('还原'));
    await tester.pump();
    expect(window.maximizes, 2);
    await tester.tap(findMaterialTooltip('关闭播放'));
    await tester.pump();
    expect(closes, 1);
    expect(tester.takeException(), isNull);
  });
  testWidgets('top edge drag handle moves and maximizes the playback window', (
    tester,
  ) async {
    final window = _Window();
    await tester.pumpWidget(
      MaterialApp(
        home: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 400,
            height: 8,
            child: PlaybackWindowDragHandle(window: window),
          ),
        ),
      ),
    );
    await tester.drag(
      find.byType(PlaybackWindowDragHandle),
      const Offset(60, 0),
    );
    await tester.pumpAndSettle();
    expect(window.drags, 1);
    await tester.tap(find.byType(PlaybackWindowDragHandle));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byType(PlaybackWindowDragHandle));
    await tester.pumpAndSettle();
    expect(window.maximizes, 1);
    expect(tester.takeException(), isNull);
  });
}

class _Window extends WindowService {
  var drags = 0;
  var minimizes = 0;
  var maximizes = 0;

  @override
  Future<void> startDraggingPlaybackWindow() async => drags++;

  @override
  Future<void> minimizePlaybackWindow() async => minimizes++;

  @override
  Future<void> togglePlaybackWindowMaximized() async => maximizes++;
}
