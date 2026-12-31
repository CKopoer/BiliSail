import '../api_client.dart';
import '../app_profile.dart';
import '../models.dart';
import '../risk_control.dart' show ApiVideoCoinChallenge;
import 'favorite_folder_client.dart';

export '../risk_control.dart' show ApiVideoCoinChallenge;

final class ApiVideoCoinCaptcha {
  const ApiVideoCoinCaptcha._(this.gt, this.challenge, this._token);
  final String gt, challenge, _token;
}

final class ApiVideoCoinToken {
  const ApiVideoCoinToken._(this._value);
  final String _value;
}

final class ApiVideoActionState {
  const ApiVideoActionState({
    required this.liked,
    required this.coins,
    required this.favorited,
  });
  final bool liked;
  final int coins;
  final bool favorited;
}

/// Outcomes of this write only. The relation endpoint returns totals instead.
typedef ApiVideoTripleResult = ({bool liked, int coinsAdded, bool favorited});

final class ApiFavoriteFolder {
  const ApiFavoriteFolder({
    required this.id,
    required this.title,
    required this.containsVideo,
    this.isDefault = false,
  });
  final String id;
  final String title;
  final bool containsVideo;
  final bool isDefault;
}

/// Video interaction reads and explicit App and Web write endpoints.
final class VideoActionsClient {
  const VideoActionsClient(this.api, {DateTime Function() clock = DateTime.now})
    : _clock = clock;
  final BiliApiClient api;
  final DateTime Function() _clock;

  Future<ApiVideoActionState> loadState(
    String bvid,
    String aid, {
    ApiRequestContext? context,
  }) async {
    _target(bvid, aid);
    const endpoint = 'video_action_state';
    final relation = await api.requestJson(
      Uri.https('api.bilibili.com', '/x/web-interface/archive/relation', {
        'bvid': bvid,
        'aid': aid,
      }),
      endpoint,
      context: context,
    );
    final like = relation['like'];
    final coins = relation['coin'];
    final favorite = relation['favorite'];
    // This read also reconciles uncertain coin writes. Never guess a count
    // from an incomplete response or silently truncate a fractional value.
    if (like is! bool ||
        favorite is! bool ||
        coins is! num ||
        !coins.isFinite ||
        coins < 0 ||
        coins != coins.toInt()) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiVideoActionState(
      liked: like,
      coins: coins.toInt(),
      favorited: favorite,
    );
  }

  Future<List<ApiFavoriteFolder>> folders(
    String mid,
    String aid, {
    ApiRequestContext? context,
  }) async {
    _id(mid);
    _id(aid);
    const endpoint = 'favorite_folders';
    final data = await api.requestJson(
      Uri.https('api.bilibili.com', '/x/v3/fav/folder/created/list-all', {
        'up_mid': mid,
        'rid': aid,
        'type': '2',
      }),
      endpoint,
      context: context,
    );
    final raw = data['list'];
    if (raw == null) return const [];
    if (raw is! List<Object?> || raw.length > 1000) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final folders = <Map<String, Object?>>[];
    for (final value in raw) {
      if (value is! Map<String, Object?> ||
          value['title'] is! String ||
          (value['id'] is! int && value['id'] is! String) ||
          value['fav_state'] is! int) {
        throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
      }
      folders.add(value);
    }
    final marker = defaultFavoriteFolderMarker(
      folders,
      mid,
      endpoint: endpoint,
    );
    return List.unmodifiable(
      folders.map((value) {
        final id = '${value['id']}';
        _id(id);
        return ApiFavoriteFolder(
          id: id,
          title: value['title'] as String,
          containsVideo: value['fav_state'] == 1,
          isDefault: id == marker.id,
        );
      }),
    );
  }

  Future<void> like(
    String bvid,
    bool liked, {
    ApiRequestContext? context,
  }) async {
    _bvid(bvid);
    await api.submitForm('/x/web-interface/archive/like', 'video_like', {
      'bvid': bvid,
      'like': liked ? '1' : '2',
    }, context: context);
  }

  Future<void> likeWithApp(
    String aid,
    bool liked, {
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required String accountMid,
    ApiRequestContext? context,
  }) async {
    _id(aid);
    // App uses 0/1 for like/unlike, Web uses 1/2.
    await api.requestAppJson(
      '/x/v2/view/like',
      {'aid': aid, 'like': liked ? '0' : '1'},
      endpoint: 'video_like_app',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: accountMid,
      context: context,
    );
  }

