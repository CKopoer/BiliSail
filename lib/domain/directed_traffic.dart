part of 'media_cdn.dart';

/// Static intersection of the cu, ct and cm VOD rules reviewed on 2026-12-26.
/// An address match says nothing about a subscriber's actual billing.
enum DirectedAction {
  direct,
  mirror,
  proxy,
  original,
  unsupported,
  excluded;

  bool get compatible => this == direct || this == mirror || this == proxy;
}

typedef DirectedRoute = ({Uri original, DirectedAction action});

final class DirectedTrafficCdn implements MediaCdnPolicy {
  const DirectedTrafficCdn();

  static const rulesVersion = 'd7003d1dfcfacc831dce4a2acb18d9c2';
  static final _upos = RegExp(r'^upos-[a-z0-9-]+\.bilivideo\.com$');
  static final _direct = RegExp(
    r'^(?:upos-tf-|cn-)[a-z0-9-]+\.(?:bilivideo|acgvideo)\.com$',
  );
  static final _mcdn = RegExp(
    r'^(?:[a-z0-9-]+\.)+mcdn\.bilivideo\.(?:com|cn|net)$',
  );

  @override
  List<Uri> order(Iterable<Uri> urls) => List.unmodifiable(routes(urls).keys);

  /// Keep server-supplied compatible addresses ahead of locally derived
  /// candidates. Every original remains available within its own track.
  Map<Uri, DirectedRoute> routes(Iterable<Uri> urls) {
    final direct = <Uri, DirectedRoute>{};
    final derived = <Uri, DirectedRoute>{};
    final originals = <Uri, DirectedRoute>{};
    for (final uri in MediaCdnPreference.automatic.order(urls)) {
      final action = _match(uri);
      final route = (original: uri, action: action);
      if (action == DirectedAction.direct) {
        direct[uri] = route;
      } else if (action.compatible) {
        final candidate = action == DirectedAction.proxy
            ? Uri.https(_tfProxy, '/', {'url': uri.toString()})
            : uri.replace(
                scheme: 'https',
                host: uri.path.startsWith('/v1/resource/')
                    ? 'upos-tf-all-tx2.bilivideo.com'
                    : MediaCdnPreference.tfTx.host,
                port: 443,
              );
        derived.putIfAbsent(candidate, () => route);
        originals[uri] = (original: uri, action: DirectedAction.original);
      } else {
        originals[uri] = route;
      }
    }
    derived.removeWhere((uri, _) => direct.containsKey(uri));
    return Map.unmodifiable({...direct, ...derived, ...originals});
  }

  static DirectedAction _match(Uri uri) {
    if (!_safeMediaUrl(uri)) return DirectedAction.excluded;
    final host = uri.host;
    if (!uri.hasPort && (host == _tfProxy || host == _tfProxyBackup)) {
      return DirectedAction.direct;
    }
    final object =
        uri.path.startsWith('/upgcxcode/') &&
        uri.path.length > '/upgcxcode/'.length;
    final resource =
        uri.path.startsWith('/v1/resource/') &&
        uri.path.length > '/v1/resource/'.length;
    if (!object && !resource) return DirectedAction.unsupported;
    final mcdn = _mcdn.hasMatch(host) || _publicIpv4(host);
    final upos = _upos.hasMatch(host);
    final direct = _direct.hasMatch(host);
    if (!mcdn && !upos && !direct) return DirectedAction.unsupported;
    if (uri.queryParameters['trafree'] == '1') return DirectedAction.direct;
    if (uri.hasPort) {
      // The port rule is evaluated before the more specific object path.
      if (mcdn && uri.port >= 40 && uri.port.toString().startsWith('4')) {
        return DirectedAction.proxy;
      }
      if (object && uri.port >= 9000 && uri.port <= 9999) {
        return DirectedAction.mirror;
      }
      if (mcdn && resource) {
        return uri.path.startsWith('/v1/resource/upgcxcode/')
            ? DirectedAction.mirror
            : DirectedAction.proxy;
      }
      return DirectedAction.unsupported;
    }
    if (direct) return DirectedAction.direct;
    if (upos && object && host.startsWith('upos-sz-estg')) {
      return DirectedAction.mirror;
    }
    if (upos && object || _mcdn.hasMatch(host) && host.endsWith('.com')) {
      return DirectedAction.proxy;
    }
    return DirectedAction.unsupported;
  }
}

const _tfProxyBackup = 'proxy-tf-all-ws1.bilivideo.com';

bool _safeMediaUrl(Uri uri) =>
    (uri.scheme == 'https' || uri.scheme == 'http') &&
    uri.userInfo.isEmpty &&
    !uri.hasFragment &&
    uri.port > 0 &&
    uri.port <= 65535;

bool isTfAddress(Uri uri) =>
    _safeMediaUrl(uri) &&
    !uri.hasPort &&
    const {
      'upos-tf-all-hw.bilivideo.com',
      'upos-tf-all-tx.bilivideo.com',
      'upos-tf-all-tx2.bilivideo.com',
      _tfProxy,
      _tfProxyBackup,
    }.contains(uri.host);

bool _publicIpv4(String host) {
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final bytes = <int>[];
  for (final part in parts) {
    final byte = int.tryParse(part);
    if (byte == null || byte < 0 || byte > 255 || '$byte' != part) {
      return false;
    }
    bytes.add(byte);
  }
  return switch (bytes) {
    [0 || 10 || 127 || >= 224, ...] ||
    [100, >= 64 && <= 127, ...] ||
    [169, 254, ...] ||
    [172, >= 16 && <= 31, ...] ||
    [192, 0 || 168, ...] ||
    [192, 88, 99, _] ||
    [198, 18 || 19, ...] ||
    [198, 51, 100, _] ||
    [203, 0, 113, _] => false,
    _ => true,
  };
}
