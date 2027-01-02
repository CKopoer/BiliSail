import '../../support/material_tooltip_finder.dart';

import 'package:bilisail/core/platform/bilibili_login.dart';
import 'package:bilisail/domain/user.dart';

import 'dart:async';

import 'package:bilisail/features/auth/application/auth_controller.dart';
import 'package:bilisail/features/auth/domain/auth_repository.dart';
import 'package:bilisail/features/auth/presentation/account_button.dart';
import 'package:bilisail/features/auth/presentation/account_menu.dart';
import 'package:bilisail/features/auth/application/account_overview_controller.dart';
import 'package:bilisail/features/auth/domain/account_overview.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void _background(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
}

void _resume(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets('signed in account opens own profile and closes dialog', (
    tester,
  ) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    repository._current = const AuthState(
      status: AuthStatus.signedIn,
      userName: '本人',
      mid: '123',
    );
    final opened = <UserId>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(repository),
          accountOverviewProvider.overrideWith(
            (ref) async => const AccountOverview(level: 6),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: AccountButton(onOpenUser: opened.add)),
        ),
      ),
    );
    await tester.tap(findMaterialTooltip('我的账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('个人中心'));
    await tester.pumpAndSettle();
    expect(opened, [const UserId('123')]);
    expect(find.byType(AccountDialog), findsNothing);
    expect(find.byType(AccountMenu), findsNothing);
  });
  testWidgets(
    'guest can open settings from the avatar without starting QR login',
    (tester) async {
      final repository = _FakeAuthRepository();
      addTearDown(repository.dispose);
      final routes = <String>[];
      await tester.pumpWidget(_app(repository, onNavigate: routes.add));
      await tester.tap(findMaterialTooltip('登录'));
      await tester.pumpAndSettle();
      await tester.tap(findMaterialTooltip('设置'));
      await tester.pumpAndSettle();
      expect(routes, ['/settings']);
      expect(find.text('获取登录二维码'), findsNothing);
    },
  );

  testWidgets('closing an active QR dialog cancels sign in', (tester) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    await tester.pumpWidget(_app(repository));
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    expect(find.text('跳转哔哩哔哩登录'), findsNothing);
    await tester.tap(find.text('获取登录二维码'));
    await tester.pumpAndSettle();
    expect(find.text('跳转哔哩哔哩登录'), findsNothing);
    expect(find.text('使用哔哩哔哩手机客户端扫一扫'), findsOneWidget);

    await tester.tap(findMaterialTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountDialog), findsNothing);
    expect(repository.cancelCalls, greaterThanOrEqualTo(1));
  });

  testWidgets('direct launch preserves the selected QR across one app switch', (
    tester,
  ) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    final opened = <Uri>[];
    final launch = Completer<bool>();
    await tester.pumpWidget(
      _app(
        repository,
        open: (uri) {
          opened.add(uri);
          return launch.future;
        },
      ),
    );
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Android 平板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳转哔哩哔哩登录'));
    await tester.pumpAndSettle();
    expect(repository.starts, [AppClientKind.androidHd]);
    expect(opened.single, repository.current.qrUri);
    await tester.tap(find.text('跳转哔哩哔哩登录'));
    expect(opened, hasLength(1));

    _background(tester);
    expect(repository.paused, isTrue);
    launch.complete(true);
    await tester.pump(const Duration(seconds: 8));
    _resume(tester);
    await tester.pumpAndSettle();
    expect(repository.paused, isFalse);
    expect(repository.cancelCalls, 0);
    expect(repository.current.qrUri, opened.single);
    expect(repository.current.isSignedIn, isFalse);
    expect(repository.starts, hasLength(1));

    _background(tester);
    _resume(tester);
    await tester.pumpAndSettle();
    expect(repository.cancelCalls, greaterThan(0));
    expect(repository.current.qrUri, isNull);
  });

  testWidgets(
    'iOS resumes the QR even if the launch reply times out while away',
    (tester) async {
      final repository = _FakeAuthRepository();
      addTearDown(repository.dispose);
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final messenger = tester.binding.defaultBinaryMessenger;
      final reply = Completer<bool>();
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(launcher, (call) {
        calls.add(call);
        return reply.future;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
      await tester.pumpWidget(_app(repository, open: openBilibiliLogin));
      await tester.tap(findMaterialTooltip('登录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳转哔哩哔哩登录'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'launch');
      final qr = repository.current.qrUri;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      _background(tester);
      await tester.pump(const Duration(seconds: 8));
      expect(repository.paused, isTrue);
      _resume(tester);
      reply.complete(true);
      await tester.pumpAndSettle();
      expect(repository.paused, isFalse);
      expect(repository.current.qrUri, qr);
      expect(repository.cancelCalls, 0);
      expect(repository.starts, [AppClientKind.androidPhone]);
      expect(find.textContaining('无法打开哔哩哔哩'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('a QR that expires while away stays expired on return', (
    tester,
  ) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    await tester.pumpWidget(_app(repository, open: (_) async => true));
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳转哔哩哔哩登录'));
    await tester.pumpAndSettle();
    _background(tester);
    repository.emit(
      const AuthState(status: AuthStatus.expired, message: '二维码已过期，请刷新'),
    );
    await tester.pump();
    _resume(tester);
    await tester.pumpAndSettle();
    expect(find.text('二维码已过期，请刷新'), findsOneWidget);
    expect(repository.starts, hasLength(1));
  });

  testWidgets(
    'a failed launch leaves the displayed QR available for scanning',
    (tester) async {
      final repository = _FakeAuthRepository();
      addTearDown(repository.dispose);
      final opened = <Uri>[];
      await tester.pumpWidget(
        _app(
          repository,
          open: (uri) async {
            opened.add(uri);
            return false;
          },
        ),
      );
      await tester.tap(findMaterialTooltip('登录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('获取登录二维码'));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      final qr = repository.current.qrUri;
      await tester.tap(find.text('跳转哔哩哔哩登录'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无法打开哔哩哔哩'), findsOneWidget);
      expect(opened.single, qr);
      expect(repository.starts, [AppClientKind.androidPhone]);
      expect(repository.cancelCalls, 0);
      repository.emit(AuthState(status: AuthStatus.waitingConfirm, qrUri: qr));
      await tester.pumpAndSettle();
      expect(find.text('已扫描，请在手机上确认'), findsOneWidget);
      expect(find.text('跳转哔哩哔哩登录'), findsNothing);
      expect(find.textContaining('无法打开哔哩哔哩'), findsNothing);
    },
  );

  testWidgets('switching login method ignores a late launch failure', (
    tester,
  ) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    final launch = Completer<bool>();
    await tester.pumpWidget(_app(repository, open: (_) => launch.future));
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳转哔哩哔哩登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换登录方式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取登录二维码'));
    await tester.pumpAndSettle();
    launch.complete(false);
    await tester.pumpAndSettle();
    expect(find.textContaining('无法打开哔哩哔哩'), findsNothing);
    expect(repository.starts, hasLength(2));
    expect(repository.cancelCalls, 1);
  });

  testWidgets('force-unmounting an active dialog cancels sign in', (
    tester,
  ) async {
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    await tester.pumpWidget(_app(repository));
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('获取登录二维码'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.pump();
    expect(repository.cancelCalls, greaterThanOrEqualTo(1));
  });

  testWidgets('QR dialog fits a narrow window at double text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final repository = _FakeAuthRepository();
    addTearDown(repository.dispose);
    await tester.pumpWidget(
      _app(repository, textScale: 2, open: (_) async => false),
    );
    await tester.tap(findMaterialTooltip('登录'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('获取登录二维码'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

Widget _app(
  _FakeAuthRepository repository, {
  double textScale = 1,
  ValueChanged<String>? onNavigate,
  Future<bool> Function(Uri)? open,
}) => ProviderScope(
  overrides: [
    authRepositoryProvider.overrideWithValue(repository),
    if (open != null) bilibiliLoginOpenerProvider.overrideWithValue(open),
  ],
  child: MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child ?? const SizedBox(),
    ),
    home: Scaffold(
      body: Center(child: AccountButton(onNavigate: onNavigate)),
    ),
  ),
);

final class _FakeAuthRepository implements AppLoginRepository {
  final _changes = StreamController<AuthState>.broadcast();
  AuthState _current = const AuthState();
  int cancelCalls = 0;
  final starts = <AppClientKind>[];
  bool paused = false;

  void emit(AuthState state) {
    _current = state;
    if (!_changes.isClosed) _changes.add(state);
  }

  @override
  AuthState get current => _current;

  @override
  Stream<AuthState> get changes => _changes.stream;

  @override
  Future<void> restore() async {}

  @override
  Future<void> signIn({
    AppClientKind clientKind = AppClientKind.androidPhone,
  }) async {
    starts.add(clientKind);
    emit(const AuthState(status: AuthStatus.creatingQr));
    emit(
      AuthState(
        status: AuthStatus.waitingScan,
        qrUri: Uri.https('passport.bilibili.com', '/qr/${starts.length}'),
      ),
    );
  }

  @override
  void setQrPollingPaused(bool value) => paused = value;

  @override
  void cancelSignIn() {
    cancelCalls++;
    if (!_current.isSignedIn) emit(const AuthState());
  }

  @override
  Future<void> signOut() async {}

  Future<void> dispose() => _changes.close();
}
