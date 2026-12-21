import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';

/// Web session rows show business notifications as a dot, even when the
/// same row also has an ordinary unread count.
ApiUnreadBadge webSessionUnread(Map<String, Object?> row) {
  if (row['biz_msg_unread_count'] case int count when count > 0) {
    return const ApiUnreadBadge(dot: true);
  }
  final count = row['unread_count'];
  return ApiUnreadBadge(count: count is int ? count.clamp(0, 0x7fffffff) : 0);
}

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

/// The home badge combines two independent Web requests.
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

/// The message page reads just the msg_feed_unread map. Session rows carry
/// their own badges. Neither the aggregate nor the chat field is a feed.
Future<Map<String, Object?>> grpcFeedUnread(
  BiliApiClient api, {
  ApiRequestContext? context,
}) async {
  const endpoint = 'message_unread';
  final detail = await api.requestGrpc(
    '/bilibili.im.interface.v1.ImInterface/GetTotalUnread',
    endpoint,
    ProtoWriter()
      ..integer(1, 2)
      ..integer(2, 1),
    context: context,
  );
  if (detail == null) {
    throw const ApiFailure(ApiFailureCategory.authentication, endpoint);
  }
  try {
    return {
      for (final item
          in detail.message(2)?.messages(1) ?? const <ProtoMessage>[])
        item.string(1): item.integer(2),
    };
  } on FormatException {
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}
