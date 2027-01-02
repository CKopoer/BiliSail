import 'bilibili_link.dart';
import 'bilibili_video_reference.dart';
import 'content_link.dart';
import 'video.dart';

enum ClipboardLinkKind { video, live, pgc, course, short }

/// Contains only a validated playback intent, never the surrounding share text.
final class ClipboardPlaybackLink {
  const ClipboardPlaybackLink._(this.kind, this.target, {this.lookup});

  final ClipboardLinkKind kind;
  final Uri target;
  // AV numbers and opaque short codes need a lookup after confirmation.
  final Uri? lookup;

  String get id => target.pathSegments.last;
  ContentLink get intent => ContentLink.fromUri(target);

  // Consume unsupported URLs whole. Their paths and queries may contain
  // realistic Bilibili URLs or video IDs that aren't independent links.
  static final _tokens = RegExp(
    r'(?<![a-z0-9_@./:?=&%#-])(?:'
    r'(?:[a-z][a-z0-9+.-]*://|(?://)?(?:'
    '$bareBilibiliLinkHostPattern'
    r''')/)[^\s<>"'，。！？；：、（）【】「」『』《》]+|'''
    r'(?:BV[a-z0-9]{10}|av[1-9][0-9]{0,18})(?![a-z0-9_/@=&%#-]))',
    caseSensitive: false,
  );
  static final _shortCode = RegExp(r'^/([a-zA-Z0-9_-]{1,64})/?$');
  static final _numericId = RegExp(r'^[1-9][0-9]{0,127}$');

  /// An Android VIEW must match as a whole, even for an explicit Intent
  /// that bypassed the manifest filters. Never search it for embedded IDs.
  static ClipboardPlaybackLink? parseView(String text) {
    if (text.isEmpty ||
        text.length > 2048 ||
        text.contains(RegExp(r'[\x00-\x20\\\x7f]'))) {
      return null;
    }
    final address = text.split(RegExp('[?#]')).first;
    if (!RegExp(
      r'^(?:https?|bilibili)://[a-zA-Z0-9.]+(?::[0-9]+)?/[-a-zA-Z0-9_/]+(?:\.html)?$',
    ).hasMatch(address)) {
      return null;
    }
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    if (uri.scheme == 'bilibili' &&
        !const {'video', 'live', 'pgc'}.contains(uri.host)) {
      return null;
    }
    return _fromUri(uri);
  }

  static ClipboardPlaybackLink? parse(String text) =>
      _candidates(text).firstOrNull;

  /// Prefer real URLs over IDs in a share title, as with the clipboard.
  static List<ClipboardPlaybackLink> parseShare(String text) {
    final seen = <Uri>{};
    return _candidates(text).where((link) => seen.add(link.target)).toList();
  }

  static Iterable<ClipboardPlaybackLink> _candidates(String text) sync* {
    if (text.isEmpty || text.length > 8192) return;
    final bare = <ClipboardPlaybackLink>[];
    var hasUrl = false;
    for (final match in _tokens.allMatches(text)) {
      if (match.end - match.start > 2048) continue;
      final token = trimPublicLinkPunctuation(match[0] ?? '');
      final video = bareBilibiliVideoUri(token);
      if (video != null) {
        if (_fromUri(video) case final link?) bare.add(link);
        continue;
      }
      final uri = parsePublicLinkText(token);
      if (uri == null) continue;
      final link = _fromUri(uri);
      if (link != null) {
        hasUrl = true;
        yield link;
      }
    }
    if (!hasUrl) yield* bare;
  }

  static ClipboardPlaybackLink? _fromUri(Uri uri) {
    final location = bilibiliWorkspaceLocation(uri);
    if (location != null) {
      final target = Uri.parse(location);
      final kind = _playbackKind(target);
      return kind == null ? null : ClipboardPlaybackLink._(kind, target);
    }
    if (parseBilibiliVideoReference(uri)?.aid case final aid?) {
      final path = '/video/av$aid';
      return ClipboardPlaybackLink._(
        ClipboardLinkKind.video,
        Uri.parse(playbackLinkLocation(path, uri)),
        lookup: Uri.https('www.bilibili.com', path),
      );
    }
    if (!isBilibiliShortLink(uri)) return null;
    final code = _shortCode.firstMatch(uri.path)?[1];
    if (code == null) return null;
    // Never send a clipboard query string to the redirect service.
    return ClipboardPlaybackLink._(
      ClipboardLinkKind.short,
      Uri.parse(playbackLinkLocation('/short/$code', uri)),
      lookup: Uri.https('b23.tv', '/$code'),
    );
  }

  static ClipboardLinkKind? _playbackKind(Uri uri) {
    if (uri.hasScheme || uri.hasAuthority || !uri.hasAbsolutePath) return null;
    return switch (uri.pathSegments) {
      ['video', final id] when VideoId(id).isValid => ClipboardLinkKind.video,
      ['live', final id] when _numericId.hasMatch(id) => ClipboardLinkKind.live,
      ['pgc', 'episode' || 'season', final id] when _numericId.hasMatch(id) =>
        ClipboardLinkKind.pgc,
      ['course', 'episode' || 'season', final id]
          when _numericId.hasMatch(id) =>
        ClipboardLinkKind.course,
      _ => null,
    };
  }

  /// A short link may resolve to a profile, search, article or external site.
  /// Never send these to the router or the browser from the clipboard.
  Uri? resolvedTarget(String? location) {
    if (location == null) return null;
    final resolved = Uri.tryParse(location);
    if (resolved == null) return null;
    final kind = _playbackKind(resolved);
    if (kind == null) return null;
    if (kind == ClipboardLinkKind.live || !target.hasQuery) return resolved;
    return resolved.replace(
      queryParameters: {...resolved.queryParameters, ...target.queryParameters},
    );
  }

  bool alreadyOpen(Uri current) {
    if (lookup != null || current.path != target.path) return false;
    if (intent.position != null || intent.comment != null) return false;
    return target.queryParameters.entries.every(
      (entry) => current.queryParameters[entry.key] == entry.value,
    );
  }
}
