import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/library_repository.dart';

final libraryRepositoryProvider = Provider<LibraryRepository>(
  (ref) =>
      throw UnimplementedError('LibraryRepository must be provided by app'),
);

final historyProvider =
    NotifierProvider.autoDispose<HistoryController, HistoryState>(
      HistoryController.new,
    );

final class HistoryState {
  const HistoryState({
    this.category = HistoryCategory.all,
    this.keyword = '',
    this.items = const AsyncLoading(),
    this.hasMore = false,
    this.loadingMore = false,
    this.refreshing = false,
    this.pageError,
    this.limitReached = false,
    this.writeBusy = false,
    this.writeUncertain = false,
  });
  final AsyncValue<List<WatchHistoryEntry>> items;
  final HistoryCategory category;
  final String keyword;
  final bool hasMore, loadingMore, refreshing, limitReached;
  final Object? pageError;
  final bool writeBusy, writeUncertain;

  HistoryState withActivity({
    bool busy = false,
    bool? uncertain,
    bool refreshing = false,
  }) => HistoryState(
    category: category,
    keyword: keyword,
    items: items,
    hasMore: hasMore,
    refreshing: refreshing,
    pageError: pageError,
    limitReached: limitReached,
    writeBusy: busy,
    writeUncertain: uncertain ?? writeUncertain,
  );
}

final class HistoryController extends Notifier<HistoryState> {
  static const maxEntries = 500;
  RequestCancellation? _cancellation;
  int _generation = 0;
  String? _cursor;
  final Set<String> _seenCursors = {};
  int _emptyPages = 0;
  String _scope = '';
  int _epoch = 0;

  @override
  HistoryState build() {
    ref.watch(libraryRepositoryProvider);
    ref.onDispose(() {
      _generation++;
      _cancellation?.cancel();
    });
    Future<void>.microtask(refresh);
    return const HistoryState();
  }

  bool _current(int generation, RequestCancellation cancellation) =>
      ref.mounted &&
      generation == _generation &&
      !cancellation.isCancelled &&
      _scope == ref.read(libraryRepositoryProvider).accountScope &&
      _epoch == ref.read(sessionEpochProvider)();

  void _validateCursor(WatchHistoryPage page, {bool firstPage = false}) {
    if (page.hasMore &&
        (page.nextCursor == null ||
            !firstPage && _seenCursors.contains(page.nextCursor))) {
      throw const AppFailure(AppFailureKind.protocol, '历史分页游标没有前进，请刷新重试');
    }
  }

  List<WatchHistoryEntry> _merge(
    List<WatchHistoryEntry> before,
    List<WatchHistoryEntry> incoming,
  ) {
    final entries =
        <(HistoryContentType, String, String?), WatchHistoryEntry>{};
    for (final entry in [...before, ...incoming]) {
      final key = entry.identity;
      final old = entries[key];
      if (old == null || entry.watchedAt.isAfter(old.watchedAt)) {
        entries[key] = entry;
      }
    }
    return List.unmodifiable(entries.values.take(maxEntries));
  }

  void _accept(
    WatchHistoryPage page,
    List<WatchHistoryEntry> items,
    int beforeCount, {
    bool refreshed = false,
  }) {
    _cursor = page.nextCursor;
    if (_cursor case final cursor?) _seenCursors.add(cursor);
    _emptyPages = items.length == beforeCount ? _emptyPages + 1 : 0;
    final limit = items.length >= maxEntries;
    state = HistoryState(
      category: state.category,
      keyword: state.keyword,
      items: AsyncData(items),
      hasMore: page.hasMore && !limit,
      limitReached: limit,
      writeUncertain: !refreshed && state.writeUncertain,
      pageError: page.hasMore && !limit && _emptyPages >= 3
          ? const AppFailure(AppFailureKind.protocol, '连续多页没有新增记录，可重试继续加载')
          : null,
    );
  }

  Future<void> selectCategory(HistoryCategory category) async {
    if (!ref.mounted || category == state.category) return;
    await _reload(category: category);
  }

  Future<void> search(String keyword) => _reload(keyword: keyword.trim());

  Future<void> refresh() => _reload();

  Future<void> refreshOnReturn() async {
    if (!ref.mounted || state.items.isLoading || state.refreshing) return;
    await _reload(retainItems: state.items.hasValue);
  }

