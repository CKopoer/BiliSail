import 'dart:async';

import 'package:flutter/widgets.dart';

/// One host per workspace. The playback page keeps its session while offstage.
/// A delayed cleanup must never remove a newer owner's surface.
final class MobileMiniPlayerCoordinator extends ChangeNotifier {
  MobileMiniPlayerCoordinator({required this.minimize, required this.restore});

  final bool Function(String id) minimize;
  final void Function(String id) restore;
  bool Function()? onBack;
  Object? _owner;
  String? _tab;
  WidgetBuilder? _builder;
  VoidCallback? _dismiss;
  bool _disposed = false;

  bool get floating => _builder != null;
  bool owns(Object request) => identical(_owner, request);

  bool claim({
    required Object request,
    required String tab,
    required VoidCallback dismiss,
    WidgetBuilder? builder,
  }) {
    if (_disposed || _owner != null) return false;
    _owner = request;
    _tab = tab;
    _builder = builder;
    _dismiss = dismiss;
    notifyListeners();
    return true;
  }

  void release(Object request) {
    if (!owns(request)) return;
    _owner = _tab = _builder = _dismiss = null;
    // A tab can disappear while the shell is rebuilding its child list.
    scheduleMicrotask(() {
      if (!_disposed) notifyListeners();
    });
  }

  void selectedPlayback(String id) {
    if (_owner == null || (id == _tab && !floating)) return;
    _dismiss?.call();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

typedef MobilePlaybackLocation = ({
  String tab,
  MobileMiniPlayerCoordinator coordinator,
});

class MobileMiniPlayerHost extends StatelessWidget {
  const MobileMiniPlayerHost({
    super.key,
    required this.controller,
    required this.bottomBar,
    required this.child,
  });

  final MobileMiniPlayerCoordinator controller;
  final double bottomBar;
  final Widget child;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final builder = controller._builder;
          if (builder == null) return const SizedBox.shrink();
          final media = MediaQuery.of(context);
          final bottom = media.viewPadding.bottom + bottomBar;
          return MediaQuery(
            data: media.copyWith(
              viewInsets: media.viewInsets.copyWith(
                bottom: media.viewInsets.bottom < bottom
                    ? bottom
                    : media.viewInsets.bottom,
              ),
            ),
            child: KeyedSubtree(
              key: ObjectKey(controller._owner),
              child: Builder(builder: builder),
            ),
          );
        },
      ),
    ],
  );
}
