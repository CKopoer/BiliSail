import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/network/api_requests.dart';
import '../core/presentation/app_input_host.dart';
import '../core/presentation/input_scope.dart';
import '../core/presentation/window_input_focus.dart';
import '../domain/app_failure.dart';
import '../domain/clipboard_playback_link.dart';
import '../domain/request_cancellation.dart';
import '../shared/application/clipboard_link_controller.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/video_card.dart' show durationLabel;
import '../shared/ui/workspace_link.dart';

/// One foreground check for the whole application, owned by the main view.
class ClipboardLinkHost extends ConsumerStatefulWidget {
  const ClipboardLinkHost({
    super.key,
    required this.enabled,
    required this.desktop,
    required this.router,
    required this.routes,
    required this.sessionEpoch,
    required this.child,
  });

  final bool enabled, desktop;
  final GoRouter router;
  final InputRouteObserver routes;
  final int sessionEpoch;
  final Widget child;

  @override
  ConsumerState<ClipboardLinkHost> createState() => _ClipboardLinkHostState();
}

class _ClipboardLinkHostState extends ConsumerState<ClipboardLinkHost>
    with WidgetsBindingObserver {
  final _window = WindowInputFocus.instance;
  Timer? _delay;
  int? _view;
  int? _lastFocusedView;
  bool _pending = false;
  Route<Object?>? _waitingFor;
  RequestCancellation? _request;
  ClipboardPlaybackLink? _candidate;
  DialogRoute<Uri>? _dialog;

  bool get _foreground =>
      mounted &&
      widget.enabled &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (!_window.observed || _window.viewId == _view);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _window.addListener(_focusChanged);
    FocusManager.instance.addListener(_schedule);
    _pending = widget.enabled;
    WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.of(context).viewId;
    _lastFocusedView ??= _window.viewId;
  }

  @override
  void didUpdateWidget(ClipboardLinkHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled || widget.sessionEpoch != oldWidget.sessionEpoch) {
      _cancel();
    }
    if (widget.enabled && !oldWidget.enabled) {
      _pending = true;
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _schedule();
    } else if (state != AppLifecycleState.inactive || widget.desktop) {
      // A mobile paste permission prompt can itself cause a transient
      // inactive/resumed pair. Only a real background trip arms another read.
      _cancel();
      _pending =
          widget.enabled &&
          (state != AppLifecycleState.inactive ||
              _lastFocusedView == null ||
              _lastFocusedView == _view);
    }
  }

  void _focusChanged() {
    final view = _window.viewId;
    if (view == null) {
      // Some desktop embedders only signal loss of view focus on Alt+Tab.
      if (widget.desktop && _lastFocusedView == _view && _request == null) {
        _pending = widget.enabled;
      }
      return;
    }
    _lastFocusedView = view;
    if (view != _view) {
      // Handoffs to the detached playback window aren't app activations.
      _cancel();
    } else {
      _schedule();
    }
  }

  void _cancel() {
    _delay?.cancel();
    _delay = null;
    _pending = false;
    _candidate = null;
    _request?.cancel();
    _request = null;
    final route = _dialog;
    _dialog = null;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  void _schedule() {
    if (!_pending || _delay != null || !_foreground || _waitingFor != null) {
      return;
    }
    _delay = Timer(const Duration(milliseconds: 600), () {
      _delay = null;
      if (!_foreground || _blocked()) return;
      _pending = false;
      unawaited(_check());
    });
  }

  bool _blocked() {
    final routes = widget.routes;
    final top = routes.top;
    if (top != null && (routes.modal || routes.presenting)) {
      _waitingFor = top;
      top.popped.then((_) {
        _waitingFor = null;
        _schedule();
      });
      return true;
    }
    return InputProtection.editingAt(
      FocusManager.instance.primaryFocus?.context,
    );
  }

  Future<void> _check() async {
    final controller = ref.read(clipboardLinkControllerProvider);
    final router = widget.router;
    final changes = router.routeInformationProvider;
    final epoch = widget.sessionEpoch;
    final sessionEpoch = ref.read(sessionEpochProvider);
    final request = _request = RequestCancellation();
    bool current() =>
        mounted && !request.isCancelled && sessionEpoch() == epoch;
    void routeChanged() => _cancel();
    changes.addListener(routeChanged);
    request.onCancel(() => changes.removeListener(routeChanged));
    try {
      final link = _candidate ?? await controller.read(request);
      if (!current() || link == null) return;
      if (!_foreground || _blocked()) {
        // Keep only the normalized candidate until the editor, native paste
        // permission sheet or another modal closes. Don't read twice.
        _candidate = link;
        _pending = true;
        return;
      }
      _candidate = null;
      final context =
          router.routerDelegate.navigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      controller.markHandled(link);
      if (link.alreadyOpen(changes.value.uri)) return;
      final result = showAppDialog<Uri>(
        context: context,
        builder: (_) => _ClipboardPrompt(
          link: link,
          resolve: () => controller.resolve(link, request),
        ),
      );
      if (widget.routes.top case final DialogRoute<Uri> dialog) {
        _dialog = dialog;
      }
      final target = await result;
      if (target == null || !current() || !_foreground) return;
      request.cancel();
      router.go(refreshContentLink(target.toString()));
    } finally {
      request.cancel();
      if (identical(request, _request)) {
        _request = null;
        _dialog = null;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _window.removeListener(_focusChanged);
    FocusManager.instance.removeListener(_schedule);
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _ClipboardPrompt extends StatefulWidget {
  const _ClipboardPrompt({required this.link, required this.resolve});
  final ClipboardPlaybackLink link;
  final Future<Uri> Function() resolve;

  @override
  State<_ClipboardPrompt> createState() => _ClipboardPromptState();
}

class _ClipboardPromptState extends State<_ClipboardPrompt> {
  bool _busy = false;
  String? _error;

  Future<void> _open() async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      final target = await widget.resolve();
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, target);
      }
    } on AppFailure catch (failure) {
      if (!mounted || ModalRoute.isCurrentOf(context) != true) return;
      if (failure.kind == AppFailureKind.cancelled) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        _busy = false;
        _error = failure.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final link = widget.link;
    final id = link.id;
    final episode = link.target.pathSegments.contains('season')
        ? 'ss$id'
        : 'ep$id';
    final (title, label, icon, action) = switch (link.kind) {
      ClipboardLinkKind.video => ('视频链接', id, Icons.ondemand_video, '打开视频'),
      ClipboardLinkKind.live => ('直播链接', '直播间 $id', Icons.sensors, '进入直播间'),
      ClipboardLinkKind.pgc => ('影视链接', episode, Icons.movie_outlined, '打开影视'),
      ClipboardLinkKind.course => (
        '课程链接',
        episode,
        Icons.school_outlined,
        '打开课程',
      ),
      ClipboardLinkKind.short => (' B 站短链', 'b23.tv/$id', Icons.link, '解析并打开'),
    };
    final intent = link.intent;
    final details = [
      if (link.kind == ClipboardLinkKind.short) '确认后联网解析，仅打开站内播放页',
      if (link.kind == ClipboardLinkKind.live) 'live.bilibili.com',
      if (intent.page case final page?) '第 $page P',
      if (intent.position case final position?)
        '从 ${durationLabel(position)} 开始',
    ].join(' · ');
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text('剪贴板里有$title'),
      content: SizedBox(
        width: 336,
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.titleMedium),
                  if (_busy)
                    const Text('正在解析站内播放地址…')
                  else if (_error case final message?)
                    Text(
                      message,
                      style: TextStyle(color: theme.colorScheme.error),
                    )
                  else if (details.isNotEmpty)
                    Text(details),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            _busy
                ? '取消'
                : _error != null
                ? '关闭'
                : '忽略',
          ),
        ),
        FilledButton(
          onPressed: _busy ? null : _open,
          child: Text(
            _busy
                ? '解析中…'
                : _error != null
                ? '重试'
                : action,
          ),
        ),
      ],
    );
  }
}
