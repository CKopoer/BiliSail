/// A single resolution uses the same policy for video and all audio tracks.
abstract interface class MediaCdnPolicy {
  List<Uri> order(Iterable<Uri> urls);
}

enum MediaCdnPreference implements MediaCdnPolicy {
  automatic('自动（默认）'),
  regular('优先常规 CDN'),
  tencent('优先腾讯云'),
  huawei('优先华为云'),
  alibaba('优先阿里云'),
  baidu('优先百度云'),
  ali('ali（阿里云）', 'upos-sz-mirrorali.bilivideo.com'),
  alib('alib（阿里云）', 'upos-sz-mirroralib.bilivideo.com'),
  alio1('alio1（阿里云）', 'upos-sz-mirroralio1.bilivideo.com'),
  cos('cos（腾讯云）', 'upos-sz-mirrorcos.bilivideo.com'),
  cosb('cosb（腾讯云 VOD）', 'upos-sz-mirrorcosb.bilivideo.com'),
  coso1('coso1（腾讯云）', 'upos-sz-mirrorcoso1.bilivideo.com'),
  hw('hw（华为云）', 'upos-sz-mirrorhw.bilivideo.com'),
  hwb('hwb（华为云）', 'upos-sz-mirrorhwb.bilivideo.com'),
  hwo1('hwo1（华为云）', 'upos-sz-mirrorhwo1.bilivideo.com'),
  hw08c('08c（华为云）', 'upos-sz-mirror08c.bilivideo.com'),
  hw08h('08h（华为云）', 'upos-sz-mirror08h.bilivideo.com'),
  hw08ct('08ct（华为云）', 'upos-sz-mirror08ct.bilivideo.com'),
  tfHw('tf_hw（华为云）', 'upos-tf-all-hw.bilivideo.com'),
  tfTx('tf_tx（腾讯云）', 'upos-tf-all-tx.bilivideo.com'),
  akamai('akamai（海外）', 'upos-hz-mirrorakam.akamaized.net'),
  aliov('aliov（阿里云海外）', 'upos-sz-mirroraliov.bilivideo.com'),
  cosov('cosov（腾讯云海外）', 'upos-sz-mirrorcosov.bilivideo.com'),
  hwov('hwov（华为云海外）', 'upos-sz-mirrorhwov.bilivideo.com'),
  hkBcache('hk_bcache（Bilibili 海外）', 'cn-hk-eq-bcache-01.bilivideo.com');

  const MediaCdnPreference(this.label, [this.host]);
  final String label;
  final String? host;

  @override
  List<Uri> order(Iterable<Uri> urls) => orderMediaCdnUrls(urls, this);
}

List<Uri> orderMediaCdnUrls(Iterable<Uri> urls, MediaCdnPreference preference) {
  final provided = _orderProvidedUrls(urls, preference);
  final host = preference.host;
  if (host == null) return provided;
  final existing = provided.where((url) => url.host == host).firstOrNull;
  // Only the shared UPOS object path can be used on a different mirror.
  // PCDN resource paths, arbitrary hosts, credentials and custom ports stay intact.
  final source = provided.where(_canUseMirror).firstOrNull;
  final target = existing ?? source?.replace(host: host);
  return List.unmodifiable({?target, ...provided});
}

const _tfProxy = 'proxy-tf-all-ws.bilivideo.com';

/// Only an opt-in fallback for API-provided VOD tracks on mobile data.
/// A returned regular mirror always wins, even when another URL has a TF tag.
final class DirectedTrafficCdn implements MediaCdnPolicy {
  const DirectedTrafficCdn();

  static final _mcdn = RegExp(r'^[a-z0-9.-]+\.mcdn\.bilivideo\.(com|cn|net)$');
  static final _resource = RegExp(r'^/v\d/resource/.+');
  static final _upos = RegExp(r'^upos-[a-z0-9-]+\.bilivideo\.com$');

