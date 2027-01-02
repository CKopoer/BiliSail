import 'app_settings.dart';

abstract interface class SettingsRepository {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

/// A cancelled system picker returns null (open) or false (save).
abstract interface class SettingsFileRepository {
  Future<AppSettings?> open(int viewId);
  Future<bool> export(int viewId, AppSettings settings);
}

enum MigratedFont { interface, danmaku, subtitle }

/// An upgrade can be interrupted before the workspace is ready to show dialogs.
abstract interface class FontMigrationStore {
  Future<Set<MigratedFont>> pendingFontMigration();
  Future<void> markFontMigrationShown();
}

enum QuickSetupEntry { firstUse, upgrade, handled }

enum QuickSetupOutcome { completed, skipped }

/// Installation state is independent of accounts and preference resets.
abstract interface class QuickSetupRepository {
  Future<QuickSetupEntry> quickSetupEntry();
  Future<void> finishQuickSetup(
    QuickSetupOutcome outcome,
    AppSettings? changes,
  );
}
