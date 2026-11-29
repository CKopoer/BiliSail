import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

Future<void> advancing(NativePlayer native, String driver) async {
  double? first;
  for (var i = 0; i < 100; i++) {
    final ao = await native.getProperty('current-ao');
    final time = double.tryParse(await native.getProperty('time-pos'));
    if (ao == driver && time != null) {
      first ??= time;
      if (time > first + .2) return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  throw StateError('$driver did not advance, current AO ${await native.getProperty("current-ao")}');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SizedBox.shrink());
  MediaKit.ensureInitialized();
  try {
    final file = File('${Directory.systemTemp.path}/audio-route.m4a');
    if (!await file.exists()) throw StateError('Missing local AAC fixture at ${file.path}');
    for (final ao in ['aaudio', 'opensles', 'audiotrack']) {
      final player = Player();
      try {
        final native = player.platform as NativePlayer;
        await native.setProperty('ao', ao);
        await player.open(Media(file.uri.toString()));
        await advancing(native, ao);
        await native.command(['ao-reload']);
        await advancing(native, ao);
        await player.pause();
        await native.command(['ao-reload']);
        await player.play();
        await advancing(native, ao);
        print('AUDIO_ROUTE_OK $ao');
      } finally {
        await player.dispose();
      }
    }
    print('ANDROID_AUDIO_ROUTE_PASSED');
  } catch (e, stack) {
    print('ANDROID_AUDIO_ROUTE_FAILED $e\n$stack');
  }
}
