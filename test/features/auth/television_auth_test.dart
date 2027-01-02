import 'dart:async';

import 'package:bilisail/app/android_interface_host.dart';
import 'package:bilisail/core/input/shortcut_dispatcher.dart';
import 'package:bilisail/core/platform/android_device.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/features/auth/application/account_overview_controller.dart';
import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/auth/domain/password_sms_auth_repository.dart';
import 'package:bilisail/features/auth/presentation/account_dialog.dart';
import 'package:bilisail/features/auth/presentation/account_menu.dart';
import 'package:bilisail/features/auth/presentation/account_screen.dart';
import 'package:bilisail/features/auth/presentation/password_sms_login_dialog.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/app_dialog.dart';
import 'package:bilisail/shared/ui/television_text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

const _select = LogicalKeyboardKey.select;
const _enter = LogicalKeyboardKey.enter;
const _up = LogicalKeyboardKey.arrowUp;
const _down = LogicalKeyboardKey.arrowDown;
const _right = LogicalKeyboardKey.arrowRight;

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(
    key,
    physicalKey: key == _select ? PhysicalKeyboardKey.select : null,
  );
  await tester.pumpAndSettle();
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void _focused(WidgetTester tester, String text) {
  expect(
    Focus.of(tester.element(find.text(text))).hasFocus,
    isTrue,
    reason: 'Expected focus on $text',
  );
}

