import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart' as mk;

import 'native_playback_policy.dart';

/// SDK commands and bounded metadata/configuration access for this adapter.
/// Regular playback progress uses SDK events rather than polling this adapter.
extension NativePlayerProperties on mk.Player {
  mk.NativePlayer get native => platform as mk.NativePlayer;
  int get nativeHandle => native.ctx.address;

  Future<void> setPropertyAsync(String name, String value) =>
      native.setProperty(name, value);

  Future<String> getPropertyAsync(String name) => native.getProperty(name);

  Future<Uint8List?> captureSdrFrame({required bool hdrSource}) {
    // Give gpu-next an sRGB screenshot target without changing the display.
    if (hdrSource) setProperty('screenshot-tag-colorspace', 'no');
    return screenshot(includeLibassSubtitles: false);
  }

  void setProperty(String name, String value) {
    final player = native;
    if (player.disposed) throw StateError('Native player is disposed.');
    final key = name.toNativeUtf8();
    final data = value.toNativeUtf8();
    try {
      final result = player.mpv.mpv_set_property_string(
        player.ctx,
        key.cast(),
        data.cast(),
      );
      if (result < 0) {
        throw StateError('Native property $name failed ($result).');
      }
    } finally {
      calloc.free(key);
      calloc.free(data);
    }
  }

  /// mpv restores file-local options when the playlist entry ends.
  Future<void> Function() registerFileOptions(
    Map<String, String> options, {
    Map<String, String> optional = const {},
    bool Function()? isCurrent,
    void Function(Object error)? onFailure,
  }) {
    Future<void> onLoad() async {
      if (isCurrent?.call() == false) return;
      try {
        for (final entry in options.entries) {
          setProperty('file-local-options/${entry.key}', entry.value);
        }
        for (final entry in optional.entries) {
          try {
            setProperty('file-local-options/${entry.key}', entry.value);
          } on StateError {
            // An older SDK can still open the file with the texture renderer.
            break;
          }
        }
      } on Object catch (error) {
        if (onFailure == null) rethrow;
        onFailure(error);
      }
    }

    native.onLoadHooks.add(onLoad);
    return onLoad;
  }

  String getProperty(String name) {
    final player = native;
    if (player.disposed) throw StateError('Native player is disposed.');
    final key = name.toNativeUtf8();
    try {
      final data = player.mpv.mpv_get_property_string(player.ctx, key.cast());
      if (data == nullptr) return '';
      try {
        return data.cast<Utf8>().toDartString();
      } finally {
        player.mpv.mpv_free(data.cast());
      }
    } finally {
      calloc.free(key);
    }
  }
}

Future<mk.Player> createNativePlayer({int? experimentalAudioAutosync}) async {
  mk.MediaKit.ensureInitialized();
  final player = mk.Player(
    configuration: const mk.PlayerConfiguration(logLevel: mk.MPVLogLevel.warn),
  );
  try {
    await player.handle;
    await configureNativePlaybackPolicy(
      isAndroid: Platform.isAndroid,
      isMacOS: Platform.isMacOS,
      write: player.setPropertyAsync,
      read: player.getPropertyAsync,
      isCurrent: () => !player.native.disposed,
      timeout: const Duration(seconds: 3),
      experimentalAutosync: experimentalAudioAutosync,
    );
    return player;
  } on Object {
    await player.dispose();
    rethrow;
  }
}
