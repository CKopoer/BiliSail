import 'dart:async';

import 'package:flutter/services.dart';

/// Launch the current Passport QR in the official Android app. A successful
/// launch says nothing about whether the user confirmed the login.
Future<bool> openBilibiliLogin(Uri qr) async {
  if (qr.scheme != 'https' ||
      qr.host != 'passport.bilibili.com' ||
      qr.port != 443 ||
      qr.userInfo.isNotEmpty) {
    return false;
  }
  const channel = MethodChannel('bilisail/bilibili_login');
  final link = 'bilibili://browser?url=${Uri.encodeComponent(qr.toString())}';
  try {
    return await channel
            .invokeMethod<bool>('open', link)
            .timeout(const Duration(seconds: 3)) ==
        true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  } on TimeoutException {
    return false;
  }
}
