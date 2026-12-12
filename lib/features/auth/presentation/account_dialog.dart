import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../domain/user.dart';
import '../../../shared/ui/network_avatar.dart';
import '../application/auth_controller.dart';
import '../domain/auth_repository.dart';
import 'web_login_presenter.dart';
import 'password_sms_login_dialog.dart';
import '../../../shared/ui/app_dialog.dart';

class AccountDialog extends ConsumerStatefulWidget {
  const AccountDialog({super.key, this.onOpenUser, this.onSettings});
  final VoidCallback? onSettings;
  final ValueChanged<UserId>? onOpenUser;
  @override
  ConsumerState<AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<AccountDialog>
    with WidgetsBindingObserver {
  late final AuthRepository _repository;
  final _web = FocusNode(), _password = FocusNode(), _switch = FocusNode();
  bool _openingWeb = false;
  bool _openingPasswordSms = false;
  bool _closed = false;
  bool _webFailed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _repository = ref.read(authRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_openingPasswordSms || _closed) return;
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        _repository.current.status != AuthStatus.waitingWeb) {
      // Reading an SMS in another app is allowed while the official page waits.
      // Authentication requests and QR polling still cancel on backgrounding.
      _generation++;
      _repository.cancelSignIn();
      if (_openingWeb) setState(() => _openingWeb = false);
    }
  }

  Future<void> _openPasswordSmsLogin() async {
    if (_openingPasswordSms || _openingWeb || _closed) return;
    final controller = ref.read(authControllerProvider.notifier);
    final attempt = controller.beginPasswordSmsLogin();
    if (attempt == null) return;
    setState(() {
      _openingPasswordSms = true;
      _webFailed = false;
    });
    try {
      await showAppDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PasswordSmsLoginDialog(attempt: attempt),
      );
    } finally {
      if (mounted && !_closed) {
        setState(() => _openingPasswordSms = false);
        _restoreFocus(_password);
        _returnAfterLogin();
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    if (!_closed) _repository.cancelSignIn();
    _password.dispose();
    _web.dispose();
    _switch.dispose();
    super.dispose();
  }

  void _restoreFocus(FocusNode target) {
    if (!TelevisionScope.active(context)) return;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _closed ||
          generation != _generation ||
          ModalRoute.isCurrentOf(context) != true ||
          target.context == null ||
          !target.canRequestFocus) {
        return;
      }
      target.requestFocus();
      unawaited(Scrollable.ensureVisible(target.context!, alignment: .5));
    });
  }

  void _returnAfterLogin() {
    if (!mounted ||
        _closed ||
        !_repository.current.isSignedIn ||
        !TelevisionScope.active(context)) {
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null && route.isCurrent && !route.isFirst) {
      Navigator.pop(context);
    }
  }

  void _startQr() {
    if (_closed ||
        _openingPasswordSms ||
        _openingWeb ||
        _repository.current.isBusy) {
      return;
    }
    if (_webFailed) setState(() => _webFailed = false);
    ref.read(authControllerProvider.notifier).signIn();
  }

  Future<void> _openWebLogin() async {
    if (_openingWeb || _openingPasswordSms || _closed) return;
    final controller = ref.read(authControllerProvider.notifier);
    final attempt = controller.beginWebLogin();
    if (attempt == null) return;
    final generation = ++_generation;
    final presenter = ref.read(webLoginPresenterProvider);
    setState(() {
      _openingWeb = true;
      _webFailed = false;
    });
    try {
      final cookies = await presenter(context);
      if (!mounted || generation != _generation) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle == AppLifecycleState.paused ||
          lifecycle == AppLifecycleState.hidden) {
        return;
      }
      if (cookies != null) await controller.completeWebLogin(attempt, cookies);
    } catch (_) {
      // WebView exceptions may contain credentials, paths or full URLs.
      if (mounted && generation == _generation) _webFailed = true;
    } finally {
      if (mounted && generation == _generation) {
        if (_repository.current.status == AuthStatus.waitingWeb) {
          controller.cancelSignIn();
        }
        setState(() => _openingWeb = false);
        _restoreFocus(_web);
        _returnAfterLogin();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final controller = ref.read(authControllerProvider.notifier);
    final tv = TelevisionScope.active(context);
    final tvQr = tv && auth.qrUri != null;
    if (tv) {
      ref.listen(authControllerProvider.select((auth) => auth.qrUri != null), (
        previous,
        visible,
      ) {
        if (visible && previous == false) _restoreFocus(_switch);
      });
      ref.listen(authControllerProvider.select((auth) => auth.isSignedIn), (
        previous,
        signedIn,
      ) {
        if (previous == false &&
            signedIn &&
            !_openingPasswordSms &&
            !_openingWeb) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => _returnAfterLogin(),
          );
        }
      });
    }
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _closed = true;
          _generation++;
          controller.cancelSignIn();
        }
      },
      child: Dialog(
        insetPadding: tv
            ? TelevisionScope.safeInsets(context)
            : const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: tvQr
                ? 940
                : tv
                ? 560
                : 440,
            maxHeight: tvQr ? double.infinity : 680,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        auth.isSignedIn ? '我的账号' : '登录哔哩哔哩',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (widget.onSettings case final open?)
                      IconButton(
                        tooltip: '设置',
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () {
                          Navigator.pop(context);
                          open();
                        },
                      ),
                    IconButton(
                      autofocus: tv && auth.isBusy,
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              if (tvQr)
                Flexible(
                  child: _TelevisionQr(
                    uri: auth.qrUri!,
                    confirmed: auth.status == AuthStatus.waitingConfirm,
                    switchFocus: _switch,
                    refresh: _startQr,
                    switchMethod: controller.cancelSignIn,
                  ),
                )
              else
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (auth.isSignedIn) ...[
                          Center(
                            child: NetworkAvatar(
                              url: auth.avatarUrl,
                              name: auth.userName ?? '',
                              radius: 30,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            auth.userName ?? '已登录',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 20),
                          if (UserId.tryParse(auth.mid) case final UserId id)
                            if (widget.onOpenUser != null)
                              FilledButton(
                                autofocus: tv,
                                onPressed: () {
                                  Navigator.pop(context);
                                  widget.onOpenUser?.call(id);
                                },
                                child: const Text('个人主页'),
                              ),
                          TextButton(
                            onPressed: controller.signOut,
                            child: const Text('退出登录'),
                          ),
                        ] else ...[
                          if (auth.qrUri case final Uri uri) ...[
                            LayoutBuilder(
                              builder: (_, constraints) => Center(
                                child: ColoredBox(
                                  color: Colors.white,
                                  child: QrImageView(
                                    data: uri.toString(),
                                    size: min(220, constraints.maxWidth),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              auth.status == AuthStatus.waitingConfirm
                                  ? '已扫描，请在手机上确认'
                                  : '使用哔哩哔哩手机客户端扫一扫',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            TextButton(
                              onPressed: auth.isBusy
                                  ? null
                                  : controller.cancelSignIn,
                              child: const Text('切换登录方式'),
                            ),
                          ] else if (auth.status == AuthStatus.creatingQr ||
                              _openingWeb) ...[
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.all(32),
                                child: CircularProgressIndicator(),
                              ),
                            ),
                            if (_openingWeb)
                              const Text(
                                '正在等待官网登录完成',
                                textAlign: TextAlign.center,
                              ),
                          ] else ...[
                            const Icon(Icons.qr_code_2_rounded, size: 80),
                            const SizedBox(height: 16),
                            const Text(
                              '扫码一次即可登录，并使用账号的 Web 和 App 推荐。\n也可以继续以游客身份观看。',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 20),
                            FilledButton(
                              autofocus: tv && !_webFailed,
                              onPressed: auth.isBusy ? null : _startQr,
                              child: Text(
                                tv && auth.status == AuthStatus.expired
                                    ? '刷新二维码'
                                    : '获取登录二维码',
                              ),
                            ),
                            if (controller.passwordSmsSupported) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                focusNode: _password,
                                onPressed: auth.isBusy || _openingPasswordSms
                                    ? null
                                    : () => unawaited(_openPasswordSmsLogin()),
                                child: const Text('密码 / 短信登录'),
                              ),
                            ],
                            if (ref.watch(webLoginSupportedProvider) ||
                                (tv &&
                                    _repository is WebAuthRepository &&
                                    ref.watch(
                                      televisionWebLoginSupportedProvider,
                                    ))) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                focusNode: _web,
                                autofocus: tv && _webFailed,
                                onPressed: auth.isBusy
                                    ? null
                                    : () => unawaited(_openWebLogin()),
                                child: const Text('官网登录'),
                              ),
                              if (_webFailed)
                                const Text(
                                  '无法打开网页登录，请重试或使用扫码登录。',
                                  textAlign: TextAlign.center,
                                ),
                            ],
                          ],
                        ],
                        if (auth.message case final String message)
                          Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Text(message, textAlign: TextAlign.center),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TelevisionQr extends StatelessWidget {
  const _TelevisionQr({
    required this.uri,
    required this.confirmed,
    required this.switchFocus,
    required this.refresh,
    required this.switchMethod,
  });

  final Uri uri;
  final bool confirmed;
  final FocusNode switchFocus;
  final VoidCallback refresh, switchMethod;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = min(constraints.maxHeight, constraints.maxWidth * .56);
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(
              color: Colors.white,
              child: QrImageView(
                data: uri.toString(),
                size: size,
                padding: EdgeInsets.all(size * .08),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      confirmed ? '已扫描，请在手机上确认' : '使用哔哩哔哩手机客户端扫一扫',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      focusNode: switchFocus,
                      autofocus: true,
                      onPressed: switchMethod,
                      child: const Text('切换登录方式'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: refresh,
                      child: const Text('刷新二维码'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
