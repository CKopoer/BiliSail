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
  dustbin('垃圾箱'),
  huaHuo('花火消息');

  const MessageAssistantKind(this.label);
  final String label;
}

final class InboxBadge {
  const InboxBadge({this.count = 0, this.dot = false});
  final int count;
  final bool dot;
  bool get visible => dot || count > 0;
}

/// One snapshot for the avatar, menu and inbox. A dot is never a count of 1.
final class InboxUnread {
  InboxUnread(
    Map<InboxSection, int> counts, {
    Set<InboxSection> dots = const {},
    this.fans = const InboxBadge(),
    this.huaHuo = const InboxBadge(),
    int? total,
    this._totalDot,
  }) : counts = Map.unmodifiable(counts),
       dots = Set.unmodifiable(dots),
       total =
           total ??
           counts.values.fold<int>(fans.count + huaHuo.count, (a, b) => a + b);

  final Map<InboxSection, int> counts;
  final Set<InboxSection> dots;
  final int total;
  final bool? _totalDot;
  bool get totalDot =>
      total == 0 && (_totalDot ?? (dots.isNotEmpty || fans.dot || huaHuo.dot));
  final InboxBadge fans, huaHuo;
  bool get pendingBreakdown =>
      (totalDot && dots.isEmpty && !fans.dot && !huaHuo.dot) ||
      (total > 0 &&
          fans.count == 0 &&
          huaHuo.count == 0 &&
          !counts.values.any((n) => n > 0));
  int operator [](InboxSection section) => counts[section] ?? 0;
  bool has(InboxSection section) => this[section] > 0 || dots.contains(section);

  InboxUnread clear(InboxSection section) {
    final remaining = {...dots}..remove(section);
    final next = (total - this[section]).clamp(0, total);
    return InboxUnread(
      {...counts, section: 0},
      dots: remaining,
      fans: fans,
      huaHuo: huaHuo,
      total: next,
      totalDot:
          next == 0 &&
          (remaining.isNotEmpty || fans.dot || huaHuo.dot) &&
          (totalDot || total > 0),
    );
  }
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
  final String? lastSequence;
  final bool canClearSessionUnread;
  final String? readCursor;
  final String sourceText, sourceTitle;
  final Uri? sourceImageUrl;
  final bool pinned, muted;
  final Map<String, Uri> emotes;
  final MessageReplyContext? replyContext;
  bool get canSend => sessionType == 1 && !system && userId != null;

  InboxEntry withEmotes(Map<String, Uri> value) => InboxEntry(
    id: id,
    title: title,
    text: text,
    userId: userId,
    avatarUrl: avatarUrl,
    time: time,
    targetUrl: targetUrl,
    sessionType: sessionType,
    folder: folder,
    system: system,
    unread: unread,
    unreadDot: unreadDot,
    lastSequence: lastSequence,
    canClearSessionUnread: canClearSessionUnread,
    readCursor: readCursor,
    sourceText: sourceText,
    sourceTitle: sourceTitle,
    sourceImageUrl: sourceImageUrl,
    pinned: pinned,
    muted: muted,
    emotes: Map.unmodifiable(value),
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
  final UserId senderId;
  final int type;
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

  PrivateMessage withEmotes(Map<String, Uri> value) => PrivateMessage(
    id: id,
    sequence: sequence,
    senderId: senderId,
    text: text,
    type: type,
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
  const MessagePage(this.items, {required this.hasMore, this.cursor});
  final List<T> items;
  final bool hasMore;
  final String? cursor;
}

abstract interface class MessageRepository {
  String get accountScope;
  int get sessionEpoch;
  Future<InboxUnread> unread({required RequestCancellation cancellation});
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
