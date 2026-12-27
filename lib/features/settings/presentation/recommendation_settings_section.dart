import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/recommendation_settings.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../shared/ui/television_form_field.dart';

final class RecommendationSettingsSection extends StatefulWidget {
  const RecommendationSettingsSection({
    super.key,
    required this.settings,
    required this.defaultSettings,
    required this.save,
  });

  final RecommendationSettings settings;
  final RecommendationSettings defaultSettings;
  final Future<void> Function(
    RecommendationSettings Function(RecommendationSettings) change,
  )
  save;

  @override
  State<RecommendationSettingsSection> createState() =>
      _RecommendationSettingsSectionState();
}

final class _RecommendationSettingsSectionState
    extends State<RecommendationSettingsSection> {
  static const _keywordPreviewCount = 3;

  Future<void> _save(
    RecommendationSettings Function(RecommendationSettings) change,
  ) async {
    try {
      await widget.save(change);
    } catch (_) {
      if (mounted) showAppNotice(context, '设置保存失败，请重试');
    }
  }

  Widget _toggle(
    String title,
    String subtitle,
    bool value,
    RecommendationSettings Function(RecommendationSettings, bool) change, {
    bool enabled = true,
  }) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: Text(subtitle),
    value: value,
    onChanged: enabled
        ? (value) => _save((current) => change(current, value))
        : null,
  );

  Widget _threshold(
    String name,
    String title,
    int value,
    List<int> values,
    String suffix,
    int maximum,
    RecommendationSettings Function(RecommendationSettings, int) change,
  ) {
    // All valid thresholds are nonnegative, including zero for no limit.
    const custom = -1;
    return SettingChoice<int>(
      key: ValueKey('recommendation-$name'),
      title: title,
      value: value,
      menu: true,
      choices: {
        for (final threshold in {...values, value}.toList()..sort())
          threshold: threshold == 0 ? '不限' : '$threshold$suffix',
        custom: '自定义',
      },
      onChanged: (picked) async {
        final result = picked == custom
            ? await showAppDialog<int>(
                context: context,
                builder: (_) => _NumberDialog(
                  title: title,
                  value: value,
                  suffix: suffix,
                  maximum: maximum,
                ),
              )
            : picked;
        if (mounted && result != null) {
          await _save((current) => change(current, result));
        }
      },
    );
  }

  Widget _keywordFilter(
    String label,
    List<String> words,
    RecommendationSettings Function(RecommendationSettings, List<String>)
    change, {
    int maximum = RecommendationSettings.maximumKeywords,
    String emptyText = '未设置',
  }) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text('$label过滤'),
    subtitle: words.isEmpty
        ? Text(emptyText)
        : Text(
            '共 ${words.length} 个 · ${words.take(_keywordPreviewCount).join('、')}'
            '${words.length > _keywordPreviewCount ? '…' : ''}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () async {
      final result = await showAppDialog<List<String>>(
        context: context,
        builder: (_) =>
            _KeywordDialog(label: label, words: words, maximum: maximum),
      );
      if (!mounted || result == null) return;
      await _save((current) => change(current, result));
    },
  );

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup('推荐与精选', [
          SettingChoice<RecommendationSource>(
            title: '推荐来源',
            value: s.source,
            choices: const {
              RecommendationSource.web: 'Web 推荐',
              RecommendationSource.app: 'App 推荐',
              RecommendationSource.desktop: '桌面端 / PC',
            },
            onChanged: (source) =>
                _save((current) => current.copyWith(source: source)),
          ),
          SettingChoice<int>(
            key: const ValueKey('recommendation-app-column'),
            title: 'App 推荐请求列数',
            value: s.appColumn,
            choices: {
              for (final column in appRecommendationColumns) column: '$column',
            },
            subtitle: s.source == RecommendationSource.app
                ? null
                : '仅 App 推荐可用',
            onChanged: s.source == RecommendationSource.app
                ? (column) =>
                      _save((current) => current.copyWith(appColumn: column))
                : null,
          ),
          SettingChoice<FeaturedSource>(
            title: '精选视频流来源',
            value: s.featuredSource,
            menu: true,
            choices: const {
              FeaturedSource.automatic: '跟随平台',
              FeaturedSource.desktop: '桌面端精选接口',
              FeaturedSource.mobile: '移动端 Story 接口',
            },
            onChanged: (source) =>
                _save((current) => current.copyWith(featuredSource: source)),
          ),
          _toggle(
            '首页 Story 卡进入上下滑模式',
            '在 Android 和 iOS 上，关闭后点击首页 Story 卡会打开普通视频详情。',
            s.openStoryCardsInFeed,
            (current, value) => current.copyWith(openStoryCardsInFeed: value),
          ),
          _toggle(
            '上报推荐卡片曝光和点击',
            '向哔哩哔哩发送首页推荐中实际看到和点击的卡片，用于推荐反馈。',
            s.reportInteractions,
            (current, value) => current.copyWith(reportInteractions: value),
          ),
        ]),
        SettingsGroup('使用游客身份获取推荐', [
          _toggle(
            '首页推荐',
            '适用于 Web、App 和桌面端推荐。开启后，已启用的卡片曝光和点击上报也使用游客身份。',
            s.homeAsGuest,
            (current, value) => current.copyWith(homeAsGuest: value),
          ),
          _toggle(
            '综合热门',
            '仅用于综合热门。每周必看、入站必刷和排行榜仍使用当前身份。',
            s.popularAsGuest,
            (current, value) => current.copyWith(popularAsGuest: value),
          ),
          _toggle(
            '精选与上下滑',
            '适用于桌面端精选和移动端 Story。播放和互动仍使用当前账号。',
            s.featuredAsGuest,
            (current, value) => current.copyWith(featuredAsGuest: value),
          ),
          _toggle(
            '直播推荐',
            '仅影响推荐直播，不影响直播分区、我的关注和观看记录。',
            s.liveAsGuest,
            (current, value) => current.copyWith(liveAsGuest: value),
          ),
        ]),
        SettingsGroup('刷新', [
          _toggle(
            '保留首页推荐刷新',
            '刷新后新内容在前，保留最多 200 条上次内容。',
            s.keepPrevious,
            (current, value) => current.copyWith(keepPrevious: value),
          ),
          _toggle(
            '显示上次看到位置提示',
            '在本次新推荐与保留内容之间显示提示。',
            s.showPreviousMarker,
            (current, value) => current.copyWith(showPreviousMarker: value),
            enabled: s.keepPrevious,
          ),
        ]),
        SettingsGroup('内容过滤', [
          _threshold(
            'like-ratio',
            '最低点赞率',
            s.minimumLikeRatio,
            RecommendationSettings.likeRatios,
            '%',
            RecommendationSettings.maximumLikeRatio,
            (current, value) => current.copyWith(minimumLikeRatio: value),
          ),
          const Text(
            '用于推荐、热门、排行、分区及启用过滤的相关视频；未提供点赞数或播放量时不按点赞率过滤。',
            style: TextStyle(fontSize: 12),
          ),
          _keywordFilter(
            '标题关键词',
            s.titleKeywords,
            (current, words) => current.copyWith(titleKeywords: words),
          ),
          _keywordFilter(
            'UP 主名称关键词',
            s.uploaderKeywords,
            (current, words) => current.copyWith(uploaderKeywords: words),
            maximum: RecommendationSettings.maximumUploaderKeywords,
            emptyText: '黑名单为空。UP 主名称包含任一关键词时隐藏视频。',
          ),
          _keywordFilter(
            '分区关键词',
            s.categoryKeywords,
            (current, words) => current.copyWith(categoryKeywords: words),
            emptyText: '未设置；仅过滤提供分区名称的视频',
          ),
          _threshold(
            'duration',
            '最短视频时长',
            s.minimumDurationSeconds,
            RecommendationSettings.durations,
            ' 秒',
            RecommendationSettings.maximumDurationSeconds,
            (current, value) => current.copyWith(minimumDurationSeconds: value),
          ),
          const Text(
            '仅用于推荐及启用过滤的相关视频；未知时长不参与过滤。',
            style: TextStyle(fontSize: 12),
          ),
          _threshold(
            'play-count',
            '最低播放量',
            s.minimumPlayCount,
            RecommendationSettings.playCounts,
            '',
            RecommendationSettings.maximumPlayCount,
            (current, value) => current.copyWith(minimumPlayCount: value),
          ),
          _toggle(
            '已关注 UP 豁免推荐过滤',
            '首页推荐明确标注已关注的 UP 主时，保留其视频；其他列表仍按规则过滤。',
            s.exemptFollowed,
            (current, value) => current.copyWith(exemptFollowed: value),
          ),
          _toggle(
            '过滤器也应用于详情页相关视频',
            '只影响相关视频列表；搜索、动态、历史、收藏和下载保留原内容。',
            s.filterRelated,
            (current, value) => current.copyWith(filterRelated: value),
          ),
          const Text(
            '修改过滤条件立即筛选已加载的视频，无需重新获取。关键词按普通文本匹配，忽略大小写。',
            style: TextStyle(fontSize: 12),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _save((_) => widget.defaultSettings),
              child: const Text('恢复推荐流默认设置'),
            ),
          ),
        ]),
      ],
    );
  }
}

