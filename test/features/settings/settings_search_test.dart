import 'package:bilisail/domain/app_failure.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/features/settings/presentation/settings_search.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/bili_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  late MemorySettingsRepository store;
  late _Files files;
  Future<void> show(WidgetTester tester, Size size, {double scale = 1}) async {
    store = MemorySettingsRepository();
    files = _Files();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final selected = ValueNotifier<SettingsCategory?>(null);
    addTearDown(selected.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(store),
          settingsFileRepositoryProvider.overrideWithValue(files),
          networkQualitySupportedProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: BiliTheme.light(),
          builder: (context, child) => AppNoticeHost.builder(
            context,
            MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: selected,
              builder: (context, category, _) => SettingsScreen(
                category: category,
                onCategoryChanged: (c) => selected.value = c,
                onDirectory: () => selected.value = null,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final search = find.byKey(const ValueKey('settings-search'));
  final dialog = find.byType(Dialog);
  final input = find.descendant(of: dialog, matching: find.byType(TextField));
  Future<void> locate(WidgetTester tester, String query, String label) async {
    expect(
      find.descendant(of: search, matching: find.byIcon(Icons.search)),
      findsOneWidget,
    );
    await tap(tester, search);
    expect(
      find.descendant(of: input, matching: find.byIcon(Icons.search)),
      findsOneWidget,
    );
    await tester.enterText(input, query);
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.descendant(
        of: dialog,
        matching: find.widgetWithText(ListTile, label),
      ),
    );
  }

  test(
    'matches terms across the location and aliases, with direct hits first',
    () {
      final direct = SettingResult(
        SettingsCategory.cache,
        '播放线路',
        '视频 CDN',
        '测速',
      );
      final related = SettingResult(SettingsCategory.cache, 'CDN 线路', '自动选择');
      final index = [related, direct];
      expect(SettingResult.search(index, '  cDn '), [direct, related]);
      expect(SettingResult.search(index, '网络 测速'), [direct]);
      expect(SettingResult.search(index, '   '), index);
      expect(SettingResult.search(index, 'xyz'), isEmpty);
    },
  );

  testWidgets(
    'portrait search opens exact rows in retained pages including the subtitle tab',
    (tester) async {
      await show(tester, const Size(360, 660));
      final initial = store.value;
      await locate(tester, '倍速', '记忆播放倍速');
      expect(find.text('记忆播放倍速').hitTestable(), findsOneWidget);
      await locate(tester, '自动播放', '自动播放');
      expect(find.text('自动播放').hitTestable(), findsOneWidget);
      await locate(tester, '字幕 底部', '字幕底部距离');
      expect(
        find.byKey(const PageStorageKey('settings-subtitles')),
        findsOneWidget,
      );
      expect(find.textContaining('字幕底部距离').hitTestable(), findsOneWidget);
      await locate(tester, '弹幕 屏蔽彩色', '屏蔽彩色弹幕');
      expect(find.text('屏蔽彩色弹幕').hitTestable(), findsOneWidget);
      expect(store.value, same(initial));
      await tap(tester, find.text('屏蔽彩色弹幕'));
      expect(store.value.danmakuBlockColored, !initial.danmakuBlockColored);
      await tap(tester, find.byType(BackButton));
      expect(
        find.byKey(const ValueKey('settings-category-appearance')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search survives rotation, clears an empty result and jumps to nested or aliased entries',
    (tester) async {
      await show(tester, const Size(320, 640), scale: 1.4);
      await tap(tester, search);
      await tester.enterText(input, 'no-settings-like-this');
      await tester.pumpAndSettle();
      expect(find.text('未找到相关设置'), findsOneWidget);
      await tap(tester, find.byTooltip('清空'));
      await tester.enterText(input, 'CDn 测速');
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1200, 370);
      await tester.pumpAndSettle();
      await tap(
        tester,
        find.descendant(of: dialog, matching: find.text('视频 CDN')),
      );
      expect(find.text('视频 CDN').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-category-cache')),
        findsOneWidget,
      );
      await locate(tester, '推荐 最低播放量', '最低播放量');
      expect(find.text('最低播放量').hitTestable(), findsOneWidget);
      await locate(tester, '硬解', '视频解码方式');
      expect(find.text('视频解码方式').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'search opens a collapsed key binding and individual mobile quality rows',
    (tester) async {
      await show(tester, const Size(840, 390));
      await locate(tester, 'Ctrl+W', '关闭当前标签页');
      expect(find.text('关闭当前标签页').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('标签页与页面'));
      await tap(tester, find.text('标签页与页面'));
      expect(find.text('关闭当前标签页'), findsNothing);
      await locate(tester, 'Ctrl+W', '关闭当前标签页');
      expect(find.text('关闭当前标签页').hitTestable(), findsOneWidget);
      await locate(tester, '键 快进 长按触发', '长按触发延迟（毫秒）');
      expect(find.textContaining('长按触发延迟').hitTestable(), findsOneWidget);
      await locate(tester, '免流', 'B站定向流量支持');
      expect(find.text('B站定向流量支持').hitTestable(), findsOneWidget);
      await locate(tester, 'WiFi 直播', '直播默认清晰度');
      expect(find.text('直播默认清晰度').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a short landscape keyboard leaves the search editor usable', (
    tester,
  ) async {
    await show(tester, const Size(720, 320));
    await tap(tester, search);
    addTearDown(tester.view.resetViewInsets);
    tester.view.viewInsets = const FakeViewPadding(bottom: 248);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.enterText(input, '横屏');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialog, matching: find.text('应用方向')).hitTestable(),
      findsOneWidget,
    );
  });

  for (final size in [const Size(360, 700), const Size(1000, 440)]) {
    testWidgets(
      'file menu at $size exports, cancels and confirms before replacing settings',
      (tester) async {
        await show(tester, size);
        final button = find.byKey(
          ValueKey(size.width < 600 ? 'settings-more' : 'settings-files'),
        );
        Future<void> choose(String title) async {
          await tap(tester, button);
          await tap(tester, find.text(title));
        }

        final initial = store.value;
        await choose('导出设置');
        expect(files.saved?.theme, initial.theme);
        expect(files.viewId, tester.view.viewId);
        await choose('导入设置');
        expect(find.text('确认导入'), findsNothing);
        files.draft = initial.copyWith(
          theme: AppThemePreference.dark,
          autoPlay: false,
        );
        await choose('导入设置');
        expect(store.value, same(initial));
        await tap(tester, find.text('取消'));
        expect(store.value, same(initial));
        await choose('导入设置');
        await tap(tester, find.text('确认导入'));
        expect(store.value.theme, AppThemePreference.dark);
        expect(store.value.autoPlay, isFalse);
        files.invalid = true;
        await choose('导入设置');
        expect(find.text('设置文件无效'), findsOneWidget);
        expect(find.text('确认导入'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _Files implements SettingsFileRepository {
  int? viewId;
  AppSettings? saved, draft;
  bool invalid = false;
  @override
  Future<bool> export(int viewId, AppSettings settings) async {
    this.viewId = viewId;
    saved = settings;
    return true;
  }

  @override
  Future<AppSettings?> open(int viewId) async {
    if (invalid) throw const AppFailure(AppFailureKind.protocol, '设置文件无效');
    return draft;
  }
}
