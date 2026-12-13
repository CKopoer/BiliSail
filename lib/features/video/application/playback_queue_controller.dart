import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../core/network/api_requests.dart';
import '../../auth/application/auth_controller.dart';
import '../../profile/domain/profile_repository.dart';
import '../../profile/application/profile_controller.dart';
import '../../feed/application/home_repository_provider.dart';
import '../../feed/application/watch_later_removal_controller.dart';
import '../../feed/application/favorite_playback_queue.dart';
import '../../feed/domain/home_repository.dart';
import '../domain/video_queue_order.dart';
import '../domain/watch_later_queue.dart';
import 'watch_later_queue_registry.dart';

final playbackQueueProvider = NotifierProvider.autoDispose
    .family<PlaybackQueueController, PlaybackQueueState, String>(
      PlaybackQueueController.new,
    );

final class PlaybackQueueState {
  const PlaybackQueueState({
    this.queue,
    this.loading = false,
    this.message,
    this.direction = 1,
    this.restartPending = false,
  });
  final WatchLaterQueue? queue;
  final bool loading;
  final String? message;
  final int direction;
  final bool restartPending;
  String? messageFor(int pageDirection) =>
      direction == pageDirection ? message : null;
}

/// The playback page owns the bounded window and its independent requests.
class PlaybackQueueController extends Notifier<PlaybackQueueState> {
  PlaybackQueueController(this.id);
  final String id;
  RequestCancellation? _read;
  Future<void>? _pending;
  List<PlaybackQueuePage>? _reverseRestartPages;
  final Map<int, int> _emptyPages = {};

  @override
  PlaybackQueueState build() {
    _read?.cancel();
    _pending = null;
    _reverseRestartPages = null;
    _emptyPages.clear();
    final original = ref.read(watchLaterQueueRegistryProvider).peek(id);
    if (original == null) return const PlaybackQueueState();
    if (original.isWatchLater) return PlaybackQueueState(queue: original);
    ref.watch(authControllerProvider);
    final scope = original.homeSource != null
        ? ref.read(homeRepositoryProvider).accountScope
        : ref.read(profileRepositoryProvider).accountScope;
    final epoch = original.homeSource != null
        ? ref.read(sessionEpochProvider)()
        : ref.read(profileRepositoryProvider).sessionEpoch;
    ref.onDispose(() => _read?.cancel());
    return PlaybackQueueState(
      queue: ref
          .read(watchLaterQueueRegistryProvider)
          .resolve(id, scope: scope, sessionEpoch: epoch),
    );
  }

  /// Called only after a related card's write succeeds. Keep the route's
  /// snapshot in sync so opening the new item stays in the same queue.
  void onWatchLaterAdded(VideoId current, VideoSummary video) {
    if (!ref.mounted) return;
    final queue = state.queue;
    if (queue == null ||
        !queue.isWatchLater ||
        queue.sessionEpoch != ref.read(sessionEpochProvider)() ||
        queue.scope != ref.read(homeRepositoryProvider).accountScope ||
        !video.id.isValid) {
      return;
    }
    final existing = queue.indexOf(video.id);
    if (existing == 0) return;
    final registry = ref.read(watchLaterQueueRegistryProvider);
    if (!identical(registry.peek(id), queue)) return;
    var retained = queue;
    if (existing < 0 &&
        queue.items.length >= WatchLaterQueueRegistry.maximumItems) {
      final removed = ref.read(watchLaterRemovalProvider(queue.scope)).removed;
      retained = queue.withoutRemoved(removed, current: current);
      if (retained.items.length >= WatchLaterQueueRegistry.maximumItems) return;
    }
    final updated = retained.prependWatchLater(
      existing < 0
          ? WatchLaterQueueItem(video: video, aid: video.aid)
          : queue.items[existing],
    );
    registry.update(updated);
    state = PlaybackQueueState(queue: updated);
  }

  void rememberCurrent(VideoId current) {
    final queue = state.queue;
    if (queue == null || queue.pages.isEmpty) return;
    final updated = queue.withPages(queue.pages, current: current);
    ref.read(watchLaterQueueRegistryProvider).update(updated);
    state = PlaybackQueueState(
      queue: updated,
      loading: state.loading,
      message: state.message,
      direction: state.direction,
    );
  }

  Future<void> loadMore(VideoId current) {
    final queue = state.queue;
    if (queue == null || !queue.hasMore) return Future.value();
    return _request(queue.nextPage, current, 1);
  }

  Future<void> loadPrevious(VideoId current) {
    final queue = state.queue;
    if (queue == null || !queue.hasPrevious) return Future.value();
    return _request(queue.pages.first.page - 1, current, -1);
  }

