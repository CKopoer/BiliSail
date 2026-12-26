import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';

enum InboxSection {
  private('私信'),
  replies('回复我的'),
  mentions('@我的'),
  likes('收到的赞'),
  system('系统通知');

  const InboxSection(this.label);
  final String label;
}

enum MessageAssistantKind {
  up('UP 助手'),
  fanGroups('粉丝团助手'),
  unfollowed('未关注人消息'),
  stranger('陌生人消息'),
  customer('客服消息'),
  ai('AI 助手'),
  dustbin('垃圾箱');

  const MessageAssistantKind(this.label);
  final String label;
}

/// Home includes the private subtotal. The inbox gets four notification
/// counters only, because each conversation displays its own unread status.
final class InboxUnread {
  InboxUnread(Map<InboxSection, int> counts, {this.pendingBreakdown = false})
    : counts = Map.unmodifiable(counts);

  final Map<InboxSection, int> counts;
  final bool pendingBreakdown;
  int get total => counts.values.fold(0, (sum, count) => sum + count);
  int operator [](InboxSection section) => counts[section] ?? 0;
  bool has(InboxSection section) => this[section] > 0;

  InboxUnread clear(InboxSection section) =>
      InboxUnread({...counts, section: 0}, pendingBreakdown: pendingBreakdown);
}

enum MessageContentKind {
  text,
  image,
  share,
  notification,
  video,
  article,
  pictureCard,
  commonCard,
  autoReply,
  notice,
  voice,
  miniProgram,
  withdrawn,
  unsupported,
}

final class MessageCard {
  const MessageCard({
    this.title = '',
    this.description = '',
    this.imageUrl,
    this.targetUrl,
  });
  final String title, description;
  final Uri? imageUrl, targetUrl;
}

final class MessageDetail {
  const MessageDetail({required this.label, required this.value});
  final String label, value;
}

final class MessageLink {
  const MessageLink({required this.label, required this.url});
  final String label;
  final Uri url;
}

final class MessageReplyContext {
  const MessageReplyContext({
    required this.subjectId,
    required this.businessId,
    this.rootId,
    required this.parentId,
    required this.author,
    this.userId,
  });
  final String subjectId, parentId, author;
  final int businessId;
  final String? rootId;
  final UserId? userId;
}

final class InboxEntry {
  const InboxEntry({
    required this.id,
    required this.title,
    required this.text,
    this.userId,
    this.avatarUrl,
    this.time,
    this.targetUrl,
    this.sessionType,
    this.folder,
    this.system = false,
    this.unread = 0,
    this.unreadDot = false,
    this.lastSequence,
    this.canClearSessionUnread = false,
    this.readCursor,
    this.sourceText = '',
    this.sourceTitle = '',
    this.sourceImageUrl,
    this.pinned = false,
    this.muted = false,
    this.emotes = const {},
    this.replyContext,
  });
  final String id, title, text;
  final UserId? userId;
  final Uri? avatarUrl, targetUrl;
  final DateTime? time;
  final int? sessionType;
  final MessageAssistantKind? folder;
  final bool system;
  final int unread;
  final bool unreadDot;
  bool get hasUnread => unread > 0 || unreadDot;
  bool get showUnread =>
      hasUnread &&
      !muted &&
      (sessionType != null || folder != null || targetUrl == null);
  bool get canMarkRead =>
      sessionType == 1 &&
      userId != null &&
      hasUnread &&
      (lastSequence != null || canClearSessionUnread);
  bool get autoAcknowledge =>
      sessionType == 1 || (sessionType == 2 && hasUnread);
  final String? lastSequence;
  final bool canClearSessionUnread;
  final String? readCursor;
  final String sourceText, sourceTitle;
  final Uri? sourceImageUrl;
  final bool pinned, muted;
  final Map<String, Uri> emotes;
  final MessageReplyContext? replyContext;
  bool get canSend => sessionType == 1 && !system && userId != null;

