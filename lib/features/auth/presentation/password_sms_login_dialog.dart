import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';

import '../../../core/platform/passport_captcha.dart';
import '../../../core/presentation/television_scope.dart';
import '../../../domain/app_failure.dart';
import '../../../shared/ui/television_text_field.dart';
import '../application/auth_controller.dart';
import '../domain/auth_repository.dart';
import '../domain/password_sms_auth_repository.dart';
import 'app_client_label.dart';

typedef LoginCaptchaPresenter = Future<LoginCaptchaProof?> Function(
  BuildContext context,
  String gt,
  String challenge,
);
final loginCaptchaPresenterProvider = Provider<LoginCaptchaPresenter>(
  (ref) => (context, gt, challenge) async {
    try {
      final proof = await showPassportCaptcha(context, gt, challenge);
      return proof == null
          ? null
          : LoginCaptchaProof(proof.challenge, proof.validate, proof.seccode);
    } on PassportCaptchaException catch (error) {
      throw LoginCaptchaException(
        configurationUnavailable: error.configurationUnavailable,
      );
    }
  },
);

class PasswordSmsLoginDialog extends ConsumerStatefulWidget {
  const PasswordSmsLoginDialog({super.key, required this.attempt});
  final PasswordSmsLoginAttempt attempt;
  @override
  ConsumerState<PasswordSmsLoginDialog> createState() =>
      _PasswordSmsLoginDialogState();
}

