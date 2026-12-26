import '../api_client.dart';
import '../app_profile.dart';
import '../models.dart';
import 'pgc_client.dart';

/// UGC history reads use milliseconds. PGC reads and playback writes use seconds.
final class PlaybackHistoryClient {
  const PlaybackHistoryClient(this.api);
  final BiliApiClient api;

  Future<Duration?> read(
    String bvid,
    String cid, {
    String? episodeId,
    String? seasonId,
    String? courseAid,
    ApiRequestContext? context,
  }) async {
    _identity(bvid, cid, episodeId, seasonId, courseAid);
    if (episodeId != null) {
      final season = await PgcClient(api).getSeason(
        episodeId: episodeId,
        seasonId: seasonId,
        course: courseAid != null,
        context: context,
      );
      // PGC history belongs to an episode, not the UGC player/v2 part record.
      return season.lastEpisodeId == episodeId ? season.lastPosition : null;
    }
    const endpoint = 'playback_history_read';
    final data = await api.requestWbiJson(
      '/x/player/wbi/v2',
      {'bvid': bvid, 'cid': cid, 'ep_id': ?episodeId, 'season_id': ?seasonId},
      endpoint,
      context: context,
    );
    final time = data['last_play_time'];
    final lastCid = data['last_play_cid'];
    if (time == null && lastCid == null) return null;
    if (time is! int || time < -1 || time > 7 * 24 * 60 * 60 * 1000) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final id = switch (lastCid) {
      int value when value >= 0 => '$value',
      String value when RegExp(r'^[0-9]+$').hasMatch(value) => value,
      _ => throw const ApiFailure(ApiFailureCategory.protocol, endpoint),
    };
    // The endpoint returns the latest part. Never jump another part's timeline.
    if (id != cid || id == '0') return null;
    return time <= 0 ? Duration.zero : Duration(milliseconds: time);
  }

