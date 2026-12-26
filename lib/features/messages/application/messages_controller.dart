import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../../auth/application/auth_controller.dart';
import '../domain/message_repository.dart';
import '../domain/message_management.dart';
import '../domain/message_composer.dart';

final messageRepositoryProvider = Provider<MessageRepository>(
  (ref) => throw UnimplementedError('MessageRepository'),
);

/// Entering the inbox dismisses only the home indicator, never server unread.
final inboxVisitProvider = NotifierProvider<InboxVisit, DateTime?>(
  InboxVisit.new,
);

class InboxVisit extends Notifier<DateTime?> {
  @override
  DateTime? build() {
    ref.watch(authControllerProvider.select((s) => (s.isSignedIn, s.mid)));
    return null;
  }

  void opened() => state = DateTime.now();
}

final homeMessageCountProvider = AsyncNotifierProvider<HomeMessageCount, int>(
  HomeMessageCount.new,
  retry: (_, _) => null,
);

class HomeMessageCount extends AsyncNotifier<int> {
  static const _interval = Duration(minutes: 5);
  DateTime? _checkedAt;
  ({String scope, int epoch, InboxUnread unread})? _pending;

  @override
  Future<int> build() async {
    _pending = null;
    final account = ref.watch(
      authControllerProvider.select((s) => (s.isSignedIn, s.mid)),
    );
    if (!account.$1) return 0;
    final visited = ref.watch(inboxVisitProvider);
    final now = DateTime.now();
    if (visited != null && now.difference(visited) < _interval) {
      _checkedAt = visited;
      return 0;
    }
    _checkedAt = now;
    final cancellation = RequestCancellation();
    ref.onDispose(cancellation.cancel);
    final repository = ref.watch(messageRepositoryProvider);
    final scope = repository.accountScope, epoch = repository.sessionEpoch;
    final unread = await repository.unread(
      home: true,
      cancellation: cancellation,
    );
    // A first visit already loads the inbox. Keep only a later successful
    // breakdown for the retained page, including repeated identical totals.
    if (!cancellation.isCancelled && visited != null && unread.total > 0) {
      _pending = (scope: scope, epoch: epoch, unread: unread);
    }
    return unread.total;
  }

  InboxUnread? _takePending() {
    final pending = _pending;
    _pending = null;
    if (pending == null || state.isLoading || state.hasError) return null;
    final repository = ref.read(messageRepositoryProvider);
    if (pending.scope != repository.accountScope ||
        pending.epoch != repository.sessionEpoch) {
      return null;
    }
    return pending.unread;
  }

  void check({bool retry = false}) {
    final last = _checkedAt;
    if (!state.isLoading &&
        ((retry && state.hasError) ||
            last == null ||
            DateTime.now().difference(last) >= _interval)) {
      ref.invalidateSelf();
    }
  }
}

final unreadMessagesProvider =
    AsyncNotifierProvider.autoDispose<UnreadMessagesController, InboxUnread>(
      UnreadMessagesController.new,
      retry: (_, _) => null,
    );

extension VisibleUnread on AsyncValue<InboxUnread> {
  // Never project the previous account or an in-flight refresh into a badge.
  InboxUnread? get visible => isLoading || hasError ? null : value;
}

class UnreadMessagesController extends AsyncNotifier<InboxUnread> {
  // Each new server snapshot replaces all local dismissals, including those
  // made while a previous request was still loading.
  Map<InboxSection, Object> _opened = {};
  InboxUnread? _source;

  @override
  Future<InboxUnread> build() async {
    final account = ref.watch(
      authControllerProvider.select((s) => (s.isSignedIn, s.mid)),
    );
    final opened = _opened = {};
    _source = null;
    if (!account.$1) return InboxUnread(const {});
    final cancellation = RequestCancellation();
    ref.onDispose(cancellation.cancel);
    final result = await ref
        .watch(messageRepositoryProvider)
        .unread(cancellation: cancellation);
    if (!identical(opened, _opened)) return result;
    _source = result;
    return _visible(result);
  }

  InboxUnread _visible(InboxUnread source) =>
      _opened.keys.fold(source, (counts, section) => counts.clear(section));

  void _applyHomeCounts(InboxUnread home) {
    // Home already fetched all four feed counts together. If only the
    // private subtotal succeeded, leave the existing feed snapshot alone.
    final feed = {...home.counts}..remove(InboxSection.private);
    if (feed.isEmpty || state.isLoading) return;
    _opened = {};
    final source = _source = InboxUnread(feed);
    state = AsyncData(source);
  }

  /// The feed GET itself records the visit. Hide its badge on tap, and
  /// restore it on failure only if this is still the same visit and snapshot.
  void Function() dismiss(InboxSection section) {
    final visit = _opened[section] = Object();
    if (_source case final source?) state = AsyncData(_visible(source));
    return () {
      if (!ref.mounted || _opened[section] != visit) return;
      _opened.remove(section);
      if (_source case final source?) state = AsyncData(_visible(source));
    };
  }
}

