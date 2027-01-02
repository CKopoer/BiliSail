import 'dart:io';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/core/platform/bilibili_webview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';

import 'fake_passport_webview.dart';

void main() {
  final original = WebViewPlatform.instance;
  late FakePassportPlatform platform;
  setUp(() {
    platform = FakePassportPlatform();
    WebViewPlatform.instance = platform;
  });
  tearDown(() => WebViewPlatform.instance = original ?? FakePassportPlatform());

  testWidgets(
    'message pages restrict credentials and navigation and close on account changes',
    (tester) async {
      final requests = ApiRequests();
      final uri = Uri.parse(
        'https://member.bilibili.com/platform/home?from=im#/creator',
      );
      const session = 'fixture%2Cpart%2ftail%3D%25+/=';
      final expires = DateTime.utc(2099, 1, 1);
      final jar = ApiCookieJar()
        ..receive(Uri.https('member.bilibili.com', '/'), [
          'SESSDATA=$session; Domain=.bilibili.com; Path=/; Secure; HttpOnly; '
              'Expires=${HttpDate.format(expires)}',
          'bili_jct=fixture; Domain=.bilibili.com; Path=/; Secure',
          'DedeUserID=1; Path=/',
          'DedeUserID__ckMd5=fixture; Domain=.bilibili.com; Path=/auth',
          'other=ignore; Domain=.bilibili.com; Path=/',
        ]);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('home'))),
      );
      final context = tester.element(find.text('home'));
      final opened = showMessagePage(
        context,
        uri,
        requests: requests,
        jar: jar,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final controller = platform.controller;
      expect(controller.target, uri);
      expect(controller.channels, isEmpty);
      final cookies = platform.cookies.written;
      expect(cookies.map((e) => e.name), ['SESSDATA', 'bili_jct']);
      expect(
        cookies.every((e) => e.domain == '.bilibili.com' && e.isSecure == true),
        isTrue,
      );
      expect(cookies.first.isHttpOnly, isTrue);
      // Native field-based stores use value directly. Android serializes a
      // Set-Cookie header and decodes it again on plugin readback.
      expect(cookies.first.value, session);
      final written = cookies
          .map(
            (cookie) => Cookie.fromSetCookieValue(
              cookie.forUrlStore.toSetCookieHeader(),
            ),
          )
          .toList();
      expect(written.first.value, session);
      expect(written.first.expires, expires);
      expect(written.first.httpOnly, isTrue);
      expect(written.last.value, 'fixture');
      expect(written.last.httpOnly, isFalse);
      expect(written.last.expires, isNull);
      for (final cookie in written) {
        expect(cookie.domain, '.bilibili.com');
        expect(cookie.path, '/');
        expect(cookie.secure, isTrue);
      }
      controller.navigation.finished?.call(uri.toString());
      Future<NavigationDecision> navigate(String url) async =>
          controller.navigation.request!(
            NavigationRequest(url: url, isMainFrame: true),
          );
      expect(
        await navigate(
          'https://message.bilibili.com/#/whisper/customer/shop42',
        ),
        NavigationDecision.navigate,
      );
      for (final url in [
        'javascript:alert(0)',
        'bilibili://video/42',
        'http://www.bilibili.com',
        'https://www.bilibili.com:444/',
        'https://evil@member.bilibili.com',
        'https://member.bilibili.com.example.org',
        'https://b23.tv/test',
      ]) {
        expect(await navigate(url), NavigationDecision.prevent);
      }
      requests.advanceSession();
      await tester.pumpAndSettle();
      expect(await opened, isFalse);
      expect(find.text('消息详情'), findsNothing);
      expect(controller.closes, 1);
      expect(jar.headerFor(uri), contains('SESSDATA=$session'));
    },
  );
}
