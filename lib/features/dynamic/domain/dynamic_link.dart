import '../../../domain/bilibili_link.dart';

String? dynamicPollId(Uri target) {
  if (target.userInfo.isNotEmpty) return null;
  final path = target.path.endsWith('/')
      ? target.path.substring(0, target.path.length - 1)
      : target.path;
  final web =
      target.scheme == 'https' &&
      target.port == 443 &&
      const {
        't.bilibili.com',
        'www.bilibili.com',
        'm.bilibili.com',
      }.contains(target.host) &&
      const {'/vote/h5/index', '/h5/vote'}.contains(path);
  final app =
      target.scheme == 'bilibili' &&
      !target.hasPort &&
      target.host == 'following' &&
      path == '/vote';
  final ids = target.queryParametersAll['vote_id'];
  if (ids == null || ids.length != 1) return null;
  final id = ids.single;
  return (web || app) &&
          RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(id) &&
          int.tryParse(id) != null
      ? id
      : null;
}

/// A topic tag's identity takes precedence over tracking or browser jump URLs.
/// Name-only and unrecognised topic links remain inside application search.
Uri? dynamicTopicDestination({String? id, required String name, Uri? url}) {
  final topicId = isBilibiliTopicId(id)
      ? id
      : url == null
      ? null
      : dynamicTopicId(url);
  if (topicId != null) {
    return Uri.https('www.bilibili.com', '/v/topic/detail', {
      'topic_id': topicId,
    });
  }
  var keyword = name.trim();
  if (keyword.length > 1 && keyword.startsWith('#') && keyword.endsWith('#')) {
    keyword = keyword.substring(1, keyword.length - 1).trim();
  }
  if (keyword.isEmpty) return null;
  if (keyword.length > 512) keyword = keyword.substring(0, 512);
  return Uri.https('search.bilibili.com', '/all', {'keyword': keyword});
}
