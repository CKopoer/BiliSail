import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/presentation/television_scope.dart';
import '../../features/feed/application/favorite_folder_controller.dart';
import '../../features/feed/domain/favorite_folder_repository.dart';
import 'app_dialog.dart';
import 'television_form_field.dart';

Future<FavoriteFolderInfo?> showFavoriteFolderEditor(
  BuildContext context, {
  required String scope,
  String? folderId,
}) {
  final target = FavoriteFolderEditorTarget(id: folderId, scope: scope);
  return showAppDialog<FavoriteFolderInfo>(
    context: context,
    barrierDismissible: false,
    builder: (_) => FavoriteFolderEditDialog(target: target),
  );
}

final class FavoriteFolderEditDialog extends ConsumerStatefulWidget {
  const FavoriteFolderEditDialog({super.key, required this.target});
  final FavoriteFolderEditorTarget target;
  @override
  ConsumerState<FavoriteFolderEditDialog> createState() =>
      _FavoriteFolderEditDialogState();
}

final class _FavoriteFolderEditDialogState
    extends ConsumerState<FavoriteFolderEditDialog> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _intro = TextEditingController();
  FavoriteFolderInfo? _loaded;
  bool _isPrivate = false;

  @override
  void dispose() {
    _title.dispose();
    _intro.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_formKey.currentState?.validate() != true) return;
    final saved = await ref
        .read(favoriteFolderControllerProvider(widget.target).notifier)
        .save(
          FavoriteFolderEdit(
            title: _title.text,
            intro: _intro.text,
            isPrivate: _isPrivate,
          ),
        );
    if (mounted && saved) _finish();
  }

  void _finish() {
    final state = ref.read(favoriteFolderControllerProvider(widget.target));
    Navigator.of(context).pop(state.info);
  }

  Future<void> _refresh() async {
    final confirmed = await ref
        .read(favoriteFolderControllerProvider(widget.target).notifier)
        .refresh();
    if (!mounted) return;
    if (confirmed) {
      _finish();
    } else {
      final state = ref.read(favoriteFolderControllerProvider(widget.target));
      if (state.active && !state.uncertain && state.info != null) {
        // A repository may reuse an unchanged immutable snapshot. An explicit
        // reconciliation still replaces the draft with the server values.
        setState(() => _loaded = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final creating = widget.target.id == null;
    String? validateTitle(String? value) =>
        value?.trim().isNotEmpty == true ? null : '请输入收藏夹名称';
    final state = ref.watch(favoriteFolderControllerProvider(widget.target));
    if (!identical(_loaded, state.info)) {
      _loaded = state.info;
      _title.text = state.info?.title ?? '';
      _intro.text = state.info?.intro ?? '';
      _isPrivate = state.info?.isPrivate ?? false;
    }
    final enabled =
        state.active &&
        (creating || state.info != null) &&
        !state.loading &&
        !state.busy &&
        !state.uncertain;
    return PopScope(
      canPop: !state.busy,
      child: AlertDialog(
        title: Text(creating ? '新建收藏夹' : '编辑收藏夹'),
        scrollable: true,
        content: SizedBox(
          width: 420,
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.loading) const LinearProgressIndicator(),
                if (state.active && (creating || state.info != null)) ...[
                  const SizedBox(height: 16),
                  if (tv)
                    TelevisionFormField(
                      controller: _title,
                      label: '收藏夹名称',
                      enabled: enabled,
                      autofocus: true,
                      validator: validateTitle,
                    )
                  else
                    TextFormField(
                      controller: _title,
                      autofocus: creating,
                      enabled: enabled,
                      decoration: const InputDecoration(labelText: '收藏夹名称'),
                      validator: validateTitle,
                    ),
                  const SizedBox(height: 16),
                  if (tv)
                    TelevisionFormField(
                      controller: _intro,
                      label: '简介（可选）',
                      enabled: enabled,
                      multiline: true,
                    )
                  else
                    TextFormField(
                      controller: _intro,
                      enabled: enabled,
                      minLines: 3,
                      maxLines: 5,
                      decoration: const InputDecoration(labelText: '简介（可选）'),
                    ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('私密收藏夹'),
                    subtitle: Text(_isPrivate ? '仅自己可见' : '公开，所有人可见'),
                    value: _isPrivate,
                    onChanged: enabled
                        ? (value) => setState(() => _isPrivate = value)
                        : null,
                  ),
                ],
                if (state.message case final message?) ...[
                  const SizedBox(height: 12),
                  Text(message),
                ],
                if (!creating &&
                    state.active &&
                    !state.loading &&
                    !state.busy &&
                    (state.info == null || state.uncertain))
                  TextButton(onPressed: _refresh, child: const Text('重新读取')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: state.busy ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: enabled ? _save : null,
            child: Text(
              creating
                  ? (state.busy ? '创建中…' : '创建')
                  : (state.busy ? '保存中…' : '保存'),
            ),
          ),
        ],
      ),
    );
  }
}
