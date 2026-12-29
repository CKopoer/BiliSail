import 'dart:async';

import 'package:bilisail/app/startup_wait.dart';
import 'package:bilisail/domain/recommendation_settings.dart';
import 'package:bilisail/features/settings/application/log_export_controller.dart';
import 'package:bilisail/features/settings/application/settings_controller.dart';
import 'package:bilisail/features/settings/domain/app_settings.dart';
import 'package:bilisail/features/settings/domain/log_export_repository.dart';
import 'package:bilisail/features/settings/domain/settings_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'quick startup balances the frame deferral and cancels the timeout',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: StartupWait(
            log: null,
            settingsPending: false,
            setupPending: true,
          ),
        ),
      );
      expect(tester.binding.sendFramesToEngine, isFalse);
      await tester.pumpWidget(const SizedBox());
      expect(tester.binding.sendFramesToEngine, isTrue);
      await tester.pump(const Duration(seconds: 6));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'slow settings allow export and retry without accepting the late first result',
    (tester) async {
      final repo = _DelayedSettings();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repo),
          logExportRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, child) {
              final settings = ref.watch(settingsControllerProvider);
              return settings.isLoading
                  ? const StartupWait(
                      log: null,
                      settingsPending: true,
                      setupPending: false,
                    )
                  : const Text('workspace', textDirection: TextDirection.ltr);
            },
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 4));
      expect(tester.binding.sendFramesToEngine, isFalse);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(tester.binding.sendFramesToEngine, isTrue);
      expect(find.text('workspace'), findsNothing);
      expect(find.text('导出日志'), findsOneWidget);
      await tester.tap(find.text('导出日志'));
      await tester.pumpAndSettle();
      expect(find.text('日志已导出'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump();
      expect(repo.requests, hasLength(2));
      expect(find.text('正在重试…'), findsOneWidget);
      repo.requests.last.complete(
        const AppSettings.defaults().copyWith(
          recommendations: RecommendationSettings(homeAsGuest: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('workspace'), findsOneWidget);
      repo.requests.first.complete(const AppSettings.defaults());
      await tester.pumpAndSettle();
      expect(container.read(savedRecommendationsProvider)?.homeAsGuest, isTrue);
      expect(
        container
            .read(settingsControllerProvider)
            .requireValue
            .recommendations
            .homeAsGuest,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );
}

class _DelayedSettings implements SettingsRepository, LogExportRepository {
  final requests = <Completer<AppSettings>>[];

  @override
  Future<AppSettings> load() {
    final request = Completer<AppSettings>();
    requests.add(request);
    return request.future;
  }

  @override
  Future<void> save(AppSettings settings) => throw UnimplementedError();

  @override
  Future<String> export() async => 'logs.zip';
}
