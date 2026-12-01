import 'video.dart';

/// A public video reference, before resolving an AV identifier to a BV identifier.
final class BilibiliVideoReference {
  const BilibiliVideoReference.bv(this.video) : aid = null;
  const BilibiliVideoReference.av(this.aid) : video = null;
  final VideoId? video;
  final String? aid;
}

const bilibiliWebHosts = {'bilibili.com', 'www.bilibili.com', 'm.bilibili.com'};
const bilibiliContentHosts = {
  ...bilibiliWebHosts,
  'space.bilibili.com',
  'live.bilibili.com',
  't.bilibili.com',
  'search.bilibili.com',
  'b23.tv',
};

bool isStandardWebUri(Uri uri) =>
    uri.userInfo.isEmpty &&
    ((uri.scheme == 'https' && uri.port == 443) ||
        (uri.scheme == 'http' && uri.port == 80));

bool isBilibiliShortLink(Uri uri) =>
    isStandardWebUri(uri) && uri.host == 'b23.tv';

BilibiliVideoReference? parseBilibiliVideoReference(Uri uri) {
  if (uri.scheme == 'bilibili') {
    if (uri.host != 'video' || uri.userInfo.isNotEmpty || uri.hasPort) {
      return null;
    }
    final match = RegExp(r'^/([^/]+)/?$').firstMatch(uri.path);
    final id = match?.group(1);
    if (id == null) return null;
    return _videoIdentifier(id) ??
        (RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(id)
            ? BilibiliVideoReference.av(id)
            : null);
  }
  if (!isStandardWebUri(uri) ||
      !(bilibiliWebHosts.contains(uri.host) || isBilibiliShortLink(uri))) {
    return null;
  }
  final match = RegExp(
    uri.host == 'b23.tv'
        ? r'^/((?:BV[0-9A-Za-z]{10})|(?:av[1-9][0-9]{0,18}))/?$'
        : r'^/video/((?:BV[0-9A-Za-z]{10})|(?:av[1-9][0-9]{0,18}))(?:\.html)?/?$',
    caseSensitive: false,
  ).firstMatch(uri.path);
  if (match == null) return null;
  final id = match.group(1);
  if (id == null) return null;
  return _videoIdentifier(id);
}

BilibiliVideoReference? _videoIdentifier(String id) {
  if (RegExp(r'^[bB][vV][0-9A-Za-z]{10}$').hasMatch(id)) {
    // Only the prefix is case insensitive; the BV payload keeps its case.
    return BilibiliVideoReference.bv(VideoId('BV${id.substring(2)}'));
  }
  if (RegExp(r'^[aA][vV][1-9][0-9]{0,18}$').hasMatch(id)) {
    return BilibiliVideoReference.av(id.substring(2));
  }
  return null;
}

/// Recognize bare video IDs in comments without losing URI query or fragment.
Uri? bareBilibiliVideoUri(String text) {
  final link = _videoIdentifier(text);
  if (link == null) return null;
  return Uri.https(
    'www.bilibili.com',
    '/video/${link.video?.value ?? 'av${link.aid}'}',
  );
}
