import 'package:material_ui/material_ui.dart';

import '../../features/settings/domain/app_settings.dart';
import 'settings_group.dart';

class PlayerControlsModeSetting extends StatelessWidget {
  const PlayerControlsModeSetting({
    super.key,
    required this.value,
    required this.doubleTapAction,
    required this.onChanged,
    required this.onDoubleTapChanged,
  });

  final PlayerControlsMode value;
  final PlayerDoubleTapAction doubleTapAction;
  final ValueChanged<PlayerControlsMode> onChanged;
  final ValueChanged<PlayerDoubleTapAction> onDoubleTapChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('播放器控件交互'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in PlayerControlsMode.values)
              ChoiceChip(
                label: Text(mode == PlayerControlsMode.click ? '点击' : '动态'),
                selected: value == mode,
                onSelected: (_) => onChanged(mode),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          value == PlayerControlsMode.click
              ? '鼠标在播放器内移动或操作控件后重新计时，静止 5 秒自动淡出。悬停在控件上、拖动、输入或打开菜单时保持显示，结束后重新计时。'
              : '鼠标移入或移动时淡入控件，静止 2.5 秒或移出画面时淡出。悬停在控件上时保持显示，移开控件后重新计时。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        const Text('双击画面'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in PlayerDoubleTapAction.values)
              ChoiceChip(
                label: Text(switch (action) {
                  PlayerDoubleTapAction.playPause => '播放／暂停',
                  PlayerDoubleTapAction.toggleFullscreen => '切换全屏',
                }),
                selected: doubleTapAction == action,
                onSelected: (_) => onDoubleTapChanged(action),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          value == PlayerControlsMode.click ||
                  doubleTapAction == PlayerDoubleTapAction.playPause
              ? '单击画面显示或隐藏控件。'
              : '单击视频画面播放或暂停，单击直播画面无操作。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
  );
}

class FeaturedOverlayModeSetting extends StatelessWidget {
  const FeaturedOverlayModeSetting({
    super.key,
    required this.value,
    required this.onChanged,
  });

  static const title = '精选／上下滑 · 视频信息和互动按钮';
  final FeaturedOverlayMode value;
  final ValueChanged<FeaturedOverlayMode> onChanged;

  @override
  Widget build(BuildContext context) => SettingChoice(
    title: title,
    subtitle: value == FeaturedOverlayMode.followControls
        ? '随播放控件一起显示和隐藏。动态模式下，鼠标移入画面即可显示。'
        : '进入时应用此设置，播放时可用眼睛按钮临时切换。',
    value: value,
    choices: FeaturedOverlayMode.choices,
    onChanged: onChanged,
  );
}
