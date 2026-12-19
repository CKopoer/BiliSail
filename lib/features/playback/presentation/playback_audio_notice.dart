import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../application/playback_session.dart';

class PlaybackAudioNotice extends StatelessWidget {
  const PlaybackAudioNotice({
    super.key,
    required this.session,
    this.compact = false,
    this.interactive = true,
  });

  final PlaybackSession session;
  final bool compact;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    final message = session.roomOffline ? '直播已结束' : session.audioNotice;
    if (message == null) return const SizedBox.shrink();
    final restore =
        interactive && session.temporarilyMuted && session.hasPlaybackIntent;
    return Material(
      color: Colors.black87,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                compact && session.temporarilyMuted ? '静音播放' : message,
                style: const TextStyle(color: Colors.white, fontSize: 12),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (restore)
              TextButton(
                onPressed: () => unawaited(session.restoreAudio()),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('恢复声音'),
              ),
          ],
        ),
      ),
    );
  }
}
