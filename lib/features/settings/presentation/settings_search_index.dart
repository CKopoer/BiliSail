part of 'settings_screen.dart';

// Read the public labels of the actual row configurations. Never index the
// current text of user input, filter lists or account-specific descriptions.
String? _rowTitle(Widget row) => switch (row) {
  KeyedSubtree(:final child) => _rowTitle(child),
  SettingChoice<Object>(:final title) || _SettingSlider(:final title) => title,
  NamedSetting(:final title) => title,
  SwitchListTile(title: Text(:final data)) ||
  ListTile(title: Text(:final data)) ||
  ExpansionTile(title: Text(:final data)) => data,
  KeywordFilterTile(:final label) => '$label过滤',
  SettingsThemePicker() => '应用主题',
  AppIconSettings() => '应用图标',
  Widget(key: SettingTitleKey(:final value)) => value,
  HomeTabSettings() => '标签显示与排序',
  ResponsiveLayoutSettingsControls(:final field) => switch (field) {
    LayoutBreakpoint.navigation => '导航栏自动切换阈值',
    LayoutBreakpoint.grid => '视频卡片列数阈值',
    LayoutBreakpoint.playback => '播放页左右布局阈值',
    null => null,
  },
  FullScreenDirectionSetting() => '全屏方向',
  MobileMiniPlayerSettings() => '小窗播放方式',
  VideoContinuationSetting() => '连续播放顺序',
  PlaybackRateOptionsSetting() => '倍速选项',
  VideoOutputSetting() => VideoOutputSetting.title,
  PlayerControlsModeSetting() => '播放器控件交互',
  FeaturedOverlayModeSetting() => FeaturedOverlayModeSetting.title,
  SponsorBlockServerSetting() => '服务器 URL',
  CdnSettingsTile() => '视频 CDN',
  PlaybackCacheSettingsTile() => '播放缓存大小',
  _AboutSettingsContent() => '检查更新',
  Text(data: '弹幕偏移（秒）') => '弹幕偏移（秒）',
  Text(data: '关键词屏蔽（最多 200 项，每项 100 字）') => '关键词屏蔽',
  Column(children: [Text(:final data), DropdownButton<Object>(), ...]) => data,
  _ => null,
};

const _aliases = {
  '应用主题': '深色 浅色 暗色 夜间模式 中性深灰 跟随系统',
  '界面字体': '系统字体 抖音美好体',
  '应用方向': '旋转 横屏 竖屏',
  '全屏方向': '旋转 横屏 竖屏',
  '页面导航模式': '单标签 双标签 多标签 播放窗口',
  '关闭标签页（可多选）': '鼠标中键 右键 双击',
  '标签显示与排序': '标签顺序 隐藏 精选 直播 动态',
  '工作模式': 'SponsorBlock 赞助广告',
  '服务器 URL': 'SponsorBlock 自定义地址',
  '片段类别（可多选）': '赞助广告 片头 片尾 自我推广 互动提醒 预告',
  '自动跳过官方片头／片尾': '番剧 国创 片头片尾',
  '连续播放顺序': '连播 分P 相关推荐 跳出播放列表',
  '记住播放进度': '云端 续播 历史记录',
  '小窗播放方式': '返回时自动小窗 画中画 PiP',
  '倍速选项': '添加倍速 自定义倍速',
  '不透明度': '弹幕透明度 弹幕不透明度',
  '滚动速度': '弹幕速度 弹幕滚动速度',
  '字号缩放': '弹幕大小 弹幕字号',
  '显示区域': '弹幕区域 弹幕显示区域',
  '字幕背景不透明度': '字幕透明度',
  '视频解码方式': '硬解 软解 硬件加速',
  '视频输出': '兼容渲染 原生独立分层',
  'Android 视频输出': '兼容渲染 原生独立分层 解码直出 HDR',
  '超分辨率': 'Anime4K',
  '播放器控件交互': '单击 双击画面 动态 暂停 全屏',
  '视频 CDN': '测速 线路 节点',
  '播放缓存大小': '前向缓存 后向缓存 直播缓存',
  '检查更新': '更新下载源 自定义镜像 GitHub 版本信息',
  '每秒最大数量（0 为不限）': '弹幕密度',
  '关键词屏蔽': '屏蔽词 屏蔽关键词',
  'UP 主名称关键词过滤': '黑名单',
};

