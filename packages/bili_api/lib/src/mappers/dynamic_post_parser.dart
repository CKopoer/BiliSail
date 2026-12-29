import 'dart:convert';

import '../models.dart';
import 'dynamic_lottery.dart';
import 'official_web_target.dart';
import 'video_access_parser.dart';
import 'web_comment_target.dart';
import 'web_count.dart';
import '../models/dynamic_models.dart';

part 'dynamic_content_parser.dart';

/// Web dynamic responses are bounded before entering application state.
ApiDynamicPost parseDynamicPost(
  Map<String, Object?> item,
  String endpoint, {
  int depth = 0,
}) {
  final id = _id(item['id_str']);
  if (id == null) throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  if (item['modules'] is! Map<String, Object?> &&
      item['type'] != 'DYNAMIC_TYPE_NONE') {
    throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  }
  final modules = _map(item['modules']);
  final author = _map(modules['module_author']);
  final content = _map(modules['module_dynamic']);
  final major = _map(content['major']);
  final opus = _map(major['opus']);
  final desc = _map(content['desc']);
  // Web desc can be a nonempty placeholder while opus carries the body.
  final opusSummary = _map(opus['summary']);
  final summary = _hasReadableBody(desc) ? desc : opusSummary;
  final otherBody = identical(summary, desc) ? opusSummary : desc;
  var hasGoods =
      _map(content['additional'])['type'] == 'ADDITIONAL_TYPE_GOODS' ||
      _list(otherBody['rich_text_nodes'])
          .take(256)
          .any((raw) => _map(raw)['type'] == 'RICH_TEXT_NODE_TYPE_GOODS');
  final spans = <ApiDynamicTextSpan>[];
  var remaining = 32768;
  for (final raw in _list(summary['rich_text_nodes']).take(256)) {
    final node = _map(raw);
    final emoji = _map(node['emoji']);
    final type = _text(node['type']);
    if (type == 'RICH_TEXT_NODE_TYPE_GOODS') hasGoods = true;
    var text = type == 'RICH_TEXT_NODE_TYPE_LOTTERY'
        ? lotteryLabel(node)
        : _text(
            node['text'],
            fallback: _text(node['orig_text'], fallback: _text(emoji['text'])),
          );
    if (text.length > remaining) text = text.substring(0, remaining);
    remaining -= text.length;
    final image =
        _uri(emoji['webp_url']) ??
        _uri(emoji['gif_url']) ??
        _uri(emoji['icon_url']);
    if (text.isEmpty && image == null) continue;
    final kind = switch (type) {
      'RICH_TEXT_NODE_TYPE_EMOJI' when image != null =>
        ApiDynamicTextKind.emoji,
      'RICH_TEXT_NODE_TYPE_AT' => ApiDynamicTextKind.mention,
      'RICH_TEXT_NODE_TYPE_TOPIC' => ApiDynamicTextKind.topic,
      'RICH_TEXT_NODE_TYPE_VIEW_PICTURE' => ApiDynamicTextKind.pictures,
      'RICH_TEXT_NODE_TYPE_LOTTERY' => ApiDynamicTextKind.lottery,
      'RICH_TEXT_NODE_TYPE_WEB' ||
      'RICH_TEXT_NODE_TYPE_BV' ||
      'RICH_TEXT_NODE_TYPE_AV' ||
      'RICH_TEXT_NODE_TYPE_CV' ||
      'RICH_TEXT_NODE_TYPE_GOODS' ||
      'RICH_TEXT_NODE_TYPE_VOTE' ||
      'RICH_TEXT_NODE_TYPE_OGV_SEASON' => ApiDynamicTextKind.link,
      _ => ApiDynamicTextKind.plain,
    };
    spans.add(
      // VIEW_PICTURE's jump_url can be a placeholder article URL. The
      // pictures belong to this node, independently of the post's main grid.
      kind == ApiDynamicTextKind.pictures
          ? ApiDynamicTextSpan.pictures(
              text: text,
              pictureUrls: _list(
                node['pics'],
              ).take(18).map((raw) => _uri(_map(raw)['src'])).whereType<Uri>(),
            )
          : ApiDynamicTextSpan(
              kind: kind,
              text: text,
              imageUrl: kind == ApiDynamicTextKind.emoji ? image : null,
              linkUrl: _richNodeUrl(node, id),
              userId: kind == ApiDynamicTextKind.mention
                  ? _id(node['rid'])
                  : null,
              emojiSize: emoji['size'] == 2 ? 2 : 1,
            ),
    );
    if (remaining <= 0) break;
  }
  final archive = _map(major['archive']);
  final bvid = _text(archive['bvid']);
  final stat = _map(archive['stat']);
  final video = RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid)
      ? ApiVideoSummary(
          access: parseVideoAccess(archive),
          bvid: bvid,
          title: _text(archive['title']),
          coverUrl: _uri(archive['cover']),
          ownerName: _text(author['name']),
          ownerMid: _id(author['mid']),
          ownerAvatarUrl: _uri(author['face']),
          duration: _duration(archive['duration_text']),
          playCount: parseWebCount(stat['play']),
          danmakuCount: parseWebCount(stat['danmaku']),
          publishedAt: _date(author['pub_ts']),
        )
      : null;
  final images = <Uri>[];
  final imageAspectRatios = <Uri, double>{};
  for (final raw in _list(
    _map(major['draw'])['items'] ?? opus['pics'],
  ).take(18)) {
    final image = _map(raw);
    final uri = _uri(image['src'] ?? image['url']);
    if (uri != null) {
      images.add(uri);
      final width = _positiveDimension(image['width']);
      final height = _positiveDimension(image['height']);
      if (width != null && height != null) {
        final ratio = width / height;
        if (ratio.isFinite && ratio > 0) imageAspectRatios[uri] = ratio;
      }
    }
  }
  final type = _text(item['type']);
  // Web union members are commonly present with null values. Their presence
  // alone must not turn an archive, draw or opus into a deleted dynamic.
  final none = _map(major['none']);
  final unavailable =
      type == 'DYNAMIC_TYPE_NONE' ||
      major['type'] == 'MAJOR_TYPE_NONE' ||
      none.isNotEmpty;
  final article = _map(major['article']);
  final common = _map(major['common']);
  final directLive = _map(major['live']);
  final live = directLive.isNotEmpty
      ? _liveLink(directLive, _id(directLive['id'] ?? directLive['room_id']))
      : _liveRecommendation(
          major['live_rcmd'] ?? _map(major['subscription_new'])['live_rcmd'],
        );
  final link = article.isNotEmpty
      ? article
      : common.isNotEmpty
      ? common
      : live;
  final cards = _contentCards(major, content, live, id);
  final basic = _map(item['basic']);
  final column = type == 'DYNAMIC_TYPE_ARTICLE';
  final (commentOid, commentType) = _commentTarget(id, type, basic, major);
  final articleCard = cards
      .where((card) => card.kind == ApiDynamicCardKind.article)
      .firstOrNull;
  final hasFullOpus =
      opus.isNotEmpty && (column || _list(opus['fold_action']).contains('全文'));
  final articleUrl = unavailable
      ? null
      : articleCard?.url ??
            (hasFullOpus
                ? Uri.https(
                    'www.bilibili.com',
                    column && commentType == 12 && commentOid != null
                        ? '/read/cv$commentOid'
                        : '/opus/$id',
                  )
                : null);
  final topic = _topic(_map(content['topic']));
  final counts = _map(modules['module_stat']);
  final original = _map(item['orig']);
  final like = _map(counts['like']);
  return ApiDynamicPost(
    id: id,
    pinned: author['is_top'] == true,
    onlySelf: _text(_map(author['icon_badge'])['text']) == '仅自己可见',
    editable:
        !unavailable &&
        const {
          'DYNAMIC_TYPE_WORD',
          'DYNAMIC_TYPE_DRAW',
          'DYNAMIC_TYPE_FORWARD',
          'DYNAMIC_TYPE_ARTICLE',
        }.contains(type) &&
        video == null &&
        (major.isEmpty ||
            major['type'] == 'MAJOR_TYPE_OPUS' ||
            major['type'] == 'MAJOR_TYPE_DRAW') &&
        (_map(content['additional']).isEmpty ||
            const {
              'ADDITIONAL_TYPE_VOTE',
              'ADDITIONAL_TYPE_RESERVE',
            }.contains(_map(content['additional'])['type'])),
    title: _text(opus['title']),
    hasGoods: hasGoods,
    // A caption and an Opus summary may coexist and both can differ from
    // the display text assembled from rich nodes.
    descriptionText: _text(desc['text']),
    opusSummary: _text(opusSummary['text']),
    authorName: _text(author['name']),
    authorId: _id(author['mid']),
    authorAvatarUrl: _uri(author['face']),
    authorPendantUrl:
        _uri(_map(author['pendant'])['image_enhance']) ??
        _uri(_map(author['pendant'])['image']),
    publishedAt: _date(author['pub_ts']),
    publishText: _text(author['pub_time']),
    actionText: _text(author['pub_action']),
    topic: topic,
    badge: _text(
      _map(archive['badge'])['text'],
      fallback: _text(_map(modules['module_tag'])['text']),
    ),
    notice: _text(
      _map(modules['module_dispute'])['desc'],
      fallback: _text(_map(modules['module_blocked'])['hint_message']),
    ),
    contentCards: unavailable ? const [] : cards,
    text: unavailable
        ? _text(_map(major['none'])['tips'], fallback: '该动态已删除或不可见')
        : spans.isNotEmpty
        ? spans.map((s) => s.text).join()
        : _text(
            summary['text'] ?? link['desc'],
            fallback:
                video == null &&
                    images.isEmpty &&
                    link.isEmpty &&
                    cards.isEmpty &&
                    original.isEmpty
                ? '暂不支持该动态内容，请在官方页面查看'
                : '',
          ),
    spans: spans,
    imageUrls: images,
    imageAspectRatios: imageAspectRatios,
    video: video,
    original: original.isEmpty
        ? null
        : depth >= 2 || _id(original['id_str']) == null
        ? ApiDynamicPost(
            id: id,
            text: '原动态已删除或暂不支持，请在官方动态查看',
            unavailable: true,
            linkUrl: Uri.https('t.bilibili.com', '/$id'),
          )
        : parseDynamicPost(original, endpoint, depth: depth + 1),
    repostCount: parseWebCount(_map(counts['forward'])['count']),
    commentCount: parseWebCount(_map(counts['comment'])['count']),
    likeCount: parseWebCount(_map(counts['like'])['count']),
    typeLabel: switch (type) {
      'DYNAMIC_TYPE_ARTICLE' => '专栏',
      'DYNAMIC_TYPE_PGC' || 'DYNAMIC_TYPE_PGC_UNION' => '影视',
      'DYNAMIC_TYPE_COURSES_SEASON' => '课程',
      'DYNAMIC_TYPE_UGC_SEASON' => '合集',
      'DYNAMIC_TYPE_MUSIC' => '音乐',
      'DYNAMIC_TYPE_MEDIALIST' => '收藏列表',
      'DYNAMIC_TYPE_LIVE_RCMD' || 'DYNAMIC_TYPE_LIVE' => '直播',
      'DYNAMIC_TYPE_SUBSCRIPTION_NEW' when live.isNotEmpty => '直播',
      'DYNAMIC_TYPE_FORWARD' => '转发',
      _ => '',
    },
    linkTitle: _text(link['title'], fallback: live.isNotEmpty ? '直播间' : ''),
    linkDescription: _text(link['desc'] ?? link['desc_first']),
    linkCoverUrl: _uri(link['cover'] ?? (_list(article['covers']).firstOrNull)),
    linkUrl:
        _officialUri(link['jump_url']) ?? Uri.https('t.bilibili.com', '/$id'),
    articleUrl: articleUrl,
    commentOid: unavailable ? null : commentOid,
    commentType: unavailable ? null : commentType,
    liked: like['status'] == true || like['status'] == 1,
    commentForbidden: _map(counts['comment'])['forbidden'] == true,
    repostForbidden: _map(counts['forward'])['forbidden'] == true,
    likeForbidden: like['forbidden'] == true,
    unavailable: unavailable,
  );
}

