import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';

const _service = '/bilibili.app.im.v1.im';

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

/// The home total is already filtered by the server. Business, push and
/// customer counters from ImInterface are not additive home notifications.
Future<ApiUnreadSummary> grpcUnread(
  BiliApiClient api, {
  ApiRequestContext? context,
}) async {
  const endpoint = 'message_unread';
  final active = api.boundedReadContext(context);
  final replies = await Future.wait([
    api.requestGrpc(
      '$_service/GetTotalUnread',
      endpoint,
      ProtoWriter(),
      context: active,
    ),
    api
        .requestGrpc(
          '$_service/GetQuickLinkUnread',
          'message_quick_unread',
          ProtoWriter(),
          context: active,
        )
        .onError<ApiFailure>((error, stack) {
          if (const {
            ApiFailureCategory.network,
            ApiFailureCategory.timeout,
            ApiFailureCategory.http,
            ApiFailureCategory.rateLimited,
            ApiFailureCategory.unavailable,
          }.contains(error.category)) {
            return null;
          }
          Error.throwWithStackTrace(error, stack);
        }),
  ]);
  final totalReply = replies.first, quick = replies.last;
  if (totalReply == null) {
    throw const ApiFailure(ApiFailureCategory.authentication, endpoint);
  }
  try {
    final total = decodeUnread(totalReply.message(1));
    // Preserve a confirmed total on transient shortcut failure. An empty
    // breakdown is distinct from a successful list with no notifications.
    if (quick == null) return ApiUnreadSummary(total, const {});
    final items = <int, ApiUnreadBadge>{};
    for (final item in quick.messages(1)) {
      items[item.integer(1)] = decodeUnread(item.message(2));
    }
    // Old and new IDs can coexist during a rollout. Each shortcut has
    // only one badge. Never count both versions of a shortcut.
    const none = ApiUnreadBadge();
    final sections = {
      ApiInboxSection.replies: items[100] ?? items[2] ?? none,
      ApiInboxSection.mentions: items[3] ?? none,
      ApiInboxSection.likes: items[101] ?? items[1] ?? none,
      ApiInboxSection.system: items[4] ?? none,
    };
    final fans = items[6] ?? none, huaHuo = items[5] ?? none;
    final shortcuts = [...sections.values, fans, huaHuo];
    final notifications = shortcuts.fold<int>(0, (sum, b) => sum + b.count);
    // Two independent reads may straddle a read receipt. If shortcut
    // numbers exceed the server total, retain their locations as dots.
    // The UI shows the exact total separately until the next reconciliation.
    ApiUnreadBadge reconcile(ApiUnreadBadge b) {
      if (total.count == 0 && !total.dot) return none;
      if (notifications > total.count && b.count > 0) {
        return const ApiUnreadBadge(dot: true);
      }
      return b;
    }

    sections.updateAll((_, badge) => reconcile(badge));
    sections[ApiInboxSection.private] = ApiUnreadBadge(
      count: (total.count - notifications).clamp(0, total.count),
      dot: total.dot && !shortcuts.any((b) => b.dot || b.count > 0),
    );
    return ApiUnreadSummary(
      total,
      Map.unmodifiable(sections),
      fans: reconcile(fans),
      huaHuo: reconcile(huaHuo),
    );
  } on FormatException {
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}