final messagesControllerProvider =
    NotifierProvider.autoDispose<MessagesController, MessagesState>(
      MessagesController.new,
    );

final class MessageListState<T> {
  const MessageListState({
    this.items = const [],
    this.cursor,
    this.hasMore = true,
    this.loading = false,
    this.error,
  });
  final List<T> items;
  final String? cursor, error;
  final bool hasMore, loading;

  MessageListState<T> mapItems(T Function(T) transform) => MessageListState(
    items: List.unmodifiable(items.map(transform)),
    cursor: cursor,
    hasMore: hasMore,
    loading: loading,
    error: error,
  );
}

final class MessagesState {
  const MessagesState({
    this.section = InboxSection.private,
    this.inbox = const MessageListState(),
    this.thread = const MessageListState(),
    this.selected,
    this.sending = false,
    this.markingRead = false,
    this.writeMessage,
    this.managementNotice,
    this.managingIds = const {},
    this.canReadAll = false,
    this.supportsManagement = false,
    this.supportsRichComposition = false,
    this.emotePackages = const [],
    this.emotesLoading = false,
    this.emotesMessage,
  });
  final InboxSection section;
  final MessageListState<InboxEntry> inbox;
  final MessageListState<PrivateMessage> thread;
  final InboxEntry? selected;
  final bool sending, markingRead;
  final String? writeMessage;
  final String? managementNotice;
  final Set<String> managingIds;
  final bool supportsManagement, canReadAll;
  final bool supportsRichComposition, emotesLoading;
  final List<MessageEmotePackage> emotePackages;
  final String? emotesMessage;
  MessagesState copy({
    InboxSection? section,
    bool? canReadAll,
    MessageListState<InboxEntry>? inbox,
    MessageListState<PrivateMessage>? thread,
    InboxEntry? selected,
    bool clearSelection = false,
    bool? sending,
    bool? markingRead,
    String? writeMessage,
    bool clearWriteMessage = false,
    String? managementNotice,
    Set<String>? managingIds,
    List<MessageEmotePackage>? emotePackages,
    bool? emotesLoading,
    String? emotesMessage,
    bool clearEmotesMessage = false,
  }) => MessagesState(
    section: section ?? this.section,
    canReadAll: canReadAll ?? this.canReadAll,
    inbox: inbox ?? this.inbox,
    thread: thread ?? this.thread,
    selected: clearSelection ? null : selected ?? this.selected,
    sending: sending ?? this.sending,
    markingRead: markingRead ?? this.markingRead,
    writeMessage: clearWriteMessage ? null : writeMessage ?? this.writeMessage,
    // Only the successful transition emits a notice. Never replay it on copy.
    managementNotice: managementNotice,
    managingIds: managingIds ?? this.managingIds,
    supportsManagement: supportsManagement,
    supportsRichComposition: supportsRichComposition,
    emotePackages: emotePackages ?? this.emotePackages,
    emotesLoading: emotesLoading ?? this.emotesLoading,
    emotesMessage: clearEmotesMessage
        ? null
        : emotesMessage ?? this.emotesMessage,
  );
}

class MessagesController extends Notifier<MessagesState> {
  // A page already in flight may still contain the original payload.
  final _recalled = <(String, String)>{};
  int _generation = 0, _inboxVersion = 0, _threadVersion = 0;
  RequestCancellation? _inboxRead, _threadRead;
  final Set<RequestCancellation> _writes = {};
  BigInt? _systemReadCursor;
  bool _pendingThreadRead = false;
  (String, int)? _inboxAccount;
  (String, int)? _threadAccount;
  void Function()? _restoreSystemBadge;
  int _managementRevision = 0;
  final Map<String, ({int revision, bool? pinned, bool? muted, bool removed})>
  _managementChanges = {};
  final Map<String, int> _privateOrder = {};
  RequestCancellation? _emotesRead;
  int _emoteVersion = 0;
  (String, int)? _emoteAccount;
  final Map<String, Uri> _emoteLookup = {};

  bool get supportsManagement => state.supportsManagement;
  bool get supportsRichComposition => state.supportsRichComposition;

  @override
  MessagesState build() {
    final account = ref.watch(
      authControllerProvider.select((s) => (s.isSignedIn, s.mid)),
    );
    _cancel();
    final generation = ++_generation;
    ref.onDispose(() {
      ++_generation;
      _cancel();
    });
    if (account.$1) {
      Future<void>.microtask(() {
        if (ref.mounted && generation == _generation) loadInbox();
      });
    }
    return MessagesState(
      supportsManagement:
          ref.read(messageRepositoryProvider) is MessageManagementRepository,
      supportsRichComposition:
          ref.read(messageRepositoryProvider) is MessageComposeRepository,
    );
  }

