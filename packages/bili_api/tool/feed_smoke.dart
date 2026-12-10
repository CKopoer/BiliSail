// Explicit guest-only smoke for newly registered read endpoints.
import 'package:bili_api/bili_api.dart';

Future<void> main() async {
  final client = BiliApiClient(prepareWebRequests: true);
  try {
    try {
      final regions = await client.getVideoRegions();
      print('video_regions: success items=${regions.length}');
      final region =
          regions.where((region) => region.name == '动物').firstOrNull ??
          regions.first;
      final first = await client.getRegionalVideos(categoryId: region.id);
      print(
        'regional_videos: success region=${region.id} items=${first.items.length}',
      );
      if (first.hasMore) {
        final second = await client.getRegionalVideos(
          categoryId: region.id,
          page: 2,
        );
        final firstIds = first.items.map((item) => item.bvid).toSet();
        final newItems = second.items.where(
          (item) => !firstIds.contains(item.bvid),
        );
        print(
          'regional_videos: page=2 items=${second.items.length} new=${newItems.length}',
        );
      }
    } on ApiFailure catch (failure) {
      print(
        '${failure.endpointId}: ${failure.category.name} http=${failure.httpStatus} code=${failure.businessCode}',
      );
    }
    await check('recommended', () => client.getRecommended());
    await check('ranking', () => client.getRanking());
    try {
      final regions = await RankingClient(client).getRegions();
      print('ranking_regions: success items=${regions.length}');
      await check(
        'ranking_region',
        () => client.getRanking(categoryId: regions.first.id),
      );
    } on ApiFailure catch (failure) {
      print(
        'ranking_regions: ${failure.category.name} http=${failure.httpStatus} code=${failure.businessCode}',
      );
    }
  } finally {
    client.close();
  }
}

Future<void> check(
  String name,
  Future<ApiPage<ApiVideoSummary>> Function() work,
) async {
  try {
    final result = await work();
    print(
      '$name: success items=${result.items.length} hasMore=${result.hasMore}',
    );
  } on ApiFailure catch (failure) {
    print(
      '$name: ${failure.category.name} http=${failure.httpStatus} code=${failure.businessCode}',
    );
  }
}
