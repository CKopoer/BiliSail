import '../api_client.dart';
import '../grpc/proto.dart';
import '../models.dart';
import '../models/message_models.dart';
import 'grpc_sessions.dart';

final class MessageManagementClient {
  const MessageManagementClient(this.api);
  final BiliApiClient api;
  static const _im = '/bilibili.app.im.v1.im';

  ProtoWriter _privateId(String mid) {
    final id = int.tryParse(mid, radix: 10);
    if (id == null || id <= 0) throw ArgumentError('Invalid talker');
    return ProtoWriter()..message(1, ProtoWriter()..integer(1, id));
  }

  /// Explicit read-all for a session page which advertised that action.
  /// A null folder identifies the main private inbox.
  Future<void> clearPageUnread(
    ApiSessionFolder? folder, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'message_clear_page_unread';
    final reply = await api.requestGrpc(
      '$_im/ClearUnread',
      endpoint,
      ProtoWriter()..integer(1, sessionPageType(folder)),
      context: context,
    );
    if (reply == null) {
      throw const ApiFailure(ApiFailureCategory.authentication, endpoint);
    }
  }

  Future<void> setPinned(
    String talkerMid,
    bool pinned, {
    ApiRequestContext? context,
  }) async {
    _mid(talkerMid);
    if (api.hasGrpcIdentity) {
      final reply = await api.requestGrpc(
        pinned ? '$_im/PinSession' : '$_im/UnpinSession',
        'message_set_pinned',
        ProtoWriter()..message(1, _privateId(talkerMid)),
        context: context,
      );
      if (reply != null) return;
    }
    await api.submitMessageForm(
      '/session_svr/v1/session_svr/set_top',
      'message_set_pinned',
      {
        'talker_id': talkerMid,
        'session_type': '1',
        'op_type': pinned ? '0' : '1',
        'build': '0',
        'mobi_app': 'web',
      },
      context: context,
    );
  }

  Future<void> setMuted(
    String ownMid,
    String talkerMid,
    bool muted, {
    ApiRequestContext? context,
  }) async {
    _mid(ownMid);
    _mid(talkerMid);
    await api.submitMessageForm(
      '/link_setting/v1/link_setting/set_msg_dnd',
      'message_set_muted',
      {
        'uid': ownMid,
        'dnd_uid': talkerMid,
        'setting': muted ? '1' : '0',
        'build': '0',
        'mobi_app': 'web',
      },
      context: context,
    );
  }

  Future<void> removeConversation(
    String talkerMid, {
    ApiRequestContext? context,
  }) async {
    _mid(talkerMid);
    await api.submitMessageForm(
      '/session_svr/v1/session_svr/remove_session',
      'message_remove_conversation',
      {
        'talker_id': talkerMid,
        'session_type': '1',
        'build': '0',
        'mobi_app': 'web',
      },
      context: context,
    );
  }

  void _mid(String value) {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(value)) {
      throw ArgumentError('Invalid message user ID');
    }
  }
}
