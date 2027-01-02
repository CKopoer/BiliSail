import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/input/input_stroke.dart';
import '../../../core/input/shortcut_dispatcher.dart';
import '../../../core/presentation/input_scope.dart';
import '../../../core/presentation/keyboard_shortcuts.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../core/presentation/workspace_activity.dart';
import '../../../domain/playback_rates.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/settings_group.dart';
import '../../../shared/ui/television_step_slider.dart';
import '../../../shared/ui/television_text_field.dart';
import '../domain/shortcut_settings.dart';

class ShortcutSettingsSection extends StatelessWidget {
  const ShortcutSettingsSection({
    super.key,
    required this.settings,
    this.grouped = false,
    required this.save,
  });
  final ShortcutSettings settings;
  final bool grouped;
  final Future<void> Function(ShortcutSettings) save;
  static const pageActions = [
    ShortcutAction.closeTab,
    ShortcutAction.newTab,
    ShortcutAction.nextTab,
    ShortcutAction.previousTab,
    ShortcutAction.refresh,
    ShortcutAction.toggleSidebar,
    ShortcutAction.returnToBrowser,
    ShortcutAction.switchPlaybackWindow,
    ShortcutAction.toggleMaximized,
    ShortcutAction.bossKey,
    ShortcutAction.previousPlayback,
    ShortcutAction.nextPlayback,
  ];
  Future<void> _save(BuildContext context, ShortcutSettings value) async {
    try {
      await save(value);
    } catch (_) {
      if (context.mounted) showAppNotice(context, '设置保存失败，请重试');
    }
  }

  Future<void> _edit(BuildContext context, ShortcutAction action) async {
    await showAppDialog<ShortcutSettings>(
      context: context,
      builder: (_) =>
          _ShortcutEditor(settings: settings, action: action, save: save),
    );
    // The editor persists before closing so a failed write retains its draft.
  }

  Widget _binding(BuildContext context, ShortcutAction action) {
    final keys = settings.keysFor(action);
    final label = keys.isEmpty
        ? '未绑定'
        : keys
              .map(
                (key) => shortcutLabel(
                  key,
                  useAppleLabels: settings.useAppleDefaults,
                ),
              )
              .join(' / ');
    final usesMacLogoutKey =
        action == ShortcutAction.bossKey &&
        settings.useAppleDefaults &&
        keys.contains('Shift+Meta+Q');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(action.label),
      subtitle: Text(usesMacLogoutKey ? '$label\n与 macOS 注销快捷键相同，可改绑' : label),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '编辑快捷键',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _edit(context, action),
          ),
          Switch(
            value: settings.isEnabled(action),
            onChanged: (value) =>
                _save(context, settings.withActionEnabled(action, value)),
          ),
        ],
      ),
      onTap: () => _edit(context, action),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sections = grouped && !TelevisionScope.active(context);
    final switches = <Widget>[
      if (TelevisionScope.active(context))
        const Text('遥控器方向键移动，确认键选择，返回键退出。关闭快捷键或录制组合键时，基本导航键仍可使用。'),
      SwitchListTile.adaptive(
        contentPadding: EdgeInsets.zero,
        title: const Text('启用快捷键'),
        subtitle: const Text(
          '快捷键在应用窗口内生效。输入时保留编辑；明确绑定的标签切换组合键、侧键或 Ctrl / Command 关闭组合仍可操作标签。弹窗隔离底层；图片操作不受总开关影响。',
        ),
        value: settings.enabled,
        onChanged: (value) => _save(context, settings.withEnabled(value)),
      ),
      for (final issue in settings.issues) Text(issue),
      const _ShortcutDiagnostics(),
    ];
    final parameters = <Widget>[
      _ShortcutSlider(
        label: '前进 / 后退步长（秒）',
        value: settings.seekSeconds.toDouble(),
        min: 1,
        max: 90,
        divisions: 89,
        save: (value) =>
            _save(context, settings.withPlayback(seekSeconds: value.round())),
      ),
      _ShortcutSlider(
        label: '长按触发延迟（毫秒）',
        value: settings.holdDelayMs.toDouble(),
        min: 200,
        max: 1500,
        divisions: 26,
        save: (value) =>
            _save(context, settings.withPlayback(holdDelayMs: value.round())),
      ),
      if (sections)
        SettingChoice<double>(
          title: '长按临时倍速',
          subtitle: '触摸长按视频画面或长按快进键，松开恢复原倍速。',
          menu: true,
          value: settings.holdRate,
          choices: {
            for (final rate in PlaybackRates.values.where((rate) => rate > 1))
              rate: '${rate}x',
          },
          onChanged: (rate) =>
              _save(context, settings.withPlayback(holdRate: rate)),
        )
      else
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('长按临时倍速'),
          subtitle: const Text('触摸长按视频画面或长按快进键，松开恢复原倍速。'),
          trailing: DropdownButton<double>(
            value: settings.holdRate,
            items: [
              for (final rate in PlaybackRates.values.where((rate) => rate > 1))
                DropdownMenuItem(value: rate, child: Text('${rate}x')),
            ],
            onChanged: (rate) {
              if (rate != null) {
                _save(context, settings.withPlayback(holdRate: rate));
              }
            },
          ),
        ),
    ];
    final reset = Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: () => _save(
          context,
          ShortcutSettings.defaults(
            useAppleDefaults: settings.useAppleDefaults,
            desktopShortcuts: settings.desktopShortcuts,
          ),
        ),
        child: const Text('恢复默认快捷键'),
      ),
    );
    final supportedPages = pageActions.where(settings.supportsAction);
    final playerActions = ShortcutAction.values.where(
      (action) =>
          settings.supportsAction(action) && !pageActions.contains(action),
    );
    final decoration = SettingsRowDecoration.maybeOf(context);
    Widget bindings(String title, Iterable<ShortcutAction> actions) {
      final target = decoration?.target;
      final reveal = actions.any((action) => action.label == target?.title);
      Widget binding(ShortcutAction action) {
        final tile = _binding(context, action);
        return decoration?.decorate(tile) ?? tile;
      }

      return ExpansionTile(
        key: PageStorageKey((title, reveal ? target : null)),
        initiallyExpanded: reveal,
        tilePadding: EdgeInsets.zero,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(title),
        children: [for (final action in actions) binding(action)],
      );
    }

    if (sections) {
      return Column(
        children: [
          SettingsGroup('快捷键', [
            ...switches,
            bindings('标签页与页面', supportedPages),
            bindings('播放控制', playerActions),
            reset,
          ]),
          SettingsGroup('快进与长按', parameters),
        ],
      );
    }
    final controls = <Widget>[
      ...switches,
      const ListTile(contentPadding: EdgeInsets.zero, title: Text('标签页与页面')),
      for (final action in pageActions.where(settings.supportsAction))
        _binding(context, action),
      const ListTile(contentPadding: EdgeInsets.zero, title: Text('播放控制')),
      ...parameters,
      for (final action in playerActions) _binding(context, action),
      reset,
    ];
    return grouped
        ? SettingsGroup('快捷键', controls)
        : Column(children: controls);
  }
}

