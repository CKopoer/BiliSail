import 'dart:convert';

import '../app_profile.dart';
import 'proto.dart';

/// Snapshot of the active App login. Never persisted by the RPC client.
final class ApiGrpcIdentity {
  const ApiGrpcIdentity({
    required this.mid,
    required this.accessToken,
    required this.buvid,
    required this.expiresAt,
    this.profile = ApiAppProfile.phone,
  });
  final ApiAppProfile profile;
  final String mid, accessToken, buvid;
  final DateTime expiresAt;

  bool usableAt(DateTime time) =>
      expiresAt.isAfter(time) &&
      RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(mid) &&
      RegExp(r'^[A-Za-z0-9_-]{16,128}$').hasMatch(buvid) &&
      RegExp(r'^[!-~]{1,4096}$').hasMatch(accessToken);
}

Map<String, String> grpcHeaders(
  ApiGrpcIdentity identity,
  AppDeviceInfo device, {
  required String traceId,
  required String sessionId,
  required Duration remaining,
}) {
  final profile = identity.profile;
  final build = int.parse(profile.build);
  final language = ProtoWriter()
    ..string(1, 'zh')
    ..string(2, 'Hans')
    ..string(3, 'CN');
  String binary(ProtoWriter message) => base64Encode(message.takeBytes());
  final network = switch (device.network) {
    'wifi' => 1,
    'mobile' => 2,
    'ethernet' => 5,
    _ => 0,
  };
  return {
    'grpc-timeout': '${remaining.inMilliseconds.clamp(1, 99999999)}m',
    'te': 'trailers',
    'content-type': 'application/grpc',
    'grpc-accept-encoding': 'identity,gzip',
    'user-agent': profile
        .userAgentFor(device)
        .replaceAll(RegExp(r'[^ -~]'), '_'),
    'authorization': 'identify_v1 ${identity.accessToken}',
    'buvid': identity.buvid,
    'bili-http-engine': 'cronet',
    'x-bili-aurora-zone': '',
    'x-bili-exps-bin': '',
    'x-bili-restriction-bin': '',
    ...appAccountHeaders(identity.mid),
    'x-bili-trace-id': traceId,
    'x-bili-metadata-bin': binary(
      ProtoWriter()
        ..string(1, identity.accessToken)
        ..string(2, profile.mobiApp)
        ..string(3, 'android')
        ..integer(4, build)
        ..string(5, 'master')
        ..string(6, identity.buvid)
        ..string(7, 'android'),
    ),
    'x-bili-device-bin': binary(
      ProtoWriter()
        ..integer(1, profile.appId)
        ..integer(2, build)
        ..string(3, identity.buvid)
        ..string(4, profile.mobiApp)
        ..string(5, 'android')
        ..string(7, 'master')
        ..string(9, profile.deviceName(device))
        ..string(10, device.osVersion)
        ..string(13, profile.version),
    ),
    'x-bili-network-bin': binary(ProtoWriter()..integer(1, network)),
    'x-bili-locale-bin': binary(
      ProtoWriter()
        ..message(1, language)
        ..message(2, language)
        ..string(4, 'Asia/Shanghai'),
    ),
    'x-bili-fawkes-req-bin': binary(
      ProtoWriter()
        ..string(1, profile.mobiApp)
        ..string(2, 'prod')
        ..string(3, sessionId),
    ),
  };
}
