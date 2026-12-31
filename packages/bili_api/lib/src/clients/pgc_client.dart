import '../api_client.dart';
import '../models.dart';
import '../models/pgc_models.dart';
import '../mappers/dash_audio_parser.dart';
import '../mappers/player_progress.dart';

/// Web Cookie PGC metadata and follows. Playurl decides viewing entitlement.
final class PgcClient {
  const PgcClient(this.api);
  final BiliApiClient api;

  Future<bool> isFollowed(String seasonId, {ApiRequestContext? context}) async {
    _validateId(seasonId);
    const endpoint = 'pgc_follow_state';
    final data = await api.requestJson(
      Uri.https('api.bilibili.com', '/pgc/view/web/season/user/status', {
        'season_id': seasonId,
      }),
      endpoint,
      context: context,
    );
    return switch (data['follow']) {
      true || 1 || '1' => true,
      false || 0 || '0' => false,
      _ => throw const ApiFailure(ApiFailureCategory.protocol, endpoint),
    };
  }

  /// One explicit click sends one CSRF form; unknown results need a state read.
  Future<void> setFollowed(
    String seasonId,
    bool followed, {
    ApiRequestContext? context,
  }) async {
    _validateId(seasonId);
    await api.submitForm(
      followed ? '/pgc/web/follow/add' : '/pgc/web/follow/del',
      'pgc_follow_write',
      {'season_id': seasonId},
      context: context,
    );
  }

  // Require episodes for a detail page opened with a specific episode. Other
  // callers can use the season metadata even when it has no episode list.
  Future<ApiPgcSeason> getSeason({
    String? seasonId,
    String? episodeId,
    bool requireEpisodes = false,
    bool course = false,
    ApiRequestContext? context,
  }) async {
    if (seasonId == null && episodeId == null) {
      throw ArgumentError('A season or episode ID is required');
    }
    if (seasonId != null) _validateId(seasonId);
    if (episodeId != null) _validateId(episodeId);
    return api.requestPgcSeason(
      Uri.https(
        'api.bilibili.com',
        course ? '/pugv/view/web/season' : '/pgc/view/web/season',
        {'season_id': ?seasonId, 'ep_id': ?episodeId},
      ),
      requireEpisodes: requireEpisodes,
      context: context,
    );
  }

  Future<ApiPlayInfo> getPlayInfo(
    String episodeId, {
    int qn = 80,
    String? courseCid,
    ApiRequestContext? context,
  }) async {
    _validateId(episodeId);
    if (qn < 1 || qn > 30000) throw ArgumentError.value(qn, 'qn');
    if (courseCid != null) _validateId(courseCid);
    final endpoint = courseCid == null ? 'pgc_playurl' : 'course_playurl';
    late final Map<String, Object?> data;
    try {
      data = await api.requestJson(
        Uri.https(
          'api.bilibili.com',
          courseCid == null
              ? '/pgc/player/web/playurl'
              : '/pugv/player/web/playurl',
          {
            'cid': ?courseCid,
            'ep_id': episodeId,
            'qn': '$qn',
            'fnver': '0',
            'fnval': '4048',
            'fourk': '1',
            if (courseCid == null) 'module': 'bangumi',
            'voice_balance': '1',
          },
        ),
        endpoint,
        context: context,
      );
    } on ApiFailure catch (error) {
      if (const {-10403, -10404}.contains(error.businessCode) ||
          (courseCid != null && error.businessCode == -403)) {
        throw ApiFailure(
          ApiFailureCategory.permission,
          endpoint,
          businessCode: error.businessCode,
        );
      }
      rethrow;
    }
    final innerCode = _int(data['code']);
    if (innerCode != null && innerCode != 0) {
      throw ApiFailure(
        switch (innerCode) {
          -101 || -111 => ApiFailureCategory.authentication,
          -404 || 62002 || 62004 => ApiFailureCategory.notFound,
          -412 || -352 || -509 || -799 => ApiFailureCategory.rateLimited,
          _ => ApiFailureCategory.permission,
        },
        endpoint,
        businessCode: innerCode,
      );
    }
    final dash = _mapOrEmpty(data['dash']);
    if (dash.isEmpty) {
      throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
    }
    final videos = _list(
      dash['video'],
      endpoint,
    ).map((v) => _track(_map(v, endpoint), endpoint)).toList();
    final audios = dashAudioEntries(
      dash,
      endpoint,
    ).map((item) => _track(item, endpoint)).toList();
    if (videos.isEmpty || audios.isEmpty) {
      throw ApiFailure(ApiFailureCategory.unavailable, endpoint);
    }
    final seconds = _double(dash['duration']);
    final durationMs = seconds == null
        ? _int(data['timelength']) ?? 0
        : (seconds * 1000).round();
    return ApiPlayInfo(
      cloudPosition: _currentProgress(data, episodeId),
      pgcSkipSegments: _skipSegments(data, durationMs),
      isDrm: data['is_drm'] == true || _int(data['is_drm']) == 1,
      duration: Duration(milliseconds: durationMs.clamp(0, 86400000)),
      dashVideo: List.unmodifiable(videos),
      loudness: ApiAudioLoudness.parse(data['volume']),
      dashAudio: List.unmodifiable(audios),
      isPreview: data['is_preview'] == true || _int(data['is_preview']) == 1,
      acceptQuality: List.unmodifiable(
        _list(
          data['accept_quality'] ?? const [],
          endpoint,
        ).map(_int).whereType<int>(),
      ),
    );
  }