double? _positiveDimension(Object? value) {
  final dimension = value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value)
      : null;
  return dimension != null && dimension.isFinite && dimension > 0
      ? dimension
      : null;
}

Map<String, Object?> _map(Object? v) =>
    v is Map<String, Object?> ? v : const {};
List<Object?> _list(Object? v) => v is List<Object?> ? v : const [];
String _text(Object? v, {String fallback = ''}) {
  if (v is! String || v.isEmpty) return fallback;
  return v.length > 32768 ? v.substring(0, 32768) : v;
}

String? _id(Object? v) {
  final s = v is int
      ? '$v'
      : v is String
      ? v
      : '';
  return s.length <= 128 && RegExp(r'^[1-9][0-9]*$').hasMatch(s) ? s : null;
}

Uri? _uri(Object? v) {
  if (v is! String || v.length > 8192) return null;
  final u = Uri.tryParse(v.startsWith('//') ? 'https:$v' : v);
  return u != null &&
          const ['http', 'https'].contains(u.scheme) &&
          u.host.isNotEmpty &&
          u.userInfo.isEmpty
      ? u.replace(scheme: 'https')
      : null;
}

DateTime? _date(Object? v) {
  final n = parseWebCount(v);
  return n == null || n > 253402300799
      ? null
      : DateTime.fromMillisecondsSinceEpoch(n * 1000);
}