  void _cancel() {
    _recalled.clear();
    _emotesRead?.cancel();
    _emoteAccount = null;
    _emoteLookup.clear();
    ++_emoteVersion;
    _systemReadCursor = null;
    _pendingThreadRead = false;
    _inboxAccount = null;
    _threadAccount = null;
    _restoreSystemBadge = null;
    _managementChanges.clear();
    _privateOrder.clear();
    _managementRevision = 0;
    _inboxRead?.cancel();
    _threadRead?.cancel();
    for (final write in _writes) {
      write.cancel();
    }
    _writes.clear();
    ++_inboxVersion;
    ++_threadVersion;
  }

  bool _current(int generation, String scope, int epoch) =>
      ref.mounted &&
      generation == _generation &&
      ref.read(messageRepositoryProvider).accountScope == scope &&
      ref.read(messageRepositoryProvider).sessionEpoch == epoch;

  String? _error(Object error, {bool write = false}) => error is AppFailure
      ? error.kind == AppFailureKind.cancelled
            ? null
            : write &&
                  (error.kind == AppFailureKind.timeout ||
                      error.kind == AppFailureKind.network)
            ? '操作结果尚未确认，请刷新核对后再决定是否重试'
            : error.message
      : write
      ? '操作未完成，请刷新核对后再重试'
      : '消息加载失败，请重试';

  void selectSection(InboxSection section) {
    if (section == state.section) {
      // A retained category can receive a new badge without reloading its
      // content. Only an explicit tap should open the new notifications.
      if (section != InboxSection.private &&
          ref.read(unreadMessagesProvider).visible?.has(section) == true) {
        unawaited(loadInbox(refresh: true));
      }
      return;
    }
    _inboxRead?.cancel();
    _threadRead?.cancel();
    ++_threadVersion;
    _threadAccount = null;
    state = state.copy(
      section: section,
      canReadAll: false,
      inbox: const MessageListState(),
      thread: const MessageListState(),
      clearSelection: true,
      clearWriteMessage: true,
    );
    unawaited(loadInbox());
  }

  /// A visit never opens a notification feed or reloads the selected thread.
  /// Both can advance read state, even when the request itself is a GET.
  void inboxOpened() {
    final home = ref.exists(homeMessageCountProvider)
        ? ref.read(homeMessageCountProvider.notifier)._takePending()
        : null;
    ref.read(inboxVisitProvider.notifier).opened();
    if (home == null) return;
    ref.read(unreadMessagesProvider.notifier)._applyHomeCounts(home);
    if (home.has(InboxSection.private) &&
        hasCurrentPrivateInbox &&
        !state.inbox.loading) {
      unawaited(_loadInbox(refresh: true, retainPrivate: true));
    }
  }

  Future<void> refresh() async {
    if (state.inbox.loading || state.thread.loading) return;
    final generation = _generation;
    final section = state.section;
    final repository = ref.read(messageRepositoryProvider);
    final scope = repository.accountScope, epoch = repository.sessionEpoch;
    final loading = loadInbox(refresh: true);
    final version = _inboxVersion;
    await loading;
    if (!_current(generation, scope, epoch) ||
        version != _inboxVersion ||
        section != state.section ||
        state.inbox.loading ||
        state.inbox.error != null) {
      return;
    }
    if (section == InboxSection.private) ref.invalidate(unreadMessagesProvider);
    if (state.selected != null) {
      await loadThread(refresh: true);
    }
  }

  Future<void> loadInbox({bool refresh = false}) async {
    if (state.inbox.loading) return;
    await _loadInbox(refresh: refresh);
  }