class _PasswordSmsLoginDialogState extends ConsumerState<PasswordSmsLoginDialog>
    with WidgetsBindingObserver {
  final _username = TextEditingController(),
      _password = TextEditingController(),
      _country = TextEditingController(text: '86'),
      _phone = TextEditingController(),
      _code = TextEditingController();
  late final AuthController _auth;
  final _send = FocusNode(),
      _submitButton = FocusNode(),
      _codeField = FocusNode();
  final _close = FocusNode();
  bool _sms = false, _busy = false, _sent = false, _finished = false;
  String? _maskedPhone, _error;
  Timer? _cooldownTimer;
  int _cooldown = 0, _generation = 0;
  @override
  void initState() {
    super.initState();
    _auth = ref.read(authControllerProvider.notifier);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_busy &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _generation++;
      _auth.cancelSignIn();
      setState(() {
        _busy = false;
        _finished = true;
        _error = '登录已取消，请关闭后重新登录';
      });
    }
  }

  @override
  void dispose() {
    _generation++;
    if (!_finished) _auth.cancelSignIn();
    _cooldownTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    for (final node in [_send, _submitButton, _codeField, _close]) {
      node.dispose();
    }
    for (final field in [_username, _password, _country, _phone, _code]) {
      field.clear();
      field.dispose();
    }
    super.dispose();
  }

  void _restoreAfterRequest(int generation, FocusNode target) {
    if (!TelevisionScope.active(context)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _finished ||
          generation != _generation ||
          _busy ||
          ModalRoute.isCurrentOf(context) != true) {
        return;
      }
      final node = target == _codeField
          ? target.traversalDescendants.firstOrNull
          : target;
      if (node != null && node.context != null && node.canRequestFocus) {
        node.requestFocus();
        unawaited(Scrollable.ensureVisible(node.context!, alignment: .5));
      }
    });
  }

  Future<void> _run(
    Future<PasswordSmsLoginStep> Function(LoginCaptchaProof?) operation, {
    bool sending = false,
  }) async {
    if (_busy || _finished || (sending && _cooldown > 0)) return;
    final generation = ++_generation;
    var restore = sending ? _send : _submitButton;
    if (TelevisionScope.active(context)) _close.requestFocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      LoginCaptchaProof? proof;
      PasswordSmsLoginStep? refreshed;
      for (var challenges = 0; challenges < 3; challenges++) {
        final step = refreshed ?? await operation(proof);
        refreshed = null;
        if (!mounted || generation != _generation || _finished) return;
        switch (step.stage) {
          case PasswordSmsLoginStage.captcha:
            final gt = step.gt, challenge = step.challenge;
            if (gt == null || challenge == null) {
              throw const AppFailure(AppFailureKind.protocol, '验证信息不完整');
            }
            try {
              proof = await ref.read(loginCaptchaPresenterProvider)(
                context,
                gt,
                challenge,
              );
            } on LoginCaptchaException catch (error) {
              if (!mounted || generation != _generation || _finished) return;
              if (error.configurationUnavailable && step.canRefreshCaptcha) {
                refreshed = await _auth.refreshLoginCaptcha(widget.attempt);
                proof = null;
                continue;
              }
              throw AppFailure(
                AppFailureKind.protocol,
                error.configurationUnavailable
                    ? '验证码配置已失效，请重新发起登录或使用扫码登录'
                    : '人机验证加载失败，请检查网络后重试',
              );
            }
            if (proof == null || !mounted || generation != _generation) return;
            continue;
          case PasswordSmsLoginStage.smsSent:
            restore = _codeField;
            _code.clear();
            setState(() {
              _sent = true;
              _cooldown = 60;
            });
            _cooldownTimer?.cancel();
            _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (
              timer,
            ) {
              if (!mounted || _cooldown <= 1) {
                timer.cancel();
                if (mounted) setState(() => _cooldown = 0);
              } else {
                setState(() => _cooldown--);
              }
            });
            return;
          case PasswordSmsLoginStage.verifyPhone:
            restore = _send;
            _password.clear();
            _code.clear();
            setState(() {
              _maskedPhone = step.maskedPhone;
              _sent = false;
            });
            return;
          case PasswordSmsLoginStage.completed:
            _password.clear();
            _code.clear();
            _finished = true;
            TextInput.finishAutofillContext(
              shouldSave: !TelevisionScope.active(context),
            );
            Navigator.pop(context);
            return;
          case PasswordSmsLoginStage.ready:
            return;
        }
      }
      if (mounted && generation == _generation && !_finished) {
        setState(() => _error = '验证未完成，请稍后重试或使用扫码登录');
      }
    } on AppFailure catch (error) {
      if (mounted &&
          generation == _generation &&
          error.kind != AppFailureKind.cancelled) {
        setState(() => _error = error.message);
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
        _restoreAfterRequest(generation, restore);
      }
    }
  }

  void _submit() {
    final attempt = widget.attempt;
    if (_maskedPhone != null) {
      unawaited(
        _run((_) => _auth.verifyLoginPhone(attempt, _code.text.trim())),
      );
    } else if (_sms) {
      unawaited(
        _run(
          (proof) =>
              _auth.loginWithSms(attempt, _code.text.trim(), proof: proof),
        ),
      );
    } else {
      unawaited(
        _run(
          (proof) => _auth.loginWithPassword(
            attempt,
            _username.text.trim(),
            _password.text,
            proof: proof,
          ),
        ),
      );
    }
  }

  Widget _tvField(
    TextEditingController field,
    String label, {
    bool autofocus = false,
    TextInputType? keyboardType,
    bool secret = false,
    bool locked = false,
  }) {
    final generation = _generation;
    final disabled = _busy || _finished || locked;
    return ExcludeFocus(
      excluding: disabled,
      child: IgnorePointer(
        ignoring: disabled,
        child: Opacity(
          opacity: disabled ? .6 : 1,
          child: TelevisionTextField(
            key: ObjectKey(field),
            autofocus: autofocus,
            controller: field,
            label: label,
            keyboardType: keyboardType,
            obscureText: secret,
            stillCurrent: () =>
                mounted &&
                !_finished &&
                !_busy &&
                _generation == generation &&
                ref.read(authControllerProvider).status ==
                    AuthStatus.waitingPasswordSms,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tv = TelevisionScope.active(context);
    final disabled = _busy || _finished;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _finished = true;
          _generation++;
          _auth.cancelSignIn();
        }
      },
      child: Dialog(
        insetPadding: tv
            ? TelevisionScope.safeInsets(context)
            : const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: tv ? 560 : 440, maxHeight: 640),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(_maskedPhone == null ? '登录哔哩哔哩' : '验证绑定手机号'),
                  ),
                  IconButton(
                    focusNode: _close,
                    tooltip: '关闭密码短信登录',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: AutofillGroup(
                    onDisposeAction: tv
                        ? AutofillContextAction.cancel
                        : AutofillContextAction.commit,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'App 登录身份 · ${widget.attempt.clientKind.label}',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        if (_maskedPhone == null) ...[
                          SegmentedButton<bool>(
                            segments: const [
                              ButtonSegment(value: false, label: Text('密码登录')),
                              ButtonSegment(value: true, label: Text('短信登录')),
                            ],
                            selected: {_sms},
                            onSelectionChanged: disabled
                                ? null
                                : (value) {
                                    setState(() {
                                      _sms = value.single;
                                      _error = null;
                                      _password.clear();
                                      _code.clear();
                                    });
                                  },
                          ),
                          const SizedBox(height: 20),
                          if (!_sms) ...[
                            if (tv)
                              _tvField(_username, '手机号 / 邮箱', autofocus: true)
                            else
                              TextField(
                                controller: _username,
                                enabled: !disabled,
                                autofillHints: const [AutofillHints.username],
                                decoration: const InputDecoration(
                                  labelText: '手机号 / 邮箱',
                                ),
                              ),
                            const SizedBox(height: 12),
                            if (tv)
                              _tvField(_password, '密码', secret: true)
                            else
                              TextField(
                                controller: _password,
                                enabled: !disabled,
                                obscureText: true,
                                autocorrect: false,
                                enableSuggestions: false,
                                autofillHints: const [AutofillHints.password],
                                decoration: const InputDecoration(
                                  labelText: '密码',
                                ),
                                onSubmitted: disabled ? null : (_) => _submit(),
                              ),
                          ] else ...[
                            if (tv)
                              _tvField(
                                _country,
                                '国家 / 地区代码',
                                keyboardType: TextInputType.number,
                                locked: _sent,
                              )
                            else
                              TextField(
                                controller: _country,
                                enabled: !disabled && !_sent,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                ],
                                decoration: const InputDecoration(
                                  labelText: '国家 / 地区代码',
                                  prefixText: '+',
                                ),
                              ),
                            const SizedBox(height: 12),
                            if (tv)
                              _tvField(
                                _phone,
                                '手机号',
                                keyboardType: TextInputType.phone,
                                locked: _sent,
                              )
                            else
                              TextField(
                                controller: _phone,
                                enabled: !disabled && !_sent,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: '手机号',
                                ),
                              ),
                          ],
                        ] else
                          Text(_maskedPhone!, textAlign: TextAlign.center),
                        if (_sms || _maskedPhone != null) ...[
                          const SizedBox(height: 12),
                          if (tv)
                            Focus(
                              focusNode: _codeField,
                              canRequestFocus: false,
                              child: _tvField(
                                _code,
                                '短信验证码',
                                secret: true,
                                keyboardType: TextInputType.number,
                              ),
                            )
                          else
                            TextField(
                              controller: _code,
                              enabled: !disabled,
                              keyboardType: TextInputType.number,
                              autofillHints: const [AutofillHints.oneTimeCode],
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                labelText: '短信验证码',
                              ),
                            ),
                          TextButton(
                            focusNode: _send,
                            onPressed: disabled || _cooldown > 0
                                ? null
                                : () {
                                    unawaited(
                                      _run(
                                        (proof) => _maskedPhone != null
                                            ? _auth.sendVerificationSms(
                                                widget.attempt,
                                                proof: proof,
                                              )
                                            : _auth.sendLoginSms(
                                                widget.attempt,
                                                _country.text.trim(),
                                                _phone.text.trim(),
                                                proof: proof,
                                              ),
                                        sending: true,
                                      ),
                                    );
                                  },
                            child: Text(
                              _cooldown > 0 ? '${_cooldown}s 后重发' : '获取短信验证码',
                            ),
                          ),
                        ],
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ),
                        const SizedBox(height: 20),
                        FilledButton(
                          focusNode: _submitButton,
                          onPressed:
                              disabled ||
                                  ((_sms || _maskedPhone != null) && !_sent)
                              ? null
                              : _submit,
                          child: Text(_busy ? '正在处理…' : '登录'),
                        ),
                        if (_busy) const LinearProgressIndicator(),
                        if (tv)
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('切换登录方式'),
                          ),
                      ],
                    ),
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
