import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/television_form_field.dart';

import 'package:flutter/services.dart';

import '../../../domain/responsive_layout_settings.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/responsive_card_grid.dart';
import '../../../shared/ui/responsive_layout_scope.dart';
import '../../../core/presentation/television_scope.dart';
import 'quick_setup_art.dart';
import 'video_grid_breakpoint_editor.dart';

enum LayoutBreakpoint { grid, navigation, playback }

const playbackPageLabels = {
  PlaybackSplitPage.video: '视频',
  PlaybackSplitPage.pgc: '番剧',
  PlaybackSplitPage.course: '课程',
  PlaybackSplitPage.live: '直播',
};

const playbackSplitStyleLabels = {
  PlaybackSplitStyle.automatic: '自动',
  PlaybackSplitStyle.right: '信息在右侧',
  PlaybackSplitStyle.below: '信息在下方',
};

class ResponsiveLayoutSettingsControls extends StatelessWidget {
  const ResponsiveLayoutSettingsControls({
    super.key,
    required this.settings,
    this.field,
    required this.onVideoGridChanged,
    required this.onNavigationChanged,
    required this.onPlaybackChanged,
  });

  final ResponsiveLayoutSettings settings;
  final LayoutBreakpoint? field;
  final Future<void> Function(List<int>?) onVideoGridChanged;
  final Future<void> Function(int, int) onNavigationChanged;
  final Future<void> Function(int) onPlaybackChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (field == null || field == LayoutBreakpoint.grid)
        VideoGridBreakpointTile(
          settings: settings,
          onChanged: onVideoGridChanged,
        ),
      if (field == null || field == LayoutBreakpoint.navigation)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('导航栏自动切换阈值'),
          subtitle: Text(
            '侧边栏 ${settings.navigationBarBreakpoint}、完整侧栏 ${settings.sidebarExpandedWidth} 逻辑像素起',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showAppDialog<void>(
            context: context,
            builder: (_) => _BreakpointDialog(
              title: '导航栏自动切换阈值',
              description: '按安全区内窗口可用宽度调整。第一个阈值在导航栏模式为“自动”时控制底栏与侧边栏切换；第二个阈值在侧栏样式为“随窗口宽度”时控制完整侧栏展开。手机的小屏底栏保护仍生效。',
              labels: const ['底栏 → 侧边栏', '侧边栏 → 完整侧栏'],
              initial: [
                settings.navigationBarBreakpoint,
                settings.sidebarExpandedWidth,
              ],
              defaults: const [600, 1600],
              minimums: const [320, 600],
              onSave: (values) =>
                  onNavigationChanged(values?[0] ?? 600, values?[1] ?? 1600),
            ),
          ),
        ),
      if (field == null || field == LayoutBreakpoint.playback)
        PlaybackBreakpointTile(
          value: settings.playbackSideBySideWidth,
          onChanged: onPlaybackChanged,
        ),
    ],
  );
}

class PlaybackBreakpointTile extends StatelessWidget {
  const PlaybackBreakpointTile({
    super.key,
    required this.value,
    required this.onChanged,
    this.draft = false,
  });

  final int value;
  final Future<void> Function(int) onChanged;
  final bool draft;

  @override
  Widget build(BuildContext context) {
    const title = '播放页左右布局阈值';
    const defaults = ResponsiveLayoutSettings.defaults();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text(title),
      subtitle: Text('$value 逻辑像素（视频、影视、课程和直播间共用）'),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => showAppDialog<void>(
        context: context,
        builder: (_) => _BreakpointDialog(
          title: title,
          description: '播放页自身可用宽度达到此值时使用左右布局，否则使用上下布局。',
          labels: const ['左右布局宽度'],
          initial: [value],
          defaults: [defaults.playbackSideBySideWidth],
          draft: draft,
          onSave: (values) =>
              onChanged(values?.first ?? defaults.playbackSideBySideWidth),
        ),
      ),
    );
  }
}

class VideoGridBreakpointTile extends StatelessWidget {
  const VideoGridBreakpointTile({
    super.key,
    required this.settings,
    required this.onChanged,
    this.draft = false,
  });
  final ResponsiveLayoutSettings settings;
  final Future<void> Function(List<int>?) onChanged;
  final bool draft;

  String get _gridSubtitle {
    final custom = settings.videoGridMinWidths;
    final widths = custom ?? ResponsiveLayoutSettings.defaultVideoGridMinWidths;
    final label = custom == null ? '默认规则' : '自定义';
    return '$label：2 列 ${widths[0]}、3 列 ${widths[1]}、4 列 ${widths[2]} 起';
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('视频卡片列数阈值'),
    subtitle: Text(_gridSubtitle),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => showAppDialog<void>(
      context: context,
      builder: (_) => _BreakpointDialog(
        title: '视频卡片列数阈值',
        description: draft
            ? '点选列数，再调整所需的最小宽度。网格宽度已扣除侧栏和边距。'
                  '仅改变排版，不影响 App 推荐请求列数。'
            : '拖动滑块设置进入 2–12 列的最小宽度，以扣除侧栏和边距后的网格宽度为准。'
                  '首页、搜索和历史同步生效。放大标题字号时阈值同比提高，恢复默认则沿用原有规则。',
        labels: [for (var columns = 2; columns <= 12; columns++) '$columns 列起'],
        initial:
            settings.videoGridMinWidths ??
            ResponsiveLayoutSettings.defaultVideoGridMinWidths,
        defaults: ResponsiveLayoutSettings.defaultVideoGridMinWidths,
        useDefaultRules: settings.videoGridMinWidths == null,
        grid: true,
        draft: draft,
        onSave: onChanged,
      ),
    ),
  );
}

