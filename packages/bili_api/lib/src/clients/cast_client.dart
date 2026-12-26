import '../api_client.dart';
import '../app_profile.dart';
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
    ApiAppProfile profile = ApiAppProfile.phone,
    String? accessToken,
    ApiRequestContext? context,
  }) async => (await playInfo(
    objectId: objectId,
    cid: cid,
    episode: episode,
    quality: quality,
    profile: profile,
    accessToken: accessToken,
    context: context,
  )).uri;

  Future<ApiCastPlayInfo> playInfo({
    required String objectId,
    required String cid,
    required bool episode,
    required int quality,
    ApiAppProfile profile = ApiAppProfile.phone,
    String? accessToken,
    bool cloudTv = false,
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
      // Only the source client varies. The TV endpoint keeps its own signer.
      'mobi_app': profile.mobiApp,
      'platform': 'android',
      'protocol': '1',
      'fnver': '0',
      'fnval': '130',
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
      qualities: _qualities(
        data,
        actualQuality,
        requested: quality,
        signedIn: accessToken?.isNotEmpty == true,
        cloudTv: cloudTv,
      ),
      duration: duration,
    );
  }
}

Map<int, String> _qualities(
  Map<String, Object?> data,
  int? actual, {
  required int requested,
  required bool signedIn,
  required bool cloudTv,
}) {
  final options = <int, String>{};
  final formats = data['support_formats'];
  if (formats is List) {
    for (final format in formats.take(32).whereType<Map<String, Object?>>()) {
      final qn = _quality(format['quality']);
      if (qn != null) {
        options[qn] =
            _label(format['new_description']) ??
            _label(format['display_desc']) ??
            _label(format['description']) ??
            '$qn';
      }
    }
  } else if (data['accept_quality'] case final List qualities) {
    final labels = data['accept_description'];
    for (var i = 0; i < qualities.length && i < 32; i++) {
      final qn = _quality(qualities[i]);
      if (qn == null) continue;
      options[qn] =
          (labels is List && i < labels.length ? _label(labels[i]) : null) ??
          '$qn';
    }
  }
  final actualLabel = options[actual];
  if (data['qn_extras'] case final List extras) {
    for (final extra in extras.take(32).whereType<Map<String, Object?>>()) {
      if (_flag(extra['is_preview']) ||
          !cloudTv && _flag(extra['yst_only']) ||
          !signedIn &&
              (_flag(extra['need_login']) || _flag(extra['need_vip']))) {
        options.remove(_quality(extra['qn']));
      }
    }
  }
  if (actual != null) {
    if (actual != requested) options.remove(requested);
    options[actual] = actualLabel ?? '$actual';
  }
  return Map.unmodifiable(options);
}

bool _flag(Object? value) => value == true || value == 1 || value == '1';

String? _label(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

int? _int(Object? value) => switch (value) {
  int() => value,
  String() => int.tryParse(value),
  _ => null,
};

int? _quality(Object? value) {
  final number = _int(value);
  return switch (number) {
    160 => 32,
    176 => 48,
    192 => 64,
    208 => 80,
    final int qn when qn > 0 && qn <= 30000 => qn,
    _ => null,
  };
}

Duration? _duration(Object? value) {
  final milliseconds = _int(value);
  return milliseconds != null &&
          milliseconds > 0 &&
          milliseconds <= 1000000000000
      ? Duration(milliseconds: milliseconds)
      : null;
}
