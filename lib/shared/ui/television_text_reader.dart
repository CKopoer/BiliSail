import 'package:material_ui/material_ui.dart';

import 'app_dialog.dart';

typedef TelevisionReadingAction = ({String label, VoidCallback open});

/// Keeps inline text links accessible to a remote without parsing them again.
class TelevisionTextReader extends StatefulWidget {
  const TelevisionTextReader({
    super.key,
    required this.title,
    required this.text,
    required this.actions,
    required this.child,
  });

  final String title;
  final String text;
  final List<TelevisionReadingAction> actions;
  final Widget child;

  @override
  State<TelevisionTextReader> createState() => _TelevisionTextReaderState();
}

class _TelevisionTextReaderState extends State<TelevisionTextReader> {
  ModalRoute<Object?>? _reader;
  bool _opening = false;

  void _dismiss() {
    final route = _reader;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  @override
  void didUpdateWidget(TelevisionTextReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text || widget.title != oldWidget.title) {
      _dismiss();
    }
  }

  @override
  void dispose() {
    _dismiss();
    super.dispose();
  }

  Future<void> _read() async {
    if (_opening) return;
    _opening = true;
    final source = widget;
    try {
      final index = await showAppDialog<int>(
        context: context,
        builder: (dialog) {
          _reader = ModalRoute.of(dialog);
          return _ReadingDialog(source);
        },
      );
      if (!mounted ||
          index == null ||
          widget.text != source.text ||
          widget.title != source.title ||
          index >= widget.actions.length ||
          widget.actions[index].label != source.actions[index].label) {
        return;
      }
      widget.actions[index].open();
    } finally {
      _reader = null;
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: _read,
    child: Semantics(hint: '阅读${widget.title}全文', child: widget.child),
  );
}

class _ReadingDialog extends StatefulWidget {
  const _ReadingDialog(this.source);
  final TelevisionTextReader source;

  @override
  State<_ReadingDialog> createState() => _ReadingDialogState();
}

class _ReadingDialogState extends State<_ReadingDialog> {
  final _scroll = ScrollController();

  void _page(int step) {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final offset = pos.pixels + step * pos.viewportDimension * .85;
    _scroll.jumpTo(offset.clamp(pos.minScrollExtent, pos.maxScrollExtent));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: SizedBox(
        width: 680,
        height: 460,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                source.title,
                style: Theme.of(context).textTheme.titleMedium,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 8),
              Expanded(
                flex: 3,
                child: Scrollbar(
                  controller: _scroll,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.only(right: 16),
                    child: Text(
                      source.text,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                ),
              ),
              const Divider(),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => _page(-1),
                    child: const Text('上一屏'),
                  ),
                  FilledButton(
                    autofocus: true,
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                  TextButton(
                    onPressed: () => _page(1),
                    child: const Text('下一屏'),
                  ),
                ],
              ),
              if (source.actions.isNotEmpty)
                Expanded(
                  child: ListView.builder(
                    primary: false,
                    itemCount: source.actions.length,
                    itemBuilder: (context, index) => ListTile(
                      leading: const Icon(Icons.open_in_new),
                      title: Text(
                        source.actions[index].label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.pop(context, index),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
