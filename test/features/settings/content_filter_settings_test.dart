import 'dart:async';

import 'package:bilisail/domain/content_filter.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/settings_category.dart';
import 'package:bilisail/features/settings/presentation/settings_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/memory_settings_repository.dart';

void main() {
  test('only a successful save updates the active filter', () async {
    final repository = MemorySettingsRepository();
    final container = ProviderContainer(
      overrides: [settingsRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await container.read(settingsControllerProvider.future);
    final controller = container.read(settingsControllerProvider.notifier);
    final pending = repository.pendingWrite = Completer<void>();
    final saving = controller.update(
      (s) => s.copyWith(commentFilter: ContentFilter(blockGoods: true)),
    );
    expect(container.read(savedCommentFilterProvider).enabled, isFalse);
    pending.complete();
    await saving;
    expect(container.read(savedCommentFilterProvider).blockGoods, isTrue);
    repository.failWrites = true;
    await expectLater(
      controller.update(
        (s) => s.copyWith(
          commentFilter: const ContentFilter.disabled(),
          dynamicFilter: ContentFilter(keywords: ['x']),
        ),
      ),
      throwsStateError,
    );
    expect(container.read(savedCommentFilterProvider).blockGoods, isTrue);
    expect(container.read(savedDynamicFilterProvider).enabled, isFalse);
    expect(
      container
          .read(settingsControllerProvider)
          .requireValue
          .commentFilter
          .blockGoods,
      isTrue,
    );
    repository.failWrites = false;
    await controller.resetToDefaults();
    expect(container.read(savedCommentFilterProvider).enabled, isFalse);
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets('independent lists, switches and reset at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final repository = MemorySettingsRepository();
      repository.value = repository.value.copyWith(
        recommendations: repository.value.recommendations.copyWith(
          titleKeywords: ['推荐'],
        ),
      );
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
      Future<void> tap(String label) async {
        final item = find.text(label);
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Future<void> edit(String label, String text) async {
        await tap(label);
        await tester.enterText(find.byType(EditableText), text);
        await tester.tap(find.widgetWithText(FilledButton, '保存'));
        await tester.pumpAndSettle();
      }

      await edit('评论关键词过滤', ' A+B \n剧透\n剧透');
      await tap('屏蔽带货评论');
      expect(repository.value.commentFilter.keywords, ['A+B', '剧透']);
      expect(find.text('共 2 个 · A+B、剧透'), findsOneWidget);
      expect(repository.value.commentFilter.blockGoods, isTrue);
      expect(repository.value.dynamicFilter.enabled, isFalse);
      await edit('动态关键词过滤', '预告');
      await tap('屏蔽带货动态');
      await edit('评论关键词过滤', '');
      expect(repository.value.dynamicFilter.keywords, ['预告']);
      expect(repository.value.dynamicFilter.blockGoods, isTrue);
      expect(repository.value.commentFilter.keywords, isEmpty);
      expect(repository.value.commentFilter.blockGoods, isTrue);
      await tap('恢复评论与动态过滤默认设置');
      expect(repository.value.commentFilter.enabled, isFalse);
      expect(repository.value.dynamicFilter.enabled, isFalse);
      expect(repository.value.recommendations.titleKeywords, ['推荐']);
      expect(tester.takeException(), isNull);
    });
  }
}
