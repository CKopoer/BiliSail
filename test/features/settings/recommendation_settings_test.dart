import '../../support/settings_choice.dart';
import '../../support/settings_snapshot.dart';

import 'dart:convert';

import 'package:bilisail/core/storage/app_database.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/data/sqlite_settings_repository.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:bilisail/shared/ui/app_notice.dart';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('guest switches default off and persist independently', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    (bool, bool, bool, bool) flags(RecommendationSettings s) =>
        (s.homeAsGuest, s.popularAsGuest, s.featuredAsGuest, s.liveAsGuest);
    for (final value in <Object?>[null, 1, 'true', []]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'schemaVersion': 79,
          'recommendations': {
            if (value != null) ...{
              'homeAsGuest': value,
              'popularAsGuest': value,
              'featuredAsGuest': value,
              'liveAsGuest': value,
            },
          },
        }),
      );
      expect(flags((await repository.load()).recommendations), (
        false,
        false,
        false,
        false,
      ));
    }
    await database.writeSetting(
      'preferences.v1',
      jsonEncode({
        'schemaVersion': 80,
        'recommendations': {
          'homeAsGuest': true,
          'featuredAsGuest': true,
          'liveAsGuest': true,
        },
      }),
    );
    expect(flags((await repository.load()).recommendations), (
      true,
      false,
      true,
      true,
    ));
    for (final (home, popular, featured, live) in [
      (true, false, false, false),
      (false, true, false, false),
      (false, false, true, false),
      (false, false, false, true),
    ]) {
      final settings = await repository.load();
      await repository.save(
        settings.copyWith(
          recommendations: settings.recommendations
              .copyWith(
                homeAsGuest: home,
                popularAsGuest: popular,
                featuredAsGuest: featured,
                liveAsGuest: live,
              )
              .copyWith(keepPrevious: true),
        ),
      );
      expect(flags((await repository.load()).recommendations), (
        home,
        popular,
        featured,
        live,
      ));
    }
  });

  test('saved recommendation sources persist and missing values use platform defaults', () async {
    final database = AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repository = SqliteSettingsRepository(database);
    final mobile = SqliteSettingsRepository(
      database,
      defaultRecommendationSource: RecommendationSource.app,
    );
    expect(
      (await repository.load()).recommendations.source,
      RecommendationSource.web,
    );
    expect(
      (await mobile.load()).recommendations.source,
      RecommendationSource.app,
    );
    for (final source in RecommendationSource.values) {
      await repository.save(
        AppSettings(recommendations: RecommendationSettings(source: source)),
      );
      expect((await repository.load()).recommendations.source, source);
      expect((await mobile.load()).recommendations.source, source);
    }
    for (final featured in FeaturedSource.values) {
      await repository.save(
        AppSettings(
          recommendations: RecommendationSettings(
            source: RecommendationSource.web,
            featuredSource: featured,
          ),
        ),
      );
      expect((await mobile.load()).recommendations.featuredSource, featured);
      expect(
        (await mobile.load()).recommendations.source,
        RecommendationSource.web,
      );
    }
    for (final recommendations in <Object?>[
      null,
      {'source': 'unknown'},
      {'source': 2},
      {'keepPrevious': true},
    ]) {
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({'recommendations': recommendations}),
      );
      expect(
        (await repository.load()).recommendations.source,
        RecommendationSource.web,
      );
      expect(
        (await mobile.load()).recommendations.source,
        RecommendationSource.app,
      );
    }
    expect((await mobile.load()).recommendations.keepPrevious, isTrue);
    expect((await mobile.load()).recommendations.appColumn, 4);
    for (final column in [1, 2, 3, 4]) {
      await repository.save(
        AppSettings(recommendations: RecommendationSettings(appColumn: column)),
      );
      expect((await mobile.load()).recommendations.appColumn, column);
    }
    for (final invalid in <Object?>[null, '1', 1.0, false, -1, 0, 5]) {
      final restored = RecommendationSettings.fromJson({'appColumn': invalid});
      expect(restored.appColumn, 4);
    }
    expect(
      const RecommendationSettings.defaults().source,
      RecommendationSource.web,
    );
  });

  testWidgets('custom threshold validates, saves and remains selectable', (
    tester,
  ) async {
    final repository = _Settings();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
        child: const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(category: SettingsCategory.recommendation),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final group = find.byKey(const ValueKey('recommendation-like-ratio'));
    await chooseSetting(tester, '最低点赞率', '自定义');
    final field = find.byKey(const ValueKey('recommendation-custom-threshold'));
    await tester.enterText(field, '101');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 0 到 100 的整数'), findsOneWidget);
    await tester.enterText(field, '7');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(repository.value.recommendations.minimumLikeRatio, 7);
    expect(
      find.descendant(of: group, matching: find.text('7%')),
      findsOneWidget,
    );
    await chooseSetting(tester, '最低点赞率', '7%');
    expect(repository.value.recommendations.minimumLikeRatio, 7);
    expect(tester.takeException(), isNull);
  });
  test(
    'legacy SQLite snapshots, round-trip and reset keep unrelated preferences',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final repository = SqliteSettingsRepository(database);
      await database.writeSetting(
        'preferences.v1',
        jsonEncode({
          'theme': 'dark',
          'navigationMode': 'singlePage',
          'recommendations': {
            'keepPrevious': false,
            'fetchAppWideCovers': true,
          },
        }),
      );
      final legacy = await repository.load();
      expect(legacy.recommendations.uploaderKeywords, isEmpty);
      expect(legacy.recommendations.reportInteractions, isTrue);
      expect(
        legacy.recommendations.toJson(),
        const RecommendationSettings.defaults().toJson(),
      );
      final selected = RecommendationSettings(
        appColumn: 3,
        homeAsGuest: true,
        popularAsGuest: true,
        featuredAsGuest: true,
        liveAsGuest: true,
        openStoryCardsInFeed: true,
        reportInteractions: false,
        keepPrevious: true,
        minimumLikeRatio: 3,
        minimumDurationSeconds: 90,
        minimumPlayCount: 500,
        titleKeywords: List.generate(256, (i) => '标题$i'),
        uploaderKeywords: List.generate(1000, (i) => '频道$i'),
        categoryKeywords: List.generate(256, (i) => '分区$i'),
        exemptFollowed: false,
        filterRelated: false,
      );
      await repository.save(legacy.copyWith(recommendations: selected));
      final restored = await repository.load();
      expect(
        restored.recommendations.uploaderKeywords,
        selected.uploaderKeywords,
      );
      expect(restored.recommendations.toJson(), selected.toJson());
      expect(
        restored.recommendations.toJson(),
        isNot(contains('fetchAppWideCovers')),
      );
      expect(restored.theme, AppThemePreference.dark);
      expect(restored.navigationMode, WorkspaceNavigationMode.singlePage);
      expect(database.schemaVersion, 4);
      final container = ProviderContainer(
        overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      await container.read(settingsControllerProvider.future);
      await container
          .read(settingsControllerProvider.notifier)
          .resetToDefaults();
      expect(
        (await repository.load()).recommendations.toJson(),
        const RecommendationSettings.defaults().toJson(),
      );
      expect(
        jsonDecode(
          (await database.readSetting('preferences.v1'))!,
        )['schemaVersion'],
        expectedSettingsSnapshotVersion,
      );
    },
  );

  for (final failSave in [false, true]) {
    testWidgets(
      'recommendation tab saves or rolls back its preferences: $failSave',
      (tester) async {
        final repository = _Settings();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(repository),
              settingsDefaultsProvider.overrideWithValue(
                const AppSettings.defaults(
                  recommendations: RecommendationSettings.defaults(
                    source: RecommendationSource.app,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              builder: AppNoticeHost.builder,
              home: const Scaffold(
                body: SettingsScreen(category: SettingsCategory.recommendation),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('推荐与精选'), findsOneWidget);
        final columns = find.byKey(const ValueKey('recommendation-app-column'));
        Finder choice(int column) => find.descendant(
          of: columns,
          matching: find.widgetWithText(ChoiceChip, '$column'),
        );
        for (final column in [1, 2, 3, 4]) {
          expect(tester.widget<ChoiceChip>(choice(column)).onSelected, isNull);
        }
        expect(tester.widget<ChoiceChip>(choice(4)).selected, isTrue);
        await tester.tap(find.widgetWithText(ChoiceChip, 'App 推荐'));
        await tester.pumpAndSettle();
        repository.failSave = failSave;
        await tester.tap(choice(3));
        await tester.pumpAndSettle();
        final selectedColumn = failSave ? 4 : 3;
        expect(repository.value.recommendations.appColumn, selectedColumn);
        expect(tester.widget<ChoiceChip>(choice(3)).selected, !failSave);
        final desktop = find.widgetWithText(ChoiceChip, '桌面端 / PC');
        await tester.tap(desktop);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(desktop).selected, !failSave);
        expect(
          repository.value.recommendations.source,
          failSave ? RecommendationSource.app : RecommendationSource.desktop,
        );
        expect(repository.value.recommendations.appColumn, selectedColumn);
        final story = find.widgetWithText(SwitchListTile, '首页 Story 卡进入上下滑模式');
        await tester.ensureVisible(story);
        expect(tester.widget<SwitchListTile>(story).value, isFalse);
        await tester.tap(story);
        await tester.pumpAndSettle();
        expect(
          repository.value.recommendations.openStoryCardsInFeed,
          !failSave,
        );
        expect(tester.widget<SwitchListTile>(story).value, !failSave);
        final reporting = find.widgetWithText(SwitchListTile, '上报推荐卡片曝光和点击');
        await tester.ensureVisible(reporting);
        expect(tester.widget<SwitchListTile>(reporting).value, isTrue);
        await tester.tap(reporting);
        await tester.pumpAndSettle();
        expect(repository.value.recommendations.reportInteractions, failSave);
        expect(tester.widget<SwitchListTile>(reporting).value, failSave);
        expect(find.text('使用游客身份获取推荐'), findsOneWidget);
        for (final (title, key) in [
          ('首页推荐', 'homeAsGuest'),
          ('综合热门', 'popularAsGuest'),
          ('精选与上下滑', 'featuredAsGuest'),
          ('直播推荐', 'liveAsGuest'),
        ]) {
          final guest = find.widgetWithText(SwitchListTile, title);
          await tester.ensureVisible(guest);
          expect(tester.widget<SwitchListTile>(guest).value, isFalse);
          await tester.tap(guest);
          await tester.pumpAndSettle();
          expect(repository.value.recommendations.toJson()[key], !failSave);
          expect(tester.widget<SwitchListTile>(guest).value, !failSave);
        }
        final toggle = find.widgetWithText(SwitchListTile, '保留首页推荐刷新');
        await tester.ensureVisible(toggle);
        expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
        final marker = find.widgetWithText(SwitchListTile, '显示上次看到位置提示');
        expect(tester.widget<SwitchListTile>(marker).onChanged, isNull);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(repository.value.recommendations.keepPrevious, !failSave);
        expect(tester.widget<SwitchListTile>(toggle).value, !failSave);
        final uploader = find.widgetWithText(ListTile, 'UP 主名称关键词过滤');
        await tester.ensureVisible(uploader);
        await tester.pumpAndSettle();
        await tester.tap(uploader);
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('recommendation-keywords')),
          ' Studio \n测试频道\nStudio',
        );
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        await tester.pumpAndSettle();
        expect(
          repository.value.recommendations.uploaderKeywords,
          failSave ? isEmpty : equals(['Studio', '测试频道']),
        );
        expect(
          find.text('共 2 个 · Studio、测试频道'),
          failSave ? findsNothing : findsOneWidget,
        );
        expect(repository.value.recommendations.titleKeywords, isEmpty);
        expect(repository.value.recommendations.categoryKeywords, isEmpty);
        expect(repository.value.theme, AppThemePreference.dark);
        if (failSave) {
          expect(find.text('设置保存失败，请重试'), findsOneWidget);
        } else {
          final reset = find.text('恢复推荐流默认设置');
          await tester.ensureVisible(reset);
          await tester.pumpAndSettle();
          await tester.tap(reset);
          await tester.pumpAndSettle();
          expect(
            repository.value.recommendations.source,
            RecommendationSource.app,
          );
          expect(repository.value.recommendations.keepPrevious, isFalse);
          expect(repository.value.recommendations.uploaderKeywords, isEmpty);
          expect(repository.value.recommendations.homeAsGuest, isFalse);
          expect(repository.value.recommendations.popularAsGuest, isFalse);
          expect(repository.value.recommendations.featuredAsGuest, isFalse);
          expect(repository.value.recommendations.liveAsGuest, isFalse);
          expect(repository.value.recommendations.appColumn, 4);
          expect(
            repository.value.recommendations.openStoryCardsInFeed,
            isFalse,
          );
          expect(repository.value.theme, AppThemePreference.dark);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final (label, key, limit) in [
    ('标题关键词过滤', 'titleKeywords', 256),
    ('UP 主名称关键词过滤', 'uploaderKeywords', 1000),
    ('分区关键词过滤', 'categoryKeywords', 256),
  ]) {
    testWidgets('$key enforces its limit and previews only the first terms', (
      tester,
    ) async {
      final repository = _Settings();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.recommendation),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editor = find.widgetWithText(ListTile, label);
      final field = find.byKey(const ValueKey('recommendation-keywords'));
      final save = find.widgetWithText(FilledButton, '保存');
      final words = List.generate(limit, (i) => '测试关键词第${i + 1}条');
      final text = words.join('\n');
      await tester.ensureVisible(editor);
      await tester.pumpAndSettle();
      await tester.tap(editor);
      await tester.pumpAndSettle();
      expect(find.textContaining('最多 $limit 个'), findsOneWidget);
      await tester.enterText(field, '$text\n超出上限');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('最多设置 $limit 个关键词'), findsOneWidget);
      expect(repository.value.recommendations.toJson()[key], isEmpty);

      await tester.enterText(field, text);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.value.recommendations.toJson()[key], words);
      final summary = tester.widget<Text>(
        find.text('共 $limit 个 · 测试关键词第1条、测试关键词第2条、测试关键词第3条…'),
      );
      expect(summary.maxLines, 2);
      expect(summary.overflow, TextOverflow.ellipsis);

      await tester.ensureVisible(editor);
      await tester.pumpAndSettle();
      await tester.tap(editor);
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(find.byType(EditableText)).controller.text,
        text,
      );
      await tester.enterText(field, '');
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(repository.value.recommendations.toJson()[key], isEmpty);
      expect(find.textContaining('共 $limit 个'), findsNothing);
    });
  }

  testWidgets(
    'keyword editor validates limits, cancels drafts and saves literal terms',
    (tester) async {
      final repository = _Settings();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
          child: const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(category: SettingsCategory.recommendation),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editor = find.widgetWithText(ListTile, '标题关键词过滤');
      await tester.ensureVisible(editor);
      await tester.pumpAndSettle();
      await tester.tap(editor);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('recommendation-keywords'));
      await tester.enterText(field, 'a' * 65);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(find.text('每个关键词最多 64 字符'), findsOneWidget);
      await tester.enterText(
        field,
        'SPAM\n'
        r'(a+)+$',
      );
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repository.value.recommendations.titleKeywords, isEmpty);
      await tester.tap(editor);
      await tester.pumpAndSettle();
      await tester.enterText(
        field,
        ' SPAM \n'
        r'(a+)+$'
        '\nSPAM',
      );
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(repository.value.recommendations.titleKeywords, [
        'SPAM',
        r'(a+)+$',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}

final class _Settings implements SettingsRepository {
  AppSettings value = AppSettings(theme: AppThemePreference.dark);
  bool failSave = false;
  @override
  Future<AppSettings> load() async => value;
  @override
  Future<void> save(AppSettings settings) async {
    if (failSave) throw StateError('disk full');
    value = settings;
  }
}
