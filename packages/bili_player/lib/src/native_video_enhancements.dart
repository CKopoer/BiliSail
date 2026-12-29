import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../video_enhancements.dart';
import 'player_contract.dart';

/// The first CNN upscale pass only runs when both axes exceed 1.2x.
/// Bound the destination separately from the decoded picture and Flutter UI.
VideoDimensions enhancedVideoSize(
  VideoDimensions source,
  double physicalWidth,
  double physicalHeight,
) {
  if (source.width < 2 ||
      source.height < 2 ||
      !physicalWidth.isFinite ||
      !physicalHeight.isFinite) {
    return source;
  }
  final maxAreaScale = math.sqrt(3840 * 2160 / (source.width * source.height));
  final scale = math.min(
    math.min(physicalWidth / source.width, physicalHeight / source.height),
    math.min(
      math.min(4.0, maxAreaScale),
      3840 / math.max(source.width, source.height),
    ),
  );
  if (scale <= 1.2) return source;
  return VideoDimensions(
    (source.width * scale).round(),
    (source.height * scale).round(),
  );
}

List<String> anime4kShaders(SuperResolution mode) {
  if (mode == SuperResolution.off) return const [];
  final lite = mode == SuperResolution.efficiency;
  final model = lite ? 'M' : 'VL';
  return [
        'Clamp_Highlights',
        'Restore_CNN_$model',
        if (lite) 'Restore_CNN_S',
        'Upscale_CNN_x2_$model',
        'AutoDownscalePre_x2',
        'AutoDownscalePre_x4',
        'Upscale_CNN_x2_${lite ? 'S' : 'M'}',
      ]
      .map((name) => 'packages/bili_player/assets/anime4k/Anime4K_$name.glsl')
      .toList();
}

String resolveAnime4kShaders(SuperResolution mode) {
  final separator = Platform.isWindows ? ';' : ':';
  return anime4kShaders(mode)
      .map((key) {
        final path = mk.Media.normalizeURI('asset:///$key');
        if (path.contains(separator)) {
          throw const FormatException('Shader path separator');
        }
        return path;
      })
      .join(separator);
}

/// A surface owns only the options it changes. Restore the actual post-plugin
/// values (not startup defaults) on detach, disable and backend reuse.
final class NativeVideoEnhancements {
  NativeVideoEnhancements({
    required this.read,
    required this.write,
    this.resolveShaders = resolveAnime4kShaders,
    this.windowsRefreshRate,
  });

  final String Function(String) read;
  final void Function(String, String) write;
  final String Function(SuperResolution) resolveShaders;
  final Future<double?> Function()? windowsRefreshRate;
  SuperResolution _mode = SuperResolution.off;
  SuperResolution get mode => _mode;
  String? _originalShaders;
  final _clock = <String, String>{};
  Timer? _displayTimer;
  int _revision = 0;
  bool _interpolationRequested = false;
  double? _refreshRate;

  void apply(VideoEnhancements options) {
    final mode = options.superResolution;
    if (mode != _mode) {
      try {
        if (mode == SuperResolution.off) {
          _restoreShaders();
        } else {
          final paths = resolveShaders(mode);
          _originalShaders ??= read('glsl-shaders');
          write('glsl-shaders', paths);
          if (read('glsl-shaders') != paths) {
            throw StateError('Shader list rejected');
          }
          _mode = mode;
        }
      } on Object catch (error) {
        _restoreShaders();
        debugPrint('Video shaders unavailable: ${error.runtimeType}');
      }
    }
    if (_interpolationRequested == options.interpolation) return;
    _interpolationRequested = options.interpolation;
    final revision = ++_revision;
    _displayTimer?.cancel();
    _displayTimer = null;
    if (!options.interpolation) {
      _restoreClock();
      return;
    }
    unawaited(_syncDisplay(revision));
    if (windowsRefreshRate != null) {
      // Crossing monitors need not change the Flutter layout or pixel ratio.
      _displayTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        unawaited(_syncDisplay(revision));
      });
    }
  }

  Future<void> _syncDisplay(int revision) async {
    try {
      final query = windowsRefreshRate;
      final fps = query == null
          ? double.tryParse(read('display-fps'))
          : await query().timeout(const Duration(seconds: 1));
      if (revision != _revision) return;
      if (fps == null ||
          !fps.isFinite ||
          fps < 24 ||
          fps > 360 ||
          read('audio-params/format').startsWith('spdif') ||
          read('audio-out-params/format').startsWith('spdif') ||
          read('current-ao') == 'apple-joc') {
        _restoreClock();
        return;
      }
      if (_refreshRate == fps) return;
      _restoreClock();
      // A libmpv texture has no swapchain clock. Only supply an override
      // where our native renderer also paces callbacks at that same rate.
      if (query != null) _setClock('display-fps-override', fps.toString());
      _setClock('video-sync', 'display-resample');
      _setClock('interpolation', 'yes');
      _refreshRate = fps;
    } on Object catch (error) {
      if (revision != _revision) return;
      _restoreClock();
      _displayTimer?.cancel();
      debugPrint('Video interpolation unavailable: ${error.runtimeType}');
    }
  }

  void _setClock(String name, String value) {
    final original = read(name);
    if (original.isEmpty) throw StateError('Missing $name');
    if (original == value) return;
    _clock[name] = original;
    write(name, value);
  }

  void _restore(String name, String value) {
    try {
      write(name, value);
    } on StateError catch (error) {
      debugPrint('Video option restore failed for $name: ${error.runtimeType}');
    }
  }

  void _restoreShaders() {
    if (_originalShaders case final value?) _restore('glsl-shaders', value);
    _originalShaders = null;
    _mode = SuperResolution.off;
  }

  void _restoreClock() {
    for (final entry in _clock.entries.toList().reversed) {
      _restore(entry.key, entry.value);
    }
    _clock.clear();
    _refreshRate = null;
  }

  void reset() => apply(noVideoEnhancements);
}
