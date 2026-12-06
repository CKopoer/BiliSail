import 'dart:async';

import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/features/playback/application/casting_controller.dart';
import 'package:bilisail/features/playback/domain/casting.dart';
import 'package:flutter/foundation.dart';

CastDevice castDevice(String id, {bool bilibili = false}) => CastDevice(
  id: id,
  name: '客厅电视 $id',
  controlUri: Uri.parse('http://192.168.1.2/control'),
  serviceType: 'urn:schemas-upnp-org:service:AVTransport:1',
  bilibiliService: bilibili
      ? CastService(
          controlUri: Uri.parse('http://192.168.1.2/nirvana'),
          type: 'urn:app-bilibili-com:service:NirvanaControl:3',
        )
      : null,
);

class FakeCastMedia implements CastMediaRepository {
  Completer<Uri>? pending;
  RequestCancellation? token;
  int calls = 0;
  int? quality;
  List<CastQuality> qualities = const [];
  Duration? duration;
  final receiversResolve = <bool>[];
  final receiversWithDanmaku = <bool>[];
  final requests = <CastMediaRequest>[];
  @override
  Future<CastMedia> resolve(
    CastMediaRequest request, {
    bool receiverResolves = false,
    bool includeReceiverDanmaku = false,
    required RequestCancellation cancellation,
  }) async {
    calls++;
    receiversResolve.add(receiverResolves);
    receiversWithDanmaku.add(includeReceiverDanmaku);
    requests.add(request);
    token = cancellation;
    final uri =
        await (pending?.future ??
            Future.value(
              Uri.parse('https://cdn.example/video.mp4?sign=fixture'),
            ));
    return CastMedia(
      request: request,
      uri: uri,
      aid: request.aid,
      receiverResolves: receiverResolves,
      receiverDanmaku: includeReceiverDanmaku,
      quality: quality,
      qualities: qualities,
      duration: duration,
    );
  }
}

class FakeCastDevices implements CastDeviceRepository {
  List<CastDevice> found = [castDevice('a'), castDevice('b')];
  final calls = <String>[];
  Completer<void>? pendingCommand;
  CastCommand? failCommand;
  bool disposed = false;
  RequestCancellation? searchToken;
  final media = <CastMedia>[];
  bool failDanmaku = false;
  CastRemoteStatus status = const CastRemoteStatus(
    transport: CastTransportState.unknown,
  );
  Completer<CastRemoteStatus>? pendingStatus;
  RequestCancellation? statusToken;
  int statusReads = 0;
  bool failStatus = false;
  bool failSeek = false;
  bool failQuality = false;
  @override
  Stream<CastDevice> discover({required RequestCancellation cancellation}) {
    searchToken = cancellation;
    return Stream.fromIterable(found);
  }

  @override
  Future<void> setMedia(
    CastDevice device,
    CastMedia media,
    String title, {
    required RequestCancellation cancellation,
  }) async {
    calls.add('set:${device.id}');
    this.media.add(media);
  }

  @override
  Future<void> command(
    CastDevice device,
    CastCommand command, {
    required RequestCancellation cancellation,
  }) async {
    calls.add('${command.name}:${device.id}');
    if (failCommand == command) {
      throw const AppFailure(AppFailureKind.playback, '设备操作失败');
    }
    await pendingCommand?.future;
  }

  @override
  Future<void> setDanmaku(
    CastDevice device,
    bool enabled, {
    required RequestCancellation cancellation,
  }) async {
    calls.add('danmaku:${device.id}:$enabled');
    if (failDanmaku) throw const AppFailure(AppFailureKind.playback, '不支持弹幕设置');
  }

  @override
  Future<CastRemoteStatus> readStatus(
    CastDevice device, {
    bool receiverResolves = false,
    bool includeReceiverDanmaku = false,
    required RequestCancellation cancellation,
  }) async {
    statusReads++;
    statusToken = cancellation;
    if (failStatus) throw const AppFailure(AppFailureKind.playback, '无法获取状态');
    final pending = pendingStatus;
    return pending == null ? status : pending.future;
  }

  @override
  Future<void> seek(
    CastDevice device,
    Duration position, {
    required RequestCancellation cancellation,
  }) async {
    calls.add('seek:${device.id}:${position.inMilliseconds}');
    if (failSeek) throw const AppFailure(AppFailureKind.playback, '不支持跳转');
  }

  @override
  Future<void> setQuality(
    CastDevice device,
    int quality, {
    required RequestCancellation cancellation,
  }) async {
    calls.add('quality:${device.id}:$quality');
    if (failQuality) throw const AppFailure(AppFailureKind.playback, '不支持切换画质');
  }

  @override
  void dispose() => disposed = true;
}

class CastingHarness {
  CastingHarness({
    this.request = const CastMediaRequest(aid: '1', cid: '2', quality: 80),
  });
  final CastMediaRequest request;
  final media = FakeCastMedia();
  final devices = FakeCastDevices();
  final source = ValueNotifier(0);
  RequestCancellation? lifetime;
  bool current = true, untracked = false;
  int localPauses = 0;
  late final controller = CastingController(
    request: request,
    title: '投屏测试',
    mediaRepository: media,
    deviceRepository: devices,
    pauseLocal: () async {
      localPauses++;
    },
    isCurrent: () => current,
    source: source,
    trackLifetime: (token) {
      lifetime = token;
      return () {
        untracked = true;
      };
    },
  );
  void dispose() {
    controller.dispose();
    source.dispose();
  }
}
