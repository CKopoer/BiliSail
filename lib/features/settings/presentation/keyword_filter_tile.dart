import 'package:material_ui/material_ui.dart';

import '../../../domain/keyword_index.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/television_form_field.dart';

final class KeywordFilterTile extends StatelessWidget {
  const KeywordFilterTile({
    super.key,
    required this.label,
    required this.words,
    required this.onChanged,
    this.maximum = KeywordIndex.maximumKeywords,
    this.emptyText = '未设置',
  });

  static const _keywordPreviewCount = 3;
  final String label, emptyText;
  final List<String> words;
  final int maximum;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) => ListTile(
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
      if (!context.mounted || result == null) return;
      onChanged(result);
    },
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
  static const _wordLength = KeywordIndex.maximumKeywordLength;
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
