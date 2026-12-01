import 'article_address.dart';
import 'bilibili_video_reference.dart';
import 'content_link.dart';
import 'course_address.dart';
import 'user.dart';

/// Maps public content to the existing workspace routes without network access.
String? bilibiliWorkspaceLocation(Uri uri) {
  if (parseBilibiliVideoReference(uri)?.video case final video?) {
    return playbackLinkLocation('/video/${video.value}', uri);
  }
  final canonical = _canonicalContentUri(uri);
  if (canonical == null) return null;
  final target = _withoutMalformedQuery(canonical);
  final course = CourseAddress.parse(target);
  if (course != null) return playbackLinkLocation(course.location, target);
  final article = ArticleAddress.workspaceLocation(target);
  if (article != null) return article;
  final topic = dynamicTopicId(target);
  if (topic != null) return '/topic/$topic';
  final query = dynamicSearchQuery(target);
  if (query != null) {
    return Uri(path: '/search', queryParameters: {'q': query}).toString();
  }

  final path = target.path;
  final host = target.host;
  if (target.scheme == 'https' && host == 'live.bilibili.com') {
    final id = RegExp(r'^/(?:blanc/)?([1-9][0-9]{0,127})/?$')
        .firstMatch(path)?[1];
    return id == null ? null : '/live/$id';
  }
  if (target.scheme == 'https' && host == 'space.bilibili.com') {
    final match = RegExp(
      r'^/([1-9][0-9]*)(?:/(dynamic|video|favlist|lists))?/?$',
    ).firstMatch(path);
    final id = match?[1];
    if (id == null || !UserId(id).isValid) return null;
    final section = switch (match?[2]) {
      'dynamic' => 'dynamics',
      'favlist' => 'folders',
      'lists' => 'collections',
      _ => null,
    };
    return section == null ? '/user/$id' : '/user/$id?section=$section';
  }

  if (target.scheme != 'https') return null;
  if (bilibiliWebHosts.contains(host)) {
    final pgc = RegExp(r'^/bangumi/play/(ep|ss)([1-9][0-9]*)/?$')
        .firstMatch(path);
    if (pgc != null) {
      final kind = pgc[1] == 'ep' ? 'episode' : 'season';
      return playbackLinkLocation('/pgc/$kind/${pgc[2]}', target);
    }
  }
  final dynamicPath = switch (host) {
    't.bilibili.com' => r'^/([1-9][0-9]{0,127})/?$',
    _ when bilibiliWebHosts.contains(host) =>
      r'^/(?:mobile/|h5/|v/)?dynamic/([1-9][0-9]{0,127})/?$',
    _ => null,
  };
  if (dynamicPath == null) return null;
  final id = RegExp(dynamicPath).firstMatch(path)?[1];
  if (id == null) return null;
  final kind = target.queryParameters['type'] == '2'
      ? 'dynamic/resource'
      : 'dynamic';
  return playbackLinkLocation('/$kind/$id', target, playback: false);
}

Uri? _canonicalContentUri(Uri uri) {
  if (isStandardWebUri(uri) && bilibiliContentHosts.contains(uri.host)) {
    return uri.scheme == 'http' ? uri.replace(scheme: 'https') : uri;
  }
  if (uri.scheme != 'bilibili' || uri.userInfo.isNotEmpty || uri.hasPort) {
    return null;
  }
  if (!uri.path.startsWith('/')) return uri;
  final segments = uri.path.substring(1).split('/');
  final parts = segments.lastOrNull == ''
      ? segments.sublist(0, segments.length - 1)
      : segments;
  final id = parts.lastOrNull;
  if (id == null || !RegExp(r'^[1-9][0-9]{0,127}$').hasMatch(id)) return uri;
  Uri web(String host, String path) =>
      uri.replace(scheme: 'https', host: host, path: path);
  return switch ((uri.host, parts)) {
    ('space', [_]) => web('space.bilibili.com', '/$id'),
    ('live', [_]) => web('live.bilibili.com', '/$id'),
    ('article', [_]) => web('www.bilibili.com', '/read/cv$id'),
    ('opus', [_]) => web('www.bilibili.com', '/opus/$id'),
    ('dynamic', [_]) ||
    ('following', ['detail', _]) => web('t.bilibili.com', '/$id'),
    ('pgc', ['season', _]) => web('www.bilibili.com', '/bangumi/play/ss$id'),
    ('pgc', ['season', 'ep', _]) => web(
      'www.bilibili.com',
      '/bangumi/play/ep$id',
    ),
    _ => uri,
  };
}

