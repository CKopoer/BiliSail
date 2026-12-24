import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';
import '../../domain/dynamic_post.dart';
import '../../features/dynamic/application/dynamic_actions_controller.dart';
import 'app_dialog.dart';
import 'app_notice.dart';
import 'television_text_field.dart';

class _DialogHeader extends StatelessWidget {
  const _DialogHeader({required this.title, this.busy = false});
  final String title;
  final bool busy;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
    child: Row(
      children: [
        Expanded(
          child: Text(title, style: Theme.of(context).textTheme.titleMedium),
        ),
        IconButton(
          tooltip: '关闭',
          onPressed: busy ? null : () => Navigator.pop(context),
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
}

Future<void> showDynamicShareDialog(
  BuildContext context,
  DynamicPost post, {
  Uri? articleUrl,
  VoidCallback? onLogin,
}) {
  final container = ProviderScope.containerOf(context, listen: false);
  return showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => UncontrolledProviderScope(
      container: container,
      child: _ShareDialog(post: post, articleUrl: articleUrl, onLogin: onLogin),
    ),
  );
}

class _ShareDialog extends ConsumerStatefulWidget {
  const _ShareDialog({required this.post, this.articleUrl, this.onLogin});
  final Uri? articleUrl;
  final DynamicPost post;
  final VoidCallback? onLogin;
  @override
  ConsumerState<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends ConsumerState<_ShareDialog> {
  final _text = TextEditingController();
  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = dynamicActionsProvider(widget.post.id);
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    // Account changes invalidate both pending writes and the visible draft.
    ref.listen(
      provider.select((value) => (value.accountScope, value.sessionEpoch)),
      (_, _) => _text.clear(),
    );
    final article = widget.articleUrl != null;
    final url =
        (widget.articleUrl ?? Uri.https('t.bilibili.com', '/${widget.post.id}'))
            .toString();
    return PopScope(
      canPop: !state.busy,
      child: Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DialogHeader(
                    title: article ? '转发专栏' : '分享动态',
                    busy: state.busy,
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await Clipboard.setData(ClipboardData(text: url));
                        if (context.mounted) {
                          showAppNotice(
                            context,
                            article ? '专栏链接已复制' : '动态链接已复制',
                          );
                        }
                      } on PlatformException {
                        if (context.mounted) {
                          showAppNotice(context, '复制失败，请稍后重试');
                        }
                      }
                    },
                    icon: const Icon(Icons.copy),
                    label: Text(article ? '复制专栏链接' : '复制动态链接'),
                  ),
                  const Divider(),
                  if (TelevisionScope.active(context))
                    TelevisionTextField(
                      controller: _text,
                      label: '说说转发的理由（可选）',
                      maxLength: 1000,
                      multiline: true,
                      enabled:
                          !state.busy &&
                          state.signedIn &&
                          !widget.post.unavailable &&
                          !widget.post.repostForbidden,
                      stillCurrent: () {
                        final now = ref.read(provider);
                        return state.sessionEpoch == now.sessionEpoch &&
                            state.accountScope == now.accountScope;
                      },
                    )
                  else
                    TextField(
                      controller: _text,
                      enabled:
                          !state.busy &&
                          state.signedIn &&
                          !widget.post.unavailable &&
                          !widget.post.repostForbidden,
                      maxLength: 1000,
                      minLines: 2,
                      maxLines: 5,
                      decoration: const InputDecoration(
                        hintText: '说说转发的理由（可选）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  if (state.message != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(state.message!),
                    ),
                  if (state.repostUncertain)
                    TextButton(
                      onPressed: controller.acknowledgeRepost,
                      child: const Text('我已核对结果，允许再次转发'),
                    ),
                  FilledButton(
                    onPressed:
                        state.busy ||
                            state.repostUncertain ||
                            widget.post.unavailable ||
                            widget.post.repostForbidden
                        ? null
                        : () async {
                            if (!state.signedIn) {
                              if (widget.onLogin != null) {
                                Navigator.pop(context);
                                widget.onLogin!();
                              } else {
                                showAppNotice(context, '请先登录后操作');
                              }
                              return;
                            }
                            if (await controller.repost(
                                  widget.post,
                                  _text.text,
                                ) &&
                                context.mounted) {
                              Navigator.pop(context);
                              showAppNotice(context, '动态已转发');
                            }
                          },
                    child: Text(
                      state.busy
                          ? '正在转发…'
                          : widget.post.repostForbidden
                          ? '该动态禁止转发'
                          : state.signedIn
                          ? '转发动态'
                          : '登录后转发',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
