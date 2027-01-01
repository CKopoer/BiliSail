import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:bili_api/bili_api.dart';
import 'package:bilisail/core/network/api_requests.dart';
import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/domain/audio_quality.dart';
import 'package:bilisail/domain/media_cdn.dart';
import 'package:bilisail/domain/request_cancellation.dart';
import 'package:bilisail/domain/video.dart';
import 'package:bilisail/domain/video_codec.dart';
import 'package:bilisail/features/downloads/data/api_download_source_repository.dart';
import 'package:bilisail/features/downloads/domain/download_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ApiRequests requests;
  late _Transport transport;
  late BiliApiClient api;
  late ApiDownloadSourceRepository repository;
  var scope = 'account-a';

  setUp(() {
    scope = 'account-a';
    requests = ApiRequests();
    transport = _Transport();
    api = BiliApiClient(transport: transport, sessionProvider: requests);
    repository = ApiDownloadSourceRepository(
      api,
      requests,
      accountScope: () => scope,
    );
  });
  tearDown(() async => api.close());

  test(
    'directed traffic preserves both original tracks and download identity',
    () async {
      transport.cdnHost = 'xy1.mcdn.bilivideo.cn:4483/v1/resource';
      const selection = DownloadSelection(
        quality: 80,
        codec: VideoCodecPreference.h264,
      );
      final original = await repository.resolve(
        _item(),
        selection,
        cancellation: RequestCancellation(),
      );
      final mobile = ApiDownloadSourceRepository(
        api,
        requests,
        accountScope: () => scope,
        cdnPreference: () async => const DirectedTrafficCdn(),
      );
      final resolved = await mobile.resolve(
        _item(),
        selection,
        cancellation: RequestCancellation(),
      );
      for (final (before, after) in [
        (original.video, resolved.video),
        (original.audio, resolved.audio),
      ]) {
        expect(after.identity, before.identity);
        expect(after.directedUrlCount, 1);
        expect(after.urls.first.host, 'proxy-tf-all-ws.bilivideo.com');
        expect(
          after.urls.first.queryParameters['url'],
          before.urls.first.toString(),
        );
        expect(after.urls.skip(1), before.urls);
      }
    },
  );

  test(
    'queries deliverable qualities and resolves exact codec with highest AAC',
    () async {
      final options = await repository.options(
        _item(),
        cancellation: RequestCancellation(),
      );
      expect(options.video, {
        (quality: 80, codec: VideoCodecPreference.h264),
        (quality: 80, codec: VideoCodecPreference.hevc),
      });
      expect(options.audio, {AudioQualityPreference.aac192});
      expect(transport.playRequestCount, 1);
      final selection = const DownloadSelection(
        quality: 80,
        codec: VideoCodecPreference.hevc,
      );
      final first = await repository.resolve(
        _item(),
        selection,
        cancellation: RequestCancellation(),
      );
      expect(first.video.codec, 'hev1.1.6.L120');
      expect(first.video.urls, hasLength(2));
      expect(first.audio.bandwidth, 192000);
      expect(first.headers.keys, containsAll(['Referer', 'User-Agent']));
      transport.signature = 'new-signature';
      transport.cdnHost = 'backup.hdslb.com';
      final renewed = await repository.resolve(
        _item(),
        selection,
        cancellation: RequestCancellation(),
      );
      expect(renewed.video.identity, first.video.identity);
      expect(renewed.audio.identity, first.audio.identity);
      expect(renewed.video.urls.first, isNot(first.video.urls.first));
      expect(first.video.identity, isNot(contains('signature')));
      expect(first.video.identity, isNot(contains('?')));
      await expectLater(
        repository.resolve(
          _item(),
          const DownloadSelection(quality: 80, codec: VideoCodecPreference.av1),
          cancellation: RequestCancellation(),
        ),
        throwsA(
          isA<AppFailure>().having(
            (f) => f.kind,
            'kind',
            AppFailureKind.playback,
          ),
        ),
      );
    },
  );

  test('advertised 1080p is hidden when DASH only contains 480p', () async {
    transport.forcedQuality = 32;
    final options = await repository.options(
      _item(),
      cancellation: RequestCancellation(),
    );
    expect(options.video, {(quality: 32, codec: VideoCodecPreference.h264)});
    expect(transport.playRequestCount, 1);
  });

  for (final item in [_item(), _item(episodeId: '42', bvid: '')]) {
    test(
      'batch ranks quality before codec and bitrate for ${item.key}',
      () async {
        Map<String, Object> video(int id, String codec, int bitrate) => {
          'id': id,
          'codecs': codec,
          'bandwidth': bitrate,
          'base_url': 'https://cdn.example/video.m4s',
        };
        transport.extraVideo = [
          video(127, 'hev1', 9000000),
          video(120, 'unknown', 8000000),
          {...video(120, 'hev1', 7000000), 'base_url': 'https://cdn.example/'},
          video(112, 'hev1', 6000000),
          video(116, 'av01', 3000000),
          video(116, 'avc1', 2000000),
          video(116, 'av01', 4000000),
        ];
        Future<DownloadResolvedSource> resolve(
          int quality,
          VideoCodecPreference codec,
        ) => repository.resolve(
          item,
          DownloadSelection(
            quality: quality,
            codec: codec,
            allowVideoFallback: true,
            audioQuality: AudioQualityPreference.lossless,
          ),
          cancellation: RequestCancellation(),
        );

        final lower = await resolve(120, VideoCodecPreference.hevc);
        expect(lower.quality, 116);
        expect(lower.video.codec, 'avc1');
        expect(lower.audio.audioQuality, AudioQualityPreference.aac192);
        final same = await resolve(116, VideoCodecPreference.hevc);
        expect(same.quality, 116);
        expect(same.video.codec, 'avc1');
        final preferred = await resolve(120, VideoCodecPreference.av1);
        expect(preferred.quality, 116);
        expect(preferred.video.codec, 'av01');
        expect(preferred.video.bandwidth, 4000000);
        expect(transport.playRequestCount, 3);
      },
    );
  }

  test('batch never upscales and strict requests never downgrade', () async {
    transport.forcedQuality = 80;
    for (final selection in const [
      DownloadSelection(quality: 64, allowVideoFallback: true),
      DownloadSelection(quality: 120),
    ]) {
      await expectLater(
        repository.resolve(
          _item(),
          selection,
          cancellation: RequestCancellation(),
        ),
        throwsA(
          isA<AppFailure>().having(
            (e) => e.kind,
            'kind',
            AppFailureKind.playback,
          ),
        ),
      );
    }
  });

  test(
    'Dolby Vision variants yield one downloadable option for the episode',
    () async {
      transport.extraVideo = [
        for (final codec in ['dvh1.05.06', 'dvhe.08.06', 'unknown'])
          {
            'id': 126,
            'codecs': codec,
            'base_url': 'https://cdn.example/dv.m4s',
          },
        {'id': 127, 'codecs': 'av01', 'base_url': 'https://cdn.example/'},
      ];
      final item = _item(episodeId: '42', bvid: '');
      final options = await repository.options(
        item,
        cancellation: RequestCancellation(),
      );
      expect(options.video, {
        (quality: 80, codec: VideoCodecPreference.h264),
        (quality: 80, codec: VideoCodecPreference.hevc),
        (quality: 126, codec: VideoCodecPreference.dolbyVision),
      });
      final resolved = await repository.resolve(
        item,
        const DownloadSelection(
          quality: 126,
          codec: VideoCodecPreference.dolbyVision,
        ),
        cancellation: RequestCancellation(),
      );
      expect(resolved.quality, 126);
      expect(resolved.video.codec, startsWith('dv'));
    },
  );

  test('an unusable audio track cannot enable a video option', () async {
    transport.audioUrl = 'https://cdn.example/';
    await expectLater(
      repository.options(_item(), cancellation: RequestCancellation()),
      throwsA(
        isA<AppFailure>().having((e) => e.message, 'message', contains('音频')),
      ),
    );
  });

  for (final item in [_item(), _item(episodeId: '42', bvid: '')]) {
    test(
      'returns and resolves only deliverable audio tiers for ${item.key}',
      () async {
        transport.extendedAudio = true;
        final options = await repository.options(
          item,
          cancellation: RequestCancellation(),
        );
        expect(options.audio, {
          AudioQualityPreference.aac192,
          AudioQualityPreference.aac64,
          AudioQualityPreference.lossless,
          AudioQualityPreference.dolby,
        });
        for (final (quality, codec, bandwidth) in [
          (AudioQualityPreference.aac64, 'mp4a.40.2', 64000),
          (AudioQualityPreference.lossless, 'fLaC', 450000),
          (AudioQualityPreference.dolby, 'ec-3', 300000),
        ]) {
          final resolved = await repository.resolve(
            item,
            DownloadSelection(
              audioQuality: quality,
              output: DownloadOutput.mp4,
            ),
            cancellation: RequestCancellation(),
          );
          expect(resolved.audio.codec, codec);
          expect(resolved.audio.bandwidth, bandwidth);
          expect(resolved.audio.audioQuality, quality);
        }
        transport.hasLosslessAudio = false;
        for (final (preferred, actual) in [
          (AudioQualityPreference.lossless, AudioQualityPreference.aac192),
          (AudioQualityPreference.aac132, AudioQualityPreference.aac64),
        ]) {
          final resolved = await repository.resolve(
            item,
            DownloadSelection(
              audioQuality: preferred,
              output: DownloadOutput.mkv,
            ),
            cancellation: RequestCancellation(),
          );
          expect(resolved.audio.audioQuality, actual);
        }
      },
    );
  }

  test('PGC preview is rejected as a complete episode', () async {
    transport.preview = true;
    await expectLater(
      repository.resolve(
        _item(episodeId: '42', bvid: ''),
        const DownloadSelection(),
        cancellation: RequestCancellation(),
      ),
      throwsA(
        isA<AppFailure>().having(
          (f) => f.kind,
          'kind',
          AppFailureKind.permission,
        ),
      ),
    );
  });

  test('cancelled session cannot publish a resolved source', () async {
    transport.blockPlay = Completer<void>();
    final cancellation = RequestCancellation();
    final pending = repository.resolve(
      _item(),
      const DownloadSelection(),
      cancellation: cancellation,
    );
    await transport.playStarted.future;
    cancellation.cancel();
    transport.blockPlay!.complete();
    await expectLater(
      pending,
      throwsA(
        isA<AppFailure>().having(
          (f) => f.kind,
          'kind',
          AppFailureKind.cancelled,
        ),
      ),
    );
  });

  test(
    'download extras preserve a dense segment within the file budget',
    () async {
      // Repeated DanmakuElem with a two-byte varint id and one-byte text.
      transport.danmaku = Uint8List.fromList([
        for (var id = 128; id < 7128; id++) ...[
          10,
          6,
          8,
          (id & 127) | 128,
          id >> 7,
          58,
          1,
          65,
        ],
      ]);
      final extras = await repository.extras(
        _item(),
        const DownloadSelection(),
        cancellation: RequestCancellation(),
      );
      expect(extras.comments, hasLength(7000));
      expect(extras.comments.last.id, '7127');
      expect(extras.warnings.where((w) => w.contains('弹幕')), isEmpty);
    },
  );

  test(
    'optional extras enforce track and cue limits and report failures',
    () async {
      transport.subtitleTracks = 17;
      final extras = await repository.extras(
        _item(coverUrl: 'https://example.com/cover.jpg'),
        const DownloadSelection(),
        cancellation: RequestCancellation(),
      );
      expect(extras.cover, isNull);
      expect(extras.subtitles, hasLength(15));
      expect(extras.comments, isEmpty);
      expect(extras.warnings.any((w) => w.contains('封面保存失败')), isTrue);
      expect(extras.warnings.any((w) => w.contains('16 条')), isTrue);
      expect(extras.warnings.any((w) => w.contains('字幕内容超过')), isTrue);
      expect(extras.warnings.any((w) => w.contains('弹幕获取失败')), isTrue);
      expect(extras.subtitles.first.cues.single.text, '字幕');
      expect(extras.subtitles.first.languageCode, 'ai-en');
      expect(extras.subtitles.first.type, 1);
      expect(extras.subtitles.first.aiType, 1);
    },
  );

  test(
    'restored task refetches cover metadata without saving its URL',
    () async {
      final extras = await repository.extras(
        _item(),
        const DownloadSelection(includeDanmaku: false, includeSubtitles: false),
        cancellation: RequestCancellation(),
      );
      expect(transport.videoDetailRequestCount, 1);
      expect(
        extras.warnings.any((message) => message.contains('封面保存失败')),
        isTrue,
      );
    },
  );
}

