import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/presentation/page_back_scope.dart';
import '../../core/presentation/television_playback_scope.dart';
import '../../core/presentation/television_scope.dart';
import '../../core/presentation/workspace_activity.dart';
import 'content_link_scope.dart';
import 'playback_sidebar_toggle.dart';

/// The player occupies the same element in both layouts. The sidebar is
/// mounted on its first visit and kept offstage while watching the picture.
class TelevisionPlaybackLayout extends StatefulWidget {
  const TelevisionPlaybackLayout({
    super.key,
    required this.scope,
    required this.player,
    required this.info,
    this.detailsFocus,
  });

  final TelevisionPlaybackScope scope;
  final Widget player, info;
  final FocusNode? detailsFocus;

  @override
  State<TelevisionPlaybackLayout> createState() =>
      _TelevisionPlaybackLayoutState();
}

class _TelevisionPlaybackLayoutState extends State<TelevisionPlaybackLayout> {
  final _return = FocusNode(debugLabel: 'Return to TV player');
  bool _visited = false;
  bool _active = false;
  Object? _shownLink;

  @override
  void dispose() {
    _return.dispose();
    super.dispose();
  }

  bool _close() {
    if (!widget.scope.showingDetails || !WorkspaceActivity.isActive(context)) {
      return false;
    }
    widget.scope.toggleDetails();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final shown = widget.scope.showingDetails;
    final active = shown && WorkspaceActivity.isActive(context);
    final link = ContentLinkScope.of(context);
    if (link.comment == null) {
      _shownLink = null;
    } else if (_shownLink != link && WorkspaceActivity.isActive(context)) {
      _shownLink = link;
      // A notification targeting a reply needs the comments pane. Closing
      // details by hand must not reopen it on an unrelated rebuild.
      if (!shown) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _shownLink == link &&
              !widget.scope.showingDetails &&
              WorkspaceActivity.isActive(context) &&
              ModalRoute.isCurrentOf(context) != false) {
            widget.scope.toggleDetails();
          }
        });
      }
    }
    _visited |= shown;
    if (active && !_active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_active || ModalRoute.isCurrentOf(context) == false) {
          return;
        }
        final target = widget.detailsFocus;
        if (target != null &&
            target.context != null &&
            target.canRequestFocus) {
          target.requestFocus();
        } else {
          _return.requestFocus();
        }
      });
    }
    _active = active;
    return PageBackHandler(
      enabled: active,
      onBack: _close,
      child: LayoutBuilder(
        builder: (context, bounds) {
          final width = bounds.maxWidth;
          final overlay = width < 800;
          final sidebarWidth = math.min(
            width,
            (width * .44).clamp(400.0, 640.0),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                right: shown && !overlay ? sidebarWidth : 0,
                child: ExcludeFocus(
                  excluding: shown,
                  child: IgnorePointer(
                    ignoring: shown,
                    child: PlaybackInfoScope(
                      showInfo: shown,
                      tooltip: shown ? '返回画面' : '查看详情',
                      onToggle: widget.scope.toggleDetails,
                      child: widget.player,
                    ),
                  ),
                ),
              ),
              if (_visited)
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: sidebarWidth,
                  child: Offstage(
                    offstage: !shown,
                    child: ExcludeFocus(
                      excluding: !active,
                      child: WorkspaceActivity(
                        active: active,
                        previewing:
                            shown &&
                            !active &&
                            WorkspaceActivity.isVisible(context),
                        child: TickerMode(
                          enabled:
                              shown && WorkspaceActivity.isVisible(context),
                          child: Material(
                            color: Theme.of(context).colorScheme.surface,
                            child: SafeArea(
                              minimum: TelevisionScope.safeInsets(context)
                                  .copyWith(left: overlay ? null : 0),
                              left: overlay,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      focusNode: _return,
                                      onPressed: _close,
                                      icon: const Icon(Icons.arrow_back),
                                      label: const Text('返回画面'),
                                    ),
                                  ),
                                  Expanded(child: widget.info),
                                ],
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
        },
      ),
    );
  }
}