Duration _duration(Object? v) {
  final parts = _text(v).split(':');
  var seconds = 0;
  for (final p in parts.take(3)) {
    seconds = seconds * 60 + (int.tryParse(p) ?? 0);
  }
  return Duration(seconds: seconds.clamp(0, 604800));
}

Uri? _officialUri(Object? v) {
  final uri = _uri(v);
  return uri != null &&
          uri.port == 443 &&
          (uri.host == 'bilibili.com' ||
              uri.host.endsWith('.bilibili.com') ||
              uri.host == 'b23.tv')
      ? uri
      : null;
}

Map<String, Object?> _liveRecommendation(Object? v) {
  final content = _map(v)['content'];
  if (content is! String || content.length > 65536) return const {};
  try {
    final root = _map(jsonDecode(content));
    final info = _map(root['live_play_info']);
    return info.isEmpty ? const {} : _liveLink(info, _id(info['room_id']));
  } on FormatException {
    return const {};
  }
}

Map<String, Object?> _liveLink(Map<String, Object?> info, String? roomId) => {
  ...info,
  if (roomId != null) 'jump_url': 'https://live.bilibili.com/$roomId',
};

bool _hasReadableBody(Map<String, Object?> body) {
  if (_text(body['text']).trim().isNotEmpty) return true;
  return _list(body['rich_text_nodes']).take(256).any((raw) {
    final node = _map(raw);
    final emoji = _map(node['emoji']);
    return node['type'] == 'RICH_TEXT_NODE_TYPE_LOTTERY' ||
        _text(
          node['text'],
          fallback: _text(node['orig_text'], fallback: _text(emoji['text'])),
        ).isNotEmpty ||
        node['type'] == 'RICH_TEXT_NODE_TYPE_EMOJI' &&
            (_uri(emoji['webp_url']) ??
                    _uri(emoji['gif_url']) ??
                    _uri(emoji['icon_url'])) !=
                null;
  });
}