  Future<void> report(
    String bvid,
    String cid, {
    required Duration position,
    required Duration duration,
    required bool completed,
    String? episodeId,
    String? seasonId,
    String? courseAid,
    String? trackId,
    String? fromSpmid,
    ApiRequestContext? context,
  }) async {
    _identity(bvid, cid, episodeId, seasonId, courseAid);
    if ([trackId, fromSpmid].any(
      (value) =>
          value != null &&
          (value.isEmpty ||
              value.length > 2048 ||
              RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)),
    )) {
      throw ArgumentError('Invalid playback attribution');
    }
    if (duration <= Duration.zero || position < Duration.zero) {
      throw ArgumentError('Invalid playback time');
    }
    await api.submitForm(
      '/x/click-interface/web/heartbeat',
      'playback_history_report',
      {
        if (courseAid != null) 'aid': courseAid else 'bvid': bvid,
        'cid': cid,
        'played_time': completed
            ? '-1'
            : '${position.inSeconds.clamp(0, duration.inSeconds)}',
        'video_duration': '${duration.inSeconds}',
        'type': courseAid != null
            ? '10'
            : episodeId == null
            ? '3'
            : '4',
        'epid': ?episodeId,
        'sid': ?seasonId,
        'track_id': ?trackId,
        'from_spmid': ?fromSpmid,
        if (trackId != null) 'spmid': '333.788.0.0',
      },
      context: context,
    );
  }

  Future<void> reportApp({
    required String aid,
    required String cid,
    required String mid,
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required AppDeviceInfo device,
    required Duration position,
    required Duration duration,
    required bool completed,
    int? startedAtSeconds,
    String? episodeId,
    String? seasonId,
    ApiRequestContext? context,
  }) async {
    if ([
          aid,
          cid,
          mid,
          ?episodeId,
          ?seasonId,
        ].any((id) => !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id)) ||
        duration <= Duration.zero ||
        position.isNegative ||
        (startedAtSeconds != null && startedAtSeconds <= 0)) {
      throw ArgumentError('Invalid App playback history');
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await api.requestAppJson(
      '/x/v2/history/report',
      {
        'mobi_app': profile.mobiApp,
        'build': profile.build,
        'platform': 'android',
        'aid': aid,
        'cid': cid,
        'type': episodeId == null ? '3' : '4',
        'epid': ?episodeId,
        'sid': ?seasonId,
        'progress': completed
            ? '-1'
            : '${position.inSeconds.clamp(0, duration.inSeconds)}',
        'duration': '${duration.inSeconds}',
        'source': 'player-old',
        'scene': 'front',
        'device_ts': '$now',
        'start_ts': '${startedAtSeconds ?? now}',
      },
      endpoint: 'playback_history_app',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: mid,
      deviceInfo: device,
      context: context,
    );
  }

  Future<void> reportMobile({
    required String aid,
    required String cid,
    required String mid,
    ApiAppProfile profile = ApiAppProfile.phone,
    required String buvid,
    required String accessToken,
    required String session,
    required int startedAtSeconds,
    required Duration position,
    required Duration duration,
    required Duration maxPosition,
    required Duration elapsed,
    required Duration played,
    required Duration actualPlayed,
    required Duration paused,
    required int quality,
    required bool vertical,
    String? episodeId,
    String? seasonId,
    String? trackId,
    required AppDeviceInfo device,
    ApiRequestContext? context,
  }) async {
    if ([
          aid,
          cid,
          mid,
          ?episodeId,
          ?seasonId,
        ].any((id) => !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id)) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(session) ||
        startedAtSeconds <= 0 ||
        duration <= Duration.zero ||
        [
          position,
          maxPosition,
          elapsed,
          played,
          actualPlayed,
          paused,
        ].any((time) => time.isNegative) ||
        trackId != null &&
            (trackId.isEmpty ||
                trackId.length > 2048 ||
                RegExp(r'[\x00-\x1f\x7f]').hasMatch(trackId))) {
      throw ArgumentError('Invalid mobile heartbeat');
    }
    final pgc = episodeId != null;
    await api.requestAppJson(
      '/x/report/heartbeat/mobile',
      {
        'mobi_app': profile.mobiApp,
        'build': profile.build,
        'platform': 'android',
        'mid': mid,
        'aid': aid,
        'cid': cid,
        'epid': ?episodeId,
        'sid': ?seasonId,
        'type': pgc ? '4' : '3',
        'play_type': pgc ? '2' : '1',
        'session': session,
        'start_ts': '$startedAtSeconds',
        'quality': '$quality',
        'video_duration': '${duration.inSeconds}',
        'total_time': '${elapsed.inSeconds}',
        'played_time': '${played.inSeconds}',
        'actual_played_time': '${actualPlayed.inSeconds}',
        'paused_time': '${paused.inSeconds}',
        'last_play_progress_time':
            '${position.inSeconds.clamp(0, duration.inSeconds)}',
        'max_play_progress_time':
            '${maxPosition.inSeconds.clamp(0, duration.inSeconds)}',
        'from_spmid': 'tm.recommend.0.0',
        'spmid': pgc
            ? 'pgc.pgc-video-detail.0.0'
            : vertical
            ? 'main.ugc-video-detail-vertical.0.0'
            : 'main.ugc-video-detail.0.0',
        'track_id': ?trackId,
      },
      endpoint: 'playback_history_mobile',
      profile: profile,
      buvid: buvid,
      accessToken: accessToken,
      appAccountMid: mid,
      deviceInfo: device,
      context: context,
    );
  }

  static void _identity(
    String bvid,
    String cid,
    String? episode,
    String? season,
    String? courseAid,
  ) {
    if ((courseAid != null && (episode == null || season == null)) ||
        !RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid) ||
        [
          cid,
          ?episode,
          ?season,
          ?courseAid,
        ].any((id) => !RegExp(r'^[1-9][0-9]*$').hasMatch(id))) {
      throw ArgumentError('Invalid playback identity');
    }
  }
}