Iterable<SettingResult> _sectionResults(
  BuildContext context,
  SettingsCategory category,
  List<Widget> sections,
) sync* {
  final tv = TelevisionScope.active(context);
  SettingResult result(String group, String title, [String keywords = '']) =>
      SettingResult(
        category,
        group,
        title,
        '${_aliases[title] ?? ''} $keywords',
      );

  for (final section in sections) {
    if (section is SettingsGroup) {
      // The official skip link points back to its only editable switch.
      if (section.title == '官方区间') continue;
      for (final row in section.children) {
        if (row is MobileMiniPlayerSettings &&
            (tv ||
                (defaultTargetPlatform != TargetPlatform.android &&
                    defaultTargetPlatform != TargetPlatform.iOS))) {
          continue;
        }
        if (row is NetworkQualitySettings) {
          yield result(section.title, '视频默认清晰度', 'Wi-Fi 移动数据');
          yield result(section.title, '直播默认清晰度', 'Wi-Fi 移动数据');
          yield result(section.title, 'B站定向流量支持', '移动数据 免流');
          continue;
        }
        final title = _rowTitle(row);
        if (title == null) continue;
        final choices = row is SettingChoice<Object> && title != '界面字体'
            ? row.choices.values.join(' ')
            : '';
        yield result(section.title, title, choices);
      }
    } else if (section is ShortcutSettingsSection) {
      yield result('快捷键', '启用快捷键');
      for (final page in [true, false]) {
        final group = page ? '标签页与页面' : '播放控制';
        final actions = ShortcutAction.values.where(
          (action) =>
              section.settings.supportsAction(action) &&
              ShortcutSettingsSection.pageActions.contains(action) == page,
        );
        for (final action in actions) {
          yield result(
            group,
            action.label,
            section.settings.keysFor(action).join(' '),
          );
        }
      }
      for (final label in ['前进 / 后退步长（秒）', '长按触发延迟（毫秒）', '长按临时倍速']) {
        yield result('快进与长按', label);
      }
    } else {
      // Stateful editors own their internal controls. List only static labels
      // here, so opening search never creates their focus or text controllers.
      final groups = switch (section) {
        RecommendationSettingsSection() => const {
          '推荐与精选': [
            '推荐来源',
            'App 推荐请求列数',
            '精选视频流来源',
            '首页 Story 卡进入上下滑模式',
            '上报推荐卡片曝光和点击',
          ],
          '使用游客身份获取推荐': ['首页推荐', '综合热门', '精选与上下滑', '直播推荐'],
          '刷新': ['保留首页推荐刷新', '显示上次看到位置提示'],
          '内容过滤': [
            '最低点赞率',
            '标题关键词过滤',
            'UP 主名称关键词过滤',
            '分区关键词过滤',
            '最短视频时长',
            '最低播放量',
            '已关注 UP 豁免推荐过滤',
            '过滤器也应用于详情页相关视频',
          ],
        },
        DanmakuSettingsControls() => const {
          '弹幕显示': ['显示弹幕', '弹幕互动', '显示区域', '不透明度', '滚动速度', '弹幕偏移（秒）'],
          '字体与样式': ['弹幕字体', '字号缩放', '字体加粗', '弹幕样式', '弹幕行距', '顶部距离'],
          '数量与类型': [
            '同屏数量（0 为自动）',
            '每秒最大数量（0 为不限）',
            '隐藏滚动弹幕',
            '顶部弹幕',
            '底部弹幕',
            '显示会员彩色弹幕',
          ],
          '过滤与屏蔽': ['合并重复弹幕', '屏蔽等级（0 为不屏蔽，仅点播）', '屏蔽彩色弹幕', '关键词屏蔽'],
        },
        _ => const <String, List<String>>{},
      };
      for (final group in groups.entries) {
        for (final title in group.value) {
          yield result(group.key, title);
        }
      }
    }
  }
}

final class _SearchTarget {
  _SearchTarget(this.result);
  final SettingResult result;
  final key = GlobalKey();

  Widget highlight(
    BuildContext context,
    SettingsCategory category,
    Widget row,
  ) {
    if (category != result.category || _rowTitle(row) != result.title) {
      return row;
    }
    return TweenAnimationBuilder<double>(
      key: key,
      tween: Tween(begin: .20, end: 0),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 1900),
      curve: const Interval(.45, 1),
      builder: (context, alpha, child) => Ink(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: alpha),
          borderRadius: BorderRadius.circular(8),
        ),
        child: child,
      ),
      child: row,
    );
  }
}
