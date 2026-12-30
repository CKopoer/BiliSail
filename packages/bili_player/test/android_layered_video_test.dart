import 'dart:async';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/android_layered_video.dart';
import 'package:bili_player/src/media_kit_backend.dart';
import 'package:bili_player/src/playback_backend.dart';
import 'package:bili_player/src/validated_source.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = AndroidLayeredVideo.channel;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('only renderer failures retry the same HDR representation', () async {
    MediaTrack track(String codec) => MediaTrack(
      uri: Uri.parse('https://example.org/$codec'),
      codec: codec,
      isHdr: codec == 'hev1',
      requestPolicy: MediaRequestPolicy(),
    );
    final plan = ValidatedSource.validate(
      DashPairSource(video: track('hev1'), audio: track('mp4a')),
      const OpenOptions(
        androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
      ),
      7,
    );
    for (final kind in [
      PlayerFailureKind.unsupportedVideoColor,
      PlayerFailureKind.networkOpen,
      PlayerFailureKind.networkRead,
      PlayerFailureKind.networkRejected,
      PlayerFailureKind.audioOutput,
    ]) {
      final failure = PlayerFailure(kind, 'test failure', 7);
      final parent = PlaybackOperation(7, const Duration(seconds: 30));
      final backend = MediaKitBackend(
        snapshot: () =>
            const PlaybackSnapshot(phase: PlaybackPhase.opening, generation: 7),
        createPlayer: () async => throw failure,
      );
      final trial = backend.tryDirectHdr(plan, parent);
      if (kind == PlayerFailureKind.unsupportedVideoColor) {
        expect(await trial, isNull);
      } else {
        await expectLater(trial, throwsA(same(failure)));
      }
      expect(parent.isCancelled, isFalse);
      await backend.dispose();
    }
  });

  test(
    'rendered HDR readback uses the native size or delegates to mpv',
    () async {
      const size = VideoDimensions(3840, 2160);
      expect(await AndroidLayeredVideo.captureRenderedHdr(7, size), isNull);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'captureRenderedHdr');
        expect(call.arguments, {'id': 7, 'width': 3840, 'height': 2160});
        throw PlatformException(code: 'missing_buffer');
      });
      expect(await AndroidLayeredVideo.captureRenderedHdr(7, size), isNull);
    },
  );

  test('layered HEVC HDR keeps the gpu-next fallback and Dolby routes', () {
    MediaTrack video({
      bool hdr = true,
      bool vision = false,
      bool local = true,
      String codec = 'hev1.2.4.L153',
    }) => MediaTrack(
      uri: local ? Uri.file('/v.mp4') : Uri.parse('https://example.org/v'),
      codec: codec,
      isHdr: hdr,
      isDolbyVision: vision,
      requestPolicy: MediaRequestPolicy(),
    );
    const layered = OpenOptions(
      androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
    );
    ValidatedSource pair(
      MediaTrack v, {
      String codec = 'mp4a.40.2',
      OpenOptions options = layered,
    }) => ValidatedSource.validate(
      DashPairSource(
        video: v,
        audio: MediaTrack(
          uri: Uri.file('/a.m4a'),
          codec: codec,
          requestPolicy: MediaRequestPolicy(),
        ),
      ),
      options,
      1,
    );
    final trial = pair(video());
    expect(trial.canDirectAndroidHdr, isTrue);
    expect(trial.canProbeAndroidHdr, isTrue);
    final online = pair(video(local: false, codec: 'hvc1.2.4.L153'));
    expect(online.canDirectAndroidHdr, isTrue);
    expect(online.canProbeAndroidHdr, isFalse);
    expect(
      online.options.androidVideoOutput,
      AndroidVideoOutputMode.renderedTexture,
    );
    expect(
      trial.options.androidVideoOutput,
      AndroidVideoOutputMode.renderedTexture,
    );
    for (final plan in [
      pair(video(hdr: false)),
      pair(video(vision: true)),
      pair(video(codec: 'av01')),
      pair(video(), codec: 'audio/eac3-joc'),
      ValidatedSource.validate(
        DashPairSource(
          video: video(),
          audio: null,
          isIntentionallySilent: true,
        ),
        layered,
        1,
      ),
      pair(
        video(),
        options: const OpenOptions(
          preload: true,
          androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
        ),
      ),
      pair(video(), codec: 'ec-3'),
      pair(video(), options: const OpenOptions()),
      pair(
        video(),
        options: const OpenOptions(
          videoDecoding: VideoDecodingMode.software,
          androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
        ),
      ),
      ValidatedSource.validate(ProgressiveSource(video()), layered, 1),
    ]) {
      expect(plan.canDirectAndroidHdr, isFalse);
      expect(plan.canProbeAndroidHdr, isFalse);
    }
  });

  test(
    'rejected HDR capability check cannot bind the SDR decoder surface',
    () async {
      final target = AndroidLayeredVideo();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      expect(
        await target.bind(
          (_, _) async => fail('mpv changed'),
          'video/hevc',
          hdr: true,
        ),
        isFalse,
      );
      await target.release();
      expect(calls, ['createDirectHdr']);
    },
  );

  test('only automatic SDR VOD pairs can bind the direct mpv decoder', () {
    MediaTrack media(String codec, {bool hdr = false, bool vision = false}) =>
        MediaTrack(
          uri: Uri.parse('https://example.com/file'),
          requestPolicy: MediaRequestPolicy(),
          codec: codec,
          isHdr: hdr,
          isDolbyVision: vision,
        );
    const layered = AndroidVideoOutputMode.layeredSurface;
    const compatible = AndroidVideoOutputMode.renderedTexture;
    AndroidVideoOutputMode output(
      ResolvedMediaSource source, {
      bool soft = false,
      bool preload = false,
    }) => ValidatedSource.validate(
      source,
      OpenOptions(
        androidVideoOutput: layered,
        volume: source is DashVideoSource ? 0 : 100,
        preload: preload,
        videoDecoding: soft
            ? VideoDecodingMode.software
            : VideoDecodingMode.automatic,
      ),
      1,
    ).options.androidVideoOutput;
    final video = media('avc1.640028');
    final audio = media('mp4a');
    final sdr = DashPairSource(video: video, audio: audio);
    expect(output(sdr), layered);
    expect(output(sdr, soft: true), compatible);
    expect(output(sdr, preload: true), compatible);
    for (final source in [
      DashVideoSource(video),
      ProgressiveSource(video),
      ManifestSource(video, isLive: true),
      DashPairSource(video: media('hev1', hdr: true), audio: audio),
      DashPairSource(video: media('hvc1', vision: true), audio: audio),
      DashPairSource(video: media('dvhe.05.06'), audio: audio),
      DashPairSource(video: media('unknown'), audio: audio),
      DashPairSource(video: video, audio: media('audio/eac3-joc')),
    ]) {
      expect(output(source), compatible);
    }
  });

  test('HDR and Dolby retain their producer when requesting an underlay', () {
    MediaTrack track(String codec, {bool hdr = false, bool vision = false}) =>
        MediaTrack(
          uri: Uri.file('/local/test.mp4'),
          requestPolicy: MediaRequestPolicy(),
          codec: codec,
          isHdr: hdr,
          isDolbyVision: vision,
        );
    const layered = OpenOptions(
      androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
    );
    final hdr = track('hev1', hdr: true);
    final vision = track('dvhe', vision: true);
    for (final source in [
      DashPairSource(video: hdr, audio: track('mp4a')),
      DashPairSource(video: vision, audio: track('ec-3')),
      DashPairSource(video: track('avc1'), audio: track('audio/eac3-joc')),
      ProgressiveSource(vision),
    ]) {
      final plan = ValidatedSource.validate(source, layered, 1);
      expect(plan.preferAndroidUnderlay, isTrue);
      expect(
        plan.options.androidVideoOutput,
        AndroidVideoOutputMode.renderedTexture,
      );
      expect(
        ValidatedSource.validate(
          source,
          const OpenOptions(),
          2,
        ).preferAndroidUnderlay,
        isFalse,
      );
    }
    for (final source in [
      ProgressiveSource(hdr, isLive: true),
      ProgressiveSource(track('ec-3'), isAudioOnly: true),
    ]) {
      expect(
        ValidatedSource.validate(source, layered, 1).preferAndroidUnderlay,
        isFalse,
      );
    }
    for (final options in [
      const OpenOptions(
        androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
        preload: true,
      ),
      const OpenOptions(
        androidVideoOutput: AndroidVideoOutputMode.layeredSurface,
        videoDecoding: VideoDecodingMode.software,
      ),
    ]) {
      expect(
        ValidatedSource.validate(
          ProgressiveSource(hdr),
          options,
          1,
        ).preferAndroidUnderlay,
        isFalse,
      );
    }
  });

  test('missing or failed placement support keeps the existing host', () async {
    expect(await AndroidLayeredVideo.requestUnderlay(42), isFalse);
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'unavailable');
    });
    expect(await AndroidLayeredVideo.requestUnderlay(42), isFalse);
  });

  test('missing native support leaves mpv untouched', () async {
    final target = AndroidLayeredVideo();
    expect(
      await target.bind((_, _) async => fail('mpv changed'), 'video/avc'),
      isFalse,
    );
    await target.release();
  });

  test(
    'a cancelled native allocation only releases its own reference',
    () async {
      final result = Completer<int>();
      final released = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'createDirect') return result.future;
        released.add(call.arguments);
        return null;
      });
      final target = AndroidLayeredVideo();
      final binding = target.bind(
        (_, _) async => fail('mpv changed'),
        'video/avc',
      );
      await target.release();
      result.complete(27);
      expect(await binding, isFalse);
      expect(released, [27]);
    },
  );

  testWidgets(
    'physical bounds follow retained transforms and release only their own viewport',
    (tester) async {
      tester.view.physicalSize = const Size(2400, 1080);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final placements = <Map<Object?, Object?>>[];
      final releases = <int>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'createDirect') return 43;
        if (call.method == 'placeDirect') {
          placements.add(call.arguments as Map<Object?, Object?>);
        }
        if (call.method == 'release') releases.add(call.arguments as int);
        return null;
      });
      final target = AndroidLayeredVideo();
      expect(await target.bind((_, _) async {}, 'video/avc'), isTrue);
      target.dimensions.value = const VideoDimensions(3840, 2160);
      final picture = target.build();
      Widget page(double scale, {bool fullscreen = false}) => Stack(
        textDirection: TextDirection.ltr,
        fit: StackFit.expand,
        children: [
          Transform.scale(scale: scale, child: picture),
          if (fullscreen) target.build(),
        ],
      );
      await tester.pumpWidget(page(1));
      await tester.pump();
      expect(placements.single['bounds'], [240, 0, 2160, 1080]);
      expect(find.byType(PlatformViewLink), findsNothing);
      await tester.pumpWidget(page(1.5));
      expect(placements.last['bounds'], [-240, -270, 2640, 1350]);
      await tester.pumpWidget(page(1.5, fullscreen: true));
      expect(placements.last['bounds'], [240, 0, 2160, 1080]);
      final fullOwner = placements.last['owner'];
      expect(fullOwner, isNot(placements.first['owner']));
      await tester.pumpWidget(page(1.5));
      expect(placements.last['owner'], fullOwner);
      expect(placements.last['bounds'], isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(placements.last['owner'], placements.first['owner']);
      expect(placements.last['bounds'], isNull);
      expect(releases, isEmpty);
      await target.release();
      await target.release();
      expect(releases, [43]);
    },
  );
}
