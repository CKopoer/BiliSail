import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/video.dart';
import '../../../core/network/api_requests.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../shared/ui/television_danmaku_input.dart';
import '../../../shared/ui/app_notice.dart';
import '../../../shared/ui/danmaku_composer_draft.dart';
import '../../../shared/ui/danmaku_send_style_button.dart';
import '../../playback/application/playback_session.dart';
import '../../settings/application/settings_controller.dart';
import '../application/video_actions_controller.dart';
import '../../auth/application/auth_controller.dart';

class VideoDanmakuComposer extends ConsumerStatefulWidget {
  const VideoDanmakuComposer({
    super.key,
    required this.detail,
    required this.part,
    required this.onLogin,
  });
  final VideoDetail detail;
  final VideoPart part;
  final VoidCallback onLogin;
  @override
  ConsumerState<VideoDanmakuComposer> createState() =>
      _VideoDanmakuComposerState();
}

class _VideoDanmakuComposerState extends ConsumerState<VideoDanmakuComposer> {
  final _localText = TextEditingController();
  late TextEditingController _text;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _text = DanmakuComposerDraft.maybeOf(context) ?? _localText;
  }

  @override
  void dispose() {
    _localText.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(VideoDanmakuComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(_text, _localText) &&
        (oldWidget.part.cid != widget.part.cid ||
            oldWidget.detail.summary.id != widget.detail.summary.id)) {
      _text.clear();
    }
  }

  Future<void> _send() async {
    final aid = widget.detail.aid;
    if (aid == null) return;
    final provider = videoActionsControllerProvider((
      id: widget.detail.summary.id,
      aid: aid,
    ));
    if (!ref.read(provider).signedIn) {
      widget.onLogin();
      return;
    }
    final text = _text.text.trim();
    if (text.isEmpty) return;
    if (TelevisionScope.active(context) && text.runes.length > 100) {
      showAppNotice(context, '弹幕最多 100 字，请缩短后发送');
      return;
    }
    final session = ref.read(playbackSessionProvider);
    if (session.detail?.summary.id != widget.detail.summary.id ||
        session.part?.cid != widget.part.cid ||
        session.media == null) {
      return;
    }
    final sendingCid = widget.part.cid;
    final generation = session.sourceGeneration;
    final position = session.snapshots.value.position;
    final style = session.danmakuSendStyle.value;
    final clearSentDraft = DanmakuComposerDraft.clearSentOf(context);
    final successful = await ref
        .read(provider.notifier)
        .send(
          widget.part.cid,
          text,
          position,
          style.mode,
          style.color,
          colorful: style.colorful,
          onSent: (id) => session.showSentDanmaku(
            cid: sendingCid,
            generation: generation,
            id: id,
            text: text,
            position: position,
            mode: style.mode,
            color: style.colorful ? 0xffffff : style.color,
            colorful: style.colorful,
          ),
        );
    if (successful) clearSentDraft?.call(text);
    if (!mounted ||
        widget.part.cid != sendingCid ||
        session.sourceGeneration != generation) {
      return;
    }
    if (successful && _text.text.trim() == text) _text.clear();
    final message = ref.read(provider).message;
    if (message != null) {
      showAppNotice(context, successful ? '弹幕已发送' : message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final aid = widget.detail.aid;
    if (aid == null) return const SizedBox.shrink();
    final provider = videoActionsControllerProvider((
      id: widget.detail.summary.id,
      aid: aid,
    ));
    final state = ref.watch(provider);
    final uncertain = state.uncertain.contains('send');
    final session = ref.watch(playbackSessionProvider);
    final tv = TelevisionScope.active(context);
    final epoch = tv ? ref.read(sessionEpochProvider)() : null;
    final generation = tv ? session.sourceGeneration : null;
    final source = tv
        ? (widget.detail.summary.id, widget.part.playbackKey)
        : null;
    return Container(
      height: (MediaQuery.textScalerOf(context).scale(12) + 20).clamp(
        tv ? 56 : 44,
        double.infinity,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .16),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          DanmakuSendStyleButton(
            canSendColorful: ref.watch(authControllerProvider).isVip,
            style: session.danmakuSendStyle,
            onChanged: (style) async {
              await ref
                  .read(settingsControllerProvider.notifier)
                  .setDanmakuSendStyle(style);
              if (mounted) {
                session.setDanmakuSendStyle(
                  ref
                      .read(settingsControllerProvider)
                      .requireValue
                      .danmakuSendStyle,
                );
              }
            },
            enabled: !state.busy,
          ),
          Expanded(
            child: tv
                ? TelevisionDanmakuInput(
                    controller: _text,
                    signedIn: state.signedIn,
                    busy: state.busy,
                    stillCurrent: () =>
                        mounted &&
                        (widget.detail.summary.id, widget.part.playbackKey) ==
                            source &&
                        session.sourceGeneration == generation &&
                        ref.read(sessionEpochProvider)() == epoch,
                  )
                : TextField(
                    controller: _text,
                    autofocus: DanmakuComposerDraft.autofocusOf(context),
                    maxLength: 100,
                    enabled: !state.busy,
                    style: const TextStyle(fontSize: 12, color: Colors.white),
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                      hintText: state.signedIn ? '发个友善的弹幕见证当下' : '登录后发送弹幕',
                      hintStyle: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                      counterText: '',
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
          ),
          if (uncertain)
            Tooltip(
              message: '核对上一条弹幕的发送结果后恢复发送',
              child: TextButton(
                onPressed: state.busy
                    ? null
                    : ref.read(provider.notifier).acknowledgeDanmaku,
                child: const Text('已核对', style: TextStyle(fontSize: 12)),
              ),
            )
          else
            TextButton(
              onPressed: state.busy ? null : _send,
              child: Text(
                state.busy ? '发送中' : '发送',
                style: const TextStyle(fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
