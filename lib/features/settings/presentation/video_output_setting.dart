import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/settings_group.dart';
import '../domain/app_settings.dart';

/// Both settings screens edit the same output preference for this platform.
class VideoOutputSetting extends StatelessWidget {
  const VideoOutputSetting({
    super.key,
    required this.settings,
    required this.onAndroidChanged,
    required this.onNativeLayerChanged,
  });

  final AppSettings settings;
  final ValueChanged<AndroidVideoOutputPreference> onAndroidChanged;
  final ValueChanged<bool> onNativeLayerChanged;

  static const androidLabels = {
    AndroidVideoOutputPreference.renderedTexture: '兼容渲染',
    AndroidVideoOutputPreference.directTexture: '解码直出纹理（实验）',
    AndroidVideoOutputPreference.layeredSurface: '原生独立分层（默认）',
  };
  static const nativeLabels = {false: '兼容渲染', true: '原生独立分层（默认）'};

  static bool get supported => switch (defaultTargetPlatform) {
    TargetPlatform.android ||
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.windows ||
    TargetPlatform.linux => true,
    TargetPlatform.fuchsia => false,
  };
  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static String get title => _android ? 'Android 视频输出' : '视频输出';

  static String? preview(AppSettings settings) {
    if (!supported) return null;
    if (settings.videoDecoding == VideoDecodingPreference.software) {
      return '兼容渲染（软件解码）';
    }
    return _android
        ? androidLabels[settings.androidVideoOutput]
        : nativeLabels[settings.nativeVideoLayer];
  }

  @override
  Widget build(BuildContext context) {
    final enabled = settings.videoDecoding == VideoDecodingPreference.automatic;
    return _android
        ? SettingChoice(
            title: title,
            value: settings.androidVideoOutput,
            choices: androidLabels,
            onChanged: enabled ? onAndroidChanged : null,
          )
        : SettingChoice(
            title: title,
            value: settings.nativeVideoLayer,
            choices: nativeLabels,
            onChanged: enabled ? onNativeLayerChanged : null,
          );
  }
}