  Future<void> prepareAdjacent(
    VideoId current,
    int step, {
    VideoQueueSequence sequence = VideoQueueSequence.sequential,
  }) async {
    final direction = step * sequence.pageDirection;
    final pending = _pending;
    if (pending != null) await pending;
    if (!ref.mounted) return;
    var queue = state.queue;
    if (queue == null) return;
    if (queue.indexOf(current) < 0) {
      if (sequence.adjacent(queue, current, step) != null) return;
      final page = queue.pageOf(current);
      if (page == null) return;
      await _request(page, current, direction, replace: true);
      if (!ref.mounted || state.message != null) return;
    }
    for (var attempt = 0; attempt < 3 && ref.mounted; attempt++) {
      queue = state.queue;
      if (queue == null || sequence.adjacent(queue, current, step) != null) {
        return;
      }
      if (!queue.hasPageInDirection(direction)) return;
      await (direction > 0 ? loadMore(current) : loadPrevious(current));
      if (!ref.mounted || state.message != null) return;
    }
  }

  /// Find the start in playback order when it is outside the loaded window.
  Future<void> prepareFirst(VideoId current, {bool reversed = false}) async {
    final pending = _pending;
    if (pending != null) await pending;
    if (!ref.mounted) return;
    final queue = state.queue;
    final direction = reversed ? -1 : 1;
    if (queue == null ||
        queue.hasPageInDirection(direction) ||
        !queue.hasPageInDirection(-direction)) {
      return;
    }
    await _request(
      reversed ? queue.nextPage : 1,
      current,
      direction,
      replace: !reversed,
      restart: true,
    );
  }

  void cancelRestart() {
    if (!state.restartPending) return;
    _read?.cancel();
    _pending = null;
    _reverseRestartPages = null;
    state = PlaybackQueueState(queue: state.queue);
  }

  Future<void> _request(
    int page,
    VideoId current,
    int direction, {
    bool replace = false,
    bool restart = false,
  }) {
    final pending = _pending;
    if (pending != null) return pending;
    late final Future<void> next;
    next =
        _loadPage(
          page,
          current,
          direction,
          replace: replace,
          restart: restart,
        ).whenComplete(() {
          if (identical(_pending, next)) _pending = null;
        });
    return _pending = next;
  }

