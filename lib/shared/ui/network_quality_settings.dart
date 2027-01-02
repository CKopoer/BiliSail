import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../features/settings/domain/app_settings.dart';
import 'settings_group.dart';

/// Shared by the main settings page and the in-player dialog.
class NetworkQualitySettings extends StatelessWidget {
  const NetworkQualitySettings({
    super.key,
    required this.settings,
    required this.onUpdate,
  });

  final AppSettings settings;
  final Future<void> Function(AppSettings Function(AppSettings)) onUpdate;

  static final _liveOptions = Map.of(AppSettings.liveQualityOptions)
    ..remove(AppSettings.networkLiveQuality);

  @override
  Widget build(BuildContext context) {
    final decoration = SettingsRowDecoration.maybeOf(context);
    Widget setting(Widget child) => decoration?.decorate(child) ?? child;
    Widget group(String title, {required bool live}) {
      final choices = live ? _liveOptions : videoQualityOptions;
      final wifi = SettingChoice<int>(
        title: 'Wi-Fi',
        value: live ? settings.wifiLiveQuality : settings.preferredQuality,
        choices: choices,
        menu: true,
        onChanged: (q) => unawaited(
          onUpdate(
            (s) => live
                ? s.copyWith(preferredLiveQuality: q)
                : s.copyWith(preferredQuality: q),
          ),
        ),
      );
      final mobile = SettingChoice<int>(
        title: '移动数据',
        value: live
            ? settings.preferredMobileLiveQuality
            : settings.preferredMobileQuality,
        choices: choices,
        menu: true,
        onChanged: (q) => unawaited(
          onUpdate(
            (s) => live
                ? s.copyWith(preferredMobileLiveQuality: q)
                : s.copyWith(preferredMobileQuality: q),
          ),
        ),
      );
      return Column(
        key: SettingTitleKey(title),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 560 ||
                  MediaQuery.textScalerOf(context).scale(14) > 18) {
                return Column(children: [wifi, mobile]);
              }
              return Row(
                children: [
                  Expanded(child: wifi),
                  const SizedBox(width: 24),
                  Expanded(child: mobile),
                ],
              );
            },
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        setting(group('视频默认清晰度', live: false)),
        setting(group('直播默认清晰度', live: true)),
        Text(
          '打开新内容时按网络选择，直播「自动」由服务端决定。实际清晰度受片源和权限限制。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        setting(
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('B站定向流量支持'),
            subtitle: const Text(
              '已开通套餐时，可在移动数据下为点播和下载尝试 B站代理或 TF 镜像。失败后会回退普通线路，可能消耗通用流量。',
            ),
            value: settings.directedTrafficEnabled,
            onChanged: (value) => unawaited(
              onUpdate((s) => s.copyWith(directedTrafficEnabled: value)),
            ),
          ),
        ),
        const ExpansionTile(
          key: PageStorageKey('directed-traffic-help'),
          tilePadding: EdgeInsets.zero,
          title: Text('B站定向流量说明'),
          children: [
            Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                '仅在 CDN 设为「自动」或「优先常规 CDN」时生效，不影响直播。播放信息可查看音视频起播线路。第三方客户端、热点、VPN 或部分内容可能消耗通用流量，实际抵扣以运营商明细为准。',
              ),
            ),
          ],
        ),
      ],
    );
  }
}
