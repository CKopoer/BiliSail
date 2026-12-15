import 'dart:io';
import 'dart:ui' as ui;

import 'package:bili_player/src/native_player_properties.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' as mk;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final library = Platform.environment['BILI_TEST_NATIVE_MPV'];
  final directory = Platform.environment['BILI_TEST_MEDIA_DIR'];
  test(
    'native screenshot preserves the paused color bars at source resolution',
    () async {
      mk.MediaKit.ensureInitialized(libmpv: library);
      final player = await createNativePlayer();
      addTearDown(player.dispose);
      // Use a headless output and explicitly enable the video track, as a
      // VideoController would on the device.
      await player.setPropertyAsync('ao', 'null');
      await player.setPropertyAsync('vo', 'null');
      await player.setPropertyAsync('vid', 'auto');
      final ready = player.stream.position.firstWhere(
        (p) => p.inMilliseconds > 100,
      );
      await player.open(mk.Media(File('$directory/video.mp4').uri.toString()));
      await ready.timeout(const Duration(seconds: 10));
      await player.pause();
      final bytes = await player
          .screenshot(includeLibassSubtitles: false)
          .timeout(const Duration(seconds: 3));
      expect(bytes, isNotNull);
      expect(bytes!.take(3), [255, 216, 255]);
      final codec = await ui.instantiateImageCodec(bytes);
      addTearDown(codec.dispose);
      final frame = await codec.getNextFrame();
      addTearDown(frame.image.dispose);
      expect((frame.image.width, frame.image.height), (320, 180));
      final pixels = await frame.image.toByteData();
      expect(pixels!.buffer.asUint8List().toSet().length, greaterThan(40));
      expect(player.state.playing, isFalse);
    },
    skip: library == null || directory == null
        ? 'Set BILI_TEST_NATIVE_MPV and BILI_TEST_MEDIA_DIR'
        : false,
  );
}
