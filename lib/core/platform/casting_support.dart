import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../domain/request_cancellation.dart';

// iOS needs a provisioned multicast entitlement before SSDP can be offered.
bool get supportsDlnaCasting =>
    !kIsWeb && defaultTargetPlatform != TargetPlatform.iOS;

const _multicast = MethodChannel('bilisail/cast_multicast');

Future<void> enableAndroidCastMulticast(RequestCancellation search) async {
  if (search.isCancelled) return;
  try {
    if (await _multicast.invokeMethod<bool>('acquire') == true) {
      search.onCancel(() => unawaited(_releaseMulticast()));
    }
  } on MissingPluginException {
    // Active discovery can still receive unicast replies.
  } on PlatformException {
    // Wi-Fi multicast reception is optional.
  }
}

Future<void> _releaseMulticast() async {
  try {
    await _multicast.invokeMethod<void>('release');
  } on MissingPluginException {
    // The engine already released its multicast lock.
  } on PlatformException {
    // The platform may already have torn down Wi-Fi.
  }
}
