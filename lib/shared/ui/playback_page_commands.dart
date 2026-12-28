import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../core/input/input_stroke.dart';
import '../../core/input/shortcut_dispatcher.dart';
import '../../domain/shortcut_command.dart';
import '../../core/presentation/input_scope.dart';
import '../../core/presentation/workspace_activity.dart';
import '../../domain/playback_mode.dart';
import '../../domain/video_continuation.dart';
import '../../features/playback/domain/casting.dart';

typedef CastingEpisode = ({CastMediaRequest request, String title});

final class CastingEpisodes {
  const CastingEpisodes({
    required this.canPick,
    required this.titleFor,
    required this.picker,
    required this.next,
    this.isInteractive,
  });

  final bool Function(CastMediaRequest current) canPick;
  final String? Function(CastMediaRequest current) titleFor;
  final bool Function(CastMediaRequest current)? isInteractive;
  final Widget? Function(
    CastMediaRequest current,
    ValueChanged<CastingEpisode> onSelect,
  )
  picker;
  final Future<CastingEpisode?> Function(
    CastMediaRequest current, {
    required PlaybackMode mode,
    required bool continuousPlayback,
    required VideoContinuation videoContinuation,
    required bool Function() isCurrent,
  })
  next;
}

class PlaybackPageCommands extends StatelessWidget {
  const PlaybackPageCommands({
    super.key,
    required this.previousPart,
    required this.nextPart,
    required this.toggleInfo,
    required this.child,
    this.hasPrevious = false,
    this.hasNext = false,
    this.onCompleted,
    this.onLoopCompleted,
    this.completedOverlay,
    this.episodePicker,
    this.castingEpisodes,
    this.toggleDescription,
    this.toggleComments,
    this.panelsInFullScreen = false,
  });
  final VoidCallback previousPart, nextPart, toggleInfo;
  final VoidCallback? toggleDescription, toggleComments;

  /// True while the fullscreen route itself hosts the page's panels.
  final bool panelsInFullScreen;
  final Widget child;
  final bool hasPrevious, hasNext;
  final FutureOr<void> Function()? onCompleted, onLoopCompleted;
  final Widget? completedOverlay;
  final Widget Function(VoidCallback close)? episodePicker;
  final CastingEpisodes? castingEpisodes;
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
          if (!panelsInFullScreen &&
              command != ShortcutAction.previousPart &&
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
