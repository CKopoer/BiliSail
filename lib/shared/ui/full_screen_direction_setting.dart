import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/window_size_policy.dart';
import '../../core/presentation/television_scope.dart';
import '../../domain/app_orientation.dart';
import 'settings_group.dart';

class FullScreenDirectionSetting extends StatelessWidget {
  const FullScreenDirectionSetting({
    super.key,
    required this.value,
    required this.onChanged,
    this.globalDirection,
  });

  final FullScreenDirection value;
  final ValueChanged<FullScreenDirection> onChanged;

  /// In the player, the first option removes the temporary override.
  final FullScreenDirection? globalDirection;

  static bool isSupported(BuildContext context) =>
      WindowSizePolicy.isMobile(defaultTargetPlatform) &&
      !TelevisionScope.active(context) &&
      TelevisionScope.maybeOf(context)?.televisionDisplay != true;

  static const labels = {
    FullScreenDirection.automatic: '自动',
    FullScreenDirection.video: '按视频方向',
    FullScreenDirection.followApp: '不改变当前方向',
    FullScreenDirection.landscape: '横屏',
    FullScreenDirection.portrait: '竖屏',
  };

  @override
  Widget build(BuildContext context) {
    final temporary = globalDirection != null;
    return SettingChoice(
      title: temporary ? '本次全屏方向' : '全屏方向',
      menu: true,
      value: value,
      choices: {
        ...labels,
        FullScreenDirection.automatic: temporary
            ? '使用默认（${labels[globalDirection]}）'
            : '自动（推荐）',
      },
      subtitle: temporary
          ? '换集时保留，退出全屏后恢复默认。'
          : switch (value) {
              FullScreenDirection.automatic => '手机按视频方向旋转，平板和折叠屏大屏沿用应用方向。',
              FullScreenDirection.followApp => '沿用应用方向设置，不随视频切换方向。',
              FullScreenDirection.video => '横屏视频横屏播放，竖屏视频竖屏播放。实际方向受系统限制。',
              FullScreenDirection.landscape ||
              FullScreenDirection.portrait => '全屏时优先使用所选方向，实际方向受系统限制。',
            },
      onChanged: onChanged,
    );
  }
}
