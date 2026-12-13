import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/user.dart';
import '../domain/dynamic_author.dart';
import 'home_controller.dart';

final dynamicAuthorsProvider = NotifierProvider.autoDispose
    .family<DynamicAuthorsController, DynamicAuthorsState, String>(
      DynamicAuthorsController.new,
      dependencies: [homeControllerProvider],
    );

final class DynamicAuthorsState {
  const DynamicAuthorsState({
    this.source = DynamicAuthorSource.recent,
    this.items = const [],
    this.selected,
    this.loading = false,
    this.hasMore = false,
    this.error,
  });

  final DynamicAuthorSource source;
  final List<DynamicAuthor> items;
  final DynamicAuthor? selected;
  final bool loading;
  final bool hasMore;
  final Object? error;
}

// A null list has never completed a read. An empty list is a valid result.
final class _AuthorDirectory {
  List<DynamicAuthor>? items;
  String? cursor;
  final seenCursors = <String>{};
  bool hasMore = false;
  Object? error;
}

final class DynamicAuthorsController extends Notifier<DynamicAuthorsState> {
  DynamicAuthorsController(this.scope);
  static const maxAuthors = 500;
  final String scope;
  RequestCancellation? _cancellation;
  int _generation = 0;
  final _recent = _AuthorDirectory();
  final _following = _AuthorDirectory();
  DynamicAuthorSource _source = DynamicAuthorSource.recent;
  _AuthorDirectory get _directory =>
      _source == DynamicAuthorSource.recent ? _recent : _following;
  final _dismissedUpdates = <UserId>{};

  @override
  DynamicAuthorsState build() {
    final generation = _generation;
    ref.onDispose(() {
      _generation++;
      _cancellation?.cancel();
    });
    Future<void>.microtask(() {
      if (ref.mounted && _generation == generation) return refresh();
    });
    return const DynamicAuthorsState(loading: true);
  }

  void _publish(DynamicAuthor? selected, {bool loading = false}) {
    final directory = _directory;
    state = DynamicAuthorsState(
      source: _source,
      items: directory.items ?? const [],
      selected: selected,
      loading: loading,
      hasMore: directory.hasMore,
      error: directory.error,
    );
  }

  Future<void> setSource(DynamicAuthorSource source) async {
    if (!ref.mounted || source == _source) return;
    _generation++;
    _cancellation?.cancel();
    _source = source;
    final items = _directory.items;
    if (items == null) return refresh();
    final selected = state.selected;
    _publish(
      selected == null
          ? null
          : items.where((item) => item.id == selected.id).firstOrNull ??
                selected,
    );
  }

  void select(UserId? id) {
    if (!ref.mounted) return;
    final selected = state.selected;
    var author = selected?.id == id
        ? selected
        : state.items.where((item) => item.id == id).firstOrNull;
    if (id != null && author == null) return;
    if (author != null) {
      // Reading an author via the following list also clears the cached dot.
      _dismissedUpdates.add(author.id);
      final items = _recent.items;
      if (items != null &&
          items.any((item) => item.id == id && item.hasUpdate)) {
        _recent.items = List.unmodifiable(
          items.map((item) => item.id == id ? item.withoutUpdate() : item),
        );
      }
      author = author.withoutUpdate();
    }
    if (selected != author) _publish(author, loading: state.loading);
  }

  Future<void> refresh() => _load(refresh: true);
  Future<void> loadMore() => !state.loading && state.hasMore
      ? _load(refresh: _directory.cursor == null)
      : Future.value();

  Future<void> _load({required bool refresh}) async {
    if (!ref.mounted) return;
    final repository = ref.read(homeRepositoryProvider);
    if (repository is! HomeDynamicRepository) return;
    if (repository.accountScope != scope) return;
    final directory = _directory;
    final recent = _source == DynamicAuthorSource.recent;
    final generation = ++_generation;
    _cancellation?.cancel();
    final cancellation = _cancellation = RequestCancellation();
    bool current() =>
        ref.mounted &&
        generation == _generation &&
        !cancellation.isCancelled &&
        repository.accountScope == scope;
    // Clicks made during a recent refresh still win over its snapshot.
    if (refresh && recent) _dismissedUpdates.clear();
    directory.error = null;
    _publish(state.selected, loading: true);
    try {
      final page = await (repository as HomeDynamicRepository)
          .loadDynamicAuthors(
            scope: scope,
            source: _source,
            cursor: refresh ? null : directory.cursor,
            cancellation: cancellation,
          );
      if (!current()) return;
      // Keep the previous page position if a switch cancels a refresh.
      if (refresh) directory.seenCursors.clear();
      final next = page.nextCursor;
      if (page.hasMore &&
          (next == null ||
              next.isEmpty ||
              directory.seenCursors.contains(next))) {
        throw const AppFailure(AppFailureKind.protocol, 'UP 主列表分页没有前进，请重试');
      }
      // Preserve each endpoint's order. Only the recent-update list is capped.
      final unique = <UserId, DynamicAuthor>{
        if (!refresh)
          for (final item in state.items) item.id: item,
      };
      for (final item in page.items) {
        if (recent &&
            unique.length >= maxAuthors &&
            !unique.containsKey(item.id)) {
          break;
        }
        unique[item.id] = _dismissedUpdates.contains(item.id)
            ? item.withoutUpdate()
            : item;
      }
      if (!refresh && page.hasMore && unique.length == state.items.length) {
        throw const AppFailure(AppFailureKind.protocol, '没有新的 UP 主，可重试继续加载');
      }
      directory.cursor = next;
      if (next != null) directory.seenCursors.add(next);
      final selected = state.selected;
      directory.items = List.unmodifiable(unique.values);
      directory.hasMore =
          page.hasMore && (!recent || unique.length < maxAuthors);
      // A directory change never changes which author's feed is open.
      _publish(unique[selected?.id] ?? selected);
    } catch (error) {
      if (!current() ||
          error is AppFailure && error.kind == AppFailureKind.cancelled) {
        return;
      }
      if (refresh) directory.cursor = null;
      directory.error = error;
      _publish(state.selected);
    }
  }
}