void main() {
  late _Auth auth;
  setUp(() {
    auth = _Auth();
    addTearDown(auth.events.close);
  });

  Future<void> mount(
    WidgetTester tester, {
    LoginCaptchaPresenter? captcha,
    Widget? home,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 540);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final navigator = GlobalKey<NavigatorState>();
    final device = ValueNotifier<AndroidCapabilities?>(null);
    final observer = InputRouteObserver();
    final input = ShortcutDispatcher<String>(
      scopeFor: (_) => CommandScope.playback,
      editorException: (_, _) => false,
      repeats: (_) => true,
    );
    addTearDown(input.dispose);
    addTearDown(device.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(auth),
          bilibiliLoginOpenerProvider.overrideWithValue((_) async => true),
          accountOverviewProvider.overrideWith((_) async => null),
          if (captcha != null)
            loginCaptchaPresenterProvider.overrideWithValue(captcha),
        ],
        child: MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [observer],
          builder: (context, child) => AndroidInterfaceHost(
            device: device,
            navigatorKey: navigator,
            settings: AppSettings.defaults(
              androidInterfaceMode: AndroidInterfaceMode.television,
            ),
            isRoot: () => true,
            save: (_) async {},
            child: AppInputHost<String>(
              dispatcher: input,
              routes: observer,
              child: child!,
            ),
          ),
          home: Scaffold(
            body:
                home ??
                Builder(
                  builder: (context) => TextButton(
                    autofocus: true,
                    onPressed: () => showAppDialog<void>(
                      context: context,
                      builder: (_) => const AccountDialog(),
                    ),
                    child: const Text('账号'),
                  ),
                ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (home == null) {
      await _press(tester, _enter);
      _focused(tester, '获取登录二维码');
    }
  }

  testWidgets(
    'QR scales to the available height, refreshes and returns to source',
    (tester) async {
      await mount(tester);
      expect(auth.qrStarts, 0);
      expect(find.text('跳转哔哩哔哩登录'), findsNothing);
      await _press(tester, _select);
      expect(find.text('跳转哔哩哔哩登录'), findsNothing);
      final qr = find.byType(QrImageView);
      expect(tester.getSize(qr).width, greaterThan(320));
      final initial = tester.getSize(qr).width;
      tester.view.physicalSize = const Size(960, 360);
      await tester.pumpAndSettle();
      expect(tester.getSize(qr).width, lessThan(initial));
      _focused(tester, '切换登录方式');
      await _press(tester, _down);
      await _press(tester, _enter);
      expect(auth.qrStarts, 2);
      auth.emit(
        const AuthState(status: AuthStatus.expired, message: '二维码已过期，请刷新'),
      );
      await tester.pumpAndSettle();
      _focused(tester, '刷新二维码');
      await _press(tester, _select);
      expect(auth.qrStarts, 3);
      auth.emit(
        AuthState(status: AuthStatus.waitingConfirm, qrUri: auth.current.qrUri),
      );
      await tester.pumpAndSettle();
      expect(find.text('已扫描，请在手机上确认'), findsOneWidget);
      auth.emit(_signedIn);
      await tester.pumpAndSettle();
      expect(find.byType(AccountDialog), findsNothing);
      _focused(tester, '账号');
    },
  );

  testWidgets('remote selects tablet and keeps it when refreshing the QR', (
    tester,
  ) async {
    await mount(tester);
    await _press(tester, _up);
    await _press(tester, _right);
    await _press(tester, _select);
    await _press(tester, _down);
    _focused(tester, '获取登录二维码');
    await _press(tester, _select);
    expect(auth.qrKind, AppClientKind.androidHd);
    expect(find.text('Android 平板'), findsOneWidget);
    await _press(tester, _down);
    await _press(tester, _select);
    expect(auth.qrKind, AppClientKind.androidHd);
    expect(auth.qrStarts, 2);
  });

  testWidgets('back cancels an active QR exactly once', (tester) async {
    await mount(tester);
    await _press(tester, _select);
    await _back(tester);
    expect(auth.cancels, 1);
    _focused(tester, '账号');
  });

  testWidgets('TV offers QR and password or SMS with no website login action', (
    tester,
  ) async {
    await mount(tester);
    expect(find.text('官网登录'), findsNothing);
    await _press(tester, _down);
    _focused(tester, '密码 / 短信登录');
    await _press(tester, _up);
    _focused(tester, '获取登录二维码');
    await _press(tester, _enter);
    expect(auth.qrStarts, 1);
    await _press(tester, _select);
    _focused(tester, '获取登录二维码');
    expect(find.text('官网登录'), findsNothing);
    await _back(tester);
  });

  Future<void> password(WidgetTester tester) async {
    await _press(tester, _down);
    _focused(tester, '密码 / 短信登录');
    await _press(tester, _select);
    _focused(tester, '手机号 / 邮箱');
  }

  testWidgets(
    'password and verification stay separate explicit remote actions',
    (tester) async {
      await mount(tester);
      await password(tester);
      await _press(tester, _down);
      _focused(tester, '密码');
      expect(
        tester
            .widgetList<TelevisionTextField>(find.byType(TelevisionTextField))
            .last
            .obscureText,
        isTrue,
      );
      await _press(tester, _enter);
      expect(find.text('保存'), findsOneWidget);
      await _back(tester);
      _focused(tester, '密码');
      expect(auth.passwordCalls, 0);
      await _press(tester, _down);
      await _press(tester, _select);
      expect(find.text('验证绑定手机号'), findsOneWidget);
      expect(auth.passwordCalls, 1);
      expect(auth.sends, 0);
      _focused(tester, '获取短信验证码');
      await _press(tester, _enter);
      _focused(tester, '短信验证码');
      expect(auth.sends, 1);
      expect(find.text('60s 后重发'), findsOneWidget);
      expect(
        tester
            .widget<TelevisionTextField>(find.byType(TelevisionTextField))
            .obscureText,
        isTrue,
      );
      await _press(tester, _down);
      _focused(tester, '登录');
      await _press(tester, _enter);
      expect(auth.verifies, 1);
      _focused(tester, '账号');
    },
  );

  testWidgets('SMS entry, country, cooldown and explicit retry are reachable', (
    tester,
  ) async {
    await mount(tester);
    await password(tester);
    await _press(tester, _up);
    if (!Focus.of(tester.element(find.text('短信登录'))).hasFocus) {
      await _press(tester, _right);
    }
    _focused(tester, '短信登录');
    await _press(tester, _select);
    await _press(tester, _down);
    _focused(tester, '86');
    await _press(tester, _down);
    _focused(tester, '手机号');
    await _press(tester, _down);
    _focused(tester, '短信验证码');
    await _press(tester, _down);
    expect(auth.sends, 0);
    await _press(tester, _select);
    _focused(tester, '短信验证码');
    expect(auth.sends, 1);
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    await _press(tester, _down);
    _focused(tester, '获取短信验证码');
    await _press(tester, _enter);
    expect(auth.sends, 2);
    await _back(tester);
    await _back(tester);
    _focused(tester, '账号');
  });

  testWidgets(
    'a failed challenge leaves retry and other login methods accessible',
    (tester) async {
      auth.challenge = true;
      await mount(
        tester,
        captcha: (_, _, _) async => throw const LoginCaptchaException(),
      );
      await password(tester);
      await _press(tester, _down);
      await _press(tester, _down);
      await _press(tester, _select);
      expect(find.textContaining('人机验证加载失败'), findsOneWidget);
      expect(auth.passwordCalls, 1);
      _focused(tester, '登录');
      await _press(tester, _down);
      _focused(tester, '切换登录方式');
      await _press(tester, _enter);
      _focused(tester, '密码 / 短信登录');
      await _press(tester, _up);
      await _press(tester, _select);
      expect(auth.qrStarts, 1);
      await _back(tester);
    },
  );

  testWidgets('account dialog focuses cancel before signing out', (
    tester,
  ) async {
    auth.current = _signedIn;
    await mount(tester, home: const AccountDialog());
    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    _focused(tester, '取消');
    await _press(tester, _select);
    expect(auth.current.isSignedIn, isTrue);
    expect(find.text('确认退出'), findsNothing);

    await tester.tap(find.text('退出登录'));
    await tester.pumpAndSettle();
    await _press(tester, _right);
    _focused(tester, '确认退出');
    await _press(tester, _select);
    expect(auth.current.isSignedIn, isFalse);
    expect(find.text('获取登录二维码'), findsOneWidget);
  });

  testWidgets(
    'account drawer opens the signed in profile and restores its trigger',
    (tester) async {
      auth.current = _signedIn;
      final links = <String>[];
      await mount(
        tester,
        home: Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () => showAppDialog<void>(
              context: context,
              builder: (_) => AccountMenu(onNavigate: links.add),
            ),
            child: const Text('我的账号入口'),
          ),
        ),
      );
      await _press(tester, _select);
      _focused(tester, '个人中心');
      await _press(tester, _enter);
      expect(links, ['/user/1']);
      _focused(tester, '我的账号入口');
    },
  );

  testWidgets(
    'My tabs wait for activation and clear private content on a session change',
    (tester) async {
      auth.current = _signedIn;
      final tabs = <AccountContentTab>[];
      await mount(
        tester,
        home: AccountScreen(
          onLogin: () {},
          onTabChanged: tabs.add,
          contentBuilder: (context, tab) => Align(
            alignment: Alignment.topLeft,
            child: TextButton(
              autofocus: tab == AccountContentTab.history,
              onPressed: () {},
              child: Text('内容 ${tab.label}'),
            ),
          ),
        ),
      );
      final before = tester.element(find.text('内容 历史记录'));
      await _press(tester, _up);
      _focused(tester, '历史记录');
      await _press(tester, _right);
      expect(tabs, isEmpty);
      for (final tab in AccountContentTab.values.skip(1)) {
        if (tab != AccountContentTab.watchLater) await _press(tester, _right);
        _focused(tester, tab.label);
        await _press(tester, _select);
        expect(tabs.last, tab);
        expect(find.text('内容 ${tab.label}'), findsOneWidget);
      }
      final local = tester.element(find.text('内容 下载'));
      auth.emit(const AuthState());
      await tester.pumpAndSettle();
      expect(before.mounted, isFalse);
      expect(tester.element(find.text('内容 下载')), same(local));
      _focused(tester, '下载');
      expect(find.text('登录账号'), findsOneWidget);
    },
  );

  testWidgets(
    'back while a verification response is outstanding invalidates it',
    (tester) async {
      auth.challenge = true;
      final result = Completer<LoginCaptchaProof?>();
      await mount(tester, captcha: (_, _, _) => result.future);
      await password(tester);
      await _press(tester, _down);
      await _press(tester, _down);
      await tester.sendKeyEvent(_enter);
      await tester.pump();
      expect(auth.passwordCalls, 1);
      await _back(tester);
      result.complete(null);
      await tester.pumpAndSettle();
      expect(auth.passwordCalls, 1);
      expect(auth.current.status, AuthStatus.guest);
      expect(find.byType(AccountDialog), findsOneWidget);
      await _back(tester);
    },
  );
}

