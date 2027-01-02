import 'dart:async';
import 'dart:io' show Cookie;

import 'package:bili_api/bili_api.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_all/webview_all.dart';

import '../../domain/request_cancellation.dart';
import '../../shared/ui/app_dialog.dart';
import '../../shared/ui/app_notice.dart';
import '../network/api_requests.dart';
import '../presentation/app_input_host.dart';
import '../presentation/television_scope.dart';
import 'external_links.dart';
import 'passport_web_focus.dart';
import 'passport_webview_environment.dart';

final messagePageOpenerProvider =
    Provider<Future<bool> Function(BuildContext, Uri)>(
      (ref) =>
          (context, uri) async => false,
    );

typedef LotteryPageOpener = Future<void> Function(
  BuildContext context,
  Uri uri, {
  VoidCallback? onRepost,
});

final lotteryPageOpenerProvider = Provider<LotteryPageOpener>(
  (ref) => (context, uri, {onRepost}) async {},
);

bool _lotterySite(Uri uri) =>
    uri.scheme == 'https' &&
    uri.userInfo.isEmpty &&
    uri.port == 443 &&
    uri.host == 'www.bilibili.com' &&
    uri.path.startsWith('/h5/lottery/');

/// Only results can start a session. The official site may then navigate to
/// its own prize, rules or address pages.
bool isLotteryPage(Uri uri) {
  if (!_lotterySite(uri) ||
      !const {
        '/h5/lottery/result',
        '/h5/lottery/result/',
        '/h5/lottery/result/reserve',
      }.contains(uri.path)) {
    return false;
  }
  final Map<String, List<String>> params;
  try {
    params = uri.queryParametersAll;
  } on FormatException {
    return false;
  }
  var hasId = false;
  for (final key in const [
    'business_id',
    'dynamic_id',
    'lottery_id',
    'reserve_id',
    'business_type',
  ]) {
    final values = params[key];
    if (values == null) continue;
    if (values.length != 1 ||
        !RegExp(r'^[1-9][0-9]{0,127}$').hasMatch(values.single)) {
      return false;
    }
    if (key != 'business_type') hasId = true;
  }
  return hasId;
}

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
}) => _showPage(context, uri, requests, jar, lottery: false);

Future<void> showLotteryPage(
  BuildContext context,
  Uri uri, {
  required ApiRequests requests,
  required ApiCookieJar jar,
  VoidCallback? onRepost,
}) async {
  await _showPage(
    context,
    uri,
    requests,
    jar,
    lottery: true,
    onRepost: onRepost,
  );
}

Future<bool> _showPage(
  BuildContext context,
  Uri uri,
  ApiRequests requests,
  ApiCookieJar jar, {
  required bool lottery,
  VoidCallback? onRepost,
}) async {
  if (!(lottery ? isLotteryPage(uri) : isMessagePage(uri))) return false;
  final lifetime = RequestCancellation();
  final release = requests.trackLifetime(lifetime);
  try {
    final repost = await showAppDialog<bool>(
      context: context,
      builder: (_) => _BilibiliPage(
        uri,
        lifetime,
        jar,
        lottery: lottery,
        canRepost: onRepost != null,
      ),
    );
    if (repost == true && !lifetime.isCancelled && context.mounted) {
      onRepost?.call();
    }
    return !lifetime.isCancelled;
  } finally {
    release();
    lifetime.cancel();
  }
}

/// The jar already holds HTTP cookie values. webview_all 1.5.0 normally
/// URI-encodes them when building Android's Set-Cookie header (%2C -> %252C).
/// Keep the same value for both header-based and field-based stores.
final class _PageCookie extends WebViewCookie {
  _PageCookie(Cookie cookie)
    : super(
        name: cookie.name,
        value: cookie.value,
        domain: '.bilibili.com',
        isSecure: true,
        isHttpOnly: cookie.httpOnly,
        expires: cookie.expires,
      );

  @override
  String toSetCookieHeader({
    bool includeDomain = true,
    bool encodeName = true,
  }) {
    validate(allowEmptyDomain: !includeDomain);
    return (Cookie(encodeName ? Uri.encodeComponent(name) : name, value)
          ..domain = includeDomain ? domain : null
          ..path = path
          ..secure = isSecure == true
          ..httpOnly = isHttpOnly == true
          ..expires = expires)
        .toString();
  }
}

class _BilibiliPage extends StatefulWidget {
  const _BilibiliPage(
    this.uri,
    this.lifetime,
    this.jar, {
    required this.lottery,
    required this.canRepost,
  });
  final bool lottery, canRepost;
  final Uri uri;
  final RequestCancellation lifetime;
  final ApiCookieJar jar;

  @override
  State<_BilibiliPage> createState() => _BilibiliPageState();
}

class _BilibiliPageState extends State<_BilibiliPage> {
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
        await store.setCookie(_PageCookie(cookie));
      }
      final controller = environment.session.controller;
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final url = Uri.tryParse(request.url);
            return _active &&
                    url != null &&
                    (widget.lottery ? _lotterySite(url) : isMessagePage(url))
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
    final title = widget.lottery ? '抽奖详情' : '消息详情';
    final theme = Theme.of(context);
    return PopScope<bool>(
      onPopInvokedWithResult: (popped, _) {
        if (popped) _closing = true;
      },
      child: Dialog(
        insetPadding: const EdgeInsets.all(12),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: widget.lottery ? 520 : 1100,
            maxHeight: 880,
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 16),
                  if (widget.lottery) ...[
                    Icon(
                      Icons.redeem_outlined,
                      size: 20,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  if (_loading)
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  IconButton(
                    autofocus: TelevisionScope.active(context),
                    tooltip: '关闭$title',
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
                    ? widget.lottery
                          ? _LotteryFailure(widget.uri)
                          : const Center(child: Text('无法加载消息网页，请关闭后重试'))
                    : _view == null
                    ? const Center(child: CircularProgressIndicator())
                    : NativeInputRegion(child: _view!),
              ),
              if (widget.canRepost && !_failed && !_loading)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.tonalIcon(
                    onPressed: () => Navigator.pop(context, true),
                    icon: const Icon(Icons.share_outlined),
                    label: const Text('转发原动态'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LotteryFailure extends ConsumerWidget {
  const _LotteryFailure(this.uri);
  final Uri uri;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          const Text('无法加载抽奖详情'),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('在浏览器打开'),
            onPressed: () async {
              var opened = false;
              try {
                opened = await ref.read(externalLinkOpenerProvider)(uri);
              } on PlatformException {
                opened = false;
              }
              if (!opened && context.mounted) {
                showAppNotice(context, '无法打开链接，请稍后重试');
              }
            },
          ),
        ],
      ),
    ),
  );
}
