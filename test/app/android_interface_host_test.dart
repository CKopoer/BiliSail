import 'dart:ui' as ui;

import 'package:bilisail/app/android_interface_host.dart';
import 'package:bilisail/app/shell.dart';
import 'package:bilisail/core/input/shortcut_dispatcher.dart';
import 'package:bilisail/core/platform/android_device.dart';
import 'package:bilisail/core/presentation/app_input_host.dart';
import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/core/presentation/app_image_provider.dart';
import 'package:bilisail/core/storage/image_byte_cache.dart';
import 'package:bilisail/shared/ui/app_network_image.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/memory_settings_repository.dart';

AndroidCapabilities _device({
  bool leanback = false,
  bool television = false,
  bool touchscreen = true,
  bool lowRam = false,
  List<String> abis = const ['arm64-v8a'],
}) => (
  leanback: leanback,
  television: television,
  touchscreen: touchscreen,
  lowRam: lowRam,
  api: 31,
  abis: abis,
);

void main() {
  testWidgets(
    'standard UI trims idle decoded images without changing budgets',
    (tester) async {
      final app = _Fixture(tester);
      addTearDown(app.dispose);
      app.device.value = _device();
      final cache = AppImageCache(
        ImageByteCache(directory: () => throw StateError('No disk access')),
      );
      await tester.pumpWidget(
        AppImageCacheScope(cache: cache, child: app.build(true, false)),
      );
      await tester.pumpAndSettle();
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
      final picture = recorder.endRecording();
      final image = picture.toImageSync(64, 64);
      picture.dispose();
      cache.decoded.putIfAbsent(
        'idle',
        () =>
            OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
      );
      await tester.pumpAndSettle();
      expect(cache.decoded.currentSize, 1);
      tester.binding.handleMemoryPressure();
      await tester.pumpAndSettle();
      expect(cache.decoded.currentSizeBytes, 0);
      expect(cache.decoded.maximumSizeBytes, 64 * 1024 * 1024);
      expect(app.budgets, isEmpty);
      expect(app.saves, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await cache.close();
    },
  );

  testWidgets(
    'automatic TV memory pressure trims temporarily, respects manual mode and restores ordinary budgets',
    (tester) async {
      final app = _Fixture(tester);
      addTearDown(app.dispose);
      app.device.value = _device(television: true);
      final cache = AppImageCache(
        ImageByteCache(directory: () => throw StateError('No disk access')),
      );
      await tester.pumpWidget(
        AppImageCacheScope(cache: cache, child: app.build(true, false)),
      );
      await tester.pumpAndSettle();
      final workspace = tester.state(find.byType(Scaffold));
      const mib = 1024 * 1024;
      expect(cache.decoded.maximumSizeBytes, 32 * mib);
      expect(app.scope.economy, isFalse);
      tester.binding.handleMemoryPressure();
      await tester.pumpAndSettle();
      expect(app.scope.economy, isTrue);
      expect(cache.decoded.maximumSizeBytes, 16 * mib);
      expect(app.scope.danmakuLimit(0), 30);
      expect(app.scope.danmakuLimit(20), 20);
      expect(app.scope.danmakuLimit(100), 30);
      await tester.pump(const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(app.scope.economy, isFalse);
      expect(app.scope.danmakuLimit(0), 0);
      expect(app.budgets, [true, false]);
      app.device.value = _device(television: true, lowRam: true);
      await tester.pumpAndSettle();
      expect(app.scope.economy, isTrue);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(Scaffold)),
        listen: false,
      );
      await container
          .read(settingsControllerProvider.notifier)
          .setTvResourceMode(TvResourceMode.standard);
      await tester.pumpAndSettle();
      tester.binding.handleMemoryPressure();
      await tester.pumpAndSettle();
      expect(app.scope.economy, isFalse);
      expect(cache.decoded.maximumSizeBytes, 32 * mib);
      app.device.value = _device();
      await tester.pumpAndSettle();
      expect(cache.decoded.maximumSizeBytes, 64 * mib);
      expect(cache.decoded.maximumSize, 256);
      expect(app.budgets, [true, false, true, false]);
      expect(tester.state(find.byType(Scaffold)), same(workspace));
      expect(app.saves, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await cache.close();
    },
  );
  test(
    'manual layouts override every device signal including missing detection',
    () {
      for (final (device, expected) in [
        (null, AndroidLayout.standard),
        (_device(), AndroidLayout.standard),
        (_device(touchscreen: false), AndroidLayout.ask),
        (_device(leanback: true), AndroidLayout.television),
        (
          _device(television: true, touchscreen: false),
          AndroidLayout.television,
        ),
      ]) {
        expect(
          resolveAndroidLayout(AndroidInterfaceMode.automatic, device),
          expected,
        );
        expect(
          resolveAndroidLayout(AndroidInterfaceMode.standard, device),
          AndroidLayout.standard,
        );
        expect(
          resolveAndroidLayout(AndroidInterfaceMode.television, device),
          AndroidLayout.television,
        );
      }
    },
  );

  testWidgets(
    'automatic layout reacts to configuration without replacing the workspace or saving detection',
    (tester) async {
      final app = await _open(
        tester,
        profile: _device(leanback: true, lowRam: true),
      );
      final workspace = tester.state(find.byType(Scaffold));
      expect(app.scope.enabled, isTrue);
      expect(app.scope.economy, isTrue);
      expect(app.scope.safeInsetPercent, 4);
      expect(app.scope.abis, ['arm64-v8a']);
      final original = app.scope;
      app.device.value = _device(
        leanback: true,
        lowRam: true,
        abis: const ['armeabi-v7a'],
      );
      await tester.pumpAndSettle();
      expect(app.scope.abis, ['armeabi-v7a']);
      expect(app.scope.updateShouldNotify(original), isTrue);
      expect(
        TelevisionScope.safeInsets(tester.element(find.byType(Scaffold))),
        const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
      );
      app.device.value = _device(lowRam: true);
      await tester.pumpAndSettle();
      expect(app.scope.enabled, isFalse);
      expect(app.scope.economy, isFalse);
      expect(
        TelevisionScope.safeInsets(tester.element(find.byType(Scaffold))),
        EdgeInsets.zero,
      );
      expect(tester.state(find.byType(Scaffold)), same(workspace));
      expect(app.saves, isEmpty);
    },
  );

  testWidgets('a focused Android control keeps its direction keys', (
    tester,
  ) async {
    final app = await _open(tester, profile: _device());
    expect(app.focus.hasPrimaryFocus, isTrue);
    expect(app.scope.showModeShortcut, isFalse);
    await app.press(LogicalKeyboardKey.arrowDown);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.saves, isEmpty);
  });

  testWidgets('ordinary UI on a TV retains a remote recovery action', (
    tester,
  ) async {
    final app = await _open(
      tester,
      profile: _device(leanback: true),
      mode: AndroidInterfaceMode.standard,
    );
    expect(app.scope.enabled, isFalse);
    expect(app.scope.showModeShortcut, isTrue);
    await app.press(LogicalKeyboardKey.select);
    await app.press(LogicalKeyboardKey.arrowDown);
    await app.press(LogicalKeyboardKey.select);
    expect(app.scope.enabled, isTrue);
    await app.press(LogicalKeyboardKey.select);
    expect(app.saves, [AndroidInterfaceMode.automatic]);
    expect(
      app.repository.value.androidInterfaceMode,
      AndroidInterfaceMode.automatic,
    );
  });

  testWidgets('a hidden ordinary sidebar cannot strand the TV remote', (
    tester,
  ) async {
    final app = await _open(
      tester,
      profile: _device(leanback: true),
      mode: AndroidInterfaceMode.standard,
      shell: true,
    );
    final shell = tester.state(find.byType(BiliAppShell));
    expect(
      find.byKey(const ValueKey('interface-mode-shortcut')),
      findsOneWidget,
    );
    await app.press(LogicalKeyboardKey.select);
    expect(find.text('界面模式'), findsOneWidget);
    await app.press(LogicalKeyboardKey.arrowDown);
    await app.press(LogicalKeyboardKey.select);
    await app.press(LogicalKeyboardKey.select);
    expect(app.scope.enabled, isTrue);
    expect(tester.state(find.byType(BiliAppShell)), same(shell));
    expect(
      find.byKey(const ValueKey('workspace-side-navigation')),
      findsOneWidget,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('non-Android host ignores a saved TV preference', (tester) async {
    await tester.pumpWidget(
      AndroidInterfaceHost(
        navigatorKey: GlobalKey<NavigatorState>(),
        device: null,
        settings: const AppSettings.defaults(
          androidInterfaceMode: AndroidInterfaceMode.television,
          tvResourceMode: TvResourceMode.economy,
        ),
        isRoot: () => true,
        save: (_) async => fail('Unexpected settings write'),
        child: const SizedBox(),
      ),
    );
    expect(find.byType(TelevisionScope), findsNothing);
  });

  testWidgets(
    'changing navigation layout keeps confirmation above the new header',
    (tester) async {
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(1920, 1080);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final app = await _open(
        tester,
        profile: _device(television: true),
        shell: true,
      );
      await app.press(LogicalKeyboardKey.arrowRight);
      await app.press(LogicalKeyboardKey.arrowUp);
      await app.press(LogicalKeyboardKey.arrowRight);
      await app.press(LogicalKeyboardKey.select);
      await app.press(LogicalKeyboardKey.arrowUp);
      await app.press(LogicalKeyboardKey.select);
      expect(find.text('保留新的界面模式？'), findsOneWidget);
      expect(app.scope.enabled, isFalse);
      expect(app.scope.televisionDisplay, isTrue);
      await app.press(LogicalKeyboardKey.select);
      expect(app.saves, [AndroidInterfaceMode.standard]);
      expect(
        app.repository.value.androidInterfaceMode,
        AndroidInterfaceMode.standard,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'unknown device offers a choice only on a root direction without actionable focus',
    (tester) async {
      final app = await _open(tester, autofocus: false);
      expect(find.byType(AlertDialog), findsNothing);
      app.atRoot = false;
      await app.press(LogicalKeyboardKey.arrowRight);
      expect(find.byType(AlertDialog), findsNothing);
      app.atRoot = true;
      await app.press(LogicalKeyboardKey.arrowDown);
      expect(find.text('切换电视模式'), findsOneWidget);
      await app.back();
      await app.press(LogicalKeyboardKey.arrowLeft);
      expect(find.byType(AlertDialog), findsNothing);
      expect(app.saves, isEmpty);
    },
  );

  testWidgets('touchless prompt defaults to TV and Back cancels the preview', (
    tester,
  ) async {
    final app = await _open(tester, profile: _device(touchscreen: false));
    expect(find.text('切换电视模式'), findsOneWidget);
    await app.press(LogicalKeyboardKey.select);
    expect(find.text('保留新的界面模式？'), findsOneWidget);
    expect(app.scope.enabled, isTrue);
    expect(app.saves, isEmpty);
    await app.back();
    expect(app.scope.enabled, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.saves, isEmpty);
  });

  testWidgets(
    'touchless device can keep standard mode despite a late TV signal',
    (tester) async {
      final app = await _open(tester, profile: _device(touchscreen: false));
      await app.press(LogicalKeyboardKey.arrowDown);
      await app.press(LogicalKeyboardKey.enter);
      expect(find.text('保留新的界面模式？'), findsOneWidget);
      await app.press(LogicalKeyboardKey.select);
      expect(app.saves, [AndroidInterfaceMode.standard]);
      app.device.value = _device(television: true);
      await tester.pumpAndSettle();
      expect(app.scope.enabled, isFalse);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'remote can reject, accept and restore automatic selection without losing focus or workspace state',
    (tester) async {
      final app = await _open(
        tester,
        profile: _device(),
        mode: AndroidInterfaceMode.standard,
      );
      final workspace = tester.state(find.byType(Scaffold));
      await app.previewTv();
      await app.press(LogicalKeyboardKey.arrowLeft);
      await app.press(LogicalKeyboardKey.enter);
      expect(app.scope.enabled, isFalse);
      expect(app.saves, isEmpty);
      expect(app.focus.hasPrimaryFocus, isTrue);

      await app.previewTv();
      await app.press(LogicalKeyboardKey.select);
      expect(app.scope.enabled, isTrue);
      expect(app.saves, [AndroidInterfaceMode.television]);
      expect(app.focus.hasPrimaryFocus, isTrue);
      await app.press(LogicalKeyboardKey.select);
      await app.press(LogicalKeyboardKey.arrowDown);
      await app.press(LogicalKeyboardKey.arrowDown);
      await app.press(LogicalKeyboardKey.enter);
      await app.press(LogicalKeyboardKey.enter);
      expect(app.scope.enabled, isFalse);
      expect(app.saves, [
        AndroidInterfaceMode.television,
        AndroidInterfaceMode.automatic,
      ]);
      expect(tester.state(find.byType(Scaffold)), same(workspace));
      expect(app.focus.hasPrimaryFocus, isTrue);
    },
  );

  testWidgets('preview expires at 15 seconds and never saves', (tester) async {
    final app = await _open(
      tester,
      profile: _device(),
      mode: AndroidInterfaceMode.standard,
    );
    await app.previewTv();
    await tester.pump(const Duration(seconds: 14));
    expect(find.text('1 秒后自动恢复原设置'), findsOneWidget);
    expect(app.scope.enabled, isTrue);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(app.scope.enabled, isFalse);
    expect(find.byType(AlertDialog), findsNothing);
    expect(app.saves, isEmpty);
    expect(app.focus.hasPrimaryFocus, isTrue);
  });

  testWidgets('failed save restores the persisted mode and a usable focus', (
    tester,
  ) async {
    final app = await _open(
      tester,
      profile: _device(),
      mode: AndroidInterfaceMode.standard,
    );
    app.repository.failWrites = true;
    await app.previewTv();
    await app.press(LogicalKeyboardKey.enter);
    expect(app.saves, [AndroidInterfaceMode.television]);
    expect(
      app.repository.value.androidInterfaceMode,
      AndroidInterfaceMode.standard,
    );
    expect(find.text('界面模式保存失败，已恢复原设置'), findsOneWidget);
    expect(app.scope.enabled, isFalse);
    expect(app.focus.hasPrimaryFocus, isTrue);
    await tester.pump(const Duration(seconds: 2));
  });
}

Future<_Fixture> _open(
  WidgetTester tester, {
  AndroidCapabilities? profile,
  AndroidInterfaceMode mode = AndroidInterfaceMode.automatic,
  bool autofocus = true,
  bool shell = false,
}) async {
  final app = _Fixture(tester);
  addTearDown(app.dispose);
  app.repository.value = AppSettings.defaults(androidInterfaceMode: mode);
  app.device.value = profile;
  await tester.pumpWidget(app.build(autofocus, shell));
  await tester.pumpAndSettle();
  return app;
}

class _Fixture {
  _Fixture(this.tester);

  final WidgetTester tester;
  final repository = MemorySettingsRepository();
  final device = ValueNotifier<AndroidCapabilities?>(null);
  final navigator = GlobalKey<NavigatorState>();
  final focus = FocusNode();
  final routes = InputRouteObserver();
  final input = ShortcutDispatcher<String>(
    scopeFor: (_) => CommandScope.workspace,
    repeats: (_) => false,
    editorException: (_, _) => false,
  );
  final saves = <AndroidInterfaceMode>[];
  final budgets = <bool>[];
  bool atRoot = true;

  TelevisionScope get scope => tester.widget(find.byType(TelevisionScope));

  Widget build(bool autofocus, bool shell) => ProviderScope(
    overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    child: Consumer(
      builder: (context, ref, _) {
        final settings = ref.watch(settingsControllerProvider).asData?.value;
        if (settings == null) return const SizedBox();
        return MaterialApp(
          navigatorKey: navigator,
          navigatorObservers: [routes],
          builder: (context, child) => AndroidInterfaceHost(
            device: device,
            onEconomyChanged: budgets.add,
            navigatorKey: navigator,
            settings: settings,
            isRoot: () => atRoot && !routes.modal && !routes.presenting,
            save: (value) {
              saves.add(value);
              return ref
                  .read(settingsControllerProvider.notifier)
                  .setAndroidInterfaceMode(value);
            },
            child: AppInputHost<String>(
              dispatcher: input,
              routes: routes,
              child: AppNoticeHost(child: child!),
            ),
          ),
          home: shell
              ? const BiliAppShell(
                  location: '/',
                  sidebarCollapsed: true,
                  navigationMode: WorkspaceNavigationMode.singlePage,
                  child: Text('首页内容'),
                )
              : Builder(
                  builder: (context) => Scaffold(
                    body: autofocus
                        ? TextButton(
                            autofocus: true,
                            focusNode: focus,
                            onPressed: TelevisionScope.maybeOf(context)
                                ?.chooseMode,
                            child: const Text('外观'),
                          )
                        : const SizedBox(),
                  ),
                ),
        );
      },
    ),
  );

  Future<void> press(LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(
      key,
      physicalKey: key == LogicalKeyboardKey.select
          ? PhysicalKeyboardKey.select
          : null,
    );
    await tester.pumpAndSettle();
  }

  Future<void> back() async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> previewTv() async {
    await press(LogicalKeyboardKey.enter);
    expect(find.text('界面模式'), findsOneWidget);
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.select);
    expect(find.text('保留新的界面模式？'), findsOneWidget);
    expect(scope.enabled, isTrue);
  }

  void dispose() {
    device.dispose();
    input.dispose();
    focus.dispose();
  }
}
