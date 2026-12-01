import 'package:material_ui/material_ui.dart';

import 'window_caption.dart';
import 'window_service.dart';

/// Window actions for the borderless detached playback window.
///
/// The native caption is hidden for this window and the player owns the top
/// edge. These buttons follow the page's own "more" menu so minimizing,
/// maximizing and closing stay reachable without a dedicated title bar.
class PlaybackWindowCaptionActions extends StatelessWidget {
  const PlaybackWindowCaptionActions({super.key, required this.window});

  final WindowService window;

  @override
  Widget build(BuildContext context) {
    // The mini player can shrink below 420 logical pixels. Its own controls
    // already expose restore and close there, so the page row stays hidden.
    if (MediaQuery.sizeOf(context).width < 420) {
      return const SizedBox.shrink();
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DesktopCaptionButton(
          tooltip: '最小化',
          icon: Icons.remove_rounded,
          onPressed: window.minimizePlaybackWindow,
        ),
        ValueListenableBuilder<bool>(
          valueListenable: window.maximized,
          builder: (context, maximized, _) => DesktopCaptionButton(
            tooltip: maximized ? '还原' : '最大化',
            icon: maximized
                ? Icons.filter_none_rounded
                : Icons.crop_square_rounded,
            onPressed: window.togglePlaybackWindowMaximized,
          ),
        ),
        DesktopCaptionButton(
          tooltip: '关闭播放',
          icon: Icons.close_rounded,
          onPressed: window.onPlaybackWindowClose,
          close: true,
        ),
      ],
    );
  }
}

/// Always-available grip along the borderless playback window's top edge.
///
/// The player controls auto-hide, so relying only on the in-player toolbar
/// would leave the window unmovable while controls are hidden. A narrow strip
/// at the very edge keeps dragging and double-click maximize predictable
/// without covering the back/home or window buttons.
class PlaybackWindowDragHandle extends StatelessWidget {
  const PlaybackWindowDragHandle({super.key, required this.window});

  final WindowService window;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.move,
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => window.startDraggingPlaybackWindow(),
      onDoubleTap: window.togglePlaybackWindowMaximized,
      child: const SizedBox.expand(),
    ),
  );
}
