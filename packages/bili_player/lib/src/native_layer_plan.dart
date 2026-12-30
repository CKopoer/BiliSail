import 'player_contract.dart';

/// The color-managed route stays available even when the decoder cannot
/// supply a buffer the system compositor can display directly.
typedef NativeLayerCandidate = ({String transfer, bool layered, bool direct});

Iterable<NativeLayerCandidate> nativeLayerCandidates({
  required NativeVideoOutputMode mode,
  required bool apple,
  required bool hdr,
  required bool dolby,
  required String display,
  required String source,
  required String primaries,
  required String matrix,
  required bool allowDirect,
}) sync* {
  if (!const {'srgb', 'pq', 'hlg'}.contains(display)) return;
  if (!hdr && (display != 'srgb' || dolby)) return;
  final layered = mode != NativeVideoOutputMode.compatible;
  if (layered) {
    final hdrMatch =
        apple &&
        hdr &&
        matrix == 'bt.2020-ncl' &&
        primaries == 'bt.2020' &&
        (source == 'pq' || source == 'hlg') &&
        (display == source || display == 'pq');
    final sdrMatch =
        !hdr &&
        matrix == 'bt.709' &&
        primaries == 'bt.709' &&
        const {'bt.1886', 'bt.709', 'srgb'}.contains(source);
    if (mode == NativeVideoOutputMode.layered &&
        allowDirect &&
        !dolby &&
        (sdrMatch || hdrMatch)) {
      yield (transfer: hdr ? source : display, layered: true, direct: true);
    }
    yield (transfer: display, layered: true, direct: false);
  }
  // Apple can fall back from an underlay to the original platform view.
  // On desktop the existing HDR surface is already a native underlay.
  if (hdr && (!layered || apple)) {
    yield (transfer: display, layered: false, direct: false);
  }
}
