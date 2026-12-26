import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../../auth/application/auth_controller.dart';
import '../../dynamic/application/dynamic_compose_choices.dart';
import '../../dynamic/domain/dynamic_draft.dart';
import '../../messages/application/messages_controller.dart';
import '../../messages/domain/message_repository.dart';
import '../domain/video_actions_repository.dart';
import '../domain/video_share.dart';

final videoShareRepositoryProvider = Provider<VideoShareRepository>(
  (ref) => throw UnimplementedError('VideoShareRepository'),
);

// Only the session list is read. Opening a recipient picker must not mark
// anything as read, fetch private conversations or change the inbox selection.
final videoRecipientsProvider = FutureProvider.autoDispose
    .family<List<DynamicMention>, String>((ref, keyword) async {
      final (signedIn, own) = ref.watch(
        authControllerProvider.select((s) => (s.isSignedIn, s.mid)),
      );
      if (!signedIn || own == null) return const [];
      final users = <String, DynamicMention>{};
      if (keyword.isEmpty) {
        final request = RequestCancellation();
        ref.onDispose(request.cancel);
        final repo = ref.watch(messageRepositoryProvider);
        final epoch = repo.sessionEpoch;
        final page = await repo.inbox(
          InboxSection.private,
          cancellation: request,
        );
        if (!ref.mounted ||
            repo.sessionEpoch != epoch ||
            repo.accountScope != 'user:$own') {
          return const [];
        }
        for (final entry in page.items) {
          final id = entry.userId;
          if (entry.canSend && id != null && id.isValid && id.value != own) {
            users[id.value] = DynamicMention(
              id.value,
              entry.title,
              avatar: entry.avatarUrl,
            );
          }
        }
      }
      if (users.isEmpty) {
        final results = await ref.watch(
          dynamicComposeMentionsProvider(keyword).future,
        );
        for (final user in results) {
          if (user.id != own && UserId.tryParse(user.id) != null) {
            users[user.id] = user;
          }
        }
      }
      return users.values.toList(growable: false);
    }, retry: (_, _) => null);

enum ShareDelivery {
  sent('已发送'),
  failed('发送失败'),
  uncertain('发送结果待核对'),
  noteFailed('卡片已发送，留言失败'),
  noteUncertain('卡片已发送，留言待核对');

  const ShareDelivery(this.label);
  final String label;
}

final videoShareControllerProvider = NotifierProvider.autoDispose
    .family<VideoShareController, VideoShareState, String>(
      VideoShareController.new,
    );

class VideoShareState {
  const VideoShareState({
    this.busy = false,
    this.results = const {},
    this.error,
    this.publishUncertain = false,
  });
  final bool busy, publishUncertain;
  final Map<UserId, ShareDelivery> results;
  final String? error;
}

class VideoShareController extends Notifier<VideoShareState> {
  VideoShareController(this.aid);
  final String aid;
  late VideoShareRepository _repo;
  late (String, int) _account;
  late RequestCancellation _request;
  KeepAliveLink? _pendingCheck;

  @override
  VideoShareState build() {
    final repo = _repo = ref.watch(videoShareRepositoryProvider);
    ref.watch(
      authControllerProvider.select(
        (s) => (s.status, s.mid, repo.sessionEpoch),
      ),
    );
    _account = (repo.accountScope, repo.sessionEpoch);
    _request = RequestCancellation();
    ref.onDispose(_request.cancel);
    _pendingCheck = null;
    return const VideoShareState();
  }

  bool _current(RequestCancellation request) =>
      ref.mounted &&
      !request.isCancelled &&
      identical(request, _request) &&
      _account == (_repo.accountScope, _repo.sessionEpoch) &&
      ref.read(authControllerProvider).isSignedIn &&
      _account.$1 == 'user:${ref.read(authControllerProvider).mid}';

  // Preserve only unresolved writes across closing and reopening the dialog.
  void _finish(VideoShareState next) {
    state = next;
    if (state.publishUncertain ||
        state.results.containsValue(ShareDelivery.uncertain)) {
      _pendingCheck ??= ref.keepAlive();
    } else {
      _pendingCheck?.close();
      _pendingCheck = null;
    }
  }

  void acknowledge({UserId? recipient}) {
    if (state.busy) return;
    final results = {...state.results};
    if (recipient != null && results[recipient] == ShareDelivery.uncertain) {
      results.remove(recipient);
    }
    _finish(
      VideoShareState(
        results: results,
        publishUncertain: recipient != null && state.publishUncertain,
      ),
    );
  }

  Future<bool> publish(String text) async {
    final request = _request;
    if (state.busy ||
        state.publishUncertain ||
        !_current(request) ||
        text.runes.length > 1000) {
      return false;
    }
    state = VideoShareState(busy: true, results: state.results);
    try {
      await _repo.publish(aid, text.trim(), request);
      if (!_current(request)) return false;
      _finish(VideoShareState(results: state.results));
      return true;
    } on Exception catch (error) {
      if (!_current(request)) return false;
      final uncertain = error is UnknownWriteOutcome;
      _finish(
        VideoShareState(
          results: state.results,
          publishUncertain: uncertain,
          error: uncertain
              ? '发布结果未确认，请先核对自己的动态'
              : error is AppFailure
              ? error.message
              : '发布失败，请稍后重试',
        ),
      );
      return false;
    }
  }

  Future<bool> send(
    VideoShare video,
    Iterable<UserId> selected,
    String note,
  ) async {
    final request = _request;
    final ids = selected.toSet();
    if (state.busy ||
        !_current(request) ||
        ids.isEmpty ||
        video.detail.aid != aid ||
        video.authorId == null ||
        note.runes.length > 100 ||
        ids.any((id) => !id.isValid || 'user:${id.value}' == _account.$1)) {
      return false;
    }
    final results = {...state.results};
    void progress() => state = VideoShareState(
      busy: true,
      results: Map.unmodifiable(results),
      publishUncertain: state.publishUncertain,
    );
    progress();
    for (final id in ids) {
      if (!_current(request)) return false;
      if (results[id] != null && results[id] != ShareDelivery.failed) continue;
      var cardSent = false;
      try {
        await _repo.sendCard(video, id, request);
        if (!_current(request)) return false;
        cardSent = true;
        if (note.trim().isNotEmpty) {
          await _repo.sendNote(id, note.trim(), request);
        }
        results[id] = ShareDelivery.sent;
      } on Exception catch (error) {
        final uncertain = error is UnknownWriteOutcome;
        results[id] = cardSent
            ? (uncertain
                  ? ShareDelivery.noteUncertain
                  : ShareDelivery.noteFailed)
            : (uncertain ? ShareDelivery.uncertain : ShareDelivery.failed);
        if (error is AppFailure &&
            const {
              AppFailureKind.rateLimited,
              AppFailureKind.authentication,
              AppFailureKind.cancelled,
            }.contains(error.kind)) {
          break;
        }
      }
      if (!_current(request)) return false;
      progress();
    }
    if (!_current(request)) return false;
    final complete = ids.every((id) => results[id] == ShareDelivery.sent);
    _finish(
      VideoShareState(
        publishUncertain: state.publishUncertain,
        results: Map.unmodifiable(results),
        error: complete ? null : '请查看各收件人的结果，已发送的卡片不会重复发送',
      ),
    );
    return complete;
  }
}
