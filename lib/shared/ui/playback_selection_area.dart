import 'package:material_ui/material_ui.dart';

import '../../core/presentation/television_scope.dart';

/// SelectionArea handles arrow keys as caret movement. Keep static text out
/// of remote traversal so the keys reach the surrounding playback controls.
class PlaybackSelectionArea extends StatelessWidget {
  const PlaybackSelectionArea({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      TelevisionScope.active(context) ? child : SelectionArea(child: child);
}
