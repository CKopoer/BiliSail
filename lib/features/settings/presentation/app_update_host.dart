import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/external_links.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../domain/app_failure.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_network_image.dart';
import '../../../shared/ui/app_notice.dart';
import '../application/app_update_controller.dart';
import '../domain/app_update.dart';
import '../domain/settings_repository.dart';
import 'update_download_panel.dart';

/// Process-level prompt host: independent of the selected workspace tab.
final class AppUpdateHost extends ConsumerStatefulWidget {
  const AppUpdateHost({
    super.key,
    this.enabled = true,
    this.activeDialog,
    this.fontMigration,
    required this.navigatorKey,
    required this.child,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final bool enabled;
  final Route<Object?>? Function()? activeDialog;
  final FontMigrationStore? fontMigration;
  final Widget child;

  @override
  ConsumerState<AppUpdateHost> createState() => _AppUpdateHostState();
}

final class _AppUpdateHostState extends ConsumerState<AppUpdateHost> {
  bool _scheduled = false, _showing = false;
  Set<MigratedFont> _pendingFonts = const {};

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _start();
  }

  @override
  void didUpdateWidget(AppUpdateHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) _start();
  }

  void _start() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.enabled) {
        if (widget.fontMigration case final store?) {
          unawaited(_loadFontMigration(store));
        }
        unawaited(
          ref.read(appUpdateControllerProvider.notifier).checkOnStartup(),
        );
      }
    });
  }

  Future<void> _loadFontMigration(FontMigrationStore store) async {
    try {
      final fonts = await store.pendingFontMigration();
      if (!mounted || fonts.isEmpty) return;
      _pendingFonts = fonts;
      _schedulePrompt();
    } on Exception {
      // Leave the notice pending for the next launch if storage is unavailable.
    }
  }

  void _schedulePrompt() {
    if (_scheduled || _showing) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) unawaited(_showPrompt());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _openNotesLink(
    BuildContext context,
    Uri releaseUrl,
    String? href,
  ) async {
    final target = href == null ? null : Uri.tryParse(href);
    if (target == null) return;
    final uri = releaseUrl.resolveUri(target);
    if (!isAllowedWebLink(uri)) return;
    var opened = false;
    try {
      opened = await ref
          .read(webLinkOpenerProvider)(uri)
          .timeout(const Duration(seconds: 12));
    } on Exception {
      opened = false;
    }
    if (context.mounted && !opened) {
      showAppNotice(context, '无法打开浏览器，请稍后重试');
    }
  }

  Future<void> _showPrompt() async {
    if (!widget.enabled) return;
    // Leave Android's layout suggestion and manually opened setup in front.
    // Keep the release pending until the last modal has closed.
    if (widget.activeDialog?.call() case final route?) {
      _showing = true;
      await route.popped;
      if (!mounted) return;
      _showing = false;
      _schedulePrompt();
      return;
    }
    final dialogContext = widget.navigatorKey.currentState?.overlay?.context;
    if (dialogContext == null || _showing) return;
    final controller = ref.read(appUpdateControllerProvider.notifier);
    _showing = true;
    try {
      if (_pendingFonts.isNotEmpty) {
        final fonts = _pendingFonts;
        _pendingFonts = const {};
        final dismissed = showAppDialog<void>(
          context: dialogContext,
          requestFocus: true,
          builder: (_) => _FontMigrationDialog(fonts),
        );
        try {
          await widget.fontMigration?.markFontMigrationShown();
        } on Exception {
          // Keep the dialog usable even if the acknowledgement cannot be saved.
        }
        await dismissed;
        return;
      }
      final release = controller.takePendingRelease();
      if (release == null) return;
      final action = await showAppDialog<_ReleaseAction>(
        context: dialogContext,
        builder: (context) => _ReleaseDialog(
          release: release,
          openLink: (context, href) =>
              unawaited(_openNotesLink(context, release.url, href)),
        ),
      );
      if (!mounted) return;
      if (action == _ReleaseAction.skip) {
        try {
          await controller.skipVersion(release.version);
        } on AppFailure catch (failure) {
          if (dialogContext.mounted) {
            showAppNotice(dialogContext, failure.message);
          }
        }
      } else if (action == _ReleaseAction.open) {
        final opened = await controller.openRelease(release);
        if (!opened && dialogContext.mounted) {
          showAppNotice(dialogContext, '无法打开浏览器，请在关于页查看 GitHub 地址');
        }
      }
    } finally {
      _showing = false;
      if (mounted &&
          (_pendingFonts.isNotEmpty ||
              ref.read(appUpdateControllerProvider).pendingRelease != null)) {
        _schedulePrompt();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    ref.listen(appUpdateControllerProvider, (_, next) {
      if (next.pendingRelease != null) _schedulePrompt();
    });
    return widget.child;
  }
}

class _FontMigrationDialog extends StatelessWidget {
  const _FontMigrationDialog(this.fonts);
  final Set<MigratedFont> fonts;

  @override
  Widget build(BuildContext context) {
    final paths = [
      if (fonts.contains(MigratedFont.interface)) '设置 → 外观与显示 → 界面字体',
      if (fonts.contains(MigratedFont.danmaku)) '设置 → 弹幕 → 弹幕字体',
      if (fonts.contains(MigratedFont.subtitle)) '播放器设置 → 字幕 → 字幕字体',
    ];
    return AlertDialog(
      title: const Text('字体变更'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Text(
          '内置的 HarmonyOS Sans 已移除，相关设置已自动切换为抖音美好体。\n\n'
          '你可以在以下设置中更换字体。\n${paths.join('\n')}',
        ),
      ),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: const Text('知道了'),
        ),
      ],
    );
  }
}

