import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';

const _service = '/bilibili.app.im.v1.im';
final _knownQuickIds = ApiMessageShortcut.values
    .map((type) => type.quickId)
    .toSet();

ApiUnreadBadge decodeUnread(ProtoMessage? badge) {
  switch (badge?.integer(1)) {
    case 1:
      return const ApiUnreadBadge(dot: true);
    case 2:
      return ApiUnreadBadge(
        count: (badge?.integer(2) ?? 0).clamp(0, 0x7fffffff),
      );
    default:
      return const ApiUnreadBadge();
  }
}

/// Both transports fetch native conversations and notifications in parallel.
/// Keep confirmed categories on transient failure. Never use a global count
/// to fill in missing categories, or hide authentication and cancellation.
Future<(T?, T?)> unreadParts<T extends Object>(
  Future<T?> sessions,
  Future<T?> notifications,
) async {
  ApiFailure? failure;
  Future<T?> read(Future<T?> request) async {
    try {
      final reply = await request;
      if (reply == null) {
        throw const ApiFailure(
          ApiFailureCategory.authentication,
          'message_unread',
        );
      }
      return reply;
    } on ApiFailure catch (error) {
      if (!const {
        ApiFailureCategory.network,
        ApiFailureCategory.timeout,
        ApiFailureCategory.http,
        ApiFailureCategory.rateLimited,
        ApiFailureCategory.unavailable,
      }.contains(error.category)) {
        rethrow;
      }
      failure ??= error;
      return null;
    }
  }

  final parts = await Future.wait([read(sessions), read(notifications)]);
  if (parts.first == null && parts.last == null) {
    throw failure ??
        const ApiFailure(ApiFailureCategory.unavailable, 'message_unread');
  }
  return (parts.first, parts.last);
}

/// SessionSingleUnreadRsp and Web single_unread expose separate counters.
/// Only followed and unfollowed conversations have native read receipts.
/// Exclude push, business, customer, dustbin, aggregate and unknown fields.
ApiUnreadBadge privateUnread(Object? followed, Object? unfollowed) {
  int count(Object? value) => value is int ? value.clamp(0, 0x7fffffff) : 0;
  return ApiUnreadBadge(count: count(followed) + count(unfollowed));
}

Future<ApiUnreadSummary> grpcUnread(
  BiliApiClient api, {
  ApiRequestContext? context,
}) async {
  const endpoint = 'message_unread';
  final active = api.boundedReadContext(context);
  final (detail, quick) = await unreadParts<ProtoMessage>(
    api.requestGrpc(
      '/bilibili.im.interface.v1.ImInterface/GetTotalUnread',
      endpoint,
      ProtoWriter()
        ..integer(1, 2)
        ..integer(2, 1),
      context: active,
    ),
    api.requestGrpc(
      '$_service/GetQuickLinkUnread',
      'message_quick_unread',
      ProtoWriter(),
      context: active,
    ),
  );
  try {
    final sessions = detail?.message(1);
    final sections = <ApiInboxSection, ApiUnreadBadge>{
      if (detail != null)
        ApiInboxSection.private: privateUnread(
          sessions?.integer(2),
          sessions?.integer(1),
        ),
    };
    if (quick == null) {
      return ApiUnreadSummary(
        Map.unmodifiable(sections),
        pendingBreakdown: true,
      );
    }
    final items = <int, ApiUnreadBadge>{};
    for (final item in quick.messages(1)) {
      final id = item.integer(1);
      if (_knownQuickIds.contains(id)) {
        items[id] = decodeUnread(item.message(2));
      }
    }
    // Old and new IDs can coexist during a rollout. Each shortcut has
    // only one badge. Never count both versions of a shortcut.
    const none = ApiUnreadBadge();
    final selected = <ApiMessageShortcut>{};
    ApiUnreadBadge pick(ApiMessageShortcut type, [ApiMessageShortcut? legacy]) {
      final key = items.containsKey(type.quickId) ? type : legacy;
      if (key == null || !items.containsKey(key.quickId)) return none;
      selected.add(key);
      return items[key.quickId] ?? none;
    }

    sections.addAll({
      ApiInboxSection.replies: pick(
        ApiMessageShortcut.replies,
        ApiMessageShortcut.legacyReplies,
      ),
      ApiInboxSection.mentions: pick(ApiMessageShortcut.mentions),
      ApiInboxSection.likes: pick(
        ApiMessageShortcut.likes,
        ApiMessageShortcut.legacyLikes,
      ),
      ApiInboxSection.system: pick(ApiMessageShortcut.system),
    });
    final fans = pick(ApiMessageShortcut.fans),
        huaHuo = pick(ApiMessageShortcut.huaHuo);
    return ApiUnreadSummary(
      Map.unmodifiable(sections),
      pendingBreakdown: detail == null,
      shortcuts: Set.unmodifiable(selected),
      fans: fans,
      huaHuo: huaHuo,
    );
  } on FormatException {
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}
