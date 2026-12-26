import '../../support/material_tooltip_finder.dart';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/core/presentation/page_back_scope.dart';
import 'package:bilisail/features/auth/application/account_overview_controller.dart';
import 'package:bilisail/features/auth/presentation/account_button.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:bilisail/features/messages/presentation/messages_screen.dart';
import 'package:bilisail/shared/ui/paging_tab_strip.dart';
import 'package:bilisail/shared/ui/retained_tab_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'message_fakes.dart';

class _TestInboxVisit extends InboxVisit {
  void elapseInterval() {
    state = DateTime.now().subtract(const Duration(minutes: 6));
  }
}

void main() {
  late AuthFake auth;
  late MessageRepositoryFake repo;
  setUp(() {
    auth = AuthFake();
    repo = MessageRepositoryFake();
  });
  tearDown(() async => auth.stream.close());
  Future<void> mount(
    WidgetTester tester, {
    double scale = 1,
    TargetPlatform? platform,
    ValueNotifier<bool>? active,
    TabPagingProgress? outerProgress,
  }) async {
    final progress = outerProgress ?? TabPagingProgress(0);
    if (outerProgress == null) addTearDown(progress.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          messageRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: ThemeData(platform: platform),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child ?? const SizedBox(),
          ),
          home: Scaffold(
            body: TabPagingScope(
              progress: progress,
              child: active == null
                  ? const MessagesScreen()
                  : ValueListenableBuilder<bool>(
                      valueListenable: active,
                      child: const MessagesScreen(),
                      builder: (_, value, child) =>
                          WorkspaceActivity(active: value, child: child!),
                    ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [390.0, 1000.0]) {
    testWidgets(
      'recall requires confirmation for a recent outgoing bubble $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        repo.messages = [
          privateMessage,
          PrivateMessage(
            id: '2',
            sequence: '2',
            messageKey: '12345',
            senderId: const UserId('1'),
            type: 1,
            text: '我的新消息',
            time: DateTime.now(),
          ),
        ];
        await mount(tester);
        await tester.tap(find.text('测试会话'));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.undo_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(repo.recalls, isEmpty);
        if (width < 600) {
          await tester.longPress(find.text('我的新消息'));
        } else {
          await tester.tap(
            find.text('我的新消息'),
            buttons: 2,
            kind: PointerDeviceKind.mouse,
          );
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('撤回'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('撤回'));
        await tester.pumpAndSettle();
        expect(repo.recalls, ['12345']);
        expect(find.text('我的新消息'), findsNothing);
        expect(find.text('消息已撤回'), findsOneWidget);
        expect(find.byIcon(Icons.undo_rounded), findsNothing);
      },
    );
  }
  for (final width in [390.0, 800.0, 1280.0]) {
    testWidgets('message sections ignore horizontal swipes at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MessagesScreen)),
      );
      final pager = find.byKey(const ValueKey('message-section-pager'));
      for (final section in InboxSection.values) {
        if (section != InboxSection.private) {
          await tester.tap(
            find.byKey(ValueKey('message-section-${section.name}')),
          );
          await tester.pumpAndSettle();
        }
        expect(container.read(messagesControllerProvider).section, section);
        final reads = repo.reads;
        final writes = repo.sends + repo.marks + repo.systemMarks;
        for (final direction in [-1, 1]) {
          await tester.drag(
            pager,
            Offset(tester.getSize(pager).width * .8 * direction, 0),
          );
          await tester.pumpAndSettle();
          expect(container.read(messagesControllerProvider).section, section);
          expect(repo.reads, reads);
          expect(repo.sends + repo.marks + repo.systemMarks, writes);
        }
        if (section != InboxSection.private) {
          await tester.tap(
            width < 600
                ? findMaterialTooltip('返回消息首页')
                : find.byKey(const ValueKey('message-section-private')),
          );
          await tester.pumpAndSettle();
        }
      }
      expect(
        container.read(messagesControllerProvider).section,
        InboxSection.private,
      );
      expect(repo.reads, 9);
      expect(repo.sends + repo.marks + repo.systemMarks, 0);
      expect(tester.takeException(), isNull);
    });
  }

  for (final cancel in [false, true]) {
    testWidgets(
      'partial message swipe leaves local progress unchanged: cancel=$cancel',
      (tester) async {
        final outer = TabPagingProgress(7);
        addTearDown(outer.dispose);
        await mount(tester, outerProgress: outer);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MessagesScreen)),
        );
        final progress = tester
            .widget<RetainedTabView<InboxSection>>(
              find.byType(RetainedTabView<InboxSection>),
            )
            .progress!;
        expect(
          tester
              .widget<PagingTabStrip<InboxSection>>(
                find.byType(PagingTabStrip<InboxSection>),
              )
              .progress,
          same(progress),
        );
        expect(progress, isNot(same(outer)));
        final pager = find.byKey(const ValueKey('message-section-pager'));
        final gesture = await tester.startGesture(tester.getCenter(pager));
        await gesture.moveBy(Offset(-tester.getSize(pager).width * .25, 0));
        await tester.pump();
        await tester.pump();
        expect(progress.value, 0);
        expect(
          container.read(messagesControllerProvider).section,
          InboxSection.private,
        );
        expect(repo.reads, 1);
        expect(outer.value, 7);
        await tester.pump(const Duration(milliseconds: 300));
        if (cancel) {
          await gesture.cancel();
        } else {
          await gesture.up();
        }
        await tester.pumpAndSettle();
        expect(progress.value, 0);
        expect(repo.reads, 1);
        expect(
          container.read(messagesControllerProvider).section,
          InboxSection.private,
        );
      },
    );
  }

  testWidgets('horizontal drag cannot reveal a retained message category', (
    tester,
  ) async {
    await mount(tester);
    final replies = const InboxEntry(id: 'reply', title: '回复标题', text: '回复正文');
    final mentions = const InboxEntry(
      id: 'mention',
      title: '提及标题',
      text: '提及正文',
    );
    repo.entries = [replies];
    await tester.tap(find.byKey(const ValueKey('message-section-replies')));
    await tester.pumpAndSettle();
    repo.entries = [mentions];
    await tester.tap(find.byKey(const ValueKey('message-section-mentions')));
    await tester.pumpAndSettle();
    final pager = find.byKey(const ValueKey('message-section-pager'));
    final gesture = await tester.startGesture(tester.getCenter(pager));
    await gesture.moveBy(Offset(tester.getSize(pager).width * .4, 0));
    await tester.pump();
    expect(find.text('回复正文'), findsNothing);
    expect(find.text('提及正文'), findsOneWidget);
    expect(repo.reads, 3);
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(find.text('提及正文'), findsOneWidget);
    expect(repo.reads, 3);
    repo.entries = [replies];
    await tester.tap(find.byKey(const ValueKey('message-section-replies')));
    await tester.pumpAndSettle();
    expect(find.text('回复正文'), findsOneWidget);
    expect(find.text('提及正文'), findsNothing);
    expect(repo.reads, 4);
  });

  testWidgets('messages still ignore swipes after hiding and showing', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await mount(tester, active: active);
    final pager = find.byKey(const ValueKey('message-section-pager'));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    final gesture = await tester.startGesture(tester.getCenter(pager));
    await gesture.moveBy(Offset(-tester.getSize(pager).width * .7, 0));
    await tester.pump();
    active.value = false;
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      container.read(messagesControllerProvider).section,
      InboxSection.private,
    );
    expect(repo.reads, 1);
    active.value = true;
    await tester.pumpAndSettle();
    await tester.drag(pager, Offset(-tester.getSize(pager).width * .8, 0));
    await tester.pumpAndSettle();
    expect(
      container.read(messagesControllerProvider).section,
      InboxSection.private,
    );
    expect(repo.reads, 1);
    await tester.tap(find.byKey(const ValueKey('message-section-replies')));
    await tester.pumpAndSettle();
    expect(
      container.read(messagesControllerProvider).section,
      InboxSection.replies,
    );
    expect(repo.reads, 2);
  });

  testWidgets('horizontal swipes keep the private conversation and its draft', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await mount(tester);
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '滑动后保留的草稿');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    final pager = find.byKey(const ValueKey('message-section-pager'));
    final reads = repo.reads;
    for (final direction in [-1, 1]) {
      await tester.drag(pager, Offset(310.0 * direction, 0));
      await tester.pumpAndSettle();
      final state = container.read(messagesControllerProvider);
      expect(state.section, InboxSection.private);
      expect(state.selected?.id, conversation.id);
      expect(find.text('滑动后保留的草稿'), findsOneWidget);
      expect(find.text('测试私信正文'), findsOneWidget);
      expect(repo.reads, reads);
    }
    expect(repo.sends, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('message list still scrolls vertically', (tester) async {
    repo.more = false;
    repo.entries = [
      for (var index = 0; index < 40; index++)
        InboxEntry(id: '$index', title: '会话 $index', text: '摘要 $index'),
    ];
    await mount(tester);
    expect(find.text('会话 30'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('会话 30'),
      400,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('会话 30').hitTestable(), findsOneWidget);
    expect(repo.reads, 1);
    expect(tester.takeException(), isNull);
  });

  Future<void> mountWithAccount(
    WidgetTester tester, {
    ValueNotifier<bool>? active,
  }) async {
    Widget messages() => ProviderScope(
      overrides: [
        messagesControllerProvider.overrideWith(MessagesController.new),
      ],
      child: const MessagesScreen(),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          messageRepositoryProvider.overrideWithValue(repo),
          inboxVisitProvider.overrideWith(_TestInboxVisit.new),
          accountMessageIndicatorProvider.overrideWith((ref) {
            final count = ref.watch(homeMessageCountProvider);
            return AccountMessageIndicator(
              count: count.isLoading ? 0 : count.value ?? 0,
            );
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const AccountButton(),
                Expanded(
                  child: active == null
                      ? messages()
                      : ValueListenableBuilder<bool>(
                          valueListenable: active,
                          child: messages(),
                          builder: (_, value, child) =>
                              WorkspaceActivity(active: value, child: child!),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final width in [390.0, 1280.0]) {
    testWidgets('system Back clears conversation and keeps draft at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '返回后保留的草稿');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(MessagesScreen)),
      );
      expect(container.read(messagesControllerProvider).selected, isNull);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('另一会话'), findsOneWidget);
      if (width >= 720) {
        expect(find.text('选择一个会话查看消息'), findsOneWidget);
      }
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      expect(find.text('返回后保留的草稿'), findsOneWidget);
      expect(repo.sends, 0);
      expect(repo.marks, 2);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('page Back cancels pending conversation reads', (tester) async {
    final back = PageBackController();
    addTearDown(back.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          messageRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: PageBackScope(
              controller: back,
              child: const MessagesScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    repo.threadPending = Completer<MessagePage<PrivateMessage>>();
    await tester.tap(find.text('测试会话'));
    await tester.pump();
    await tester.pump();
    expect(back.canGoBack, isTrue);
    expect(back.goBack(), isTrue);
    expect(repo.threadRead?.isCancelled, isTrue);
    repo.threadPending!.complete(
      const MessagePage([privateMessage], hasMore: false),
    );
    await tester.pumpAndSettle();
    expect(back.canGoBack, isFalse);
    expect(find.text('测试私信正文'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(repo.sends + repo.marks, 0);
  });

  Badge accountBadge(WidgetTester tester) => tester.widget<Badge>(
    find.descendant(
      of: find.byType(AccountButton),
      matching: find.byType(Badge),
    ),
  );

  Future<void> checkHome(
    WidgetTester tester,
    ValueNotifier<bool> active,
    Map<InboxSection, int> counts,
  ) async {
    active.value = false;
    await tester.pumpAndSettle();
    repo.counts = counts;
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(AccountButton)),
    );
    (scope.read(inboxVisitProvider.notifier) as _TestInboxVisit)
        .elapseInterval();
    await tester.pumpAndSettle();
  }

  for (final width in [390.0, 800.0, 1280.0]) {
    testWidgets('a new like reaches the retained inbox once at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      repo.counts = {InboxSection.likes: 1};
      repo.entries = const [];
      await mountWithAccount(tester, active: active);
      final likes = find.byKey(const ValueKey('message-section-likes'));
      final badge = find.descendant(
        of: likes,
        matching: find.textContaining('1'),
      );
      expect(badge, findsOneWidget);
      await tester.tap(likes);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('message-section-private')));
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      final reads = repo.reads;
      await checkHome(tester, active, {InboxSection.likes: 1});
      expect((accountBadge(tester).label as Text).data, '1');
      expect(badge, findsNothing);
      active.value = true;
      await tester.pumpAndSettle();
      expect(accountBadge(tester).isLabelVisible, isFalse);
      expect(badge, findsOneWidget);
      await tester.tap(likes);
      await tester.pumpAndSettle();
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      expect(repo.reads, reads + 1);
      expect(repo.unreadReads, 1);
      expect(repo.homeReads, 2);
      expect(repo.marks + repo.systemMarks, 0);
    });
  }

  testWidgets(
    'returning does not open or acknowledge new system notifications',
    (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      repo.counts = {};
      repo.entries = const [];
      await mountWithAccount(tester, active: active);
      final system = find.byKey(const ValueKey('message-section-system'));
      await tester.tap(system);
      await tester.pumpAndSettle();
      repo.entries = const [systemNotification];
      await checkHome(tester, active, {
        InboxSection.system: 1,
        InboxSection.private: 2,
      });
      active.value = true;
      await tester.pumpAndSettle();
      expect(find.text('系统通知 · 1'), findsOneWidget);
      expect(find.text('系统通知正文'), findsNothing);
      expect(repo.reads, 2);
      expect(repo.systemMarks, 0);
      await tester.tap(system);
      await tester.pumpAndSettle();
      expect(repo.reads, 3);
      expect(repo.systemMarks, 1);
      expect(find.text('系统通知 · 1'), findsNothing);
    },
  );

  testWidgets(
    'private updates preserve the draft and never reload the thread',
    (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      repo.counts = {InboxSection.mentions: 2};
      await mountWithAccount(tester, active: active);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '保留草稿');
      final thread = repo.threadRead;
      final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
      await checkHome(tester, active, {InboxSection.private: 3});
      active.value = true;
      await tester.pump();
      await tester.pump();
      expect(find.text('另一会话'), findsOneWidget);
      expect(repo.reads, 2);
      active.value = false;
      await tester.pump();
      active.value = true;
      await tester.pump();
      pending.complete(
        const MessagePage([conversation], hasMore: true, cursor: '15'),
      );
      await tester.pumpAndSettle();
      expect(repo.reads, 2);
      expect(repo.unreadReads, 1);
      expect(repo.threadRead, same(thread));
      expect(repo.marks, 1);
      expect(find.text('保留草稿'), findsOneWidget);
      expect(find.text('测试私信正文'), findsOneWidget);
      expect(find.text('另一会话'), findsOneWidget);
      expect(find.text('我的 · 2'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('1:2')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('1:2')));
      await tester.pumpAndSettle();
      expect(repo.threadRead, isNot(same(thread)));
      expect(repo.marks, 2);
    },
  );

  testWidgets(
    'a new group badge cannot acknowledge the old conversation body',
    (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      const group = InboxEntry(
        id: '2:4',
        title: '测试群聊',
        text: '',
        sessionType: 2,
        unread: 1,
      );
      repo.entries = [group.copy(read: true)];
      await mountWithAccount(tester, active: active);
      await tester.tap(find.byKey(const ValueKey('2:4')));
      await tester.pumpAndSettle();
      final thread = repo.threadRead;
      repo.entries = const [group];
      await checkHome(tester, active, {InboxSection.private: 1});
      active.value = true;
      await tester.pumpAndSettle();
      expect(repo.reads, 2);
      expect(repo.threadRead, same(thread));
      expect(repo.marks, 0);
      await tester.tap(find.byKey(const ValueKey('2:4')));
      await tester.pumpAndSettle();
      expect(repo.marks, 1);
    },
  );

  testWidgets('a return leaves in-flight list and count reads in charge', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await mountWithAccount(tester, active: active);
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    final counts = repo.unreadPending = Completer<Map<InboxSection, int>>();
    await checkHome(tester, active, {
      InboxSection.private: 1,
      InboxSection.likes: 1,
    });
    scope.invalidate(unreadMessagesProvider);
    final refresh = scope
        .read(messagesControllerProvider.notifier)
        .loadInbox(refresh: true);
    final cancellation = repo.inboxRead;
    active.value = true;
    await tester.pump();
    await tester.pump();
    expect(repo.inboxRead, same(cancellation));
    expect(cancellation?.isCancelled, isFalse);
    pending.complete(const MessagePage([otherConversation], hasMore: false));
    counts.complete({InboxSection.likes: 4});
    await refresh;
    await tester.pumpAndSettle();
    expect(find.text('收到的赞 · 4'), findsOneWidget);
    expect(repo.reads, 2);
    expect(repo.unreadReads, 2);
    expect(repo.marks + repo.systemMarks, 0);
  });

  testWidgets(
    'a previous session cannot supply counts or refresh private rows',
    (tester) async {
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      repo.counts = {};
      await mountWithAccount(tester, active: active);
      await checkHome(tester, active, {
        InboxSection.likes: 1,
        InboxSection.private: 2,
      });
      repo.sessionEpoch++;
      active.value = true;
      await tester.pumpAndSettle();
      expect(find.text('收到的赞 · 1'), findsNothing);
      expect(repo.reads, 1);
      expect(repo.unreadReads, 1);
      expect(repo.marks + repo.systemMarks, 0);
    },
  );

  testWidgets(
    'only entering the visible inbox dismisses the home badge, without writing',
    (tester) async {
      repo.counts = {InboxSection.private: 100, InboxSection.likes: 2};
      final active = ValueNotifier(false);
      addTearDown(active.dispose);
      await mountWithAccount(tester, active: active);
      expect((accountBadge(tester).label as Text).data, '99+');
      active.value = true;
      await tester.pumpAndSettle();
      expect(accountBadge(tester).isLabelVisible, isFalse);
      expect(find.text('收到的赞 · 2'), findsOneWidget);
      expect(find.text('私信 · 100'), findsNothing);
      expect(repo.marks + repo.systemMarks, 0);
      expect(repo.homeReads, 1);
    },
  );

  for (final section in [
    InboxSection.replies,
    InboxSection.mentions,
    InboxSection.likes,
    InboxSection.system,
  ]) {
    testWidgets(
      'tapping ${section.name} dismisses only its local count before the list returns',
      (tester) async {
        repo.counts = {for (final tab in InboxSection.values) tab: 2};
        await mountWithAccount(tester);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(MessagesScreen)),
        );
        final pending = repo.inboxPending =
            Completer<MessagePage<InboxEntry>>();
        await tester.tap(
          find.byKey(ValueKey('message-section-${section.name}')),
        );
        await tester.pump();
        final snapshot = container.read(unreadMessagesProvider).visible!;
        expect(snapshot[section], 0);
        expect(snapshot.total, 6);
        expect(repo.marks + repo.systemMarks, 0);
        pending.complete(
          MessagePage(
            section == InboxSection.system
                ? const [systemNotification]
                : const [],
            hasMore: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(repo.systemMarks, section == InboxSection.system ? 1 : 0);
        expect(repo.unreadReads, 1);
        expect(repo.marks, 0);
        expect(accountBadge(tester).isLabelVisible, isFalse);
      },
    );
  }

  testWidgets('a list completion never erases a newer notification', (
    tester,
  ) async {
    repo.counts = {InboxSection.likes: 1};
    await mountWithAccount(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    await tester.tap(find.byKey(const ValueKey('message-section-likes')));
    await tester.pump();
    repo.counts = {InboxSection.likes: 3};
    container.invalidate(unreadMessagesProvider);
    await tester.pump();
    pending.complete(const MessagePage([], hasMore: false));
    await tester.pumpAndSettle();
    expect(find.text('收到的赞 · 3'), findsOneWidget);
    expect(repo.marks + repo.systemMarks, 0);
  });

  testWidgets('failed likes loading restores only that tab', (tester) async {
    repo.counts = {InboxSection.private: 3, InboxSection.likes: 2};
    await mountWithAccount(tester);
    repo.inboxFailure = const AppFailure(AppFailureKind.network, 'offline');
    await tester.tap(find.byKey(const ValueKey('message-section-likes')));
    await tester.pumpAndSettle();
    expect(find.text('收到的赞 · 2'), findsOneWidget);
    expect(accountBadge(tester).isLabelVisible, isFalse);
    expect(repo.unreadReads, 1);
  });

  testWidgets(
    'refreshing the private list fetches new feed badges, without reopening them',
    (tester) async {
      repo.counts = {InboxSection.likes: 2};
      await mountWithAccount(tester);
      repo.counts = {InboxSection.likes: 4};
      await tester.tap(findMaterialTooltip('更多消息操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新加载消息'));
      await tester.pumpAndSettle();
      expect(find.text('收到的赞 · 4'), findsOneWidget);
      expect(repo.unreadReads, 2);
      expect(repo.marks + repo.systemMarks, 0);
    },
  );

  testWidgets('a hidden private thread is acknowledged only when shown', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await mountWithAccount(tester, active: active);
    final pending = repo.threadPending =
        Completer<MessagePage<PrivateMessage>>();
    await tester.tap(find.text('测试会话'));
    await tester.pump();
    active.value = false;
    await tester.pump();
    pending.complete(const MessagePage([privateMessage], hasMore: false));
    await tester.pumpAndSettle();
    expect(repo.marks, 0);
    active.value = true;
    await tester.pumpAndSettle();
    expect(repo.marks, 1);
    active.value = false;
    await tester.pump();
    active.value = true;
    await tester.pumpAndSettle();
    expect(repo.marks, 1);
  });

  testWidgets(
    'a tapped private row dismisses locally while its receipt is pending',
    (tester) async {
      repo.counts = {InboxSection.private: 3, InboxSection.replies: 2};
      final pending = repo.writePending = Completer<void>();
      await mountWithAccount(tester);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      Badge conversationBadge() => tester.widget<Badge>(
        find.descendant(
          of: find.byKey(const ValueKey('1:2')),
          matching: find.byType(Badge),
        ),
      );
      expect(repo.marks, 1);
      expect(conversationBadge().isLabelVisible, isFalse);
      expect(accountBadge(tester).isLabelVisible, isFalse);
      repo.entries = const [
        InboxEntry(id: '1:2', title: '测试会话', text: '消息摘要', sessionType: 1),
        otherConversation,
      ];
      pending.complete();
      await tester.pumpAndSettle();
      expect(conversationBadge().isLabelVisible, isFalse);
      expect(find.text('私信 · 3'), findsNothing);
      expect(find.text('回复 · 2'), findsOneWidget);
      expect(accountBadge(tester).isLabelVisible, isFalse);
      expect(repo.marks, 1);
    },
  );

  testWidgets(
    'a newly selected unread conversation waits for an in-flight receipt',
    (tester) async {
      repo.entries = const [
        conversation,
        InboxEntry(
          id: '1:3',
          title: '另一会话',
          text: '另一摘要',
          sessionType: 1,
          unread: 2,
        ),
      ];
      final pending = repo.writePending = Completer<void>();
      await mount(tester);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另一会话'));
      await tester.pumpAndSettle();
      expect(repo.marks, 1);
      repo.writePending = null;
      pending.complete();
      await tester.pumpAndSettle();
      expect(repo.lastThread?.id, '1:3');
      expect(repo.marks, 2);
    },
  );

  testWidgets('a failed private ACK warns without replaying on rebuild', (
    tester,
  ) async {
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    await mountWithAccount(tester);
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    expect(repo.marks, 1);
    expect(find.textContaining('尚未确认'), findsOneWidget);
    expect(find.text('私信 · 3'), findsNothing);
    expect(accountBadge(tester).isLabelVisible, isFalse);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(MessagesScreen)),
    );
    container.invalidate(unreadMessagesProvider);
    await tester.pumpAndSettle();
    expect(repo.marks, 1);
    repo.writeFailure = null;
    await tester.tap(findMaterialTooltip('聊天设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新加载会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(repo.marks, 2);
    expect(accountBadge(tester).isLabelVisible, isFalse);
  });

  testWidgets(
    'switching conversations ignores a late thread before automatic read',
    (tester) async {
      final pending = repo.threadPending =
          Completer<MessagePage<PrivateMessage>>();
      await mount(tester);
      await tester.tap(find.text('测试会话'));
      await tester.pump();
      repo.threadPending = null;
      await tester.tap(find.text('另一会话'));
      await tester.pumpAndSettle();
      pending.complete(const MessagePage([privateMessage], hasMore: false));
      await tester.pumpAndSettle();
      expect(repo.lastThread?.id, otherConversation.id);
      expect(repo.marks, 1);
      expect(repo.lastMarked?.id, otherConversation.id);
    },
  );

  testWidgets('hidden system list waits until visible before acknowledging', (
    tester,
  ) async {
    final active = ValueNotifier(true);
    addTearDown(active.dispose);
    await mountWithAccount(tester, active: active);
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    await tester.tap(find.byKey(const ValueKey('message-section-system')));
    await tester.pump();
    active.value = false;
    await tester.pump();
    pending.complete(const MessagePage([systemNotification], hasMore: false));
    await tester.pumpAndSettle();
    expect(repo.systemMarks, 0);
    active.value = true;
    await tester.pumpAndSettle();
    expect(repo.systemMarks, 1);
    active.value = false;
    await tester.pump();
    active.value = true;
    await tester.pumpAndSettle();
    expect(repo.systemMarks, 1);
  });

  testWidgets(
    'failed automatic read keeps unread badge and offers refresh guidance',
    (tester) async {
      repo.counts = {InboxSection.system: 2};
      repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
      await mountWithAccount(tester);
      repo.entries = const [systemNotification];
      await tester.tap(find.byKey(const ValueKey('message-section-system')));
      await tester.pumpAndSettle();
      expect(repo.systemMarks, 1);
      expect(find.textContaining('尚未确认'), findsOneWidget);
      expect(find.text('系统通知 · 2'), findsOneWidget);
      await tester.pump();
      expect(repo.systemMarks, 1);
    },
  );

  testWidgets(
    'narrow shortcuts navigate to a category and return without writes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await mount(tester, scale: 2, platform: TargetPlatform.windows);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(MessagesScreen)),
      );
      expect(find.byKey(const ValueKey('message-shortcuts')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('message-section-system')));
      await tester.pumpAndSettle();
      expect(
        scope.read(messagesControllerProvider).section,
        InboxSection.system,
      );
      await tester.tap(findMaterialTooltip('返回消息首页'));
      await tester.pumpAndSettle();
      expect(
        scope.read(messagesControllerProvider).section,
        InboxSection.private,
      );
      expect(repo.sends + repo.marks, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'wide inbox acknowledges a displayed conversation automatically',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await mount(tester);
      expect(find.byKey(const ValueKey('message-sidebar')), findsOneWidget);
      expect(find.text('回复我的'), findsOneWidget);
      expect(find.text('@我的'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('message-section-replies')),
          matching: find.byIcon(Icons.reply_rounded),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('message-section-mentions')),
          matching: find.byIcon(Icons.alternate_email_rounded),
        ),
        findsOneWidget,
      );
      expect(find.text('系统通知'), findsOneWidget);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      expect(find.text('测试私信正文'), findsOneWidget);
      expect(find.text('另一会话'), findsOneWidget);
      expect(repo.marks, 1);
      await tester.tap(findMaterialTooltip('聊天设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('标为已读'));
      await tester.pumpAndSettle();
      expect(repo.marks, 2);
    },
  );
  testWidgets(
    'narrow high text scale switches back to inbox without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(375, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await mount(tester, scale: 2);
      await tester.tap(find.text('测试会话'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(findMaterialTooltip('返回会话列表'));
      await tester.pumpAndSettle();
      expect(find.text('另一会话'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('failed send retains draft and reports uncertain outcome', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    await tester.enterText(find.byType(TextField), '保留的草稿');
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(find.text('保留的草稿'), findsOneWidget);
    expect(repo.sends, 1);
    expect(find.textContaining('尚未确认'), findsOneWidget);
  });
  testWidgets('logout removes private contents and drafts', (tester) async {
    await mount(tester);
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '私有草稿');
    repo.accountScope = 'guest';
    repo.sessionEpoch++;
    auth.emit(const AuthState());
    await tester.pumpAndSettle();
    expect(find.text('测试私信正文'), findsNothing);
    expect(find.text('私有草稿'), findsNothing);
    expect(find.text('登录后查看我的消息'), findsOneWidget);
  });
  testWidgets('successful send clears draft across a conversation switch', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await mount(tester);
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    repo.writePending = Completer<void>();
    await tester.enterText(find.byType(TextField), '发送期间的草稿');
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另一会话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试会话'));
    await tester.pumpAndSettle();
    expect(find.text('发送期间的草稿'), findsOneWidget);
    repo.writePending?.complete();
    await tester.pumpAndSettle();
    expect(find.text('发送期间的草稿'), findsNothing);
    expect(repo.sends, 1);
  });
}
