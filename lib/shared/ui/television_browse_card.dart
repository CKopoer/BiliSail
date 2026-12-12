import 'package:material_ui/material_ui.dart';

import '../../core/presentation/workspace_activity.dart';
import 'television_card_focus.dart';
import 'workspace_link.dart';

/// One activation target for composite catalog, user, article and live cards.
class TelevisionBrowseCard extends StatefulWidget {
  static const borderWidth = 3.0;
  static const contentInsets = EdgeInsets.all(borderWidth);

  const TelevisionBrowseCard({
    super.key,
    required this.identity,
    required this.label,
    required this.onOpen,
    this.onAuthor,
    this.allowBackground = true,
    this.actions = const {},
    required this.child,
  });
  final Object identity;
  final String label;
  final VoidCallback onOpen;
  final VoidCallback? onAuthor;
  final bool allowBackground;
  final Map<String, VoidCallback> actions;
  final Widget child;

  @override
  State<TelevisionBrowseCard> createState() => _TelevisionBrowseCardState();
}

enum _Choice { open, background, author }

class _TelevisionBrowseCardState extends State<TelevisionBrowseCard> {
  bool _focused = false;
  bool _open = false;

  Future<void> _menu() async {
    if (_open || !_focused || !WorkspaceActivity.isActive(context)) return;
    _open = true;
    final identity = widget.identity;
    final choices = <Object, String>{
      _Choice.open: '打开',
      if (widget.allowBackground &&
          WorkspaceLinkScope.backgroundOpen(context, widget.onOpen) != null)
        _Choice.background: '后台打开',
      if (widget.onAuthor != null) _Choice.author: '查看 UP 主',
      for (final label in widget.actions.keys) label: label,
    };
    try {
      final selected = await showDialog<Object>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(
            widget.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          children: [
            for (final choice in choices.entries)
              ListTile(
                autofocus: choice.key == _Choice.open,
                minTileHeight: 48,
                title: Text(choice.value),
                onTap: () {
                  if (ModalRoute.isCurrentOf(context) == true) {
                    Navigator.pop(context, choice.key);
                  }
                },
              ),
          ],
        ),
      );
      if (!mounted ||
          selected == null ||
          widget.identity != identity ||
          !WorkspaceActivity.isActive(context)) {
        return;
      }
      if (selected is String) {
        widget.actions[selected]?.call();
        return;
      }
      if (selected is! _Choice) return;
      switch (selected) {
        case _Choice.open:
          widget.onOpen();
        case _Choice.background:
          if (widget.allowBackground) {
            WorkspaceLinkScope.backgroundOpen(context, widget.onOpen)?.call();
          }
        case _Choice.author:
          widget.onAuthor?.call();
      }
    } finally {
      _open = false;
    }
  }

  @override
  Widget build(BuildContext context) => TelevisionCardFocus(
    identity: widget.identity,
    label: widget.label,
    onOpen: widget.onOpen,
    onMenu: _menu,
    onFocusChange: (focused) {
      if (mounted && focused != _focused) setState(() => _focused = focused);
    },
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          width: TelevisionBrowseCard.borderWidth,
          color: _focused
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
        ),
      ),
      child: Padding(
        padding: TelevisionBrowseCard.contentInsets,
        child: widget.child,
      ),
    ),
  );
}
