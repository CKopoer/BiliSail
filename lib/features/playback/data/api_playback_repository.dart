import 'dart:async';
import 'dart:io';

import 'package:bili_api/bili_api.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/storage/image_byte_cache.dart';
import '../../../domain/request_cancellation.dart';
import '../../../domain/video.dart';
import '../../../domain/media_cdn.dart';
import '../../../domain/audio_quality.dart';
import '../../../domain/app_failure.dart';
import '../domain/playback_repository.dart';
import '../domain/comment_window.dart';
import '../domain/high_energy_trend.dart';
import 'high_energy_cache.dart';
import 'featured_play_info_cache.dart';
import 'dash_media_selection.dart';

class ApiPlaybackRepository
    implements
        PlaybackRepository,
        IndexedCommentRepository,
        PlaybackMetadataRepository,
        PlaybackViewerRepository,
        HighEnergyRepository,
        VoicePlaybackRepository {
  ApiPlaybackRepository(
    this.api,
    this.requests, {
    this.cdnPreference,
    this.audioQualityPreference,
    this.imageDimensions,
  });
  final BiliApiClient api;
  final ApiRequests requests;
  final Future<MediaCdnPolicy> Function()? cdnPreference;
  final Future<AudioQualityPreference> Function()? audioQualityPreference;
  final Future<({int width, int height})> Function(Uri)? imageDimensions;
  late final featuredPlayInfo = FeaturedPlayInfoCache(
    requests,
    (video, cid, token) => requests.run(
      (context) => api.getPlayInfo(video.value, cid, qn: 129, context: context),
      cancellation: token,
    ),
  );

  late final _highEnergyCache = HighEnergyCache(requests);

  @override
  Future<String?> onlineViewers(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) =>
        PlaybackMetadataClient(api)
            .onlineViewers(video.value, cid, context: context),
    cancellation: cancellation,
  );

  @override
  Future<HighEnergyTrend?> highEnergy(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  }) {
    final aid = video.aid;
    if (aid == null || !video.summary.id.isValid) return Future.value();
    return _highEnergyCache.load(
      '$aid:${video.summary.id.value}:${part.cid}',
      cancellation,
      (token) => requests.run((context) async {
        final data = await HighEnergyClient(api)
            .load(aid, part.cid, video.summary.id.value, context: context);
        if (data == null) return null;
        return HighEnergyTrend(
          step: data.step,
          span: data.span,
          points: [
            for (final point in data.points)
              HighEnergyPoint(point.fraction, point.intensity),
          ],
        );
      }, cancellation: token),
    );
  }

  @override
  Future<PlaybackMetadata> metadata(
    VideoDetail video,
    VideoPart part, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final aid =
        video.aid ??
        (await api.getVideoDetail(
          video.summary.id.value,
          context: context,
        )).aid;
    final data = await PlaybackMetadataClient(api)
        .load(aid, part.cid, context: context);
    return PlaybackMetadata(
      cloudPosition: data.cloudPosition,
      loginMid: data.loginMid,
      subtitles: List.unmodifiable(data.subtitles.map(_subtitle)),
      chapters: List.unmodifiable(
        data.chapters.map(
          (c) => VideoChapter(start: c.start, end: c.end, title: c.title),
        ),
      ),
      subtitleFailure: switch (data.subtitleFailure) {
        final failure? => mapApiFailure(failure),
        null => null,
      },
      chapterFailure: switch (data.chapterFailure) {
        final failure? => mapApiFailure(failure),
        null => null,
      },
    );
  }, cancellation: cancellation);

  @override
  Future<VideoStoryboard?> storyboard(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final data = await PlaybackMetadataClient(api)
        .storyboard(video.value, cid, context: context);
    if (data == null) return null;
    var width = data.tileWidth;
    var height = data.tileHeight;
    if (data.needsImageDimensions) {
      final size = await _storyboardImageDimensions(data.images.first, context);
      // Every page uses the declared grid. Do not guess a standard tile size:
      // older PGC sheets can differ from newer videos and from one another.
      if (size.width % data.columns != 0 || size.height % data.rows != 0) {
        throw const ApiFailure(ApiFailureCategory.protocol, 'video_storyboard');
      }
      final measuredWidth = size.width ~/ data.columns;
      final measuredHeight = size.height ~/ data.rows;
      if (measuredWidth < 1 ||
          measuredHeight < 1 ||
          measuredWidth > 4096 ||
          measuredHeight > 4096 ||
          (width != 0 && width != measuredWidth) ||
          (height != 0 && height != measuredHeight)) {
        throw const ApiFailure(ApiFailureCategory.protocol, 'video_storyboard');
      }
      width = measuredWidth;
      height = measuredHeight;
    }
    return VideoStoryboard(
      columns: data.columns,
      rows: data.rows,
      tileWidth: width,
      tileHeight: height,
      images: data.images,
      times: data.times,
    );
  }, cancellation: cancellation);

  Future<({int width, int height})> _storyboardImageDimensions(
    Uri image,
    ApiRequestContext context,
  ) async {
    const endpoint = 'video_storyboard';
    final loader = imageDimensions;
    if (loader == null) {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
    final signal = context.cancellation;
    if (signal?.isCancelled == true) {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    }
    final remaining =
        context.deadline?.difference(DateTime.now()) ??
        const Duration(seconds: 25);
    if (remaining <= Duration.zero) {
      throw const ApiFailure(ApiFailureCategory.timeout, endpoint);
    }
    try {
      // Cancelling this consumer must not abort a shared image-cache request
      // used by another widget. The cache owns its bounded transport lifetime.
      return await Future.any([
        loader(image),
        if (signal != null)
          signal.whenCancelled.then<({int width, int height})>((_) {
            throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
          }),
      ]).timeout(remaining);
    } on ApiFailure {
      rethrow;
    } on ImageLoadCancelled {
      throw const ApiFailure(ApiFailureCategory.cancelled, endpoint);
    } on TimeoutException {
      throw const ApiFailure(ApiFailureCategory.timeout, endpoint);
    } on SocketException {
      throw const ApiFailure(ApiFailureCategory.network, endpoint);
    } on HttpException {
      throw const ApiFailure(ApiFailureCategory.network, endpoint);
    } on Exception {
      throw const ApiFailure(ApiFailureCategory.protocol, endpoint);
    }
  }

  @override
  Future<PlaybackMedia> resolve(
    VideoId video,
    String cid, {
    required int quality,
    VideoCodecPreference preferredCodec = VideoCodecPreference.h264,
    required RequestCancellation cancellation,
  }) => _resolve(
    video,
    cid,
    quality: quality,
    preferredCodec: preferredCodec,
    cancellation: cancellation,
    voice: const PlaybackVoice.original(),
  );

  @override
  Future<PlaybackMedia> resolveVoice(
    VideoId video,
    String cid, {
    required PlaybackVoice voice,
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
  }) => _resolve(
    video,
    cid,
    quality: quality,
    preferredCodec: preferredCodec,
    cancellation: cancellation,
    voice: voice,
    usePrepared: false,
  );

  Future<PlaybackMedia> resolveForFeaturedPreparation(
    VideoId video,
    String cid, {
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
  }) async {
    if (cancellation.isCancelled) {
      throw const AppFailure(AppFailureKind.cancelled, '预加载已取消');
    }
    // A long viewing pause can outlive the UI's original lease. Hold the
    // renewed signed URLs until this native candidate is discarded or adopted.
    cancellation.onCancel(
      featuredPlayInfo.prepare(video, cid, forStandby: true),
    );
    return _resolve(
      video,
      cid,
      quality: quality,
      preferredCodec: preferredCodec,
      cancellation: cancellation,
      voice: const PlaybackVoice.original(),
      speculative: true,
    );
  }

  Future<PlaybackMedia> _resolve(
    VideoId video,
    String cid, {
    required PlaybackVoice voice,
    required int quality,
    required VideoCodecPreference preferredCodec,
    required RequestCancellation cancellation,
    bool speculative = false,
    bool usePrepared = true,
  }) => requests.run((context) async {
    // Discover the full entitled DASH ladder before applying the preference.
    // Some responses omit a lower representation until it is requested alone.
    final pending = usePrepared && voice.isOriginal
        ? featuredPlayInfo.take(
            video,
            cid,
            context.cancellation,
            speculative: speculative,
            supplement: (
              quality: quality,
              load: (info, token) => requests.run(
                (context) => _supplementQuality(
                  info,
                  video,
                  cid,
                  quality,
                  voice,
                  context,
                ),
                cancellation: token,
              ),
            ),
          )
        : null;
    final prepared = pending == null ? null : await pending;
    if (speculative && prepared == null) {
      throw const AppFailure(AppFailureKind.cancelled, '相邻媒体地址已失效');
    }
    var info =
        prepared ??
        await api.getPlayInfo(
          video.value,
          cid,
          qn: 129,
          language: voice.languageCode,
          productionType: voice.productionType,
          context: context,
        );
    if (prepared == null && needsPlayInfoSupplement(info, quality)) {
      info = await _supplementQuality(
        info,
        video,
        cid,
        quality,
        voice,
        context,
      );
    }
    if (!voice.isOriginal &&
        (info.currentLanguage != voice.languageCode ||
            info.productionType != voice.productionType ||
            !info.voices.any(
              (option) =>
                  option.languageCode == voice.languageCode &&
                  option.productionType == voice.productionType,
            ))) {
      throw const AppFailure(AppFailureKind.playback, '所选语音暂不可用，请切回原声');
    }
    const headers = {
      'Referer': 'https://www.bilibili.com/',
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/132.0.0.0 Safari/537.36',
    };
    final cdn = await cdnPreference?.call() ?? MediaCdnPreference.automatic;
    final progressive = info.progressive;
    if (progressive != null) {
      return PlaybackMedia(
        kind: PlaybackMediaKind.progressive,
        cloudPosition: info.cloudPosition,
        video: PlaybackTrack.online(
          urls: [progressive.url, ...progressive.backupUrls],
          preference: cdn.forMedia(isDrm: info.isDrm),
          codec: progressive.codecs,
          bandwidth: progressive.bandwidth,
        ),
        audio: null,
        quality: progressive.id,
        qualities: info.acceptQuality,
        duration: info.duration,
        headers: headers,
      );
    }
    return selectDashMedia(
      info,
      audioQuality:
          await audioQualityPreference?.call() ?? AudioQualityPreference.aac192,
      quality: quality,
      preferredCodec: preferredCodec,
      cdnPreference: cdn,
      headers: headers,
    );
  }, cancellation: cancellation);

  Future<ApiPlayInfo> _supplementQuality(
    ApiPlayInfo info,
    VideoId video,
    String cid,
    int quality,
    PlaybackVoice voice,
    ApiRequestContext context,
  ) async {
    try {
      final supplement = await api.getPlayInfo(
        video.value,
        cid,
        qn: quality,
        language: voice.languageCode,
        productionType: voice.productionType,
        context: context,
      );
      if (supplement.currentLanguage == info.currentLanguage &&
          supplement.productionType == info.productionType) {
        final identities = {
          for (final track in info.dashVideo) (track.id, track.codecs),
        };
        return ApiPlayInfo(
          cloudPosition: supplement.cloudPosition ?? info.cloudPosition,
          duration: info.duration,
          dashVideo: List.unmodifiable([
            ...info.dashVideo,
            for (final track in supplement.dashVideo)
              if (identities.add((track.id, track.codecs))) track,
          ]),
          dashAudio: info.dashAudio,
          isIntentionallySilent: info.isIntentionallySilent,
          isDrm: info.isDrm || supplement.isDrm,
          acceptQuality: info.acceptQuality,
          loudness: info.loudness,
          voices: info.voices,
          currentLanguage: info.currentLanguage,
          productionType: info.productionType,
          isPreview: info.isPreview,
        );
      }
    } on ApiFailure catch (failure) {
      // The discovery response already contains complete playable media.
      // An optional lower-quality read must not discard that valid source.
      if (failure.category == ApiFailureCategory.cancelled ||
          failure.category == ApiFailureCategory.authentication) {
        rethrow;
      }
    }
    return info;
  }

  @override
  Future<List<TimedComment>> comments(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) =>
        api.mapDanmakuSegment(cid, segment, _wireComments, context: context),
    cancellation: cancellation,
  );

  @override
  Future<CommentSegment> commentSegment(
    String cid,
    int segment, {
    required RequestCancellation cancellation,
  }) => requests.run(
    (context) =>
        api.mapDanmakuSegment(cid, segment, _indexComments, context: context),
    cancellation: cancellation,
  );

  static CommentSegment _indexComments(List<ApiDanmakuItem> comments) =>
      CommentSegment.fromEvents(_mapComments(comments));

  static List<TimedComment> _wireComments(List<ApiDanmakuItem> comments) =>
      _mapComments(comments).toList(growable: false);

  static Iterable<TimedComment> _mapComments(List<ApiDanmakuItem> comments) =>
      comments
          .where((item) => item.mode == 1 || item.mode == 4 || item.mode == 5)
          .map(
            (item) => TimedComment(
              id: item.id,
              position: item.progress,
              text: item.content,
              mode: item.mode,
              color: item.color,
              colorful: item.colorful == 60001,
              fontSize: item.fontSize.toDouble(),
              interactionCid: item.interactionCid,
              weight: item.weight,
            ),
          );

  @override
  Future<List<SubtitleTrack>> subtitles(
    VideoId video,
    String cid, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final detail = await api.getVideoDetail(video.value, context: context);
    final tracks = await api.getSubtitleTracks(
      detail.aid,
      cid,
      context: context,
    );
    return tracks.map(_subtitle).toList(growable: false);
  }, cancellation: cancellation);

  @override
  Future<List<SubtitleCue>> subtitleCues(
    SubtitleTrack track, {
    required RequestCancellation cancellation,
  }) => requests.run((context) async {
    final cues = await api.getSubtitleCues(track.uri, context: context);
    return cues
        .map((cue) => SubtitleCue(cue.start, cue.end, cue.text))
        .toList(growable: false);
  }, cancellation: cancellation);

  static SubtitleTrack _subtitle(ApiSubtitleTrack track) => SubtitleTrack(
    track.label,
    track.url,
    id: track.id,
    languageCode: track.languageCode,
    type: track.type,
    aiType: track.aiType,
    aiStatus: track.aiStatus,
  );
}
