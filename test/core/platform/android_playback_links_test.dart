import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

void main() {
  final manifest = XmlDocument.parse(
    File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
  );
  final main = manifest
      .findAllElements('activity')
      .singleWhere(
        (node) => node.getAttribute('android:name') == '.MainActivity',
      );
  final receiver = manifest
      .findAllElements('activity')
      .singleWhere(
        (node) => node.getAttribute('android:name') == '.PlaybackLinkActivity',
      );
  Iterable<XmlElement> filters(String action) => receiver
      .findElements('intent-filter')
      .where(
        (filter) => filter
            .findElements('action')
            .any(
              (node) =>
                  node.getAttribute('android:name') ==
                  'android.intent.action.$action',
            ),
      );

  Set<String> data(XmlElement filter, String field) => {
    for (final node in filter.findElements('data'))
      ?node.getAttribute('android:$field'),
  };

  test(
    'VIEW filters claim only playback hosts and leave official login alone',
    () {
      final hosts = <String>{};
      final schemes = <String>{};
      for (final filter in filters('VIEW')) {
        expect(
          filter
              .findElements('category')
              .map((node) => node.getAttribute('android:name')),
          containsAll([
            'android.intent.category.DEFAULT',
            'android.intent.category.BROWSABLE',
          ]),
        );
        final names = data(filter, 'host');
        expect(names, isNotEmpty);
        if (data(filter, 'scheme').contains('bilibili')) {
          expect(data(filter, 'scheme'), {'bilibili'});
          schemes.addAll(names);
        } else {
          expect(data(filter, 'scheme'), {'https', 'http'});
          hosts.addAll(names);
          if (names.contains('www.bilibili.com')) {
            expect(data(filter, 'pathPrefix'), {
              '/video/',
              '/bangumi/play/',
              '/cheese/play/',
            });
          }
        }
      }
      expect(hosts, {
        'www.bilibili.com',
        'm.bilibili.com',
        'bilibili.com',
        'live.bilibili.com',
        'b23.tv',
      });
      expect(schemes, {'video', 'live', 'pgc'});
      expect(
        main
            .findElements('meta-data')
            .singleWhere(
              (node) =>
                  node.getAttribute('android:name') ==
                  'flutter_deeplinking_enabled',
            )
            .getAttribute('android:value'),
        'false',
      );
    },
  );

  test('shares accept plain text independently of URL matching', () {
    expect(receiver.getAttribute('android:exported'), 'true');
    expect(receiver.getAttribute('android:noHistory'), 'true');
    final share = filters('SEND').single;
    expect(data(share, 'mimeType'), {'text/plain'});
    expect(data(share, 'scheme'), isEmpty);
    expect(filters('SEND_MULTIPLE'), isEmpty);
  });
}