  Future<void> _reload({
    HistoryCategory? category,
    String? keyword,
    bool retainItems = false,
  }) async {
    if (!ref.mounted || state.writeBusy) return;
    category ??= state.category;
    keyword ??= state.keyword;
    final uncertain = state.writeUncertain;
    final repository = ref.read(libraryRepositoryProvider);
    final epoch = ref.read(sessionEpochProvider)();
    final retain =
        retainItems && _scope == repository.accountScope && _epoch == epoch;
    final generation = ++_generation;
    _cancellation?.cancel();
    final cancellation = RequestCancellation();
    _cancellation = cancellation;
    _scope = repository.accountScope;
    _epoch = epoch;
    state = retain
        ? state.withActivity(refreshing: true)
        : HistoryState(
            category: category,
            keyword: keyword,
            writeUncertain: uncertain,
          );
    try {
      final page = await repository.loadHistory(
        category: category,
        keyword: keyword,
        cancellation: cancellation,
      );
      if (!_current(generation, cancellation)) return;
      // A failed background read must leave the previous cursor usable.
      _validateCursor(page, firstPage: true);
      _seenCursors.clear();
      _emptyPages = 0;
      _accept(page, _merge(const [], page.items), 0, refreshed: true);
    } catch (error, stack) {
      if (!_current(generation, cancellation)) return;
      if (retain) {
        state = state.withActivity();
        return;
      }
      if (error is AppFailure && error.kind == AppFailureKind.cancelled) return;
      state = HistoryState(
        category: category,
        keyword: keyword,
        items: AsyncError(error, stack),
        writeUncertain: uncertain,
      );
    }
  }

  Future<void> loadMore() async {
    final items = state.items.asData?.value;
    final cancellation = _cancellation;
    if (items == null ||
        cancellation == null ||
        !state.hasMore ||
        state.loadingMore) {
      return;
    }
    if (state.writeBusy || state.refreshing) return;
    final generation = _generation;
    if (!_current(generation, cancellation)) return;
    _emptyPages = state.pageError == null ? _emptyPages : 0;
    state = HistoryState(
      category: state.category,
      keyword: state.keyword,
      items: AsyncData(items),
      hasMore: true,
      loadingMore: true,
      writeUncertain: state.writeUncertain,
    );
    try {
      final page = await ref
          .read(libraryRepositoryProvider)
          .loadHistory(
            category: state.category,
            keyword: state.keyword,
            cursor: _cursor,
            cancellation: cancellation,
          );
      if (!_current(generation, cancellation)) return;
      _validateCursor(page);
      _accept(page, _merge(items, page.items), items.length);
    } catch (error) {
      if (!_current(generation, cancellation) ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return;
      }
      state = HistoryState(
        category: state.category,
        keyword: state.keyword,
        items: AsyncData(items),
        hasMore: true,
        pageError: error,
        writeUncertain: state.writeUncertain,
      );
    }
  }

  Future<bool> delete(WatchHistoryEntry entry) async {
    final key = entry.deletionKey;
    if (key == null ||
        !RegExp(r'^(archive|pgc|live|article|article-list|cheese)_[1-9][0-9]*$')
            .hasMatch(key)) {
      throw const AppFailure(AppFailureKind.protocol, '该记录缺少历史标识，请刷新后重试');
    }
    if (!(state.items.asData?.value.contains(entry) ?? false)) return false;
    return _write(key);
  }

  Future<bool> clear() => _write(null);

  Future<bool> _write(String? deletionKey) async {
    if (!ref.mounted || state.writeBusy || state.items.asData == null) {
      return false;
    }
    if (deletionKey == null && state.writeUncertain) {
      throw const HistoryWriteUncertain();
    }
    final repository = ref.read(libraryRepositoryProvider);
    if (repository is! WatchHistoryMutations) {
      throw const AppFailure(AppFailureKind.protocol, '历史操作暂不可用');
    }
    final previous = _cancellation;
    if (previous == null || !_current(_generation, previous)) return false;
    // Invalidate reads before writing: a late page must not restore a deletion.
    final generation = ++_generation;
    previous.cancel();
    final cancellation = RequestCancellation();
    _cancellation = cancellation;
    state = state.withActivity(busy: true);
    try {
      final mutations = repository as WatchHistoryMutations;
      if (deletionKey == null) {
        await mutations.clearHistory(cancellation: cancellation);
      } else {
        await mutations.deleteHistory(deletionKey, cancellation: cancellation);
      }
      if (!_current(generation, cancellation)) return false;
      if (deletionKey == null) {
        _cursor = null;
        _seenCursors.clear();
        _emptyPages = 0;
        state = HistoryState(
          category: state.category,
          keyword: state.keyword,
          items: const AsyncData([]),
        );
      } else {
        final items = state.items.requireValue;
        state = HistoryState(
          category: state.category,
          keyword: state.keyword,
          items: AsyncData(
            List.unmodifiable(
              items.where((entry) => entry.deletionKey != deletionKey),
            ),
          ),
          hasMore: state.hasMore,
          pageError: state.pageError,
          limitReached: state.limitReached,
          writeUncertain: state.writeUncertain,
        );
      }
      return true;
    } on HistoryWriteUncertain {
      if (!_current(generation, cancellation)) return false;
      if (deletionKey == null) {
        state = state.withActivity(uncertain: true);
      }
      rethrow;
    } on AppFailure catch (failure) {
      if (!_current(generation, cancellation) ||
          failure.kind == AppFailureKind.cancelled) {
        return false;
      }
      rethrow;
    } finally {
      if (_current(generation, cancellation) && state.writeBusy) {
        state = state.withActivity();
      }
    }
  }
}