  Future<void> _loadInbox({
    bool refresh = false,
    bool retainPrivate = false,
  }) async {
    final old = refresh ? const MessageListState<InboxEntry>() : state.inbox;
    final visible = retainPrivate ? state.inbox : old;
    if (!refresh && (old.loading || !old.hasMore)) return;
    final repository = ref.read(messageRepositoryProvider);
    if (repository.accountScope == 'guest') return;
    final generation = _generation, version = ++_inboxVersion;
    final managementRevision = _managementRevision;
    final scope = repository.accountScope,
        epoch = repository.sessionEpoch,
        section = state.section;
    if (section == InboxSection.system && old.cursor == null) {
      _systemReadCursor = null;
    }
    _inboxRead?.cancel();
    final read = _inboxRead = RequestCancellation();
    final restoreBadge = old.cursor == null && section != InboxSection.private
        ? ref.read(unreadMessagesProvider.notifier).dismiss(section)
        : null;
    if (section == InboxSection.system && old.cursor == null) {
      _restoreSystemBadge = restoreBadge;
    }
    state = state.copy(
      canReadAll: old.cursor == null ? false : state.canReadAll,
      inbox: MessageListState(
        items: visible.items,
        cursor: visible.cursor,
        hasMore: visible.hasMore,
        loading: true,
      ),
    );
    try {
      final page = await repository.inbox(
        section,
        cursor: old.cursor,
        cancellation: read,
      );
      if (!_current(generation, scope, epoch) || version != _inboxVersion) {
        return;
      }
      final unique = {
        if (!refresh)
          for (final item in state.inbox.items) item.id: item,
      };
      for (final item in page.items) {
        unique[item.id] = _enrichEntry(item);
      }
      if (section == InboxSection.private) {
        // Keep previously loaded rows below the new first page so the
        // retained list does not collapse or lose its scroll position.
        if (retainPrivate && page.hasMore) {
          for (final item in state.inbox.items) {
            unique.putIfAbsent(item.id, () => item);
          }
        }
        if (refresh) _privateOrder.clear();
        for (final id in unique.keys) {
          if (_privateOrder.length < 500) {
            _privateOrder.putIfAbsent(id, () => _privateOrder.length);
          }
        }
        _applyManagementChanges(unique, managementRevision);
      }
      _inboxAccount = (scope, epoch);
      state = state.copy(
        canReadAll: old.cursor == null ? page.canReadAll : state.canReadAll,
        selected: unique[state.selected?.id],
        inbox: MessageListState(
          items: List.unmodifiable(
            (section == InboxSection.private
                    ? _sortConversations(unique.values)
                    : unique.values)
                .take(500),
          ),
          cursor: page.cursor,
          hasMore:
              page.hasMore &&
              page.items.isNotEmpty &&
              page.cursor != null &&
              page.cursor != old.cursor &&
              unique.length < 500,
        ),
      );
      if (supportsRichComposition &&
          page.items.any(
            (item) => item.text.contains('[') || item.sourceText.contains('['),
          )) {
        unawaited(loadEmotes());
      }
    } catch (error) {
      if (_current(generation, scope, epoch) && version == _inboxVersion) {
        restoreBadge?.call();
        final restored = {for (final item in state.inbox.items) item.id: item};
        if (section == InboxSection.private) {
          _applyManagementChanges(restored, managementRevision);
        }
        state = state.copy(
          inbox: MessageListState(
            items: section == InboxSection.private
                ? List.unmodifiable(_sortConversations(restored.values))
                : old.items,
            cursor: visible.cursor,
            hasMore: visible.hasMore,
            error: _error(error),
          ),
        );
      }
    }
  }

  void selectConversation(InboxEntry entry) {
    if (entry.sessionType == null ||
        (entry.id == state.selected?.id &&
            (!entry.showUnread || state.thread.loading))) {
      return;
    }
    _threadRead?.cancel();
    ++_threadVersion;
    _threadAccount = null;
    state = state.copy(
      selected: entry,
      thread: const MessageListState(),
      clearWriteMessage: true,
    );
    unawaited(loadThread());
    if (supportsRichComposition) unawaited(loadEmotes());
  }

  /// Opening a profile reuses a conversation or creates a local empty one.
  bool openUserConversation(UserId id, {String? name, Uri? avatarUrl}) {
    final auth = ref.read(authControllerProvider);
    final repository = ref.read(messageRepositoryProvider);
    if (!id.isValid ||
        !auth.isSignedIn ||
        auth.mid == id.value ||
        repository.accountScope != 'user:${auth.mid}') {
      return false;
    }
    selectSection(InboxSection.private);
    final title = name?.trim() ?? '';
    final entry = state.inbox.items
        .where((entry) => entry.sessionType == 1 && entry.userId == id)
        .firstOrNull;
    selectConversation(
      entry ??
          InboxEntry(
            id: '1:${id.value}',
            title: title.isEmpty ? '用户 ${id.value}' : title,
            text: '',
            userId: id,
            avatarUrl: avatarUrl,
            sessionType: 1,
          ),
    );
    return true;
  }

  void closeConversation() {
    _threadRead?.cancel();
    ++_threadVersion;
    _threadAccount = null;
    state = state.copy(
      clearSelection: true,
      thread: const MessageListState(),
      clearWriteMessage: true,
    );
  }

  Future<void> loadThread({bool refresh = false}) async {
    if (state.thread.loading) return;
    await _loadThread(refresh: refresh);
  }

