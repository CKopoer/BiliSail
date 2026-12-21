import 'dart:collection';

import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';
import 'grpc_unread.dart';
import 'message_links.dart';

const _service = '/bilibili.app.im.v1.im';
const _groupPage = 5;
// The IM session list does not carry Web's system_msg_type. Keep the known
// creator, payment and live assistant accounts read-only in the main list.
const _assistants = {
  844424930131957,
  844424930131964,
  844424930131966,
  844424930131967,
};
const _systemTalkers = {..._assistants, 844424930131965};

// SessionId field 7 carries a private talker UID in field 1. Field 2
// identifies the assistant kind and must never be used as a talker.
int? _assistantMid(ProtoMessage id) => id.message(7)?.integer(1);

Map<int, ProtoMessage> _assistantMenu(ProtoMessage reply) {
  final menu = <int, ProtoMessage>{};
  for (final field in [6, 7]) {
    for (final item in reply.messages(field)) {
      if (item.integer(4) != 4 && item.integer(4) != 5) continue;
      final uri = Uri.tryParse(item.string(3));
      if (uri == null ||
          uri.scheme != 'bilibili' ||
          uri.host != 'im' ||
          uri.userInfo.isNotEmpty ||
          uri.hasPort ||
          uri.pathSegments.firstOrNull != 'chat' ||
          (uri.pathSegments.length > 2 &&
              !const {'assistant', 'personal'}.contains(uri.pathSegments[1]))) {
        continue;
      }
      final mid = uri.pathSegments
          .where((part) => RegExp(r'^[1-9][0-9]{2,18}$').hasMatch(part))
          .firstOrNull;
      if (mid == null) continue;
      final id = int.tryParse(mid);
      if (id != null) menu[id] = item;
    }
  }
  return menu;
}

