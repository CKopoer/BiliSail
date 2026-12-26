import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Public OS/device facts, with a fixed HD reference on non-Android hosts.
final class AppDeviceInfo {
  const AppDeviceInfo({
    this.model = 'android_hd',
    this.osVersion = '15',
    this.network = 'wifi',
  });
  final String model, osVersion, network;
}

/// Protocol identity of one Android login or guest request. Independent of
/// both the host device and the UI layout.
enum ApiAppProfile {
  phone(
    mobiApp: 'android',
    version: '9.21.0',
    build: '9210300',
    appKeyHeader: 'android64',
    appId: 1,
    deviceClass: 'phone',
    appKey: '1d8b6e7d45233436',
    signingSalt: '560c52ccd288fed045859ed18bffd973',
  ),
  hd(
    mobiApp: 'android_hd',
    version: '2.0.1',
    build: '2001100',
    appKeyHeader: 'android_hd',
    appId: 5,
    deviceClass: 'pad',
    appKey: 'dfca71928277209b',
    signingSalt: 'b5475a8825547a4fc26c7d518eaaa02e',
  );

  const ApiAppProfile({
    required this.mobiApp,
    required this.version,
    required this.build,
    required this.appKeyHeader,
    required this.appId,
    required this.deviceClass,
    required String appKey,
    required String signingSalt,
  }) : _appKey = appKey,
       _signingSalt = signingSalt;

  final String mobiApp, version, build, appKeyHeader, deviceClass;
  final String _appKey, _signingSalt;
  final int appId;
  int get platformId => 3;
  String get statistics =>
      '{"appId":$appId,"platform":$platformId,"version":"$version","abtest":""}';

  String deviceName(AppDeviceInfo device) =>
      _deviceToken(device.model == hd.mobiApp ? '' : device.model, mobiApp);

  String userAgentFor(AppDeviceInfo device) =>
      'Mozilla/5.0 BiliDroid/$version (bbcallen@gmail.com) os/android '
      'model/${deviceName(device)} mobi_app/$mobiApp '
      'build/$build channel/master innerVer/$build '
      'osVer/${_deviceToken(device.osVersion, '0')} '
      'network/${_networkCode(device.network)}';

  Map<String, String> sign(Map<String, String> parameters, DateTime now) =>
      _signAppRequest(parameters, now, _appKey, _signingSalt);

  // Phone Passport issues tokens for the feed key through a separate QR login key.
  static const _qrAppKey = '783bbb7264451d82';
  static const _qrSigningSalt = '2653583c8873dea268ab9386918b1d65';
  Map<String, String> signQr(Map<String, String> parameters, DateTime now) =>
      this == phone
      ? _signAppRequest(parameters, now, _qrAppKey, _qrSigningSalt)
      : sign(parameters, now);

  // Unavailable SDK fingerprints are omitted.
  static const _recommendationHeaders = {
    'x-bili-aurora-eid': '',
    'x-bili-aurora-zone': 'sh001',
    'referer': 'https://www.bilibili.com',
  };

  static Map<String, String> recommendationHeaders(
    String? accountMid, {
    required String sessionId,
    required String traceId,
  }) => {
    ..._recommendationHeaders,
    'session_id': sessionId,
    'x-bili-trace-id': traceId,
    if (accountMid != null) ...appAccountHeaders(accountMid),
  };
}

Map<String, String> appAccountHeaders(String accountMid) {
  const mask = 'ad1va46a7lza';
  final bytes = [
    for (var index = 0; index < accountMid.length; index++)
      accountMid.codeUnitAt(index) ^ mask.codeUnitAt(index % mask.length),
  ];
  return {
    'x-bili-mid': accountMid,
    'x-bili-aurora-eid': base64Encode(bytes).replaceAll('=', ''),
  };
}

String _deviceToken(String value, String fallback) =>
    value.isNotEmpty &&
        value.length <= 100 &&
        !RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)
    ? value
    : fallback;

String _networkCode(String network) => switch (network) {
  'mobile' => '1',
  'wifi' => '2',
  _ => '0',
};

Map<String, String> _signAppRequest(
  Map<String, String> parameters,
  DateTime now,
  String appKey,
  String signingSalt,
) {
  final values = {...parameters}..remove('sign');
  values['appkey'] = appKey;
  values['ts'] = '${now.millisecondsSinceEpoch ~/ 1000}';
  final keys = values.keys.toList()..sort();
  // Empty values still include '=', notably the feed's splash_id.
  final query = keys
      .map(
        (key) =>
            '${Uri.encodeComponent(key)}=${Uri.encodeComponent(values[key]!)}',
      )
      .join('&');
  return {
    ...values,
    'sign': md5.convert(utf8.encode('$query$signingSalt')).toString(),
  };
}
