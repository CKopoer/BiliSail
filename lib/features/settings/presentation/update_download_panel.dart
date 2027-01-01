import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../application/settings_controller.dart';
import '../application/update_download_controller.dart';
import '../domain/app_update.dart';

String updateDownloadProgressText(UpdateDownload task) {
  if (task.bytes == task.asset.size) return '正在校验 SHA-256…';

  const units = ['B/s', 'KiB/s', 'MiB/s', 'GiB/s'];
  var speed = task.speed.toDouble();
  var unit = 0;
  while (speed >= 1024 && unit < units.length - 1) {
    speed /= 1024;
    unit++;
  }
  final percent = 100 * task.bytes ~/ task.asset.size;
  return '$percent% · ${speed.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

class UpdateDownloadPanel extends ConsumerWidget {
  const UpdateDownloadPanel({super.key, this.release});
  final AppRelease? release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(updateFilesProvider) == null) return const SizedBox.shrink();
    final task = ref.watch(updateDownloadProvider);
    final controller = ref.read(updateDownloadProvider.notifier);
    final current = task?.release ?? release;
    final settings = ref.watch(settingsControllerProvider).value;
    final source = settings?.updateMirror ?? '';
    final ready = task?.path != null;
    final busy = task?.downloading == true || task?.opening == true;
    final blocked =
        settings == null ||
        (current?.prerelease == true && !settings.checkPrereleaseUpdates);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ready)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('更新下载源'),
            subtitle: Text(
              source.isEmpty ? 'GitHub 直连' : source,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.expand_more),
            enabled: !busy && settings != null,
            onTap: () async {
              final next = await showAppDialog<String>(
                context: context,
                builder: (_) => _SourceDialog(source: source),
              );
              if (next == null || next == source || !context.mounted) return;
              try {
                await ref
                    .read(settingsControllerProvider.notifier)
                    .setUpdateMirror(next);
              } catch (_) {
                if (context.mounted) showAppNotice(context, '更新下载源保存失败');
              }
            },
          ),
        if (current != null) ...[
          if (release == null) Text('版本 ${current.version.label}'),
          if (current.metadataMirror.isNotEmpty)
            Text(
              '版本信息和 SHA-256 由 ${Uri.parse(current.metadataMirror).host} 提供，请确认信任该镜像。',
            ),
          if (task != null || current.assets.length == 1)
            Text((task?.asset ?? current.assets.first).label),
          if (current.assets.first.target.saveOnly)
            const Text('未识别安装来源，请选择安装包下载后手动安装。'),
          if (task != null && task.downloading) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: task.bytes / task.asset.size),
            const SizedBox(height: 4),
            Text(updateDownloadProgressText(task)),
            if (release != null) const Text('关闭弹窗后可在“设置 → 关于”查看进度。'),
          ],
          if (ready && task != null) ...[
            if (task.opening) const LinearProgressIndicator(),
            Text(task.opening ? '正在处理安装包…' : '已通过 SHA-256 校验'),
            if (!task.asset.saveOnly &&
                (task.asset.format == UpdateFormat.exe ||
                    task.asset.format == UpdateFormat.msi))
              const Text('启动安装程序后将退出应用，播放和下载会中断。'),
          ],
          if (task?.message case final message?) Text(message),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (ready && task != null) ...[
                FilledButton(
                  onPressed: busy || blocked ? null : () => controller.open(),
                  child: Text(
                    task.asset.saveOnly ? '另存为' : task.asset.format.action,
                  ),
                ),
                if (!task.asset.saveOnly &&
                    task.asset.format != UpdateFormat.apk)
                  OutlinedButton(
                    onPressed: busy ? null : () => controller.open(save: true),
                    child: const Text('另存为'),
                  ),
              ] else if (!busy)
                for (final asset in current.assets)
                  FilledButton(
                    onPressed: blocked
                        ? null
                        : () => controller.start(current, asset),
                    child: Text(
                      current.assets.length > 1
                          ? '下载 ${asset.format.extension}'
                          : task != null
                          ? '重新下载'
                          : '下载更新',
                    ),
                  ),
              if (task != null && !task.opening)
                TextButton(
                  onPressed: controller.cancel,
                  child: Text(task.downloading ? '取消下载' : '收起任务'),
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _SourceDialog extends StatefulWidget {
  const _SourceDialog({required this.source});
  final String source;

  @override
  State<_SourceDialog> createState() => _SourceDialogState();
}

class _SourceDialogState extends State<_SourceDialog> {
  late final input = TextEditingController(
    text: updateMirrors.contains(widget.source) ? '' : widget.source,
  );
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void save() {
    final value = normalizeUpdateMirror(input.text);
    if (value == null || value.isEmpty) {
      setState(() => error = '请输入有效的 HTTPS 镜像前缀，不含账号、查询参数或片段');
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('更新下载源'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final source in ['', ...updateMirrors])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    source.isEmpty ? 'GitHub 直连' : Uri.parse(source).host,
                  ),
                  trailing: source == widget.source
                      ? const Icon(Icons.check)
                      : null,
                  onTap: () => Navigator.pop(context, source),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: input,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: '自定义镜像前缀',
                  hintText: 'https://mirror.example/',
                  errorText: error,
                  errorMaxLines: 3,
                ),
                onSubmitted: (_) => save(),
              ),
              const SizedBox(height: 12),
              const Text(
                '检查更新和下载安装包都使用所选地址。镜像需支持 GitHub API 和文件下载，并会提供版本信息和校验值。请只使用可信镜像。',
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
        FilledButton(onPressed: save, child: const Text('使用自定义镜像')),
      ],
    );
  }
}
