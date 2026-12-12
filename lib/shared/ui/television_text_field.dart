import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform/text_input_settings.dart';
import '../../core/presentation/workspace_activity.dart';
import 'app_dialog.dart';
import 'bili_icons.dart';

/// The workspace opens search discovery. Local filters open their own editor
/// and display the active filter on the button when space permits.
class TelevisionSearchButton extends StatelessWidget {
  const TelevisionSearchButton({
    super.key,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.iconOnly = false,
    this.tooltip = '搜索',
    this.query = '',
  });

  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus, iconOnly;
  final String tooltip, query;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
      final label = query.isEmpty ? '搜索' : query;
      if (iconOnly || constraints.maxWidth < 80 * scale || scale > 1.25) {
        return IconButton.filledTonal(
          focusNode: focusNode,
          autofocus: autofocus,
          tooltip: query.isEmpty ? tooltip : '$tooltip · $query',
          onPressed: onPressed,
          icon: Icon(query.isEmpty ? BiliIcons.search : Icons.saved_search),
        );
      }
      final button = FilledButton.tonalIcon(
        focusNode: focusNode,
        autofocus: autofocus,
        onPressed: onPressed,
        icon: const Icon(BiliIcons.search, size: 20),
        label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        style: FilledButton.styleFrom(
          minimumSize: const Size(80, 44),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      );
      return tooltip == label
          ? button
          : Tooltip(message: tooltip, child: button);
    },
  );
}

/// Focus and IME completion never submit. Only the editor's explicit search
/// action applies a local filter. Other fields return a draft on Save.
class TelevisionTextField extends StatefulWidget {
  const TelevisionTextField({
    super.key,
    required this.controller,
    required this.label,
    this.autofocus = false,
    this.focusNode,
    this.maxLength,
    this.onChanged,
    this.onDraftPreview,
    this.onSearch,
    this.enabled = true,
    this.fallbackHint,
    this.stillCurrent,
    this.multiline = false,
    this.obscureText = false,
    this.keyboardType,
    this.inputFormatters,
  }) : assert(!multiline || !obscureText),
       assert(onSearch == null || !obscureText);

  final TextEditingController controller;
  final FocusNode? focusNode;
  final int? maxLength;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  /// Opt in to previewing edits before Save. Null restores the committed
  /// display on close. A saved edit can end with the original text again.
  final ValueChanged<String?>? onDraftPreview;
  final ValueChanged<String>? onSearch;
  final String label;
  final bool autofocus, multiline, obscureText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final String? fallbackHint;
  final bool Function()? stillCurrent;

  @override
  State<TelevisionTextField> createState() => _TelevisionTextFieldState();
}

class _TelevisionTextFieldState extends State<TelevisionTextField> {
  final _focus = FocusNode(debugLabel: 'TV text entry');
  bool _open = false;
  String? _preview;
  ModalRoute<Object?>? _editor;
  bool Function()? _valid;