DownloadItem _item({
  String? episodeId,
  String coverUrl = '',
  String bvid = 'BV1xx411c7mD',
}) => DownloadItem(
  video: VideoSummary(
    id: VideoId(bvid),
    title: '片名',
    coverUrl: coverUrl,
    author: '作者',
    duration: const Duration(minutes: 3),
  ),
  part: const VideoPart(
    cid: '123',
    page: 1,
    title: '第一集',
    duration: Duration(minutes: 3),
  ),
  aid: '11',
  episodeId: episodeId,
);

final class _Transport implements ApiTransport {
  String signature = 'old-signature';
  String cdnHost = 'i0.hdslb.com';
  bool preview = false;
  int? forcedQuality;
  List<Map<String, Object?>> extraVideo = const [];
  bool extendedAudio = false;
  bool hasLosslessAudio = true;
  String? audioUrl;
  int playRequestCount = 0;
  int videoDetailRequestCount = 0;
  int subtitleTracks = 0;
  Uint8List danmaku = Uint8List.fromList([255]);
  Completer<void>? blockPlay;
  final playStarted = Completer<void>();

  @override
  Future<ApiHttpResponse> get(
    Uri uri, {
    required Map<String, String> headers,
    required Duration timeout,
    ApiCancellation? cancellation,
  }) async {
    if (uri.path == '/x/v2/dm/web/seg.so') {
      return ApiHttpResponse(200, danmaku, const {});
    }
    if (uri.path.contains('/playurl')) {
      playRequestCount++;
      if (!playStarted.isCompleted) playStarted.complete();
      await blockPlay?.future;
      final quality =
          forcedQuality ?? (uri.queryParameters['qn'] == '64' ? 64 : 80);
      final trackUrl = 'https://$cdnHost/media/stream.m4s?token=$signature';
      return _json({
        'code': 0,
        uri.path.startsWith('/pgc/') ? 'result' : 'data': {
          'code': 0,
          'is_preview': preview ? 1 : 0,
          'accept_quality': [80, 64],
          'dash': {
            'duration': 180,
            'video': [
              ...extraVideo,
              {
                'id': quality,
                'base_url': trackUrl,
                'backup_url': [
                  'https://backup.hdslb.com/media/stream.m4s?token=$signature',
                ],
                'codecs': 'avc1.640028',
                'bandwidth': 800000,
              },
              if (quality == 80)
                {
                  'id': 80,
                  'base_url': trackUrl,
                  'backup_url': [
                    'https://backup.hdslb.com/media/stream.m4s?token=$signature',
                  ],
                  'codecs': 'hev1.1.6.L120',
                  'bandwidth': 1000000,
                },
            ],
            'audio': [
              {
                'id': 30280,
                'base_url': audioUrl ?? trackUrl,
                'codecs': 'mp4a.40.2',
                'bandwidth': 128000,
              },
              {
                'id': 30280,
                'base_url': audioUrl ?? trackUrl,
                'codecs': 'mp4a.40.2',
                'bandwidth': 192000,
              },
              if (extendedAudio) ...[
                {
                  'id': 30216,
                  'base_url': trackUrl,
                  'codecs': 'mp4a.40.2',
                  'bandwidth': 64000,
                },
                {
                  'id': 30232,
                  'base_url': 'https://cdn.example/',
                  'codecs': 'mp4a.40.2',
                  'bandwidth': 132000,
                },
              ],
            ],
            if (extendedAudio) ...{
              if (hasLosslessAudio)
                'flac': {
                  'audio': {
                    'id': 30251,
                    'base_url': trackUrl,
                    'codecs': 'fLaC',
                    'bandwidth': 450000,
                  },
                },
              'dolby': {
                'audio': [
                  {
                    'id': 30250,
                    'base_url': trackUrl,
                    'codecs': 'ec-3',
                    'bandwidth': 300000,
                  },
                ],
              },
            },
          },
        },
      });
    }
    if (uri.path == '/x/web-interface/nav') {
      return _json({
        'code': -101,
        'data': {
          'wbi_img': {
            'img_url': 'https://i0.hdslb.com/bfs/wbi/${'a' * 32}.png',
            'sub_url': 'https://i0.hdslb.com/bfs/wbi/${'b' * 32}.png',
          },
        },
      });
    }
    if (uri.path == '/x/web-interface/view') {
      videoDetailRequestCount++;
      return _json({
        'code': 0,
        'data': {
          'aid': 11,
          'bvid': 'BV1xx411c7mD',
          'title': '片名',
          'pic': 'https://example.com/cover.jpg',
          'pages': [
            {'cid': 123, 'page': 1, 'part': '第一集', 'duration': 180},
          ],
        },
      });
    }
    if (uri.path == '/x/player/wbi/v2') {
      return _json({
        'code': 0,
        'data': {
          'subtitle': {
            'subtitles': [
              for (var i = 0; i < subtitleTracks; i++)
                {
                  'lan': i == 0 ? 'ai-en' : 'zh-CN',
                  'type': i == 0 ? 1 : 0,
                  'ai_type': i == 0 ? 1 : 0,
                  'lan_doc': '轨道 $i',
                  'subtitle_url': 'https://i0.hdslb.com/bfs/subtitle/$i.json',
                },
            ],
          },
        },
      });
    }
    if (uri.path.startsWith('/bfs/subtitle/')) {
      final number = int.parse(uri.pathSegments.last.split('.').first);
      return _json({
        'body': [
          {'from': 0, 'to': 2, 'content': number == 1 ? '超长' * 2500 : '字幕'},
        ],
      });
    }
    throw StateError('Unexpected request: $uri');
  }

  ApiHttpResponse _json(Map<String, Object?> body) => ApiHttpResponse(
    200,
    Uint8List.fromList(utf8.encode(jsonEncode(body))),
    const {},
  );
}