final class _NumberDialog extends StatefulWidget {
  const _NumberDialog({
    required this.title,
    required this.value,
    required this.suffix,
    required this.maximum,
  });
  final String title, suffix;
  final int value, maximum;
  @override
  State<_NumberDialog> createState() => _NumberDialogState();
}

final class _NumberDialogState extends State<_NumberDialog> {
  final _form = GlobalKey<FormState>();
  late final _controller = TextEditingController(text: '${widget.value}');
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('自定义${widget.title}'),
    content: SizedBox(
      width: 360,
      child: Form(
        key: _form,
        child: adaptiveTextFormField(
          context,
          key: const ValueKey('recommendation-custom-threshold'),
          televisionLabel: widget.title,
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: widget.maximum.toString().length,
          decoration: InputDecoration(
            suffixText: widget.suffix,
            helperText: '0 表示不限，最大 ${widget.maximum}',
          ),
          validator: (text) {
            final value = int.tryParse(text ?? '');
            return value == null || value < 0 || value > widget.maximum
                ? '请输入 0 到 ${widget.maximum} 的整数'
                : null;
          },
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          final value = int.tryParse(_controller.text);
          if (_form.currentState?.validate() == true && value != null) {
            Navigator.of(context).pop(value);
          }
        },
        child: const Text('保存'),
      ),
    ],
  );
}