  // A parent form can disappear beneath the editor, e.g. on account reset.
  // Remove exactly our own route, never a newer dialog above it.
  void _checkOwner() {
    final editor = _editor;
    if (editor == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (editor == _editor &&
          editor.isActive &&
          (!mounted || _valid?.call() != true)) {
        editor.navigator?.removeRoute(editor);
      }
    });
  }

  @override
  void didUpdateWidget(TelevisionTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _checkOwner();
  }

  Future<void> _edit() async {
    if (_open) return;
    _open = true;
    final controller = widget.controller;
    final original = controller.value;
    final current = widget.stillCurrent;
    final source = widget;
    final preview = source.onDraftPreview;
    void previewDraft(String text) {
      if (!mounted || text == (_preview ?? original.text)) return;
      setState(() => _preview = text);
      preview?.call(text);
    }

    bool valid() =>
        mounted &&
        widget.enabled &&
        identical(controller, widget.controller) &&
        original == controller.value &&
        (context.getInheritedWidgetOfExactType<WorkspaceActivity>()?.active ??
            true) &&
        (current?.call() ?? true);
    _valid = valid;
    try {
      final result = await showAppDialog<TextEditingValue>(
        context: context,
        builder: (context) {
          _editor = ModalRoute.of(context);
          _checkOwner();
          return _TextEditor(
            label: source.label,
            search: source.onSearch != null,
            initial: original,
            maxLength: source.maxLength,
            fallbackHint: source.fallbackHint,
            multiline: source.multiline,
            obscureText: source.obscureText,
            keyboardType: source.keyboardType,
            inputFormatters: source.inputFormatters,
            onDraftPreview: preview == null ? null : previewDraft,
            valid: valid,
          );
        },
      );
      if (!mounted || !valid() || ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      if (result != null) {
        controller.value = result;
        if (mounted) widget.onSearch?.call(result.text);
        if (mounted && (original.text != result.text || _preview != null)) {
          widget.onChanged?.call(result.text);
        }
      }
      if (mounted) (widget.focusNode ?? _focus).requestFocus();
    } finally {
      if (_preview != null) {
        if (mounted) setState(() => _preview = null);
        preview?.call(null);
      }
      _open = false;
      _editor = null;
      _valid = null;
    }
  }

  @override
  void dispose() {
    _checkOwner();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onSearch != null) {
      return ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (_, value, _) => TelevisionSearchButton(
          autofocus: widget.autofocus,
          focusNode: widget.focusNode ?? _focus,
          tooltip: widget.label,
          query: value.text.trim(),
          onPressed: widget.enabled ? _edit : null,
        ),
      );
    }
    return OutlinedButton.icon(
      autofocus: widget.autofocus,
      focusNode: widget.focusNode ?? _focus,
      onPressed: widget.enabled ? _edit : null,
      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
      icon: const Icon(Icons.edit_outlined),
      label: ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (_, value, _) {
          final text = _preview ?? value.text;
          return Text(
            text.isEmpty
                ? widget.label
                : widget.obscureText
                ? '${widget.label} · ••••'
                : text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        },
      ),
    );
  }
}

class _TextEditor extends StatefulWidget {
  const _TextEditor({
    required this.label,
    required this.search,
    required this.initial,
    required this.maxLength,
    required this.fallbackHint,
    required this.multiline,
    required this.obscureText,
    required this.keyboardType,
    required this.inputFormatters,
    required this.onDraftPreview,
    required this.valid,
  });

  final String label;
  final bool search;
  final String? fallbackHint;
  final TextEditingValue initial;
  final int? maxLength;
  final bool multiline, obscureText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onDraftPreview;
  final bool Function() valid;

  @override
  State<_TextEditor> createState() => _TextEditorState();
}

