import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/danmaku_interaction.dart';

final danmakuInteractionRepositoryProvider =
    Provider<DanmakuInteractionRepository>(
      (ref) => throw UnimplementedError('DanmakuInteractionRepository'),
    );

/// One selection only. No subscriptions to playback position or frame ticks.
final class DanmakuInteractionController extends ChangeNotifier {
  DanmakuInteractionController(this.repository, this.target, this._isCurrent);
  final DanmakuInteractionRepository repository;
  final DanmakuTarget target;
  final bool Function() _isCurrent;
  final _read = RequestCancellation();
  bool get _current => !_read.isCancelled && _isCurrent();
  bool get signedIn => repository.signedIn;
  DanmakuLikes? likes;
  bool loading = false;
  bool writing = false;
  bool reported = false;
  String? message;

  Future<void> load() async {
    if (!_current || loading || writing || !signedIn) return;
    await _fetch();
  }

  Future<void> _fetch() async {
    loading = true;
    message = null;
    notifyListeners();
    try {
      final result = await repository.likes(target, _read);
      if (_current) likes = result;
    } on AppFailure catch (error) {
      if (_current &&
          error.kind != AppFailureKind.cancelled &&
          message == null) {
        message = '点赞状态读取失败，点击重试';
      }
    } finally {
      loading = false;
      if (_current) notifyListeners();
    }
  }

  Future<void> toggleLike() async {
    final before = likes;
    if (!_current || before == null || loading || writing || !signedIn) return;
    writing = true;
    message = null;
    notifyListeners();
    try {
      final result = await repository.setLiked(target, !before.liked);
      if (!_current) return;
      if (result == DanmakuWriteResult.accepted) {
        likes = (
          liked: !before.liked,
          count: before.liked
              ? (before.count > 0 ? before.count - 1 : 0)
              : before.count + 1,
        );
      } else {
        // A duplicate or timeout does not establish the new count. Read once,
        // never replay the write or guess the inverse action.
        likes = null;
        await _fetch();
      }
    } on AppFailure catch (error) {
      if (_current && error.kind != AppFailureKind.cancelled) {
        message = error.message;
      }
    } finally {
      writing = false;
      if (_current) notifyListeners();
    }
  }

  Future<void> report(int reason, String content) async {
    if (!_current || writing || reported || target.own || !signedIn) return;
    writing = true;
    message = null;
    notifyListeners();
    try {
      final result = await repository.report(target, reason, content);
      if (!_current) return;
      reported = result != DanmakuWriteResult.uncertain;
      message = switch (result) {
        DanmakuWriteResult.accepted => '举报已提交',
        DanmakuWriteResult.duplicate => '已举报过这条弹幕',
        DanmakuWriteResult.uncertain => '举报可能已提交，请核对后再决定是否重新举报',
      };
    } on AppFailure catch (error) {
      if (_current && error.kind != AppFailureKind.cancelled) {
        message = error.message;
      }
    } finally {
      writing = false;
      if (_current) notifyListeners();
    }
  }

  @override
  void dispose() {
    _read.cancel();
    super.dispose();
  }
}
