import 'package:material_ui/material_ui.dart';

import '../../features/settings/domain/app_settings.dart';
import 'app_dialog.dart';

class SponsorBlockServerSetting extends StatelessWidget {
  const SponsorBlockServerSetting({
    super.key,
    required this.serverUrl,
    required this.onChanged,
    this.contentPadding,
  });

  final String serverUrl;
  final Future<void> Function(String) onChanged;
  final EdgeInsetsGeometry? contentPadding;

  Future<void> _edit(BuildContext context) async {
    final field = GlobalKey<FormFieldState<String>>();
    final value = await showAppDialog<String>(
      context: context,
      builder: (dialogContext) {
        void submit() {
          final state = field.currentState;
          if (state != null && state.validate()) {
            Navigator.of(dialogContext).pop(state.value?.trim() ?? '');
          }
        }

        return AlertDialog(
          title: const Text('空降助手服务器'),
          scrollable: true,
          content: SizedBox(
            width: 360,
            child: TextFormField(
              key: field,
              initialValue: serverUrl,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: '服务器 URL',
                hintText: 'https://example.com',
                helperText: '填写服务器基地址，留空使用默认服务器',
                helperMaxLines: 2,
                errorMaxLines: 3,
              ),
              validator: (value) =>
                  AppSettings.normalizeSponsorBlockServerUrl(value ?? '') ==
                      null
                  ? '请输入有效的 HTTP 或 HTTPS 地址，勿包含账号、查询参数或片段'
                  : null,
              onFieldSubmitted: (_) => submit(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: submit, child: const Text('保存')),
          ],
        );
      },
    );
    if (context.mounted && value != null && value != serverUrl) {
      await onChanged(value);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: contentPadding,
    title: const Text('服务器 URL'),
    subtitle: Text(
      serverUrl.isEmpty ? '使用默认服务器' : serverUrl,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => _edit(context),
  );
}
