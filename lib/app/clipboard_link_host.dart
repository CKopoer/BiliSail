import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/network/api_requests.dart';
import '../core/platform/android_playback_links.dart';
import '../core/presentation/app_input_host.dart';
import '../core/presentation/input_scope.dart';
import '../core/presentation/window_input_focus.dart';
import '../domain/app_failure.dart';
import '../domain/clipboard_playback_link.dart';
import '../domain/request_cancellation.dart';
import '../shared/application/clipboard_link_controller.dart';
import '../shared/ui/app_dialog.dart';
import '../shared/ui/app_notice.dart';
import '../shared/ui/video_card.dart' show durationLabel;
import '../shared/ui/workspace_link.dart';

/// The main view arbitrates explicit Android opens and passive clipboard checks.
class ClipboardLinkHost extends ConsumerStatefulWidget {
  const ClipboardLinkHost({
    super.key,
    required this.enabled,
    this.androidLinks,
    required this.desktop,
    required this.router,
    required this.routes,
    required this.sessionEpoch,
    required this.child,
  });

  final bool enabled, desktop;
  final AndroidPlaybackLinks? androidLinks;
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
  List<ClipboardPlaybackLink>? _incoming;
  DialogRoute<Object?>? _dialog;

  bool get _foreground =>
      mounted &&
      (widget.enabled || widget.androidLinks != null) &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      (!_window.observed || _window.viewId == _view);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _window.addListener(_focusChanged);
    FocusManager.instance.addListener(_schedule);
    _pending = widget.enabled;
    if (widget.androidLinks case final links?) _listen(links);
    WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
  }

  void _listen(AndroidPlaybackLinks links) {
    links.onAvailable(() => unawaited(_takeLink(links)));
    unawaited(_takeLink(links));
  }

  Future<void> _takeLink(AndroidPlaybackLinks links) async {
    final epoch = widget.sessionEpoch;
    final input = await links.take();
    if (!mounted ||
        widget.androidLinks != links ||
        epoch != widget.sessionEpoch ||
        input == null) {
      return;
    }
    _cancel();
    _incoming = input.shared
        ? ClipboardPlaybackLink.parseShare(input.value)
        : [?ClipboardPlaybackLink.parseView(input.value)];
    _pending = true;
    _schedule();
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
    if (widget.sessionEpoch != oldWidget.sessionEpoch ||
        (!widget.enabled && oldWidget.enabled && _incoming == null) ||
        widget.androidLinks != oldWidget.androidLinks) {
      _cancel();
    }
    if (widget.androidLinks != oldWidget.androidLinks) {
      oldWidget.androidLinks?.onAvailable(null);
      if (widget.androidLinks case final links?) _listen(links);
    }
    if (widget.enabled && !oldWidget.enabled && _incoming == null) {
      _pending = true;
      _schedule();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _schedule();
    } else if (state == AppLifecycleState.hidden &&
        _incoming != null &&
        _pending) {
      // Android may deliver onNewIntent while paused. Flutter synthesizes
      // hidden on the way back to inactive/resumed, before we can navigate.
      return;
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
    _incoming = null;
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
    final wait = _incoming == null
        ? const Duration(milliseconds: 600)
        : Duration.zero;
    _delay = Timer(wait, () {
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

  Future<ClipboardPlaybackLink?> _choose(
    BuildContext context,
    List<ClipboardPlaybackLink> links,
  ) {
    final choice = showAppDialog<ClipboardPlaybackLink>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('选择要打开的链接'),
        children: [
          for (final item in links)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, item),
              child: Text(item.description),
            ),
        ],
      ),
    );
    if (widget.routes.top case final DialogRoute<ClipboardPlaybackLink> route) {
      _dialog = route;
    }
    return choice;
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
      final incoming = _incoming;
      final context =
          router.routerDelegate.navigatorKey.currentState?.overlay?.context;
      if (context == null || !context.mounted) return;
      if (incoming == null && !widget.enabled) return;
      if (incoming != null && incoming.isEmpty) {
        showAppNotice(context, '未找到支持的哔哩哔哩播放链接');
        return;
      }
      final link = switch (incoming) {
        [final item] => item,
        final links? => await _choose(context, links),
        null => _candidate ?? await controller.read(request),
      };
      if (!current() || link == null) return;
      if (!_foreground || _blocked()) {
        // Keep only the normalized candidate until the editor, native paste
        // permission sheet or another modal closes. Don't read twice.
        if (incoming == null) {
          _candidate = link;
        } else {
          _incoming = [link];
        }
        _pending = true;
        return;
      }
      _candidate = null;
      if (!context.mounted) return;
      controller.markHandled(link);
      if (incoming == null && link.alreadyOpen(changes.value.uri)) return;
      if (incoming != null && link.lookup == null) {
        request.cancel();
        router.go(refreshContentLink(link.target.toString()));
        return;
      }
      final result = showAppDialog<Uri>(
        context: context,
        builder: (_) => _PlaybackPrompt(
          link: link,
          incoming: incoming != null,
          copy: controller.copy,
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
        if (!_pending) _incoming = null;
        _request = null;
        _dialog = null;
      }
    }
  }

  @override
  void dispose() {
    widget.androidLinks?.onAvailable(null);
    WidgetsBinding.instance.removeObserver(this);
    _window.removeListener(_focusChanged);
    FocusManager.instance.removeListener(_schedule);
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

extension on ClipboardPlaybackLink {
  String get description {
    final label = switch (kind) {
      ClipboardLinkKind.video => '视频 $id',
      ClipboardLinkKind.live => '直播间 $id',
      ClipboardLinkKind.pgc =>
        '影视 ${target.pathSegments.contains('season') ? 'ss' : 'ep'}$id',
      ClipboardLinkKind.course =>
        '课程 ${target.pathSegments.contains('season') ? 'ss' : 'ep'}$id',
      ClipboardLinkKind.short => 'b23.tv/$id',
    };
    return [
      label,
      if (intent.page case final page?) '第 $page P',
      if (intent.position case final time?) durationLabel(time),
    ].join(' · ');
  }
}

class _PlaybackPrompt extends StatefulWidget {
  const _PlaybackPrompt({
    required this.link,
    required this.copy,
    required this.resolve,
    required this.incoming,
  });
  final ClipboardPlaybackLink link;
  final Future<void> Function(String) copy;
  final bool incoming;
  final Future<Uri> Function() resolve;

  @override
  State<_PlaybackPrompt> createState() => _PlaybackPromptState();
}

class _PlaybackPromptState extends State<_PlaybackPrompt> {
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.incoming) unawaited(_open());
  }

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

  Future<void> _copy(Uri uri) async {
    try {
      await widget.copy(uri.toString());
      if (mounted) showAppNotice(context, '链接已复制');
    } on PlatformException {
      if (mounted) showAppNotice(context, '无法复制链接');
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
      title: Text(widget.incoming ? '打开${title.trim()}' : '剪贴板里有$title'),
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
        if (link.lookup case final Uri uri
            when widget.incoming && _error != null)
          TextButton(onPressed: () => _copy(uri), child: const Text('复制链接')),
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