/// Token used by rich text for Bilibili links without a scheme.
const bareBilibiliLinkHostPattern =
    r'(?:(?:www|m|space|live|t|search)\.)?bilibili\.com|b23\.tv';

Uri? parsePublicLinkText(String text) {
  final normalized = text.startsWith('//')
      ? 'https:$text'
      : RegExp(
          '^(?:$bareBilibiliLinkHostPattern)/',
          caseSensitive: false,
        ).hasMatch(text)
      ? 'https://$text'
      : text;
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  if (uri.scheme == 'bilibili') {
    return bilibiliWorkspaceLocation(uri) != null ||
            parseBilibiliVideoReference(uri)?.aid != null
        ? uri
        : null;
  }
  return uri.scheme == 'http' || uri.scheme == 'https' ? uri : null;
}

String? dynamicSearchQuery(Uri target) {
  if (target.scheme != 'https' ||
      target.port != 443 ||
      target.userInfo.isNotEmpty ||
      target.host != 'search.bilibili.com' ||
      !const {'/all', '/all/'}.contains(target.path)) {
    return null;
  }
  final keyword = target.queryParameters['keyword']?.trim();
  return keyword != null && keyword.isNotEmpty && keyword.length <= 512
      ? keyword
      : null;
}

String? dynamicTopicId(Uri target) {
  if (target.userInfo.isNotEmpty) return null;
  final path = target.path.endsWith('/')
      ? target.path.substring(0, target.path.length - 1)
      : target.path;
  const hosts = {'www.bilibili.com', 'm.bilibili.com'};
  const paths = {'/v/topic/detail', '/topic-detail', '/topic'};
  final web =
      target.scheme == 'https' &&
      target.port == 443 &&
      hosts.contains(target.host) &&
      paths.contains(path);
  final app =
      target.scheme == 'bilibili' &&
      !target.hasPort &&
      ((const {'topic', 'topic-detail'}.contains(target.host) &&
              path.isEmpty) ||
          (hosts.contains(target.host) && paths.contains(path)));
  if (!web && !app) {
    return null;
  }
  final id = target.queryParameters['topic_id'];
  return isBilibiliTopicId(id) ? id : null;
}

bool isBilibiliTopicId(String? id) =>
    id != null && id.length <= 128 && RegExp(r'^[1-9][0-9]*$').hasMatch(id);

Uri _withoutMalformedQuery(Uri uri) {
  try {
    uri.queryParameters;
    return uri;
  } on FormatException {
    return uri.replace(query: '');
  }
}

String playbackLinkLocation(String path, Uri target, {bool playback = true}) {
  final source = _withoutMalformedQuery(target);
  final query = source.queryParameters;
  String? id(String? value) =>
      value != null && RegExp(r'^[1-9][0-9]{0,29}$').hasMatch(value)
      ? value
      : null;
  final comments =
      CommentLocation.fromWebUri(source)?.queryParameters ??
      const <String, String>{};
  String location(Map<String, String> parameters) => parameters.isEmpty
      ? path
      : Uri(path: path, queryParameters: parameters).toString();
  if (!playback) return location(comments);
  int? milliseconds = int.tryParse(query['start_progress'] ?? '');
  if (milliseconds == null) {
    final progress = int.tryParse(query['dm_progress'] ?? '');
    if (progress != null && progress >= 0) {
      milliseconds = (progress - 3000).clamp(0, progress);
    }
  }
  if (milliseconds == null) {
    final seconds = double.tryParse(query['t'] ?? '');
    if (seconds != null &&
        seconds.isFinite &&
        seconds >= 0 &&
        seconds <= 604800) {
      milliseconds = (seconds * 1000).round();
    }
  }
  final parameters = <String, String>{
    'cid': ?id(query['cid']),
    'p': ?id(query['p']),
    ...comments,
    if (milliseconds != null) 'start_progress': '$milliseconds',
  };
  final link = ContentLink.fromUri(Uri(queryParameters: parameters));
  if (link.position == null) parameters.remove('start_progress');
  if (link.page == null) parameters.remove('p');
  return location(parameters);
}

String trimPublicLinkPunctuation(String text) {
  var end = text.length;
  while (end > 0) {
    final last = text[end - 1];
    if ('.,!?;:'.contains(last)) {
      end--;
      continue;
    }
    final opening = const {')': '(', ']': '[', '}': '{'}[last];
    if (opening != null) {
      final candidate = text.substring(0, end);
      if (opening.allMatches(candidate).length <
          last.allMatches(candidate).length) {
        end--;
        continue;
      }
    }
    break;
  }
  return text.substring(0, end);
}
