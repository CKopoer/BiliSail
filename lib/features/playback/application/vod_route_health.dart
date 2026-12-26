import 'dart:math' as math;

import '../../../domain/media_cdn.dart';
import '../domain/playback_repository.dart';

typedef VodRoute = ({Uri? video, Uri? audio});
typedef _Hosts = (String?, String?);

extension on VodRoute {
  (String?, String?) get hosts => (video?.host, audio?.host);
}

/// Signatures expire in Unix seconds, independently of the playback position.
/// Check only the tracks used by this route, and only when recovering.
bool vodRouteNeedsRefresh(VodRoute route, DateTime now) {
  final threshold = now.millisecondsSinceEpoch ~/ 1000 + 60;
  for (final uri in [route.video, route.audio]) {
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      continue;
    }
    final deadline = mediaCdnDeadline(uri);
    if (deadline != null && deadline > 0 && deadline <= threshold) return true;
  }
  return false;
}

/// A TF host can reject a valid object. Re-fetching the same playurl would
/// regenerate that route and spend the only retry without trying its backup.
bool hasDirectedBackup(PlaybackMedia media, VodRoute? route) {
  bool canSwitch(PlaybackTrack? track, Uri? uri) =>
      track != null &&
      uri != null &&
      track.urls.length > 1 &&
      track.isCompatible(uri);
  return canSwitch(media.video, route?.video) ||
      canSwitch(media.audio, route?.audio);
}

bool usesOrdinaryFallback(PlaybackMedia media, VodRoute route) =>
    media.video.fellBackToOrdinary(route.video) ||
    media.audio?.fellBackToOrdinary(route.audio) == true;

/// Keep signed track pairs intact. On recovery, try a different host pair
/// before another signature on the same hosts, preserving order within each.
List<VodRoute> vodRoutes(
  PlaybackMedia media, {
  required bool audioOnly,
  VodRoute? failedRoute,
}) {
  final video = audioOnly ? const <Uri>[] : media.video.urls;
  final audio = media.kind == PlaybackMediaKind.dash
      ? media.audio?.urls ?? const <Uri>[]
      : const <Uri>[];
  Uri? at(List<Uri> urls, int index) =>
      urls.elementAtOrNull(index) ?? urls.firstOrNull;
  final routes = <VodRoute>{};
  void pair(List<Uri> videos, List<Uri> audios) {
    for (var i = 0; i < math.max(videos.length, audios.length); i++) {
      routes.add((
        video: at(videos, i) ?? video.firstOrNull,
        audio: at(audios, i) ?? audio.firstOrNull,
      ));
    }
  }

  // One track can have more compatible backups than the other. Pair those
  // first without accidentally advancing its partner to an ordinary URL.
  final v = video.takeWhile(media.video.isCompatible).length;
  final a = audio
      .takeWhile((uri) => media.audio?.isCompatible(uri) == true)
      .length;
  if (v == 0 && a == 0) {
    pair(video, audio);
  } else {
    pair(video.sublist(0, v), audio.sublist(0, a));
    pair(video.sublist(v), audio.sublist(a));
  }
  if (failedRoute == null) return routes.toList();
  final hosts = failedRoute.hosts;
  return [
    ...routes.where((route) => route.hosts != hosts),
    ...routes.where((route) => route.hosts == hosts),
  ];
}

VodRoute? selectVodRoute(
  List<VodRoute> candidates, {
  required VodRouteHealth? health,
  required String scope,
  required int epoch,
  required int? network,
  required PlaybackMedia media,
  VodRoute? exclude,
}) {
  // Host health can break ties within a tier, but must not silently bypass
  // working directed routes after an unrelated failure on the same host.
  final preferred = candidates
      .where((route) => route != exclude && !usesOrdinaryFallback(media, route))
      .toList();
  final pool = preferred.isEmpty ? candidates : preferred;
  return health?.select(
        pool,
        scope: scope,
        epoch: epoch,
        network: network,
        exclude: exclude,
      ) ??
      pool.where((route) => route != exclude).firstOrNull;
}

/// mpv observes the combined EDL reader. Penalize only the exact host pair
/// after a different pair delivers sustained playback on a network recovery.
final class VodRouteHealth {
  VodRouteHealth({required this.readNetwork, Duration Function()? now}) {
    final clock = Stopwatch()..start();
    _now = now ?? () => clock.elapsed;
  }
  final Future<int?> Function() readNetwork;
  late final Duration Function() _now;
  final _failed = <(String, int, int, _Hosts), Duration>{};

  bool get hasObservations {
    final time = _now();
    _failed.removeWhere((_, expiry) => time >= expiry);
    return _failed.isNotEmpty;
  }

  VodRoute? select(
    List<VodRoute> candidates, {
    required String scope,
    required int epoch,
    required int? network,
    VodRoute? exclude,
  }) {
    final available = candidates.where((route) => route != exclude);
    if (network != null && hasObservations) {
      for (final route in available) {
        if (!_failed.containsKey((scope, epoch, network, route.hosts))) {
          return route;
        }
      }
    }
    return available.firstOrNull;
  }

  void recovered(
    String scope,
    int epoch,
    int network,
    VodRoute from,
    VodRoute to,
  ) {
    if (from.hosts == to.hosts) return;
    _failed.remove((scope, epoch, network, to.hosts));
    final key = (scope, epoch, network, from.hosts);
    _failed.remove(key);
    if (_failed.length >= 32) _failed.remove(_failed.keys.first);
    _failed[key] = _now() + const Duration(seconds: 60);
  }
}
