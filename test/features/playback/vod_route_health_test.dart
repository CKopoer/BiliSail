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