  Future<void> _loadPage(
    int page,
    VideoId current,
    int direction, {
    required bool replace,
    required bool restart,
  }) async {
    final queue = state.queue;
    final source = queue?.profileSource;
    final home = queue?.homeSource;
    if (queue == null || (source == null && home == null) || page < 1) return;
    final label = home != null || source?.folderId != null ? '收藏夹视频' : '投稿';
    String scope() => home != null
        ? ref.read(homeRepositoryProvider).accountScope
        : ref.read(profileRepositoryProvider).accountScope;
    int epoch() => home != null
        ? ref.read(sessionEpochProvider)()
        : ref.read(profileRepositoryProvider).sessionEpoch;
    final read = _read = RequestCancellation();
    bool valid() =>
        ref.mounted &&
        identical(_read, read) &&
        !read.isCancelled &&
        scope() == queue.scope &&
        epoch() == queue.sessionEpoch &&
        ref
                .read(watchLaterQueueRegistryProvider)
                .resolve(
                  id,
                  scope: queue.scope,
                  sessionEpoch: queue.sessionEpoch,
                ) !=
            null;
    if (!valid()) return;
    final reverseRestart = restart && direction < 0;
    if (!reverseRestart) _reverseRestartPages = null;
    state = PlaybackQueueState(
      queue: queue,
      loading: true,
      direction: direction,
      restartPending: restart,
    );
    try {
      if (reverseRestart) {
        final pages = _reverseRestartPages ??= [...queue.pages];
        await _readToEnd(pages, source, home, read).timeout(
          const Duration(seconds: 30),
          onTimeout: () {
            throw AppFailure(AppFailureKind.timeout, '$label加载超时，请重试');
          },
        );
        if (!valid()) return;
        final updated = queue.withPages(pages, current: current);
        _reverseRestartPages = null;
        ref.read(watchLaterQueueRegistryProvider).update(updated);
        state = PlaybackQueueState(queue: updated, direction: direction);
        return;
      }
      final result = await _readPage(source, home, page, read).timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          throw AppFailure(AppFailureKind.timeout, '$label加载超时，请重试');
        },
      );
      if (!valid()) return;
      final known = replace
          ? <VideoId>{}
          : queue.items.map((item) => item.video.id).toSet();
      final added = result.items
          .where((item) => known.add(item.video.id))
          .toList();
      if (replace && added.isEmpty) {
        throw AppFailure(AppFailureKind.notFound, '当前视频所在页暂无可播放内容');
      }
      final incoming = PlaybackQueuePage(
        page: page,
        items: added.take(WatchLaterQueue.maximumPagedItems).toList(),
        hasMore: result.hasMore,
      );
      final pages = replace
          ? [incoming]
          : direction > 0
          ? [...queue.pages, incoming]
          : [incoming, ...queue.pages];
      _trimPages(pages, direction);
      final latest = state.queue ?? queue;
      final updated = latest.withPages(
        pages,
        current: current,
        truncated: added.length > WatchLaterQueue.maximumPagedItems,
      );
      final empty = _emptyPages[direction] = added.isEmpty
          ? (_emptyPages[direction] ?? 0) + 1
          : 0;
      ref.read(watchLaterQueueRegistryProvider).update(updated);
      state = PlaybackQueueState(
        queue: updated,
        direction: direction,
        message: empty >= 3 && updated.hasPageInDirection(direction)
            ? '连续多页没有新$label，请重试继续加载'
            : null,
      );
    } on AppFailure catch (error) {
      if (valid()) {
        state = PlaybackQueueState(
          queue: queue,
          direction: direction,
          message: error.kind == AppFailureKind.cancelled
              ? null
              : error.message,
          restartPending: restart,
        );
      }
    } catch (_) {
      if (valid()) {
        state = PlaybackQueueState(
          queue: queue,
          direction: direction,
          message: '$label暂时无法加载，请重试',
          restartPending: restart,
        );
      }
    } finally {
      read.cancel();
    }
  }

  void _trimPages(List<PlaybackQueuePage> pages, int direction) {
    var count = pages.fold(0, (sum, page) => sum + page.items.length);
    while (pages.length > 1 &&
        (count > WatchLaterQueue.maximumPagedItems ||
            pages.length > WatchLaterQueue.maximumPagedItems)) {
      count -= pages
          .removeAt(direction > 0 ? 0 : pages.length - 1)
          .items
          .length;
    }
  }

  // The captured query may include a keyword or sort unavailable on the
  // medialist endpoint. Walk its existing pages and publish only the tail.
  Future<void> _readToEnd(
    List<PlaybackQueuePage> pages,
    ProfileVideoQueueSource? profile,
    HomeQueueSource? home,
    RequestCancellation cancellation,
  ) async {
    var empty = 0;
    while (pages.last.hasMore) {
      final result = await _readPage(
        profile,
        home,
        pages.last.page + 1,
        cancellation,
      );
      if (cancellation.isCancelled) {
        throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
      }
      final known = {
        for (final page in pages) ...page.items.map((e) => e.video.id),
      };
      final items = result.items
          .where((item) => known.add(item.video.id))
          .take(WatchLaterQueue.maximumPagedItems)
          .toList();
      empty = items.isEmpty ? empty + 1 : 0;
      pages.add(
        PlaybackQueuePage(
          page: result.page,
          items: items,
          hasMore: result.hasMore,
        ),
      );
      _trimPages(pages, 1);
      if (empty >= 3 && result.hasMore) {
        throw const AppFailure(AppFailureKind.protocol, '连续多页没有新视频，请重试');
      }
    }
  }

  Future<PlaybackQueuePage> _readPage(
    ProfileVideoQueueSource? profile,
    HomeQueueSource? home,
    int page,
    RequestCancellation cancellation,
  ) async {
    if (home != null) {
      final result = await ref
          .read(homeRepositoryProvider)
          .loadWithFavoriteFilter(
            home.query,
            filter: home.filter,
            page: page,
            cursor: home.cursor,
            cancellation: cancellation,
          );
      return PlaybackQueuePage(
        page: page,
        items: homeQueueItems(result.items),
        hasMore: result.hasMore,
      );
    }
    if (profile == null) {
      throw const AppFailure(AppFailureKind.protocol, '播放列表来源无效');
    }
    final result = await ref
        .read(profileRepositoryProvider)
        .loadEntries(
          profile.userId,
          profile.folderId == null
              ? ProfileSection.videos
              : ProfileSection.folders,
          page: page,
          order: profile.order,
          keyword: profile.keyword,
          folderId: profile.folderId,
          cancellation: cancellation,
        );
    return PlaybackQueuePage(
      page: page,
      items: profileQueueItems(result.items),
      hasMore: result.hasMore && !result.isHidden,
    );
  }
}
