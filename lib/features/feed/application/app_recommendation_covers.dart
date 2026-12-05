import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/app_failure.dart';
import '../../../domain/request_cancellation.dart';
import '../domain/feed_repository.dart';
import 'feed_controller.dart';

// Remember completed batches only while their feed pages are retained.
final _completedPages = Provider((ref) {
  ref.watch(feedRepositoryProvider);
  return Expando<Map<String, Uri>>();
});

final appRecommendationWideCoversProvider = FutureProvider.autoDispose
    .family<Map<String, Uri>, List<String>>((ref, bvids) async {
      final repository = ref.watch(feedRepositoryProvider);
      if (repository is! AppRecommendationCoverRepository) return const {};
      final pages = ref.watch(_completedPages);
      if (pages[bvids] case final covers?) return covers;
      final cancellation = RequestCancellation();
      ref.onDispose(cancellation.cancel);
      try {
        final covers = await (repository as AppRecommendationCoverRepository)
            .loadWideCovers(bvids, cancellation: cancellation);
        if (!cancellation.isCancelled) pages[bvids] = covers;
        return covers;
      } on AppFailure {
        return const {};
      }
    }, retry: (_, _) => null);