class _ShortcutSlider extends StatefulWidget implements NamedSetting {
  const _ShortcutSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.save,
  });
  final String label;
  @override
  String get title => label;
  final double value, min, max;
  final int divisions;
  final ValueChanged<double> save;
  @override
  State<_ShortcutSlider> createState() => _ShortcutSliderState();
}

class _ShortcutSliderState extends State<_ShortcutSlider> {
  double? _drag;
  @override
  Widget build(BuildContext context) {
    if (TelevisionScope.active(context)) {
      return TelevisionStepSlider(
        label: widget.label,
        value: widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        fractionDigits: widget.max <= 3 ? 2 : 0,
        save: widget.save,
      );
    }
    return SettingControlRow(
      title:
          '${widget.label}：${(_drag ?? widget.value).toStringAsFixed(widget.max <= 3 ? 2 : 0)}',
      child: Slider(
        value: _drag ?? widget.value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions,
        onChanged: (value) => setState(() => _drag = value),
        onChangeEnd: (value) {
          setState(() => _drag = null);
          widget.save(value);
        },
      ),
    );
  }
}

class _ShortcutEditor extends StatefulWidget {
  const _ShortcutEditor({
    required this.settings,
    required this.action,
    required this.save,
  });
  final Future<void> Function(ShortcutSettings) save;
  final ShortcutSettings settings;
  final ShortcutAction action;
  @override
  State<_ShortcutEditor> createState() => _ShortcutEditorState();
}

