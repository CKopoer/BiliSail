import 'dart:async';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/user.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/messages/application/messages_controller.dart';
import 'package:bilisail/features/messages/domain/message_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'message_fakes.dart';

void main() {
  late MessageRepositoryFake repo;
  late AuthFake auth;
  late ProviderContainer container;
  late MessagesController controller;
  MessagesState state() => container.read(messagesControllerProvider);
  Future<void> flush() => Future<void>.delayed(Duration.zero);
  setUp(() async {
    repo = MessageRepositoryFake();
    auth = AuthFake();
    container = ProviderContainer(
      overrides: [
        messageRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(auth),
      ],
    );
    container.listen(messagesControllerProvider, (_, _) {});
    controller = container.read(messagesControllerProvider.notifier);
    await flush();
  });
  tearDown(() async {
    container.dispose();
    await auth.stream.close();
  });
  PrivateMessage sent({
    String sender = '1',
    String? key = '9007199254740993123',
    Duration age = Duration.zero,
  }) => PrivateMessage(
    id: '999',
    sequence: '999',
    messageKey: key,
    senderId: UserId(sender),
    time: DateTime.now().subtract(age),
    type: 7,
    kind: MessageContentKind.share,
    text: '原文',
    title: '原卡片',
    targetUrl: Uri.https('www.bilibili.com', '/video/av1'),
    imageUrl: Uri.https('i0.hdslb.com', '/image.jpg'),
    cards: const [MessageCard(title: '卡片')],
  );
  test(
    'recall removes all payload, preserves the cursor and resists stale pages',
    () async {
      final item = sent();
      repo.messages = [item];
      controller.selectConversation(conversation);
      await flush();
      final write = repo.writePending = Completer<void>();
      final first = controller.recall(item);
      expect(await controller.recall(item), isFalse);
      expect(state().thread.items.single.title, '原卡片');
      write.complete();
      expect(await first, isTrue);
      await flush();
      expect(repo.recalls, ['9007199254740993123']);
      expect(state().inbox.items.first.text, '消息已撤回');
      expect(state().thread.cursor, '10');
      await controller.loadThread(refresh: true);
      final row = state().thread.items.single;
      expect(row.kind, MessageContentKind.withdrawn);
      expect(row.sequence, '999');
      expect(row.text, '消息已撤回');
      expect(row.title, isEmpty);
      expect(row.cards, isEmpty);
      expect(row.imageUrl, isNull);
      expect(row.targetUrl, isNull);
      expect(row.messageKey, isNull);
      expect(await controller.recall(row), isFalse);
      expect(await controller.recall(item), isFalse);
      expect(repo.recalls, hasLength(1));
    },
  );
  test(
    'recall requires the current account, row, eligible time and conversation',
    () async {
      for (final item in [
        sent(sender: '2'),
        sent(key: null),
        sent(age: const Duration(minutes: 2)),
        sent(age: const Duration(seconds: -1)),
      ]) {
        repo.messages = [item];
        controller.selectConversation(conversation);
        await flush();
        expect(await controller.recall(item), isFalse);
      }
      final message = sent();
      repo.messages = [message];
      controller.selectConversation(
        const InboxEntry(
          id: '2:2',
          sessionType: 2,
          userId: UserId('2'),
          title: '群',
          text: '',
        ),
      );
      await flush();
      expect(await controller.recall(message), isFalse);
      controller.selectConversation(conversation);
      await flush();
      expect(await controller.recall(sent()), isFalse);
      repo.sessionEpoch++;
      expect(await controller.recall(message), isFalse);
      expect(repo.recalls, isEmpty);
    },
  );
  test('an uncertain recall is never replayed and cannot replace another conversation', () async {
    final message = sent();
    repo.messages = [message];
    controller.selectConversation(conversation);
    await flush();
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    expect(await controller.recall(message), isFalse);
    expect(repo.recalls, hasLength(1));
    expect(state().writeMessage, contains('核对'));
    expect(state().thread.items.single, same(message));
    repo.writeFailure = null;
    final pending = repo.writePending = Completer<void>();
    final result = controller.recall(message);
    repo.messages = [sent(sender: '3', key: '5')];
    controller.selectConversation(otherConversation);
    await flush();
    pending.complete();
    expect(await result, isTrue);
    expect(state().thread.items.single.messageKey, '5');
    expect(state().writeMessage, isNull);
  });
  test('loading inbox/thread waits for visible-page acknowledgement', () async {
    expect(state().inbox.items, hasLength(2));
    controller.selectConversation(conversation);
    await flush();
    expect(state().thread.items.single.text, '测试私信正文');
    expect(repo.sends + repo.marks, 0);
  });
  test(
    'profile entry reuses a known conversation and returns to private',
    () async {
      controller.selectSection(InboxSection.replies);
      await flush();
      expect(controller.openUserConversation(const UserId('2')), isTrue);
      await flush();
      expect(state().section, InboxSection.private);
      expect(state().selected, conversation);
      expect(repo.lastThread?.userId, const UserId('2'));
      expect(repo.sends + repo.marks, 0);
    },
  );
  test(
    'new profile conversation opens and sends once to its decimal UID',
    () async {
      const id = UserId('3493276401272849');
      expect(controller.openUserConversation(id, name: '新会话用户'), isTrue);
      await flush();
      expect(state().selected?.title, '新会话用户');
      expect(state().selected?.canSend, isTrue);
      expect(repo.lastThread?.id, '1:${id.value}');
      expect(repo.sends + repo.marks, 0);
      expect(await controller.send('测试'), isTrue);
      expect(repo.lastSend?.userId, id);
      expect(repo.sends, 1);
    },
  );
  test(
    'invalid, own, guest and mismatched account targets cannot open',
    () async {
      expect(controller.openUserConversation(const UserId('0')), isFalse);
      expect(controller.openUserConversation(const UserId('1')), isFalse);
      repo.accountScope = 'user:9';
      expect(controller.openUserConversation(const UserId('2')), isFalse);
      auth.emit(const AuthState());
      await flush();
      expect(controller.openUserConversation(const UserId('2')), isFalse);
      expect(state().selected, isNull);
      expect(repo.sends + repo.marks, 0);
    },
  );
  test(
    'late inbox updates reconcile system restrictions for profile target',
    () async {
      final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
      final read = controller.loadInbox(refresh: true);
      controller.openUserConversation(const UserId('2'), name: '临时名称');
      await flush();
      pending.complete(
        const MessagePage([
          InboxEntry(
            id: '1:2',
            title: '系统账号',
            text: '',
            userId: UserId('2'),
            sessionType: 1,
            system: true,
          ),
        ], hasMore: false),
      );
      await read;
      expect(state().selected?.title, '系统账号');
      expect(state().selected?.canSend, isFalse);
      expect(await controller.send('不得发送'), isFalse);
      expect(repo.sends + repo.marks, 0);
    },
  );
  test('repeated refreshes keep one pending inbox read', () async {
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    final old = controller.loadInbox();
    final read = repo.inboxRead;
    final reads = repo.reads;
    await controller.loadInbox(refresh: true);
    await controller.refresh();
    expect(read?.isCancelled, isFalse);
    expect(repo.reads, reads);
    pending.complete(const MessagePage([conversation], hasMore: false));
    await old;
    expect(state().inbox.items, contains(conversation));
  });
  test('repeated thread refreshes keep the active conversation read', () async {
    final pending = repo.threadPending =
        Completer<MessagePage<PrivateMessage>>();
    controller.selectConversation(conversation);
    final read = repo.threadRead;
    await controller.loadThread(refresh: true);
    await controller.refresh();
    expect(repo.threadRead, same(read));
    expect(read?.isCancelled, isFalse);
    pending.complete(const MessagePage([privateMessage], hasMore: false));
    await flush();
    expect(state().thread.items, [privateMessage]);
  });
  test('a confirmed send replaces reads started before the write', () async {
    final pending = repo.threadPending =
        Completer<MessagePage<PrivateMessage>>();
    controller.selectConversation(conversation);
    final read = repo.threadRead;
    repo.threadPending = null;
    final sent = PrivateMessage(
      id: '2',
      sequence: '2',
      senderId: const UserId('1'),
      text: '新消息',
      type: 1,
    );
    repo.messages = [privateMessage, sent];
    expect(await controller.send('新消息'), isTrue);
    await flush();
    expect(read?.isCancelled, isTrue);
    expect(state().thread.items, [privateMessage, sent]);
    pending.complete(const MessagePage([privateMessage], hasMore: false));
    await flush();
    expect(state().thread.items, [privateMessage, sent]);
  });
  test(
    'failed inbox refresh does not fan out to unread and thread reads',
    () async {
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      controller.selectConversation(conversation);
      await flush();
      final threadRead = repo.threadRead;
      final unreadReads = repo.unreadReads;
      repo.inboxFailure = const AppFailure(AppFailureKind.rateLimited, '限流');
      await controller.refresh();
      await flush();
      expect(state().inbox.error, '限流');
      expect(repo.unreadReads, unreadReads);
      expect(repo.threadRead, same(threadRead));
    },
  );
  test('a superseded refresh cannot refresh badges after returning to the same category', () async {
    container.listen(unreadMessagesProvider, (_, _) {});
    await container.read(unreadMessagesProvider.future);
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    final refresh = controller.refresh();
    repo.inboxPending = null;
    controller.selectSection(InboxSection.replies);
    await flush();
    controller.selectSection(InboxSection.private);
    await flush();
    final unreadReads = repo.unreadReads;
    pending.complete(const MessagePage([conversation], hasMore: false));
    await refresh;
    await flush();
    expect(repo.unreadReads, unreadReads);
  });
  test('category selection isolates old inbox responses', () async {
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    final old = controller.loadInbox(refresh: true);
    repo.inboxPending = null;
    repo.entries = [];
    controller.selectSection(InboxSection.replies);
    await flush();
    pending.complete(const MessagePage([conversation], hasMore: false));
    await old;
    expect(state().section, InboxSection.replies);
    expect(state().inbox.items, isEmpty);
  });
  test('conversation selection cancels and isolates previous thread', () async {
    final pending = repo.threadPending =
        Completer<MessagePage<PrivateMessage>>();
    controller.selectConversation(conversation);
    final read = repo.threadRead;
    repo.threadPending = null;
    repo.messages = [];
    controller.selectConversation(otherConversation);
    await flush();
    pending.complete(const MessagePage([privateMessage], hasMore: false));
    await flush();
    expect(read?.isCancelled, true);
    expect(state().selected?.id, otherConversation.id);
    expect(state().thread.items, isEmpty);
  });
  test('logout cancels pending send and clears private state', () async {
    controller.selectConversation(conversation);
    await flush();
    final pending = repo.writePending = Completer<void>();
    final send = controller.send('草稿');
    final read = repo.writeRead;
    repo.accountScope = 'guest';
    repo.sessionEpoch++;
    auth.emit(const AuthState());
    await flush();
    pending.complete();
    expect(await send, false);
    expect(read?.isCancelled, true);
    expect(state().inbox.items, isEmpty);
    expect(state().thread.items, isEmpty);
    expect(state().selected, isNull);
  });
  test('same user with a new epoch rejects old reads', () async {
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    final old = controller.loadInbox(refresh: true);
    repo.sessionEpoch++;
    pending.complete(const MessagePage([otherConversation], hasMore: false));
    await old;
    expect(state().inbox.items, isEmpty);
  });
  test(
    'duplicate send clicks collapse; uncertain outcomes never replay',
    () async {
      controller.selectConversation(conversation);
      await flush();
      final pending = repo.writePending = Completer<void>();
      final send = controller.send('中文 & + %');
      expect(await controller.send('duplicate'), false);
      pending.completeError(
        const AppFailure(AppFailureKind.timeout, 'timeout'),
      );
      expect(await send, false);
      expect(repo.sends, 1);
      expect(repo.lastText, '中文 & + %');
      expect(state().writeMessage, contains('尚未确认'));
    },
  );
  test('acknowledgement uses only displayed newest sequence', () async {
    controller.selectConversation(conversation);
    await flush();
    expect(await controller.markRead(), true);
    expect(repo.lastAck, '1');
    expect(repo.marks, 1);
  });
  test(
    'automatic acknowledgement waits for a loaded thread and runs once',
    () async {
      final pending = repo.threadPending =
          Completer<MessagePage<PrivateMessage>>();
      controller.selectConversation(conversation);
      expect(await controller.markRead(automatic: true), isFalse);
      pending.complete(const MessagePage([privateMessage], hasMore: false));
      await flush();
      expect(await controller.markRead(automatic: true), isTrue);
      await flush();
      expect(repo.lastAck, privateMessage.sequence);
      expect(repo.marks, 1);
      expect(state().writeMessage, isNull);
      expect(await controller.markRead(automatic: true), isFalse);
      expect(repo.marks, 1);
    },
  );
  test('a native session without a badge still confirms the displayed sequence once', () async {
    container.listen(unreadMessagesProvider, (_, _) {});
    await container.read(unreadMessagesProvider.future);
    controller.selectConversation(otherConversation);
    await flush();
    expect(await controller.markRead(automatic: true), isTrue);
    expect(await controller.markRead(automatic: true), isFalse);
    expect(repo.marks, 1);
    expect(repo.unreadReads, 1);
  });
  test('older private history cannot replay an uncertain receipt', () async {
    controller.selectConversation(conversation);
    await flush();
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    expect(await controller.markRead(automatic: true), isFalse);
    repo.messages = const [
      PrivateMessage(
        id: '0',
        sequence: '0',
        senderId: UserId('2'),
        text: '更早的正文',
        type: 1,
      ),
    ];
    repo.writeFailure = null;
    await controller.loadThread();
    expect(state().thread.items, hasLength(2));
    expect(await controller.markRead(automatic: true), isFalse);
    expect(repo.marks, 1);
    expect(repo.lastAck, privateMessage.sequence);
  });
  test(
    'empty and failed threads preserve unread state without acknowledgements',
    () async {
      repo.threadFailure = const AppFailure(AppFailureKind.network, 'offline');
      controller.selectConversation(conversation);
      await flush();
      expect(state().thread.error, 'offline');
      expect(await controller.markRead(automatic: true), isFalse);
      repo.threadFailure = null;
      repo.messages = [];
      await controller.loadThread(refresh: true);
      expect(await controller.markRead(automatic: true), isFalse);
      expect(repo.marks, 0);
      expect(repo.counts[InboxSection.private], 3);
    },
  );
  test('uncertain automatic acknowledgements wait for a new thread load before retrying', () async {
    controller.selectConversation(conversation);
    await flush();
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    expect(await controller.markRead(automatic: true), isFalse);
    expect(state().writeMessage, contains('尚未确认'));
    expect(await controller.markRead(automatic: true), isFalse);
    expect(repo.marks, 1);
    expect(repo.counts[InboxSection.private], 3);
    repo.writeFailure = null;
    await controller.loadThread(refresh: true);
    expect(await controller.markRead(automatic: true), isTrue);
    expect(repo.marks, 2);
  });
  test(
    'a loaded thread from an earlier epoch cannot be acknowledged',
    () async {
      controller.selectConversation(conversation);
      await flush();
      repo.sessionEpoch++;
      expect(await controller.markRead(automatic: true), isFalse);
      expect(await controller.markRead(), isFalse);
      expect(repo.marks, 0);
    },
  );
  test('account changes cancel automatic acknowledgements and reject late completion', () async {
    controller.selectConversation(conversation);
    await flush();
    final pending = repo.writePending = Completer<void>();
    final write = controller.markRead(automatic: true);
    final cancellation = repo.writeRead;
    repo.accountScope = 'guest';
    repo.sessionEpoch++;
    auth.emit(const AuthState());
    await flush();
    final reads = repo.reads;
    pending.complete();
    expect(await write, isFalse);
    expect(cancellation?.isCancelled, isTrue);
    expect(state().selected, isNull);
    expect(state().writeMessage, isNull);
    expect(repo.reads, reads);
  });
  test(
    'home and inbox have separate snapshots, including a late home response',
    () async {
      final pending = repo.homePending = Completer<InboxUnread>();
      repo.counts = {InboxSection.private: 3, InboxSection.replies: 2};
      container.listen(homeMessageCountProvider, (_, _) {});
      container.listen(unreadMessagesProvider, (_, _) {});
      expect((await container.read(unreadMessagesProvider.future)).total, 2);
      container.read(inboxVisitProvider.notifier).opened();
      expect(await container.read(homeMessageCountProvider.future), 0);
      pending.complete(InboxUnread(repo.counts));
      await flush();
      expect(await container.refresh(homeMessageCountProvider.future), 0);
      expect(repo.homeReads, 1);
      expect((await container.read(unreadMessagesProvider.future)).total, 2);
      expect(repo.marks + repo.systemMarks, 0);
      repo.homePending = null;
      repo.counts = {InboxSection.private: 7};
      repo.accountScope = 'user:9';
      auth.emit(const AuthState(status: AuthStatus.signedIn, mid: '9'));
      await flush();
      expect(await container.read(homeMessageCountProvider.future), 7);
      expect(repo.homeReads, 2);
    },
  );
  test('the single built-in chat hint never advances the cursor', () async {
    repo.messages = const [
      PrivateMessage(
        id: '1',
        sequence: '12',
        senderId: UserId('2'),
        text: '提示',
        type: 18,
        isChatHint: true,
      ),
    ];
    controller.selectConversation(conversation);
    await flush();
    expect(await controller.markRead(automatic: true), isFalse);
    expect(repo.marks, 0);
  });
  test(
    'system acknowledgement selects exact newest loaded cursor once',
    () async {
      repo.entries = const [
        InboxEntry(
          id: '11',
          title: '旧通知',
          text: '',
          system: true,
          readCursor: '1705288500000000000',
        ),
        systemNotification,
      ];
      controller.selectSection(InboxSection.system);
      await flush();
      expect(repo.systemMarks, 0);
      final pending = repo.writePending = Completer<void>();
      final write = controller.markSystemNotificationsRead();
      expect(await controller.markSystemNotificationsRead(), isFalse);
      pending.complete();
      expect(await write, isTrue);
      expect(repo.lastSystemCursor, systemNotification.readCursor);
      expect(await controller.markSystemNotificationsRead(), isFalse);
      expect(repo.systemMarks, 1);
    },
  );
  test('a failed list restores its own badge without restoring another opened category', () async {
    repo.counts = {InboxSection.likes: 3, InboxSection.mentions: 2};
    container.listen(unreadMessagesProvider, (_, _) {});
    await container.read(unreadMessagesProvider.future);
    controller.selectSection(InboxSection.mentions);
    await flush();
    final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
    controller.selectSection(InboxSection.likes);
    expect(container.read(unreadMessagesProvider).visible?.total, 0);
    pending.completeError(const AppFailure(AppFailureKind.network, 'offline'));
    await flush();
    expect(container.read(unreadMessagesProvider).visible?.total, 3);
    expect(repo.unreadReads, 1);
  });
  test(
    'a late failed visit cannot roll back a newer server snapshot',
    () async {
      repo.counts = {InboxSection.likes: 3};
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      final pending = repo.inboxPending = Completer<MessagePage<InboxEntry>>();
      controller.selectSection(InboxSection.likes);
      repo.counts = {InboxSection.likes: 5};
      await container.refresh(unreadMessagesProvider.future);
      pending.completeError(
        const AppFailure(AppFailureKind.network, 'offline'),
      );
      await flush();
      expect(container.read(unreadMessagesProvider).visible?.total, 5);
      expect(repo.marks + repo.systemMarks, 0);
    },
  );
  test(
    'likes clear shared unread state without changing other categories',
    () async {
      repo.counts = {InboxSection.private: 3, InboxSection.likes: 2};
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      final page = ProviderContainer(
        parent: container,
        overrides: [
          messagesControllerProvider.overrideWith(MessagesController.new),
        ],
      );
      addTearDown(page.dispose);
      page.listen(messagesControllerProvider, (_, _) {});
      await flush();
      page
          .read(messagesControllerProvider.notifier)
          .selectSection(InboxSection.likes);
      await flush();
      expect((await container.read(unreadMessagesProvider.future)).counts, {
        InboxSection.likes: 0,
      });
      expect(repo.counts[InboxSection.likes], 2);
      expect(repo.unreadReads, 1);
    },
  );
  test(
    'likes reconcile an initial unread request that finishes after the list',
    () async {
      final pending = repo.unreadPending = Completer<Map<InboxSection, int>>();
      container.listen(unreadMessagesProvider, (_, _) {});
      controller.selectSection(InboxSection.likes);
      await flush();
      expect(state().inbox.loading, isFalse);
      pending.complete(const {InboxSection.private: 3, InboxSection.likes: 2});
      await flush();
      expect((await container.read(unreadMessagesProvider.future)).counts, {
        InboxSection.likes: 0,
      });
      expect(repo.unreadReads, 1);
    },
  );
  test(
    'new likes after a shared unread refresh can be marked read again',
    () async {
      repo.counts = {InboxSection.likes: 2};
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      controller.selectSection(InboxSection.likes);
      await flush();
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.likes],
        0,
      );
      controller.selectSection(InboxSection.private);
      await flush();
      repo.counts[InboxSection.likes] = 1;
      container.invalidate(unreadMessagesProvider);
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.likes],
        1,
      );
      controller.selectSection(InboxSection.likes);
      await flush();
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.likes],
        0,
      );
      expect(repo.unreadReads, 2);
    },
  );
  test(
    'an old account unread response cannot mark current likes read',
    () async {
      final pending = repo.unreadPending = Completer<Map<InboxSection, int>>();
      container.listen(unreadMessagesProvider, (_, _) {});
      controller.selectSection(InboxSection.likes);
      await flush();
      repo.unreadPending = null;
      repo.accountScope = 'user:9';
      repo.sessionEpoch++;
      repo.counts = {InboxSection.likes: 4};
      auth.emit(const AuthState(status: AuthStatus.signedIn, mid: '9'));
      await flush();
      pending.complete(const {InboxSection.likes: 2});
      await flush();
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.likes],
        4,
      );
    },
  );
  test(
    'a pending unread snapshot is reconciled after notifications are read',
    () async {
      final pending = repo.unreadPending = Completer<Map<InboxSection, int>>();
      container.listen(unreadMessagesProvider, (_, _) {});
      controller.selectSection(InboxSection.replies);
      await flush();
      expect(state().inbox.loading, isFalse);
      expect(repo.unreadReads, 1);
      repo.unreadPending = null;
      pending.complete(const {InboxSection.replies: 2});
      await flush();
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.replies],
        0,
      );
      expect(repo.unreadReads, 1);
    },
  );
  test(
    'rapid tab switches reconcile a shared unread snapshot only once',
    () async {
      final pending = repo.unreadPending = Completer<Map<InboxSection, int>>();
      container.listen(unreadMessagesProvider, (_, _) {});
      controller.selectSection(InboxSection.replies);
      await flush();
      controller.selectSection(InboxSection.private);
      await flush();
      controller.selectSection(InboxSection.replies);
      await flush();
      repo.unreadPending = null;
      pending.complete(const {InboxSection.replies: 2});
      await flush();
      await container.read(unreadMessagesProvider.future);
      expect(repo.unreadReads, 1);
    },
  );
  test(
    'new unread counts after a previous read can trigger reconciliation again',
    () async {
      repo.counts = {InboxSection.replies: 2};
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      controller.selectSection(InboxSection.replies);
      await flush();
      await container.read(unreadMessagesProvider.future);
      expect(repo.unreadReads, 1);
      controller.selectSection(InboxSection.private);
      await flush();
      repo.counts[InboxSection.replies] = 1;
      container.invalidate(unreadMessagesProvider);
      await container.read(unreadMessagesProvider.future);
      controller.selectSection(InboxSection.replies);
      await flush();
      expect(
        (await container.read(
          unreadMessagesProvider.future,
        ))[InboxSection.replies],
        0,
      );
      expect(repo.unreadReads, 2);
    },
  );
  test(
    'failed and empty notification reads do not refresh a positive badge',
    () async {
      repo.counts = {InboxSection.replies: 2, InboxSection.mentions: 1};
      container.listen(unreadMessagesProvider, (_, _) {});
      await container.read(unreadMessagesProvider.future);
      repo.inboxFailure = const AppFailure(AppFailureKind.network, 'offline');
      controller.selectSection(InboxSection.replies);
      await flush();
      expect(state().inbox.error, isNotNull);
      expect(repo.unreadReads, 1);
      repo.inboxFailure = null;
      repo.entries = [];
      controller.selectSection(InboxSection.mentions);
      await flush();
      expect(state().inbox.items, isEmpty);
      expect(repo.unreadReads, 1);
    },
  );
  test(
    'unavailable unread counts do not block lists or cause refresh retries',
    () async {
      repo.unreadFailure = const AppFailure(AppFailureKind.network, 'offline');
      container.listen(unreadMessagesProvider, (_, _) {});
      controller.selectSection(InboxSection.replies);
      await flush();
      expect(state().inbox.items, isNotEmpty);
      expect(state().inbox.error, isNull);
      expect(container.read(unreadMessagesProvider).hasError, isTrue);
      expect(repo.unreadReads, 1);
    },
  );
  test('sending or acknowledging an already-read conversation does not refresh counts', () async {
    container.listen(unreadMessagesProvider, (_, _) {});
    await container.read(unreadMessagesProvider.future);
    controller.selectConversation(otherConversation);
    await flush();
    expect(await controller.send('测试'), isTrue);
    await flush();
    expect(repo.unreadReads, 1);
    expect(await controller.markRead(), isTrue);
    await flush();
    expect(repo.unreadReads, 1);
  });
  for (final timeout in [false, true]) {
    test(
      'older system pages never replay the newest receipt (timeout=$timeout)',
      () async {
        repo.entries = const [systemNotification];
        controller.selectSection(InboxSection.system);
        await flush();
        if (timeout) {
          repo.writeFailure = const AppFailure(
            AppFailureKind.timeout,
            'timeout',
          );
        }
        expect(await controller.markSystemNotificationsRead(), !timeout);
        repo.writeFailure = null;
        repo.entries = const [
          InboxEntry(
            id: '9',
            title: '旧通知',
            text: '',
            system: true,
            readCursor: '1705288500000000000',
          ),
        ];
        repo.cursor = '9';
        await controller.loadInbox();
        expect(state().inbox.items, hasLength(2));
        expect(await controller.markSystemNotificationsRead(), isFalse);
        expect(repo.systemMarks, 1);
        repo.entries = const [systemNotification];
        await controller.refresh();
        expect(await controller.markSystemNotificationsRead(), isTrue);
        expect(repo.systemMarks, 2);
      },
    );
  }

  test('failed system acknowledgement is not replayed by rebuilds', () async {
    repo.entries = const [systemNotification];
    repo.counts = {InboxSection.system: 2};
    container.listen(unreadMessagesProvider, (_, _) {});
    await container.read(unreadMessagesProvider.future);
    controller.selectSection(InboxSection.system);
    await flush();
    repo.writeFailure = const AppFailure(AppFailureKind.timeout, 'timeout');
    expect(await controller.markSystemNotificationsRead(), isFalse);
    expect(state().writeMessage, contains('尚未确认'));
    expect(await controller.markSystemNotificationsRead(), isFalse);
    expect(repo.systemMarks, 1);
    expect(
      (await container.read(
        unreadMessagesProvider.future,
      ))[InboxSection.system],
      2,
    );
    repo.writeFailure = null;
    await controller.refresh();
    expect(await controller.markSystemNotificationsRead(), isTrue);
    expect(
      (await container.read(
        unreadMessagesProvider.future,
      ))[InboxSection.system],
      0,
    );
  });
  test(
    'system read rejects empty, missing cursor, loading and failed lists',
    () async {
      repo.entries = [];
      controller.selectSection(InboxSection.system);
      expect(await controller.markSystemNotificationsRead(), isFalse);
      await flush();
      expect(await controller.markSystemNotificationsRead(), isFalse);
      repo.entries = const [
        InboxEntry(id: '10', title: '通知', text: '', system: true),
      ];
      await controller.refresh();
      expect(await controller.markSystemNotificationsRead(), isFalse);
      repo.entries = const [systemNotification];
      repo.inboxFailure = const AppFailure(AppFailureKind.network, 'offline');
      await controller.refresh();
      expect(await controller.markSystemNotificationsRead(), isFalse);
      expect(repo.systemMarks, 0);
    },
  );
  test(
    'account changes reject system read completion and cancel the write',
    () async {
      repo.entries = const [systemNotification];
      controller.selectSection(InboxSection.system);
      await flush();
      final pending = repo.writePending = Completer<void>();
      final write = controller.markSystemNotificationsRead();
      final cancellation = repo.writeRead;
      repo.accountScope = 'guest';
      repo.sessionEpoch++;
      auth.emit(const AuthState());
      await flush();
      pending.complete();
      expect(await write, isFalse);
      expect(cancellation?.isCancelled, isTrue);
      expect(state().writeMessage, isNull);
      expect(state().inbox.items, isEmpty);
    },
  );
  test(
    'system read does not acknowledge a list from an earlier epoch',
    () async {
      repo.entries = const [systemNotification];
      controller.selectSection(InboxSection.system);
      await flush();
      repo.sessionEpoch++;
      expect(await controller.markSystemNotificationsRead(), isFalse);
      expect(repo.systemMarks, 0);
    },
  );
  test(
    'system conversations cannot send and invalid drafts stay local',
    () async {
      const system = InboxEntry(
        id: 'sys',
        title: '系统',
        text: '',
        system: true,
        sessionType: 1,
      );
      controller.selectConversation(system);
      await flush();
      expect(await controller.send('text'), false);
      controller.selectConversation(conversation);
      await flush();
      expect(await controller.send(' '), false);
      expect(await controller.send('啊' * 1001), false);
      expect(repo.sends, 0);
    },
  );
  test(
    'pagination deduplicates, caps at 500 and stops stationary cursor',
    () async {
      await controller.loadInbox();
      expect(state().inbox.items, hasLength(2));
      expect(state().inbox.hasMore, false);
      repo.entries = List.generate(
        501,
        (i) => InboxEntry(id: '$i', title: '$i', text: ''),
      );
      await controller.loadInbox(refresh: true);
      expect(state().inbox.items, hasLength(500));
      expect(state().inbox.hasMore, false);
    },
  );
  test('empty pagination stops even if repository claims more', () async {
    repo.entries = [];
    repo.cursor = '20';
    await controller.loadInbox();
    expect(state().inbox.hasMore, false);
  });
  test(
    'thread cap retains newest messages when older page crosses the limit',
    () async {
      repo.messages = List.generate(
        501,
        (i) => PrivateMessage(
          id: '${i + 1}',
          sequence: '${i + 1}',
          senderId: privateMessage.senderId,
          text: '$i',
          type: 1,
        ),
      );
      controller.selectConversation(conversation);
      await flush();
      expect(state().thread.items, hasLength(500));
      expect(state().thread.items.first.sequence, '2');
      expect(state().thread.items.last.sequence, '501');
      expect(state().thread.hasMore, false);
    },
  );
  test('disposing a tab cancels its pending thread', () async {
    final pending = repo.threadPending =
        Completer<MessagePage<PrivateMessage>>();
    controller.selectConversation(conversation);
    final read = repo.threadRead;
    container.dispose();
    pending.complete(const MessagePage([], hasMore: false));
    await flush();
    expect(read?.isCancelled, true);
    // Keep tearDown idempotent by replacing the disposed container.
    container = ProviderContainer();
  });
}