  InboxEntry copy({
    String? text,
    bool? pinned,
    bool? muted,
    bool read = false,
    Map<String, Uri>? emotes,
  }) => InboxEntry(
    id: id,
    title: title,
    text: text ?? this.text,
    userId: userId,
    avatarUrl: avatarUrl,
    time: time,
    targetUrl: targetUrl,
    sessionType: sessionType,
    folder: folder,
    system: system,
    unread: read ? 0 : unread,
    unreadDot: !read && unreadDot,
    lastSequence: lastSequence,
    canClearSessionUnread: canClearSessionUnread,
    readCursor: readCursor,
    sourceText: sourceText,
    sourceTitle: sourceTitle,
    sourceImageUrl: sourceImageUrl,
    pinned: pinned ?? this.pinned,
    muted: muted ?? this.muted,
    emotes: emotes == null ? this.emotes : Map.unmodifiable(emotes),
    replyContext: replyContext,
  );
}

final class PrivateMessage {
  const PrivateMessage({
    required this.id,
    required this.sequence,
    required this.senderId,
    required this.text,
    required this.type,
    this.messageKey,
    this.isChatHint = false,
    this.time,
    this.imageUrl,
    this.targetUrl,
    this.kind = MessageContentKind.text,
    this.title = '',
    this.subtitle = '',
    this.cards = const [],
    this.details = const [],
    this.links = const [],
    this.durationSeconds,
    this.imageAspectRatio,
    this.emotes = const {},
  });
  final String id, sequence, text;
  final String? messageKey;
  final UserId senderId;
  final int type;
  final bool isChatHint;
  final DateTime? time;
  final Uri? imageUrl, targetUrl;
  final MessageContentKind kind;
  final String title, subtitle;
  final List<MessageCard> cards;
  final List<MessageDetail> details;
  final List<MessageLink> links;
  final int? durationSeconds;
  final double? imageAspectRatio;
  final Map<String, Uri> emotes;

  static const recallWindow = Duration(minutes: 2);

  bool canRecall(String? ownMid, DateTime now) {
    final sent = time;
    return senderId.value == ownMid &&
        messageKey != null &&
        kind != MessageContentKind.withdrawn &&
        !isChatHint &&
        sent != null &&
        !now.isBefore(sent) &&
        now.difference(sent) < recallWindow;
  }

  PrivateMessage withdrawn() => PrivateMessage(
    id: id,
    sequence: sequence,
    senderId: senderId,
    text: '消息已撤回',
    type: type,
    time: time,
    kind: MessageContentKind.withdrawn,
  );

  PrivateMessage withEmotes(Map<String, Uri> value) => PrivateMessage(
    id: id,
    messageKey: messageKey,
    sequence: sequence,
    senderId: senderId,
    text: text,
    type: type,
    isChatHint: isChatHint,
    time: time,
    imageUrl: imageUrl,
    targetUrl: targetUrl,
    kind: kind,
    title: title,
    subtitle: subtitle,
    cards: cards,
    details: details,
    links: links,
    durationSeconds: durationSeconds,
    imageAspectRatio: imageAspectRatio,
    emotes: Map.unmodifiable(value),
  );
}

final class MessagePage<T> {
  const MessagePage(
    this.items, {
    required this.hasMore,
    this.cursor,
    this.canReadAll = false,
  });
  final bool canReadAll;
  final List<T> items;
  final bool hasMore;
  final String? cursor;
}

abstract interface class MessageRepository {
  String get accountScope;
  int get sessionEpoch;
  Future<InboxUnread> unread({
    bool home = false,
    required RequestCancellation cancellation,
  });
  Future<MessagePage<InboxEntry>> inbox(
    InboxSection section, {
    String? cursor,
    required RequestCancellation cancellation,
  });
  Future<MessagePage<PrivateMessage>> thread(
    InboxEntry entry, {
    String? cursor,
    required RequestCancellation cancellation,
  });
  Future<void> sendText(
    InboxEntry entry,
    String text, {
    required RequestCancellation cancellation,
  });
  Future<void> recall(
    InboxEntry entry,
    PrivateMessage message, {
    required RequestCancellation cancellation,
  });
  Future<void> markRead(
    InboxEntry entry,
    String sequence, {
    required RequestCancellation cancellation,
  });
  Future<void> markSystemNotificationsRead(
    String cursor, {
    required RequestCancellation cancellation,
  });
}