const _signedIn = AuthState(status: AuthStatus.signedIn, mid: '1');

final class _Auth implements PasswordSmsAuthRepository {
  final events = StreamController<AuthState>.broadcast(sync: true);
  int qrStarts = 0, cancels = 0, passwordCalls = 0, sends = 0, verifies = 0;
  AppClientKind? qrKind;
  bool challenge = false;

  @override
  AuthState current = const AuthState();
  @override
  Stream<AuthState> get changes => events.stream;

  void emit(AuthState value) {
    current = value;
    if (!events.isClosed) events.add(value);
  }

  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn({
    AppClientKind clientKind = AppClientKind.androidPhone,
  }) async {
    qrKind = clientKind;
    qrStarts++;
    emit(
      AuthState(
        status: AuthStatus.waitingScan,
        qrUri: Uri.https('example.invalid', '/'),
      ),
    );
  }

  @override
  void cancelSignIn() {
    cancels++;
    if (!current.isSignedIn) emit(const AuthState());
  }

  @override
  void setQrPollingPaused(bool paused) {}

  @override
  Future<void> signOut() async => emit(const AuthState());

  @override
  PasswordSmsLoginAttempt beginPasswordSmsLogin({
    AppClientKind clientKind = AppClientKind.androidPhone,
  }) {
    emit(const AuthState(status: AuthStatus.waitingPasswordSms));
    return PasswordSmsLoginAttempt(clientKind: clientKind);
  }

