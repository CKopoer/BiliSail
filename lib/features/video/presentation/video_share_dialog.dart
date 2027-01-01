import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/network/api_requests.dart';
import '../../../core/platform/external_links.dart';
import '../../../core/platform/system_share.dart';
import '../../../domain/user.dart';
import '../../../shared/application/clipboard_link_controller.dart';
import '../../../shared/ui/app_cover_image.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/network_avatar.dart';
import '../../../shared/ui/video_card.dart' show durationLabel;
import '../../auth/application/auth_controller.dart';
import '../../dynamic/domain/dynamic_draft.dart';
import '../application/video_share_controller.dart';
import '../domain/video_share.dart';

enum _Choice { copy, timed, text, external, system, qr, message, dynamicPost }

Future<void> showVideoShareDialog(
  BuildContext context,
  WidgetRef ref,
  VideoShare video, {
  required VoidCallback onLogin,
  required bool Function() current,
}) async {
  final systemShare = ref.read(systemShareProvider);
  final view = View.of(context).viewId;
  final aid = video.detail.aid;
  final choice = await showAppDialog<_Choice>(
    context: context,
    builder: (context) {
      Widget option(_Choice choice, IconData icon, String label) => ListTile(
        leading: Icon(icon),
        title: Text(label),
        onTap: () => Navigator.pop(context, choice),
      );
      return _ShareDialog(
        title: '分享视频',
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (aid != null && video.authorId != null)
                option(_Choice.message, Icons.chat_bubble_outline, '分享至消息'),
              if (aid != null)
                option(_Choice.dynamicPost, Icons.dynamic_feed, '分享至动态'),
              if (systemShare != null)
                option(_Choice.system, Icons.ios_share_outlined, '分享到其他应用'),
              const Divider(),
              option(_Choice.copy, Icons.link, '复制链接'),
              if (video.position.inSeconds > 0)
                option(
                  _Choice.timed,
                  Icons.timer_outlined,
                  '复制带进度的链接（${durationLabel(video.position)}）',
                ),
              option(_Choice.text, Icons.copy_outlined, '复制标题和链接'),
              option(_Choice.qr, Icons.qr_code_rounded, '二维码分享'),
              option(_Choice.external, Icons.open_in_new, '在其他应用打开'),
            ],
          ),
        ),
      );
    },
  );
  if (choice == null || !context.mounted || !current()) return;
  void notice(String message) {
    if (context.mounted && current()) showAppNotice(context, message);
  }

  switch (choice) {
    case _Choice.copy:
    case _Choice.timed:
    case _Choice.text:
      try {
        final text = choice == _Choice.text
            ? video.text
            : video.link(timed: choice == _Choice.timed).toString();
        await ref.read(clipboardLinkControllerProvider).copy(text);
        notice(choice == _Choice.text ? '标题和链接已复制' : '视频链接已复制');
      } on PlatformException {
        notice('无法复制视频链接');
      }
    case _Choice.external:
      try {
        if (!await ref.read(externalLinkOpenerProvider)(video.link())) {
          notice('无法打开官方页面');
        }
      } on PlatformException {
        notice('无法打开官方页面');
      }
    case _Choice.system:
      if (systemShare == null || !await systemShare(view, video.text)) {
        notice('无法打开系统分享，请复制标题和链接');
      }
    case _Choice.qr:
      await showAppDialog<void>(
        context: context,
        builder: (context) => _ShareDialog(
          title: '扫码观看',
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: QrImageView(
                data: video.link().toString(),
                size: 224,
                backgroundColor: Colors.white,
              ),
            ),
          ),
        ),
      );
    case _Choice.message:
    case _Choice.dynamicPost:
      if (aid == null) return;
      if (!ref.read(authControllerProvider).isSignedIn) {
        onLogin();
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      final messages = choice == _Choice.message;
      final sent = await showAppDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UncontrolledProviderScope(
          container: container,
          child: _ShareComposer(
            video: video,
            aid: aid,
            messages: messages,
            current: current,
          ),
        ),
      );
      if (sent == true) notice(messages ? '视频卡片已发送' : '动态已发布');
  }
}

class _ShareDialog extends StatelessWidget {
  const _ShareDialog({
    required this.title,
    required this.child,
    this.busy = false,
  });
  final String title;
  final Widget child;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Dialog(
      alignment: narrow ? Alignment.bottomCenter : Alignment.center,
      insetPadding: const EdgeInsets.all(12),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: narrow ? double.infinity : 480,
          maxHeight: 640,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 4, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Flexible(child: child),
          ],
        ),
      ),
    );
  }
}

class _ShareComposer extends ConsumerStatefulWidget {
  const _ShareComposer({
    required this.video,
    required this.aid,
    required this.messages,
    required this.current,
  });
  final VideoShare video;
  final String aid;
  final bool messages;
  final bool Function() current;

  @override
  ConsumerState<_ShareComposer> createState() => _ShareComposerState();
}

class _ShareComposerState extends ConsumerState<_ShareComposer> {
  final _selected = <UserId, DynamicMention>{};
  final _search = TextEditingController();
  final _text = TextEditingController();
  String _keyword = '';

