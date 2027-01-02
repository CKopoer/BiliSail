import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Open the current Passport QR in the Bilibili app. A successful
/// launch says nothing about whether the user confirmed the login.
Future<bool> openBilibiliLogin(Uri qr) async {
  if (qr.scheme != 'https' ||
      qr.host != 'passport.bilibili.com' ||
      qr.port != 443 ||
      qr.userInfo.isNotEmpty) {
    return false;
  }
  final link = 'bilibili://browser?url=${Uri.encodeComponent(qr.toString())}';
  try {
    final Future<bool?> launched;
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        const channel = MethodChannel('bilisail/bilibili_login');
        launched = channel.invokeMethod<bool>('open', link);
      case TargetPlatform.iOS:
        // externalNonBrowserApplication requires a universal link on iOS.
        launched = launchUrl(
          Uri.parse(link),
          mode: LaunchMode.externalApplication,
        );
      default:
        return false;
    }
    return await launched.timeout(const Duration(seconds: 3)) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  } on TimeoutException {
    return false;
  }
}