  Future<void> _loadThread({bool refresh = false}) async {
    final entry = state.selected;
    if (entry == null) return;
    final old = refresh
        ? const MessageListState<PrivateMessage>()
        : state.thread;
    if (!refresh && (old.loading || !old.hasMore)) return;
    final repository = ref.read(messageRepositoryProvider);
    final generation = _generation, version = ++_threadVersion;
    final scope = repository.accountScope, epoch = repository.sessionEpoch;
    _threadRead?.cancel();
    final read = _threadRead = RequestCancellation();
    state = state.copy(
      thread: MessageListState(
        items: old.items,
        cursor: old.cursor,
        hasMore: old.hasMore,
        loading: true,
      ),
    );
    try {
      final page = await repository.thread(
        entry,
        cursor: old.cursor,
        cancellation: read,
      );
      if (!_current(generation, scope, epoch) || version != _threadVersion) {
        return;
      }
      // A recall or emote load may have changed the retained rows while we waited.
      final unique = {for (final item in state.thread.items) item.id: item};
      for (final item in page.items) {
        unique[item.id] = _enrichMessage(item);
      }
      final sorted = unique.values.toList()
        ..sort(
          (a, b) =>
              BigInt.parse(a.sequence).compareTo(BigInt.parse(b.sequence)),
        );
      final bounded = sorted.length > 500
          ? sorted.sublist(sorted.length - 500)
          : sorted;
      _threadAccount = (scope, epoch);
      // Eligibility belongs to the opened thread. Updating a group badge
      // later must never acknowledge the previously displayed messages.
      if (old.cursor == null) _pendingThreadRead = entry.autoAcknowledge;
      state = state.copy(
        thread: MessageListState(
          items: List.unmodifiable(bounded),
          cursor: page.cursor,
          hasMore:
              page.hasMore &&
              page.items.isNotEmpty &&
              page.cursor != null &&
              page.cursor != old.cursor &&
              unique.length < 500,
        ),
      );
    } catch (error) {
      if (_current(generation, scope, epoch) && version == _threadVersion) {
        state = state.copy(
          thread: MessageListState(
            items: state.thread.items,
            cursor: old.cursor,
            hasMore: old.hasMore,
            error: _error(error),
          ),
        );
      }
    }
  }

  Future<void> loadEmotes() async {
    final repository = ref.read(messageRepositoryProvider);
    if (repository is! MessageComposeRepository ||
        !repository.accountScope.startsWith('user:')) {
      return;
    }
    final account = (repository.accountScope, repository.sessionEpoch);
    if (_emoteAccount == account &&
        (state.emotesLoading || state.emotePackages.isNotEmpty)) {
      return;
    }
    if (_emoteAccount != account) {
      _emoteLookup.clear();
      state = state.copy(
        emotePackages: const [],
        emotesLoading: false,
        clearEmotesMessage: true,
      );
    }
    _emotesRead?.cancel();
    final cancellation = _emotesRead = RequestCancellation();
    final version = ++_emoteVersion, generation = _generation;
    _emoteAccount = account;
    state = state.copy(emotesLoading: true, clearEmotesMessage: true);
    try {
      final packages = await (repository as MessageComposeRepository).emotes(
        cancellation: cancellation,
      );
      if (!_current(generation, account.$1, account.$2) ||
          version != _emoteVersion) {
        return;
      }
      for (final package in packages.take(50)) {
        for (final item in package.items.take(200)) {
          if (item.imageUrl case final url?
              when item.text.isNotEmpty &&
                  item.text.length <= 100 &&
                  _emoteLookup.length < 2000) {
            _emoteLookup[item.text] = url;
          }
        }
      }
      state = state.copy(
        emotePackages: List.unmodifiable(packages),
        emotesLoading: false,
        emotesMessage: packages.isEmpty ? '暂无可用表情' : null,
        clearEmotesMessage: packages.isNotEmpty,
        selected: switch (state.selected) {
          final selected? => _enrichEntry(selected),
          _ => null,
        },
        inbox: state.inbox.mapItems(_enrichEntry),
        thread: state.thread.mapItems(_enrichMessage),
      );
    } catch (error) {
      if (_current(generation, account.$1, account.$2) &&
          version == _emoteVersion) {
        state = state.copy(emotesLoading: false, emotesMessage: _error(error));
      }
    } finally {
      if (ref.mounted &&
          generation == _generation &&
          version == _emoteVersion) {
        _emotesRead = null;
        if (state.emotesLoading) state = state.copy(emotesLoading: false);
      }
    }
  }

  Map<String, Uri>? _emotesFor(String text, Map<String, Uri> original) {
    if (_emoteLookup.isEmpty) return null;
    final emotes = {...original};
    for (final entry in _emoteLookup.entries) {
      if (emotes.length >= 100) break;
      if (text.contains(entry.key)) {
        emotes.putIfAbsent(entry.key, () => entry.value);
      }
    }
    return emotes.length == original.length ? null : emotes;
  }

