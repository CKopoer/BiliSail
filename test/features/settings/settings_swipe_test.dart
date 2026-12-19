import 'package:bilisail/app/theme.dart';
import 'package:bilisail/core/presentation/workspace_activity.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _surface = find.byKey(const ValueKey('settings-detail-pages'));

void main() {
  late ValueNotifier<SettingsCategory> category;
  late ValueNotifier<bool> active;
  late _Repository repository;
  late List<SettingsCategory> changes;

  setUp(() {
    category = ValueNotifier(SettingsCategory.appearance);
    active = ValueNotifier(true);
    repository = _Repository();
    changes = [];
  });
  tearDown(() {
    category.dispose();
    active.dispose();
  });

  Future<void> mount(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    tester.view.physicalSize = const Size(375, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: ThemeData(platform: platform),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: active,
              builder: (_, visible, _) => WorkspaceActivity(
                active: visible,
                child: ValueListenableBuilder(
                  valueListenable: category,
                  builder: (_, value, _) => SettingsScreen(
                    category: value,
                    onCategoryChanged: (next) {
                      changes.add(next);
                      category.value = next;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.dragFrom(
      tester.getBottomRight(_surface) - const Offset(5, 80),
      Offset(dx, 0),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'retained settings form skips navigation rebuilds but stays live',
    (tester) async {
      await mount(tester);
      final themeChoice = find.widgetWithText(ChoiceChip, '深色');
      final original = tester.widget<ChoiceChip>(themeChoice);
      active.value = false;
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(themeChoice), same(original));
      await tester.ensureVisible(themeChoice);
      await tester.pumpAndSettle();
      await tester.tap(themeChoice);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(themeChoice).selected, isTrue);
      expect(repository.writes, 1);
      category.value = SettingsCategory.playback;
      await tester.pumpAndSettle();
      category.value = SettingsCategory.appearance;
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(themeChoice).selected, isTrue);
      expect(repository.loads, 1);
      active.value = false;
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SettingsScreen)),
      );
      await container
          .read(settingsControllerProvider.notifier)
          .setTheme(AppThemePreference.light);
      await tester.pumpAndSettle();
      active.value = true;
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceChip>(themeChoice).selected, isFalse);
      expect(repository.writes, 2);
    },
  );

  testWidgets('narrow directory opens all categories, with back before exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 780);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: BiliTheme.light(),
          home: const Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_surface, findsNothing);
    expect(find.byType(BackButton), findsNothing);
    for (final item in SettingsCategory.values) {
      if (item == SettingsCategory.subtitles) continue;
      final button = find.byKey(ValueKey('settings-category-${item.name}'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(
        find.byKey(PageStorageKey('settings-${item.name}')),
        findsOneWidget,
      );
      expect(button, findsNothing);
      if (item == SettingsCategory.danmaku) {
        await tester.tap(
          find.byKey(const ValueKey('settings-overlay-subtitles')),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const PageStorageKey('settings-subtitles')),
          findsOneWidget,
        );
      }
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(button.hitTestable(), findsOneWidget);
    }
    expect(repository.loads, 1);
    expect(repository.writes, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'legacy cache and official skip links reveal their target without saving',
    (tester) async {
      category.value = SettingsCategory.cache;
      await mount(tester);
      tester.view.physicalSize = const Size(340, 420);
      await tester.pumpAndSettle();
      category.value = SettingsCategory.sponsorBlock;
      await tester.pumpAndSettle();
      final link = find.widgetWithText(ListTile, '自动跳过官方片头／片尾');
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(category.value, SettingsCategory.playback);
      expect(
        find.widgetWithText(SwitchListTile, '自动跳过官方片头／片尾').hitTestable(),
        findsOneWidget,
      );
      category.value = SettingsCategory.cache;
      await tester.pumpAndSettle();
      expect(find.text('缓存图片').hitTestable(), findsOneWidget);
      expect(repository.writes, 0);
    },
  );

  testWidgets(
    'a compact menu cancels reset without a write and a sheet dismisses without selection',
    (tester) async {
      category.value = SettingsCategory.quality;
      await mount(tester);
      await tester.tap(find.byKey(const ValueKey('settings-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复默认设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('视频默认清晰度'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('视频默认清晰度').hitTestable(), findsOneWidget);
      expect(repository.writes, 0);
    },
  );

  testWidgets('desktop anchors choices and keeps a danmaku draft on resize', (
    tester,
  ) async {
    category.value = SettingsCategory.quality;
    await mount(tester, platform: TargetPlatform.windows);
    tester.view.physicalSize = const Size(1080, 720);
    await tester.pumpAndSettle();
    await tester.tap(find.text('视频默认清晰度'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('720P60'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('720P60'), findsNothing);
    category.value = SettingsCategory.danmaku;
    await tester.pumpAndSettle();
    final offset = find.byKey(const ValueKey('danmaku-offset'));
    await tester.ensureVisible(offset);
    await tester.pumpAndSettle();
    await tester.enterText(offset, '1.23');
    FocusManager.instance.primaryFocus?.unfocus();
    category.value = SettingsCategory.subtitles;
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(370, 610);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-overlay-danmaku')));
    await tester.pumpAndSettle();
    expect(find.text('1.23'), findsOneWidget);
    expect(repository.writes, 0);
  });

  testWidgets(
    'short, cancelled and mouse drags do not change settings category',
    (tester) async {
      await mount(tester);
      await tester.timedDragFrom(
        tester.getBottomRight(_surface) - const Offset(5, 80),
        const Offset(-40, 0),
        const Duration(seconds: 1),
      );
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(
        tester.getBottomRight(_surface) - const Offset(5, 80),
      );
      await gesture.moveBy(const Offset(-240, 0));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      await tester.drag(
        _surface,
        const Offset(-240, 0),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(repository.writes, 0);
    },
  );

  testWidgets(
    'keyboard navigation and resizing retain selection and independent scroll',
    (tester) async {
      await mount(tester, platform: TargetPlatform.windows);
      await swipe(tester, -240);
      expect(changes, isEmpty);
      tester.view.physicalSize = const Size(760, 510);
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('settings-category-appearance'));
      final next = find.byKey(const ValueKey('settings-category-layout'));
      tester.widget<TextButton>(first).focusNode!.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tester.widget<TextButton>(next).focusNode!.hasFocus, isTrue);
      expect(changes, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(changes, [SettingsCategory.layout]);
      final position = _position(tester, SettingsCategory.layout);
      final actions = find.byKey(const ValueKey('reset-settings'));
      final initial = tester.getRect(actions);
      position.jumpTo(120);
      await tester.pumpAndSettle();
      expect(tester.getRect(actions), initial);
      for (final width in [759.0, 320.0, 600.0, 1024.0, 1920.0]) {
        tester.view.physicalSize = Size(width, 510);
        await tester.pumpAndSettle();
        expect(first, width >= 760 ? findsOneWidget : findsNothing);
        expect(_position(tester, SettingsCategory.layout), same(position));
        expect(position.pixels, closeTo(120, 1));
        expect(tester.takeException(), isNull);
      }
      expect(repository.writes, 0);
    },
  );

  testWidgets('all detail forms fit dark theme at 320 with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          theme: BiliTheme.dark(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 720),
              textScaler: TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: ValueListenableBuilder(
                valueListenable: category,
                builder: (_, value, _) => SettingsScreen(category: value),
              ),
            ),
          ),
        ),
      ),
    );
    for (final item in SettingsCategory.values) {
      category.value = item;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: item.name);
    }
    expect(repository.writes, 0);
  });

  testWidgets(
    'each category retains its own scroll and settings controls still save',
    (tester) async {
      category.value = SettingsCategory.shortcuts;
      await mount(tester);
      final appearance = _position(tester, SettingsCategory.shortcuts);
      await tester.dragFrom(const Offset(330, 650), const Offset(0, -260));
      await tester.pumpAndSettle();
      final saved = appearance.pixels;
      expect(saved, greaterThan(0));
      category.value = SettingsCategory.playback;
      await tester.pumpAndSettle();
      final shortcuts = _position(tester, SettingsCategory.playback);
      await tester.dragFrom(const Offset(330, 650), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(shortcuts.pixels, greaterThan(0));
      expect(appearance.pixels, closeTo(saved, .1));
      category.value = SettingsCategory.shortcuts;
      await tester.pumpAndSettle();
      expect(_position(tester, SettingsCategory.shortcuts), same(appearance));
      expect(appearance.pixels, closeTo(saved, .1));
      category.value = SettingsCategory.appearance;
      await tester.pumpAndSettle();
      final dark = find.widgetWithText(ChoiceChip, '深色');
      await tester.ensureVisible(dark);
      await tester.pumpAndSettle();
      await tester.tap(dark);
      await tester.pumpAndSettle();
      expect(repository.settings.theme, AppThemePreference.dark);
      expect(repository.writes, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('external selection and visibility survive horizontal drags', (
    tester,
  ) async {
    await mount(tester);
    final gesture = await tester.startGesture(
      tester.getBottomRight(_surface) - const Offset(5, 80),
    );
    await gesture.moveBy(const Offset(-220, 0));
    category.value = SettingsCategory.about;
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(category.value, SettingsCategory.about);
    expect(changes, isEmpty);
    category.value = SettingsCategory.appearance;
    await tester.pumpAndSettle();
    final hidden = await tester.startGesture(
      tester.getBottomRight(_surface) - const Offset(5, 80),
    );
    await hidden.moveBy(const Offset(-220, 0));
    active.value = false;
    await tester.pump();
    await hidden.up();
    await tester.pumpAndSettle();
    active.value = true;
    await tester.pumpAndSettle();
    expect(category.value, SettingsCategory.appearance);
    expect(changes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop scrollbar and setting sliders retain their input', (
    tester,
  ) async {
    category.value = SettingsCategory.controls;
    await mount(tester, platform: TargetPlatform.windows);
    expect(
      find.descendant(
        of: find.byKey(const PageStorageKey('settings-controls')),
        matching: find.byType(Scrollbar),
      ),
      findsOneWidget,
    );
    final position = _position(tester, SettingsCategory.controls);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: const Offset(300, 650),
        scrollDelta: const Offset(0, 180),
      ),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    position.jumpTo(0);
    await tester.pumpAndSettle();
    final slider = find.byType(Slider).first;
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.drag(slider, const Offset(40, 0));
    await tester.pumpAndSettle();
    expect(category.value, SettingsCategory.controls);
    expect(changes, isEmpty);
    expect(repository.writes, greaterThan(0));
    expect(tester.takeException(), isNull);
  });
}

ScrollPosition _position(WidgetTester tester, SettingsCategory category) =>
    tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(PageStorageKey('settings-${category.name}')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;

final class _Repository implements SettingsRepository {
  AppSettings settings = const AppSettings.defaults();
  int loads = 0, writes = 0;
  @override
  Future<AppSettings> load() async {
    loads++;
    return settings;
  }

  @override
  Future<void> save(AppSettings value) async {
    writes++;
    settings = value;
  }
}
