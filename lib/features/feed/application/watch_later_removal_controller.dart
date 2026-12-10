import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../video/domain/video_actions_repository.dart';
import '../domain/home_repository.dart';
import 'home_repository_provider.dart';

final watchLaterRemovalProvider =
    NotifierProvider.family<
      WatchLaterRemovalController,
      WatchLaterRemovalState,
      String
    >(WatchLaterRemovalController.new);

final class WatchLaterRemovalState {
  const WatchLaterRemovalState({
    this.removed = const {},
    this.pending = const {},
    this.clearing,
    this.clearRevision = 0,
  });
  final Set<String> removed, pending;
  final WatchLaterClear? clearing;
  final int clearRevision;
  bool get busy => clearing != null || pending.isNotEmpty;
}

/// Shared by both account watch-later subtabs, so stale snapshots cannot revive a deletion.
final class WatchLaterRemovalController
    extends Notifier<WatchLaterRemovalState> {
  WatchLaterRemovalController(this.scope);
  final String scope;
  final _writes = <String, RequestCancellation>{};
  final _removed = <String>{};
  RequestCancellation? _cleanup;
  WatchLaterClear? _clearing;
  int _clearRevision = 0;

  @override
  WatchLaterRemovalState build() {
    ref.onDispose(() {
      _cleanup?.cancel();
      for (final token in _writes.values) {
        token.cancel();
      }
    });
    return const WatchLaterRemovalState();
  }

  void _publish() {
    state = WatchLaterRemovalState(
      removed: Set.unmodifiable(_removed),
      pending: Set.unmodifiable(_writes.keys),
      clearing: _clearing,
      clearRevision: _clearRevision,
    );
  }

  Future<bool> clear(WatchLaterClear mode) async {
    if (!ref.mounted || state.busy) return false;
    final repository = ref.read(homeRepositoryProvider);
    if (repository.accountScope != scope || !scope.startsWith('user:')) {
      return false;
    }
    if (repository is! HomeWatchLaterCleanupRepository) {
      throw const AppFailure(AppFailureKind.protocol, '当前无法清理稍后再看');
    }
    final epoch = ref.read(sessionEpochProvider)();
    final token = _cleanup = RequestCancellation();
    bool current() =>
        ref.mounted &&
        !token.isCancelled &&
        repository.accountScope == scope &&
        ref.read(sessionEpochProvider)() == epoch;
    _clearing = mode;
    _publish();
    try {
      await (repository as HomeWatchLaterCleanupRepository).clearWatchLater(
        mode,
        scope: scope,
        cancellation: token,
      );
      if (!current()) return false;
      _clearRevision++;
      return true;
    } on UnknownWriteOutcome {
      if (!current()) return false;
      rethrow;
    } on AppFailure catch (failure) {
      if (!current() || failure.kind == AppFailureKind.cancelled) return false;
      rethrow;
    } finally {
      _cleanup = null;
      _clearing = null;
      if (ref.mounted) _publish();
    }
  }

  /// Only a confirmed explicit add may lift a successful deletion tombstone.
  void restore(String bvid) {
    if (!ref.mounted || !_removed.remove(bvid)) return;
    _publish();
  }

  Future<bool> remove(
    HomeEntry entry, {
    RequestCancellation? cancellation,
  }) async {
    if (entry.kind != HomeEntryKind.video ||
        !RegExp(r'^[1-9]\d*$').hasMatch(entry.aid ?? '')) {
      throw const AppFailure(AppFailureKind.protocol, '稍后再看条目缺少视频标识，请刷新');
    }
    if (!ref.mounted ||
        _cleanup != null ||
        _writes.containsKey(entry.id) ||
        _removed.contains(entry.id)) {
      return false;
    }
    final repository = ref.read(homeRepositoryProvider);
    if (repository.accountScope != scope) return false;
    if (repository is! HomeWatchLaterRepository) {
      throw const AppFailure(AppFailureKind.protocol, '当前无法删除稍后再看');
    }
    if (_writes.length >= 8 || _removed.length >= 500) {
      throw const AppFailure(AppFailureKind.protocol, '本次浏览的删除操作已达上限');
    }
    final token = RequestCancellation();
    cancellation?.onCancel(token.cancel);
    if (token.isCancelled) return false;
    bool current() =>
        ref.mounted && !token.isCancelled && repository.accountScope == scope;
    _writes[entry.id] = token;
    _publish();
    try {
      await (repository as HomeWatchLaterRepository).removeWatchLater(
        entry,
        scope: scope,
        cancellation: token,
      );
      if (!current()) return false;
      _removed.add(entry.id);
      return true;
    } on UnknownWriteOutcome {
      if (!current()) return false;
      rethrow;
    } on AppFailure catch (failure) {
      if (!current() || failure.kind == AppFailureKind.cancelled) return false;
      rethrow;
    } finally {
      _writes.remove(entry.id);
      if (ref.mounted) _publish();
    }
  }
}
