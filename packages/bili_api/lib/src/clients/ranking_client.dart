import '../api_client.dart';
import '../decoding/web_channel_directory.dart';
import '../models.dart';
import '../models/ranking_models.dart';

final class RankingClient {
  RankingClient(this.api);
  final BiliApiClient api;
  static const _endpoint = 'ranking_regions';

  Future<List<ApiRankingRegion>> getRegions({
    ApiRequestContext? context,
  }) async {
    final data = await api.requestJson(
      WebChannelDirectory.uri,
      _endpoint,
      context: context,
    );
    final regions = WebChannelDirectory.decode(
      data,
      orderKey: 'channel_list.popular_page_sort',
      endpoint: _endpoint,
    );
    return List.unmodifiable([
      for (final region in regions)
        ApiRankingRegion(id: region.id, name: region.name),
    ]);
  }
}