  @override
  List<Uri> order(Iterable<Uri> urls) {
    final provided = MediaCdnPreference.automatic.order(urls);
    if (provided.isEmpty || _isRegularMirror(provided.first)) return provided;

    Uri? upos;
    Uri? resource;
    for (final uri in provided) {
      if ((uri.scheme != 'https' && uri.scheme != 'http') ||
          uri.userInfo.isNotEmpty ||
          uri.hasFragment) {
        continue;
      }
      final host = uri.host;
      final mcdn = _mcdn.hasMatch(host) || _publicIpv4(host);
      if (mcdn && _resource.hasMatch(uri.path)) {
        resource = uri;
      } else if (uri.path.startsWith('/upgcxcode/') &&
          (mcdn ||
              (host.endsWith('.bilivideo.com') &&
                  (host.startsWith('upos-') || host.contains('-bcache-'))))) {
        upos = uri;
      } else if (host.endsWith('.szbdyd.com')) {
        final source = uri.queryParameters['xy_usource'];
        if (source != null && _upos.hasMatch(source)) {
          return List.unmodifiable({
            uri.replace(scheme: 'https', host: source, port: 443),
            ...provided,
          });
        }
      }
    }

    // Shared UPOS objects can use a regular mirror. Resource paths instead
    // need the entire signed URL as a single, once-encoded proxy parameter.
    final Uri candidate;
    if (upos != null) {
      candidate = upos.replace(
        scheme: 'https',
        host: MediaCdnPreference.ali.host,
        port: 443,
      );
    } else if (resource != null) {
      candidate = Uri.https(_tfProxy, '', {'url': resource.toString()});
    } else {
      return provided;
    }
    return List.unmodifiable({candidate, ...provided});
  }

  static bool _publicIpv4(String host) {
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
      [198, 18 || 19, ...] => false,
      _ => true,
    };
  }
}

/// The proxy keeps the original signature deadline inside its URL parameter.
int? mediaCdnDeadline(Uri uri) {
  final deadline = int.tryParse(uri.queryParameters['deadline'] ?? '');
  if (deadline != null || uri.scheme != 'https' || uri.host != _tfProxy) {
    return deadline;
  }
  final original = uri.queryParameters['url'];
  if (original == null) return null;
  return int.tryParse(
    Uri.tryParse(original)?.queryParameters['deadline'] ?? '',
  );
}

Uri? mediaCdnProbeUrl(Iterable<Uri> urls, MediaCdnPreference preference) {
  final ordered = orderMediaCdnUrls(urls, preference);
  final host = preference.host;
  return host == null
      ? ordered.firstOrNull
      : ordered.where((url) => url.host == host).firstOrNull;
}

bool _canUseMirror(Uri uri) =>
    (uri.scheme == 'https' || uri.scheme == 'http') &&
    uri.userInfo.isEmpty &&
    !uri.hasPort &&
    uri.path.startsWith('/upgcxcode/') &&
    ((uri.host.startsWith('upos-') && uri.host.endsWith('.bilivideo.com')) ||
        uri.host == MediaCdnPreference.akamai.host);

bool _isRegularMirror(Uri uri) {
  final host = uri.host;
  // Some PCDN addresses also use an UPOS hostname.
  return (host.startsWith('upos-') || host.startsWith('proxy-tf-')) &&
      (host.endsWith('.bilivideo.com') || host.endsWith('.akamaized.net')) &&
      host.split('-').elementAtOrNull(2)?.startsWith('302') != true &&
      uri.queryParameters['os'] != 'mcdn';
}

List<Uri> _orderProvidedUrls(
  Iterable<Uri> urls,
  MediaCdnPreference preference,
) {
  final unique = urls.toSet().toList();
  bool preferred(Uri uri) {
    final host = uri.host.toLowerCase();
    if (preference.host case final target?) return host == target;
    // The API's first URL can be a PCDN that serves the header promptly but
    // stalls on the Range needed for resume. Use returned regular CDNs from
    // the first open, keeping provider order and every original fallback.
    if (preference == MediaCdnPreference.automatic ||
        preference == MediaCdnPreference.regular) {
      return _isRegularMirror(uri);
    }
    if (!host.endsWith('.bilivideo.com')) return false;
    return switch (preference) {
      MediaCdnPreference.automatic || MediaCdnPreference.regular => false,
      MediaCdnPreference.tencent =>
        host.startsWith('upos-') &&
            RegExp(r'(?:mirror|estg)cos').hasMatch(host),
      MediaCdnPreference.huawei =>
        host.startsWith('upos-') && host.contains('mirrorhw'),
      MediaCdnPreference.alibaba =>
        host.startsWith('upos-') && host.contains('mirrorali'),
      MediaCdnPreference.baidu =>
        host.startsWith('upos-') && host.contains('mirrorbd'),
      _ => false,
    };
  }

  return List.unmodifiable([
    ...unique.where(preferred),
    ...unique.where((url) => !preferred(url)),
  ]);
}
