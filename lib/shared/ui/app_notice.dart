import 'dart:async';

import 'package:material_ui/material_ui.dart';

typedef AppNoticeAction = ({String label, VoidCallback onPressed});

/// Shows one transient notice above the app's routes.
void showAppNotice(
  BuildContext context,
  String message, {
  AppNoticeAction? action,
}) {
  final host = context.findAncestorStateOfType<_AppNoticeHostState>();
  if (host == null) {
    throw FlutterError('showAppNotice requires an AppNoticeHost ancestor.');
  }
  host.show(message, action);
}

/// Install through MaterialApp.builder so dialogs and fullscreen share a host.
class AppNoticeHost extends StatefulWidget {
  const AppNoticeHost({super.key, required this.child});

  final Widget child;

  static Widget builder(BuildContext context, Widget? child) =>
      AppNoticeHost(child: child ?? const SizedBox.shrink());

  @override
  State<AppNoticeHost> createState() => _AppNoticeHostState();
}

class _AppNoticeHostState extends State<AppNoticeHost> {
  Timer? _dismissTimer;
  ({String message, AppNoticeAction? action})? _notice;

  void show(String message, AppNoticeAction? action) {
    _dismissTimer?.cancel();
    setState(() => _notice = (message: message, action: action));
    _dismissTimer = Timer(
      action == null
          ? const Duration(milliseconds: 1500)
          : const Duration(seconds: 4),
      _dismiss,
    );
  }

  void _dismiss() {
    _dismissTimer?.cancel();
    setState(() => _notice = null);
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = _notice;
    final theme = Theme.of(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (notice != null)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: notice.action == null,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                child: SafeArea(
                  minimum: const EdgeInsets.all(16),
                  child: Align(
                    alignment: const Alignment(0, .35),
                    child: Semantics(
                      liveRegion: true,
                      child: Material(
                        color: theme.colorScheme.inverseSurface.withValues(
                          alpha: .95,
                        ),
                        elevation: 4,
                        shadowColor: Colors.black26,
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          constraints: const BoxConstraints(maxWidth: 320),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: _content(theme, notice.message, notice.action),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _content(ThemeData theme, String message, AppNoticeAction? action) {
    final text = Text(
      message,
      textAlign: TextAlign.center,
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.onInverseSurface,
        fontSize: 13,
        height: 1.4,
      ),
    );
    if (action == null) return text;
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        text,
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: theme.colorScheme.inversePrimary,
          ),
          onPressed: () {
            if (_notice?.action != action) return;
            _dismiss();
            action.onPressed();
          },
          child: Text(action.label),
        ),
      ],
    );
  }
}