(String?, int?) _commentTarget(
  String id,
  String type,
  Map<String, Object?> basic,
  Map<String, Object?> major,
) {
  if (basic.containsKey('comment_id_str') ||
      basic.containsKey('comment_type')) {
    final target = parseWebCommentTarget(basic);
    return (target?.oid, target?.type);
  }
  final rid = _id(basic['rid_str']);
  return switch (type) {
    'DYNAMIC_TYPE_WORD' ||
    'DYNAMIC_TYPE_FORWARD' ||
    'DYNAMIC_TYPE_LIVE' ||
    'DYNAMIC_TYPE_LIVE_RCMD' => (id, 17),
    'DYNAMIC_TYPE_AV' => (_id(_map(major['archive'])['aid']) ?? rid, 1),
    'DYNAMIC_TYPE_PGC' ||
    'DYNAMIC_TYPE_PGC_UNION' => (_id(_map(major['pgc'])['aid']) ?? rid, 1),
    'DYNAMIC_TYPE_DRAW' => (_id(_map(major['draw'])['id']) ?? rid, 11),
    'DYNAMIC_TYPE_ARTICLE' => (_id(_map(major['article'])['id']) ?? rid, 12),
    'DYNAMIC_TYPE_MUSIC' => (_id(_map(major['music'])['id']) ?? rid, 14),
    _ => (null, null),
  };
}