final class _KeywordDialog extends StatefulWidget {
  const _KeywordDialog({
    required this.label,
    required this.words,
    required this.maximum,
  });
  final String label;
  final List<String> words;
  final int maximum;
  @override
  State<_KeywordDialog> createState() => _KeywordDialogState();
}

final class _KeywordDialogState extends State<_KeywordDialog> {
  static const _wordLength = RecommendationSettings.maximumKeywordLength;
  final _form = GlobalKey<FormState>();
  late final _controller = TextEditingController(text: widget.words.join('\n'));
  List<String> _words(String text) => text
      .split('\n')
      .map((word) => word.trim())
      .where((word) => word.isNotEmpty)
      .toSet()
      .toList();
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('${widget.label}过滤'),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _form,
        child: adaptiveTextFormField(
          context,
          key: const ValueKey('recommendation-keywords'),
          televisionLabel: widget.label,
          controller: _controller,
          autofocus: true,
          minLines: 4,
          maxLines: 8,
          maxLength: widget.maximum * (_wordLength + 1),
          decoration: InputDecoration(
            helperText:
                '每行一个普通文本关键词，最多 ${widget.maximum} 个\n'
                '每个最多 $_wordLength 字符，清空后关闭此项过滤',
            helperMaxLines: 3,
          ),
          validator: (text) {
            final words = _words(text ?? '');
            if (words.length > widget.maximum) {
              return '最多设置 ${widget.maximum} 个关键词';
            }
            if (words.any((word) => word.length > _wordLength)) {
              return '每个关键词最多 $_wordLength 字符';
            }
            return null;
          },
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState?.validate() == true) {
            Navigator.of(context).pop(_words(_controller.text));
          }
        },
        child: const Text('保存'),
      ),
    ],
  );
}
