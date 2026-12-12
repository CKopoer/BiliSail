import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/presentation/workspace_activity.dart';
import 'app_dialog.dart';

/// Direction keys navigate normally until this control has been activated.
/// The draft is local to the modal route and Back always discards it.
class TelevisionStepSlider extends StatelessWidget {
  const TelevisionStepSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.save,
    this.fractionDigits = 0,
    this.autofocus = false,
    this.suffix = '',
    this.zeroLabel,
  }) : assert(divisions > 0 && max > min);

  final String label, suffix;
  final String? zeroLabel;
  final double value, min, max;
  final int divisions, fractionDigits;
  final ValueChanged<double> save;
  final bool autofocus;

  String _format(double value) {
    if (value == 0 && zeroLabel != null) return '0（$zeroLabel）';
    return '${value.toStringAsFixed(fractionDigits)}$suffix';
  }

  Future<void> _edit(BuildContext context) async {
    final step = (max - min) / divisions;
    var index = ((value - min) / step).round().clamp(0, divisions);
    var repeatPending = false;
    final result = await showAppDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final draft = min + step * index;
          void commit() => Navigator.pop(context, draft);
          return AlertDialog(
            title: Text(label),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '范围 ${_format(min)} – ${_format(max)}，每次 ${_format(step)}',
                ),
                const SizedBox(height: 12),
                Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) {
                    final delta = switch (event.logicalKey) {
                      LogicalKeyboardKey.arrowLeft => -1,
                      LogicalKeyboardKey.arrowRight => 1,
                      _ => 0,
                    };
                    if (delta == 0) return KeyEventResult.ignored;
                    if (event is KeyRepeatEvent && repeatPending) {
                      return KeyEventResult.handled;
                    }
                    if (event is! KeyUpEvent && !event.synthesized) {
                      repeatPending = true;
                      SchedulerBinding.instance.addPostFrameCallback(
                        (_) => repeatPending = false,
                      );
                      update(() => index = (index + delta).clamp(0, divisions));
                    }
                    return KeyEventResult.handled;
                  },
                  child: FilledButton(
                    autofocus: true,
                    onPressed: commit,
                    child: Semantics(
                      liveRegion: true,
                      child: Text('◀   ${_format(draft)}   ▶'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: index / divisions),
                const SizedBox(height: 12),
                const Text('左右调整，确认保存，返回撤销'),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(onPressed: commit, child: const Text('保存')),
            ],
          );
        },
      ),
    );
    if (result != null &&
        result != value &&
        context.mounted &&
        ModalRoute.isCurrentOf(context) != false &&
        (context.getInheritedWidgetOfExactType<WorkspaceActivity>()?.active ??
            true)) {
      save(result);
    }
  }

  @override
  Widget build(BuildContext context) => OutlinedButton(
    autofocus: autofocus,
    onPressed: () => _edit(context),
    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
    child: Text('$label · ${_format(value)}'),
  );
}