class _ShortcutEditorState extends State<_ShortcutEditor> {
  late final TextEditingController _text = TextEditingController(
    text: widget.settings.keysFor(widget.action).join(', '),
  );
  String? _error;
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _record() async {
    final key = await showAppDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ShortcutRecorder(),
    );
    if (mounted && key != null) {
      _text.text = key;
      setState(() => _error = null);
    }
  }

  Future<void> _submit() async {
    final raw = _text.text
        .split(',')
        .map((key) => key.trim())
        .where((key) => key.isNotEmpty);
    final parsed = raw.map(ShortcutSettings.canonicalKey).toList();
    if (parsed.any((key) => key == null)) {
      setState(() => _error = '键名无效，例如 Space、Ctrl+K、Command+K、MouseBack');
      return;
    }
    final candidate = widget.settings.withKeys(
      widget.action,
      parsed.whereType<String>().toSet().toList(),
    );
    if (candidate.conflict != null) {
      setState(() => _error = candidate.conflict);
      return;
    }
    try {
      await widget.save(candidate);
      if (mounted) Navigator.pop(context, candidate);
    } catch (_) {
      if (mounted) setState(() => _error = '设置保存失败，请重试；当前键位尚未生效');
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.action.label),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '输入键名，以逗号分隔多个键位；留空解除绑定。鼠标侧键为 MouseBack / MouseForward，也可使用录制按钮。',
            ),
            const SizedBox(height: 12),
            if (TelevisionScope.active(context)) ...[
              TelevisionTextField(
                controller: _text,
                label: '快捷键',
                autofocus: true,
              ),
              if (_error case final error?)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ] else
              TextField(
                controller: _text,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '快捷键',
                  hintText: widget.settings.useAppleDefaults
                      ? '例如 Command+W, MouseBack'
                      : '例如 Ctrl+W, MouseBack',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
              ),
            TextButton.icon(
              onPressed: _record,
              icon: const Icon(Icons.keyboard),
              label: const Text('录制组合键'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: _submit, child: const Text('保存')),
    ],
  );
}

class _ShortcutRecorder extends StatefulWidget {
  const _ShortcutRecorder();
  @override
  State<_ShortcutRecorder> createState() => _ShortcutRecorderState();
}

class _ShortcutRecorderState extends State<_ShortcutRecorder> {
  ShortcutDispatcher<Object>? _dispatcher;
  String? _candidate, _identity;
  FutureOr<CommandOutcome> _capture(InputStroke stroke) {
    if (stroke.phase == InputPhase.down &&
        stroke.chord != null &&
        _candidate == null) {
      _candidate = stroke.chord.toString();
      _identity = stroke.identity;
      setState(() {});
    }
    if (stroke.phase == InputPhase.up && stroke.identity == _identity) {
      Navigator.pop(context, _candidate);
    }
    return CommandOutcome.completed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dispatcher = InputScope.of<Object>(context)?.dispatcher;
    _dispatcher?.recording = _capture;
  }

  @override
  void dispose() {
    if (_dispatcher?.recording == _capture) _dispatcher?.recording = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('按下键盘或鼠标侧键'),
    scrollable: true,
    content: Text(
      _candidate == null
          ? '按下键盘按键或鼠标侧键。支持 Ctrl / Alt / Shift / Meta 组合键；侧键在整个应用客户区均可录制。'
          : '已识别 $_candidate，释放按键后完成录制。',
    ),
    actions: [
      TextButton(
        autofocus: TelevisionScope.active(context),
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}

class _ShortcutDiagnostics extends StatefulWidget {
  const _ShortcutDiagnostics();
  @override
  State<_ShortcutDiagnostics> createState() => _ShortcutDiagnosticsState();
}

class _ShortcutDiagnosticsState extends State<_ShortcutDiagnostics> {
  ShortcutDispatcher<Object>? _input;
  Timer? _poll;
  bool _enabled = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _input = InputScope.of<Object>(context)?.dispatcher;
    if (!WorkspaceActivity.isActive(context)) _stop();
  }

  void _stop() {
    _poll?.cancel();
    _poll = null;
    _enabled = false;
    _input?.diagnosticsEnabled = false;
    _input?.diagnostics.clear();
  }

  void _toggle(bool value) {
    if (!value) {
      setState(_stop);
      return;
    }
    _enabled = true;
    _input?.diagnosticsEnabled = true;
    _poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
    setState(() {});
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('快捷键诊断（本次运行）'),
        subtitle: const Text('最多保留 256 条输入与分发结果。输入框只记录保护原因，关闭后清空。'),
        value: _enabled,
        onChanged: _input == null ? null : _toggle,
      ),
      if (_enabled) ...[
        Text('已捕获 ${_input?.diagnostics.length ?? 0} 条'),
        for (final entry
            in (_input?.diagnostics.reversed.take(8) ?? <InputTrace<Object>>[]))
          Text(
            '#${entry.sequence} ${(entry.elapsedMicros ?? 0) ~/ 1000}ms ${entry.device.name} ${entry.phase.name} '
            '${entry.chord ?? "输入保护"} ${entry.fallback ? "物理回退" : "逻辑匹配"} → '
            '${entry.result.command ?? ""} ${entry.result.reason.name} '
            '${entry.result.scope?.name ?? ""} ${entry.result.ownerGeneration ?? ""}'
            '${entry.logicalKeyId == null ? "" : " logical=${entry.logicalKeyId} physical=${entry.physicalKeyId}"}'
            '${entry.buttons == null ? "" : " buttons=${entry.buttons}"}',
          ),
      ],
    ],
  );
}
