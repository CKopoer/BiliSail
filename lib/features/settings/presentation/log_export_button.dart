import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/ui/app_dialog.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/app_notice.dart';
import '../application/log_export_controller.dart';

final class LogExportButton extends ConsumerWidget {
  const LogExportButton({
    super.key,
    this.compact = false,
    this.overflow = false,
    this.onReset,
    this.onSettingsFile,
  });

  final bool compact, overflow;
  final VoidCallback? onReset;
  final ValueChanged<String>? onSettingsFile;

  static List<PopupMenuEntry<String>> fileItems(bool enabled) => [
    for (final (value, icon, label) in const [
      ('import-settings', Icons.file_open_outlined, '导入设置'),
      ('export-settings', Icons.save_alt, '导出设置'),
    ])
      PopupMenuItem(
        value: value,
        enabled: enabled,
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Flexible(child: Text(label)),
          ],
        ),
      ),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(logExportControllerProvider);
    final onPressed = state.isLoading
        ? null
        : () async {
            await ref.read(logExportControllerProvider.notifier).export();
            if (!context.mounted) return;
            final result = ref.read(logExportControllerProvider);
            if (result.hasError) {
              showAppNotice(context, result.error.toString());
            } else if (result.value case final path?) {
              await showAppDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('日志已导出'),
                  content: SingleChildScrollView(
                    child: SelectableText('压缩包已保存到：\n$path'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: path));
                        if (context.mounted) {
                          showAppNotice(context, '已复制保存位置');
                        }
                      },
                      child: const Text('复制位置'),
                    ),
                    FilledButton(
                      autofocus: TelevisionScope.active(context),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('完成'),
                    ),
                  ],
                ),
              );
            }
          };
    final icon = state.isLoading
        ? const SizedBox.square(
            dimension: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.file_download_outlined);
    final label = state.isLoading ? '正在导出…' : '导出日志';
    if (overflow) {
      return PopupMenuButton<String>(
        key: const ValueKey('settings-more'),
        tooltip: '更多操作',
        icon: state.isLoading ? icon : const Icon(Icons.more_horiz),
        onSelected: (value) {
          if (value == 'reset') {
            onReset?.call();
          } else if (value == 'export') {
            onPressed?.call();
          } else {
            onSettingsFile?.call(value);
          }
        },
        itemBuilder: (context) => [
          ...fileItems(onSettingsFile != null),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'export',
            enabled: onPressed != null,
            child: Row(
              children: [
                const Icon(Icons.file_download_outlined),
                const SizedBox(width: 12),
                Flexible(child: Text(label)),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'reset',
            enabled: onReset != null,
            child: const Row(
              children: [
                Icon(Icons.restore),
                SizedBox(width: 12),
                Flexible(child: Text('恢复默认设置')),
              ],
            ),
          ),
        ],
      );
    }
    if (compact) {
      return IconButton(
        key: const ValueKey('export-logs'),
        tooltip: label,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        onPressed: onPressed,
        icon: icon,
      );
    }
    return TextButton.icon(
      key: const ValueKey('export-logs'),
      onPressed: onPressed,
      icon: icon,
      label: Text(label),
    );
  }
}