  InboxEntry _enrichEntry(InboxEntry entry) {
    if (_recalled.contains((entry.id, entry.lastSequence))) {
      return entry.copy(text: '消息已撤回', emotes: const {});
    }
    final emotes = _emotesFor(
      '${entry.text}\n${entry.sourceText}',
      entry.emotes,
    );
    return emotes == null ? entry : entry.copy(emotes: emotes);
  }

  PrivateMessage _enrichMessage(PrivateMessage message) {
    if (message.kind == MessageContentKind.withdrawn) return message;
    if (_recalled.contains((state.selected?.id, message.sequence))) {
      return message.withdrawn();
    }
    final emotes = _emotesFor(
      '${message.text}\n${message.title}\n${message.subtitle}\n${message.cards.map((card) => '${card.title}\n${card.description}').join('\n')}',
      message.emotes,
    );
    return emotes == null ? message : message.withEmotes(emotes);
  }

  Future<bool> sendImage(MessageLocalImage image) async {
    final entry = state.selected;
    final repository = ref.read(messageRepositoryProvider);
    if (repository is! MessageComposeRepository ||
        entry == null ||
        !entry.canSend ||
        state.sending ||
        state.markingRead ||
        state.managingIds.contains(entry.id)) {
      return false;
    }
    return _write(
      entry,
      action: (repository, cancellation) =>
          (repository as MessageComposeRepository).sendImage(
            entry,
            image,
            cancellation: cancellation,
          ),
    );
  }

  Future<bool> send(String text) async {
    final entry = state.selected;
    if (entry == null ||
        !entry.canSend ||
        state.sending ||
        state.markingRead ||
        state.managingIds.contains(entry.id)) {
      return false;
    }
    if (text.trim().isEmpty || text.runes.length > 1000) {
      state = state.copy(writeMessage: '请输入 1–1000 字的消息');
      return false;
    }
    return _write(
      entry,
      action: (repository, cancellation) =>
          repository.sendText(entry, text, cancellation: cancellation),
    );
  }

  bool get hasPendingThreadRead => _threadAccount != null && _pendingThreadRead;

  Future<bool> recall(PrivateMessage message) async {
    final entry = state.selected;
    final repository = ref.read(messageRepositoryProvider);
    if (entry == null ||
        !entry.canSend ||
        state.sending ||
        state.markingRead ||
        state.managingIds.contains(entry.id) ||
        _threadAccount != (repository.accountScope, repository.sessionEpoch) ||
        !state.thread.items.contains(message) ||
        !message.canRecall(
          ref.read(authControllerProvider).mid,
          DateTime.now(),
        )) {
      return false;
    }
    return _write(
      entry,
      recall: message,
      action: (repo, cancellation) =>
          repo.recall(entry, message, cancellation: cancellation),
    );
  }

  void _applyRecall(InboxEntry entry, PrivateMessage message) {
    _recalled.add((entry.id, message.sequence));
    if (_recalled.length > 500) _recalled.remove(_recalled.first);
    final selected = state.selected;
    final current = selected?.id == entry.id;
    final sent = message.time;
    InboxEntry update(InboxEntry item) {
      if (item.id != entry.id) return item;
      final latest =
          item.lastSequence == message.sequence ||
          (item.lastSequence == null &&
              current &&
              state.thread.items.lastOrNull?.sequence == message.sequence &&
              sent != null &&
              (item.time?.difference(sent).inSeconds ?? 0) <= 0);
      return latest ? item.copy(text: '消息已撤回', emotes: const {}) : item;
    }

    state = state.copy(
      inbox: state.inbox.mapItems(update),
      selected: selected == null ? null : update(selected),
      thread: current ? state.thread.mapItems(_enrichMessage) : null,
    );
  }

  Future<bool> markRead({bool automatic = false}) async {
    final entry = state.selected;
    final thread = state.thread;
    final repository = ref.read(messageRepositoryProvider);
    if (entry == null ||
        state.section != InboxSection.private ||
        state.markingRead ||
        state.sending ||
        state.managingIds.contains(entry.id) ||
        thread.loading ||
        thread.error != null ||
        _threadAccount != (repository.accountScope, repository.sessionEpoch) ||
        (automatic && (!_pendingThreadRead || !entry.autoAcknowledge))) {
      return false;
    }
    // Acknowledge only a sequence that was actually displayed, not the session's unseen latest one.
    final sequence = thread.items.lastOrNull?.sequence;
    if (sequence == null ||
        (thread.items.length == 1 && thread.items.single.isChatHint)) {
      return false;
    }
    // Rebuilds must not replay a failed or uncertain automatic write.
    _pendingThreadRead = false;
    return _write(
      entry,
      read: true,
      notifySuccess: !automatic,
      action: (repository, cancellation) =>
          repository.markRead(entry, sequence, cancellation: cancellation),
    );
  }