  static Duration? _currentProgress(
    Map<String, Object?> data,
    String episodeId,
  ) {
    if (data['is_preview'] == true || _int(data['is_preview']) == 1) {
      return null;
    }
    final business = _mapOrEmpty(data['play_view_business_info']);
    final status = _mapOrEmpty(business['user_status']);
    final progress = _mapOrEmpty(
      data['watch_progress'] ?? status['watch_progress'],
    );
    // Only use the requested episode's timeline. Season last_time is in seconds.
    final id =
        progress['current_ep_id'] ??
        progress['ep_id'] ??
        data['ep_id'] ??
        progress['last_ep_id'];
    if (id != null && id.toString() != episodeId) return null;
    return playbackMilliseconds(
      progress['current_watch_progress'] ?? progress['current_progress'],
    );
  }

  static List<ApiPgcSkipSegment> _skipSegments(
    Map<String, Object?> data,
    int durationMs,
  ) {
    // Optional metadata must never prevent an otherwise playable DASH source.
    final raw = data['clip_info_list'];
    if (raw is! List ||
        data['is_preview'] == true ||
        _int(data['is_preview']) == 1) {
      return const [];
    }
    final result = <ApiPgcSkipSegment>[];
    for (final entry in raw.take(64)) {
      final clip = _mapOrEmpty(entry);
      final type = switch (clip['clipType']) {
        'CLIP_TYPE_OP' => ApiPgcSkipType.intro,
        'CLIP_TYPE_ED' => ApiPgcSkipType.outro,
        _ => null,
      };
      final start = _double(clip['start']);
      final end = _double(clip['end']);
      if (type == null ||
          start == null ||
          end == null ||
          !start.isFinite ||
          !end.isFinite ||
          start < 0 ||
          end <= start ||
          end * 1000 > durationMs) {
        continue;
      }
      final from = Duration(milliseconds: (start * 1000).round());
      final to = Duration(milliseconds: (end * 1000).round());
      if (to > from) result.add(ApiPgcSkipSegment(type, from, to));
    }
    return List.unmodifiable(result);
  }

  static ApiMediaTrack _track(Map<String, Object?> data, String endpoint) {
    final uri = _uri(data['baseUrl'] ?? data['base_url']);
    if (uri == null) {
      throw ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    return ApiMediaTrack(
      id:
          _int(data['id']) ??
          (throw ApiFailure(ApiFailureCategory.protocol, endpoint)),
      url: uri,
      backupUrls: List.unmodifiable(
        _list(
          data['backupUrl'] ?? data['backup_url'] ?? const [],
          endpoint,
        ).map(_uri).whereType<Uri>(),
      ),
      bandwidth: _int(data['bandwidth']) ?? 0,
      mimeType: _text(data['mimeType'] ?? data['mime_type']) ?? '',
      codecs: _text(data['codecs']) ?? '',
    );
  }

  static void _validateId(String value) {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(value)) {
      throw ArgumentError('Invalid PGC ID');
    }
  }

  static Map<String, Object?> _map(Object? value, String endpoint) =>
      value is Map<String, Object?>
      ? value
      : throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  static Map<String, Object?> _mapOrEmpty(Object? value) =>
      value is Map<String, Object?> ? value : const {};
  static List<Object?> _list(Object? value, String endpoint) => value is List
      ? value
      : throw ApiFailure(ApiFailureCategory.protocol, endpoint);
  static int? _int(Object? value) => value is int
      ? value
      : value is String
      ? int.tryParse(value)
      : null;
  static double? _double(Object? value) => value is num
      ? value.toDouble()
      : value is String
      ? double.tryParse(value)
      : null;
  static String? _text(Object? value) =>
      value is String && value.isNotEmpty ? value : null;
  static Uri? _uri(Object? value) {
    if (value is! String || value.isEmpty || value.length > 8192) return null;
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if (uri.scheme == 'https') return uri;
    if (uri.scheme == 'http' &&
        (uri.host == 'hdslb.com' || uri.host.endsWith('.hdslb.com'))) {
      return uri.replace(scheme: 'https');
    }
    return null;
  }
}
