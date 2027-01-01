import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/full_screen_direction_setting.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/television_step_slider.dart';
import '../../../shared/ui/video_continuation_setting.dart';
import '../../../shared/ui/playback_rate_options_setting.dart';
import '../../../shared/ui/danmaku_settings_controls.dart';
import '../../../shared/ui/android_audio_output_settings.dart';
import '../../../shared/ui/mobile_mini_player_settings.dart';
import '../../../shared/ui/network_quality_settings.dart';
import '../../../shared/ui/player_controls_mode_setting.dart';
import '../../../shared/ui/sponsor_block_server_setting.dart';
import '../../../shared/ui/system_font_picker.dart';
import '../../settings/application/settings_controller.dart';
import '../../settings/domain/app_settings.dart';
import '../application/playback_session.dart';
import 'player_information_tab.dart';

Future<void> showPlayerSettings(
  BuildContext context, {
  int tab = 0,
  PlaybackSession? session,
  ValueNotifier<FullScreenDirection>? directionOverride,
}) => showAppDialog<void>(
  context: context,
  builder: (_) => _PlayerSettingsDialog(
    tab: tab,
    session: session,
    directionOverride: directionOverride,
  ),
);

class _PlayerSettingsDialog extends ConsumerStatefulWidget {
  const _PlayerSettingsDialog({
    required this.tab,
    this.session,
    this.directionOverride,
  });
  final int tab;
  final PlaybackSession? session;
  final ValueNotifier<FullScreenDirection>? directionOverride;
  @override
  ConsumerState<_PlayerSettingsDialog> createState() =>
      _PlayerSettingsDialogState();
}

