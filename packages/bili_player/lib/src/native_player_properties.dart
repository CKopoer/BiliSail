import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:media_kit/generated/libmpv/bindings.dart' as mpv;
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
    writeNativeString(player.mpv, player.ctx, name, value);
  }

  /// mpv restores file-local options when the playlist entry ends.
  Future<void> Function() registerFileOptions(
    Map<String, String> options, {
    bool Function()? isCurrent,
    void Function(Object error)? onFailure,
  }) {
    Future<void> onLoad() async {
      if (isCurrent?.call() == false) return;
      try {
        for (final entry in options.entries) {
          setProperty('file-local-options/${entry.key}', entry.value);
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
    return readNativeString(player.mpv, player.ctx, name);
  }
}

void writeNativeString(
  mpv.MPV api,
  Pointer<mpv.mpv_handle> handle,
  String name,
  String value,
) {
  final key = name.toNativeUtf8();
  final data = value.toNativeUtf8();
  try {
    final result = api.mpv_set_property_string(handle, key.cast(), data.cast());
    if (result < 0) throw StateError('Native property $name failed ($result).');
  } finally {
    calloc.free(key);
    calloc.free(data);
  }
}

String readNativeString(
  mpv.MPV api,
  Pointer<mpv.mpv_handle> handle,
  String name,
) {
  final key = name.toNativeUtf8();
  try {
    final data = api.mpv_get_property_string(handle, key.cast());
    if (data == nullptr) return '';
    try {
      return data.cast<Utf8>().toDartString();
    } finally {
      api.mpv_free(data.cast());
    }
  } finally {
    calloc.free(key);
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
