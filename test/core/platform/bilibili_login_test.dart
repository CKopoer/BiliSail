import 'package:bilisail/core/platform/bilibili_login.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('bilisail/bilibili_login');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final qr = Uri.parse(
    'https://passport.bilibili.com/x/passport-tv-login/h5/qrcode/auth'
    '?auth_code=fixture%2Bcode&source=phone%26pad',
  );
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('wraps the complete QR URL once for the official app', () async {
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
  });

  test('untrusted QR URLs never reach Android', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => fail('unexpected launch'),
    );
    for (final uri in [
      qr.replace(scheme: 'http'),
      qr.replace(host: 'passport.bilibili.com.example.org'),
      qr.replace(port: 8443),
      qr.replace(userInfo: 'example.org'),
      Uri.parse('bilibili://browser'),
    ]) {
      expect(await openBilibiliLogin(uri), isFalse);
    }
  });

  test(
    'missing handler, unavailable app and platform errors are recoverable',
    () async {
      expect(await openBilibiliLogin(qr), isFalse);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      expect(await openBilibiliLogin(qr), isFalse);
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'unavailable'),
      );
      expect(await openBilibiliLogin(qr), isFalse);
    },
  );
}
