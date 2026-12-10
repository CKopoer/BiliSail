import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_requests.dart';
import '../../../domain/app_failure.dart';
import '../../../domain/article_address.dart';
import '../../../domain/request_cancellation.dart';
import '../../auth/application/auth_controller.dart';
import '../domain/article_document.dart';
import '../domain/article_repository.dart';

final articleRepositoryProvider = Provider<ArticleRepository?>((ref) => null);

typedef ArticleReading = ({
  ArticleDocument document,
  Future<void> Function() markRead,
});

final articleProvider = FutureProvider.autoDispose
    .family<ArticleReading, ArticleAddress>(
      (ref, address) => _read(ref, (repository, cancellation) async {
        final epoch = ref.read(sessionEpochProvider)();
        final signedIn = ref.read(authControllerProvider).isSignedIn;
        final document = await repository.read(address, cancellation);
        var reported = false;
        Future<void> markRead() async {
          final cvId = document.cvId;
          if (reported ||
              !signedIn ||
              cvId == null ||
              document.accessMessage != null ||
              cancellation.isCancelled ||
              ref.read(sessionEpochProvider)() != epoch) {
            return;
          }
          reported = true;
          try {
            await repository.reportHistory(cvId, cancellation);
          } on AppFailure {
            // An uncertain write must not be replayed or interrupt reading.
          }
        }

        return (document: document, markRead: markRead);
      }),
      retry: (_, _) => null,
    );

final articleCollectionProvider = FutureProvider.autoDispose
    .family<ArticleCollection, ArticleCollectionId>(
      (ref, id) => _read(
        ref,
        (repository, cancellation) => repository.collection(id, cancellation),
      ),
      retry: (_, _) => null,
    );

final articleInfoProvider = FutureProvider.autoDispose
    .family<ArticleStats, String>(
      (ref, cvId) => _read(
        ref,
        (repository, cancellation) => repository.viewInfo(cvId, cancellation),
      ),
      retry: (_, _) => null,
    );

Future<T> _read<T>(
  Ref ref,
  Future<T> Function(ArticleRepository, RequestCancellation) load,
) async {
  final repository = ref.watch(articleRepositoryProvider);
  if (repository == null) {
    throw const AppFailure(AppFailureKind.unknown, '专栏服务暂不可用');
  }
  final epoch = _watchAccount(ref);
  final cancellation = RequestCancellation();
  ref.onDispose(cancellation.cancel);
  final value = await load(repository, cancellation);
  if (cancellation.isCancelled || ref.read(sessionEpochProvider)() != epoch) {
    throw const AppFailure(AppFailureKind.cancelled, '请求已取消');
  }
  return value;
}

int _watchAccount(Ref ref) {
  final current = ref.watch(sessionEpochProvider);
  return ref
      .watch(
        authControllerProvider.select(
          (auth) => (auth.status, auth.mid, current()),
        ),
      )
      .$3;
}

typedef ArticleFavoriteState = ({bool busy, bool? favorite, int? count});
final articleFavoriteProvider = NotifierProvider.autoDispose
    .family<ArticleFavoriteController, ArticleFavoriteState, ArticleAddress>(
      ArticleFavoriteController.new,
    );

class ArticleFavoriteController extends Notifier<ArticleFavoriteState> {
  ArticleFavoriteController(this.address);
  final ArticleAddress address;
  late RequestCancellation _cancellation;
  late int _epoch;

  @override
  ArticleFavoriteState build() {
    _epoch = _watchAccount(ref);
    _cancellation = RequestCancellation();
    ref.onDispose(_cancellation.cancel);
    return (busy: false, favorite: null, count: null);
  }

  Future<String?> toggle(bool initialFavorite, int? initialCount) async {
    final repository = ref.read(articleRepositoryProvider);
    if (repository == null ||
        state.busy ||
        !ref.read(authControllerProvider).isSignedIn) {
      return null;
    }
    final cancellation = _cancellation;
    bool active() =>
        !cancellation.isCancelled &&
        ref.mounted &&
        ref.read(sessionEpochProvider)() == _epoch;
    final previous = state;
    final current = previous.favorite ?? initialFavorite;
    final count = previous.count ?? initialCount;
    state = (busy: true, favorite: previous.favorite, count: previous.count);
    try {
      await repository.setFavorite(address, !current, cancellation);
      if (!active()) return null;
      state = (
        busy: false,
        favorite: !current,
        count: count == null
            ? null
            : (count + (current ? -1 : 1)).clamp(0, 0x7fffffffffffffff),
      );
      return null;
    } catch (error) {
      if (!active()) return null;
      final uncertain =
          error is! AppFailure ||
          const {
            AppFailureKind.network,
            AppFailureKind.timeout,
            AppFailureKind.protocol,
          }.contains(error.kind);
      state = (busy: false, favorite: previous.favorite, count: previous.count);
      if (uncertain) return '收藏结果暂未确认，可刷新核对或手动重试';
      return error.kind == AppFailureKind.cancelled ? null : error.message;
    }
  }
}