  Future<bool> markSystemNotificationsRead() async {
    final inbox = state.inbox;
    final repository = ref.read(messageRepositoryProvider);
    if (state.section != InboxSection.system ||
        inbox.loading ||
        inbox.error != null ||
        state.sending ||
        state.markingRead ||
        _inboxAccount != (repository.accountScope, repository.sessionEpoch)) {
      return false;
    }
    BigInt? newest;
    for (final entry in inbox.items) {
      final cursor = BigInt.tryParse(entry.readCursor ?? '');
      if (cursor != null &&
          cursor > BigInt.zero &&
          (newest == null || cursor > newest)) {
        newest = cursor;
      }
    }
    if (newest == null) return false;
    // Older pages and emote enrichment replace the list object. Only a new
    // first page can retry a failed or uncertain write for the same cursor.
    final attempted = _systemReadCursor;
    if (attempted != null && newest <= attempted) return false;
    _systemReadCursor = newest;
    final generation = _generation,
        scope = repository.accountScope,
        epoch = repository.sessionEpoch;
    final cancellation = RequestCancellation();
    final restoreBadge = _restoreSystemBadge;
    _writes.add(cancellation);
    state = state.copy(markingRead: true, clearWriteMessage: true);
    try {
      await repository.markSystemNotificationsRead(
        newest.toString(),
        cancellation: cancellation,
      );
      if (!_current(generation, scope, epoch)) return false;
      state = state.copy(markingRead: false);
      return true;
    } catch (error) {
      if (_current(generation, scope, epoch)) {
        restoreBadge?.call();
        state = state.copy(
          markingRead: false,
          writeMessage:
              state.section == InboxSection.system &&
                  identical(state.inbox, inbox)
              ? _error(error, write: true)
              : null,
        );
      }
      return false;
    } finally {
      _writes.remove(cancellation);
    }
  }

  void _applyManagementChanges(Map<String, InboxEntry> entries, int revision) {
    // Both successful and failed old reads must retain newer confirmed writes.
    for (final change in _managementChanges.entries) {
      if (change.value.revision <= revision) continue;
      final item = entries[change.key];
      if (change.value.removed) {
        entries.remove(change.key);
      } else if (item != null) {
        entries[change.key] = item.copy(
          pinned: change.value.pinned,
          muted: change.value.muted,
        );
      }
    }
  }

  List<InboxEntry> _sortConversations(Iterable<InboxEntry> entries) {
    final sorted = entries.toList();
    sorted.sort((a, b) {
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return (_privateOrder[a.id] ?? 500).compareTo(_privateOrder[b.id] ?? 500);
    });
    return sorted;
  }

  bool get hasCurrentPrivateInbox {
    final repository = ref.read(messageRepositoryProvider);
    return state.section == InboxSection.private &&
        _inboxAccount == (repository.accountScope, repository.sessionEpoch);
  }

  bool canMarkRowRead(InboxEntry entry) {
    return entry.canMarkRead &&
        hasCurrentPrivateInbox &&
        state.inbox.items.contains(entry) &&
        !state.managingIds.contains(entry.id) &&
        !(state.selected?.id == entry.id &&
            (state.sending || state.markingRead));
  }

  /// A later list response owns its own unread state. Even an identical UID
  /// can now represent a different message, so match the actual row objects.
  void dismissRows(Iterable<InboxEntry> entries) {
    final inbox = state.inbox;
    if (state.section != InboxSection.private) return;
    final targets = Set<InboxEntry>.identity()
      ..addAll(entries.where((entry) => entry.hasUnread));
    if (targets.isEmpty || !inbox.items.any(targets.contains)) return;
    state = state.copy(
      inbox: MessageListState(
        items: List.unmodifiable([
          for (final row in inbox.items)
            if (targets.contains(row)) row.copy(read: true) else row,
        ]),
        cursor: inbox.cursor,
        hasMore: inbox.hasMore,
        loading: inbox.loading,
        error: inbox.error,
      ),
    );
  }

  Future<bool> setPinned(InboxEntry entry, bool pinned) => _manage(
    entry,
    pinned: pinned,
    successNotice: pinned ? '已置顶会话' : '已取消置顶',
    action: (repository, cancellation) =>
        repository.setPinned(entry, pinned, cancellation: cancellation),
  );

  Future<bool> setMuted(InboxEntry entry, bool muted) => _manage(
    entry,
    muted: muted,
    successNotice: muted ? '已开启免打扰' : '已关闭免打扰',
    action: (repository, cancellation) =>
        repository.setMuted(entry, muted, cancellation: cancellation),
  );

  Future<bool> removeConversation(InboxEntry entry) => _manage(
    entry,
    removed: true,
    successNotice: '已移除会话',
    action: (repository, cancellation) =>
        repository.removeConversation(entry, cancellation: cancellation),
  );

