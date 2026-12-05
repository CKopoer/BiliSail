import 'dart:math' as math;

import '../domain/playback_repository.dart';

typedef VodRoute = ({Uri? video, Uri? audio});
typedef _Hosts = (String?, String?);

extension on VodRoute {
  (String?, String?) get hosts => (video?.host, audio?.host);
}

/// Keep the resolver's order and original signed addresses on each track.
List<VodRoute> vodRoutes(PlaybackMedia media, {required bool audioOnly}) {
  final video = audioOnly ? const <Uri>[] : media.video.urls;
  final audio = media.kind == PlaybackMediaKind.dash
      ? media.audio?.urls ?? const <Uri>[]
      : const <Uri>[];
  Uri? at(List<Uri> urls, int index) =>
      urls.elementAtOrNull(index) ?? urls.firstOrNull;
  return {
    for (var i = 0; i < math.max(video.length, audio.length); i++)
      (video: at(video, i), audio: at(audio, i)),
  }.toList();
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
