import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/input/input_stroke.dart';
import '../../core/input/shortcut_dispatcher.dart';
import '../../domain/shortcut_command.dart';
import '../../core/presentation/input_scope.dart';
import '../../core/presentation/workspace_activity.dart';

class PlaybackPageCommands extends StatelessWidget {
  const PlaybackPageCommands({
    super.key,
    required this.previousPart,
    required this.nextPart,
    required this.toggleInfo,
    required this.child,
    this.hasNext = false,
    this.onCompleted,
    this.onRelatedCompleted,
    this.onLoopCompleted,
    this.completedOverlay,
    this.episodePicker,
    this.toggleDescription,
    this.toggleComments,
  });
  final VoidCallback previousPart, nextPart, toggleInfo;
  final VoidCallback? toggleDescription, toggleComments;
  final Widget child;
  final bool hasNext;
  final FutureOr<void> Function()? onCompleted,
      onRelatedCompleted,
      onLoopCompleted;
  final Widget? completedOverlay;
  final Widget Function(VoidCallback close)? episodePicker;
  static PlaybackPageCommands? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PageCommands>()?.commands;
  @override
  Widget build(BuildContext context) => CommandTargetScope<Object>(
    scope: CommandScope.page,
    active: WorkspaceActivity.isActive(context),
    commands: {
      for (final (command, action) in [
        (ShortcutAction.previousPart, previousPart),
        (ShortcutAction.nextPart, nextPart),
        (ShortcutAction.fullWindow, toggleInfo),
        if (toggleDescription case final toggle?)
          (ShortcutAction.toggleVideoDescription, toggle),
        if (toggleComments case final toggle?)
          (ShortcutAction.toggleVideoComments, toggle),
      ])
        command: (stroke) {
          if (stroke.phase != InputPhase.down) return CommandOutcome.noOp;
          if (command != ShortcutAction.previousPart &&
              command != ShortcutAction.nextPart) {
            InputScope.of<Object>(context)?.dispatcher.beforeNavigation();
          }
          action();
          return CommandOutcome.completed;
        },
    },
    child: _PageCommands(commands: this, child: child),
  );
}

class _PageCommands extends InheritedWidget {
  const _PageCommands({required this.commands, required super.child});
  final PlaybackPageCommands commands;
  @override
  bool updateShouldNotify(_PageCommands oldWidget) => true;
}
