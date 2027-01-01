import '../api_client.dart';
import '../models.dart';

enum ApiFavoriteOrder {
  recentlySaved('mtime'),
  mostPlayed('view'),
  recentlyPublished('pubtime');

  const ApiFavoriteOrder(this.value);

  final String value;
}

Future<ApiPage<Map<String, Object?>>> loadFavoriteResources(
  BiliApiClient api,
  String id, {
  required int page,
  required int pageSize,
  required String endpoint,
  required ApiFavoriteOrder order,
  required String keyword,
  bool searchAllFolders = false,
  ApiRequestContext? context,
}) async {
  FavoriteFolderClient._validateId(id);
  final data = await api.requestJson(
    Uri.https('api.bilibili.com', '/x/v3/fav/resource/list', {
      'media_id': id,
      'pn': '$page',
      'ps': '$pageSize',
      'keyword': keyword,
      'order': order.value,
      'type': searchAllFolders ? '1' : '0',
      'tid': '0',
      'platform': 'web',
    }),
    endpoint,
    context: context,
  );
  final info = data['info'];
  final total = info is Map<String, Object?> ? info['media_count'] : null;
  final count = total is int ? total : int.tryParse(total?.toString() ?? '');
  final hasMore = switch (data['has_more']) {
    true || 1 => true,
    false || 0 => false,
    null when count != null && count >= 0 => page * pageSize < count,
    _ => throw ApiFailure(ApiFailureCategory.protocol, endpoint),
  };
  final raw = data['medias'];
  if (raw == null && (count == 0 || (keyword.isNotEmpty && !hasMore))) {
    return ApiPage(const [], hasMore: false, totalCount: count);
  }
  if (raw is! List<Object?>) {
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
  final items = [
    for (final item in raw)
      if (item is Map<String, Object?>)
        item
      else
        throw ApiFailure(ApiFailureCategory.protocol, endpoint),
  ];
  return ApiPage(
    items,
    hasMore: hasMore && items.isNotEmpty,
    totalCount: count,
  );
}

final class ApiFavoriteFolderInfo {
  const ApiFavoriteFolderInfo({
    required this.id,
    required this.ownerMid,
    required this.title,
    required this.intro,
    required this.isPrivate,
  });
  final String id, ownerMid, title, intro;
  final bool isPrivate;
}

// Folder flags differ from the availability flags on individual media.
bool isPrivateFavoriteFolder(int attr) => (attr & 1) != 0;

/// The default folder can be renamed and can appear anywhere in the list.
({String? id, bool incomplete}) defaultFavoriteFolderMarker(
  Iterable<Map<String, Object?>> folders,
  String owner, {
  required String endpoint,
  String? knownId,
}) {
  var incomplete = false;
  for (final folder in folders) {
    final attr = folder['attr'];
    if (attr is! int || attr < 0) {
      incomplete = true;
    } else if ((attr & 2) == 0) {
      final id = FavoriteFolderClient._id(folder['id']);
      if (id == null ||
          (knownId != null && knownId != id) ||
          (folder['mid'] != null &&
              FavoriteFolderClient._id(folder['mid']) != owner)) {
        throw ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      knownId = id;
    }
  }
  return (id: knownId, incomplete: incomplete);
}

/// Metadata and ownership checks do not require loading any media.
/// Mutations are single Cookie/CSRF form submissions.
final class FavoriteFolderClient {
  const FavoriteFolderClient(this.api);
  final BiliApiClient api;

  Future<ApiFavoriteFolderInfo> load(
    String id, {
    ApiRequestContext? context,
  }) async {
    _validateId(id);
    const endpoint = 'favorite_folder_info';
    final info = await api.requestJson(
      Uri.https('api.bilibili.com', '/x/v3/fav/folder/info', {'media_id': id}),
      endpoint,
      context: context,
    );
    return _parseInfo(info, endpoint, expectedId: id);
  }

  Future<ApiFavoriteFolderInfo> create({
    required String title,
    required String intro,
    required bool isPrivate,
    ApiRequestContext? context,
  }) async {
    if (title.trim().isEmpty) throw ArgumentError.value(title, 'title');
    const endpoint = 'favorite_folder_add';
    final info = await api.submitForm('/x/v3/fav/folder/add', endpoint, {
      'title': title,
      'intro': intro,
      'privacy': isPrivate ? '1' : '0',
      'cover': '',
    }, context: context);
    if (info is! Map<String, Object?>) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    // The add response can omit the optional introduction. A later edit
    // still requires a complete, fresh metadata response.
    return _parseInfo({...info, 'intro': info['intro'] ?? intro}, endpoint);
  }

  static ApiFavoriteFolderInfo _parseInfo(
    Map<String, Object?> info,
    String endpoint, {
    String? expectedId,
  }) {
    final id = _id(info['id']);
    final upper = info['upper'];
    final rawMid = upper is Map<String, Object?> ? upper['mid'] : null;
    // Newly created folders can have a placeholder upper.mid alongside mid.
    final upperMid = expectedId == null && (rawMid == 0 || rawMid == '0')
        ? null
        : rawMid;
    final owner = _id(info['mid'] ?? upperMid);
    final title = info['title'];
    final intro = info['intro'];
    final attr = info['attr'];
    if (id == null ||
        (expectedId != null && id != expectedId) ||
        owner == null ||
        (upperMid != null && _id(upperMid) != owner) ||
        title is! String ||
        title.trim().isEmpty ||
        intro is! String ||
        attr is! int ||
        attr < 0) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiFavoriteFolderInfo(
      id: id,
      ownerMid: owner,
      title: title,
      intro: intro,
      isPrivate: isPrivateFavoriteFolder(attr),
    );
  }

  Future<void> update(
    String id, {
    required String title,
    required String intro,
    required bool isPrivate,
    ApiRequestContext? context,
  }) async {
    _validateId(id);
    if (title.trim().isEmpty) throw ArgumentError.value(title, 'title');
    await api.submitForm('/x/v3/fav/folder/edit', 'favorite_folder_edit', {
      'media_id': id,
      'title': title,
      'intro': intro,
      'privacy': isPrivate ? '1' : '0',
    }, context: context);
  }

  static String? _id(Object? value) {
    final text = value is int
        ? '$value'
        : value is String
        ? value
        : null;
    return text != null && RegExp(r'^[1-9][0-9]*$').hasMatch(text)
        ? text
        : null;
  }

  static void _validateId(String id) {
    if (_id(id) == null) throw ArgumentError.value(id, 'id');
  }
}