class _TextEditorState extends State<_TextEditor> with WidgetsBindingObserver {
  static const _settings = TextInputSettings();
  late final _draft = TextEditingController.fromValue(widget.initial);
  final _field = FocusNode();
  final _save = FocusNode();
  final _first = FocusNode();
  bool? _available;
  bool _panel = false, _upper = false, _openingSettings = false;
  bool _keyboardVisible = false, _settingsError = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _field.addListener(_focusChanged);
    if (widget.onDraftPreview != null) _draft.addListener(_previewDraft);
    unawaited(_probe());
  }

  void _previewDraft() {
    if (_current) widget.onDraftPreview?.call(_draft.text);
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  bool get _current =>
      mounted && widget.valid() && ModalRoute.of(context)?.isCurrent == true;

  Future<void> _probe() async {
    final generation = ++_generation;
    final available = await _settings.available();
    if (!_current || generation != _generation) return;
    setState(() {
      _available = available;
      _settingsError = false;
      _panel = !available;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_current && generation == _generation) {
        (_panel ? _first : _field).requestFocus();
      }
    });
  }

  Future<void> _openSettings() async {
    if (_openingSettings) return;
    _openingSettings = true;
    final generation = ++_generation;
    final opened = await _settings.openSettings();
    if (!_current || generation != _generation) return;
    if (!opened) {
      _openingSettings = false;
      setState(() => _settingsError = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_openingSettings) return;
    _openingSettings = false;
    if (_current) unawaited(_probe());
  }

  @override
  void didChangeMetrics() {
    final visible = View.of(context).viewInsets.bottom > 0;
    if (_keyboardVisible && !visible && _field.hasFocus && _current) {
      _save.requestFocus();
    }
    _keyboardVisible = visible;
  }

  void _insert(String text, {bool backspace = false}) {
    final value = _draft.value;
    final selection = value.selection;
    final end = selection.isValid ? selection.end : value.text.length;
    var start = selection.isValid ? selection.start : end;
    if (backspace && start == end && start > 0) {
      start -= value.text.substring(0, start).characters.last.length;
    }
    final updated = value.text.replaceRange(start, end, text);
    final limit = widget.maxLength;
    if (limit != null && !backspace && updated.characters.length > limit) {
      return;
    }
    var next = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
    // The character panel bypasses TextField's IME formatting pipeline.
    for (final formatter
        in widget.inputFormatters ?? const <TextInputFormatter>[]) {
      next = formatter.formatEditUpdate(value, next);
    }
    _draft.value = next;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _field.removeListener(_focusChanged);
    _field.dispose();
    _save.dispose();
    _first.dispose();
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final letters = _upper
        ? 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'
        : 'abcdefghijklmnopqrstuvwxyz';
    final numeric =
        widget.keyboardType == TextInputType.number ||
        widget.keyboardType == TextInputType.phone;
    final keys = numeric
        ? '0123456789+-'
        : '${letters}0123456789.,!?-_@:/+=#%&';
    return PopScope<TextEditingValue>(
      canPop: !_field.hasFocus,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && _field.hasFocus) _save.requestFocus();
      },
      child: Dialog(
        // The floating Android TV keyboard can cover the lower half of the
        // screen without reporting a bottom view inset.
        alignment: widget.search && !_panel ? const Alignment(0, -.55) : null,
        insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: SizedBox(
          width: 760,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_available == null)
                  const LinearProgressIndicator()
                else if (_panel)
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _draft,
                    builder: (_, value, _) => InputDecorator(
                      decoration: InputDecoration(
                        labelText: widget.label,
                        counterText: widget.maxLength == null
                            ? null
                            : '${value.text.characters.length}/${widget.maxLength}',
                      ),
                      child: Text(
                        widget.obscureText
                            ? '•' * value.text.characters.length
                            : value.text,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                else
                  TextField(
                    focusNode: _field,
                    controller: _draft,
                    maxLength: widget.maxLength,
                    obscureText: widget.obscureText,
                    keyboardType: widget.keyboardType,
                    inputFormatters: widget.inputFormatters,
                    enableInteractiveSelection: !widget.obscureText,
                    enableIMEPersonalizedLearning: !widget.obscureText,
                    enableSuggestions: !widget.obscureText,
                    autocorrect: !widget.obscureText,
                    autofillHints: null,
                    decoration: InputDecoration(labelText: widget.label),
                    maxLines: widget.multiline ? 3 : 1,
                    textInputAction: widget.multiline
                        ? TextInputAction.newline
                        : TextInputAction.done,
                    onEditingComplete: _save.requestFocus,
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      focusNode: _save,
                      onPressed: () => Navigator.pop(
                        context,
                        _draft.value.copyWith(composing: TextRange.empty),
                      ),
                      child: Text(widget.search ? '搜索' : '保存'),
                    ),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: _draft.clear,
                      child: const Text('清空'),
                    ),
                    if (!_panel)
                      TextButton(
                        onPressed: () {
                          _generation++;
                          setState(() => _panel = true);
                          _first.requestFocus();
                        },
                        child: const Text('字符面板'),
                      ),
                    TextButton(
                      onPressed: _probe,
                      child: Text(_panel ? '重试输入法' : '系统输入法'),
                    ),
                    TextButton(
                      onPressed: _openSettings,
                      child: const Text('输入法设置'),
                    ),
                  ],
                ),
                if (_settingsError) const Text('无法打开系统设置，请从电视设置中启用输入法。'),
                if (_panel) ...[
                  if (_available == false)
                    Text(
                      '未检测到可用输入法。中文输入需启用系统中文输入法。${widget.fallbackHint ?? ''}',
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (final character in keys.split(''))
                        OutlinedButton(
                          focusNode: character == keys[0] ? _first : null,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: () => _insert(character),
                          child: Text(character),
                        ),
                      if (!numeric)
                        OutlinedButton(
                          onPressed: () => setState(() => _upper = !_upper),
                          child: const Text('大小写'),
                        ),
                      if (!numeric)
                        OutlinedButton(
                          onPressed: () => _insert(' '),
                          child: const Text('空格'),
                        ),
                      OutlinedButton(
                        onPressed: () => _insert('', backspace: true),
                        child: const Text('删除'),
                      ),
                      if (widget.multiline)
                        OutlinedButton(
                          onPressed: () => _insert('\n'),
                          child: const Text('换行'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
