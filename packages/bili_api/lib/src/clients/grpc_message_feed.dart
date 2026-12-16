part of 'message_client.dart';

/// App shortcuts 100/101 expose their own last-view field and cursor.
extension _GrpcMessageFeed on MessageClient {
  Future<ApiPage<ApiInboxEntry>> _appFeed(
    ApiInboxSection section,
    String? cursor,
    ApiRequestContext? context,
  ) async {
    const endpoint = 'message_feed';
    final tab = switch (section) {
      ApiInboxSection.likes => ApiMessageShortcut.likes.tabType,
      ApiInboxSection.replies => ApiMessageShortcut.replies.tabType,
      _ => throw ArgumentError('Invalid message feed section'),
    };
    final request = ProtoWriter()
      ..integer(2, 20)
      ..integer(3, tab);
    if (cursor != null) {
      final fields = cursor.split(':');
      if (fields.length != 5 || fields[0] != 'feed' || fields[1] != '$tab') {
        throw ArgumentError('Invalid message feed cursor');
      }
      final position = ProtoWriter();
      for (var i = 2; i <= 4; i++) {
        final value = int.tryParse(fields[i]);
        if (value == null || value < 0 || '$value' != fields[i]) {
          throw ArgumentError('Invalid message feed cursor');
        }
        position.integer(i, value);
      }
      request.message(1, position);
    }
    try {
      final reply = await api.requestGrpc(
        '${GrpcClient.gateway}/MsgFeedMsgList',
        endpoint,
        request,
        context: context,
      );
      if (reply == null) {
        throw const ApiFailure(ApiFailureCategory.authentication, endpoint);
      }
      final entries = <String, ApiInboxEntry>{};
      for (final card in [
        if (cursor == null) ...reply.messages(5),
        ...reply.messages(2),
      ]) {
        final entry = _feedCard(card, section);
        entries[entry.id] = entry;
      }
      final position = reply.message(1);
      final next =
          position == null ||
              position.integer(1) != 0 ||
              (position.integer(2) == 0 &&
                  position.integer(3) == 0 &&
                  position.integer(4) == 0)
          ? null
          : 'feed:$tab:${position.integer(2)}:${position.integer(3)}:${position.integer(4)}';
      return _page(entries.values.toList(), next != null, next, cursor);
    } on FormatException {
      _fail(endpoint);
    }
  }

  ApiInboxEntry _feedCard(ProtoMessage card, ApiInboxSection section) {
    final item = card.message(4);
    // MsgItem.oneof: reply, mention, danmaku, like, coin, favorite.
    final kind = item == null
        ? null
        : const [1, 2, 3, 4, 5, 6].where(item.has).firstOrNull;
    final detail = kind == null ? null : item?.message(kind);
    final common = detail?.message(1);
    final biz = kind == 1 || kind == 2 ? detail?.message(2) : null;
    final user = common?.messages(2).firstOrNull;
    final mid = _positiveDecimal(user?.integer(1));
    final name = _text(user?.string(2));
    final count = common?.integer(10) ?? 0;
    final verb = switch (kind) {
      1 => '回复了你',
      2 => '@了你',
      3 => '发送了弹幕',
      4 => '赞了你',
      5 => '投了币',
      6 => '收藏了你的内容',
      _ => '发来了互动消息',
    };
    final fields = {
      'native_uri': common?.string(9),
      'business_id': common?.integer(6),
      'subject_id': biz?.integer(1),
      'root_id': biz?.integer(2),
      'source_id': biz?.integer(3),
      'hide_reply_button': biz?.integer(kind == 1 ? 10 : 7),
    };
    final id =
        _positiveDecimal(card.integer(2)) ??
        _positiveDecimal(common?.integer(1));
    if (id == null) _fail('message_feed');
    return ApiInboxEntry(
      id: '$kind:$id',
      title: '${name.isEmpty ? '用户' : name}${count > 1 ? '等$count人' : ''}$verb',
      text: _firstText([
        biz?.string(5),
        if (kind == 1) biz?.string(13),
        _feedText(common?.message(11)),
        common?.string(8),
        if (common == null) '暂不支持此消息类型',
      ]),
      sourceText: kind == 1 ? _firstText([biz?.string(7), biz?.string(6)]) : '',
      sourceTitle: _text(common?.string(8)),
      sourceImageUrl: _uri(common?.string(7)),
      avatarUrl: _uri(user?.string(3)),
      userMid: mid,
      time: _time(card.integer(3)) ?? _time(common?.integer(4)),
      targetUrl: _notificationTarget(fields, section),
      replyContext: biz == null ? null : _replyContext(fields, name, mid),
    );
  }

  String _feedText(ProtoMessage? richText) {
    if (richText == null) return '';
    final text = StringBuffer();
    for (final paragraph in richText.messages(1)) {
      final body = paragraph.message(3);
      if (body == null) continue;
      if (text.isNotEmpty) text.writeln();
      for (final node in body.messages(1)) {
        final raw = node.string(2);
        text.write(raw.isEmpty ? node.message(3)?.string(1) ?? '' : raw);
      }
    }
    return text.toString();
  }
}
