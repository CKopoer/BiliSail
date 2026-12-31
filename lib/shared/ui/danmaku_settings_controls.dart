import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';
import '../../features/settings/domain/app_settings.dart';
import 'settings_group.dart';
import 'system_font_picker.dart';
import 'television_step_slider.dart';
import 'television_text_field.dart';

/// Shared editor for global settings and the in-player dialog.
final class DanmakuSettingsControls extends StatefulWidget {
  const DanmakuSettingsControls({
    super.key,
    required this.settings,
    this.grouped = false,
    required this.save,
  });
  final bool grouped;
  final AppSettings settings;
  final Future<void> Function(AppSettings Function(AppSettings)) save;
  @override
  State<DanmakuSettingsControls> createState() =>
      _DanmakuSettingsControlsState();
}

final class _DanmakuSettingsControlsState
    extends State<DanmakuSettingsControls> {
  final _word = TextEditingController();
  late final _offset = TextEditingController(
    text: _seconds(widget.settings.danmakuOffset),
  );
  final _offsetFocus = FocusNode();
  String? _error;

  static String _seconds(Duration value) =>
      (value.inMilliseconds / 1000).toString();
  @override
  void didUpdateWidget(covariant DanmakuSettingsControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_offsetFocus.hasFocus &&
        oldWidget.settings.danmakuOffset != widget.settings.danmakuOffset) {
      _offset.text = _seconds(widget.settings.danmakuOffset);
    }
  }

  @override
  void dispose() {
    _word.dispose();
    _offset.dispose();
    _offsetFocus.dispose();
    super.dispose();
  }

  Future<void> _save(AppSettings Function(AppSettings) change) async {
    try {
      await widget.save(change);
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = '设置保存失败，请重试');
    }
  }

  Widget _toggle(
    String title,
    bool value,
    AppSettings Function(AppSettings, bool) change,
  ) => SwitchListTile.adaptive(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: value,
    onChanged: (v) => _save((s) => change(s, v)),
  );

  Widget _slider(
    String title,
    String key,
    double value,
    double min,
    double max,
    AppSettings Function(AppSettings, double) change, {
    int? divisions,
    String suffix = '',
  }) => _DanmakuSlider(
    key: ValueKey(key),
    grouped: widget.grouped,
    title: title,
    value: value,
    min: min,
    max: max,
    divisions: divisions,
    suffix: suffix,
    save: (v) => _save((s) => change(s, v)),
  );

  Widget _choice<T extends Object>(
    String title,
    String key,
    T value,
    Map<T, String> choices,
    AppSettings Function(AppSettings, T) change,
  ) {
    if (widget.grouped && !TelevisionScope.active(context)) {
      return SettingChoice<T>(
        key: ValueKey(key),
        title: title,
        value: value,
        choices: choices,
        menu: key == 'danmaku-font',
        onChanged: (v) => _save((s) => change(s, v)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        DropdownButton<T>(
          key: ValueKey(key),
          isExpanded: true,
          value: value,
          items: [
            for (final e in choices.entries)
              DropdownMenuItem(value: e.key, child: Text(e.value)),
          ],
          onChanged: (v) {
            if (v != null) _save((s) => change(s, v));
          },
        ),
      ],
    );
  }

  Future<void> _setOffset() async {
    final seconds = double.tryParse(_offset.text.trim());
    if (seconds == null || !seconds.isFinite || seconds < -60 || seconds > 60) {
      setState(() => _error = '弹幕偏移请输入 -60 到 60 秒');
      return;
    }
    _offsetFocus.unfocus();
    await _save(
      (s) => s.copyWith(
        danmakuOffset: Duration(milliseconds: (seconds * 1000).round()),
      ),
    );
    if (mounted) _offset.text = _seconds(widget.settings.danmakuOffset);
  }

  Future<void> _adjustOffset(Duration delta, {bool reset = false}) async {
    _offsetFocus.unfocus();
    await _save(
      (s) => s.copyWith(
        danmakuOffset: reset ? Duration.zero : s.danmakuOffset + delta,
      ),
    );
    if (mounted) _offset.text = _seconds(widget.settings.danmakuOffset);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final tv = TelevisionScope.active(context);
    void removeWord(String word) {
      _save(
        (s) => s.copyWith(
          danmakuBlockedWords: s.danmakuBlockedWords
              .where((v) => v != word)
              .toList(),
        ),
      );
    }

    final visible = _toggle(
      '显示弹幕',
      s.danmakuEnabled,
      (s, v) => s.copyWith(danmakuEnabled: v),
    );
    final interaction = SwitchListTile.adaptive(
      contentPadding: EdgeInsets.zero,
      title: const Text('弹幕互动'),
      subtitle: const Text('点按、鼠标悬停或右键选择弹幕，可点赞、复制或举报。直播、课程和离线仅支持复制。'),
      value: s.danmakuInteractionEnabled,
      onChanged: (v) => _save((s) => s.copyWith(danmakuInteractionEnabled: v)),
    );
    final scroll = _toggle(
      '隐藏滚动弹幕',
      !s.danmakuScrollEnabled,
      (s, v) => s.copyWith(danmakuScrollEnabled: !v),
    );
    final area = <Widget>[
      _slider(
        '显示区域',
        'danmaku-area',
        s.danmakuArea,
        .25,
        1,
        (s, v) => s.copyWith(danmakuArea: v),
      ),
      const Text('从顶部向下使用的最大区域，弹幕较少时不会铺满。'),
    ];
    final size = _slider(
      '字号缩放',
      'danmaku-font-scale',
      s.danmakuFontScale,
      .2,
      1.5,
      (s, v) => s.copyWith(danmakuFontScale: v),
      suffix: '×',
    );
    final speed = _slider(
      '滚动速度',
      'danmaku-speed',
      s.danmakuSpeed,
      .5,
      2,
      (s, v) => s.copyWith(danmakuSpeed: v),
      suffix: '×',
    );
    final spacing = <Widget>[
      _slider(
        '弹幕行距',
        'danmaku-line-spacing',
        s.danmakuLineSpacing,
        0,
        100,
        (s, v) => s.copyWith(danmakuLineSpacing: v),
        divisions: 100,
        suffix: ' px',
      ),
      const Text('上一行文字底部到下一行文字顶部的距离，0 时两行紧挨着。'),
    ];
    final opacity = _slider(
      '不透明度',
      'danmaku-opacity',
      s.danmakuOpacity,
      .2,
      1,
      (s, v) => s.copyWith(danmakuOpacity: v),
    );
    final topMargin = _slider(
      '顶部距离',
      'danmaku-top-margin',
      s.danmakuTopMargin,
      0,
      200,
      (s, v) => s.copyWith(danmakuTopMargin: v),
      divisions: 50,
      suffix: ' px',
    );
    final limits = <Widget>[
      _slider(
        '同屏数量（0 为自动）',
        'danmaku-on-screen',
        s.danmakuMaxOnScreen.toDouble(),
        0,
        120,
        (s, v) => s.copyWith(danmakuMaxOnScreen: v.round()),
        divisions: 120,
        suffix: ' 条',
      ),
      const Text('同屏最多 120 条；实际数量还受每秒数量、显示区域和防重叠轨道限制。'),
      if (TelevisionScope.maybeOf(context) case final scope?
          when scope.enabled && scope.economy)
        Text(
          '节省模式当前同屏上限为 ${scope.danmakuLimit(s.danmakuMaxOnScreen)} 条，保留原有设置。',
        ),
      _slider(
        '每秒最大数量（0 为不限）',
        'danmaku-density',
        s.danmakuMaxPerSecond.toDouble(),
        0,
        100,
        (s, v) => s.copyWith(danmakuMaxPerSecond: v.round()),
        divisions: 100,
        suffix: ' 条',
      ),
    ];
    final font = <Widget>[
      _choice('弹幕字体', 'danmaku-font', s.danmakuFont, {
        DanmakuFontPreference.system: '系统默认',
        DanmakuFontPreference.harmonyOsSans: 'HarmonyOS Sans',
        DanmakuFontPreference.douyinSans: '抖音美好体',
        if (s.danmakuFont == DanmakuFontPreference.installed)
          DanmakuFontPreference.installed: '系统字体：${s.danmakuSystemFontFamily}',
      }, (s, v) => s.copyWith(danmakuFont: v)),
      SystemFontPicker(
        family: s.danmakuFont == DanmakuFontPreference.installed
            ? s.danmakuSystemFontFamily
            : null,
        onSelected: (family) => _save(
          (s) => s.copyWith(
            danmakuFont: DanmakuFontPreference.installed,
            danmakuSystemFontFamily: family,
          ),
        ),
      ),
    ];
    final offset = <Widget>[
      const SizedBox(height: 12),
      const Text('弹幕偏移（秒）'),
      const Text('正数延后，负数提前；直播仅支持延后', style: TextStyle(fontSize: 12)),
      const SizedBox(height: 6),
      if (tv)
        TelevisionTextField(
          key: const ValueKey('danmaku-offset'),
          controller: _offset,
          label: '弹幕偏移（秒）',
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          onChanged: (_) => _setOffset(),
        )
      else
        TextField(
          key: const ValueKey('danmaku-offset'),
          controller: _offset,
          focusNode: _offsetFocus,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          onSubmitted: (_) => _setOffset(),
          decoration: InputDecoration(
            isDense: true,
            suffixText: '秒',
            suffixIcon: IconButton(
              tooltip: '应用弹幕偏移',
              onPressed: _setOffset,
              icon: const Icon(Icons.check),
            ),
          ),
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: () => _adjustOffset(const Duration(seconds: -1)),
            child: const Text('-1 秒'),
          ),
          TextButton(
            onPressed: () => _adjustOffset(const Duration(seconds: 1)),
            child: const Text('+1 秒'),
          ),
          TextButton(
            onPressed: () => _adjustOffset(Duration.zero, reset: true),
            child: const Text('重置偏移'),
          ),
        ],
      ),
    ];
    final style = <Widget>[
      _toggle('字体加粗', s.danmakuBold, (s, v) => s.copyWith(danmakuBold: v)),
      _choice('弹幕样式', 'danmaku-style', s.danmakuStyle, const {
        DanmakuStylePreference.shadow: '阴影',
        DanmakuStylePreference.stroke: '描边',
        DanmakuStylePreference.plain: '无效果',
      }, (s, v) => s.copyWith(danmakuStyle: v)),
    ];
    final filter = <Widget>[
      _toggle(
        '合并重复弹幕',
        s.danmakuMergeDuplicates,
        (s, v) => s.copyWith(danmakuMergeDuplicates: v),
      ),
      _slider(
        '屏蔽等级（0 为不屏蔽，仅点播）',
        'danmaku-weight',
        s.danmakuMinimumWeight.toDouble(),
        0,
        10,
        (s, v) => s.copyWith(danmakuMinimumWeight: v.round()),
        divisions: 10,
        suffix: ' 级',
      ),
    ];
    final vip = _toggle(
      '显示会员彩色弹幕',
      s.danmakuShowVip,
      (s, v) => s.copyWith(danmakuShowVip: v),
    );
    final colored = _toggle(
      '屏蔽彩色弹幕',
      s.danmakuBlockColored,
      (s, v) => s.copyWith(danmakuBlockColored: v),
    );
    final fixed = <Widget>[
      _toggle(
        '顶部弹幕',
        s.danmakuTopEnabled,
        (s, v) => s.copyWith(danmakuTopEnabled: v),
      ),
      _toggle(
        '底部弹幕',
        s.danmakuBottomEnabled,
        (s, v) => s.copyWith(danmakuBottomEnabled: v),
      ),
    ];
    final keywords = <Widget>[
      const Text('关键词屏蔽（最多 200 项，每项 100 字）'),
      if (tv)
        TelevisionTextField(
          key: const ValueKey('danmaku-blocked-word'),
          controller: _word,
          label: '输入要屏蔽的关键词',
          maxLength: 100,
        )
      else
        TextField(
          key: const ValueKey('danmaku-blocked-word'),
          controller: _word,
          maxLength: 100,
          decoration: const InputDecoration(hintText: '输入要屏蔽的关键词'),
        ),
      TextButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('添加关键词'),
        onPressed: () async {
          final word = _word.text.trim();
          if (word.isEmpty) return;
          await _save(
            (s) => s.copyWith(
              danmakuBlockedWords: [...s.danmakuBlockedWords, word],
            ),
          );
          if (mounted && _error == null) _word.clear();
        },
      ),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final word in s.danmakuBlockedWords)
            if (tv)
              OutlinedButton.icon(
                icon: const Icon(Icons.close),
                label: Text('取消屏蔽 $word'),
                onPressed: () => removeWord(word),
              )
            else
              InputChip(label: Text(word), onDeleted: () => removeWord(word)),
        ],
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.grouped) ...[
          SettingsGroup('弹幕显示', [
            visible,
            interaction,
            ...area,
            opacity,
            speed,
            ...offset,
          ]),
          SettingsGroup('字体与样式', [
            ...font,
            size,
            ...style,
            ...spacing,
            topMargin,
          ]),
          SettingsGroup('数量与类型', [...limits, scroll, ...fixed, vip]),
          SettingsGroup('过滤与屏蔽', [...filter, colored, ...keywords]),
        ] else ...[
          visible,
          interaction,
          scroll,
          ...area,
          size,
          speed,
          ...spacing,
          opacity,
          topMargin,
          ...limits,
          ...font,
          ...offset,
          ...style,
          ...filter,
          vip,
          colored,
          ...fixed,
          ...keywords,
        ],
        if (_error != null)
          Text(
            _error ?? '',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

final class _DanmakuSlider extends StatefulWidget {
  const _DanmakuSlider({
    super.key,
    required this.title,
    required this.grouped,
    required this.value,
    required this.min,
    required this.max,
    required this.save,
    required this.suffix,
    this.divisions,
  });
  final String title, suffix;
  final bool grouped;
  final double value, min, max;
  final int? divisions;
  final Future<void> Function(double) save;
  @override
  State<_DanmakuSlider> createState() => _DanmakuSliderState();
}

final class _DanmakuSliderState extends State<_DanmakuSlider> {
  double? _draft;
  @override
  Widget build(BuildContext context) {
    final value = (_draft ?? widget.value).clamp(widget.min, widget.max);
    if (TelevisionScope.active(context)) {
      return TelevisionStepSlider(
        label: widget.title,
        suffix: widget.suffix,
        value: value,
        min: widget.min,
        max: widget.max,
        divisions: widget.divisions ?? ((widget.max - widget.min) * 20).round(),
        fractionDigits: widget.max > 3 ? 0 : 2,
        save: widget.save,
      );
    }
    final label =
        '${widget.title}  ${value.toStringAsFixed(widget.max > 3 ? 0 : 2)}${widget.suffix}';
    final slider = Slider(
      value: value,
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions ?? ((widget.max - widget.min) * 20).round(),
      onChanged: (v) => setState(() => _draft = v),
      onChangeEnd: (v) async {
        await widget.save(v);
        if (mounted) setState(() => _draft = null);
      },
    );
    if (widget.grouped) return SettingControlRow(title: label, child: slider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 12), child: Text(label)),
        slider,
      ],
    );
  }
}
