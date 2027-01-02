import 'dart:math' as math;

import 'package:bili_player/bili_player.dart';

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
  for (final uri in [route.video, route.audio]) {
    if (uri != null && mediaAddressNeedsRefresh(uri, now)) return true;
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

/// Keep the original signed track URLs, without a Cartesian product.
List<VodRoute> vodRoutes(PlaybackMedia media, {required bool audioOnly}) {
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
  return routes.toList();
}

VodRoute? selectVodRoute(
  List<VodRoute> candidates, {
  required VodRouteHealth? health,
  required String scope,
  required int epoch,
  required int? network,
  required PlaybackMedia media,
  VodRoute? exclude,
  StarvedTrack? starvedTrack,
}) {
  // Only replace the depleted track when two native samples agree. If it
  // has no backup, reopen the same pair instead of blaming its healthy peer.
  if (exclude != null &&
      starvedTrack != null &&
      exclude.video != null &&
      exclude.audio != null) {
    final alternate = {
      for (final route in candidates)
        if (starvedTrack == StarvedTrack.audio)
          (video: exclude.video, audio: route.audio)
        else
          (video: route.video, audio: exclude.audio),
    }..remove(exclude);
    if (alternate.isEmpty) return exclude;
    candidates = alternate.toList();
  }
  // Host health can break ties within a tier, but must not silently bypass
  // working directed routes after an unrelated failure on the same host.
  final preferred = candidates
      .where((route) => route != exclude && !usesOrdinaryFallback(media, route))
      .toList();
  var pool = preferred.isEmpty ? candidates : preferred;
  if (exclude != null) {
    final hosts = exclude.hosts;
    pool = [
      ...pool.where((route) => route.hosts != hosts),
      ...pool.where((route) => route.hosts == hosts),
    ];
  }
  return health?.select(
        pool,
        scope: scope,
        epoch: epoch,
        network: network,
        exclude: exclude,
      ) ??
      pool.where((route) => route != exclude).firstOrNull;
}

/// Only positive evidence from normal playback. Measure delivered media time,
/// not link speed: mpv can legitimately sit idle at the byte or time ceiling.
final class VodRouteObservation {
  PlaybackSnapshot? _start, _previous;
  int _interruptions = 0;

  /// Null while collecting, zero for insufficient evidence and positive for
  /// a sustained refill. Never penalize a route on buffer snapshots alone.
  int? observe(PlaybackSnapshot value) {
    final previous = _previous;
    if (!value.desiredPlaying ||
        value.isSeeking ||
        value.isBuffering ||
        value.phase != PlaybackPhase.playing) {
      _start = _previous = null;
      if (previous != null &&
          value.desiredPlaying &&
          value.isBuffering &&
          !value.isSeeking) {
        _interruptions++;
      }
      return _interruptions >= 2 ? 0 : null;
    }
    _previous = value;
    if (previous == null ||
        previous.rate != value.rate ||
        previous.generation != value.generation ||
        previous.position > value.position ||
        value.position - previous.position >
            const Duration(seconds: 2) * value.rate) {
      _start = value;
      return null;
    }
    final start = _start ??= value;
    final consumed = value.position - start.position;
    if (consumed < const Duration(seconds: 12) * value.rate) return null;
    if (start.buffered <= start.position ||
        value.buffered - value.position <
            const Duration(seconds: 4) * value.rate ||
        value.buffered - start.buffered < consumed * .9) {
      return 0;
    }
    return _interruptions == 0 ? 2 : 1;
  }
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
  final _records =
      <(String, int, int, _Hosts), ({Duration expiry, int score})>{};

  bool get hasObservations {
    final time = _now();
    _records.removeWhere((_, entry) => time >= entry.expiry);
    return _records.isNotEmpty;
  }

  VodRoute? select(
    List<VodRoute> candidates, {
    required String scope,
    required int epoch,
    required int? network,
    VodRoute? exclude,
  }) {
    final available = candidates.where((route) => route != exclude);
    if (network == null || !hasObservations) return available.firstOrNull;
    VodRoute? best;
    var bestScore = -2;
    for (final route in available) {
      final score = _records[(scope, epoch, network, route.hosts)]?.score ?? 0;
      // On recovery keep the different-host preference among healthy pairs.
      final priority = exclude == null || score < 0
          ? score
          : route.hosts == exclude.hosts
          ? 0
          : score + 1;
      if (priority > bestScore) {
        bestScore = priority;
        best = route;
      }
    }
    return best;
  }

  void _record(
    String scope,
    int epoch,
    int network,
    VodRoute route,
    int score,
  ) {
    final key = (scope, epoch, network, route.hosts);
    _records.remove(key);
    if (_records.length >= 32) _records.remove(_records.keys.first);
    _records[key] = (
      expiry: _now() + const Duration(seconds: 60),
      score: score,
    );
  }

  Future<void> recordStable(
    String scope,
    int epoch,
    VodRoute route,
    int score,
    bool Function() current,
  ) async {
    final network = await readNetwork();
    if (network != null && current()) {
      _record(scope, epoch, network, route, score);
    }
  }

  void recovered(
    String scope,
    int epoch,
    int network,
    VodRoute from,
    VodRoute to,
  ) {
    if (from.hosts == to.hosts) return;
    final destination = (scope, epoch, network, to.hosts);
    if (_records[destination]?.score == -1) _records.remove(destination);
    _record(scope, epoch, network, from, -1);
  }
}