Future<void> copyUpdateUrl(BuildContext context, Uri url, String label) async {
  try {
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (context.mounted) showAppNotice(context, '已复制$label');
  } on PlatformException {
    if (context.mounted) showAppNotice(context, '无法复制，请手动记录上方地址');
  } on MissingPluginException {
    if (context.mounted) {
      showAppNotice(context, '此设备没有可用剪贴板，请手动记录上方地址');
    }
  }
}

enum _ReleaseAction { skip, open }

class _ReleaseDialog extends StatefulWidget {
  const _ReleaseDialog({required this.release, required this.openLink});
  final AppRelease release;
  final void Function(BuildContext, String?) openLink;
  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  final _notes = ScrollController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  void _scroll(int direction) {
    if (!_notes.hasClients) return;
    final p = _notes.position;
    _notes.jumpTo(
      (p.pixels + direction * p.viewportDimension * .85).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final tv = TelevisionScope.active(context);
    final actions = <Widget>[
      if (tv) ...[
        IconButton(
          tooltip: '上一页',
          onPressed: () => _scroll(-1),
          icon: const Icon(Icons.keyboard_arrow_up),
        ),
        IconButton(
          tooltip: '下一页',
          onPressed: () => _scroll(1),
          icon: const Icon(Icons.keyboard_arrow_down),
        ),
        IconButton(
          tooltip: '复制版本地址',
          onPressed: () => copyUpdateUrl(context, release.url, '版本地址'),
          icon: const Icon(Icons.copy),
        ),
      ],
      TextButton(
        autofocus: tv,
        onPressed: () => Navigator.pop(context),
        child: const Text('稍后再说'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _ReleaseAction.skip),
        child: const Text('跳过此版本'),
      ),
      if (release.assets.isEmpty)
        FilledButton(
          onPressed: () => Navigator.pop(context, _ReleaseAction.open),
          child: const Text('前往 Release'),
        )
      else
        TextButton(
          onPressed: () => Navigator.pop(context, _ReleaseAction.open),
          child: const Text('前往 Release'),
        ),
    ];
    return AlertDialog(
      title: Text('发现新版本 ${release.version.label}'),
      insetPadding: tv
          ? null
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      actionsPadding: tv ? null : const EdgeInsets.fromLTRB(12, 0, 12, 16),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          controller: tv ? _notes : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (tv) ...[
                Text(release.url.toString()),
                const SizedBox(height: 12),
              ],
              if (release.prerelease) ...[
                const Text('这是预览版本，功能仍在完善中。'),
                const SizedBox(height: 12),
              ],
              if (release.assets.isNotEmpty)
                UpdateDownloadPanel(release: release)
              else if (release.metadataMirror.isNotEmpty)
                Text('版本信息由 ${Uri.parse(release.metadataMirror).host} 提供。'),
              if (release.notes.trim().isEmpty)
                const SelectableText('新版本已发布，可前往 Release 页面查看详情并下载。')
              else
                MarkdownBody(
                  data: release.notes,
                  selectable: !tv,
                  fitContent: false,
                  styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                      .copyWith(
                        a: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          decoration: TextDecoration.underline,
                        ),
                        tableColumnWidth: const IntrinsicColumnWidth(),
                      ),
                  onTapLink: (_, href, _) => widget.openLink(context, href),
                  imageBuilder: (uri, title, alt) {
                    final url = release.url.resolveUri(uri);
                    final fallback = Text(alt ?? title ?? '图片加载失败');
                    // Do not let a mirror initiate extra network requests.
                    if (release.metadataMirror.isNotEmpty ||
                        !isAllowedWebLink(url)) {
                      return fallback;
                    }
                    return AppNetworkImage(
                      url: url.toString(),
                      fit: BoxFit.contain,
                      semanticLabel: alt ?? title,
                      errorBuilder: (_, _, _) => fallback,
                    );
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        ),
      ],
    );
  }
}