  Future<bool> _manage(
    InboxEntry entry, {
    bool? pinned,
    bool? muted,
    bool removed = false,
    required String successNotice,
    required Future<void> Function(
      MessageManagementRepository,
      RequestCancellation,
    )
    action,
  }) async {
    final repository = ref.read(messageRepositoryProvider);
    final account = (repository.accountScope, repository.sessionEpoch);
    final currentEntry =
        (_inboxAccount == account &&
            state.section == InboxSection.private &&
            state.inbox.items.any((item) => identical(item, entry))) ||
        (_threadAccount == account && identical(state.selected, entry));
    if (repository is! MessageManagementRepository ||
        !currentEntry ||
        !entry.canSend ||
        state.managingIds.contains(entry.id) ||
        (state.selected?.id == entry.id &&
            (state.sending || state.markingRead))) {
      return false;
    }
    final generation = _generation,
        scope = repository.accountScope,
        epoch = repository.sessionEpoch;
    final cancellation = RequestCancellation();
    _writes.add(cancellation);
    state = state.copy(
      managingIds: Set.unmodifiable({...state.managingIds, entry.id}),
      clearWriteMessage: true,
    );
    try {
      await action(repository as MessageManagementRepository, cancellation);
      if (!_current(generation, scope, epoch)) return false;
      final previous = _managementChanges[entry.id];
      _managementChanges.remove(entry.id);
      _managementChanges[entry.id] = (
        revision: ++_managementRevision,
        pinned: pinned ?? previous?.pinned,
        muted: muted ?? previous?.muted,
        removed: removed,
      );
      if (_managementChanges.length > 500) {
        _managementChanges.remove(_managementChanges.keys.first);
      }
      final selected = state.selected;
      final clearSelection = removed && selected?.id == entry.id;
      if (clearSelection) {
        _threadRead?.cancel();
        ++_threadVersion;
        _threadAccount = null;
      }
      final inbox = state.inbox;
      state = state.copy(
        selected: selected?.id == entry.id && selected != null
            ? selected.copy(pinned: pinned, muted: muted)
            : null,
        clearSelection: clearSelection,
        thread: clearSelection ? const MessageListState() : null,
        inbox: state.section == InboxSection.private
            ? MessageListState(
                items: List.unmodifiable(
                  _sortConversations([
                    for (final item in inbox.items)
                      if (item.id != entry.id)
                        item
                      else if (!removed)
                        item.copy(pinned: pinned, muted: muted),
                  ]),
                ),
                cursor: inbox.cursor,
                hasMore: inbox.hasMore,
                loading: inbox.loading,
                error: inbox.error,
              )
            : null,
        managementNotice: state.section == InboxSection.private
            ? successNotice
            : null,
      );
      return true;
    } catch (error) {
      if (_current(generation, scope, epoch) &&
          state.section == InboxSection.private) {
        state = state.copy(writeMessage: _error(error, write: true));
      }
      return false;
    } finally {
      _writes.remove(cancellation);
      if (ref.mounted && generation == _generation) {
        state = state.copy(
          managingIds: Set.unmodifiable(
            {...state.managingIds}..remove(entry.id),
          ),
        );
      }
    }
  }

  Future<bool> _write(
    InboxEntry entry, {
    bool read = false,
    PrivateMessage? recall,
    bool notifySuccess = true,
    required Future<void> Function(MessageRepository, RequestCancellation)
    action,
  }) async {
    final repository = ref.read(messageRepositoryProvider);
    final generation = _generation,
        scope = repository.accountScope,
        epoch = repository.sessionEpoch;
    final cancellation = RequestCancellation();
    _writes.add(cancellation);
    state = state.copy(
      sending: !read,
      markingRead: read,
      clearWriteMessage: true,
    );
    try {
      await action(repository, cancellation);
      if (!_current(generation, scope, epoch)) return false;
      if (recall != null) _applyRecall(entry, recall);
      state = state.copy(
        sending: false,
        markingRead: false,
        writeMessage: state.selected?.id == entry.id && notifySuccess
            ? recall != null
                  ? '撤回成功'
                  : read
                  ? '已标为已读'
                  : '已发送'
            : null,
        clearWriteMessage: state.selected?.id != entry.id || !notifySuccess,
      );
      if (state.selected?.id == entry.id && !read && recall == null) {
        // A confirmed send must supersede a read started before the write.
        unawaited(_loadThread(refresh: true));
      }
      if (state.section == InboxSection.private && (!read || notifySuccess)) {
        unawaited(_loadInbox(refresh: true));
      }
      return true;
    } catch (error) {
      if (_current(generation, scope, epoch)) {
        state = state.copy(
          sending: false,
          markingRead: false,
          writeMessage: state.selected?.id == entry.id
              ? _error(error, write: true)
              : null,
        );
      }
      return false;
    } finally {
      _writes.remove(cancellation);
    }
  }
}
