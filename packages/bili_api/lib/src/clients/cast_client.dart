import '../api_client.dart';
import '../models.dart';

final class ApiCastPlayInfo {
  const ApiCastPlayInfo({
    required this.uri,
    required this.quality,
    required this.qualities,
    required this.duration,
  });

  final Uri uri;
  final int? quality;
  final Map<int, String> qualities;
  final Duration? duration;
}

/// TV projection returns a combined stream; DASH video alone has no sound.
final class CastClient {
  const CastClient(this.api);
  final BiliApiClient api;

  Future<Uri> playUrl({
    required String objectId,
    required String cid,
    required bool episode,
    required int quality,
    String? accessToken,
    ApiRequestContext? context,
  }) async => (await playInfo(
    objectId: objectId,
    cid: cid,
    episode: episode,
    quality: quality,
    accessToken: accessToken,
    context: context,
  )).uri;

  Future<ApiCastPlayInfo> playInfo({
    required String objectId,
    required String cid,
    required bool episode,
    required int quality,
    String? accessToken,
    ApiRequestContext? context,
  }) async {
    if (![
          objectId,
          cid,
        ].every((id) => RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id)) ||
        quality <= 0) {
      throw ArgumentError('Invalid casting identity or quality');
    }
    final data = await api.requestCastJson({
      'actionKey': 'appkey',
      'cid': cid,
      'object_id': objectId,
      'playurl_type': episode ? '2' : '1',
      'qn': '$quality',
      'fourk': '1',
      'is_proj': '1',
      'mobi_app': 'android',
      'platform': 'android',
      'protocol': '0',
      if (accessToken != null && accessToken.isNotEmpty) ...{
        'access_key': accessToken,
        'mobile_access_key': accessToken,
      },
    }, context: context);
    if (data['is_preview'] == 1 || data['is_preview'] == true) {
      throw const ApiFailure(ApiFailureCategory.permission, 'cast_playurl');
    }
    final durl = data['durl'];
    // Multiple progressive segments cannot be handed off as one complete video.
    if (durl is! List || durl.length != 1) {
      throw const ApiFailure(ApiFailureCategory.unavailable, 'cast_playurl');
    }
    final item = durl.single;
    if (item is! Map<String, Object?>) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'cast_playurl');
    }
    final value = item['url'];
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const ApiFailure(ApiFailureCategory.protocol, 'cast_playurl');
    }
    final actualQuality = _quality(data['quality']);
    final duration = _duration(data['timelength']) ?? _duration(item['length']);
    return ApiCastPlayInfo(
      uri: uri,
      quality: actualQuality,
      qualities: _qualities(data, actualQuality),
      duration: duration,
    );
  }
}

Map<int, String> _qualities(Map<String, Object?> data, int? actualQuality) {
  final accepted = <int, String>{};
  final descriptions = data['accept_description'];
  final structuredLabels = <int, String>{};
  final formats = data['support_formats'];
  if (formats is List) {
    for (final format in formats.take(32).whereType<Map<String, Object?>>()) {
      final quality = _quality(format['quality']);
      if (quality == null) continue;
      structuredLabels[quality] =
          _label(format['new_description']) ??
          _label(format['description']) ??
          _label(format['display_desc']) ??
          '$quality';
    }
  }
  final qualities = data['accept_quality'];
  if (qualities is List) {
    for (var index = 0; index < qualities.length && index < 32; index++) {
      final quality = _quality(qualities[index]);
      if (quality == null) continue;
      final description = descriptions is List && index < descriptions.length
          ? _label(descriptions[index])
          : null;
      accepted[quality] =
          description ?? structuredLabels[quality] ?? '$quality';
    }
  }
  if (qualities == null) accepted.addAll(structuredLabels);
  final extras = data['qn_extras'];
  if (extras is List) {
    for (final extra in extras.take(32).whereType<Map<String, Object?>>()) {
      // Login and VIP flags describe requirements. The service checks the
      // active account when negotiating the requested rendition.
      if (extra['yst_only'] == true || extra['yst_only'] == 1) {
        accepted.remove(_quality(extra['qn']));
      }
    }
  }
  if (actualQuality != null) {
    accepted.putIfAbsent(
      actualQuality,
      () => structuredLabels[actualQuality] ?? '$actualQuality',
    );
  }
  return Map.unmodifiable(accepted);
}

String? _label(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _int(Object? value) => switch (value) {
  int() => value,
  String() => int.tryParse(value),
  _ => null,
};

int? _quality(Object? value) {
  final number = _int(value);
  return number != null && number > 0 && number <= 30000 ? number : null;
}

Duration? _duration(Object? value) {
  final milliseconds = _int(value);
  return milliseconds != null &&
          milliseconds > 0 &&
          milliseconds <= 1000000000000
      ? Duration(milliseconds: milliseconds)
      : null;
}
