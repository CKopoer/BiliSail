import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/bilibili_link.dart';
import '../../../domain/bilibili_video_reference.dart';
import '../../../shared/ui/workspace_link.dart';
import 'private_message_image.dart';

/// Unknown emote tokens retain their text. Supported Bilibili links are active.
class MessageRichText extends StatefulWidget {
  const MessageRichText({
    super.key,
    required this.text,
    this.emotes = const {},
    this.onOpenTarget,
    this.maxLines,
    this.style,
  });
  final String text;
  final Map<String, Uri> emotes;
  final ValueChanged<Uri>? onOpenTarget;
  final int? maxLines;
  final TextStyle? style;

  @override
  State<MessageRichText> createState() => _MessageRichTextState();
}

class _MessageRichTextState extends State<MessageRichText> {
  final _recognizers = <TapGestureRecognizer>[];
  static final _tokens = RegExp(
    r'''[a-z][a-z0-9+.-]*://[^\s<>"'，。！？；：、（）【】「」『』《》]+|'''
    r'(?<![a-z0-9_@./:?=&%#-])(?://)?(?:'
    '$bareBilibiliLinkHostPattern'
    r''')/[^\s<>"'，。！？；：、（）【】「」『』《》]+|\[[^\]\r\n]{1,64}\]''',
    caseSensitive: false,
  );

  void _release() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _release();
    final spans = <InlineSpan>[];
    var end = 0;
    for (final match in _tokens.allMatches(widget.text)) {
      if (match.start > end) {
        spans.add(TextSpan(text: widget.text.substring(end, match.start)));
      }
      final token = match.group(0) ?? '';
      final emote = widget.emotes[token];
      if (emote != null) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Tooltip(
              message: token,
              child: PrivateMessageImage(
                url: emote,
                preview: false,
                compact: true,
                label: token,
                fallbackText: token,
              ),
            ),
          ),
        );
      } else {
        final link = trimPublicLinkPunctuation(token);
        final target = parsePublicLinkText(link);
        final host = target?.host ?? '';
        final trusted =
            target != null &&
            (target.scheme == 'bilibili' ||
                isStandardWebUri(target) &&
                    (host == 'bilibili.com' ||
                        host.endsWith('.bilibili.com') ||
                        host == 'b23.tv'));
        if (trusted && widget.onOpenTarget != null) {
          void open() => widget.onOpenTarget?.call(
            target.scheme == 'http' ? target.replace(scheme: 'https') : target,
          );
          final recognizer = TapGestureRecognizer()
            ..onTap = open
            ..onTertiaryTapUp = WorkspaceLinkScope.middleClick(context, open);
          _recognizers.add(recognizer);
          spans.add(
            TextSpan(
              text: link,
              style: TextStyle(color: Theme.of(context).colorScheme.primary),
              recognizer: recognizer,
            ),
          );
          if (link.length < token.length) {
            spans.add(TextSpan(text: token.substring(link.length)));
          }
        } else {
          spans.add(TextSpan(text: token));
        }
      }
      end = match.end;
    }
    if (end < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(end)));
    }
    final span = TextSpan(children: spans, style: widget.style);
    if (widget.maxLines != null) {
      return Text.rich(
        span,
        maxLines: widget.maxLines,
        overflow: TextOverflow.ellipsis,
      );
    }
    // Paint message text directly in the list while keeping selection support.
    return SelectionArea(child: Text.rich(span));
  }
}
