enum SettingsCategory {
  appearance('外观与显示'),
  cache('网络与缓存'),
  recommendation('推荐与过滤'),
  shortcuts('快捷键与滚轮'),
  playback('播放与进度'),
  danmaku('弹幕'),
  subtitles('字幕'),
  sponsorBlock('空降助手'),
  layout('导航与布局'),
  quality('画质与声音'),
  controls('播放界面与手势'),
  about('关于与更新');

  const SettingsCategory(this.label);
  final String label;

  static SettingsCategory fromName(String? name) =>
      values.where((category) => category.name == name).firstOrNull ??
      appearance;
}