class _BreakpointDialog extends StatefulWidget {
  const _BreakpointDialog({
    required this.title,
    required this.description,
    required this.labels,
    required this.initial,
    required this.defaults,
    required this.onSave,
    this.grid = false,
    this.draft = false,
    this.useDefaultRules = false,
    this.minimums,
  });

  final String title, description;
  final List<String> labels;
  final List<int> initial, defaults;
  final bool grid, useDefaultRules, draft;
  final List<int>? minimums;
  final Future<void> Function(List<int>?) onSave;

  @override
  State<_BreakpointDialog> createState() => _BreakpointDialogState();
}

class _BreakpointDialogState extends State<_BreakpointDialog> {
  final _form = GlobalKey<FormState>();
  late final _controllers = [
    if (!widget.grid)
      for (final value in widget.initial) TextEditingController(text: '$value'),
  ];
  late List<int> _gridValues = [...widget.initial];
  late int _previewWidth = widget.grid ? widget.initial[2] : 0;
  var _gridResetRevision = 0;
  late bool _useDefaultRules = widget.useDefaultRules;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!(_form.currentState?.validate() ?? false)) return;
    final values = widget.grid
        ? _gridValues
        : [for (final controller in _controllers) int.parse(controller.text)];
    if (widget.grid && !ResponsiveLayoutSettings.validVideoGridWidths(values)) {
      setState(() => _error = '列数越多，切换阈值必须越大');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(widget.grid && _useDefaultRules ? null : values);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) setState(() => _error = '设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.title),
      insetPadding: widget.draft ? const EdgeInsets.all(12) : null,
      actionsPadding: widget.draft
          ? const EdgeInsets.fromLTRB(12, 0, 12, 12)
          : null,
      scrollable: true,
      content: SizedBox(
        width: widget.grid ? 560 : 420,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.description),
              const SizedBox(height: 16),
              if (widget.grid &&
                  widget.draft &&
                  !TelevisionScope.active(context))
                ResponsiveLayoutScope(
                  settings: ResponsiveLayoutSettings(
                    videoGridMinWidths: _useDefaultRules ? null : _gridValues,
                  ),
                  child: Builder(
                    builder: (context) {
                      final columns = cardGridColumns(
                        context,
                        _previewWidth.toDouble(),
                      );
                      return Column(
                        children: [
                          Text(
                            '示例网格宽度 $_previewWidth · $columns 列',
                            key: const ValueKey('setup-grid-columns'),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              for (var i = 0; i < columns; i++)
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 2,
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: CustomPaint(
                                        size: const Size(double.infinity, 44),
                                        painter: QuickSetupArt(i % 4),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Slider(
                            key: const ValueKey('setup-grid-preview-width'),
                            semanticFormatterCallback: (width) =>
                                '示例网格宽度 ${width.round()} 逻辑像素，$columns 列',
                            min: 200,
                            max: _gridValues.last > 4000 || _previewWidth > 4000
                                ? 12000
                                : 4000,
                            value: _previewWidth.toDouble(),
                            label: '$_previewWidth',
                            onChanged: (width) =>
                                setState(() => _previewWidth = width.round()),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              if (widget.grid)
                IgnorePointer(
                  ignoring: _saving,
                  child: ExcludeFocus(
                    excluding: _saving,
                    child: VideoGridBreakpointEditor(
                      key: ValueKey(_gridResetRevision),
                      values: _gridValues,
                      onSelectWidth: widget.draft
                          ? (width) => setState(() => _previewWidth = width)
                          : null,
                      onChanged: (values) => setState(() {
                        _gridValues = values;
                        _useDefaultRules = false;
                        _error = null;
                      }),
                    ),
                  ),
                ),
              for (var i = 0; i < _controllers.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: adaptiveTextFormField(
                    context,
                    key: ValueKey('layout-breakpoint-$i'),
                    controller: _controllers[i],
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: widget.labels[i],
                      suffixText: '逻辑像素',
                      helperText: '范围 ${widget.minimums?[i] ?? 600}–6000',
                    ),
                    onChanged: (_) => setState(() {
                      _useDefaultRules = false;
                      _error = null;
                    }),
                    validator: (text) {
                      final value = int.tryParse(text ?? '');
                      final minimum = widget.minimums?[i] ?? 600;
                      const maximum = 6000;
                      return value == null || value < minimum || value > maximum
                          ? '请输入 $minimum–$maximum 之间的整数'
                          : null;
                    },
                  ),
                ),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          style: widget.draft
              ? TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                )
              : null,
          onPressed: _saving
              ? null
              : () => setState(() {
                  _form.currentState?.reset();
                  _gridValues = [...widget.defaults];
                  if (widget.grid) _previewWidth = _gridValues[2];
                  _gridResetRevision++;
                  for (var i = 0; i < _controllers.length; i++) {
                    _controllers[i].text = '${widget.defaults[i]}';
                  }
                  _useDefaultRules = true;
                  _error = null;
                }),
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: widget.draft
              ? FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                )
              : null,
          onPressed: _saving ? null : _save,
          child: Text(
            _saving
                ? '保存中…'
                : widget.draft
                ? '应用到预览'
                : '保存',
          ),
        ),
      ],
    ),
  );
}
