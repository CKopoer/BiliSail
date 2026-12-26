import 'package:bilisail/domain/media_cdn.dart';
import 'package:bilisail/domain/playback_network.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pcdn = Uri.parse('https://xy1.mcdn.bilivideo.cn:4483/v.m4s?k=test');
  final tencent = Uri.parse(
    'https://upos-sz-mirrorcos.bilivideo.com/v%2F1.m4s?k=test',
  );
  final huawei = Uri.parse(
    'https://upos-sz-mirrorhwb.bilivideo.com/v.m4s?k=test',
  );
  final alibaba = Uri.parse(
    'https://upos-sz-mirrorali.bilivideo.com/v.m4s?k=test',
  );
  final baidu = Uri.parse(
    'https://upos-sz-mirrorbd.bilivideo.com/v.m4s?k=test',
  );
  final urls = [pcdn, tencent, huawei, alibaba, baidu];

  final mirrorSource = Uri.parse(
    'https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/00/01/v%2F1.m4s?token=fixture%2Bkey&x=1&x=2',
  );
  group('static mobile media rules', () {
    const policy = DirectedTrafficCdn();
    final resource = Uri.parse(
      'https://xy1.mcdn.bilivideo.cn:4483/v1/resource/v%2F1.m4s?deadline=100&key=a%2Bb&x=1&x=2',
    );
    final ip = Uri.parse('http://123.45.67.89:4483/v1/resource/v.m4s?k=2');

    test('requires opt-in, confirmed mobile data and an automatic policy', () {
      const defaults = AppSettings.defaults();
      final enabled = defaults.copyWith(directedTrafficEnabled: true);
      for (final path in [null, ...PlaybackNetwork.values]) {
        expect(defaults.mediaCdnFor(path).order([resource]), [resource]);
        for (final cdn in MediaCdnPreference.values) {
          final actual = enabled.copyWith(mediaCdn: cdn).mediaCdnFor(path);
          if (path == PlaybackNetwork.mobile &&
              (cdn == MediaCdnPreference.automatic ||
                  cdn == MediaCdnPreference.regular)) {
            expect(actual, policy);
          } else {
            expect(actual, cdn);
          }
        }
      }
    });

    test('a known VPN keeps the mobile quality hint but skips routing', () {
      expect(PlaybackNetwork.mobileVpn.useMobileQuality, isTrue);
      expect(PlaybackNetwork.mobileVpn.isMobileData, isTrue);
      expect(
        AppSettings(directedTrafficEnabled: true)
            .mediaCdnFor(PlaybackNetwork.mobileVpn),
        MediaCdnPreference.automatic,
      );
    });

    test('regular UPOS candidates use a single proxy and preserve the signed original', () {
      for (final name in ['ali', 'cos', 'hw']) {
        final original = mirrorSource.replace(
          host: 'upos-sz-mirror$name.bilivideo.com',
        );
        final ordered = policy.order([original, original]);
        expect(ordered, hasLength(2));
        final proxy = ordered.first;
        expect(proxy.host, 'proxy-tf-all-ws.bilivideo.com');
        expect(proxy.scheme, 'https');
        expect(proxy.path, '/');
        expect(proxy.queryParameters, {'url': original.toString()});
        expect(ordered.last, same(original));
        expect(policy.order(ordered), ordered);
        expect(() => ordered.clear(), throwsUnsupportedError);
      }
    });

    test(
      'direct addresses precede transformations and every original survives',
      () {
        final tf = mirrorSource.replace(host: MediaCdnPreference.tfTx.host);
        final direct = mirrorSource.replace(
          host: MediaCdnPreference.hkBcache.host,
        );
        final marked = mirrorSource.replace(query: 'trafree=1&sig=abc');
        final routes = policy.routes([
          resource,
          mirrorSource,
          tf,
          direct,
          marked,
          ip,
        ]);
        final ordered = routes.keys.toList();
        expect(ordered.take(3), [tf, marked, direct]);
        expect(
          ordered.skip(3).take(3).map((url) => url.queryParameters['url']),
          [mirrorSource.toString(), resource.toString(), ip.toString()],
        );
        expect(ordered.skip(6), [mirrorSource, resource, ip]);
        expect(routes[tf]?.action, DirectedAction.direct);
        expect(routes[ordered[4]]?.original, same(resource));
        expect(mediaCdnDeadline(ordered[4]), 100);
        expect(routes[resource]?.action, DirectedAction.original);
      },
    );

    test(
      'first matching MCDN port or path and estg rule choose the right host',
      () {
        final path = '/v1/resource/upgcxcode/file.m4s';
        for (final (original, host) in [
          (resource.replace(path: path), 'proxy-tf-all-ws.bilivideo.com'),
          (
            resource.replace(port: 8080, path: path),
            'upos-tf-all-tx2.bilivideo.com',
          ),
          (resource.replace(port: 8080), 'proxy-tf-all-ws.bilivideo.com'),
          (
            resource.replace(port: 9801, path: '/upgcxcode/file.m4s'),
            'upos-tf-all-tx.bilivideo.com',
          ),
          (
            mirrorSource.replace(host: 'upos-sz-estgcos.bilivideo.com'),
            'upos-tf-all-tx.bilivideo.com',
          ),
        ]) {
          final ordered = policy.order([original]);
          expect(ordered.first.host, host);
          expect(ordered.first.hasPort, isFalse);
          if (host.startsWith('upos-')) {
            expect(ordered.first.path, original.path);
            expect(ordered.first.query, original.query);
          }
          expect(ordered.last, original);
          expect(policy.order(ordered), ordered);
        }
      },
    );

    test(
      'existing TF mirror wins a collision, with no duplicated candidate',
      () {
        final original = mirrorSource.replace(
          host: 'upos-sz-estgcos.bilivideo.com',
        );
        final tf = original.replace(host: MediaCdnPreference.tfTx.host);
        final routes = policy.routes([original, tf, original]);
        expect(routes.keys, [tf, original]);
        expect(routes[tf]?.action, DirectedAction.direct);
        expect(routes[tf]?.original, same(tf));
      },
    );

    test('ignores unrelated, local, malformed and credentialed sources', () {
      for (final uri in [
        pcdn,
        resource.replace(host: 'xy1.mcdn.bilivideo.cn.example.org'),
        resource.replace(host: '127.0.0.1'),
        resource.replace(host: '192.168.1.1'),
        resource.replace(host: '999.1.2.3'),
        resource.replace(userInfo: 'user:pass'),
        resource.replace(scheme: 'ftp'),
        resource.replace(fragment: 'ignored'),
        resource.replace(path: '/v1/resourceful/video.m4s'),
        mirrorSource.replace(host: 'third-party.example'),
        mirrorSource.replace(host: MediaCdnPreference.akamai.host),
        mirrorSource.replace(host: 'upos-sz-mirrorali.bilivideo.com.example'),
        mirrorSource.replace(host: 'api.bilibili.com'),
        mirrorSource.replace(userInfo: 'name'),
        mirrorSource.replace(path: '/not-media'),
        resource.replace(host: '169.254.169.254'),
        resource.replace(host: '100.88.0.1'),
        resource.replace(host: '172.16.1.2'),
        resource.replace(host: '203.0.113.2'),
        resource.replace(host: '198.51.100.1'),
        resource.replace(host: '[::1]'),
      ]) {
        expect(policy.order([uri]), [uri]);
      }
      expect(policy.order([]), isEmpty);
    });
  });

  for (final option in MediaCdnPreference.values.where(
    (item) => item.host != null,
  )) {
    test('${option.name} selects a mirror and keeps the original fallback', () {
      final ordered = orderMediaCdnUrls([pcdn, mirrorSource], option);
      expect(ordered.first.host, option.host);
      expect(ordered.first.scheme, mirrorSource.scheme);
      expect(ordered.first.path, mirrorSource.path);
      expect(ordered.first.query, mirrorSource.query);
      expect(ordered, containsAll([pcdn, mirrorSource]));
      expect(orderMediaCdnUrls(ordered, option), ordered);
      expect(mediaCdnProbeUrl([mirrorSource], option)?.host, option.host);
    });
  }

  test('specific mirrors do not rewrite unsupported sources or credentials', () {
    for (final source in [
      pcdn,
      Uri.parse('https://upos-sz-mirrorhw.bilivideo.com/video.m4s'),
      Uri.parse('https://upos-sz-mirrorhw.bilivideo.com:4483/upgcxcode/v.m4s'),
      Uri.parse(
        'https://user:password@upos-sz-mirrorhw.bilivideo.com/upgcxcode/v.m4s',
      ),
      Uri.parse(
        'https://upos-sz-mirrorhw.bilivideo.com.example.org/upgcxcode/v.m4s',
      ),
      Uri.parse('file:///upgcxcode/v.m4s'),
    ]) {
      expect(orderMediaCdnUrls([source], MediaCdnPreference.ali), [source]);
      expect(mediaCdnProbeUrl([source], MediaCdnPreference.ali), isNull);
    }
  });

  test(
    'a returned concrete host wins without replacing its path or signature',
    () {
      final existing = Uri.parse(
        'https://${MediaCdnPreference.ali.host}/video.m4s?key=original',
      );
      final ordered = orderMediaCdnUrls([
        mirrorSource,
        existing,
      ], MediaCdnPreference.ali);
      expect(identical(ordered.first, existing), isTrue);
      expect(ordered, [existing, mirrorSource]);
    },
  );

  test(
    'automatic prefers returned regular CDNs without rewriting signed URLs',
    () {
      final ordered = orderMediaCdnUrls([
        ...urls,
        tencent,
      ], MediaCdnPreference.automatic);
      expect(ordered, [tencent, huawei, alibaba, baidu, pcdn]);
      expect(identical(ordered.first, tencent), true);
      expect(ordered.first.toString(), tencent.toString());
      expect(orderMediaCdnUrls(ordered, MediaCdnPreference.automatic), ordered);
      expect(() => ordered.clear(), throwsUnsupportedError);
    },
  );

  test('automatic keeps provided fallbacks when no regular CDN exists', () {
    final edge = Uri.parse('https://node.edge.mountaintoys.cn/v.m4s?k=test');
    final lookalike = Uri.parse(
      'https://upos-sz-mirrorcos.bilivideo.com.example.org/v.m4s',
    );
    expect(
      orderMediaCdnUrls([pcdn, edge, lookalike], MediaCdnPreference.automatic),
      [pcdn, edge, lookalike],
    );
    expect(orderMediaCdnUrls([], MediaCdnPreference.automatic), isEmpty);
  });

  test('automatic distinguishes UPOS PCDN from provided regular mirrors', () {
    final disguisedPcdn = Uri.parse(
      'https://upos-sz-mirrorcos.bilivideo.com/upgcxcode/v.m4s?os=mcdn&k=a%2Bb',
    );
    final redirectedPcdn = Uri.parse(
      'https://upos-sz-302.test.bilivideo.com/upgcxcode/v.m4s?k=302',
    );
    final overseas = Uri.parse(
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/v.m4s?hdnts=fixture%2Bsignature',
    );
    final proxy = Uri.parse(
      'https://proxy-tf-all-ws.bilivideo.com/upgcxcode/v.m4s?k=fixture',
    );
    final ordered = orderMediaCdnUrls([
      disguisedPcdn,
      redirectedPcdn,
      overseas,
      tencent,
      proxy,
    ], MediaCdnPreference.automatic);
    expect(ordered, [overseas, tencent, proxy, disguisedPcdn, redirectedPcdn]);
    expect(ordered.first, same(overseas));
    expect(ordered.first.query, overseas.query);
  });

  test('regular CDN preference moves PCDN behind unchanged server backups', () {
    expect(orderMediaCdnUrls(urls, MediaCdnPreference.regular), [
      tencent,
      huawei,
      alibaba,
      baidu,
      pcdn,
    ]);
  });

  for (final (preference, preferred) in [
    (MediaCdnPreference.tencent, tencent),
    (MediaCdnPreference.huawei, huawei),
    (MediaCdnPreference.alibaba, alibaba),
    (MediaCdnPreference.baidu, baidu),
  ]) {
    test('$preference prefers only a returned matching host', () {
      expect(orderMediaCdnUrls(urls, preference), [
        preferred,
        ...urls.where((url) => url != preferred),
      ]);
      expect(orderMediaCdnUrls([pcdn], preference), [pcdn]);
      final lookalike = Uri.parse(
        'https://upos-sz-mirrorcos.bilivideo.com.example.org/v.m4s',
      );
      expect(orderMediaCdnUrls([lookalike, preferred], preference), [
        preferred,
        lookalike,
      ]);
    });
  }
}
