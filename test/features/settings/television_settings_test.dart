import 'package:bilisail/core/presentation/television_scope.dart';
import 'package:bilisail/features/settings/application/app_update_controller.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/app_update.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:bilisail/shared/ui/television_text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';
import '../../support/television_test_host.dart';

Future<MemorySettingsRepository> _open(
  WidgetTester tester, {
  SettingsCategory category = SettingsCategory.appearance,
  List<String> abis = const ['arm64-v8a', 'armeabi-v7a'],
  bool economy = false,
  double scale = 1,
}) async {
  final repo = MemorySettingsRepository();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repo),
        installedAppVersionProvider.overrideWith(
          (_) async => AppVersion.tryParse('1.0.0+7')!,
        ),
      ],
      child: TelevisionScope(
        enabled: true,
        economy: economy,
        safeInsetPercent: 4,
        abis: abis,
        chooseMode: () {},
        offerMode: null,
        child: MaterialApp(
          builder: AppNoticeHost.builder,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: Scaffold(body: SettingsScreen(category: category)),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

bool _selected(WidgetTester tester, SettingsCategory category) =>
    tester
        .widget<TextButton>(
          find.byKey(ValueKey('settings-category-${category.name}')),
        )
        .focusNode
        ?.hasPrimaryFocus ==
    true;

void main() {
  testWidgets('TV remote can select neutral gray from the theme row', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = await _open(tester);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    for (var i = 0; i < 3; i++) {
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
    }
    for (var i = 0; i < 3; i++) {
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(repo.value.theme, AppThemePreference.system);
    await pressRemote(tester);
    expect(repo.value.theme, AppThemePreference.darkNeutral);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '中性深灰'))
          .selected,
      isTrue,
    );
  });

  testWidgets('TV Right from a new category moves into its first action', (
    tester,
  ) async {
    final repo = await _open(tester);
    final initial = repo.value.cacheImages;
    await pressRemote(tester, LogicalKeyboardKey.arrowDown);
    expect(_selected(tester, SettingsCategory.cache), isTrue);
    await pressRemote(tester, LogicalKeyboardKey.arrowRight);
    await pressRemote(tester);
    expect(repo.value.cacheImages, !initial);
    await pressRemote(tester, LogicalKeyboardKey.arrowLeft);
    expect(_selected(tester, SettingsCategory.cache), isTrue);
  });
  testWidgets(
    'TV category rail visits every category without changing preferences',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(640, 360));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = await _open(tester, scale: 1.5);
      final before = repo.value;
      for (final category in SettingsCategory.values) {
        if (category.index > 0) {
          await pressRemote(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(_selected(tester, category), isTrue, reason: category.name);
        await pressRemote(tester);
        expect(
          find.byKey(PageStorageKey('settings-${category.name}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
      expect(repo.value, same(before));
      expect(
        find.textContaining('arm64（arm64-v8a）、armv7（armeabi-v7a）'),
        findsOneWidget,
      );
      expect(find.text('复制 GitHub 地址'), findsOneWidget);
      expect(find.byKey(const ValueKey('export-logs')), findsOneWidget);
    },
  );
  testWidgets(
    'TV safe inset saves only on confirmation, and returns to the active category',
    (tester) async {
      final repo = await _open(tester, economy: true);
      expect(find.textContaining('当前生效：节省'), findsOneWidget);
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      await pressRemote(tester);
      expect(find.text('左右调整，确认保存，返回撤销'), findsOneWidget);
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      expect(repo.value.tvSafeInsetPercent, 4);
      await remoteBack(tester);
      expect(repo.value.tvSafeInsetPercent, 4);
      await pressRemote(tester);
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      await pressRemote(tester);
      expect(repo.value.tvSafeInsetPercent, 5);
      expect(find.text('电视安全区 · 5%'), findsOneWidget);
      await pressRemote(tester, LogicalKeyboardKey.arrowLeft);
      expect(_selected(tester, SettingsCategory.appearance), isTrue);
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      await pressRemote(tester);
      expect(find.text('左右调整，确认保存，返回撤销'), findsOneWidget);
    },
  );
  testWidgets(
    'TV long form scroll keeps the active category and reaches the last control',
    (tester) async {
      final repo = await _open(
        tester,
        category: SettingsCategory.danmaku,
        economy: true,
      );
      expect(find.textContaining('节省模式当前同屏上限'), findsOneWidget);
      final before = repo.value;
      await pressRemote(tester, LogicalKeyboardKey.arrowRight);
      for (
        var step = 0;
        step < 45 && find.text('添加关键词').hitTestable().evaluate().isEmpty;
        step++
      ) {
        await pressRemote(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(find.text('添加关键词').hitTestable(), findsOneWidget);
      expect(repo.value, same(before));
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(TelevisionTextField), findsNWidgets(2));
    },
  );
  testWidgets('TV server editor owns a separate cancellable draft', (
    tester,
  ) async {
    final repo = await _open(tester, category: SettingsCategory.sponsorBlock);
    final before = repo.value;
    final server = find.text('服务器 URL');
    await tester.ensureVisible(server);
    await tester.tap(server);
    await tester.pumpAndSettle();
    expect(find.byType(TelevisionTextField), findsOneWidget);
    await pressRemote(tester);
    expect(find.text('清空'), findsOneWidget);
    await remoteBack(tester);
    expect(find.text('空降助手服务器'), findsOneWidget);
    await remoteBack(tester);
    expect(repo.value, same(before));
  });
  testWidgets(
    'TV reset initially focuses cancel and leaves the repository intact',
    (tester) async {
      final repo = await _open(tester, category: SettingsCategory.cache);
      final before = repo.value;
      await pressRemote(tester, LogicalKeyboardKey.arrowUp);
      await pressRemote(tester, LogicalKeyboardKey.arrowUp);
      await pressRemote(tester);
      expect(find.text('确认恢复'), findsOneWidget);
      await pressRemote(tester);
      expect(find.text('确认恢复'), findsNothing);
      expect(repo.value, same(before));
    },
  );
  testWidgets('TV x86_64 is labelled development only at large scale', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(640, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _open(
      tester,
      category: SettingsCategory.about,
      abis: const ['x86_64'],
      scale: 1.5,
    );
    expect(find.textContaining('无匹配的正式 APK。x86_64 仅支持本地开发测试'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
