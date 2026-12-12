import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../domain/app_failure.dart';
import '../../../shared/ui/app_dialog.dart';
import '../application/download_controller.dart';
import '../domain/public_download_storage.dart';

Future<bool> chooseDownloadDestination(
  BuildContext context,
  WidgetRef ref, {
  bool force = false,
}) async {
  if (ref.read(publicDownloadStorageProvider) == null) return true;
  final controller = ref.read(downloadControllerProvider.notifier);
  if (!force && await controller.hasDestination()) return true;
  if (!context.mounted) return false;
  return await showAppDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _DownloadDestinationDialog(),
      ) ??
      false;
}

final class _DownloadDestinationDialog extends ConsumerStatefulWidget {
  const _DownloadDestinationDialog();

  @override
  ConsumerState<_DownloadDestinationDialog> createState() =>
      _DownloadDestinationDialogState();
}

final class _DownloadDestinationDialogState
    extends ConsumerState<_DownloadDestinationDialog> {
  DownloadFolderListing? _listing;
  bool _busy = false;
  bool _needsAccess = true;
  static const _pageSize = 24;
  int _offset = 0;
  final _target = FocusNode();
  String? _error;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  void _finish() {
    if (!mounted) return;
    setState(() => _busy = false);
    if (!TelevisionScope.active(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          ModalRoute.isCurrentOf(context) == true &&
          !_busy &&
          _target.context != null) {
        _target.requestFocus();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(null);
    });
  }

  Future<void> _load(String? path, {int offset = 0}) async {
    if (_busy) return;
    final tv = TelevisionScope.active(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final controller = ref.read(downloadControllerProvider.notifier);
    try {
      if (_needsAccess) {
        final granted = await controller.requestDirectoryAccess();
        if (!mounted) return;
        if (!granted) {
          setState(() => _error = '需要文件访问权限才能选择和保存下载。请允许访问后重试。');
          return;
        }
        _needsAccess = false;
      }
      final listing = await controller.listDirectories(
        path,
        offset: offset,
        limit: tv ? _pageSize : 2000,
      );
      if (mounted) {
        setState(() {
          _listing = listing;
          _offset = offset;
        });
      }
    } on AppFailure catch (error) {
      if (mounted) {
        setState(() {
          _needsAccess = error.kind == AppFailureKind.permission;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取文件夹，请重试');
    } finally {
      _finish();
    }
  }

  Future<void> _choose() async {
    final directory = _listing?.directory;
    if (_busy || directory == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(downloadControllerProvider.notifier)
          .chooseDestination(directory.path);
      if (mounted) Navigator.pop(context, true);
    } on AppFailure catch (error) {
      if (mounted) {
        setState(() {
          _needsAccess = error.kind == AppFailureKind.permission;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '无法保存到此文件夹，请重试');
    } finally {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final listing = _listing;
    final directory = listing?.directory;
    final tv = TelevisionScope.active(context);
    final retry = !_busy && (_error != null || _needsAccess);
    final focusListing = tv && !retry && !_busy;
    return PopScope(
      canPop: !_busy && (!tv || directory == null || _error != null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && tv && !_busy && directory != null) {
          _load(listing?.parent);
        }
      },
      child: AlertDialog(
        icon: Icon(Icons.folder_open_rounded, color: colors.primary),
        title: const Text('选择下载文件夹'),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        content: SizedBox(
          width: 440,
          height: (MediaQuery.sizeOf(context).height * 0.55).clamp(160, 460),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '上一级',
                        onPressed: !_busy && directory != null
                            ? () => _load(listing?.parent)
                            : null,
                        icon: const Icon(Icons.arrow_upward_rounded),
                        color: colors.primary,
                      ),
                      Expanded(
                        child: Text(
                          directory?.path ?? '选择存储位置',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (_busy) const LinearProgressIndicator(),
              if (_error case final error?)
                Flexible(
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(error, style: TextStyle(color: colors.error)),
                    ),
                  ),
                ),
              if (retry)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    focusNode: tv ? _target : null,
                    onPressed: () => _load(directory?.path, offset: _offset),
                    icon: Icon(
                      _needsAccess
                          ? Icons.security_rounded
                          : Icons.refresh_rounded,
                    ),
                    label: Text(_needsAccess ? '重新授权' : '重新加载'),
                  ),
                ),
              Expanded(
                child: listing == null
                    ? const SizedBox.shrink()
                    : listing.folders.isEmpty
                    ? Center(
                        child: Text(
                          directory == null ? '没有可用的存储设备' : '此文件夹中没有子文件夹',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.builder(
                        key: ValueKey((directory?.path, _offset)),
                        itemCount: listing.folders.length,
                        itemBuilder: (context, index) {
                          final folder = listing.folders[index];
                          return ListTile(
                            focusNode: focusListing && index == 0
                                ? _target
                                : null,
                            enabled: !_busy,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            leading: Icon(
                              Icons.folder_rounded,
                              color: colors.primary,
                            ),
                            title: Text(
                              folder.name,
                              maxLines: tv ? 2 : null,
                              overflow: tv ? TextOverflow.ellipsis : null,
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _load(folder.path),
                          );
                        },
                      ),
              ),
              if (tv && (_offset != 0 || listing?.truncated == true))
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _busy || _offset == 0
                          ? null
                          : () => _load(
                              directory?.path,
                              offset: _offset - _pageSize,
                            ),
                      child: const Text('上一页'),
                    ),
                    Text('第 ${_offset ~/ _pageSize + 1} 页'),
                    TextButton(
                      onPressed: _busy || listing?.truncated != true
                          ? null
                          : () => _load(
                              directory?.path,
                              offset: _offset + _pageSize,
                            ),
                      child: const Text('下一页'),
                    ),
                  ],
                )
              else if (!tv && listing?.truncated == true)
                const Text('子文件夹过多，仅显示前 2000 项。'),
              const SizedBox(height: 8),
              Text(
                '仅影响之后新增的任务。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            focusNode: focusListing && listing?.folders.isEmpty == true
                ? _target
                : null,
            onPressed: _busy || directory == null || _needsAccess
                ? null
                : _choose,
            child: const Text('选择此文件夹'),
          ),
        ],
      ),
    );
  }
}