  @override
  Future<PasswordSmsLoginStep> loginWithPassword(
    PasswordSmsLoginAttempt attempt,
    String username,
    String password, {
    LoginCaptchaProof? proof,
  }) async {
    passwordCalls++;
    if (challenge) {
      return const PasswordSmsLoginStep(
        PasswordSmsLoginStage.captcha,
        gt: '',
        challenge: '',
      );
    }
    return const PasswordSmsLoginStep(
      PasswordSmsLoginStage.verifyPhone,
      maskedPhone: '****',
    );
  }

  @override
  Future<PasswordSmsLoginStep> sendLoginSms(
    PasswordSmsLoginAttempt attempt,
    String countryCode,
    String phone, {
    LoginCaptchaProof? proof,
  }) => sendVerificationSms(attempt);
  @override
  Future<PasswordSmsLoginStep> sendVerificationSms(
    PasswordSmsLoginAttempt attempt, {
    LoginCaptchaProof? proof,
  }) async {
    sends++;
    return const PasswordSmsLoginStep(PasswordSmsLoginStage.smsSent);
  }

  @override
  Future<PasswordSmsLoginStep> verifyLoginPhone(
    PasswordSmsLoginAttempt attempt,
    String code,
  ) async {
    verifies++;
    emit(_signedIn);
    return const PasswordSmsLoginStep(PasswordSmsLoginStage.completed);
  }

  @override
  Future<PasswordSmsLoginStep> loginWithSms(
    PasswordSmsLoginAttempt attempt,
    String code, {
    LoginCaptchaProof? proof,
  }) => verifyLoginPhone(attempt, code);
  @override
  Future<PasswordSmsLoginStep> refreshLoginCaptcha(
    PasswordSmsLoginAttempt attempt,
  ) => throw UnsupportedError('unexpected refresh');
}