/// SessionMain can list assistants as conversations, menu links or both.
/// Merge by talker, keeping the live row's badge and the menu's fallback icon.
Future<ApiPage<ApiInboxEntry>?> grpcAssistants(
  BiliApiClient api, {
  ApiRequestContext? context,
}) async {
  const endpoint = 'message_center_assistants';
  try {
    final reply = await api.requestGrpc(
      '$_service/SessionMain',
      endpoint,
      ProtoWriter()..message(2, ProtoWriter()),
      context: context,
    );
    if (reply == null) return null;
    final entries = <int, ApiInboxEntry>{};
    _assistantMenu(reply).forEach((mid, item) {
      final name = item.string(1);
      entries[mid] = ApiInboxEntry(
        id: '1:$mid',
        userMid: '$mid',
        title: name.isEmpty ? 'UP 助手' : name,
        text: '系统助手会话',
        avatarUrl: _image(item.string(2)),
        sessionType: 1,
        system: true,
      );
    });
    for (final row in reply.messages(5)) {
      final id = row.message(1);
      if (id == null) continue;
      final assistant = _assistantMid(id);
      final mid = assistant ?? id.message(1)?.integer(1);
      if (mid == null || mid <= 0) continue;
      if (assistant == null &&
          !_assistants.contains(mid) &&
          !entries.containsKey(mid)) {
        continue;
      }
      if (_session(row, null, menu: entries[mid]) case final entry?) {
        entries[mid] = entry;
      }
    }
    final pages = <Uri, ApiInboxEntry>{};
    for (final field in [6, 7]) {
      for (final item in reply.messages(field)) {
        if (!const {4, 5}.contains(item.integer(4))) continue;
        final url = messageWebTarget(item.string(3));
        if (url == null) continue;
        final title = item.string(1);
        pages[url] = ApiInboxEntry(
          id: 'assistant:${pages.length}',
          title: title.isEmpty ? 'UP 助手' : title,
          text: '查看助手页面',
          avatarUrl: _image(item.string(2)),
          targetUrl: url,
          system: true,
        );
      }
    }
    return ApiPage(
      List.unmodifiable([...entries.values, ...pages.values]),
      hasMore: false,
    );
  } on FormatException {
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}

int sessionPageType(ApiSessionFolder? folder) => switch (folder) {
  null => 1,
  ApiSessionFolder.unfollowed => 2,
  ApiSessionFolder.stranger => 3,
  ApiSessionFolder.fanGroups => _groupPage,
  ApiSessionFolder.customer => 8,
  ApiSessionFolder.ai => 7,
  ApiSessionFolder.dustbin => 4,
};

/// A decimal timestamp belongs to the Web list, even if an App credential
/// becomes available between pages. App offsets are scoped to a single list.
Future<ApiPage<ApiInboxEntry>?> grpcSessions(
  BiliApiClient api, {
  String? cursor,
  ApiSessionFolder? folder,
  void Function(int rows, int folds, int skipped, int skippedUnread)? onPage,
  ApiRequestContext? context,
}) async {
  if (cursor != null && RegExp(r'^[0-9]+$').hasMatch(cursor)) return null;
  final main = folder == null;
  final endpoint = main ? 'message_sessions' : 'message_center_assistants';
  final pageType = sessionPageType(folder);
  var canReadAll = false;
  final active = api.boundedReadContext(context);
  // The home page may consist entirely of unsupported session kinds.
  // Only follow advancing, successful pages, under the original deadline.
  final seen = <String>{?cursor};
  try {
    for (var i = 0; i < 3; i++) {
      final request = ProtoWriter()..message(2, _pagination(cursor, pageType));
      if (!main) request.integer(3, pageType);
      final reply = await api.requestGrpc(
        main ? '$_service/SessionMain' : '$_service/SessionSecondary',
        endpoint,
        request,
        context: active,
      );
      if (reply == null) {
        if (cursor == null) return null;
        throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
      }
      if (cursor == null) {
        // Only the first page advertises the available actions. UP helpers
        // reuse SessionMain for discovery and must never inherit this scope.
        canReadAll = [main ? 6 : 4, main ? 7 : 5].any(
          (field) => reply.messages(field).any((item) => item.integer(4) == 1),
        );
      }
      final assistants = main
          ? _assistantMenu(reply).keys.toSet()
          : const <int>{};
      final entries = <ApiInboxEntry>[];
      var skipped = 0, skippedUnread = 0, folds = 0;
      for (final row in reply.messages(main ? 5 : 3)) {
        final entry = _session(row, folder, assistants: assistants);
        if (entry == null) {
          skipped++;
          final badge = decodeUnread(row.message(3));
          if (badge.dot || badge.count > 0) skippedUnread++;
        } else {
          if (entry.folder != null) folds++;
          entries.add(entry);
        }
      }
      onPage?.call(entries.length + skipped, folds, skipped, skippedUnread);
      final next = _cursor(reply.message(1), pageType);
      final more = next != null && seen.add(next);
      if (entries.isNotEmpty || !more || !main) {
        return ApiSessionPage(
          List.unmodifiable(entries),
          canReadAll: canReadAll,
          hasMore: more,
          nextCursor: more ? next : null,
        );
      }
      cursor = next;
    }
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  } on FormatException {
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}

// PaginationParams.offsets is a map from an int32 key to a pair of int64
// offsets. Canonical key order makes repeated pages detectable.
String? _cursor(ProtoMessage? pagination, int pageType) {
  if (pagination == null || pagination.integer(2) != 1) return null;
  final offsets = SplayTreeMap<int, String>();
  for (final item in pagination.messages(1)) {
    final key = item.integer(1);
    final pair = item.message(2);
    if (pair == null || key != key.toSigned(32) || offsets.length >= 64) {
      throw const FormatException();
    }
    offsets[key] = '$key,${pair.integer(1)},${pair.integer(2)}';
  }
  if (offsets.isEmpty) return null;
  return 'im:$pageType:${offsets.values.join(';')}';
}

ProtoWriter _pagination(String? cursor, int pageType) {
  final pagination = ProtoWriter();
  if (cursor == null) return pagination;
  final prefix = 'im:$pageType:';
  if (!cursor.startsWith(prefix) || cursor.length > 4096) {
    throw const FormatException();
  }
  final offsets = cursor.substring(prefix.length).split(';');
  if (offsets.length > 64) throw const FormatException();
  for (final offset in offsets) {
    final parts = offset.split(',');
    if (parts.length != 3) throw const FormatException();
    final key = int.parse(parts.first, radix: 10);
    if (key != key.toSigned(32)) throw const FormatException();
    final pair = ProtoWriter()
      ..integer(1, int.parse(parts[1], radix: 10))
      ..integer(2, int.parse(parts[2], radix: 10));
    pagination.message(
      1,
      ProtoWriter()
        ..integer(1, key)
        ..message(2, pair),
    );
  }
  return pagination;
}

ApiInboxEntry? _session(
  ProtoMessage row,
  ApiSessionFolder? parent, {
  Set<int> assistants = const {},
  ApiInboxEntry? menu,
}) {
  final id = row.message(1);
  if (id == null || [1, 2, 3, 4, 5, 7].where(id.has).length > 1) {
    throw const FormatException();
  }
  final assistantMid = _assistantMid(id);
  if (assistantMid != null && assistantMid <= 0) return null;
  // Fold, system and customer IDs are discriminators or shop IDs. They
  // cannot be used as talker UIDs for chat, acknowledgements or writes.
  final folder = switch (id.message(3)?.integer(1)) {
    2 || 3 => ApiSessionFolder.fanGroups,
    4 => ApiSessionFolder.unfollowed,
    5 => ApiSessionFolder.stranger,
    6 => ApiSessionFolder.dustbin,
    7 || 10 => ApiSessionFolder.customer,
    9 => ApiSessionFolder.ai,
    _ => null,
  };
  final type = id.has(1) || assistantMid != null
      ? 1
      : id.has(2)
      ? 2
      : null;
  final customer = id.message(5);
  final systemNotice = id.message(4)?.integer(1) == 8;
  final web = messageWebTarget(row.string(9));
  final badge = decodeUnread(row.message(3));
  if (type == null && folder == null) {
    // Shop IDs and system IDs must never reach the private message or ACK API.
    final shop = customer?.integer(1);
    final shopType = customer?.integer(2);
    if (shop == null && !systemNotice && web == null) return null;
    if (shop != null && shop < 0) throw const FormatException();
    final info = row.message(2);
    final name = info?.string(1) ?? '';
    return ApiInboxEntry(
      id: shop != null
          ? 'customer:$shopType:$shop'
          : systemNotice
          ? 'system'
          : 'link:${row.integer(5)}',
      title: name.isNotEmpty
          ? name
          : systemNotice
          ? '系统通知'
          : shop == null
          ? '消息详情'
          : '客服消息',
      text: row.message(4)?.string(1) ?? '',
      avatarUrl: _avatar(info?.message(3)),
      targetUrl: systemNotice
          ? null
          : web ??
                Uri.https(
                  'message.bilibili.com',
                  '/',
                ).replace(fragment: '/whisper/customer/shop$shop'),
      system: true,
      unread: badge.count,
      unreadDot: badge.dot,
      muted: row.integer(8) == 1,
    );
  }
  if (type == null && parent == folder) return null;
  if (type != null &&
      parent != null &&
      type != (parent == ApiSessionFolder.fanGroups ? 2 : 1)) {
    return null;
  }
  final talker =
      assistantMid ?? (type == null ? null : id.message(type)?.integer(1));
  if (type != null && (talker == null || talker <= 0)) {
    throw const FormatException();
  }
  final info = row.message(2);
  final name = info?.string(1) ?? '';
  final summary = row.message(4)?.string(1) ?? '';
  final micros = row.integer(5);
  final assistant =
      assistantMid != null ||
      menu != null ||
      _systemTalkers.contains(talker) ||
      assistants.contains(talker);
  return ApiInboxEntry(
    id: folder != null ? 'folder:${folder.name}' : '$type:$talker',
    folder: folder,
    userMid: talker?.toString(),
    sessionType: type,
    system: type != 1 || assistant,
    // A real talker takes precedence over chat_url. Links inside its
    // messages remain available once the native conversation is displayed.
    title: name.isNotEmpty
        ? name
        : menu?.title ??
              switch (folder) {
                ApiSessionFolder.unfollowed => '未关注人消息',
                ApiSessionFolder.stranger => '陌生人消息',
                ApiSessionFolder.fanGroups => '粉丝团',
                ApiSessionFolder.customer => '客服消息',
                ApiSessionFolder.ai => 'AI 助手',
                ApiSessionFolder.dustbin => '垃圾箱',
                null when assistant => '系统助手',
                null => type == 2 ? '粉丝团 $talker' : '用户 $talker',
              },
    text: summary.isEmpty ? '暂无消息' : summary,
    avatarUrl: _avatar(info?.message(3)) ?? menu?.avatarUrl,
    time: micros > 0 && micros <= 8640000000000000000
        ? DateTime.fromMicrosecondsSinceEpoch(micros)
        : null,
    unread: badge.count,
    unreadDot: badge.dot,
    pinned: row.integer(6) == 1,
    muted: row.integer(8) == 1,
    // Session.sequence_number also occurs in pin/unpin replies. It does
    // not identify the last message for a Web update_ack.
    canClearSessionUnread: type == 1,
  );
}

Uri? _avatar(ProtoMessage? avatar) {
  if (avatar == null) return null;
  // The first layer is the avatar. Later layers may be badges or frames.
  final group = avatar.message(3) ?? avatar.messages(2).firstOrNull;
  final resource = group?.messages(2).firstOrNull?.message(5);
  final payload =
      resource?.message(2) ?? resource?.message(3) ?? resource?.message(4);
  return _image(payload?.message(1)?.message(3)?.string(1));
}

Uri? _image(String? url) {
  if (url == null || url.isEmpty) return null;
  final uri = Uri.tryParse(url.startsWith('//') ? 'https:$url' : url);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      !{'http', 'https'}.contains(uri.scheme)) {
    return null;
  }
  return uri.replace(scheme: 'https');
}
