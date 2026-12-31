import '../models.dart';

/// Both playurl and player/v2 may describe the last *other* part watched.
/// Only a dedicated history read should fail on malformed optional metadata.
Duration? playerProgress(
  Map<String, Object?> data,
  String cid, {
  String? requiredBy,
}) {
  final time = data['last_play_time'];
  final lastCid = data['last_play_cid'];
  if (time == null && lastCid == null) return null;
  final id = switch (lastCid) {
    int value when value >= 0 => '$value',
    String value when RegExp(r'^[0-9]+$').hasMatch(value) => value,
    _ => null,
  };
  final position = playbackMilliseconds(time);
  if (position == null || id == null) {
    if (requiredBy != null) {
      throw ApiFailure(ApiFailureCategory.protocol, requiredBy);
    }
    return null;
  }
  return id == cid && id != '0' ? position : null;
}

Duration? playbackMilliseconds(Object? time) {
  if (time is! int || time < -1 || time > Duration.millisecondsPerDay * 7) {
    return null;
  }
  return time <= 0 ? Duration.zero : Duration(milliseconds: time);
}
