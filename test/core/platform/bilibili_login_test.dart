import 'package:bilisail/core/platform/bilibili_login.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bilisail/bilibili_login');
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final qr = Uri.parse(
    'https://passport.bilibili.com/x/passport-tv-login/h5/qrcode/auth'
    '?auth_code=fixture%2Bcode&source=phone%26pad',
  );
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(launcher, null);
  });

  test('Android and iOS wrap the same complete QR URL once', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    expect(await openBilibiliLogin(qr), isTrue);
    expect(calls.single.method, 'open');
    final link = Uri.parse(calls.single.arguments as String);
    expect(link.scheme, 'bilibili');
    expect(link.authority, 'browser');
    expect(link.queryParametersAll, {
      'url': [qr.toString()],
    });

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final launches = <MethodCall>[];
    messenger.setMockMethodCallHandler(launcher, (call) async {
      launches.add(call);
      return true;
    });
    expect(await openBilibiliLogin(qr), isTrue);
    expect(calls, hasLength(1));
    expect(launches.single.method, 'launch');
    final options = launches.single.arguments as Map<Object?, Object?>;
    expect(options['url'], link.toString());
    expect(options['useSafariVC'], isFalse);
    expect(options['useWebView'], isFalse);
    expect(options['universalLinksOnly'], isFalse);
  });

  for (final (platform, target) in [
    (TargetPlatform.android, channel),
    (TargetPlatform.iOS, launcher),
  ]) {
    test('untrusted QR URLs never reach ${platform.name}', () async {
      debugDefaultTargetPlatformOverride = platform;
      var calls = 0;
      messenger.setMockMethodCallHandler(target, (_) async {
        calls++;
        return true;
      });
      for (final uri in [
        qr.replace(scheme: 'http'),
        qr.replace(host: 'passport.bilibili.com.example.org'),
        qr.replace(port: 8443),
        qr.replace(userInfo: 'example.org'),
        Uri.parse('bilibili://browser'),
      ]) {
        expect(await openBilibiliLogin(uri), isFalse);
      }
      expect(calls, 0);
    });

    test(
      '${platform.name} launch failures leave manual scanning available',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        expect(await openBilibiliLogin(qr), isFalse);
        messenger.setMockMethodCallHandler(target, (_) async => false);
        expect(await openBilibiliLogin(qr), isFalse);
        messenger.setMockMethodCallHandler(
          target,
          (_) async => throw PlatformException(code: 'unavailable'),
        );
        expect(await openBilibiliLogin(qr), isFalse);
      },
    );
  }
}
