import 'package:bilisail/app/shell.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:bilisail/features/messages/presentation/message_composer_bar.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/material_tooltip_finder.dart';
import 'message_fakes.dart';

const _bottomNavigationKey = ValueKey('workspace-bottom-navigation');

void main() {
  for (final page in ['inbox', 'replies']) {
    testWidgets('bottom bar resizes $page once per scroll direction', (
      tester,
    ) async {
      final repo = await _mountInbox(tester);
      if (page == 'replies') {
        await tester.tap(find.byKey(const ValueKey('message-section-replies')));
      }
      await tester.pumpAndSettle();

      final list = find.byType(ListView).hitTestable();
      final position = _scrollPosition(tester, list);
      position.jumpTo(400);
      await tester.pumpAndSettle();
      final listElement = tester.element(list);
      final bar = find.byKey(_bottomNavigationKey);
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

  testWidgets(
    'standalone chat keeps the bottom bar hidden during scrolling',
    (tester) async {
      final repo = await _mountInbox(tester);
      final bar = find.byKey(_bottomNavigationKey, skipOffstage: false);
      expect(bar.hitTestable(), findsOneWidget);

      await tester.tap(find.text('会话 2'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(bar, findsNothing);
      final composer = find.byType(MessageComposerBar);
      expect(tester.getRect(composer).bottom, 850 - 34);

      final list = find.byType(ListView).hitTestable();
      final position = _scrollPosition(tester, list);
      position.jumpTo(400);
      await tester.pumpAndSettle();
      final height = position.viewportDimension;
      final reads = repo.reads;
      for (final dy in [-120.0, 120.0]) {
        final offset = position.pixels;
        await tester.drag(list, Offset(0, dy));
        await tester.pumpAndSettle();
        expect(position.pixels, isNot(offset));
        expect(position.viewportDimension, height);
        expect(bar, findsNothing);
      }
      expect(repo.reads, reads);

      // Keep bottom navigation selected while the chat switches to two panes.
      tester.view.physicalSize = const Size(900, 850);
      await tester.pumpAndSettle();
      expect(find.text('会话 3'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(bar.hitTestable(), findsOneWidget);
      expect(tester.getRect(composer).bottom, tester.getRect(bar).top);

      tester.view.physicalSize = const Size(390, 850);
      await tester.pumpAndSettle();
      expect(bar, findsNothing);

      await tester.tap(findMaterialTooltip('返回会话列表'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('会话 2'), findsOneWidget);
      expect(bar.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}

ScrollPosition _scrollPosition(WidgetTester tester, Finder list) => tester
    .state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)),
    )
    .position;

Future<MessageRepositoryFake> _mountInbox(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 850);
  tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
    bottom: 34,
  );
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
          navigationBarMode: NavigationBarMode.bottom,
          child: MessagesScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}
