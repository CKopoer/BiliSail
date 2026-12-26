import 'package:bilisail/domain/media_cdn.dart';
import 'package:bilisail/features/playback/application/vod_route_health.dart';
import 'package:bilisail/features/playback/domain/playback_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final video = Uri.parse('https://v.example/stream?sign=one');
  final audio = Uri.parse('https://a.example/audio?sign=one');
  final backup = audio.replace(host: 'backup.example');
  final media = PlaybackMedia(
    video: PlaybackTrack(urls: [video], codec: 'avc1', bandwidth: 1000),
    audio: PlaybackTrack(
      urls: [audio, audio, backup],
      codec: 'aac',
      bandwidth: 100,
    ),
    quality: 80,
    qualities: const [80],
    duration: const Duration(minutes: 2),
    headers: const {},
  );

  test(
    'unequal directed backups keep the other track compatible during recovery',
    () {
      final primary = Uri.https(
        'upos-sz-mirrorali.bilivideo.com',
        '/upgcxcode/v.m4s',
      );
      final secondary = primary.replace(host: 'upos-sz-mirrorhw.bilivideo.com');
      final sound = primary.replace(path: '/upgcxcode/a.m4s');
      PlaybackTrack track(List<Uri> urls) => PlaybackTrack.online(
        urls: urls,
        preference: const DirectedTrafficCdn(),
        codec: 'avc1',
        bandwidth: 100,
      );
      final source = PlaybackMedia(
        video: track([primary, secondary]),
        audio: track([sound]),
        quality: 80,
        qualities: const [80],
        duration: const Duration(minutes: 2),
        headers: const {},
      );
      final routes = vodRoutes(source, audioOnly: false);
      expect(routes.first.video?.queryParameters['url'], primary.toString());
      expect(routes[1].video?.queryParameters['url'], secondary.toString());
      expect(routes[1].audio, routes.first.audio);
      expect(usesOrdinaryFallback(source, routes[1]), isFalse);
      expect(routes[2], (video: primary, audio: sound));
      expect(usesOrdinaryFallback(source, routes[2]), isTrue);
      final retry = vodRoutes(
        source,
        audioOnly: false,
        failedRoute: routes.first,
      );
      expect(
        selectVodRoute(
          retry,
          media: source,
          health: null,
          scope: 'guest',
          epoch: 0,
          network: null,
          exclude: routes.first,
        ),
        routes[1],
      );
      expect(vodRoutes(source, audioOnly: true), [
        (video: null, audio: routes.first.audio),
        (video: null, audio: sound),
      ]);
    },
  );

  test('checks the wall-clock deadline on either active track only', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1800000000000);
    Uri track(String deadline) =>
        Uri.parse('https://example.test/v?deadline=$deadline');
    final valid = track('1800000061');
    expect(
      vodRouteNeedsRefresh((video: valid, audio: track('1800000060')), now),
      isTrue,
    );
    expect(
      vodRouteNeedsRefresh((video: track('1799999999'), audio: valid), now),
      isTrue,
    );
    expect(vodRouteNeedsRefresh((video: null, audio: valid), now), isFalse);
    expect(
      vodRouteNeedsRefresh((video: valid, audio: track('bad')), now),
      isFalse,
    );
  });

  test(
    'audio-only backup retains the sole video URI and deduplicates the pair',
    () {
      expect(vodRoutes(media, audioOnly: false), [
        (video: video, audio: audio),
        (video: video, audio: backup),
      ]);
      expect(vodRoutes(media, audioOnly: true), [
        (video: null, audio: audio),
        (video: null, audio: backup),
      ]);
    },
  );

  test(
    'only the observed pair is demoted for its account, epoch and network',
    () {
      final health = VodRouteHealth(readNetwork: () async => 8);
      final routes = vodRoutes(media, audioOnly: false);
      health.recovered('guest', 1, 8, routes.first, routes.last);
      final signed = [
        for (final route in routes)
          (
            video: video.replace(query: 'sign=two'),
            audio: route.audio?.replace(query: 'sign=two'),
          ),
      ];
      for (final (scope, epoch, network, index) in [
        ('guest', 1, 8, 1),
        ('guest', 2, 8, 0),
        ('other', 1, 8, 0),
        ('guest', 1, null, 0),
      ]) {
        expect(
          health.select(signed, scope: scope, epoch: epoch, network: network),
          signed[index],
        );
      }
      final differentAudio = (
        video: video,
        audio: audio.replace(host: 'another.example'),
      );
      expect(
        health.select(
          [differentAudio, ...signed],
          scope: 'guest',
          epoch: 1,
          network: 8,
        ),
        differentAudio,
      );
      expect(
        health.select(
          signed,
          scope: 'guest',
          epoch: 1,
          network: 8,
          exclude: signed.last,
        ),
        signed.first,
      );
    },
  );
}
