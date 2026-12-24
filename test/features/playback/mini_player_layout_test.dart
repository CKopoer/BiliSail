import 'package:bilisail/features/playback/presentation/mini_player.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('keyboard avoidance does not overwrite the snapped anchor', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    const video = ValueKey('vertical-video');
    await tester.pumpWidget(
      const MaterialApp(
        home: FloatingMiniPlayer(
          aspectRatio: 9 / 16,
          child: ColoredBox(key: video, color: Colors.black),
        ),
      ),
    );
    final finder = find.byKey(video);
    final initial = tester.getRect(finder);
    expect(initial.height, greaterThan(initial.width));
    expect(initial.bottom, 832);
    await tester.drag(finder, const Offset(-205, -40));
    await tester.pumpAndSettle();
    final snapped = tester.getRect(finder);
    expect(snapped.left, 12);
    tester.view.viewInsets = const FakeViewPadding(bottom: 380);
    await tester.pumpAndSettle();
    expect(tester.getRect(finder).bottom, lessThanOrEqualTo(844 - 380 - 12));
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tester.getRect(finder), snapped);
  });

  testWidgets('floating player drag and resize stay inside the safe area', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const video = ValueKey('test-mini-video');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: FloatingMiniPlayer(
            aspectRatio: 16 / 9,
            child: ColoredBox(key: video, color: Colors.black),
          ),
        ),
      ),
    );
    await tester.drag(find.byKey(video), const Offset(-1000, 1500));
    await tester.pump();
    final dragged = tester.getRect(find.byKey(video));
    expect(dragged.left, greaterThanOrEqualTo(0));
    expect(dragged.bottom, lessThanOrEqualTo(844));
    await tester.drag(find.bySemanticsLabel('调整小窗大小'), const Offset(1000, 0));
    await tester.pump();
    expect(tester.getRect(find.byKey(video)).right, lessThanOrEqualTo(390));
    tester.view.physicalSize = const Size(200, 180);
    await tester.pump();
    final compact = tester.getRect(find.byKey(video));
    expect(compact.right, lessThanOrEqualTo(200));
    expect(compact.bottom, lessThanOrEqualTo(180));
    expect(tester.takeException(), isNull);
  });
}
