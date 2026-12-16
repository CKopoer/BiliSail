import 'dart:async';

import 'package:bili_api/bili_api.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';

import '../../domain/request_cancellation.dart';
import '../../shared/ui/app_dialog.dart';
import '../network/api_requests.dart';
import '../presentation/app_input_host.dart';
import '../presentation/television_scope.dart';
import 'passport_web_focus.dart';
import 'passport_webview_environment.dart';

final messagePageOpenerProvider =
    Provider<Future<bool> Function(BuildContext, Uri)>(
      (ref) =>
          (context, uri) async => false,
    );

/// Applies both to the initial address and to every subsequent navigation.
/// Short links, custom schemes and unrelated subdomains get no WebView session.
bool isMessagePage(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    const {
      'bilibili.com',
      'www.bilibili.com',
      'm.bilibili.com',
      'member.bilibili.com',
      'creator.bilibili.com',
      'message.bilibili.com',
      'activity.bilibili.com',
      'account.bilibili.com',
      'space.bilibili.com',
      'live.bilibili.com',
      'link.bilibili.com',
      't.bilibili.com',
      'mall.bilibili.com',
      'customerservice.bilibili.com',
    }.contains(uri.host);

Future<bool> showMessagePage(
  BuildContext context,
  Uri uri, {
  required ApiRequests requests,
  required ApiCookieJar jar,
}) async {
  if (!isMessagePage(uri)) return false;
  final lifetime = RequestCancellation();
  final release = requests.trackLifetime(lifetime);
  try {
    await showAppDialog<void>(
      context: context,
      builder: (_) => _MessagePage(uri, lifetime, jar),
    );
    return !lifetime.isCancelled;
  } finally {
    release();
    lifetime.cancel();
  }
}

class _MessagePage extends StatefulWidget {
  const _MessagePage(this.uri, this.lifetime, this.jar);
  final Uri uri;
  final RequestCancellation lifetime;
  final ApiCookieJar jar;

  @override
  State<_MessagePage> createState() => _MessagePageState();
}

class _MessagePageState extends State<_MessagePage> {
  PrivateWebViewEnvironment? _environment;
  WebViewWidget? _view;
  Timer? _timeout;
  bool _loading = true, _failed = false, _closing = false;
  late final void Function() _detach;
  late final Future<void> _initialization;
  bool get _active => mounted && !_closing && !widget.lifetime.isCancelled;

  @override
  void initState() {
    super.initState();
    _detach = widget.lifetime.onCancel(() {
      scheduleMicrotask(() {
        if (!mounted || _closing) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          route.navigator?.removeRoute(route);
        }
      });
    });
    _initialization = _initialize();
  }

  Future<void> _initialize() async {
    _timeout = Timer(const Duration(seconds: 30), _fail);
    try {
      final environment = await PrivateWebViewEnvironment.create();
      _environment = environment;
      if (!_active || _failed) return;
      final store = environment.session.cookieManager;
      final cookies = widget.jar.messagePageCookies().toList();
      if (cookies.isNotEmpty && !(await store.getCapabilities()).setHttpOnly) {
        _fail();
        return;
      }
      for (final cookie in cookies) {
        if (!_active || _failed) return;
        await store.setCookie(
          WebViewCookie(
            name: cookie.name,
            value: cookie.value,
            domain: '.bilibili.com',
            isSecure: true,
            isHttpOnly: cookie.httpOnly,
            expires: cookie.expires,
          ),
        );
      }
      final controller = environment.session.controller;
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = Uri.tryParse(request.url);
            return _active && url != null && isMessagePage(url)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageFinished: (_) {
            _timeout?.cancel();
            if (_active && !_failed) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame != false) _fail();
          },
        ),
      );
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!_active || _failed) return;
      setState(() => _view = WebViewWidget(controller: controller));
      await controller.loadRequest(widget.uri);
    } catch (_) {
      _fail();
    }
  }

  void _fail() {
    _timeout?.cancel();
    if (!_active) return;
    setState(() {
      _loading = false;
      _failed = true;
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _detach();
    unawaited(_release());
    super.dispose();
  }

  Future<void> _release() async {
    try {
      await WidgetsBinding.instance.endOfFrame;
      await _initialization;
      await _environment?.dispose();
    } catch (_) {
      // Platform exceptions can contain URLs and profile locations.
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _environment?.session.controller;
    return PopScope<void>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _closing = true;
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100, maxHeight: 880),
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 16),
                  const Expanded(child: Text('消息详情')),
                  if (_loading)
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  IconButton(
                    autofocus: TelevisionScope.active(context),
                    tooltip: '关闭消息详情',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              if (TelevisionScope.active(context) &&
                  !_failed &&
                  controller != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: PassportWebFocus(
                    controller: controller,
                    messagePage: true,
                  ),
                ),
              Expanded(
                child: _failed
                    ? const Center(child: Text('无法加载消息网页，请关闭后重试'))
                    : _view == null
                    ? const Center(child: CircularProgressIndicator())
                    : NativeInputRegion(child: _view!),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
