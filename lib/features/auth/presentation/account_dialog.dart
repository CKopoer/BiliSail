import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/presentation/television_scope.dart';
import '../../../domain/user.dart';
import '../../../shared/ui/app_dialog.dart';
import '../../../shared/ui/network_avatar.dart';
import '../application/auth_controller.dart';
import '../domain/auth_repository.dart';
import 'app_client_label.dart';
import 'password_sms_login_dialog.dart';
import 'sign_out_confirmation.dart';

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
  final _password = FocusNode(), _switch = FocusNode();
  AppClientKind _clientKind = AppClientKind.androidPhone;
  bool _openingPasswordSms = false;
  bool _openNextQr = false;
  bool _inBackground = false;
  bool _launchFailed = false;
  Uri? _externalQr;
  Timer? _launchTimeout;
  bool _closed = false;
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
    final repository = _repository;
    if (state == AppLifecycleState.resumed) {
      // A temporary loss of focus can precede the actual app switch.
      if (!_inBackground) return;
      _inBackground = false;
      if (_externalQr != null && repository is AppLoginRepository) {
        setState(_clearLaunch);
        repository.setQrPollingPaused(false);
      }
      return;
    }
    // Flutter sends hidden on the way out and again on the way back.
    if (_inBackground ||
        (state != AppLifecycleState.paused &&
            state != AppLifecycleState.hidden)) {
      return;
    }
    _inBackground = true;
    _openNextQr = false;
    if (_externalQr != null &&
        repository is AppLoginRepository &&
        repository.current.qrUri == _externalQr) {
      _launchTimeout?.cancel();
      repository.setQrPollingPaused(true);
      return;
    }
    _generation++;
    repository.cancelSignIn();
  }

  void _clearLaunch() {
    _launchTimeout?.cancel();
    _launchTimeout = null;
    _externalQr = null;
  }

  Future<void> _openBilibili(Uri qr) async {
    final open = ref.read(bilibiliLoginOpenerProvider);
    if (open == null ||
        _closed ||
        _externalQr != null ||
        _repository.current.qrUri != qr ||
        _repository.current.status != AuthStatus.waitingScan ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    // The app may enter the background before the platform call returns.
    setState(() {
      _externalQr = qr;
      _launchFailed = false;
    });
    // Split-screen launches may leave this app in the foreground.
    final timeout = _launchTimeout = Timer(const Duration(seconds: 4), () {
      setState(_clearLaunch);
    });
    final opened = await open(qr);
    if (!mounted || _closed || _launchTimeout != timeout || opened) return;
    // A delayed platform reply can time out while suspended. Resume the
    // original poll on return and let Passport decide the login result.
    if (_inBackground) return;
    setState(() {
      _clearLaunch();
      _launchFailed = true;
    });
  }

  Future<void> _openPasswordSmsLogin() async {
    if (_openingPasswordSms || _closed) return;
    final controller = ref.read(authControllerProvider.notifier);
    final attempt = controller.beginPasswordSmsLogin(_clientKind);
    if (attempt == null) return;
    setState(() => _openingPasswordSms = true);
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
    _clearLaunch();
    WidgetsBinding.instance.removeObserver(this);
    if (!_closed) _repository.cancelSignIn();
    _password.dispose();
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

  void _startQr({bool openInApp = false}) {
    if (_closed || _openingPasswordSms || _repository.current.isBusy) {
      return;
    }
    _openNextQr = openInApp;
    _launchFailed = false;
    ref.read(authControllerProvider.notifier).signIn(_clientKind);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final controller = ref.read(authControllerProvider.notifier);
    final tv = TelevisionScope.active(context);
    final tvQr = tv && auth.qrUri != null;
    final canOpenBilibili =
        !tv &&
        controller.canSelectAppClient &&
        ref.watch(bilibiliLoginOpenerProvider) != null;
    if (canOpenBilibili) {
      ref.listen(authControllerProvider, (previous, next) {
        if (previous?.qrUri != null && next.qrUri == null) _clearLaunch();
        if (_openNextQr && previous?.status == AuthStatus.creatingQr) {
          _openNextQr = false;
          if (next.qrUri case final qr?) unawaited(_openBilibili(qr));
        }
      });
    }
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
        if (previous == false && signedIn && !_openingPasswordSms) {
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
          _clearLaunch();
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
                    clientKind: _clientKind,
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
                          Text(auth.clientLabel, textAlign: TextAlign.center),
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
                            onPressed: () => confirmSignOut(context, ref),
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
                              _clientKind.label,
                              textAlign: TextAlign.center,
                            ),
                            Text(
                              auth.status == AuthStatus.waitingConfirm
                                  ? '已扫描，请在手机上确认'
                                  : '使用哔哩哔哩手机客户端扫一扫',
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 12),
                            if (canOpenBilibili &&
                                auth.status == AuthStatus.waitingScan) ...[
                              FilledButton(
                                onPressed: _externalQr == null
                                    ? () => unawaited(_openBilibili(uri))
                                    : null,
                                child: const Text('跳转哔哩哔哩登录'),
                              ),
                              if (_launchFailed)
                                const Padding(
                                  padding: EdgeInsets.only(top: 8),
                                  child: Text(
                                    '无法打开哔哩哔哩，请确认已安装官方 App，或使用其他设备扫码。',
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                            ],
                            TextButton(
                              onPressed: auth.isBusy
                                  ? null
                                  : controller.cancelSignIn,
                              child: const Text('切换登录方式'),
                            ),
                          ] else if (auth.status == AuthStatus.creatingQr) ...[
                            const Center(
                              child: Padding(
                                padding: EdgeInsets.all(32),
                                child: CircularProgressIndicator(),
                              ),
                            ),
                          ] else ...[
                            if (controller.canSelectAppClient) ...[
                              const Text(
                                'App 登录身份',
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              LayoutBuilder(
                                builder: (context, constraints) {
                                  final scaled = MediaQuery.textScalerOf(
                                    context,
                                  ).scale(14);
                                  return SegmentedButton<AppClientKind>(
                                    direction:
                                        constraints.maxWidth < 300 * scaled / 14
                                        ? Axis.vertical
                                        : Axis.horizontal,
                                    segments: [
                                      for (final kind in AppClientKind.values)
                                        ButtonSegment(
                                          value: kind,
                                          label: Text(kind.label),
                                        ),
                                    ],
                                    selected: {_clientKind},
                                    onSelectionChanged:
                                        auth.isBusy || _openingPasswordSms
                                        ? null
                                        : (selection) => setState(
                                            () =>
                                                _clientKind = selection.single,
                                          ),
                                  );
                                },
                              ),
                              const SizedBox(height: 12),
                            ],
                            Text(
                              '登录后可同时使用 Web 和 App 服务，也可以继续以游客身份观看。',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 20),
                            FilledButton(
                              autofocus: tv,
                              onPressed: auth.isBusy ? null : _startQr,
                              child: Text(
                                tv && auth.status == AuthStatus.expired
                                    ? '刷新二维码'
                                    : '获取登录二维码',
                              ),
                            ),
                            if (canOpenBilibili) ...[
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: auth.isBusy || _openingPasswordSms
                                    ? null
                                    : () => _startQr(openInApp: true),
                                child: const Text('跳转哔哩哔哩登录'),
                              ),
                            ],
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
    required this.clientKind,
    required this.confirmed,
    required this.switchFocus,
    required this.refresh,
    required this.switchMethod,
  });

  final Uri uri;
  final AppClientKind clientKind;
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
                    Text(clientKind.label, textAlign: TextAlign.center),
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
