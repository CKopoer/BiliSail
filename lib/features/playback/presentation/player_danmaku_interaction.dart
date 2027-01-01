part of 'playback_panel.dart';

/// Installed only on interactive player surfaces. The existing tap recognizer
/// still arbitrates double taps, holds and drags. A raw down only captures what
/// was under the finger before the double-tap deadline.
class _DanmakuGestureSurface extends ConsumerStatefulWidget {
  const _DanmakuGestureSurface({
    super.key,
    required this.owner,
    required this.session,
  });
  final _PlayerViewState owner;
  final PlaybackSession session;

  @override
  ConsumerState<_DanmakuGestureSurface> createState() =>
      _DanmakuGestureSurfaceState();
}

class _DanmakuGestureSurfaceState
    extends ConsumerState<_DanmakuGestureSurface> {
  late final _generation = widget.session.sourceGeneration;
  late final _epoch = widget.session.sessionEpoch();
  DanmakuHit? _down;
  ({DanmakuHit hit, double x})? _hover;
  bool _headerDown = false;
  String? _waiting;
  Offset _pointer = Offset.zero;
  bool _reportActive = false;
  Timer? _timer;
  ModalRoute<void>? _dialog;

  bool get _current =>
      mounted &&
      widget.owner._danmakuInteractionActive &&
      widget.session.sourceGeneration == _generation &&
      widget.session.sessionEpoch() == _epoch &&
      widget.session.sourceMatchesAccount &&
      !widget.session.snapshots.value.isSeeking &&
      widget.owner._danmakuSurface.currentContext != null;

  DanmakuHit? _hit(Offset local) {
    if (!_current || !widget.owner._canSelectDanmaku) return null;
    return PlayerDanmakuOverlay.hitTest(widget.owner._danmakuSurface, local);
  }

  void _pointerDown(PointerDownEvent event) {
    _clearHover();
    _headerDown = event.pointer == widget.owner._headerPointer;
    _down =
        event.kind != PointerDeviceKind.mouse ||
            event.buttons == kSecondaryMouseButton
        ? _hit(event.localPosition)
        : null;
  }

  void _tap({bool secondary = false}) {
    final hit = _down;
    _down = null;
    if (hit == null) {
      if (!secondary && !_headerDown) widget.owner._onSurfaceTap();
    } else if (_current && widget.owner._canSelectDanmaku) {
      unawaited(_open(hit));
    }
  }

  void _clearHover() {
    if (_reportActive) return;
    _timer?.cancel();
    _waiting = null;
    if (_hover != null) setState(() => _hover = null);
  }

  void _scheduleHoverHide() {
    if (_hover == null || _reportActive) return;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), _clearHover);
  }

  void _hoverAt(PointerHoverEvent event) {
    if (_reportActive ||
        _dialog != null ||
        event.kind != PointerDeviceKind.mouse) {
      return;
    }
    final position = _pointer = event.localPosition;
    // Keep a path from the text to the buttons as the original keeps moving.
    if (_hover?.hit.bounds.inflate(10).contains(position) == true) return;
    final hit = _hit(position);
    if (hit == null) {
      _clearHover();
      return;
    }
    if (_waiting == hit.id || _hover?.hit.id == hit.id) return;
    _clearHover();
    _waiting = hit.id;
    _timer = Timer(const Duration(milliseconds: 150), () {
      _waiting = null;
      if (!mounted) return;
      final current = _hit(_pointer);
      if (current != null && current.id == hit.id) {
        // Keep the menu within reach even at the ends of a long comment.
        // Freeze its position while the pointer travels to the actions.
        setState(() => _hover = (hit: current, x: _pointer.dx));
        _scheduleHoverHide();
      }
    });
  }

  Widget _menu(DanmakuHit hit, VoidCallback close) {
    return _DanmakuMenu(
      key: ValueKey(hit.id),
      hit: hit,
      close: close,
      onReportChanged: (open) {
        _reportActive = open;
        if (!open && mounted) _scheduleHoverHide();
      },
      isCurrent: () => _current,
      create: () {
        // Resolve once per selection, even if the player controls rebuild.
        final target = widget.session.danmakuTarget(hit);
        if (target == null) return null;
        return DanmakuInteractionController(
          ref.read(danmakuInteractionRepositoryProvider),
          target,
          () => _current,
        );
      },
    );
  }

  Future<void> _open(DanmakuHit hit) async {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || _dialog != null) return;
    final anchor = hit.bounds.shift(box.localToGlobal(Offset.zero));
    final theme = _playerControlsTheme(context);
    final owner = widget.owner;
    owner._onControlsMenuChanged(true, reveal: false);
    try {
      await showAppDialog<void>(
        context: context,
        barrierColor: Colors.transparent,
        useSafeArea: false,
        builder: (context) {
          final route = _dialog = ModalRoute.of<void>(context);
          if (!_current) {
            _removeDanmakuRoute(route);
            return const SizedBox.shrink();
          }
          return Theme(
            data: theme,
            child: CustomSingleChildLayout(
              delegate: _DanmakuMenuPosition(
                anchor,
                MediaQuery.paddingOf(context),
              ),
              child: _menu(hit, () {
                if (route?.isCurrent == true) Navigator.pop(context);
              }),
            ),
          );
        },
      );
    } finally {
      _dialog = null;
      owner._onControlsMenuChanged(false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _removeDanmakuRoute(_dialog);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hover = _hover;
    return MouseRegion(
      onExit: (_) => _clearHover(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerDown: _pointerDown,
            onPointerCancel: (_) => _down = null,
            onPointerHover: _hoverAt,
            child: widget.owner._tapTarget(
              _tap,
              secondaryTap: () => _tap(secondary: true),
              doubleTap: () {
                if (!_headerDown) widget.owner._onSurfaceDoubleTap();
              },
            ),
          ),
          if (hover != null)
            CustomSingleChildLayout(
              delegate: _DanmakuMenuPosition(
                hover.hit.bounds,
                EdgeInsets.zero,
                centerX: hover.x,
              ),
              child: MouseRegion(
                onEnter: (_) => _timer?.cancel(),
                onExit: (_) => _scheduleHoverHide(),
                child: Theme(
                  data: _playerControlsTheme(context),
                  child: _menu(hover.hit, _clearHover),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

void _removeDanmakuRoute(ModalRoute<Object?>? route) {
  if (route == null) return;
  scheduleMicrotask(() {
    if (route.isActive) route.navigator?.removeRoute(route);
  });
}

class _DanmakuMenuPosition extends SingleChildLayoutDelegate {
  const _DanmakuMenuPosition(this.anchor, this.padding, {this.centerX});
  final Rect anchor;
  final EdgeInsets padding;
  final double? centerX;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - padding.horizontal - 16),
        maxHeight: math.max(0, constraints.maxHeight - padding.vertical - 16),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final right = size.width - padding.right - childSize.width - 8;
    final bottom = size.height - padding.bottom - childSize.height - 8;
    final y = anchor.bottom + 6 <= bottom
        ? anchor.bottom + 6
        : anchor.top - childSize.height - 6;
    return Offset(
      ((centerX ?? anchor.center.dx) - childSize.width / 2).clamp(
        padding.left + 8,
        math.max(padding.left + 8, right),
      ),
      y.clamp(padding.top + 8, math.max(padding.top + 8, bottom)),
    );
  }

  @override
  bool shouldRelayout(_DanmakuMenuPosition oldDelegate) =>
      oldDelegate.anchor != anchor ||
      oldDelegate.padding != padding ||
      oldDelegate.centerX != centerX;
}

class _DanmakuMenu extends StatefulWidget {
  const _DanmakuMenu({
    super.key,
    required this.hit,
    required this.close,
    required this.onReportChanged,
    required this.isCurrent,
    required this.create,
  });
  final DanmakuHit hit;
  final VoidCallback close;
  final ValueChanged<bool> onReportChanged;
  final bool Function() isCurrent;
  final DanmakuInteractionController? Function() create;

  @override
  State<_DanmakuMenu> createState() => _DanmakuMenuState();
}

typedef _Report = ({int reason, String content});

class _DanmakuMenuState extends State<_DanmakuMenu> {
  late final _controller = widget.create();
  ModalRoute<_Report>? _reportRoute;
  bool _reportOpen = false;
  bool get _valid =>
      mounted && widget.isCurrent() && ModalRoute.isCurrentOf(context) != false;

  @override
  void initState() {
    super.initState();
    unawaited(_controller?.load());
  }

  @override
  void dispose() {
    _removeDanmakuRoute(_reportRoute);
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    if (!_valid) return;
    try {
      await ProviderScope.containerOf(
        context,
        listen: false,
      ).read(clipboardLinkControllerProvider).copy(widget.hit.text);
      if (!mounted || !_valid) return;
      showAppNotice(context, '已复制弹幕');
      widget.close();
    } on PlatformException {
      if (mounted && _valid) showAppNotice(context, '复制失败，请重试');
    }
  }

  Future<void> _report(DanmakuInteractionController controller) async {
    if (_reportOpen || !_valid) return;
    _reportOpen = true;
    // Showing a modal sends a mouse exit to the surface under it. Keep this
    // selection mounted until the report dialog and its submission finish.
    final onReportChanged = widget.onReportChanged;
    final text = widget.hit.text;
    onReportChanged(true);
    try {
      final result = await showAppDialog<_Report>(
        context: context,
        builder: (context) {
          _reportRoute = ModalRoute.of<_Report>(context);
          if (!mounted) _removeDanmakuRoute(_reportRoute);
          return _DanmakuReportDialog(text: text);
        },
      );
      if (result != null && _valid) {
        await controller.report(result.reason, result.content);
      }
    } finally {
      onReportChanged(false);
      _reportOpen = false;
      _reportRoute = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Material(
      key: const ValueKey('player-danmaku-menu'),
      color: const Color(0xf21d1e23),
      elevation: 6,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: controller == null ? 204 : 268,
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.hit.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
              if (controller == null)
                _actions(null)
              else
                ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => _actions(controller),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actions(DanmakuInteractionController? controller) {
    final likes = controller?.likes;
    final liked = likes?.liked == true;
    final busy = controller?.writing == true;
    void login() => showAppNotice(context, '请先登录');
    Widget action(
      IconData icon,
      String label,
      VoidCallback? tap, {
      bool active = false,
    }) => TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: active
            ? Theme.of(context).colorScheme.primary
            : Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(44, 40),
      ),
      onPressed: tap,
      icon: Icon(icon, size: 18),
      label: Text(label),
    );
    Widget likeAction(DanmakuInteractionController controller) {
      var label = '点赞';
      VoidCallback? tap;
      if (!controller.signedIn) {
        tap = login;
      } else if (controller.loading) {
        label = '查询中';
      } else if (likes == null) {
        label = '重试';
        tap = controller.load;
      } else {
        if (likes.count > 0) {
          label = '${likes.count}';
        } else if (liked) {
          label = '已赞';
        }
        tap = controller.toggleLike;
      }
      return Tooltip(
        message: liked ? '取消点赞' : '点赞',
        child: action(
          liked ? Icons.thumb_up_alt : Icons.thumb_up_alt_outlined,
          label,
          busy ? null : tap,
          active: liked,
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            if (controller != null) likeAction(controller),
            action(Icons.copy_outlined, '复制', _copy),
            if (controller != null && !controller.target.own)
              action(
                Icons.flag_outlined,
                controller.reported ? '已举报' : '举报',
                busy || controller.reported
                    ? null
                    : controller.signedIn
                    ? () => _report(controller)
                    : login,
              ),
          ],
        ),
        if (controller?.message case final message?)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              message,
              style: const TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ),
      ],
    );
  }
}

class _DanmakuReportDialog extends StatefulWidget {
  const _DanmakuReportDialog({required this.text});
  final String text;
  @override
  State<_DanmakuReportDialog> createState() => _DanmakuReportDialogState();
}

class _DanmakuReportDialogState extends State<_DanmakuReportDialog> {
  static const _reasons = {
    1: '违法违禁',
    2: '色情低俗',
    3: '赌博诈骗',
    4: '人身攻击',
    5: '侵犯隐私',
    6: '垃圾广告',
    7: '引战',
    8: '剧透',
    9: '恶意刷屏',
    10: '视频无关',
    12: '青少年不良信息',
    13: '违法信息外链',
    11: '其他',
  };
  int? _reason;
  String _content = '';

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    return AlertDialog(
      title: const Text('举报弹幕'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.text, maxLines: 3, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final entry in _reasons.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: reason == entry.key,
                    onSelected: (_) => setState(() {
                      _reason = entry.key;
                      if (_reason != 11) _content = '';
                    }),
                  ),
              ],
            ),
            if (reason == 11)
              TextField(
                minLines: 1,
                maxLines: 4,
                maxLength: 200,
                decoration: const InputDecoration(labelText: '补充说明（必填）'),
                onChanged: (value) => setState(() => _content = value.trim()),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: reason == null || (reason == 11 && _content.isEmpty)
              ? null
              : () =>
                    Navigator.pop(context, (reason: reason, content: _content)),
          child: const Text('提交举报'),
        ),
      ],
    );
  }
}