class _PlayerSettingsDialogState extends ConsumerState<_PlayerSettingsDialog> {
  String? _error;
  Future<void> _update(AppSettings Function(AppSettings) change) async {
    try {
      await ref.read(settingsControllerProvider.notifier).update(change);
      if (mounted && _error != null) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '设置保存失败，请重试');
    }
  }

  Widget _switch(
    String label,
    bool value,
    AppSettings Function(AppSettings, bool) change,
  ) => SwitchListTile(
    title: Text(label),
    value: value,
    onChanged: (value) =>
        unawaited(_update((current) => change(current, value))),
  );
  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    AppSettings Function(AppSettings, double) change, {
    String? suffix,
    Key? key,
    int? divisions,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Text('$label  ${suffix ?? value.toStringAsFixed(2)}'),
      ),
      if (TelevisionScope.active(context))
        TelevisionStepSlider(
          key: key,
          label: label,
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions ?? 100,
          fractionDigits: 2,
          save: (value) =>
              unawaited(_update((current) => change(current, value))),
        )
      else
        Slider(
          key: key,
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: (value) =>
              unawaited(_update((current) => change(current, value))),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsControllerProvider).asData?.value;
    if (settings == null) {
      return const Dialog(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: CircularProgressIndicator(),
        ),
      );
    }
    final s = settings;
    return DefaultTabController(
      length: 5,
      initialIndex: widget.tab,
      child: Dialog(
        child: SizedBox(
          width: 540,
          height: 570,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('播放器设置', style: TextStyle(fontSize: 18)),
                    ),
                    IconButton(
                      autofocus: TelevisionScope.active(context),
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              const TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [
                  Tab(text: '播放'),
                  Tab(text: '弹幕'),
                  Tab(text: '字幕'),
                  Tab(text: '空降助手'),
                  Tab(text: '实时播放信息'),
                ],
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              Expanded(
                child: TabBarView(
                  children: [
                    ListView(
                      children: [
                        if (widget.directionOverride case final direction?)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: ValueListenableBuilder(
                              valueListenable: direction,
                              builder: (_, value, _) =>
                                  FullScreenDirectionSetting(
                                    value: value,
                                    globalDirection: s.fullScreenDirection,
                                    onChanged: (choice) =>
                                        direction.value = choice,
                                  ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: PlayerControlsModeSetting(
                            value: s.playerControlsMode,
                            doubleTapAction: s.playerDoubleTapAction,
                            onChanged: (mode) => unawaited(
                              _update(
                                (c) => c.copyWith(playerControlsMode: mode),
                              ),
                            ),
                            onDoubleTapChanged: (action) => unawaited(
                              _update(
                                (c) =>
                                    c.copyWith(playerDoubleTapAction: action),
                              ),
                            ),
                          ),
                        ),
                        if (widget.session case final session?
                            when session.supportsVideoEnhancements)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: ListenableBuilder(
                              listenable: session,
                              builder: (context, _) => SettingChoice(
                                title: '当前视频超分辨率',
                                subtitle: '仅本次播放有效，切换视频或分集后恢复全局设置。',
                                value:
                                    session.videoEnhancements.superResolution,
                                choices: const {
                                  SuperResolution.off: '关闭',
                                  SuperResolution.efficiency: '效率',
                                  SuperResolution.quality: '画质',
                                },
                                onChanged: session.setCurrentSuperResolution,
                              ),
                            ),
                          ),
                        if (widget.session?.supportsVideoEnhancements ?? true)
                          SwitchListTile(
                            title: const Text('插帧（实验性）'),
                            subtitle: const Text(
                              '全局设置，仅在支持显示同步的 SDR 点播画面中混合相邻帧。',
                            ),
                            value: s.frameInterpolation,
                            onChanged: (value) => unawaited(
                              _update(
                                (c) => c.copyWith(frameInterpolation: value),
                              ),
                            ),
                          ),
                        _switch(
                          '自动播放',
                          s.autoPlay,
                          (c, v) => c.copyWith(autoPlay: v),
                        ),
                        _switch(
                          '精选／上下滑自动播放',
                          s.featuredAutoPlay,
                          (c, v) => c.copyWith(featuredAutoPlay: v),
                        ),
                        if (!TelevisionScope.active(context))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: FeaturedOverlayModeSetting(
                              value: s.featuredOverlayMode,
                              onChanged: (mode) => unawaited(
                                _update(
                                  (c) => c.copyWith(featuredOverlayMode: mode),
                                ),
                              ),
                            ),
                          ),
                        SwitchListTile(
                          title: const Text('自动跳过官方片头／片尾'),
                          subtitle: const Text(
                            '适用于番剧、国创和剧集。空降助手自动跳过片头／片尾时优先采用官方区间，缺失时使用空降数据。',
                          ),
                          value: s.autoSkipPgcIntroOutro,
                          onChanged: (v) => unawaited(
                            _update(
                              (c) => c.copyWith(autoSkipPgcIntroOutro: v),
                            ),
                          ),
                        ),
                        ListTile(
                          title: const Text('播放模式'),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('精选和上下滑单独设置。'),
                              DropdownButton<PlaybackMode>(
                                isExpanded: true,
                                value: s.playbackMode,
                                items: [
                                  for (final mode in PlaybackMode.values)
                                    DropdownMenuItem(
                                      value: mode,
                                      child: Text(mode.label),
                                    ),
                                ],
                                onChanged: (mode) {
                                  if (mode != null) {
                                    unawaited(
                                      _update(
                                        (c) => c.copyWith(playbackMode: mode),
                                      ),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: VideoContinuationSetting(
                            value: s.videoContinuation,
                            onChanged: (v) => _update(
                              (c) => c.copyWith(videoContinuation: v),
                            ),
                          ),
                        ),
                        _switch(
                          '精选／上下滑自动连播',
                          s.featuredAutoAdvance,
                          (c, v) => c.copyWith(featuredAutoAdvance: v),
                        ),
                        _switch(
                          '双指缩小视频（0.75–2 倍）',
                          s.playerShrinkVideo,
                          (c, v) => c.copyWith(playerShrinkVideo: v),
                        ),
                        _switch(
                          '中部滑动切换全屏',
                          s.playerFullscreenGesture,
                          (c, v) => c.copyWith(playerFullscreenGesture: v),
                        ),
                        _switch(
                          '全屏手势反向',
                          s.playerFullscreenGestureReverse,
                          (c, v) =>
                              c.copyWith(playerFullscreenGestureReverse: v),
                        ),
                        _switch(
                          '滑动调节亮度和音量（左侧亮度，右侧音量）',
                          s.fullscreenSwipeControls,
                          (c, v) => c.copyWith(fullscreenSwipeControls: v),
                        ),
                        _switch(
                          '隐藏控件时显示底部进度条',
                          s.showCollapsedProgress,
                          (c, v) => c.copyWith(showCollapsedProgress: v),
                        ),
                        _switch(
                          '记住播放进度（登录后优先云端）',
                          s.resumePlayback,
                          (c, v) => c.copyWith(resumePlayback: v),
                        ),
                        _switch(
                          '高能进度条（有章节时不显示）',
                          s.highEnergyProgressEnabled,
                          (c, v) => c.copyWith(highEnergyProgressEnabled: v),
                        ),
                        if (ref.watch(networkQualitySupportedProvider) &&
                            !TelevisionScope.active(context))
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: NetworkQualitySettings(
                              settings: s,
                              onUpdate: _update,
                            ),
                          )
                        else ...[
                          ListTile(
                            title: const Text('视频默认清晰度'),
                            subtitle: DropdownButton<int>(
                              isExpanded: true,
                              value: s.preferredQuality,
                              items: [
                                for (final q in AppSettings.supportedQualities)
                                  DropdownMenuItem(
                                    value: q,
                                    child: Text(videoQualityLabel(q)),
                                  ),
                              ],
                              onChanged: (q) {
                                if (q != null) {
                                  unawaited(
                                    _update(
                                      (c) => c.copyWith(preferredQuality: q),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                          ListTile(
                            title: const Text('直播默认清晰度'),
                            subtitle: DropdownButton<int>(
                              key: const ValueKey('preferred-live-quality'),
                              isExpanded: true,
                              value: s.preferredLiveQuality,
                              items: [
                                for (final option
                                    in AppSettings.liveQualityOptions.entries)
                                  DropdownMenuItem(
                                    value: option.key,
                                    child: Text(option.value),
                                  ),
                              ],
                              onChanged: (quality) {
                                if (quality != null) {
                                  unawaited(
                                    _update(
                                      (c) => c.copyWith(
                                        preferredLiveQuality: quality,
                                      ),
                                    ),
                                  );
                                }
                              },
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              '用于新打开的直播间；自动由服务端选择清晰度，权限和直播源限制仍适用。当前直播间的手动选择保持不变。',
                            ),
                          ),
                        ],
                        ListTile(
                          title: const Text('直播流偏好'),
                          subtitle: Text(s.liveStreamPreference.label),
                          trailing: s.liveStreamPreference.isAutomatic
                              ? null
                              : TextButton(
                                  onPressed: () => _update(
                                    (c) => c.copyWith(
                                      liveStreamPreference:
                                          LiveStreamPreference.automatic,
                                    ),
                                  ),
                                  child: const Text('恢复自动'),
                                ),
                        ),
                        ListTile(
                          title: const Text('优先音质'),
                          subtitle: DropdownButton<AudioQualityPreference>(
                            key: const ValueKey('preferred-audio-quality'),
                            isExpanded: true,
                            value: s.preferredAudioQuality,
                            items: [
                              for (final quality
                                  in AudioQualityPreference.values)
                                DropdownMenuItem(
                                  value: quality,
                                  child: Text(quality.label),
                                ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                _update(
                                  (c) =>
                                      c.copyWith(preferredAudioQuality: value),
                                );
                              }
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: PlaybackRateOptionsSetting(
                            rates: s.playbackRates,
                            onChanged: ref
                                .read(settingsControllerProvider.notifier)
                                .setPlaybackRates,
                          ),
                        ),
                        ListTile(
                          title: const Text('默认倍速'),
                          subtitle: DropdownButton<double>(
                            isExpanded: true,
                            value: s.defaultPlaybackRate,
                            items: [
                              for (final rate in s.playbackRates)
                                DropdownMenuItem(
                                  value: rate,
                                  child: Text('${rate}x'),
                                ),
                            ],
                            onChanged: (rate) {
                              if (rate != null) {
                                unawaited(
                                  _update(
                                    (c) =>
                                        c.copyWith(defaultPlaybackRate: rate),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: MobileMiniPlayerSettings(
                            settings: s,
                            onUpdate: _update,
                          ),
                        ),
                        if (defaultTargetPlatform == TargetPlatform.android)
                          AndroidAudioOutputSettings(
                            value: s.androidAudioOutput,
                            onDriver: (driver) => unawaited(
                              _update(
                                (c) => c.copyWith(
                                  androidAudioOutput: c.androidAudioOutput
                                      .copyWith(driver: driver),
                                ),
                              ),
                            ),
                            onMode: (mode) => unawaited(
                              _update(
                                (c) => c.copyWith(
                                  androidAudioOutput: c.androidAudioOutput
                                      .copyWith(mode: mode),
                                ),
                              ),
                            ),
                          ),
                        ListTile(
                          title: const Text('音量均衡'),
                          subtitle: DropdownButton<AudioNormalizationMode>(
                            key: const ValueKey('player-audio-normalization'),
                            isExpanded: true,
                            value: s.audioNormalization,
                            items: [
                              for (final mode in AudioNormalizationMode.values)
                                DropdownMenuItem(
                                  value: mode,
                                  child: Text(mode.label),
                                ),
                            ],
                            onChanged: (mode) {
                              if (mode != null) {
                                unawaited(
                                  _update(
                                    (c) => c.copyWith(audioNormalization: mode),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 16),
                          child: Text(
                            '适用于普通视频和影视，切换后立即生效。标准适合日常观看，高动态音量较低，适合安静环境；没有有效响度数据时保持原声。',
                          ),
                        ),
                        _slider(
                          '默认音量',
                          s.defaultVolume,
                          0,
                          100,
                          (c, v) => c.copyWith(defaultVolume: v),
                          suffix: '${s.defaultVolume.round()}%',
                        ),
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            '默认清晰度和续播用于新打开的点播内容。「自动播放」适用于普通点播。进入新直播间时会自动起播。播放页调整的倍速和音量由本次运行中的后续播放继承，重启后使用默认值。未在播放页调整时，修改默认值也会应用到当前播放。',
                          ),
                        ),
                      ],
                    ),
                    ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        DanmakuSettingsControls(
                          settings: s,
                          save: (change) async {
                            await ref
                                .read(settingsControllerProvider.notifier)
                                .update(change);
                          },
                        ),
                      ],
                    ),
                    ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: SettingChoice<SubtitlePreference>(
                            title: '自动开启字幕',
                            value: s.subtitlePreference,
                            choices: SubtitlePreference.choices,
                            menu: true,
                            onChanged: (v) => unawaited(
                              _update((c) => c.copyWith(subtitlePreference: v)),
                            ),
                          ),
                        ),
                        ListTile(
                          title: const Text('字幕字体'),
                          subtitle: DropdownButton<SubtitleFontPreference>(
                            isExpanded: true,
                            value: s.subtitleFont,
                            items: [
                              for (final entry in {
                                SubtitleFontPreference.interface: '跟随界面字体',
                                SubtitleFontPreference.system: '系统默认',
                                SubtitleFontPreference.douyinSans: '抖音美好体',
                                if (s.subtitleFont ==
                                    SubtitleFontPreference.installed)
                                  SubtitleFontPreference.installed: '已安装字体',
                              }.entries)
                                DropdownMenuItem(
                                  value: entry.key,
                                  child: Text(entry.value),
                                ),
                            ],
                            onChanged: (font) {
                              if (font == null) return;
                              unawaited(
                                _update((c) => c.copyWith(subtitleFont: font)),
                              );
                            },
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: SystemFontPicker(
                            family:
                                s.subtitleFont ==
                                    SubtitleFontPreference.installed
                                ? s.subtitleSystemFontFamily
                                : null,
                            onSelected: (family) => unawaited(
                              _update(
                                (c) => c.copyWith(
                                  subtitleFont:
                                      SubtitleFontPreference.installed,
                                  subtitleSystemFontFamily: family,
                                ),
                              ),
                            ),
                          ),
                        ),
                        _slider(
                          '字幕字号',
                          s.subtitleFontScale,
                          .5,
                          2,
                          (c, v) => c.copyWith(subtitleFontScale: v),
                        ),
                        _slider(
                          '背景透明度',
                          s.subtitleBackgroundOpacity,
                          0,
                          1,
                          (c, v) => c.copyWith(subtitleBackgroundOpacity: v),
                        ),
                        _slider(
                          '底部距离',
                          s.subtitleBottomPadding,
                          0,
                          240,
                          (c, v) => c.copyWith(subtitleBottomPadding: v),
                          suffix: '${s.subtitleBottomPadding.round()} px',
                        ),
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('有可用字幕时自动选择第一条；控制栏可切换语言或关闭。'),
                        ),
                      ],
                    ),
                    ListView(
                      children: [
                        ListTile(
                          title: const Text('跳过方式'),
                          subtitle: DropdownButton<SponsorBlockMode>(
                            isExpanded: true,
                            value: s.sponsorBlockMode,
                            items: const [
                              DropdownMenuItem(
                                value: SponsorBlockMode.disabled,
                                child: Text('关闭'),
                              ),
                              DropdownMenuItem(
                                value: SponsorBlockMode.manual,
                                child: Text('提示并手动跳过'),
                              ),
                              DropdownMenuItem(
                                value: SponsorBlockMode.automatic,
                                child: Text('自动跳过'),
                              ),
                            ],
                            onChanged: (mode) {
                              if (mode != null) {
                                unawaited(
                                  _update(
                                    (c) => c.copyWith(sponsorBlockMode: mode),
                                  ),
                                );
                              }
                            },
                          ),
                        ),
                        SponsorBlockServerSetting(
                          serverUrl: s.sponsorBlockServerUrl,
                          onChanged: (value) => _update(
                            (c) => c.copyWith(sponsorBlockServerUrl: value),
                          ),
                        ),
                        _slider(
                          '跳过按钮底部距离',
                          s.sponsorBlockBottomPadding,
                          0,
                          240,
                          (c, v) => c.copyWith(sponsorBlockBottomPadding: v),
                          suffix: '${s.sponsorBlockBottomPadding.round()} px',
                        ),
                        for (final category
                            in AppSettings.supportedSponsorCategories)
                          CheckboxListTile(
                            title: Text(sponsorLabel(category)),
                            value: s.sponsorBlockCategories.contains(category),
                            onChanged: (enabled) => unawaited(
                              _update(
                                (c) => c.copyWith(
                                  sponsorBlockCategories: enabled == true
                                      ? {
                                          ...c.sponsorBlockCategories,
                                          category,
                                        }.toList()
                                      : c.sponsorBlockCategories
                                            .where((v) => v != category)
                                            .toList(),
                                ),
                              ),
                            ),
                          ),
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            '开启后向所选服务器查询当前 BV / CID 的社区片段。不会传递账号 Cookie，不上报跳过次数，也不提交片段。手动回看已跳过片段时不会反复自动跳过。',
                          ),
                        ),
                      ],
                    ),
                    PlayerInformationTab(session: widget.session),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String sponsorLabel(String category) => switch (category) {
  'sponsor' => '赞助广告',
  'intro' => '片头',
  'outro' => '片尾',
  'selfpromo' => '自我推广',
  'interaction' => '互动提醒',
  'preview' => '预告',
  _ => category,
};
