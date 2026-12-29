import 'dart:async';
import 'dart:io';

import 'package:bili_player/bili_player.dart';
import 'package:bili_player/src/native_video_enhancements.dart';
import 'package:bili_player/src/switching_video_output.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const enabled = (
    superResolution: SuperResolution.efficiency,
    interpolation: true,
  );
  const clockOnly = (superResolution: SuperResolution.off, interpolation: true);
  const initial = {
    'glsl-shaders': 'previous',
    'display-fps-override': '0',
    'video-sync': 'audio',
    'interpolation': 'no',
  };

  test(
    'bundled shader chains preserve pass order and reference licensed assets',
    () {
      final lite = anime4kShaders(SuperResolution.efficiency);
      final quality = anime4kShaders(SuperResolution.quality);
      expect(lite.length, 7);
      expect(quality.length, 6);
      expect(lite[1], endsWith('Restore_CNN_M.glsl'));
      expect(lite[2], endsWith('Restore_CNN_S.glsl'));
      expect(quality[2], endsWith('Upscale_CNN_x2_VL.glsl'));
      expect(quality.last, endsWith('Upscale_CNN_x2_M.glsl'));
      expect(anime4kShaders(SuperResolution.off), isEmpty);
      for (final key in {...lite, ...quality}) {
        final file = File(key.substring('packages/bili_player/'.length));
        expect(file.readAsStringSync(), contains('//!HOOK'));
      }
    },
  );

  test(
    'size uses physical pixels, preserves aspect and limits texture growth',
    () {
      const hd = VideoDimensions(1280, 720);
      expect(
        enhancedVideoSize(hd, 1920, 1200),
        const VideoDimensions(1920, 1080),
      );
      expect(enhancedVideoSize(hd, 1536, 864), hd);
      expect(enhancedVideoSize(hd, 300, 300), hd);
      expect(
        enhancedVideoSize(const VideoDimensions(960, 960), 4000, 4000),
        const VideoDimensions(2880, 2880),
      );
      expect(enhancedVideoSize(hd, double.nan, 720), hd);
      expect(
        enhancedVideoSize(hd, 8192, 8192),
        const VideoDimensions(3840, 2160),
      );
      expect(
        enhancedVideoSize(const VideoDimensions(180, 320), 1440, 2560),
        const VideoDimensions(720, 1280),
      );
    },
  );

  test(
    'off is inert, switches preserve original options and clear independently',
    () async {
      final options = {...initial};
      final writes = <String>[];
      final effects = NativeVideoEnhancements(
        read: (k) => options[k] ?? '',
        write: (k, v) {
          writes.add(k);
          options[k] = v;
        },
        resolveShaders: (mode) => mode.name,
        windowsRefreshRate: () async => 60,
      );
      addTearDown(effects.reset);
      effects.apply(noVideoEnhancements);
      expect(writes, isEmpty);
      effects.apply(enabled);
      await Future<void>.delayed(Duration.zero);
      expect(options['interpolation'], 'yes');
      expect(options['video-sync'], 'display-resample');
      expect(options['display-fps-override'], '60.0');
      expect(options['glsl-shaders'], 'efficiency');
      effects.apply(enabled);
      expect(writes, hasLength(4));
      effects.apply((
        superResolution: SuperResolution.quality,
        interpolation: false,
      ));
      expect(options, {...initial, 'glsl-shaders': 'quality'});
      effects.reset();
      expect(options, initial);
    },
  );

  test(
    'late monitor response cannot enable interpolation on the next source',
    () async {
      final query = Completer<double?>();
      final options = {...initial};
      final effects = NativeVideoEnhancements(
        read: (k) => options[k] ?? '',
        write: (k, v) => options[k] = v,
        windowsRefreshRate: () => query.future,
      );
      effects.apply(clockOnly);
      effects.reset();
      query.complete(120);
      await Future<void>.delayed(Duration.zero);
      expect(options, initial);
    },
  );

  test('hardware audio passthrough never requests resampling', () {
    for (final encoded in [
      {'audio-out-params/format': 'spdif-eac3'},
      {'current-ao': 'apple-joc'},
    ]) {
      final options = {...initial, 'display-fps': '60', ...encoded};
      final effects = NativeVideoEnhancements(
        read: (key) => options[key] ?? '',
        write: (key, value) => fail('Unexpected $key=$value'),
      );
      effects.apply(clockOnly);
      effects.reset();
    }
  });

  test('unknown clock and missing shader never alter playback', () {
    final options = {...initial};
    final effects = NativeVideoEnhancements(
      read: (k) => options[k] ?? '',
      write: (k, v) => options[k] = v,
      resolveShaders: (_) => throw const FormatException('missing shader'),
    );
    effects.apply(enabled);
    expect(effects.mode, SuperResolution.off);
    expect(options, initial);
    effects.reset();
  });

  test(
    'a rejected interpolation option restores the clock, keeping shaders',
    () async {
      final options = {...initial};
      final effects = NativeVideoEnhancements(
        read: (k) => options[k] ?? '',
        write: (k, v) {
          if (k == 'interpolation' && v == 'yes') {
            throw StateError('unsupported');
          }
          options[k] = v;
        },
        resolveShaders: (mode) => mode.name,
        windowsRefreshRate: () async => 120,
      );
      addTearDown(effects.reset);
      effects.apply(enabled);
      await Future<void>.delayed(Duration.zero);
      expect(options, {...initial, 'glsl-shaders': 'efficiency'});
      effects.reset();
      expect(options, initial);
    },
  );

  test(
    'surface ownership survives backend replacement and ignores old owners',
    () {
      final output = SwitchingVideoOutput();
      final first = _Output(), second = _Output();
      final inline = Object(), fullscreen = Object();
      output.attach(inline);
      output.setEnhancements(inline, enabled);
      output.bind(first);
      expect(first.options, enabled);
      output.bind(second);
      expect(first.options, noVideoEnhancements);
      expect(second.options, enabled);
      output.attach(fullscreen);
      output.setEnhancements(fullscreen, clockOnly);
      output.setEnhancements(inline, enabled);
      output.detach(inline);
      expect(second.options, clockOnly);
      output.dispose();
      expect(second.options, noVideoEnhancements);
    },
  );
}

class _Output implements VideoOutput, EnhancedVideoOutput {
  VideoEnhancements options = noVideoEnhancements;
  @override
  void attach(Object owner) {}
  @override
  void detach(Object owner) => options = noVideoEnhancements;
  @override
  void setEnhancements(Object owner, VideoEnhancements value) =>
      options = value;
  @override
  void updateViewport(
    Object owner, {
    required double logicalWidth,
    required double logicalHeight,
    required double devicePixelRatio,
  }) {}
}
