import '../../../domain/request_cancellation.dart';

final class CastMediaRequest {
  const CastMediaRequest({
    required this.cid,
    required this.quality,
    this.aid,
    this.bvid,
    this.episodeId,
    this.seasonId,
    this.position = Duration.zero,
    this.speed = 1,
    this.danmakuEnabled = true,
  }) : roomId = null;

  const CastMediaRequest.live({
    required this.roomId,
    required this.quality,
    this.danmakuEnabled = true,
  }) : aid = null,
       bvid = null,
       cid = null,
       episodeId = null,
       seasonId = null,
       position = Duration.zero,
       speed = 1;

  final String? cid, roomId;
  final int quality;
  final String? aid, bvid, episodeId, seasonId;
  final Duration position;
  final double speed;
  final bool danmakuEnabled;
  bool get isLive => roomId != null;

  CastMediaRequest copyWith({
    int? quality,
    Duration? position,
    bool? danmakuEnabled,
  }) {
    if (roomId case final roomId?) {
      return CastMediaRequest.live(
        roomId: roomId,
        quality: quality ?? this.quality,
        danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
      );
    }
    return CastMediaRequest(
      cid: cid,
      quality: quality ?? this.quality,
      aid: aid,
      bvid: bvid,
      episodeId: episodeId,
      seasonId: seasonId,
      position: position ?? this.position,
      speed: speed,
      danmakuEnabled: danmakuEnabled ?? this.danmakuEnabled,
    );
  }
}

final class CastQuality {
  const CastQuality({required this.quality, required this.label});

  final int quality;
  final String label;
}

/// Short-lived handoff data. Media URLs and identities remain in memory.
final class CastMedia {
  const CastMedia({
    required this.request,
    this.uri,
    this.aid,
    this.roomId,
    this.receiverDanmaku = false,
    this.quality,
    this.qualities = const [],
    this.duration,
  });
  final CastMediaRequest request;
  final Uri? uri;
  final String? aid, roomId;
  final int? quality;
  final List<CastQuality> qualities;
  final Duration? duration;

  /// A direct stream with Bilibili metadata for TV-side danmaku and status.
  final bool receiverDanmaku;
}

abstract interface class CastMediaRepository {
  Future<CastMedia> resolve(
    CastMediaRequest request, {
    bool includeReceiverDanmaku = false,
    required RequestCancellation cancellation,
  });
}

final class CastService {
  const CastService({required this.controlUri, required this.type});
  final Uri controlUri;
  final String type;
}

final class CastDevice {
  const CastDevice({
    required this.id,
    required this.name,
    required this.controlUri,
    required this.serviceType,
    this.bilibiliService,
    this.nvaEndpoint,
  });
  final String id, name, serviceType;
  final Uri controlUri;
  final CastService? bilibiliService;
  final Uri? nvaEndpoint;
}

enum CastCommand { play, pause, stop }

enum CastTransportState {
  unknown,
  noMedia,
  stopped,
  transitioning,
  playing,
  paused,
  completed,
}

final class CastRemoteStatus {
  const CastRemoteStatus({
    required this.transport,
    this.position,
    this.duration,
    this.currentUri,
    this.matchesMedia,
    this.fromPreviousMedia = false,
    this.canSeek = false,
    this.nvaSeekOnly = false,
    this.explicitlyStopped = false,
    this.avTransportSlotCleared = false,
    this.danmakuEnabled,
    this.aid,
    this.cid,
    this.episodeId,
    this.seasonId,
  });

  final CastTransportState transport;
  final Duration? position, duration;
  final Uri? currentUri;

  /// Whether the reported URI or content identity agrees with this handoff.
  final bool? matchesMedia;

  /// A delayed status from the item just replaced on the same receiver.
  final bool fromPreviousMedia;
  final bool canSeek;

  /// AVTransport explicitly omits Seek while Nirvana supports it.
  final bool nvaSeekOnly;
  final bool explicitlyStopped;

  /// The TV's AVTransport reported an empty slot and a cleared timeline.
  final bool avTransportSlotCleared;
  final bool? danmakuEnabled;
  final String? aid, cid, episodeId, seasonId;
}

abstract interface class CastDeviceRepository {
  Stream<CastDevice> discover({
    String? address,
    required RequestCancellation cancellation,
  });
  Future<void> setMedia(
    CastDevice device,
    CastMedia media,
    String title, {
    required RequestCancellation cancellation,
  });
  Future<void> command(
    CastDevice device,
    CastCommand command, {
    CastMedia? media,
    required RequestCancellation cancellation,
  });
  Future<CastRemoteStatus> readStatus(
    CastDevice device, {
    CastMedia? media,
    CastMedia? previousMedia,
    required RequestCancellation cancellation,
  });
  Future<void> seek(
    CastDevice device,
    Duration position, {
    CastMedia? media,
    bool nvaOnly = false,
    required RequestCancellation cancellation,
  });
  Future<void> setDanmaku(
    CastDevice device,
    bool enabled, {
    required RequestCancellation cancellation,
  });
  void dispose();
}
