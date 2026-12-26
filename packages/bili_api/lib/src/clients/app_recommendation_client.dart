import '../api_client.dart';
import '../models.dart';
import '../models/app_recommendation_models.dart';
import '../video_identifiers.dart';
import '../app_profile.dart';

final class AppRecommendationClient {
  AppRecommendationClient(this.api, {this.profile = ApiAppProfile.phone});
  final ApiAppProfile profile;
  final BiliApiClient api;

  /// [column] selects the request layout. [standardCover] defaults it to 2 or 1
  /// for callers that omit the explicit column.
  Future<ApiPage<ApiAppRecommendation>> load({
    String cursor = '0',
    ApiAppRecommendationLoadReason reason =
        ApiAppRecommendationLoadReason.initial,
    bool standardCover = true,
    int? column,
    required String buvid,
    String? accessToken,
    String? appAccountMid,
    ApiRequestContext? context,
  }) async {
    if (!RegExp(r'^-?[0-9]{1,19}$').hasMatch(cursor) ||
        BigInt.parse(cursor) < -(BigInt.one << 63) ||
        BigInt.parse(cursor) >= (BigInt.one << 63)) {
      throw ArgumentError.value(cursor, 'cursor');
    }
    final requestedColumn = column ?? (standardCover ? 2 : 1);
    if (requestedColumn < 1) {
      throw ArgumentError.value(requestedColumn, 'column', 'Must be positive');
    }
    final active = api.boundedReadContext(context);
    final device = await api.appDeviceInfo(context: active);
    final data = await api.requestAppJson(
      '/x/v2/feed/index',
      {
        'build': profile.build,
        'mobi_app': profile.mobiApp,
        'platform': 'android',
        'c_locale': 'zh_CN',
        's_locale': 'zh_CN',
        'splash_id': '',
        'channel': 'master',
        'column': '$requestedColumn',
        'device': profile.deviceClass,
        'device_name': profile.deviceName(device),
        'device_type': '0',
        'disable_rcmd': '0',
        'flush': '${reason.flush}',
        'idx': cursor,
        'pull': '${reason.pull}',
        if (profile == ApiAppProfile.phone &&
            reason == ApiAppRecommendationLoadReason.initial)
          'open_event': 'cold',
        'fnval': '976',
        'fnver': '0',
        'force_host': '2',
        'fourk': '1',
        'guidance': '0',
        'https_url_req': '1',
        'network': device.network,
        'player_net': '1',
        'qn': '32',
        'recsys_mode': '0',
        'voice_balance': '0',
        'statistics': profile.statistics,
      },
      endpoint: 'app_recommended',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: appAccountMid,
      deviceInfo: device,
      context: active,
    );
    final entries = data['items'];
    if (entries is! List || entries.length > 100) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'app_recommended');
    }
    final responseColumn = _map(data['config'])['column'];
    final effectiveColumn = responseColumn is int && responseColumn > 0
        ? responseColumn
        : requestedColumn;
    final singleColumn = effectiveColumn == 1 || effectiveColumn == 3;
    final items = <ApiAppRecommendation>[];
    String? anchor;
    for (final (index, entry) in entries.indexed) {
      // Capture server context before card support, ads and user filtering.
      if (anchor == null && entry is Map<String, Object?>) {
        final value = entry['idx'];
        final text = value is int || value is String ? '$value' : '';
        final number = BigInt.tryParse(text);
        if (RegExp(r'^-?[0-9]{1,19}$').hasMatch(text) &&
            number != null &&
            number >= -(BigInt.one << 63) &&
            number < (BigInt.one << 63)) {
          anchor = text;
        }
      }
      if (entry is! Map<String, Object?> ||
          entry['card_goto'] == 'ad_av' ||
          entry['card_goto'] == 'ad_web_s' ||
          entry['ad_info'] != null ||
          entry['can_play'] != 1) {
        continue;
      }
      final item = _parse(entry, index + 1, standardCover: !singleColumn);
      if (item != null) items.add(item);
    }
    return ApiPage(
      List.unmodifiable(items),
      hasMore: entries.isNotEmpty,
      nextCursor: anchor,
    );
  }

  Future<List<ApiAppFeedbackReason>> videoFeedbackReasons({
    required String aid,
    required String buvid,
    required String accessToken,
    required String? appAccountMid,
    ApiRequestContext? context,
  }) async {
    if (_id(aid) == null) throw ArgumentError('Invalid video ID');
    final data = await api.requestAppJson(
      '/x/v2/view',
      {
        'aid': aid,
        'build': profile.build,
        'mobi_app': profile.mobiApp,
        'platform': 'android',
      },
      endpoint: 'video_feedback_reasons',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: appAccountMid,
      context: context,
    );
    if (_id(data['aid']) != aid) {
      throw const ApiFailure(
        ApiFailureCategory.protocol,
        'video_feedback_reasons',
      );
    }
    return ApiAppFeedbackReason.forVideo(data);
  }

  Future<void> feedback({
    required String aid,
    required String buvid,
    required String accessToken,
    String goto = 'av',
    String? appAccountMid,
    String? spmid,
    String fromSpmid = '',
    String trackId = '',
    ApiAppFeedbackReason? reason,
    required bool undo,
    ApiRequestContext? context,
  }) async {
    if (!RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(aid) ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(goto) ||
        (!undo && reason == null) ||
        trackId.length > 2048 ||
        fromSpmid.length > 128) {
      throw ArgumentError('Missing App feedback identity');
    }
    await api.requestAppJson(
      undo ? '/x/feed/dislike/cancel' : '/x/feed/dislike',
      {
        'id': aid,
        'goto': goto,
        'build': spmid == null ? '1' : profile.build,
        'mobi_app': profile.mobiApp,
        if (spmid != null) ...{
          'platform': 'android',
          'spmid': spmid,
          'from_spmid': fromSpmid,
          'track_id': trackId,
          'mid': ?reason?.mid,
          'rid': ?reason?.rid,
          'tag_id': ?reason?.tagId,
        },
        if (!undo && reason != null)
          (reason.kind == ApiAppFeedbackKind.dislike
                  ? 'reason_id'
                  : 'feedback_id'):
              reason.id,
      },
      endpoint: undo ? 'app_feedback_undo' : 'app_feedback',
      appAccountMid: appAccountMid,
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      context: context,
    );
  }

  ApiAppRecommendation? _parse(
    Map<String, Object?> entry,
    int position, {
    required bool standardCover,
  }) {
    final player = _map(entry['player_args']);
    final args = _map(entry['args']);
    final cardGoto = entry['card_goto'];
    final param = _id(entry['param']);
    if (cardGoto is! String ||
        !RegExp(r'^[a-zA-Z][a-zA-Z0-9_]{0,63}$').hasMatch(cardGoto) ||
        param == null) {
      return null;
    }
    final isVideo =
        cardGoto == 'av' ||
        cardGoto == 'inline_av_v2' ||
        cardGoto == 'vertical_av';
    // Non-video params identify episodes/dynamics, not AV archives.
    final aid = _id(player['aid']) ?? (isVideo ? param : null);
    final suppliedBvid = entry['bvid'];
    final String? bvid;
    if (!isVideo) {
      bvid = '';
    } else if (suppliedBvid is String &&
        RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(suppliedBvid)) {
      bvid = suppliedBvid;
    } else {
      bvid = aid == null ? null : VideoIdentifiers.bvidFromAid(aid);
    }
    final title = entry['title'];
    if (bvid == null || title is! String || title.trim().isEmpty) return null;
    final reasons = <ApiAppFeedbackReason>[];
    final groups = entry['three_point_v2'];
    if (groups is List) {
      for (final group in groups.take(10)) {
        final map = _map(group);
        final kind = switch (map['type']) {
          'dislike' => ApiAppFeedbackKind.dislike,
          'feedback' => ApiAppFeedbackKind.feedback,
          _ => null,
        };
        final values = map['reasons'];
        if (kind == null || values is! List) continue;
        for (final value in values.take(20)) {
          final item = _map(value), id = _id(_map(value)['id']);
          final name = item['name'];
          if (id != null &&
              name is String &&
              name.trim().isNotEmpty &&
              name.length <= 100 &&
              reasons.length < 40 &&
              !reasons.any((item) => item.id == id && item.kind == kind)) {
            reasons.add(ApiAppFeedbackReason(id: id, name: name, kind: kind));
          }
        }
      }
    }
    final seconds = _integer(player['duration']);
    final navigation = entry['uri'] is String
        ? Uri.tryParse(entry['uri'] as String)
        : null;
    final liveRoomId = isVideo ? null : _liveRoomId(navigation);
    final isLive =
        cardGoto == 'live' || entry['goto'] == 'live' || liveRoomId != null;
    String? boundedText(Object? value) =>
        value is String &&
            value.isNotEmpty &&
            value.length <= 2048 &&
            !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)
        ? value
        : null;
    String? label(Object? value) =>
        value is String && value.length <= 64 ? boundedText(value) : null;
    final styleText = boundedText(_map(entry['rcmd_reason_style'])['text']);
    final styledReason = _text(styleText);
    final legacyReason = _text(entry['rcmd_reason']);
    const followLabels = {'已关注', '新关注'};
    String? displayReason(String? text) =>
        followLabels.contains(text) || text == '竖屏' ? null : text;
    final singleCoverVideo =
        !standardCover &&
        isVideo &&
        entry['card_type'] == 'large_cover_single_v9';
    final followed =
        entry['is_followed'] == 1 ||
        entry['is_followed'] == true ||
        (singleCoverVideo && _singleCoverFollowed(entry, args)) ||
        followLabels.contains(styledReason) ||
        followLabels.contains(legacyReason);
    final trackValues = navigation?.queryParametersAll['trackid'];
    final cover = _image(entry['cover']);
    // Only phone Pegasus uses the regular small-card image as a 4:3 cover.
    final smallCover =
        profile == ApiAppProfile.phone &&
        standardCover &&
        entry['card_type'] == 'small_cover_v2';
    return ApiAppRecommendation(
      aid: aid,
      cardGoto: cardGoto,
      goto: label(entry['goto']),
      cardType: label(entry['card_type']),
      responsePosition: position,
      reportFields: Map.unmodifiable(<String, String>{
        'style': standardCover ? '2' : '3',
        'title': ?boundedText(title),
        'up_id': ?_id(args['up_id']),
        'rid': ?_id(args['rid']),
        'tid': ?_id(args['tid']),
        'state': ?label(args['state']),
        'from_type': ?label(entry['from_type']),
        'card_rel_id': ?boundedText(entry['pos_rec_unique_id']),
        'card_material_id': ?_id(entry['material_id']),
        'rcmd_reason': ?styleText,
      }),
      cardTrackId: boundedText(entry['track_id']),
      clickTrackId: boundedText(args['track_id']),
      param: param,
      navigationUri: navigation,
      liveRoomId: liveRoomId,
      trackId:
          (trackValues?.length == 1
              ? boundedText(trackValues?.single)
              : null) ??
          boundedText(entry['track_id']),
      reasons: List.unmodifiable(reasons),
      video: ApiVideoSummary(
        bvid: bvid,
        title: title,
        coverUrl: cover,
        cover43Url: _image(entry['cover43']) ?? (smallCover ? cover : null),
        ownerName: isVideo || isLive
            ? _text(args['up_name']) ??
                  _text(_map(entry['up_args'])['up_name']) ??
                  ''
            : (_map(entry['desc_button'])['text'] is String
                  ? _map(entry['desc_button'])['text'] as String
                  : ''),
        ownerMid: _id(args['up_id']),
        previewCid: _id(player['cid']),
        duration: Duration(
          seconds: seconds != null && seconds >= 0 && seconds <= 604800
              ? seconds
              : 0,
        ),
        playCount: _count(entry['cover_left_text_1']),
        danmakuCount: _count(entry['cover_left_text_2']),
        publishedAt: _publishedAt(entry['pubdate']),
        categoryName: args['tname'] is String ? args['tname'] as String : null,
        isFollowed: followed ? true : null,
        recommendationReason:
            displayReason(styledReason) ?? displayReason(legacyReason),
      ),
    );
  }

  static bool _singleCoverFollowed(
    Map<String, Object?> entry,
    Map<String, Object?> args,
  ) {
    // Pegasus checks the uploader selection, then the card args, then is_atten.
    for (final value in [
      _map(entry['up_args'])['selected'],
      args['is_follow'],
      entry['is_atten'],
    ]) {
      if (value == true || value == 1) return true;
      if (value == false || value == 0) return false;
    }
    return false;
  }

  static String? _liveRoomId(Uri? uri) {
    if (uri == null || uri.userInfo.isNotEmpty) return null;
    final path = uri.pathSegments.where((part) => part.isNotEmpty).toList();
    if (uri.scheme == 'bilibili' && uri.host == 'live' && !uri.hasPort) {
      return path.length == 1 ? _id(path.single) : null;
    }
    if (uri.scheme == 'https' &&
        uri.host == 'live.bilibili.com' &&
        uri.port == 443) {
      return switch (path) {
        [final id] || ['blanc', final id] => _id(id),
        _ => null,
      };
    }
    return null;
  }

  static Map<String, Object?> _map(Object? value) =>
      value is Map<String, Object?> ? value : const {};
  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
  static int? _integer(Object? value) => value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
  static DateTime? _publishedAt(Object? value) {
    final seconds = _integer(value);
    if (seconds == null || seconds <= 0 || seconds > 8640000000000) return null;
    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  static String? _id(Object? value) {
    final text = value is int || value is String ? '$value' : '';
    return RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(text) ? text : null;
  }

  static int? _count(Object? value) {
    if (value is int) return value >= 0 ? value : null;
    if (value is! String || value.length > 32) return null;
    final match = RegExp(
      r'^(\d+(?:\.\d+)?)\s*(万|亿)?$',
    ).firstMatch(value.trim());
    if (match == null) return null;
    final parsed = double.tryParse(match[1]!);
    final factor = switch (match[2]) {
      '万' => 10000,
      '亿' => 100000000,
      _ => 1,
    };
    final total = parsed == null ? null : parsed * factor;
    return total != null && total.isFinite && total <= 9007199254740991
        ? total.round()
        : null;
  }

  static Uri? _image(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (uri == null ||
        uri.userInfo.isNotEmpty ||
        !const ['http', 'https'].contains(uri.scheme) ||
        !(uri.host == 'hdslb.com' || uri.host.endsWith('.hdslb.com'))) {
      return null;
    }
    return uri.replace(scheme: 'https');
  }
}