  @override
  void dispose() {
    _text.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = videoShareControllerProvider(widget.aid);
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final epoch = ref.read(sessionEpochProvider);
    ref.listen(
      authControllerProvider.select((s) => (s.status, s.mid, epoch())),
      (_, _) {
        if (mounted) Navigator.pop(context);
      },
    );
    final messages = widget.messages;
    final summary = widget.video.detail.summary;
    final recipients = videoRecipientsProvider(_keyword);
    final users = messages ? ref.watch(recipients) : null;
    final waiting = _selected.keys
        .where(
          (id) =>
              state.results[id] == null ||
              state.results[id] == ShareDelivery.failed,
        )
        .length;
    final enabled =
        !state.busy && (messages ? waiting > 0 : !state.publishUncertain);
    void search() => setState(() => _keyword = _search.text.trim());

    Future<void> submit() async {
      if (!widget.current()) {
        Navigator.pop(context);
        return;
      }
      final ok = messages
          ? await controller.send(widget.video, _selected.keys, _text.text)
          : await controller.publish(_text.text);
      if (context.mounted && ok) Navigator.pop(context, true);
    }

    final action = FilledButton(
      onPressed: enabled ? submit : null,
      child: Text(
        state.busy
            ? '正在发送…'
            : messages
            ? '发送（$waiting）'
            : '发布动态',
      ),
    );
    final note = TextField(
      controller: _text,
      enabled: !state.busy,
      maxLength: messages ? 100 : 1000,
      minLines: messages ? 1 : 3,
      maxLines: messages ? 2 : 6,
      decoration: InputDecoration(
        hintText: messages ? '附言（可选，另发一条消息）' : '说说你的想法（可选）',
        border: const OutlineInputBorder(),
        isDense: true,
      ),
    );
    final preview = ListTile(
      contentPadding: EdgeInsets.zero,
      leading: summary.coverUrl.isEmpty
          ? null
          : ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: AppCoverImage(
                url: summary.coverUrl,
                width: 80,
                height: 48,
              ),
            ),
      title: Text(summary.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        summary.author,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return PopScope(
      canPop: !state.busy,
      child: _ShareDialog(
        title: messages ? '分享至消息' : '分享至动态',
        busy: state.busy,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: LayoutBuilder(
            builder: (context, bounds) {
              final content = ListView(
                shrinkWrap: !messages,
                padding: EdgeInsets.zero,
                children: [
                  preview,
                  if (messages) ...[
                    TextField(
                      controller: _search,
                      enabled: !state.busy,
                      textInputAction: TextInputAction.search,
                      maxLength: 128,
                      onSubmitted: (_) => search(),
                      decoration: InputDecoration(
                        hintText: '搜索用户',
                        counterText: '',
                        filled: true,
                        isDense: true,
                        prefixIcon: IconButton(
                          onPressed: search,
                          tooltip: '搜索用户',
                          icon: const Icon(Icons.search),
                        ),
                        suffixIcon: _keyword.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '返回最近会话',
                                onPressed: () {
                                  _search.clear();
                                  search();
                                },
                                icon: const Icon(Icons.clear),
                              ),
                      ),
                    ),
                    if (_selected.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Wrap(
                          spacing: 6,
                          children: [
                            for (final entry in _selected.entries)
                              InputChip(
                                label: Text(
                                  [
                                    entry.value.name,
                                    ?state.results[entry.key]?.label,
                                  ].join(' · '),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onDeleted: state.busy
                                    ? null
                                    : () => setState(
                                        () => _selected.remove(entry.key),
                                      ),
                              ),
                          ],
                        ),
                      ),
                    for (final entry in _selected.entries)
                      if (state.results[entry.key] == ShareDelivery.uncertain)
                        TextButton(
                          onPressed: state.busy
                              ? null
                              : () => controller.acknowledge(
                                  recipient: entry.key,
                                ),
                          child: Text('已核对与 ${entry.value.name} 的会话，确认未发送'),
                        ),
                  ],
                  if (state.error case final error?)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(error),
                    ),
                  if (!messages && state.publishUncertain)
                    TextButton(
                      onPressed: controller.acknowledge,
                      child: const Text('已核对动态，确认未发布'),
                    ),
                  if (users != null)
                    ...users.when(
                      loading: () => <Widget>[const LinearProgressIndicator()],
                      error: (_, _) => <Widget>[
                        TextButton(
                          onPressed: () => ref.invalidate(recipients),
                          child: const Text('加载失败，重试'),
                        ),
                      ],
                      data: (users) => <Widget>[
                        if (users.isEmpty)
                          const ListTile(title: Text('没有找到用户')),
                        for (final user in users) _recipient(user, state),
                      ],
                    ),
                  if (!messages) ...[note, action],
                ],
              );
              if (!messages) return content;
              // Resize in place when the keyboard appears. Reparenting the
              // list would drop search focus and immediately hide the IME.
              return Column(
                children: [
                  Expanded(child: content),
                  const Divider(height: 16),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: bounds.maxHeight * .48,
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [note, action],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _recipient(DynamicMention user, VideoShareState state) {
    final id = UserId(user.id);
    return CheckboxListTile(
      value: _selected.containsKey(id),
      secondary: NetworkAvatar(url: user.avatar, name: user.name),
      contentPadding: EdgeInsets.zero,
      title: Text(user.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('UID ${user.id}'),
      onChanged: state.busy
          ? null
          : (checked) => setState(() {
              if (checked == true) {
                _selected[id] = user;
              } else {
                _selected.remove(id);
              }
            }),
    );
  }
}
