import 'package:bilisail/app/shell.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'message_fakes.dart';

void main() {
  for (final page in ['inbox', 'conversation', 'replies']) {
    testWidgets('bottom bar resizes $page once per scroll direction', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 850);
      addTearDown(tester.view.reset);
      final auth = AuthFake();
      addTearDown(auth.stream.close);
      final repo = MessageRepositoryFake()
        ..more = false
        ..entries = [
          for (var id = 2; id < 82; id++)
            InboxEntry(
              id: '1:$id',
              userId: UserId('$id'),
              sessionType: 1,
              title: '会话 $id',
              text: '摘要 $id',
            ),
        ]
        ..messages = [
          for (var id = 1; id <= 80; id++)
            PrivateMessage(
              id: '$id',
              sequence: '$id',
              senderId: const UserId('2'),
              type: 1,
              text: '正文 $id',
            ),
        ];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(auth),
            messageRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: BiliAppShell(
              location: '/messages',
              navigationMode: WorkspaceNavigationMode.singlePage,
              child: MessagesScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (page == 'conversation') {
        await tester.tap(find.text('会话 2'));
      } else if (page == 'replies') {
        await tester.tap(find.byKey(const ValueKey('message-section-replies')));
      }
      await tester.pumpAndSettle();

      final list = find.byType(ListView).hitTestable();
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      position.jumpTo(400);
      await tester.pumpAndSettle();
      final listElement = tester.element(list);
      final bar = find.byKey(const ValueKey('workspace-bottom-navigation'));
      final barElement = tester.element(bar);
      final barHeight = tester.getSize(bar).height;
      final initialHeight = position.viewportDimension;
      final reads = repo.reads;
      for (final hide in [true, false]) {
        final heights = [position.viewportDimension];
        var listBuilds = 0;
        debugOnRebuildDirtyWidget = (element, _) {
          if (element == listElement) listBuilds++;
        };
        try {
          final gesture = await tester.startGesture(tester.getCenter(list));
          final delta = Offset(0, hide ? -40 : 40);
          await gesture.moveBy(delta);
          await gesture.moveBy(delta);
          final offset = position.pixels;
          for (var frame = 0; frame < 16; frame++) {
            await tester.pump(const Duration(milliseconds: 16));
            if (position.viewportDimension != heights.last) {
              heights.add(position.viewportDimension);
            }
          }
          expect(position.pixels, offset);
          await gesture.up();
          await tester.pumpAndSettle();
        } finally {
          debugOnRebuildDirtyWidget = null;
        }
        final expandedHeight = initialHeight + barHeight;
        expect(
          heights,
          hide
              ? [initialHeight, expandedHeight]
              : [expandedHeight, initialHeight],
        );
        expect(listBuilds, 0);
        expect(tester.element(list), same(listElement));
        expect(barElement.mounted, isTrue);
        expect(TickerMode.getValuesNotifier(barElement).value.enabled, !hide);
        expect(bar.hitTestable(), hide ? findsNothing : findsOneWidget);
      }
      expect(repo.reads, reads);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
