import 'dart:collection';

import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';

const _service = '/bilibili.app.im.v1.im';
const _groupPage = 5;
// The IM session list does not carry Web's system_msg_type. Keep the known
// creator, payment and live assistant accounts read-only in the main list.
const _assistants = {844424930131964, 844424930131966, 844424930131967};
const _systemTalkers = {..._assistants, 844424930131965};

Map<int, ProtoMessage> _assistantMenu(ProtoMessage reply) {
  final menu = <int, ProtoMessage>{};
  for (final field in [6, 7]) {
    for (final item in reply.messages(field)) {
      if (item.integer(4) != 4) continue;
      final uri = Uri.tryParse(item.string(3));
      final mid = uri?.pathSegments
          .where((part) => RegExp(r'^[1-9][0-9]{2,18}$').hasMatch(part))
          .firstOrNull;
      if (mid == null) continue;
      final id = int.tryParse(mid);
      if (id != null) menu[id] = item;
    }
  }
  return menu;
}

/// Unlike group folders, UP assistants are menu links in SessionMain.
/// Only use the linked identity for an in-app chat, never navigate to its URL.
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
      final mid = row.message(1)?.message(1)?.integer(1);
      if (mid == null ||
          !_assistants.contains(mid) ||
          entries.containsKey(mid)) {
        continue;
      }
      if (_session(row, null) case final entry?) entries[mid] = entry;
    }
    return ApiPage(List.unmodifiable(entries.values), hasMore: false);
  } on FormatException {
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
}

/// A decimal timestamp belongs to the Web list, even if an App credential
/// becomes available between pages. App offsets are scoped to a single list.
Future<ApiPage<ApiInboxEntry>?> grpcSessions(
  BiliApiClient api, {
  String? cursor,
  ApiSessionFolder? folder,
  ApiRequestContext? context,
}) async {
  if (cursor != null && RegExp(r'^[0-9]+$').hasMatch(cursor)) return null;
  final main = folder == null;
  final endpoint = main ? 'message_sessions' : 'message_center_assistants';
  final pageType = switch (folder) {
    null => 1,
    ApiSessionFolder.unfollowed => 2,
    ApiSessionFolder.stranger => 3,
    ApiSessionFolder.fanGroups => _groupPage,
  };
  final active = api.boundedReadContext(context);
  // The home page may consist entirely of links (e.g. system notices).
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
      final assistants = main
          ? _assistantMenu(reply).keys.toSet()
          : const <int>{};
      final entries = <ApiInboxEntry>[
        for (final row in reply.messages(main ? 5 : 3))
          ?_session(row, folder, assistants: assistants),
      ];
      final next = _cursor(reply.message(1), pageType);
      final more = next != null && seen.add(next);
      if (entries.isNotEmpty || !more || !main) {
        return ApiPage(
          List.unmodifiable(entries),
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
}) {
  final id = row.message(1);
  if (id == null || [1, 2, 3, 4, 5].where(id.has).length > 1) {
    throw const FormatException();
  }
  // Fold, system and customer IDs are discriminators or shop IDs. They
  // cannot be used as talker UIDs for chat, acknowledgements or writes.
  final folder = switch (id.message(3)?.integer(1)) {
    2 || 3 => ApiSessionFolder.fanGroups,
    4 => ApiSessionFolder.unfollowed,
    5 => ApiSessionFolder.stranger,
    _ => null,
  };
  final type = id.has(1)
      ? 1
      : id.has(2)
      ? 2
      : null;
  if (type == null && (folder == null || parent == folder)) return null;
  if (type != null &&
      parent != null &&
      type != (parent == ApiSessionFolder.fanGroups ? 2 : 1)) {
    return null;
  }
  final talker = type == null ? null : id.message(type)?.integer(1);
  if (type != null && (talker == null || talker <= 0)) {
    throw const FormatException();
  }
  final info = row.message(2);
  final name = info?.string(1) ?? '';
  final summary = row.message(4)?.string(1) ?? '';
  final micros = row.integer(5);
  final unread = row.message(3);
  return ApiInboxEntry(
    id: folder != null ? 'folder:${folder.name}' : '$type:$talker',
    folder: folder,
    userMid: talker?.toString(),
    sessionType: type,
    system:
        type != 1 ||
        _systemTalkers.contains(talker) ||
        assistants.contains(talker),
    title: name.isNotEmpty
        ? name
        : switch (folder) {
            ApiSessionFolder.unfollowed => '未关注人消息',
            ApiSessionFolder.stranger => '陌生人消息',
            ApiSessionFolder.fanGroups => '粉丝团',
            null => type == 2 ? '粉丝团 $talker' : '用户 $talker',
          },
    text: summary.isEmpty ? '暂无消息' : summary,
    avatarUrl: _avatar(info?.message(3)),
    time: micros > 0 && micros <= 8640000000000000000
        ? DateTime.fromMicrosecondsSinceEpoch(micros)
        : null,
    unread: switch (unread?.integer(1)) {
      1 => 1,
      2 => (unread?.integer(2) ?? 0).clamp(0, 2147483647),
      _ => 0,
    },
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
