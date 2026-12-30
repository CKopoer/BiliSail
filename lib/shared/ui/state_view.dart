import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/presentation/workspace_activity.dart';
import 'app_transitions.dart';

final class StateView extends StatelessWidget {
  const StateView.loading({super.key, this.message = '正在加载…'})
    : icon = Icons.hourglass_empty_rounded,
      actionLabel = null,
      onAction = null,
      actionBuilder = null,
      isLoading = true;

  const StateView.empty({
    super.key,
    required this.message,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
    this.actionBuilder,
  }) : isLoading = false;

  const StateView.error({
    super.key,
    this.message = '加载失败，请稍后再试',
    this.onAction,
    this.actionBuilder,
  }) : icon = Icons.wifi_off_rounded,
       actionLabel = '重试',
       isLoading = false;

  final String message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// May add actions around the default button, or return null to keep it.
  final Widget? Function(BuildContext context, Widget? action)? actionBuilder;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final button = actionLabel != null && onAction != null
        ? OutlinedButton(onPressed: onAction, child: Text(actionLabel!))
        : null;
    final customActions = actionBuilder?.call(context, button);
    final actions = customActions ?? button;
    final body = Padding(
      padding: customActions == null
          ? const EdgeInsets.symmetric(horizontal: 24, vertical: 32)
          : const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoading)
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(icon, size: 36, color: muted),
            const SizedBox(height: 14),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: muted, height: 1.5),
            ),
            if (actions != null) ...[const SizedBox(height: 16), actions],
          ],
        ),
      ),
    );
    if (customActions != null) {
      // This view can replace a dark video surface or occupy a short split pane.
      return Material(
        color: Theme.of(context).colorScheme.surface,
        child: Center(
          child: SingleChildScrollView(primary: false, child: body),
        ),
      );
    }
    final content = Center(child: body);
    return isLoading ? _LoadingHint(child: content) : content;
  }
}

/// Reserve the final geometry but skip painting short-lived placeholders.
/// Only this leaf can be muted, never the page's Riverpod subscriptions.
class _LoadingHint extends StatefulWidget {
  const _LoadingHint({required this.child});
  final Widget child;

  @override
  State<_LoadingHint> createState() => _LoadingHintState();
}

class _LoadingHintState extends State<_LoadingHint> {
  Timer? _delay;
  bool _ready = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppTransitionScope.enabledOf(context)) {
      _delay?.cancel();
      _ready = true;
    } else if (!_ready) {
      _delay ??= Timer(const Duration(milliseconds: 120), () {
        setState(() => _ready = true);
      });
    }
  }

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: _ready && WorkspaceActivity.isVisible(context),
    child: Opacity(opacity: _ready ? 1 : 0, child: widget.child),
  );

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }
}