  Future<ApiVideoTripleResult> triple(
    String bvid,
    String aid, {
    bool captureChallenge = false,
    ApiVideoCoinToken? verification,
    ApiRequestContext? context,
  }) async {
    _target(bvid, aid);
    final data = await api.submitVideoCoinForm(
      {
        'aid': aid,
        'source': 'web_normal',
        'ga': '1',
        'spmid': '333.788.0.0',
        'statistics': '{"appId":100,"platform":5}',
      },
      tripleBvid: bvid,
      captureChallenge: captureChallenge,
      verifiedToken: verification?._value,
      context: context,
    );
    return _tripleResult(data, 'video_triple');
  }

  Future<ApiVideoTripleResult> tripleWithApp(
    String aid, {
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required String accountMid,
    ApiRequestContext? context,
  }) async {
    _id(aid);
    const endpoint = 'video_triple_app';
    final data = await api.requestAppJson(
      '/x/v2/view/like/triple',
      {'aid': aid},
      endpoint: endpoint,
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: accountMid,
      context: context,
    );
    return _tripleResult(data, endpoint);
  }

  static ApiVideoTripleResult _tripleResult(Object? data, String endpoint) {
    if (data case {
      'like': final bool liked,
      'coin': final bool coined,
      'fav': final bool favorited,
    }) {
      final count = coined ? data['multiply'] : 0;
      if (count is int && count >= 0 && count <= 2) {
        return (liked: liked, coinsAdded: count, favorited: favorited);
      }
    }
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  Future<void> coin(
    String aid,
    int count, {
    bool captureChallenge = false,
    ApiVideoCoinToken? verification,
    ApiRequestContext? context,
  }) async {
    await api.submitVideoCoinForm(
      {
        ..._coinFields(aid, count),
        'cross_domain': 'true',
        'source': 'web_normal',
        'ga': '1',
      },
      captureChallenge: captureChallenge,
      verifiedToken: verification?._value,
      context: context,
    );
  }

  Future<void> coinWithApp(
    String aid,
    int count, {
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required String accountMid,
    ApiRequestContext? context,
  }) async {
    await api.requestAppJson(
      '/x/v2/view/coin/add',
      _coinFields(aid, count),
      endpoint: 'video_coin_app',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: accountMid,
      context: context,
    );
  }

  static Map<String, String> _coinFields(String aid, int count) {
    _id(aid);
    if (count < 1 || count > 2) throw ArgumentError('Invalid coin count');
    return {'aid': aid, 'multiply': '$count', 'select_like': '0'};
  }

  Future<ApiVideoCoinCaptcha> registerCoinCaptcha(
    ApiVideoCoinChallenge challenge, {
    ApiRequestContext? context,
  }) async {
    const endpoint = 'video_coin_verification';
    final data = await api.submitForm('/x/gaia-vgate/v1/register', endpoint, {
      'json_payload': challenge.registrationPayload,
    }, context: context);
    if (data case {
      'type': 'geetest',
      'token': final String token,
      'geetest': {'gt': final String gt, 'challenge': final String prompt},
    } when [token, gt, prompt].every(_captchaValue)) {
      return ApiVideoCoinCaptcha._(gt, prompt, token);
    }
    throw const ApiFailure(ApiFailureCategory.unavailable, endpoint);
  }

  Future<ApiVideoCoinToken> validateCoinCaptcha(
    ApiVideoCoinCaptcha captcha, {
    required String challenge,
    required String validate,
    required String seccode,
    ApiRequestContext? context,
  }) async {
    const endpoint = 'video_coin_verification';
    if (![challenge, validate, seccode].every(_captchaValue)) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final result = await api.submitForm('/x/gaia-vgate/v1/validate', endpoint, {
      'token': captcha._token,
      'challenge': challenge,
      'validate': validate,
      'seccode': seccode,
    }, context: context);
    if (result case {'is_valid': 1}) return ApiVideoCoinToken._(captcha._token);
    throw const ApiFailure(ApiFailureCategory.unavailable, endpoint);
  }

  static bool _captchaValue(String value) =>
      value.isNotEmpty &&
      value.length <= 4096 &&
      !RegExp(r'[\r\n\x00]').hasMatch(value);

  static void _validateFavorite(
    String aid,
    List<String> add,
    List<String> remove,
  ) {
    _id(aid);
    for (final id in [...add, ...remove]) {
      _id(id);
    }
    if (add.toSet().intersection(remove.toSet()).isNotEmpty ||
        add.length + remove.length > 1000) {
      throw ArgumentError('Invalid folders');
    }
  }

  Future<void> favorite(
    String aid,
    List<String> add,
    List<String> remove, {
    ApiRequestContext? context,
  }) async {
    _validateFavorite(aid, add, remove);
    if (add.isEmpty && remove.isEmpty) return;
    await api.submitForm('/x/v3/fav/resource/deal', 'video_favorite', {
      'rid': aid,
      'type': '2',
      'add_media_ids': add.join(','),
      'del_media_ids': remove.join(','),
    }, context: context);
  }

  Future<void> favoriteWithApp(
    String aid,
    List<String> add,
    List<String> remove, {
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required String accountMid,
    ApiRequestContext? context,
  }) async {
    _validateFavorite(aid, add, remove);
    if (add.isEmpty && remove.isEmpty) return;
    await api.requestAppJson(
      '/x/v3/fav/resource/batch-deal',
      {
        'resources': '$aid:2',
        if (add.isNotEmpty) 'add_media_ids': add.join(','),
        if (remove.isNotEmpty) 'del_media_ids': remove.join(','),
      },
      endpoint: 'video_favorite_app',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: accountMid,
      context: context,
    );
  }

  Future<void> watchLater(String bvid, {ApiRequestContext? context}) async {
    _bvid(bvid);
    await api.submitForm('/x/v2/history/toview/add', 'watch_later_add', {
      'bvid': bvid,
    }, context: context);
  }

  Future<({int count, bool liked})> danmakuLikes(
    String cid,
    String dmid, {
    ApiRequestContext? context,
  }) async {
    _id(cid);
    _id(dmid);
    const endpoint = 'danmaku_likes';
    final data = await api.requestJson(
      Uri.https('api.bilibili.com', '/x/v2/dm/thumbup/stats', {
        'oid': cid,
        'ids': dmid,
      }),
      endpoint,
      context: context,
    );
    if (data[dmid] case {
      'id_str': final String id,
      'likes': final int count,
      'user_like': final int liked,
    } when id == dmid && count >= 0 && (liked == 0 || liked == 1)) {
      return (count: count, liked: liked == 1);
    }
    throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
  }

  Future<void> likeDanmaku(
    String cid,
    String dmid,
    bool liked, {
    ApiRequestContext? context,
  }) async {
    _id(cid);
    _id(dmid);
    await api.submitForm('/x/v2/dm/thumbup/add', 'danmaku_like', {
      'oid': cid,
      'dmid': dmid,
      'op': liked ? '1' : '2',
      'platform': 'web_player',
    }, context: context);
  }

  Future<void> reportDanmaku(
    String cid,
    String dmid,
    int reason, {
    String content = '',
    ApiRequestContext? context,
  }) async {
    _id(cid);
    _id(dmid);
    if (reason < 1 || reason > 13 || (reason == 11 && content.trim().isEmpty)) {
      throw ArgumentError('Invalid danmaku report reason');
    }
    await api.submitForm('/x/dm/report/add', 'danmaku_report', {
      'cid': cid,
      'dmid': dmid,
      'reason': '$reason',
      'originCid': cid,
      'block': 'false',
      if (reason == 11) 'content': content.trim(),
    }, context: context);
  }

  Future<String?> sendDanmaku(
    String bvid,
    String cid,
    String message,
    Duration position, {
    int mode = 1,
    int color = 0xffffff,
    bool colorful = false,
    ApiRequestContext? context,
  }) async {
    _bvid(bvid);
    _id(cid);
    if (message.trim().isEmpty ||
        message.runes.length > 100 ||
        position.isNegative ||
        !const [1, 4, 5].contains(mode) ||
        color < 0 ||
        color > 0xffffff) {
      throw ArgumentError('Invalid danmaku');
    }
    final data = await api.submitForm('/x/v2/dm/post', 'danmaku_send', {
      'bvid': bvid,
      'oid': cid,
      'type': '1',
      'msg': message,
      'progress': '${position.inMilliseconds}',
      'mode': '$mode',
      'color': colorful ? '16777215' : '$color',
      if (colorful) 'colorful': '60001',
      'fontsize': '25',
      'pool': '0',
      'plat': '1',
      // Match the Web send nonce's microsecond precision; keep progress in ms.
      'rnd': '${_clock().microsecondsSinceEpoch}',
    }, context: context);
    // Acknowledged writes remain successful when no ID is supplied. Preserve
    // string IDs without a floating-point conversion for local reconciliation.
    if (data is Map<String, Object?>) {
      final id = data['dmid_str'] ?? data['dmid'];
      if (id is String && RegExp(r'^[1-9]\d*$').hasMatch(id)) return id;
      if (id is int && id > 0) return '$id';
    }
    return null;
  }

  static void _bvid(String bvid) {
    if (!RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid)) {
      throw ArgumentError('Invalid video ID');
    }
  }

  static void _id(String value) {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(value)) {
      throw ArgumentError('Invalid ID');
    }
  }

  static void _target(String bvid, String aid) {
    _bvid(bvid);
    _id(aid);
  }
}
